/// a server of the Model Context Protocol, for the agents which read graphs
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp;

{
  *****************************************************************************

    - TGraphMcpServer: the tools over a service, for HTTP on this computer or
      for the program which started this one (stdio)
    - TGraphFile: the graphs of a database file, which is only read
    - TGraphRemote: the graphs of a running graphd, as one of its users

    There is no TLS and no login, so HTTP is refused on anything else than the
    loopback address. NeedToken() asks for one fixed token, which only says
    that the caller may read its file. Protect() is where OAuth goes: it takes
    what checks the tokens, whichever library it is from - harness.serv.oauth
    in graphd - and another address may then be listened to.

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
  mormot.orm.core,
  mormot.rest.sqlite3,
  mormot.db.raw.sqlite3,
  mormot.core.variants,
  mormot.net.http,
  mormot.ai.mcp,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph.store,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.graph,
  harness.app.session,
  harness.app.stage,
  harness.app.nodes,
  harness.app.subgraph,
  harness.infra.sound,
  harness.dom.graph.version,
  harness.infra.store.orm,
  harness.infra.store.version,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.client,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools,
  harness.serv.graph.mcp.transport;

type
  /// exception raised when the server of the agents can not start
  EGraphMcp = class(ESynException);

  /// the tools of the graphs, over HTTP or stdio
  TGraphMcpServer = class
  protected
    fServer: TMcpServer;
    fHttp: TGraphMcpHttp;
    fScopes: TGraphMcpScopes;
    fToolCount: integer;
    fToken: SpiUtf8;
    fCaller, fListen: RawUtf8;
    fOnOtherUri: TOnHttpServerRequest;
  public
    /// aScopes is what an agent may do at most: the tools which need another
    // right are not even listed
    constructor Create(const aSource: IGraphSource;
      aScopes: TGraphMcpScopes = [gsRead]); reintroduce;
    destructor Destroy; override;
    /// ask each caller for a token, to be called before StartHttp
    // - aVerifier says who has it and what it may do: a tool needs its own
    // right among TMcpAuthContext.Scopes, whatever aScopes of Create
    // - aResource is the address of this server the tokens are made for, and
    // aIssuers the servers which give them
    procedure Protect(const aVerifier: IMcpTokenVerifier;
      const aResource: RawUtf8; const aIssuers: TRawUtf8DynArray);
    /// ask each caller of StartHttp for this token, the same for all: to be
    // called before it
    // - it gives the rights of Create, and no identity
    // - raise EGraphMcp if it is void, or with Protect: a request has one
    // token only
    procedure NeedToken(const aToken: SpiUtf8);
    /// listen to the agents of this computer, on http://127.0.0.1:aPort/mcp
    // - raise EGraphMcp if aListen is not the loopback address, but after
    // Protect: who has no token then has nothing, and a proxy does the TLS
    procedure StartHttp(aPort: integer; const aListen: RawUtf8 = GRAPH_LOCAL);
    /// listen on a port of this computer which nobody uses, chosen at random
    // - for the agent this process starts, which is told the Url
    procedure StartHttpAnywhere;
    /// serve the program which started this one, until it closes stdin
    // - nothing else may be written on stdout meanwhile
    procedure RunStdio;
    /// where StartHttp listens - '' if it does not
    function Url: RawUtf8;
    /// the name of all who call StartHttp, in the origin of what they write
    // - '' by default, for the name each one gives itself: to be set before,
    // by a program which starts its only agent
    property Caller: RawUtf8
      read fCaller write fCaller;
    /// answers what is asked to the port of StartHttp out of /mcp, e.g. to
    // sign in: to be set before
    property OnOtherUri: TOnHttpServerRequest
      read fOnOtherUri write fOnOtherUri;
    property ToolCount: integer
      read fToolCount;
    property Server: TMcpServer
      read fServer;
  end;

  /// the graphs of a database file, for agents
  // - the file is opened for the time of a call and never written: the runs
  // which its application left are not ended, and no graph is executed
  // - every kind of node of the engine is known, to be described and checked
  TGraphFile = class(TInterfacedObject, IGraphSource)
  protected
    fFile: TFileName;
  public
    /// raise EGraphMcp if this is not a SQLite3 file
    constructor Create(const aFile: TFileName); reintroduce;
    // IGraphSource methods
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
  end;

  /// the graphs of a server which runs, for agents
  // - they may do what this user may, and what they write has it as its author
  // - the connection is kept, and made again when it was lost
  TGraphRemote = class(TInterfacedObject, IGraphSource)
  protected
    fClient: TGraphClient;
  public
    /// connect to a graphd - raise EGraphMcp or EGraphRemote if it can not
    // - aAddress is host:port, and aHttps is needed out of this computer
    // - aPasswordEnv is the name of the environment variable which has the
    // password, never the password
    // - aSecrets is the environment variables by default
    constructor Create(const aAddress, aUser, aPasswordEnv: RawUtf8;
      aHttps: boolean = false; const aSecrets: ISecretStore = nil); reintroduce;
    destructor Destroy; override;
    // IGraphSource methods
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
  end;

/// the rights an agent is given, as the configuration of its server says it
// - e.g. 'graph:read,graph:write' - '' is graph:read
// - raise EGraphMcp for an unknown one, or for graph:activate: only a user
// lets the triggers of a graph start it
function McpScopesFromText(const aText: RawUtf8): TGraphMcpScopes;

/// raise EGraphMcp unless aListen is the loopback address: '', '127.0.0.1' or
// 'localhost'
procedure CheckMcpListen(const aListen: RawUtf8);


implementation

procedure CheckMcpListen(const aListen: RawUtf8);
begin
  if (aListen <> '') and
     (aListen <> GRAPH_LOCAL) and
     not IdemPropNameU(aListen, 'localhost') then
    EGraphMcp.RaiseUtf8('The agents are only served on %, not on [%]: there ' +
      'is no login and no TLS there',
      [GRAPH_LOCAL, aListen]);
end;

function McpScopesFromText(const aText: RawUtf8): TGraphMcpScopes;
var
  names: TRawUtf8DynArray;
  i, s: PtrInt;
begin
  result := [];
  names := nil;
  CsvToRawUtf8DynArray(pointer(aText), names, ',', {trim=}true);
  for i := 0 to high(names) do
  begin
    if names[i] = '' then
      continue;
    s := FindRawUtf8(GRAPH_SCOPE_TXT, names[i]);
    if s < 0 then
      EGraphMcp.RaiseUtf8('[%] is not a right of the agents: use %, % or %',
        [names[i], GRAPH_SCOPE_TXT[gsRead], GRAPH_SCOPE_TXT[gsWrite],
         GRAPH_SCOPE_TXT[gsRun]]);
    if TGraphMcpScope(s) in [gsPlan, gsBuild] then
      EGraphMcp.RaiseU('Builder rights are private to the editor');
    if TGraphMcpScope(s) = gsActivate then
      EGraphMcp.RaiseUtf8('[%] is given to no agent: only a user publishes a ' +
        'graph, or lets its triggers start it', [names[i]]);
    include(result, TGraphMcpScope(s));
  end;
  if result = [] then
    result := [gsRead];
end;


{ TGraphRemote }

constructor TGraphRemote.Create(const aAddress, aUser, aPasswordEnv: RawUtf8;
  aHttps: boolean; const aSecrets: ISecretStore);
var
  host, port: RawUtf8;
  password: SpiUtf8;
  own: ISecretStore;
  number: integer;
begin
  inherited Create;
  host := '';
  port := SplitRight(aAddress, ':', @host);
  number := GetInteger(pointer(port));
  if (host = '') or
     (number <= 0) or
     (number > 65535) then
    EGraphMcp.RaiseUtf8('[%] should be the address and the port of a graphd, ' +
      'e.g. %:8941', [aAddress, GRAPH_LOCAL]);
  if not aHttps and
     (host <> GRAPH_LOCAL) and
     not IdemPropNameU(host, 'localhost') then
    EGraphMcp.RaiseUtf8('[%] is not this computer: it is only reached with ' +
      'https', [host]);
  own := aSecrets;
  if own = nil then
    own := TEnvSecrets.Create('');
  if (aUser = '') or
     (aPasswordEnv = '') or
     not own.Get(aPasswordEnv, password) then
    EGraphMcp.RaiseUtf8('A user is needed, and the name of the environment ' +
      'variable which has its password: [%] has none', [aPasswordEnv]);
  try
    fClient := TGraphClient.Create(host, number, aUser, password, aHttps);
  finally
    FillZero(password);
  end;
end;

destructor TGraphRemote.Destroy;
begin
  fClient.Free;
  inherited Destroy;
end;

procedure TGraphRemote.Open(out aService: IGraphService; out aKeep: IInterface);
begin
  aService := fClient.Service;
  aKeep := nil;
end;


{ TGraphMcpServer }

constructor TGraphMcpServer.Create(const aSource: IGraphSource;
  aScopes: TGraphMcpScopes);
begin
  inherited Create;
  fScopes := aScopes;
  fServer := TMcpServer.Create('harness-graphs', '1.0');
  fToolCount := RegisterGraphTools(fServer, aSource, aScopes);
end;

destructor TGraphMcpServer.Destroy;
begin
  // no call may be executed once its tools are freed
  if fHttp <> nil then
    fHttp.Stop;
  fHttp.Free;
  fServer.Free;
  FillZero(fToken);
  inherited Destroy;
end;

procedure TGraphMcpServer.NeedToken(const aToken: SpiUtf8);
begin
  if aToken = '' then
    EGraphMcp.RaiseUtf8('%.NeedToken needs a token', [self]);
  if fServer.IsProtected or
     (fHttp <> nil) then
    EGraphMcp.RaiseUtf8('%.NeedToken is for a server which is not started ' +
      'and has no Protect', [self]);
  fToken := aToken;
  UniqueString(fToken);
end;

procedure TGraphMcpServer.Protect(const aVerifier: IMcpTokenVerifier;
  const aResource: RawUtf8; const aIssuers: TRawUtf8DynArray);
begin
  if aVerifier = nil then
    EGraphMcp.RaiseUtf8('%.Protect needs what checks the tokens', [self]);
  if fToken <> '' then
    EGraphMcp.RaiseUtf8('%.Protect can not be used with NeedToken', [self]);
  fServer.TokenVerifier := aVerifier;
  fServer.AuthResource := aResource;
  fServer.AuthorizationServers := aIssuers;
  fServer.ScopesSupported := GraphScopes(fScopes);
end;

procedure TGraphMcpServer.StartHttp(aPort: integer; const aListen: RawUtf8);
begin
  if not fServer.IsProtected then
    CheckMcpListen(aListen);
  if (aPort <= 0) or
     (aPort > 65535) then
    EGraphMcp.RaiseUtf8('% is not a port for the agents', [aPort]);
  if fHttp <> nil then
    EGraphMcp.RaiseUtf8('% is already started', [self]);
  fServer.Start;
  fHttp := TGraphMcpHttp.Create(fServer);
  try
    fHttp.Port := aPort;
    fListen := GRAPH_LOCAL;
    if fServer.IsProtected and
       (aListen <> '') then
      fListen := aListen;
    fHttp.BindAddress := fListen;
    fHttp.Caller := fCaller;
    fHttp.OnOtherUri := fOnOtherUri;
    if fToken <> '' then
      fHttp.NeedToken(fToken);
    fHttp.Start;
  except
    FreeAndNil(fHttp);
    raise;
  end;
end;

procedure TGraphMcpServer.StartHttpAnywhere;
var
  i: integer;
begin
  for i := 1 to 50 do
    try
      // the range no service is registered in
      StartHttp(49152 + Random32(16000));
      exit;
    except
      on E: EGraphMcp do
        raise;
      on Exception do
        ; // this port is taken: try another one
    end;
  EGraphMcp.RaiseUtf8('%: no port of % is free', [self, GRAPH_LOCAL]);
end;

procedure TGraphMcpServer.RunStdio;
begin
  if fServer.IsProtected then
    // nobody could give its token there
    EGraphMcp.RaiseUtf8('%: stdio has no token', [self]);
  fServer.Start;
  RunMcpStdio(fServer);
end;

function TGraphMcpServer.Url: RawUtf8;
begin
  if fHttp = nil then
    result := ''
  else
    FormatUtf8('http://%:%%', [fListen, fHttp.Port, MCP_ENDPOINT],
      result);
end;


{ TGraphFile }

type
  /// the graphs of a file which belongs to another program
  // - a run which is not ended is left as it is
  TReadGraphs = class(TGraphRepositoryOrm, IGraphRepository)
  public
    function RunningRuns: TInt64DynArray;
    procedure CloseRuns;
  end;

  /// a database which SQLite3 itself refuses to write
  TReadDatabase = class(THarnessDatabase)
  protected
    procedure CheckTable(aTable: TOrmClass);
  public
    constructor Create(const aFile: TFileName); reintroduce;
  end;

  /// the network and the mails of nodes which are never executed
  TNoPort = class(TInterfacedObject, IHttpPort, IMailPort)
  public
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
    procedure Send(const aMail: TMailMessage);
  end;

  /// all that a service needs, for the time of a call
  TReadGraph = class(TInterfacedObject)
  protected
    fDatabase: TReadDatabase;
    fRegistry: TNodeRegistry;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fService: IGraphService;
  public
    constructor Create(const aFile: TFileName); reintroduce;
    destructor Destroy; override;
  end;

function TReadGraphs.RunningRuns: TInt64DynArray;
begin
  result := nil;
end;

procedure TReadGraphs.CloseRuns;
begin
  // the application which executes them does it
end;

constructor TReadDatabase.Create(const aFile: TFileName);
var
  db: TSqlDatabase;
begin
  // not the inherited one, which makes the tables and the indexes
  try
    db := TSqlDatabase.Create(aFile, '', SQLITE_OPEN_READONLY);
  except
    on ESqlite3Exception do
      EGraph.RaiseU('The database can not be read now. A program which uses ' +
        'it keeps it for itself: close this program, or give the address of ' +
        'a graphd with --server');
  end;
  fRest := TRestServerDB.Create(TOrmModel.Create([
    TOrmFileBlob, TOrmTreeManifest, TOrmAgentSession,
    TOrmFlow, TOrmFlowStep, TOrmGraph, TOrmGraphRun, TOrmSecret,
    TOrmTriggerState, TOrmGraphVersion], 'graphs'), db, {auth=}false, {owndb=}true);
  fRest.Model.Owner := fRest;
  fRest.Model.SetVariantFieldsDocVariantOptions(JSON_FAST_FLOAT);
  CheckTable(TOrmGraph);
  CheckTable(TOrmGraphRun);
  CheckTable(TOrmGraphVersion);
  fOrm := fRest.Orm;
  fTrees := TTreeRepositoryOrm.Create(fOrm);
  fSessions := TSessionRepositoryOrm.Create(fOrm);
  fFlows := TFlowRepositoryOrm.Create(fOrm);
  fGraphs := TReadGraphs.Create(fOrm);
  fVersions := TGraphVersionsOrm.Create(fOrm);
end;

procedure TReadDatabase.CheckTable(aTable: TOrmClass);
var
  sql: RawUtf8;
begin
  // a missing column would be answered as "no graph"
  sql := FormatUtf8('select % from % limit 0',
    [aTable.OrmProps.SqlTableRetrieveAllFields, aTable.SqlTableName]);
  if not fRest.DB.ExecuteNoException(sql) then
    EGraph.RaiseUtf8('The database has not the table % of this version: ' +
      'open it once with its application', [aTable.SqlTableName]);
end;

procedure TNoPort.Call(const aCall: THttpCall; out aReply: THttpReply);
begin
  EGraph.RaiseU('No graph is executed here');
end;

procedure TNoPort.CallPublic(const aCall: THttpCall; out aReply: THttpReply);
begin
  EGraph.RaiseU('No graph is executed here');
end;

procedure TNoPort.Send(const aMail: TMailMessage);
begin
  EGraph.RaiseU('No graph is executed here');
end;

constructor TReadGraph.Create(const aFile: TFileName);
var
  none: TNoPort;
  http: IHttpPort;
  mail: IMailPort;
  folder: TFileName;
begin
  inherited Create;
  fDatabase := TReadDatabase.Create(aFile);
  fRegistry := TNodeRegistry.Create;
  fRunner := TAgentRunner.Create(nil);
  fStage := TAgentStage.Create(fRunner, fDatabase.Trees, fDatabase.Sessions);
  none := TNoPort.Create;
  http := none;
  mail := none;
  // only kept by the kinds of files, which are not executed
  folder := ExtractFilePath(aFile);
  RegisterBaseNodes(fRegistry, http, fStage);
  RegisterPortNodes(fRegistry, mail, folder, http);
  RegisterSoundNodes(fRegistry, folder);
  fRegistry.Register(TSubGraphNode.Create(fDatabase.Graphs, fDatabase.Flows,
    fRegistry));
  fService := TGraphService.Create(fDatabase, fRegistry);
end;

destructor TReadGraph.Destroy;
begin
  fService := nil;
  fRegistry.Free;
  fStage.Free;
  fRunner.Free;
  fDatabase.Free;
  inherited Destroy;
end;

constructor TGraphFile.Create(const aFile: TFileName);
var
  f: THandle;
  head: array[0..15] of AnsiChar;
  valid: boolean;
begin
  inherited Create;
  fFile := ExpandFileName(aFile);
  valid := false;
  f := FileOpen(fFile, fmOpenReadShared);
  if ValidHandle(f) then
  begin
    valid := (FileRead(f, head, SizeOf(head)) = SizeOf(head)) and
             CompareMem(@head, PAnsiChar('SQLite format 3'), SizeOf(head));
    FileClose(f);
  end;
  if not valid then
    EGraphMcp.RaiseUtf8('% is not a database of graphs', [fFile]);
end;

procedure TGraphFile.Open(out aService: IGraphService; out aKeep: IInterface);
var
  graphs: TReadGraph;
begin
  graphs := TReadGraph.Create(fFile);
  aKeep := graphs;
  aService := graphs.fService;
end;

end.
