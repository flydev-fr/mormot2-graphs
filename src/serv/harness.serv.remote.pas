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

type
  /// exception raised when a server can not be started or reached
  EGraphRemote = class(ESynException);

  /// publishes an IGraphService
  TGraphServer = class
  protected
    fRest: TRestServerFullMemory;
    fHttp: TRestHttpServer;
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


implementation

{ TGraphServer }

constructor TGraphServer.Create(aService: TGraphService; const aUser: RawUtf8;
  const aPassword: SpiUtf8; aPort: integer; const aAddress: RawUtf8);
var
  user: TAuthUser;
  address: RawUtf8;
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  inherited Create;
  if (aUser = '') or
     (length(aPassword) < 12) then
    EGraphRemote.RaiseUtf8('%: a user and a password of at least 12 ' +
      'characters are required', [self]);
  fRest := TRestServerFullMemory.CreateWithOwnModel([TAuthGroup, TAuthUser],
    {authentication=}true, GRAPH_ROOT);
  fRest.Server.CreateMissingTables;
  // the users every such server has are known by everyone
  names := nil;
  fRest.Orm.OneFieldValues(TAuthUser, 'LogonName', '', names);
  for i := 0 to high(names) do
    fRest.Orm.Delete(TAuthUser, 'LogonName=?', [names[i]]);
  user := TAuthUser.Create;
  try
    user.LogonName := aUser;
    user.DisplayName := aUser;
    user.PasswordPlain := aPassword;
    user.GroupRights := pointer(PtrInt(fRest.Orm.MainFieldID(TAuthGroup,
      'User')));
    if fRest.Orm.Add(user, {senddata=}true) = 0 then
      EGraphRemote.RaiseUtf8('%: the user could not be stored', [self]);
  finally
    user.Free;
  end;
  fRest.ServiceDefine(aService, [IGraphService]);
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
  inherited Destroy;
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
