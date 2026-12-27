/// regression tests for harness.serv.monitor and harness.serv.job
unit test.harness.monitor;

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
  mormot.core.test,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.bench,
  harness.serv.monitor,
  harness.serv.job;

type
  TTestMonitor = class(TSynTestCase)
  protected
    fWoken: integer;
    procedure Wake;
  published
    procedure Keys;
    procedure Plan;
    procedure DemoJob;
    procedure Stopped;
  end;

implementation

procedure TTestMonitor.Wake;
begin
  LockedInc32(@fWoken);
end;

procedure TTestMonitor.Keys;

  procedure One(const aFlow, aKey, aTask, aNode: RawUtf8; aPart: TStepPart);
  var
    task, node: RawUtf8;
    part: TStepPart;
  begin
    ParseStepKey(aFlow, aKey, task, node, part);
    CheckEqual(task, aTask, aKey);
    CheckEqual(node, aNode, aKey);
    Check(part = aPart, aKey);
  end;

begin
  One('demo-oc-agg2/ledger-1', 'base2', 'ledger-1', 'base', spRollout);
  One('demo-oc-agg2/ledger-1', 'agg/inv1.a1', 'ledger-1', 'agg/inv1', spSession);
  One('demo-oc-agg2/ledger-1', 'agg/run/inv1', 'ledger-1', 'agg/inv1', spRollout);
  One('demo-oc-agg2/ledger-1', 'seq/c2.a2', 'ledger-1', 'seq/c2', spSession);
  One('demo-oc-agg2/ledger-1', 'seq/select.seq2', 'ledger-1', 'seq/select', spSession);
  One('demo-oc-agg2/ledger-1', 'agg/experience.agg2', 'ledger-1', 'agg/experience', spSession);
  One('demo-oc-agg2/ledger-1/judge', 'seq', 'ledger-1', 'seq/judge', spSession);
  One('demo-oc-agg2/a/b', 'base1', 'a/b', 'base', spRollout);
  One('demo-oc-agg2/a', 'other', 'a', 'other', spSession);
end;

procedure TTestMonitor.Plan;
var
  p: TPlanNodeDynArray;
  i, j, k: PtrInt;
  found: boolean;
begin
  p := TaskPlan(1, [hmParallel, hmSequential]);
  CheckEqual(length(p), 11, 'no selection box at k=1');
  CheckEqual(p[0].Name, 'base');
  p := TaskPlan(2, [hmParallel]);
  CheckEqual(length(p), 10);
  p := TaskPlan(2, [hmSequential]);
  CheckEqual(length(p), 10);
  p := TaskPlan(3, [hmParallel, hmSequential]);
  CheckEqual(length(p), 1 + 12 + 12);
  for i := 0 to high(p) do
  begin
    for j := 0 to i - 1 do
    begin
      Check(p[j].Name <> p[i].Name, 'unique name');
      Check((p[j].Column <> p[i].Column) or
            (p[j].Row <> p[i].Row), 'unique place');
    end;
    for j := 0 to high(p[i].Inputs) do
    begin
      found := false;
      for k := 0 to i - 1 do
        if p[k].Name = p[i].Inputs[j] then
        begin
          found := true;
          Check(p[k].Column < p[i].Column, 'inputs are on the left');
        end;
      Check(found, 'inputs come first');
    end;
  end;
end;

procedure TTestMonitor.DemoJob;
var
  job: THarnessJob;
  events: TJobEventDynArray;
  steps: TStepInfoDynArray;
  sessions: TSessionInfoDynArray;
  plan: TPlanNodeDynArray;
  s: TOrmAgentSession;
  running, done, states, i, j: PtrInt;
  found: boolean;
  modes: PDocVariantData;
begin
  fWoken := 0;
  job := THarnessJob.CreateDemo('', 2, 0);
  try
    job.OnWake := Wake;
    Check(job.State = jsReady);
    CheckEqual(length(job.Streams), 1);
    job.Start;
    Check(job.WaitFor(60000), 'ends');
    Check(job.State = jsCompleted, job.Error);
    events := job.Poll;
    Check(job.Poll = nil, 'events are read once');
    CheckEqual(fWoken, length(events), 'one call per event');
    running := 0;
    done := 0;
    states := 0;
    for i := 0 to high(events) do
      case events[i].Kind of
        jeStep:
          if events[i].Step.State = fsRunning then
            inc(running)
          else if events[i].Step.State = fsCompleted then
            inc(done);
        jeState:
          inc(states);
      end;
    CheckEqual(states, 2, 'running then completed');
    Check(events[high(events)].Kind = jeState);
    steps := JournalSteps(job.Database);
    CheckEqual(running, length(steps), 'each step started once');
    CheckEqual(done, length(steps), 'each step ended once');
    plan := job.Plan;
    for i := 0 to high(steps) do
    begin
      Check(steps[i].State = fsCompleted);
      CheckEqual(steps[i].Space, job.Improver.Space);
      found := false;
      for j := 0 to high(plan) do
        if plan[j].Name = steps[i].Node then
          found := true;
      Check(found, steps[i].Key);
    end;
    for j := 0 to high(plan) do
    begin
      found := false;
      for i := 0 to high(steps) do
        if (steps[i].Node = plan[j].Name) and
           (steps[i].Task = 'ledger-1') then
          found := true;
      Check(found, plan[j].Name);
    end;
    sessions := SessionList(job.Database);
    Check(length(sessions) > 0);
    for i := 0 to high(sessions) do
    begin
      Check(sessions[i].ID <> 0, 'identified');
      Check(sessions[i].Agent <> '');
    end;
    found := false;
    for i := 0 to high(steps) do
      if steps[i].Session <> 0 then
      begin
        found := true;
        s := job.Database.Sessions.Load(steps[i].Session);
        if CheckFailed(s <> nil) then
          continue;
        CheckEqual(_Safe(s.Transcript)^.Count, 5);
        s.Free;
      end;
    Check(found, 'sessions are linked to their step');
    CheckEqual(_Safe(job.Summary)^.Count, 2);
    modes := _Safe(_Safe(job.Summary)^.Values[0])^.A['modes'];
    CheckEqual(modes^.Count, 2);
    for i := 0 to modes^.Count - 1 do
      with _Safe(modes^.Values[i])^ do
      begin
        Check(O['harness']^.Count > 0, 'harness files');
        Check(O['output']^.Count > 0, 'output files');
        Check(U['trajectory'] <> '');
        CheckEqual(O['grade']^.I['criteria'], 1);
      end;
    Check(job.Report <> '');
  finally
    job.Free;
  end;
end;

procedure TTestMonitor.Stopped;
var
  job: THarnessJob;
  steps: TStepInfoDynArray;
  i, n: PtrInt;
begin
  job := THarnessJob.CreateDemo('', 2, 200);
  try
    job.Start;
    SleepHiRes(300);
    job.Stop;
    Check(job.WaitFor(20000), 'ends');
    Check(job.State in [jsCompleted, jsFailed]);
    steps := JournalSteps(job.Database);
    n := 0;
    for i := 0 to high(steps) do
    begin
      Check(steps[i].State <> fsRunning, 'nothing left running');
      if steps[i].State = fsCompleted then
        inc(n);
    end;
    Check(n < 60, 'not everything was executed');
  finally
    job.Free;
  end;
end;

end.
