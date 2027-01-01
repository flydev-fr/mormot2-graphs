/// the stored graphs and their runs, and the port which stores them
// - part of the mormot2-graphs project
unit harness.dom.graph.store;

{
  *****************************************************************************

    - TOrmGraph, TOrmGraphRun: a graph, and one execution of it
    - TOrmSecret, TOrmTriggerState: what is kept for the graphs
    - IGraphRepository: implemented by harness.infra.store.orm

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.orm.base,
  mormot.orm.core;

type
  /// visibility of the exact graph revision an execution loaded
  TGraphAccess = record
    Owner: RawUtf8;
    Shared: boolean;
    /// Read together with the live definition and its execution permissions.
    GraphId: Int64;
    Version: integer;
    HasDraft: boolean;
  end;
  PGraphAccess = ^TGraphAccess;

  TGraphRunState = (
    grRunning,
    grCompleted,
    grFailed,
    grStopped);

  /// what started an execution of a run: a user, a trigger or an agent, or
  // the failure of a graph which was approved, or was not
  // - gcUnknown is what a run has which was stored before this was kept
  TGraphCaller = (
    gcUnknown,
    gcUser,
    gcApproved,
    gcToApprove);

  /// a stored graph
  TOrmGraph = class(TOrm)
  protected
    fName: RawUtf8;
    fDefinition: RawUtf8;
    fDraft: RawUtf8;
    fUpdatedAt: TUnixMSTime;
    fActive: boolean;
    fOwner: RawUtf8;
    fShared: boolean;
    fVersion: integer;
    fToApprove: boolean;
    fDraftToApprove: boolean;
    fRunByAgents: boolean;
  published
    property Name: RawUtf8 index 250
      read fName write fName stored AS_UNIQUE;
    /// TGraphDef.ToJson
    property Definition: RawUtf8
      read fDefinition write fDefinition;
    /// what is being written of an active graph, and is not published - or ''
    // - Definition is what its triggers and the other graphs execute
    property Draft: RawUtf8
      read fDraft write fDraft;
    property UpdatedAt: TUnixMSTime
      read fUpdatedAt write fUpdatedAt;
    /// its triggers start it
    property Active: boolean
      read fActive write fActive;
    /// the user of a server it belongs to - '' when it belongs to nobody,
    // and every user sees it
    property Owner: RawUtf8 index 100
      read fOwner write fOwner;
    /// the other users see it as well
    property Shared: boolean
      read fShared write fShared;
    /// the number of its last TOrmGraphVersion - 0 if it was not written
    // since there are versions
    property Version: integer
      read fVersion write fVersion;
    /// an agent wrote its Definition, and no user approved it since
    // - false for what was stored before agents could write
    property ToApprove: boolean
      read fToApprove write fToApprove;
    /// the same of its Draft - false without one
    property DraftToApprove: boolean
      read fDraftToApprove write fDraftToApprove;
    /// a user lets the agents start it once it is approved
    // - it is no part of its versions: writing the graph never changes it
    property RunByAgents: boolean
      read fRunByAgents write fRunByAgents;
  end;
  TOrmGraphObjArray = array of TOrmGraph;

  /// a secret of the graphs, as stored
  TOrmSecret = class(TOrm)
  protected
    fName: RawUtf8;
    fValue: RawUtf8;
    fUpdatedAt: TUnixMSTime;
  published
    property Name: RawUtf8 index 100
      read fName write fName stored AS_UNIQUE;
    /// encrypted, then as Base64
    property Value: RawUtf8
      read fValue write fValue;
    property UpdatedAt: TUnixMSTime
      read fUpdatedAt write fUpdatedAt;
  end;

  /// what a trigger remembers from one process to the next, as stored
  TOrmTriggerState = class(TOrm)
  protected
    fKey: RawUtf8;
    fState: RawUtf8;
    fUpdatedAt: TUnixMSTime;
  published
    /// the graph, a slash, the node
    property Key: RawUtf8 index 250
      read fKey write fKey stored AS_UNIQUE;
    property State: RawUtf8
      read fState write fState;
    property UpdatedAt: TUnixMSTime
      read fUpdatedAt write fUpdatedAt;
  end;

  /// one execution of a graph
  TOrmGraphRun = class(TOrm)
  protected
    fAgentScope: RawUtf8;
    fAgentVersions: variant;
    fDefinition: RawUtf8;
    fNodes: variant;
    fSeq: integer;
    fExecution: integer;
    fGraph: RawUtf8;
    fFlow: TID;
    fState: TGraphRunState;
    fInput: variant;
    fError: RawUtf8;
    fUsd: double;
    fStartedAt, fEndedAt: TUnixMSTime;
    fOrigin, fAuthor: RawUtf8;
    fDraft: boolean;
    fTarget: RawUtf8;
    fCaller: TGraphCaller;
  published
    /// the TOrmGraph.Name
    property Graph: RawUtf8 index 250
      read fGraph write fGraph;
    /// the TOrmFlow which is its journal
    property Flow: TID
      read fFlow write fFlow;
    property State: TGraphRunState
      read fState write fState;
    property Input: variant
      read fInput write fInput;
    property Error: RawUtf8
      read fError write fError;
    property Usd: double
      read fUsd write fUsd;
    property StartedAt: TUnixMSTime
      read fStartedAt write fStartedAt;
    property EndedAt: TUnixMSTime
      read fEndedAt write fEndedAt;
    /// the graph as it was at its last execution, as JSON
    property Definition: RawUtf8
      read fDefinition write fDefinition;
    /// empty for inline runs, otherwise '@' followed by the catalogue owner
    property AgentScope: RawUtf8
      read fAgentScope write fAgentScope;
    /// immutable references by execution and node, never provider settings
    property AgentVersions: variant
      read fAgentVersions write fAgentVersions;
    /// what each node became at its last execution, by node identifier
    property Nodes: variant
      read fNodes write fNodes;
    /// the number of its last event: it never restarts
    property Seq: integer
      read fSeq write fSeq;
    /// how many times it was executed
    property Execution: integer
      read fExecution write fExecution;
    /// the agent which started its last execution, e.g. 'mcp:claude' - ''
    // for a user, a trigger, or the failure of another graph
    property Origin: RawUtf8 index 100
      read fOrigin write fOrigin;
    /// the user this agent works for - '' without an agent
    property Author: RawUtf8 index 100
      read fAuthor write fAuthor;
    /// its last execution was asked for what is written of the graph,
    // published or not
    // - with Target and Caller, it is how this execution was started: a run
    // which goes on by itself is started the same way
    property Draft: boolean
      read fDraft write fDraft;
    /// the node its last execution stops at - '' for the whole graph
    property Target: RawUtf8
      read fTarget write fTarget;
    /// what started its last execution - gcUnknown if it was stored before
    // this was kept: such a run never goes on by itself
    property Caller: TGraphCaller
      read fCaller write fCaller;
  end;
  TOrmGraphRunObjArray = array of TOrmGraphRun;

  /// persistence of the graphs and of their executions
  // - every method is thread-safe
  IGraphRepository = interface
    ['{2C9F4D60-8A13-4B0E-A6D2-91E3B7F5C0A5}']
    /// store what a graph executes: its draft is forgotten
    // - no version is kept of it: TGraphWriter is what changes it for a user
    procedure SaveGraph(const aName, aDefinition: RawUtf8);
    function LoadGraph(const aName: RawUtf8; out aDefinition: RawUtf8): boolean;
    /// returns false if this graph has no draft
    function LoadDraft(const aName: RawUtf8; out aDraft: RawUtf8): boolean;
    /// what an execution of a graph executes, and whether an agent wrote it
    // and nobody approved it since: both read at once
    // - with aDraft, its draft if it has one - false if there is no such graph
    // - aRunByAgents is whether a user lets the agents start it: read at once
    // too, since this permission is for what is there with it
    function LoadExecuted(const aName: RawUtf8; aDraft: boolean;
      out aDefinition: RawUtf8; out aToApprove: boolean;
      aRunByAgents: PBoolean = nil; aAccess: PGraphAccess = nil): boolean;
    /// remove a graph with its versions, but the number of the last one: it
    // is not given again to another graph of this name
    function DeleteGraph(const aName: RawUtf8): boolean;
    function GraphNames: TRawUtf8DynArray;
    /// every graph, or the active ones - to be freed by ObjArrayClear()
    function Graphs(aActiveOnly: boolean): TOrmGraphObjArray;
    /// who a graph belongs to - false if there is no such graph
    function GraphOwner(const aName: RawUtf8; out aOwner: RawUtf8;
      out aShared: boolean): boolean;
    function SetGraphOwner(const aName, aOwner: RawUtf8;
      aShared: boolean): boolean;
    /// whether the agents may start a graph: see LoadExecuted
    // - returns false if there is no such graph
    function SetGraphRunByAgents(const aName: RawUtf8;
      aAllowed: boolean): boolean;
    /// forget the runs of a graph but its aKeep last ones, with their journal
    // and the sessions of their agents: the files they stored stay
    // - a run in execution is kept - returns how many were forgotten
    function PruneRuns(const aGraph: RawUtf8; aKeep: integer): integer;
    /// the graphs which have runs, removed ones included
    function RunGraphs: TRawUtf8DynArray;
    /// what TStoredSecrets keeps: values are already encrypted
    procedure SaveSecret(const aName: RawUtf8; const aValue: RawByteString);
    function LoadSecret(const aName: RawUtf8; out aValue: RawByteString): boolean;
    function DeleteSecret(const aName: RawUtf8): boolean;
    /// store several rows as one: all of them, or none
    procedure SaveSecrets(const aNames: TRawUtf8DynArray;
      const aValues: TRawByteStringDynArray);
    function SecretNames: TRawUtf8DynArray;
    /// what a trigger remembers - '' forgets it
    procedure SaveTriggerState(const aKey, aState: RawUtf8);
    function LoadTriggerState(const aKey: RawUtf8; out aState: RawUtf8): boolean;
    /// add a new run, or update an existing one
    procedure SaveRun(aRun: TOrmGraphRun);
    function LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
    /// most recent first, to be freed by ObjArrayClear()
    function Runs(const aGraph: RawUtf8; aLimit: integer): TOrmGraphRunObjArray;
    /// as Runs, of every graph which this user sees: the ones which are its
    // own, shared or of nobody, and the ones which were removed
    function RunsFor(const aUser: RawUtf8;
      aLimit: integer; const aGraph: RawUtf8 = '';
      aAdmin: boolean = false): TOrmGraphRunObjArray;
    /// the runs which are stored as grRunning
    function RunningRuns: TInt64DynArray;
    /// any grRunning run was interrupted by the end of its process
    procedure CloseRuns;
  end;

function ToText(aState: TGraphRunState): RawUtf8; overload;


implementation

const
  RUN_TXT: array[TGraphRunState] of RawUtf8 = (
    'running', 'completed', 'failed', 'stopped');

function ToText(aState: TGraphRunState): RawUtf8;
begin
  result := RUN_TXT[aState];
end;

end.
