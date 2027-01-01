/// a process which stores, executes and publishes the graphs
// - part of the mormot2-graphs project
unit harness.serv.daemon;

{
  *****************************************************************************

    TGraphDaemon is what runs on a server: the database, the kinds of nodes,
    the runs, the schedules, the webhooks, and IGraphService for the editors.

    Nothing listens out of this machine unless its configuration says so, and
    no password nor key is in the configuration: only the names of the
    environment variables which have them.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.rtti,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.db.raw.sqlite3,
  mormot.ext.oauth2.server,
  mormot.ext.oauth2.server.orm,
  mormot.ext.oauth2.clients,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.agent,
  harness.app.subgraph,
  harness.app.secrets,
  harness.infra.http,
  harness.infra.tokenfile,
  harness.dom.graph.version,
  harness.infra.mail,
  harness.infra.store.orm,
  harness.serv.host,
  harness.infra.native,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools,
  harness.serv.graph.mcp,
  harness.serv.triggers,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.guard,
  harness.serv.oauth;

type
  /// exception raised when a daemon can not start
  EGraphDaemon = class(ESynException);

  /// zero is a valid rate only when the administrator supplied it
  TDaemonPrice = class(TPriceConfig)
  public
    constructor Create; override;
  end;
  TDaemonPriceObjArray = array of TDaemonPrice;

  /// the settings of a TGraphDaemon, as a JSON file
  TGraphDaemonConfig = class(TSynPersistent)
  protected
    fDatabase, fFiles, fModels, fListen, fUser, fPasswordEnv,
    fPasswordHash, fLog: RawUtf8;
    fWebhookListen, fMcpListen, fMcpScopes, fMcpTokenFile, fReach,
    fSecretsKeyEnv, fMcpPublicUrl, fMcpProxyHeader,
      fProxyHeader: RawUtf8;
    fPort, fWebhookPort, fMcpPort, fMaxRuns, fKeepRuns, fKeepVersions: integer;
    fMaxUsd: double;
    fUsers: variant;
    fAllowed, fMcpClientHosts, fMcpRedirects: TRawUtf8DynArray;
    fMcpRegistration: boolean;
    fProvider: TProviderConfig;
    fPrices: TDaemonPriceObjArray;
  public
    constructor Create; override;
    destructor Destroy; override;
  published
    /// the file of the database - relative to the configuration file
    property Database: RawUtf8
      read fDatabase write fDatabase;
    /// the only folder which file.read and file.write may use - none by
    // default, and these kinds of nodes are then not available
    property Files: RawUtf8
      read fFiles write fFiles;
    /// the folder of the model files which agents may run on this computer
    // - '' by default: none; relative to the configuration file
    // - a model is loaded in this process, and stays in memory
    property Models: RawUtf8
      read fModels write fModels;
    /// the address the editors connect to: "127.0.0.1" by default, "0.0.0.0"
    // for every address of this machine, or one of them
    property Listen: RawUtf8
      read fListen write fListen;
    /// the port the editors connect to - 0 by default: no editor
    property Port: integer
      read fPort write fPort;
    /// the header where the proxy of this port writes the address of who
    // calls, as McpProxyHeader - '' by default
    // - who fails ten times is then refused for its own address: without it,
    // all who come through the proxy have the same one, and one of them may
    // keep the others from logging in while it tries passwords
    property ProxyHeader: RawUtf8
      read fProxyHeader write fProxyHeader;
    /// the only user of the editors
    property User: RawUtf8
      read fUser write fUser;
    /// name of the environment variable which has its password
    property PasswordEnv: RawUtf8
      read fPasswordEnv write fPasswordEnv;
    /// folder of the log files of the server, beside the configuration
    // - errors, warnings and exceptions only: never a request nor its values
    property Log: RawUtf8
      read fLog write fLog;
    /// what GraphPasswordHash() gave for this user, in place of PasswordEnv
    property PasswordHash: RawUtf8
      read fPasswordHash write fPasswordHash;
    /// more users of the editors, each with its role
    // - an array of {"Name":..,"PasswordEnv":..,"Role":..}, where Role
    // is viewer, operator, editor or admin: see TGraphRole
    // - User itself is an admin
    property Users: variant
      read fUsers write fUsers;
    /// name of the environment variable which has the key of the stored
    // secrets, of at least 16 characters - none by default: the secrets
    // are then only the environment variables
    property SecretsKeyEnv: RawUtf8
      read fSecretsKeyEnv write fSecretsKeyEnv;
    /// the address of the webhooks: as Listen
    property WebhookListen: RawUtf8
      read fWebhookListen write fWebhookListen;
    /// the port of the webhooks - 0 by default: no webhook
    property WebhookPort: integer
      read fWebhookPort write fWebhookPort;
    /// the address of the MCP server of the agents: "127.0.0.1" only, unless
    // McpPublicUrl is set
    // - it has no TLS, so the daemon refuses to start with another one where
    // the agents do not sign in
    property McpListen: RawUtf8
      read fMcpListen write fMcpListen;
    /// the port where the agents of this computer read and check the graphs,
    // on http://127.0.0.1:port/mcp - 0 by default: none
    // - any program of this computer then does with every graph and every run
    // what McpScopes says, whoever they belong to, unless McpTokenFile is set:
    // never let a proxy give this port to others
    // - what is written and started there has the author 'local', which no
    // user of the editors may then be named
    property McpPort: integer
      read fMcpPort write fMcpPort;
    /// what these agents may do: "graph:read" by default, and "graph:write",
    // "graph:run", separated by commas
    // - what they write is a version which a user approves before it does more
    // than compute, and which only a user publishes or activates: there is no
    // way to give them "graph:activate"
    property McpScopes: RawUtf8
      read fMcpScopes write fMcpScopes;
    /// the file of the token which these agents then have to give, as
    // 'Authorization: Bearer <token>' - '' by default: none is asked
    // - relative to the configuration file; made with a random token if it is
    // missing, for the account of this process only: see TokenFromFile
    // - read when the daemon starts: remove it, then start again, to have a
    // new token
    property McpTokenFile: RawUtf8
      read fMcpTokenFile write fMcpTokenFile;
    /// the public address of the MCP server, e.g. "https://graphs.example.org":
    // agents which are not on this computer may then use it, each one signed
    // in by a user of this server - '' by default: none
    // - this process is the OAuth 2.1 server of these agents: each request
    // needs a token which it gave, and which is for this address only
    // - with no path: a proxy which does the TLS gives this whole name to
    // McpListen and McpPort - http is only for "http://127.0.0.1:port"
    // - McpScopes is then what a user may give to an agent at most
    // - its users are User and Users, also with a Port of 0
    // - not with McpTokenFile: a request has one token only
    // - the tokens are kept, as digests, in a file beside Database
    property McpPublicUrl: RawUtf8
      read fMcpPublicUrl write fMcpPublicUrl;
    /// the only hosts which may publish an agent: "claude.ai", or
    // ".example.org" for its subdomains - none by default: any of them
    property McpClientHosts: TRawUtf8DynArray
      read fMcpClientHosts write fMcpClientHosts;
    /// where an agent may send its user back to once it signed in, after the
    // addresses of the agents which are known: see OAuth2AiRedirectUris
    // - "https://host/path", or "https://host/path/*" for one more part
    // - an agent which sends its user anywhere else is refused
    property McpRedirects: TRawUtf8DynArray
      read fMcpRedirects write fMcpRedirects;
    /// let the agents register by themselves, with no document which says who
    // they are - false by default: nothing would prove their name
    property McpRegistration: boolean
      read fMcpRegistration write fMcpRegistration;
    /// the header where the proxy writes the address of who calls, e.g.
    // "X-Real-IP" or "X-Forwarded-For" - '' by default
    // - it is only read from a private or loopback address, and only used to
    // slow down who tries too often: without it, all who come through the
    // proxy are slowed down together
    property McpProxyHeader: RawUtf8
      read fMcpProxyHeader write fMcpProxyHeader;
    /// how many runs are executed at once - 4 by default
    property MaxRuns: integer
      read fMaxRuns write fMaxRuns;
    /// how many runs of each graph are kept - 0 by default: all of them
    property KeepRuns: integer
      read fKeepRuns write fKeepRuns;
    /// how many versions of each graph are kept - 0 by default: all of them
    property KeepVersions: integer
      read fKeepVersions write fKeepVersions;
    /// the budget of a run which has none - 0 by default: no limit
    property MaxUsd: double
      read fMaxUsd write fMaxUsd;
    /// what the models cost, in USD for a million tokens: an array of
    // {"Model":..,"Input":..,"Output":..}, where Model is a name or a pattern
    // as "gpt-5*", and the first one which matches is used - none by default
    // - a run with a budget refuses an agent whose model has no price here:
    // what it spends would not be known
    // - a model which costs nothing, as one of this computer, has a price of 0
    property Prices: TDaemonPriceObjArray
      read fPrices write fPrices;
    /// which servers http.request may call: "public" by default, "local",
    // "all" or "selection"
    property Reach: RawUtf8
      read fReach write fReach;
    /// the servers which may always be called: host, host:port or *.domain
    property Allowed: TRawUtf8DynArray
      read fAllowed write fAllowed;
    /// how to reach the models when an agent node names no provider
    // - with no BaseUrl nor ApiKeyEnv, each agent node names its provider and
    // the stored secret which has its key
    property Provider: TProviderConfig
      read fProvider;
  end;

  /// everything a server of graphs needs, started and stopped together
  TGraphDaemon = class
  protected
    fDatabase: THarnessDatabase;
    fRegistry: TNodeRegistry;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fClients: TLlmClients;
    fModels: TNativeModels;
    fHttp: IHttpPort;
    fSecrets, fOwn: ISecretStore;
    fImpl: TGraphService;
    fService: IGraphService;
    fTriggers: TGraphTriggers;
    fServer: TGraphServer;
    fMcp: TGraphMcpServer;
    fOAuth: TGraphOAuth;
    fGuard: IGraphGuard;
    fVault: TStoredSecrets;
    fKeepRuns, fKeepVersions: integer;
    fLastPrune: Int64;
    fRecovered: integer;
    function UsersOf(aConfig: TGraphDaemonConfig): TGraphUserDynArray;
    /// what reads the metadata documents of the agents
    function NewDocuments(aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
      virtual;
    /// what counts the wrong passwords
    function NewGuard: IGraphGuard; virtual;
    procedure StartOAuth(aConfig: TGraphDaemonConfig; const aRoot: TFileName;
      const aUsers: TGraphUserDynArray);
  public
    /// aRoot is the folder the file names of aConfig are relative to
    // - aSecrets is the environment variables by default
    constructor Create(aConfig: TGraphDaemonConfig; const aRoot: TFileName;
      const aSecrets: ISecretStore = nil); reintroduce;
    destructor Destroy; override;
    /// to be called from time to time: forget the old runs and versions
    procedure Idle;
    /// the users become those of this configuration, while the server runs:
    // returns how many - what else it says is not read
    // - a user is given by its PasswordEnv, which this process already has, or
    // by its PasswordHash: what GraphPasswordHash() gave for it
    // - raise EGraphDaemon or EGraphRemote, and nothing is then changed
    function SetUsers(aConfig: TGraphDaemonConfig): integer;
    /// what was started, for a log
    function Describe: RawUtf8;
    /// how many runs went on, which the previous process left while they
    // waited for an approval or in a wait node
    property Recovered: integer
      read fRecovered;
    property Service: IGraphService
      read fService;
    property Registry: TNodeRegistry
      read fRegistry;
    property Triggers: TGraphTriggers
      read fTriggers;
    /// the server of the agents - nil without a McpPort
    property Mcp: TGraphMcpServer
      read fMcp;
    /// how these agents sign in - nil without a McpPublicUrl
    property OAuth: TGraphOAuth
      read fOAuth;
  end;

/// read a configuration file - raise EGraphDaemon if it is not one
procedure LoadDaemonConfig(aConfig: TGraphDaemonConfig; const aFile: TFileName);

/// seal the stored secrets of the database of a configuration with another
// key, and return how many - to be called while no server uses the database
// - the present key is the one SecretsKeyEnv names, the new one is in the
// environment variable aNewKeyEnv: SecretsKeyEnv is then to name it, or to
// be given its value
// - raise EGraphDaemon or EGraph, with nothing changed
function RekeyDaemonSecrets(aConfig: TGraphDaemonConfig; const aRoot: TFileName;
  const aNewKeyEnv: RawUtf8; const aSecrets: ISecretStore = nil): integer;


implementation

constructor TDaemonPrice.Create;
begin
  inherited Create;
  fInput := -1;
  fOutput := -1;
end;

procedure LoadDaemonConfig(aConfig: TGraphDaemonConfig; const aFile: TFileName);
var
  json: RawUtf8;
  valid: boolean;
begin
  json := StringFromFile(aFile);
  if json = '' then
    EGraphDaemon.RaiseUtf8('% is not found, or is void', [aFile]);
  valid := false;
  JsonToObject(aConfig, pointer(json), valid, nil, JSONPARSER_TOLERANTOPTIONS);
  if not valid then
    EGraphDaemon.RaiseUtf8('% is not a JSON configuration', [aFile]);
end;

/// true if the agents sign in, as users of this server
function SignsIn(aConfig: TGraphDaemonConfig): boolean;
begin
  result := (aConfig.McpPort <> 0) and
            (aConfig.McpPublicUrl <> '');
end;

function Located(const aRoot: TFileName; const aName: RawUtf8): TFileName;
begin
  result := NormalizeFileName(Utf8ToString(aName));
  if (result <> '') and
     (ExtractFileDrive(result) = '') and
     (result[1] <> PathDelim) then
    result := IncludeTrailingPathDelimiter(aRoot) + result;
end;


{ TGraphDaemonConfig }

constructor TGraphDaemonConfig.Create;
begin
  inherited Create;
  fProvider := TProviderConfig.Create;
  fDatabase := 'graphs.db';
  fListen := GRAPH_LOCAL;
  fWebhookListen := WEBHOOK_LOCAL;
  fMcpListen := GRAPH_LOCAL;
  fMcpScopes := GRAPH_SCOPE_TXT[gsRead];
  fReach := 'public';
  fMaxRuns := 4;
end;

destructor TGraphDaemonConfig.Destroy;
begin
  fProvider.Free;
  ObjArrayClear(fPrices);
  inherited Destroy;
end;


{ TGraphDaemon }

function TGraphDaemon.UsersOf(aConfig: TGraphDaemonConfig): TGraphUserDynArray;
var
  more, one: PDocVariantData;
  i: PtrInt;
begin
  result := nil;
  if (aConfig.Port = 0) and
     not SignsIn(aConfig) and
     (fOAuth = nil) then
    exit;
  // the first user may do everything: the other ones have their role
  SetLength(result, 1);
  result[0].Name := aConfig.User;
  result[0].Role := grAdmin;
  result[0].Hash := TrimU(aConfig.PasswordHash);
  if (aConfig.User = '') or
     ((result[0].Hash = '') and
      ((aConfig.PasswordEnv = '') or
       not fOwn.Get(aConfig.PasswordEnv, result[0].Password))) then
    EGraphDaemon.RaiseUtf8('%: the editors need a User, and a PasswordHash ' +
      'or a PasswordEnv which names an environment variable', [self]);
  more := _Safe(aConfig.Users);
  for i := 0 to more^.Count - 1 do
  begin
    one := _Safe(more^.Values[i]);
    SetLength(result, length(result) + 1);
    with result[high(result)] do
    begin
      Name := TrimU(one^.U['Name']);
      Hash := TrimU(one^.U['PasswordHash']);
      if (Name = '') or
         ((Hash = '') and
          ((one^.U['PasswordEnv'] = '') or
           not fOwn.Get(one^.U['PasswordEnv'], Password))) then
        EGraphDaemon.RaiseUtf8('%: each of the Users needs a Name, and a ' +
          'PasswordHash or a PasswordEnv which names an environment variable',
          [self]);
      if not GraphRoleFromText(one^.U['Role'], Role) then
        EGraphDaemon.RaiseUtf8('%: the Role of the user [%] is viewer, ' +
          'operator, editor or admin', [self, Name]);
    end;
  end;
  // the agents would pass for this user, and stop its runs
  if (aConfig.McpPort <> 0) or
     (fMcp <> nil) then
    for i := 0 to high(result) do
      if IdemPropNameU(result[i].Name, GRAPH_LOCAL_USER) then
        EGraphDaemon.RaiseUtf8('%: with a McpPort, no user may be named [%]: ' +
          'it is the author of what the agents of this computer do', [self,
          GRAPH_LOCAL_USER]);
end;

function TGraphDaemon.SetUsers(aConfig: TGraphDaemonConfig): integer;
var
  users: TGraphUserDynArray;
  i: PtrInt;
begin
  if (fServer = nil) and
     (fOAuth = nil) then
    EGraphDaemon.RaiseUtf8('%: no user may log in', [self]);
  users := UsersOf(aConfig);
  try
    // both refuse the same ones, and the first which does changes nothing
    if fServer <> nil then
      fServer.SetUsers(users);
    if fOAuth <> nil then
      fOAuth.SetUsers(users);
    result := length(users);
  finally
    for i := 0 to high(users) do
      FillZero(users[i].Password);
  end;
end;

function TGraphDaemon.NewDocuments(
  aConfig: TGraphDaemonConfig): IOAuth2ClientResolver;
begin
  // https only, from public addresses only, and never more than a few
  result := TOAuth2ClientDocuments.Create(aConfig.McpClientHosts);
end;

function TGraphDaemon.NewGuard: IGraphGuard;
begin
  result := TGraphGuard.Create;
end;

procedure TGraphDaemon.StartOAuth(aConfig: TGraphDaemonConfig;
  const aRoot: TFileName; const aUsers: TGraphUserDynArray);
var
  settings: TGraphOAuthSettings;
  tokens: TFileName;
  store: IOAuth2Store;
begin
  settings.PublicUrl := aConfig.McpPublicUrl;
  settings.Scopes := McpScopesFromText(aConfig.McpScopes);
  settings.Redirects := aConfig.McpRedirects;
  settings.Registration := aConfig.McpRegistration;
  settings.ProxyHeader := aConfig.McpProxyHeader;
  // what signs the tokens is kept with the secrets - or ends with this
  // process, if it has no key for them: the agents then renew their tokens
  if fVault <> nil then
    settings.Key := fVault.OwnKey('oauth');
  tokens := SQLITE_MEMORY_DATABASE_NAME;
  if aConfig.Database <> '' then
    tokens := ChangeFileExt(Located(aRoot, aConfig.Database), '.oauth.db');
  store := TOAuth2OrmStore.CreateSqlite3(tokens);
  try
    fOAuth := TGraphOAuth.Create(fImpl, settings, aUsers, store,
      NewDocuments(aConfig), fGuard);
  finally
    FillZero(settings.Key);
  end;
  fImpl.Connected := fOAuth;
end;

constructor TGraphDaemon.Create(aConfig: TGraphDaemonConfig;
  const aRoot: TFileName; const aSecrets: ISecretStore);
var
  http: THttpPort;
  port: IHttpPort;
  files: TFileName;
  setup: IAgentSetup;
  master, token: SpiUtf8;
  operators, editors: TRawUtf8DynArray;
  vault: TStoredSecrets;
  users: TGraphUserDynArray;
  more, one: PDocVariantData;
  i: PtrInt;
begin
  inherited Create;
  // what the graphs may read, and what this process reads for itself
  fSecrets := aSecrets;
  fOwn := aSecrets;
  if fSecrets = nil then
  begin
    fSecrets := TEnvSecrets.Create;
    fOwn := TEnvSecrets.Create('');
  end;
  // what may fail is checked before anything is started
  if aConfig.McpPort <> 0 then
  begin
    if aConfig.McpPublicUrl = '' then
      CheckMcpListen(aConfig.McpListen)
    else
    begin
      GraphPublicUrl(aConfig.McpPublicUrl);
      if aConfig.McpTokenFile <> '' then
        EGraphDaemon.RaiseUtf8('%: McpTokenFile is not used with ' +
          'McpPublicUrl: a request has one token only', [self]);
    end;
    McpScopesFromText(aConfig.McpScopes);
  end;
  // a price which names no model would never be used, and a budget would
  // then refuse the agents with no word of this line
  for i := 0 to high(aConfig.Prices) do
    if (aConfig.Prices[i] = nil) or
       (TrimU(aConfig.Prices[i].Model) = '') or
       (aConfig.Prices[i].Input < 0) or
       (aConfig.Prices[i].Output < 0) then
      EGraphDaemon.RaiseUtf8('%: each of the Prices needs a Model, and an ' +
        'Input and an Output which are not negative', [self]);
  users := UsersOf(aConfig);
  token := '';
  if (aConfig.McpPort <> 0) and
     (aConfig.McpTokenFile <> '') then
    token := TokenFromFile(Located(aRoot, aConfig.McpTokenFile));
  master := '';
  if (aConfig.SecretsKeyEnv <> '') and
     not fOwn.Get(aConfig.SecretsKeyEnv, master) then
    EGraphDaemon.RaiseUtf8('%: SecretsKeyEnv does not name an environment ' +
      'variable which is set', [self]);
  http := THttpPort.Create;
  port := http;
  if aConfig.Reach = 'all' then
    http.Reach := hrAll
  else if aConfig.Reach = 'local' then
    http.Reach := hrLocal
  else if aConfig.Reach = 'selection' then
    http.Reach := hrSelection
  else if (aConfig.Reach = '') or
          (aConfig.Reach = 'public') then
    http.Reach := hrPublic
  else
    EGraphDaemon.RaiseUtf8('%: unknown Reach [%]', [self, aConfig.Reach]);
  http.Allowed := aConfig.Allowed;
  if aConfig.Database = '' then
    fDatabase := THarnessDatabase.Create('')
  else
    fDatabase := THarnessDatabase.Create(Located(aRoot, aConfig.Database));
  fRegistry := TNodeRegistry.Create;
  if (aConfig.Provider.BaseUrl <> '') or
     (aConfig.Provider.ApiKeyEnv <> '') then
  begin
    fRunner := TAgentRunner.Create(NewLlmClient(aConfig.Provider));
    fStage := TAgentStage.Create(fRunner, fDatabase.Trees, fDatabase.Sessions);
  end
  else
  begin
    // no provider of its own: each agent node names its provider, and the
    // stored secret which has its key
    fRunner := TAgentRunner.Create(nil);
    fStage := TAgentStage.Create(fRunner, fDatabase.Trees, fDatabase.Sessions);
  end;
  // what the agents cost: a budget needs it for each of their models
  for i := 0 to high(aConfig.Prices) do
    with aConfig.Prices[i] do
      fRunner.Prices.Add(TrimU(Model), Input, Output);
  // an agent may name another provider, which Reach allows or not
  fHttp := port;
  fClients := TLlmClients.Create;
  fClients.OnUrl := http.Check;
  if aConfig.Models <> '' then
  begin
    if not DirectoryExists(Located(aRoot, aConfig.Models)) then
      EGraphDaemon.RaiseUtf8('%: there is no folder %', [self,
        Located(aRoot, aConfig.Models)]);
    fModels := TNativeModels.Create(Located(aRoot, aConfig.Models));
    fClients.OnNative := fModels.Client;
    // agents with no other provider than these models
    if fStage = nil then
    begin
      fRunner := TAgentRunner.Create(nil);
      fStage := TAgentStage.Create(fRunner, fDatabase.Trees,
        fDatabase.Sessions);
    end;
    RegisterBaseNodes(fRegistry, port, fStage, nil, fClients.Client,
      fModels.Names);
  end
  else
    RegisterBaseNodes(fRegistry, port, fStage, nil, fClients.Client);
  // which models the provider of this server has can be asked
  if Supports(fRegistry.Find('agent'), IAgentSetup, setup) then
    setup.SetDefaultProvider(aConfig.Provider.Kind, aConfig.Provider.BaseUrl,
      aConfig.Provider.ApiKeyEnv);
  setup := nil;
  files := '';
  if aConfig.Files <> '' then
  begin
    files := Located(aRoot, aConfig.Files);
    if not ForceDirectories(files) then
      EGraphDaemon.RaiseUtf8('%: the folder % can not be made', [self, files]);
  end;
  RegisterPortNodes(fRegistry, SmtpFromEnvironment(fOwn), files, port);
  fRegistry.Register(TSubGraphNode.Create(fDatabase.Graphs, fDatabase.Flows,
    fRegistry));
  fImpl := TGraphService.Create(fDatabase, fRegistry);
  fImpl.Remote := true;
  fService := fImpl;
  if master <> '' then
  begin
    vault := TStoredSecrets.Create(fDatabase.Graphs, master, fSecrets);
    fSecrets := vault;
    fImpl.UseVault(vault);
    fVault := vault;
  end
  else
    fImpl.Secrets := fSecrets;
  // the consent of a credential calls the servers as the nodes do
  fImpl.Http := port;
  fImpl.MaxRuns := aConfig.MaxRuns;
  fImpl.MaxUsd := aConfig.MaxUsd;
  if fRunner <> nil then
    fRunner.OnEvent := fImpl.AgentEvent;
  fKeepRuns := aConfig.KeepRuns;
  fKeepVersions := aConfig.KeepVersions;
  fTriggers := TGraphTriggers.Create(fService, fDatabase.Graphs, fSecrets);
  fTriggers.Kinds := fRegistry;
  fImpl.OnTriggerStates := fTriggers.States;
  // before anything new comes in
  for i := 0 to high(users) do
  begin
    if users[i].Role >= grOperator then
      AddRawUtf8(operators, users[i].Name);
    if users[i].Role >= grEditor then
      AddRawUtf8(editors, users[i].Name);
  end;
  fRecovered := fImpl.Recover(operators, editors);
  fTriggers.StartSchedules;
  if aConfig.WebhookPort <> 0 then
    fTriggers.StartWebhooks(aConfig.WebhookPort, aConfig.WebhookListen);
  fGuard := NewGuard;
  try
    // before the editors, who would be told that no agent is connected
    if SignsIn(aConfig) then
      StartOAuth(aConfig, aRoot, users);
    if aConfig.Port <> 0 then
      fServer := TGraphServer.CreateFor(fImpl, users, aConfig.Port,
        aConfig.Listen, fGuard, aConfig.ProxyHeader);
  finally
    for i := 0 to high(users) do
      FillZero(users[i].Password);
  end;
  if fOAuth <> nil then
  begin
    fMcp := TGraphMcpServer.Create(fOAuth.Source,
      McpScopesFromText(aConfig.McpScopes));
    fMcp.Protect(fOAuth.Verifier, fOAuth.Address, [fOAuth.Issuer]);
    fMcp.OnOtherUri := fOAuth.Request;
    fMcp.StartHttp(aConfig.McpPort, aConfig.McpListen);
  end
  else if aConfig.McpPort <> 0 then
  begin
    fMcp := TGraphMcpServer.Create(TGraphSource.Create(
      TGraphLocalGate.Create(fImpl)), McpScopesFromText(aConfig.McpScopes));
    if token <> '' then
      fMcp.NeedToken(token);
    FillZero(token);
    fMcp.StartHttp(aConfig.McpPort, aConfig.McpListen);
  end;
end;

destructor TGraphDaemon.Destroy;
begin
  // nothing new comes in, then the runs end
  fMcp.Free;
  fServer.Free;
  if fImpl <> nil then
  begin
    fImpl.OnTriggerStates := nil;
    fImpl.Connected := nil;
  end;
  fOAuth.Free;
  fTriggers.Free;
  if fRunner <> nil then
    fRunner.OnEvent := nil;
  fImpl := nil;
  fService := nil;
  fRegistry.Free;
  fClients.Free;
  fModels.Free;
  fHttp := nil;
  fStage.Free;
  fRunner.Free;
  // the stored secrets are read from the database
  fSecrets := nil;
  fOwn := nil;
  fDatabase.Free;
  inherited Destroy;
end;

procedure TGraphDaemon.Idle;
var
  now: Int64;
begin
  if fOAuth <> nil then
    try
      fOAuth.Idle;
    except
      // tried again later
    end;
  if (fKeepRuns <= 0) and
     (fKeepVersions <= 0) then
    exit;
  now := GetTickCount64;
  if (fLastPrune <> 0) and
     (now - fLastPrune < 60000) then
    exit;
  fLastPrune := now;
  try
    if fKeepRuns > 0 then
      fService.Prune(fKeepRuns);
    if fKeepVersions > 0 then
      fService.PruneVersions(fKeepVersions);
  except
    // tried again later
  end;
end;

function TGraphDaemon.Describe: RawUtf8;
var
  kinds: TRawUtf8DynArray;
  i: PtrInt;
  catalog: variant;
begin
  kinds := nil;
  catalog := fService.Catalog;
  for i := 0 to _Safe(catalog)^.Count - 1 do
    AddRawUtf8(kinds, _Safe(_Safe(catalog)^.Values[i])^.U['id']);
  result := FormatUtf8('% graphs, % kinds of nodes: %',
    [length(fService.Names), length(kinds), RawUtf8ArrayToCsv(kinds, ', ')]);
  if fRecovered > 0 then
    result := FormatUtf8('%'#13#10'% runs which waited go on', [result,
      fRecovered]);
end;

function RekeyDaemonSecrets(aConfig: TGraphDaemonConfig; const aRoot: TFileName;
  const aNewKeyEnv: RawUtf8; const aSecrets: ISecretStore): integer;
var
  own: ISecretStore;
  present, next: SpiUtf8;
  db: THarnessDatabase;
  vault: TStoredSecrets;
  keep: ISecretStore;
begin
  own := aSecrets;
  if own = nil then
    own := TEnvSecrets.Create('');
  if aConfig.Database = '' then
    EGraphDaemon.RaiseU('The configuration names no Database: there is ' +
      'nothing to change');
  if (aConfig.SecretsKeyEnv = '') or
     not own.Get(aConfig.SecretsKeyEnv, present) then
    EGraphDaemon.RaiseU('SecretsKeyEnv should name the environment variable ' +
      'which has the present key');
  if (aNewKeyEnv = '') or
     not own.Get(aNewKeyEnv, next) then
    EGraphDaemon.RaiseUtf8('The environment variable [%] has no new key',
      [aNewKeyEnv]);
  try
    if not FileExists(Located(aRoot, aConfig.Database)) then
      EGraphDaemon.RaiseUtf8('There is no database %',
        [Located(aRoot, aConfig.Database)]);
    db := THarnessDatabase.Create(Located(aRoot, aConfig.Database));
    try
      vault := TStoredSecrets.Create(db.Graphs, present, nil);
      keep := vault;
      try
        result := vault.Rekey(next);
      finally
        // before its database
        keep := nil;
      end;
    finally
      db.Free;
    end;
  finally
    FillZero(present);
    FillZero(next);
  end;
end;

initialization
  Rtti.RegisterObjArray(TypeInfo(TDaemonPriceObjArray), TDaemonPrice);

end.
