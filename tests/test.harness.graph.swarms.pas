/// a published swarm from graph launch to the saved sessions
unit test.harness.graph.swarms;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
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
  harness.app.nodes,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.client,
  harness.serv.remote.gate,
  test.harness.agent;

type
  TTestGraphSwarms = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fScript: TScriptedClient;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fRegistry: TNodeRegistry;
    fImpl: TGraphService;
    fService: IGraphService;
    fGraph: TGraphDef;
    fInput, fRun: variant;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    function Team(aReviewer: integer): variant;
    procedure PublishReviewer(aVersion: integer);
    function Start(aPrevious: Int64): Int64;
    procedure Refused;
  published
    procedure Delegated;
    procedure Pinned;
    procedure Namespaces;
    procedure Interrupted;
    procedure PrivateRuns;
  end;

implementation

function TTestGraphSwarms.Team(aReviewer: integer): variant;
begin
  result := _JsonFast(FormatUtf8('{"members":[{"agent":"manager","version":1},' +
    '{"agent":"reviewer","version":%}],"entryPoints":["manager"],' +
    '"communicationFlows":[{"from":"manager","to":"reviewer","mode":"delegate"}],' +
    '"maxCalls":1,"maxDepth":1,"maxUsd":0.1}', [aReviewer]));
end;

procedure TTestGraphSwarms.PublishReviewer(aVersion: integer);
begin
  CheckEqual(fService.SaveAgentVersion('reviewer', _ObjFast(['model',
    FormatUtf8('test-reviewer-%', [aVersion]), 'write', true]), aVersion - 1), aVersion);
  fService.ApproveAgentVersion('reviewer', aVersion);
  fService.PublishAgent('reviewer', aVersion);
end;

procedure TTestGraphSwarms.MethodSetup;
begin
  fDb := THarnessDatabase.Create('');
  fScript := TScriptedClient.Create;
  fRunner := TAgentRunner.Create(fScript);
  fRunner.Prices.Add('test-*', 1, 10);
  fStage := TAgentStage.Create(fRunner, fDb.Trees, fDb.Sessions);
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, fStage);
  fImpl := TGraphService.Create(fDb, fRegistry);
  fService := fImpl;
  fService.SaveAgentVersion('manager', _ObjFast(['model', 'test-manager',
    'systemPrompt', 'Private instruction.', 'write', false]), 0);
  fService.ApproveAgentVersion('manager', 1);
  fService.PublishAgent('manager', 1);
  PublishReviewer(1);
  CheckEqual(fService.SaveSwarmVersion('audit', Team(1), 0), 1);
  fGraph := TGraphDef.Create;
  fGraph.AddNode('t', 'trigger.manual');
  fGraph.AddNode('team', 'swarm', '{"swarmRef":"audit","prompt":"Check."}');
  fGraph.AddLink('t', 'out', 'team', 'in');
  fService.Save('inspect', fGraph.ToVariant);
end;

procedure TTestGraphSwarms.MethodCleanUp;
begin
  fRun := Unassigned;
  fService := nil;
  FreeAndNil(fGraph);
  FreeAndNil(fRegistry);
  FreeAndNil(fStage);
  FreeAndNil(fRunner);
  FreeAndNil(fDb);
end;

function TTestGraphSwarms.Start(aPrevious: Int64): Int64;
begin
  result := fService.Start('inspect', fInput, aPrevious);
  Check(fImpl.WaitFor(result, 10000));
  fRun := fService.Run(result);
  CheckEqual(_Safe(fRun)^.U['state'], 'completed', _Safe(fRun)^.U['error']);
end;

procedure TTestGraphSwarms.Refused;
begin
  try
    fService.Start('inspect', fInput, 0);
    Check(false, 'the graph must not start');
  except
    on E: EGraph do
      Check(true);
  end;
end;

procedure TTestGraphSwarms.Delegated;
var
  node, binding: PDocVariantData;
  i: PtrInt;
  id: Int64;
begin
  Refused;
  fService.PublishSwarm('audit', 1);
  fGraph.Nodes[1].Params := _ObjFast(['swarmRef', 'audit',
    'entryPoint', 'reviewer', 'prompt', 'Check.']);
  fService.Save('inspect', fGraph.ToVariant);
  Refused;
  CheckEqual(fScript.Count, 0);
  _Safe(fGraph.Nodes[1].Params)^.U['entryPoint'] := 'manager';
  fService.Save('inspect', fGraph.ToVariant);
  fScript.Call('delegate', '{"agent":"reviewer","task":"Check the item."}');
  fScript.Say('Checked.');
  fScript.Say('Accepted.');
  Start(0);
  CheckEqual(fScript.Count, 3);
  CheckEqual(fScript.Request(1).Model, 'test-reviewer-1');
  CheckEqual(fScript.LastContent(1), 'Check the item.');
  CheckEqual(fScript.LastContent(2), 'Checked.');
  for i := 0 to high(fScript.Request(1).Tools) do
  begin
    Check(fScript.Request(1).Tools[i].Name <> 'delegate');
    Check(fScript.Request(1).Tools[i].Name <> 'write_file');
  end;
  node := _Safe(_Safe(fRun)^.A['nodes']^.Values[1]);
  CheckEqual(node^.O['output']^.U['answer'], 'Accepted.');
  CheckSame(node^.D['usd'], 0.006, 1e-9);
  id := node^.O['output']^.I['session'];
  Check(id > 0);
  CheckEqual(length(fDb.Sessions.ChildrenOf(id)), 1);
  CheckEqual(_Safe(fRun)^.A['agentVersions']^.Count, 1);
  binding := _Safe(_Safe(fRun)^.A['agentVersions']^.Values[0]);
  CheckEqual(binding^.U['kind'], 'swarm');
  CheckEqual(binding^.U['entryPoint'], 'manager');
  CheckEqual(binding^.I['version'], 1);
  CheckEqual(binding^.A['members']^.Count, 2);
  CheckEqual(PosEx('Private instruction.', VariantSaveJson(fRun)), 0);
  CheckEqual(PosEx('test-reviewer', VariantSaveJson(fRun)), 0);
  Check(fDb.Graphs.SetGraphOwner('inspect', '', true));
  Refused;
end;

procedure TTestGraphSwarms.Pinned;
var
  id: Int64;

  procedure Answer;
  begin
    fScript.Call('delegate', '{"agent":"reviewer","task":"Check."}');
    fScript.Say('Done.');
    fScript.Say('Yes.');
  end;

begin
  fService.PublishSwarm('audit', 1);
  Answer;
  id := Start(0);
  PublishReviewer(2);
  CheckEqual(fService.SaveSwarmVersion('audit', Team(2), 1), 2);
  Start(id);
  CheckEqual(fScript.Count, 3, 'a draft leaves the cached execution valid');
  fService.PublishSwarm('audit', 2);
  Answer;
  Start(id);
  CheckEqual(fScript.Count, 6);
  CheckEqual(fScript.Request(4).Model, 'test-reviewer-2');
  _Safe(fGraph.Nodes[1].Params)^.I['version'] := 1;
  fService.Save('inspect', fGraph.ToVariant);
  Answer;
  Start(0);
  CheckEqual(fScript.Request(7).Model, 'test-reviewer-1');
end;

procedure TTestGraphSwarms.Namespaces;
begin
  // The cache keys of two private catalogues must never alias.
  fService.SaveAgentVersion('audit', _ObjFast(['model', 'test-plain']), 0);
  fService.ApproveAgentVersion('audit', 1);
  fService.PublishAgent('audit', 1);
  fService.PublishSwarm('audit', 1);
  fGraph.AddNode('plain', 'agent', '{"agentRef":"audit","prompt":"End."}');
  fGraph.AddLink('team', 'out', 'plain', 'in');
  fService.Save('inspect', fGraph.ToVariant);
  fScript.Say('Team.');
  fScript.Say('Agent.');
  Start(0);
  CheckEqual(fScript.Count, 2);
  CheckEqual(fScript.Request(0).Model, 'test-manager');
  CheckEqual(fScript.Request(1).Model, 'test-plain');
  CheckEqual(_Safe(fRun)^.A['agentVersions']^.Count, 2);
end;

procedure TTestGraphSwarms.PrivateRuns;
const
  PW = 'sample password for a local test';
  PORT = 18964;
var
  users: TGraphUserDynArray;
  server: TGraphServer;
  a, b: TGraphClient;
  alice, bob: IGraphService;
  id: Int64;

  procedure Member(const aName: RawUtf8);
  begin
    alice.SaveAgentVersion(aName, _ObjFast(['model', 'test-private']), 0);
    alice.ApproveAgentVersion(aName, 1);
    alice.PublishAgent(aName, 1);
  end;

begin
  SetLength(users, 2);
  users[0].Name := 'alice';
  users[1].Name := 'bob';
  users[0].Role := grAdmin;
  users[1].Role := grAdmin;
  users[0].Password := PW;
  users[1].Password := PW;
  server := TGraphServer.CreateFor(fImpl, users, PORT);
  a := nil;
  b := nil;
  try
    a := TGraphClient.Create('127.0.0.1', PORT, 'alice', PW);
    b := TGraphClient.Create('127.0.0.1', PORT, 'bob', PW);
    alice := a.Service;
    bob := b.Service;
    Member('manager');
    Member('reviewer');
    alice.SaveSwarmVersion('audit', Team(1), 0);
    alice.PublishSwarm('audit', 1);
    alice.Save('private', fGraph.ToVariant);
    fScript.Say('Done.');
    id := alice.Start('private', fInput, 0);
    Check(fImpl.WaitFor(id, 10000));
    CheckEqual(_Safe(alice.Run(id))^.U['state'], 'completed');
    CheckEqual(fScript.Request(0).Model, 'test-private');
    Check(VarIsNull(bob.LoadSwarm('audit', 1)));
    Check(VarIsNull(bob.Run(id)));
    alice.Share('private', true);
    Check(VarIsNull(bob.Run(id)));
    CheckEqual(_Safe(bob.Runs('private', 10))^.Count, 0);
    try
      bob.Start('private', fInput, 0);
      Check(false, 'sharing a graph grants no access to the swarm');
    except
      on E: EGraph do
        Check(true);
    end;
    CheckEqual(fScript.Count, 1);
  finally
    alice := nil;
    bob := nil;
    a.Free;
    b.Free;
    server.Free;
  end;
end;

procedure TTestGraphSwarms.Interrupted;
var
  rec: TOrmGraphRun;
  id: Int64;
  i: integer;

  procedure Restart;
  begin
    fService := nil;
    fDb.Graphs.SaveRun(rec);
    fImpl := TGraphService.Create(fDb, fRegistry);
    fService := fImpl;
  end;

begin
  fService.PublishSwarm('audit', 1);
  fGraph.AddNode('ask', 'approval', '{"message":"Go?"}');
  fGraph.Links[0].Target := 'ask';
  fGraph.AddLink('ask', 'approved', 'team', 'in');
  fService.Save('inspect', fGraph.ToVariant);
  id := fService.Start('inspect', fInput, 0);
  for i := 1 to 100 do
  begin
    fRun := fService.Run(id);
    if _Safe(fRun)^.A['approvals']^.Count <> 0 then
      break;
    SleepHiRes(20);
  end;
  rec := TOrmGraphRun.Create;
  try
    Check(fDb.Graphs.LoadRun(id, rec));
    Check(rec.State = grRunning);
    Restart;
    CheckEqual(fImpl.Recover, 1);
    PublishReviewer(2);
    fService.SaveSwarmVersion('audit', Team(2), 1);
    fService.PublishSwarm('audit', 2);
    Restart;
    CheckEqual(fImpl.Recover, 0, 'a different team must not resume the work');
    CheckEqual(fScript.Count, 0);
  finally
    rec.Free;
  end;
end;

end.
