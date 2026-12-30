/// how the agents reach their tools: HTTP on this computer, or stdio
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp.transport;

{
  *****************************************************************************

    - TGraphMcpTalk: the requests of one client, whichever revision of the
      protocol it speaks, and the name it gives itself
    - TGraphMcpHttp: HTTP for both eras of the protocol
    - RunMcpStdio: stdin and stdout, for the program which started this one

    The transports of mormot2-ai are not used as they are, for two reasons:
    - its HTTP one only knows the revision 2026-07-28, which has neither a
      handshake nor a session: a client which begins with "initialize" gets
      404 there. The bridge it has for stdio is used here for HTTP too, with
      one session for each such client
    - none of them tells a tool which program calls it, and the versions of a
      graph should say it

  *****************************************************************************
}

interface

{$I mormot.defines.inc}
{$I-} // the end of stdin is read, not raised

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.crypt.core,
  mormot.net.http,
  mormot.net.server,
  mormot.net.async,
  mormot.ai.mcp,
  mormot.ai.mcp.legacy,
  mormot.ai.mcp.server,
  mormot.ai.mcp.stdio,
  harness.serv.graph.mcp.tool;

const
  /// how many clients of the older revisions are known at once: the one which
  // was silent for the longest time is then forgotten, and connects again
  MCP_SESSIONS_MAX = 200;
  /// the header which names the session of such a client
  MCP_SESSION_HEADER = 'Mcp-Session-Id';

type
  /// what one client asks
  // - of the present revision, where each request says all, or of an older one,
  // once it sent its "initialize"
  TGraphMcpTalk = class
  protected
    fServer: TMcpServer;
    // a client may send several requests at once, and "initialize" again
    fSafe: TLightLock;
    fBridge: TMcpLegacyStdioBridge;
    fName, fCaller: RawUtf8;
  public
    /// aCaller replaces the name a client gives itself, if it is not ''
    constructor Create(aServer: TMcpServer;
      const aCaller: RawUtf8 = ''); reintroduce;
    destructor Destroy; override;
    /// answer one message - returns '' if it wants no answer
    // - aScope is the right which the caller misses, if it does
    function Answer(const aMessage: RawUtf8; const aAuthCtx: TMcpAuthContext;
      out aScope: RawUtf8): RawUtf8;
    /// true once an "initialize" was answered
    function Legacy: boolean;
    /// the name an older client gave with its "initialize"
    property Name: RawUtf8
      read fName;
  end;

  /// a client of an older revision, over HTTP
  TGraphMcpSession = class
  public
    Id: RawUtf8;
    /// who opened it: nobody else goes on with it
    Owner: RawUtf8;
    Talk: TGraphMcpTalk;
    /// how many requests are executed: it is not freed meanwhile
    Pins: integer;
    Closed: boolean;
    Tix: Int64;
    destructor Destroy; override;
  end;

  /// the tools over HTTP, on http://address:port/mcp
  // - each answer is one JSON: no tool here has anything to say before its end
  TGraphMcpHttp = class(TMcpTransportBase)
  protected
    fHttp: THttpAsyncServer;
    fSafe: TLightLock;
    fSessions: array of TGraphMcpSession;
    fTokenNeeded: boolean;
    fTokenDigest: TSha256Digest;
    fCaller: RawUtf8;
    fOnOtherUri: TOnHttpServerRequest;
    /// false, with the answer, if a request has not the token
    function CheckToken(Ctxt: THttpServerRequestAbstract): boolean;
    /// HTTP_SUCCESS with who calls, or the answer of a request which has not
    // the token of NeedToken, or one for the verifier of the server
    function CheckCaller(Ctxt: THttpServerRequestAbstract;
      out aAuthCtx: TMcpAuthContext): cardinal;
    function Find(const aId, aOwner: RawUtf8): TGraphMcpSession;
    function Open(aTalk: TGraphMcpTalk; const aOwner: RawUtf8): RawUtf8;
    procedure Release(aSession: TGraphMcpSession);
    /// aOwner is only for a given aId
    function Close(const aId, aOwner: RawUtf8): boolean;
    function Refuse(Ctxt: THttpServerRequestAbstract; aStatus, aCode: integer;
      const aWhy: RawUtf8): cardinal;
    function Reply(Ctxt: THttpServerRequestAbstract; const aAnswer,
      aScope: RawUtf8; aModern: boolean): cardinal;
    function OnPost(Ctxt: THttpServerRequestAbstract): cardinal;
    function OnOther(Ctxt: THttpServerRequestAbstract): cardinal;
    function OnMetadata(Ctxt: THttpServerRequestAbstract): cardinal;
  public
    destructor Destroy; override;
    /// every request then needs this token: only its digest is kept
    // - to be called before Start
    procedure NeedToken(const aToken: SpiUtf8);
    procedure Start; override;
    procedure Stop; override;
    /// how many clients of an older revision are known
    function Sessions: integer;
    /// the name of all the clients, whatever they say - '' to believe them
    // - for a server which has only one, started by its own process
    property Caller: RawUtf8
      read fCaller write fCaller;
    /// answers any other address of this port, e.g. the ones of a sign-in
    // - to be set before Start
    property OnOtherUri: TOnHttpServerRequest
      read fOnOtherUri write fOnOtherUri;
  end;

const
  /// where TGraphMcpHttp answers
  MCP_ENDPOINT = '/mcp';

/// the name which a client gives itself in a request - '' if it does not
function McpClientName(const aRequest: RawUtf8): RawUtf8;

/// who a session belongs to: the user of a token, and the program it was made
// for, or '' if nobody signs in
function McpOwner(const aAuthCtx: TMcpAuthContext): RawUtf8;

/// true for the "initialize" of a client of an older revision
function IsInitialize(const aRequest: RawUtf8): boolean;

/// answer what comes from stdin on stdout, until stdin is closed
procedure RunMcpStdio(aServer: TMcpServer);


implementation

function McpClientName(const aRequest: RawUtf8): RawUtf8;
var
  doc: TDocVariantData;
  params: PDocVariantData;
begin
  result := '';
  if not McpInitJsonComplete(doc, aRequest, JSON_FAST_FLOAT) or
     not doc.IsObject then
    exit;
  params := doc.O['params'];
  if doc.U['method'] = 'initialize' then
    result := params^.O['clientInfo']^.U['name']
  else
    result := params^.O['_meta']^.O[MCP_META_CLIENT_INFO]^.U['name'];
end;

function McpOwner(const aAuthCtx: TMcpAuthContext): RawUtf8;
begin
  result := '';
  if aAuthCtx.IsAuthenticated then
    result := aAuthCtx.UserID + #10 + RawUtf8ArrayToCsv(aAuthCtx.Roles, #10);
end;

function IsInitialize(const aRequest: RawUtf8): boolean;
var
  doc: TDocVariantData;
begin
  result := McpInitJsonComplete(doc, aRequest, JSON_FAST_FLOAT) and
            doc.IsObject and
            (doc.U['method'] = 'initialize');
end;


{ TGraphMcpTalk }

constructor TGraphMcpTalk.Create(aServer: TMcpServer;
  const aCaller: RawUtf8);
begin
  inherited Create;
  fCaller := aCaller;
  fServer := aServer;
  fBridge := TMcpLegacyStdioBridge.Create(aServer);
end;

destructor TGraphMcpTalk.Destroy;
begin
  fBridge.Free;
  inherited Destroy;
end;

function TGraphMcpTalk.Legacy: boolean;
begin
  result := fBridge.Initialized;
end;

function TGraphMcpTalk.Answer(const aMessage: RawUtf8;
  const aAuthCtx: TMcpAuthContext; out aScope: RawUtf8): RawUtf8;
var
  request, name: RawUtf8;
  route: TMcpLegacyRoute;
begin
  aScope := '';
  request := aMessage;
  name := McpClientName(request);
  fSafe.Lock;
  try
    route := fBridge.Route(request, result);
    if name = '' then
      name := fName
    else if route = lrAnswered then
      // it is the only time it says its name
      fName := name;
  finally
    fSafe.UnLock;
  end;
  if route = lrAnswered then
    exit;
  if fCaller <> '' then
    name := fCaller;
  SetMcpCaller(name);
  try
    result := fServer.ExecuteRequest(request, aAuthCtx, aScope);
  finally
    SetMcpCaller('');
  end;
  if (route = lrRewritten) and
     (result <> '') then
    result := fBridge.AdaptResponse(result);
end;


{ TGraphMcpSession }

destructor TGraphMcpSession.Destroy;
begin
  Talk.Free;
  inherited Destroy;
end;


{ TGraphMcpHttp }

destructor TGraphMcpHttp.Destroy;
var
  i: PtrInt;
begin
  Stop;
  for i := 0 to high(fSessions) do
    fSessions[i].Free;
  inherited Destroy;
end;

procedure TGraphMcpHttp.NeedToken(const aToken: SpiUtf8);
begin
  fTokenDigest := Sha256Digest(aToken);
  fTokenNeeded := true;
end;

function TGraphMcpHttp.CheckToken(Ctxt: THttpServerRequestAbstract): boolean;
begin
  // the time of a comparison of digests says nothing of the token
  result := not fTokenNeeded or
            ((Ctxt.AuthBearer <> '') and
             IsEqual(Sha256Digest(Ctxt.AuthBearer), fTokenDigest));
  if result then
    exit;
  // no server gives this token: there is no metadata to name here
  Ctxt.AddOutHeader(['WWW-Authenticate: Bearer']);
  Ctxt.SetOutJson('{"error":"this server needs the token of its file, as ' +
    '\"Authorization: Bearer <token>\""}');
end;

function TGraphMcpHttp.CheckCaller(Ctxt: THttpServerRequestAbstract;
  out aAuthCtx: TMcpAuthContext): cardinal;
var
  token: TMcpTokenResult;
begin
  result := HTTP_UNAUTHORIZED;
  if not CheckToken(Ctxt) then
    exit;
  // always valid without Protect
  token := fServer.AuthorizeToken(Ctxt.AuthBearer, aAuthCtx);
  if token = mtrValid then
  begin
    result := HTTP_SUCCESS;
    exit;
  end;
  Ctxt.AddOutHeader(['WWW-Authenticate: ', fServer.AuthChallenge(token)]);
  Ctxt.SetOutJson('{"error":"' + MCP_TOKEN_ERROR[token] + '"}');
  result := fServer.AuthHttpStatus(token);
end;

procedure TGraphMcpHttp.Start;
var
  metadata: RawUtf8;
begin
  if fActive then
    exit;
  fHttp := THttpAsyncServer.Create(BindSpec, nil, nil, 'graphmcp', 8,
    5 * 60 * 1000, [hsoNoXPoweredHeader, hsoNoStats, hsoThreadSmooting]);
  try
    ApplyBodyLimit(fHttp);
    fHttp.ServerName := 'harness-graphs';
    fHttp.Route.Post(MCP_ENDPOINT, OnPost);
    fHttp.Route.Get(MCP_ENDPOINT, OnOther);
    fHttp.Route.Delete(MCP_ENDPOINT, OnOther);
    fHttp.Route.Options(MCP_ENDPOINT, OnOther);
    // where a client which has no token learns who gives them
    fHttp.Route.Get(MCP_WELL_KNOWN_RESOURCE, OnMetadata);
    metadata := McpResourceMetadataPath(fServer.AuthResource);
    if metadata <> MCP_WELL_KNOWN_RESOURCE then
      fHttp.Route.Get(metadata, OnMetadata);
    if Assigned(fOnOtherUri) then
      fHttp.OnRequest := fOnOtherUri;
    // raises if the port is taken
    fHttp.WaitStarted;
  except
    FreeAndNil(fHttp);
    raise;
  end;
  fActive := true;
end;

procedure TGraphMcpHttp.Stop;
begin
  if not fActive then
    exit;
  fHttp.Shutdown;
  FreeAndNil(fHttp);
  fActive := false;
end;

function TGraphMcpHttp.Sessions: integer;
begin
  fSafe.Lock;
  result := length(fSessions);
  fSafe.UnLock;
end;

function TGraphMcpHttp.Find(const aId, aOwner: RawUtf8): TGraphMcpSession;
var
  i: PtrInt;
begin
  result := nil;
  fSafe.Lock;
  for i := 0 to high(fSessions) do
    if (fSessions[i].Id = aId) and
       (fSessions[i].Owner = aOwner) then
    begin
      result := fSessions[i];
      result.Tix := GetTickCount64;
      inc(result.Pins);
      break;
    end;
  fSafe.UnLock;
end;

procedure TGraphMcpHttp.Release(aSession: TGraphMcpSession);
var
  last: boolean;
begin
  fSafe.Lock;
  dec(aSession.Pins);
  last := aSession.Closed and
          (aSession.Pins = 0);
  fSafe.UnLock;
  if last then
    aSession.Free;
end;

function TGraphMcpHttp.Close(const aId, aOwner: RawUtf8): boolean;
var
  one: TGraphMcpSession;
  i, j: PtrInt;
begin
  // with no aId, the one which is silent for the longest time
  one := nil;
  fSafe.Lock;
  j := -1;
  for i := 0 to high(fSessions) do
    if aId = '' then
    begin
      if (j < 0) or
         (fSessions[i].Tix < fSessions[j].Tix) then
        j := i;
    end
    else if (fSessions[i].Id = aId) and
            (fSessions[i].Owner = aOwner) then
      j := i;
  result := j >= 0;
  if result then
  begin
    one := fSessions[j];
    one.Closed := true;
    if one.Pins > 0 then
      one := nil; // freed by its last request
    for i := j to high(fSessions) - 1 do
      fSessions[i] := fSessions[i + 1];
    SetLength(fSessions, length(fSessions) - 1);
  end;
  fSafe.UnLock;
  one.Free;
end;

function TGraphMcpHttp.Open(aTalk: TGraphMcpTalk;
  const aOwner: RawUtf8): RawUtf8;
var
  one: TGraphMcpSession;
begin
  while Sessions >= MCP_SESSIONS_MAX do
    if not Close('', '') then
      break;
  one := TGraphMcpSession.Create;
  one.Id := TAesPrng.Main.FillRandomHex(16);
  one.Owner := aOwner;
  one.Talk := aTalk;
  one.Tix := GetTickCount64;
  result := one.Id;
  fSafe.Lock;
  SetLength(fSessions, length(fSessions) + 1);
  fSessions[high(fSessions)] := one;
  fSafe.UnLock;
end;

function TGraphMcpHttp.Refuse(Ctxt: THttpServerRequestAbstract; aStatus,
  aCode: integer; const aWhy: RawUtf8): cardinal;
begin
  Ctxt.SetOutJson(fServer.Processor.CreateError(Null, aCode, aWhy));
  result := aStatus;
end;

function TGraphMcpHttp.Reply(Ctxt: THttpServerRequestAbstract; const aAnswer,
  aScope: RawUtf8; aModern: boolean): cardinal;
begin
  if aScope <> '' then
  begin
    // the client may ask for this right, then try again
    Ctxt.AddOutHeader(['WWW-Authenticate: ',
      fServer.AuthChallenge(mtrInsufficientScope, aScope)]);
    Ctxt.SetOutJson(aAnswer);
    result := HTTP_FORBIDDEN;
  end
  else if aAnswer = '' then
    result := HTTP_ACCEPTED
  else
  begin
    Ctxt.SetOutJson(aAnswer);
    if aModern then
      result := McpHttpStatus(aAnswer)
    else
      result := HTTP_SUCCESS;
  end;
end;

function TGraphMcpHttp.OnPost(Ctxt: THttpServerRequestAbstract): cardinal;
var
  body, id, answer, scope, why: RawUtf8;
  auth: TMcpAuthContext;
  session: TGraphMcpSession;
  talk: TGraphMcpTalk;
  status: integer;
begin
  // a web page of any site could call this address: its Origin tells it
  if not CheckOrigin(Ctxt, 'Content-Type, Authorization, ' +
       'MCP-Protocol-Version, Mcp-Method, Mcp-Name, ' + MCP_SESSION_HEADER) then
  begin
    result := HTTP_FORBIDDEN;
    exit;
  end;
  // before anything is read of the request
  result := CheckCaller(Ctxt, auth);
  if result <> HTTP_SUCCESS then
    exit;
  if PosEx('application/json', LowerCaseU(Ctxt.InContentType)) = 0 then
  begin
    result := HTTP_UNSUPPORTEDMEDIATYPE;
    exit;
  end;
  body := Ctxt.InContent;
  id := TrimU(McpHeaderValue(Ctxt.InHeaders, UpperCaseU(MCP_SESSION_HEADER)));
  if id <> '' then
  begin
    session := Find(id, McpOwner(auth));
    if session = nil then
    begin
      // it was forgotten, or this server started again: this answer tells
      // the client to begin with "initialize" again
      result := Refuse(Ctxt, HTTP_NOTFOUND, JSONRPC_INVALID_REQUEST,
        'Unknown session');
      exit;
    end;
    try
      answer := session.Talk.Answer(body, auth, scope);
      result := Reply(Ctxt, answer, scope, {modern=}false);
    finally
      Release(session);
    end;
    exit;
  end;
  talk := TGraphMcpTalk.Create(fServer, fCaller);
  try
    // an "initialize" is answered by the bridge, and nothing else is
    if IsInitialize(body) then
    begin
      answer := talk.Answer(body, auth, scope);
      if talk.Legacy then
      begin
        Ctxt.AddOutHeader([MCP_SESSION_HEADER + ': ',
          Open(talk, McpOwner(auth))]);
        talk := nil; // owned by its session
      end;
      result := Reply(Ctxt, answer, scope, {modern=}false);
      exit;
    end;
    // the present revision: the headers say the same as the body, and what is
    // wrong is told before anything is executed
    if not McpValidateRequestHeaders(Ctxt.InHeaders, body, fServer, why) then
    begin
      result := Refuse(Ctxt, HTTP_BADREQUEST, MCP_ERROR_HEADER_MISMATCH, why);
      exit;
    end;
    if not fServer.PreflightRequest(body, why, status) then
    begin
      Ctxt.SetOutJson(why);
      result := status;
      exit;
    end;
    answer := talk.Answer(body, auth, scope);
    result := Reply(Ctxt, answer, scope, {modern=}true);
  finally
    talk.Free;
  end;
end;

function TGraphMcpHttp.OnOther(Ctxt: THttpServerRequestAbstract): cardinal;
var
  id: RawUtf8;
  auth: TMcpAuthContext;
begin
  id := TrimU(McpHeaderValue(Ctxt.InHeaders, UpperCaseU(MCP_SESSION_HEADER)));
  if not CheckOrigin(Ctxt, 'Content-Type, Authorization, ' +
       'MCP-Protocol-Version, Mcp-Method, Mcp-Name, ' + MCP_SESSION_HEADER) then
    result := HTTP_FORBIDDEN
  else if Ctxt.Method = 'OPTIONS' then
    // a browser asks this without any token, and learns nothing
    result := HTTP_NOCONTENT
  else
    result := CheckCaller(Ctxt, auth);
  if result <> HTTP_SUCCESS then
    exit;
  if (Ctxt.Method = 'DELETE') and
     (id <> '') and
     Close(id, McpOwner(auth)) then
    // the client ended its session
    result := HTTP_NOCONTENT
  else
  begin
    // nothing is sent but as an answer: a client may not listen with a GET
    Ctxt.AddOutHeader(['Allow: POST, DELETE, OPTIONS']);
    result := HTTP_NOTALLOWED;
  end;
end;

function TGraphMcpHttp.OnMetadata(Ctxt: THttpServerRequestAbstract): cardinal;
begin
  // public: a client reads it because it has no token yet
  if fServer.IsProtected then
    result := Ctxt.SetOutJson(fServer.ProtectedResourceMetadata)
  else
    result := HTTP_NOTFOUND;
end;


{ ----- stdio }

procedure RunMcpStdio(aServer: TMcpServer);
var
  talk: TGraphMcpTalk;
  nobody: TMcpAuthContext;
  line, answer, scope: RawUtf8;
begin
  Finalize(nobody);
  FillCharFast(nobody, SizeOf(nobody), 0);
  talk := TGraphMcpTalk.Create(aServer);
  try
    McpPrepareInput(Input);
    {$ifdef HASCODEPAGE}
    SetTextCodePage(Output, CP_UTF8);
    {$endif HASCODEPAGE}
    while McpReadLine(Input, line) do
    begin
      if line = '' then
        continue;
      try
        answer := talk.Answer(line, nobody, scope);
      except
        on E: Exception do
          // what a tool raises is already an answer: this is the protocol
          answer := aServer.Processor.CreateError(Null, JSONRPC_INTERNAL_ERROR,
            FormatUtf8('Internal error (%)', [E.ClassType]));
      end;
      if answer = '' then
        continue;
      WriteLn(answer);
      Flush(Output);
    end;
  finally
    talk.Free;
  end;
end;

end.
