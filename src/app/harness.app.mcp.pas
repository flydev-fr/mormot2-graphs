/// call the tools of a Model Context Protocol server from a graph
// - part of the harness2-pascal project
unit harness.app.mcp;

{
  *****************************************************************************

    - TMcpClient: the streamable HTTP transport, one POST per message
    - mcp.call: call a tool of a server, or list its tools

    Two revisions of the protocol are spoken: the one of 2026-07-28, where each
    request says its version and nothing is kept between two requests, and the
    one of 2025-06-18, which starts with "initialize" and may have a session.

    What a tool answers comes from its server: it is a value for the next
    nodes, never an instruction.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  harness.dom.graph,
  harness.app.nodes;

const
  /// the revision without a handshake
  MCP_MODERN = '2026-07-28';
  /// the revision asked to a server which wants a handshake
  MCP_LEGACY = '2025-06-18';
  /// how this program names itself to a server
  MCP_CLIENT_NAME = 'harness';
  MCP_CLIENT_VERSION = '1.0';
  /// tools/list is followed for so many pages
  MCP_PAGES_MAX = 10;

type
  /// the server answered 401 or 403
  EMcpRefused = class(EGraph);

  /// one conversation with a server
  // - not thread-safe: one per execution of a node
  TMcpClient = class
  protected
    fHttp: IHttpPort;
    fUrl, fProtocol, fSession, fVersion: RawUtf8;
    fAuth: SpiUtf8;
    fModern: boolean;
    fId: integer;
    function Post(const aMethod, aName: RawUtf8; const aParams: variant;
      aNotify: boolean; out aError: RawUtf8): variant;
  public
    /// aAuthLine is a whole header line, or ''
    // - aProtocol is MCP_MODERN, MCP_LEGACY, or '' to find out
    constructor Create(const aHttp: IHttpPort; const aUrl: RawUtf8;
      const aAuthLine: SpiUtf8; const aProtocol: RawUtf8 = ''); reintroduce;
    /// find which revision the server speaks, with its handshake if it has one
    procedure Open;
    /// the result of a request - raise EGraph with what the server says of
    // an error
    function Request(const aMethod, aName: RawUtf8;
      const aParams: variant): variant;
    /// the tools of the server, as an array of objects
    function Tools: variant;
    /// the result of tools/call
    function Call(const aTool: RawUtf8; const aArguments: variant): variant;
    /// end the session, if the server gave one
    procedure Close;
    /// true if the server speaks the revision without a handshake
    property Modern: boolean
      read fModern;
  end;

  /// mcp.call
  // - "call" gives {"text":"...","content":[...],"structured":...}, where text
  // is the text blocks of the answer, and fails if the tool says it failed
  // - "list" gives {"count":2,"tools":[{"name":"..","description":"..",
  // "inputSchema":{..}}]}
  TMcpNode = class(TNodeKind, IFieldChoices)
  protected
    fHttp: IHttpPort;
    fTokens: THttpRequestNode;
    function AuthLine(const aStore: ICredentialStore; const aName, aUrl: RawUtf8;
      out aKind: RawUtf8; out aFields: variant; out aAccess: SpiUtf8): SpiUtf8;
  public
    /// aTokens is not owned: it asks and keeps the tokens of the credentials
    constructor Create(const aHttp: IHttpPort;
      aTokens: THttpRequestNode); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    // IFieldChoices methods
    /// the tools of the server, for the "tool" field
    function Choices(const aField: RawUtf8; const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;


implementation

function HeaderOf(const aHeaders, aName: RawUtf8): RawUtf8;
var
  p: PUtf8Char;
  line: RawUtf8;
  i: PtrInt;
begin
  result := '';
  p := pointer(aHeaders);
  while p <> nil do
  begin
    line := GetNextLine(p, p);
    i := PosExChar(':', line);
    if (i > 1) and
       PropNameEquals(TrimU(copy(line, 1, i - 1)), aName) then
    begin
      result := TrimU(copy(line, i + 1, maxInt));
      exit;
    end;
  end;
end;

/// a member of an object, as a value of its own - null if it is not there
function Member(aDoc: PDocVariantData; const aName: RawUtf8): variant;
var
  i: PtrInt;
begin
  SetVariantNull(result);
  i := aDoc^.GetValueIndex(aName);
  if i >= 0 then
    result := aDoc^.Values[i];
end;

/// the JSON-RPC message of an answer, which may come as server-sent events
function AnswerOf(const aBody: RawUtf8; aId: integer): variant;
var
  p: PUtf8Char;
  line, data: RawUtf8;
  one: variant;

  function Keep: boolean;
  begin
    result := false;
    if data = '' then
      exit;
    one := _Json(data, JSON_FAST_FLOAT);
    data := '';
    // a server may send its own requests and notifications before the answer
    if (_Safe(one)^.GetValueIndex('result') >= 0) or
       (_Safe(one)^.GetValueIndex('error') >= 0) then
      if (_Safe(one)^.GetValueIndex('id') < 0) or
         VarIsNull(Member(_Safe(one), 'id')) or
         (_Safe(one)^.I['id'] = aId) then
        result := true;
  end;

begin
  SetVariantNull(result);
  line := TrimU(aBody);
  if (line <> '') and
     (line[1] = '{') then
  begin
    result := _Json(line, JSON_FAST_FLOAT);
    exit;
  end;
  data := '';
  p := pointer(aBody);
  while p <> nil do
  begin
    line := GetNextLine(p, p);
    if IdemPChar(pointer(line), 'DATA:') then
    begin
      if data <> '' then
        data := data + #10;
      data := data + TrimU(copy(line, 6, maxInt));
    end
    else if TrimU(line) = '' then
      if Keep then
      begin
        result := one;
        exit;
      end;
  end;
  if Keep then
    result := one;
end;


{ TMcpClient }

constructor TMcpClient.Create(const aHttp: IHttpPort; const aUrl: RawUtf8;
  const aAuthLine: SpiUtf8; const aProtocol: RawUtf8);
begin
  inherited Create;
  fHttp := aHttp;
  fUrl := aUrl;
  fAuth := aAuthLine;
  fProtocol := aProtocol;
  fModern := aProtocol = MCP_MODERN;
end;

function TMcpClient.Post(const aMethod, aName: RawUtf8; const aParams: variant;
  aNotify: boolean; out aError: RawUtf8): variant;
var
  call: THttpCall;
  reply: THttpReply;
  params, message, answer: variant;
  doc, source: PDocVariantData;
  session: RawUtf8;
  i: PtrInt;
begin
  SetVariantNull(result);
  aError := '';
  // a copy: what the caller gave is not changed
  params := _ObjFast([]);
  source := _Safe(aParams);
  if source^.IsObject then
    for i := 0 to source^.Count - 1 do
      _Safe(params)^.AddValue(source^.Names[i], source^.Values[i]);
  if fModern then
    // each request says who asks, and in which revision
    _Safe(params)^.AddValue('_meta', _ObjFast([
      'io.modelcontextprotocol/protocolVersion', MCP_MODERN,
      'io.modelcontextprotocol/clientCapabilities', _ObjFast([]),
      'io.modelcontextprotocol/clientInfo', _ObjFast([
        'name', MCP_CLIENT_NAME,
        'version', MCP_CLIENT_VERSION])]));
  message := _ObjFast(['jsonrpc', '2.0']);
  if not aNotify then
  begin
    inc(fId);
    _Safe(message)^.AddValue('id', fId);
  end;
  _Safe(message)^.AddValue('method', aMethod);
  if fModern or
     (_Safe(params)^.Count > 0) then
    _Safe(message)^.AddValue('params', params);
  call.Method := 'POST';
  call.Url := fUrl;
  call.Body := VariantSaveJson(message);
  call.Headers := 'Content-Type: application/json'#13#10 +
    'Accept: application/json, text/event-stream';
  if fModern then
  begin
    call.Headers := call.Headers + #13#10'MCP-Protocol-Version: ' + MCP_MODERN +
      #13#10'Mcp-Method: ' + aMethod;
    if aName <> '' then
      call.Headers := call.Headers + #13#10'Mcp-Name: ' + aName;
  end
  else
  begin
    if fVersion <> '' then
      call.Headers := call.Headers + #13#10'MCP-Protocol-Version: ' + fVersion;
    if fSession <> '' then
      call.Headers := call.Headers + #13#10'Mcp-Session-Id: ' + fSession;
  end;
  if fAuth <> '' then
    call.Headers := call.Headers + #13#10 + fAuth;
  fHttp.Call(call, reply);
  if (reply.Status = 401) or
     (reply.Status = 403) then
    raise EMcpRefused.CreateUtf8('The MCP server refused the caller (%)',
      [reply.Status]);
  if not fModern then
  begin
    session := HeaderOf(reply.Headers, 'Mcp-Session-Id');
    // it goes back in a header: no line feed, and nothing too long
    if (session <> '') and
       (length(session) <= 256) and
       (PosExChar(#13, session) = 0) and
       (PosExChar(#10, session) = 0) then
      fSession := session;
  end;
  if aNotify then
    exit;
  answer := AnswerOf(reply.Body, fId);
  doc := _Safe(answer);
  if doc^.GetValueIndex('error') >= 0 then
  begin
    aError := doc^.O['error']^.U['message'];
    if aError = '' then
      aError := 'an error without a message';
    exit;
  end;
  if (reply.Status < 200) or
     (reply.Status >= 300) or
     (doc^.GetValueIndex('result') < 0) then
  begin
    FormatUtf8('status % without an answer', [reply.Status], aError);
    exit;
  end;
  // a copy which lives longer than the answer it comes from
  result := Member(doc, 'result');
end;

procedure TMcpClient.Open;
var
  answer: variant;
  error: RawUtf8;
begin
  if fModern then
    exit;
  answer := Post('initialize', '', _ObjFast([
    'protocolVersion', MCP_LEGACY,
    'capabilities', _ObjFast([]),
    'clientInfo', _ObjFast([
      'name', MCP_CLIENT_NAME,
      'version', MCP_CLIENT_VERSION])]), {notify=}false, error);
  if error = '' then
  begin
    fVersion := _Safe(answer)^.U['protocolVersion'];
    if (length(fVersion) > 32) or
       (PosExChar(#13, fVersion) > 0) or
       (PosExChar(#10, fVersion) > 0) then
      fVersion := '';
    Post('notifications/initialized', '', _ObjFast([]), {notify=}true, error);
    exit;
  end;
  if fProtocol = MCP_LEGACY then
    EGraph.RaiseUtf8('The MCP server answered: %', [error]);
  // a server without a handshake refuses it: each request then says its
  // revision
  fModern := true;
  fSession := '';
end;

function TMcpClient.Request(const aMethod, aName: RawUtf8;
  const aParams: variant): variant;
var
  error: RawUtf8;
begin
  result := Post(aMethod, aName, aParams, {notify=}false, error);
  if error = '' then
    exit;
  Utf8TruncateToLength(error, 300);
  EGraph.RaiseUtf8('The MCP server answered: %', [error]);
end;

function TMcpClient.Tools: variant;
var
  answer, params: variant;
  list: PDocVariantData;
  cursor: RawUtf8;
  page, i: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  cursor := '';
  for page := 1 to MCP_PAGES_MAX do
  begin
    params := _ObjFast([]);
    if cursor <> '' then
      _Safe(params)^.AddValue('cursor', RawUtf8ToVariant(cursor));
    answer := Request('tools/list', '', params);
    list := _Safe(answer)^.A['tools'];
    for i := 0 to list^.Count - 1 do
      _Safe(result)^.AddItem(list^.Values[i]);
    cursor := _Safe(answer)^.U['nextCursor'];
    if cursor = '' then
      break;
  end;
end;

function TMcpClient.Call(const aTool: RawUtf8;
  const aArguments: variant): variant;
begin
  result := Request('tools/call', aTool, _ObjFast([
    'name', aTool,
    'arguments', aArguments]));
end;

procedure TMcpClient.Close;
var
  call: THttpCall;
  reply: THttpReply;
begin
  if fModern or
     (fSession = '') then
    exit;
  call.Method := 'DELETE';
  call.Url := fUrl;
  call.Body := '';
  call.Headers := 'Mcp-Session-Id: ' + fSession;
  if fAuth <> '' then
    call.Headers := call.Headers + #13#10 + fAuth;
  fSession := '';
  try
    fHttp.Call(call, reply);
  except
    // a server which forgets its sessions by itself is enough
  end;
end;


{ TMcpNode }

constructor TMcpNode.Create(const aHttp: IHttpPort; aTokens: THttpRequestNode);
begin
  inherited Create('mcp.call', 'MCP tool',
    'Calls a tool of a Model Context Protocol server', 'Network',
    'applications-engineering-symbolic', 'purple');
  fHttp := aHttp;
  fTokens := aTokens;
  AddInput('in', 'Value');
  AddOutput('out', 'Answer');
  AddField('url', 'Address of the server', nfUrl);
  AddField('credential', 'Credential', nfCredential);
  AddField('operation', 'Operation', nfChoice, 'call', 'call,list');
  AddField('tool', 'Call: name of the tool', nfLookup);
  AddField('arguments', 'Call: arguments', nfJson, '{}');
  AddField('protocol', 'Revision of the protocol', nfChoice, 'auto',
    'auto,' + MCP_MODERN + ',' + MCP_LEGACY);
  Required(['url']);
end;

function TMcpNode.AuthLine(const aStore: ICredentialStore;
  const aName, aUrl: RawUtf8; out aKind: RawUtf8; out aFields: variant;
  out aAccess: SpiUtf8): SpiUtf8;
var
  json: SpiUtf8;
  hosts, header: RawUtf8;
  i: PtrInt;
begin
  result := '';
  aKind := '';
  aAccess := '';
  if aName = '' then
    exit;
  if (aStore = nil) or
     not aStore.GetCredential(aName, json, hosts) then
    EGraph.RaiseUtf8('The credential [%] is unknown', [aName]);
  try
    KeptFor('credential', aName, hosts, aUrl);
    aFields := _Json(json, JSON_FAST);
  finally
    FillZero(json);
  end;
  aKind := _Safe(aFields)^.U['kind'];
  if aKind = 'bearer' then
    result := 'Authorization: Bearer ' + _Safe(aFields)^.U['token']
  else if aKind = 'basic' then
    result := 'Authorization: Basic ' + BinToBase64(
      _Safe(aFields)^.U['user'] + ':' + _Safe(aFields)^.U['password'])
  else if aKind = 'header' then
  begin
    header := _Safe(aFields)^.U['header'];
    for i := 1 to length(header) do
      if not (header[i] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
        EGraph.RaiseUtf8('[%] is not the name of a header', [header]);
    result := header + ': ' + _Safe(aFields)^.U['value'];
  end
  else if aKind = 'oauth2' then
  begin
    aAccess := fTokens.CredentialToken(aStore, aName, aFields, '');
    result := 'Authorization: Bearer ' + aAccess;
  end
  else
    EGraph.RaiseUtf8('The credential [%] has an unknown kind', [aName]);
  if (PosExChar(#13, result) > 0) or
     (PosExChar(#10, result) > 0) then
    EGraph.RaiseU('The credential has a line feed');
end;

function TMcpNode.Choices(const aField: RawUtf8; const aParams: variant;
  const aCredentials: ICredentialStore): variant;
var
  url, name, kind, protocol: RawUtf8;
  line, access: SpiUtf8;
  fields, list: variant;
  tools, item: PDocVariantData;
  attempt, i: PtrInt;
  client: TMcpClient;
begin
  TDocVariant.NewFast(result, dvArray);
  if aField <> 'tool' then
    EGraph.RaiseUtf8('The MCP node has nothing to offer for [%]', [aField]);
  url := TrimU(_Safe(aParams)^.U['url']);
  if not IdemPChar(pointer(url), 'HTTP://') and
     not IdemPChar(pointer(url), 'HTTPS://') then
    EGraph.RaiseU('Write the address of the server first');
  if PosEx('{{', url) > 0 then
    EGraph.RaiseU('The address of the server is only known when the graph runs');
  protocol := TrimU(_Safe(aParams)^.U['protocol']);
  if (protocol <> MCP_MODERN) and
     (protocol <> MCP_LEGACY) then
    protocol := '';
  name := TrimU(_Safe(aParams)^.U['credential']);
  line := AuthLine(aCredentials, name, url, kind, fields, access);
  for attempt := 1 to 2 do
  begin
    client := TMcpClient.Create(fHttp, url, line, protocol);
    try
      try
        client.Open;
        list := client.Tools;
        client.Close;
        break;
      except
        on EMcpRefused do
        begin
          if (attempt = 2) or
             (kind <> 'oauth2') then
            raise;
          access := fTokens.CredentialToken(aCredentials, name, fields, access);
          line := 'Authorization: Bearer ' + access;
        end;
      end;
    finally
      client.Free;
    end;
  end;
  tools := _Safe(list);
  for i := 0 to tools^.Count - 1 do
  begin
    item := _Safe(tools^.Values[i]);
    _Safe(result)^.AddItem(_ObjFast([
      'value', item^.U['name'],
      'text', item^.U['description']]));
  end;
end;

procedure TMcpNode.Execute(aRun: TNodeRun);
var
  url, name, kind, tool, protocol, text: RawUtf8;
  line, access: SpiUtf8;
  fields, arguments, answer, list, one: variant;
  content, tools, item: PDocVariantData;
  attempt, i: PtrInt;
  client: TMcpClient;
begin
  url := TrimU(aRun.Param('url'));
  if not IdemPChar(pointer(url), 'HTTP://') and
     not IdemPChar(pointer(url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [url]);
  protocol := TrimU(aRun.Param('protocol'));
  if (protocol <> MCP_MODERN) and
     (protocol <> MCP_LEGACY) then
    protocol := '';
  tool := TrimU(aRun.Param('tool'));
  if aRun.Param('operation') <> 'list' then
  begin
    if tool = '' then
      EGraph.RaiseU('The MCP node needs the name of a tool');
    // it goes in a header
    for i := 1 to length(tool) do
      if (i > 128) or
         (tool[i] <= ' ') or
         (tool[i] > '~') then
        EGraph.RaiseUtf8('[%] is not the name of a tool', [tool]);
    arguments := _Json(aRun.Param('arguments'), JSON_FAST_FLOAT);
    if TrimU(aRun.Param('arguments')) = '' then
      arguments := _ObjFast([])
    else if not _Safe(arguments)^.IsObject then
      EGraph.RaiseU('The arguments of a tool are a JSON object');
  end;
  // who calls: a credential which may be sent to this server, or nobody
  name := TrimU(aRun.Param('credential'));
  line := AuthLine(aRun.Credentials, name, url, kind, fields, access);
  for attempt := 1 to 2 do
  begin
    client := TMcpClient.Create(fHttp, url, line, protocol);
    try
      try
        client.Open;
        if aRun.Param('operation') = 'list' then
        begin
          list := client.Tools;
          tools := _Safe(list);
          TDocVariant.NewFast(answer, dvArray);
          for i := 0 to tools^.Count - 1 do
          begin
            item := _Safe(tools^.Values[i]);
            one := _ObjFast([
              'name', item^.U['name'],
              'description', item^.U['description']]);
            if item^.GetValueIndex('inputSchema') >= 0 then
              _Safe(one)^.AddValue('inputSchema', Member(item, 'inputSchema'));
            _Safe(answer)^.AddItem(one);
          end;
          aRun.Output := _ObjFast([
            'count', tools^.Count,
            'tools', answer]);
        end
        else
        begin
          answer := client.Call(tool, arguments);
          if _Safe(answer)^.U['resultType'] = 'input_required' then
            EGraph.RaiseUtf8('The tool [%] asks for more, which a graph can ' +
              'not give', [tool]);
          content := _Safe(answer)^.A['content'];
          text := '';
          for i := 0 to content^.Count - 1 do
            if _Safe(content^.Values[i])^.U['type'] = 'text' then
            begin
              if text <> '' then
                text := text + #10;
              text := text + _Safe(content^.Values[i])^.U['text'];
            end;
          if _Safe(answer)^.B['isError'] then
          begin
            Utf8TruncateToLength(text, 300);
            EGraph.RaiseUtf8('The tool [%] failed: %', [tool, text]);
          end;
          one := _ObjFast(['text', text]);
          _Safe(one)^.AddValue('content', variant(content^));
          if _Safe(answer)^.GetValueIndex('structuredContent') >= 0 then
            _Safe(one)^.AddValue('structured',
              Member(_Safe(answer), 'structuredContent'));
          aRun.Output := one;
        end;
        client.Close;
        break;
      except
        on EMcpRefused do
        begin
          // a token which was revoked before its time: once more with a new
          // one
          if (attempt = 2) or
             (kind <> 'oauth2') then
            raise;
          access := fTokens.CredentialToken(aRun.Credentials, name, fields,
            access);
          line := 'Authorization: Bearer ' + access;
        end;
      end;
    finally
      client.Free;
    end;
  end;
end;

end.
