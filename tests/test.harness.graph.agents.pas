/// regression tests of the agent node: its models, programs and costs
unit test.harness.graph.agents;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.infra.http,
  harness.infra.cli,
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
  harness.app.nodes.agent,
  mormot.ai.mcp,
  mormot.ai.mcp.server,
  harness.app.subgraph,
  harness.app.secrets,
  harness.serv.host,
  harness.infra.native,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  mormot.ai.agent,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.toolbox,
  test.harness.agent,
  test.harness.graph.utils;

type
  /// the agent node: its models, programs and costs
  TTestGraphAgents = class(TGraphTest)
  published
    procedure Agents;
    procedure AgentEvents;
    procedure AgentPrograms;
    procedure AgentProviders;
    procedure SharedBudget;
    procedure SharedBudgetPrices;
    procedure AgentLocalModels;
  end;

  /// what stands for an agent program
  TFakeProgram = class(TInterfacedObject, IProcessRunner)
  public
    Command, Input, Config: RawUtf8;
    Runs: integer;
    function Run(const aCommand: RawUtf8; aTree: TFileTree;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString = ''): TProcessResult;
  end;

  /// stands for who reaches the providers of models
  TFakeProviders = class
  public
    Script: ILlmClient;
    Asked: integer;
    Kind, Url: RawUtf8;
    Key: SpiUtf8;
    function Client(const aKind, aUrl: RawUtf8; const aKey: SpiUtf8): ILlmClient;
  end;

  TFakeModels = class
  public
    Asked: integer;
    Name: RawUtf8;
    Gpu: boolean;
    Script: ILlmClient;
    function Names: TRawUtf8DynArray;
    function Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
  end;


implementation

{ TTestGraphAgents }

procedure TTestGraphAgents.Agents;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  s: TOrmAgentSession;
  request: TLlmChatRequest;
  files: TFileTree;
  i: PtrInt;
  input: variant;
begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  runner.Prices.Add('*', 1, 10);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  Check(registry.Find('agent') <> nil);
  Check(registry.Find('http.request') = nil, 'no port, no kind');
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'agents');
  try
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"topic\":\"rain\"}"}');
    g.AddNode('writer', 'agent', '{"model":"m","system":"You write.",' +
      '"prompt":"Write about {{in.topic}}."}');
    g.AddNode('editor', 'agent', '{"model":"m","system":"Edit only.","write":false,' +
      '"prompt":"Shorten: {{in.answer}}"}');
    g.AddLink('t', 'out', 'writer', 'in');
    g.AddLink('writer', 'out', 'editor', 'in');
    g.AddLink('writer', 'out', 'editor', 'files');
    script.Call('write_file', '{"path":"draft.txt","content":"It rains."}');
    // Files supplied by a previous node are data, even at harness paths.
    script.AndCall('write_file', '{"path":"systemprompt.md","content":"Other instructions."}');
    script.AndCall('write_file', '{"path":"sub_agents/bob/AGENT.md","content":"Read."}');
    script.Say('A long text about rain');
    script.Call('read_file', '{"path":"draft.txt"}');
    script.Say('Rain');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r));
    CheckEqual(script.Count, 4);
    CheckEqual(script.LastContent(0), 'Write about rain.');
    CheckEqual(script.LastContent(2), 'Shorten: A long text about rain');
    request := script.Request(2);
    CheckEqual(request.Messages[0].Content, 'Edit only.');
    for i := 0 to high(request.Tools) do
      Check((request.Tools[i].Name <> DELEGATE_TOOL) and
            (request.Tools[i].Name <> 'write_file') and
            (request.Tools[i].Name <> 'run_command'), request.Tools[i].Name);
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'A long text about rain');
    CheckEqual(_Safe(r[2].Output)^.U['answer'], 'Rain');
    Check(_Safe(r[1].Output)^.U['tree'] <> '', 'files are stored');
    files := TFileTree.Create;
    try
      Check(fDb.Trees.LoadTree(_Safe(r[1].Output)^.U['tree'], files));
      Check(files.Exists('systemprompt.md'));
      Check(files.Exists('sub_agents/bob/AGENT.md'));
    finally
      files.Free;
    end;
    CheckEqual(_Safe(r[2].Output)^.U['tree'], _Safe(r[1].Output)^.U['tree'],
      'the editor read the files of the writer, and changed nothing');
    Check(r[1].Usd > 0, 'cost');
    Check(r[1].Priced);
    CheckSame(f.SpentUsd, r[1].Usd + r[2].Usd);
    s := fDb.Sessions.Load(_Safe(r[2].Output)^.I['session']);
    try
      Check(s <> nil);
      CheckEqual(s.Agent, 'editor', 'the node identifier');
    finally
      s.Free;
    end;
    r := graphs.Execute(g, f, input);
    CheckEqual(script.Count, 4, 'resumed');
    Check(r[2].Resumed);
    // an agent without model is not executed
    g.Nodes[2].Params := _JsonFast('{"prompt":"x"}');
    try
      graphs.Execute(g, f, input);
      Check(false, 'refused');
    except
      on E: Exception do
        Check(PosEx('[editor] has no model', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(script.Count, 4, 'nobody was asked');
  finally
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphAgents.AgentEvents;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  echo: TEchoNode;
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input: variant;
  one, two: Int64;

  function Starts(aRun: Int64): integer;
  var
    events: variant;
    e: PDocVariantData;
    i: PtrInt;
  begin
    result := 0;
    events := svc.Events(aRun, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      if (e^.U['kind'] = 'agent') and
         (e^.U['what'] = 'start') then
      begin
        CheckEqual(e^.U['id'], 'writer');
        inc(result);
      end;
    end;
  end;

  function StartsOf(aRun: Int64; const aId: RawUtf8): integer;
  var
    events: variant;
    e: PDocVariantData;
    i: PtrInt;
  begin
    result := 0;
    events := svc.Events(aRun, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      if (e^.U['kind'] = 'agent') and
         (e^.U['what'] = 'start') and
         (e^.U['id'] = aId) then
        inc(result);
    end;
  end;
begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  echo := TEchoNode.Create;
  registry.Register(echo);
  impl := TGraphService.Create(fDb, registry);
  svc := impl;
  runner.OnEvent := impl.AgentEvent;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('slow', 'test.echo', '{"text":"x"}');
    g.AddNode('writer', 'agent', '{"model":"m","prompt":"Write."}');
    g.AddLink('t', 'out', 'slow', 'in');
    g.AddLink('t', 'out', 'writer', 'in');
    svc.Save('two', g.ToVariant);
    script.Say('one');
    script.Say('two');
    // two runs of the same graph, at the same time
    echo.DelayMs := 600;
    one := svc.Start('two', input, 0);
    SleepHiRes(200);
    two := svc.Start('two', input, 0);
    Check(impl.WaitFor(one, 10000));
    Check(impl.WaitFor(two, 10000));
    CheckEqual(_Safe(svc.Run(one))^.U['state'], 'completed');
    CheckEqual(_Safe(svc.Run(two))^.U['state'], 'completed');
    CheckEqual(Starts(one), 1, 'only its own agent');
    CheckEqual(Starts(two), 1, 'only its own agent');
    // the agent of a graph which is called is followed from the run
    registry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, registry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('writer', 'agent', '{"model":"m","prompt":"Write."}');
    g.AddLink('t', 'out', 'writer', 'in');
    svc.Save('inner', g.ToVariant);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"all\":[1,2]}"}');
    g.AddNode('call', 'graph.run', '{"graph":"inner"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"inner","mode":"for each item","input":"[1,2]"}');
    g.AddLink('t', 'out', 'call', 'in');
    g.AddLink('call', 'out', 'each', 'in');
    svc.Save('outer', g.ToVariant);
    script.Say('three');
    script.Say('four');
    script.Say('five');
    echo.DelayMs := 0;
    one := svc.Start('outer', input, 0);
    Check(impl.WaitFor(one, 10000));
    CheckEqual(_Safe(svc.Run(one))^.U['state'], 'completed');
    CheckEqual(StartsOf(one, 'call/writer'), 1, 'called once');
    CheckEqual(StartsOf(one, 'each#0/writer') + StartsOf(one, 'each#1/writer'), 2,
      'called for each item');
    CheckEqual(StartsOf(one, 'writer'), 0, 'none of its own');
    // closing while two runs are executed
    echo.DelayMs := 300;
    echo.Patient := true;
    svc.Start('two', input, 0);
    svc.Start('two', input, 0);
    SleepHiRes(50);
  finally
    runner.OnEvent := nil;
    svc := nil;
    g.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

{ TFakeProgram }

function TFakeProgram.Run(const aCommand: RawUtf8; aTree: TFileTree;
  aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString): TProcessResult;
var
  body: RawByteString;
begin
  inc(Runs);
  Command := aCommand;
  Input := aInput;
  Config := '';
  if aTree.Read(CLI_MCP_FILE, body) then
    Config := body;
  aTree.Write('out.txt', 'written');
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.State := psExited;
  result.Output := '{"stop_reason":"end_turn","total_cost_usd":0.25,' +
    '"usage":{"input_tokens":6,"output_tokens":2},"is_error":false,' +
    '"num_turns":2,"subtype":"success","result":"HELLO","type":"result"}'#10;
end;


{ TTestGraphAgents }

procedure TTestGraphAgents.AgentPrograms;
var
  fake: TFakeProgram;
  process: IProcessRunner;
  prices: TModelPrices;
  programs: TCliPrograms;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  real: THttpPort;
  port: IHttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  tree: TFileTree;
  s: TOrmAgentSession;
  input: variant;
  url, account: RawUtf8;
  body: RawByteString;
  tcp, i: PtrInt;

  procedure Fails(const aParams, aWhy: RawUtf8);
  var
    before: integer;
  begin
    before := fake.Runs;
    g.Nodes[1].Params := _JsonFast(aParams);
    try
      r := graphs.Execute(g, f, input);
      Check(r[1].State = gnFailed, aWhy);
      Check(PosEx(aWhy, r[1].Error) > 0, r[1].Error);
    except
      // what the parameters tell is refused before the run
      on E: Exception do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, E.Message);
    end;
    CheckEqual(fake.Runs, before, 'the program was not started');
  end;

begin
  server := TMcpServer.Create('ProgramTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  fake := TFakeProgram.Create;
  process := fake;
  prices := TModelPrices.Create;
  programs := TCliPrograms.Create(prices, fDb.Trees, fDb.Sessions, process);
  // no provider of models at all
  stage := TAgentStage.Create(nil, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(registry, port, stage, programs.Proposer);
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'programs');
  tree := TFileTree.Create;
  try
    server.RegisterTool(TSumTool.Create);
    server.Start;
    tcp := 22500 + integer(GetTickCount64 mod 500);
    for i := 0 to 19 do
    begin
      transport := TMcpStreamableHttpTransport.Create(server);
      try
        transport.Port := tcp + i;
        transport.BindAddress := '127.0.0.1';
        transport.Start;
        tcp := tcp + i;
        break;
      except
        FreeAndNil(transport);
      end;
    end;
    Check(transport <> nil, 'a port for the server');
    if transport = nil then
      exit;
    FormatUtf8('http://127.0.0.1:%/mcp', [tcp], url);
    account := StringToUtf8(Executable.ProgramFilePath);
    g.AddNode('t', 'trigger.manual');
    // through a program, with its account, and nothing else
    g.AddNode('a', 'agent', JsonEncode(['prompt', 'Say hello.',
      'system', 'You shout.', 'program', 'claude', 'account', account,
      'maxUsd', '2']));
    g.AddLink('t', 'out', 'a', 'in');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(fake.Runs, 1);
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'HELLO');
    Check(PosEx('claude -p ', fake.Command) = 1, fake.Command);
    Check(PosEx('--safe-mode', fake.Command) > 0, fake.Command);
    Check(PosEx('--restricted', fake.Command) > 0, fake.Command);
    Check(PosEx('--max-budget-usd 2', fake.Command) > 0, fake.Command);
    Check(PosEx('mcp', fake.Command) = PosEx('--strict-mcp-config',
      fake.Command) + 9, 'no server');
    Check(PosEx('Bash', fake.Command) = 0, 'no command');
    Check(PosEx('You shout.', fake.Input) > 0, fake.Input);
    Check(PosEx('Say hello.', fake.Input) > 0, fake.Input);
    CheckEqual(fake.Config, '');
    CheckSame(r[1].Usd, 0.25);
    Check(r[1].Priced);
    Check(fDb.Trees.LoadTree(_Safe(r[1].Output)^.U['tree'], tree));
    Check(tree.Read('out.txt', body), 'what it wrote is kept');
    s := fDb.Sessions.Load(_Safe(r[1].Output)^.I['session']);
    try
      Check(s <> nil);
      if s <> nil then
        CheckEqual(s.Agent, 'claude');
    finally
      s.Free;
    end;
    // with the tools of a server which are named
    g.Nodes[1].Params := _JsonFast(JsonEncode(['prompt', 'Add.',
      'program', 'claude', 'write', false, 'mcpUrl', url, 'mcpTools', 'sum']));
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(fake.Runs, 2);
    Check(PosEx('--safe-mode', fake.Command) = 0, fake.Command);
    Check(PosEx('--disable-slash-commands', fake.Command) > 0, fake.Command);
    Check(PosEx('--strict-mcp-config', fake.Command) > 0, fake.Command);
    Check(PosEx('--restricted', fake.Command) > 0, fake.Command);
    Check(PosEx(' --mcp-config .harness-mcp.json', fake.Command) > 0,
      fake.Command);
    Check(PosEx(' --allowedTools mcp__harness__sum', fake.Command) > 0,
      fake.Command);
    Check(PosEx('"harness":{"type":"http","url":"' + url + '"}',
      fake.Config) > 0, fake.Config);
    CheckEqual(_Safe(r[1].Output)^.U['tree'], '',
      'what it wrote is not kept, and the file of the server neither');
    // what is refused before the program starts
    Fails(JsonEncode(['prompt', 'x', 'program', 'claude', 'mcpUrl', url,
      'mcpTools', 'sum,nothing']), 'The server has no tool [nothing]');
    Fails(JsonEncode(['prompt', 'x', 'program', 'codex', 'mcpUrl', url,
      'mcpTools', 'sum']), 'can not be given the tools of a server');
    Fails(JsonEncode(['prompt', 'x', 'program', 'claude', 'mcpUrl', url,
      'mcpTools', 'sum', 'mcpCredential', 'key']), 'credential');
    Fails('{"prompt":"x","program":"claude","model":"a;b"}',
      'Invalid model name');
    Fails('{"prompt":"x","program":"claude","account":"/no/such/folder"}',
      'Unknown configuration folder');
    Fails('{"prompt":"x","account":"somewhere","model":"m"}', 'no program');
    Fails('{"prompt":"x","model":"m"}', 'No provider of models is set up');
    Fails('{"prompt":"x"}', 'has no model');
  finally
    tree.Free;
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    programs.Free;
    prices.Free;
    process := nil;
    port := nil;
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
end;

type
  /// stands for the provider which is asked for its models
  TFakeModelsPort = class(TInterfacedObject, IHttpPort)
  public
    Calls, Status: integer;
    Url, Headers, Body: RawUtf8;
    OnlyPublic: boolean;
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
  end;

procedure TFakeModelsPort.Call(const aCall: THttpCall; out aReply: THttpReply);
begin
  inc(Calls);
  OnlyPublic := false;
  Url := aCall.Url;
  // its caller erases what it sent
  FastSetString(Headers, pointer(aCall.Headers), length(aCall.Headers));
  aReply.Status := Status;
  aReply.Headers := '';
  aReply.Body := Body;
end;

procedure TFakeModelsPort.CallPublic(const aCall: THttpCall;
  out aReply: THttpReply);
begin
  Call(aCall, aReply);
  OnlyPublic := true;
end;


{ TFakeProviders }

function TFakeProviders.Client(const aKind, aUrl: RawUtf8;
  const aKey: SpiUtf8): ILlmClient;
begin
  inc(Asked);
  Kind := aKind;
  Url := aUrl;
  Key := aKey;
  result := Script;
end;


{ TTestGraphAgents }

procedure TTestGraphAgents.AgentProviders;
var
  impl: TGraphService;
  svc: IGraphService;
  vault: TStoredSecrets;
  keep: ISecretStore;
  setup: IAgentSetup;
  tools: ILlmToolbox;
  said: RawUtf8;
  n: integer;
  models: TFakeModelsPort;
  modelsRef: IHttpPort;
  offered: variant;
  own, usual: TScriptedClient;
  ownRef, usualRef: ILlmClient;
  providers: TFakeProviders;
  clients: TLlmClients;
  runner: TAgentRunner;
  stage: TAgentStage;
  real: THttpPort;
  port: IHttpPort;
  g: TGraphDef;
  input: variant;
  last: RawUtf8;

  function Run(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('a', g.ToVariant);
    try
      id := svc.Start('a', input, 0);
    except
      // what the parameters tell is refused before the run
      on E: Exception do
      begin
        last := StringToUtf8(E.Message);
        result := 'failed';
        exit;
      end;
    end;
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    Check(PosEx('sk-secret', last + VariantSaveJson(svc.Events(id, 0))) = 0,
      'the key is not told');
    result := _Safe(res)^.U['state'];
  end;

  procedure Refused(const aParams, aWhy: RawUtf8);
  begin
    try
      svc.FieldChoices('agent', 'model', _JsonFast(aParams));
      Check(false, aWhy);
    except
      on E: Exception do
      begin
        last := StringToUtf8(E.Message);
        Check(PosEx(aWhy, last) > 0, last);
      end;
    end;
  end;
begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  own := TScriptedClient.Create;
  ownRef := own;
  usual := TScriptedClient.Create;
  usualRef := usual;
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  runner := TAgentRunner.Create(usualRef);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage, nil, providers.Client);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetSecretFor('paid', 'sk-secret-1', 'api.anthropic.com');
    svc.SetSecret('free', 'sk-secret-2');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // the provider of the program, as before
    usual.Say('usual');
    CheckEqual(Run('{"model":"m","prompt":"one"}'), 'completed', last);
    CheckEqual(usual.Count, 1);
    CheckEqual(providers.Asked, 0);
    // a model on this computer: an address, and no key
    own.Say('local');
    CheckEqual(Run('{"model":"llama","prompt":"two",' +
      '"provider":"openai compatible",' +
      '"providerUrl":"http://127.0.0.1:11434/v1"}'), 'completed', last);
    CheckEqual(providers.Asked, 1);
    CheckEqual(providers.Kind, 'openai');
    CheckEqual(providers.Url, 'http://127.0.0.1:11434/v1');
    CheckEqual(providers.Key, '');
    CheckEqual(own.Count, 1);
    CheckEqual(usual.Count, 1, 'not the usual one');
    Check(PosEx('"answer":"local"', last) > 0, last);
    // the official address, with a key kept for it
    own.Say('paid');
    CheckEqual(Run('{"model":"big","prompt":"three","provider":"anthropic",' +
      '"providerKey":"paid"}'), 'completed', last);
    CheckEqual(providers.Kind, 'anthropic');
    CheckEqual(providers.Url, '');
    CheckEqual(providers.Key, 'sk-secret-1');
    // a key which is kept for another server is not given to this one
    CheckEqual(Run('{"model":"big","prompt":"four",' +
      '"provider":"openai compatible","providerUrl":"https://elsewhere.test/v1",' +
      '"providerKey":"paid"}'), 'failed', last);
    Check(PosEx('may not be sent', last) > 0, last);
    CheckEqual(providers.Asked, 2, 'nobody was asked');
    CheckEqual(Run('{"model":"big","prompt":"five",' +
      '"provider":"openai compatible","providerKey":"paid"}'), 'failed', last);
    CheckEqual(providers.Asked, 2);
    // which models a provider has: the official address, the key kept for it
    Check(Supports(fRegistry.Find('agent'), IAgentSetup, setup));
    models := TFakeModelsPort.Create;
    modelsRef := models;
    setup.SetHttp(modelsRef);
    models.Status := 200;
    models.Body := '{"data":[{"id":"big"},{"id":"models/small"}]}';
    offered := svc.FieldChoices('agent', 'model',
      _JsonFast('{"provider":"anthropic","providerKey":"paid"}'));
    CheckEqual(VariantSaveJson(offered), '[{"value":"big","text":"big"},' +
      '{"value":"small","text":"small"}]');
    CheckEqual(models.Url, 'https://api.anthropic.com/v1/models');
    Check(PosEx('x-api-key: sk-secret-1', models.Headers) > 0);
    Check(not models.OnlyPublic, 'a user reaches what the program reaches');
    // the same for who is no user: only a public address
    svc.FieldChoices('agent', 'model', _JsonFast(
      '{"provider":"anthropic","providerKey":"paid","public":true}'));
    Check(models.OnlyPublic);
    CheckEqual(models.Calls, 2);
    // an address of its choice gets no secret which is kept for any server
    Refused('{"provider":"openai compatible","providerKey":"free",' +
      '"providerUrl":"https://elsewhere.test/v1","public":true}',
      'is kept for any server');
    // nor one which is kept for another server, whoever asks
    Refused('{"provider":"openai compatible","providerKey":"paid",' +
      '"providerUrl":"https://elsewhere.test/v1"}', 'may not be sent');
    Refused('{"provider":"anthropic","providerKey":"nobody"}', 'is unknown');
    CheckEqual(models.Calls, 2, 'nobody was asked');
    // a user sends such a secret where it wants
    svc.FieldChoices('agent', 'model', _JsonFast(
      '{"provider":"openai compatible","providerKey":"free",' +
      '"providerUrl":"https://elsewhere.test/v1/"}'));
    CheckEqual(models.Url, 'https://elsewhere.test/v1/models');
    Check(PosEx('Authorization: Bearer sk-secret-2', models.Headers) > 0);
    // the usual provider is the choice of who runs the program
    setup.SetDefaultProvider('openai', 'http://127.0.0.1:11434/v1', '');
    svc.FieldChoices('agent', 'model', _JsonFast('{"public":true}'));
    CheckEqual(models.Url, 'http://127.0.0.1:11434/v1/models');
    CheckEqual(models.Headers, '');
    Check(not models.OnlyPublic);
    // the same through the tool of an assistant: by name, some at a time
    tools := TGraphToolbox.Create(TGraphSource.Create(svc), [gsRead], 'test');
    said := tools.Execute('list_models', '{"provider":"anthropic",' +
      '"providerKey":"paid","contains":"SM"}');
    Check(PosEx('"models":["small"],"total":1', said) > 0, said);
    Check(models.OnlyPublic, 'an assistant is no user');
    models.Body := '{"data":[';
    for n := 1 to 70 do
      Append(models.Body, ['{"id":"m', n, '"},']);
    Append(models.Body, '{"id":"last"}]}');
    said := tools.Execute('list_models', '{"provider":"anthropic",' +
      '"providerKey":"paid"}');
    Check(PosEx('"total":71', said) > 0, said);
    Check(PosEx('"m60"', said) > 0, said);
    Check(PosEx('"m61"', said) = 0, 'no more than 60 names');
    Check(PosEx('sk-secret', said) = 0);
    said := tools.Execute('get_setup', '{}');
    Check(PosEx('"providers":["the default one","openai compatible",' +
      '"anthropic"]', said) > 0, said);
    Check(PosEx('"secrets":["free","paid"]', said) > 0, said);
    Check(PosEx('sk-secret', said) = 0, 'never a value');
    tools := nil;
    models.Body := '{"data":[{"id":"big"}]}';
    // what it answers is told, never the key
    models.Status := 401;
    Refused('{"provider":"anthropic","providerKey":"paid"}', 'answered 401');
    Check(PosEx('sk-secret', last) = 0);
    setup.SetHttp(nil);
    Refused('{"provider":"anthropic","providerKey":"paid"}',
      'can not be asked here');
    setup := nil;
    // what is not said, or said twice
    CheckEqual(Run('{"model":"m","prompt":"six",' +
      '"providerUrl":"http://127.0.0.1:1/v1"}'), 'failed', last);
    Check(PosEx('does not say which', last) > 0, last);
    CheckEqual(Run('{"model":"m","prompt":"seven","provider":"anthropic",' +
      '"program":"claude"}'), 'failed', last);
    Check(PosEx('it has no provider', last) > 0, last);
    CheckEqual(Run('{"model":"m","prompt":"eight",' +
      '"provider":"openai compatible","providerUrl":"file:///etc/passwd"}'),
      'failed', last);
    CheckEqual(own.Count, 2);
    CheckEqual(usual.Count, 1);
    // who makes the clients: the same one for the same provider, and an
    // address which may not be called is refused
    clients := TLlmClients.Create;
    real := THttpPort.Create(5000);
    port := real;
    try
      clients.OnUrl := real.Check;
      Check(clients.Client('openai', '', 'k1') =
        clients.Client('openai', '', 'k1'));
      Check(clients.Client('openai', '', 'k1') <>
        clients.Client('openai', '', 'k2'));
      Check(clients.Client('anthropic', '', 'k1') <>
        clients.Client('openai', '', 'k1'));
      try
        clients.Client('openai', 'http://127.0.0.1:11434/v1', '');
        Check(false, 'a local address is not allowed by default');
      except
        on E: Exception do
          Check(PosEx('local address', StringToUtf8(E.Message)) > 0);
      end;
      real.Reach := hrLocal;
      Check(clients.Client('openai', 'http://127.0.0.1:11434/v1', '') <> nil);
      try
        clients.Client('other', '', '');
        Check(false, 'an unknown kind');
      except
        on E: Exception do
          ;
      end;
    finally
      clients.Free;
      port := nil;
    end;
  finally
    g.Free;
    svc := nil;
    keep := nil;
    FreeAndNil(fRegistry);
    stage.Free;
    runner.Free;
    providers.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphAgents.SharedBudget;
var
  impl: TGraphService;
  svc: IGraphService;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input, res: variant;
  id: Int64;
  i: integer;
  nodes: RawUtf8;
begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  // 0.002 for each answer
  runner.Prices.Add('*', 1, 10);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    impl.Concurrency := 2;
    // two agents at the same time, which would never stop by themselves
    for i := 1 to 40 do
      script.Call('list_files', '{}');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a1', 'agent', '{"model":"m","prompt":"one","maxTurns":"20"}');
    g.AddNode('a2', 'agent', '{"model":"m","prompt":"two","maxTurns":"20"}');
    g.AddLink('t', 'out', 'a1', 'in');
    g.AddLink('t', 'out', 'a2', 'in');
    g.Settings := _JsonFast('{"maxUsd":0.005}');
    svc.Save('pair', g.ToVariant);
    id := svc.Start('pair', input, 0);
    Check(impl.WaitFor(id, 20000));
    res := svc.Run(id);
    nodes := VariantSaveJson(res);
    CheckEqual(_Safe(res)^.U['state'], 'failed', nodes);
    Check(PosEx('budget', nodes) > 0, nodes);
    // 0.005 is three answers: each agent may end the answer it was in
    Check(script.Count >= 3, 'the budget was used');
    Check(script.Count <= 4, 'and both agents stopped on it');
    Check(_Safe(res)^.D['usd'] <= 0.008 + 1e-9, nodes);
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphAgents.SharedBudgetPrices;
var
  impl: TGraphService;
  svc: IGraphService;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input: variant;
  nodes: RawUtf8;

  function Run(const aName: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    svc.Save(aName, g.ToVariant);
    id := svc.Start(aName, input, 0);
    Check(impl.WaitFor(id, 20000));
    res := svc.Run(id);
    nodes := VariantSaveJson(res);
    result := _Safe(res)^.U['state'];
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  runner.Prices.Add('known-*', 1, 10);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // the budget of the server, for a graph and an agent which have none
    impl.MaxUsd := 1;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('last', 'agent', '{"model":"other","prompt":"one"}');
    g.AddLink('t', 'out', 'last', 'in');
    // no node follows this agent: it is itself refused a model with no price
    CheckEqual(Run('noprice'), 'failed', nodes);
    Check(PosEx('price', nodes) > 0, nodes);
    CheckEqual(script.Count, 0, 'nobody was asked');
    // and an answer which does not say its tokens
    g.Nodes[1].Params := _JsonFast('{"model":"known-m","prompt":"one"}');
    script.Say('how much was it?');
    script.NoUsage;
    CheckEqual(Run('nousage'), 'failed', nodes);
    Check(PosEx('budget', nodes) > 0, nodes);
    CheckEqual(script.Count, 1);
    // what is known is spent as before
    script.Say('done');
    CheckEqual(Run('priced'), 'completed', nodes);
    // with no budget, a model with no price is only told as such
    impl.MaxUsd := 0;
    g.Nodes[1].Params := _JsonFast('{"model":"other","prompt":"one"}');
    script.Say('done');
    CheckEqual(Run('nobudget'), 'completed', nodes);
    CheckEqual(script.Count, 3);
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

{ TFakeModels }

function TFakeModels.Names: TRawUtf8DynArray;
begin
  result := nil;
  SetLength(result, 2);
  result[0] := 'big.gguf';
  result[1] := 'small.gguf';
end;

function TFakeModels.Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
begin
  inc(Asked);
  Name := aName;
  Gpu := aGpu;
  result := Script;
end;


{ TTestGraphAgents }

procedure TTestGraphAgents.AgentLocalModels;
var
  impl: TGraphService;
  svc: IGraphService;
  own, usual: TScriptedClient;
  ownRef, usualRef: ILlmClient;
  models: TFakeModels;
  clients: TLlmClients;
  native: TNativeModels;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input, offered: variant;
  last: RawUtf8;
  folder: TFileName;
  names: TRawUtf8DynArray;

  function Run(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('a', g.ToVariant);
    try
      id := svc.Start('a', input, 0);
    except
      // what the parameters tell is refused before the run
      on E: Exception do
      begin
        last := StringToUtf8(E.Message);
        result := 'failed';
        exit;
      end;
    end;
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    result := _Safe(res)^.U['state'];
  end;

  procedure Refused(const aName: RawUtf8);
  begin
    try
      native.Client(aName, false);
      Check(false, aName);
    except
      on ENativeModels do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  own := TScriptedClient.Create;
  ownRef := own;
  usual := TScriptedClient.Create;
  usualRef := usual;
  models := TFakeModels.Create;
  models.Script := ownRef;
  clients := TLlmClients.Create;
  clients.OnNative := models.Client;
  runner := TAgentRunner.Create(usualRef);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage, nil, clients.Client, models.Names);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // what the editor offers
    offered := svc.FieldChoices('agent', 'localModel', _JsonFast('{}'));
    CheckEqual(_Safe(offered)^.Count, 2);
    CheckEqual(_Safe(_Safe(offered)^.Values[1])^.U['value'], 'small.gguf');
    // a model of this computer, on the processor
    own.Say('from here');
    CheckEqual(Run('{"prompt":"one","provider":"this computer",' +
      '"localModel":"small.gguf"}'), 'completed', last);
    CheckEqual(models.Asked, 1);
    CheckEqual(models.Name, 'small.gguf');
    Check(not models.Gpu);
    CheckEqual(own.Count, 1);
    CheckEqual(usual.Count, 0, 'the usual provider was not asked');
    Check(PosEx('from here', last) > 0, last);
    // and on the graphics card
    own.Say('faster');
    CheckEqual(Run('{"prompt":"two","provider":"this computer",' +
      '"localModel":"big.gguf","localDevice":"gpu"}'), 'completed', last);
    CheckEqual(models.Name, 'big.gguf');
    Check(models.Gpu);
    // what makes no sense is refused before any model is loaded
    CheckEqual(Run('{"prompt":"x","provider":"this computer"}'), 'failed');
    Check(PosEx('does not say which model of this computer', last) > 0, last);
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf","providerUrl":"http://a.test"}'), 'failed');
    Check(PosEx('no address', last) > 0, last);
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf","program":"claude"}'), 'failed');
    CheckEqual(Run('{"model":"m","prompt":"x","provider":"anthropic",' +
      '"localModel":"small.gguf"}'), 'failed');
    Check(PosEx('another provider', last) > 0, last);
    CheckEqual(models.Asked, 2, 'no model was asked for them');
    // who has no model says so
    clients.OnNative := nil;
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf"}'), 'failed');
    Check(PosEx('No model of this computer', last) > 0, last);
    // the folder of models: only its own GGUF files, by their name
    folder := Executable.ProgramFilePath + 'graphmodels';
    DirectoryDelete(folder, FILES_ALL, true);
    ForceDirectories(folder);
    FileFromString('x', folder + PathDelim + 'b.gguf');
    FileFromString('x', folder + PathDelim + 'A.gguf');
    FileFromString('x', folder + PathDelim + 'notes.txt');
    native := TNativeModels.Create(folder);
    try
      names := native.Names;
      CheckEqual(length(names), 2);
      CheckEqual(names[0], 'A.gguf');
      CheckEqual(names[1], 'b.gguf');
      Refused('');
      Refused('notes.txt');
      Refused('missing.gguf');
      Refused('..\b.gguf');
      Refused('../b.gguf');
      Refused('sub/b.gguf');
      Refused('c:b.gguf');
      Refused('.gguf');
    finally
      native.Free;
      DirectoryDelete(folder, FILES_ALL, true);
    end;
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    clients.Free;
    models.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

end.
