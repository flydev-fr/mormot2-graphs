/// the agents which the users of a server connected to it
// - part of the mormot2-graphs project
unit harness.dom.client;

{
  *****************************************************************************

    - TOrmGraphClient: what one user lets one agent do, as stored
    - IGraphClients: implemented by harness.infra.store.client

    An agent is known here by the identifier it has for the authorization
    server: the address of its metadata document, or the one it was given when
    it registered. The tokens are not here, and no secret is: Mark recognises
    the password of the user, and neither gives it nor lets anyone log in.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.crypt.core,
  mormot.orm.base,
  mormot.orm.core;

type
  /// what one user lets one agent do
  // - it limits every token this agent has for this user, whenever each one
  // was given: without this row, none of them is accepted
  TOrmGraphClient = class(TOrm)
  protected
    fKey, fOwner, fClient, fName, fHost, fRedirect, fScopes, fGraphs,
      fMark: RawUtf8;
    fEveryGraph: boolean;
    fGrantedAt, fUsedAt: TUnixMSTime;
  published
    /// what GraphClientKey() gives for Owner and Client
    property Key: RawUtf8 index 64
      read fKey write fKey stored AS_UNIQUE;
    /// the user of the server
    property Owner: RawUtf8 index 100
      read fOwner write fOwner;
    /// the "client_id" of the agent
    property Client: RawUtf8 index 512
      read fClient write fClient;
    /// the name the agent gives itself: nobody checked it
    property Name: RawUtf8 index 200
      read fName write fName;
    /// the host which published the metadata of the agent - '' for an agent
    // which registered by itself, and which nobody then vouches for
    property Host: RawUtf8 index 255
      read fHost write fHost;
    /// the host the browser of the user was sent back to
    property Redirect: RawUtf8 index 255
      read fRedirect write fRedirect;
    /// the rights which were given, separated by a space
    property Scopes: RawUtf8
      read fScopes write fScopes;
    /// all the graphs its user sees, also the ones made later
    property EveryGraph: boolean
      read fEveryGraph write fEveryGraph;
    /// the names of the only graphs it has, as a JSON array of texts
    property Graphs: RawUtf8
      read fGraphs write fGraphs;
    /// what recognises the password its user had: see GraphPasswordMark
    property Mark: RawUtf8 index 190
      read fMark write fMark;
    property GrantedAt: TUnixMSTime
      read fGrantedAt write fGrantedAt;
    /// 0 if it never came
    property UsedAt: TUnixMSTime
      read fUsedAt write fUsedAt;
  end;
  TOrmGraphClientObjArray = array of TOrmGraphClient;

  /// persistence of the agents of the users
  // - every method is thread-safe
  IGraphClients = interface
    ['{E1A7D3B4-5C08-4F6E-9B21-7D3F0C9A6E58}']
    function Find(const aOwner, aClient: RawUtf8;
      aRow: TOrmGraphClient): boolean;
    /// add what a user gives to an agent, or replace what it gave before
    // - its Key is set here
    procedure Save(aRow: TOrmGraphClient);
    /// remember when an agent came - nothing if it is not there any more
    procedure Touch(const aOwner, aClient: RawUtf8; aAt: TUnixMSTime);
    /// change the graphs of an agent, and nothing else of it
    function SetGraphs(const aOwner, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: RawUtf8): boolean;
    /// forget an agent - false if there was nothing to forget
    // - aGrantedAt is the GrantedAt of what was read before: what its user
    // chose since is then kept; 0 removes it in any case
    function Remove(const aOwner, aClient: RawUtf8;
      aGrantedAt: TUnixMSTime = 0): boolean;
    /// the agents of a user, or of everyone if aOwner is '', by name
    // - to be freed by ObjArrayClear()
    function List(const aOwner: RawUtf8): TOrmGraphClientObjArray;
  end;

/// what a user and an agent are stored under
// - the database does not tell an upper case letter from a lower case one,
// and the identifiers of two agents may differ by that only
function GraphClientKey(const aOwner, aClient: RawUtf8): RawUtf8;


implementation

function GraphClientKey(const aOwner, aClient: RawUtf8): RawUtf8;
begin
  // the name of a user is compared as its server does it
  result := Sha256(LowerCaseU(aOwner) + #10 + aClient);
end;

end.
