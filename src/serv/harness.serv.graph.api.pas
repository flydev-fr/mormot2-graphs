/// what an editor or a remote client calls to draw and run graphs
// - part of the mormot2-graphs project
unit harness.serv.graph.api;

{
  *****************************************************************************

    IGraphService only exchanges names, numbers and JSON values, so that the
    same interface is used in the same process, or over HTTP as a mORMot
    interface-based service.

    This unit is all a client needs to know: nothing of what executes the
    graphs. The two ends of a connection share it.
    - harness.serv.graph implements IGraphService in a process
    - harness.serv.remote publishes it, for the users of a server
    - harness.serv.remote.client calls it from another process

    Its last methods improve the system prompt of an agent from what it was
    asked in completed runs: harness.serv.improvement answers them.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.text,
  mormot.core.interfaces;

const
  /// the first part of the address of the service
  GRAPH_ROOT = 'harness';

type
  /// exception raised when a server can not be started or reached
  EGraphRemote = class(ESynException);

  /// draw, store, execute and follow graphs
  // - every method is thread-safe, and raises an exception on error
  IGraphService = interface(IInvokable)
    ['{B04CD524-7907-494A-A42C-B14FFA57A7B8}']
    /// the kinds of nodes, as an array of objects - see ToVariant()
    function Catalog: variant;
    /// what is wrong in a graph - returns nothing if it can be executed
    function Validate(const aGraph: variant): TRawUtf8DynArray;
    /// store a graph, which may not be valid yet
    // - whatever its version is now: see SaveVersion
    procedure Save(const aName: RawUtf8; const aGraph: variant);
    /// what is written of a graph, with its present number as "version"
    // - it also has "approved": false if an agent wrote it, and no user
    // approved it since, and "runByAgents": true if a user lets the agents
    // start it - what a caller saves with these members does not change them
    // - returns null if there is no such graph
    function Load(const aName: RawUtf8): variant;
    function Names: TRawUtf8DynArray;
    /// remove a graph and its versions - its runs stay
    function Remove(const aName: RawUtf8): boolean;
    /// the stored graphs, as an array of objects with "name", "active",
    // "updatedAt", "version" and the kinds of their "triggers"
    // - "approved" is false if an agent wrote what is written of it, and no
    // user approved it since: see ApproveVersion
    // - "runByAgents" is true if a user lets the agents start it: see
    // LetAgentsRun
    function List: variant;
    /// let the triggers of a graph start it, or not
    // - Save then keeps what is written of it as a draft: its triggers, and
    // the graphs which call it, execute what was published
    // - a graph which is not active any more has no draft: what was written
    // of it is what it is
    // - raise EGraph if an agent wrote it and no user approved it
    procedure Activate(const aName: RawUtf8; aActive: boolean);
    /// let the other users of a server see and use a graph, or keep it to
    // its owner and to the administrators
    // - raise EGraph where the graphs have no owner: a program with no user
    procedure Share(const aName: RawUtf8; aShared: boolean);
    /// a user lets the agents start a graph once it is approved, with any
    // input, or not any more: false for a graph which nobody allowed
    // - what an agent wrote and nobody approved needs no permission, since it
    // is only executed if it is harmless
    // - it is kept with the graph whatever its versions become, until the
    // graph is removed - raise EGraph if there is no such graph
    // - the server of the agents never calls this
    procedure LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
    /// what was written of an active graph becomes what it executes
    // - raise EGraph if it has no draft, or if its draft is not valid
    procedure Publish(const aName: RawUtf8);
    /// forget what was written of an active graph since it was published
    procedure Discard(const aName: RawUtf8);
    /// as Save, only if the graph is still at the version which was read, and
    // returns its new version
    // - aBase is the "version" Load or List gave, 0 for a graph which is not
    // stored yet, or a negative number to write over any version
    // - aOrigin says in some words what makes the change, e.g. 'mcp:claude':
    // 'editor' if it is '', cut after 100 bytes - its author is not given:
    // the server knows its user
    // - a graph which is saved as it already is stays at its version
    // - raise EGraph if the graph is at another version
    function SaveVersion(const aName: RawUtf8; const aGraph: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    /// as Publish, with the same aBase and aOrigin as SaveVersion
    function PublishVersion(const aName: RawUtf8; aBase: integer;
      const aOrigin: RawUtf8): integer;
    /// the last versions of a graph, last one first, as an array of objects
    // with "number", "savedAt", "author", "origin", "draft", "restored",
    // "approved", "approvedBy" and "approvedAt"
    // - every change of what is written of a graph is a version: when it is
    // saved, published, discarded or restored, and when a graph which has a
    // draft stops being active
    // - "draft" is true if its triggers did not execute it, "restored" is the
    // version whose content it has again, or 0
    // - "approved" is false for what an agent wrote until a user approves it,
    // "approvedAt" is 0 for what never needed it
    // - aLimit is 0 for all of them
    function Versions(const aName: RawUtf8; aLimit: integer): variant;
    /// what a graph was at a version, as Load gives it
    // - returns null if this version is not there
    function LoadVersion(const aName: RawUtf8; aVersion: integer): variant;
    /// write again what a graph was at a version, as SaveVersion does: it is
    // always a new version, and the draft of an active graph
    // - raise EGraph if this version is not there
    function RestoreVersion(const aName: RawUtf8; aVersion, aBase: integer;
      const aOrigin: RawUtf8): integer;
    /// a user approves what an agent wrote, which may then use secrets,
    // send mails, run programs or write files - and be activated
    // - a change is the one of an agent if its origin begins with 'mcp' - what
    // a user saves, restores or publishes needs no other approval
    // - aVersion is what the user read, and should be the present version:
    // raise EGraph if it is not
    // - the server of the agents never calls this
    procedure ApproveVersion(const aName: RawUtf8; aVersion: integer);
    /// what is written of a graph does more than compute and read public
    // addresses: one line per reason, e.g. "[send] uses the credential [me]",
    // or nothing for a harmless graph
    // - this is what a user approves with ApproveVersion, and what a graph
    // written by an agent does not do before
    // - whoever wrote it, approved or not - raise EGraph if it is unknown
    function ApprovalReasons(const aName: RawUtf8): TRawUtf8DynArray;
    /// forget the versions of every graph but its aKeep last ones
    // - the last one is always kept, and the numbers go on
    // - returns how many were forgotten
    function PruneVersions(aKeep: integer): integer;
    /// as Start, with what is written of the graph, published or not
    function StartDraft(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    /// forget the runs of every graph but its aKeep last ones
    // - returns how many were forgotten
    function Prune(aKeep: integer): integer;
    /// execute a stored graph, and returns the identifier of its run
    // - aInput is given to the trigger of the graph
    // - raise EGraph if an agent wrote it, no user approved it since, and it
    // does more than compute and read public addresses
    // - aRun is 0 for a new run, or a previous run to execute again: only
    // the nodes which changed, failed or were not reached are executed
    function Start(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    /// as Start, but only for a node and the nodes it needs
    // - the other nodes stay pending, and the run completes without them
    function StartUpTo(const aName: RawUtf8; const aInput: variant;
      aRun: Int64; const aNode: RawUtf8): Int64;
    /// as Start, or StartDraft with aDraft, for an agent: always a new run
    // - aOrigin says which agent, and begins with 'mcp' as for SaveVersion:
    // Run and Runs give it as "origin", with its user as "author"
    // - raise EGraph if this graph is approved, and no user lets the agents
    // start it: see LetAgentsRun
    function StartByAgent(const aName: RawUtf8; const aInput: variant;
      aDraft: boolean; const aOrigin: RawUtf8): Int64;
    /// answer an approval node which is waiting
    // - raise EGraph if this node of this run asked nothing
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean;
      const aNote: RawUtf8);
    /// no new node is started - running ones are not interrupted
    procedure Stop(aRun: Int64);
    /// as Stop, for an agent: only a run which StartByAgent started, for the
    // same user - and for the same aOrigin where the users do not log in
    // - raise EGraph for any other run
    procedure StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
    /// the events of a run of this process after a sequence number, as an
    // array of objects with "seq" and "kind": "node", "agent", "state",
    // "approval", or "child" for a node of a graph called by the "parent" node
    function Events(aRun: Int64; aAfter: integer): variant;
    /// the state of a run and of its nodes, from the journal
    // - "origin" and "author" are the agent which started it and its user:
    // both are '' for a run which no agent started
    // - returns null if there is no such run
    function Run(aRun: Int64): variant;
    /// the last runs of a graph, or of all graphs if aName is ''
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    /// the runs of this process which are not finished
    function Active: TInt64DynArray;
    /// the names of the stored secrets - their values are never given
    function SecretNames: TRawUtf8DynArray;
    /// false when this service has no key to store secrets with
    function CanStoreSecrets: boolean;
    /// store or replace a secret - raise EGraph if this process stores none
    // - it may then be sent to any server
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    /// store or replace a secret which is kept for some servers
    // - aHosts has 'name', 'name:port' or '*.domain' separated by commas: a
    // node which would send this secret elsewhere fails
    // - they are only changed with the value: who can not write the secret
    // again can not send it elsewhere
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    /// what the triggers of a graph which ask a server say of themselves: an
    // array of {"node":"..","askedAt":"..","error":"..","ready":true}
    // - ready is false until the first answer, which starts nothing
    function TriggerStates(const aGraph: RawUtf8): variant;
    /// what a nfLookup field of a kind of node may be, as an array of
    // {"value":"..","text":".."} - aParams is how the node is written now
    // - raise EGraph if this kind has nothing to offer, or could not ask
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    /// the servers a stored secret is kept for - '' for any
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
    /// the stored credentials, as an array of objects with their "name",
    // "kind", "hosts" and what is not secret - "renewable" is true for an
    // oauth2 one which has a refresh token
    function Credentials: variant;
    /// store or replace a credential: what a node needs to be known by a
    // server, which only its name is written in a graph
    // - aFields is a JSON object with its "kind": "bearer" with "token",
    // "basic" with "user" and "password", "header" with "header" and
    // "value", or "oauth2" with "tokenUrl", "clientId", and if needed
    // "clientSecret", "refreshToken", "scope" and "authUrl"
    // - aHosts is where it may be sent, as for SetSecretFor - '' for any
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    /// the address a user opens in a browser to consent to an oauth2
    // credential which has an "authUrl"
    // - aRedirect is where the browser is then sent with a "code" and a
    // "state": http://127.0.0.1:port/path on the machine of the user, or an
    // https address
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    /// give what came back: the code is exchanged for a refresh token, which
    // is stored in the credential - returns the name of this credential
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    /// the address which a user gives to an agent to connect it, e.g.
    // 'https://graphs.example.org/mcp'
    // - '' where no agent signs in: the methods below then have nothing
    function AgentAddress: RawUtf8;
    /// the agents which the caller connected, or those of everyone for an
    // administrator, as an array of objects with "user", "client", "name",
    // "host", "redirect", "scopes", "everyGraph", "graphs", "grantedAt" and
    // "usedAt"
    // - "client" is what the methods below need
    // - "name" is what the agent says of itself, "host" the server which
    // published it - '' if it registered by itself - and "redirect" where the
    // browser of its user was sent back to
    // - "graphs" are the only ones it has, unless "everyGraph" is true
    // - "usedAt" is 0 if it never came
    function Agents: variant;
    /// an agent which was connected has no access any more, at once
    // - it asks its user again if it comes back
    // - aUser is '' for the caller - only an administrator may give another
    // user - and aClient is the "client" of Agents
    // - returns false if there is no such agent
    function DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
    /// choose again which graphs an agent has, for all it may do
    // - every graph of its user, also the ones made later, or only aGraphs
    // - aUser and aClient are as for DisconnectAgent
    // - returns false if there is no such agent - raise EGraph for a graph
    // which the caller does not see, or with none
    function LimitAgent(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean;
    /// the agents which the caller defined, as an array of objects with
    // "name", "version", "approved", "published" and "description"
    // - a definition is the one of the user who wrote it, and of nobody else:
    // an administrator does not see the ones of the others, and the ones of a
    // program with no user are not those of any user of a server
    // - "version" is the last one, "approved" says whether a user approved
    // it, and "published" is the version which is executed, 0 if none is
    // - the server of the agents never calls this, nor any method below
    function ListAgentDefinitions: variant;
    /// one definition at a version, 0 for the last one: an object as
    // ListAgentDefinitions gives, with its "definition" and "origin"
    // - returns null if the caller has no such definition, or not this version
    function LoadAgent(const aName: RawUtf8; aVersion: integer): variant;
    /// write a definition as its next version, and returns this version
    // - aDefinition is an object with "model" and, if needed, "description",
    // "systemPrompt" or "harness", "allowSubAgents", "write", "maxTurns",
    // "maxUsd", "timeoutMs", "provider", "providerUrl" and "providerKey",
    // which is the name of a stored secret and never its value
    // - aBase is the "version" which was read, 0 for a definition which is
    // not stored yet: raise EGraph if it is at another version
    // - a version never changes: the last one is a draft until it is approved
    // and then published, and what was published stays so meanwhile
    function SaveAgentVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    /// write an attributed draft. An identical pending proposal of this
    // caller keeps its version. Never inherit approval or publication.
    function SaveAgentDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    /// the versions of a definition, as an array of objects as
    // ListAgentDefinitions gives, each with its own "version", "origin" and
    // "wasPublished" to tell which revisions a node may pin
    function ListAgentVersions(const aName: RawUtf8): variant;
    /// write again what a definition was at a version, as SaveAgentVersion
    // does: it is always a new version, to approve and publish again
    // - raise EGraph if this version is not there
    function RestoreAgentVersion(const aName: RawUtf8;
      aVersion, aBase: integer): integer;
    /// a user approves the last version of a definition, which may then be
    // published
    // - aVersion is what the user read: raise EGraph if it is not the last one
    procedure ApproveAgentVersion(const aName: RawUtf8; aVersion: integer);
    /// the last version of a definition becomes the one which is executed
    // - raise EGraph if aVersion is not the last one, or was not approved
    procedure PublishAgent(const aName: RawUtf8; aVersion: integer);
    /// what is wrong in a definition - returns nothing if it can be stored
    function ValidateAgent(const aDefinition: variant): TRawUtf8DynArray;
    /// the swarms which the caller defined, as an array of objects with
    // "name", "version" and "published"
    // - a swarm is a team of agents of the catalogue, each pinned at one of
    // its published versions, with who may delegate to whom
    // - as a definition of an agent, it is the one of the user who wrote it,
    // and of nobody else
    // - "version" is the last one, and "published" is the version which is
    // executed, 0 if none is
    // - the server of the agents never calls this, nor any method below
    function ListSwarms: variant;
    /// one swarm with its "origin" at a version, 0 for the last one: as ListSwarms
    // gives, with its "definition"
    // - its members are a name and a version: never what these agents are
    // - returns null if the caller has no such swarm, or not this version
    function LoadSwarm(const aName: RawUtf8; aVersion: integer): variant;
    /// write a swarm as its next version, and returns this version
    // - aDefinition is an object with its "members", each an "agent" of the
    // caller and the published "version" of it which is pinned, its
    // "entryPoints", which are names of members, and its
    // "communicationFlows", each with "from", "to" and "mode": "delegate"
    // - and, if needed, "maxDepth" from 1 to 16, 4 by default, "maxCalls"
    // from 1 to 256, 16 by default, and "maxUsd" up to 10000, 0 for none
    // - aBase is the "version" which was read, 0 for a swarm which is not
    // stored yet: raise EGraph if it is at another version, or if
    // ValidateSwarm has something to say of it
    // - a version never changes: the last one is a draft until it is
    // published, and what was published stays so meanwhile
    function SaveSwarmVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    /// write an attributed draft. An identical pending proposal of this
    // caller keeps its version. Never inherit approval or publication.
    function SaveSwarmDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    /// what is wrong in a swarm - returns nothing if it can be stored
    // - its members are looked for among the agents of the caller
    function ValidateSwarm(const aDefinition: variant): TRawUtf8DynArray;
    /// the last version of a swarm becomes the one which is executed
    // - raise EGraph if aVersion is not the last one
    procedure PublishSwarm(const aName: RawUtf8; aVersion: integer);
    /// the conversations of the caller, last one first, as an array of
    // objects with "id", "kind", "name", "version", "entry", "revision",
    // "turn" and "state"
    // - a conversation is the one of the user who began it, and of nobody
    // else: an administrator does not see the ones of the others
    // - "kind" is "agent" or "swarm", "name" and "version" what it talks to,
    // and "entry" the name of the agent which answers
    // - "revision" is the sequence number of its last event, "turn" its last
    // turn, 0 before the first message, and "state" is "idle", "running"
    // while a turn is executed, or "closed"
    // - the server of the agents never calls this, nor any method below
    function ListConversations: variant;
    /// begin a conversation with a published agent or swarm of the caller,
    // and returns it as ListConversations gives it
    // - aKind is 'agent', with no aEntry, or 'swarm', with one of its entry
    // points as aEntry, or '' for its first one
    // - aVersion is one which was published, or 0 for the one which is now:
    // the conversation keeps it, whatever is published later
    // - raise EGraph if the caller has no such agent or swarm, published
    function CreateConversation(const aKind, aName: RawUtf8; aVersion: integer;
      const aEntry: RawUtf8): variant;
    /// say something in a conversation, and returns it as ListConversations
    // gives it, at once: the answer comes later, see ConversationEvents
    // - prefix a decision with "/decision " to keep it during compaction
    // - aRevision is the "revision" which was read: raise EGraph if the
    // conversation is at another one, if it is closed, or if a turn is
    // executed - there is one at a time
    // - aRequest is an identifier which the caller makes for this message,
    // and gives to no other one of this conversation: the same one given
    // again, after an answer which was lost, starts nothing and returns the
    // conversation as it is now
    function SendMessage(aConversation: Int64; aRevision: Int64;
      const aRequest, aText: RawUtf8): variant;
    /// the messages of a conversation after a sequence number: what
    // ListConversations gives of it, with "items", "cursor" and "more"
    // - each of "items" has "seq", "turn", "kind", which is "user" or
    // "assistant", "agentId", "callerAgentId", "toolCallId" and "payload",
    // an object with its "text"
    // - with no aFirst nor aSecond, they are what the user said and was
    // answered; with two members of a swarm, what these two told each other
    // - aLimit is from 1 to 200: "more" is true if some were left, and
    // "cursor" is the aAfter of the next call - never "revision", which is
    // the end of the conversation and not of what was read
    // - raise EGraph if the caller has no such conversation
    function ConversationItems(aConversation, aAfter: Int64; aLimit: integer;
      const aFirst, aSecond: RawUtf8): variant;
    /// all that happened in a conversation after a sequence number, as
    // ConversationItems gives its messages
    // - "kind" is also "tool.started", "tool.completed", "run.started",
    // "run.completed", "run.failed", "run.cancelled", "run.interrupted" or
    // "usage.updated", whatever the member of a swarm it comes from
    function ConversationEvents(aConversation, aAfter: Int64;
      aLimit: integer): variant;
    /// stop the turn which a conversation executes: at once, or with
    // aAfterTurn when its model answered what it is now asked
    // - returns false if this turn is not executed any more
    function CancelTurn(aConversation, aTurn: Int64;
      aAfterTurn: boolean): boolean;
    /// nothing is said any more in a conversation, which is still read
    // - aRevision is the "revision" which was read: raise EGraph if the
    // conversation is at another one, or if a turn is executed
    procedure CloseConversation(aConversation, aRevision: Int64);
    /// keep what one agent node of a completed run was asked as a case, to
    // improve the system prompt of its agent: an object with "id", "run",
    // "node", "domain", "holdout", "agent" and "version"
    // - only a node of an agent of the caller which answered with a model of
    // this computer, with no tool and nothing but its system prompt: raise
    // EGraph for any other one, and for a run which is not completed
    // - aDomain names what the case is about: a campaign has one domain
    // - aExpected is what should have been answered, and aHoldout keeps the
    // case out of what a candidate is written from: it only judges it
    // - what the node was asked, its definition and aExpected are kept for
    // the campaigns, and never given back
    // - the server of the agents never calls this, nor any method below
    function CaptureCase(aRun: Int64; const aNode, aDomain, aExpected: RawUtf8;
      aHoldout: boolean): variant;
    /// a campaign over some cases of the caller, which starts nothing: an
    // object with "id", "state", "agent", "version", "domain", "maxCalls",
    // "calls" and "eligible"
    // - aCases is an array of the "id" of cases of the caller: raise EGraph
    // for any other one, or with none
    // - aMaxCalls is how many times its model may be asked, at most: each
    // call is counted before it is made, and none is made over it
    // - "state" is "created", "running", "completed", "failed" or "stopped"
    function CreateCampaign(const aCases: variant; aMaxCalls: integer): variant;
    /// execute a campaign with the model of this computer, and returns it as
    // CreateCampaign gives it, at once: see CampaignResults
    // - raise EGraph if the caller has no such campaign
    function StartCampaign(aCampaign: Int64): variant;
    /// no model is asked any more for a campaign
    // - returns false if it is not executed any more
    function StopCampaign(aCampaign: Int64): boolean;
    /// a campaign as CreateCampaign gives it, with its "report": see
    // CompareCandidate
    // - raise EGraph if the caller has no such campaign
    function CampaignResults(aCampaign: Int64): variant;
    /// what a campaign found: an object with the "systemPrompt" of its
    // candidate, the "baselinePrompt" it was compared to, "eligible",
    // "fallback", "calls", "baselineWins", "candidateWins", "regressions",
    // "baselineMs", "candidateMs" and "reason"
    // - nothing else of the cases is there: neither what was asked, what was
    // expected, nor what a failure said
    // - raise EGraph if the caller has no such campaign
    function CompareCandidate(aCampaign: Int64): variant;
    /// write the candidate of a campaign as the next version of its agent,
    // and returns it as LoadAgent gives it: a draft, to approve and publish
    // - raise EGraph if the caller has no such campaign, or if its candidate
    // can not become a version
    function CreateCandidateVersion(aCampaign: Int64): variant;
    /// the cases of the caller, as an array of what CaptureCase gives
    function ListImprovementCases: variant;
    /// the campaigns of the caller, as an array of what CreateCampaign gives
    function ListCampaigns: variant;
    /// forget a case of the caller, with what it kept of its run
    // - raise EGraph if the caller has no such case, or if a campaign which
    // is still there was made over it: its campaigns are deleted first, and
    // never by this call
    function DeleteImprovementCase(aCase: Int64): boolean;
    /// forget a campaign of the caller, with its report and its candidate
    // - raise EGraph if the caller has no such campaign, or if it is executed:
    // see StopCampaign
    // - its cases stay, and so does a version which was written from it
    function DeleteCampaign(aCampaign: Int64): boolean;
  end;


implementation

initialization
  TInterfaceFactory.RegisterInterfaces([TypeInfo(IGraphService)]);

end.
