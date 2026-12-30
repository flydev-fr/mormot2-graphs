/// regression tests of the agents which sign in to a server of graphs
unit test.harness.graph.oauth;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.datetime,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.test,
  mormot.crypt.core,
  mormot.net.sock,
  mormot.net.client,
  mormot.ai.mcp,
  mormot.ext.oauth2,
  mormot.ext.oauth2.client,
  mormot.ext.oauth2.server,
  mormot.ext.oauth2.clients,
  harness.infra.http,
  harness.dom.client,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.app.mcp,
  harness.app.secrets,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.graph.mcp,
  harness.serv.graph.mcp.tool,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.daemon,
  harness.serv.oauth,
  harness.serv.oauth.login,
  harness.serv.oauth.page;

type
  /// passwords which nobody knows before the tests run
  TRandomSecrets = class(TInterfacedObject, ISecretStore)
  public
    Password, Key: SpiUtf8;
    constructor Create;
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// a daemon whose agents publish their documents nowhere
  TOAuthDaemon = class(TGraphDaemon)
  protected
    function NewDocuments(aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
      override;
  end;

  /// what a browser keeps and shows of the pages of a server
  TPageReader = class
  protected
    fPort, fTicket: RawUtf8;
    fCookies: TRawUtf8DynArray;
    procedure Ask(const aMethod, aPath, aHead, aForm: RawUtf8);
  public
    Status: integer;
    Html, Headers: RawUtf8;
    /// what it says of the page a form comes from
    Origin: RawUtf8;
    /// more headers of each request
    More: RawUtf8;
    constructor Create(aPort: integer);
    procedure Get(const aUrl: RawUtf8);
    /// send a form of the present page, with its hidden fields
    procedure Send(const aAction, aFields: RawUtf8);
    /// a hidden field of the present page
    function Field(const aName: RawUtf8): RawUtf8;
    /// a header of the last answer
    function Header(const aUpperName: RawUtf8): RawUtf8;
    /// what the agent gets when the browser is sent back to it
    function Query: RawUtf8;
  end;

  /// the agents which connect to a server, each for one user
  TTestGraphOAuth = class(TSynTestCase)
  protected
    fSecrets: TRandomSecrets;
    fKeep: ISecretStore;
    fHttp: IHttpPort;
    fConfig: TGraphDaemonConfig;
    fDaemon: TOAuthDaemon;
    fText: RawUtf8;
    fAhead: TUnixTime;
    procedure Open(const aDatabase: RawUtf8 = '';
      aRegistration: boolean = false);
    procedure Close;
    function Later: TUnixTime;
    function Password: RawUtf8;
    /// an agent which is not connected yet
    function NewClient(const aScope: RawUtf8;
      const aClientId: RawUtf8 = ''): TOAuth2Client;
    /// an agent sends its user to the server, who signs in there
    procedure SignIn(aPage: TPageReader; const aUrl, aUser: RawUtf8);
    /// all of it, as aUser who gives aGiven - e.g. 'scope=graph%3Aread&reach=all'
    function Connect(aClient: TOAuth2Client; const aUser,
      aGiven: RawUtf8): TOAuth2TokenResponse;
    /// call a tool with a token: '' if it answered, or why it did not
    function Call(const aToken, aTool, aArgs: RawUtf8): RawUtf8;
  published
    procedure Passwords;
    procedure Pages;
    procedure Settings;
    procedure Metadata;
    procedure Flow;
    procedure Forms;
    procedure Rights;
    procedure Users;
    procedure Registration;
    procedure Restart;
  end;


implementation

const
  EDITORS = 18941;
  AGENTS = 18942;
  SERVER = 'http://127.0.0.1:18942';
  RESOURCE = SERVER + '/mcp';
  AGENT = 'https://agent.example.org/client.json';
  OTHER = 'https://other.example.org/client.json';
  ELSEWHERE = 'https://elsewhere.example.org/client.json';
  BACK = 'http://127.0.0.1:33418/callback';
  READ_ALL = 'scope=graph%3Aread&reach=all';


type
  /// publishes the documents of the agents of these tests
  // - what a real daemon reads goes through the checks of the library: https,
  // a public address, a valid certificate
  TFakeDocuments = class(TOAuth2SafeHttps)
  public
    function Get(const Host, Target: RawUtf8): TOAuth2HttpsResponse; override;
  end;

function TFakeDocuments.Get(const Host, Target: RawUtf8): TOAuth2HttpsResponse;
var
  name, back: RawUtf8;
begin
  result.Status := 404;
  result.Body := '';
  result.Headers := '';
  result.Failure := ohfNone;
  name := '<b>Agent</b> "one"';
  back := 'http://127.0.0.1/callback';
  if Host = 'other.example.org' then
    name := 'Other'
  else if Host = 'elsewhere.example.org' then
    back := 'https://elsewhere.example.org/back'
  else if Host <> 'agent.example.org' then
    exit;
  result.Status := 200;
  result.Body := FormatUtf8('{"client_id":"https://%%","client_name":%,' +
    '"redirect_uris":["%"],"token_endpoint_auth_method":"none"}', [Host,
    Target, QuotedStrJson(name), back]);
end;


{ TRandomSecrets }

constructor TRandomSecrets.Create;
begin
  inherited Create;
  Password := TAesPrng.Main.FillRandomHex(16);
  Key := TAesPrng.Main.FillRandomHex(16);
end;

function TRandomSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
begin
  if aHosts <> nil then
    aHosts^ := '';
  result := true;
  if aName = 'USER_PW' then
    aValue := Password
  else if aName = 'SECRETS_KEY' then
    aValue := Key
  else if aName = 'SECRETS_KEY2' then
    aValue := Key + 'x'
  else
    result := false;
end;


{ TOAuthDaemon }

function TOAuthDaemon.NewDocuments(
  aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
begin
  result := TOAuth2ClientDocuments.Create(aConfig.McpClientHosts,
    TFakeDocuments.Create);
end;


{ TPageReader }

constructor TPageReader.Create(aPort: integer);
begin
  inherited Create;
  fPort := ToUtf8(aPort);
  Origin := SERVER;
end;

procedure TPageReader.Ask(const aMethod, aPath, aHead, aForm: RawUtf8);
var
  http: THttpClientSocket;
  head, one: RawUtf8;
  i, p: PtrInt;
  kept: boolean;
begin
  head := aHead;
  if fCookies <> nil then
    head := head + 'Cookie: ' + RawUtf8ArrayToCsv(fCookies, '; ') + #13#10;
  head := head + More;
  http := THttpClientSocket.Open('127.0.0.1', fPort);
  try
    Status := http.Request(aPath, aMethod, 0, head, aForm,
      'application/x-www-form-urlencoded');
    Html := http.Content;
    Headers := http.Headers;
  finally
    http.Free;
  end;
  one := Header('SET-COOKIE:');
  if one = '' then
    exit;
  one := copy(one, 1, PosExChar(';', one) - 1);
  p := PosExChar('=', one);
  kept := false;
  for i := 0 to high(fCookies) do
    if copy(fCookies[i], 1, p) = copy(one, 1, p) then
    begin
      fCookies[i] := one;
      kept := true;
    end;
  if not kept then
    AddRawUtf8(fCookies, one);
end;

procedure TPageReader.Get(const aUrl: RawUtf8);
begin
  Ask('GET', copy(aUrl, length(SERVER) + 1, maxInt), '', '');
end;

procedure TPageReader.Send(const aAction, aFields: RawUtf8);
var
  head, form: RawUtf8;
begin
  head := '';
  if Origin <> '' then
    head := 'Origin: ' + Origin + #13#10;
  form := OAuth2Form([FIELD_TICKET, Field(FIELD_TICKET),
    FIELD_PROOF, Field(FIELD_PROOF)]);
  Ask('POST', aAction, head, form + '&' + aFields);
end;

function TPageReader.Field(const aName: RawUtf8): RawUtf8;
var
  i: PtrInt;
  before: RawUtf8;
begin
  result := '';
  before := 'name="' + aName + '" value="';
  i := PosEx(before, Html);
  if i = 0 then
    exit;
  inc(i, length(before));
  result := copy(Html, i, PosEx('"', Html, i) - i);
end;

function TPageReader.Header(const aUpperName: RawUtf8): RawUtf8;
begin
  result := '';
  FindNameValue(Headers, pointer(aUpperName), result);
  result := TrimU(result);
end;

function TPageReader.Query: RawUtf8;
var
  url: RawUtf8;
begin
  result := '';
  url := Header('LOCATION:');
  if (Status = HTTP_FOUND) and
     StartWithExact(url, BACK + '?') then
    result := copy(url, length(BACK) + 2, maxInt);
end;


{ TTestGraphOAuth }

function TTestGraphOAuth.Password: RawUtf8;
begin
  result := fSecrets.Password;
end;

procedure TTestGraphOAuth.Open(const aDatabase: RawUtf8;
  aRegistration: boolean);
var
  real: THttpPort;
begin
  fSecrets := TRandomSecrets.Create;
  fKeep := fSecrets;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  fHttp := real;
  fConfig := TGraphDaemonConfig.Create;
  fConfig.Database := aDatabase;
  fConfig.Port := EDITORS;
  fConfig.User := 'adam';
  fConfig.PasswordEnv := 'USER_PW';
  fConfig.Users := _JsonFast('[' +
    '{"Name":"edith","PasswordEnv":"USER_PW","Role":"editor"},' +
    '{"Name":"omar","PasswordEnv":"USER_PW","Role":"operator"},' +
    '{"Name":"vera","PasswordEnv":"USER_PW","Role":"viewer"}]');
  fConfig.SecretsKeyEnv := 'SECRETS_KEY';
  fConfig.McpPort := AGENTS;
  fConfig.McpPublicUrl := SERVER + '/';
  fConfig.McpScopes := 'graph:read,graph:write,graph:run';
  fConfig.McpRegistration := aRegistration;
  fConfig.McpProxyHeader := 'X-Real-IP';
  fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath, fKeep);
end;

procedure TTestGraphOAuth.Close;
begin
  FreeAndNil(fDaemon);
  FreeAndNil(fConfig);
  fHttp := nil;
  fKeep := nil;
  fSecrets := nil;
end;

function TTestGraphOAuth.Later: TUnixTime;
begin
  result := UnixTimeUtc + fAhead;
end;

function TTestGraphOAuth.NewClient(const aScope,
  aClientId: RawUtf8): TOAuth2Client;
var
  config: TOAuth2ClientConfig;
begin
  Finalize(config);
  FillCharFast(config, SizeOf(config), 0);
  config.ClientId := aClientId;
  if aClientId = '' then
    config.ClientId := AGENT;
  config.Issuer := SERVER;
  config.RedirectUri := BACK;
  config.Resource := RESOURCE;
  config.Scope := aScope;
  result := TOAuth2Client.Create(config);
  result.Discover;
end;

procedure TTestGraphOAuth.SignIn(aPage: TPageReader; const aUrl,
  aUser: RawUtf8);
begin
  aPage.Get(aUrl);
  CheckEqual(aPage.Status, HTTP_SUCCESS, 'the page of the sign-in');
  aPage.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, aUser, FIELD_PASSWORD,
    Password]));
end;

function TTestGraphOAuth.Connect(aClient: TOAuth2Client; const aUser,
  aGiven: RawUtf8): TOAuth2TokenResponse;
var
  page: TPageReader;
  asked: TOAuth2Authorization;
begin
  page := TPageReader.Create(AGENTS);
  try
    asked := aClient.BeginAuthorization;
    SignIn(page, asked.Url, aUser);
    CheckEqual(page.Status, HTTP_SUCCESS, 'signed in');
    page.Send(OAUTH_DECIDE, 'decision=allow&' + aGiven);
    Check(page.Query <> '', 'sent back');
    result := aClient.CompleteAuthorization(asked, page.Query);
  finally
    page.Free;
  end;
end;

function TTestGraphOAuth.Call(const aToken, aTool, aArgs: RawUtf8): RawUtf8;
var
  agent: TMcpClient;
  line: SpiUtf8;
  answer: variant;
begin
  result := '';
  fText := '';
  line := '';
  if aToken <> '' then
    line := 'Authorization: Bearer ' + aToken;
  agent := TMcpClient.Create(fHttp, RESOURCE, line, MCP_MODERN);
  try
    try
      agent.Open;
      answer := agent.Call(aTool, _JsonFast(aArgs));
      fText := McpText(answer);
      if _Safe(answer)^.B['isError'] then
        result := fText;
    except
      on E: Exception do
        result := StringToUtf8(E.Message);
    end;
  finally
    agent.Free;
  end;
end;

procedure TTestGraphOAuth.Passwords;
var
  users: TGraphUserDynArray;
  login: TGraphLogin;
  secret, name, hash: RawUtf8;
  role: TGraphRole;
  i: integer;
begin
  secret := TAesPrng.Main.FillRandomHex(10);
  hash := GraphPasswordHash('Edith', secret);
  Check(GraphPasswordIs(hash, 'Edith', secret));
  Check(not GraphPasswordIs(hash, 'Edith', secret + ' '));
  Check(not GraphPasswordIs(hash, 'Edith', ''));
  Check(not GraphPasswordIs(hash, 'edith', secret), 'made for this name');
  Check(not GraphPasswordIs('', 'Edith', secret));
  Check(not GraphPasswordIs('#', 'Edith', secret));
  Check(not GraphPasswordIs(copy(hash, 2, 200), 'Edith', secret));
  SetLength(users, 2);
  users[0].Name := 'Edith';
  users[0].Hash := hash;
  users[0].Role := grEditor;
  users[1].Name := 'vera';
  users[1].Password := secret;
  users[1].Role := grViewer;
  login := TGraphLogin.Create(users);
  try
    Check(login.Check('edith', secret, '1.1.1.1', name) = glAccepted);
    CheckEqual(name, 'Edith', 'as the server knows it');
    Check(login.Check('vera', secret, '1.1.1.1', name) = glAccepted);
    Check(login.Check('nobody', secret, '1.1.1.1', name) = glRefused);
    CheckEqual(name, '');
    Check(login.Check('', secret, '1.1.1.1', name) = glRefused);
    Check(login.RoleOf('EDITH', role) and (role = grEditor));
    Check(not login.RoleOf('nobody', role));
    Check(not login.RoleOf('', role));
    // one address is slowed down, whoever it says it is
    for i := 1 to LOGIN_PER_ADDRESS do
      Check(login.Check('user' + ToUtf8(i), '', '2.2.2.2', name) = glRefused);
    Check(login.Check('vera', secret, '2.2.2.2', name) = glTooMany);
    // a name is locked after several failures, from any address, and what is
    // said does not tell it
    i := 0;
    repeat
      inc(i);
      if login.Check('vera', 'wrong', '3.3.3.' + ToUtf8(i), name) <>
           glRefused then
        break;
    until i > LOGIN_PER_NAME;
    Check(i <= LOGIN_PER_NAME, 'slowed down by its name');
    // those who left are not there any more, and the lock stays
    SetLength(users, 1);
    login.SetUsers(users);
    Check(not login.RoleOf('vera', role));
    users := nil;
    try
      login.SetUsers(users);
      Check(false, 'nobody');
    except
      on EGraphRemote do
        ;
    end;
    Check(login.RoleOf('edith', role), 'nothing was changed');
  finally
    login.Free;
  end;
end;

procedure TTestGraphOAuth.Pages;
var
  page: TConsentPage;
  html, head: RawUtf8;
begin
  page.Ticket := 'the-ticket';
  page.Proof := 'the-proof';
  page.Name := '<script>alert(1)</script>';
  page.Host := 'agent.example.org';
  page.Redirect := '127.0.0.1';
  page.Scopes := [gsRead, gsWrite];
  page.User := 'a"b';
  page.Role := 'viewer';
  page.RoleScopes := [gsRead];
  AddRawUtf8(page.Graphs, '"><img src=x>');
  page.Again := false;
  page.Problem := '<i>';
  html := SignInPage(page) + ConsentPage(page) + MessagePage('<u>', '<s>');
  Check(PosEx('<script', html) = 0);
  Check(PosEx('<img', html) = 0);
  Check(PosEx('<i>', html) = 0);
  Check(PosEx('<u>', html) = 0);
  Check(PosEx('<s>', html) = 0);
  Check(PosEx('&lt;script&gt;', html) > 0);
  Check(PosEx('agent.example.org', html) > 0);
  // nothing is loaded
  Check(PosEx('src=', StringReplaceAll(html, 'src=x', '')) = 0);
  Check(PosEx('http', html) = 0);
  html := ConsentPage(page);
  // only what reads is checked beforehand, and only what was asked is there
  Check(PosEx('value="graph:read" checked', html) > 0);
  Check(PosEx('value="graph:write">', html) > 0);
  CheckEqual(PosEx('graph:run', html), 0);
  CheckEqual(PosEx('graph:activate', html), 0);
  Check(PosEx('Your role on this server does not allow it', html) > 0);
  Check(PosEx('already connected', html) = 0);
  head := PageHeaders('http://127.0.0.1:33418');
  Check(PosEx('form-action ''self'' http://127.0.0.1:33418;', head) > 0);
  Check(PosEx('default-src ''none''', head) > 0);
  Check(PosEx('frame-ancestors ''none''', head) > 0);
  Check(PosEx('X-Frame-Options: DENY', head) > 0);
  Check(PosEx('no-store', head) > 0);
  // an address can not add a rule
  head := PageHeaders('https://a.org; script-src *');
  Check(PosEx('script-src', head) = 0);
  Check(PosEx('form-action ''self'';', head) > 0);
  CheckEqual(OriginOf('https://a.org:8443/x/y'), 'https://a.org:8443');
  CheckEqual(OriginOf('https://a.org'), 'https://a.org');
  CheckEqual(OriginOf('a.org/x'), '');
end;

procedure TTestGraphOAuth.Settings;

  function Fails: boolean;
  begin
    result := false;
    try
      FreeAndNil(fDaemon);
      fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath,
        fKeep);
    except
      on ESynException do
        result := true;
    end;
  end;

  function Address(const aUrl: RawUtf8): RawUtf8;
  begin
    try
      result := GraphPublicUrl(aUrl);
    except
      on EGraphOAuth do
        result := '';
    end;
  end;

var
  service: IGraphService;
begin
  CheckEqual(Address('https://Graphs.example.org/'),
    'https://graphs.example.org');
  CheckEqual(Address('https://graphs.example.org:8443'),
    'https://graphs.example.org:8443');
  CheckEqual(Address('http://127.0.0.1:1234'), 'http://127.0.0.1:1234');
  CheckEqual(Address('http://graphs.example.org'), '', 'no TLS');
  CheckEqual(Address('https://graphs.example.org/graphs'), '', 'a path');
  CheckEqual(Address('https://graphs.example.org?a=1'), '');
  CheckEqual(Address('https://me@graphs.example.org'), '');
  CheckEqual(Address('graphs.example.org'), '');
  CheckEqual(Address(''), '');
  Open;
  try
    service := fDaemon.Service;
    CheckEqual(service.AgentAddress, RESOURCE);
    service := nil;
    fConfig.McpTokenFile := 'one.token';
    Check(Fails, 'two ways to be known');
    Check(not FileExists(Executable.ProgramFilePath + 'one.token'));
    fConfig.McpTokenFile := '';
    fConfig.McpPublicUrl := 'http://graphs.example.org';
    Check(Fails, 'no TLS');
    fConfig.McpPublicUrl := SERVER;
    fConfig.McpScopes := 'graph:activate';
    Check(Fails, 'only a user activates');
    fConfig.McpScopes := 'graph:read';
    fConfig.McpRedirects := TRawUtf8DynArrayFrom(['http://example.org/x']);
    Check(Fails, 'not a place to send a user to');
    fConfig.McpRedirects := nil;
    fConfig.User := 'local';
    Check(Fails, 'the name of who does not sign in');
    fConfig.User := 'adam';
    // its users are there without any editor
    fConfig.Port := 0;
    Check(not Fails);
    fConfig.PasswordEnv := 'NOT_SET';
    Check(Fails, 'nobody could sign in');
    fConfig.PasswordEnv := 'USER_PW';
    // another address of this computer, which needs that the agents sign in
    fConfig.McpListen := '127.0.0.2';
    Check(not Fails, 'listened to');
    CheckEqual(fDaemon.Mcp.Url, 'http://127.0.0.2:18942/mcp');
    fConfig.McpPublicUrl := '';
    Check(Fails, 'nobody signs in');
    // without the setting, nothing asks nor offers anything
    fConfig.McpListen := '127.0.0.1';
    Check(not Fails);
    Check(fDaemon.OAuth = nil);
    CheckEqual(fDaemon.Service.AgentAddress, '');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 0);
    Check(not fDaemon.Service.DisconnectAgent('adam', AGENT));
    Check(not fDaemon.Service.LimitAgent('adam', AGENT, true, nil));
    CheckEqual(Call('', 'list_graphs', '{}'), '', 'no token is needed');
  finally
    Close;
  end;
end;

procedure TTestGraphOAuth.Metadata;
var
  page: TPageReader;
  doc: variant;
begin
  Open;
  page := TPageReader.Create(AGENTS);
  try
    // an agent which has no token learns where it is said who gives them
    page.Ask('POST', '/mcp', '', '');
    CheckEqual(page.Status, HTTP_UNAUTHORIZED);
    Check(PosEx('resource_metadata="' + SERVER +
      '/.well-known/oauth-protected-resource/mcp"',
      page.Header('WWW-AUTHENTICATE:')) > 0);
    page.Ask('GET', '/mcp', '', '');
    CheckEqual(page.Status, HTTP_UNAUTHORIZED);
    // RFC 9728, at its place for this resource and at the root
    page.Get(SERVER + '/.well-known/oauth-protected-resource');
    CheckEqual(page.Status, HTTP_SUCCESS);
    page.Get(SERVER + '/.well-known/oauth-protected-resource/mcp');
    CheckEqual(page.Status, HTTP_SUCCESS);
    doc := _JsonFast(page.Html);
    CheckEqual(_Safe(doc)^.U['resource'], RESOURCE);
    CheckEqual(VariantSaveJson(_Safe(doc)^.Value['authorization_servers']),
      '["' + SERVER + '"]');
    CheckEqual(VariantSaveJson(_Safe(doc)^.Value['scopes_supported']),
      '["graph:read","graph:write","graph:run"]');
    // RFC 8414
    page.Get(SERVER + '/.well-known/oauth-authorization-server');
    CheckEqual(page.Status, HTTP_SUCCESS);
    doc := _JsonFast(page.Html);
    CheckEqual(_Safe(doc)^.U['issuer'], SERVER);
    CheckEqual(_Safe(doc)^.U['authorization_endpoint'],
      SERVER + '/oauth/authorize');
    CheckEqual(_Safe(doc)^.U['token_endpoint'], SERVER + '/oauth/token');
    CheckEqual(_Safe(doc)^.U['revocation_endpoint'], SERVER + '/oauth/revoke');
    CheckEqual(VariantSaveJson(
      _Safe(doc)^.Value['code_challenge_methods_supported']), '["S256"]');
    Check(_Safe(doc)^.B['client_id_metadata_document_supported']);
    Check(_Safe(doc)^.B['authorization_response_iss_parameter_supported']);
    CheckEqual(_Safe(doc)^.U['registration_endpoint'], '', 'not offered');
    // what is not there
    page.Get(SERVER + '/.well-known/openid-configuration');
    CheckEqual(page.Status, HTTP_NOTFOUND);
    page.Get(SERVER + '/');
    CheckEqual(page.Status, HTTP_NOTFOUND);
    page.Ask('POST', '/oauth/register', '', '');
    CheckEqual(page.Status, HTTP_NOTFOUND);
    page.Get(SERVER + OAUTH_SIGNIN);
    CheckEqual(page.Status, HTTP_NOTALLOWED);
  finally
    page.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Flow;
var
  client: TOAuth2Client;
  t1, t2: TOAuth2TokenResponse;
  editor: TGraphClient;
  list, version: variant;
  why: RawUtf8;
  one: PDocVariantData;
begin
  Open;
  client := nil;
  editor := nil;
  try
    editor := TGraphClient.Create('127.0.0.1', EDITORS, 'edith', Password);
    CheckEqual(editor.Service.AgentAddress, RESOURCE);
    CheckEqual(_Safe(editor.Service.Agents)^.Count, 0);
    editor.Service.Save('mine', _JsonFast(
      '{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]}'));
    editor.Service.Save('kept', editor.Service.Load('mine'));
    client := NewClient('graph:read graph:write graph:run');
    // asked for three rights, given two, for one graph
    t1 := Connect(client, 'edith', 'scope=graph%3Aread&scope=graph%3Awrite&' +
      'scope=graph%3Aactivate&reach=chosen&graph=mine&graph=unknown');
    CheckEqual(t1.Scope, 'graph:read graph:write');
    CheckEqual(Call(t1.AccessToken, 'list_graphs', '{}'), '');
    Check(PosEx('"mine"', fText) > 0);
    Check(PosEx('"kept"', fText) = 0, 'not chosen');
    CheckEqual(Call(t1.AccessToken, 'get_graph', '{"name":"mine"}'), '');
    // what was not chosen is as unknown as what is not there
    why := Call(t1.AccessToken, 'get_graph', '{"name":"kept"}');
    CheckEqual(StringReplaceAll(why, 'kept', 'none'),
      Call(t1.AccessToken, 'get_graph', '{"name":"none"}'));
    Check(why <> '');
    // a tool out of the rights which were given
    Check(Call(t1.AccessToken, 'run_graph', '{"name":"mine"}') <> '');
    Check(fText = '', 'refused by the protocol');
    // what is written has its user and its agent
    CheckEqual(Call(t1.AccessToken, 'save_graph', '{"name":"mine","graph":' +
      '{"nodes":[{"id":"t2","kind":"trigger.manual"}],"links":[]},' +
      '"base":1}'), '');
    version := editor.Service.Versions('mine', 1);
    one := _Safe(_Safe(version)^.Values[0]);
    CheckEqual(one^.U['author'], 'edith');
    // never what it says of itself at each call: its document, and its host
    CheckEqual(one^.U['origin'], 'mcp:bAgent/b one - agent.example.org');
    Check(not one^.B['approved']);
    // and nothing out of the graphs which were chosen, there or not
    why := Call(t1.AccessToken, 'save_graph', '{"name":"kept","graph":' +
      '{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]},"base":1}');
    CheckEqual(StringReplaceAll(why, 'kept', 'none'), Call(t1.AccessToken,
      'save_graph', '{"name":"none","graph":{"nodes":[{"id":"t","kind":' +
      '"trigger.manual"}],"links":[]},"base":1}'), 'as if it was not there');
    Check(why <> '');
    why := Call(t1.AccessToken, 'save_graph', '{"name":"new","graph":' +
      '{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]},' +
      '"base":0}');
    Check(PosEx('Unknown graph [new]', why) > 0, why);
    // the user sees it
    list := editor.Service.Agents;
    CheckEqual(_Safe(list)^.Count, 1);
    one := _Safe(_Safe(list)^.Values[0]);
    CheckEqual(one^.U['user'], 'edith');
    CheckEqual(one^.U['client'], AGENT);
    CheckEqual(one^.U['name'], '<b>Agent</b> "one"');
    CheckEqual(one^.U['host'], 'agent.example.org');
    CheckEqual(one^.U['redirect'], '127.0.0.1');
    CheckEqual(VariantSaveJson(one^.Value['scopes']),
      '["graph:read","graph:write"]');
    Check(not one^.B['everyGraph']);
    CheckEqual(VariantSaveJson(one^.Value['graphs']), '["mine"]');
    Check(abs(UnixMSTimeUtc - one^.I['grantedAt']) < 60000);
    Check(one^.I['usedAt'] >= one^.I['grantedAt']);
    // and chooses again, for the tokens which are already given
    Check(editor.Service.LimitAgent('', AGENT, false,
      TRawUtf8DynArrayFrom(['kept'])));
    CheckEqual(Call(t1.AccessToken, 'get_graph', '{"name":"kept"}'), '');
    Check(Call(t1.AccessToken, 'get_graph', '{"name":"mine"}') <> '');
    Check(editor.Service.LimitAgent('edith', AGENT, true, nil));
    CheckEqual(Call(t1.AccessToken, 'get_graph', '{"name":"mine"}'), '');
    try
      editor.Service.LimitAgent('', AGENT, false, nil);
      Check(false, 'no graph');
    except
      on EGraph do
        ;
    end;
    // a refresh gives other tokens with the same rights
    t2 := client.Refresh(t1.RefreshToken);
    Check(t2.RefreshToken <> t1.RefreshToken, 'rotated');
    CheckEqual(Call(t2.AccessToken, 'list_graphs', '{}'), '');
    // an old access token is over
    fAhead := 3700;
    fDaemon.OAuth.ResourceServer.Clock := Later;
    Check(Call(t2.AccessToken, 'list_graphs', '{}') <> '', 'expired');
    fAhead := 0;
    CheckEqual(Call(t2.AccessToken, 'list_graphs', '{}'), '');
    fDaemon.OAuth.ResourceServer.Clock := nil;
    // another consent of the same agent replaces what the first one gave
    t1 := Connect(client, 'edith', READ_ALL);
    CheckEqual(Call(t2.AccessToken, 'list_graphs', '{}'), '');
    Check(Call(t2.AccessToken, 'save_graph', '{"name":"n","graph":{"nodes":' +
      '[],"links":[]},"base":0}') <> '', 'its old token too');
    CheckEqual(_Safe(editor.Service.Agents)^.Count, 1);
    // disconnected: all its tokens are over, at once
    Check(editor.Service.DisconnectAgent('', AGENT));
    Check(not editor.Service.DisconnectAgent('', AGENT), 'only once');
    Check(Call(t1.AccessToken, 'list_graphs', '{}') <> '', 'over');
    Check(Call(t2.AccessToken, 'list_graphs', '{}') <> '', 'over');
    CheckEqual(_Safe(editor.Service.Agents)^.Count, 0);
    try
      client.Refresh(t1.RefreshToken);
      Check(false, 'no other token');
    except
      on E: EOAuth2 do
        Check(E.Error = oeInvalidGrant);
    end;
    // the agent may also leave by itself
    t1 := Connect(client, 'edith', READ_ALL);
    CheckEqual(_Safe(editor.Service.Agents)^.Count, 1);
    client.Revoke(t1.RefreshToken);
    Check(Call(t1.AccessToken, 'list_graphs', '{}') <> '', 'left');
    CheckEqual(_Safe(editor.Service.Agents)^.Count, 0);
    // no token, and one of nobody
    Check(Call('', 'list_graphs', '{}') <> '');
    Check(Call('abc.def.ghi', 'list_graphs', '{}') <> '');
  finally
    editor.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Forms;
var
  client: TOAuth2Client;
  page, other: TPageReader;
  asked: TOAuth2Authorization;
  proof, ticket, url: RawUtf8;
  config: TOAuth2ClientConfig;
  code: TOAuth2TokenResponse;
begin
  Open;
  client := NewClient('graph:read graph:write');
  page := TPageReader.Create(AGENTS);
  other := TPageReader.Create(AGENTS);
  try
    // the page says who asks, and keeps nothing in the browser but a cookie
    asked := client.BeginAuthorization;
    page.Get(asked.Url);
    CheckEqual(page.Status, HTTP_SUCCESS);
    Check(PosEx('agent.example.org', page.Html) > 0);
    Check(PosEx('&lt;b&gt;Agent', page.Html) > 0);
    Check(PosEx('HttpOnly', page.Header('SET-COOKIE:')) > 0);
    Check(PosEx('SameSite=Strict', page.Header('SET-COOKIE:')) > 0);
    Check(PosEx('no-store', page.Header('CACHE-CONTROL:')) > 0);
    Check(PosEx('frame-ancestors ''none''',
      page.Header('CONTENT-SECURITY-POLICY:')) > 0);
    // a wrong password, then the right one, and never written back
    page.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, 'edith', FIELD_PASSWORD,
      'not-this-one']));
    CheckEqual(page.Status, HTTP_FORBIDDEN);
    Check(PosEx('not-this-one', page.Html + page.Headers) = 0);
    Check(PosEx('not accepted', page.Html) > 0);
    page.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, 'edith', FIELD_PASSWORD,
      Password]));
    CheckEqual(page.Status, HTTP_SUCCESS);
    Check(PosEx(Password, page.Html + page.Headers) = 0);
    Check(PosEx('<strong>edith</strong>', page.Html) > 0);
    // nothing is chosen: asked again
    page.Send(OAUTH_DECIDE, 'decision=allow&reach=all');
    CheckEqual(page.Status, HTTP_SUCCESS);
    Check(PosEx('at least one thing', page.Html) > 0);
    page.Send(OAUTH_DECIDE, 'decision=allow&scope=graph%3Aread');
    Check(PosEx('check at least one.', page.Html) > 0);
    // an answer is given once
    proof := page.Field(FIELD_PROOF);
    ticket := page.Field(FIELD_TICKET);
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    Check(page.Query <> '');
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL + '&' +
      OAuth2Form([FIELD_TICKET, ticket, FIELD_PROOF, proof]));
    CheckEqual(page.Status, HTTP_BADREQUEST);
    // nobody signed in
    page.Get(client.BeginAuthorization.Url);
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    CheckEqual(page.Status, HTTP_FORBIDDEN);
    CheckEqual(page.Query, '');
    // another site, or a page which says nothing of where it is from
    asked := client.BeginAuthorization;
    page.Get(asked.Url);
    page.Origin := 'https://evil.example.org';
    page.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, 'edith', FIELD_PASSWORD,
      Password]));
    CheckEqual(page.Status, HTTP_FORBIDDEN);
    page.Origin := '';
    page.Get(asked.Url);
    page.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, 'edith', FIELD_PASSWORD,
      Password]));
    CheckEqual(page.Status, HTTP_FORBIDDEN);
    page.Origin := SERVER;
    page.More := 'Sec-Fetch-Site: cross-site'#13#10;
    page.Get(asked.Url);
    page.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, 'edith', FIELD_PASSWORD,
      Password]));
    CheckEqual(page.Status, HTTP_FORBIDDEN);
    page.More := '';
    // the page of another browser: its form without its cookie
    SignIn(page, asked.Url, 'edith');
    CheckEqual(page.Status, HTTP_SUCCESS);
    other.Html := page.Html;
    other.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    CheckEqual(other.Status, HTTP_BADREQUEST);
    // refused by its user
    SignIn(page, asked.Url, 'edith');
    page.Send(OAUTH_DECIDE, 'decision=deny');
    CheckEqual(OAuth2FormValue(page.Query, 'error'), 'access_denied');
    CheckEqual(OAuth2FormValue(page.Query, 'iss'), SERVER);
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 0);
    // more than what the server gives, or another resource
    page.Get(client.BeginAuthorization('graph:activate').Url);
    CheckEqual(OAuth2FormValue(page.Query, 'error'), 'invalid_scope');
    config := client.Config;
    config.Resource := 'https://other.example.org/mcp';
    FreeAndNil(client);
    client := TOAuth2Client.Create(config);
    client.Discover;
    page.Get(client.BeginAuthorization.Url);
    CheckEqual(OAuth2FormValue(page.Query, 'error'), 'invalid_target');
    // a code is not exchanged for another resource either
    config.Resource := RESOURCE;
    FreeAndNil(client);
    client := TOAuth2Client.Create(config);
    client.Discover;
    asked := client.BeginAuthorization;
    SignIn(page, asked.Url, 'edith');
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    url := page.Query;
    config.Resource := 'https://other.example.org/mcp';
    FreeAndNil(client);
    client := TOAuth2Client.Create(config);
    client.Discover;
    try
      code := client.CompleteAuthorization(asked, url);
      Check(false, 'another resource');
    except
      on E: EOAuth2 do
        Check(E.Error in [oeInvalidTarget, oeInvalidGrant]);
    end;
    // an agent which sends its user to an address nobody allowed
    config.Resource := RESOURCE;
    config.ClientId := ELSEWHERE;
    config.RedirectUri := 'https://elsewhere.example.org/back';
    FreeAndNil(client);
    client := TOAuth2Client.Create(config);
    client.Discover;
    page.Get(client.BeginAuthorization.Url);
    CheckEqual(page.Status, HTTP_BADREQUEST);
    CheckEqual(page.Header('LOCATION:'), '');
    // one which is published nowhere
    config.ClientId := 'https://nowhere.example.org/client.json';
    config.RedirectUri := BACK;
    FreeAndNil(client);
    client := TOAuth2Client.Create(config);
    client.Discover;
    page.Get(client.BeginAuthorization.Url);
    Check(page.Status >= 400);
  finally
    other.Free;
    page.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Rights;
const
  NEW_GRAPH = '{"name":"%","graph":{"nodes":[%],"links":[]},"base":%}';
  ALL_RIGHTS = 'scope=graph%3Aread&scope=graph%3Awrite&scope=graph%3Arun&';
var
  client, second: TOAuth2Client;
  viewer, operator_, admin, omar: TOAuth2TokenResponse;
  gate: IGraphService;
  vera, adam: TGraphClient;
  why: RawUtf8;

  function Save(const aToken, aName, aNodes: RawUtf8; aBase: integer): RawUtf8;
  begin
    result := Call(aToken, 'save_graph', FormatUtf8(NEW_GRAPH, [aName, aNodes,
      aBase]));
  end;

begin
  Open;
  client := NewClient('graph:read graph:write graph:run');
  second := NewClient('graph:read', OTHER);
  vera := TGraphClient.Create('127.0.0.1', EDITORS, 'vera', Password);
  adam := TGraphClient.Create('127.0.0.1', EDITORS, 'adam', Password);
  try
    adam.Service.Save('common', _JsonFast(
      '{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]}'));
    adam.Service.Save('secret', adam.Service.Load('common'));
    adam.Service.Share('secret', false);
    adam.Service.LetAgentsRun('common', true);
    // a viewer who gives everything gives what a viewer may do
    viewer := Connect(client, 'vera', ALL_RIGHTS + 'reach=all');
    CheckEqual(viewer.Scope, 'graph:read graph:write graph:run');
    CheckEqual(Call(viewer.AccessToken, 'get_graph', '{"name":"common"}'), '');
    Check(Call(viewer.AccessToken, 'get_graph', '{"name":"secret"}') <> '');
    why := Save(viewer.AccessToken, 'hers',
      '{"id":"t","kind":"trigger.manual"}', 0);
    Check(PosEx('The role of this user', why) > 0, why);
    why := Call(viewer.AccessToken, 'run_graph', '{"name":"common"}');
    Check(PosEx('The role of this user', why) > 0, why);
    // an operator starts, and writes nothing
    omar := Connect(client, 'omar', ALL_RIGHTS + 'reach=all');
    CheckEqual(Call(omar.AccessToken, 'run_graph', '{"name":"common"}'), '');
    why := Save(omar.AccessToken, 'his', '{"id":"t","kind":"trigger.manual"}',
      0);
    Check(PosEx('The role of this user', why) > 0, why);
    why := Call(omar.AccessToken, 'run_graph', '{"name":"common","draft":true}');
    Check(PosEx('The role of this user', why) > 0, why);
    // an administrator too only gives what it chose
    admin := Connect(client, 'adam', ALL_RIGHTS + 'reach=chosen&graph=common');
    CheckEqual(Call(admin.AccessToken, 'list_graphs', '{}'), '');
    Check(PosEx('"secret"', fText) = 0);
    Check(Call(admin.AccessToken, 'get_graph', '{"name":"secret"}') <> '');
    adam.Service.Start('secret', _ObjFast([]), 0);
    CheckEqual(Call(admin.AccessToken, 'list_runs', '{"graph":"common"}'), '');
    Check(PosEx('"omar"', fText) > 0, 'the run of the operator');
    Check(Call(admin.AccessToken, 'list_runs', '{"graph":"secret"}') <> '');
    Check(Call(admin.AccessToken, 'get_run', FormatUtf8('{"run":%}',
      [_Safe(_Safe(adam.Service.Runs('secret', 1))^.Values[0])^.I['id']]))
      <> '', 'nor its runs');
    why := Save(admin.AccessToken, 'common', '{"id":"g","kind":"graph.run",' +
      '"params":{"graph":"secret"}}', 1);
    Check(PosEx('calls an unknown graph [secret]', why) > 0, why);
    // each user sees its agents, and an administrator all of them
    operator_ := Connect(second, 'vera', READ_ALL);
    CheckEqual(_Safe(vera.Service.Agents)^.Count, 2);
    CheckEqual(_Safe(adam.Service.Agents)^.Count, 4);
    try
      vera.Service.DisconnectAgent('adam', AGENT);
      Check(false, 'not hers');
    except
      on EGraph do
        ;
    end;
    CheckEqual(Call(admin.AccessToken, 'list_graphs', '{}'), '');
    // one agent of one user, and nothing else
    Check(vera.Service.DisconnectAgent('', AGENT));
    Check(Call(viewer.AccessToken, 'list_graphs', '{}') <> '');
    CheckEqual(Call(operator_.AccessToken, 'list_graphs', '{}'), '');
    CheckEqual(Call(omar.AccessToken, 'list_graphs', '{}'), '');
    Check(adam.Service.DisconnectAgent('vera', OTHER));
    Check(Call(operator_.AccessToken, 'list_graphs', '{}') <> '');
    CheckEqual(_Safe(vera.Service.Agents)^.Count, 0);
    // nothing is given to who is not there
    gate := TGraphAgentGate.Create(fDaemon.Service as TGraphService, 'edith',
      grEditor, false, nil);
    CheckEqual(length(gate.Names), 0);
    CheckEqual(_Safe(gate.Runs('', 10))^.Count, 0);
    gate := nil;
  finally
    adam.Free;
    vera.Free;
    second.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Users;
const
  HELLO = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{' +
    '"protocolVersion":"2025-06-18","capabilities":{},' +
    '"clientInfo":{"name":"old","version":"1"}}}';
var
  client: TOAuth2Client;
  edith, vera: TOAuth2TokenResponse;
  http: THttpClientSocket;
  session: RawUtf8;

  function Ask(const aMethod, aToken, aBody: RawUtf8): integer;
  var
    head: RawUtf8;
  begin
    head := 'Authorization: Bearer ' + aToken + #13#10 +
      'Accept: application/json, text/event-stream'#13#10;
    if session <> '' then
      head := head + 'Mcp-Session-Id: ' + session + #13#10;
    http := THttpClientSocket.Open('127.0.0.1', ToUtf8(AGENTS));
    try
      result := http.Request('/mcp', aMethod, 0, head, aBody,
        'application/json');
      if session = '' then
        FindNameValue(http.Headers, 'MCP-SESSION-ID:', session);
      session := TrimU(session);
    finally
      http.Free;
    end;
  end;

begin
  Open;
  client := NewClient('graph:read');
  try
    edith := Connect(client, 'edith', READ_ALL);
    vera := Connect(client, 'vera', READ_ALL);
    // a session of an older client is only for who opened it
    session := '';
    CheckEqual(Ask('POST', edith.AccessToken, HELLO), HTTP_SUCCESS);
    Check(session <> '');
    CheckEqual(Ask('POST', edith.AccessToken,
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'), HTTP_SUCCESS);
    CheckEqual(Ask('POST', vera.AccessToken,
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'), HTTP_NOTFOUND);
    CheckEqual(Ask('DELETE', vera.AccessToken, ''), HTTP_NOTALLOWED);
    CheckEqual(Ask('DELETE', 'nobody', ''), HTTP_UNAUTHORIZED);
    CheckEqual(Ask('DELETE', edith.AccessToken, ''), HTTP_NOCONTENT);
    // vera leaves: her agents too, at once, even if she comes back
    fConfig.Users := _JsonFast('[{"Name":"edith","PasswordEnv":"USER_PW",' +
      '"Role":"viewer"}]');
    CheckEqual(fDaemon.SetUsers(fConfig), 2);
    Check(Call(vera.AccessToken, 'list_graphs', '{}') <> '');
    CheckEqual(Call(edith.AccessToken, 'list_graphs', '{}'), '');
    fConfig.Users := _JsonFast('[{"Name":"vera","PasswordEnv":"USER_PW",' +
      '"Role":"viewer"}]');
    CheckEqual(fDaemon.SetUsers(fConfig), 2);
    Check(Call(vera.AccessToken, 'list_graphs', '{}') <> '');
    Check(Call(edith.AccessToken, 'list_graphs', '{}') <> '');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 0);
    // what is kept of an agent which has no token any more is forgotten
    fDaemon.Idle;
  finally
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Registration;
var
  client: TOAuth2Client;
  made: TOAuth2Registration;
  token: TOAuth2TokenResponse;
  page: TPageReader;
  one: PDocVariantData;
  list: variant;
  i, refused: integer;
begin
  Open('', {registration=}true);
  client := NewClient('graph:read');
  page := TPageReader.Create(AGENTS);
  try
    Check(client.Config.RegistrationEndpoint <> '');
    // only to come back where the known agents do
    try
      client.Register('{"client_name":"Bad","redirect_uris":[' +
        '"https://evil.example.org/x"],"token_endpoint_auth_method":"none"}');
      Check(false, 'not an address which is allowed');
    except
      on E: EOAuth2 do
        Check(E.Error = oeInvalidRedirectUri);
    end;
    made := client.Register('{"client_name":"Claude","redirect_uris":["' +
      BACK + '"],"token_endpoint_auth_method":"none"}');
    Check(made.ClientId <> '');
    page.Get(client.BeginAuthorization.Url);
    Check(PosEx('nothing proves its name', page.Html) > 0);
    token := Connect(client, 'edith', READ_ALL);
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    list := fDaemon.Service.Agents;
    one := _Safe(_Safe(list)^.Values[0]);
    CheckEqual(one^.U['host'], '');
    CheckEqual(one^.U['name'], 'Claude');
    // too many from one address, as the proxy says it
    refused := 0;
    page.More := 'X-Real-IP: 5.6.7.8'#13#10;
    for i := 1 to REGISTER_PER_ADDRESS + 2 do
    begin
      page.Ask('POST', '/oauth/register', '', '');
      if page.Status = 429 then
        inc(refused);
    end;
    // a minute may begin meanwhile
    Check(refused <= 2);
    page.More := 'X-Real-IP: 5.6.7.9'#13#10;
    page.Ask('POST', '/oauth/register', '', '');
    CheckEqual(page.Status, HTTP_BADREQUEST);
  finally
    page.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuth.Restart;
var
  client: TOAuth2Client;
  token: TOAuth2TokenResponse;
  content: RawByteString;
  names: TRawUtf8DynArray;
  value: SpiUtf8;

  procedure Again(const aKeyEnv: RawUtf8);
  begin
    FreeAndNil(fDaemon);
    fConfig.SecretsKeyEnv := aKeyEnv;
    fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath, fKeep);
  end;

  procedure Clean;
  begin
    DeleteFile(Executable.ProgramFilePath + 'oauth.test.db');
    DeleteFile(Executable.ProgramFilePath + 'oauth.test.oauth.db');
  end;

begin
  Clean;
  Open('oauth.test.db');
  client := NewClient('graph:read');
  try
    token := Connect(client, 'edith', READ_ALL);
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    // no node may read the key which signs the tokens
    names := fDaemon.Service.SecretNames;
    CheckEqual(length(names), 0);
    Check(not fDaemon.fVault.Get(SECRETS_OWN + 'oauth', value));
    CheckEqual(length(fDaemon.fVault.OwnKey('oauth')), 64);
    Check(fDaemon.fVault.OwnKey('oauth') = fDaemon.fVault.OwnKey('oauth'));
    // its agents go on with the server which starts again
    Again('SECRETS_KEY');
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    // also once the key of the secrets was changed
    FreeAndNil(fDaemon);
    CheckEqual(RekeyDaemonSecrets(fConfig, Executable.ProgramFilePath,
      'SECRETS_KEY2', fKeep), 0, 'no secret of a user');
    Again('SECRETS_KEY2');
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    // without any key, they renew their token
    Again('');
    Check(Call(token.AccessToken, 'list_graphs', '{}') <> '');
    token := client.Refresh(token.RefreshToken);
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    // no token is in a file
    FreeAndNil(fDaemon);
    content := StringFromFile(Executable.ProgramFilePath +
      'oauth.test.oauth.db');
    Check(content <> '');
    Check(PosEx(token.RefreshToken, content) = 0);
    Check(PosEx(token.AccessToken, content) = 0);
    // a user who left while the server was stopped
    fConfig.Users := _JsonFast('[]');
    Again('');
    Check(Call(token.AccessToken, 'list_graphs', '{}') <> '');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 0);
  finally
    client.Free;
    Close;
    Clean;
  end;
end;

end.
