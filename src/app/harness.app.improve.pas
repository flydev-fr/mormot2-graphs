/// improvement of an agent harness from its executions
// - part of the harness2-pascal project
unit harness.app.improve;

{
  *****************************************************************************

    Task-level recursion from the Harness2 reference: some executions with the
    initial harness, then 3k improvement sessions and their executions, either
    in parallel or in sequence. One output is then blindly selected, and what
    was learnt is supplied to the next tasks of the same domain.

    Everything is a step of a TFlow: an interrupted improvement restarts where
    it was, and only what depends on modified inputs is executed again.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.datetime,
  mormot.crypt.core,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.text,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.app.flow,
  harness.app.evidence;

type
  /// one improvement stage: a session, and its retry if it was not valid
  TStage = class
  protected
    fHarness, fMaterialized: TFileTree;
  public
    RunLabel: RawUtf8;
    /// the proposal left the harness as it was
    KeptBase: boolean;
    /// no valid proposal, so the current harness is used
    FellBack: boolean;
    /// the model session itself failed
    ExecutionFailed: boolean;
    Error: RawUtf8;
    /// why the harness was modified, according to the model
    Notes: RawUtf8;
    Usd: double;
    Attempts: integer;
    destructor Destroy; override;
    /// text given to the next stages
    function Decision: TDecision;
    /// the resulting harness
    property Harness: TFileTree
      read fHarness;
    /// the resulting harness, as executed
    property Materialized: TFileTree
      read fMaterialized;
  end;
  TStageObjArray = array of TStage;

  /// the output chosen between the final candidates
  TSelection = record
    Ok: boolean;
    /// the selector failed: Chosen is only the first candidate
    Fallback: boolean;
    /// there was a single candidate, so no session was needed
    Trivial: boolean;
    /// anonymous identifier, as seen by the selector
    ChosenID: RawUtf8;
    ChosenLabel: RawUtf8;
    /// owned by the TTaskResult
    Chosen: TRollout;
    Why: RawUtf8;
    /// labels in the order of their anonymous identifiers
    Labels: TRawUtf8DynArray;
    /// candidates without any usable output
    Dropped: TRawUtf8DynArray;
    Error: RawUtf8;
    /// cost of the selection and the reflection
    Usd: double;
    Experience: TExperience;
  end;

  /// result of one improvement mode for one task
  TModeResult = class
  public
    Mode: THarnessMode;
    Stages: TStageObjArray;
    /// all executions, the shared initial ones included
    Rollouts: TRolloutObjArray;
    Ledger: TLedger;
    /// how similar the final harnesses are, in parallel mode
    Similarity: variant;
    Selection: TSelection;
    Errors: TRawUtf8DynArray;
    /// optional evaluation, after TImprover.Judge
    Graded: boolean;
    Grade: TGrade;
    constructor Create(aMode: THarnessMode);
    destructor Destroy; override;
    function Stage(const aLabel: RawUtf8): TStage;
    function Rollout(const aLabel: RawUtf8): TRollout;
    /// true if everything was executed, and an output was selected
    function Ok: boolean;
    function ToVariant: variant;
  end;
  TModeResultObjArray = array of TModeResult;

  /// how an improvement ended
  // - tsResumed is a success where nothing had to be executed
  TTaskStatus = (
    tsOk,
    tsResumed,
    tsPartial,
    tsBaseFailed,
    tsException);

  /// result of the improvement of one task
  TTaskResult = class
  protected
    fOwned: TRolloutObjArray;
    fLock: TLightLock;
    procedure Own(aRollout: TRollout);
  public
    Task, Domain: RawUtf8;
    Status: TTaskStatus;
    Errors: TRawUtf8DynArray;
    Modes: TModeResultObjArray;
    /// total cost, previous executions and failures included
    Usd: double;
    /// cost of TImprover.Judge
    JudgeUsd: double;
    /// false if some costs are unknown
    Priced: boolean;
    destructor Destroy; override;
    function Succeeded: boolean;
    function ToVariant: variant;
  end;
  TTaskResultObjArray = array of TTaskResult;

  /// tasks to be executed in order, for one domain
  TTaskStream = record
    Domain: RawUtf8;
    Tasks: TRawUtf8DynArray;
  end;
  TTaskStreamDynArray = array of TTaskStream;

  /// TImprover.OnLog callback - may be called from several threads
  TOnImproverLog = procedure(const aText: RawUtf8) of object;

  /// improve the harness of some tasks
  TImprover = class(TSynPersistent)
  protected
    fFlows: IFlowRepository;
    fTrees: ITreeRepository;
    fBench: IWorkbench;
    fProposer, fSelector: IProposer;
    fCancel: ICancelToken;
    fK, fConcurrency, fDomainConcurrency, fAttempts: integer;
    fModes: THarnessModes;
    fSeed: Int64;
    fTag: RawUtf8;
    fMaxTaskUsd: double;
    fOnCheckScript: TOnCheckScript;
    fOnLog: TOnImproverLog;
    fOnStep: TOnFlowJournal;
    procedure Log(const aFmt: RawUtf8; const aArgs: array of const);
  public
    /// aSelector is aProposer if not supplied
    constructor Create(const aFlows: IFlowRepository;
      const aTrees: ITreeRepository; const aBench: IWorkbench;
      const aProposer: IProposer; const aSelector: IProposer = nil); reintroduce;
    /// improve one task - result is owned by the caller
    // - aLibraries are the experience of each mode: they are supplied to the
    // models, then updated - or nil to neither read nor write any experience
    function RunTask(const aTask: RawUtf8;
      const aLibraries: array of TExperienceLibrary): TTaskResult;
    /// improve several tasks of a domain, one after the other
    function RunDomain(const aStream: TTaskStream): TTaskResultObjArray;
    /// improve all tasks - to be freed by ObjArrayClear()
    function RunAll(const aStreams: TTaskStreamDynArray): TTaskResultObjArray;
    /// evaluate the selected outputs
    // - never done before the selection, and only for a successful one
    // - if the evaluation fails, Graded stays false: this is not a zero
    procedure Judge(aResult: TTaskResult);
    /// all tasks of the workbench, in their order of execution
    function Streams: TTaskStreamDynArray;
    /// prefix of the name of every flow of this execution
    function Space: RawUtf8;
    /// number of candidates or rounds - default 1
    property K: integer
      read fK write fK;
    /// default is both
    property Modes: THarnessModes
      read fModes write fModes;
    /// shuffle the tasks, or -1 (by default) for their regular order
    property Seed: Int64
      read fSeed write fSeed;
    /// optional suffix of the run names
    property Tag: RawUtf8
      read fTag write fTag;
    /// maximum sessions or executions at the same time for a task - default 2
    property Concurrency: integer
      read fConcurrency write fConcurrency;
    /// maximum domains at the same time - default 1
    property DomainConcurrency: integer
      read fDomainConcurrency write fDomainConcurrency;
    /// how many times a failed session is executed - default 2
    property Attempts: integer
      read fAttempts write fAttempts;
    /// budget of each task, all its executions included - 0 for no limit
    property MaxTaskUsd: double
      read fMaxTaskUsd write fMaxTaskUsd;
    property Cancel: ICancelToken
      read fCancel write fCancel;
    /// verify the syntax of the scripts of the proposals
    property OnCheckScript: TOnCheckScript
      read fOnCheckScript write fOnCheckScript;
    property OnLog: TOnImproverLog
      read fOnLog write fOnLog;
    /// called when an attempt of any step starts, and when it ends
    // - may be called from several threads
    property OnStep: TOnFlowJournal
      read fOnStep write fOnStep;
  end;

function ToText(aStatus: TTaskStatus): RawUtf8; overload;

/// 'A'..'Z', 'AA'..'AZ', 'BA'...
function AnonymousID(aIndex: PtrInt): RawUtf8;

/// deterministic order of some candidates, independent of their origin
procedure ShuffleCandidates(var aLabels: TRawUtf8DynArray;
  const aTask: RawUtf8; aMode: THarnessMode; aK: integer);

/// retrieve the identifier of a ```choice block
function ParseChoice(const aText: RawUtf8; out aChoice: RawUtf8): boolean;

/// order of execution of the tasks
// - aSeed < 0 is the domains with most tasks first, then alphabetical
procedure OrderStreams(var aStreams: TTaskStreamDynArray; aSeed: Int64);


implementation

const
  /// an invalid proposal is sent back once to the model
  STAGE_ATTEMPTS = 2;

function ToText(aStatus: TTaskStatus): RawUtf8;
const
  TXT: array[TTaskStatus] of RawUtf8 = (
    'ok', 'resumed', 'partial', 'base-failed', 'exception');
begin
  result := TXT[aStatus];
end;

function AnonymousID(aIndex: PtrInt): RawUtf8;
begin
  result := '';
  inc(aIndex);
  while aIndex > 0 do
  begin
    result := AnsiChar(ord('A') + (aIndex - 1) mod 26) + result;
    aIndex := (aIndex - 1) div 26;
  end;
end;

procedure ShuffleCandidates(var aLabels: TRawUtf8DynArray;
  const aTask: RawUtf8; aMode: THarnessMode; aK: integer);
var
  dig: TByteDynArray;
  hash: RawUtf8;
  seed: QWord;
  i: PtrInt;
begin
  hash := Sha1(FormatUtf8('%|%|%', [aTask, aK, ToText(aMode)]));
  SetLength(dig, 6);
  mormot.core.text.HexToBin(pointer(hash), pointer(dig), 6);
  seed := 0;
  for i := 0 to 5 do
    seed := (seed shl 8) or dig[i];
  QuickSortRawUtf8(aLabels, length(aLabels));
  SeededShuffle(aLabels, seed);
end;

function ParseChoice(const aText: RawUtf8; out aChoice: RawUtf8): boolean;
const
  MARK = '```choice';
var
  i, j, e: PtrInt;
begin
  result := true;
  i := 1;
  repeat
    i := PosEx(MARK, aText, i);
    if i = 0 then
      break;
    inc(i, length(MARK));
    j := i;
    while (j <= length(aText)) and
          (aText[j] <= ' ') do
      inc(j);
    e := j;
    while (e <= length(aText)) and
          (aText[e] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) do
      inc(e);
    aChoice := copy(aText, j, e - j);
    while (e <= length(aText)) and
          (aText[e] <= ' ') do
      inc(e);
    if (aChoice <> '') and
       (copy(aText, e, 3) = '```') then
      exit;
  until false;
  aChoice := '';
  result := false;
end;

function CompareStreams(const A, B: TTaskStream): integer;
begin
  result := length(B.Tasks) - length(A.Tasks);
  if result = 0 then
    result := StrComp(pointer(A.Domain), pointer(B.Domain));
end;

procedure OrderStreams(var aStreams: TTaskStreamDynArray; aSeed: Int64);
var
  names: TRawUtf8DynArray;
  tmp: TTaskStream;
  sorted: TTaskStreamDynArray;
  i, j: PtrInt;
begin
  SetLength(names, length(aStreams));
  for i := 0 to high(aStreams) do
  begin
    QuickSortRawUtf8(aStreams[i].Tasks, length(aStreams[i].Tasks));
    names[i] := aStreams[i].Domain;
    if aSeed >= 0 then
      SeededShuffle(aStreams[i].Tasks, FormatUtf8('%:%', [aSeed, names[i]]));
  end;
  if aSeed < 0 then
  begin
    for i := 1 to high(aStreams) do
      for j := i downto 1 do
        if CompareStreams(aStreams[j - 1], aStreams[j]) > 0 then
        begin
          tmp := aStreams[j];
          aStreams[j] := aStreams[j - 1];
          aStreams[j - 1] := tmp;
        end;
    exit;
  end;
  QuickSortRawUtf8(names, length(names));
  SeededShuffle(names, FormatUtf8('%:__domains__', [aSeed]));
  SetLength(sorted, length(aStreams));
  for i := 0 to high(names) do
    for j := 0 to high(aStreams) do
      if aStreams[j].Domain = names[i] then
        sorted[i] := aStreams[j];
  aStreams := sorted;
end;


type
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

  /// the evaluation of one output, as a flow step
  TJudgeStep = class
  public
    Bench: IWorkbench;
    Task: RawUtf8;
    Rollout: TRollout;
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
    fOwner: TImprover;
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
    constructor Create(aOwner: TImprover; aResult: TTaskResult);
    destructor Destroy; override;
    procedure Execute(const aLibraries: array of TExperienceLibrary);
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


{ TJudgeStep }

procedure TJudgeStep.Execute(aContext: TFlowContext);
var
  grade: TGrade;
begin
  FillCharFast(grade, SizeOf(grade), 0);
  grade.Priced := true;
  try
    Bench.Score(Task, Rollout, aContext.Cancel, grade);
  finally
    aContext.Usd := grade.Usd;
    aContext.Priced := grade.Priced;
    aContext.Session := grade.Session;
  end;
  if grade.Criteria <= 0 then
    EHarness.RaiseU('the judge returned no criteria');
  aContext.Output := _ObjFast([
    'passed', grade.Passed,
    'criteria', grade.Criteria]);
end;


{ TStage }

destructor TStage.Destroy;
begin
  fHarness.Free;
  fMaterialized.Free;
  inherited Destroy;
end;

function TStage.Decision: TDecision;
begin
  result.RunLabel := RunLabel;
  result.Notes := Notes;
  if result.Notes = '' then
    result.Notes := Error;
end;


{ TModeResult }

constructor TModeResult.Create(aMode: THarnessMode);
begin
  inherited Create;
  Mode := aMode;
end;

destructor TModeResult.Destroy;
begin
  ObjArrayClear(Stages);
  Ledger.Free;
  inherited Destroy;
end;

function TModeResult.Stage(const aLabel: RawUtf8): TStage;
var
  i: PtrInt;
begin
  for i := 0 to high(Stages) do
  begin
    result := Stages[i];
    if result.RunLabel = aLabel then
      exit;
  end;
  result := nil;
end;

function TModeResult.Rollout(const aLabel: RawUtf8): TRollout;
var
  i: PtrInt;
begin
  for i := 0 to high(Rollouts) do
  begin
    result := Rollouts[i];
    if result.RunLabel = aLabel then
      exit;
  end;
  result := nil;
end;

function TModeResult.Ok: boolean;
var
  i: PtrInt;
begin
  result := false;
  if (Errors <> nil) or
     not Selection.Ok then
    exit;
  for i := 0 to high(Stages) do
    if Stages[i].ExecutionFailed then
      exit;
  result := true;
end;

function TModeResult.ToVariant: variant;
var
  s, ids: variant;
  i: PtrInt;
  arr: TDocVariantData;
begin
  arr.InitFast(length(Stages), dvArray);
  for i := 0 to high(Stages) do
    with Stages[i] do
      arr.AddItem(_ObjFast([
        'label', RunLabel,
        'kept_base', KeptBase,
        'fell_back', FellBack,
        'execution_failed', ExecutionFailed,
        'attempts', Attempts,
        'usd', Usd,
        'notes', Notes,
        'error', Error]));
  ids := _ObjFast([]);
  for i := 0 to high(Selection.Labels) do
    _Safe(ids)^.AddValue(AnonymousID(i), RawUtf8ToVariant(Selection.Labels[i]));
  with Selection do
    s := _ObjFast([
      'ok', Ok,
      'chosen', ChosenLabel,
      'why', Why,
      'candidates', ids,
      'dropped', TextsToVariant(Dropped),
      'fallback', Fallback,
      'trivial', Trivial,
      'usd', Usd,
      'error', Error]);
  if Selection.Chosen <> nil then
    _Safe(s)^.AddValue('run', RawUtf8ToVariant(Selection.Chosen.RunID));
  if HasExperience(Selection.Experience) then
    with Selection.Experience do
      _Safe(s)^.AddValue('experience', _ObjFast([
        'cue', Cue,
        'lesson', Lesson,
        'evidence', Evidence,
        'confidence', Confidence,
        'edits', Edits]));
  result := _ObjFast([
    'mode', ToText(Mode),
    'ok', Ok,
    'stages', variant(arr),
    'selection', s,
    'errors', TextsToVariant(Errors)]);
  if Ledger <> nil then
    _Safe(result)^.AddValue('ledger', Ledger.ToVariant);
  if not VarIsEmptyOrNull(Similarity) then
    _Safe(result)^.AddValue('similarity', Similarity);
  if Graded then
    _Safe(result)^.AddValue('grade', _ObjFast([
      'passed', Grade.Passed,
      'criteria', Grade.Criteria]));
end;


{ TTaskResult }

destructor TTaskResult.Destroy;
begin
  ObjArrayClear(Modes);
  ObjArrayClear(fOwned);
  inherited Destroy;
end;

procedure TTaskResult.Own(aRollout: TRollout);
begin
  fLock.Lock;
  try
    ObjArrayAdd(fOwned, aRollout);
  finally
    fLock.UnLock;
  end;
end;

function TTaskResult.Succeeded: boolean;
begin
  result := Status in [tsOk, tsResumed];
end;

function TTaskResult.ToVariant: variant;
var
  arr: TDocVariantData;
  i: PtrInt;
begin
  arr.InitFast(length(Modes), dvArray);
  for i := 0 to high(Modes) do
    arr.AddItem(Modes[i].ToVariant);
  result := _ObjFast([
    'task', Task,
    'domain', Domain,
    'status', ToText(Status),
    'usd', Usd,
    'judge_usd', JudgeUsd,
    'priced', Priced,
    'modes', variant(arr),
    'errors', TextsToVariant(Errors)]);
end;


{ TTaskRun }

constructor TTaskRun.Create(aOwner: TImprover; aResult: TTaskResult);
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

procedure RaiseFirst(const aErrors: TRawUtf8DynArray);
var
  i: PtrInt;
begin
  for i := 0 to high(aErrors) do
    if aErrors[i] <> '' then
      EHarness.RaiseU(aErrors[i]);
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
          stage.fHarness := harness;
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
    if stage.fHarness = nil then
    begin
      stage.fHarness := fCurrent.Clone;
      stage.KeptBase := false;
      stage.FellBack := true;
      stage.Error := CodePointLeft(err, 400);
    end;
    stage.fMaterialized := surface.Materialize(stage.fHarness);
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


{ TImprover }

constructor TImprover.Create(const aFlows: IFlowRepository;
  const aTrees: ITreeRepository; const aBench: IWorkbench;
  const aProposer, aSelector: IProposer);
begin
  inherited Create;
  fFlows := aFlows;
  fTrees := aTrees;
  fBench := aBench;
  fProposer := aProposer;
  fSelector := aSelector;
  if fSelector = nil then
    fSelector := aProposer;
  fK := 1;
  fModes := [low(THarnessMode)..high(THarnessMode)];
  fSeed := -1;
  fConcurrency := 2;
  fDomainConcurrency := 1;
  fAttempts := 2;
end;

function TImprover.Space: RawUtf8;
begin
  result := RunNamespace(fBench, hmParallel, fK, fSeed, fTag);
end;

procedure TImprover.Log(const aFmt: RawUtf8; const aArgs: array of const);
begin
  if Assigned(fOnLog) then
    fOnLog(FormatUtf8(aFmt, aArgs));
end;

function TImprover.RunTask(const aTask: RawUtf8;
  const aLibraries: array of TExperienceLibrary): TTaskResult;
var
  run: TTaskRun;
begin
  if (fK < 1) or
     (fModes = []) then
    EHarness.RaiseUtf8('%.RunTask: K and Modes are required', [self]);
  result := TTaskResult.Create;
  try
    result.Task := aTask;
    result.Domain := fBench.DomainOf(aTask);
    run := TTaskRun.Create(self, result);
    try
      run.Execute(aLibraries);
    finally
      run.Free;
    end;
  except
    on E: Exception do
    begin
      result.Status := tsException;
      AddRawUtf8(result.Errors, FormatUtf8('%: %', [E, E.Message]));
    end;
  end;
  Log('[%] % %', [result.Domain, aTask, ToText(result.Status)]);
end;

function TImprover.RunDomain(const aStream: TTaskStream): TTaskResultObjArray;
var
  libs: array of TExperienceLibrary;
  i: PtrInt;
begin
  // the experience is computed again from the journal, so it always contains
  // the previous tasks of this stream, and nothing else
  result := nil;
  SetLength(libs, ord(high(THarnessMode)) + 1);
  try
    for i := 0 to high(libs) do
      libs[i] := TExperienceLibrary.Create(fBench.Surface, aStream.Domain);
    for i := 0 to high(aStream.Tasks) do
      ObjArrayAdd(result, RunTask(aStream.Tasks[i], libs));
  finally
    ObjArrayClear(libs);
  end;
end;

type
  TDomainRun = class
  public
    Owner: TImprover;
    Streams: TTaskStreamDynArray;
    Results: array of TTaskResultObjArray;
    procedure Run(aIndex: integer);
  end;

procedure TDomainRun.Run(aIndex: integer);
begin
  Results[aIndex] := Owner.RunDomain(Streams[aIndex]);
end;

function TImprover.RunAll(const aStreams: TTaskStreamDynArray): TTaskResultObjArray;
var
  run: TDomainRun;
  i, j: PtrInt;
begin
  result := nil;
  run := TDomainRun.Create;
  try
    run.Owner := self;
    run.Streams := aStreams;
    SetLength(run.Results, length(aStreams));
    RaiseFirst(ParallelRun(length(aStreams), fDomainConcurrency, run.Run));
    for i := 0 to high(run.Results) do
      for j := 0 to high(run.Results[i]) do
        ObjArrayAdd(result, run.Results[i][j]);
  finally
    run.Free;
  end;
end;

procedure TImprover.Judge(aResult: TTaskResult);
var
  flow: TFlow;
  step: TJudgeStep;
  mode: TModeResult;
  r: TFlowResult;
  score: RawUtf8;
  i: PtrInt;
begin
  score := fBench.ScoreIdentity(aResult.Task);
  if score = '' then
    exit;
  flow := TFlow.Create(fFlows, Join([RunNamespace(fBench, hmParallel, fK,
    fSeed, fTag), '/', aResult.Task, '/judge']), fCancel);
  try
    flow.OnJournal := fOnStep;
    for i := 0 to high(aResult.Modes) do
    begin
      mode := aResult.Modes[i];
      mode.Graded := false;
      if not mode.Selection.Ok then
        continue;
      step := TJudgeStep.Create;
      try
        step.Bench := fBench;
        step.Task := aResult.Task;
        step.Rollout := mode.Selection.Chosen;
        // another selected output will be evaluated again
        r := flow.TryStep(ToText(mode.Mode), Fingerprint([
          score, step.Rollout.RunID, step.Rollout.Trajectory,
          fTrees.SaveTree(step.Rollout.Files)]), step.Execute);
      finally
        step.Free;
      end;
      if r.State <> fsCompleted then
      begin
        Log('[%] % not graded: %', [aResult.Task, ToText(mode.Mode), r.Error]);
        continue;
      end;
      mode.Graded := true;
      mode.Grade.Passed := _Safe(r.Output)^.I['passed'];
      mode.Grade.Criteria := _Safe(r.Output)^.I['criteria'];
    end;
    aResult.JudgeUsd := flow.SpentUsd;
    aResult.Priced := aResult.Priced and
                      not flow.Unpriced;
  finally
    flow.Free;
  end;
end;

function TImprover.Streams: TTaskStreamDynArray;
var
  tasks: TRawUtf8DynArray;
  domain: RawUtf8;
  i, j, n: PtrInt;
begin
  result := nil;
  tasks := fBench.Tasks;
  for i := 0 to high(tasks) do
  begin
    domain := fBench.DomainOf(tasks[i]);
    n := -1;
    for j := 0 to high(result) do
      if result[j].Domain = domain then
        n := j;
    if n < 0 then
    begin
      n := length(result);
      SetLength(result, n + 1);
      result[n].Domain := domain;
    end;
    AddRawUtf8(result[n].Tasks, tasks[i]);
  end;
  OrderStreams(result, fSeed);
end;

end.
