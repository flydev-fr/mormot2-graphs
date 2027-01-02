/// the versions of the stored graphs, and the port which stores them
// - part of the mormot2-graphs project
unit harness.dom.graph.version;

{
  *****************************************************************************

    - TOrmGraphVersion: what a graph was after one change, and who made it
    - IGraphVersions: implemented by harness.infra.store.version

    The versions of a graph are numbered from 1, and a number is never given
    twice for a name, even after the graph was removed: who read a version may
    then write on it, or approve it, and nothing else. The last one is always
    what who writes the graph reads: its draft when it has one, or what it
    executes.
    A graph which was stored before there were versions is at version 0, until
    it is written again.

    What an agent writes is to be approved by a user before it may do more
    than compute: see harness.app.graph.guard for what is then refused.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.graph.store;

const
  /// what gives a writer which does not say the version it started from
  GRAPH_ANY_VERSION = -1;
  /// the origin of a change which says none
  GRAPH_EDITOR = 'editor';
  /// how the origin of a change made by an agent begins
  GRAPH_AGENT = 'mcp';
  GRAPH_BUILDER = 'mcp:builder/';
  /// the author of what the agents of a computer do where nobody logs in
  GRAPH_LOCAL_USER = 'local';
  /// the longest origin which is kept, in bytes: a longer one is cut
  GRAPH_ORIGIN_MAX = 100;

type
  /// what a graph was after one change
  // - or, with no SavedAt, the last number of a graph which was removed:
  // IGraphVersions never gives such a row
  // - only its approval is updated once it is stored
  TOrmGraphVersion = class(TOrm)
  protected
    fGraph: RawUtf8;
    fNumber: integer;
    fSavedAt: TUnixMSTime;
    fAuthor: RawUtf8;
    fOrigin: RawUtf8;
    fDraft: boolean;
    fRestored: integer;
    fToApprove: boolean;
    fApprovedBy: RawUtf8;
    fApprovedAt: TUnixMSTime;
    fDefinition: RawUtf8;
  published
    /// the TOrmGraph.Name
    property Graph: RawUtf8 index 250
      read fGraph write fGraph;
    /// 1 for the first change of this graph, or the next one after a graph of
    // this name which was removed
    property Number: integer
      read fNumber write fNumber;
    property SavedAt: TUnixMSTime
      read fSavedAt write fSavedAt;
    /// the user of a server who made the change - '' in a program with no user
    property Author: RawUtf8 index 100
      read fAuthor write fAuthor;
    /// what made the change, as it says itself: "editor", "mcp:<client>"..
    property Origin: RawUtf8 index 100
      read fOrigin write fOrigin;
    /// it was the draft of an active graph: its triggers did not execute it
    property Draft: boolean
      read fDraft write fDraft;
    /// the version whose content this one has again - 0 for a plain change
    property Restored: integer
      read fRestored write fRestored;
    /// an agent wrote it, and no user approved it since
    property ToApprove: boolean
      read fToApprove write fToApprove;
    /// the user who approved what an agent wrote - '' in a program with no user
    property ApprovedBy: RawUtf8 index 100
      read fApprovedBy write fApprovedBy;
    /// when it was approved - 0 for what never needed it, or was not yet
    property ApprovedAt: TUnixMSTime
      read fApprovedAt write fApprovedAt;
    /// TGraphDef.ToJson
    property Definition: RawUtf8
      read fDefinition write fDefinition;
  end;
  TOrmGraphVersionObjArray = array of TOrmGraphVersion;

  /// persistence of the graphs with their versions
  // - every method is thread-safe
  IGraphVersions = interface
    ['{7D1B6E32-95C4-4F0A-8E27-0B9A4C6D3F18}']
    /// what is stored of a graph - returns false if there is no such graph
    function Current(const aName: RawUtf8; aGraph: TOrmGraph): boolean;
    /// store what a graph becomes and the version which says it: both or none
    // - aGraph comes from Current, or is new
    // - aVersion says who made the change: what it has of the graph, its
    // number and its time are set here, and the number is the one of aGraph
    // - with no aVersion, only the time of the graph changes
    procedure Store(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    /// store as well whether the triggers of a graph start it, and forget what
    // they remember: all of it, or none
    // - aGraph comes from Current, and aVersion is as for Store
    // - with no aVersion, the time of the graph does not change
    procedure Activate(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    /// store whether what a graph is still has to be approved, and who
    // approved its version: both or none
    // - aGraph comes from Current, and aVersion from Load - or is nil if this
    // version is not there
    // - neither the version nor the time of the graph changes
    procedure Approve(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    /// one version of a graph - returns false if it is not there
    function Load(const aName: RawUtf8; aNumber: integer;
      aVersion: TOrmGraphVersion): boolean;
    /// the last versions of a graph without their Definition, last one first
    // - all of them if aLimit is 0 - to be freed by ObjArrayClear()
    function List(const aName: RawUtf8;
      aLimit: integer): TOrmGraphVersionObjArray;
    /// forget the versions of every graph but its aKeep last ones
    // - the last one is always kept - returns how many were forgotten
    function Prune(aKeep: integer): integer;
  end;

/// if the origin of a change says that an agent made it
// - the server of the agents writes this origin, not the agent
function IsAgentOrigin(const aOrigin: RawUtf8): boolean;


implementation

function IsAgentOrigin(const aOrigin: RawUtf8): boolean;
begin
  // any word which begins like it: better one approval too many
  result := IdemPropNameU(copy(TrimU(aOrigin), 1, length(GRAPH_AGENT)),
    GRAPH_AGENT);
end;

end.