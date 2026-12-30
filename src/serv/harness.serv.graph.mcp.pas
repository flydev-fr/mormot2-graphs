/// a server of the Model Context Protocol, for the agents which read graphs
// - part of the harness2-pascal project
unit harness.serv.graph.mcp;

{
  *****************************************************************************

    - TGraphMcpServer: the tools over a service, for HTTP on this computer or
      for the program which started this one (stdio)
    - TGraphFile: the graphs of a database file, which is only read

    There is no login yet, so HTTP is refused on anything else than the
    loopback address. Protect() is where OAuth goes: it takes what checks the
    tokens, whichever library it is from.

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
  mormot.ai.mcp,
  mormot.ai.mcp.server,
  mormot.ai.mcp.stdio,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph.store,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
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
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools;

type
  /// exception raised when the server of the agents can not start
  EGraphMcp = class(ESynException);

  /// the tools of the graphs, over HTTP or stdio
  TGraphMcpServer = class
  protected
    fServer: TMcpServer;
    fHttp: TMcpStreamableHttpTransport;
    fScopes: TGraphMcpScopes;
    fToolCount: integer;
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
    /// listen to the agents of this computer, on http://127.0.0.1:aPort/mcp
    // - raise EGraphMcp if aListen is not the loopback address
    procedure StartHttp(aPort: integer; const aListen: RawUtf8 = GRAPH_LOCAL);
    /// serve the program which started this one, until it closes stdin
    // - nothing else may be written on stdout meanwhile
    procedure RunStdio;
    /// where StartHttp listens - '' if it does not
    function Url: RawUtf8;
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
      'is no login, so whoever reaches this port reads every graph',
      [GRAPH_LOCAL, aListen]);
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
  inherited Destroy;
end;

procedure TGraphMcpServer.Protect(const aVerifier: IMcpTokenVerifier;
  const aResource: RawUtf8; const aIssuers: TRawUtf8DynArray);
begin
  if aVerifier = nil then
    EGraphMcp.RaiseUtf8('%.Protect needs what checks the tokens', [self]);
  fServer.TokenVerifier := aVerifier;
  fServer.AuthResource := aResource;
  fServer.AuthorizationServers := aIssuers;
  fServer.ScopesSupported := GraphScopes(fScopes);
end;

procedure TGraphMcpServer.StartHttp(aPort: integer; const aListen: RawUtf8);
begin
  CheckMcpListen(aListen);
  if (aPort <= 0) or
     (aPort > 65535) then
    EGraphMcp.RaiseUtf8('% is not a port for the agents', [aPort]);
  if fHttp <> nil then
    EGraphMcp.RaiseUtf8('% is already started', [self]);
  fServer.Start;
  fHttp := TMcpStreamableHttpTransport.Create(fServer);
  try
    fHttp.Port := aPort;
    fHttp.BindAddress := GRAPH_LOCAL;
    fHttp.Start;
  except
    FreeAndNil(fHttp);
    raise;
  end;
end;

procedure TGraphMcpServer.RunStdio;
var
  transport: TMcpStdioTransport;
begin
  if fServer.IsProtected then
    // nobody could give its token there
    EGraphMcp.RaiseUtf8('%: stdio has no token', [self]);
  fServer.Start;
  transport := TMcpStdioTransport.Create(fServer);
  try
    transport.Start;
    while transport.IsActive do
      SleepHiRes(50);
  finally
    transport.Free;
  end;
end;

function TGraphMcpServer.Url: RawUtf8;
begin
  if fHttp = nil then
    result := ''
  else
    FormatUtf8('http://%:%%', [GRAPH_LOCAL, fHttp.Port, fHttp.Endpoint],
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
        'it keeps it for itself: close this program, or ask graphd by its ' +
        'McpPort');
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
