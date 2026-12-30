/// regression tests of the MCP server of the graphs, for agents
unit test.harness.graph.mcp.server;

interface

{$I mormot.defines.inc}

uses
  {$ifdef OSWINDOWS}
  mormot.core.os.security,
  {$else}
  baseunix,
  {$endif OSWINDOWS}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.mcp,
  harness.infra.http,
  harness.infra.tokenfile,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.store,
  harness.app.mcp,
  harness.infra.store.orm,
  harness.serv.daemon,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote.client,
  harness.app.graph.mask,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools,
  harness.serv.graph.mcp.transport,
  harness.serv.graph.mcp,
  test.harness.graph.utils;

type
  /// what the tests of the tools of the agents share
  TGraphMcpTest = class(TGraphTest)
  protected
    fImpl: TGraphService;
    fService: IGraphService;
    fServer: TGraphMcpServer;
    /// the text of the last answer, and whether it is a failure
    fText: RawUtf8;
    fFailed: boolean;
    /// how the agent names itself
    fClient: RawUtf8;
    /// the kinds of nodes which a test needs more, before the service
    procedure AddKinds; virtual;
    procedure OpenServer(aScopes: TGraphMcpScopes = [gsRead];
      aVerifier: IMcpTokenVerifier = nil);
    procedure CloseServer;
    /// call a tool as a client does, without a network
    function Call(const aTool: RawUtf8; const aArgs: RawUtf8 = '{}'): variant;
    function Refused(const aTool, aArgs, aWhy: RawUtf8): boolean;
    /// listen on a port which is free, from this one
    function Listening(aFrom: integer): boolean;
  end;

  /// what an agent may read of the graphs
  TTestGraphMcpServer = class(TGraphMcpTest)
  published
    procedure Mask;
    procedure Tools;
    procedure Runs;
    procedure Scopes;
    procedure Http;
    procedure DatabaseFile;
    procedure Daemon;
    procedure TokenFile;
    procedure DaemonToken;
  end;


implementation

const
  /// secrets which a user or a server could have left in a graph or a run
  KEY_OPENAI = 'sk-proj-0a1B2c3D4e5F6g7H8i9J';
  KEY_GITHUB = 'ghp_0123456789abcdefghijABCDEFGHIJ012345';

type
  /// knows two tokens
  TFakeVerifier = class(TInterfacedObject, IMcpTokenVerifier)
  public
    function VerifyToken(const aToken, aResource: RawUtf8;
      out aAuthCtx: TMcpAuthContext): TMcpTokenResult;
  end;

function TFakeVerifier.VerifyToken(const aToken, aResource: RawUtf8;
  out aAuthCtx: TMcpAuthContext): TMcpTokenResult;
begin
  result := mtrInvalid;
  if aToken = 'reader' then
    AddRawUtf8(aAuthCtx.Scopes, 'graph:read')
  else if aToken = 'other' then
  begin
    // neither a part of the name nor another right is enough
    AddRawUtf8(aAuthCtx.Scopes, 'graph');
    AddRawUtf8(aAuthCtx.Scopes, 'graph:write');
  end
  else
    exit;
  aAuthCtx.IsAuthenticated := true;
  aAuthCtx.UserID := aToken;
  result := mtrValid;
end;


{ TGraphMcpTest }

procedure TGraphMcpTest.AddKinds;
begin
end;

procedure TGraphMcpTest.OpenServer(aScopes: TGraphMcpScopes;
  aVerifier: IMcpTokenVerifier);
begin
  Open;
  AddKinds;
  fClient := 'test';
  fImpl := TGraphService.Create(fDb, fRegistry);
  fService := fImpl;
  fServer := TGraphMcpServer.Create(TGraphSource.Create(fService), aScopes);
  if aVerifier <> nil then
    fServer.Protect(aVerifier, 'http://127.0.0.1/mcp',
      ['https://login.example.org']);
  fServer.Server.Start;
end;

procedure TGraphMcpTest.CloseServer;
begin
  FreeAndNil(fServer);
  fImpl := nil;
  fService := nil;
  Close;
end;

function TGraphMcpTest.Call(const aTool, aArgs: RawUtf8): variant;
var
  reply, answer: variant;
  talk: TGraphMcpTalk;
  nobody: TMcpAuthContext;
  scope: RawUtf8;
begin
  talk := TGraphMcpTalk.Create(fServer.Server);
  try
    reply := _JsonFast(talk.Answer(FormatUtf8(
    '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"%",' +
    '"arguments":%,"_meta":{' +
    '"io.modelcontextprotocol/protocolVersion":"2026-07-28",' +
    '"io.modelcontextprotocol/clientInfo":{"name":"%","version":"1"},' +
      '"io.modelcontextprotocol/clientCapabilities":{}}}}', [aTool, aArgs,
      fClient]), nobody, scope));
  finally
    talk.Free;
  end;
  answer := _Safe(reply)^.GetValueOrNull('result');
  fText := McpText(answer);
  fFailed := _Safe(answer)^.B['isError'];
  result := _JsonFast(fText);
end;

function TGraphMcpTest.Refused(const aTool, aArgs, aWhy: RawUtf8): boolean;
begin
  Call(aTool, aArgs);
  result := fFailed and
            (PosEx(aWhy, fText) > 0);
end;

function TGraphMcpTest.Listening(aFrom: integer): boolean;
var
  i: integer;
begin
  result := false;
  for i := 0 to 19 do
    try
      fServer.StartHttp(aFrom + i);
      result := true;
      exit;
    except
      // this port is taken
    end;
end;


{ TTestGraphMcpServer }

procedure TTestGraphMcpServer.Mask;

  procedure Same(const aText: RawUtf8);
  begin
    CheckEqual(MaskText(aText), aText);
  end;

begin
  Check(IsSecretMember('Set-Cookie'));
  Check(IsSecretMember('access_token'));
  Check(IsSecretMember('X-Api-Key'));
  Check(IsSecretMember('clientSecret'));
  Check(not IsSecretMember('maxTokens'));
  Check(not IsSecretMember('key'));
  // where a secret is known by its name
  CheckEqual(MaskText('Authorization: Bearer abc'), 'Authorization: ***');
  CheckEqual(MaskText('Accept: a/b'#13#10'Set-Cookie: id=1; Path=/'#13#10'X-B: 2'),
    'Accept: a/b'#13#10'Set-Cookie: ***'#13#10'X-B: 2');
  CheckEqual(MaskText('https://a.org/x?api_key=12&q=34'),
    'https://a.org/x?api_key=***&q=34');
  CheckEqual(MaskText('https://a.org/x?q=1&sig=ab%2F'),
    'https://a.org/x?q=1&sig=***');
  CheckEqual(MaskText('https://me:pw@a.org/x'), 'https://***@a.org/x');
  CheckEqual(MaskText('{"password":"a\"b","n":1}'), '{"password":"***","n":1}');
  CheckEqual(MaskText('{\"token\":\"abc\",\"n\":1}'),
    '{\"token\":\"***\",\"n\":1}');
  CheckEqual(MaskText('{"pwd":1234,"n":1}'), '{"pwd":***,"n":1}');
  // where it is known by its form
  CheckEqual(MaskText('use ' + KEY_OPENAI + ', please'), 'use ***, please');
  CheckEqual(MaskText('Bearer 0123456789abcdef'), 'Bearer ***');
  CheckEqual(MaskText('a -----BEGIN RSA PRIVATE KEY-----'#10'xyz'#10 +
    '-----END RSA PRIVATE KEY-----'#10'b'), 'a ***'#10'b');
  CheckEqual(MaskText('-----BEGIN PRIVATE KEY-----'#10'cut'), '***');
  // what is not one
  Same('');
  Same('Authorization: Bearer {{in.token}}');
  Same('https://a.org/x?key={{in.k}}');
  Same('Token: how to ask for one');
  Same('the bearer of this letter');
  Same('https://a.org:8080/x?q=me@b.org');
  Same('a sk-word-with-many-dashes-in-it');
  Same('-----BEGIN CERTIFICATE-----'#10'abc');
  Same('password');
  Same('password=');
end;

procedure TTestGraphMcpServer.Tools;
var
  g: TGraphDef;
  res: variant;
  i: PtrInt;
begin
  OpenServer;
  g := TGraphDef.Create;
  try
    CheckEqual(fServer.ToolCount, 9);
    CheckEqual(length(GRAPH_TOOLS), 14);
    // the kinds
    res := Call('list_kinds');
    Check(not fFailed, fText);
    CheckEqual(_Safe(res)^.A['kinds']^.Count, _Safe(fService.Catalog)^.Count);
    Check(PosEx('"kind":"http.request"', fText) > 0, fText);
    res := Call('describe_kind', '{"kind":"http.request"}');
    Check(not fFailed, fText);
    Check(PosEx('"name":"url"', fText) > 0, fText);
    Check(PosEx('"required":true', fText) > 0, fText);
    Check(PosEx('"when":', fText) > 0, fText);
    Check(PosEx('"choices":[', fText) > 0, fText);
    Check(PosEx('"gives":[', fText) > 0, fText);
    Check(PosEx('"kind":"secret"', fText) > 0, fText);
    // the arguments
    Check(Refused('describe_kind', '{"kind":"nope"}', 'no kind [nope]'), fText);
    Check(Refused('describe_kind', '{}', 'needs the argument [kind]'), fText);
    Check(Refused('describe_kind', '{"kind":"compose","x":1}',
      'no argument [x]'), fText);
    // the graphs
    Call('list_graphs');
    CheckEqual(fText, '{"graphs":[]}');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('h', 'http.request', '{"url":"https://a.org/x?api_key=typed-1",' +
      '"auth":"bearer","secret":"TOKEN_X",' +
      '"headers":"Accept: a/b\nX-Api-Key: typed-2"}');
    g.AddNode('k', 'http.request', '{"url":"https://a.org",' +
      '"auth":"bearer","secret":"' + KEY_GITHUB + '"}');
    g.AddLink('t', 'out', 'h', 'in');
    g.AddLink('t', 'out', 'k', 'in');
    _Safe(g.Nodes[1].Settings)^.AddValue('pin', _ObjFast(['password', 'typed-3']));
    fService.Save('site', g.ToVariant);
    res := Call('list_graphs');
    CheckEqual(_Safe(res)^.A['graphs']^.Count, 1);
    with _Safe(_Safe(res)^.A['graphs']^.Values[0])^ do
    begin
      CheckEqual(U['name'], 'site');
      Check(PosEx('T', U['updatedAt']) = 11, U['updatedAt']);
    end;
    res := Call('get_graph', '{"name":"site"}');
    Check(not fFailed, fText);
    Check(PosEx('typed-', fText) = 0, fText);
    Check(PosEx(KEY_GITHUB, fText) = 0, fText);
    Check(PosEx('"secret":"TOKEN_X"', fText) > 0, 'the name of a secret');
    Check(PosEx('Accept: a/b\nX-Api-Key: ***', fText) > 0, fText);
    CheckEqual(_Safe(res)^.A['masked']^.Count, 4, fText);
    // the stored graph is not changed
    Check(PosEx('typed-1', VariantSaveJson(fService.Load('site'))) > 0);
    Check(Refused('get_graph', '{"name":"none"}', 'no graph [none]'), fText);
    // the draft is what is given
    fService.Activate('site', true);
    g.Nodes[2].Title := 'being written';
    g.Nodes[2].Params := _ObjFast(['url', 'https://a.org']);
    fService.Save('site', g.ToVariant);
    res := Call('get_graph', '{"name":"site"}');
    Check(PosEx('being written', fText) > 0, fText);
    // what is wrong
    Call('validate_graph', '{"graph":' + VariantSaveJson(g.ToVariant) + '}');
    CheckEqual(fText, '{"valid":true,"problems":[]}');
    Call('validate_graph', '{"graph":{"nodes":[{"id":"a","kind":"nope"},' +
      '{"id":"b","kind":"http.request"}],"links":[{"from":"a","fromPort":"out",' +
      '"to":"z","toPort":"in"}]}}');
    Check(not fFailed, 'problems are an answer');
    Check(PosEx('"valid":false', fText) > 0, fText);
    Check(PosEx('[nope]', fText) > 0, fText);
    Check(PosEx('unknown node [z]', fText) > 0, fText);
    Call('validate_graph', '{"graph":{"nodes":[{"id":"b",' +
      '"kind":"http.request","params":{"x":1}}]}}');
    Check(PosEx('Node [b] needs a value', fText) > 0, fText);
    Check(PosEx('unknown parameter [x]', fText) > 0, fText);
    // as a text, as nothing, as another answer
    Call('validate_graph', '{"graph":"{\"nodes\":[{\"id\":\"t\",' +
      '\"kind\":\"trigger.manual\"}]}"}');
    CheckEqual(fText, '{"valid":true,"problems":[]}');
    Call('validate_graph', '{"graph":"nothing"}');
    Check(PosEx('"valid":false', fText) > 0, fText);
    Call('validate_graph', '{"graph":{"name":"site","graph":{}}}');
    Check(PosEx('"valid":false', fText) > 0, fText);
    // nothing was stored
    CheckEqual(length(fService.Names), 1);
    // each tool says what it does and what it takes
    for i := 0 to high(GRAPH_TOOLS) do
      with GRAPH_TOOLS[i].Create(fServer.Server, nil) do
        try
          Check(length(GetDescription) > 40, GetName);
          CheckEqual(_Safe(GetInputSchema)^.U['type'], 'object', GetName);
          Check(Scope in [gsRead, gsWrite, gsRun], 'only a user activates');
        finally
          Free;
        end;
  finally
    g.Free;
    CloseServer;
  end;
end;

procedure TTestGraphMcpServer.Runs;
var
  g: TGraphDef;
  id: Int64;
  res: variant;
  long: RawUtf8;
begin
  OpenServer;
  fImpl.Secrets := TFakeSecrets.Create;
  g := TGraphDef.Create;
  try
    // a server gives back the secret it received, and one of its own
    long := RawUtf8OfChar('x', 3 * RUN_VALUE_MAX);
    fHttp.Body := '{"echo":"s3cr3t","access_token":"given-1","note":"' +
      KEY_OPENAI + '","long":"' + long + '"}';
    fHttp.Head := 'Set-Cookie: id=given-2';
    g.AddNode('t', 'trigger.manual');
    g.AddNode('h', 'http.request',
      '{"url":"https://a.org","auth":"bearer","secret":"TOKEN_X"}');
    g.AddNode('e', 'test.echo', '{"text":"done"}');
    g.AddLink('t', 'out', 'h', 'in');
    g.AddLink('h', 'out', 'e', 'in');
    fService.Save('site', g.ToVariant);
    id := fService.Start('site', _ObjFast(['password', 'given-3', 'n', 7]), 0);
    Check(fImpl.WaitFor(id, 15000));
    res := Call('list_runs', '{"graph":"site"}');
    CheckEqual(_Safe(res)^.A['runs']^.Count, 1, fText);
    with _Safe(_Safe(res)^.A['runs']^.Values[0])^ do
    begin
      CheckEqual(I['run'], id);
      CheckEqual(U['state'], 'completed', fText);
      Check(PosEx('Z', U['endedAt']) > 0, fText);
    end;
    Check(PosEx('given-', fText) = 0, 'no input here');
    res := Call('get_run', FormatUtf8('{"run":%}', [id]));
    Check(not fFailed, fText);
    CheckEqual(_Safe(res)^.A['nodes']^.Count, 3);
    Check(PosEx('given-', fText) = 0, fText);
    Check(PosEx('s3cr3t', fText) = 0, fText);
    Check(PosEx(KEY_OPENAI, fText) = 0, fText);
    Check(PosEx('"n":7', fText) > 0, fText);
    Check(PosEx('"cut":true', fText) > 0, 'a long value is cut');
    Check(PosEx('"definition"', fText) = 0);
    Check(_Safe(res)^.A['masked']^.Count > 2, fText);
    // one node, whole
    res := Call('get_run', FormatUtf8('{"run":%,"node":"h"}', [id]));
    CheckEqual(_Safe(res)^.A['nodes']^.Count, 1);
    Check(PosEx('"cut":true', fText) = 0);
    Check(PosEx(long, fText) > 0);
    Check(PosEx('given-', fText) = 0, 'body');
    Check(PosEx('s3cr3t', fText) = 0, 'body');
    Check(PosEx(KEY_OPENAI, fText) = 0, 'body');
    Call('get_run', FormatUtf8('{"run":%,"definition":true}', [id]));
    Check(PosEx('"definition":{', fText) > 0, fText);
    Check(PosEx('"secret":"TOKEN_X"', fText) > 0, fText);
    // what does not exist
    Check(Refused('get_run', FormatUtf8('{"run":%,"node":"zz"}', [id]),
      'no node [zz]'), fText);
    Check(Refused('get_run', '{"run":999}', 'no run 999'), fText);
    Check(Refused('get_run', '{"run":"x"}', 'number of a run'), fText);
    Check(Refused('list_runs', '{}', 'argument [graph]'), fText);
    Check(Refused('list_runs', '{"graph":"none"}', 'no graph [none]'), fText);
    Check(Refused('list_runs', '{"graph":"site","limit":0}', '[limit]'), fText);
    // nothing was started by all this
    CheckEqual(_Safe(fService.Runs('', 10))^.Count, 1);
  finally
    g.Free;
    CloseServer;
  end;
end;

procedure TTestGraphMcpServer.Scopes;
begin
  CheckEqual(RawUtf8ArrayToCsv(GraphScopes([gsRead, gsActivate])),
    'graph:read,graph:activate');
  // the tools of a right which was not given do not exist
  OpenServer([gsActivate]);
  try
    CheckEqual(fServer.ToolCount, 0, 'only a user activates');
  finally
    CloseServer;
  end;
  OpenServer([gsWrite, gsRun, gsActivate]);
  try
    CheckEqual(fServer.ToolCount, 5);
    Call('list_graphs');
    CheckEqual(fText, '', 'no such tool');
  finally
    CloseServer;
  end;
  // a call without a known caller has no right on a server which knows them
  OpenServer([gsRead], TFakeVerifier.Create);
  try
    Call('list_graphs');
    CheckEqual(fText, '', 'no token');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpServer.Http;
var
  real: THttpPort;
  port: IHttpPort;
  client: TMcpClient;
  i: integer;
  answer: variant;

  /// '' if this caller has the graphs
  function Known(const aToken: RawUtf8): RawUtf8;
  var
    one: TMcpClient;
    line: SpiUtf8;
  begin
    result := '';
    line := '';
    if aToken <> '' then
      line := 'Authorization: Bearer ' + aToken;
    one := TMcpClient.Create(port, fServer.Url, line, MCP_MODERN);
    try
      try
        one.Open;
        if McpText(one.Call('list_graphs', _ObjFast([]))) <> '{"graphs":[]}' then
          result := 'another answer';
      except
        on E: Exception do
          result := StringToUtf8(E.Message);
      end;
    finally
      one.Free;
    end;
  end;

begin
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  OpenServer;
  try
    // any other interface is refused, and nothing listens then
    for i := 0 to 3 do
      try
        case i of
          0:
            fServer.StartHttp(21899, '0.0.0.0');
          1:
            fServer.StartHttp(21899, '192.168.1.10');
          2:
            fServer.StartHttp(21899, '::');
          3:
            fServer.StartHttp(0);
        end;
        Check(false, 'refused');
      except
        on E: EGraphMcp do
          Check(fServer.Url = '');
      end;
    Check(Listening(21900 + integer(GetTickCount64 mod 500)), 'a port');
    client := TMcpClient.Create(port, fServer.Url, '', MCP_MODERN);
    try
      client.Open;
      answer := client.Tools;
      CheckEqual(_Safe(answer)^.Count, fServer.ToolCount);
      Check(PosEx('"validate_graph"', VariantSaveJson(answer)) > 0);
      answer := client.Call('validate_graph', _JsonFast(
        '{"graph":{"nodes":[{"id":"a","kind":"nope"}]}}'));
      CheckEqual(McpText(answer), '{"valid":false,"problems":[' +
        '"Node [a] has an unknown kind [nope]"]}');
      client.Close;
    finally
      client.Free;
    end;
  finally
    CloseServer;
  end;
  // the place of a login: a token, and the right it carries
  OpenServer([gsRead], TFakeVerifier.Create);
  try
    try
      fServer.StartHttp(21899, '0.0.0.0');
      Check(false, 'not even with a login');
    except
      on EGraphMcp do
        ;
    end;
    try
      fServer.RunStdio;
      Check(false, 'no token there');
    except
      on EGraphMcp do
        ;
    end;
    Check(Listening(21900 + integer(GetTickCount64 mod 500)), 'a port');
    CheckEqual(Known('reader'), '');
    Check(Known('') <> '', 'no token');
    Check(Known('wrong') <> '', 'unknown token');
    Check(Known('other') <> '', 'another right');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpServer.DatabaseFile;
var
  name: TFileName;
  db: THarnessDatabase;
  run: TOrmGraphRun;
  before: RawByteString;
begin
  name := Executable.ProgramFilePath + 'graphmcp.test.db';
  DeleteFile(name);
  FileFromString('not a database at all', name);
  try
    TGraphFile.Create(name).Free;
    Check(false, 'not a database');
  except
    on EGraphMcp do
      ;
  end;
  DeleteFile(name);
  try
    TGraphFile.Create(name).Free;
    Check(false, 'no file');
  except
    on EGraphMcp do
      ;
  end;
  Check(not FileExists(name), 'none is made');
  db := THarnessDatabase.Create(name);
  try
    db.Graphs.SaveGraph('one', '{"nodes":[{"id":"t","kind":"trigger.manual"}],' +
      '"links":[]}');
    // its application stopped during this run
    run := TOrmGraphRun.Create;
    try
      run.Graph := 'one';
      run.State := grRunning;
      db.Graphs.SaveRun(run);
    finally
      run.Free;
    end;
  finally
    db.Free;
  end;
  before := StringFromFile(name);
  fServer := TGraphMcpServer.Create(TGraphFile.Create(name));
  try
    fServer.Server.Start;
    Call('get_graph', '{"name":"one"}');
    Check(PosEx('"trigger.manual"', fText) > 0, fText);
    Call('list_kinds');
    Check(PosEx('"file.write"', fText) > 0, 'every kind');
    Check(PosEx('"email.send"', fText) > 0, 'every kind');
    Check(PosEx('"graph.run"', fText) > 0, 'every kind');
    Check(PosEx('"agent"', fText) > 0, 'every kind');
    Call('list_runs', '{"graph":"one"}');
    Check(PosEx('"state":"running"', fText) > 0, fText);
    Check(StringFromFile(name) = before, 'only read');
  finally
    FreeAndNil(fServer);
  end;
  // what its application left is still there for it
  db := THarnessDatabase.Create(name);
  try
    CheckEqual(length(db.Graphs.RunningRuns), 1);
  finally
    db.Free;
  end;
  DeleteFile(name);
  DeleteFile(name + '-wal');
  DeleteFile(name + '-shm');
end;

procedure TTestGraphMcpServer.Daemon;
var
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  secrets: ISecretStore;
  real: THttpPort;
  port: IHttpPort;
  client: TMcpClient;
  editor: TGraphClient;
  i: integer;
begin
  secrets := TFakeSecrets.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  d := nil;
  config := TGraphDaemonConfig.Create;
  try
    config.Database := '';
    CheckEqual(config.McpPort, 0);
    CheckEqual(config.McpListen, '127.0.0.1');
    // off unless it is asked
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
    Check(d.Mcp = nil);
    FreeAndNil(d);
    config.McpPort := 22400;
    config.McpListen := '0.0.0.0';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets).Free;
      Check(false, 'not the loopback address');
    except
      on E: EGraphMcp do
        Check(PosEx('no login', StringToUtf8(E.Message)) > 0);
    end;
    config.McpListen := '127.0.0.1';
    config.Port := 18932;
    config.User := 'me';
    config.PasswordEnv := 'EDITOR_PW';
    for i := 0 to 19 do
      try
        config.McpPort := 22400 + i;
        d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
        break;
      except
        // this port is taken
      end;
    if CheckFailed(d <> nil) then
      exit;
    d.Service.Save('one', _JsonFast(
      '{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]}'));
    client := TMcpClient.Create(port, d.Mcp.Url, '', MCP_MODERN);
    try
      client.Open;
      Check(PosEx('"name":"one"', McpText(client.Call('list_graphs',
        _ObjFast([])))) > 0);
      client.Close;
    finally
      client.Free;
    end;
    // the same tools over the service of a server
    editor := TGraphClient.Create('127.0.0.1', config.Port, 'me',
      'a long enough password');
    try
      fServer := TGraphMcpServer.Create(TGraphSource.Create(editor.Service));
      try
        fServer.Server.Start;
        Call('get_graph', '{"name":"one"}');
        Check(PosEx('"trigger.manual"', fText) > 0, fText);
        Call('validate_graph', '{"graph":{"nodes":[{"id":"a","kind":"nope"}]}}');
        Check(PosEx('[nope]', fText) > 0, fText);
        Check(Refused('get_graph', '{"name":"none"}', 'no graph [none]'), fText);
      finally
        FreeAndNil(fServer);
      end;
    finally
      editor.Free;
    end;
  finally
    d.Free;
    config.Free;
  end;
end;

procedure TTestGraphMcpServer.TokenFile;
var
  name: TFileName;
  one, two: RawUtf8;
  {$ifdef OSWINDOWS}
  rights: TSecurityDescriptor;
  {$else}
  st: stat;
  {$endif OSWINDOWS}

  procedure Wrong(const aContent, aText: RawUtf8);
  begin
    FileFromString(aContent, name);
    try
      TokenFromFile(name);
      Check(false, aText);
    except
      on E: ETokenFile do
      begin
        Check(PosEx('has no token', StringToUtf8(E.Message)) > 0, aText);
        Check((aContent = '') or
              (PosEx(aContent, StringToUtf8(E.Message)) = 0), 'not said');
      end;
    end;
    CheckEqual(StringFromFile(name), aContent, 'as it was');
  end;

begin
  name := TemporaryFileName;
  DeleteFile(name);
  try
    one := TokenFromFile(name);
    CheckEqual(length(one), 64, 'a random one');
    CheckEqual(StringFromFile(name), one);
    // for this account only, whatever the folder gives
    {$ifdef OSWINDOWS}
    Check(GetSystemSecurityDescriptor(name, rights));
    Check(scDaclProtected in rights.Flags, 'nothing from the folder');
    if CheckEqual(length(rights.Dacl), 1) then
      CheckEqual(RawSidToText(rights.Dacl[0].Sid), CurrentSid);
    {$else}
    Check(FpStat(name, st) = 0);
    CheckEqual(st.st_mode and &777, &600);
    {$endif OSWINDOWS}
    CheckEqual(TokenFromFile(name), one, 'the same one later');
    DeleteFile(name);
    two := TokenFromFile(name);
    Check(two <> one, 'a new one');
    // one which a user wrote, with the end of its line
    FileFromString(one + #13#10, name);
    CheckEqual(TokenFromFile(name), one);
    Wrong('', 'void');
    Wrong(copy(one, 1, 31), 'too short');
    Wrong(one + ' ' + two, 'two words');
    Wrong(one + #10 + two, 'two lines');
    Wrong(one + #195#169, 'not visible');
    Wrong(RawUtf8OfChar('x', 1025), 'too long');
  finally
    DeleteFile(name);
  end;
  try
    TokenFromFile(name + '.none' + PathDelim + 'token');
    Check(false, 'no folder');
  except
    on E: ETokenFile do
      Check(PosEx('could not be made', StringToUtf8(E.Message)) > 0);
  end;
end;

procedure TTestGraphMcpServer.DaemonToken;
var
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  secrets: ISecretStore;
  real: THttpPort;
  port: IHttpPort;
  name: TFileName;
  token, scopes: RawUtf8;
  reply: THttpReply;
  answer: variant;
  id: Int64;

  function Started: boolean;
  var
    i: integer;
  begin
    for i := 0 to 19 do
      try
        config.McpPort := 22470 + i;
        d := TGraphDaemon.Create(config, ExtractFilePath(name), secrets);
        break;
      except
        // this port is taken
      end;
    result := d <> nil;
    Check(result, 'started');
  end;

  function Ask(const aMethod, aHeaders: RawUtf8): integer;
  var
    ask1: THttpCall;
  begin
    ask1.Method := aMethod;
    ask1.Url := d.Mcp.Url;
    ask1.Headers := aHeaders;
    if aMethod = 'POST' then
    begin
      AppendLine(ask1.Headers, ['Content-Type: application/json']);
      ask1.Body := '{"jsonrpc":"2.0","id":1,"method":"initialize",' +
        '"params":{"protocolVersion":"2025-06-18","capabilities":{},' +
        '"clientInfo":{"name":"a","version":"1"}}}';
    end;
    port.Call(ask1, reply);
    result := reply.Status;
  end;

  function Tool(const aName: RawUtf8; const aArgs: variant): variant;
  var
    client: TMcpClient;
    header: SpiUtf8;
  begin
    header := '';
    if token <> '' then
      header := 'Authorization: Bearer ' + token;
    client := TMcpClient.Create(port, d.Mcp.Url, header, MCP_MODERN);
    try
      client.Open;
      result := _JsonFast(McpText(client.Call(aName, aArgs)));
    finally
      client.Free;
    end;
  end;

  procedure SaidLocal(const aGraph: RawUtf8);
  begin
    answer := Tool('save_graph', _JsonFast(FormatUtf8('{"name":"%","base":0,' +
      '"graph":{"nodes":[{"id":"t","kind":"trigger.manual"}]}}', [aGraph])));
    CheckEqual(_Safe(answer)^.I['version'], 1, VariantSaveJson(answer));
    answer := d.Service.Versions(aGraph, 1);
    CheckEqual(_Safe(_Safe(answer)^.Values[0])^.U['author'], 'local');
    CheckEqual(_Safe(_Safe(answer)^.Values[0])^.U['origin'], 'mcp:harness');
    // as before, it belongs to nobody
    CheckEqual(_Safe(_Safe(d.Service.List)^.Values[0])^.U['owner'], '');
    id := _Safe(Tool('run_graph', _ObjFast(['name', aGraph])))^.I['run'];
    Check(id > 0);
    answer := d.Service.Run(id);
    CheckEqual(_Safe(answer)^.U['author'], 'local');
    CheckEqual(_Safe(answer)^.U['origin'], 'mcp:harness');
  end;

begin
  secrets := TFakeSecrets.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  d := nil;
  scopes := 'graph:read,graph:write,graph:run';
  name := TemporaryFileName;
  DeleteFile(name);
  config := TGraphDaemonConfig.Create;
  try
    config.Database := '';
    config.McpScopes := scopes;
    CheckEqual(config.McpTokenFile, '', 'none by default');
    // without it, any program of this computer
    if not Started then
      exit;
    Check(not FileExists(name));
    token := '';
    SaidLocal('open');
    FreeAndNil(d);
    // with it, the file is made, beside the configuration
    config.McpTokenFile := StringToUtf8(ExtractFileName(name));
    if not Started then
      exit;
    token := StringFromFile(name);
    CheckEqual(length(token), 64);
    CheckEqual(Ask('POST', ''), 401, 'no token');
    Check(PosEx('WWW-AUTHENTICATE: BEARER', UpperCaseU(reply.Headers)) > 0,
      reply.Headers);
    Check(PosEx(token, reply.Body + reply.Headers) = 0, 'never said');
    CheckEqual(Ask('POST', 'Authorization: Bearer ' + copy(token, 1, 63)), 401);
    CheckEqual(Ask('POST', 'Authorization: Bearer ' + token + '0'), 401);
    CheckEqual(Ask('POST', 'Authorization: Basic ' + token), 401);
    CheckEqual(Ask('POST', 'X-Token: ' + token), 401);
    CheckEqual(Ask('GET', ''), 401);
    CheckEqual(Ask('DELETE', 'Mcp-Session-Id: 0123'), 401);
    CheckEqual(Ask('OPTIONS', ''), 204);
    CheckEqual(Ask('POST', 'Authorization: Bearer ' + token), 200);
    // no server gives these tokens
    Check(PosEx('resource_metadata', reply.Headers) = 0);
    CheckEqual(Ask('GET', 'Authorization: Bearer ' + token), 405);
    SaidLocal('kept');
    Check(PosEx(token, d.Describe) = 0);
    FreeAndNil(d);
    // the same one the next time
    if not Started then
      exit;
    CheckEqual(StringFromFile(name), token);
    CheckEqual(Ask('POST', 'Authorization: Bearer ' + token), 200);
    FreeAndNil(d);
    // a file which has none: nothing starts
    FileFromString('short', name);
    try
      TGraphDaemon.Create(config, ExtractFilePath(name), secrets).Free;
      Check(false, 'no token');
    except
      on ETokenFile do
        ;
    end;
    // nobody may pass for these agents, nor they for a user
    config.McpTokenFile := '';
    config.Port := 18933;
    config.User := 'Local';
    config.PasswordEnv := 'EDITOR_PW';
    try
      TGraphDaemon.Create(config, ExtractFilePath(name), secrets).Free;
      Check(false, 'a user of this name');
    except
      on E: EGraphDaemon do
        Check(PosEx('no user may be named [local]',
          StringToUtf8(E.Message)) > 0);
    end;
  finally
    d.Free;
    config.Free;
    DeleteFile(name);
  end;
  // one way or the other
  OpenServer;
  try
    try
      fServer.NeedToken('');
      Check(false, 'void');
    except
      on EGraphMcp do
        ;
    end;
    fServer.NeedToken(token);
    try
      fServer.Protect(TFakeVerifier.Create, 'http://127.0.0.1/mcp',
        ['https://login.example.org']);
      Check(false, 'both');
    except
      on EGraphMcp do
        ;
    end;
  finally
    CloseServer;
  end;
end;

end.
