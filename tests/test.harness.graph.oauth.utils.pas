/// what the tests of the agents which sign in share
unit test.harness.graph.oauth.utils;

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
  harness.serv.remote.guard,
  harness.serv.remote.client,
  harness.serv.daemon,
  harness.serv.oauth,
  harness.serv.oauth.login,
  harness.serv.oauth.page;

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
  /// passwords which nobody knows before the tests run
  TRandomSecrets = class(TInterfacedObject, ISecretStore)
  public
    Password, Key: SpiUtf8;
    constructor Create;
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// a guard whose time a test moves
  TClockGuard = class(TGraphGuard)
  protected
    function Tick: Int64; override;
  public
    Ahead: Int64;
  end;

  /// a daemon whose agents publish their documents nowhere
  TOAuthDaemon = class(TGraphDaemon)
  protected
    function NewDocuments(aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
      override;
    function NewGuard: IGraphGuard; override;
  public
    Guard: TClockGuard;
    /// an editor could already connect while the agents were not known yet
    TooEarly: boolean;
    property Vault: TStoredSecrets
      read fVault;
    property Database: THarnessDatabase
      read fDatabase;
  end;

  /// what a browser keeps and shows of the pages of a server
  TPageReader = class
  protected
    fPort, fTicket: RawUtf8;
    fCookies: TRawUtf8DynArray;
  public
    Status: integer;
    Html, Headers: RawUtf8;
    /// what it says of the page a form comes from
    Origin: RawUtf8;
    /// more headers of each request
    More: RawUtf8;
    constructor Create(aPort: integer);
    procedure Ask(const aMethod, aPath, aHead, aForm: RawUtf8);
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

  /// a server and the agents which connect to it, each for one user
  TGraphOAuthTest = class(TSynTestCase)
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
  end;


implementation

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


{ TClockGuard }

function TClockGuard.Tick: Int64;
begin
  result := inherited Tick + Ahead;
end;


{ TOAuthDaemon }

function TOAuthDaemon.NewGuard: IGraphGuard;
begin
  Guard := TClockGuard.Create;
  result := Guard;
end;

function TOAuthDaemon.NewDocuments(
  aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
var
  early: TCrtSocket;
begin
  // called before the agents are given to the service
  early := nil;
  try
    early := TCrtSocket.Open('127.0.0.1', ToUtf8(aConfig.Port), nlTcp, 300);
    TooEarly := true;
  except
    TooEarly := false;
  end;
  early.Free;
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
const
  GO = '<meta http-equiv="refresh" content="1;url=' + BACK + '?';
var
  i: PtrInt;
  url: RawUtf8;
begin
  // the server redirects before its pages, then its last page leads there
  result := '';
  url := Header('LOCATION:');
  i := PosEx(GO, Html);
  if (Status = HTTP_FOUND) and
     StartWithExact(url, BACK + '?') then
    result := copy(url, length(BACK) + 2, maxInt)
  else if (Status = HTTP_SUCCESS) and
          (i > 0) then
  begin
    inc(i, length(GO));
    result := StringReplaceAll(copy(Html, i, PosEx('"', Html, i) - i),
      '&amp;', '&');
  end;
end;


{ TGraphOAuthTest }

function TGraphOAuthTest.Password: RawUtf8;
begin
  result := fSecrets.Password;
end;

procedure TGraphOAuthTest.Open(const aDatabase: RawUtf8;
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
  fConfig.ProxyHeader := 'X-Real-IP';
  fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath, fKeep);
end;

procedure TGraphOAuthTest.Close;
begin
  FreeAndNil(fDaemon);
  FreeAndNil(fConfig);
  fHttp := nil;
  fKeep := nil;
  fSecrets := nil;
end;

function TGraphOAuthTest.Later: TUnixTime;
begin
  result := UnixTimeUtc + fAhead;
end;

function TGraphOAuthTest.NewClient(const aScope,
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

procedure TGraphOAuthTest.SignIn(aPage: TPageReader; const aUrl,
  aUser: RawUtf8);
begin
  aPage.Get(aUrl);
  CheckEqual(aPage.Status, HTTP_SUCCESS, 'the page of the sign-in');
  aPage.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, aUser, FIELD_PASSWORD,
    Password]));
end;

function TGraphOAuthTest.Connect(aClient: TOAuth2Client; const aUser,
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

function TGraphOAuthTest.Call(const aToken, aTool, aArgs: RawUtf8): RawUtf8;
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

end.
