/// regression tests of the service of the graphs: what it stores, and starts
unit test.harness.graph.service;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.llm,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.trigger,
  harness.app.subgraph,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.agent,
  test.harness.graph.utils;

type
  /// the service of the graphs: what it stores, and starts
  TTestGraphService = class(TGraphTest)
  protected
    fSlowRun: Int64;
    fSlowService: TGraphService;
    procedure SlowWake(aRun: Int64);
    // what a run leaves in the store, written as the runner does
    function StoredRun(const aGraph: RawUtf8): TID;
    function StoredSession(aParent: TID): TID;
    procedure StoredStep(const aFlow: RawUtf8; aSession: TID);
    function Known(aSession: TID): boolean;
  published
    procedure Storage;
    procedure Service;
    procedure Drafts;
    procedure PruneSessions;
    procedure PruneDeepSessions;
    procedure PruneSharedSessions;
    procedure PruneSubgraphs;
    procedure Trimming;
    procedure Hardening;
    procedure VoidResults;
  end;


implementation

{ TTestGraphService }

procedure TTestGraphService.VoidResults;
var
  svc: IGraphService;
  held: RawUtf8;
  v: variant;

  // how many values have this text
  function Holders: integer;
  begin
    result := PStrCnt(PAnsiChar(pointer(held)) - _STRCNT)^;
  end;

begin
  Open;
  svc := TGraphService.Create(fDb, fRegistry);
  try
    held := FormatUtf8('a value of before %', [Random32]);
    // what the variable of the caller had is released, not lost
    v := _ObjFast(['held', held]);
    CheckEqual(Holders, 2);
    v := svc.TriggerStates('none');
    CheckEqual(_Safe(v)^.Count, 0);
    Check(_Safe(v)^.IsArray);
    CheckEqual(Holders, 1);
    v := _ObjFast(['held', held]);
    v := svc.Credentials;
    CheckEqual(_Safe(v)^.Count, 0);
    CheckEqual(Holders, 1);
  finally
    svc := nil;
    Close;
  end;
end;

procedure TTestGraphService.Storage;
var
  json: RawUtf8;
  run: TOrmGraphRun;
  runs: TOrmGraphRunObjArray;
  id: TID;
begin
  fDb := THarnessDatabase.Create('');
  try
    Check(not fDb.Graphs.LoadGraph('one', json));
    fDb.Graphs.SaveGraph('one', '{"nodes":[]}');
    fDb.Graphs.SaveGraph('two', '{}');
    fDb.Graphs.SaveGraph('one', '{"nodes":[1]}');
    Check(fDb.Graphs.LoadGraph('one', json));
    CheckEqual(json, '{"nodes":[1]}');
    CheckEqual(RawUtf8ArrayToCsv(fDb.Graphs.GraphNames), 'one,two');
    Check(fDb.Graphs.DeleteGraph('two'));
    Check(not fDb.Graphs.DeleteGraph('two'));
    CheckEqual(RawUtf8ArrayToCsv(fDb.Graphs.GraphNames), 'one');
    run := TOrmGraphRun.Create;
    try
      run.Graph := 'one';
      run.State := grRunning;
      run.Input := _JsonFast('{"a":1}');
      fDb.Graphs.SaveRun(run);
      id := run.IDValue;
      Check(id <> 0);
      run.ClearProperties;
      run.Graph := 'other';
      run.State := grCompleted;
      fDb.Graphs.SaveRun(run);
    finally
      run.Free;
    end;
    fDb.Graphs.CloseRuns;
    run := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(id, run));
      Check(run.State = grStopped, 'left running by a previous process');
      CheckEqual(run.Error, 'interrupted');
      CheckEqual(_Safe(run.Input)^.I['a'], 1);
      Check(not fDb.Graphs.LoadRun(999, run));
    finally
      run.Free;
    end;
    runs := fDb.Graphs.Runs('', 10);
    CheckEqual(length(runs), 2);
    CheckEqual(runs[0].Graph, 'other', 'most recent first');
    ObjArrayClear(runs);
    runs := fDb.Graphs.Runs('one', 10);
    CheckEqual(length(runs), 1);
    ObjArrayClear(runs);
  finally
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphService.Service;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  catalog, events, run, runs, loaded, input: variant;
  errors: TRawUtf8DynArray;
  id, other: Int64;
  i, seq: PtrInt;
  e: PDocVariantData;
  kinds, states: RawUtf8;
begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  impl.OnWake := Wake;
  g := Diamond;
  try
    // what an editor needs to fill its palette
    catalog := svc.Catalog;
    CheckEqual(_Safe(catalog)^.Count, 17);
    kinds := '';
    for i := 0 to _Safe(catalog)^.Count - 1 do
      kinds := kinds + _Safe(_Safe(catalog)^.Values[i])^.U['id'] + ' ';
    CheckEqual(kinds, 'trigger.manual http.request gmail condition compose switch ' +
      'merge map filter wait stop trigger.schedule trigger.webhook trigger.gmail mcp.call test.echo ' +
      'approval ');
    e := _Safe(_Safe(catalog)^.Values[3]);
    CheckEqual(_Safe(e^.Value['outputs'])^.Count, 2);
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[1])^.U['kind'], 'choice');
    // what a kind always gives is told before any run, and nothing when it varies
    CheckEqual(_Safe(_Safe(catalog)^.Values[1])^.A['gives']^.ToCsv, 'status,body,headers');
    CheckEqual(_Safe(e^.Value['gives'])^.Count, 0);
    Check(PosEx('status', _Safe(_Safe(catalog)^.Values[1])^.U['help']) > 0);
    Check(e^.U['help'] <> '');
    // a field tells when it is of use, for an editor to show it only then
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[2])^.U['when'],
      'operator!=is empty|is not empty');
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[0])^.U['when'], '');
    // a draft can be stored, even if it can not be executed yet
    g.AddNode('x', 'unknown.kind');
    errors := svc.Validate(g.ToVariant);
    CheckEqual(length(errors), 1);
    svc.Save('draft', g.ToVariant);
    try
      svc.Start('draft', input, 0);
      Check(false, 'invalid');
    except
      on E: EGraph do
        Check(PosEx('unknown kind', StringToUtf8(E.Message)) > 0);
    end;
    try
      svc.Start('nothing', input, 0);
      Check(false, 'unknown');
    except
      on EGraph do
        ;
    end;
    try
      svc.Save('a/b', g.ToVariant);
      Check(false, 'slash');
    except
      on EGraph do
        ;
    end;
    SetLength(g.Nodes, 5);
    CheckEqual(length(svc.Validate(g.ToVariant)), 0);
    svc.Save('diamond', g.ToVariant);
    CheckEqual(RawUtf8ArrayToCsv(svc.Names), 'diamond,draft');
    Check(svc.Remove('draft'));
    loaded := svc.Load('diamond');
    CheckEqual(_Safe(_Safe(loaded)^.Value['nodes'])^.Count, 5);
    Check(VarIsNull(svc.Load('draft')));
    // a run, followed by its events
    id := svc.Start('diamond', _JsonFast('{"go":"yes"}'), 0);
    Check(id <> 0);
    Check(impl.WaitFor(id, 10000));
    events := svc.Events(id, 0);
    Check(_Safe(events)^.Count >= 6);
    states := '';
    seq := 0;
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      inc(seq);
      CheckEqual(e^.I['seq'], seq);
      if e^.U['kind'] = 'state' then
        states := states + e^.U['state'] + ' '
      else if (e^.U['kind'] = 'node') and
              (e^.U['id'] = 'm') and
              (e^.U['state'] = 'completed') then
      begin
        CheckEqual(_Safe(e^.Value['output'])^.U['text'], '{"text":"A yes"}');
        Check(not e^.B['resumed'], 'executed');
      end;
    end;
    CheckEqual(states, 'running completed ');
    CheckEqual(_Safe(svc.Events(id, seq))^.Count, 0, 'nothing new');
    CheckEqual(_Safe(svc.Events(id, seq - 1))^.Count, 1);
    Check(fWoken >= seq);
    CheckEqual(fEcho.Count, 2);
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(run)^.U['graph'], 'diamond');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 5, 'b is listed as skipped');
    CheckEqual(_Safe(run)^.I['execution'], 1);
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['definition'])^.Value['nodes'])^.Count, 5);
    CheckEqual(_Safe(_Safe(run)^.Value['input'])^.U['go'], 'yes');
    Check(VarIsNull(svc.Run(999)));
    // the same run again: nothing is executed
    other := svc.Start('', input, id);
    CheckEqual(other, id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(fEcho.Count, 2);
    // the numbers of the events go on, and a late reader is told
    events := svc.Events(id, 0);
    e := _Safe(_Safe(events)^.Values[0]);
    CheckEqual(e^.U['kind'], 'lost');
    CheckEqual(e^.I['seq'], seq);
    e := _Safe(_Safe(events)^.Values[1]);
    CheckEqual(e^.I['seq'], seq + 1);
    e := _Safe(_Safe(events)^.Values[2]);
    Check(e^.B['resumed'], 'events of the last execution');
    CheckEqual(_Safe(svc.Events(id, seq))^.Count, _Safe(events)^.Count - 1);
    CheckEqual(_Safe(svc.Run(id))^.I['execution'], 2);
    // a new run is another journal
    other := svc.Start('diamond', _JsonFast('{"go":"no"}'), 0);
    Check(other <> id);
    Check(impl.WaitFor(other, 10000));
    CheckEqual(fEcho.Count, 4);
    runs := svc.Runs('diamond', 10);
    CheckEqual(_Safe(runs)^.Count, 2);
    CheckEqual(_Safe(_Safe(runs)^.Values[0])^.I['id'], other);
    // a failed run says which node failed
    fEcho.FailText := 'B';
    other := svc.Start('diamond', _JsonFast('{"go":"no"}'), 0);
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('b: B is not accepted', _Safe(run)^.U['error']) > 0);
    fEcho.FailText := '';
    // a stopped run can be started again
    fEcho.DelayMs := 400;
    id := svc.Start('diamond', _JsonFast('{"go":"stop"}'), 0);
    SleepHiRes(100);
    try
      svc.Start('', input, id);
      Check(false, 'still running');
    except
      on EGraph do
        ;
    end;
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'stopped');
    fEcho.DelayMs := 0;
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['input'])^.U['go'], 'stop',
      'the input of the run is kept');
    // stopped while its node ends normally: what follows was not executed
    fEcho.DelayMs := 300;
    fEcho.Patient := true;
    id := svc.Start('diamond', _JsonFast('{"go":"yes"}'), 0);
    SleepHiRes(100);
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    fEcho.DelayMs := 0;
    fEcho.Patient := false;
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'stopped');
    // up to a node: what is after it, or beside it, is left
    other := svc.StartUpTo('diamond', _JsonFast('{"go":"yes"}'), 0, 'a');
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 3, 't, c and a');
    try
      svc.StartUpTo('diamond', input, 0, 'nope');
      Check(false, 'unknown node');
    except
      on EGraph do
        ;
    end;
    // a run tells what its last execution did, with the graph it executed
    loaded := g.ToVariant;
    _Safe(loaded)^.A_['nodes']^.Delete(4);
    _Safe(loaded)^.A_['links']^.Delete(4);
    _Safe(loaded)^.A_['links']^.Delete(3);
    svc.Save('diamond', loaded);
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 4, 'm was removed');
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['definition'])^.Value['nodes'])^.
      Count, 4);
    // events which are not in memory any more
    e := _Safe(_Safe(svc.Events(1, 0))^.Values[0]);
    Check((e^.U['kind'] = 'lost') or (e^.U['kind'] = 'state'));
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraphService.Drafts;
var
  impl: TGraphService;
  svc: IGraphService;
  input: variant;

  function Graph(const aSaid: RawUtf8; const aKind: RawUtf8 = 'compose'): variant;
  var
    g: TGraphDef;
  begin
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('c', aKind, JsonEncode(['value', aSaid]));
      g.AddLink('t', 'out', 'c', 'in');
      result := g.ToVariant;
    finally
      g.Free;
    end;
  end;

  function Said(aRun: Int64): RawUtf8;
  var
    json: RawUtf8;
    w: PtrInt;
  begin
    Check(impl.WaitFor(aRun, 15000));
    json := VariantSaveJson(svc.Run(aRun));
    result := '?';
    for w := 1 to 4 do
      if PosEx(FormatUtf8('"output":"word%"', [w]), json) > 0 then
        FormatUtf8('word%', [w], result);
    if PosEx('"state":"completed"', json) = 0 then
      result := 'failed';
  end;

  function Written: RawUtf8;
  var
    loaded: variant;
    w: PtrInt;
  begin
    loaded := svc.Load('g');
    result := '?';
    for w := 1 to 4 do
      if PosEx(FormatUtf8('"value":"word%"', [w]),
           VariantSaveJson(loaded)) > 0 then
        FormatUtf8('word%', [w], result);
  end;

  function HasDraft: boolean;
  var
    list: variant;
  begin
    list := svc.List;
    result := _Safe(_Safe(list)^.Values[0])^.B['draft'];
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  try
    // a graph which nothing starts has one writing only
    svc.Save('g', Graph('word1'));
    Check(not HasDraft);
    CheckEqual(Written, 'word1');
    svc.Save('g', Graph('word2'));
    Check(not HasDraft);
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2');
    try
      svc.Publish('g');
      Check(false, 'nothing to publish');
    except
      on E: EGraph do
        Check(PosEx('nothing to publish', StringToUtf8(E.Message)) > 0);
    end;
    // once active, what is written is a draft
    svc.Activate('g', true);
    svc.Save('g', Graph('word2'));
    Check(not HasDraft, 'the same as what is published');
    svc.Save('g', Graph('word3'));
    Check(HasDraft);
    CheckEqual(Written, 'word3', 'who writes reads the draft');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2', 'triggers');
    CheckEqual(Said(svc.StartDraft('g', input, 0)), 'word3', 'who writes');
    CheckEqual(Said(svc.StartUpTo('g', input, 0, 'c')), 'word3');
    // forgotten
    svc.Discard('g');
    Check(not HasDraft);
    CheckEqual(Written, 'word2');
    CheckEqual(Said(svc.StartDraft('g', input, 0)), 'word2');
    // a draft which is not valid is not published
    svc.Save('g', Graph('word4', 'not.a.kind'));
    Check(HasDraft);
    try
      svc.Publish('g');
      Check(false, 'not valid');
    except
      on E: EGraph do
        Check(PosEx('Invalid graph', StringToUtf8(E.Message)) > 0);
    end;
    Check(HasDraft, 'kept');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2');
    // published
    svc.Save('g', Graph('word3'));
    svc.Publish('g');
    Check(not HasDraft);
    CheckEqual(Written, 'word3');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word3');
    // nothing starts it any more: what was written is what it is
    svc.Save('g', Graph('word4'));
    Check(HasDraft);
    svc.Activate('g', false);
    Check(not HasDraft);
    CheckEqual(Written, 'word4');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word4');
    // and active again, a draft again
    svc.Activate('g', true);
    svc.Save('g', Graph('word1'));
    Check(HasDraft);
    CheckEqual(Said(svc.Start('g', input, 0)), 'word4');
  finally
    svc := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphService.PruneSessions;
var
  impl: TGraphService;
  svc: IGraphService;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input: variant;
  one, two: Int64;
  s: TOrmAgentSession;

  function SessionOf(aRun: Int64): Int64;
  var
    nodes: PDocVariantData;
    n: integer;
  begin
    result := 0;
    nodes := _Safe(_Safe(svc.Run(aRun))^.Value['nodes']);
    for n := 0 to nodes^.Count - 1 do
      if _Safe(nodes^.Values[n])^.U['id'] = 'a' then
        result := _Safe(_Safe(nodes^.Values[n])^.Value['output'])^.I['session'];
  end;

  function Known(aSession: Int64): boolean;
  begin
    s := fDb.Sessions.Load(aSession);
    result := s <> nil;
    s.Free;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent', '{"model":"m","prompt":"work"}');
    g.AddLink('t', 'out', 'a', 'in');
    svc.Save('talk', g.ToVariant);
    script.Say('first');
    one := svc.Start('talk', input, 0);
    Check(impl.WaitFor(one, 10000));
    script.Say('second');
    two := svc.Start('talk', input, 0);
    Check(impl.WaitFor(two, 10000));
    one := SessionOf(one);
    two := SessionOf(two);
    Check(one <> 0);
    Check(two <> 0);
    Check(one <> two);
    Check(Known(one));
    Check(Known(two));
    // the session of a run goes with it
    CheckEqual(svc.Prune(1), 1);
    Check(not Known(one), 'forgotten with its run');
    Check(Known(two), 'the run which is kept keeps its own');
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

function TTestGraphService.StoredRun(const aGraph: RawUtf8): TID;
var
  run: TOrmGraphRun;
begin
  run := TOrmGraphRun.Create;
  try
    run.Graph := aGraph;
    run.State := grCompleted;
    fDb.Graphs.SaveRun(run);
    result := run.IDValue;
  finally
    run.Free;
  end;
end;

function TTestGraphService.StoredSession(aParent: TID): TID;
var
  s: TOrmAgentSession;
begin
  s := TOrmAgentSession.Create;
  try
    s.ParentSession := aParent;
    s.Agent := 'a';
    result := fDb.Sessions.Save(s);
  finally
    s.Free;
  end;
end;

procedure TTestGraphService.StoredStep(const aFlow: RawUtf8; aSession: TID);
var
  step: TOrmFlowStep;
begin
  step := TOrmFlowStep.Create;
  try
    step.Flow := fDb.Flows.Open(aFlow);
    step.Key := 'a';
    step.State := fsCompleted;
    step.Session := aSession;
    fDb.Flows.Save(step);
  finally
    step.Free;
  end;
end;

function TTestGraphService.Known(aSession: TID): boolean;
var
  s: TOrmAgentSession;
begin
  s := fDb.Sessions.Load(aSession);
  result := s <> nil;
  s.Free;
end;

procedure TTestGraphService.PruneDeepSessions;
const
  DEPTH = 40;
var
  old, kept, called: TID;
  deep: array[0..DEPTH - 1] of TID;
  mine, child, lost, lostChild, chat: TID;
  i: PtrInt;
begin
  fDb := THarnessDatabase.Create('');
  try
    old := StoredRun('deep');
    kept := StoredRun('deep');
    // an agent which called an agent which called an agent, and so on
    deep[0] := StoredSession(0);
    for i := 1 to high(deep) do
      deep[i] := StoredSession(deep[i - 1]);
    StoredStep(FormatUtf8('graph/deep/%', [old]), deep[0]);
    // the agent of a graph which this run called
    called := StoredSession(0);
    StoredStep(FormatUtf8('graph/deep/%/sub', [old]), called);
    mine := StoredSession(0);
    child := StoredSession(mine);
    StoredStep(FormatUtf8('graph/deep/%', [kept]), mine);
    // what no run made: a session whose parent is not there, and a chat
    lost := StoredSession(987654);
    lostChild := StoredSession(lost);
    chat := StoredSession(0);
    CheckEqual(fDb.Graphs.PruneRuns('deep', 1), 1);
    for i := 0 to high(deep) do
      Check(not Known(deep[i]), 'forgotten at any depth');
    Check(not Known(called), 'forgotten with the graph which was called');
    Check(Known(mine), 'the run which is kept keeps its own');
    Check(Known(child));
    Check(Known(lost), 'not of a run');
    Check(Known(lostChild));
    Check(Known(chat));
    CheckEqual(fDb.Orm.TableRowCount(TOrmAgentSession), 5);
    CheckEqual(fDb.Graphs.PruneRuns('deep', 0), 1);
    Check(not Known(mine));
    Check(not Known(child));
    Check(Known(lost));
    Check(Known(lostChild));
    Check(Known(chat));
    CheckEqual(fDb.Orm.TableRowCount(TOrmAgentSession), 3);
    CheckEqual(fDb.Orm.TableRowCount(TOrmFlowStep), 0);
  finally
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphService.PruneSharedSessions;
var
  old, kept, other: TID;
  both, bothChild, bothGrand: TID;
  parent, used, usedChild, unused, alone, twice: TID;
begin
  fDb := THarnessDatabase.Create('');
  try
    old := StoredRun('shared');
    other := StoredRun('shared1');
    kept := StoredRun('shared');
    // a session which a step of the run which stays names too
    both := StoredSession(0);
    bothChild := StoredSession(both);
    bothGrand := StoredSession(bothChild);
    StoredStep(FormatUtf8('graph/shared/%', [old]), both);
    StoredStep(FormatUtf8('graph/shared/%', [kept]), both);
    // a session of the old run, one of its children being named elsewhere
    parent := StoredSession(0);
    used := StoredSession(parent);
    usedChild := StoredSession(used);
    unused := StoredSession(parent);
    StoredStep(FormatUtf8('graph/shared/%', [old]), parent);
    StoredStep('bench/one', used);
    // only the old run names this one
    alone := StoredSession(0);
    StoredStep(FormatUtf8('graph/shared/%/sub', [old]), alone);
    // and the run of a graph whose name begins alike names this one
    twice := StoredSession(0);
    StoredStep(FormatUtf8('graph/shared/%', [old]), twice);
    StoredStep(FormatUtf8('graph/shared1/%', [other]), twice);
    CheckEqual(fDb.Graphs.PruneRuns('shared', 1), 1);
    Check(Known(both), 'a step which stays names it');
    Check(Known(bothChild));
    Check(Known(bothGrand));
    Check(not Known(parent));
    Check(not Known(unused));
    Check(Known(used), 'a step of another flow names it');
    Check(Known(usedChild));
    Check(not Known(alone));
    Check(Known(twice), 'the run of another graph names it');
    // the last step which named them goes
    CheckEqual(fDb.Graphs.PruneRuns('shared', 0), 1);
    Check(not Known(both));
    Check(not Known(bothChild));
    Check(not Known(bothGrand));
    Check(Known(used));
    Check(Known(usedChild));
    Check(Known(twice));
    CheckEqual(fDb.Graphs.PruneRuns('shared1', 0), 1);
    Check(not Known(twice));
    CheckEqual(fDb.Orm.TableRowCount(TOrmAgentSession), 2);
    CheckEqual(fDb.Orm.TableRowCount(TOrmFlowStep), 1);
  finally
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphService.PruneSubgraphs;
const
  GRAPH_NAME: RawUtf8 = 'caf'#$c3#$a9;
var
  old, kept, parent, child, leaf, called: TID;
begin
  fDb := THarnessDatabase.Create('');
  try
    old := StoredRun(GRAPH_NAME);
    kept := StoredRun(GRAPH_NAME);
    parent := StoredSession(0);
    child := StoredSession(parent);
    leaf := StoredSession(child);
    called := StoredSession(0);
    StoredStep(FormatUtf8('graph/%/%', [GRAPH_NAME, kept]), parent);
    StoredStep(FormatUtf8('graph/%/%', [GRAPH_NAME, old]), child);
    StoredStep(FormatUtf8('graph/%/%/sub', [GRAPH_NAME, old]), called);
    CheckEqual(fDb.Graphs.PruneRuns(GRAPH_NAME, 1), 1);
    Check(Known(parent));
    Check(Known(child), 'the remaining step still reaches its child');
    Check(Known(leaf));
    Check(not Known(called), 'the subgraph belongs to the old run');
    CheckEqual(fDb.Orm.TableRowCount(TOrmFlowStep), 1);
    CheckEqual(fDb.Graphs.PruneRuns(GRAPH_NAME, 0), 1);
    CheckEqual(fDb.Orm.TableRowCount(TOrmAgentSession), 0);
    CheckEqual(fDb.Orm.TableRowCount(TOrmFlowStep), 0);
  finally
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphService.SlowWake(aRun: Int64);
begin
  // a listener which is slow for one run, and asks the service as they do
  if aRun = fSlowRun then
    SleepHiRes(300);
  if fSlowService <> nil then
    fSlowService.Events(aRun, 0);
end;

procedure TTestGraphService.Trimming;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input: variant;
  long, id: Int64;
  i: integer;
begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    svc.Save('short', g.ToVariant);
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    svc.Save('long', g.ToVariant);
    g.Nodes[1].Params := _JsonFast('{"text":"boom"}');
    g.Settings := _JsonFast('{"onFailure":"short"}');
    svc.Save('bad', g.ToVariant);
    // the oldest run ends while its listener is slow, and others are started
    fSlowService := impl;
    impl.OnWake := SlowWake;
    fEcho.DelayMs := 200;
    long := svc.Start('long', input, 0);
    fSlowRun := long;
    fEcho.DelayMs := 0;
    for i := 1 to 21 do
    begin
      id := svc.Start('short', input, 0);
      Check(impl.WaitFor(id, 10000));
    end;
    Check(impl.WaitFor(long, 10000));
    for i := 1 to 3 do
    begin
      id := svc.Start('short', input, 0);
      Check(impl.WaitFor(id, 10000));
    end;
    CheckEqual(_Safe(svc.Run(long))^.U['state'], 'completed');
    // a failed run which starts another one, with many finished runs
    fSlowRun := 0;
    fEcho.FailText := 'boom';
    for i := 1 to 3 do
    begin
      id := svc.Start('bad', input, 0);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    end;
    fEcho.FailText := '';
    id := svc.Start('short', input, 0);
    Check(impl.WaitFor(id, 10000));
  finally
    g.Free;
    // the service waits for its runs, and for what they tell
    svc := nil;
    fSlowService := nil;
    Close;
  end;
end;

procedure TTestGraphService.Hardening;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  env: ISecretStore;
  value: SpiUtf8;
  impl: TGraphService;
  svc: IGraphService;
  input, seen: variant;
  n, i: integer;
  t: Int64;
  id, other: Int64;
begin
  // a graph does not read any variable of the environment
  env := TEnvSecrets.Create;
  Check(not env.Get('PATH', value), 'only what was meant as a secret');
  Check(value = '');
  env := TEnvSecrets.Create('');
  Check(env.Get('PATH', value), 'unless its host says so');
  env := nil;
  // a time which was missed by hours is not caught up
  Check(ScheduleDue(_JsonFast('{"at":"09:00"}'), 46000 + 8 / 24,
    46000 + 9 / 24 + 1 / 1440), 'on time');
  Check(not ScheduleDue(_JsonFast('{"at":"09:00"}'), 46000 + 8 / 24,
    46000 + 12 / 24), 'three hours late');
  // a clock which is set back does not leave an hour without a start
  Check(ScheduleDue(_JsonFast('{"every":"15","unit":"minutes"}'),
    46000 + 3 / 24, 46000 + 2 / 24 + 10 / 1440), 'clock set back');
  Open;
  g := TGraphDef.Create;
  try
    // a server which sends back what it received does not put a secret
    // into the journal
    fRunner.Secrets := TFakeSecrets.Create;
    fHttp.Body := '{"youSent":"Bearer s3cr3t","again":"s3cr3t"}';
    g.AddNode('t', 'trigger.manual');
    g.AddNode('h', 'http.request',
      '{"url":"http://example.test/echo","auth":"bearer","secret":"TOKEN_X"}');
    g.AddLink('t', 'out', 'h', 'in');
    r := Run(g, 'mask', '');
    Check(Find(r, 'h').State = gnCompleted, Find(r, 'h').Error);
    Check(PosEx('s3cr3t', VariantSaveJson(Find(r, 'h').Output)) = 0, 'masked');
    Check(PosEx('youSent', VariantSaveJson(Find(r, 'h').Output)) > 0);
    // "run" is what the run received, not a node
    g.Nodes[1].Id := 'run';
    g.Links[0].Target := 'run';
    Check(ValidateGraph(g, fRegistry) <> nil, 'a node named run');
    // a wait lasts what it says
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"0.6"}');
    g.AddLink('t', 'out', 'w', 'in');
    t := GetTickCount64;
    r := Run(g, 'wait', '');
    t := GetTickCount64 - t;
    Check(Find(r, 'w').State = gnCompleted);
    Check((t >= 580) and (t < 800), FormatUtf8('% ms for 600', [t]));
    // a graph which calls itself runs nothing
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"once"}');
    g.AddNode('again', 'graph.run', '{"graph":"ping"}');
    g.AddLink('t', 'out', 'e', 'in');
    g.AddLink('e', 'out', 'again', 'in');
    g.Nodes[2].Params := _JsonFast('{"graph":"pong"}');
    fDb.Graphs.SaveGraph('ping', g.ToJson);
    g.Nodes[2].Params := _JsonFast('{"graph":"ping"}');
    fDb.Graphs.SaveGraph('pong', g.ToJson);
    n := fEcho.Count;
    r := Run(g, 'recursive', '');
    Check(Find(r, 'again').State = gnFailed);
    Check(PosEx('ping > pong > ping', Find(r, 'again').Error) > 0,
      Find(r, 'again').Error);
    CheckEqual(fEcho.Count, n + 1, 'only the node before the call');
    // moving a node of a called graph runs nothing again
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('start', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"leaf"}');
    g.AddLink('start', 'out', 'e', 'in');
    fDb.Graphs.SaveGraph('leaf', g.ToJson);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('sub', 'graph.run', '{"graph":"leaf","input":"{}"}');
    g.AddLink('t', 'out', 'sub', 'in');
    r := Run(g, 'moved', '');
    Check(Find(r, 'sub').State = gnCompleted, Find(r, 'sub').Error);
    n := fEcho.Count;
    fDb.Graphs.SaveGraph('leaf', '{"nodes":[{"id":"start","kind":' +
      '"trigger.manual","layout":{"x":500,"y":90}},{"id":"e","kind":' +
      '"test.echo","params":{"text":"leaf"},"layout":{"x":10,"y":20}}],' +
      '"links":[{"from":"start","fromPort":"out","to":"e","toPort":"in"}]}');
    r := Run(g, 'moved', '');
    Check(Find(r, 'sub').Resumed, 'a layout is not what a graph does');
    CheckEqual(fEcho.Count, n);
    // a question which waits does not keep the others waiting
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
    try
      impl.MaxRuns := 1;
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('ask', 'approval', '{"message":"ok?"}');
      g.AddLink('t', 'out', 'ask', 'in');
      svc.Save('asking', g.ToVariant);
      g.Nodes[1].Kind := 'test.echo';
      g.Nodes[1].Params := _JsonFast('{"text":"x"}');
      svc.Save('quick', g.ToVariant);
      id := svc.Start('asking', input, 0);
      for i := 1 to 100 do
      begin
        seen := svc.Run(id);
        if _Safe(_Safe(seen)^.Value['approvals'])^.Count = 1 then
          break;
        SleepHiRes(20);
      end;
      other := svc.Start('quick', input, 0);
      Check(impl.WaitFor(other, 3000), 'not kept waiting by a question');
      CheckEqual(_Safe(svc.Run(other))^.U['state'], 'completed');
      svc.Decide(id, 'ask', true, '');
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
      impl.MaxRuns := 0;
      Check(not svc.CanStoreSecrets, 'no key was given');
      // a setting which does not exist is not ignored without a word
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('e1', 'test.echo', '{"text":"1"}');
      g.AddNode('e2', 'test.echo', '{"text":"2 {{in.text}}"}');
      g.AddLink('t', 'out', 'e1', 'in');
      g.AddLink('e1', 'out', 'e2', 'in');
      g.Nodes[1].Settings := _JsonFast('{"retry":2}');
      Check(ValidateGraph(g, fRegistry) <> nil, 'an unknown setting');
      g.Nodes[1].Settings := _JsonFast('{"retries":2}');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      // running up to a node keeps what is known of the others
      svc.Save('partial', g.ToVariant);
      id := svc.Start('partial', input, 0);
      Check(impl.WaitFor(id, 10000));
      seen := svc.Run(id);
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 3);
      Check(_Safe(seen)^.I['seq'] > 0, 'where to read the events from');
      CheckEqual(_Safe(seen)^.I['seq'], _Safe(svc.Events(id, 0))^.Count);
      svc.StartUpTo('partial', input, id, 'e1');
      Check(impl.WaitFor(id, 10000));
      seen := svc.Run(id);
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 3, 'e2 is kept');
      // many nodes with large outputs: the state of the run is not written
      // again in full for each of them
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      for i := 1 to 300 do
      begin
        g.AddNode(FormatUtf8('n%', [i]), 'test.echo',
          FormatUtf8('{"text":"% %"}', [i, RawUtf8OfChar('x', 20000)]));
        g.AddLink('t', 'out', FormatUtf8('n%', [i]), 'in');
      end;
      svc.Save('wide', g.ToVariant);
      t := GetTickCount64;
      other := svc.Start('wide', input, 0);
      Check(impl.WaitFor(other, 60000));
      t := GetTickCount64 - t;
      seen := svc.Run(other);
      CheckEqual(_Safe(seen)^.U['state'], 'completed');
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 301);
      Check(t < 4000, FormatUtf8('% ms for 300 nodes', [t]));
      svc.Remove('wide');
      // the runs of a graph which was removed are forgotten too
      Check(svc.Remove('partial'));
      CheckEqual(_Safe(svc.Runs('partial', 10))^.Count, 1);
      Check(svc.Prune(0) >= 1);
      CheckEqual(_Safe(svc.Runs('partial', 10))^.Count, 0, 'no orphan');
    finally
      svc := nil;
    end;
    // a long list costs its length, not its square
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'map', '{"items":"{{in.list}}","each":"{\"n\":\"{{item.n}}\",\"at\":\"{{index}}\"}"}');
    g.AddNode('f', 'filter', '{"items":"{{in}}","value":"{{item.at}}","operator":"equals","operand":"7"}');
    g.AddLink('t', 'out', 'm', 'in');
    g.AddLink('m', 'out', 'f', 'in');
    TDocVariantData(input).InitFast(dvArray);
    for i := 1 to 6000 do
      TDocVariantData(input).AddItem(_ObjFast(['n', i, 'pad',
        'some text which makes each item a little heavier than a number']));
    input := _ObjFast(['list', input]);
    t := GetTickCount64;
    r := Run(g, 'long', VariantSaveJson(input));
    t := GetTickCount64 - t;
    CheckEqual(_Safe(Find(r, 'm').Output)^.Count, 6000, Find(r, 'm').Error);
    CheckEqual(VariantSaveJson(Find(r, 'f').Output), '[{"n":8,"at":7}]');
    Check(t < 1500, FormatUtf8('% ms for 6000 items', [t]));
    VarClear(input);
    // what a run received is a reason to compute again what reads it
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'map', '{"items":"{{in.list}}","each":"{{item}} {{$run.suffix}}"}');
    g.AddLink('t', 'out', 'm', 'in');
    r := Run(g, 'raw', '{"list":["x"],"suffix":"a"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x a"]');
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('c', 'compose', '{"value":"fixed"}');
    g.AddNode('m', 'map', '{"items":"[\"x\"]","each":"{{item}} {{$run.suffix}}"}');
    g.AddLink('t', 'out', 'c', 'in');
    g.AddLink('c', 'out', 'm', 'in');
    r := Run(g, 'raw2', '{"suffix":"a"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x a"]');
    r := Run(g, 'raw2', '{"suffix":"b"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x b"]', 'not the old one');
  finally
    g.Free;
    Close;
  end;
end;

end.
