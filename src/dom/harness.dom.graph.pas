/// graphs of nodes drawn by a user, and the contract of a node
// - part of the harness2-pascal project
unit harness.dom.graph;

{
  *****************************************************************************

    - TGraphDef: nodes, and links between their ports, as stored in JSON
    - INodeKind: what a kind of node declares and executes - a connector is
      one implementation, registered into a TNodeRegistry
    - ValidateGraph, and the templates of the node parameters
    - TOrmGraph / TOrmGraphRun and their IGraphRepository port
    - IHttpPort: outgoing HTTP requests

    A node receives one JSON value per input port, and produces one JSON
    value, sent to all its output ports, or only to its Route port.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.agent;

type
  /// exception raised on invalid graph or node parameter
  EGraph = class(ESynException);

  /// a node which failed, and says of which sort its failure is
  // - "status": a server answered an error, whose number is Status
  // - "credential": a credential or a token could not be had
  // - "tool": a tool or a program said that it failed
  // - "raised": the graph itself asked for a failure
  // - other failures are "network" (a server could not be reached, or may
  // not be), "agent", "node" (what the node was given is not what it needs)
  // or "internal"
  EGraphFailure = class(EGraph)
  protected
    fKind: RawUtf8;
    fStatus: integer;
  public
    class procedure RaiseKind(const aKind: RawUtf8; aStatus: integer;
      const aFormat: RawUtf8; const aArgs: array of const);
    property Kind: RawUtf8
      read fKind;
    property Status: integer
      read fStatus;
  end;

  /// how a parameter is edited, and how the values of its templates are
  // written into it
  // - nfJson is a JSON object or array, whose templates are replaced in
  // its text members, so that a value never changes its structure - a
  // member, or a whole field, made of one template receives the value itself
  // - nfUrl encodes the values written after its first question mark
  // - nfHeaders refuses a value with a line feed
  // - nfRaw is given as written: its node replaces its templates itself
  // - nfSecret is the name of a secret, which the node asks when it runs
  // - nfCredential is the name of a credential, asked in the same way
  // - nfLookup is a text whose usual values can be asked to its kind of node,
  // when it is a IFieldChoices
  // - nfLookups is several such values, separated by commas
  TNodeFieldKind = (
    nfText,
    nfMultiline,
    nfNumber,
    nfBoolean,
    nfChoice,
    nfJson,
    nfUrl,
    nfHeaders,
    nfRaw,
    nfSecret,
    nfCredential,
    nfLookup,
    nfLookups);

  /// one input or output of a kind of node
  TNodePort = record
    Name: RawUtf8;
    Caption: RawUtf8;
    /// free text shown to the user, e.g. 'json' or 'files'
    DataType: RawUtf8;
    /// an input which always receives an array, one item per link
    Many: boolean;
  end;
  TNodePortDynArray = array of TNodePort;

  /// one parameter of a kind of node
  TNodeField = record
    Name: RawUtf8;
    Caption: RawUtf8;
    Kind: TNodeFieldKind;
    /// used when the node does not set this parameter
    Default: RawUtf8;
    /// for nfChoice
    Choices: TRawUtf8DynArray;
    /// a graph is not valid if this parameter is void
    Required: boolean;
    /// when this parameter is of use, from the other ones: empty for always
    // - 'operation=send', 'auth=bearer|basic', 'secret!=' for not empty,
    // several of them joined by ' & '
    // - an editor shows a field only then; the node itself is not changed
    When: RawUtf8;
  end;
  TNodeFieldDynArray = array of TNodeField;

  /// what a kind of node declares, e.g. to fill the palette of an editor
  TNodeKindInfo = record
    /// stable identifier stored in the graphs, e.g. 'http.request'
    Id: RawUtf8;
    Title: RawUtf8;
    Description: RawUtf8;
    Category: RawUtf8;
    /// symbolic icon name, and accent color name
    Icon: RawUtf8;
    Accent: RawUtf8;
    /// to be changed when the same inputs give another result: the nodes
    // of this kind are then executed again
    Version: integer;
    Inputs: TNodePortDynArray;
    Outputs: TNodePortDynArray;
    Fields: TNodeFieldDynArray;
    /// what a user needs to know to use this kind, in a few plain lines
    Help: RawUtf8;
    /// the members of what this kind gives, when they are always the same
    // - an editor offers them before the node ever ran
    Gives: TRawUtf8DynArray;
  end;
  TNodeKindInfoDynArray = array of TNodeKindInfo;

  /// where the secrets are read, e.g. the environment variables
  // - a graph, its journal and its events only know the name of a secret
  ISecretStore = interface
    ['{2D7A4C90-11B3-4E6F-8A52-7C9E0F1B3D64}']
    /// aHosts^ receives the servers this secret is kept for, as CSV - '' for any
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// where the credentials are: what a node needs to be known by a server
  // - a credential is a JSON object with its "kind" and what this kind needs
  ICredentialStore = interface
    ['{6E1B9C42-3F7A-4D15-B8E0-5A2C7D94F3B1}']
    /// aHosts receives the servers it is kept for, as CSV - '' for any
    function GetCredential(const aName: RawUtf8; out aFields: SpiUtf8;
      out aHosts: RawUtf8): boolean;
    /// replace one member of a stored credential, e.g. a refresh token which
    // its server has just replaced
    function RenewCredential(const aName, aMember: RawUtf8;
      const aValue: SpiUtf8): boolean;
  end;

  /// what a node receives, and should fill
  // - a node fails if its Execute raises an exception
  TNodeRun = class
  public
    /// identifier of the node in its graph
    NodeId: RawUtf8;
    /// object with one value per parameter, templates being replaced
    Params: variant;
    /// object with one value per input port which received something
    Inputs: variant;
    /// what was given when the graph was started
    RunInput: variant;
    /// may be nil
    Cancel: ICancelToken;
    /// 1 for the first try
    Attempt: integer;
    /// why the previous attempt failed
    PreviousError: RawUtf8;
    /// the execution engine context, for the nodes which need it
    Host: TObject;
    /// the produced value
    Output: variant;
    /// name of the only output port to follow - '' for all of them
    Route: RawUtf8;
    /// cost of this execution - kept even if the node failed
    Usd: double;
    /// to be set to false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession identifier
    Session: TID;
    /// where the secrets are - may be nil
    Secrets: ISecretStore;
    /// where the credentials are - may be nil
    Credentials: ICredentialStore;
    /// a parameter as text
    function Param(const aName: RawUtf8): RawUtf8;
    function ParamInt(const aName: RawUtf8; aDefault: Int64 = 0): Int64;
    function ParamBool(const aName: RawUtf8): boolean;
    /// the secret named by a nfSecret parameter - '' if this parameter is void
    // - raise EGraph if this secret is unknown
    // - aUrl is where the node will send it: a secret which is kept for some
    // servers is given for them only, and never without aUrl
    function Secret(const aName: RawUtf8; const aUrl: RawUtf8 = ''): SpiUtf8;
    /// the credential named by a nfCredential parameter, as an object
    // - returns false if this parameter is void
    // - raise EGraph if it is unknown, or kept for other servers than the
    // one of aUrl
    function Credential(const aParam, aUrl: RawUtf8; out aName: RawUtf8;
      out aFields: variant): boolean;
    /// the value of an input port - returns false if it received nothing
    function Input(const aPort: RawUtf8; out aValue: variant): boolean;
  end;

  /// a kind of node: a trigger, an agent, a connector...
  // - Execute may be called from several threads at once
  INodeKind = interface
    ['{7B5C0A11-2F64-4E7B-9C1D-0E5A6B7C8D91}']
    function Info: TNodeKindInfo;
    procedure Execute(aRun: TNodeRun);
    /// what its result depends on, beside its parameters and inputs
    // - a node is executed again when this text changes
    function Stamp(const aParams: variant): RawUtf8;
  end;

  /// base class of the kinds of nodes
  TNodeKind = class(TInterfacedObject, INodeKind)
  protected
    fInfo: TNodeKindInfo;
    fWhenFields, fWhenTexts: TRawUtf8DynArray;
    procedure AddInput(const aName, aCaption: RawUtf8;
      const aDataType: RawUtf8 = 'json'; aMany: boolean = false);
    procedure Required(const aFields: array of RawUtf8);
    procedure Gives(const aNames: array of RawUtf8);
    procedure Help(const aLines: array of RawUtf8);
    /// these fields are of use only when aCondition is true
    // - may be called before or after their AddField
    procedure When(const aCondition: RawUtf8; const aFields: array of RawUtf8);
    procedure AddOutput(const aName, aCaption: RawUtf8;
      const aDataType: RawUtf8 = 'json');
    procedure AddField(const aName, aCaption: RawUtf8;
      aKind: TNodeFieldKind = nfText; const aDefault: RawUtf8 = '';
      const aChoices: RawUtf8 = '');
  public
    constructor Create(const aId, aTitle, aDescription, aCategory, aIcon,
      aAccent: RawUtf8); reintroduce;
    // INodeKind methods
    function Info: TNodeKindInfo;
    procedure Execute(aRun: TNodeRun); virtual; abstract;
    /// '' by default
    function Stamp(const aParams: variant): RawUtf8; virtual;
  end;

  /// a kind of node which can say what a nfLookup field may be
  IFieldChoices = interface
    ['{9A4D1C63-0E27-4B5F-8C1A-3F6B2D7E9051}']
    /// an array of {"value":"..","text":".."}, from the parameters of a node
    // as they are written
    // - raise an exception if it can not be known
    function Choices(const aField: RawUtf8; const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;

  /// a kind of trigger which asks a server what is there
  // - harness.serv.triggers starts one run for each item which was not there
  // the time before
  IPollTrigger = interface
    ['{2C9E4B70-6A13-4F8D-9B25-7D0E1A3C5F46}']
    /// seconds between two questions, from the parameters of a node
    function PollEvery(const aParams: variant): integer;
    /// what is there now, the most recent first: an array of objects, each
    // with an "id"
    // - raise an exception if the server could not be asked
    function Poll(const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;

  /// the known kinds of nodes
  // - to be filled before use, then is thread-safe
  TNodeRegistry = class(TSynPersistent)
  protected
    fKinds: array of INodeKind;
    fIds: TRawUtf8DynArray;
  public
    /// raise EGraph if this identifier is already known
    procedure Register(const aKind: INodeKind);
    /// returns nil if unknown
    function Find(const aId: RawUtf8): INodeKind;
    function Catalog: TNodeKindInfoDynArray;
  end;

  /// one node of a graph
  TGraphNode = record
    /// unique in the graph: letters, digits, '_' and '-'
    Id: RawUtf8;
    /// a TNodeKindInfo.Id
    Kind: RawUtf8;
    Title: RawUtf8;
    /// object with the parameters which are not at their default value
    Params: variant;
    /// where an editor draws it: never read by the execution
    Layout: variant;
    /// how it is executed, whatever its kind: see the SETTING_ constants
    Settings: variant;
  end;
  TGraphNodeDynArray = array of TGraphNode;

  /// from an output port to an input port
  TGraphLink = record
    Source: RawUtf8;
    SourcePort: RawUtf8;
    Target: RawUtf8;
    TargetPort: RawUtf8;
  end;
  TGraphLinkDynArray = array of TGraphLink;

  /// a graph, as drawn
  TGraphDef = class(TSynPersistent)
  public
    Nodes: TGraphNodeDynArray;
    Links: TGraphLinkDynArray;
    /// what holds for the whole graph: see the GRAPH_ constants
    Settings: variant;
    /// raise EGraph if this is not the JSON of a graph
    // - only the structure is checked: see ValidateGraph()
    procedure FromJson(const aJson: RawUtf8);
    procedure FromVariant(const aValue: variant);
    function ToVariant: variant;
    function ToJson: RawUtf8;
    /// returns -1 if unknown
    function IndexOf(const aId: RawUtf8): PtrInt;
    function AddNode(const aId, aKind: RawUtf8;
      const aParams: RawUtf8 = ''): PtrInt;
    procedure AddLink(const aSource, aSourcePort, aTarget, aTargetPort: RawUtf8);
  end;

  TGraphRunState = (
    grRunning,
    grCompleted,
    grFailed,
    grStopped);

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
    /// what each node became at its last execution, by node identifier
    property Nodes: variant
      read fNodes write fNodes;
    /// the number of its last event: it never restarts
    property Seq: integer
      read fSeq write fSeq;
    /// how many times it was executed
    property Execution: integer
      read fExecution write fExecution;
  end;
  TOrmGraphRunObjArray = array of TOrmGraphRun;

  /// persistence of the graphs and of their executions
  // - every method is thread-safe
  IGraphRepository = interface
    ['{2C9F4D60-8A13-4B0E-A6D2-91E3B7F5C0A4}']
    /// store what a graph executes: its draft is forgotten
    procedure SaveGraph(const aName, aDefinition: RawUtf8);
    function LoadGraph(const aName: RawUtf8; out aDefinition: RawUtf8): boolean;
    /// store what is being written of a graph, or forget it with ''
    // - returns false if there is no such graph
    function SaveDraft(const aName, aDraft: RawUtf8): boolean;
    /// returns false if this graph has no draft
    function LoadDraft(const aName: RawUtf8; out aDraft: RawUtf8): boolean;
    function DeleteGraph(const aName: RawUtf8): boolean;
    function GraphNames: TRawUtf8DynArray;
    /// every graph, or the active ones - to be freed by ObjArrayClear()
    function Graphs(aActiveOnly: boolean): TOrmGraphObjArray;
    /// returns false if there is no such graph
    function SetActive(const aName: RawUtf8; aActive: boolean): boolean;
    /// who a graph belongs to - false if there is no such graph
    function GraphOwner(const aName: RawUtf8; out aOwner: RawUtf8;
      out aShared: boolean): boolean;
    function SetGraphOwner(const aName, aOwner: RawUtf8;
      aShared: boolean): boolean;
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
    /// forget what the triggers of a graph remember
    procedure DeleteTriggerStates(const aGraph: RawUtf8);
    /// add a new run, or update an existing one
    procedure SaveRun(aRun: TOrmGraphRun);
    function LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
    /// most recent first, to be freed by ObjArrayClear()
    function Runs(const aGraph: RawUtf8; aLimit: integer): TOrmGraphRunObjArray;
    /// the runs which are stored as grRunning
    function RunningRuns: TInt64DynArray;
    /// any grRunning run was interrupted by the end of its process
    procedure CloseRuns;
  end;

  /// an outgoing HTTP request
  THttpCall = record
    Method: RawUtf8;
    Url: RawUtf8;
    /// one 'Name: value' per line
    Headers: RawUtf8;
    Body: RawUtf8;
  end;

  THttpReply = record
    Status: integer;
    Headers: RawUtf8;
    Body: RawUtf8;
  end;

  /// a mail to be sent
  TMailMessage = record
    /// one or several addresses, separated by commas
    Recipients: RawUtf8;
    Subject: RawUtf8;
    Text: RawUtf8;
    /// the text is HTML
    Html: boolean;
  end;

  /// port to a mail server
  // - raise an exception if the mail was not accepted
  IMailPort = interface
    ['{5F0B8E32-7D41-4A96-B3C8-1E6D2A9F4B70}']
    procedure Send(const aMail: TMailMessage);
  end;

  /// port to the network
  // - raise an exception if the server could not be reached
  IHttpPort = interface
    ['{E41B6D2A-5C77-4F09-8B3E-6A0D9C1F2E58}']
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
  end;

const
  /// the output which every node has: it receives {"message":..} when the
  // node failed and its "onError" setting is "continue"
  ERROR_PORT = 'error';
  /// TGraphDef.Settings: the graph to start when a run of this one fails
  // - it receives {"failed":{"graph":..,"run":..,"error":..}}
  GRAPH_ON_FAILURE = 'onFailure';
  /// TGraphDef.Settings: no new node starts once a run has cost this amount
  GRAPH_MAX_USD = 'maxUsd';
  /// TGraphNode.Settings: how many times a failed node is executed again
  SETTING_RETRIES = 'retries';
  /// TGraphNode.Settings: seconds before the first retry
  SETTING_RETRY_DELAY = 'retryDelay';
  /// TGraphNode.Settings: by how much the delay is multiplied at each retry
  SETTING_RETRY_BACKOFF = 'retryBackoff';
  /// TGraphNode.Settings: "stop" by default, or "continue" to follow the
  // error output instead of failing
  SETTING_ON_ERROR = 'onError';
  /// TGraphNode.Settings: "never" to execute the node at each execution of
  // its run, even if nothing changed
  SETTING_CACHE = 'cache';
  /// TGraphNode.Settings: its result is kept during a period of this many
  // seconds, counted from 1970 and not from its execution
  SETTING_CACHE_SECONDS = 'cacheSeconds';
  /// TGraphNode.Settings: true to give its first input as its output
  SETTING_DISABLED = 'disabled';
  /// the member of the input of a run which names the trigger which started
  // it: the other triggers of the graph then start nothing
  TRIGGER_MEMBER = '_trigger';
  /// the member of the input of a run which is the item a IPollTrigger found
  POLL_ITEM = 'item';
  /// TGraphNode.Settings: a value to be its output, instead of executing it
  SETTING_PIN = 'pin';
  /// TGraphNode.Settings: the output a pinned node follows - required when
  // its kind has several outputs
  SETTING_PIN_ROUTE = 'pinRoute';

/// a setting of a node as text - '' if not set
function NodeSetting(const aNode: TGraphNode; const aName: RawUtf8): RawUtf8;

/// what is wrong in a graph - returns nil if it can be executed
function ValidateGraph(aGraph: TGraphDef;
  aRegistry: TNodeRegistry): TRawUtf8DynArray;

/// indexes of the nodes so that each one is after the nodes it depends on
// - returns false if there is a loop
function GraphOrder(aGraph: TGraphDef; out aOrder: TIntegerDynArray): boolean;

/// replace each {{path}} of a text by its value in aScope
// - a path is made of names and array indexes separated by dots
// - a text value is used as such, any other value as JSON
// - raise EGraph if a path has no value
function ExpandTemplate(const aText: RawUtf8; const aScope: variant): RawUtf8;

/// the value of a parameter, from its text or JSON, as its kind requires
// - raise EGraph if a path has no value, or if a value is not accepted
function ExpandField(aKind: TNodeFieldKind; const aValue: variant;
  const aScope: variant): variant;

/// a copy which shares nothing with its source
function DetachedCopy(const aValue: variant): variant;

/// the paths of the {{path}} of a text
function TemplatePaths(const aText: RawUtf8): TRawUtf8DynArray;

/// a value as text: a string as such, anything else as JSON
function ValueText(const aValue: variant): RawUtf8;

/// retrieve a value from its path - returns false if there is none
function ValueByPath(const aScope: variant; const aPath: RawUtf8;
  out aValue: variant): boolean;

/// retrieve a member of an object - returns false if there is none
function DocGet(const aDoc: variant; const aName: RawUtf8;
  out aValue: variant): boolean;

function ToVariant(const aInfo: TNodeKindInfo): variant; overload;
function ToVariant(const aCatalog: TNodeKindInfoDynArray): variant; overload;

function ToText(aKind: TNodeFieldKind): RawUtf8; overload;
function ToText(aState: TGraphRunState): RawUtf8; overload;

/// the server and the port of an http or https URL, in lower case
// - returns false for what two programs could read as two servers: a user
// name, a backslash, anything which is not a letter, a digit, a dot or a dash
// - an IPv6 address is therefore not accepted
function UrlServer(const aUrl: RawUtf8; out aHost, aPort: RawUtf8): boolean;

/// check a server against 'host', 'host:port' or '*.domain' patterns
/// raise EGraph if a secret or a credential kept for aHosts may not be sent
// to the server of aUrl
procedure KeptFor(const aWhat, aName, aHosts, aUrl: RawUtf8);

function HostAllowed(const aHost, aPort: RawUtf8;
  const aAllowed: TRawUtf8DynArray): boolean;

implementation

const
  FIELD_TXT: array[TNodeFieldKind] of RawUtf8 = (
    'text', 'multiline', 'number', 'boolean', 'choice', 'json', 'url',
    'headers', 'raw', 'secret', 'credential', 'lookup',
    'lookups');
  RUN_TXT: array[TGraphRunState] of RawUtf8 = (
    'running', 'completed', 'failed', 'stopped');

function ToText(aKind: TNodeFieldKind): RawUtf8;
begin
  result := FIELD_TXT[aKind];
end;

function ToText(aState: TGraphRunState): RawUtf8;
begin
  result := RUN_TXT[aState];
end;

function DocGet(const aDoc: variant; const aName: RawUtf8;
  out aValue: variant): boolean;
var
  d: PDocVariantData;
  i: PtrInt;
begin
  result := false;
  if not _SafeObject(aDoc, d) then
    exit;
  i := d^.GetValueIndex(aName);
  if i < 0 then
    exit;
  aValue := d^.Values[i];
  result := true;
end;

function ValueText(const aValue: variant): RawUtf8;
begin
  if VarIsEmptyOrNull(aValue) then
    result := ''
  else if VarIsStr(aValue) then
    VariantToUtf8(aValue, result)
  else
    result := VariantSaveJson(aValue);
end;

function ValueByPath(const aScope: variant; const aPath: RawUtf8;
  out aValue: variant): boolean;
var
  p: PUtf8Char;
  name: RawUtf8;
  d: PDocVariantData;
  cur: variant;
  i: PtrInt;
  err: integer;
begin
  result := false;
  cur := aScope;
  p := pointer(aPath);
  if p = nil then
    exit;
  repeat
    GetNextItem(p, '.', name);
    if not _SafeObject(cur, d) and
       not _SafeArray(cur, d) then
      exit;
    if d^.IsObject then
      i := d^.GetValueIndex(name)
    else
    begin
      i := GetInteger(pointer(name), err);
      if (err <> 0) or
         (i < 0) or
         (i >= d^.Count) or
         (name = '') then
        i := -1;
    end;
    if i < 0 then
      exit;
    cur := d^.Values[i];
  until p = nil;
  aValue := cur;
  result := true;
end;

/// returns false at the end of the text
function NextTemplate(var aPos: PtrInt; const aText: RawUtf8;
  out aStart, aStop: PtrInt; out aPath: RawUtf8): boolean;
begin
  result := false;
  aStart := PosEx('{{', aText, aPos);
  if aStart = 0 then
    exit;
  aStop := PosEx('}}', aText, aStart + 2);
  if aStop = 0 then
    exit;
  aPath := TrimU(copy(aText, aStart + 2, aStop - aStart - 2));
  aPos := aStop + 2;
  result := true;
end;

function TemplatePaths(const aText: RawUtf8): TRawUtf8DynArray;
var
  pos, start, stop: PtrInt;
  path: RawUtf8;
begin
  result := nil;
  pos := 1;
  while NextTemplate(pos, aText, start, stop, path) do
    AddRawUtf8(result, path);
end;

function DetachedCopy(const aValue: variant): variant;
begin
  result := VariantLoadJson(VariantSaveJson(aValue), @JSON_[mFastFloat], true);
end;

type
  TExpandMode = (emText, emUrl, emHeaders);

function ExpandText(const aText: RawUtf8; const aScope: variant;
  aMode: TExpandMode): RawUtf8;
var
  pos, start, stop, done: PtrInt;
  path, txt: RawUtf8;
  value: variant;
begin
  result := '';
  pos := 1;
  done := 1;
  while NextTemplate(pos, aText, start, stop, path) do
  begin
    if not ValueByPath(aScope, path, value) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    result := result + copy(aText, done, start - done);
    txt := ValueText(value);
    case aMode of
      emUrl:
        // a value stays where it was written: in a part of the path, or
        // in a value of the query
        txt := StringReplaceAll(UrlEncode(txt), '+', '%20');
      emHeaders:
        if (PosExChar(#13, txt) > 0) or
           (PosExChar(#10, txt) > 0) then
          EGraph.RaiseUtf8('{{%}} has a line feed, refused in a header',
            [path]);
    end;
    result := result + txt;
    done := pos;
  end;
  if done = 1 then
    result := aText
  else
    result := result + copy(aText, done, maxInt);
end;

function ExpandTemplate(const aText: RawUtf8; const aScope: variant): RawUtf8;
begin
  result := ExpandText(aText, aScope, emText);
end;

/// true if the whole text is one {{path}}
function OneTemplate(const aText: RawUtf8; out aPath: RawUtf8): boolean;
var
  txt: RawUtf8;
  pos, start, stop: PtrInt;
begin
  txt := TrimU(aText);
  pos := 1;
  result := NextTemplate(pos, txt, start, stop, aPath) and
            (start = 1) and
            (pos = length(txt) + 1);
end;

procedure ExpandTree(var aValue: variant; const aScope: variant);
var
  d: PDocVariantData;
  path: RawUtf8;
  found: variant;
  i: PtrInt;
begin
  d := _Safe(aValue);
  if d^.IsObject or
     d^.IsArray then
  begin
    for i := 0 to d^.Count - 1 do
      ExpandTree(d^.Values[i], aScope);
    exit;
  end;
  if not VarIsStr(aValue) then
    exit;
  if OneTemplate(ValueText(aValue), path) then
  begin
    if not ValueByPath(aScope, path, found) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    aValue := DetachedCopy(found);
  end
  else
    RawUtf8ToVariant(ExpandText(ValueText(aValue), aScope, emText), aValue);
end;

/// a JSON text where each {{path}} is replaced by one JSON value, or by
// escaped characters when it is inside a string
function ExpandJsonText(const aText: RawUtf8; const aScope: variant): RawUtf8;
var
  pos, start, stop, done, i: PtrInt;
  path, txt: RawUtf8;
  value: variant;
  quoted, escaped: boolean;
begin
  result := '';
  pos := 1;
  done := 1;
  quoted := false;
  escaped := false;
  while NextTemplate(pos, aText, start, stop, path) do
  begin
    // is this one inside a string?
    for i := done to start - 1 do
      if escaped then
        escaped := false
      else if aText[i] = '\' then
        escaped := quoted
      else if aText[i] = '"' then
        quoted := not quoted;
    if not ValueByPath(aScope, path, value) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    result := result + copy(aText, done, start - done);
    if quoted then
    begin
      txt := QuotedStrJson(ValueText(value));
      result := result + copy(txt, 2, length(txt) - 2);
    end
    else
      result := result + VariantSaveJson(value);
    done := pos;
  end;
  result := result + copy(aText, done, maxInt);
end;

function ExpandField(aKind: TNodeFieldKind; const aValue: variant;
  const aScope: variant): variant;
var
  txt, path: RawUtf8;
  found: variant;
begin
  VarClear(result);
  if aKind = nfJson then
  begin
    if VarIsStr(aValue) then
    begin
      txt := ValueText(aValue);
      result := _Json(txt, JSON_FAST_FLOAT);
      if not _Safe(result)^.IsObject and
         not _Safe(result)^.IsArray then
      begin
        // what was meant as JSON is not filled as a text: a value could
        // then add members
        path := TrimU(txt);
        // a text which starts with a {{value}} is a text
        if (path <> '') and
           (path[1] in ['{', '[']) and
           (copy(path, 1, 2) <> '{{') then
        begin
          // written as JSON with values out of quotes: each one is then
          // one JSON value, whatever it contains
          result := _Json(ExpandJsonText(txt, aScope), JSON_FAST_FLOAT);
          if not _Safe(result)^.IsObject and
             not _Safe(result)^.IsArray then
            EGraph.RaiseU('A JSON parameter is not valid JSON');
          exit;
        end;
        // not JSON: a text, or the value of one template
        RawUtf8ToVariant(txt, result);
      end;
    end
    else
      result := DetachedCopy(aValue);
    ExpandTree(result, aScope);
    exit;
  end;
  if not VarIsStr(aValue) then
  begin
    result := aValue;
    exit;
  end;
  txt := ValueText(aValue);
  case aKind of
    nfUrl:
      // a whole URL may come from a value, but not a part of one
      if OneTemplate(txt, path) then
      begin
        if not ValueByPath(aScope, path, found) then
          EGraph.RaiseUtf8('{{%}} has no value', [path]);
        txt := ValueText(found);
      end
      else
        txt := ExpandText(txt, aScope, emUrl);
    nfHeaders:
      txt := ExpandText(txt, aScope, emHeaders);
    nfRaw,
    nfSecret,
    nfCredential:
      ;
  else
    txt := ExpandText(txt, aScope, emText);
  end;
  RawUtf8ToVariant(txt, result);
end;


{ EGraphFailure }

class procedure EGraphFailure.RaiseKind(const aKind: RawUtf8; aStatus: integer;
  const aFormat: RawUtf8; const aArgs: array of const);
var
  e: EGraphFailure;
begin
  e := CreateUtf8(aFormat, aArgs);
  e.fKind := aKind;
  e.fStatus := aStatus;
  raise e;
end;


{ TNodeRun }

function UrlServer(const aUrl: RawUtf8; out aHost, aPort: RawUtf8): boolean;
var
  url, server, port: RawUtf8;
  i: PtrInt;
begin
  result := false;
  aHost := '';
  aPort := '';
  url := TrimU(aUrl);
  if IdemPChar(pointer(url), 'HTTPS://') then
  begin
    port := '443';
    server := copy(url, 9, maxInt);
  end
  else if IdemPChar(pointer(url), 'HTTP://') then
  begin
    port := '80';
    server := copy(url, 8, maxInt);
  end
  else
    exit;
  i := PosExChar('/', server);
  if i > 0 then
    SetLength(server, i - 1);
  for i := 1 to length(server) do
    if not (server[i] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '-', ':']) then
      exit;
  i := PosExChar(':', server);
  if i > 0 then
  begin
    port := copy(server, i + 1, maxInt);
    SetLength(server, i - 1);
    if (port = '') or
       (length(port) > 5) then
      exit;
    for i := 1 to length(port) do
      if not (port[i] in ['0'..'9']) then
        exit;
  end;
  if server = '' then
    exit;
  aHost := LowerCaseU(server);
  aPort := port;
  result := true;
end;

function HostAllowed(const aHost, aPort: RawUtf8;
  const aAllowed: TRawUtf8DynArray): boolean;
var
  i: PtrInt;
  host, pattern, full: RawUtf8;
begin
  result := true;
  host := LowerCaseU(aHost);
  full := host + ':' + aPort;
  for i := 0 to high(aAllowed) do
  begin
    pattern := LowerCaseU(TrimU(aAllowed[i]));
    if pattern = '' then
      continue;
    if (pattern = host) or
       (pattern = full) then
      exit;
    if (length(pattern) > 2) and
       (pattern[1] = '*') and
       (pattern[2] = '.') and
       (length(host) >= length(pattern)) and
       (copy(host, length(host) - length(pattern) + 2, maxInt) =
          copy(pattern, 2, maxInt)) then
      exit;
  end;
  result := false;
end;

function TNodeRun.Param(const aName: RawUtf8): RawUtf8;var
  v: variant;
begin
  if DocGet(Params, aName, v) then
    result := ValueText(v)
  else
    result := '';
end;

function TNodeRun.ParamInt(const aName: RawUtf8; aDefault: Int64): Int64;
var
  txt: RawUtf8;
  err: integer;
begin
  txt := TrimU(Param(aName));
  result := GetInt64(pointer(txt), err);
  if (txt = '') or
     (err <> 0) then
    result := aDefault;
end;

procedure KeptFor(const aWhat, aName, aHosts, aUrl: RawUtf8);
var
  host, port: RawUtf8;
  allowed: TRawUtf8DynArray;
begin
  if aHosts = '' then
    exit;
  // kept for some servers: the graph does not choose where it goes
  CsvToRawUtf8DynArray(pointer(aHosts), allowed);
  if UrlServer(aUrl, host, port) and
     HostAllowed(host, port, allowed) then
    exit;
  if aUrl = '' then
    EGraphFailure.RaiseKind('credential', 0,
      'The % [%] is kept for % and may not be sent to ' +
      'what this node calls', [aWhat, aName, aHosts]);
  if host = '' then
    host := 'this address';
  // never the whole address, which may have a key
  EGraphFailure.RaiseKind('credential', 0,
      'The % [%] may not be sent to %: it is kept for %',
    [aWhat, aName, host, aHosts]);
end;

function TNodeRun.Secret(const aName, aUrl: RawUtf8): SpiUtf8;
var
  name, hosts: RawUtf8;
begin
  result := '';
  name := TrimU(Param(aName));
  if name = '' then
    exit;
  if (Secrets = nil) or
     not Secrets.Get(name, result, @hosts) then
    EGraphFailure.RaiseKind('credential', 0,
      'The secret [%] is unknown', [name]);
  try
    KeptFor('secret', name, hosts, aUrl);
  except
    FillZero(result);
    raise;
  end;
end;

function TNodeRun.Credential(const aParam, aUrl: RawUtf8; out aName: RawUtf8;
  out aFields: variant): boolean;
var
  json: SpiUtf8;
  hosts: RawUtf8;
begin
  aName := TrimU(Param(aParam));
  result := aName <> '';
  if not result then
    exit;
  if (Credentials = nil) or
     not Credentials.GetCredential(aName, json, hosts) then
    EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] is unknown', [aName]);
  try
    KeptFor('credential', aName, hosts, aUrl);
    aFields := _Json(json, JSON_FAST);
  finally
    FillZero(json);
  end;
end;
function TNodeRun.ParamBool(const aName: RawUtf8): boolean;
var
  txt: RawUtf8;
begin
  txt := TrimU(Param(aName));
  result := (txt = '1') or
            IdemPropNameU(txt, 'true') or
            IdemPropNameU(txt, 'yes');
end;

function TNodeRun.Input(const aPort: RawUtf8; out aValue: variant): boolean;
begin
  result := DocGet(Inputs, aPort, aValue);
end;


{ TNodeKind }

constructor TNodeKind.Create(const aId, aTitle, aDescription, aCategory, aIcon,
  aAccent: RawUtf8);
begin
  inherited Create;
  fInfo.Id := aId;
  fInfo.Title := aTitle;
  fInfo.Description := aDescription;
  fInfo.Category := aCategory;
  fInfo.Icon := aIcon;
  fInfo.Accent := aAccent;
  fInfo.Version := 1;
end;

procedure TNodeKind.When(const aCondition: RawUtf8;
  const aFields: array of RawUtf8);
var
  i, f: PtrInt;
begin
  for i := 0 to high(aFields) do
  begin
    AddRawUtf8(fWhenFields, aFields[i]);
    AddRawUtf8(fWhenTexts, aCondition);
    for f := 0 to high(fInfo.Fields) do
      if fInfo.Fields[f].Name = aFields[i] then
        fInfo.Fields[f].When := aCondition;
  end;
end;

procedure TNodeKind.Help(const aLines: array of RawUtf8);
var
  i: PtrInt;
begin
  for i := 0 to high(aLines) do
  begin
    if fInfo.Help <> '' then
      fInfo.Help := fInfo.Help + #10;
    fInfo.Help := fInfo.Help + aLines[i];
  end;
end;

procedure TNodeKind.Gives(const aNames: array of RawUtf8);
var
  i: PtrInt;
begin
  for i := 0 to high(aNames) do
    AddRawUtf8(fInfo.Gives, aNames[i]);
end;

procedure TNodeKind.Required(const aFields: array of RawUtf8);
var
  i, f: PtrInt;
begin
  for i := 0 to high(aFields) do
    for f := 0 to high(fInfo.Fields) do
      if fInfo.Fields[f].Name = aFields[i] then
        fInfo.Fields[f].Required := true;
end;

procedure TNodeKind.AddInput(const aName, aCaption, aDataType: RawUtf8;
  aMany: boolean);
var
  n: PtrInt;
begin
  n := length(fInfo.Inputs);
  SetLength(fInfo.Inputs, n + 1);
  fInfo.Inputs[n].Name := aName;
  fInfo.Inputs[n].Caption := aCaption;
  fInfo.Inputs[n].DataType := aDataType;
  fInfo.Inputs[n].Many := aMany;
end;

procedure TNodeKind.AddOutput(const aName, aCaption, aDataType: RawUtf8);
var
  n: PtrInt;
begin
  n := length(fInfo.Outputs);
  SetLength(fInfo.Outputs, n + 1);
  fInfo.Outputs[n].Name := aName;
  fInfo.Outputs[n].Caption := aCaption;
  fInfo.Outputs[n].DataType := aDataType;
end;

procedure TNodeKind.AddField(const aName, aCaption: RawUtf8;
  aKind: TNodeFieldKind; const aDefault, aChoices: RawUtf8);
var
  n, i: PtrInt;
begin
  n := length(fInfo.Fields);
  SetLength(fInfo.Fields, n + 1);
  fInfo.Fields[n].Name := aName;
  fInfo.Fields[n].Caption := aCaption;
  fInfo.Fields[n].Kind := aKind;
  fInfo.Fields[n].Default := aDefault;
  CsvToRawUtf8DynArray(pointer(aChoices), fInfo.Fields[n].Choices);
  for i := 0 to high(fWhenFields) do
    if fWhenFields[i] = aName then
      fInfo.Fields[n].When := fWhenTexts[i];
end;

function TNodeKind.Stamp(const aParams: variant): RawUtf8;
begin
  result := '';
end;

function TNodeKind.Info: TNodeKindInfo;
begin
  result := fInfo;
end;


function HasPort(const aPorts: TNodePortDynArray; const aName: RawUtf8): boolean;
  forward;

{ TNodeRegistry }

procedure TNodeRegistry.Register(const aKind: INodeKind);
var
  id: RawUtf8;
  n: PtrInt;
begin
  id := aKind.Info.Id;
  if HasPort(aKind.Info.Outputs, ERROR_PORT) then
    EGraph.RaiseUtf8('%.Register: [%] is the output of every node', [self,
      ERROR_PORT]);
  if (id = '') or
     (FindRawUtf8(fIds, id) >= 0) then
    EGraph.RaiseUtf8('%.Register: [%] is empty or already known', [self, id]);
  AddRawUtf8(fIds, id);
  n := length(fKinds);
  SetLength(fKinds, n + 1);
  fKinds[n] := aKind;
end;

function TNodeRegistry.Find(const aId: RawUtf8): INodeKind;
var
  i: PtrInt;
begin
  i := FindRawUtf8(fIds, aId);
  if i < 0 then
    result := nil
  else
    result := fKinds[i];
end;

function TNodeRegistry.Catalog: TNodeKindInfoDynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(fKinds));
  for i := 0 to high(fKinds) do
    result[i] := fKinds[i].Info;
end;

function PortsToVariant(const aPorts: TNodePortDynArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(length(aPorts), dvArray);
  for i := 0 to high(aPorts) do
    TDocVariantData(result).AddItem(_ObjFast([
      'name', aPorts[i].Name,
      'caption', aPorts[i].Caption,
      'type', aPorts[i].DataType,
      'many', aPorts[i].Many]));
end;

function ToVariant(const aInfo: TNodeKindInfo): variant;
var
  fields, choices, gives: variant;
  i, j: PtrInt;
begin
  TDocVariantData(gives).InitFast(dvArray);
  for i := 0 to high(aInfo.Gives) do
    TDocVariantData(gives).AddItemText(aInfo.Gives[i]);
  TDocVariantData(fields).InitFast(length(aInfo.Fields), dvArray);
  for i := 0 to high(aInfo.Fields) do
  begin
    TDocVariantData(choices).InitFast(dvArray);
    for j := 0 to high(aInfo.Fields[i].Choices) do
      TDocVariantData(choices).AddItemText(aInfo.Fields[i].Choices[j]);
    TDocVariantData(fields).AddItem(_ObjFast([
      'name', aInfo.Fields[i].Name,
      'caption', aInfo.Fields[i].Caption,
      'kind', FIELD_TXT[aInfo.Fields[i].Kind],
      'default', aInfo.Fields[i].Default,
      'choices', choices,
      'required', aInfo.Fields[i].Required,
      'when', aInfo.Fields[i].When]));
    VarClear(choices);
  end;
  result := _ObjFast([
    'id', aInfo.Id,
    'title', aInfo.Title,
    'description', aInfo.Description,
    'category', aInfo.Category,
    'icon', aInfo.Icon,
    'accent', aInfo.Accent,
    'inputs', PortsToVariant(aInfo.Inputs),
    'outputs', PortsToVariant(aInfo.Outputs),
    'gives', gives,
    'help', aInfo.Help,
    'fields', fields]);
end;

function ToVariant(const aCatalog: TNodeKindInfoDynArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(length(aCatalog), dvArray);
  for i := 0 to high(aCatalog) do
    TDocVariantData(result).AddItem(ToVariant(aCatalog[i]));
end;


{ TGraphDef }

procedure TGraphDef.FromJson(const aJson: RawUtf8);
var
  v: variant;
begin
  v := _Json(aJson, JSON_FAST_FLOAT);
  if not _Safe(v)^.IsObject then
    EGraph.RaiseU('A graph should be a JSON object');
  FromVariant(v);
end;

procedure TGraphDef.FromVariant(const aValue: variant);
var
  doc, list, item: PDocVariantData;
  i: PtrInt;
begin
  Nodes := nil;
  Links := nil;
  if not _SafeObject(aValue, doc) then
    EGraph.RaiseU('A graph should be a JSON object');
  if not DocGet(aValue, 'settings', Settings) or
     not _Safe(Settings)^.IsObject then
    Settings := _ObjFast([]);
  if doc^.GetAsArray('nodes', list) then
  begin
    SetLength(Nodes, list^.Count);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Node % should be a JSON object', [i + 1]);
      Nodes[i].Id := item^.U['id'];
      Nodes[i].Kind := item^.U['kind'];
      Nodes[i].Title := item^.U['title'];
      if not DocGet(list^.Values[i], 'params', Nodes[i].Params) or
         not _Safe(Nodes[i].Params)^.IsObject then
        Nodes[i].Params := _ObjFast([]);
      DocGet(list^.Values[i], 'layout', Nodes[i].Layout);
      if not DocGet(list^.Values[i], 'settings', Nodes[i].Settings) or
         not _Safe(Nodes[i].Settings)^.IsObject then
        Nodes[i].Settings := _ObjFast([]);
    end;
  end;
  if doc^.GetAsArray('links', list) then
  begin
    SetLength(Links, list^.Count);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Link % should be a JSON object', [i + 1]);
      Links[i].Source := item^.U['from'];
      Links[i].SourcePort := item^.U['fromPort'];
      Links[i].Target := item^.U['to'];
      Links[i].TargetPort := item^.U['toPort'];
    end;
  end;
end;

function TGraphDef.ToVariant: variant;
var
  n, l, item: variant;
  i: PtrInt;
begin
  TDocVariantData(n).InitFast(length(Nodes), dvArray);
  for i := 0 to high(Nodes) do
  begin
    item := _ObjFast([
      'id', Nodes[i].Id,
      'kind', Nodes[i].Kind]);
    if Nodes[i].Title <> '' then
      TDocVariantData(item).AddValueFromText('title', Nodes[i].Title);
    if _Safe(Nodes[i].Params)^.Count > 0 then
      TDocVariantData(item).AddValue('params', Nodes[i].Params);
    if not VarIsEmptyOrNull(Nodes[i].Layout) then
      TDocVariantData(item).AddValue('layout', Nodes[i].Layout);
    if _Safe(Nodes[i].Settings)^.Count > 0 then
      TDocVariantData(item).AddValue('settings', Nodes[i].Settings);
    TDocVariantData(n).AddItem(item);
    VarClear(item);
  end;
  TDocVariantData(l).InitFast(length(Links), dvArray);
  for i := 0 to high(Links) do
    TDocVariantData(l).AddItem(_ObjFast([
      'from', Links[i].Source,
      'fromPort', Links[i].SourcePort,
      'to', Links[i].Target,
      'toPort', Links[i].TargetPort]));
  result := _ObjFast([
    'nodes', n,
    'links', l]);
  if _Safe(Settings)^.Count > 0 then
    TDocVariantData(result).AddValue('settings', Settings);
end;

function TGraphDef.ToJson: RawUtf8;
begin
  result := VariantSaveJson(ToVariant);
end;

function TGraphDef.IndexOf(const aId: RawUtf8): PtrInt;
begin
  for result := 0 to high(Nodes) do
    if Nodes[result].Id = aId then
      exit;
  result := -1;
end;

function TGraphDef.AddNode(const aId, aKind, aParams: RawUtf8): PtrInt;
begin
  result := length(Nodes);
  SetLength(Nodes, result + 1);
  Nodes[result].Id := aId;
  Nodes[result].Kind := aKind;
  Nodes[result].Settings := _ObjFast([]);
  if aParams = '' then
    Nodes[result].Params := _ObjFast([])
  else
  begin
    Nodes[result].Params := _Json(aParams, JSON_FAST_FLOAT);
    if not _Safe(Nodes[result].Params)^.IsObject then
      EGraph.RaiseUtf8('Parameters of [%] should be a JSON object', [aId]);
  end;
end;

procedure TGraphDef.AddLink(const aSource, aSourcePort, aTarget,
  aTargetPort: RawUtf8);
var
  n: PtrInt;
begin
  n := length(Links);
  SetLength(Links, n + 1);
  Links[n].Source := aSource;
  Links[n].SourcePort := aSourcePort;
  Links[n].Target := aTarget;
  Links[n].TargetPort := aTargetPort;
end;


function GraphOrder(aGraph: TGraphDef; out aOrder: TIntegerDynArray): boolean;
var
  pending: TIntegerDynArray;
  i, s, t, n: PtrInt;
  found: boolean;
begin
  aOrder := nil;
  SetLength(pending, length(aGraph.Nodes));
  for i := 0 to high(aGraph.Links) do
  begin
    t := aGraph.IndexOf(aGraph.Links[i].Target);
    if (t >= 0) and
       (aGraph.IndexOf(aGraph.Links[i].Source) >= 0) then
      inc(pending[t]);
  end;
  n := 0;
  SetLength(aOrder, length(aGraph.Nodes));
  repeat
    found := false;
    for i := 0 to high(pending) do
      if pending[i] = 0 then
      begin
        pending[i] := -1;
        aOrder[n] := i;
        inc(n);
        found := true;
        for s := 0 to high(aGraph.Links) do
          if aGraph.Links[s].Source = aGraph.Nodes[i].Id then
          begin
            t := aGraph.IndexOf(aGraph.Links[s].Target);
            if (t >= 0) and
               (pending[t] > 0) then
              dec(pending[t]);
          end;
      end;
  until not found;
  result := n = length(aGraph.Nodes);
  if not result then
    aOrder := nil;
end;

function NodeSetting(const aNode: TGraphNode; const aName: RawUtf8): RawUtf8;
var
  v: variant;
begin
  if DocGet(aNode.Settings, aName, v) then
    result := ValueText(v)
  else
    result := '';
end;

function ValidId(const aId: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if aId = '' then
    exit;
  for i := 1 to length(aId) do
    if not (aId[i] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
      exit;
  result := true;
end;

function HasPort(const aPorts: TNodePortDynArray; const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 0 to high(aPorts) do
    if aPorts[i].Name = aName then
      exit;
  result := false;
end;

function ValidateGraph(aGraph: TGraphDef;
  aRegistry: TNodeRegistry): TRawUtf8DynArray;
var
  infos: TNodeKindInfoDynArray;
  known: array of boolean;
  upstream: array of TIntegerDynArray;
  order: TIntegerDynArray;
  paths: TRawUtf8DynArray;
  kind: INodeKind;
  name, head: RawUtf8;
  i, j, k, s, t, o, f: PtrInt;
  p: PUtf8Char;
  d: PDocVariantData;
  value: variant;

  procedure Error(const aFormat: RawUtf8; const aArgs: array of const);
  begin
    AddRawUtf8(result, FormatUtf8(aFormat, aArgs));
  end;

begin
  result := nil;
  if aGraph.Nodes = nil then
  begin
    Error('The graph has no node', []);
    exit;
  end;
  SetLength(infos, length(aGraph.Nodes));
  SetLength(known, length(aGraph.Nodes));
  for i := 0 to high(aGraph.Nodes) do
  begin
    name := aGraph.Nodes[i].Id;
    if not ValidId(name) then
      Error('Node % has an invalid identifier [%]', [i + 1, name])
    else if IdemPropNameU(name, 'run') then
      // {{$run}} is what the run received
      Error('A node can not be named [%]', [name])
    else
      // a template finds a node whatever its case
      for j := 0 to i - 1 do
        if IdemPropNameU(aGraph.Nodes[j].Id, name) then
        begin
          Error('Several nodes are named [%]', [name]);
          break;
        end;
    d := _Safe(aGraph.Nodes[i].Settings);
    for j := 0 to d^.Count - 1 do
      if FindPropName(['retries', 'retryDelay', 'retryBackoff', 'onError',
           'cache', 'cacheSeconds', 'disabled', 'pin', 'pinRoute'],
           d^.Names[j]) < 0 then
        Error('Node [%] has an unknown setting [%]', [name, d^.Names[j]]);
    head := NodeSetting(aGraph.Nodes[i], SETTING_ON_ERROR);
    if (head <> '') and
       (head <> 'stop') and
       (head <> 'continue') then
      Error('Node [%] has an unknown onError [%]', [name, head]);
    kind := aRegistry.Find(aGraph.Nodes[i].Kind);
    if kind = nil then
      Error('Node [%] has an unknown kind [%]', [name, aGraph.Nodes[i].Kind])
    else
    begin
      infos[i] := kind.Info;
      known[i] := true;
      // a pinned node follows one output, as it would if it was executed
      if DocGet(aGraph.Nodes[i].Settings, SETTING_PIN, value) and
         not VarIsEmptyOrNull(value) then
      begin
        head := NodeSetting(aGraph.Nodes[i], SETTING_PIN_ROUTE);
        if head = '' then
        begin
          if length(infos[i].Outputs) > 1 then
            Error('Node [%] is pinned, and should say which output it ' +
              'follows', [name]);
        end
        else if (head <> ERROR_PORT) and
                not HasPort(infos[i].Outputs, head) then
          Error('Node [%] is pinned to its unknown output [%]', [name, head]);
      end;
      VarClear(value);
    end;
  end;
  for i := 0 to high(aGraph.Links) do
    with aGraph.Links[i] do
    begin
      s := aGraph.IndexOf(Source);
      t := aGraph.IndexOf(Target);
      if s < 0 then
        Error('A link starts from the unknown node [%]', [Source])
      else if SourcePort = ERROR_PORT then
      begin
        if NodeSetting(aGraph.Nodes[s], SETTING_ON_ERROR) <> 'continue' then
          Error('Node [%] has an error link, but does not continue on error',
            [Source]);
      end
      else if known[s] and
              not HasPort(infos[s].Outputs, SourcePort) then
        Error('Node [%] has no output [%]', [Source, SourcePort]);
      if t < 0 then
        Error('A link ends at the unknown node [%]', [Target])
      else if known[t] and
              not HasPort(infos[t].Inputs, TargetPort) then
        Error('Node [%] has no input [%]', [Target, TargetPort]);
      if (s >= 0) and
         (s = t) then
        Error('Node [%] is linked to itself', [Source]);
    end;
  if result <> nil then
    exit;
  if not GraphOrder(aGraph, order) then
  begin
    Error('The graph has a loop', []);
    exit;
  end;
  // a template may only read the node inputs, or a node which is before it
  SetLength(upstream, length(aGraph.Nodes));
  for o := 0 to high(order) do
  begin
    i := order[o];
    for j := 0 to high(aGraph.Links) do
      if aGraph.Links[j].Target = aGraph.Nodes[i].Id then
      begin
        s := aGraph.IndexOf(aGraph.Links[j].Source);
        AddInteger(upstream[i], s, {nodup=}true);
        for k := 0 to high(upstream[s]) do
          AddInteger(upstream[i], upstream[s][k], {nodup=}true);
      end;
    d := _Safe(aGraph.Nodes[i].Params);
    for j := 0 to d^.Count - 1 do
    begin
      f := high(infos[i].Fields);
      while (f >= 0) and
            (infos[i].Fields[f].Name <> d^.Names[j]) do
        dec(f);
      if f < 0 then
      begin
        Error('Node [%] has an unknown parameter [%]',
          [aGraph.Nodes[i].Id, d^.Names[j]]);
        continue;
      end;
      if not VarIsStr(d^.Values[j]) or
         (infos[i].Fields[f].Kind in [nfRaw, nfSecret, nfCredential]) then
        continue;
      paths := TemplatePaths(ValueText(d^.Values[j]));
      for k := 0 to high(paths) do
      begin
        p := pointer(paths[k]);
        GetNextItem(p, '.', head);
        if head = '' then
          Error('Node [%] has an empty {{}} in [%]',
            [aGraph.Nodes[i].Id, d^.Names[j]])
        else if head[1] = '$' then
        begin
          name := copy(head, 2, maxInt);
          if name = 'run' then
            continue;
          s := aGraph.IndexOf(name);
          if s < 0 then
            Error('Node [%] reads the unknown node [%]',
              [aGraph.Nodes[i].Id, name])
          else if not IntegerScanExists(pointer(upstream[i]),
                    length(upstream[i]), s) then
            Error('Node [%] reads [%], which is not before it',
              [aGraph.Nodes[i].Id, name]);
        end
        else if not HasPort(infos[i].Inputs, head) then
          Error('Node [%] reads its unknown input [%]',
            [aGraph.Nodes[i].Id, head]);
      end;
    end;
    for f := 0 to high(infos[i].Fields) do
      if infos[i].Fields[f].Required then
      begin
        if DocGet(aGraph.Nodes[i].Params, infos[i].Fields[f].Name, value) then
          head := ValueText(value)
        else
          head := infos[i].Fields[f].Default;
        if TrimU(head) = '' then
          Error('Node [%] needs a value for [%]', [aGraph.Nodes[i].Id,
            infos[i].Fields[f].Caption]);
      end;
  end;
end;

end.
