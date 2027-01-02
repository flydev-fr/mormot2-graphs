/// the stored swarms with their versions, and the port which stores them
// - part of the mormot2-graphs project
unit harness.dom.swarm.version;

{
  *****************************************************************************

    - TOrmSwarm: a swarm of a user, and which of its versions is published
    - TOrmSwarmVersion: what a swarm was after one change
    - ISwarmVersions: implemented by harness.infra.store.orm

    A swarm belongs to the user who wrote it, and to nobody else, as the
    agents it names: it is found by AgentKey and AgentOwnerKey, in a table
    of its own, so that a swarm and an agent may have the same name.

    The versions of a swarm are numbered from 1. What a version is never
    changes once it is stored: only whether it was published. The last one
    is a draft until its user publishes it, and a swarm keeps the version
    which was published while it is written again.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.orm.base,
  mormot.orm.core;

type
  /// a swarm of a user
  TOrmSwarm = class(TOrm)
  protected
    fKey: RawUtf8;
    fOwnerKey: RawUtf8;
    fOwner: RawUtf8;
    fName: RawUtf8;
    fVersion: integer;
    fPublishedVersion: integer;
    fUpdatedAt: TUnixMSTime;
  published
    /// AgentKey(Owner, Name): what it is found by
    property Key: RawUtf8 index 64
      read fKey write fKey stored AS_UNIQUE;
    /// AgentOwnerKey(Owner): what the swarms of a user are found by
    property OwnerKey: RawUtf8 index 64
      read fOwnerKey write fOwnerKey;
    /// the user of a server it belongs to - '' in a program with no user
    property Owner: RawUtf8 index 100
      read fOwner write fOwner;
    /// as it was written the first time
    property Name: RawUtf8 index 100
      read fName write fName;
    /// the number of its last TOrmSwarmVersion
    property Version: integer
      read fVersion write fVersion;
    /// the version which is used by who names none - 0 if none was published
    property PublishedVersion: integer
      read fPublishedVersion write fPublishedVersion;
    property UpdatedAt: TUnixMSTime
      read fUpdatedAt write fUpdatedAt;
  end;
  TOrmSwarmObjArray = array of TOrmSwarm;

  /// what a swarm was after one change
  // - only its publication is updated once it is stored
  TOrmSwarmVersion = class(TOrm)
  protected
    fSwarm: RawUtf8;
    fNumber: integer;
    fSavedAt: TUnixMSTime;
    fOrigin: RawUtf8;
    fWasPublished: boolean;
    fPublishedAt: TUnixMSTime;
    fDefinition: RawUtf8;
  published
    /// the TOrmSwarm.Key
    property Swarm: RawUtf8 index 64
      read fSwarm write fSwarm;
    /// 1 for the first change of this swarm
    property Number: integer
      read fNumber write fNumber;
    property SavedAt: TUnixMSTime
      read fSavedAt write fSavedAt;
    /// what made the change, as for a graph: "editor", "mcp:<client>"..
    // - '' for a version which was stored before an origin was kept, which
    // only an editor wrote
    property Origin: RawUtf8 index 100
      read fOrigin write fOrigin;
    /// it is, or it once was, the published version of its swarm: who named
    // it may still use it
    property WasPublished: boolean
      read fWasPublished write fWasPublished;
    /// when it was published first - 0 if it never was
    property PublishedAt: TUnixMSTime
      read fPublishedAt write fPublishedAt;
    /// SwarmDefinitionToJson: the agents by their name and version only
    property Definition: RawUtf8
      read fDefinition write fDefinition;
  end;

  /// persistence of the swarms with their versions
  // - every method is thread-safe
  // - a swarm is only ever asked with its owner: the one of another user is
  // as one which is not there
  ISwarmVersions = interface
    ['{7A1D5C38-2E9B-4B60-8F4A-3C6D0E9B5A17}']
    /// nobody else changes a swarm of this store until Leave
    // - for who reads a swarm, checks it, then writes it
    // - the thread which entered may enter again
    procedure Enter;
    procedure Leave;
    /// what is stored of a swarm - returns false if there is no such swarm
    function Current(const aOwner, aName: RawUtf8; aSwarm: TOrmSwarm): boolean;
    /// one version of a swarm - returns false if it is not there
    function Load(const aOwner, aName: RawUtf8; aNumber: integer;
      aVersion: TOrmSwarmVersion): boolean;
    /// the swarms of a user, by name - to be freed by ObjArrayClear()
    function Swarms(const aOwner: RawUtf8): TOrmSwarmObjArray;
    /// store a new version of a swarm, and what the swarm becomes: both or
    // none
    // - aSwarm comes from Current, or is new with its Owner and its Name
    // - aVersion has its Definition and its Origin: its number and its time
    // are set here, and the number is the one of aSwarm
    procedure Store(aSwarm: TOrmSwarm; aVersion: TOrmSwarmVersion);
    /// store which version of a swarm is published, and that this version
    // was: both or none
    // - aSwarm comes from Current, and aVersion from Load
    procedure Publish(aSwarm: TOrmSwarm; aVersion: TOrmSwarmVersion);
  end;


implementation

end.
