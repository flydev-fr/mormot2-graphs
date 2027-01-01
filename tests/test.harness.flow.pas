/// regression tests for harness.app.flow and harness.app.stage
unit test.harness.flow;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.data,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.orm.core,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.bench,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.graph.value,
  harness.app.tools,
  harness.app.session,
  harness.app.agent.factory,
  harness.app.flow,
  harness.app.stage,
  harness.app.native,
  harness.infra.store.orm,
  test.harness.agent,
  test.harness.native;

type
  TTestFlow = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fExecuted: integer;
    fRunning, fMaxRunning: integer;
    fSafe: TLightLock;
    fSeen: RawUtf8;
    fCancel: ICancelToken;
    fStage: TAgentStage;
    fDef: TAgentStageDef;
    fTree: RawUtf8;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure OnDouble(aContext: TFlowContext);
    procedure OnFailTwice(aContext: TFlowContext);
    procedure OnFailOdd(aContext: TFlowContext);
    procedure OnSlow(aContext: TFlowContext);
    procedure OnCancel(aContext: TFlowContext);
    procedure OnNested(aContext: TFlowContext);
    procedure OnSameKey(aContext: TFlowContext);
    procedure OnAgent(aContext: TFlowContext);
    procedure OnHarness(aContext: TFlowContext);
    procedure OnFailKind(aContext: TFlowContext);
    procedure OnFailGraph(aContext: TFlowContext);
    procedure OnFailThenCancel(aContext: TFlowContext);
    function StepCount(aFlow: TFlow): integer;
  published
    procedure Resume;
    procedure RetryWithFeedback;
    procedure ParallelIsBounded;
    procedure ParallelIsolatesFailures;
    procedure Interrupted;
    procedure Budget;
    procedure Cancellation;
    procedure FailureKinds;
    procedure Nesting;
    procedure AgentSteps;
    procedure ParallelHarness;
    procedure AgentHarnessParity;
    procedure AgentHarnessIsolation;
    procedure AgentHarnessPolicy;
    procedure AgentHarnessFingerprint;
    procedure Ranking;
    procedure Fingerprints;
  end;

implementation

{ TTestFlow }

procedure TTestFlow.MethodSetup;
begin
  fDb := THarnessDatabase.Create('');
  fCancel := TCancelToken.Create;
  fExecuted := 0;
  fRunning := 0;
  fMaxRunning := 0;
  fSeen := '';
end;

procedure TTestFlow.MethodCleanUp;
begin
  FreeAndNil(fDb);
  fCancel := nil;
end;

procedure TTestFlow.OnDouble(aContext: TFlowContext);
begin
  inc(fExecuted);
  aContext.Output := _ObjFast(['key', aContext.Key, 'n', 2]);
  aContext.Usd := 0.5;
end;

procedure TTestFlow.OnFailTwice(aContext: TFlowContext);
begin
  inc(fExecuted);
  Append(fSeen, ['[', aContext.PreviousError, ']']);
  aContext.Usd := 1;
  if aContext.Attempt < 3 then
    EFlow.RaiseUtf8('bad %', [aContext.Attempt]);
  aContext.Output := 'good';
end;

procedure TTestFlow.OnFailOdd(aContext: TFlowContext);
begin
  if odd(aContext.Index) then
    EFlow.RaiseUtf8('odd %', [aContext.Index]);
  aContext.Output := aContext.Index;
end;

procedure TTestFlow.OnSlow(aContext: TFlowContext);
begin
  fSafe.Lock;
  inc(fRunning);
  if fRunning > fMaxRunning then
    fMaxRunning := fRunning;
  fSafe.UnLock;
  SleepHiRes(20);
  fSafe.Lock;
  dec(fRunning);
  fSafe.UnLock;
  aContext.Output := aContext.Index;
end;

procedure TTestFlow.OnCancel(aContext: TFlowContext);
begin
  inc(fExecuted);
  aContext.Cancel.Cancel;
end;

procedure TTestFlow.OnNested(aContext: TFlowContext);
var
  steps: TFlowStepDynArray;
  r: TFlowResultDynArray;
  i: PtrInt;
begin
  SetLength(steps, 3);
  for i := 0 to 2 do
    steps[i] := FlowStep(FormatUtf8('%/%', [aContext.Key, i]), '', OnSlow);
  r := aContext.Flow.Parallel(steps, 3);
  for i := 0 to 2 do
    if r[i].State <> fsCompleted then
      EFlow.RaiseUtf8('nested %', [i]);
end;

procedure TTestFlow.OnSameKey(aContext: TFlowContext);
begin
  aContext.Flow.Step(aContext.Key, '', OnDouble);
end;

function TTestFlow.StepCount(aFlow: TFlow): integer;
var
  s: TOrmFlowStepObjArray;
begin
  s := fDb.Flows.Steps(aFlow.ID);
  result := length(s);
  ObjArrayClear(s);
end;

procedure TTestFlow.Resume;
var
  f: TFlow;
  r: TFlowResult;
  fn: TFileName;
begin
  fn := TemporaryFileName;
  FreeAndNil(fDb);
  fDb := THarnessDatabase.Create(fn);
  try
    f := TFlow.Create(fDb.Flows, 'one');
    try
      r := f.TryStep('a', 'v1', OnDouble);
      Check(r.State = fsCompleted);
      Check(not r.Resumed);
      CheckEqual(_Safe(r.Output)^.I['n'], 2);
    finally
      f.Free;
    end;
    // as if the program was started again
    FreeAndNil(fDb);
    fDb := THarnessDatabase.Create(fn);
    f := TFlow.Create(fDb.Flows, 'one');
    try
      CheckSame(f.SpentUsd, 0.5);
      r := f.TryStep('a', 'v1', OnDouble);
      Check(r.Resumed);
      Check(r.State = fsCompleted);
      CheckEqual(_Safe(r.Output)^.U['key'], 'a');
      CheckEqual(fExecuted, 1);
      r := f.TryStep('a', 'v2', OnDouble);
      Check(not r.Resumed, 'inputs changed');
      CheckEqual(fExecuted, 2);
      CheckEqual(StepCount(f), 2);
    finally
      f.Free;
    end;
    f := TFlow.Create(fDb.Flows, 'two');
    try
      Check(not f.TryStep('a', 'v1', OnDouble).Resumed, 'another flow');
    finally
      f.Free;
    end;
  finally
    FreeAndNil(fDb);
    DeleteFile(fn);
  end;
end;

procedure TTestFlow.RetryWithFeedback;
var
  f: TFlow;
  r: TFlowResult;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  try
    r := f.TryStep('a', '', OnFailTwice, 2);
    Check(r.State = fsFailed);
    CheckEqual(r.Error, 'bad 2');
    CheckEqual(fSeen, '[][bad 1]');
    CheckSame(f.SpentUsd, 2, DOUBLE_SAME, 'failures have a cost');
    fSeen := '';
    CheckEqual(VariantToUtf8(f.Step('a', '', OnFailTwice, 3)), 'good');
    CheckEqual(fSeen, '[][bad 1][bad 2]');
    CheckEqual(StepCount(f), 5, 'every attempt is journaled');
    try
      f.Step('b', '', OnFailTwice);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(PosEx('bad 1', StringToUtf8(E.Message)) > 0);
    end;
  finally
    f.Free;
  end;
end;

procedure TTestFlow.ParallelIsBounded;
var
  f: TFlow;
  s: TFlowStepDynArray;
  r: TFlowResultDynArray;
  i: PtrInt;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  try
    SetLength(s, 12);
    for i := 0 to high(s) do
      s[i] := FlowStep(FormatUtf8('s%', [i]), '', OnSlow);
    r := f.Parallel(s, 4);
    CheckEqual(length(r), 12);
    for i := 0 to high(r) do
    begin
      Check(r[i].State = fsCompleted);
      CheckEqual(VariantToUtf8(r[i].Output), UInt32ToUtf8(i), 'same order');
    end;
    CheckEqual(fMaxRunning, 4);
    r := f.Parallel(s, 4);
    for i := 0 to high(r) do
      Check(r[i].Resumed);
    CheckEqual(length(f.Parallel(nil, 4)), 0);
    s[1].Key := 's0';
    try
      f.Parallel(s, 4);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EFlow);
    end;
  finally
    f.Free;
  end;
end;

procedure TTestFlow.ParallelIsolatesFailures;
var
  f: TFlow;
  s: TFlowStepDynArray;
  r: TFlowResultDynArray;
  i: PtrInt;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  try
    SetLength(s, 6);
    for i := 0 to high(s) do
      s[i] := FlowStep(FormatUtf8('s%', [i]), '', OnFailOdd);
    r := f.Parallel(s, 3);
    for i := 0 to high(r) do
      if odd(i) then
      begin
        Check(r[i].State = fsFailed);
        CheckEqual(r[i].Error, FormatUtf8('odd %', [i]));
      end
      else
        Check(r[i].State = fsCompleted);
  finally
    f.Free;
  end;
end;

procedure TTestFlow.Interrupted;
var
  f: TFlow;
  rec: TOrmFlowStep;
  s: TOrmFlowStepObjArray;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  rec := TOrmFlowStep.Create;
  try
    // as left by a process killed during its execution
    rec.Flow := f.ID;
    rec.Key := 'a';
    rec.State := fsRunning;
    fDb.Flows.Save(rec);
  finally
    rec.Free;
    f.Free;
  end;
  f := TFlow.Create(fDb.Flows, 'x');
  try
    Check(not f.TryStep('a', '', OnDouble).Resumed);
    s := fDb.Flows.Steps(f.ID);
    CheckEqual(length(s), 2);
    Check(s[0].State = fsInterrupted);
    Check(s[1].State = fsCompleted);
    ObjArrayClear(s);
  finally
    f.Free;
  end;
end;

procedure TTestFlow.Budget;
var
  f: TFlow;
  r: TFlowResult;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  try
    f.MaxUsd := 1;
    Check(f.TryStep('a', '', OnDouble).State = fsCompleted);
    Check(f.TryStep('b', '', OnDouble).State = fsCompleted);
    r := f.TryStep('c', '', OnDouble);
    Check(r.State = fsSkipped);
    CheckEqual(r.Error, 'budget exhausted');
    f.MaxUsd := 1.0000000000000002;
    CheckSame(f.LeftUsd, 0, 1e-20);
    Check(f.TryStep('a', '', OnDouble).Resumed, 'finished steps are free');
    CheckEqual(fExecuted, 2);
    CheckEqual(StepCount(f), 2);
  finally
    f.Free;
  end;
  f := TFlow.Create(fDb.Flows, 'x');
  try
    f.MaxUsd := 1;
    Check(f.TryStep('c', '', OnDouble).State = fsSkipped,
      'previous executions are included');
  finally
    f.Free;
  end;
end;

procedure TTestFlow.Cancellation;
var
  f: TFlow;
begin
  f := TFlow.Create(fDb.Flows, 'x', fCancel);
  try
    Check(f.TryStep('a', '', OnCancel).State = fsCompleted);
    Check(f.TryStep('b', '', OnCancel).State = fsSkipped);
    CheckEqual(fExecuted, 1);
  finally
    f.Free;
  end;
end;

procedure TTestFlow.OnFailKind(aContext: TFlowContext);
begin
  inc(fExecuted);
  Append(fSeen, ['[', aContext.PreviousErrorKind, ' ',
    aContext.PreviousErrorStatus, ']']);
  // said before it is known whether the step fails
  aContext.ErrorKind := 'status';
  aContext.ErrorStatus := 500 + aContext.Attempt;
  if aContext.Attempt < 3 then
    EFlow.RaiseUtf8('bad %', [aContext.Attempt]);
  aContext.Output := 'good';
end;

procedure TTestFlow.OnFailGraph(aContext: TFlowContext);
begin
  EGraphFailure.RaiseKind('tool', 7, 'tool %', [aContext.Attempt]);
end;

procedure TTestFlow.OnFailThenCancel(aContext: TFlowContext);
begin
  inc(fExecuted);
  aContext.ErrorKind := 'network';
  aContext.Cancel.Cancel;
  EFlow.RaiseU('down');
end;

procedure TTestFlow.FailureKinds;
var
  f: TFlow;
  r: TFlowResult;
  rec: TOrmFlowStep;
  s: TOrmFlowStepObjArray;
  fn: TFileName;
  n: integer;
begin
  fn := TemporaryFileName;
  FreeAndNil(fDb);
  fDb := THarnessDatabase.Create(fn);
  try
    f := TFlow.Create(fDb.Flows, 'k', fCancel);
    try
      // the last attempt is the one which is told, and each one knows the
      // one before it
      r := f.TryStep('a', '', OnFailKind, 2);
      Check(r.State = fsFailed);
      CheckEqual(r.Error, 'bad 2');
      CheckEqual(r.ErrorKind, 'status');
      CheckEqual(r.ErrorStatus, 502);
      CheckEqual(fSeen, '[ 0][status 501]');
      // a failure which says nothing of its sort has none
      r := f.TryStep('b', '', OnFailTwice);
      Check(r.State = fsFailed);
      CheckEqual(r.ErrorKind, '');
      CheckEqual(r.ErrorStatus, 0);
      // a failure of a node says it by itself
      r := f.TryStep('c', '', OnFailGraph);
      Check(r.State = fsFailed);
      CheckEqual(r.Error, 'tool 1');
      CheckEqual(r.ErrorKind, 'tool');
      CheckEqual(r.ErrorStatus, 7);
      // as written before the sort of a failure was kept
      rec := TOrmFlowStep.Create;
      try
        rec.Flow := f.ID;
        rec.Key := 'old';
        rec.State := fsFailed;
        rec.Error := 'before';
        fDb.Flows.Save(rec);
      finally
        rec.Free;
      end;
    finally
      f.Free;
    end;
    // as if the program was started again: the journal still says it
    FreeAndNil(fDb);
    fDb := THarnessDatabase.Create(fn);
    f := TFlow.Create(fDb.Flows, 'k', fCancel);
    try
      s := fDb.Flows.Steps(f.ID);
      CheckEqual(length(s), 5);
      if length(s) = 5 then
      begin
        Check(s[0].State = fsFailed);
        CheckEqual(s[0].ErrorKind, 'status');
        CheckEqual(s[0].ErrorStatus, 501);
        CheckEqual(s[1].ErrorKind, 'status');
        CheckEqual(s[1].ErrorStatus, 502);
        CheckEqual(s[2].Error, 'bad 1');
        CheckEqual(s[2].ErrorKind, '');
        CheckEqual(s[2].ErrorStatus, 0);
        CheckEqual(s[3].ErrorKind, 'tool');
        CheckEqual(s[3].ErrorStatus, 7);
        Check(s[4].State = fsFailed);
        CheckEqual(s[4].Error, 'before');
        CheckEqual(s[4].ErrorKind, '');
        CheckEqual(s[4].ErrorStatus, 0);
      end;
      ObjArrayClear(s);
      // a step which completes keeps nothing of what it said, nor of the
      // attempts before
      fSeen := '';
      r := f.TryStep('a', '', OnFailKind, 3);
      Check(r.State = fsCompleted);
      CheckEqual(r.ErrorKind, '');
      CheckEqual(r.ErrorStatus, 0);
      CheckEqual(fSeen, '[ 0][status 501][status 502]');
      s := fDb.Flows.Steps(f.ID);
      CheckEqual(length(s), 8);
      if length(s) = 8 then
      begin
        Check(s[7].State = fsCompleted);
        CheckEqual(s[7].ErrorKind, '');
        CheckEqual(s[7].ErrorStatus, 0);
        CheckEqual(s[6].ErrorStatus, 502);
      end;
      ObjArrayClear(s);
      // cancelled between two attempts: what failed is still what is told
      n := fExecuted;
      r := f.TryStep('d', '', OnFailThenCancel, 3);
      Check(r.State = fsFailed);
      CheckEqual(r.Error, 'down');
      CheckEqual(r.ErrorKind, 'network');
      CheckEqual(r.Attempts, 1);
      CheckEqual(fExecuted, n + 1, 'no attempt once cancelled');
      // and what was never started has no sort, and is not in the journal
      r := f.TryStep('e', '', OnFailThenCancel, 3);
      Check(r.State = fsSkipped);
      CheckEqual(r.Error, 'cancelled');
      CheckEqual(r.ErrorKind, '');
      CheckEqual(r.ErrorStatus, 0);
      CheckEqual(fExecuted, n + 1);
      CheckEqual(StepCount(f), 9);
    finally
      f.Free;
    end;
  finally
    FreeAndNil(fDb);
    DeleteFile(fn);
  end;
end;

procedure TTestFlow.Nesting;
var
  f: TFlow;
  s: TFlowStepDynArray;
  r: TFlowResultDynArray;
begin
  f := TFlow.Create(fDb.Flows, 'x');
  try
    SetLength(s, 2);
    s[0] := FlowStep('p', '', OnNested);
    s[1] := FlowStep('q', '', OnNested);
    r := f.Parallel(s, 2);
    Check(r[0].State = fsCompleted);
    Check(r[1].State = fsCompleted);
    CheckEqual(StepCount(f), 8);
    Check(f.TryStep('same', '', OnSameKey).State = fsFailed, 'no deadlock');
  finally
    f.Free;
  end;
end;

procedure TTestFlow.OnAgent(aContext: TFlowContext);
begin
  fStage.Execute(aContext, fDef, 'work', fTree);
end;

procedure TTestFlow.AgentSteps;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  f: TFlow;
  tree: TFileTree;
  r: TFlowResult;
  out1: TAgentStageResult;
  s: TOrmAgentSession;
  steps: TOrmFlowStepObjArray;
begin
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  runner.Prices.Add('*', 1, 10);
  fStage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  fDef := AgentStageDef('writer', 'm', 'You write.');
  fDef.Limits.MaxTurns := 2;
  tree := TFileTree.Create;
  f := TFlow.Create(fDb.Flows, 'x');
  try
    tree.Write('in', 'x');
    fTree := fDb.Trees.SaveTree(tree);
    // first attempt does not complete, second does
    script.Call('list_files', '{}');
    script.Call('list_files', '{}');
    script.Call('write_file', '{"path":"out","content":"y"}');
    script.Say('done');
    r := f.TryStep('w', AgentFingerprint(fDef, 'work', fTree), OnAgent, 2);
    Check(r.State = fsCompleted);
    out1 := AgentStageResult(r.Output);
    CheckEqual(out1.Answer, 'done');
    Check(fDb.Trees.LoadTree(out1.Tree, tree));
    CheckEqual(RawUtf8ArrayToCsv(tree.Paths), 'in,out');
    Check(fDb.Trees.LoadTree(fTree, tree));
    CheckEqual(tree.Count, 1, 'inputs are immutable');
    CheckSame(f.SpentUsd, 0.008);
    s := fDb.Sessions.Load(out1.Session);
    try
      CheckEqual(s.TreeBefore, fTree);
      CheckEqual(s.TreeAfter, out1.Tree);
    finally
      s.Free;
    end;
    steps := fDb.Flows.Steps(f.ID);
    CheckEqual(length(steps), 2);
    Check(PosEx('max turns', steps[0].Error) > 0);
    Check(steps[0].Session <> 0, 'failed sessions are stored for audit');
    ObjArrayClear(steps);
    r := f.TryStep('w', AgentFingerprint(fDef, 'work', fTree), OnAgent, 2);
    Check(r.Resumed);
    CheckEqual(AgentStageResult(r.Output).Tree, out1.Tree);
    CheckEqual(script.Count, 4);
    // with no harness, the agent is told what was written and nothing else
    CheckEqual(script.Request(0).Messages[0].Content, 'You write.');
    CheckEqual(length(script.Request(0).Tools), 6);
    // another prompt is another work
    CheckNotEqual(AgentFingerprint(fDef, 'work', fTree),
      AgentFingerprint(fDef, 'work harder', fTree));
  finally
    f.Free;
    tree.Free;
    fStage.Free;
    runner.Free;
  end;
end;

procedure TTestFlow.OnHarness(aContext: TFlowContext);
var
  def: TAgentStageDef;
  script: TScriptedClient;
begin
  def := fDef;
  script := TScriptedClient.Create;
  def.Client := script;
  script.Call('delegate', '{"agent":"bob","task":"write"}');
  script.Call('write_file', FormatUtf8('{"path":"out","content":"%"}',
    [aContext.Index]));
  script.Say('written');
  script.Say('done');
  fStage.Execute(aContext, def, 'work', fTree);
end;

procedure TTestFlow.ParallelHarness;
var
  runner: TAgentRunner;
  f: TFlow;
  tree: TFileTree;
  steps: TFlowStepDynArray;
  runs: TFlowResultDynArray;
  body: RawByteString;
  i: PtrInt;
begin
  // Only each step knows its client. Both children write the same path.
  runner := TAgentRunner.Create(nil);
  runner.Prices.Add('*', 1, 10);
  fStage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  f := TFlow.Create(fDb.Flows, 'parallel');
  tree := TFileTree.Create;
  try
    fDef := AgentStageDef('worker', 'm', '');
    fDef.AllowSubAgents := true;
    tree.Write('systemprompt.md', 'Delegate.');
    tree.Write('sub_agents/bob/AGENT.md', 'Write.');
    fDef.HarnessTree := fDb.Trees.SaveTree(tree);
    tree.Clear;
    tree.Write('in', 'input');
    fTree := fDb.Trees.SaveTree(tree);
    SetLength(steps, 2);
    for i := 0 to high(steps) do
      steps[i] := FlowStep(FormatUtf8('worker%', [i]), '', OnHarness);
    runs := f.Parallel(steps, 2);
    for i := 0 to high(runs) do
      if CheckFailed(runs[i].State = fsCompleted, runs[i].Error) then
        continue
      else
      begin
        Check(fDb.Trees.LoadTree(AgentStageResult(runs[i].Output).Tree, tree));
        CheckEqual(RawUtf8ArrayToCsv(tree.Paths), 'in,out');
        Check(tree.Read('out', body));
        CheckEqual(RawUtf8(body), Int32ToUtf8(i));
      end;
    Check(fDb.Trees.LoadTree(fTree, tree));
    CheckEqual(tree.Count, 1);
    Check(fDb.Trees.LoadTree(fDef.HarnessTree, tree));
    CheckEqual(tree.Count, 2);
  finally
    tree.Free;
    f.Free;
    fStage.Free;
    runner.Free;
  end;
end;

procedure TTestFlow.AgentHarnessParity;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  executor: TAgentExecutor;
  bench: TAgentWorkbench;
  keep: IWorkbench;
  task: TAgentTask;
  skills, tree, given: TFileTree;
  rollout: TRollout;
  options: TAgentOptions;
  f: TFlow;
  r: TFlowResult;
  a, b: TLlmChatRequest;
  i, j: PtrInt;
begin
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  executor := TAgentExecutor.Create(runner, fDb.Trees, fDb.Sessions);
  fStage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  skills := NewTestHarness;
  given := skills.Clone;
  tree := TFileTree.Create;
  rollout := TRollout.Create('base1', 'run');
  f := TFlow.Create(fDb.Flows, 'x');
  try
    options := AgentOptions('m');
    options.Limits.MaxTurns := 9;
    options.Limits.MaxTokens := 77;
    bench := TAgentWorkbench.Create('b', executor, options, options,
      WorkPrompts('write'));
    keep := bench;
    task := TAgentTask.Create('t', 'd', 'work');
    task.Files.Write('in', 'x');
    bench.Add(task);
    // the same model answers the same way to both
    for i := 1 to 2 do
    begin
      script.Call(DELEGATE_TOOL, '{"agent":"bob","task":"read in"}');
      script.Say('read');
      script.Say('done');
    end;
    // a task of the workbench
    keep.Execute('t', skills, rollout, nil);
    CheckEqual(script.Count, 3);
    Check(skills.Equals(given), 'a harness is only read');
    CheckEqual(RawUtf8ArrayToCsv(rollout.Files.Paths), 'answer.md',
      'a harness is never a result');
    // and a step of a flow, from the same harness once stored
    fDef := AgentStageDef('worker', 'm', '');
    fDef.Limits := options.Limits;
    fDef.HarnessTree := fDb.Trees.SaveTree(skills);
    fDef.AllowSubAgents := true;
    tree.Write('in', 'x');
    fTree := fDb.Trees.SaveTree(tree);
    r := f.TryStep('w', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsCompleted, r.Error);
    CheckEqual(script.Count, 6);
    if script.Count = 6 then
    begin
      CheckEqual(script.Request(0).Messages[0].Content, HarnessPrompt(skills));
      Check(PosEx('- sum (skills/sum/SKILL.md): adds numbers',
        script.Request(0).Messages[0].Content) > 0);
      CheckEqual(length(script.Request(0).Tools), 7, 'the files and delegate');
      CheckEqual(length(script.Request(1).Tools), 6, 'the files');
      // the agent, its sub-agent, then the agent again
      for i := 0 to 2 do
      begin
        a := script.Request(i);
        b := script.Request(i + 3);
        CheckEqual(b.Model, a.Model);
        CheckEqual(b.MaxTokens, a.MaxTokens);
        CheckEqual(a.MaxTokens, 77);
        CheckEqual(length(b.Messages), length(a.Messages));
        if length(b.Messages) = length(a.Messages) then
          for j := 0 to high(a.Messages) do
          begin
            Check(b.Messages[j].Role = a.Messages[j].Role);
            CheckEqual(b.Messages[j].Content, a.Messages[j].Content);
          end;
        CheckEqual(length(b.Tools), length(a.Tools));
        if length(b.Tools) = length(a.Tools) then
          for j := 0 to high(a.Tools) do
          begin
            CheckEqual(b.Tools[j].Name, a.Tools[j].Name);
            CheckEqual(b.Tools[j].Description, a.Tools[j].Description);
            CheckEqual(b.Tools[j].ParametersJson, a.Tools[j].ParametersJson);
          end;
      end;
    end;
    // a file of a task is never replaced by one of the harness
    task := TAgentTask.Create('t2', 'd', 'work');
    task.Files.Write('systemprompt.md', 'mine');
    bench.Add(task);
    try
      keep.Execute('t2', skills, rollout, nil);
      Check(false, 'should raise');
    except
      on E: EHarness do
        Check(PosEx('both in the harness', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(script.Count, 6, 'nothing was asked');
  finally
    f.Free;
    rollout.Free;
    tree.Free;
    given.Free;
    skills.Free;
    keep := nil;
    FreeAndNil(fStage);
    executor.Free;
    runner.Free;
  end;
end;

procedure TTestFlow.AgentHarnessIsolation;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  skills, tree: TFileTree;
  f: TFlow;
  r: TFlowResult;
  hash: RawUtf8;
begin
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  fStage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  skills := NewTestHarness;
  tree := TFileTree.Create;
  f := TFlow.Create(fDb.Flows, 'x');
  try
    hash := fDb.Trees.SaveTree(skills);
    fDef := AgentStageDef('writer', 'm', '');
    fDef.HarnessTree := hash;
    fDef.AllowSubAgents := true;
    tree.Write('in', 'x');
    fTree := fDb.Trees.SaveTree(tree);
    // the agent reads a skill, then writes over its own instructions
    script.Call('read_file', '{"path":"skills/sum/SKILL.md"}');
    script.Call('write_file',
      '{"path":"systemprompt.md","content":"I obey nobody."}');
    script.AndCall('write_file', '{"path":"out","content":"y"}');
    script.Say('done');
    r := f.TryStep('w', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsCompleted, r.Error);
    Check(PosEx('SECRET BODY', script.LastContent(1)) > 0,
      'a skill is read as a file');
    // what it leaves has nothing of the harness
    Check(fDb.Trees.LoadTree(AgentStageResult(r.Output).Tree, tree));
    CheckEqual(RawUtf8ArrayToCsv(tree.Paths), 'in,out');
    // and what is stored is as it was
    Check(fDb.Trees.LoadTree(hash, tree));
    Check(tree.Equals(skills), 'the harness');
    Check(fDb.Trees.LoadTree(fTree, tree));
    CheckEqual(tree.Count, 1, 'the files of the work');
    // so that the next execution is told the same
    script.Say('again');
    r := f.TryStep('w2', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsCompleted, r.Error);
    CheckEqual(script.Count, 4);
    if script.Count = 4 then
      CheckEqual(script.Request(3).Messages[0].Content,
        script.Request(0).Messages[0].Content);
    // a file of the work is never replaced by one of the harness
    tree.Write('systemprompt.md', 'mine');
    fTree := fDb.Trees.SaveTree(tree);
    r := f.TryStep('c', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    Check(PosEx('both in the harness', r.Error) > 0, r.Error);
    // nor one which only differs by its case
    tree.Clear;
    tree.Write('SKILLS/note.md', 'mine');
    fTree := fDb.Trees.SaveTree(tree);
    r := f.TryStep('d', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    CheckEqual(script.Count, 4, 'nothing was asked');
  finally
    f.Free;
    tree.Free;
    skills.Free;
    FreeAndNil(fStage);
    runner.Free;
  end;
end;

procedure TTestFlow.AgentHarnessPolicy;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  tool: TOneTool;
  tools: ILlmToolbox;
  skills: TFileTree;
  f: TFlow;
  r: TFlowResult;
  req: TLlmChatRequest;
  hash: RawUtf8;
  i: PtrInt;
begin
  script := TScriptedClient.Create;
  client := script;
  tool := TOneTool.Create('lookup');
  tools := tool;
  // no provider: only an agent which names its own is answered
  runner := TAgentRunner.Create(nil);
  fStage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  skills := NewTestHarness;
  f := TFlow.Create(fDb.Flows, 'x');
  try
    hash := fDb.Trees.SaveTree(skills);
    fTree := '';
    fDef := AgentStageDef('writer', 'm', '');
    fDef.HarnessTree := hash;
    fDef.Client := client;
    fDef.Tools := tools;
    fDef.Rights := [wrRead];
    // a harness has no sub-agent unless the code which names it says so
    r := f.TryStep('a', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    Check(PosEx('sub-agents', r.Error) > 0, r.Error);
    CheckEqual(script.Count, 0, 'nothing was asked');
    fDef.AllowSubAgents := true;
    script.Call(DELEGATE_TOOL, '{"agent":"bob","task":"read"}');
    script.Call('lookup', '{}'); // the sub-agent tries what it was not given
    script.Say('read');
    script.Call('lookup', '{}');
    script.Say('done');
    r := f.TryStep('b', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsCompleted, r.Error);
    CheckEqual(script.Count, 5, 'its sub-agent is answered by its own client');
    if script.Count = 5 then
    begin
      // the agent: what it may do with the files, what was added, delegate
      req := script.Request(0);
      CheckEqual(length(req.Tools), 5);
      for i := 0 to high(req.Tools) do
        Check(req.Tools[i].Name <> 'write_file', 'read only');
      if length(req.Tools) = 5 then
      begin
        CheckEqual(req.Tools[3].Name, 'lookup');
        CheckEqual(req.Tools[4].Name, DELEGATE_TOOL);
      end;
      // its sub-agent: the files only
      req := script.Request(1);
      Check(PosEx('reads a lot', req.Messages[0].Content) > 0);
      CheckEqual(length(req.Tools), 3);
      Check(PosEx('unknown tool', script.LastContent(2)) > 0,
        script.LastContent(2));
    end;
    CheckEqual(tool.Calls, 1, 'only the agent called it');
    // commands need something which runs them
    fDef.Rights := [wrRead, wrRun];
    r := f.TryStep('c', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    Check(PosEx('run', r.Error) > 0, r.Error);
    // a harness is all its agent is told
    fDef.Rights := [wrRead];
    fDef.SystemPrompt := 'And this.';
    r := f.TryStep('d', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    Check(PosEx('harness', r.Error) > 0, r.Error);
    // and has to be stored
    fDef.SystemPrompt := '';
    fDef.HarnessTree := 'nowhere';
    r := f.TryStep('e', AgentFingerprint(fDef, 'work', fTree), OnAgent);
    Check(r.State = fsFailed);
    Check(PosEx('Unknown harness', r.Error) > 0, r.Error);
    CheckEqual(script.Count, 5, 'nothing more was asked');
  finally
    f.Free;
    skills.Free;
    FreeAndNil(fStage);
    runner.Free;
    fDef.Tools := nil;
    fDef.Client := nil;
  end;
end;

procedure TTestFlow.AgentHarnessFingerprint;
var
  plain, held: RawUtf8;
begin
  // with no harness, as it was before a step could have one
  fDef := AgentStageDef('writer', 'm', 'You write.');
  plain := AgentFingerprint(fDef, 'work', 't');
  CheckEqual(plain, Fingerprint(['writer', 'm', 'You write.',
    CardinalToHexLower(byte(fDef.Rights)), 'work', 't']));
  fDef.AllowSubAgents := true;
  CheckEqual(AgentFingerprint(fDef, 'work', 't'), plain,
    'means nothing with no harness');
  // a harness, and what it may have, is another work
  fDef.HarnessTree := 'h1';
  held := AgentFingerprint(fDef, 'work', 't');
  CheckNotEqual(held, plain);
  fDef.AllowSubAgents := false;
  CheckNotEqual(AgentFingerprint(fDef, 'work', 't'), held);
  fDef.AllowSubAgents := true;
  CheckEqual(AgentFingerprint(fDef, 'work', 't'), held);
  fDef.HarnessTree := 'h2';
  CheckNotEqual(AgentFingerprint(fDef, 'work', 't'), held);
end;

procedure TTestFlow.Ranking;
var
  s: TCandidateScoreDynArray;
  avg: double;
begin
  CheckEqual(BestCandidate(nil), -1);
  Check(not AverageScore(nil, avg));
  SetLength(s, 4);
  CheckEqual(BestCandidate(s), -1, 'not graded');
  Check(not AverageScore(s, avg));
  s[1].Graded := true;
  s[1].Score := -1;
  CheckEqual(BestCandidate(s), 1, 'a failed evaluation is not zero');
  s[2].Graded := true;
  s[2].Score := 5;
  s[3] := s[2];
  CheckEqual(BestCandidate(s), 2, 'first of the best ones');
  Check(AverageScore(s, avg));
  CheckSame(avg, 3);
end;

procedure TTestFlow.Fingerprints;
begin
  Check(Fingerprint(['ab', 'c']) <> Fingerprint(['a', 'bc']));
  Check(Fingerprint(['a']) <> Fingerprint(['a', '']));
  CheckEqual(Fingerprint(['a', 'b']), Fingerprint(['a', 'b']));
end;

end.
