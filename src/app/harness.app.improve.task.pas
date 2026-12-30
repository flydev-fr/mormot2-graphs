/// the improvement of the harness of one task
// - part of the harness2-pascal project
unit harness.app.improve.task;

{
  *****************************************************************************

    TTaskRun executes, as steps of a TFlow: some executions with the initial
    harness, then for each mode the improvement sessions and the executions
    of what they propose, the blind selection of one output, and what is to
    be learnt from it.

    TImproverAbstract is what it knows of the TImprover which starts it.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.datetime,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.text,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.app.flow,
  harness.app.evidence,
  harness.app.improve.result;

type
  /// TImprover.OnLog callback - may be called from several threads
  TOnImproverLog = procedure(const aText: RawUtf8) of object;

  /// what the improvement of a task needs of its TImprover, which is over it
  TImproverAbstract = class(TSynPersistent)
  protected
    fFlows: IFlowRepository;
    fTrees: ITreeRepository;
    fBench: IWorkbench;
    fProposer, fSelector: IProposer;
    fCancel: ICancelToken;
    fK, fConcurrency, fAttempts: integer;
    fModes: THarnessModes;
    fSeed: Int64;
    fTag: RawUtf8;
    fMaxTaskUsd: double;
    fOnCheckScript: TOnCheckScript;
    fOnLog: TOnImproverLog;
    fOnStep: TOnFlowJournal;
    procedure Log(const aFmt: RawUtf8; const aArgs: array of const);
  end;

  /// the execution of one model session, as a flow step
  TSessionStep = class
  public
    Trees: ITreeRepository;
    Proposer: IProposer;
    Name, Mission, Evidence: RawUtf8;
    /// > 0 if a failure at this attempt is a valid result
    AcceptFailure: integer;
    procedure Execute(aContext: TFlowContext);
  end;

  /// the execution of one task, as a flow step
  TRolloutStep = class
  public
    Trees: ITreeRepository;
    Bench: IWorkbench;
    Task, Harness, RunID: RawUtf8;
    procedure Execute(aContext: TFlowContext);
  end;

  /// one session or execution of TTaskRun.fJobs
  TJob = record
    RunLabel: RawUtf8;
    Prompt: RawUtf8;
    Harness: TFileTree;
    Stage: TStage;
    Rollout: TRollout;
  end;

  /// improvement of one task
  TTaskRun = class
  protected
    fOwner: TImproverAbstract;
    fResult: TTaskResult;
    fFlow: TFlow;
    fTask, fInputs: RawUtf8;
    fWork: TWorkPrompts;
    fBase, fBaseMaterialized: TFileTree;
    fBases: TRolloutObjArray;
    fPrefix, fSpace: RawUtf8;
    // context of the current mode
    fMode: TModeResult;
    fCurrent, fCurrentMaterialized, fLibrary: TFileTree;
    fPool: TCandidateDynArray;
    fDecisions: TDecisionDynArray;
    fJobs: array of TJob;
    procedure SetMode(aMode: THarnessMode);
    function Session(const aProposer: IProposer; const aLabel, aMission: RawUtf8;
      aEvidence: TFileTree; out aText, aError: RawUtf8; aHarness: TFileTree;
      aAcceptFailure: boolean = false): TFlowResult;
    procedure ExecuteRollout(aIndex: integer);
    procedure ExecuteStage(aIndex: integer);
    function Accept(aStage: TStage; aHarness: TFileTree): RawUtf8;
    procedure AddJob(const aLabel, aPrompt: RawUtf8);
    procedure RunRollouts;
    procedure RunStages;
    function PoolOf(const aStages: TStageObjArray): TCandidateDynArray;
    procedure RunBases;
    procedure RunParallel;
    procedure RunSequential;
    procedure Select;
    procedure Reflect;
  public
    constructor Create(aOwner: TImproverAbstract; aResult: TTaskResult);
    destructor Destroy; override;
    procedure Execute(const aLibraries: array of TExperienceLibrary);
  end;

/// raise the first error of some parallel executions, if any
procedure RaiseFirst(const aErrors: TRawUtf8DynArray);


implementation

const
  /// an invalid proposal is sent back once to the model
  STAGE_ATTEMPTS = 2;

procedure RaiseFirst(const aErrors: TRawUtf8DynArray);
var
  i: PtrInt;
begin
  for i := 0 to high(aErrors) do
    if aErrors[i] <> '' then
      EHarness.RaiseU(aErrors[i]);
end;

procedure TImproverAbstract.Log(const aFmt: RawUtf8; const aArgs: array of const);
begin
  if Assigned(fOnLog) then
    fOnLog(FormatUtf8(aFmt, aArgs));
end;


{ TSessionStep }

procedure TSessionStep.Execute(aContext: TFlowContext);
var
  evidence, workspace, harness: TFileTree;
  reply: TProposerReply;
  hash: RawUtf8;
begin
  Finalize(reply);
  FillCharFast(reply, SizeOf(reply), 0);
  reply.Priced := true;
  harness := nil;
  evidence := TFileTree.Create;
  workspace := TFileTree.Create;
  try
    if not Trees.LoadTree(self.Evidence, evidence) then
      EHarnessStore.RaiseUtf8('Unknown evidence %', [self.Evidence]);
    AddFolder(workspace, 'context', evidence);
    try
      Proposer.Call(Name, Mission, workspace, aContext.Cancel, reply);
      if TrimU(reply.Text) = '' then
        EHarness.RaiseU('the model session returned no text');
    except
      on E: Exception do
      begin
        if (AcceptFailure = 0) or
           (aContext.Attempt < AcceptFailure) then
          raise;
        aContext.Output := _ObjFast(['error', StringToUtf8(E.Message)]);
        exit;
      end;
    end;
    harness := ExtractFolder(workspace, 'context/harness');
    if harness.Count > 0 then
      hash := Trees.SaveTree(harness);
    aContext.Output := _ObjFast([
      'text', reply.Text,
      'harness', hash]);
  finally
    aContext.Usd := reply.Usd;
    aContext.Priced := reply.Priced;
    aContext.Session := reply.Session;
    harness.Free;
    workspace.Free;
    evidence.Free;
  end;
end;


{ TRolloutStep }

procedure TRolloutStep.Execute(aContext: TFlowContext);
var
  tree: TFileTree;
  run: TRollout;
begin
  run := TRollout.Create('', RunID);
  tree := TFileTree.Create;
  try
    if not Trees.LoadTree(Harness, tree) then
      EHarnessStore.RaiseUtf8('Unknown harness %', [Harness]);
    try
      Bench.Execute(Task, tree, run, aContext.Cancel);
    finally
      aContext.Usd := run.Usd;
      aContext.Priced := run.Priced;
      aContext.Session := run.Session;
    end;
    aContext.Output := _ObjFast([
      'delivered', run.Delivered,
      'trajectory', Trees.SaveBlob(run.Trajectory),
      'files', Trees.SaveTree(run.Files)]);
  finally
    tree.Free;
    run.Free;
  end;
end;


{ TTaskRun }

constructor TTaskRun.Create(aOwner: TImproverAbstract; aResult: TTaskResult);
var
  sources: TFileTree;
  prompt: RawUtf8;
begin
  inherited Create;
  fOwner := aOwner;
  fResult := aResult;
  fTask := aResult.Task;
  fWork := aOwner.fBench.Prompts(fTask);
  CheckWorkPrompts(fWork);
  fBase := TFileTree.Create;
  sources := TFileTree.Create;
  try
    aOwner.fBench.BaseHarness(sources);
    fBase.Free;
    fBase := aOwner.fBench.Surface.Extract(sources);
    fBaseMaterialized := aOwner.fBench.Surface.Materialize(fBase);
    // all source files are identified, even the ones hidden to the models
    prompt := aOwner.fBench.TaskPrompt(fTask);
    sources.Clear;
    aOwner.fBench.TaskFiles(fTask, sources);
    fInputs := Fingerprint([aOwner.fBench.Identity, prompt,
      aOwner.fTrees.SaveTree(sources)]);
  finally
    sources.Free;
  end;
  SetMode(hmParallel); // the initial runs are shared
  fFlow := TFlow.Create(aOwner.fFlows, Join([fSpace, '/', fTask]), aOwner.fCancel);
  fFlow.MaxUsd := aOwner.fMaxTaskUsd;
  fFlow.OnJournal := aOwner.fOnStep;
end;

destructor TTaskRun.Destroy;
begin
  fFlow.Free;
  fBaseMaterialized.Free;
  fBase.Free;
  inherited Destroy;
end;

procedure TTaskRun.SetMode(aMode: THarnessMode);
begin
  fPrefix := ToText(aMode) + '/';
  fSpace := RunNamespace(fOwner.fBench, aMode, fOwner.fK, fOwner.fSeed, fOwner.fTag);
end;

function TTaskRun.Session(const aProposer: IProposer;
  const aLabel, aMission: RawUtf8; aEvidence: TFileTree;
  out aText, aError: RawUtf8; aHarness: TFileTree;
  aAcceptFailure: boolean): TFlowResult;
var
  step: TSessionStep;
  hash: RawUtf8;
begin
  step := TSessionStep.Create;
  try
    step.Trees := fOwner.fTrees;
    step.Proposer := aProposer;
    step.Name := Join([fSpace, '/', fTask, '/', aLabel]);
    step.Mission := aMission;
    step.Evidence := fOwner.fTrees.SaveTree(aEvidence);
    if aAcceptFailure then
      step.AcceptFailure := fOwner.fAttempts;
    result := fFlow.TryStep(fPrefix + aLabel,
      Fingerprint([aProposer.Identity, aMission, step.Evidence]),
      step.Execute, fOwner.fAttempts);
  finally
    step.Free;
  end;
  aText := _Safe(result.Output)^.U['text'];
  aError := result.Error;
  if aError = '' then
    aError := _Safe(result.Output)^.U['error'];
  if (aHarness = nil) or
     (result.State <> fsCompleted) then
    exit;
  aHarness.Clear;
  hash := _Safe(result.Output)^.U['harness'];
  if (hash <> '') and
     not fOwner.fTrees.LoadTree(hash, aHarness) then
    EHarnessStore.RaiseUtf8('Unknown harness %', [hash]);
end;

procedure TTaskRun.ExecuteRollout(aIndex: integer);
var
  step: TRolloutStep;
  r: TFlowResult;
  run: TRollout;
  key: RawUtf8;
  body: RawByteString;
  d: PDocVariantData;
begin
  with fJobs[aIndex] do
  begin
    run := TRollout.Create(RunLabel, Join([fSpace, '/', fTask, '/', RunLabel]));
    fResult.Own(run);
    Rollout := run;
    key := RunLabel;
    if fMode <> nil then
      key := Join([fPrefix, 'run/', RunLabel]);
    step := TRolloutStep.Create;
    try
      step.Trees := fOwner.fTrees;
      step.Bench := fOwner.fBench;
      step.Task := fTask;
      step.RunID := run.RunID;
      step.Harness := fOwner.fTrees.SaveTree(Harness);
      r := fFlow.TryStep(key, Fingerprint([fInputs, step.Harness]), step.Execute);
    finally
      step.Free;
    end;
  end;
  run.Usd := r.Usd;
  run.Priced := r.Priced;
  run.Error := r.Error;
  if r.State <> fsCompleted then
    exit;
  d := _Safe(r.Output);
  if not fOwner.fTrees.LoadBlob(d^.U['trajectory'], body) or
     not fOwner.fTrees.LoadTree(d^.U['files'], run.Files) then
    EHarnessStore.RaiseUtf8('Missing output of %', [run.RunID]);
  run.Trajectory := body;
  run.Delivered := d^.B['delivered'];
  run.Ok := true;
end;

procedure TTaskRun.AddJob(const aLabel, aPrompt: RawUtf8);
var
  n: PtrInt;
begin
  n := length(fJobs);
  SetLength(fJobs, n + 1);
  fJobs[n].RunLabel := aLabel;
  fJobs[n].Prompt := aPrompt;
end;

procedure TTaskRun.RunRollouts;
var
  i: PtrInt;
begin
  RaiseFirst(ParallelRun(length(fJobs), fOwner.fConcurrency, ExecuteRollout));
  if fMode = nil then
    exit;
  for i := 0 to high(fJobs) do
  begin
    ObjArrayAdd(fMode.Rollouts, fJobs[i].Rollout);
    fMode.Ledger.AddRollout(fJobs[i].RunLabel, fJobs[i].Rollout.Usd);
  end;
end;

procedure TTaskRun.RunBases;
var
  i: PtrInt;
begin
  fJobs := nil;
  for i := 1 to fOwner.fK do
  begin
    AddJob('base' + UInt32ToUtf8(i), '');
    fJobs[i - 1].Harness := fBaseMaterialized;
  end;
  RunRollouts;
  for i := 0 to high(fJobs) do
    ObjArrayAdd(fBases, fJobs[i].Rollout);
end;

/// repair and validate a proposal: returns '' or why it was rejected
function TTaskRun.Accept(aStage: TStage; aHarness: TFileTree): RawUtf8;
var
  surface: TSurface;
  triggered: TRawUtf8DynArray;
  diff: THarnessDiff;
  census: THarnessCensus;
begin
  surface := fOwner.fBench.Surface;
  triggered := surface.AutoTrigger(aHarness);
  if triggered <> nil then
    fOwner.Log('[%] auto-triggered skills: %',
      [aStage.RunLabel, RawUtf8ArrayToCsv(triggered)]);
  diff := surface.Compare(fCurrent, aHarness);
  aStage.KeptBase := (diff.Added = nil) and
                     (diff.Removed = nil) and
                     (diff.Modified = nil);
  result := surface.Validate(aHarness, fOwner.fBench.AllowSubAgents,
    fOwner.fBench.ReservedScripts, fOwner.fOnCheckScript, census);
  if result = '' then
    result := fOwner.fBench.ValidateHarness(aHarness);
  if result = '' then
    result := FindVerdict(aHarness);
end;

procedure TTaskRun.ExecuteStage(aIndex: integer);
var
  stage: TStage;
  evidence: TEvidence;
  surface: TSurface;
  workspace, harness, retry: TFileTree;
  rejected: TRawUtf8DynArray;
  mission, prompt, text, err, sessionerr: RawUtf8;
  attempt: integer;
  r: TFlowResult;
begin
  stage := fJobs[aIndex].Stage;
  surface := fOwner.fBench.Surface;
  harness := nil;
  workspace := TFileTree.Create;
  evidence := nil;
  try
    try
      evidence := TEvidence.Create(fOwner.fBench, fTask, fBases,
        fCurrentMaterialized, fLibrary, fPool, fDecisions);
      mission := PromptMission(fJobs[aIndex].Prompt, evidence.Layout);
    except
      on E: Exception do
        FormatUtf8('could not build evidence: %: %', [E, E.Message], err);
    end;
    if err = '' then
      for attempt := 1 to STAGE_ATTEMPTS do
      begin
        prompt := mission;
        if err <> '' then
          Append(prompt, [#10#10'# YOUR PREVIOUS ATTEMPT WAS REJECTED'#10#10,
            err, #10#10'Fix it in `context/harness/` and reply again.']);
        r := Session(fOwner.fProposer, FormatUtf8('%.a%', [stage.RunLabel, attempt]),
          prompt, evidence.Files, text, sessionerr, workspace);
        stage.Usd := stage.Usd + r.Usd;
        inc(stage.Attempts, r.Attempts);
        if r.State <> fsCompleted then
        begin
          err := sessionerr;
          stage.ExecutionFailed := true;
          break;
        end;
        FreeAndNil(harness);
        rejected := nil;
        harness := surface.Extract(workspace, @rejected);
        if harness.Count = 0 then
        begin
          err := '`context/harness/` came back empty -- edit the files, ' +
            'do not delete them all';
          continue;
        end;
        if rejected <> nil then
        begin
          QuickSortRawUtf8(rejected, length(rejected));
          if length(rejected) > 6 then
            SetLength(rejected, 6);
          err := FormatUtf8('these files are off the editable surface and were ' +
            'not applied: %. Component names must be lowercase letters, digits, ' +
            '`_` or `-` (e.g. `%/doc_review/SKILL.md`, `scripts/check_totals.py`).',
            [RawUtf8ArrayToCsv(rejected, ', '), surface.SkillDir]);
        end
        else
          err := Accept(stage, harness);
        if err = '' then
        begin
          stage.Harness := harness;
          harness := nil;
          if not TagContent(text, 'notes', stage.Notes) then
            stage.Notes := TrimU(text);
          break;
        end;
        // the retry should start from what this attempt did
        RemoveFolder(evidence.Files, 'harness');
        retry := surface.Materialize(harness);
        try
          AddFolder(evidence.Files, 'harness', retry);
        finally
          retry.Free;
        end;
      end;
    if stage.Harness = nil then
    begin
      stage.Harness := fCurrent.Clone;
      stage.KeptBase := false;
      stage.FellBack := true;
      stage.Error := CodePointLeft(err, 400);
    end;
    stage.Materialized := surface.Materialize(stage.Harness);
  finally
    evidence.Free;
    workspace.Free;
    harness.Free;
  end;
end;

procedure TTaskRun.RunStages;
var
  i: PtrInt;
begin
  for i := 0 to high(fJobs) do
  begin
    fJobs[i].Stage := TStage.Create;
    fJobs[i].Stage.RunLabel := fJobs[i].RunLabel;
    ObjArrayAdd(fMode.Stages, fJobs[i].Stage);
  end;
  RaiseFirst(ParallelRun(length(fJobs), fOwner.fConcurrency, ExecuteStage));
  for i := 0 to high(fJobs) do
    with fJobs[i] do
    begin
      fMode.Ledger.AddSession(RunLabel, Stage.Usd, Stage.Attempts);
      Harness := Stage.Materialized;
      if Stage.Error <> '' then
        fOwner.Log('% %%: %', [fTask, fPrefix, RunLabel, Stage.Error]);
    end;
  RunRollouts;
end;

function TTaskRun.PoolOf(const aStages: TStageObjArray): TCandidateDynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(aStages));
  for i := 0 to high(aStages) do
  begin
    result[i].RunLabel := aStages[i].RunLabel;
    result[i].Harness := aStages[i].Materialized;
    result[i].Rollout := fMode.Rollout(aStages[i].RunLabel);
  end;
end;

function DecisionsOf(const aStages: TStageObjArray): TDecisionDynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(aStages));
  for i := 0 to high(aStages) do
    result[i] := aStages[i].Decision;
end;

const
  DIM_LABEL: array[THarnessDim] of RawUtf8 = ('inv', 'dom');

procedure TTaskRun.RunParallel;
var
  i: PtrInt;
  d: THarnessDim;
  finals: array of TFileTree;
begin
  fCurrent := fBase;
  fCurrentMaterialized := fBaseMaterialized;
  fPool := nil;
  fDecisions := nil;
  fJobs := nil;
  for i := 1 to fOwner.fK do
    for d := low(d) to high(d) do
      AddJob(DIM_LABEL[d] + UInt32ToUtf8(i),
        PromptPropose(fWork, d, fOwner.fBench.Surface, fOwner.fK, i, 0));
  RunStages;
  fPool := PoolOf(fMode.Stages);
  fDecisions := DecisionsOf(fMode.Stages);
  fJobs := nil;
  for i := 1 to fOwner.fK do
    AddJob('agg' + UInt32ToUtf8(i),
      PromptAggregate(fWork, fOwner.fBench.Surface, fOwner.fK));
  RunStages;
  SetLength(finals, length(fJobs));
  for i := 0 to high(fJobs) do
    finals[i] := fJobs[i].Stage.Harness;
  fMode.Similarity := Diversity(finals);
end;

procedure TTaskRun.RunSequential;
var
  t, round, k: integer;
  d: THarnessDim;
  prompt: RawUtf8;
begin
  k := fOwner.fK;
  fCurrent := fBase;
  fCurrentMaterialized := fBaseMaterialized;
  fPool := nil;
  fDecisions := nil;
  for t := 1 to k do
  begin
    round := t;
    if k = 1 then
      round := 0;
    fJobs := nil;
    for d := low(d) to high(d) do
      AddJob(DIM_LABEL[d] + UInt32ToUtf8(t),
        PromptPropose(fWork, d, fOwner.fBench.Surface, k, t, round));
    RunStages;
    fPool := PoolOf(fMode.Stages);
    fDecisions := DecisionsOf(fMode.Stages);
    if k = 1 then
      prompt := PromptAggregate(fWork, fOwner.fBench.Surface, 1)
    else
      prompt := PromptComposeRound(fWork, fOwner.fBench.Surface, t, k);
    fJobs := nil;
    AddJob('c' + UInt32ToUtf8(t), prompt);
    RunStages;
    // next round starts from this checkpoint, and knows everything before
    fCurrent := fJobs[0].Stage.Harness;
    fCurrentMaterialized := fJobs[0].Stage.Materialized;
    fPool := PoolOf(fMode.Stages);
    fDecisions := DecisionsOf(fMode.Stages);
  end;
end;

function LineCount(const aText: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  result := 1;
  for i := 1 to length(aText) do
    if aText[i] = #10 then
      inc(result);
end;

procedure TTaskRun.Select;
var
  files: TFileTree;
  usable: TRawUtf8DynArray;
  run: TRollout;
  i: PtrInt;
  body, ids, mission, text, err, choice, name: RawUtf8;
  r: TFlowResult;
begin
  for i := 1 to fOwner.fK do
  begin
    if fMode.Mode = hmParallel then
      name := 'agg' + UInt32ToUtf8(i)
    else
      name := 'c' + UInt32ToUtf8(i);
    run := fMode.Rollout(name);
    if (run <> nil) and
       run.Ok and
       run.Delivered and
       (TrimU(run.DeliverableText) <> '') then
      AddRawUtf8(usable, name)
    else
      AddRawUtf8(fMode.Selection.Dropped, name);
  end;
  with fMode.Selection do
  begin
    if usable = nil then
    begin
      Error := 'no candidate produced an artifact';
      exit;
    end;
    ShuffleCandidates(usable, fTask, fMode.Mode, fOwner.fK);
    Labels := usable;
    if fOwner.fK = 1 then
    begin
      Trivial := true;
      Ok := true;
      ChosenID := 'A';
      ChosenLabel := usable[0];
      Chosen := fMode.Rollout(ChosenLabel);
      Why := 'trivial pool: single final at k=1; delivered without a selector session';
      exit;
    end;
    files := TFileTree.Create;
    try
      files.Write('task.md', fOwner.fBench.TaskPrompt(fTask));
      AddSources(fOwner.fBench, fTask, files);
      for i := 0 to high(usable) do
      begin
        body := fMode.Rollout(usable[i]).DeliverableText;
        files.Write(Join(['candidates/', AnonymousID(i), '.md']), Join([
          FormatUtf8('<!-- candidate %: % chars, % lines. COMPLETE -- nothing ' +
            'trimmed. Navigate with grep/offsets; evaluating a candidate means ' +
            'opening the part that determines whether it works.'#10'-->'#10,
            [AnonymousID(i), IntToThousandString(CodePointCount(body)),
             IntToThousandString(LineCount(body))]),
          body]));
        if i > 0 then
          Append(ids, ', ');
        Append(ids, AnonymousID(i));
      end;
      CheckNoSecret(files, fOwner.fBench.SecretFiles);
      CheckNoVerdict(files);
      mission := Join([PromptSelect(fWork, length(usable)), #10#10,
        '# YOUR EVIDENCE'#10#10'It is on disk. Read it -- do not answer from ' +
        'this message alone.'#10#10 +
        'context/task.md                 the instructions'#10 +
        'context/source/                 task source materials, when supplied'#10 +
        'context/candidates/<id>.md      one file per candidate: ', ids,
        #10#10'Open every candidate before choosing. Choose exactly one of: ',
        ids, '.']);
      r := Session(fOwner.fSelector, FormatUtf8('select.%%',
        [ToText(fMode.Mode), fOwner.fK]), mission, files, text, err, nil);
    finally
      files.Free;
    end;
    Usd := r.Usd;
    if r.State = fsCompleted then
      if not ParseChoice(text, choice) then
        err := 'no ```choice block in the reply'
      else
      begin
        for i := 0 to high(usable) do
          if AnonymousID(i) = choice then
          begin
            Ok := true;
            ChosenID := choice;
            ChosenLabel := usable[i];
          end;
        if not Ok then
          FormatUtf8('chose %, which is not one of %', [PyRepr(choice), ids], err);
      end;
    if Ok then
    begin
      TagContent(text, 'why', Why);
      Why := CodePointLeft(Why, 2000);
    end
    else
    begin
      Fallback := true;
      Error := CodePointLeft(err, 400);
      for i := 0 to high(usable) do
        if (ChosenLabel = '') or
           (StrComp(pointer(usable[i]), pointer(ChosenLabel)) < 0) then
        begin
          ChosenID := AnonymousID(i);
          ChosenLabel := usable[i];
        end;
    end;
    Chosen := fMode.Rollout(ChosenLabel);
  end;
end;

procedure TTaskRun.Reflect;
var
  evidence: TEvidence;
  base: TFileTree;
  i: PtrInt;
  text, err, exp, ids, mission: RawUtf8;
  lines: TRawUtf8DynArray;
  r: TFlowResult;

  procedure Field(const aLine, aName: RawUtf8; var aValue: RawUtf8);
  var
    p: PtrInt;
  begin
    p := PosExChar(':', aLine);
    if (p > 0) and
       (LowerCaseU(TrimU(copy(aLine, 1, p - 1))) = aName) then
      aValue := TrimU(copy(aLine, p + 1, maxInt));
  end;

begin
  with fMode.Selection do
  begin
    base := nil;
    evidence := TEvidence.Create(fOwner.fBench, fTask, fMode.Rollouts,
      fMode.Stage(ChosenLabel).Materialized, nil, PoolOf(fMode.Stages),
      DecisionsOf(fMode.Stages));
    try
      // the harness of the initial runs, as supplied
      base := TFileTree.Create;
      fOwner.fBench.BaseHarness(base);
      AddFolder(evidence.Files, 'base_harness', base);
      for i := 0 to high(Labels) do
      begin
        if i > 0 then
          Append(ids, ','#10);
        Append(ids, ['    "', AnonymousID(i), '": ', QuotedStrJson(Labels[i])]);
      end;
      evidence.Files.Write('adoption.json', FormatUtf8(
        '{'#10'  "chosen_label": %,'#10'  "candidate_ids": {'#10'%'#10'  },'#10 +
        '  "reason": %'#10'}'#10,
        [QuotedStrJson(ChosenLabel), ids, QuotedStrJson(Why)]));
      CheckNoSecret(evidence.Files, fOwner.fBench.SecretFiles);
      CheckNoVerdict(evidence.Files);
      mission := Join([PromptExperience(fWork), #10#10'# WHAT HAPPENED'#10#10 +
        'Harness ', ChosenLabel, ' was adopted. The selection reasoning was:'#10#10,
        Why, #10#10'context/adoption.json maps any anonymous IDs in that ' +
        'reasoning to rollout labels. Compare context/harness/ with ' +
        'context/base_harness/ and the candidates in context/pool/. Read the ' +
        'decisions and execution contrasts before writing.'#10#10, evidence.Layout]);
      // a failed reflection is not an error: there is just nothing to learn
      r := Session(fOwner.fSelector, FormatUtf8('experience.%%',
        [ToText(fMode.Mode), fOwner.fK]), mission, evidence.Files, text, err,
        nil, {acceptfailure=}true);
    finally
      base.Free;
      evidence.Free;
    end;
    Usd := Usd + r.Usd;
    if not TagContent(text, 'experience', exp) then
      exit;
    lines := SplitLines(exp, false);
    for i := 0 to high(lines) do
    begin
      Field(lines[i], 'cue', Experience.Cue);
      Field(lines[i], 'lesson', Experience.Lesson);
      Field(lines[i], 'evidence', Experience.Evidence);
      Field(lines[i], 'confidence', Experience.Confidence);
    end;
    TagContent(text, 'edits', Experience.Edits);
  end;
end;

procedure TTaskRun.Execute(const aLibraries: array of TExperienceLibrary);
var
  m: THarnessMode;
  i: PtrInt;
  any: boolean;
  lib: TExperienceLibrary;
begin
  RunBases;
  any := false;
  for i := 0 to high(fBases) do
    any := any or
           fBases[i].Ok;
  if not any then
  begin
    fResult.Status := tsBaseFailed;
    AddRawUtf8(fResult.Errors, FormatUtf8(
      'no base rollout produced anything: %', [fBases[0].Error]));
  end
  else
    for m := low(m) to high(m) do
    begin
      if not (m in fOwner.fModes) then
        continue;
      lib := nil;
      if ord(m) <= high(aLibraries) then
        lib := aLibraries[ord(m)];
      fLibrary := nil;
      if (lib <> nil) and
         (lib.Count > 0) then
        fLibrary := lib.Files;
      SetMode(m);
      fMode := TModeResult.Create(m);
      ObjArrayAdd(fResult.Modes, fMode);
      try
        fMode.Ledger := TLedger.Create(Join([fSpace, '/', fTask]), fOwner.fK);
        for i := 0 to high(fBases) do
        begin
          ObjArrayAdd(fMode.Rollouts, fBases[i]);
          fMode.Ledger.AddRollout(fBases[i].RunLabel, fBases[i].Usd);
        end;
        if m = hmParallel then
          RunParallel
        else
          RunSequential;
        fMode.Ledger.CheckIdentity;
        Select;
        if fMode.Selection.Ok and
           (lib <> nil) then
        begin
          Reflect;
          lib.Add(fTask, fMode.Stage(fMode.Selection.ChosenLabel).Harness,
            fMode.Selection.Why, fMode.Selection.ChosenLabel,
            fMode.Selection.Chosen.RunID, fMode.Selection.Experience);
        end;
      except
        on E: Exception do
        begin
          fMode.Selection.Ok := false;
          AddRawUtf8(fMode.Errors, FormatUtf8('%: %', [E, E.Message]));
        end;
      end;
      for i := 0 to high(fMode.Stages) do
        with fMode.Stages[i] do
          if ExecutionFailed then
            AddRawUtf8(fResult.Errors, FormatUtf8('%%: session failed: %',
              [fPrefix, RunLabel, Error]));
      for i := 0 to high(fMode.Errors) do
        AddRawUtf8(fResult.Errors, fPrefix + fMode.Errors[i]);
      if fMode.Selection.Error <> '' then
        AddRawUtf8(fResult.Errors, FormatUtf8('%selection failed: %',
          [fPrefix, fMode.Selection.Error]));
      if not fMode.Ok then
        fResult.Status := tsPartial;
    end;
  fResult.Usd := fFlow.SpentUsd;
  fResult.Priced := not fFlow.Unpriced;
  if (fResult.Status = tsOk) and
     (fFlow.Executed = 0) then
    fResult.Status := tsResumed;
end;

end.
