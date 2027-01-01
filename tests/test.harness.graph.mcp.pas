/// regression tests of the Model Context Protocol, for a node and for an agent
unit test.harness.graph.mcp;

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
  mormot.net.sock,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.flow,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.http,
  harness.app.mcp,
  mormot.ai.mcp,
  mormot.ai.mcp.server,
  harness.app.secrets,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.agent,
  test.harness.graph.utils;

type
  /// the Model Context Protocol, for a node and for an agent
  TTestGraphMcp = class(TGraphTest)
  published
    procedure Mcp;
    procedure AgentTools;
    procedure Renewal;
    procedure ConcurrentRenewal;
    procedure LostResponse;
  end;


implementation

type
  /// consumes the POST and closes the socket before sending a response
  TLostResponse = class(TThread)
  public
    Listener: TCrtSocket;
    Received: integer;
    procedure Execute; override;
  end;

procedure TLostResponse.Execute;
var
  peer: TCrtSocket;
  line: RawUtf8;
begin
  while not Terminated do
    if neRead in Listener.Sock.WaitFor(50, [neRead]) then
    begin
      peer := Listener.AcceptIncoming;
      if peer = nil then
        continue;
      try
        repeat
          peer.SockRecvLn(line);
        until line = '';
        if peer.SockInRead(2) = '{}' then
          inc(Received);
      finally
        peer.Free;
      end;
    end;
end;

procedure TTestGraphMcp.LostResponse;
var
  server: TLostResponse;
  address: TNetAddr;
  port: THttpPort;
  call: THttpCall;
  reply: THttpReply;
begin
  // A scripted IHttpPort would miss retries inside the HTTP client itself.
  server := TLostResponse.Create(true);
  port := THttpPort.Create(2000);
  try
    server.Listener := TCrtSocket.Bind('127.0.0.1:0', nlTcp, 2000);
    Check(server.Listener.Sock.GetName(address) = nrOk);
    port.Reach := hrLocal;
    call.Method := 'POST';
    call.Url := FormatUtf8('http://127.0.0.1:%/mcp', [address.Port]);
    call.Body := '{}';
    server.Start;
    try
      try
        port.Call(call, reply);
        Check(reply.Status >= 400);
      except
        on E: EHttpPort do
          Check(true);
      end;
    finally
      server.Terminate;
      server.WaitFor;
    end;
    Check(server.FatalException = nil);
    CheckEqual(server.Received, 1, 'a lost reply must not repeat a POST');
  finally
    port.Free;
    server.Listener.Free;
    server.Free;
  end;
end;

const
  /// the server of the tools of TRotatingHttp, and the credential it asks
  ROTATING_URL = 'https://mcp.example.org/mcp';
  ROTATING_CREDENTIAL = '{"kind":"oauth2",' +
    '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
    '"refreshToken":"%"}';
  /// how many agents call the server at once
  ROTATING_CALLERS = 8;

type
  /// a scripted server of tools, with the server of its tokens
  // - a refresh token is good once: each answer of /token gives the next one,
  // and the access token which was good before is refused from then on
  TRotatingHttp = class(TInterfacedObject, IHttpPort)
  public
    Safe: TLightLock;
    /// how many tokens were given, and the ones which are good now
    Serial: integer;
    Refresh, Access: RawUtf8;
    /// what expires_in says, and how long /token takes to answer
    Life, SlowMs: integer;
    /// the questions to /token, the ones with a refresh token which is not
    // the good one, the 401 of the tools, and the calls of a tool which were
    // done
    Asked, Reused, Refused, Done: integer;
    ChangeHosts: TStoredSecrets;
    Pages: integer;
    /// the next calls of a tool are done, then their answer is lost, or is a
    // 502
    Lose, Bad: integer;
    /// what the tools answer whatever the token: 401 or 403
    Deny: integer;
    constructor Create;
    /// the server forgets the access token it gave, before its time
    procedure Expire;
    // IHttpPort methods
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
  end;

  /// an agent which calls its tool while the others do
  TSendThread = class(TThread)
  public
    Tools: ILlmToolbox;
    Said: RawUtf8;
    procedure Execute; override;
  end;


{ TRotatingHttp }

constructor TRotatingHttp.Create;
begin
  inherited Create;
  Refresh := 'refresh-0';
  Life := 3600;
end;

procedure TRotatingHttp.Expire;
begin
  Safe.Lock;
  Access := '';
  Safe.UnLock;
end;

procedure TRotatingHttp.CallPublic(const aCall: THttpCall;
  out aReply: THttpReply);
begin
  Call(aCall, aReply);
end;

procedure TRotatingHttp.Call(const aCall: THttpCall; out aReply: THttpReply);
var
  lost: boolean;
begin
  aReply.Headers := 'Content-Type: application/json';
  aReply.Body := '';
  if PosEx('/token', aCall.Url) > 0 then
  begin
    // long enough for the other callers to be refused meanwhile
    if SlowMs > 0 then
      SleepHiRes(SlowMs);
    Safe.Lock;
    try
      inc(Asked);
      if PosEx('&refresh_token=' + Refresh + '&', aCall.Body) = 0 then
      begin
        inc(Reused);
        aReply.Status := 400;
        aReply.Body := '{"error":"invalid_grant"}';
        exit;
      end;
      inc(Serial);
      FormatUtf8('refresh-%', [Serial], Refresh);
      FormatUtf8('tok-%', [Serial], Access);
      aReply.Status := 200;
      FormatUtf8('{"access_token":"%","expires_in":%,"refresh_token":"%"}',
        [Access, Life, Refresh], aReply.Body);
    finally
      Safe.UnLock;
    end;
    exit;
  end;
  lost := false;
  Safe.Lock;
  try
    if Deny <> 0 then
    begin
      inc(Refused);
      aReply.Status := Deny;
      exit;
    end;
    if (Access = '') or
       (PosEx(#13#10'Authorization: Bearer ' + Access + #13#10,
          #13#10 + aCall.Headers + #13#10) = 0) then
    begin
      inc(Refused);
      aReply.Status := 401;
      exit;
    end;
    aReply.Status := 200;
    if (ChangeHosts <> nil) and (PosEx('"tools/list"', aCall.Body) > 0) then
    begin
      inc(Pages);
      if Pages = 1 then
      begin
        ChangeHosts.PutCredential('tools', FormatUtf8(ROTATING_CREDENTIAL,
          [Refresh]), '');
        aReply.Body := '{"jsonrpc":"2.0","result":{"tools":[],"nextCursor":"more"}}';
        exit;
      end;
    end;
    if PosEx('"tools/list"', aCall.Body) > 0 then
      aReply.Body := '{"jsonrpc":"2.0","result":{"tools":[{"name":"send",' +
        '"description":"Sends a mail","inputSchema":{"type":"object",' +
        '"properties":{}}}]}}'
    else if PosEx('"tools/call"', aCall.Body) > 0 then
    begin
      inc(Done);
      FormatUtf8('{"jsonrpc":"2.0","result":{"content":[{"type":"text",' +
        '"text":"sent %"}]}}', [Done], aReply.Body);
      if Lose > 0 then
      begin
        dec(Lose);
        lost := true;
      end
      else if Bad > 0 then
      begin
        dec(Bad);
        aReply.Status := 502;
        aReply.Body := 'Bad Gateway';
      end;
    end
    else
      aReply.Body := '{"jsonrpc":"2.0","result":{}}';
  finally
    Safe.UnLock;
  end;
  if lost then
    EGraphFailure.RaiseKind('network', 0, 'The server did not answer', []);
end;

/// what a tool answered, or how it failed
function Send(const aTools: ILlmToolbox): RawUtf8;
begin
  try
    result := aTools.Execute('mcp_send', '{}');
  except
    on E: Exception do
      FormatUtf8('raised % %', [ClassNameShort(E)^, E.Message], result);
  end;
end;

/// the refresh token which is stored now
function StoredRefresh(const aStore: ICredentialStore): RawUtf8;
var
  json: SpiUtf8;
  hosts: RawUtf8;
  fields: variant;
begin
  result := '';
  if not aStore.GetCredential('tools', json, hosts) then
    exit;
  fields := _Json(json, JSON_FAST);
  result := _Safe(fields)^.U['refreshToken'];
end;


{ TSendThread }

procedure TSendThread.Execute;
begin
  Said := Send(Tools);
end;

{ TTestGraphMcp }

procedure TTestGraphMcp.Mcp;
var
  impl: TGraphService;
  svc: IGraphService;
  vault: TStoredSecrets;
  keep: ISecretStore;
  http: TFakeHttp;
  port: IHttpPort;
  real: THttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  g: TGraphDef;
  input: variant;
  last, url, all: RawUtf8;
  before, tcp, i: PtrInt;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    if http <> nil then
      before := length(http.Calls);
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('tools', g.ToVariant);
    id := svc.Start('tools', input, 0);
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    Check(PosEx('tok-', last + VariantSaveJson(svc.Events(id, 0))) = 0, 'no token');
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed'
    else
      result := 'completed';
  end;

  procedure Route(const aPart, aBody: RawUtf8);
  var
    n: PtrInt;
  begin
    n := length(http.Parts);
    SetLength(http.Parts, n + 1);
    SetLength(http.Bodies, n + 1);
    http.Parts[n] := aPart;
    http.Bodies[n] := aBody;
  end;

begin
  // a real server of the revision without a handshake
  http := nil;
  server := TMcpServer.Create('GraphTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    server.RegisterTool(TSumTool.Create);
    server.Start;
    tcp := 21300 + integer(GetTickCount64 mod 500);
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
    FormatUtf8('http://127.0.0.1:%/mcp', [tcp], url);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'mcp.call');
    g.AddLink('t', 'out', 'm', 'in');
    if transport <> nil then
    begin
      CheckEqual(Call(FormatUtf8('{"url":"%","operation":"list"}', [url])),
        'completed', last);
      Check(PosEx('"count":1', last) > 0, last);
      Check(PosEx('"name":"sum"', last) > 0, last);
      Check(PosEx('"description":"Adds two numbers"', last) > 0);
      Check(PosEx('"required":["a","b"]', last) > 0, last);
      // what an editor asks to offer the names of the tools
      CheckEqual(VariantSaveJson(svc.FieldChoices('mcp.call', 'tool',
        _ObjFast(['url', url]))), '[{"value":"sum","text":"Adds two numbers"}]');
      try
        svc.FieldChoices('mcp.call', 'url', _ObjFast(['url', url]));
        Check(false, 'another field');
      except
        on EGraph do
          ;
      end;
      try
        svc.FieldChoices('compose', 'value', _ObjFast(['url', url]));
        Check(false, 'another kind');
      except
        on EGraph do
          ;
      end;
      try
        svc.FieldChoices('mcp.call', 'tool', _ObjFast(['url', '']));
        Check(false, 'no address');
      except
        on EGraph do
          ;
      end;
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum",' +
        '"arguments":"{\"a\":40,\"b\":2}"}', [url])), 'completed', last);
      Check(PosEx('"text":"40 + 2 = 42"', last) > 0, last);
      // said at once, without the handshake which this server refuses
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","protocol":"2026-07-28",' +
        '"arguments":"{\"a\":1,\"b\":2}"}', [url])), 'completed', last);
      Check(PosEx('"text":"1 + 2 = 3"', last) > 0, last);
      // a tool which says that it failed fails the node
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum",' +
        '"arguments":"{\"a\":-1,\"b\":2}"}', [url])), 'failed');
      Check(PosEx('The tool [sum] failed: no negative number', last) > 0, last);
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"nothing"}', [url])), 'failed');
      Check(PosEx('The MCP server answered:', last) > 0, last);
      // the other revision is not spoken by this server
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","protocol":"2025-06-18",' +
        '"arguments":"{\"a\":1,\"b\":2}"}', [url])), 'failed');
    end;
    // what is refused before any call
    CheckEqual(Call('{"url":"ftp://x/mcp","tool":"sum"}'), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":""}', [url])), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":"a b"}', [url])), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","arguments":"[1]"}',
      [url])), 'failed');
  finally
    g.Free;
    svc := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
  // a scripted server of the revision with a handshake and a session
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"tok-1","expires_in":3600}';
  http.Head := 'Mcp-Session-Id: sess-7';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('tools', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"refreshToken":"refresh-1"}', 'mcp.example.org');
    svc.SetCredential('other', '{"kind":"bearer","token":"tok-other"}',
      'api.example.org');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'mcp.call');
    g.AddLink('t', 'out', 'm', 'in');
    Route('"initialize"', '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":' +
      '"2025-03-26","capabilities":{},"serverInfo":{"name":"old"}}}');
    // the answer comes as events, after a notification of the server
    Route('"tools/call"', 'event: message'#10'data: {"jsonrpc":"2.0","method":' +
      '"notifications/progress","params":{}}'#10#10'event: message'#10 +
      'data: {"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text",' +
      '"text":"first"},{"type":"image","data":"AAAA"},{"type":"text",' +
      '"text":"second"}],"structuredContent":{"total":2}}}'#10#10);
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search","arguments":"{\"q\":\"x\"}"}'), 'completed', last);
    Check(PosEx('"text":"first\nsecond"', last) > 0, last);
    Check(PosEx('"structured":{"total":2}', last) > 0, last);
    // the token, the handshake, its notification, the call, the end
    CheckEqual(length(http.Calls) - before, 5);
    if length(http.Calls) - before = 5 then
    begin
      CheckEqual(http.Calls[before].Url, 'https://auth.example.org/token');
      Check(PosEx('"method":"initialize"', http.Calls[before + 1].Body) > 0);
      Check(PosEx('"protocolVersion":"2025-06-18"', http.Calls[before + 1].Body) > 0);
      Check(PosEx('Authorization: Bearer tok-1', http.Calls[before + 1].Headers) > 0);
      Check(PosEx('Mcp-Session-Id', http.Calls[before + 1].Headers) = 0);
      Check(PosEx('"method":"notifications/initialized"',
        http.Calls[before + 2].Body) > 0);
      Check(PosEx('"id"', http.Calls[before + 2].Body) = 0);
      all := http.Calls[before + 3].Headers;
      Check(PosEx('Mcp-Session-Id: sess-7', all) > 0, all);
      Check(PosEx('MCP-Protocol-Version: 2025-03-26', all) > 0, all);
      Check(PosEx('Mcp-Method', all) = 0);
      all := http.Calls[before + 3].Body;
      Check(PosEx('"name":"search"', all) > 0, all);
      Check(PosEx('_meta', all) = 0, all);
      CheckEqual(http.Calls[before + 4].Method, 'DELETE');
      Check(PosEx('Mcp-Session-Id: sess-7', http.Calls[before + 4].Headers) > 0);
    end;
    // a token which is refused is asked again, once
    http.TokenBody := '{"access_token":"tok-2","expires_in":3600}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search"}'), 'completed', last);
    Check(PosEx('Bearer tok-2', http.Calls[high(http.Calls)].Headers) > 0);
    // what the server says of an error
    http.Bodies[1] := '{"jsonrpc":"2.0","id":2,"error":{"code":-32602,' +
      '"message":"Unknown tool: search"}}';
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search"}'), 'failed');
    Check(PosEx('The MCP server answered: Unknown tool: search', last) > 0, last);
    before := length(http.Calls);
    try
      svc.FieldChoices('mcp.call', 'tool', _ObjFast([
        'url', 'https://mcp.example.org/mcp', 'credential', 'other']));
      Check(false, 'kept for another server');
    except
      on E: Exception do
        Check(PosEx('may not be sent', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(length(http.Calls), before, 'nothing was sent');
    // a credential kept for another server is not sent to this one
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"other",' +
      '"tool":"search"}'), 'failed');
    Check(PosEx('may not be sent', last) > 0, last);
    CheckEqual(length(http.Calls) - before, 0);
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

type
  /// a tool which an agent was not allowed
  TEraseTool = class(TInterfacedObject, IMcpTool)
  public
    function GetName: RawUtf8;
    function GetDescription: RawUtf8;
    function GetInputSchema: variant;
    function Execute(const Args: variant; const AuthCtx: TMcpAuthContext): variant;
  end;

var
  EraseCalls: integer;


{ TEraseTool }

function TEraseTool.GetName: RawUtf8;
begin
  result := 'erase';
end;

function TEraseTool.GetDescription: RawUtf8;
begin
  result := 'Erases everything';
end;

function TEraseTool.GetInputSchema: variant;
begin
  result := _JsonFast('{"type":"object","properties":{}}');
end;

function TEraseTool.Execute(const Args: variant;
  const AuthCtx: TMcpAuthContext): variant;
begin
  inc(EraseCalls);
  result := _ObjFast([
    'content', _ArrFast([_ObjFast(['type', 'text', 'text', 'erased'])])]);
end;


{ TTestGraphMcp }

procedure TTestGraphMcp.AgentTools;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  real: THttpPort;
  port: IHttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  choices: IFieldChoices;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  tools: TLlmToolDynArray;
  input: variant;
  url, names, said: RawUtf8;
  tcp, i: PtrInt;

  procedure Fails(const aParams, aWhy: RawUtf8);
  begin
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
  end;

begin
  EraseCalls := 0;
  server := TMcpServer.Create('AgentTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(registry, port, stage);
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'agenttools');
  try
    server.RegisterTool(TSumTool.Create);
    server.RegisterTool(TEraseTool.Create);
    server.Start;
    tcp := 21900 + integer(GetTickCount64 mod 500);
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
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent', FormatUtf8('{"model":"m","prompt":"Add.",' +
      '"mcpUrl":"%","mcpTools":" sum ,"}', [url]));
    g.AddLink('t', 'out', 'a', 'in');
    script.Call('mcp_sum', '{"a":2,"b":3}');
    script.Call('mcp_erase', '{}');
    script.Call('mcp_sum', '{"a":-1,"b":1}');
    script.Call('read_file', '{"path":"none.txt"}');
    script.Say('It is 5');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.Count, 5);
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'It is 5');
    // the model is told the tool which was named, and not the other one
    tools := script.Request(0).Tools;
    names := '';
    for i := 0 to high(tools) do
    begin
      names := names + ' ' + tools[i].Name;
      if tools[i].Name = 'mcp_sum' then
      begin
        CheckEqual(tools[i].Description, 'Adds two numbers');
        Check(PosEx('"required":["a","b"]', tools[i].ParametersJson) > 0,
          tools[i].ParametersJson);
      end;
    end;
    Check(PosEx(' mcp_sum', names) > 0, names);
    Check(PosEx(' read_file', names) > 0, names);
    Check(PosEx('erase', names) = 0, names);
    // what the server answered goes back to the model
    CheckEqual(script.LastContent(1), '2 + 3 = 5');
    said := script.LastContent(2);
    Check(PosEx('Error:', said) = 1, said);
    Check(PosEx('unknown tool', said) > 0, said);
    CheckEqual(EraseCalls, 0, 'a tool which was not named is not called');
    CheckEqual(script.LastContent(3), 'Error: no negative number');
    Check(PosEx('Error:', script.LastContent(4)) = 1, 'the tools of the files');
    // what the editor offers for the field
    Check(Supports(registry.Find('agent'), IFieldChoices, choices));
    said := VariantSaveJson(choices.Choices('mcpTools',
      _ObjFast(['mcpUrl', url]), nil));
    Check(PosEx('"value":"sum"', said) > 0, said);
    Check(PosEx('"value":"erase"', said) > 0, said);
    // asked by who is no user, a server of this computer is not reached
    try
      choices.Choices('mcpTools', _ObjFast(['mcpUrl', url, 'public', true]),
        nil);
      Check(false, 'only a public address');
    except
      on E: Exception do
        Check(PosEx('sum', StringToUtf8(E.Message)) = 0, E.Message);
    end;
    choices := nil;
    // what is refused before the model is asked anything
    Fails(FormatUtf8('{"model":"m","prompt":"x","mcpUrl":"%",' +
      '"mcpTools":"sum,nothing"}', [url]), 'The server has no tool [nothing]');
    Fails(FormatUtf8('{"model":"m","prompt":"x","mcpUrl":"%"}', [url]),
      'say which of its tools');
    Fails('{"model":"m","prompt":"x","mcpTools":"sum"}', 'and no server');
    Fails('{"model":"m","prompt":"x","mcpUrl":"ftp://127.0.0.1/mcp",' +
      '"mcpTools":"sum"}', 'is not an http or https URL');
    CheckEqual(script.Count, 5, 'the model was not asked');
    CheckEqual(EraseCalls, 0);
  finally
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    port := nil;
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
end;

procedure TTestGraphMcp.Renewal;
var
  http: TRotatingHttp;
  port: IHttpPort;
  registry: TNodeRegistry;
  tokens: THttpRequestNode;
  mcp: TMcpNode;
  vault: TStoredSecrets;
  store: ICredentialStore;
  tools: ILlmToolbox;
  said: RawUtf8;
  refused: integer;
begin
  fDb := THarnessDatabase.Create('');
  registry := TNodeRegistry.Create;
  http := TRotatingHttp.Create;
  port := http;
  // the registry owns both
  tokens := THttpRequestNode.Create(port);
  registry.Register(tokens);
  mcp := TMcpNode.Create(port, tokens);
  registry.Register(mcp);
  vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
  store := vault;
  try
    vault.PutCredential('tools', FormatUtf8(ROTATING_CREDENTIAL, ['refresh-0']),
      'mcp.example.org');
    // the tools of an agent are its own for as long as it works
    tools := mcp.Toolbox(store, ROTATING_URL, 'tools', 'send', MCP_MODERN);
    CheckEqual(http.Asked, 1);
    CheckEqual(Send(tools), 'sent 1');
    CheckEqual(StoredRefresh(store), 'refresh-1');
    // a token which its server forgot before its time: another one is asked,
    // and the call is sent again
    http.Expire;
    CheckEqual(Send(tools), 'sent 2');
    CheckEqual(http.Asked, 2);
    CheckEqual(http.Reused, 0);
    CheckEqual(StoredRefresh(store), 'refresh-2');
    // a token whose time is over is not sent: another one is asked first
    http.Life := 1;
    http.Expire;
    CheckEqual(Send(tools), 'sent 3');
    http.Life := 3600;
    refused := http.Refused;
    SleepHiRes(1200);
    CheckEqual(Send(tools), 'sent 4');
    CheckEqual(http.Asked, 4);
    CheckEqual(http.Refused, refused, 'asked before the server refused');
    CheckEqual(http.Reused, 0);
    CheckEqual(StoredRefresh(store), 'refresh-4');
    // an answer which was lost says nothing of what the tool did: the call
    // is not sent again
    http.Lose := 1;
    said := Send(tools);
    Check(PosEx('raised', said) = 1, said);
    CheckEqual(http.Done, 5, 'done once');
    CheckEqual(http.Asked, 4);
    http.Bad := 1;
    said := Send(tools);
    Check(PosEx('502', said) > 0, said);
    CheckEqual(http.Done, 6, 'done once');
    CheckEqual(http.Asked, 4);
    // who is known and not allowed gets no other token
    http.Deny := 403;
    said := Send(tools);
    Check(PosEx('raised EMcpRefused', said) = 1, said);
    CheckEqual(http.Asked, 4);
    // a server which refuses the new token too is not asked a third time
    http.Deny := 401;
    refused := http.Refused;
    said := Send(tools);
    Check(PosEx('raised EMcpRefused', said) = 1, said);
    CheckEqual(http.Asked, 5);
    CheckEqual(http.Refused, refused + 2);
    Check(PosEx('tok-', said) = 0, 'no token in an error');
    Check(PosEx('refresh-', said) = 0, 'no refresh token in an error');
    CheckEqual(http.Done, 6);
    http.Deny := 0;
    CheckEqual(Send(tools), 'sent 7');
    CheckEqual(http.Asked, 5);
    // the server of the tokens does not know the refresh token any more
    http.Refresh := 'refresh-lost';
    http.Expire;
    said := Send(tools);
    Check(PosEx('invalid_grant', said) > 0, said);
    Check(PosEx('tok-', said) = 0, 'no token in an error');
    Check(PosEx('refresh-', said) = 0, 'no refresh token in an error');
    CheckEqual(http.Done, 7);
    // Neither a cached token nor a new token may go to the previous host.
    http.Refresh := StoredRefresh(store);
    vault.PutCredential('tools', FormatUtf8(ROTATING_CREDENTIAL,
      [http.Refresh]), 'other.example.org');
    refused := http.Refused;
    said := Send(tools);
    Check(PosEx('may not be sent', said) > 0, said);
    CheckEqual(http.Refused, refused, 'no call with the cached token');
    CheckEqual(http.Asked, 6, 'no refresh for a forbidden host');
    Check(vault.RemoveCredential('tools'));
    said := Send(tools);
    Check(PosEx('unknown', said) > 0, said);
    CheckEqual(http.Refused, refused);
    CheckEqual(http.Asked, 6);
    CheckEqual(http.Done, 7);
    // Public discovery must stop if a credential loses its host restriction.
    vault.PutCredential('tools', FormatUtf8(ROTATING_CREDENTIAL,
      [http.Refresh]), 'mcp.example.org');
    http.ChangeHosts := vault;
    try
      mcp.Choices('tool', _ObjFast(['url', ROTATING_URL, 'protocol', MCP_MODERN,
        'public', true, 'credential', 'tools']), store);
      Check(false, 'second page was allowed');
    except
      on E: EGraph do
        Check(PosEx('kept for any server', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(http.Pages, 1);
  finally
    tools := nil;
    store := nil;
    registry.Free;
    port := nil;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphMcp.ConcurrentRenewal;
var
  http: TRotatingHttp;
  port: IHttpPort;
  registry: TNodeRegistry;
  tokens: THttpRequestNode;
  mcp: TMcpNode;
  vault: TStoredSecrets;
  store: ICredentialStore;
  tools: array[0..ROTATING_CALLERS - 1] of ILlmToolbox;
  refused, i: integer;

  // apart, so that nothing of it is left when the store is closed
  procedure Connect;
  var
    c: PtrInt;
  begin
    for c := 0 to high(tools) do
      tools[c] := mcp.Toolbox(store, ROTATING_URL, 'tools', 'send', MCP_MODERN);
  end;

  procedure AllAtOnce;
  var
    callers: array[0..ROTATING_CALLERS - 1] of TSendThread;
    c: PtrInt;
  begin
    for c := 0 to high(callers) do
    begin
      callers[c] := TSendThread.Create({suspended=}true);
      callers[c].Tools := tools[c];
    end;
    for c := 0 to high(callers) do
      callers[c].Start;
    for c := 0 to high(callers) do
    begin
      callers[c].WaitFor;
      Check(PosEx('sent ', callers[c].Said) = 1, callers[c].Said);
      callers[c].Free;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  registry := TNodeRegistry.Create;
  http := TRotatingHttp.Create;
  port := http;
  tokens := THttpRequestNode.Create(port);
  registry.Register(tokens);
  mcp := TMcpNode.Create(port, tokens);
  registry.Register(mcp);
  vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
  store := vault;
  try
    vault.PutCredential('tools', FormatUtf8(ROTATING_CREDENTIAL, ['refresh-0']),
      'mcp.example.org');
    Connect;
    CheckEqual(http.Asked, 1, 'one token for all');
    http.SlowMs := 50;
    // all are refused at once: one of them asks, with a refresh token which
    // is good once, and the others send the token it was given
    http.Expire;
    AllAtOnce;
    CheckEqual(http.Asked, 2, 'one of them asked');
    CheckEqual(http.Reused, 0, 'a refresh token is used once');
    CheckEqual(http.Done, ROTATING_CALLERS);
    CheckEqual(StoredRefresh(store), 'refresh-2');
    // the time of their token is over for all at once
    http.Life := 1;
    http.Expire;
    CheckEqual(Send(tools[0]), FormatUtf8('sent %', [ROTATING_CALLERS + 1]));
    http.Life := 3600;
    refused := http.Refused;
    SleepHiRes(1200);
    AllAtOnce;
    CheckEqual(http.Asked, 4, 'one of them asked');
    CheckEqual(http.Reused, 0, 'a refresh token is used once');
    CheckEqual(http.Refused, refused, 'asked before the server refused');
    CheckEqual(http.Done, 2 * ROTATING_CALLERS + 1);
    CheckEqual(StoredRefresh(store), 'refresh-4');
  finally
    for i := 0 to high(tools) do
      tools[i] := nil;
    store := nil;
    registry.Free;
    port := nil;
    FreeAndNil(fDb);
  end;
end;

end.
