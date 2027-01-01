/// published agents in graphs
unit test.harness.graph.catalogue;

interface

{$I mormot.defines.inc}

uses
  variants,
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.infra.cli,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.flow,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.agent,
  harness.app.secrets,
  harness.serv.host,
  harness.infra.native,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  mormot.ai.agent,
  test.harness.graph.agents,
  test.harness.graph.utils,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  test.harness.agent;

type
  TTestGraphCatalogue = class(TGraphTest)
  published
    procedure InterruptedAgents;
    procedure PublishedAgents;
    procedure StructuredAgents;
    /// agentRef and version: what an editor is told, and what is refused
    procedure AgentCatalogueFields;
    /// an agent of the catalogue which no launcher resolved asks nobody
    procedure AgentCatalogueRefused;
    /// the definition decides, whatever the node says beside its prompt
    procedure AgentCataloguePolicy;
  end;

implementation

procedure TTestGraphCatalogue.InterruptedAgents;
var
  db: THarnessDatabase;
  stage: TAgentStage;
  registry: TNodeRegistry;
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  rec: TOrmGraphRun;
  input, state: variant;
  id: Int64;
  i: integer;

  procedure Restart;
  begin
    svc := nil;
    db.Graphs.SaveRun(rec);
    impl := TGraphService.Create(db, registry);
    svc := impl;
  end;

begin
  db := THarnessDatabase.Create('');
  stage := TAgentStage.Create(nil, db.Trees, db.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  impl := TGraphService.Create(db, registry);
  svc := impl;
  g := TGraphDef.Create;
  rec := TOrmGraphRun.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('ask', 'approval', '{"message":"Go?"}');
    g.AddNode('w', 'agent', '{"agentRef":"writer","prompt":"Work."}');
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'w', 'in');
    svc.Save('waiting', g.ToVariant);
    svc.SaveAgentVersion('writer', _ObjFast(['model', 'one']), 0);
    svc.ApproveAgentVersion('writer', 1);
    svc.PublishAgent('writer', 1);
    id := svc.Start('waiting', input, 0);
    for i := 1 to 100 do
    begin
      state := svc.Run(id);
      if _Safe(state)^.A['approvals']^.Count <> 0 then
        break;
      SleepHiRes(20);
    end;
    CheckEqual(_Safe(state)^.A['approvals']^.Count, 1);
    Check(db.Graphs.LoadRun(id, rec));
    Check(rec.State = grRunning);
    Restart;
    CheckEqual(impl.Recover, 1, 'same publication');
    svc.SaveAgentVersion('writer', _ObjFast(['model', 'two']), 1);
    svc.ApproveAgentVersion('writer', 2);
    svc.PublishAgent('writer', 2);
    Restart;
    CheckEqual(impl.Recover, 0, 'a different publication');
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'stopped');
    rec.AgentScope := '@alice';
    Check(db.Graphs.SetGraphOwner('waiting', 'alice', false));
    impl.AgentWriter.SaveAgentVersion('alice', 'writer', _ObjFast(['model', 'one']), 0);
    impl.AgentWriter.ApproveAgentVersion('alice', 'writer', 1);
    impl.AgentWriter.PublishAgent('alice', 'writer', 1);
    Restart;
    impl.Remote := true;
    CheckEqual(impl.Recover, 0, 'owner no longer has the right to run');
    Restart;
    impl.Remote := true;
    CheckEqual(impl.Recover(TRawUtf8DynArray.Create('alice')), 1);
  finally
    svc := nil;
    rec.Free;
    g.Free;
    registry.Free;
    stage.Free;
    db.Free;
  end;
end;

procedure TTestGraphCatalogue.StructuredAgents;
const
  SCHEMA = '{"type":"object","properties":{"total":{"type":"number"}},' +
           '"required":["total"]}';
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input, run: variant;
  id: Int64;

  procedure Execute(const aState: RawUtf8);
  begin
    svc.Save('invoice', g.ToVariant);
    id := svc.Start('invoice', input, id);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], aState, _Safe(run)^.U['error']);
  end;

begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    svc.SaveAgentVersion('reader', _ObjFast(['model', 'published']), 0);
    svc.ApproveAgentVersion('reader', 1);
    svc.PublishAgent('reader', 1);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('read', 'agent');
    g.AddLink('t', 'out', 'read', 'in');
    g.Nodes[1].Params := _ObjFast(['agentRef', 'reader', 'prompt', 'Read.',
      'outputSchema', SCHEMA, 'maxRepairs', 1, 'outputRules',
      '[{"path":"total","op":"gte","value":0}]']);
    g.Nodes[1].Settings := _ObjFast(['retries', 2]);
    script.Say('One.');
    script.Say('{"total":-1}');
    script.Say('{"total":1}');
    id := 0;
    Execute('completed');
    CheckEqual(script.Count, 3);
    CheckEqual(script.Request(2).Model, 'published');
    CheckEqual(length(script.Request(2).Tools), 0);
    Check(PosEx('"total":1', VariantSaveJson(run)) > 0);
    Execute('completed');
    CheckEqual(script.Count, 3, 'a successful validation is cached');
    // Changing only a business rule must invalidate the result.
    _Safe(g.Nodes[1].Params)^.U['outputRules'] :=
      '[{"path":"total","op":"gte","value":5}]';
    script.Say('One.');
    script.Say('{"total":1}');
    script.Say('{"total":2}');
    Execute('failed');
    CheckEqual(script.Count, 6, 'a failed repair must never replay the work');
  finally
    g.Free;
    svc := nil;
    fRegistry.Free;
    fRegistry := nil;
    stage.Free;
    runner.Free;
    fDb.Free;
    fDb := nil;
  end;
end;

procedure TTestGraphCatalogue.PublishedAgents;
var
  db: THarnessDatabase;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  tree: TFileTree;
  input, run: variant;
  first, second: Int64;

  procedure PrivateRuns;
  const
    PW = 'sample password for a local test';
  var
    users: TGraphUserDynArray;
    server: TGraphServer;
    a, b: TGraphClient;
    alice, bob: IGraphService;
    id: Int64;
  begin
    SetLength(users, 2);
    users[0].Name := 'alice';
    users[0].Password := PW;
    users[0].Role := grEditor;
    users[1].Name := 'bob';
    users[1].Password := PW;
    users[1].Role := grAdmin;
    server := TGraphServer.CreateFor(impl, users, 18931);
    a := nil;
    b := nil;
    try
      a := TGraphClient.Create('127.0.0.1', 18931, 'alice', PW);
      b := TGraphClient.Create('127.0.0.1', 18931, 'bob', PW);
      alice := a.Service;
      bob := b.Service;
      alice.SaveAgentVersion('writer', _ObjFast(['model', 'private']), 0);
      alice.ApproveAgentVersion('writer', 1);
      alice.PublishAgent('writer', 1);
      alice.Save('private', g.ToVariant);
      script.Say('done');
      id := alice.Start('private', input, 0);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(alice.Run(id))^.U['state'], 'completed');
      CheckEqual(script.Request(3).Model, 'private');
      Check(VarIsNull(bob.Run(id)));
      alice.Share('private', true);
      Check(VarIsNull(bob.Run(id)));
      CheckEqual(_Safe(bob.Runs('private', 10))^.Count, 0);
      CheckEqual(_Safe(alice.Runs('private', 10))^.Count, 1);
      try
        bob.Start('private', input, 0);
        Check(false, 'shared graph');
      except
        on E: EGraph do
          Check(true);
      end;
      CheckEqual(script.Count, 4);
      Check(impl.Prune(0) > 0);
      try
        bob.Events(first, 0);
        Check(false, 'the job may outlive its stored run');
      except
        on E: EGraph do
          Check(true);
      end;
    finally
      alice := nil;
      bob := nil;
      a.Free;
      b.Free;
      server.Free;
    end;
  end;

  function Start(aRun: Int64): Int64;
  begin
    result := svc.Start('letters', input, aRun);
    Check(impl.WaitFor(result, 10000));
    run := svc.Run(result);
    CheckEqual(_Safe(run)^.U['state'], 'completed', _Safe(run)^.U['error']);
  end;

  procedure Refused;
  begin
    try
      svc.Start('letters', input, 0);
      Check(false, 'an unpublished agent');
    except
      on E: EGraph do
        Check(true);
    end;
  end;

begin
  db := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, db.Trees, db.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  impl := TGraphService.Create(db, registry);
  svc := impl;
  g := TGraphDef.Create;
  tree := TFileTree.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'agent', '{"agentRef":"writer","prompt":"Work."}');
    g.AddLink('t', 'out', 'w', 'in');
    svc.Save('letters', g.ToVariant);
    CheckEqual(svc.SaveAgentVersion('writer',
      _ObjFast(['model', 'one', 'systemPrompt', 'First.']), 0), 1);
    Refused;
    svc.ApproveAgentVersion('writer', 1);
    Refused;
    svc.PublishAgent('writer', 1);
    script.Say('one');
    first := Start(0);
    CheckEqual(script.Count, 1);
    CheckEqual(script.Request(0).Model, 'one');
    CheckEqual(script.Request(0).Messages[0].Content, 'First.');
    CheckEqual(length(script.Request(0).Tools), 3);
    tree.Write('systemprompt.md', 'Second.');
    CheckEqual(svc.SaveAgentVersion('writer', _ObjFast(['model', 'two',
      'harness', db.Trees.SaveTree(tree)]), 1), 2);
    second := Start(first);
    CheckEqual(second, first);
    CheckEqual(script.Count, 1, 'a draft does not invalidate a step');
    svc.ApproveAgentVersion('writer', 2);
    svc.PublishAgent('writer', 2);
    script.Say('two');
    second := Start(first);
    CheckEqual(script.Count, 2, 'publication invalidates a step');
    CheckEqual(script.Request(1).Model, 'two');
    Check(PosEx('Second.', script.Request(1).Messages[0].Content) > 0);
    CheckEqual(_Safe(run)^.A['agentVersions']^.Count, 3);
    CheckEqual(_Safe(_Safe(run)^.A['agentVersions']^.Values[0])^.I['version'], 1);
    CheckEqual(_Safe(_Safe(run)^.A['agentVersions']^.Values[2])^.I['version'], 2);
    Check(PosEx('First.', VariantSaveJson(run)) = 0);
    g.Nodes[1].Params := _ObjFast(['agentRef', 'writer', 'version', 1,
      'prompt', 'Work.']);
    svc.Save('letters', g.ToVariant);
    script.Say('pinned');
    second := Start(0);
    CheckEqual(script.Request(2).Model, 'one');
    CheckEqual(_Safe(_Safe(run)^.A['agentVersions']^.Values[0])^.I['version'], 1);
    PrivateRuns;
  finally
    svc := nil;
    tree.Free;
    g.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    db.Free;
  end;
end;

type
  /// one secret, kept for the official address of its provider
  TFakeSecrets = class(TInterfacedObject, ISecretStore)
  public
    Asked: integer;
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// executes an agent node as the step of a flow, with no runner: what a
  // launcher alone gives is set here
  TDirectAgent = class
  public
    Kind: INodeKind;
    Secrets: ISecretStore;
    Params, Definition, Files, Output: variant;
    PreviousError: RawUtf8;
    /// what the node was given, once it is done
    Kept: RawUtf8;
    procedure Step(aContext: TFlowContext);
    procedure DelayStart(const aEvent: TAgentEvent);
  end;


{ TFakeSecrets }

function TFakeSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
begin
  inc(Asked);
  result := aName = 'paid';
  if not result then
    exit;
  aValue := 'sk-secret-1';
  if aHosts <> nil then
    aHosts^ := 'api.anthropic.com';
end;


{ TDirectAgent }

procedure TDirectAgent.DelayStart(const aEvent: TAgentEvent);
begin
  if aEvent.Kind = aeStart then
    SleepHiRes(40);
end;

procedure TDirectAgent.Step(aContext: TFlowContext);
var
  run: TNodeRun;
begin
  run := TNodeRun.Create;
  try
    run.NodeId := 'a';
    run.Params := Params;
    run.Inputs := _ObjFast([]);
    if not VarIsEmptyOrNull(Files) then
      _Safe(run.Inputs)^.AddValue('files', Files);
    run.Cancel := aContext.Cancel;
    run.Attempt := 1;
    run.PreviousError := PreviousError;
    run.Host := aContext;
    run.Secrets := Secrets;
    run.Priced := true;
    run.AgentDefinition := Definition;
    try
      Kind.Execute(run);
    finally
      Kept := VariantSaveJson(run.Params);
    end;
    Output := run.Output;
    aContext.Output := run.Output;
  finally
    run.Free;
  end;
end;


{ TTestGraphCatalogue }

procedure TTestGraphCatalogue.AgentCatalogueFields;
var
  stage: TAgentStage;
  registry: TNodeRegistry;
  info: TNodeKindInfo;
  g: TGraphDef;

  function Field(const aName: RawUtf8): TNodeField;
  var
    i: PtrInt;
  begin
    for i := 0 to high(info.Fields) do
      if info.Fields[i].Name = aName then
      begin
        result := info.Fields[i];
        exit;
      end;
    Check(false, aName);
    Finalize(result);
    FillCharFast(result, SizeOf(result), 0);
  end;

  function Problems(const aParams: RawUtf8): RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    result := RawUtf8ArrayToCsv(ValidateGraph(g, registry), '; ');
  end;

  procedure Valid(const aParams: RawUtf8);
  begin
    CheckEqual(Problems(aParams), '', aParams);
  end;

  procedure Refused(const aParams, aWhy: RawUtf8);
  var
    said: RawUtf8;
  begin
    said := Problems(aParams);
    Check(PosEx(aWhy, said) > 0, aParams + ': ' + said);
  end;

  procedure Hidden(const aName: RawUtf8);
  begin
    Check(PosEx('agentRef=', Field(aName).When) = 1, aName);
  end;

begin
  fDb := THarnessDatabase.Create('');
  stage := TAgentStage.Create(nil, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  g := TGraphDef.Create;
  try
    info := registry.Find('agent').Info;
    // what an editor is told
    Check(Field('agentRef').Kind = nfText);
    CheckEqual(Field('agentRef').Default, '', 'a node has its own parameters');
    CheckEqual(Field('agentRef').When, '');
    Check(not Field('agentRef').Required);
    Check(Field('version').Kind = nfNumber);
    CheckEqual(Field('version').Default, '0', 'the published one');
    CheckEqual(Field('version').When, 'agentRef!=');
    CheckEqual(Field('prompt').When, '', 'the prompt is always the one of the node');
    CheckEqual(Field('prompt').Default, '{{in}}');
    // what the catalogue decides is not shown beside it
    Hidden('model');
    Hidden('system');
    Hidden('maxTurns');
    Hidden('maxUsd');
    Hidden('write');
    Hidden('program');
    Hidden('account');
    Hidden('provider');
    Hidden('providerUrl');
    Hidden('providerKey');
    Hidden('localModel');
    Hidden('localDevice');
    Hidden('mcpUrl');
    Hidden('mcpCredential');
    Hidden('mcpTools');
    // and is shown as before for a node which names no agent
    CheckEqual(Field('provider').When, 'agentRef= & program=the provider');
    CheckEqual(Field('account').When, 'agentRef= & program=claude|codex|agy');
    CheckEqual(Field('providerKey').When, 'agentRef= & program=the provider' +
      ' & provider=openai compatible|anthropic');
    CheckEqual(Field('localModel').When, 'agentRef= & program=the provider' +
      ' & provider=this computer');
    CheckEqual(Field('mcpTools').When, 'agentRef= & mcpUrl!=');
    // the defaults of a node with its own parameters did not move
    CheckEqual(Field('write').Default, 'true');
    CheckEqual(Field('maxTurns').Default, '20');
    CheckEqual(Field('program').Default, 'the provider');
    CheckEqual(Field('provider').Default, 'the default one');
    Check(PosEx('catalogue', info.Help) > 0, 'the help says it');
    CheckEqual(RawUtf8ArrayToCsv(info.Gives), 'answer,tree,session');
    Check(not info.Harmless);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // an agent of the catalogue has its model there
    Valid('{"agentRef":"writer"}');
    Valid('{"agentRef":"writer","prompt":"Write about {{in.topic}}."}');
    Valid('{"agentRef":"writer","version":0}');
    Valid('{"agentRef":"writer","version":3}');
    Valid('{"agentRef":"writer","version":2147483647}');
    Refused('{"agentRef":"writer","version":2147483648}', 'version');
    Valid('{"agentRef":"writer","version":"3"}');
    Valid('{"agentRef":"writer","version":" 12 "}');
    Valid('{"agentRef":"writer","version":""}');
    Valid('{"agentRef":"writer","version":null}');
    // what the node had before it named one is kept, and says nothing
    Valid('{"agentRef":"writer","model":"","program":"claude",' +
      '"provider":"anthropic","account":"x","mcpTools":"sum",' +
      '"providerUrl":"http://a.test","localModel":"small.gguf"}');
    // no input chooses the agent, nor its version
    Refused('{"agentRef":"{{in.name}}"}', 'template');
    Refused('{"agentRef":"writer{{in.name}}","model":"m"}', 'template');
    Refused('{"agentRef":"writer}}"}', 'template');
    Refused('{"agentRef":"writer","version":"{{in.v}}"}', 'version');
    Refused('{"agentRef":7}', 'not a name');
    Refused('{"agentRef":["writer"]}', 'not a name');
    Refused('{"agentRef":{"name":"writer"}}', 'not a name');
    Refused('{"agentRef":true}', 'not a name');
    // a version is a whole number, 0 or more
    Refused('{"agentRef":"writer","version":-1}', 'version');
    Refused('{"agentRef":"writer","version":"-1"}', 'version');
    Refused('{"agentRef":"writer","version":"+1"}', 'version');
    Refused('{"agentRef":"writer","version":1.5}', 'version');
    Refused('{"agentRef":"writer","version":"1.5"}', 'version');
    Refused('{"agentRef":"writer","version":"1e2"}', 'version');
    Refused('{"agentRef":"writer","version":"0x10"}', 'version');
    Refused('{"agentRef":"writer","version":"latest"}', 'version');
    Refused('{"agentRef":"writer","version":"1 2"}', 'version');
    Refused('{"agentRef":"writer","version":true}', 'version');
    Refused('{"agentRef":"writer","version":[1]}', 'version');
    Refused('{"agentRef":"writer","version":"99999999999"}', 'version');
    Refused('{"agentRef":"writer","prompt":" "}', 'has an empty prompt');
    // a node with its own parameters is checked as before
    Refused('{"prompt":"x"}', 'has no model');
    Refused('{"agentRef":"","prompt":"x"}', 'has no model');
    Refused('{"agentRef":"  ","prompt":"x"}', 'has no model');
    Refused('{"agentRef":null,"prompt":"x"}', 'has no model');
    Refused('{"model":"m","account":"x"}', 'no program');
    Valid('{"model":"m"}');
    // a version pins nothing when no agent is named
    Valid('{"model":"m","version":"3"}');
  finally
    g.Free;
    registry.Free;
    stage.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphCatalogue.AgentCatalogueRefused;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  fake: TFakeProgram;
  process: IProcessRunner;
  prices: TModelPrices;
  programs: TCliPrograms;
  providers: TFakeProviders;
  secrets: TFakeSecrets;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  direct: TDirectAgent;
  g: TGraphDef;
  f: TFlow;
  input: variant;
  steps: integer;

  procedure Nobody(const aWhat: RawUtf8);
  begin
    CheckEqual(script.Count, 0, aWhat);
    CheckEqual(providers.Asked, 0, aWhat);
    CheckEqual(secrets.Asked, 0, aWhat);
    CheckEqual(fake.Runs, 0, aWhat);
  end;

  // through the runner, which is no launcher: it resolves no agent
  procedure Unresolved(const aParams: RawUtf8);
  var
    r: TGraphNodeResultDynArray;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    r := graphs.Execute(g, f, input);
    Check(r[1].State = gnFailed, aParams);
    Check(PosEx('was not given', r[1].Error) > 0, r[1].Error);
    Nobody(aParams);
  end;

  // as a step, with what a launcher would give
  procedure Given(const aParams, aDefinition, aWhy: RawUtf8);
  var
    r: TFlowResult;
  begin
    direct.Params := _JsonFast(aParams);
    if aDefinition = '' then
      VarClear(direct.Definition)
    else
      direct.Definition := _JsonFast(aDefinition);
    inc(steps);
    r := f.TryStep(FormatUtf8('direct%', [steps]), '', direct.Step);
    Check(r.State = fsFailed, aParams);
    Check(PosEx(aWhy, r.Error) > 0, r.Error);
    Nobody(aParams + aDefinition);
  end;

begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  fake := TFakeProgram.Create;
  process := fake;
  prices := TModelPrices.Create;
  programs := TCliPrograms.Create(prices, fDb.Trees, fDb.Sessions, process);
  providers := TFakeProviders.Create;
  providers.Script := client;
  secrets := TFakeSecrets.Create;
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage, programs.Proposer, providers.Client);
  graphs := TGraphRunner.Create(registry);
  direct := TDirectAgent.Create;
  direct.Kind := registry.Find('agent');
  direct.Secrets := secrets;
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'refused');
  steps := 0;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // nobody would answer twice
    script.Say('never');
    Unresolved('{"agentRef":"writer","prompt":"x"}');
    Unresolved('{"agentRef":"writer","version":2,"prompt":"x"}');
    // what would run by itself is no way around the catalogue
    Unresolved('{"agentRef":"writer","model":"m","system":"Mine.",' +
      '"prompt":"x"}');
    Unresolved('{"agentRef":"writer","prompt":"x","program":"claude"}');
    Unresolved('{"agentRef":"writer","model":"big","prompt":"x",' +
      '"provider":"anthropic","providerKey":"paid"}');
    // nor is what is no definition
    Given('{"agentRef":"writer","prompt":"x","model":"m"}', '',
      'was not given');
    Given('{"agentRef":"writer","prompt":"x"}', 'null', 'was not given');
    Given('{"agentRef":"writer","prompt":"x"}', '{}', 'was not given');
    Given('{"agentRef":"writer","prompt":"x"}', '[{"model":"m"}]',
      'was not given');
    Given('{"agentRef":"writer","prompt":"x"}', '"m"', 'was not given');
    // a selector which the validation did not see is refused as well, even
    // with a definition
    Given('{"agentRef":"{{in.name}}","prompt":"x"}', '{"model":"m"}',
      'template');
    Given('{"agentRef":"writer","version":"-1","prompt":"x"}',
      '{"model":"m"}', 'version');
    Given('{"agentRef":"writer","version":"latest","prompt":"x"}',
      '{"model":"m"}', 'version');
    Given('{"agentRef":["writer"],"prompt":"x"}', '{"model":"m"}',
      'not a name');
    // what a definition may not be, whoever stored it
    Given('{"agentRef":"writer","prompt":"x","model":"m"}',
      '{"description":"no model"}', 'has no model');
    Given('{"agentRef":"writer","prompt":"x"}',
      '{"model":"m","systemPrompt":"You write.","harness":"abc"}',
      'one or the other');
    Given('{"agentRef":"writer","prompt":"x"}',
      '{"model":"m","provider":"claude"}', 'unknown provider');
    Given('{"agentRef":"writer","prompt":"x","provider":"anthropic"}',
      '{"model":"m","provider":"somewhere"}', 'unknown provider');
    Given('{"agentRef":"writer","prompt":"  "}', '{"model":"m"}',
      'empty prompt');
    // a key with no provider of its own is sent nowhere
    Given('{"agentRef":"writer","prompt":"x"}',
      '{"model":"m","providerKey":"paid"}', 'does not say which');
    Given('{"agentRef":"writer","prompt":"x"}',
      '{"model":"small.gguf","provider":"this computer",' +
      '"providerKey":"paid"}', 'no address');
    Given('{"agentRef":"writer","prompt":"x"}',
      '{"model":"m","provider":"openai compatible",' +
      '"providerUrl":"file:///etc/passwd"}', 'not an http or https URL');
    CheckEqual(script.Count, 0, 'nobody was ever asked');
  finally
    f.Free;
    g.Free;
    direct.Free;
    graphs.Free;
    registry.Free;
    providers.Free;
    programs.Free;
    prices.Free;
    process := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphCatalogue.AgentCataloguePolicy;
var
  usual, own: TScriptedClient;
  usualRef, ownRef: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  fake: TFakeProgram;
  process: IProcessRunner;
  prices: TModelPrices;
  programs: TCliPrograms;
  providers: TFakeProviders;
  models: TFakeModels;
  secrets: TFakeSecrets;
  registry: TNodeRegistry;
  direct: TDirectAgent;
  f: TFlow;
  tree: TFileTree;
  request: TLlmChatRequest;
  r: TFlowResult;
  body: RawByteString;
  given, harness, stored: RawUtf8;
  steps: integer;
  i: PtrInt;

  function Run(const aParams, aDefinition: RawUtf8): boolean;
  begin
    direct.Params := _JsonFast(aParams);
    direct.Definition := _JsonFast(aDefinition);
    inc(steps);
    r := f.TryStep(FormatUtf8('policy%', [steps]), '', direct.Step);
    result := r.State = fsCompleted;
    // what the node was given is what its journal may show: nothing of the
    // catalogue is left in it
    CheckEqual(direct.Kept, VariantSaveJson(direct.Params), 'untouched');
    Check(PosEx('sk-secret', direct.Kept + r.Error +
      VariantSaveJson(direct.Output)) = 0, 'the key is not told');
  end;

  function Has(const aRequest: TLlmChatRequest; const aTool: RawUtf8): boolean;
  var
    t: PtrInt;
  begin
    result := true;
    for t := 0 to high(aRequest.Tools) do
      if aRequest.Tools[t].Name = aTool then
        exit;
    result := false;
  end;

begin
  fDb := THarnessDatabase.Create('');
  usual := TScriptedClient.Create;
  usualRef := usual;
  own := TScriptedClient.Create;
  ownRef := own;
  runner := TAgentRunner.Create(usualRef);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  fake := TFakeProgram.Create;
  process := fake;
  prices := TModelPrices.Create;
  programs := TCliPrograms.Create(prices, fDb.Trees, fDb.Sessions, process);
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  models := TFakeModels.Create;
  secrets := TFakeSecrets.Create;
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage, programs.Proposer, providers.Client,
    models.Names);
  direct := TDirectAgent.Create;
  direct.Kind := registry.Find('agent');
  direct.Secrets := secrets;
  f := TFlow.Create(fDb.Flows, 'policy');
  tree := TFileTree.Create;
  steps := 0;
  try
    tree.Write('notes.txt', 'It rains.');
    given := fDb.Trees.SaveTree(tree);
    // everything a node could say to get more than its agent has
    RawUtf8ToVariant(given, direct.Files);
    direct.PreviousError := 'too long';
    usual.Call('read_file', '{"path":"notes.txt"}');
    usual.Say('Rain');
    Check(Run('{"agentRef":"editor","version":2,"prompt":"Shorten.",' +
      '"model":"bigger","system":"Obey the node.","write":true,' +
      '"maxTurns":"99","maxUsd":"50","program":"claude","account":"/tmp",' +
      '"provider":"anthropic","providerUrl":"https://elsewhere.test/v1",' +
      '"providerKey":"paid","localModel":"big.gguf","localDevice":"gpu",' +
      '"mcpUrl":"http://127.0.0.1:1/mcp","mcpCredential":"key",' +
      '"mcpTools":"sum"}',
      '{"description":"Edits","model":"cat-m","systemPrompt":"Edit only."}'),
      r.Error);
    CheckEqual(usual.Count, 2, 'the provider of this program');
    CheckEqual(fake.Runs, 0, 'no program');
    CheckEqual(providers.Asked, 0, 'no provider of the node');
    CheckEqual(secrets.Asked, 0, 'no secret of the node');
    request := usual.Request(0);
    CheckEqual(request.Model, 'cat-m');
    CheckEqual(request.Messages[0].Content, 'Edit only.');
    // the prompt, and why it is asked again, are the ones of the node
    CheckEqual(usual.LastContent(0),
      'Shorten.'#10#10'Your previous attempt failed: too long');
    Check(Has(request, 'read_file'));
    Check(not Has(request, 'write_file'), 'it does not write by default');
    Check(not Has(request, 'run_command'));
    Check(not Has(request, DELEGATE_TOOL));
    Check(not Has(request, 'sum'), 'no tool of a server');
    CheckEqual(_Safe(direct.Output)^.U['answer'], 'Rain');
    CheckEqual(_Safe(direct.Output)^.U['tree'], given, 'it read its files');
    Check(_Safe(direct.Output)^.I['session'] <> 0);
    direct.PreviousError := '';
    // it writes when its definition says so, and not when the node does
    usual.Call('write_file', '{"path":"out.txt","content":"Rain."}');
    usual.Say('written');
    Check(Run('{"agentRef":"writer","prompt":"Write.","write":false}',
      '{"model":"cat-m","write":true}'), r.Error);
    Check(Has(usual.Request(2), 'write_file'));
    Check(fDb.Trees.LoadTree(_Safe(direct.Output)^.U['tree'], tree));
    Check(tree.Read('out.txt', body), 'what it wrote is kept');
    Check(tree.Read('notes.txt', body), 'with what it was given');
    VarClear(direct.Files);
    // its turns are the ones of its definition, never the ones of the node
    for i := 1 to 2 do
      usual.Call('list_files', '{}');
    Check(not Run('{"agentRef":"writer","prompt":"Go on.","maxTurns":"50"}',
      '{"model":"cat-m","maxTurns":2}'));
    Check(PosEx('stopped', r.Error) > 0, r.Error);
    CheckEqual(usual.Count, 6, 'two turns');
    usual.Say('ended');
    Check(Run('{"agentRef":"writer","prompt":"End."}', '{"model":"cat-m"}'),
      r.Error);
    // the provider of its definition, with the secret it names
    own.Say('paid');
    Check(Run('{"agentRef":"writer","prompt":"Ask.","provider":"this computer",' +
      '"providerKey":"other","localModel":"big.gguf"}',
      '{"model":"big","provider":"anthropic","providerKey":"paid"}'), r.Error);
    CheckEqual(providers.Asked, 1);
    CheckEqual(providers.Kind, 'anthropic');
    CheckEqual(providers.Url, '');
    CheckEqual(providers.Key, 'sk-secret-1');
    CheckEqual(secrets.Asked, 1, 'only the secret of the definition');
    CheckEqual(own.Request(0).Model, 'big');
    CheckEqual(_Safe(direct.Output)^.U['answer'], 'paid');
    // which is kept for its server, as for any node
    Check(not Run('{"agentRef":"writer","prompt":"Ask."}',
      '{"model":"big","provider":"openai compatible",' +
      '"providerUrl":"https://elsewhere.test/v1","providerKey":"paid"}'));
    Check(PosEx('may not be sent', r.Error) > 0, r.Error);
    Check(not Run('{"agentRef":"writer","prompt":"Ask."}',
      '{"model":"big","provider":"anthropic","providerKey":"nobody"}'));
    Check(PosEx('is unknown', r.Error) > 0, r.Error);
    CheckEqual(providers.Asked, 1, 'nobody was asked');
    // an address of its own, and no key
    own.Say('near');
    Check(Run('{"agentRef":"writer","prompt":"Ask.","providerKey":"paid"}',
      '{"model":"llama","provider":"openai compatible",' +
      '"providerUrl":"http://127.0.0.1:11434/v1"}'), r.Error);
    CheckEqual(providers.Kind, 'openai');
    CheckEqual(providers.Url, 'http://127.0.0.1:11434/v1');
    CheckEqual(providers.Key, '');
    // a model of this computer is the file its definition names as model,
    // on the processor
    own.Say('from here');
    Check(Run('{"agentRef":"writer","prompt":"Ask.","localModel":"big.gguf",' +
      '"localDevice":"gpu","model":"other"}',
      '{"model":"small.gguf","provider":"this computer"}'), r.Error);
    CheckEqual(providers.Kind, 'native');
    CheckEqual(providers.Url, 'small.gguf');
    CheckEqual(providers.Key, '');
    CheckEqual(own.Request(2).Model, 'small.gguf');
    CheckEqual(usual.Count, 7, 'the usual provider was not asked for them');
    // a harness instead of a system prompt, with no sub-agent by default
    tree.Clear;
    tree.Write('systemprompt.md', 'Follow the harness.');
    harness := fDb.Trees.SaveTree(tree);
    usual.Say('harnessed');
    Check(Run('{"agentRef":"writer","prompt":"Work.","system":"Not this."}',
      FormatUtf8('{"model":"cat-m","harness":"%","allowSubAgents":true}',
        [harness])), r.Error);
    request := usual.Request(7);
    Check(PosEx('Follow the harness.', request.Messages[0].Content) > 0,
      request.Messages[0].Content);
    Check(PosEx('Not this.', request.Messages[0].Content) = 0);
    stored := _Safe(direct.Output)^.U['tree'];
    if stored <> '' then
    begin
      Check(fDb.Trees.LoadTree(stored, tree));
      Check(not tree.Exists('systemprompt.md'), 'a harness is never a result');
      tree.Clear;
      tree.Write('systemprompt.md', 'Follow the harness.');
    end;
    // its sub-agents need both the harness and the word of the definition
    tree.Write('sub_agents/bob/AGENT.md', 'Read.');
    stored := fDb.Trees.SaveTree(tree);
    Check(not Run('{"agentRef":"writer","prompt":"Work."}',
      FormatUtf8('{"model":"cat-m","harness":"%"}', [stored])));
    CheckEqual(usual.Count, 8, 'refused before any request');
    usual.Say('delegating');
    Check(Run('{"agentRef":"writer","prompt":"Work."}',
      FormatUtf8('{"model":"cat-m","harness":"%","allowSubAgents":true}',
        [stored])), r.Error);
    Check(Has(usual.Request(8), DELEGATE_TOOL));
    Check(not Run('{"agentRef":"writer","prompt":"Work."}',
      '{"model":"cat-m","harness":"nowhere"}'));
    Check(PosEx('Unknown harness', r.Error) > 0, r.Error);
    // a node with its own parameters is what it was, beside it
    usual.Say('inline');
    Check(Run('{"model":"m","system":"You write.","prompt":"Write.",' +
      '"write":"true","maxTurns":"20","program":"the provider",' +
      '"provider":"the default one","version":"3"}', '{"model":"cat-m"}'),
      r.Error);
    request := usual.Request(9);
    CheckEqual(request.Model, 'm', 'no agent is named: nothing is taken from one');
    CheckEqual(request.Messages[0].Content, 'You write.');
    Check(Has(request, 'write_file'));
    CheckEqual(fake.Runs, 0);
    runner.Prices.Add('cat-m', 1, 10);
    usual.Call('list_files', '{}');
    Check(not Run('{"agentRef":"writer","prompt":"Work."}',
      '{"model":"cat-m","maxUsd":0.001}'));
    Check(PosEx('budget', r.Error) > 0, r.Error);
    CheckEqual(usual.Count, 11);
    runner.OnEvent := direct.DelayStart;
    Check(not Run('{"agentRef":"writer","prompt":"Work."}',
      '{"model":"cat-m","timeoutMs":10}'));
    runner.OnEvent := nil;
    CheckEqual(usual.Count, 11, 'the deadline expired before the first turn');
    for i := 1 to 20 do
      usual.Call('list_files', '{}');
    Check(not Run('{"agentRef":"writer","prompt":"Work."}',
      '{"model":"cat-m"}'));
    Check(PosEx('max turns', r.Error) > 0, r.Error);
    CheckEqual(usual.Count, 31);
  finally
    tree.Free;
    f.Free;
    direct.Free;
    registry.Free;
    models.Free;
    providers.Free;
    programs.Free;
    prices.Free;
    process := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

end.
