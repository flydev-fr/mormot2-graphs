/// the service of the graphs, for each user of a server
// - part of the mormot2-graphs project
unit harness.serv.remote.gate;

{
  *****************************************************************************

    - TGraphRole and TGraphUser: who may call, and what
    - GraphRoleMethods: the methods of IGraphService each role may call - a
      method which no role names is for the administrators only
    - TGraphGate: IGraphService, answered for the user who calls
    - TGraphLocalGate: the same for the agents of this computer

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.rest.server,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.store,
  harness.dom.graph.version,
  harness.app.graph.version,
  harness.serv.graph,
  harness.serv.graph.api;

const
  /// how many runs a TGraphGate remembers the graph of
  GATE_RUNS = 20000;

type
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
    /// what GraphPasswordHash() gave for this user: Password is then not
    // needed, and is ignored
    Hash: RawUtf8;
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
    function Writes(const aUser: RawUtf8): boolean;
    /// raise EGraph if nobody calls
    procedure Who(out aUser: RawUtf8; out aAdmin: boolean); virtual;
    function Sees(const aUser: RawUtf8; aAdmin: boolean;
      const aGraph: RawUtf8): boolean;
    function SeesRun(const aUser: RawUtf8; aAdmin: boolean;
      aRun: Int64): boolean;
    function Need(const aGraph: RawUtf8): RawUtf8;
    procedure NeedRun(aRun: Int64);
    procedure NeedCalled(const aUser: RawUtf8; const aGraph: variant);
  public
    constructor Create(aService: TGraphService;
      const aUsers: TGraphUserDynArray); reintroduce;
    /// who may call from now on
    procedure SetUsers(const aUsers: TGraphUserDynArray);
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
    procedure LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
    procedure Publish(const aName: RawUtf8);
    procedure Discard(const aName: RawUtf8);
    function SaveVersion(const aName: RawUtf8; const aGraph: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function PublishVersion(const aName: RawUtf8; aBase: integer;
      const aOrigin: RawUtf8): integer;
    function Versions(const aName: RawUtf8; aLimit: integer): variant;
    function LoadVersion(const aName: RawUtf8; aVersion: integer): variant;
    function RestoreVersion(const aName: RawUtf8; aVersion, aBase: integer;
      const aOrigin: RawUtf8): integer;
    procedure ApproveVersion(const aName: RawUtf8; aVersion: integer);
    function ApprovalReasons(const aName: RawUtf8): TRawUtf8DynArray;
    function PruneVersions(aKeep: integer): integer;
    function StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
    function StartByAgent(const aName: RawUtf8; const aInput: variant;
      aDraft: boolean; const aOrigin: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    procedure StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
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

  /// the service for the agents of this computer, where nobody logs in
  // - all of them are the same user, GRAPH_LOCAL_USER, which sees everything
  // and may do what an administrator does: their tools and their rights are
  // the limit
  TGraphLocalGate = class(TGraphGate)
  protected
    procedure Who(out aUser: RawUtf8; out aAdmin: boolean); override;
  public
    constructor Create(aService: TGraphService); reintroduce;
  end;

/// 'viewer', 'operator', 'editor' or 'admin'
function GraphRoleFromText(const aText: RawUtf8; out aRole: TGraphRole): boolean;

/// the methods of IGraphService which a role may call - nil for grAdmin,
// which may call them all
function GraphRoleMethods(aRole: TGraphRole): TRawUtf8DynArray;


implementation

const
  // what each role adds to the one before: a method which is in none is
  // for grAdmin only
  ROLE_METHODS: array[grViewer .. grEditor] of RawUtf8 = (
    'Catalog,Validate,Load,Names,List,Events,Run,Runs,Active,TriggerStates,' +
    'CanStoreSecrets,Versions,LoadVersion,ApprovalReasons',
    'Start,Decide,Stop,StartByAgent,StopByAgent',
    'Save,Remove,Activate,Share,LetAgentsRun,Publish,Discard,StartDraft,StartUpTo,' +
    'FieldChoices,' +
    'SecretNames,SecretHosts,Credentials,' +
    'SaveVersion,PublishVersion,RestoreVersion,ApproveVersion');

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
  SetUsers(aUsers);
end;

procedure TGraphGate.SetUsers(const aUsers: TGraphUserDynArray);
var
  names: TRawUtf8DynArray;
  roles: array of TGraphRole;
  i: PtrInt;
begin
  names := nil;
  roles := nil;
  SetLength(names, length(aUsers));
  SetLength(roles, length(aUsers));
  for i := 0 to high(aUsers) do
  begin
    names[i] := aUsers[i].Name;
    roles[i] := aUsers[i].Role;
  end;
  fSafe.Lock;
  fNames := names;
  fRoles := roles;
  fSafe.UnLock;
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
  fSafe.Lock;
  i := FindPropName(fNames, aUser);
  if (aUser <> '') and
     (i >= 0) then
  begin
    aUser := fNames[i];
    aAdmin := fRoles[i] = grAdmin;
  end;
  fSafe.UnLock;
  if (aUser = '') or
     (i < 0) then
    EGraph.RaiseU('This call comes from no user of this server');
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

function TGraphGate.Need(const aGraph: RawUtf8): RawUtf8;
var
  admin: boolean;
begin
  // returns the user who calls
  Who(result, admin);
  // as if it was not there
  if not Sees(result, admin, aGraph) then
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

procedure TGraphGate.NeedCalled(const aUser: RawUtf8; const aGraph: variant);
var
  nodes, node: PDocVariantData;
  called: RawUtf8;
  i: PtrInt;
begin
  // a graph can not execute what its writer may not see, even as what it
  // starts when it fails
  called := TrimU(_Safe(aGraph)^.O['settings']^.U[GRAPH_ON_FAILURE]);
  if (called <> '') and
     not Sees(aUser, {admin=}false, called) then
    EGraph.RaiseUtf8('% names an unknown graph [%]', [GRAPH_ON_FAILURE,
      called]);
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
       not Sees(aUser, {admin=}false, called) then
      EGraph.RaiseUtf8('[%] calls an unknown graph [%]', [node^.U['id'],
        called]);
  end;
end;

procedure TGraphGate.Save(const aName: RawUtf8; const aGraph: variant);
begin
  SaveVersion(aName, aGraph, GRAPH_ANY_VERSION, '');
end;

function TGraphGate.SaveVersion(const aName: RawUtf8; const aGraph: variant;
  aBase: integer; const aOrigin: RawUtf8): integer;
var
  user, owner: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if not Sees(user, admin, aName) then
    EGraph.RaiseUtf8(GRAPH_TAKEN, [aName]);
  // what an administrator writes first is for everyone, until it says no
  if not admin then
  begin
    NeedCalled(user, aGraph);
    owner := user;
  end;
  result := fService.Writer.Save(aName, aGraph,
    GraphBy(user, aOrigin, aBase, owner));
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
  fService.Writer.Activate(aName, aActive, GraphBy(Need(aName)));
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

procedure TGraphGate.LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
begin
  Need(aName);
  fService.LetAgentsRun(aName, aAllowed);
end;

procedure TGraphGate.Publish(const aName: RawUtf8);
begin
  PublishVersion(aName, GRAPH_ANY_VERSION, '');
end;

function TGraphGate.PublishVersion(const aName: RawUtf8; aBase: integer;
  const aOrigin: RawUtf8): integer;
begin
  result := fService.Writer.Publish(aName, GraphBy(Need(aName), aOrigin,
    aBase));
end;

procedure TGraphGate.Discard(const aName: RawUtf8);
begin
  fService.Writer.Discard(aName, GraphBy(Need(aName)));
end;

function TGraphGate.Versions(const aName: RawUtf8; aLimit: integer): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if Sees(user, admin, aName) then
    result := fService.Versions(aName, aLimit)
  else
  begin
    VarClear(result);
    TDocVariantData(result).InitFast(dvArray);
  end;
end;

function TGraphGate.LoadVersion(const aName: RawUtf8;
  aVersion: integer): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if Sees(user, admin, aName) then
    result := fService.LoadVersion(aName, aVersion)
  else
    SetVariantNull(result);
end;

function TGraphGate.RestoreVersion(const aName: RawUtf8;
  aVersion, aBase: integer; const aOrigin: RawUtf8): integer;
var
  user: RawUtf8;
  admin: boolean;
begin
  Need(aName);
  Who(user, admin);
  // what an administrator wrote is not written again by who may not write it
  if not admin then
    NeedCalled(user, fService.LoadVersion(aName, aVersion));
  result := fService.Writer.Restore(aName, aVersion, GraphBy(user, aOrigin,
    aBase));
end;

procedure TGraphGate.ApproveVersion(const aName: RawUtf8; aVersion: integer);
begin
  fService.Writer.Approve(aName, GraphBy(Need(aName), '', aVersion));
end;

function TGraphGate.ApprovalReasons(const aName: RawUtf8): TRawUtf8DynArray;
begin
  Need(aName);
  result := fService.ApprovalReasons(aName);
end;

function TGraphGate.PruneVersions(aKeep: integer): integer;
begin
  result := fService.PruneVersions(aKeep);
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

function TGraphGate.Writes(const aUser: RawUtf8): boolean;
var
  i: PtrInt;
begin
  fSafe.Lock;
  i := FindPropName(fNames, aUser);
  result := (i >= 0) and
            (fRoles[i] >= grEditor);
  fSafe.UnLock;
end;

function TGraphGate.StartByAgent(const aName: RawUtf8; const aInput: variant;
  aDraft: boolean; const aOrigin: RawUtf8): Int64;
var
  user: RawUtf8;
  admin: boolean;
begin
  Need(aName);
  Who(user, admin);
  // as StartDraft, which is not for an operator
  if aDraft and
     not admin and
     not Writes(user) then
    EGraph.RaiseU('The role of this user does not allow it to start a draft');
  result := fService.StartFor(aName, aInput, aDraft, GraphBy(user, aOrigin));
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

procedure TGraphGate.StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
var
  user: RawUtf8;
  admin: boolean;
begin
  NeedRun(aRun);
  Who(user, admin);
  fService.StopFor(aRun, GraphBy(user, aOrigin));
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
  if (aName = '') and
     not admin then
    // the runs of all the graphs: only those of the graphs this user sees
    result := fService.RunsFor(user, aLimit)
  else if Sees(user, admin, aName) then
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


{ TGraphLocalGate }

constructor TGraphLocalGate.Create(aService: TGraphService);
begin
  inherited Create(aService, nil);
end;

procedure TGraphLocalGate.Who(out aUser: RawUtf8; out aAdmin: boolean);
begin
  aUser := GRAPH_LOCAL_USER;
  aAdmin := true;
end;

end.
