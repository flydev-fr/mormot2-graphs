/// a graph tool asks the owner of the run, never the calling model
unit test.harness.graph.toolgate;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.session,
  harness.app.stage,
  harness.app.subgraph,
  harness.app.nodes,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.client,
  harness.serv.remote.gate,
  test.harness.agent;

type
  TTestGraphToolGate = class(TSynTestCase)
  protected
    fService: IGraphService;
    procedure Revoke(const aEvent: TAgentEvent);
  published
    procedure RevokedBeforeCall;
    procedure OwnerDecides;
  end;

implementation

procedure TTestGraphToolGate.Revoke(const aEvent: TAgentEvent);
begin
  if aEvent.Kind = aeToolCall then
    fService.LetAgentsRun('echo', false);
end;

procedure TTestGraphToolGate.RevokedBeforeCall;
var
  db: THarnessDatabase;
  script: TScriptedClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  impl: TGraphService;
  g: TGraphDef;
  input, run: variant;
  id: Int64;
begin
  db := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  runner := TAgentRunner.Create(script);
  runner.OnEvent := Revoke;
  stage := TAgentStage.Create(runner, db.Trees, db.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  registry.Register(TSubGraphNode.Create(db.Graphs, db.Flows, registry));
  impl := TGraphService.Create(db, registry);
  fService := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.Settings := _JsonFast('{"graphTool":{"name":"echo_item","description":"Echo an item",' +
      '"inputSchema":{"type":"object","properties":{"n":{"type":"integer"}},' +
      '"required":["n"],"additionalProperties":false},' +
      '"outputSchema":{"type":"object","properties":{"n":{"type":"integer"}},' +
      '"required":["n"],"additionalProperties":false}}}');
    fService.Save('echo', g.ToVariant);
    fService.LetAgentsRun('echo', true);
    g.Settings := _ObjFast([]);
    g.AddNode('worker', 'agent');
    g.Nodes[1].Params := _ObjFast(['model','test-model','prompt','Echo 7',
      'graphTools','[{"graph":"echo","version":1}]']);
    g.AddLink('t', 'out', 'worker', 'in');
    fService.Save('parent', g.ToVariant);
    script.Call('echo_item', '{"n":7}');
    script.Say('refused');
    id := fService.Start('parent', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := fService.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(script.Count, 2);
    Check(StartWithExact(script.LastContent(1), 'Error: '));
    CheckEqual(PosEx('"kind":"child"', VariantSaveJson(fService.Events(id, 0))), 0);
    Check(not _Safe(fService.Load('echo'))^.B['runByAgents']);
  finally
    fService := nil;
    g.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    db.Free;
  end;
end;

procedure TTestGraphToolGate.OwnerDecides;
const
  PW = 'sample password for a local test';
  PORT = 18965;
var
  users: TGraphUserDynArray;
  server: TGraphServer;
  a, b: TGraphClient;
  alice, bob, connected, svc: IGraphService;
  db: THarnessDatabase;
  script: TScriptedClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  impl: TGraphService;
  g: TGraphDef;
  id: Int64;
  i: integer;
  input, run: variant;
  ask: RawUtf8;

  procedure Refused(const aWho: IGraphService);
  begin
    try
      aWho.Decide(id, ask, true, '');
      Check(false, 'only Alice answers her question');
    except
      on E: EGraph do
        Check(true);
    end;
  end;

  procedure CannotStart(const aWho: IGraphService);
  begin
    try
      aWho.Start('caller', input, 0);
      Check(false, 'a private tool was exposed');
    except
      on E: EGraph do
        Check(true);
    end;
  end;

begin
  db := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  runner := TAgentRunner.Create(script);
  stage := TAgentStage.Create(runner, db.Trees, db.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  registry.Register(TSubGraphNode.Create(db.Graphs, db.Flows, registry));
  impl := TGraphService.Create(db, registry);
  svc := impl;
  impl.MaxRuns := 1;
  g := TGraphDef.Create;
  SetLength(users, 2);
  users[0].Name := 'alice';
  users[1].Name := 'bob';
  users[0].Role := grAdmin;
  users[1].Role := grEditor;
  users[0].Password := PW;
  users[1].Password := PW;
  server := TGraphServer.CreateFor(impl, users, PORT);
  a := nil;
  b := nil;
  try
    a := TGraphClient.Create('127.0.0.1', PORT, 'alice', PW);
    b := TGraphClient.Create('127.0.0.1', PORT, 'bob', PW);
    alice := a.Service;
    bob := b.Service;
    g.Settings := _JsonFast('{"graphTool":{"name":"keep_item","description":"Keep an item",' +
      '"inputSchema":{"type":"object","properties":{"n":{"type":"integer"}},' +
      '"required":["n"],"additionalProperties":false},' +
      '"outputSchema":{"type":"object","properties":{"kept":{"type":"boolean"}},' +
      '"required":["kept"],"additionalProperties":false}}}');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('ask', 'approval', '{"message":"Keep {{in.n}}?","timeout":15}');
    g.AddNode('yes', 'compose');
    g.Nodes[2].Params := _ObjFast(['value', '{"kept":true}']);
    g.AddNode('no', 'compose');
    g.Nodes[3].Params := _ObjFast(['value', '{"kept":false}']);
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    g.AddLink('ask', 'rejected', 'no', 'in');
    alice.Save('keep', g.ToVariant);
    alice.LetAgentsRun('keep', true);
    g.Settings := _ObjFast([]);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('worker', 'agent');
    g.Nodes[1].Params := _ObjFast(['model','test-model','prompt','Keep 7',
      'graphTools','[{"graph":"keep","version":1}]']);
    g.AddLink('t', 'out', 'worker', 'in');
    alice.Save('caller', g.ToVariant);
    bob.Save('other', g.ToVariant);
    try
      bob.Start('other', input, 0);
      Check(false, 'a graph invisible to Bob is not a tool of Bob');
    except
      on E: EGraph do
        Check(true);
    end;
    CheckEqual(script.Count, 0);
    script.Call('keep_item', '{"n":7}');
    script.Say('done');
    id := alice.Start('caller', input, 0);
    for i := 1 to 100 do
    begin
      run := alice.Run(id);
      if _Safe(run)^.A['approvals']^.Count <> 0 then
        break;
      if _Safe(run)^.U['state'] <> 'running' then
        break;
      SleepHiRes(25);
    end;
    CheckEqual(_Safe(run)^.A['approvals']^.Count, 1, VariantSaveJson(run));
    if _Safe(run)^.A['approvals']^.Count = 0 then
      exit;
    ask := _Safe(_Safe(run)^.A['approvals']^.Values[0])^.U['id'];
    Check(StartWithExact(ask, 'worker/'));
    Check(PosEx('/ask', ask) > 0);
    CheckEqual(_Safe(_Safe(run)^.A['approvals']^.Values[0])^.U['message'], 'Keep 7?');
    connected := TGraphAgentGate.Create(impl, 'alice', grAdmin, true, nil);
    CannotStart(connected);
    try
      connected.LetAgentsRun('keep', true);
      Check(false, 'an agent cannot grant itself access');
    except
      on E: EGraph do
        Check(true);
    end;
    alice.Share('caller', true);
    Check(VarIsNull(bob.Run(id)));
    Refused(bob);
    Refused(connected);
    CannotStart(bob);
    CannotStart(alice);
    alice.Decide(id, ask, true, '');
    Check(impl.WaitFor(id, 10000));
    run := alice.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(script.Count, 2);
    CheckEqual(script.LastContent(1), '{"kept":true}');
    Check(VarIsNull(bob.Run(id)));
  finally
    connected := nil;
    alice := nil;
    bob := nil;
    a.Free;
    b.Free;
    server.Free;
    svc := nil;
    g.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    db.Free;
  end;
end;

end.
