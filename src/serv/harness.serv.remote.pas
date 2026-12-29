/// IGraphService over HTTP, between a server and its editors
// - part of the harness2-pascal project
unit harness.serv.remote;

{
  *****************************************************************************

    TGraphServer publishes the IGraphService of a process, and TGraphClient is
    the same interface for another process: an editor does not know which one
    it talks to.

    One user, with a password, may call the service. The server listens on
    this machine only unless another address is given. The requests are
    signed but not encrypted: over a network, use a tunnel or a TLS proxy.

    A client is not woken up by the events of a run: it asks them.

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
  mormot.core.variants,
  mormot.core.interfaces,
  mormot.orm.base,
  mormot.orm.core,
  mormot.rest.core,
  mormot.rest.client,
  mormot.rest.server,
  mormot.rest.memserver,
  mormot.rest.http.client,
  mormot.rest.http.server,
  mormot.soa.core,
  harness.dom.graph,
  harness.serv.graph;

const
  /// the first part of the address of the service
  GRAPH_ROOT = 'harness';
  /// the address of this machine for itself
  GRAPH_LOCAL = '127.0.0.1';
  /// every address of this machine
  GRAPH_ALL = '0.0.0.0';
  /// how many runs a TGraphGate remembers the graph of
  GATE_RUNS = 20000;

type
  /// exception raised when a server can not be started or reached
  EGraphRemote = class(ESynException);

  /// what a user of a server may do
  // - grViewer reads the graphs and their runs
  // - grOperator also starts what is published, answers the approvals and
  // stops a run
  // - grEditor also writes the graphs, and reads the names of what is stored
  // for them: its graphs may use any stored secret or credential, where
  // these may be sent
  // - grAdmin also writes the secrets and the credentials, and forgets runs
  TGraphRole = (
    grViewer,
    grOperator,
    grEditor,
    grAdmin);

  /// one user of a server
  TGraphUser = record
    Name: RawUtf8;
    Password: SpiUtf8;
    Role: TGraphRole;
  end;
  TGraphUserDynArray = array of TGraphUser;

  /// what TGraphServer publishes: the service, for the user who calls
  // - a graph which a user who is not an administrator writes first is its
  // own: the other users do not see it, its runs or its name, until it is
  // shared; an administrator sees them all, and what it writes first belongs
  // to nobody, so everyone sees it
  // - the stored secrets and credentials are those of the server: a graph
  // of any editor may use them
  TGraphGate = class(TInterfacedObject, IGraphService)
  protected
    fService: TGraphService;
    fKeep: IGraphService;
    fGraphs: IGraphRepository;
    fNames: TRawUtf8DynArray;
    fRoles: array of TGraphRole;
    fSafe: TLightLock;
    fRuns: TInt64DynArray;
    fRunGraphs: TRawUtf8DynArray;
    procedure Who(out aUser: RawUtf8; out aAdmin: boolean);
    function Sees(const aUser: RawUtf8; aAdmin: boolean;
      const aGraph: RawUtf8): boolean;
    function SeesRun(const aUser: RawUtf8; aAdmin: boolean;
      aRun: Int64): boolean;
    procedure Need(const aGraph: RawUtf8);
    procedure NeedRun(aRun: Int64);
  public
    constructor Create(aService: TGraphService;
      const aUsers: TGraphUserDynArray); reintroduce;
    // IGraphService methods
    function Catalog: variant;
    function Validate(const aGraph: variant): TRawUtf8DynArray;
    procedure Save(const aName: RawUtf8; const aGraph: variant);
    function Load(const aName: RawUtf8): variant;
    function Names: TRawUtf8DynArray;
    function Remove(const aName: RawUtf8): boolean;
    function List: variant;
    procedure Activate(const aName: RawUtf8; aActive: boolean);
    procedure Share(const aName: RawUtf8; aShared: boolean);
    procedure Publish(const aName: RawUtf8);
    procedure Discard(const aName: RawUtf8);
    function StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    function Events(aRun: Int64; aAfter: integer): variant;
    function Run(aRun: Int64): variant;
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    function Active: TInt64DynArray;
    function SecretNames: TRawUtf8DynArray;
    function CanStoreSecrets: boolean;
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function TriggerStates(const aGraph: RawUtf8): variant;
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function Credentials: variant;
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
  end;

  /// publishes an IGraphService
  TGraphServer = class
  protected
    fRest: TRestServerFullMemory;
    fHttp: TRestHttpServer;
    fGate: IGraphService;
    function OnError(Ctxt: TRestServerUriContext; E: Exception): boolean;
  public
    /// aService is the service of this process, which should outlive this
    // - aAddress is GRAPH_LOCAL by default, GRAPH_ALL, or one address of this
    // machine
    // - raise EGraphRemote without a user name and a password of at least 12
    // characters
    constructor Create(aService: TGraphService; const aUser: RawUtf8;
      const aPassword: SpiUtf8; aPort: integer;
      const aAddress: RawUtf8 = GRAPH_LOCAL); reintroduce;
    /// several users, each with its role
    // - raise EGraphRemote without a user, for a name given twice, or for a
    // password of less than 12 characters
    constructor CreateFor(aService: TGraphService;
      const aUsers: TGraphUserDynArray; aPort: integer;
      const aAddress: RawUtf8 = GRAPH_LOCAL);
    destructor Destroy; override;
  end;

  /// IGraphService over the calls to a server
  // - each result is first stored here, and what the server refused is
  // raised as EGraph, with its message
  TGraphProxy = class(TInterfacedObject, IGraphService)
  protected
    fRemote: IGraphService;
    procedure Fail(E: Exception);
  public
    constructor Create(const aRemote: IGraphService); reintroduce;
    // IGraphService methods
    function Catalog: variant;
    function Validate(const aGraph: variant): TRawUtf8DynArray;
    procedure Save(const aName: RawUtf8; const aGraph: variant);
    function Load(const aName: RawUtf8): variant;
    function Names: TRawUtf8DynArray;
    function Remove(const aName: RawUtf8): boolean;
    function List: variant;
    procedure Activate(const aName: RawUtf8; aActive: boolean);
    procedure Share(const aName: RawUtf8; aShared: boolean);
    procedure Publish(const aName: RawUtf8);
    procedure Discard(const aName: RawUtf8);
    function StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    function Events(aRun: Int64; aAfter: integer): variant;
    function Run(aRun: Int64): variant;
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    function Active: TInt64DynArray;
    function SecretNames: TRawUtf8DynArray;
    function CanStoreSecrets: boolean;
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function TriggerStates(const aGraph: RawUtf8): variant;
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function Credentials: variant;
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
  end;

  /// the IGraphService of a server
  TGraphClient = class
  protected
    fClient: TRestHttpClientSocket;
    fService: IGraphService;
  public
    /// raise EGraphRemote if the server is not reached, or refuses this user
    constructor Create(const aHost: RawUtf8; aPort: integer;
      const aUser: RawUtf8; const aPassword: SpiUtf8;
      aHttps: boolean = false); reintroduce;
    destructor Destroy; override;
    property Service: IGraphService
      read fService;
  end;


/// 'viewer', 'operator', 'editor' or 'admin'
function GraphRoleFromText(const aText: RawUtf8; out aRole: TGraphRole): boolean;

/// the methods of IGraphService which a role may call - nil for grAdmin,
// which may call them all
function GraphRoleMethods(aRole: TGraphRole): TRawUtf8DynArray;

implementation

{ TGraphServer }

const
  GROUP_NAME: array[TGraphRole] of RawUtf8 = (
    'GraphViewer', 'GraphOperator', 'GraphEditor', 'GraphAdmin');
  // what each role adds to the one before: a method which is in none is
  // for grAdmin only
  ROLE_METHODS: array[grViewer .. grEditor] of RawUtf8 = (
    'Catalog,Validate,Load,Names,List,Events,Run,Runs,Active,TriggerStates,' +
    'CanStoreSecrets',
    'Start,Decide,Stop',
    'Save,Remove,Activate,Share,Publish,Discard,StartDraft,StartUpTo,' +
    'FieldChoices,' +
    'SecretNames,SecretHosts,Credentials');

function GraphRoleFromText(const aText: RawUtf8; out aRole: TGraphRole): boolean;
begin
  result := true;
  if IdemPropNameU(aText, 'viewer') then
    aRole := grViewer
  else if IdemPropNameU(aText, 'operator') then
    aRole := grOperator
  else if IdemPropNameU(aText, 'editor') then
    aRole := grEditor
  else if IdemPropNameU(aText, 'admin') then
    aRole := grAdmin
  else
    result := false;
end;

function GraphRoleMethods(aRole: TGraphRole): TRawUtf8DynArray;
var
  r: TGraphRole;
  all: RawUtf8;
begin
  result := nil;
  if aRole = grAdmin then
    exit;
  all := '';
  for r := grViewer to aRole do
    if all = '' then
      all := ROLE_METHODS[r]
    else
      all := all + ',' + ROLE_METHODS[r];
  CsvToRawUtf8DynArray(pointer(all), result);
end;

constructor TGraphServer.Create(aService: TGraphService; const aUser: RawUtf8;
  const aPassword: SpiUtf8; aPort: integer; const aAddress: RawUtf8);
var
  users: TGraphUserDynArray;
begin
  users := nil;
  SetLength(users, 1);
  users[0].Name := aUser;
  users[0].Password := aPassword;
  users[0].Role := grAdmin;
  try
    CreateFor(aService, users, aPort, aAddress);
  finally
    FillZero(users[0].Password);
  end;
end;

constructor TGraphServer.CreateFor(aService: TGraphService;
  const aUsers: TGraphUserDynArray; aPort: integer; const aAddress: RawUtf8);
var
  user: TAuthUser;
  group: TAuthGroup;
  address: RawUtf8;
  names: TRawUtf8DynArray;
  i, j: PtrInt;
  role: TGraphRole;
  factory: TServiceFactoryServerAbstract;
begin
  inherited Create;
  if aUsers = nil then
    EGraphRemote.RaiseUtf8('%: a user and a password of at least 12 ' +
      'characters are required', [self]);
  for i := 0 to high(aUsers) do
  begin
    if (aUsers[i].Name = '') or
       (length(aUsers[i].Password) < 12) then
      EGraphRemote.RaiseUtf8('%: a user and a password of at least 12 ' +
        'characters are required', [self]);
    for j := 0 to i - 1 do
      if IdemPropNameU(aUsers[j].Name, aUsers[i].Name) then
        EGraphRemote.RaiseUtf8('%: the user [%] is given twice', [self,
          aUsers[i].Name]);
  end;
  fRest := TRestServerFullMemory.CreateWithOwnModel([TAuthGroup, TAuthUser],
    {authentication=}true, GRAPH_ROOT);
  fRest.Server.CreateMissingTables;
  // the users every such server has are known by everyone
  names := nil;
  fRest.Orm.OneFieldValues(TAuthUser, 'LogonName', '', names);
  for i := 0 to high(names) do
    fRest.Orm.Delete(TAuthUser, 'LogonName=?', [names[i]]);
  // a group for each role, with what a plain user of the framework may do
  group := TAuthGroup.Create;
  try
    if not fRest.Orm.Retrieve('Ident=?', [], ['User'], group) then
      EGraphRemote.RaiseUtf8('%: the groups could not be read', [self]);
    for role := low(role) to high(role) do
    begin
      group.IDValue := 0;
      group.Ident := GROUP_NAME[role];
      if fRest.Orm.Add(group, {senddata=}true) = 0 then
        EGraphRemote.RaiseUtf8('%: a group could not be stored', [self]);
    end;
  finally
    group.Free;
  end;
  for i := 0 to high(aUsers) do
  begin
    user := TAuthUser.Create;
    try
      user.LogonName := aUsers[i].Name;
      user.DisplayName := aUsers[i].Name;
      user.PasswordPlain := aUsers[i].Password;
      user.GroupRights := pointer(PtrInt(fRest.Orm.MainFieldID(TAuthGroup,
        GROUP_NAME[aUsers[i].Role])));
      if fRest.Orm.Add(user, {senddata=}true) = 0 then
        EGraphRemote.RaiseUtf8('%: the user could not be stored', [self]);
    finally
      user.Free;
    end;
  end;
  // nothing is allowed which is not said here
  // each call is answered for its user
  fGate := TGraphGate.Create(aService, aUsers);
  factory := fRest.ServiceDefine(fGate as TInterfacedObject, [IGraphService]);
  factory.DenyAll;
  factory.AllowAllByName([GROUP_NAME[grAdmin]]);
  for role := grViewer to grEditor do
    factory.AllowByName(GraphRoleMethods(role), [GROUP_NAME[role]]);
  fRest.OnErrorUri := OnError;
  address := aAddress;
  if address = '' then
    address := GRAPH_LOCAL;
  fHttp := TRestHttpServer.Create(FormatUtf8('%:%', [address, aPort]),
    [fRest], '+', useHttpSocket);
end;
function TGraphServer.OnError(Ctxt: TRestServerUriContext;
  E: Exception): boolean;
begin
  // what a graph did wrong is said to its user, and nothing else
  result := not (E is EGraph);
  if not result then
    Ctxt.Error('%', [E.Message], HTTP_BADREQUEST);
end;

destructor TGraphServer.Destroy;
begin
  fHttp.Free;
  fRest.Free;
  fGate := nil;
  inherited Destroy;
end;


{ TGraphGate }

constructor TGraphGate.Create(aService: TGraphService;
  const aUsers: TGraphUserDynArray);
var
  i: PtrInt;
begin
  inherited Create;
  fService := aService;
  fKeep := aService;
  fGraphs := aService.Database.Graphs;
  SetLength(fNames, length(aUsers));
  SetLength(fRoles, length(aUsers));
  for i := 0 to high(aUsers) do
  begin
    fNames[i] := aUsers[i].Name;
    fRoles[i] := aUsers[i].Role;
  end;
end;

procedure TGraphGate.Who(out aUser: RawUtf8; out aAdmin: boolean);
var
  context: PServiceRunningContext;
  i: PtrInt;
begin
  // only a call of a user who logged in comes here
  aUser := '';
  context := ServiceRunningContext;
  if (context <> nil) and
     (context^.Request <> nil) then
    aUser := context^.Request.SessionUserName;
  i := FindPropName(fNames, aUser);
  if (aUser = '') or
     (i < 0) then
    EGraph.RaiseU('This call comes from no user of this server');
  aUser := fNames[i];
  aAdmin := fRoles[i] = grAdmin;
end;

function TGraphGate.Sees(const aUser: RawUtf8; aAdmin: boolean;
  const aGraph: RawUtf8): boolean;
var
  owner: RawUtf8;
  shared: boolean;
begin
  // a name which is not taken hides nothing
  result := aAdmin or
            not fGraphs.GraphOwner(aGraph, owner, shared) or
            shared or
            IdemPropNameU(owner, aUser);
end;

procedure TGraphGate.Need(const aGraph: RawUtf8);
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  // as if it was not there
  if not Sees(user, admin, aGraph) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aGraph]);
end;

function TGraphGate.SeesRun(const aUser: RawUtf8; aAdmin: boolean;
  aRun: Int64): boolean;
var
  graph: RawUtf8;
  i: PtrInt;
begin
  result := aAdmin;
  if result then
    exit;
  // the graph of a run does not change
  graph := '';
  fSafe.Lock;
  i := Int64ScanIndex(pointer(fRuns), length(fRuns), aRun);
  if i >= 0 then
    graph := fRunGraphs[i];
  fSafe.UnLock;
  if i < 0 then
  begin
    graph := fService.GraphOf(aRun);
    if graph = '' then
    begin
      // no such run: the service says so
      result := true;
      exit;
    end;
    fSafe.Lock;
    if length(fRuns) >= GATE_RUNS then
    begin
      fRuns := nil;
      fRunGraphs := nil;
    end;
    AddInt64(fRuns, aRun);
    AddRawUtf8(fRunGraphs, graph);
    fSafe.UnLock;
  end;
  result := Sees(aUser, aAdmin, graph);
end;

procedure TGraphGate.NeedRun(aRun: Int64);
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if not SeesRun(user, admin, aRun) then
    EGraph.RaiseUtf8('Unknown run %', [aRun]);
end;

function TGraphGate.Catalog: variant;
begin
  result := fService.Catalog;
end;

function TGraphGate.Validate(const aGraph: variant): TRawUtf8DynArray;
begin
  result := fService.Validate(aGraph);
end;

procedure TGraphGate.Save(const aName: RawUtf8; const aGraph: variant);
var
  user, owner, called: RawUtf8;
  admin, shared, known: boolean;
  nodes, node: PDocVariantData;
  i: PtrInt;
begin
  Who(user, admin);
  known := fGraphs.GraphOwner(aName, owner, shared);
  if not Sees(user, admin, aName) then
    EGraph.RaiseUtf8('The name [%] is taken: choose another one', [aName]);
  if not admin then
  begin
    // a graph can not execute what its writer may not see
    nodes := _Safe(aGraph)^.A['nodes'];
    for i := 0 to nodes^.Count - 1 do
    begin
      node := _Safe(nodes^.Values[i]);
      if node^.U['kind'] <> 'graph.run' then
        continue;
      called := TrimU(node^.O['params']^.U['graph']);
      if PosEx('{{', called) > 0 then
        EGraph.RaiseUtf8('[%] should name the graph it calls: on this ' +
          'server, only an administrator may compute this name',
          [node^.U['id']]);
      if (called <> '') and
         not Sees(user, admin, called) then
        EGraph.RaiseUtf8('[%] calls an unknown graph [%]', [node^.U['id'],
          called]);
    end;
  end;
  fService.Save(aName, aGraph);
  // what an administrator writes first is for everyone, until it says no
  if not known and
     not admin then
    fGraphs.SetGraphOwner(aName, user, {shared=}false);
end;

function TGraphGate.Load(const aName: RawUtf8): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if Sees(user, admin, aName) then
    result := fService.Load(aName)
  else
    SetVariantNull(result);
end;

function TGraphGate.Names: TRawUtf8DynArray;
var
  user: RawUtf8;
  admin: boolean;
  all: TRawUtf8DynArray;
  i: PtrInt;
begin
  Who(user, admin);
  all := fService.Names;
  result := nil;
  for i := 0 to high(all) do
    if Sees(user, admin, all[i]) then
      AddRawUtf8(result, all[i]);
end;

function TGraphGate.Remove(const aName: RawUtf8): boolean;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  result := Sees(user, admin, aName) and
            fService.Remove(aName);
end;

function TGraphGate.List: variant;
var
  user: RawUtf8;
  admin: boolean;
  all: variant;
  one: PDocVariantData;
  i: PtrInt;
begin
  Who(user, admin);
  all := fService.List;
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  for i := 0 to _Safe(all)^.Count - 1 do
  begin
    one := _Safe(_Safe(all)^.Values[i]);
    if not admin and
       (one^.U['owner'] <> '') and
       not one^.B['shared'] and
       not IdemPropNameU(one^.U['owner'], user) then
      continue;
    // who may say whether the other users see it
    one^.AddValue('canShare', admin or
      IdemPropNameU(one^.U['owner'], user));
    if one^.U['owner'] = '' then
      one^.AddValue('shared', true);
    TDocVariantData(result).AddItem(_Safe(all)^.Values[i]);
  end;
end;

procedure TGraphGate.Activate(const aName: RawUtf8; aActive: boolean);
begin
  Need(aName);
  fService.Activate(aName, aActive);
end;

procedure TGraphGate.Share(const aName: RawUtf8; aShared: boolean);
var
  user, owner: RawUtf8;
  admin, shared: boolean;
begin
  Who(user, admin);
  if not fGraphs.GraphOwner(aName, owner, shared) or
     not Sees(user, admin, aName) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
  if not admin and
     not IdemPropNameU(owner, user) then
    EGraph.RaiseUtf8('[%] is not yours: its owner or an administrator ' +
      'shares it', [aName]);
  // what belonged to nobody is the one of who keeps it for itself
  if owner = '' then
    owner := user;
  if not fGraphs.SetGraphOwner(aName, owner, aShared) then
    EGraph.RaiseUtf8('[%] could not be changed', [aName]);
end;

procedure TGraphGate.Publish(const aName: RawUtf8);
begin
  Need(aName);
  fService.Publish(aName);
end;

procedure TGraphGate.Discard(const aName: RawUtf8);
begin
  Need(aName);
  fService.Discard(aName);
end;

function TGraphGate.StartDraft(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  Need(aName);
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.StartDraft(aName, aInput, aRun);
end;

function TGraphGate.Prune(aKeep: integer): integer;
begin
  result := fService.Prune(aKeep);
end;

function TGraphGate.Start(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  Need(aName);
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.Start(aName, aInput, aRun);
end;

function TGraphGate.StartUpTo(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8): Int64;
begin
  Need(aName);
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.StartUpTo(aName, aInput, aRun, aNode);
end;

procedure TGraphGate.Decide(aRun: Int64; const aNode: RawUtf8;
  aApproved: boolean; const aNote: RawUtf8);
begin
  NeedRun(aRun);
  fService.Decide(aRun, aNode, aApproved, aNote);
end;

procedure TGraphGate.Stop(aRun: Int64);
begin
  NeedRun(aRun);
  fService.Stop(aRun);
end;

function TGraphGate.Events(aRun: Int64; aAfter: integer): variant;
begin
  NeedRun(aRun);
  result := fService.Events(aRun, aAfter);
end;

function TGraphGate.Run(aRun: Int64): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if SeesRun(user, admin, aRun) then
    result := fService.Run(aRun)
  else
    SetVariantNull(result);
end;

function TGraphGate.Runs(const aName: RawUtf8; aLimit: integer): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if Sees(user, admin, aName) then
    result := fService.Runs(aName, aLimit)
  else
  begin
    VarClear(result);
    TDocVariantData(result).InitFast(dvArray);
  end;
end;

function TGraphGate.Active: TInt64DynArray;
var
  user: RawUtf8;
  admin: boolean;
  all: TInt64DynArray;
  i: PtrInt;
begin
  Who(user, admin);
  all := fService.Active;
  result := nil;
  for i := 0 to high(all) do
    if SeesRun(user, admin, all[i]) then
      AddInt64(result, all[i]);
end;

function TGraphGate.SecretNames: TRawUtf8DynArray;
begin
  result := fService.SecretNames;
end;

function TGraphGate.CanStoreSecrets: boolean;
begin
  result := fService.CanStoreSecrets;
end;

procedure TGraphGate.SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
begin
  fService.SetSecret(aName, aValue);
end;

procedure TGraphGate.SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
begin
  fService.SetSecretFor(aName, aValue, aHosts);
end;

function TGraphGate.TriggerStates(const aGraph: RawUtf8): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if Sees(user, admin, aGraph) then
    result := fService.TriggerStates(aGraph)
  else
    SetVariantNull(result);
end;

function TGraphGate.FieldChoices(const aKind, aField: RawUtf8;
  const aParams: variant): variant;
begin
  result := fService.FieldChoices(aKind, aField, aParams);
end;

function TGraphGate.SecretHosts(const aName: RawUtf8): RawUtf8;
begin
  result := fService.SecretHosts(aName);
end;

function TGraphGate.Credentials: variant;
begin
  result := fService.Credentials;
end;

procedure TGraphGate.SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
  const aHosts: RawUtf8);
begin
  fService.SetCredential(aName, aFields, aHosts);
end;

function TGraphGate.RemoveCredential(const aName: RawUtf8): boolean;
begin
  result := fService.RemoveCredential(aName);
end;

function TGraphGate.ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
begin
  result := fService.ConsentUrl(aName, aRedirect);
end;

function TGraphGate.ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
begin
  result := fService.ConsentCode(aState, aCode);
end;

function TGraphGate.RemoveSecret(const aName: RawUtf8): boolean;
begin
  result := fService.RemoveSecret(aName);
end;


{ TGraphProxy }

constructor TGraphProxy.Create(const aRemote: IGraphService);
begin
  inherited Create;
  fRemote := aRemote;
end;

procedure TGraphProxy.Fail(E: Exception);
var
  text, said: RawUtf8;
  i: PtrInt;
begin
  StringToUtf8(E.Message, text);
  said := '';
  i := PosEx('{', text);
  if i > 0 then
    said := _Safe(_Json(copy(text, i, PosEx('}', text, i) - i + 1),
      JSON_FAST))^.U['errorText'];
  if said = '' then
    said := FormatUtf8('The server did not answer as expected (%)',
      [E.ClassType]);
  EGraph.RaiseU(said);
end;

function TGraphProxy.Catalog: variant;
begin
  try
    result := fRemote.Catalog;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Validate(const aGraph: variant): TRawUtf8DynArray;
begin
  try
    result := fRemote.Validate(aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Save(const aName: RawUtf8; const aGraph: variant);
begin
  try
    fRemote.Save(aName, aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Load(const aName: RawUtf8): variant;
begin
  try
    result := fRemote.Load(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Names: TRawUtf8DynArray;
begin
  try
    result := fRemote.Names;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Remove(const aName: RawUtf8): boolean;
begin
  try
    result := fRemote.Remove(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.List: variant;
begin
  try
    result := fRemote.List;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Activate(const aName: RawUtf8; aActive: boolean);
begin
  try
    fRemote.Activate(aName, aActive);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Share(const aName: RawUtf8; aShared: boolean);
begin
  try
    fRemote.Share(aName, aShared);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Publish(const aName: RawUtf8);
begin
  try
    fRemote.Publish(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Discard(const aName: RawUtf8);
begin
  try
    fRemote.Discard(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
begin
  result := 0;
  try
    result := fRemote.StartDraft(aName, aInput, aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Prune(aKeep: integer): integer;
begin
  try
    result := fRemote.Prune(aKeep);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
begin
  try
    result := fRemote.Start(aName, aInput, aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
begin
  try
    result := fRemote.StartUpTo(aName, aInput, aRun, aNode);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
begin
  try
    fRemote.Decide(aRun, aNode, aApproved, aNote);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Stop(aRun: Int64);
begin
  try
    fRemote.Stop(aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Events(aRun: Int64; aAfter: integer): variant;
begin
  try
    result := fRemote.Events(aRun, aAfter);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Run(aRun: Int64): variant;
begin
  try
    result := fRemote.Run(aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Runs(const aName: RawUtf8; aLimit: integer): variant;
begin
  try
    result := fRemote.Runs(aName, aLimit);
  except
    on E: Exception do
      Fail(E);
  end;
end;


function TGraphProxy.Active: TInt64DynArray;
begin
  try
    result := fRemote.Active;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CanStoreSecrets: boolean;
begin
  try
    result := fRemote.CanStoreSecrets;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SecretNames: TRawUtf8DynArray;
begin
  try
    result := fRemote.SecretNames;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
begin
  try
    fRemote.SetSecret(aName, aValue);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
begin
  try
    fRemote.SetSecretFor(aName, aValue, aHosts);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.TriggerStates(const aGraph: RawUtf8): variant;
begin
  try
    result := fRemote.TriggerStates(aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.FieldChoices(const aKind, aField: RawUtf8;
  const aParams: variant): variant;
begin
  try
    result := fRemote.FieldChoices(aKind, aField, aParams);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SecretHosts(const aName: RawUtf8): RawUtf8;
begin
  try
    result := fRemote.SecretHosts(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Credentials: variant;
begin
  try
    result := fRemote.Credentials;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetCredential(const aName: RawUtf8;
  const aFields: SpiUtf8; const aHosts: RawUtf8);
begin
  try
    fRemote.SetCredential(aName, aFields, aHosts);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RemoveCredential(const aName: RawUtf8): boolean;
begin
  try
    result := fRemote.RemoveCredential(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
begin
  try
    result := fRemote.ConsentUrl(aName, aRedirect);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
begin
  try
    result := fRemote.ConsentCode(aState, aCode);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RemoveSecret(const aName: RawUtf8): boolean;
begin
  try
    result := fRemote.RemoveSecret(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;


{ TGraphClient }

constructor TGraphClient.Create(const aHost: RawUtf8; aPort: integer;
  const aUser: RawUtf8; const aPassword: SpiUtf8; aHttps: boolean);
var
  remote: IGraphService;
begin
  inherited Create;
  fClient := TRestHttpClientSocket.CreateWithOwnModel(aHost,
    UInt32ToUtf8(aPort), GRAPH_ROOT, aHttps);
  if not fClient.SetUser(aUser, aPassword) then
    EGraphRemote.RaiseUtf8('% refused this user, or is not reached', [aHost]);
  fClient.ServiceDefine([IGraphService], sicShared);
  if not fClient.Services.Resolve(IGraphService, remote) then
    EGraphRemote.RaiseUtf8('% does not publish the graphs', [aHost]);
  fService := TGraphProxy.Create(remote);
end;

destructor TGraphClient.Destroy;
begin
  fService := nil;
  fClient.Free;
  inherited Destroy;
end;


initialization
  TInterfaceFactory.RegisterInterfaces([TypeInfo(IGraphService)]);

end.
