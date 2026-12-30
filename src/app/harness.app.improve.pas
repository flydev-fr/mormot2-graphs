/// improvement of an agent harness from its executions
// - part of the harness2-pascal project
unit harness.app.improve;

{
  *****************************************************************************

    Task-level recursion from the Harness2 reference: some executions with the
    initial harness, then 3k improvement sessions and their executions, either
    in parallel or in sequence. One output is then blindly selected, and what
    was learnt is supplied to the next tasks of the same domain.

    - TImprover: the tasks of a workbench, their domains, and their evaluation
    - harness.app.improve.task: the improvement of one task
    - harness.app.improve.result: what it gives

    Everything is a step of a TFlow: an interrupted improvement restarts where
    it was, and only what depends on modified inputs is executed again.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.text,
  harness.dom.surface,
  harness.dom.bench,
  harness.app.flow,
  harness.app.evidence,
  harness.app.improve.result,
  harness.app.improve.task;

type
  /// tasks to be executed in order, for one domain
  TTaskStream = record
    Domain: RawUtf8;
    Tasks: TRawUtf8DynArray;
  end;
  TTaskStreamDynArray = array of TTaskStream;

  /// improve the harness of some tasks
  TImprover = class(TImproverAbstract)
  protected
    fDomainConcurrency: integer;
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

/// order of execution of the tasks
// - aSeed < 0 is the domains with most tasks first, then alphabetical
procedure OrderStreams(var aStreams: TTaskStreamDynArray; aSeed: Int64);


implementation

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
  /// the evaluation of one output, as a flow step
  TJudgeStep = class
  public
    Bench: IWorkbench;
    Task: RawUtf8;
    Rollout: TRollout;
    procedure Execute(aContext: TFlowContext);
  end;

  TDomainRun = class
  public
    Owner: TImprover;
    Streams: TTaskStreamDynArray;
    Results: array of TTaskResultObjArray;
    procedure Run(aIndex: integer);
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
