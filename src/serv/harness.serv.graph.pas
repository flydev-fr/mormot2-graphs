/// IGraphService in the current process
// - part of the mormot2-graphs project
unit harness.serv.graph;

{
  *****************************************************************************

    TGraphService stores the graphs, starts their runs and says what they do.

    It is made of its parents, each of them a part of IGraphService:
    - harness.serv.graph.job: one run in execution
    - harness.serv.graph.secrets: the secrets, credentials and consents
    - harness.serv.graph.runs: the runs
    and of what is here: the stored graphs and their versions.

    The conversations are those of harness.serv.conversation, which it owns.
    The cases and the campaigns which improve an agent are those of
    harness.serv.improvement, which it owns too.
    The legacy assistant of a local program is not one of them.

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
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.graph,
  harness.app.graph.version,
  harness.app.graph.guard,
  harness.app.agent.version,
  harness.app.swarm,
  harness.app.builder,
  harness.infra.store.orm,
  harness.serv.graph.api,
  harness.serv.graph.job,
  harness.serv.graph.runs,
  harness.serv.conversation,
  harness.serv.improvement;

type
  /// who knows what the triggers of a graph say of themselves
  TOnTriggerStates = function(const aGraph: RawUtf8): variant of object;

  /// who knows the agents which the users of a server connected
  // - see the methods of IGraphService, which call these ones
  // - aUser is never '' but for List: everyone
  TGraphAgents = class
  public
    function Address: RawUtf8; virtual; abstract;
    function List(const aUser: RawUtf8): variant; virtual; abstract;
    function Disconnect(const aUser, aClient: RawUtf8): boolean;
      virtual; abstract;
    function Limit(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean; virtual; abstract;
  end;

  /// IGraphService in the current process
  TGraphService = class(TGraphRunHost, IGraphService)
  protected
    fOnTriggerStates: TOnTriggerStates;
    fConnected: TGraphAgents;
    fWriter: TGraphWriter;
    fConversations: TConversationHub;
    fImprovements: TImprovementService;
  public
    /// aDatabase and aRegistry are not owned
    // - the runs which the previous process left are stopped as interrupted
    constructor Create(aDatabase: THarnessDatabase;
      aRegistry: TNodeRegistry); reintroduce;
    /// ask every run to stop, and wait for them
    destructor Destroy; override;
    /// where the graphs are stored
    property Database: THarnessDatabase
      read fDatabase;
    /// changes the stored graphs, for who knows the user of the change: the
    // methods below have none
    property Writer: TGraphWriter
      read fWriter;
    /// the conversations with the published agents and swarms, for who knows
    // the user of each call: the methods below have none
    property Conversations: TConversationHub
      read fConversations;
    /// the cases and the campaigns which improve an agent, for who knows the
    // user of each call: the methods below have none
    property Improvements: TImprovementService
      read fImprovements;
    /// local and remote editors enforce the same limits on proposals
    function DraftFor(const aUser, aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8; aSwarm: boolean): integer;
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
    function TriggerStates(const aGraph: RawUtf8): variant;
    function AgentAddress: RawUtf8;
    function Agents: variant;
    function DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
    function LimitAgent(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean;
    // the definitions of a program with no user: see AgentWriter, which a
    // server calls with the user of each call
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
    // the swarms of a program with no user: see SwarmWriter
    function ListSwarms: variant;
    function LoadSwarm(const aName: RawUtf8; aVersion: integer): variant;
    function SaveSwarmVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    function SaveSwarmDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function ValidateSwarm(const aDefinition: variant): TRawUtf8DynArray;
    procedure PublishSwarm(const aName: RawUtf8; aVersion: integer);
    // the conversations of a program with no user: see Conversations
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
    // the cases and the campaigns of a program with no user: see Improvements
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
    /// set by who fires the triggers, and unset before it is freed
    property OnTriggerStates: TOnTriggerStates
      read fOnTriggerStates write fOnTriggerStates;
    /// set by who lets the agents sign in, and unset before it is freed
    // - nil by default: there is no such agent
    property Connected: TGraphAgents
      read fConnected write fConnected;
  end;


implementation

{ TGraphService }

constructor TGraphService.Create(aDatabase: THarnessDatabase;
  aRegistry: TNodeRegistry);
begin
  inherited Create;
  fLock.Init;
  fDatabase := aDatabase;
  fRegistry := aRegistry;
  fRunner := TGraphRunner.Create(aRegistry);
  fWriter := TGraphWriter.Create(aDatabase.Graphs, aDatabase.Versions,
    aRegistry);
  if aRegistry.Find('approval') = nil then
    aRegistry.Register(TApprovalNode.Create);
  OpenRuns;
  // its turns are runs: the writers and the jobs have to be there first
  fConversations := TConversationHub.Create(fDatabase.Conversations,
    fAgentWriter, fSwarmWriter, fRegistry, fRunner, self);
  // its candidates are versions of the agents: their writer is there
  fImprovements := TImprovementService.Create(fDatabase, fAgentWriter,
    fRegistry);
end;

destructor TGraphService.Destroy;
begin
  // no turn begins any more, before the runs are waited for
  if fConversations <> nil then
    fConversations.Shutdown;
  // its campaigns end before the writer of the agents, which CloseRuns
  // frees, and before the store and the kinds, which are not owned
  FreeAndNil(fImprovements);
  CloseRuns;
  fConversations.Free;
  fRunner.Free;
  fConsents.Free;
  fWriter.Free;
  fLock.Done;
  inherited Destroy;
end;

function TGraphService.TriggerStates(const aGraph: RawUtf8): variant;
var
  ask: TOnTriggerStates;
begin
  // it may still have the value of a previous call
  VarClear(result);
  ask := fOnTriggerStates;
  if Assigned(ask) then
    result := ask(aGraph)
  else
    TDocVariantData(result).InitFast(dvArray);
end;

function TGraphService.Catalog: variant;
begin
  result := ToVariant(fRegistry.Catalog);
end;

function TGraphService.AgentAddress: RawUtf8;
begin
  if fConnected = nil then
    result := ''
  else
    result := fConnected.Address;
end;

function TGraphService.Agents: variant;
begin
  VarClear(result);
  if fConnected = nil then
    TDocVariantData(result).InitFast(dvArray)
  else
    result := fConnected.List('');
end;

function TGraphService.DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
begin
  result := (fConnected <> nil) and
            fConnected.Disconnect(aUser, aClient);
end;

function TGraphService.LimitAgent(const aUser, aClient: RawUtf8;
  aEveryGraph: boolean; const aGraphs: TRawUtf8DynArray): boolean;
begin
  result := (fConnected <> nil) and
            fConnected.Limit(aUser, aClient, aEveryGraph, aGraphs);
end;

function TGraphService.ListAgentDefinitions: variant;
begin
  result := fAgentWriter.ListAgentDefinitions('');
end;

function TGraphService.LoadAgent(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := fAgentWriter.LoadAgent('', aName, aVersion);
end;

function TGraphService.SaveAgentVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := fAgentWriter.SaveAgentVersion('', aName, aDefinition, aBase);
end;

function TGraphService.DraftFor(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8;
  aSwarm: boolean): integer;
var
  row, effective: variant;
begin
  if not aSwarm and (aBase > 0) then
    row := fAgentWriter.LoadAgent(aUser, aName, aBase);
  if BuilderProposal(row, aDefinition, aSwarm, effective) <> nil then
    EGraph.RaiseU('The proposed definition exceeds the rights of the Builder');
  if aSwarm then
    result := fSwarmWriter.SaveSwarmDraft(aUser, aName, aDefinition, aBase, aOrigin)
  else
    result := fAgentWriter.SaveAgentDraft(aUser, aName, effective, aBase, aOrigin);
end;

function TGraphService.SaveAgentDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := DraftFor('', aName,
    aDefinition, aBase, aOrigin, false);
end;

function TGraphService.ListAgentVersions(const aName: RawUtf8): variant;
begin
  result := fAgentWriter.ListAgentVersions('', aName);
end;

function TGraphService.RestoreAgentVersion(const aName: RawUtf8;
  aVersion, aBase: integer): integer;
begin
  result := fAgentWriter.RestoreAgentVersion('', aName, aVersion, aBase);
end;

procedure TGraphService.ApproveAgentVersion(const aName: RawUtf8;
  aVersion: integer);
begin
  fAgentWriter.ApproveAgentVersion('', aName, aVersion);
end;

procedure TGraphService.PublishAgent(const aName: RawUtf8; aVersion: integer);
begin
  fAgentWriter.PublishAgent('', aName, aVersion);
end;

function TGraphService.ValidateAgent(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  result := fAgentWriter.ValidateAgent(aDefinition);
end;

function TGraphService.ListSwarms: variant;
begin
  result := fSwarmWriter.ListSwarms('');
end;

function TGraphService.LoadSwarm(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := fSwarmWriter.LoadSwarm('', aName, aVersion);
end;

function TGraphService.SaveSwarmVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := fSwarmWriter.SaveSwarmVersion('', aName, aDefinition, aBase);
end;

function TGraphService.SaveSwarmDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := DraftFor('', aName,
    aDefinition, aBase, aOrigin, true);
end;

function TGraphService.ValidateSwarm(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  result := fSwarmWriter.ValidateSwarm('', aDefinition);
end;

procedure TGraphService.PublishSwarm(const aName: RawUtf8; aVersion: integer);
begin
  fSwarmWriter.PublishSwarm('', aName, aVersion);
end;

function TGraphService.ListConversations: variant;
begin
  result := fConversations.ListConversations('');
end;

function TGraphService.CreateConversation(const aKind, aName: RawUtf8;
  aVersion: integer; const aEntry: RawUtf8): variant;
begin
  result := fConversations.CreateConversation('', aKind, aName, aVersion,
    aEntry);
end;

function TGraphService.SendMessage(aConversation: Int64; aRevision: Int64;
  const aRequest, aText: RawUtf8): variant;
begin
  result := fConversations.SendMessage('', aConversation, aRevision, aRequest,
    aText);
end;

function TGraphService.ConversationItems(aConversation, aAfter: Int64;
  aLimit: integer; const aFirst, aSecond: RawUtf8): variant;
begin
  result := fConversations.ConversationItems('', aConversation, aAfter, aLimit,
    aFirst, aSecond);
end;

function TGraphService.ConversationEvents(aConversation, aAfter: Int64;
  aLimit: integer): variant;
begin
  result := fConversations.ConversationEvents('', aConversation, aAfter,
    aLimit);
end;

function TGraphService.CancelTurn(aConversation, aTurn: Int64;
  aAfterTurn: boolean): boolean;
begin
  result := fConversations.CancelTurn('', aConversation, aTurn, aAfterTurn);
end;

procedure TGraphService.CloseConversation(aConversation, aRevision: Int64);
begin
  fConversations.CloseConversation('', aConversation, aRevision);
end;

function TGraphService.CaptureCase(aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean): variant;
begin
  result := fImprovements.CaptureCase('', aRun, aNode, aDomain, aExpected,
    aHoldout);
end;

function TGraphService.CreateCampaign(const aCases: variant;
  aMaxCalls: integer): variant;
begin
  result := fImprovements.CreateCampaign('', aCases, aMaxCalls);
end;

function TGraphService.StartCampaign(aCampaign: Int64): variant;
begin
  result := fImprovements.StartCampaign('', aCampaign);
end;

function TGraphService.StopCampaign(aCampaign: Int64): boolean;
begin
  result := fImprovements.StopCampaign('', aCampaign);
end;

function TGraphService.CampaignResults(aCampaign: Int64): variant;
begin
  result := fImprovements.CampaignResults('', aCampaign);
end;

function TGraphService.CompareCandidate(aCampaign: Int64): variant;
begin
  result := fImprovements.CompareCandidate('', aCampaign);
end;

function TGraphService.CreateCandidateVersion(aCampaign: Int64): variant;
begin
  result := fImprovements.CreateCandidateVersion('', aCampaign);
end;

function TGraphService.ListImprovementCases: variant;
begin
  result := fImprovements.ListImprovementCases('');
end;

function TGraphService.ListCampaigns: variant;
begin
  result := fImprovements.ListCampaigns('');
end;

function TGraphService.DeleteImprovementCase(aCase: Int64): boolean;
begin
  result := fImprovements.DeleteImprovementCase('', aCase);
end;

function TGraphService.DeleteCampaign(aCampaign: Int64): boolean;
begin
  result := fImprovements.DeleteCampaign('', aCampaign);
end;

function TGraphService.Validate(const aGraph: variant): TRawUtf8DynArray;
var
  g: TGraphDef;
begin
  result := nil;
  g := TGraphDef.Create;
  try
    try
      g.FromVariant(aGraph);
      result := ValidateGraph(g, fRegistry);
    except
      on E: EGraph do
        AddRawUtf8(result, StringToUtf8(E.Message));
    end;
  finally
    g.Free;
  end;
end;

procedure TGraphService.Save(const aName: RawUtf8; const aGraph: variant);
begin
  fWriter.Save(aName, aGraph, GraphBy(''));
end;

function TGraphService.Load(const aName: RawUtf8): variant;
begin
  result := fWriter.Load(aName);
end;

function TGraphService.Names: TRawUtf8DynArray;
begin
  result := fDatabase.Graphs.GraphNames;
end;

function TGraphService.Remove(const aName: RawUtf8): boolean;
begin
  result := fWriter.Remove(aName);
end;

// what is written of a graph is its draft, when it has one
function WrittenToApprove(aGraph: TOrmGraph): boolean;
begin
  if aGraph.Draft <> '' then
    result := aGraph.DraftToApprove
  else
    result := aGraph.ToApprove;
end;

function TGraphService.List: variant;
var
  graphs: TOrmGraphObjArray;
  def: TGraphDef;
  triggers: variant;
  g, i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  graphs := fDatabase.Graphs.Graphs({activeonly=}false);
  def := TGraphDef.Create;
  try
    for g := 0 to high(graphs) do
    begin
      TDocVariantData(triggers).InitFast(dvArray);
      try
        def.FromJson(graphs[g].Definition);
        for i := 0 to high(def.Nodes) do
          if IdemPChar(pointer(def.Nodes[i].Kind), 'TRIGGER.') and
             (TDocVariantData(triggers).SearchItemByValue(
                def.Nodes[i].Kind) < 0) then
            TDocVariantData(triggers).AddItemText(def.Nodes[i].Kind);
      except
        // listed without its triggers
      end;
      TDocVariantData(result).AddItem(_ObjFast([
        'name', graphs[g].Name,
        'active', graphs[g].Active,
        'draft', graphs[g].Draft <> '',
        'updatedAt', graphs[g].UpdatedAt,
        'version', graphs[g].Version,
        'approved', not WrittenToApprove(graphs[g]),
        'runByAgents', graphs[g].RunByAgents,
        'triggers', triggers]));
      if graphs[g].Owner <> '' then
        with _Safe(TDocVariantData(result).Values[
               TDocVariantData(result).Count - 1])^ do
        begin
          AddValue('owner', RawUtf8ToVariant(graphs[g].Owner));
          AddValue('shared', graphs[g].Shared);
        end;
      VarClear(triggers);
    end;
  finally
    def.Free;
    ObjArrayClear(graphs);
  end;
end;

procedure TGraphService.Share(const aName: RawUtf8; aShared: boolean);
begin
  EGraph.RaiseU('The graphs of this program have no owner: there is nobody ' +
    'to share them with');
end;

procedure TGraphService.Activate(const aName: RawUtf8; aActive: boolean);
begin
  fWriter.Activate(aName, aActive, GraphBy(''));
end;

procedure TGraphService.LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
begin
  if not fDatabase.Graphs.SetGraphRunByAgents(aName, aAllowed) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
end;

procedure TGraphService.Publish(const aName: RawUtf8);
begin
  fWriter.Publish(aName, GraphBy(''));
end;

procedure TGraphService.Discard(const aName: RawUtf8);
begin
  fWriter.Discard(aName, GraphBy(''));
end;

function TGraphService.SaveVersion(const aName: RawUtf8;
  const aGraph: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := fWriter.Save(aName, aGraph, GraphBy('', aOrigin, aBase));
end;

function TGraphService.PublishVersion(const aName: RawUtf8; aBase: integer;
  const aOrigin: RawUtf8): integer;
begin
  result := fWriter.Publish(aName, GraphBy('', aOrigin, aBase));
end;

function TGraphService.Versions(const aName: RawUtf8;
  aLimit: integer): variant;
begin
  result := fWriter.Versions(aName, aLimit);
end;

function TGraphService.LoadVersion(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := fWriter.LoadVersion(aName, aVersion);
end;

function TGraphService.RestoreVersion(const aName: RawUtf8;
  aVersion, aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := fWriter.Restore(aName, aVersion, GraphBy('', aOrigin, aBase));
end;

procedure TGraphService.ApproveVersion(const aName: RawUtf8;
  aVersion: integer);
begin
  fWriter.Approve(aName, GraphBy('', '', aVersion));
end;

function TGraphService.ApprovalReasons(
  const aName: RawUtf8): TRawUtf8DynArray;
var
  json: RawUtf8;
  toapprove: boolean;
  def: TGraphDef;
begin
  if not fDatabase.Graphs.LoadExecuted(aName, {draft=}true, json,
       toapprove) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
  def := TGraphDef.Create;
  try
    def.FromJson(json);
    result := NeedsApproval(def, fRegistry, fDatabase.Graphs);
  finally
    def.Free;
  end;
end;

function TGraphService.PruneVersions(aKeep: integer): integer;
begin
  result := fWriter.Prune(aKeep);
end;

end.
