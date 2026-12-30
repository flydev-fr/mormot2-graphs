/// the agents which sign in to a server of graphs, each for one user
// - part of the mormot2-graphs project
unit harness.serv.oauth;

{
  *****************************************************************************

    TGraphOAuth is the OAuth 2.1 authorization server of graphd for its own MCP
    endpoint, over the mormot-oauth2 library, which does the protocol: the
    metadata, the codes with PKCE, the tokens and their rotation, the documents
    of the clients. What is here is what this library leaves to its
    application:
    - who the user is, and what it lets an agent do: harness.serv.oauth.login
      and harness.serv.oauth.page
    - what an agent may do at each call: the rights of its token, of what its
      user chose since, and of the role this user has now
    - which agents are connected, and how one is disconnected

    A token names a user and an agent. It is only accepted while this user is
    one of the server and has not disconnected this agent: IGraphClients is
    asked at each request.

    Whoever knew a password may have connected an agent with it: another
    password disconnects the agents of its user, also when it was changed while
    the server was stopped. Another role does not: it counts at each call.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.datetime,
  mormot.core.buffers,
  mormot.core.json,
  mormot.core.variants,
  mormot.net.http,
  mormot.ai.mcp,
  mormot.ext.oauth2,
  mormot.ext.oauth2.server,
  mormot.ext.oauth2.clients,
  mormot.ext.oauth2.mcp,
  harness.dom.graph.value,
  harness.dom.client,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.transport,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.oauth.login,
  harness.serv.oauth.page,
  harness.serv.oauth.text;

const
  /// how long a user has to sign in and to choose
  CONSENT_SECONDS = 600;
  /// how many users may be doing it at once: the oldest one then starts again
  CONSENT_MAX = 500;
  /// how many times a minute one address may begin, or register an agent
  CONSENT_PER_ADDRESS = 60;
  REGISTER_PER_ADDRESS = 10;
  /// the longest form which is read
  CONSENT_FORM_MAX = 256 * 1024;

type
  /// exception raised when the agents can not sign in with these settings
  EGraphOAuth = class(ESynException);

  /// how the agents of a server sign in
  TGraphOAuthSettings = record
    /// the public address of the server: see GraphPublicUrl
    PublicUrl: RawUtf8;
    /// what a user may give at most
    Scopes: TGraphMcpScopes;
    /// more addresses an agent may send its user back to, after the ones of
    // OAuth2AiRedirectUris
    Redirects: TRawUtf8DynArray;
    /// let an agent which has no metadata document register by itself
    Registration: boolean;
    /// the header where a proxy writes the address of who calls - '' if none
    ProxyHeader: RawUtf8;
    /// what signs the tokens - '' for a key which ends with this process
    Key: SpiUtf8;
  end;

  /// one user who is choosing what an agent may do
  TConsentTicket = record
    Id: RawUtf8;
    /// the request of the agent, for the library
    Request: RawUtf8;
    /// what its forms have to give back
    Proof: RawUtf8;
    /// the digest of the cookie of its browser
    Browser: RawUtf8;
    /// '' until it signed in - Mark is then the one of its password
    User, Mark: RawUtf8;
    Expires: Int64;
  end;
  TConsentTicketDynArray = array of TConsentTicket;

  /// lets the agents of the users of a server sign in to its tools
  // - thread-safe
  TGraphOAuth = class(TGraphAgents)
  protected
    fService: TGraphService;
    fRows: IGraphClients;
    fSettings: TGraphOAuthSettings;
    fServer: TOAuth2Server;
    fResource: TOAuth2ResourceServer;
    fVerifier: IMcpTokenVerifier;
    fLogin: TGraphLogin;
    fLimit: TOAuth2RateLimiter;
    fSafe: TLightLock;
    // what a user chooses is written while no user leaves
    fChoosing: TOSLock;
    fTickets: TConsentTicketDynArray;
    fSecure: boolean;
    fProxyHeader, fHost: RawUtf8;
    fNextClean: Int64;
    // the event of TOAuth2McpVerifier: what this token may do now
    function Verified(const Token: TOAuth2AccessToken;
      var Context: TMcpAuthContext): boolean;
    // the event of TOAuth2Server: an agent sent its user here
    procedure Asked(Sender: TOAuth2Server;
      const Pending: TOAuth2PendingAuthorization;
      const Request: TOAuth2ServerRequest;
      var Response: TOAuth2ServerResponse);
    function CookieName(const aTicket: RawUtf8): RawUtf8;
    /// a new cookie for the browser of a ticket, as the header which sets it
    function NewCookie(var aTicket: TConsentTicket): RawUtf8;
    procedure AddTicket(const aTicket: TConsentTicket);
    /// the ticket of a form - false, with the answer, if it is not from the
    // page this server gave to this browser
    function TakeTicket(const aRequest: TOAuth2ServerRequest;
      out aTicket: TConsentTicket; out aPending: TOAuth2PendingAuthorization;
      out aResponse: TOAuth2ServerResponse): boolean;
    procedure FillPage(const aTicket: TConsentTicket;
      const aPending: TOAuth2PendingAuthorization; out aPage: TConsentPage);
    procedure Show(const aHtml: RawUtf8; aStatus: integer;
      out aResponse: TOAuth2ServerResponse; const aCookie: RawUtf8 = '');
    /// only say something
    procedure Tell(const aTitle, aText: RawUtf8; aStatus: integer;
      out aResponse: TOAuth2ServerResponse);
    procedure SignIn(const aRequest: TOAuth2ServerRequest;
      out aResponse: TOAuth2ServerResponse);
    procedure Decide(const aRequest: TOAuth2ServerRequest;
      out aResponse: TOAuth2ServerResponse);
    /// the address of who calls, as far as it is known
    function AddressOf(Ctxt: THttpServerRequestAbstract): RawUtf8;
    /// true if this agent has still a grant of this user
    function Alive(const aOwner, aClient: RawUtf8): boolean;
    /// disconnect the agents of who is not one of aUsers, or has another
    // password than when it connected them
    procedure ForgetWhoLeft(const aUsers: TGraphUserDynArray);
    /// end all the tokens an agent has for a user
    function EndTokens(const aUser, aClient: RawUtf8): boolean;
  public
    /// aService, whose Database keeps the agents, should outlive this
    // - aUsers are who may sign in: see CheckGraphUsers
    // - aStore keeps the tokens, or rather their digests
    // - aDocuments reads the metadata documents of the agents
    // - raise EGraphOAuth, EOAuth2Server or EGraphRemote if it can not be
    constructor Create(aService: TGraphService;
      const aSettings: TGraphOAuthSettings; const aUsers: TGraphUserDynArray;
      const aStore: IOAuth2Store;
      const aDocuments: IOAuth2ClientResolver); reintroduce;
    destructor Destroy; override;
    /// answer what is asked to the port of the agents out of /mcp
    function Request(Ctxt: THttpServerRequestAbstract): cardinal;
    /// the source of the tools: each call is made for the user of its token
    function Source: IGraphSource;
    /// who may sign in from now on: an agent of a user who left, or whose
    // password changed, is disconnected
    // - raise EGraphRemote, and nothing is then changed
    procedure SetUsers(const aUsers: TGraphUserDynArray);
    /// forget what is over: to be called from time to time
    procedure Idle;
    // TGraphAgents methods
    function Address: RawUtf8; override;
    function List(const aUser: RawUtf8): variant; override;
    function Disconnect(const aUser, aClient: RawUtf8): boolean; override;
    function Limit(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean; override;
    /// who gives the tokens
    property Issuer: RawUtf8
      read fSettings.PublicUrl;
    /// what checks them, for TGraphMcpServer.Protect
    property Verifier: IMcpTokenVerifier
      read fVerifier;
    /// the library itself
    property Server: TOAuth2Server
      read fServer;
    property ResourceServer: TOAuth2ResourceServer
      read fResource;
  end;

/// the public address of a server, as it is written in the tokens
// - 'https://name' or 'https://name:port', with no path: what a proxy gives to
// the port of the agents is the whole of this name
// - http is only for a loopback address, to try it
// - raise EGraphOAuth for anything else
function GraphPublicUrl(const aUrl: RawUtf8): RawUtf8;


implementation

const
  DAY_MS = 24 * 3600 * 1000;
  /// how old the last use of an agent may be when it is written again
  USED_MS = 60 * 1000;
  HTTP_TOOMANYREQUESTS = 429;

function GraphPublicUrl(const aUrl: RawUtf8): RawUtf8;
var
  host: RawUtf8;
  i: PtrInt;
begin
  result := LowerCaseU(TrimU(aUrl));
  if (result <> '') and
     (result[length(result)] = '/') then
    SetLength(result, length(result) - 1);
  // the library knows which hosts and ports are valid
  host := OAuth2RedirectHost(result + '/');
  i := PosEx('://', result);
  if (host = '') or
     (i = 0) or
     (PosEx('/', result, i + 3) > 0) then
    EGraphOAuth.RaiseUtf8('[%] is not the public address of a server: it is ' +
      'written as https://graphs.example.org, with no path - http is only for ' +
      'http://127.0.0.1:port', [aUrl]);
end;

/// all the values of a name in a form
function FormValues(const aForm, aName: RawUtf8): TRawUtf8DynArray;
var
  parts: TRawUtf8DynArray;
  i, p: PtrInt;
begin
  result := nil;
  parts := nil;
  CsvToRawUtf8DynArray(pointer(aForm), parts, '&');
  for i := 0 to high(parts) do
  begin
    p := PosExChar('=', parts[i]);
    if (p > 0) and
       (OAuth2FormDecode(copy(parts[i], 1, p - 1)) = aName) then
      AddRawUtf8(result, OAuth2FormDecode(copy(parts[i], p + 1, maxInt)));
  end;
end;

/// a header of a request - '' if it is not there
function HeaderOf(const aRequest: TOAuth2ServerRequest;
  const aUpperName: RawUtf8): RawUtf8;
begin
  result := '';
  FindNameValue(aRequest.Headers, pointer(aUpperName), result);
  result := TrimU(result);
end;

/// a cookie of a request - '' if it is not there
function CookieOf(const aRequest: TOAuth2ServerRequest;
  const aName: RawUtf8): RawUtf8;
var
  all: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := '';
  all := nil;
  CsvToRawUtf8DynArray(pointer(HeaderOf(aRequest, 'COOKIE:')), all, ';',
    {trim=}true);
  for i := 0 to high(all) do
    if StartWithExact(all[i], aName + '=') then
      result := copy(all[i], length(aName) + 2, maxInt);
end;

function ScopesOf(const aNames: TRawUtf8DynArray): TGraphMcpScopes;
var
  s: TGraphMcpScope;
begin
  result := [];
  // never the one which only a user has, whoever wrote it
  for s := low(s) to pred(gsActivate) do
    if FindRawUtf8(aNames, GRAPH_SCOPE_TXT[s]) >= 0 then
      include(result, s);
end;

/// the rights which each role makes something of
function RoleScopes(aRole: TGraphRole): TGraphMcpScopes;
begin
  result := [gsRead];
  if aRole >= grOperator then
    include(result, gsRun);
  if aRole >= grEditor then
    include(result, gsWrite);
end;

function GraphsOf(aRow: TOrmGraphClient): TRawUtf8DynArray;
begin
  result := nil;
  _Safe(_JsonFast(aRow.Graphs))^.ToRawUtf8DynArray(result);
end;

function GraphsText(const aGraphs: TRawUtf8DynArray): RawUtf8;
var
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  names := nil;
  for i := 0 to high(aGraphs) do
    AddRawUtf8(names, aGraphs[i], {nodup=}true, {casesens=}false);
  result := JsonEncodeArrayUtf8(names);
end;

/// how what an agent writes says that it comes from it
function CallerOf(aRow: TOrmGraphClient): RawUtf8;
begin
  // its name is what it says: the host which published it is what was checked
  result := aRow.Name;
  if aRow.Host = '' then
    exit;
  Utf8TruncateToLength(result, 24);
  if (result = '') or
     IdemPropNameU(result, aRow.Host) then
    result := aRow.Host
  else
    result := result + ' - ' + aRow.Host;
end;


type
  /// the tools of a TGraphOAuth
  TGraphOAuthSource = class(TInterfacedObject, IGraphSource,
    IGraphCallerSource)
  protected
    fOwner: TGraphOAuth;
  public
    // IGraphSource methods
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
    // IGraphCallerSource methods
    procedure OpenFor(const aAuthCtx: TMcpAuthContext;
      out aService: IGraphService; out aKeep: IInterface);
  end;

procedure TGraphOAuthSource.Open(out aService: IGraphService;
  out aKeep: IInterface);
begin
  EGraph.RaiseU('This server only answers an agent which signed in');
end;

procedure TGraphOAuthSource.OpenFor(const aAuthCtx: TMcpAuthContext;
  out aService: IGraphService; out aKeep: IInterface);
var
  row: TOrmGraphClient;
  role: TGraphRole;
begin
  aKeep := nil;
  if not aAuthCtx.IsAuthenticated or
     (length(aAuthCtx.Roles) <> 2) then
    Open(aService, aKeep);
  row := TOrmGraphClient.Create;
  try
    // read again: it may have been disconnected since its token was checked
    if not fOwner.fLogin.RoleOf(aAuthCtx.UserID, role) or
       not fOwner.fRows.Find(aAuthCtx.UserID, aAuthCtx.Roles[0], row) then
      EGraph.RaiseU('This agent was disconnected by its user');
    // the rights of a choice are never used with the graphs of another one
    if ToUtf8(row.GrantedAt) <> aAuthCtx.Roles[1] then
      EGraph.RaiseU('The user of this agent has just changed what it may do: ' +
        'call again');
    SetMcpCaller(CallerOf(row));
    aService := TGraphAgentGate.Create(fOwner.fService, aAuthCtx.UserID, role,
      row.EveryGraph, GraphsOf(row));
  finally
    row.Free;
  end;
end;


{ TGraphOAuth }

constructor TGraphOAuth.Create(aService: TGraphService;
  const aSettings: TGraphOAuthSettings; const aUsers: TGraphUserDynArray;
  const aStore: IOAuth2Store; const aDocuments: IOAuth2ClientResolver);
var
  oauth: TOAuth2ServerSettings;
  checker: TOAuth2McpVerifier;
  i: PtrInt;
begin
  inherited Create;
  fChoosing.Init;
  fService := aService;
  fRows := aService.Database.Clients;
  fSettings := aSettings;
  fSettings.PublicUrl := GraphPublicUrl(aSettings.PublicUrl);
  exclude(fSettings.Scopes, gsActivate);
  if fSettings.Scopes = [] then
    EGraphOAuth.RaiseUtf8('%: there is no right to give to the agents', [self]);
  fHost := OAuth2RedirectHost(fSettings.PublicUrl + '/');
  fSecure := StartWithExact(fSettings.PublicUrl, 'https://');
  if aSettings.ProxyHeader <> '' then
    fProxyHeader := UpperCaseU(TrimU(aSettings.ProxyHeader)) + ':';
  fLimit := TOAuth2RateLimiter.Create;
  fLogin := TGraphLogin.Create(aUsers);
  oauth := OAuth2ServerSettings(fSettings.PublicUrl);
  AddRawUtf8(oauth.Resources, Address);
  oauth.ScopesSupported := GraphScopes(fSettings.Scopes);
  // an agent which does not say what it wants lets its user choose
  oauth.DefaultScopes := oauth.ScopesSupported;
  oauth.PendingSeconds := CONSENT_SECONDS;
  oauth.DynamicRegistration := aSettings.Registration;
  oauth.RedirectAllowlist := OAuth2AiRedirectUris;
  for i := 0 to high(aSettings.Redirects) do
    AddRawUtf8(oauth.RedirectAllowlist, TrimU(aSettings.Redirects[i]),
      {nodup=}true);
  fServer := TOAuth2Server.Create(oauth, OAuth2JwtHS256(aSettings.Key), aStore);
  fServer.ClientResolver := aDocuments;
  fServer.OnAuthorize := Asked;
  fResource := fServer.NewResourceServer(Address, oauth.ScopesSupported);
  fServer.OnGrantRevoked := fResource.GrantRevoked;
  checker := TOAuth2McpVerifier.Create(fResource);
  fVerifier := checker;
  checker.OnVerified := Verified;
  FillZero(fSettings.Key);
  fSettings.Key := '';
  ForgetWhoLeft(aUsers);
end;

destructor TGraphOAuth.Destroy;
begin
  fVerifier := nil;
  fResource.Free;
  fServer.Free;
  fLogin.Free;
  fLimit.Free;
  fRows := nil;
  fChoosing.Done;
  inherited Destroy;
end;

function TGraphOAuth.Address: RawUtf8;
begin
  result := fSettings.PublicUrl + MCP_ENDPOINT;
end;

function TGraphOAuth.Source: IGraphSource;
var
  tools: TGraphOAuthSource;
begin
  tools := TGraphOAuthSource.Create;
  tools.fOwner := self;
  result := tools;
end;

function TGraphOAuth.Verified(const Token: TOAuth2AccessToken;
  var Context: TMcpAuthContext): boolean;
var
  row: TOrmGraphClient;
  role: TGraphRole;
  now: TUnixMSTime;
begin
  row := TOrmGraphClient.Create;
  try
    result := fLogin.RoleOf(Token.Subject, role) and
              fRows.Find(Token.Subject, Token.ClientId, row);
    if not result then
    begin
      // from a code which was given before this agent was disconnected
      fServer.RevokeGrant(Token.GrantId);
      exit;
    end;
    // what its user gave last limits the tokens of before
    Context.UserID := Token.Subject;
    Context.UserName := Token.Subject;
    Context.Scopes := GraphScopes(ScopesOf(Token.Scopes) * fSettings.Scopes *
      ScopesOf(CsvToRawUtf8DynArray(row.Scopes, ' ')));
    // the only place there is for the agent, and for the choice of its user
    // these rights are from: see TGraphOAuthSource
    Context.Roles := nil;
    AddRawUtf8(Context.Roles, Token.ClientId);
    AddRawUtf8(Context.Roles, ToUtf8(row.GrantedAt));
    now := UnixMSTimeUtc;
    if abs(now - row.UsedAt) > USED_MS then
      fRows.Touch(Token.Subject, Token.ClientId, now);
  finally
    row.Free;
  end;
end;

procedure TGraphOAuth.SetUsers(const aUsers: TGraphUserDynArray);
begin
  fChoosing.Lock;
  try
    fLogin.SetUsers(aUsers);
    ForgetWhoLeft(aUsers);
  finally
    fChoosing.UnLock;
  end;
end;

procedure TGraphOAuth.ForgetWhoLeft(const aUsers: TGraphUserDynArray);
var
  rows: TOrmGraphClientObjArray;
  good: TRawUtf8DynArray;
  i, u: PtrInt;

  function Same(const aMark: RawUtf8; const aUser: TGraphUser): boolean;
  begin
    // a check is slow: once for all the agents which have the same mark
    result := FindRawUtf8(good, aMark) >= 0;
    if result or
       not GraphPasswordMarkIs(aMark, aUser) then
      exit;
    AddRawUtf8(good, aMark);
    result := true;
  end;

begin
  good := nil;
  rows := fRows.List('');
  try
    for i := 0 to high(rows) do
    begin
      u := high(aUsers);
      while (u >= 0) and
            not IdemPropNameU(aUsers[u].Name, rows[i].Owner) do
        dec(u);
      // somebody else may be given the name of who left later
      if (u < 0) or
         not Same(rows[i].Mark, aUsers[u]) then
        Disconnect(rows[i].Owner, rows[i].Client);
    end;
  finally
    ObjArrayClear(rows);
  end;
end;

function TGraphOAuth.Alive(const aOwner, aClient: RawUtf8): boolean;
var
  grants: TOAuth2GrantDynArray;
  i: PtrInt;
begin
  result := true;
  grants := fServer.SubjectGrants(aOwner);
  for i := 0 to high(grants) do
    if grants[i].ClientId = aClient then
      exit;
  result := false;
end;

procedure TGraphOAuth.Idle;
var
  rows: TOrmGraphClientObjArray;
  now: TUnixMSTime;
  i: PtrInt;
begin
  if GetTickCount64 < fNextClean then
    exit;
  fNextClean := GetTickCount64 + 3600 * 1000;
  now := UnixMSTimeUtc;
  rows := fRows.List('');
  try
    for i := 0 to high(rows) do
      if (now - rows[i].GrantedAt > DAY_MS) and
         not Alive(rows[i].Owner, rows[i].Client) then
        // its user may have connected it again since it was read
        fRows.Remove(rows[i].Owner, rows[i].Client, rows[i].GrantedAt);
  finally
    ObjArrayClear(rows);
  end;
end;

function TGraphOAuth.List(const aUser: RawUtf8): variant;
var
  rows: TOrmGraphClientObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  rows := fRows.List(aUser);
  try
    for i := 0 to high(rows) do
      // one whose last token is over has to ask again: it is not connected
      if Alive(rows[i].Owner, rows[i].Client) then
        TDocVariantData(result).AddItem(_ObjFast([
          'user', rows[i].Owner,
          'client', rows[i].Client,
          'name', rows[i].Name,
          'host', rows[i].Host,
          'redirect', rows[i].Redirect,
          'scopes', TextsToVariant(CsvToRawUtf8DynArray(rows[i].Scopes, ' ')),
          'everyGraph', rows[i].EveryGraph,
          'graphs', TextsToVariant(GraphsOf(rows[i])),
          'grantedAt', rows[i].GrantedAt,
          'usedAt', rows[i].UsedAt]));
  finally
    ObjArrayClear(rows);
  end;
end;

function TGraphOAuth.Disconnect(const aUser, aClient: RawUtf8): boolean;
begin
  // first what every request is checked against, then its tokens
  result := fRows.Remove(aUser, aClient);
  if EndTokens(aUser, aClient) then
    result := true;
end;

function TGraphOAuth.EndTokens(const aUser, aClient: RawUtf8): boolean;
var
  grants: TOAuth2GrantDynArray;
  i: PtrInt;
begin
  result := false;
  grants := fServer.SubjectGrants(aUser);
  for i := 0 to high(grants) do
    if grants[i].ClientId = aClient then
      if fServer.RevokeGrant(grants[i].Id) then
        result := true;
end;

function TGraphOAuth.Limit(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
  const aGraphs: TRawUtf8DynArray): boolean;
begin
  if not aEveryGraph and
     (aGraphs = nil) then
    EGraph.RaiseU('Choose at least one graph, or disconnect this agent');
  if aEveryGraph then
    result := fRows.SetGraphs(aUser, aClient, true, '[]')
  else
    result := fRows.SetGraphs(aUser, aClient, false, GraphsText(aGraphs));
end;


{ ----- the pages }

procedure TGraphOAuth.Show(const aHtml: RawUtf8; aStatus: integer;
  out aResponse: TOAuth2ServerResponse; const aCookie: RawUtf8);
begin
  aResponse.Status := aStatus;
  aResponse.ContentType := 'text/html; charset=utf-8';
  aResponse.Body := aHtml;
  aResponse.Headers := PageHeaders;
  if aCookie <> '' then
    aResponse.Headers := aResponse.Headers + #13#10 + aCookie;
end;

procedure TGraphOAuth.Tell(const aTitle, aText: RawUtf8; aStatus: integer;
  out aResponse: TOAuth2ServerResponse);
begin
  Show(MessagePage(fHost, aTitle, aText), aStatus, aResponse);
end;

function TGraphOAuth.CookieName(const aTicket: RawUtf8): RawUtf8;
begin
  // one for each ticket: two pages may be open at once
  result := 'graphs-' + copy(aTicket, 1, 12);
  if fSecure then
    // a browser then only takes it from this very name, over TLS
    result := '__Host-' + result;
end;

function TGraphOAuth.NewCookie(var aTicket: TConsentTicket): RawUtf8;
var
  value: RawUtf8;
begin
  value := OAuth2RandomToken;
  aTicket.Browser := OAuth2TokenHash(value);
  FormatUtf8('Set-Cookie: %=%; Path=/; Max-Age=%; HttpOnly; SameSite=Strict',
    [CookieName(aTicket.Id), value, CONSENT_SECONDS], result);
  if fSecure then
    result := result + '; Secure';
end;

procedure TGraphOAuth.AddTicket(const aTicket: TConsentTicket);
var
  i, n: PtrInt;
  now: Int64;
begin
  now := GetTickCount64;
  fSafe.Lock;
  n := 0;
  for i := 0 to high(fTickets) do
    if (fTickets[i].Expires > now) and
       // they are in the order of their time
       ((length(fTickets) < CONSENT_MAX) or
        (i > 0)) then
    begin
      if n <> i then
        fTickets[n] := fTickets[i];
      inc(n);
    end;
  SetLength(fTickets, n + 1);
  fTickets[n] := aTicket;
  fSafe.UnLock;
end;

procedure TGraphOAuth.FillPage(const aTicket: TConsentTicket;
  const aPending: TOAuth2PendingAuthorization; out aPage: TConsentPage);
var
  gate: IGraphService;
  role: TGraphRole;
  row: TOrmGraphClient;
begin
  aPage.Server := fHost;
  aPage.Ticket := aTicket.Id;
  aPage.Proof := aTicket.Proof;
  aPage.Name := PlainText(aPending.ClientName);
  if aPending.ClientIsDocument then
    aPage.Host := OAuth2RedirectHost(aPending.ClientId);
  aPage.Redirect := OAuth2RedirectHost(aPending.RedirectUri);
  aPage.Scopes := ScopesOf(aPending.Scopes);
  aPage.User := aTicket.User;
  aPage.Again := false;
  if (aTicket.User = '') or
     not fLogin.RoleOf(aTicket.User, role) then
    exit;
  aPage.Role := GRAPH_ROLE_TXT[role];
  aPage.RoleScopes := RoleScopes(role);
  gate := TGraphAgentGate.Create(fService, aTicket.User, role,
    {everygraph=}true, nil);
  aPage.Graphs := gate.Names;
  row := TOrmGraphClient.Create;
  try
    aPage.Again := fRows.Find(aTicket.User, aPending.ClientId, row) and
                   Alive(aTicket.User, aPending.ClientId);
  finally
    row.Free;
  end;
end;

procedure TGraphOAuth.Asked(Sender: TOAuth2Server;
  const Pending: TOAuth2PendingAuthorization;
  const Request: TOAuth2ServerRequest; var Response: TOAuth2ServerResponse);
var
  ticket: TConsentTicket;
  page: TConsentPage;
  cookie: RawUtf8;
begin
  // the library checked the agent and where it wants its user back
  ticket.Id := OAuth2RandomToken;
  ticket.Request := Pending.Id;
  ticket.Proof := OAuth2RandomToken;
  ticket.User := '';
  ticket.Expires := GetTickCount64 + CONSENT_SECONDS * 1000;
  cookie := NewCookie(ticket);
  AddTicket(ticket);
  FillPage(ticket, Pending, page);
  Show(SignInPage(page), HTTP_SUCCESS, Response, cookie);
end;

function TGraphOAuth.TakeTicket(const aRequest: TOAuth2ServerRequest;
  out aTicket: TConsentTicket; out aPending: TOAuth2PendingAuthorization;
  out aResponse: TOAuth2ServerResponse): boolean;
var
  id, site, origin: RawUtf8;
  i, j: PtrInt;
begin
  result := false;
  if aRequest.Method <> 'POST' then
  begin
    Tell(TXT_NOTHING, TXT_ONLY_FORMS, HTTP_NOTALLOWED, aResponse);
    aResponse.Headers := aResponse.Headers + #13#10'Allow: POST';
    exit;
  end;
  // every browser says which page a form comes from
  origin := HeaderOf(aRequest, 'ORIGIN:');
  site := HeaderOf(aRequest, 'SEC-FETCH-SITE:');
  if not IdemPropNameU(origin, fSettings.PublicUrl) or
     ((site <> '') and
      (site <> 'same-origin')) or
     not IdemPChar(pointer(aRequest.ContentType),
       'APPLICATION/X-WWW-FORM-URLENCODED') then
  begin
    Tell(TXT_STOPPED, TXT_NOT_OURS, HTTP_FORBIDDEN, aResponse);
    exit;
  end;
  id := OAuth2FormValue(aRequest.Body, FIELD_TICKET);
  if id <> '' then
  begin
    fSafe.Lock;
    for i := 0 to high(fTickets) do
      if fTickets[i].Id = id then
      begin
        aTicket := fTickets[i];
        result := aTicket.Expires > GetTickCount64;
        // used once: what is shown next has its own proof
        for j := i to high(fTickets) - 1 do
          fTickets[j] := fTickets[j + 1];
        SetLength(fTickets, length(fTickets) - 1);
        break;
      end;
    fSafe.UnLock;
  end;
  result := result and
            OAuth2SameText(OAuth2FormValue(aRequest.Body, FIELD_PROOF),
              aTicket.Proof) and
            OAuth2SameText(OAuth2TokenHash(CookieOf(aRequest,
              CookieName(id))), aTicket.Browser) and
            fServer.GetPendingAuthorization(aTicket.Request, aPending);
  if not result then
    Tell(TXT_AGAIN_TITLE, TXT_OLD, HTTP_BADREQUEST, aResponse);
end;

procedure TGraphOAuth.SignIn(const aRequest: TOAuth2ServerRequest;
  out aResponse: TOAuth2ServerResponse);
var
  ticket: TConsentTicket;
  pending: TOAuth2PendingAuthorization;
  page: TConsentPage;
  password: SpiUtf8;
  user, mark, problem, cookie, html: RawUtf8;
  status: integer;
begin
  if not TakeTicket(aRequest, ticket, pending, aResponse) then
    exit;
  status := HTTP_SUCCESS;
  problem := '';
  password := OAuth2FormValue(aRequest.Body, FIELD_PASSWORD);
  try
    case fLogin.Check(TrimU(OAuth2FormValue(aRequest.Body, FIELD_USER)),
           password, aRequest.RemoteIP, user, @mark) of
      glAccepted:
        begin
          ticket.User := user;
          ticket.Mark := mark;
        end;
      glTooMany:
        begin
          status := HTTP_TOOMANYREQUESTS;
          problem := TXT_TOO_MANY;
        end;
    else
      begin
        status := HTTP_FORBIDDEN;
        problem := TXT_REFUSED;
      end;
    end;
  finally
    FillZero(password);
  end;
  // who signed in goes on with another page, cookie and proof
  ticket.Id := OAuth2RandomToken;
  ticket.Proof := OAuth2RandomToken;
  cookie := NewCookie(ticket);
  AddTicket(ticket);
  FillPage(ticket, pending, page);
  page.Problem := problem;
  if ticket.User = '' then
    html := SignInPage(page)
  else
    html := ConsentPage(page);
  Show(html, status, aResponse, cookie);
end;

procedure TGraphOAuth.Decide(const aRequest: TOAuth2ServerRequest;
  out aResponse: TOAuth2ServerResponse);
var
  ticket: TConsentTicket;
  pending: TOAuth2PendingAuthorization;
  page: TConsentPage;
  row: TOrmGraphClient;
  graphs, chosen: TRawUtf8DynArray;
  scopes: TGraphMcpScopes;
  reach, problem, url, cookie: RawUtf8;
  known: boolean;
  now: TUnixMSTime;
  i: PtrInt;
begin
  if not TakeTicket(aRequest, ticket, pending, aResponse) then
    exit;
  // its user may have left meanwhile, or have another password
  if (ticket.User = '') or
     (fLogin.MarkOf(ticket.User) <> ticket.Mark) then
  begin
    Tell(TXT_AGAIN_TITLE, TXT_NOBODY, HTTP_FORBIDDEN, aResponse);
    exit;
  end;
  FillPage(ticket, pending, page);
  if OAuth2FormValue(aRequest.Body, FIELD_DECISION) <> DECISION_ALLOW then
  begin
    url := fServer.DenyAuthorization(ticket.Request);
    if url = '' then
      Tell(TXT_AGAIN_TITLE, TXT_TOO_LONG, HTTP_BADREQUEST, aResponse)
    else
      Show(EndPage(page, {allowed=}false, url), HTTP_SUCCESS, aResponse);
    exit;
  end;
  // never more than what was asked, whatever the form says
  scopes := ScopesOf(FormValues(aRequest.Body, FIELD_SCOPE)) * page.Scopes;
  reach := OAuth2FormValue(aRequest.Body, FIELD_REACH);
  graphs := nil;
  problem := '';
  if reach = REACH_CHOSEN then
  begin
    chosen := FormValues(aRequest.Body, FIELD_GRAPH);
    for i := 0 to high(chosen) do
      if FindRawUtf8(page.Graphs, chosen[i]) >= 0 then
        AddRawUtf8(graphs, chosen[i]);
  end;
  if scopes = [] then
    problem := TXT_NO_SCOPE
  else if (reach <> REACH_ALL) and
          (graphs = nil) then
    problem := TXT_NO_REACH;
  if problem <> '' then
  begin
    ticket.Id := OAuth2RandomToken;
    ticket.Proof := OAuth2RandomToken;
    cookie := NewCookie(ticket);
    AddTicket(ticket);
    page.Ticket := ticket.Id;
    page.Proof := ticket.Proof;
    page.Problem := problem;
    Show(ConsentPage(page), HTTP_SUCCESS, aResponse, cookie);
    exit;
  end;
  url := '';
  row := TOrmGraphClient.Create;
  fChoosing.Lock;
  try
    // when it came last is kept
    known := fRows.Find(ticket.User, pending.ClientId, row);
    // two choices never have the same time: see TGraphOAuthSource
    now := UnixMSTimeUtc;
    if now <= row.GrantedAt then
      now := row.GrantedAt + 1;
    row.Owner := ticket.User;
    row.Client := pending.ClientId;
    row.Name := page.Name;
    row.Host := page.Host;
    row.Redirect := page.Redirect;
    row.Scopes := RawUtf8ArrayToCsv(GraphScopes(scopes), ' ');
    row.EveryGraph := reach = REACH_ALL;
    row.Graphs := GraphsText(graphs);
    row.GrantedAt := now;
    row.Mark := ticket.Mark;
    if fLogin.MarkOf(ticket.User) = ticket.Mark then
      url := fServer.ApproveAuthorization(ticket.Request, ticket.User,
        row.Scopes);
    // a request which is over changes nothing for the tokens of before - and
    // nobody has the code of this one until this is written
    if url <> '' then
    begin
      // a code of before may have been exchanged since it was disconnected
      if not known then
        EndTokens(ticket.User, pending.ClientId);
      fRows.Save(row);
    end;
  finally
    fChoosing.UnLock;
    row.Free;
  end;
  if url = '' then
    Tell(TXT_AGAIN_TITLE, TXT_TOO_LONG, HTTP_BADREQUEST, aResponse)
  else
    Show(EndPage(page, {allowed=}true, url), HTTP_SUCCESS, aResponse);
end;

function TGraphOAuth.AddressOf(Ctxt: THttpServerRequestAbstract): RawUtf8;
var
  said: RawUtf8;
  i: PtrInt;
begin
  result := Ctxt.RemoteIP;
  // only a proxy of this network is believed: a caller of the internet may
  // write any header
  if (fProxyHeader = '') or
     OAuth2IsPublicIP(result) then
    exit;
  FindNameValue(Ctxt.InHeaders, pointer(fProxyHeader), said);
  // the last one is what the proxy itself added
  repeat
    i := PosExChar(',', said);
    if i > 0 then
      delete(said, 1, i);
  until i = 0;
  said := TrimU(said);
  if (said <> '') and
     (length(said) <= 45) then
    result := said;
end;

function TGraphOAuth.Request(Ctxt: THttpServerRequestAbstract): cardinal;
var
  request: TOAuth2ServerRequest;
  response: TOAuth2ServerResponse;
  now: Int64;
begin
  request := OAuth2RequestFromContext(Ctxt);
  request.RemoteIP := AddressOf(Ctxt);
  now := GetTickCount64;
  if length(request.Body) > CONSENT_FORM_MAX then
    Tell(TXT_STOPPED, TXT_TOO_BIG, HTTP_PAYLOADTOOLARGE, response)
  else if request.Path = OAUTH_SIGNIN then
    SignIn(request, response)
  else if request.Path = OAUTH_DECIDE then
    Decide(request, response)
  else if ((request.Path = '/oauth/authorize') and
           not fLimit.Accept('a' + request.RemoteIP, CONSENT_PER_ADDRESS,
             now)) or
          ((request.Path = '/oauth/register') and
           not fLimit.Accept('r' + request.RemoteIP, REGISTER_PER_ADDRESS,
             now)) then
    Tell(TXT_SLOW, TXT_SLOW_MORE, HTTP_TOOMANYREQUESTS, response)
  else if not fServer.Process(request, response) then
    OAuth2JsonResponse(response, HTTP_NOTFOUND, '{"error":"not_found"}');
  // what a page was given stays in it
  FillZero(request.Body);
  result := OAuth2ResponseToContext(response, Ctxt);
end;

end.
