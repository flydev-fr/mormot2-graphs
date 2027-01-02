/// the service of the graphs, for each user of a server
// - part of the mormot2-graphs project
unit harness.serv.remote.gate;

{
  *****************************************************************************

    - TGraphRole and TGraphUser: who may call, and what
    - GraphRoleMethods: the methods of IGraphService each role may call - a
      method which no role names is for the administrators only
    - TGraphGate: IGraphService, answered for the user who calls
    - TGraphAgentGate: the same for one agent which a user connected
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
  harness.dom.agent.version,
  harness.dom.graph.version,
  harness.app.graph.version,
  harness.app.agent.version,
  harness.serv.graph,
  harness.serv.conversation,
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
    fRunScopes: TRawUtf8DynArray;
    // the only graphs of who calls, whatever its role: see TGraphAgentGate
    fLimited: boolean;
    fGiven: TRawUtf8DynArray;
    // who calls is an agent, not its user: see NeedUser
    fForAgents: boolean;
    /// false for a graph which who calls was not given
    function Given(const aGraph: RawUtf8): boolean;
    /// raise EGraph unless this user has at least this role
    // - TGraphServer checks it before it calls: an agent does not come
    // through it
    procedure NeedRole(const aUser: RawUtf8; aAdmin: boolean;
      aRole: TGraphRole; const aWhat: RawUtf8);
    /// raise EGraph if nobody calls
    procedure Who(out aUser: RawUtf8; out aAdmin: boolean); virtual;
    function Sees(const aUser: RawUtf8; aAdmin: boolean;
      const aGraph: RawUtf8): boolean;
    function SeesRun(const aUser: RawUtf8; aAdmin: boolean;
      aRun: Int64): boolean;
    function RunsOfGiven(const aUser: RawUtf8; aAdmin: boolean;
      aLimit: integer): variant;
    function Need(const aGraph: RawUtf8): RawUtf8;
    procedure NeedRun(aRun: Int64);
    /// the user whose agents are asked for: only an administrator may give
    // another one than who calls
    function OwnerOf(const aUser: RawUtf8): RawUtf8;
    procedure NeedCalled(const aUser: RawUtf8; aAdmin: boolean;
      const aGraph: variant);
    /// the user whose definitions of agents or swarms, whose conversations
    // with them, or whose cases and campaigns to improve them, are asked
    // for, with at least this role - raise EGraph for an
    // agent, whatever the role of its user: no agent reads nor writes what an
    // agent or a swarm is, nor talks to one as its user does
    function NeedUser(aRole: TGraphRole; const aWhat: RawUtf8): RawUtf8;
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
    function AgentAddress: RawUtf8;
    function Agents: variant;
    function DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
    function LimitAgent(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean;
    function ListAgentDefinitions: variant;
    function LoadAgent(const aName: RawUtf8; aVersion: integer): variant;
    function SaveAgentVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    function SaveAgentDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function ListAgentVersions(const aName: RawUtf8): variant;
    function RestoreAgentVersion(const aName: RawUtf8;
      aVersion, aBase: integer): integer;
    procedure ApproveAgentVersion(const aName: RawUtf8; aVersion: integer);
    procedure PublishAgent(const aName: RawUtf8; aVersion: integer);
    function ValidateAgent(const aDefinition: variant): TRawUtf8DynArray;
    function ListSwarms: variant;
    function LoadSwarm(const aName: RawUtf8; aVersion: integer): variant;
    function SaveSwarmVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    function SaveSwarmDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function ValidateSwarm(const aDefinition: variant): TRawUtf8DynArray;
    procedure PublishSwarm(const aName: RawUtf8; aVersion: integer);
    function ListConversations: variant;
    function CreateConversation(const aKind, aName: RawUtf8; aVersion: integer;
      const aEntry: RawUtf8): variant;
    function SendMessage(aConversation: Int64; aRevision: Int64;
      const aRequest, aText: RawUtf8): variant;
    function ConversationItems(aConversation, aAfter: Int64; aLimit: integer;
      const aFirst, aSecond: RawUtf8): variant;
    function ConversationEvents(aConversation, aAfter: Int64;
      aLimit: integer): variant;
    function CancelTurn(aConversation, aTurn: Int64;
      aAfterTurn: boolean): boolean;
    procedure CloseConversation(aConversation, aRevision: Int64);
    function CaptureCase(aRun: Int64; const aNode, aDomain, aExpected: RawUtf8;
      aHoldout: boolean): variant;
    function CreateCampaign(const aCases: variant; aMaxCalls: integer): variant;
    function StartCampaign(aCampaign: Int64): variant;
    function StopCampaign(aCampaign: Int64): boolean;
    function CampaignResults(aCampaign: Int64): variant;
    function CompareCandidate(aCampaign: Int64): variant;
    function CreateCandidateVersion(aCampaign: Int64): variant;
    function ListImprovementCases: variant;
    function ListCampaigns: variant;
    function DeleteImprovementCase(aCase: Int64): boolean;
    function DeleteCampaign(aCampaign: Int64): boolean;
  end;

  /// the service for one agent of a user, for the time of a call
  // - it may do what its user may, and nothing more
  // - with aEveryGraph false, only aGraphs are there, whatever its user sees:
  // even an administrator then has no other graph nor run through it, and
  // no graph can be made
  TGraphAgentGate = class(TGraphGate)
  protected
    procedure Who(out aUser: RawUtf8; out aAdmin: boolean); override;
  public
    constructor Create(aService: TGraphService; const aUser: RawUtf8;
      aRole: TGraphRole; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray); reintroduce;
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

const
  /// how each role is written
  GRAPH_ROLE_TXT: array[TGraphRole] of RawUtf8 = (
    'viewer', 'operator', 'editor', 'admin');

/// one of GRAPH_ROLE_TXT, whatever its case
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
    'CanStoreSecrets,Versions,LoadVersion,ApprovalReasons,' +
    'AgentAddress,Agents,DisconnectAgent,LimitAgent,' +
    'ListAgentDefinitions,LoadAgent,ListAgentVersions,ValidateAgent,' +
    'ListSwarms,LoadSwarm,ValidateSwarm',
    'Start,Decide,Stop,StartByAgent,StopByAgent,' +
    'ListConversations,CreateConversation,SendMessage,ConversationItems,' +
    'ConversationEvents,CancelTurn,CloseConversation',
    'Save,Remove,Activate,Share,LetAgentsRun,Publish,Discard,StartDraft,StartUpTo,' +
    'FieldChoices,' +
    'SecretNames,SecretHosts,Credentials,' +
    'SaveVersion,PublishVersion,RestoreVersion,ApproveVersion,' +
    'SaveAgentVersion,RestoreAgentVersion,ApproveAgentVersion,PublishAgent,' +
    'SaveSwarmVersion,PublishSwarm,SaveAgentDraft,SaveSwarmDraft,' +
    'CaptureCase,CreateCampaign,StartCampaign,StopCampaign,CampaignResults,' +
    'CompareCandidate,CreateCandidateVersion,ListImprovementCases,' +
    'ListCampaigns,DeleteImprovementCase,DeleteCampaign');

function GraphRoleFromText(const aText: RawUtf8; out aRole: TGraphRole): boolean;
var
  i: PtrInt;
begin
  i := FindPropName(GRAPH_ROLE_TXT, aText);
  result := i >= 0;
  if result then
    aRole := TGraphRole(i);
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

function TGraphGate.Given(const aGraph: RawUtf8): boolean;
begin
  result := not fLimited or
            (FindPropName(fGiven, aGraph) >= 0);
end;

function TGraphGate.Sees(const aUser: RawUtf8; aAdmin: boolean;
  const aGraph: RawUtf8): boolean;
var
  owner: RawUtf8;
  shared: boolean;
begin
  // a name which is not taken hides nothing
  result := Given(aGraph) and
            (aAdmin or
             not fGraphs.GraphOwner(aGraph, owner, shared) or
             shared or
             IdemPropNameU(owner, aUser));
end;

procedure TGraphGate.NeedRole(const aUser: RawUtf8; aAdmin: boolean;
  aRole: TGraphRole; const aWhat: RawUtf8);
var
  i: PtrInt;
  allowed: boolean;
begin
  if aAdmin then
    exit;
  fSafe.Lock;
  i := FindPropName(fNames, aUser);
  allowed := (i >= 0) and
             (fRoles[i] >= aRole);
  fSafe.UnLock;
  if not allowed then
    EGraph.RaiseUtf8('The role of this user does not allow it to %', [aWhat]);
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
  graph, scope: RawUtf8;
  i: PtrInt;
begin
  // Neither the graph name nor the scope changes when a run is resumed.
  graph := '';
  fSafe.Lock;
  i := Int64ScanIndex(pointer(fRuns), length(fRuns), aRun);
  if i >= 0 then
  begin
    graph := fRunGraphs[i];
    scope := fRunScopes[i];
  end;
  fSafe.UnLock;
  if i < 0 then
  begin
    graph := fService.GraphOf(aRun, @scope);
    if graph = '' then
    begin
      // Pruning may have removed the scope while events remain in memory.
      result := false;
      exit;
    end;
    fSafe.Lock;
    if length(fRuns) >= GATE_RUNS then
    begin
      fRuns := nil;
      fRunGraphs := nil;
      fRunScopes := nil;
    end;
    AddInt64(fRuns, aRun);
    AddRawUtf8(fRunGraphs, graph);
    AddRawUtf8(fRunScopes, scope);
    fSafe.UnLock;
  end;
  result := ((scope = '') or (scope = AgentRunScope(aUser))) and
            Sees(aUser, aAdmin, graph);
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

procedure TGraphGate.NeedCalled(const aUser: RawUtf8; aAdmin: boolean;
  const aGraph: variant);
var
  nodes, node: PDocVariantData;
  called: RawUtf8;
  i: PtrInt;
begin
  if aAdmin and
     not fLimited then
    exit;
  // a graph can not execute what its writer may not see, even as what it
  // starts when it fails
  called := TrimU(_Safe(aGraph)^.O['settings']^.U[GRAPH_ON_FAILURE]);
  if (called <> '') and
     not Sees(aUser, aAdmin, called) then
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
        'server, only an administrator in its editor may compute this name',
        [node^.U['id']]);
    if (called <> '') and
       not Sees(aUser, aAdmin, called) then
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
  nodes, node: PDocVariantData;
  i: PtrInt;
  admin: boolean;
begin
  Who(user, admin);
  NeedRole(user, admin, grEditor, 'write a graph');
  // whether it is there or not
  if not Given(aName) then
    EGraph.RaiseUtf8('Unknown graph [%]: only the graphs which the user chose ' +
      'for this agent may be written', [aName]);
  if not Sees(user, admin, aName) then
    EGraph.RaiseUtf8(GRAPH_TAKEN, [aName]);
  NeedCalled(user, admin, aGraph);
  // what an administrator writes first is for everyone, until it says no
  if not admin then
    owner := user
  else
  begin
    // The first save of a caller or tool fixes its owner even for admins.
    if _Safe(aGraph)^.O['settings']^.O['graphTool']^.IsObject then
      owner := user;
    nodes := _Safe(aGraph)^.A['nodes'];
    for i := 0 to nodes^.Count - 1 do
    begin
      node := _Safe(nodes^.Values[i]);
      if IdemPropNameU(node^.U['kind'], 'swarm') or
         (IdemPropNameU(node^.U['kind'], 'agent') and
          ((TrimU(node^.O['params']^.U['agentRef']) <> '') or
           ((TrimU(node^.O['params']^.U['graphTools']) <> '') or
            (node^.O['params']^.A['graphTools']^.Count > 0)))) then
        owner := user;
    end;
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
    if not Given(one^.U['name']) or
       (not admin and
        (one^.U['owner'] <> '') and
        not one^.B['shared'] and
        not IdemPropNameU(one^.U['owner'], user)) then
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
  if fForAgents then
    EGraph.RaiseU('Only a user can let agents run a graph');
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
  NeedRole(user, admin, grEditor, 'write a graph');
  // what an administrator wrote is not written again by who may not write it
  NeedCalled(user, admin, fService.LoadVersion(aName, aVersion));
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
  if fForAgents then
    EGraph.RaiseU('An agent starts a graph with StartByAgent');
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.StartAs(Need(aName), aName, aInput, aRun, '', true);
end;

function TGraphGate.Prune(aKeep: integer): integer;
begin
  result := fService.Prune(aKeep);
end;

function TGraphGate.Start(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  if fForAgents then
    EGraph.RaiseU('An agent starts a graph with StartByAgent');
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.StartAs(Need(aName), aName, aInput, aRun, '', false);
end;

function TGraphGate.StartUpTo(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8): Int64;
begin
  if fForAgents then
    EGraph.RaiseU('An agent starts a graph with StartByAgent');
  if aRun <> 0 then
    NeedRun(aRun);
  result := fService.StartAs(Need(aName), aName, aInput, aRun, aNode, true);
end;

function TGraphGate.StartByAgent(const aName: RawUtf8; const aInput: variant;
  aDraft: boolean; const aOrigin: RawUtf8): Int64;
var
  user: RawUtf8;
  admin: boolean;
begin
  Need(aName);
  Who(user, admin);
  // as Start, and as StartDraft which is not for an operator
  if aDraft then
    NeedRole(user, admin, grEditor, 'start a draft')
  else
    NeedRole(user, admin, grOperator, 'start a graph');
  result := fService.StartFor(aName, aInput, aDraft, GraphBy(user, aOrigin));
end;

procedure TGraphGate.Decide(aRun: Int64; const aNode: RawUtf8;
  aApproved: boolean; const aNote: RawUtf8);
begin
  if fForAgents then
    EGraph.RaiseU('Only a user can answer an approval');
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
  NeedRole(user, admin, grOperator, 'stop a run');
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

function TGraphGate.RunsOfGiven(const aUser: RawUtf8; aAdmin: boolean;
  aLimit: integer): variant;
var
  one: variant;
  all: PDocVariantData;
  i: PtrInt;
begin
  // the last ones of each graph have the last ones of all of them
  VarClear(result);
  all := @result;
  all^.InitFast(dvArray);
  for i := 0 to high(fGiven) do
    if Sees(aUser, aAdmin, fGiven[i]) then
    begin
      one := fService.RunsFor(aUser, aLimit, fGiven[i], aAdmin);
      all^.AddFrom(one);
    end;
  all^.SortArrayByField('id', nil, {reverse=}true);
  if (aLimit > 0) and
     (all^.Count > aLimit) then
    all^.SetCount(aLimit);
end;

function TGraphGate.Runs(const aName: RawUtf8; aLimit: integer): variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  if (aName = '') and
     fLimited then
    result := RunsOfGiven(user, admin, aLimit)
  else if (aName = '') or Sees(user, admin, aName) then
    result := fService.RunsFor(user, aLimit, aName, admin)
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

function TGraphGate.AgentAddress: RawUtf8;
begin
  result := fService.AgentAddress;
end;

function TGraphGate.Agents: variant;
var
  user: RawUtf8;
  admin: boolean;
begin
  Who(user, admin);
  VarClear(result);
  if fService.Connected = nil then
    TDocVariantData(result).InitFast(dvArray)
  else if admin then
    result := fService.Connected.List('')
  else
    result := fService.Connected.List(user);
end;

function TGraphGate.OwnerOf(const aUser: RawUtf8): RawUtf8;
var
  admin: boolean;
begin
  Who(result, admin);
  if (aUser = '') or
     IdemPropNameU(aUser, result) then
    exit;
  if not admin then
    EGraph.RaiseU('Only an administrator changes the agents of another user');
  result := aUser;
end;

function TGraphGate.DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
begin
  result := fService.DisconnectAgent(OwnerOf(aUser), aClient);
end;

function TGraphGate.LimitAgent(const aUser, aClient: RawUtf8;
  aEveryGraph: boolean; const aGraphs: TRawUtf8DynArray): boolean;
var
  i: PtrInt;
begin
  if not aEveryGraph then
  begin
    if aGraphs = nil then
      EGraph.RaiseU('Choose at least one graph, or disconnect this agent');
    for i := 0 to high(aGraphs) do
      Need(aGraphs[i]);
  end;
  result := fService.LimitAgent(OwnerOf(aUser), aClient, aEveryGraph, aGraphs);
end;

function TGraphGate.NeedUser(aRole: TGraphRole;
  const aWhat: RawUtf8): RawUtf8;
var
  admin: boolean;
begin
  // before anything is asked of who its user is
  if fForAgents then
    EGraph.RaiseU('The definitions of the agents and of their swarms, and ' +
      'the conversations with them, are not for an agent: only their user ' +
      'reads and writes them, in an editor');
  Who(result, admin);
  NeedRole(result, admin, aRole, aWhat);
end;

function TGraphGate.ListAgentDefinitions: variant;
begin
  result := fService.AgentWriter.ListAgentDefinitions(
    NeedUser(grViewer, 'read its agents'));
end;

function TGraphGate.LoadAgent(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := fService.AgentWriter.LoadAgent(
    NeedUser(grViewer, 'read its agents'), aName, aVersion);
end;

function TGraphGate.SaveAgentVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := fService.AgentWriter.SaveAgentVersion(
    NeedUser(grEditor, 'write an agent'), aName, aDefinition, aBase);
end;

function TGraphGate.SaveAgentDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := fService.DraftFor(NeedUser(grEditor, 'draft a definition'), aName,
    aDefinition, aBase, aOrigin, false);
end;

function TGraphGate.ListAgentVersions(const aName: RawUtf8): variant;
begin
  result := fService.AgentWriter.ListAgentVersions(
    NeedUser(grViewer, 'read its agents'), aName);
end;

function TGraphGate.RestoreAgentVersion(const aName: RawUtf8;
  aVersion, aBase: integer): integer;
begin
  result := fService.AgentWriter.RestoreAgentVersion(
    NeedUser(grEditor, 'write an agent'), aName, aVersion, aBase);
end;

procedure TGraphGate.ApproveAgentVersion(const aName: RawUtf8;
  aVersion: integer);
begin
  fService.AgentWriter.ApproveAgentVersion(
    NeedUser(grEditor, 'approve an agent'), aName, aVersion);
end;

procedure TGraphGate.PublishAgent(const aName: RawUtf8; aVersion: integer);
begin
  fService.AgentWriter.PublishAgent(
    NeedUser(grEditor, 'publish an agent'), aName, aVersion);
end;

function TGraphGate.ValidateAgent(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  NeedUser(grViewer, 'read its agents');
  result := fService.AgentWriter.ValidateAgent(aDefinition);
end;

function TGraphGate.ListSwarms: variant;
begin
  result := fService.SwarmWriter.ListSwarms(
    NeedUser(grViewer, 'read its swarms'));
end;

function TGraphGate.LoadSwarm(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := fService.SwarmWriter.LoadSwarm(
    NeedUser(grViewer, 'read its swarms'), aName, aVersion);
end;

function TGraphGate.SaveSwarmVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := fService.SwarmWriter.SaveSwarmVersion(
    NeedUser(grEditor, 'write a swarm'), aName, aDefinition, aBase);
end;

function TGraphGate.SaveSwarmDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := fService.DraftFor(NeedUser(grEditor, 'draft a team'), aName,
    aDefinition, aBase, aOrigin, true);
end;

function TGraphGate.ValidateSwarm(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  // its members are the agents of who asks, and of nobody else
  result := fService.SwarmWriter.ValidateSwarm(
    NeedUser(grViewer, 'read its swarms'), aDefinition);
end;

procedure TGraphGate.PublishSwarm(const aName: RawUtf8; aVersion: integer);
begin
  fService.SwarmWriter.PublishSwarm(
    NeedUser(grEditor, 'publish a swarm'), aName, aVersion);
end;

// a conversation is the one of its user, and the hub knows no other one of
// it: reading one shows what the agents of this user said and called, so it
// asks for the same role as talking does

function TGraphGate.ListConversations: variant;
begin
  result := fService.Conversations.ListConversations(
    NeedUser(grOperator, 'read its conversations'));
end;

function TGraphGate.CreateConversation(const aKind, aName: RawUtf8;
  aVersion: integer; const aEntry: RawUtf8): variant;
begin
  result := fService.Conversations.CreateConversation(
    NeedUser(grOperator, 'begin a conversation'), aKind, aName, aVersion,
    aEntry);
end;

function TGraphGate.SendMessage(aConversation: Int64; aRevision: Int64;
  const aRequest, aText: RawUtf8): variant;
begin
  result := fService.Conversations.SendMessage(
    NeedUser(grOperator, 'talk to an agent'), aConversation, aRevision,
    aRequest, aText);
end;

function TGraphGate.ConversationItems(aConversation, aAfter: Int64;
  aLimit: integer; const aFirst, aSecond: RawUtf8): variant;
begin
  result := fService.Conversations.ConversationItems(
    NeedUser(grOperator, 'read its conversations'), aConversation, aAfter,
    aLimit, aFirst, aSecond);
end;

function TGraphGate.ConversationEvents(aConversation, aAfter: Int64;
  aLimit: integer): variant;
begin
  result := fService.Conversations.ConversationEvents(
    NeedUser(grOperator, 'read its conversations'), aConversation, aAfter,
    aLimit);
end;

function TGraphGate.CancelTurn(aConversation, aTurn: Int64;
  aAfterTurn: boolean): boolean;
begin
  result := fService.Conversations.CancelTurn(
    NeedUser(grOperator, 'stop a turn'), aConversation, aTurn, aAfterTurn);
end;

procedure TGraphGate.CloseConversation(aConversation, aRevision: Int64);
begin
  fService.Conversations.CloseConversation(
    NeedUser(grOperator, 'close a conversation'), aConversation, aRevision);
end;

// a case keeps what a run of its user said, and a candidate is a version of
// one of its agents: they are those of an editor, and of nobody else - an
// agent has none of it, as it has nothing of what an agent is

function TGraphGate.CaptureCase(aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean): variant;
var
  user: RawUtf8;
begin
  user := NeedUser(grEditor, 'improve an agent');
  // a run which this user does not see is not there, before it is read
  NeedRun(aRun);
  result := fService.Improvements.CaptureCase(user, aRun, aNode, aDomain,
    aExpected, aHoldout);
end;

function TGraphGate.CreateCampaign(const aCases: variant;
  aMaxCalls: integer): variant;
begin
  result := fService.Improvements.CreateCampaign(
    NeedUser(grEditor, 'improve an agent'), aCases, aMaxCalls);
end;

function TGraphGate.StartCampaign(aCampaign: Int64): variant;
begin
  result := fService.Improvements.StartCampaign(
    NeedUser(grEditor, 'improve an agent'), aCampaign);
end;

function TGraphGate.StopCampaign(aCampaign: Int64): boolean;
begin
  result := fService.Improvements.StopCampaign(
    NeedUser(grEditor, 'improve an agent'), aCampaign);
end;

function TGraphGate.CampaignResults(aCampaign: Int64): variant;
begin
  result := fService.Improvements.CampaignResults(
    NeedUser(grEditor, 'improve an agent'), aCampaign);
end;

function TGraphGate.CompareCandidate(aCampaign: Int64): variant;
begin
  result := fService.Improvements.CompareCandidate(
    NeedUser(grEditor, 'improve an agent'), aCampaign);
end;

function TGraphGate.CreateCandidateVersion(aCampaign: Int64): variant;
begin
  result := fService.Improvements.CreateCandidateVersion(
    NeedUser(grEditor, 'write an agent'), aCampaign);
end;

function TGraphGate.ListImprovementCases: variant;
begin
  result := fService.Improvements.ListImprovementCases(
    NeedUser(grEditor, 'improve an agent'));
end;

function TGraphGate.ListCampaigns: variant;
begin
  result := fService.Improvements.ListCampaigns(
    NeedUser(grEditor, 'improve an agent'));
end;

function TGraphGate.DeleteImprovementCase(aCase: Int64): boolean;
begin
  // the case of another user is not there: the service only knows this one
  result := fService.Improvements.DeleteImprovementCase(
    NeedUser(grEditor, 'improve an agent'), aCase);
end;

function TGraphGate.DeleteCampaign(aCampaign: Int64): boolean;
begin
  result := fService.Improvements.DeleteCampaign(
    NeedUser(grEditor, 'improve an agent'), aCampaign);
end;


{ TGraphAgentGate }

constructor TGraphAgentGate.Create(aService: TGraphService;
  const aUser: RawUtf8; aRole: TGraphRole; aEveryGraph: boolean;
  const aGraphs: TRawUtf8DynArray);
var
  users: TGraphUserDynArray;
begin
  users := nil;
  SetLength(users, 1);
  users[0].Name := aUser;
  users[0].Role := aRole;
  inherited Create(aService, users);
  fLimited := not aEveryGraph;
  fGiven := aGraphs;
  fForAgents := true;
end;

procedure TGraphAgentGate.Who(out aUser: RawUtf8; out aAdmin: boolean);
begin
  aUser := fNames[0];
  aAdmin := fRoles[0] = grAdmin;
end;


{ TGraphLocalGate }

constructor TGraphLocalGate.Create(aService: TGraphService);
begin
  inherited Create(aService, nil);
  fForAgents := true;
end;

procedure TGraphLocalGate.Who(out aUser: RawUtf8; out aAdmin: boolean);
begin
  aUser := GRAPH_LOCAL_USER;
  aAdmin := true;
end;

end.
