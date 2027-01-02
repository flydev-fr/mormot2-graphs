/// a campaign which proposes a better prompt for one agent, from its own runs
// - part of the mormot2-graphs project
unit harness.app.campaign;

{
  *****************************************************************************

    The cases of a campaign are what one agent node was asked in some finished
    runs. Most of them are learnt from; the reserved ones are never shown to
    any model which proposes, chooses or learns.

    - each case to learn from goes through the improvement loop of
      harness.app.improve, as it is: executions with the present prompt, 3k
      sessions which propose and compose, 4k executions in all, then one
      output which is chosen blind. What a case taught is given to the next
    - the prompt which the last case adopted is the candidate. None is
      proposed if anything fell back on the way
    - each reserved case is then answered with the present prompt and with
      the candidate, and each answer is compared with the expected one. The
      candidate may be kept only if it gives more of them, and loses none

    Everything is on this computer, one call after the other. Every call of a
    model is charged before it is made, to the budget of the campaign and to
    the share of its case.

    - harness.app.campaign.session: a session with no tool, and the budget
    - harness.app.campaign.store: the journal and the files, in memory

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
  mormot.core.variants,
  mormot.ai.llm.types,
  mormot.ai.llm,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.surface,
  harness.dom.bench,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.app.evidence,
  harness.app.improve.result,
  harness.app.improve,
  harness.app.campaign.store,
  harness.app.campaign.session,
  harness.app.graph.workbench;

const
  /// how many proposals of each sort, and how many compositions, a case has
  // - two, so that an output is chosen between several, by who does not know
  // where each comes from
  CAMPAIGN_K = 2;

  /// the most calls one case to learn from may make
  // - 4k executions, 3k sessions which may each be asked once more, the
  // selection and what it teaches
  CAMPAIGN_TASK_CALLS = 4 * CAMPAIGN_K + 2 * 3 * CAMPAIGN_K + 2;

  /// the calls of a reserved case: the present prompt, then the candidate
  CAMPAIGN_HOLDOUT_CALLS = 2;

type
  /// one campaign over the cases of two workbenches
  // - the workbenches charge Budget before each of their calls, as the
  // sessions of the campaign do
  TCampaign = class
  protected
    fClient: ILlmClient;
    fModel, fReason: RawUtf8;
    fAll, fBudget: ICampaignBudget;
    fTask: TCampaignTaskBudget;
    fCancel: ICancelToken;
    function Stopped: boolean;
    /// why nothing is proposed: stopped, out of calls, or aOtherwise
    function WhyNot(const aOtherwise: RawUtf8): RawUtf8;
    /// the harness which the last case adopted - nil if anything fell back
    function Improve(const aTrain: IWorkbench;
      const aTasks: TRawUtf8DynArray): TFileTree;
    /// answer a reserved case: false if it could not be answered
    function Answer(const aBench: IWorkbench; const aTask, aExpected: RawUtf8;
      aHarness: TFileTree; var aMs: Int64; out aExact: boolean): boolean;
  public
    /// aModel is the model of this computer which proposes, chooses and learns
    // - aBudget counts the calls of the whole campaign; aCancel may be nil
    constructor Create(const aClient: ILlmClient; const aModel: RawUtf8;
      const aBudget: ICampaignBudget; const aCancel: ICancelToken);
    /// improve over the cases of aTrain, then compare over the ones of aHoldout
    // - aExpected is an object: the exact answer of each case of aHoldout
    // - returns the report: systemPrompt, baselinePrompt, eligible, fallback,
    // calls, baselineWins, candidateWins, regressions, baselineMs,
    // candidateMs and reason
    // - "fallback" is true when no candidate came out of the improvement:
    // systemPrompt is then void
    // - no request, no expected answer and no failure as it was said is ever
    // in the report
    function Run(const aTrain, aHoldout: IWorkbench;
      const aExpected: variant): variant;
    /// what the workbenches of this campaign have to charge
    // - refuses any call out of a case, and over the share of a case
    property Budget: ICampaignBudget
      read fBudget;
  end;

/// the calls which some cases need when no session is asked again
function CampaignCallsNeeded(aTrain, aHoldout: integer): integer;

/// run a campaign over stored cases, with the model of this computer
// - aCases is an array of private cases, as IImprovementStore gives them:
// all of one version of one agent and of one domain, some reserved ones with
// their expected answer, and some others
// - what is expected of a case to learn from is never given to anyone
// - raise EGraph if the cases are not the ones of a campaign; returns the
// report of TCampaign.Run otherwise, also when nothing is proposed
function RunCampaign(const aCases: variant; const aClient: ILlmClient;
  const aBudget: ICampaignBudget; const aCancel: ICancelToken): variant;


implementation

const
  // all that a report ever says of what happened
  REASON_BETTER: RawUtf8 =
    'The candidate gave more of the expected answers of the reserved cases, ' +
    'and lost none.';
  REASON_NOT_BETTER: RawUtf8 =
    'The candidate gave no more of the expected answers of the reserved ' +
    'cases than the present prompt.';
  REASON_LOST: RawUtf8 =
    'The candidate lost a reserved case which the present prompt answers ' +
    'as expected.';
  REASON_SAME: RawUtf8 =
    'The improvement kept the present prompt.';
  REASON_FALLBACK: RawUtf8 =
    'The improvement did not complete for every case: no candidate is ' +
    'proposed.';
  REASON_PARTIAL: RawUtf8 =
    'A reserved case could not be answered: the candidate is not compared.';
  REASON_SMALL: RawUtf8 =
    'The calls which are allowed are too few for these cases.';
  REASON_SPENT: RawUtf8 =
    'The calls which were allowed are spent.';
  REASON_STOPPED: RawUtf8 =
    'The campaign was stopped.';

function CampaignCallsNeeded(aTrain, aHoldout: integer): integer;
begin
  result := aTrain * (4 * CAMPAIGN_K + 3 * CAMPAIGN_K + 2) +
            aHoldout * CAMPAIGN_HOLDOUT_CALLS;
end;


{ TCampaign }

constructor TCampaign.Create(const aClient: ILlmClient; const aModel: RawUtf8;
  const aBudget: ICampaignBudget; const aCancel: ICancelToken);
begin
  inherited Create;
  if aClient = nil then
    EGraph.RaiseU('A campaign needs a model of this computer');
  fClient := aClient;
  fModel := aModel;
  fAll := aBudget;
  fTask := TCampaignTaskBudget.Create(aBudget);
  fBudget := fTask;
  fCancel := aCancel;
end;

function TCampaign.Stopped: boolean;
begin
  result := (fCancel <> nil) and
            fCancel.Cancelled;
end;

function TCampaign.WhyNot(const aOtherwise: RawUtf8): RawUtf8;
begin
  if Stopped then
    result := REASON_STOPPED
  else if fAll.Calls >= fAll.Limit then
    result := REASON_SPENT
  else
    result := aOtherwise;
end;

function CompleteEvidence(aMode: TModeResult): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (length(aMode.Rollouts) <> 4 * CAMPAIGN_K) or
     (length(aMode.Ledger.Sessions) <> 3 * CAMPAIGN_K) or
     (aMode.Selection.Dropped <> nil) then
    exit;
  for i := 0 to high(aMode.Rollouts) do
    if not aMode.Rollouts[i].Ok or
       not aMode.Rollouts[i].Delivered then
      exit;
  result := true;
end;

function TCampaign.Improve(const aTrain: IWorkbench;
  const aTasks: TRawUtf8DynArray): TFileTree;
var
  flows: IFlowRepository;
  trees: ITreeRepository;
  session: IProposer;
  imp: TImprover;
  libs: array of TExperienceLibrary;
  done: TTaskResultObjArray;
  one: TTaskResult;
  mode: TModeResult;
  stage: TStage;
  i, j: PtrInt;
begin
  fReason := REASON_FALLBACK;
  result := nil;
  done := nil;
  stage := nil;
  // its own journal and files: nothing is resumed, nothing is kept
  flows := TCampaignFlows.Create;
  trees := TCampaignTrees.Create;
  session := TCampaignSession.Create(fClient, fModel,
    aTrain.Surface.AlwaysOn[0], fBudget);
  SetLength(libs, ord(high(THarnessMode)) + 1);
  imp := TImprover.Create(flows, trees, aTrain, session);
  try
    // what a case taught, for the next ones
    libs[ord(hmParallel)] := TExperienceLibrary.Create(aTrain.Surface,
      aTrain.DomainOf(aTasks[0]));
    imp.K := CAMPAIGN_K;
    imp.Modes := [hmParallel];
    // one call at a time, and no call is made twice by itself
    imp.Concurrency := 1;
    imp.DomainConcurrency := 1;
    imp.Attempts := 1;
    imp.Cancel := fCancel;
    for i := 0 to high(aTasks) do
    begin
      stage := nil;
      if Stopped then
        break;
      fTask.NextTask(CAMPAIGN_TASK_CALLS);
      one := imp.RunTask(aTasks[i], libs);
      ObjArrayAdd(done, one);
      // fail closed: a session which failed, an execution which is missing
      // or a selector which did not choose, and nothing is proposed
      if length(one.Modes) <> 1 then
        break;
      mode := one.Modes[0];
      if not CompleteEvidence(mode) then
      begin
        fReason := 'At least one learning run did not deliver an answer.';
        break;
      end;
      if mode.Selection.Fallback or not mode.Selection.Ok then
      begin
        fReason := 'The selector did not return a valid choice.';
        break;
      end;
      for j := 0 to high(mode.Stages) do
        if mode.Stages[j].FellBack then
        begin
          fReason := 'A proposal could not be applied to the system prompt.';
          exit;
        end;
      if not one.Succeeded or not mode.Ok then
        break;
      stage := mode.Stage(mode.Selection.ChosenLabel);
      if (stage = nil) or
         stage.FellBack or
         (stage.Materialized = nil) then
      begin
        stage := nil;
        break;
      end;
    end;
    if stage <> nil then
      result := stage.Materialized.Clone;
  finally
    fTask.NextTask(0);
    imp.Free;
    ObjArrayClear(done);
    ObjArrayClear(libs);
  end;
end;

function TCampaign.Answer(const aBench: IWorkbench;
  const aTask, aExpected: RawUtf8; aHarness: TFileTree; var aMs: Int64;
  out aExact: boolean): boolean;
var
  run: TRollout;
  start: Int64;
begin
  aExact := false;
  run := TRollout.Create('reserved', aTask);
  start := GetTickCount64;
  try
    try
      aBench.Execute(aTask, aHarness, run, fCancel);
      result := run.Delivered;
      // the exact judge: the answer is the expected one, or it is not
      aExact := run.Delivered and
                (Judged(run.DeliverableText) = Judged(aExpected));
    except
      // why is never told: what a failure says may hold what the case is
      on Exception do
        result := false;
    end;
  finally
    inc(aMs, GetTickCount64 - start);
    run.Free;
  end;
end;

function TCampaign.Run(const aTrain, aHoldout: IWorkbench;
  const aExpected: variant): variant;
var
  tasks, held: TRawUtf8DynArray;
  expected: PDocVariantData;
  surface: TSurface;
  sources, editable, base, candidate: TFileTree;
  baseline, prompt, reason, want: RawUtf8;
  eligible, fallback, whole, b, c: boolean;
  bw, cw, lost: integer;
  bms, cms: Int64;
  i: PtrInt;
begin
  if (aTrain = nil) or
     (aHoldout = nil) then
    EGraph.RaiseU('A campaign needs cases to learn from and reserved cases');
  tasks := aTrain.Tasks;
  held := aHoldout.Tasks;
  if tasks = nil then
    EGraph.RaiseU('A campaign needs cases to learn from');
  if held = nil then
    EGraph.RaiseU('A campaign needs reserved cases');
  expected := _Safe(aExpected);
  for i := 0 to high(held) do
    if FindRawUtf8(tasks, held[i]) >= 0 then
      EGraph.RaiseUtf8('Case % is reserved: it can not be learnt from',
        [held[i]])
    else if TrimU(expected^.U[held[i]]) = '' then
      EGraph.RaiseUtf8('Reserved case % has no expected answer', [held[i]]);
  surface := aTrain.Surface;
  eligible := false;
  fallback := true;
  bw := 0;
  cw := 0;
  lost := 0;
  bms := 0;
  cms := 0;
  base := nil;
  candidate := nil;
  sources := TFileTree.Create;
  try
    // the present prompt, as the improvement executes it
    aTrain.BaseHarness(sources);
    editable := surface.Extract(sources);
    try
      base := surface.Materialize(editable);
    finally
      editable.Free;
    end;
    baseline := CampaignPrompt(base);
    if Stopped then
      reason := REASON_STOPPED
    else if CampaignCallsNeeded(length(tasks), length(held)) >
              fAll.Limit - fAll.Calls then
      // nobody is called for a campaign which can not end
      reason := REASON_SMALL
    else
    begin
      candidate := Improve(aTrain, tasks);
      if candidate = nil then
        reason := WhyNot(fReason)
      else
      begin
        fallback := false;
        prompt := CampaignPrompt(candidate);
        if TrimU(prompt) = TrimU(baseline) then
          reason := REASON_SAME
        else
        begin
          // the reserved cases: never seen by who proposed, chose or learnt
          whole := true;
          for i := 0 to high(held) do
          begin
            b := false;
            c := false;
            want := expected^.U[held[i]];
            whole := not Stopped;
            if whole then
            begin
              fTask.NextTask(CAMPAIGN_HOLDOUT_CALLS);
              whole := Answer(aHoldout, held[i], want, base, bms, b) and
                       Answer(aHoldout, held[i], want, candidate, cms, c);
            end;
            if not whole then
              break;
            if b then
              inc(bw);
            if c then
              inc(cw);
            if b and
               not c then
              inc(lost);
          end;
          if not whole then
            reason := WhyNot(REASON_PARTIAL)
          else if lost > 0 then
            reason := REASON_LOST
          else if cw <= bw then
            reason := REASON_NOT_BETTER
          else
          begin
            eligible := true;
            reason := REASON_BETTER;
          end;
        end;
      end;
    end;
    result := _ObjFast([
      'systemPrompt', prompt,
      'baselinePrompt', baseline,
      'eligible', eligible,
      'fallback', fallback,
      'calls', fAll.Calls,
      'baselineWins', bw,
      'candidateWins', cw,
      'regressions', lost,
      'baselineMs', bms,
      'candidateMs', cms,
      'reason', reason]);
  finally
    fTask.NextTask(0);
    candidate.Free;
    base.Free;
    sources.Free;
  end;
end;


function RunCampaign(const aCases: variant; const aClient: ILlmClient;
  const aBudget: ICampaignBudget; const aCancel: ICancelToken): variant;
var
  cases, first, one: PDocVariantData;
  train, held, expected, kept: TDocVariantData;
  seen: TRawUtf8DynArray;
  task: RawUtf8;
  campaign: TCampaign;
  trainBench, heldBench: IWorkbench;
  i, j: PtrInt;
begin
  if aClient = nil then
    EGraph.RaiseU('A campaign needs a model of this computer');
  if aBudget = nil then
    EGraph.RaiseU('A campaign needs a budget of calls');
  cases := _Safe(aCases);
  if not cases^.IsArray or
     (cases^.Count = 0) then
    EGraph.RaiseU('A campaign needs cases');
  seen := nil;
  first := nil;
  train.InitFast(dvArray);
  held.InitFast(dvArray);
  expected.InitFast(dvObject);
  for i := 0 to cases^.Count - 1 do
  begin
    one := _Safe(cases^.Values[i]);
    if not one^.IsObject or
       (one^.I['id'] <= 0) then
      EGraph.RaiseU('A case of a campaign has no number');
    task := Int64ToUtf8(one^.I['id']);
    if FindRawUtf8(seen, task) >= 0 then
      EGraph.RaiseUtf8('Case % is twice in the campaign', [task]);
    AddRawUtf8(seen, task);
    if first = nil then
      first := one
    else if (one^.U['agent'] <> first^.U['agent']) or
            (one^.I['version'] <> first^.I['version']) or
            (one^.U['domain'] <> first^.U['domain']) then
      EGraph.RaiseU('The cases of a campaign are of one version of one ' +
        'agent, and of one domain');
    if TrimU(one^.U['prompt']) = '' then
      EGraph.RaiseUtf8('Case % has no request', [task]);
    if one^.B['holdout'] then
    begin
      if TrimU(one^.U['expected']) = '' then
        EGraph.RaiseUtf8('Reserved case % has no expected answer', [task]);
      held.AddItem(cases^.Values[i]);
      expected.AddValue(task, one^.Value['expected']);
      continue;
    end;
    // what is expected of a case to learn from is given to nobody: it could
    // only reach a model which proposes
    kept.InitFast(dvObject);
    for j := 0 to one^.Count - 1 do
      if one^.Names[j] <> 'expected' then
        kept.AddValue(one^.Names[j], one^.Values[j]);
    train.AddItem(variant(kept));
    kept.Clear;
  end;
  if train.Count = 0 then
    EGraph.RaiseU('A campaign needs cases to learn from');
  if held.Count = 0 then
    EGraph.RaiseU('A campaign needs reserved cases');
  campaign := TCampaign.Create(aClient, first^.O['definition']^.U['model'],
    aBudget, aCancel);
  try
    // two workbenches: the one which is improved never has a reserved case
    trainBench := TGraphWorkbench.Create(variant(train), aClient,
      campaign.Budget, true);
    heldBench := TGraphWorkbench.Create(variant(held), aClient,
      campaign.Budget);
    result := campaign.Run(trainBench, heldBench, variant(expected));
  finally
    trainBench := nil;
    heldBench := nil;
    campaign.Free;
  end;
end;

end.
