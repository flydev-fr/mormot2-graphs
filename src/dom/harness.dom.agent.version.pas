/// the stored agents with their versions, and the port which stores them
// - part of the mormot2-graphs project
unit harness.dom.agent.version;

{
  *****************************************************************************

    - TOrmAgent: an agent of a user, and which of its versions is published
    - TOrmAgentVersion: what an agent was after one change
    - IAgentVersions: implemented by harness.infra.store.orm

    An agent belongs to the user who wrote it, and to nobody else: neither an
    administrator nor a program with no user sees it. Two users may give the
    same name to their agents. A program with no user has the agents of '',
    which no user has.

    The versions of an agent are numbered from 1. What a version is never
    changes once it is stored: only whether it was approved, and whether it
    was published. The last one is a draft until a user approves it; it may
    then be published, and an agent keeps the version which was published
    while it is written again.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.crypt.core,
  mormot.orm.base,
  mormot.orm.core;

type
  /// an agent of a user
  TOrmAgent = class(TOrm)
  protected
    fKey: RawUtf8;
    fOwnerKey: RawUtf8;
    fOwner: RawUtf8;
    fName: RawUtf8;
    fVersion: integer;
    fApproved: boolean;
    fPublishedVersion: integer;
    fDescription: RawUtf8;
    fUpdatedAt: TUnixMSTime;
  published
    /// AgentKey(Owner, Name): what it is found by
    // - a text compares as its collation says, and two users are never one
    property Key: RawUtf8 index 64
      read fKey write fKey stored AS_UNIQUE;
    /// AgentOwnerKey(Owner): what the agents of a user are found by
    property OwnerKey: RawUtf8 index 64
      read fOwnerKey write fOwnerKey;
    /// the user of a server it belongs to - '' in a program with no user
    property Owner: RawUtf8 index 100
      read fOwner write fOwner;
    /// as it was written the first time
    property Name: RawUtf8 index 100
      read fName write fName;
    /// the number of its last TOrmAgentVersion
    property Version: integer
      read fVersion write fVersion;
    /// a user approved its last version
    property Approved: boolean
      read fApproved write fApproved;
    /// the version which is used by who names none - 0 if none was published
    property PublishedVersion: integer
      read fPublishedVersion write fPublishedVersion;
    /// the description of its last version
    property Description: RawUtf8
      read fDescription write fDescription;
    property UpdatedAt: TUnixMSTime
      read fUpdatedAt write fUpdatedAt;
  end;
  TOrmAgentObjArray = array of TOrmAgent;

  /// what an agent was after one change
  // - only its approval and its publication are updated once it is stored
  TOrmAgentVersion = class(TOrm)
  protected
    fAgent: RawUtf8;
    fNumber: integer;
    fSavedAt: TUnixMSTime;
    fRestored: integer;
    fOrigin: RawUtf8;
    fApproved: boolean;
    fApprovedAt: TUnixMSTime;
    fWasPublished: boolean;
    fPublishedAt: TUnixMSTime;
    fDescription: RawUtf8;
    fDefinition: RawUtf8;
  published
    /// the TOrmAgent.Key
    property Agent: RawUtf8 index 64
      read fAgent write fAgent;
    /// 1 for the first change of this agent
    property Number: integer
      read fNumber write fNumber;
    property SavedAt: TUnixMSTime
      read fSavedAt write fSavedAt;
    /// the version whose content this one has again - 0 for a plain change
    property Restored: integer
      read fRestored write fRestored;
    /// what made the change, as for a graph: "editor", "mcp:<client>"..
    // - '' for a version which was stored before an origin was kept, which
    // only an editor wrote
    property Origin: RawUtf8 index 100
      read fOrigin write fOrigin;
    /// a user approved it
    property Approved: boolean
      read fApproved write fApproved;
    /// when it was approved - 0 if it was not
    property ApprovedAt: TUnixMSTime
      read fApprovedAt write fApprovedAt;
    /// it is, or it once was, the published version of its agent: who named
    // it may still use it
    property WasPublished: boolean
      read fWasPublished write fWasPublished;
    /// when it was published first - 0 if it never was
    property PublishedAt: TUnixMSTime
      read fPublishedAt write fPublishedAt;
    /// the description of its Definition, for a list which has none
    property Description: RawUtf8
      read fDescription write fDescription;
    /// AgentDefinitionToJson
    property Definition: RawUtf8
      read fDefinition write fDefinition;
  end;
  TOrmAgentVersionObjArray = array of TOrmAgentVersion;

  /// persistence of the agents with their versions
  // - every method is thread-safe
  // - an agent is only ever asked with its owner: the one of another user is
  // as one which is not there
  IAgentVersions = interface
    ['{4E8C2A71-6B3D-4F95-A0C7-9D1E5B7F2A63}']
    /// nobody else changes an agent of this store until Leave
    // - for who reads an agent, checks it, then writes it: every writer of a
    // database enters the same store, so that none writes over what it did
    // not read
    // - the thread which entered may enter again
    procedure Enter;
    procedure Leave;
    /// what is stored of an agent - returns false if there is no such agent
    function Current(const aOwner, aName: RawUtf8; aAgent: TOrmAgent): boolean;
    /// one version of an agent - returns false if it is not there
    function Load(const aOwner, aName: RawUtf8; aNumber: integer;
      aVersion: TOrmAgentVersion): boolean;
    /// the agents of a user, by name - to be freed by ObjArrayClear()
    function Agents(const aOwner: RawUtf8): TOrmAgentObjArray;
    /// the versions of an agent without their Definition, last one first
    // - to be freed by ObjArrayClear()
    function Versions(const aOwner, aName: RawUtf8): TOrmAgentVersionObjArray;
    /// store a new version of an agent, and what the agent becomes: both or
    // none
    // - aAgent comes from Current, or is new with its Owner and its Name
    // - aVersion has its Definition, its Description, its Origin, and what it
    // restores:
    // its number and its time are set here, and the number is the one of
    // aAgent, which is not approved any more
    procedure Store(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
    /// store that the last version of an agent was approved, in the agent
    // and in the version: both or none
    // - aAgent comes from Current, and aVersion from Load
    procedure Approve(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
    /// store which version of an agent is published, and that this version
    // was: both or none
    // - aAgent comes from Current, and aVersion from Load
    procedure Publish(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
  end;

/// what the agents of a user are stored by: the name of a user has no case
// for the letters of ASCII, as where it logs in, and nothing else is folded
function AgentOwnerKey(const aOwner: RawUtf8): RawUtf8;

/// a nonempty scope even for the local catalogue, with the same case rules
function AgentRunScope(const aOwner: RawUtf8): RawUtf8;

/// what an agent of a user is stored by: the name of an agent has no case
// either
function AgentKey(const aOwner, aName: RawUtf8): RawUtf8;


implementation

function Folded(const aText: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := aText;
  for i := 1 to length(result) do
    if result[i] in ['A'..'Z'] then
      result[i] := AnsiChar(ord(result[i]) + 32);
end;

function AgentOwnerKey(const aOwner: RawUtf8): RawUtf8;
begin
  result := Sha256(Folded(aOwner));
end;

function AgentRunScope(const aOwner: RawUtf8): RawUtf8;
begin
  result := '@' + Folded(aOwner);
end;

function AgentKey(const aOwner, aName: RawUtf8): RawUtf8;
var
  text: RawUtf8;
begin
  // after a text of a known length, a name is only a name
  text := AgentOwnerKey(aOwner) + '/' + Folded(aName);
  result := Sha256(text);
end;

end.
