/// the service of the graphs, published over HTTP
// - part of the mormot2-graphs project
unit harness.serv.remote;

{
  *****************************************************************************

    TGraphServer publishes the IGraphService of a process to its users:
    - harness.serv.remote.gate: what each user may see and do
    - harness.serv.remote.guard: who tries the passwords too often
    - harness.serv.remote.client: the other end, in another process

    Its users, each with a password and a role, may call the service: what
    is kept of a password does not give it back, and the users can change
    while it runs. The server listens on this machine only unless another
    address is given. The requests are signed but not encrypted: over a
    network, use a tunnel or a TLS proxy.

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
  mormot.crypt.secure,
  mormot.crypt.other, // the BCrypt of the passwords is there
  mormot.rest.core,
  mormot.rest.server,
  mormot.rest.memserver,
  mormot.rest.http.server,
  mormot.soa.core,
  harness.dom.graph.value,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote.gate,
  harness.serv.remote.guard;

const
  /// the address of this machine for itself
  GRAPH_LOCAL = '127.0.0.1';
  /// every address of this machine
  GRAPH_ALL = '0.0.0.0';

type
  /// the REST server of the graphs
  TGraphRest = class(TRestServerFullMemory)
  public
    /// every user has to log in again
    procedure CloseSessions;
  end;

  /// publishes an IGraphService
  TGraphServer = class
  protected
    fRest: TGraphRest;
    fHttp: TRestHttpServer;
    fGate: IGraphService;
    fGateObj: TGraphGate;
    fStored: TRawUtf8DynArray;
    procedure Store(const aUsers: TGraphUserDynArray);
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
    // - aGuard counts the failures: one of its own by default
    // - aProxyHeader is where a proxy writes the address of who calls: see
    // GraphCallerAddress
    constructor CreateFor(aService: TGraphService;
      const aUsers: TGraphUserDynArray; aPort: integer;
      const aAddress: RawUtf8 = GRAPH_LOCAL; const aGuard: IGraphGuard = nil;
      const aProxyHeader: RawUtf8 = '');
    destructor Destroy; override;
    /// the users become these ones, while the server runs
    // - raise EGraphRemote as CreateFor does, and nothing is then changed
    // - every user has to log in again: TGraphClient does it by itself
    procedure SetUsers(const aUsers: TGraphUserDynArray);
  end;

/// raise EGraphRemote without a user, for a name given twice, for a password
// of less than 12 characters, or for a Hash which is not one
procedure CheckGraphUsers(const aUsers: TGraphUserDynArray);

/// what a server keeps of the password of a user, for TGraphUser.Hash
// - it does not give the password back, nor a way in: it only checks who
// knows the password; it is made for this name of user, and for no other
// - raise EGraphRemote without a name, or for a password of less than 12
// characters
function GraphPasswordHash(const aUser: RawUtf8;
  const aPassword: SpiUtf8): RawUtf8;


implementation

const
  GROUP_NAME: array[TGraphRole] of RawUtf8 = (
    'GraphViewer', 'GraphOperator', 'GraphEditor', 'GraphAdmin');

type
  // the user it remembers is for the classes which inherit
  TRestServerLastUser = class(TRestServerAuthentication);

  /// the login of mORMot 2, for who does not fail too often
  TGraphLoginScheme = class(TRestServerAuthenticationDefault)
  protected
    fGuard: IGraphGuard;
    fProxyHeader: RawUtf8;
    function CheckPassword(Ctxt: TRestServerUriContext; User: TAuthUser;
      const aClientNonce, aPassWord: RawUtf8): boolean; override;
  end;

function TGraphLoginScheme.CheckPassword(Ctxt: TRestServerUriContext;
  User: TAuthUser; const aClientNonce, aPassWord: RawUtf8): boolean;
begin
  // a password is checked in any case: what is answered does not tell why
  result := fGuard.Judged(gdEditor, User.LogonName,
    GraphCallerAddress(Ctxt.Call^.LowLevelRemoteIP, Ctxt.Call^.InHead,
      fProxyHeader),
    inherited CheckPassword(Ctxt, User, aClientNonce, aPassWord));
end;

function GraphPasswordHash(const aUser: RawUtf8;
  const aPassword: SpiUtf8): RawUtf8;
var
  user: TAuthUser;
begin
  if (aUser = '') or
     (length(aPassword) < 12) then
    EGraphRemote.RaiseU('A user name and a password of at least 12 ' +
      'characters are required');
  user := TAuthUser.Create;
  try
    user.LogonName := aUser;
    user.SetPassword(aPassword, mcfBCryptSha256);
    result := user.PasswordHashHexa;
  finally
    user.Free;
  end;
end;

procedure CheckGraphUsers(const aUsers: TGraphUserDynArray);
var
  i, j: PtrInt;
begin
  if aUsers = nil then
    EGraphRemote.RaiseU('A user and a password of at least 12 ' +
      'characters are required');
  for i := 0 to high(aUsers) do
  begin
    if (aUsers[i].Name = '') or
       ((aUsers[i].Hash = '') and
        (length(aUsers[i].Password) < 12)) then
      EGraphRemote.RaiseU('A user and a password of at least 12 ' +
        'characters are required');
    if (aUsers[i].Hash <> '') and
       ((aUsers[i].Hash[1] <> '#') or
        (length(aUsers[i].Hash) < 40) or
        (length(aUsers[i].Hash) > 190)) then
      EGraphRemote.RaiseUtf8('What is kept of the password of [%] is ' +
        'not what GraphPasswordHash gives', [aUsers[i].Name]);
    for j := 0 to i - 1 do
      if IdemPropNameU(aUsers[j].Name, aUsers[i].Name) then
        EGraphRemote.RaiseUtf8('The user [%] is given twice', [aUsers[i].Name]);
  end;
end;


{ TGraphRest }

procedure TGraphRest.CloseSessions;
begin
  SessionDeleteAll;
end;


{ TGraphServer }

procedure TGraphServer.Store(const aUsers: TGraphUserDynArray);
var
  user: TAuthUser;
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  // those of before, and those every server of the framework starts with
  names := fStored;
  AddRawUtf8(names, 'Admin');
  AddRawUtf8(names, 'Supervisor');
  AddRawUtf8(names, 'User');
  for i := 0 to high(aUsers) do
    AddRawUtf8(names, aUsers[i].Name);
  for i := 0 to high(names) do
    while fRest.Orm.Delete(TAuthUser, 'LogonName=?', [names[i]]) and
          (fRest.Orm.MainFieldID(TAuthUser, names[i]) <> 0) do
      ;
  fStored := nil;
  for i := 0 to high(aUsers) do
  begin
    if fRest.Orm.MainFieldID(TAuthUser, aUsers[i].Name) <> 0 then
      EGraphRemote.RaiseUtf8('%: the user [%] of before could not be ' +
        'removed', [self, aUsers[i].Name]);
    AddRawUtf8(fStored, aUsers[i].Name);
    user := TAuthUser.Create;
    try
      user.LogonName := aUsers[i].Name;
      user.DisplayName := aUsers[i].Name;
      // what is kept of a password does not give it back, nor a way in
      if aUsers[i].Hash <> '' then
        user.PasswordHashHexa := aUsers[i].Hash
      else
        user.SetPassword(aUsers[i].Password, mcfBCryptSha256);
      user.GroupRights := pointer(PtrInt(fRest.Orm.MainFieldID(TAuthGroup,
        GROUP_NAME[aUsers[i].Role])));
      if fRest.Orm.Add(user, {senddata=}true) = 0 then
        EGraphRemote.RaiseUtf8('%: the user could not be stored', [self]);
    finally
      user.Free;
    end;
  end;
end;

procedure TGraphServer.SetUsers(const aUsers: TGraphUserDynArray);
var
  schemes: TRestServerAuthenticationDynArray;
  i: PtrInt;
begin
  CheckGraphUsers(aUsers);
  Store(aUsers);
  fGateObj.SetUsers(aUsers);
  // the framework remembers for some seconds the last user who logged in,
  // with its password and its role of before: it is forgotten
  schemes := fRest.AuthenticationSchemes;
  for i := 0 to high(schemes) do
    with TRestServerLastUser(schemes[i]) do
    begin
      fLastUserSafe.Lock;
      fLastUserName := '';
      fLastUserTix := 0;
      fLastUserSafe.UnLock;
    end;
  // a user who left, or whose role changed, has no session of before
  fRest.CloseSessions;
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
  const aUsers: TGraphUserDynArray; aPort: integer; const aAddress: RawUtf8;
  const aGuard: IGraphGuard; const aProxyHeader: RawUtf8);
var
  user: TAuthUser;
  group: TAuthGroup;
  address: RawUtf8;
  names: TRawUtf8DynArray;
  i, j: PtrInt;
  role: TGraphRole;
  factory: TServiceFactoryServerAbstract;
  scheme: TGraphLoginScheme;
begin
  inherited Create;
  CheckGraphUsers(aUsers);
  aService.Remote := true;
  fRest := TGraphRest.CreateWithOwnModel([TAuthGroup, TAuthUser],
    {authentication=}true, GRAPH_ROOT);
  fRest.AuthenticationUnregister(TRestServerAuthenticationDefault);
  scheme := fRest.AuthenticationRegister(TGraphLoginScheme) as
    TGraphLoginScheme;
  scheme.fGuard := aGuard;
  if aGuard = nil then
    scheme.fGuard := TGraphGuard.Create;
  scheme.fProxyHeader := GraphProxyHeader(aProxyHeader);
  // a name which is not a user is answered as a wrong password, and is asked
  // for the same proof as the other ones
  fRest.Options := fRest.Options + [rsoNoUnknownUserResponse];
  fRest.AuthFakeMcf := mcfBCryptSha256;
  fRest.AuthFakeMcfMutualAuth := true;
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
  Store(aUsers);
  // nothing is allowed which is not said here
  // each call is answered for its user
  fGateObj := TGraphGate.Create(aService, aUsers);
  fGate := fGateObj;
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
var
  said: RawUtf8;
  i: PtrInt;
begin
  // what a graph did wrong is said to its user
  result := false;
  if E is EGraph then
    Ctxt.Error('%', [E.Message], HTTP_BADREQUEST)
  else if E.ClassNameIs('EHttpPort') then
  begin
    // which server was not reached, without what its address carries
    StringToUtf8(E.Message, said);
    i := PosExChar('?', said);
    if i > 0 then
      SetLength(said, i - 1);
    Ctxt.Error('The server of the graphs could not do it: %', [said],
      HTTP_SERVERERROR);
  end
  else
    // anything else is in the log of the server, and only there
    Ctxt.Error('The server of the graphs failed (%): its log has the reason',
      [E.ClassType], HTTP_SERVERERROR);
end;

destructor TGraphServer.Destroy;
begin
  fHttp.Free;
  fRest.Free;
  fGate := nil;
  inherited Destroy;
end;

end.
