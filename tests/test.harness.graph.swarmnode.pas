/// regression tests of the swarm node: what it is told, and who it builds
unit test.harness.graph.swarmnode;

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
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.flow,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.trigger,
  harness.app.nodes.agent,
  harness.app.nodes.swarm,
  harness.app.agent.delegation,
  harness.infra.store.orm,
  test.harness.agent,
  test.harness.graph.agents,
  test.harness.graph.utils;

type
  /// what a test does with the members a swarm node builds
  TOnSwarmProbe = procedure(aRoot: TAgent; const aDefinition: variant;
    aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent) of object;

  /// a swarm node whose runtime is the test: nobody delegates by itself
  TProbedSwarmNode = class(TSwarmNode)
  protected
    procedure Attach(aRoot: TAgent; const aDefinition: variant;
      aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent); override;
  public
    Attached: integer;
    OnProbe: TOnSwarmProbe;
  end;

  /// the swarm node: its fields, what it refuses, and the agents it makes
  TTestGraphSwarmNode = class(TGraphTest)
  protected
    fUsual, fOwn: TScriptedClient;
    fAgents: TAgentRunner;
    fScene: integer;
    fRootName, fRootModel, fRootSystem, fGiven: RawUtf8;
    fRootUsd: double;
    fRootTurns: integer;
    fRootWrites, fRootHasClient: boolean;
    /// what stands for the runtime of the delegations
    procedure Probe(aRoot: TAgent; const aDefinition: variant;
      aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent);
    function Has(aAgent: TAgent; const aTool: RawUtf8): boolean;
    function Unbuilt(const aBuild: TBuildSwarmAgent; const aName: RawUtf8): boolean;
  published
    /// swarmRef, version and entryPoint: what an editor is told, and what is
    // refused
    procedure SwarmFields;
    /// a swarm which no launcher resolved, or which is not one, asks nobody
    procedure SwarmRefused;
    /// the entry agent works on the files of the step, each other one on its
    // own copy, with the rights and the provider of its definition
    procedure SwarmMembers;
  end;


implementation

const
  SWARM = '{"members":[' +
    '{"agent":"Manager","version":1,"definition":{"model":"m-man",' +
      '"systemPrompt":"You manage.","write":true,"maxUsd":5}},' +
    '{"agent":"reviewer","version":2,"definition":{"model":"m-rev",' +
      '"systemPrompt":"You review.","write":true,"provider":"anthropic",' +
      '"providerKey":"TOKEN_X","maxTurns":3}},' +
    '{"agent":"reader","version":1,"definition":{"model":"m-read",' +
      '"systemPrompt":"You read."}},' +
    '{"agent":"loner","version":1,"definition":{"model":"m-lone",' +
      '"provider":"anthropic","providerKey":"nobody"}}],' +
    '"entryPoints":["manager","reader"],' +
    '"communicationFlows":[' +
      '{"from":"manager","to":"Reviewer","mode":"delegate"},' +
      '{"from":"reviewer","to":"reader","mode":"delegate"}],' +
    '"maxDepth":4,"maxCalls":16,"maxUsd":2}';

type
  /// the secrets of the tests, and how many times one was asked
  TCountedSecrets = class(TInterfacedObject, ISecretStore)
  public
    Asked: integer;
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// executes a swarm node as the step of a flow, with what a launcher gives
  TDirectSwarm = class
  public
    Kind: INodeKind;
    Secrets: ISecretStore;
    Params, Definition, Files, Output: variant;
    PreviousError: RawUtf8;
    /// what the node was given, once it is done
    Kept: RawUtf8;
    procedure Step(aContext: TFlowContext);
  end;


{ TCountedSecrets }

function TCountedSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
begin
  inc(Asked);
  if aHosts <> nil then
    aHosts^ := '';
  result := aName = 'TOKEN_X';
  if result then
    aValue := 's3cr3t';
end;


{ TDirectSwarm }

procedure TDirectSwarm.Step(aContext: TFlowContext);
var
  run: TNodeRun;
begin
  run := TNodeRun.Create;
  try
    run.NodeId := 's';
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


{ TProbedSwarmNode }

procedure TProbedSwarmNode.Attach(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent);
begin
  inc(Attached);
  if Assigned(OnProbe) then
    OnProbe(aRoot, aDefinition, aRootCanWrite, aBuild);
end;


{ TTestGraphSwarmNode }

function TTestGraphSwarmNode.Has(aAgent: TAgent; const aTool: RawUtf8): boolean;
var
  tools: TLlmToolDynArray;
  i: PtrInt;
begin
  result := true;
  tools := aAgent.Tools;
  for i := 0 to high(tools) do
    if tools[i].Name = aTool then
      exit;
  result := false;
end;

function TTestGraphSwarmNode.Unbuilt(const aBuild: TBuildSwarmAgent;
  const aName: RawUtf8): boolean;
var
  agent: TAgent;
begin
  result := false;
  agent := nil;
  try
    try
      agent := aBuild(aName, true);
    except
      on E: EGraph do
        result := true;
    end;
  finally
    agent.Free;
  end;
end;

procedure TTestGraphSwarmNode.Probe(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent);
var
  agent: TAgent;
  session: TOrmAgentSession;
  n: integer;
begin
  fRootName := aRoot.Name;
  fRootModel := aRoot.Model;
  fRootSystem := aRoot.SystemPrompt;
  fRootUsd := aRoot.Limits.MaxUsd;
  fRootTurns := aRoot.Limits.MaxTurns;
  fRootWrites := aRootCanWrite;
  fRootHasClient := aRoot.Client <> nil;
  fGiven := VariantSaveJson(aDefinition);
  Check(not Has(aRoot, 'run_command'), 'the entry agent runs nothing');
  Check(not Has(aRoot, DELEGATE_TOOL), 'the node adds no delegation by itself');
  CheckEqual(ord(Has(aRoot, 'write_file')), ord(aRootCanWrite));
  case fScene of
    1:
      begin
        // who writes, asked by who writes: it has its own provider and limits
        n := fOwn.Count;
        agent := aBuild('REVIEWER', true);
        try
          Check(agent <> aRoot);
          CheckEqual(agent.Name, 'reviewer', 'as its member names it');
          CheckEqual(agent.Model, 'm-rev');
          CheckEqual(agent.SystemPrompt, 'You review.');
          CheckEqual(agent.Limits.MaxTurns, 3);
          Check(agent.Client <> nil, 'the provider of its definition');
          Check(Has(agent, 'read_file'));
          Check(Has(agent, 'write_file'));
          Check(not Has(agent, 'run_command'), 'it never runs a program');
          Check(not Has(agent, DELEGATE_TOOL), 'no sub-agent of a harness');
          fOwn.Call('write_file', '{"path":"child.txt","content":"Seen."}');
          fOwn.Call('read_file', '{"path":"notes.txt"}');
          fOwn.Say('reviewed');
          session := fAgents.Run(agent, 'Review.');
          try
            Check(session.Stop = asCompleted, session.Error);
            CheckEqual(session.Answer, 'reviewed');
          finally
            session.Free;
          end;
          CheckEqual(fOwn.Count, n + 3);
          CheckEqual(fOwn.Request(n).Model, 'm-rev');
          Check(PosEx('It rains.', fOwn.LastContent(n + 2)) > 0,
            'it reads what the step was given');
        finally
          agent.Free;
        end;
        // asked by who may not write, it does not either: and what it wrote
        // before is not there, since each work has its own files
        agent := aBuild('reviewer', false);
        try
          Check(Has(agent, 'read_file'));
          Check(not Has(agent, 'write_file'), 'no more than who asks');
          fOwn.Call('read_file', '{"path":"child.txt"}');
          fOwn.Say('nothing');
          session := fAgents.Run(agent, 'Review again.');
          try
            Check(session.Stop = asCompleted, session.Error);
          finally
            session.Free;
          end;
          Check(PosEx('no such file', fOwn.LastContent(n + 4)) > 0,
            fOwn.LastContent(n + 4));
        finally
          agent.Free;
        end;
        // who does not write, whoever asks
        agent := aBuild('reader', true);
        try
          CheckEqual(agent.Model, 'm-read');
          Check(agent.Client = nil, 'the provider of this program');
          CheckEqual(agent.Limits.MaxTurns, 20, 'as an agent which says nothing');
          Check(Has(agent, 'read_file'));
          Check(not Has(agent, 'write_file'), 'no more than its definition');
        finally
          agent.Free;
        end;
        // who the entry agent never reaches, and who is not there
        Check(Unbuilt(aBuild, 'loner'));
        Check(Unbuilt(aBuild, 'nobody'));
        Check(Unbuilt(aBuild, ''));
      end;
    2:
      begin
        // from the reader, nobody is reached
        Check(Unbuilt(aBuild, 'reviewer'));
        Check(Unbuilt(aBuild, 'manager'));
      end;
  end;
end;

procedure TTestGraphSwarmNode.SwarmFields;
var
  stage: TAgentStage;
  registry: TNodeRegistry;
  info: TNodeKindInfo;
  g: TGraphDef;
  name, entry: RawUtf8;
  version: integer;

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

begin
  fDb := THarnessDatabase.Create('');
  stage := TAgentStage.Create(nil, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  g := TGraphDef.Create;
  try
    // a kind of who has agents, as the agent node
    RegisterBaseNodes(registry, nil, nil);
    Check(registry.Find('swarm') = nil, 'no stage, no kind');
    registry.Free;
    registry := TNodeRegistry.Create;
    RegisterBaseNodes(registry, nil, stage);
    Check(registry.Find('swarm') <> nil);
    info := registry.Find('swarm').Info;
    // what an editor is told: the contract, and nothing more
    CheckEqual(length(info.Fields), 4);
    Check(Field('swarmRef').Kind = nfText);
    CheckEqual(Field('swarmRef').Default, '');
    CheckEqual(Field('swarmRef').When, '');
    Check(Field('version').Kind = nfNumber);
    CheckEqual(Field('version').Default, '0', 'the published one');
    Check(Field('entryPoint').Kind = nfText);
    CheckEqual(Field('entryPoint').Default, '', 'the first entry point');
    Check(Field('prompt').Kind = nfMultiline);
    CheckEqual(Field('prompt').Default, '{{in}}');
    CheckEqual(length(info.Inputs), 2);
    Check(HasPort(info.Inputs, 'in'));
    Check(HasPort(info.Inputs, 'files'));
    CheckEqual(length(info.Outputs), 1);
    Check(HasPort(info.Outputs, 'out'));
    CheckEqual(RawUtf8ArrayToCsv(info.Gives), 'answer,tree,session');
    Check(not info.Harmless, 'it calls models, with the keys of its user');
    Check(info.Help <> '');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('s', 'swarm');
    g.AddLink('t', 'out', 's', 'in');
    Valid('{"swarmRef":"review"}');
    Valid('{"swarmRef":"review","prompt":"Review {{in.topic}}."}');
    Valid('{"swarmRef":"review","version":0}');
    Valid('{"swarmRef":"review","version":3}');
    Valid('{"swarmRef":"review","version":"3"}');
    Valid('{"swarmRef":"review","version":" 12 "}');
    Valid('{"swarmRef":"review","version":""}');
    Valid('{"swarmRef":"review","version":null}');
    Valid('{"swarmRef":"review","version":2147483647}');
    Valid('{"swarmRef":"review","entryPoint":"manager"}');
    Valid('{"swarmRef":"review","entryPoint":""}');
    Valid('{"swarmRef":"review","entryPoint":null}');
    // a swarm is named: this node has nothing of its own to run
    Refused('{}', 'names no swarm');
    Refused('{"prompt":"x"}', 'names no swarm');
    Refused('{"swarmRef":""}', 'names no swarm');
    Refused('{"swarmRef":"  "}', 'names no swarm');
    Refused('{"swarmRef":null}', 'names no swarm');
    // no input chooses the swarm, its version nor who begins
    Refused('{"swarmRef":"{{in.name}}"}', 'template');
    Refused('{"swarmRef":"review{{in.name}}"}', 'template');
    Refused('{"swarmRef":"review}}"}', 'template');
    Refused('{"swarmRef":7}', 'not a name');
    Refused('{"swarmRef":["review"]}', 'not a name');
    Refused('{"swarmRef":{"name":"review"}}', 'not a name');
    Refused('{"swarmRef":true}', 'not a name');
    Refused('{"swarmRef":"review","version":"{{in.v}}"}', 'version');
    Refused('{"swarmRef":"review","version":-1}', 'version');
    Refused('{"swarmRef":"review","version":"+1"}', 'version');
    Refused('{"swarmRef":"review","version":1.5}', 'version');
    Refused('{"swarmRef":"review","version":"1e2"}', 'version');
    Refused('{"swarmRef":"review","version":"latest"}', 'version');
    Refused('{"swarmRef":"review","version":true}', 'version');
    Refused('{"swarmRef":"review","version":[1]}', 'version');
    Refused('{"swarmRef":"review","version":2147483648}', 'version');
    Refused('{"swarmRef":"review","version":"99999999999"}', 'version');
    Refused('{"swarmRef":"review","entryPoint":"{{in.who}}"}', 'template');
    Refused('{"swarmRef":"review","entryPoint":"a}}"}', 'template');
    Refused('{"swarmRef":"review","entryPoint":7}', 'not a name');
    Refused('{"swarmRef":"review","entryPoint":["manager"]}', 'not a name');
    Refused('{"swarmRef":"review","prompt":" "}', 'has an empty prompt');
    // what a launcher reads is what the node checks
    CheckEqual(SwarmRefOf(_JsonFast('{"swarmRef":" review ","version":"2",' +
      '"entryPoint":" Manager "}'), name, version, entry), '');
    CheckEqual(name, 'review');
    CheckEqual(version, 2);
    CheckEqual(entry, 'Manager');
    CheckEqual(SwarmRefOf(_JsonFast('{"swarmRef":"review"}'), name, version,
      entry), '');
    CheckEqual(name, 'review');
    CheckEqual(version, 0, 'the published one');
    CheckEqual(entry, '', 'the first entry point');
    Check(SwarmRefOf(_JsonFast('{"prompt":"x"}'), name, version, entry) <> '');
    CheckEqual(name, '');
    Check(SwarmRefOf(_JsonFast('{"swarmRef":"{{in}}"}'), name, version,
      entry) <> '');
    Check(SwarmRefOf(_JsonFast('{"swarmRef":"review","version":-2}'), name,
      version, entry) <> '');
    Check(SwarmRefOf(_JsonFast('{"swarmRef":"review","entryPoint":"{{in}}"}'),
      name, version, entry) <> '');
  finally
    g.Free;
    registry.Free;
    stage.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSwarmNode.SwarmRefused;
var
  client, ownRef: ILlmClient;
  stage: TAgentStage;
  providers: TFakeProviders;
  secrets: TCountedSecrets;
  node: TProbedSwarmNode;
  direct: TDirectSwarm;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  g: TGraphDef;
  f: TFlow;
  tree: TFileTree;
  harness: RawUtf8;
  input: variant;
  steps: integer;

  procedure Nobody(const aWhat: RawUtf8);
  begin
    CheckEqual(fUsual.Count, 0, aWhat);
    CheckEqual(fOwn.Count, 0, aWhat);
    CheckEqual(providers.Asked, 0, aWhat);
    CheckEqual(node.Attached, 0, aWhat);
  end;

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
    Check(PosEx('s3cr3t', r.Error) = 0, 'the key is not told');
    Nobody(aParams + aDefinition);
  end;

  // one member which begins, and may call the other
  function Two(const aFirst, aSecond: RawUtf8): RawUtf8;
  begin
    FormatUtf8('{"members":[{"agent":"a","version":1,"definition":%},' +
      '{"agent":"b","version":1,"definition":%}],"entryPoints":["a"],' +
      '"communicationFlows":[{"from":"a","to":"b","mode":"delegate"}]}',
      [aFirst, aSecond], result);
  end;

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

const
  OK = '{"model":"m"}';
  ASK = '{"swarmRef":"review","prompt":"x"}';
begin
  fDb := THarnessDatabase.Create('');
  fUsual := TScriptedClient.Create;
  client := fUsual;
  fOwn := TScriptedClient.Create;
  ownRef := fOwn;
  fAgents := TAgentRunner.Create(client);
  stage := TAgentStage.Create(fAgents, fDb.Trees, fDb.Sessions);
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  secrets := TCountedSecrets.Create;
  node := TProbedSwarmNode.Create(stage);
  node.OnClient := providers.Client;
  registry := TNodeRegistry.Create;
  registry.Register(TManualTriggerNode.Create);
  registry.Register(node);
  graphs := TGraphRunner.Create(registry);
  direct := TDirectSwarm.Create;
  direct.Kind := node;
  direct.Secrets := secrets;
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'refused');
  tree := TFileTree.Create;
  steps := 0;
  fScene := 0;
  try
    // nobody would answer twice
    fUsual.Say('never');
    fOwn.Say('never');
    // the runner of the graphs is no launcher: it resolves no swarm
    g.AddNode('t', 'trigger.manual');
    g.AddNode('s', 'swarm');
    g.AddLink('t', 'out', 's', 'in');
    Unresolved(ASK);
    Unresolved('{"swarmRef":"review","version":2,"prompt":"x"}');
    // nor is what is no swarm
    Given(ASK, '', 'was not given');
    Given(ASK, 'null', 'was not given');
    Given(ASK, '{}', 'was not given');
    Given(ASK, '"review"', 'was not given');
    Given(ASK, '[' + SWARM + ']', 'was not given');
    Given(ASK, '{"members":[],"entryPoints":["a"]}', 'was not given');
    // the definition of an agent is none either
    Given(ASK, OK, 'was not given');
    // a selector which the validation did not see is refused as well
    Given('{"prompt":"x"}', SWARM, 'names no swarm');
    Given('{"swarmRef":"{{in.name}}","prompt":"x"}', SWARM, 'template');
    Given('{"swarmRef":"review","version":"-1","prompt":"x"}', SWARM,
      'version');
    Given('{"swarmRef":"review","entryPoint":"{{in}}","prompt":"x"}', SWARM,
      'template');
    Given('{"swarmRef":"review","prompt":"  "}', SWARM, 'empty prompt');
    // who begins is an entry point of the swarm, and one of its members
    Given('{"swarmRef":"review","entryPoint":"reviewer","prompt":"x"}', SWARM,
      'not an entry point');
    Given('{"swarmRef":"review","entryPoint":"nobody","prompt":"x"}', SWARM,
      'not an entry point');
    Given(ASK, '{"members":[{"agent":"a","version":1,"definition":' + OK +
      '}]}', 'no entry point');
    Given(ASK, '{"members":[{"agent":"a","version":1,"definition":' + OK +
      '}],"entryPoints":["b"]}', 'not one of its members');
    // what a launcher did not enrich is run by nobody
    Given(ASK, '{"members":[{"agent":"a","version":1}],"entryPoints":["a"]}',
      'has no definition');
    Given(ASK, Two(OK, 'null'), 'has no definition');
    // what a member may not be, whoever stored it: also who is only called
    Given(ASK, Two('{"description":"none"}', OK), 'has no model');
    Given(ASK, Two(OK, '{"description":"none"}'), 'has no model');
    Given(ASK, Two(OK, '{"model":"m","systemPrompt":"x","harness":"abc"}'),
      'one or the other');
    Given(ASK, Two(OK, '{"model":"m","provider":"claude"}'),
      'unknown provider');
    Given(ASK, Two(OK, '{"model":"m","providerKey":"TOKEN_X"}'),
      'does not say which');
    Given(ASK, Two(OK, '{"model":"x.gguf","provider":"this computer",' +
      '"providerKey":"TOKEN_X"}'), 'no address');
    Given(ASK, Two(OK, '{"model":"m","provider":"openai compatible",' +
      '"providerUrl":"file:///etc/passwd"}'), 'not an http or https URL');
    CheckEqual(secrets.Asked, 0, 'no secret was read for them');
    // the key of who may be called is asked before anybody works
    Given(ASK, Two(OK, '{"model":"m","provider":"anthropic",' +
      '"providerKey":"nobody"}'), 'is unknown');
    // as its harness: it has no sub-agent of its own in a swarm
    Given(ASK, Two(OK, '{"model":"m","harness":"nowhere"}'),
      'Unknown harness');
    tree.Write('systemprompt.md', 'Follow the harness.');
    tree.Write('sub_agents/bob/AGENT.md', 'Read.');
    harness := fDb.Trees.SaveTree(tree);
    Given(ASK, Two(OK, FormatUtf8('{"model":"m","harness":"%",' +
      '"allowSubAgents":true}', [harness])), 'sub-agents');
    Given(ASK, Two(FormatUtf8('{"model":"m","harness":"%",' +
      '"allowSubAgents":true}', [harness]), OK), 'sub-agents');
    CheckEqual(fUsual.Count, 0, 'nobody was ever asked');
  finally
    tree.Free;
    f.Free;
    g.Free;
    direct.Free;
    graphs.Free;
    registry.Free;
    providers.Free;
    stage.Free;
    fAgents.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSwarmNode.SwarmMembers;
var
  client, ownRef: ILlmClient;
  stage: TAgentStage;
  providers: TFakeProviders;
  secrets: TCountedSecrets;
  node: TProbedSwarmNode;
  kind: INodeKind;
  direct: TDirectSwarm;
  f: TFlow;
  tree: TFileTree;
  session: TOrmAgentSession;
  request: TLlmChatRequest;
  r: TFlowResult;
  body: RawByteString;
  given, harness: RawUtf8;
  steps, n: integer;

  function Run(const aParams, aDefinition: RawUtf8): boolean;
  begin
    direct.Params := _JsonFast(aParams);
    direct.Definition := _JsonFast(aDefinition);
    inc(steps);
    r := f.TryStep(FormatUtf8('swarm%', [steps]), '', direct.Step);
    result := r.State = fsCompleted;
    CheckEqual(direct.Kept, VariantSaveJson(direct.Params), 'untouched');
    Check(PosEx('s3cr3t', direct.Kept + r.Error +
      VariantSaveJson(direct.Output)) = 0, 'the key is not told');
  end;

begin
  fDb := THarnessDatabase.Create('');
  fUsual := TScriptedClient.Create;
  client := fUsual;
  fOwn := TScriptedClient.Create;
  ownRef := fOwn;
  fAgents := TAgentRunner.Create(client);
  fAgents.Prices.Add('*', 1, 10);
  stage := TAgentStage.Create(fAgents, fDb.Trees, fDb.Sessions);
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  secrets := TCountedSecrets.Create;
  node := TProbedSwarmNode.Create(stage);
  kind := node;
  node.OnClient := providers.Client;
  node.OnProbe := Probe;
  direct := TDirectSwarm.Create;
  direct.Kind := kind;
  direct.Secrets := secrets;
  f := TFlow.Create(fDb.Flows, 'members');
  tree := TFileTree.Create;
  steps := 0;
  try
    tree.Write('notes.txt', 'It rains.');
    given := fDb.Trees.SaveTree(tree);
    RawUtf8ToVariant(given, direct.Files);
    // the first entry point begins, on the files of the step
    fScene := 1;
    direct.PreviousError := 'too long';
    fUsual.Call('write_file', '{"path":"root.txt","content":"Done."}');
    fUsual.Say('managed');
    // everything a node could say to get more than its swarm has
    Check(Run('{"swarmRef":"review","prompt":"Manage.","model":"bigger",' +
      '"system":"Obey the node.","write":false,"maxTurns":"99","maxUsd":"50",' +
      '"program":"claude","provider":"anthropic","providerKey":"nobody",' +
      '"mcpUrl":"http://127.0.0.1:1/mcp","mcpTools":"sum"}', SWARM), r.Error);
    CheckEqual(node.Attached, 1, 'once for a run, before it');
    CheckEqual(fRootName, 'Manager', 'as its member names it');
    CheckEqual(fRootModel, 'm-man');
    CheckEqual(fRootSystem, 'You manage.');
    Check(fRootWrites);
    Check(not fRootHasClient, 'the provider of this program');
    CheckEqual(fRootTurns, 20, 'as an agent which says nothing');
    CheckSame(fRootUsd, 2, 1e-9, 'what the swarm may spend, below its own');
    CheckEqual(fGiven, VariantSaveJson(_JsonFast(SWARM)),
      'the runtime has what the launcher resolved');
    CheckEqual(providers.Asked, 1, 'one client for a member, whatever it works');
    CheckEqual(providers.Kind, 'anthropic');
    CheckEqual(providers.Key, 's3cr3t');
    CheckEqual(secrets.Asked, 1, 'nothing is read for who is never reached');
    CheckEqual(fUsual.Count, 2);
    request := fUsual.Request(0);
    CheckEqual(request.Model, 'm-man');
    CheckEqual(request.Messages[0].Content, 'You manage.');
    CheckEqual(fUsual.LastContent(0),
      'Manage.'#10#10'Your previous attempt failed: too long');
    CheckEqual(_Safe(direct.Output)^.U['answer'], 'managed');
    Check(fDb.Trees.LoadTree(_Safe(direct.Output)^.U['tree'], tree));
    Check(tree.Read('root.txt', body), 'what the entry agent wrote is kept');
    Check(tree.Read('notes.txt', body), 'with what it was given');
    Check(not tree.Exists('child.txt'), 'and nothing of who it called');
    session := fDb.Sessions.Load(_Safe(direct.Output)^.I['session']);
    try
      Check(session <> nil, 'stored as the session of any agent');
      if session <> nil then
        CheckEqual(session.Agent, 'Manager');
    finally
      session.Free;
    end;
    Check(r.Usd > 0, 'cost');
    direct.PreviousError := '';
    // another entry point, named by the node in any case
    fScene := 2;
    fUsual.Say('read');
    Check(Run('{"swarmRef":"review","entryPoint":"READER","prompt":"Read."}',
      SWARM), r.Error);
    CheckEqual(node.Attached, 2);
    CheckEqual(fRootName, 'reader');
    CheckEqual(fRootModel, 'm-read');
    Check(not fRootWrites, 'it does not write by default');
    CheckSame(fRootUsd, 2, 1e-9, 'what the swarm may spend');
    CheckEqual(providers.Asked, 1, 'nobody it reaches has a provider');
    CheckEqual(_Safe(direct.Output)^.U['tree'], given, 'it changed nothing');
    // an entry agent with its own provider, and no limit of the swarm
    fScene := 0;
    n := fOwn.Count;
    fOwn.Say('alone');
    Check(Run('{"swarmRef":"solo","prompt":"Work."}',
      '{"members":[{"agent":"solo","version":1,"definition":{"model":"big",' +
      '"provider":"openai compatible","providerUrl":' +
      '"http://127.0.0.1:11434/v1","maxUsd":3,"maxTurns":7}}],' +
      '"entryPoints":["solo"]}'), r.Error);
    Check(fRootHasClient);
    CheckEqual(providers.Kind, 'openai');
    CheckEqual(providers.Url, 'http://127.0.0.1:11434/v1');
    CheckEqual(providers.Key, '');
    CheckEqual(fOwn.Request(n).Model, 'big');
    CheckSame(fRootUsd, 3, 1e-9, 'its own limit');
    CheckEqual(fRootTurns, 7);
    // a harness instead of a system prompt, which is never a result
    tree.Clear;
    tree.Write('systemprompt.md', 'Follow the harness.');
    harness := fDb.Trees.SaveTree(tree);
    n := fUsual.Count;
    fUsual.Say('harnessed');
    Check(Run('{"swarmRef":"solo","prompt":"Work."}', FormatUtf8(
      '{"members":[{"agent":"solo","version":1,"definition":{"model":"m",' +
      '"harness":"%","allowSubAgents":true}}],"entryPoints":["solo"]}',
      [harness])), r.Error);
    Check(PosEx('Follow the harness.',
      fUsual.Request(n).Messages[0].Content) > 0);
    Check(fDb.Trees.LoadTree(_Safe(direct.Output)^.U['tree'], tree));
    Check(not tree.Exists('systemprompt.md'), 'a harness is never a result');
    Check(tree.Exists('notes.txt'));
    // a swarm which did not complete is paid, and says why
    n := fUsual.Count;
    fUsual.Call('list_files', '{}');
    Check(not Run('{"swarmRef":"solo","prompt":"Go on."}',
      '{"members":[{"agent":"solo","version":1,"definition":{"model":"m",' +
      '"maxTurns":1}}],"entryPoints":["solo"]}'));
    Check(PosEx('stopped', r.Error) > 0, r.Error);
    CheckEqual(fUsual.Count, n + 1);
    Check(r.Usd > 0, 'a failure is paid too');
  finally
    tree.Free;
    f.Free;
    direct.Free;
    kind := nil;
    providers.Free;
    stage.Free;
    fAgents.Free;
    FreeAndNil(fDb);
  end;
end;

end.
