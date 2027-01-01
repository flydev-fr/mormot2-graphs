/// regression tests of runs which wait, are interrupted, or call others
unit test.harness.graph.runs;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.store,
  harness.dom.graph.version,
  harness.app.subgraph,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// runs which wait, are interrupted, or call others
  TTestGraphRuns = class(TGraphTest)
  published
    procedure Humans;
    procedure Recovery;
    procedure RecoveryContext;
    procedure StopRace;
    procedure PermissionRace;
    procedure ChildEvents;
    procedure ApprovalInCalledGraph;
  end;


implementation

{ TTestGraphRuns }

procedure TTestGraphRuns.Humans;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  run, events, input: variant;
  id, other: Int64;
  i: PtrInt;
  queued: boolean;

  function Node(const aId: RawUtf8): PDocVariantData;
  var
    nodes: PDocVariantData;
    n: PtrInt;
  begin
    nodes := _Safe(_Safe(run)^.Value['nodes']);
    for n := 0 to nodes^.Count - 1 do
    begin
      result := _Safe(nodes^.Values[n]);
      if result^.U['id'] = aId then
        exit;
    end;
    result := @DocVariantDataFake;
  end;

  function Asked(aRun: Int64): boolean;
  var
    n: integer;
  begin
    for n := 1 to 100 do
    begin
      run := svc.Run(aRun);
      result := _Safe(_Safe(run)^.Value['approvals'])^.Count = 1;
      if result then
        exit;
      SleepHiRes(50);
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // a run waits for an answer
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"to\":\"Ada\"}"}');
    g.AddNode('ask', 'approval', '{"message":"Send to {{in.to}}?"}');
    g.AddNode('yes', 'test.echo', '{"text":"sent to {{in.value.to}}"}');
    g.AddNode('no', 'test.echo', '{"text":"kept: {{in.note}}"}');
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    g.AddLink('ask', 'rejected', 'no', 'in');
    svc.Save('ask', g.ToVariant);
    id := svc.Start('ask', input, 0);
    Check(Asked(id));
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['approvals'])^.Values[0])^.
      U['message'], 'Send to Ada?');
    CheckEqual(_Safe(run)^.U['state'], 'running');
    try
      svc.Decide(id, 't', true, '');
      Check(false, 'asked nothing');
    except
      on EGraph do
        ;
    end;
    svc.Decide(id, 'ask', false, 'not now');
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(Node('no')^.Value['output'])^.U['text'], 'kept: not now');
    CheckEqual(Node('yes')^.U['state'], 'skipped');
    CheckEqual(_Safe(_Safe(run)^.Value['approvals'])^.Count, 0);
    // an answer is kept: the same run does not ask again
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
    // another run, another answer
    other := svc.Start('ask', input, 0);
    Check(Asked(other));
    svc.Decide(other, 'ask', true, '');
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(Node('yes')^.Value['output'])^.U['text'], 'sent to Ada');
    // a run which waits can be stopped
    g.Nodes[0].Params := _JsonFast('{"payload":"{\"to\":\"Bob\"}"}');
    svc.Save('ask', g.ToVariant);
    other := svc.Start('ask', input, 0);
    Check(Asked(other));
    svc.Stop(other);
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'stopped');
    CheckEqual(Node('ask')^.U['errorKind'], 'cancelled');
    CheckEqual(Node('ask')^.I['errorStatus'], 0);
    // an answer which does not come
    g.Nodes[1].Params := _JsonFast('{"message":"?","timeout":1}');
    svc.Save('ask', g.ToVariant);
    other := svc.Start('ask', input, 0);
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('No answer in 1 seconds', Node('ask')^.U['error']) > 0);
    // one run at a time: the other one waits for its turn
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    svc.Save('slow', g.ToVariant);
    impl.MaxRuns := 1;
    fEcho.DelayMs := 300;
    id := svc.Start('slow', input, 0);
    other := svc.Start('slow', input, 0);
    Check(impl.WaitFor(id, 10000));
    Check(impl.WaitFor(other, 10000));
    fEcho.DelayMs := 0;
    impl.MaxRuns := 0;
    queued := false;
    // whichever of both took the place first
    events := svc.Events(other, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
      if _Safe(_Safe(events)^.Values[i])^.U['state'] = 'queued' then
        queued := true;
    events := svc.Events(id, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
      if _Safe(_Safe(events)^.Values[i])^.U['state'] = 'queued' then
        queued := true;
    Check(queued);
    CheckEqual(_Safe(svc.Run(other))^.U['state'], 'completed');
    // a failure starts the graph which handles it, once
    g.Nodes[1].Params := _JsonFast('{"text":"{{in.failed.graph}}: {{in.failed.error}}"}');
    g.Settings := _JsonFast('{"onFailure":"handler"}');
    svc.Save('handler', g.ToVariant);
    g.Nodes[1].Params := _JsonFast('{"text":"boom"}');
    svc.Save('bad', g.ToVariant);
    CheckEqual(_Safe(_Safe(svc.Load('bad'))^.Value['settings'])^.U['onFailure'],
      'handler');
    fEcho.FailText := 'boom';
    id := svc.Start('bad', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    for i := 1 to 100 do
      if _Safe(svc.Runs('handler', 10))^.Count = 0 then
        SleepHiRes(50);
    CheckEqual(_Safe(svc.Runs('handler', 10))^.Count, 1);
    other := _Safe(_Safe(svc.Runs('handler', 10))^.Values[0])^.I['id'];
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(Node('e')^.Value['output'])^.U['text'],
      'bad: e: boom is not accepted');
    fEcho.FailText := '';
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraphRuns.Recovery;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  res, input: variant;
  ask, waited, busy, tix: Int64;
  before: integer;
  rec: TOrmGraphRun;
  steps: TOrmFlowStepObjArray;

  function Stored(aRun: Int64; const aNode: RawUtf8): RawUtf8;
  var
    rec: TOrmGraphRun;
  begin
    rec := TOrmGraphRun.Create;
    try
      result := '';
      if fDb.Graphs.LoadRun(aRun, rec) then
        result := _Safe(_Safe(rec.Nodes)^.Value[aNode])^.U['state'];
    finally
      rec.Free;
    end;
  end;

  function Reaches(aRun: Int64; const aNode, aState: RawUtf8): boolean;
  var
    n: integer;
  begin
    result := true;
    for n := 1 to 200 do
      if Stored(aRun, aNode) = aState then
        exit
      else
        SleepHiRes(10);
    result := false;
  end;

  function Asked(aRun: Int64): boolean;
  var
    n: integer;
  begin
    result := true;
    for n := 1 to 100 do
    begin
      res := svc.Run(aRun);
      if _Safe(_Safe(res)^.Value['approvals'])^.Count = 1 then
        exit;
      SleepHiRes(20);
    end;
    result := false;
  end;

  // what the database has when the process ends without a word
  procedure Crash(const aRuns: array of Int64);
  var
    recs: array of TOrmGraphRun;
    n: PtrInt;
  begin
    SetLength(recs, length(aRuns));
    for n := 0 to high(aRuns) do
    begin
      recs[n] := TOrmGraphRun.Create;
      Check(fDb.Graphs.LoadRun(aRuns[n], recs[n]));
      Check(recs[n].State = grRunning);
    end;
    svc := nil;
    for n := 0 to high(aRuns) do
    begin
      fDb.Graphs.SaveRun(recs[n]);
      recs[n].Free;
    end;
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"to\":\"Ada\"}"}');
    g.AddNode('first', 'test.echo', '{"text":"for {{in.to}}"}');
    g.AddNode('ask', 'approval', '{"message":"Send?"}');
    g.AddNode('yes', 'test.echo', '{"text":"sent"}');
    g.AddLink('t', 'out', 'first', 'in');
    g.AddLink('first', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    svc.Save('ask', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"0.6"}');
    g.AddNode('after', 'test.echo', '{"text":"later"}');
    g.AddLink('t', 'out', 'w', 'in');
    g.AddLink('w', 'out', 'after', 'in');
    svc.Save('wait', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('slow', 'test.echo', '{"text":"working"}');
    g.AddLink('t', 'out', 'slow', 'in');
    svc.Save('busy', g.ToVariant);
    svc.LetAgentsRun('ask', true);
    ask := svc.StartByAgent('ask', input, {draft=}false, 'mcp:a');
    Check(Asked(ask));
    // nothing is taken back from a run which goes on, but it does not start
    // again without it: see below
    svc.LetAgentsRun('ask', false);
    waited := svc.Start('wait', input, 0);
    // a node which waits is stored at once, not with the next one
    Check(Reaches(waited, 'w', 'running'), 'the wait is stored');
    fEcho.DelayMs := 3000;
    busy := svc.Start('busy', input, 0);
    SleepHiRes(100);
    svc.Run(busy);
    CheckEqual(Stored(busy, 'slow'), 'running');
    before := fEcho.Count;
    Crash([ask, waited, busy]);
    fEcho.DelayMs := 0;
    // nothing is executed again before it is asked for
    CheckEqual(_Safe(svc.Run(ask))^.U['state'], 'stopped');
    CheckEqual(_Safe(svc.Run(ask))^.U['error'], 'interrupted');
    CheckEqual(length(svc.Active), 0);
    // the runs which only waited go on: the one which worked does not, since
    // what it did is not known
    svc.LetAgentsRun('ask', true);
    CheckEqual(impl.Recover, 2);
    CheckEqual(impl.Recover, 0, 'once');
    CheckEqual(_Safe(svc.Run(busy))^.U['state'], 'stopped');
    CheckEqual(_Safe(svc.Run(busy))^.U['error'], 'interrupted');
    Check(Asked(ask), 'asks again');
    CheckEqual(_Safe(res)^.U['state'], 'running');
    CheckEqual(_Safe(res)^.I['execution'], 2);
    CheckEqual(_Safe(res)^.U['origin'], 'mcp:a', 'still the one of its agent');
    svc.Decide(ask, 'ask', true, 'ok');
    Check(impl.WaitFor(ask, 10000));
    res := svc.Run(ask);
    CheckEqual(_Safe(res)^.U['state'], 'completed', VariantSaveJson(res));
    Check(impl.WaitFor(waited, 10000));
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    // "first" was done before: only "yes" and "after" were executed
    CheckEqual(fEcho.Count, before + 2);
    // a wait which the process left goes on from where it was
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"2"}');
    g.AddLink('t', 'out', 'w', 'in');
    svc.Save('long', g.ToVariant);
    waited := svc.Start('long', input, 0);
    Check(Reaches(waited, 'w', 'running'));
    SleepHiRes(1200);
    Crash([waited]);
    // as the journal is when the process ends without a word
    rec := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(waited, rec));
      steps := fDb.Flows.Steps(rec.Flow);
      try
        for before := 0 to high(steps) do
          if steps[before].State <> fsCompleted then
          begin
            steps[before].State := fsInterrupted;
            steps[before].Error := '';
            fDb.Flows.Save(steps[before]);
          end;
      finally
        ObjArrayClear(steps);
      end;
    finally
      rec.Free;
    end;
    tix := GetTickCount64;
    CheckEqual(impl.Recover, 1);
    Check(impl.WaitFor(waited, 10000));
    tix := GetTickCount64 - tix;
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    Check(tix < 1500, 'what was waited is not waited again');
    Check(tix > 300, 'and the rest is');
    // started again by hand, it waits from its beginning
    waited := svc.Start('long', input, 0);
    Check(Reaches(waited, 'w', 'running'));
    svc.Stop(waited);
    Check(impl.WaitFor(waited, 10000));
    SleepHiRes(300);
    tix := GetTickCount64;
    svc.Start('', input, waited);
    Check(impl.WaitFor(waited, 10000));
    tix := GetTickCount64 - tix;
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    Check(tix >= 1900, 'a stopped wait is a new one');
    // a user does not let the agents start this one any more
    svc.LetAgentsRun('ask', true);
    ask := svc.StartByAgent('ask', input, {draft=}false, 'mcp:a');
    Check(Asked(ask));
    svc.LetAgentsRun('ask', false);
    Crash([ask]);
    CheckEqual(impl.Recover, 0, 'not allowed');
    CheckEqual(_Safe(svc.Run(ask))^.U['error'], 'interrupted');
    // a graph which was removed meanwhile leaves its run as it is
    ask := svc.Start('ask', input, 0);
    Check(Asked(ask));
    svc.Remove('ask');
    Crash([ask]);
    CheckEqual(impl.Recover, 0);
    CheckEqual(_Safe(svc.Run(ask))^.U['error'], 'interrupted');
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraphRuns.RecoveryContext;
var
  impl: TGraphService;
  svc: IGraphService;
  res, input: variant;
  ask, failed: Int64;
  before, i: integer;
  rec: TOrmGraphRun;

  // a question, then an echo which says aText - or, with settings, a node
  // which only computes
  function Asking(const aText: RawUtf8; const aSettings: RawUtf8 = ''): variant;
  var
    g: TGraphDef;
  begin
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('ask', 'approval', '{"message":"Send?"}');
      if aSettings <> '' then
        g.AddNode('yes', 'compose', FormatUtf8('{"value":"%"}', [aText]))
      else
        g.AddNode('yes', 'test.echo', FormatUtf8('{"text":"%"}', [aText]));
      g.AddLink('t', 'out', 'ask', 'in');
      g.AddLink('ask', 'approved', 'yes', 'in');
      if aSettings <> '' then
        g.Settings := _JsonFast(aSettings);
      result := g.ToVariant;
    finally
      g.Free;
    end;
  end;

  function One(const aKind, aParams: RawUtf8;
    const aSettings: RawUtf8 = ''): variant;
  var
    g: TGraphDef;
  begin
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('n', aKind, aParams);
      g.AddLink('t', 'out', 'n', 'in');
      if aSettings <> '' then
        g.Settings := _JsonFast(aSettings);
      result := g.ToVariant;
    finally
      g.Free;
    end;
  end;

  function Asked(aRun: Int64): boolean;
  var
    n: integer;
  begin
    result := true;
    for n := 1 to 100 do
    begin
      res := svc.Run(aRun);
      if _Safe(_Safe(res)^.Value['approvals'])^.Count = 1 then
        exit;
      SleepHiRes(20);
    end;
    result := false;
  end;

  // a node of res
  function Node(const aId: RawUtf8): PDocVariantData;
  var
    nodes: PDocVariantData;
    n: PtrInt;
  begin
    nodes := _Safe(_Safe(res)^.Value['nodes']);
    for n := 0 to nodes^.Count - 1 do
    begin
      result := _Safe(nodes^.Values[n]);
      if result^.U['id'] = aId then
        exit;
    end;
    result := @DocVariantDataFake;
  end;

  // what the database has when the process ends without a word
  procedure Crash(aRun: Int64);
  var
    rec: TOrmGraphRun;
  begin
    rec := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(aRun, rec));
      Check(rec.State = grRunning);
      svc := nil;
      fDb.Graphs.SaveRun(rec);
    finally
      rec.Free;
    end;
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
  end;

  // answer yes, and wait for the end
  procedure Answer(aRun: Int64);
  begin
    svc.Decide(aRun, 'ask', true, '');
    Check(impl.WaitFor(aRun, 10000));
    res := svc.Run(aRun);
    CheckEqual(_Safe(res)^.U['state'], 'completed', VariantSaveJson(res));
  end;

  procedure Interrupted(aRun: Int64; aExecution: integer);
  begin
    res := svc.Run(aRun);
    CheckEqual(_Safe(res)^.U['state'], 'stopped');
    CheckEqual(_Safe(res)^.U['error'], 'interrupted');
    CheckEqual(_Safe(res)^.I['execution'], aExecution, 'nothing was changed');
    CheckEqual(length(svc.Active), 0);
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  try
    // the run of a draft goes on with the draft, not with what is published
    svc.Save('d', Asking('published'));
    svc.Activate('d', true);
    svc.Save('d', Asking('drafted'));
    ask := svc.StartDraft('d', input, 0);
    Check(Asked(ask));
    Crash(ask);
    CheckEqual(impl.Recover, 1, 'a draft');
    Check(Asked(ask), 'asks again');
    Answer(ask);
    CheckEqual(_Safe(Node('yes')^.Value['output'])^.U['text'], 'drafted');
    // which is not there any more
    ask := svc.StartDraft('d', input, 0);
    Check(Asked(ask));
    Crash(ask);
    svc.Discard('d');
    CheckEqual(impl.Recover, 0, 'the draft was forgotten');
    Interrupted(ask, 1);
    // a run up to a node stops at this node
    svc.Save('up', Asking('sent'));
    before := fEcho.Count;
    ask := svc.StartUpTo('up', input, 0, 'ask');
    Check(Asked(ask));
    Crash(ask);
    CheckEqual(impl.Recover, 1, 'up to a node');
    Check(Asked(ask), 'asks again');
    Answer(ask);
    CheckEqual(fEcho.Count, before, 'nothing after its node');
    Check(Node('yes')^.U['state'] <> 'completed');
    // a graph which was written meanwhile is not what this run was executing
    svc.Save('chg', Asking('one'));
    ask := svc.Start('chg', input, 0);
    Check(Asked(ask));
    Crash(ask);
    svc.Save('chg', Asking('two'));
    CheckEqual(impl.Recover, 0, 'another graph');
    Interrupted(ask, 1);
    Check(PosEx('"one"', VariantSaveJson(_Safe(res)^.Value['definition'])) > 0,
      'what it executed is still told');
    // a user starts it again by hand, with what the graph is now
    svc.Start('', input, ask);
    Check(Asked(ask));
    CheckEqual(_Safe(res)^.I['execution'], 2);
    Answer(ask);
    CheckEqual(_Safe(Node('yes')^.Value['output'])^.U['text'], 'two');
    // a run which was stored before it was kept how it was started
    ask := svc.Start('chg', input, 0);
    Check(Asked(ask));
    Crash(ask);
    rec := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(ask, rec));
      Check(rec.Caller = gcUser);
      Check(not rec.Draft);
      CheckEqual(rec.Target, '');
      rec.Caller := gcUnknown;
      fDb.Graphs.SaveRun(rec);
    finally
      rec.Free;
    end;
    CheckEqual(impl.Recover, 0, 'nobody knows what started it');
    Interrupted(ask, 1);
    svc.Start('', input, ask);
    Check(Asked(ask), 'by hand');
    Answer(ask);
    // what the failure of a graph of an agent started is still started by it:
    // it goes on while it is harmless
    svc.Save('last', One('compose', '{"value":"told"}'));
    svc.Save('handler', Asking('handled', '{"onFailure":"last"}'));
    svc.SaveVersion('a', One('stop', '{"mode":"fail the run","message":"no"}',
      '{"onFailure":"handler"}'), GRAPH_ANY_VERSION, 'mcp:test');
    failed := svc.Start('a', input, 0);
    Check(impl.WaitFor(failed, 10000));
    CheckEqual(_Safe(svc.Run(failed))^.U['state'], 'failed');
    for i := 1 to 100 do
    begin
      res := svc.Runs('handler', 10);
      if _Safe(res)^.Count <> 0 then
        break;
      SleepHiRes(50);
    end;
    CheckEqual(_Safe(res)^.Count, 1);
    if _Safe(res)^.Count = 0 then
      exit;
    ask := _Safe(_Safe(res)^.Values[0])^.I['id'];
    Check(Asked(ask));
    Crash(ask);
    CheckEqual(impl.Recover, 1, 'harmless');
    Check(Asked(ask), 'asks again');
    rec := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(ask, rec));
      Check(rec.Caller = gcToApprove, 'still started by what nobody approved');
    finally
      rec.Free;
    end;
    // and not once it is not: no user approved what started it
    Crash(ask);
    svc.Save('last', One('test.echo', '{"text":"more than compute"}'));
    CheckEqual(impl.Recover, 0, 'not harmless any more');
    Interrupted(ask, 2);
  finally
    svc := nil;
    Close;
  end;
end;

type
  /// does something just after a run or a graph was read, as another thread
  // could
  TRaceGraphs = class(TGraphRepositoryOrm, IGraphRepository)
  public
    OnRun, OnGraph: TThreadMethod;
    function LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
    function LoadExecuted(const aName: RawUtf8; aDraft: boolean;
      out aDefinition: RawUtf8; out aToApprove: boolean;
      aRunByAgents: PBoolean = nil; aAccess: PGraphAccess = nil): boolean;
  end;

  TRaceDatabase = class(THarnessDatabase)
  public
    Race: TRaceGraphs;
    constructor Create; reintroduce;
  end;

  /// a user who works while an agent does
  TRaceUser = class(TThread)
  protected
    procedure Execute; override;
  public
    Service: IGraphService;
    Run: Int64;
    Failed: RawUtf8;
    Done: boolean;
    /// start the run again, in this thread
    procedure Again;
    /// write the graph again and allow it, in the calling thread
    procedure Replace;
  end;

function TRaceGraphs.LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
var
  once: TThreadMethod;
begin
  result := inherited LoadRun(aID, aRun);
  once := OnRun;
  OnRun := nil;
  if Assigned(once) then
    once();
end;

function TRaceGraphs.LoadExecuted(const aName: RawUtf8; aDraft: boolean;
  out aDefinition: RawUtf8; out aToApprove: boolean;
  aRunByAgents: PBoolean; aAccess: PGraphAccess): boolean;
var
  once: TThreadMethod;
begin
  result := inherited LoadExecuted(aName, aDraft, aDefinition, aToApprove,
    aRunByAgents, aAccess);
  once := OnGraph;
  OnGraph := nil;
  if Assigned(once) then
    once();
end;

constructor TRaceDatabase.Create;
begin
  inherited Create('');
  Race := TRaceGraphs.Create(fOrm);
  fGraphs := Race;
end;

procedure TRaceUser.Execute;
begin
  try
    // another input: nothing which was done before is used again
    Service.Start('', _ObjFast(['n', 2]), Run);
  except
    on E: Exception do
      StringToUtf8(E.Message, Failed);
  end;
  Done := true;
end;

procedure TRaceUser.Again;
var
  n: integer;
begin
  Start;
  // long enough to be done, unless something makes it wait
  for n := 1 to 50 do
    if Done then
      exit
    else
      SleepHiRes(10);
end;

procedure TRaceUser.Replace;
begin
  Service.Save('g', _JsonFast('{"nodes":[{"id":"t","kind":' +
    '"trigger.manual"}],"links":[]}'));
  Service.LetAgentsRun('g', true);
end;

procedure TTestGraphRuns.StopRace;
var
  db: TRaceDatabase;
  impl: TGraphService;
  svc: IGraphService;
  user: TRaceUser;
  g: TGraphDef;
  id: Int64;
  kept: boolean;
begin
  Open;
  g := TGraphDef.Create;
  db := TRaceDatabase.Create;
  user := nil;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('slow', 'test.echo', '{"text":"{{$run.n}}"}');
    g.AddNode('after', 'test.echo', '{"text":"{{$run.n}}"}');
    g.AddLink('t', 'out', 'slow', 'in');
    g.AddLink('slow', 'out', 'after', 'in');
    impl := TGraphService.Create(db, fRegistry);
    svc := impl;
    svc.Save('g', g.ToVariant);
    svc.LetAgentsRun('g', true);
    // whether this process still knows the run, or only its database does
    for kept := false to true do
    begin
      fEcho.DelayMs := 0;
      id := svc.StartByAgent('g', _ObjFast(['n', 1]), {draft=}false, 'mcp:a');
      Check(impl.WaitFor(id, 10000));
      if not kept then
      begin
        svc := nil;
        impl := TGraphService.Create(db, fRegistry);
        svc := impl;
      end;
      // its agent stops it when it is over, while a user starts it again
      fEcho.DelayMs := 500;
      user := TRaceUser.Create({suspended=}true);
      user.Service := svc;
      user.Run := id;
      db.Race.OnRun := user.Again;
      svc.StopByAgent(id, 'mcp:a');
      if Assigned(db.Race.OnRun) then
      begin
        // nothing was read: the user comes after it
        db.Race.OnRun := nil;
        user.Again;
      end;
      user.WaitFor;
      CheckEqual(user.Failed, '');
      FreeAndNil(user);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed',
        'the run of the user is not stopped');
      CheckEqual(_Safe(svc.Run(id))^.U['origin'], '');
      CheckEqual(_Safe(svc.Run(id))^.I['execution'], 2);
    end;
  finally
    fEcho.DelayMs := 0;
    user.Free;
    g.Free;
    svc := nil;
    db.Free;
    Close;
  end;
end;

procedure TTestGraphRuns.PermissionRace;
var
  db: TRaceDatabase;
  impl: TGraphService;
  svc: IGraphService;
  user: TRaceUser;
  g: TGraphDef;
  input: variant;
  before: integer;
begin
  Open;
  g := TGraphDef.Create;
  db := TRaceDatabase.Create;
  user := TRaceUser.Create({suspended=}true);
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('says', 'test.echo', '{"text":"not for an agent"}');
    g.AddLink('t', 'out', 'says', 'in');
    impl := TGraphService.Create(db, fRegistry);
    svc := impl;
    svc.Save('g', g.ToVariant);
    // a user replaces what no agent may run, and allows what replaces it
    user.Service := svc;
    db.Race.OnGraph := user.Replace;
    before := fEcho.Count;
    try
      impl.WaitFor(svc.StartByAgent('g', input, {draft=}false, 'mcp:a'), 10000);
      Check(false, 'the permission is not the one of what was read');
    except
      on E: EGraph do
        Check(PosEx('no user allowed it', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(fEcho.Count, before, 'not executed');
    Check(not Assigned(db.Race.OnGraph), 'it was replaced');
    // what is there now may be executed
    before := svc.StartByAgent('g', input, {draft=}false, 'mcp:a');
    Check(impl.WaitFor(before, 10000));
    CheckEqual(_Safe(svc.Run(before))^.U['state'], 'completed');
  finally
    user.Service := nil;
    user.Free;
    g.Free;
    svc := nil;
    db.Free;
    Close;
  end;
end;

procedure TTestGraphRuns.ChildEvents;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  events, input: variant;
  id: Int64;

  // how many events say this of a node of a called graph
  function Said(const aParent, aGraph, aNode, aState: RawUtf8;
    aItem: integer = -2): integer;
  var
    list, e: PDocVariantData;
    n: PtrInt;
  begin
    result := 0;
    list := _Safe(events);
    for n := 0 to list^.Count - 1 do
    begin
      e := _Safe(list^.Values[n]);
      if e^.U['kind'] = 'child' then
        Check(e^.GetValueIndex('output') < 0, 'no value');
      if (e^.U['kind'] = 'child') and
         (e^.U['parent'] = aParent) and
         (e^.U['graph'] = aGraph) and
         (e^.U['id'] = aNode) and
         (e^.U['state'] = aState) and
         ((aItem = -2) or
          (e^.GetValueOrDefault('item', -1) = aItem)) then
        inc(result);
    end;
  end;

begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('say', 'test.echo', '{"text":"leaf {{in.n}}"}');
    g.AddLink('t', 'out', 'say', 'in');
    svc.Save('leaf', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('down', 'graph.run', '{"graph":"leaf","input":"{{in}}"}');
    g.AddNode('bad', 'test.echo', '{"text":"{{in.text}}"}');
    g.AddLink('t', 'out', 'down', 'in');
    g.AddLink('down', 'out', 'bad', 'in');
    svc.Save('middle', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"list\":[{\"n\":1},{\"n\":2}]}"}');
    g.AddNode('once', 'graph.run', '{"graph":"middle","input":"{\"n\":7}"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"leaf","input":"{{$t.list}}","mode":"for each item"}');
    g.AddLink('t', 'out', 'once', 'in');
    g.AddLink('once', 'out', 'each', 'in');
    svc.Save('top', g.ToVariant);
    id := svc.Start('top', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed',
      VariantSaveJson(svc.Run(id)));
    events := svc.Events(id, 0);
    // the nodes of a called graph are told with the node which called it
    CheckEqual(Said('once', 'middle', 't', 'running'), 1);
    CheckEqual(Said('once', 'middle', 't', 'completed'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'running'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'completed'), 1);
    CheckEqual(Said('once', 'middle', 'bad', 'completed', -1), 1);
    // and those of the graph it calls with both
    CheckEqual(Said('once/down', 'leaf', 'say', 'running'), 1);
    CheckEqual(Said('once/down', 'leaf', 'say', 'completed'), 1);
    // each item says which one it is
    CheckEqual(Said('each', 'leaf', 'say', 'completed', 0), 1);
    CheckEqual(Said('each', 'leaf', 'say', 'completed', 1), 1);
    CheckEqual(Said('each', 'leaf', 'say', 'completed'), 2);
    // they are not nodes of the run, and carry no value
    Check(PosEx('"say"', VariantSaveJson(_Safe(svc.Run(id))^.Value['nodes'])) = 0);
    Check(PosEx('leaf 7', VariantSaveJson(events)) > 0, 'the caller has it');
    CheckEqual(Said('once', 'middle', 'nothing', 'completed'), 0);
    // a failure down there is seen where it happens
    fEcho.FailText := 'leaf 7';
    id := svc.Start('top', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    events := svc.Events(id, 0);
    CheckEqual(Said('once/down', 'leaf', 'say', 'failed'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'failed'), 1);
    fEcho.FailText := '';
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraphRuns.ApprovalInCalledGraph;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input, run: variant;
  id: Int64;
  asks: PDocVariantData;
  first, events: RawUtf8;

  function Asked(aRun: Int64; aCount: integer): boolean;
  var
    n: integer;
  begin
    for n := 1 to 100 do
    begin
      run := svc.Run(aRun);
      asks := _Safe(_Safe(run)^.Value['approvals']);
      result := asks^.Count = aCount;
      if result then
        exit;
      SleepHiRes(50);
    end;
  end;

begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // the graph which is called asks
    g.AddNode('t', 'trigger.manual');
    g.AddNode('ask', 'approval', '{"message":"Keep {{in.n}}?"}');
    g.AddNode('yes', 'test.echo', '{"text":"kept {{in.value.n}}"}');
    g.AddNode('no', 'test.echo', '{"text":"dropped {{in.value.n}}: {{in.note}}"}');
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    g.AddLink('ask', 'rejected', 'no', 'in');
    svc.Save('kid', g.ToVariant);
    // called once
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"n\":7}"}');
    g.AddNode('call', 'graph.run', '{"graph":"kid","input":"{{in}}"}');
    g.AddLink('t', 'out', 'call', 'in');
    svc.Save('caller', g.ToVariant);
    id := svc.Start('caller', input, 0);
    Check(Asked(id, 1), 'the question went up to the run');
    CheckEqual(_Safe(asks^.Values[0])^.U['id'], 'call/ask');
    CheckEqual(_Safe(asks^.Values[0])^.U['message'], 'Keep 7?');
    svc.Decide(id, 'call/ask', true, '');
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    Check(PosEx('kept 7', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    events := VariantSaveJson(svc.Events(id, 0));
    Check(PosEx('"id":"call/ask"', events) > 0, events);
    // called for each item, one after the other: each one asks
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual',
      '{"payload":"{\"list\":[{\"n\":1},{\"n\":2}]}"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"kid","input":"{{in.list}}","mode":"for each item"}');
    g.AddLink('t', 'out', 'each', 'in');
    svc.Save('several', g.ToVariant);
    impl.Concurrency := 1;
    id := svc.Start('several', input, 0);
    Check(Asked(id, 1));
    first := _Safe(asks^.Values[0])^.U['id'];
    CheckEqual(first, 'each#0/ask');
    svc.Decide(id, first, true, '');
    Check(Asked(id, 1));
    if asks^.Count = 1 then
    begin
      CheckEqual(_Safe(asks^.Values[0])^.U['id'], 'each#1/ask');
      svc.Decide(id, 'each#1/ask', false, 'too many');
    end;
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    Check(PosEx('kept 1', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    Check(PosEx('dropped 2: too many', VariantSaveJson(run)) > 0);
    // a question which nobody answers stops with its run
    id := svc.Start('caller', input, 0);
    Check(Asked(id, 1));
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    Check(_Safe(svc.Run(id))^.U['state'] <> 'completed');
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

end.
