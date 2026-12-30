/// what a user interface or a remote client needs to draw and run graphs
// - part of the harness2-pascal project
unit harness.serv.graph;

{
  *****************************************************************************

    IGraphService only exchanges names, numbers and JSON values, so that the
    same interface can be used in the same process, or published later over
    HTTP as a mORMot interface-based service.

    A run is executed in a background thread. Its progress is read by Events,
    with the sequence number of the last event already received.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.flow,
  harness.app.session,
  harness.app.graph,
  harness.app.secrets,
  harness.infra.store.orm;

type
  /// draw, store, execute and follow graphs
  // - every method is thread-safe, and raises an exception on error
  IGraphService = interface(IInvokable)
    ['{9A3E5F17-6B2C-4D80-A1F4-3C7E8B9D0E26}']
    /// the kinds of nodes, as an array of objects - see ToVariant()
    function Catalog: variant;
    /// what is wrong in a graph - returns nothing if it can be executed
    function Validate(const aGraph: variant): TRawUtf8DynArray;
    /// store a graph, which may not be valid yet
    procedure Save(const aName: RawUtf8; const aGraph: variant);
    /// returns null if there is no such graph
    function Load(const aName: RawUtf8): variant;
    function Names: TRawUtf8DynArray;
    function Remove(const aName: RawUtf8): boolean;
    /// the stored graphs, as an array of objects with "name", "active",
    // "updatedAt" and the kinds of their "triggers"
    function List: variant;
    /// let the triggers of a graph start it, or not
    // - Save then keeps what is written of it as a draft: its triggers, and
    // the graphs which call it, execute what was published
    // - a graph which is not active any more has no draft: what was written
    // of it is what it is
    procedure Activate(const aName: RawUtf8; aActive: boolean);
    /// let the other users of a server see and use a graph, or keep it to
    // its owner and to the administrators
    // - raise EGraph where the graphs have no owner: a program with no user
    procedure Share(const aName: RawUtf8; aShared: boolean);
    /// what was written of an active graph becomes what it executes
    // - raise EGraph if it has no draft, or if its draft is not valid
    procedure Publish(const aName: RawUtf8);
    /// forget what was written of an active graph since it was published
    procedure Discard(const aName: RawUtf8);
    /// as Start, with what is written of the graph, published or not
    function StartDraft(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    /// forget the runs of every graph but its aKeep last ones
    // - returns how many were forgotten
    function Prune(aKeep: integer): integer;
    /// execute a stored graph, and returns the identifier of its run
    // - aInput is given to the trigger of the graph
    // - aRun is 0 for a new run, or a previous run to execute again: only
    // the nodes which changed, failed or were not reached are executed
    function Start(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    /// as Start, but only for a node and the nodes it needs
    // - the other nodes stay pending, and the run completes without them
    function StartUpTo(const aName: RawUtf8; const aInput: variant;
      aRun: Int64; const aNode: RawUtf8): Int64;
    /// answer an approval node which is waiting
    // - raise EGraph if this node of this run asked nothing
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean;
      const aNote: RawUtf8);
    /// no new node is started - running ones are not interrupted
    procedure Stop(aRun: Int64);
    /// the events of a run of this process after a sequence number, as an
    // array of objects with "seq" and "kind": "node", "agent", "state",
    // "approval", or "child" for a node of a graph called by the "parent" node
    function Events(aRun: Int64; aAfter: integer): variant;
    /// the state of a run and of its nodes, from the journal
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
  end;

  /// TGraphService.OnWake callback
  TOnGraphWake = procedure(aRun: Int64) of object;
  /// who knows what the triggers of a graph say of themselves
  TOnTriggerStates = function(const aGraph: RawUtf8): variant of object;

  /// IGraphService in the current process
  TGraphService = class(TInterfacedObject, IGraphService)
  protected
    fDatabase: THarnessDatabase;
    fRegistry: TNodeRegistry;
    fRunner: TGraphRunner;
    fLock: TOSLock;
    fJobs: array of TObject;
    fMaxUsd: double;
    fMaxRuns, fExecuting: integer;
    fClosing: boolean;
    fVault: TStoredSecrets;
    fOnWake: TOnGraphWake;
    fOnTriggerStates: TOnTriggerStates;
    fWaited: TInt64DynArray;
    fHttp: IHttpPort;
    fConsents: TConsents;
    fConsentLifeMs: Int64;
    function Consents: TConsents;
    procedure SetHttp(const aValue: IHttpPort);
    procedure SetConsentLifeMs(aValue: Int64);
    function OnlyWaited(aRun: Int64): boolean;
    function FindJob(aRun: Int64): TObject;
    procedure Trim;
    function GetConcurrency: integer;
    procedure SetConcurrency(aValue: integer);
    function GetAttempts: integer;
    procedure SetAttempts(aValue: integer);
    function GetSecrets: ISecretStore;
    procedure SetSecrets(const aValue: ISecretStore);
    function IsActive(const aName: RawUtf8): boolean;
    function Launch(const aName: RawUtf8; const aInput: variant; aRun: Int64;
      const aNode: RawUtf8; aDraft: boolean): Int64;
  public
    /// aDatabase and aRegistry are not owned
    // - the runs which the previous process left are stopped as interrupted
    constructor Create(aDatabase: THarnessDatabase;
      aRegistry: TNodeRegistry); reintroduce;
    /// ask every run to stop, and wait for them
    destructor Destroy; override;
    /// to be set to TAgentRunner.OnEvent, to follow what the agents do
    procedure AgentEvent(const aEvent: TAgentEvent);
    /// the graph of a run - '' if there is no such run
    function GraphOf(aRun: Int64): RawUtf8;
    /// where the graphs are stored
    property Database: THarnessDatabase
      read fDatabase;
    /// go on with the runs which the previous process left while they only
    // waited, for an approval or in a wait node - returns how many
    // - what they had done is not executed again, an approval asks again, and
    // a wait starts again from its beginning
    // - a run which was executing anything else stays interrupted: what its
    // node did is not known
    // - to be called once, when the nodes and the secrets are all set
    function Recover: integer;
    /// wait for the end of a run of this process - returns false on timeout
    function WaitFor(aRun: Int64; aTimeoutMs: cardinal): boolean;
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
    procedure Publish(const aName: RawUtf8);
    procedure Discard(const aName: RawUtf8);
    function StartDraft(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant;
      aRun: Int64; const aNode: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean;
      const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    function Events(aRun: Int64; aAfter: integer): variant;
    function Run(aRun: Int64): variant;
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    function Active: TInt64DynArray;
    function SecretNames: TRawUtf8DynArray;
    /// false when this service has no key to store secrets with
    function CanStoreSecrets: boolean;
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function TriggerStates(const aGraph: RawUtf8): variant;
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
    function Credentials: variant;
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    /// no new node of a run starts once it has cost this amount - 0 for none
    // - the previous executions of the same run are included
    property MaxUsd: double
      read fMaxUsd write fMaxUsd;
    /// let secrets be stored, and found by the nodes
    // - aVault is not owned as an object: it lives as the ISecretStore of
    // the nodes
    procedure UseVault(aVault: TStoredSecrets);
    /// where the nodes find their secrets - the environment by default
    property Secrets: ISecretStore
      read GetSecrets write SetSecrets;
    /// what calls the server of the tokens when a user consents - without
    // it, ConsentUrl and ConsentCode raise EGraph
    property Http: IHttpPort
      read fHttp write SetHttp;
    /// how long a user has to consent - ten minutes by default
    property ConsentLifeMs: Int64
      read fConsentLifeMs write SetConsentLifeMs;
    /// how many runs are executed at once, the others waiting - 0 for all
    property MaxRuns: integer
      read fMaxRuns write fMaxRuns;
    property Concurrency: integer
      read GetConcurrency write SetConcurrency;
    property Attempts: integer
      read GetAttempts write SetAttempts;
    /// called from a background thread each time an event is queued
    property OnWake: TOnGraphWake
      read fOnWake write fOnWake;
    /// set by who fires the triggers, and unset before it is freed
    property OnTriggerStates: TOnTriggerStates
      read fOnTriggerStates write fOnTriggerStates;
  end;

/// name of the flow which is the journal of a run
function GraphFlowName(const aGraph: RawUtf8; aRun: Int64): RawUtf8;


implementation

const
  /// the state of the nodes of a run is stored at most this often
  PERSIST_MS = 200;
  /// finished runs kept in memory for Events()
  KEPT_JOBS = 20;
  /// the kinds of nodes which only wait: a run interrupted while it executed
  // nothing else can go on
  WAITING_KINDS: array[0..1] of RawUtf8 = (
    'approval', 'wait');
  AGENT_TXT: array[TAgentEventKind] of RawUtf8 = (
    'start', 'answer', 'tool call', 'tool result', 'retry', 'stop');

function GraphFlowName(const aGraph: RawUtf8; aRun: Int64): RawUtf8;
begin
  FormatUtf8('graph/%/%', [aGraph, aRun], result);
end;

type
  TGraphJob = class;

  /// approval: waits for the answer of a user, then follows its "approved"
  // or its "rejected" output
  // - registered by TGraphService, and only executed by its runs
  TApprovalNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  TGraphAsk = record
    Node, Message, Note: RawUtf8;
    Decided, Approved: boolean;
  end;

  TGraphThread = class(TThread)
  protected
    fJob: TGraphJob;
    procedure Execute; override;
  end;

  /// one run in execution, or just finished
  TGraphJob = class(TGraphOwner)
  public
    Service: TGraphService;
    Run: Int64;
    Name: RawUtf8;
    Target: RawUtf8;
    Graph: TGraphDef;
    Input: variant;
    Cancel: ICancelToken;
    Thread: TGraphThread;
    Lock: TLightLock;
    Events: TVariantDynArray;
    Count: integer;
    /// the number of the last event of the previous executions
    First: integer;
    /// what each node became, by identifier
    Nodes: variant;
    Saving: TOSLock;
    Finished: boolean;
    /// its thread has nothing left to do: it asks no lock any more
    Ended: boolean;
    /// its thread was waited for: twice is an error on POSIX
    Joined: boolean;
    /// when the state of its nodes was last stored, and if it changed since
    Stored: Int64;
    Unstored: boolean;
    /// its final state was queued
    Closed: boolean;
    /// how many callers use it out of the lock of the service
    Pins: integer;
    /// the approvals which wait for an answer
    Asks: array of TGraphAsk;
    /// how many of them: a run which only waits for a user leaves its
    // place to another run
    Parked: integer;
    constructor Create;
    destructor Destroy; override;
    procedure Persist;
    procedure Push(const aEvent: variant; aFinal: boolean = false;
      aUnlessClosed: boolean = false);
    procedure PushState(const aState, aError: RawUtf8; aFinal: boolean = false;
      aUnlessClosed: boolean = false);
    procedure Node(const aNode: TGraphNodeResult);
    procedure ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
      const aNode: TGraphNodeResult); override;
    /// true for a node which does nothing but wait
    function Waits(const aNode: RawUtf8): boolean;
    procedure Join;
    function Ask(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean;
    function AskUser(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean; override;
    procedure AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8); override;
    function Queue: boolean;
    procedure Park(aParked: boolean);
    procedure Execute;
  end;

constructor TApprovalNode.Create;
begin
  inherited Create('approval', 'Approval', 'Waits for the answer of a user',
    'Logic', 'emblem-ok-symbolic', 'yellow');
  Help([
    'Stops here and asks its question to a user, in the editor. Approved or Rejected is then followed, with what the node received. With a number of seconds, it gives up after them and the run fails.']);
  AddInput('in', 'Value');
  AddOutput('approved', 'Approved');
  AddOutput('rejected', 'Rejected');
  AddField('message', 'Question', nfMultiline, 'Continue?');
  AddField('timeout', 'Give up after (seconds)', nfNumber, '0');
end;

procedure TApprovalNode.Execute(aRun: TNodeRun);
var
  owner: TObject;
  id, note: RawUtf8;
  input: variant;
begin
  // inside a graph which is called, the question goes up to the run
  if not CurrentGraphNode(owner, id) or
     not (owner is TGraphOwner) then
    EGraph.RaiseUtf8('% needs a run which someone follows', [self]);
  if TGraphOwner(owner).AskUser(id, aRun.Param('message'),
       aRun.ParamInt('timeout'), note) then
    aRun.Route := 'approved'
  else
    aRun.Route := 'rejected';
  if not aRun.Input('in', input) then
    SetVariantNull(input);
  aRun.Output := _ObjFast([
    'approved', aRun.Route = 'approved',
    'note', note,
    'value', input]);
end;

procedure TGraphThread.Execute;
begin
  fJob.Execute;
end;

constructor TGraphJob.Create;
begin
  inherited Create;
  Saving.Init;
  TDocVariantData(Nodes).InitFast(dvObject);
end;

procedure TGraphJob.Persist;
var
  rec: TOrmGraphRun;
begin
  Saving.Lock;
  try
    Stored := GetTickCount64;
    Unstored := false;
    rec := TOrmGraphRun.Create;
    try
      if not Service.fDatabase.Graphs.LoadRun(Run, rec) then
        exit;
      Lock.Lock;
      try
        rec.Nodes := DetachedCopy(Nodes);
        rec.Seq := First + Count;
      finally
        Lock.UnLock;
      end;
      Service.fDatabase.Graphs.SaveRun(rec);
    finally
      rec.Free;
    end;
  finally
    Saving.UnLock;
  end;
end;

procedure TGraphJob.Join;
begin
  if (Thread = nil) or
     Joined then
    exit;
  Joined := true;
  Thread.WaitFor;
end;

destructor TGraphJob.Destroy;
begin
  if Thread <> nil then
  begin
    Join;
    Thread.Free;
  end;
  Graph.Free;
  Saving.Done;
  inherited Destroy;
end;

procedure TGraphJob.Push(const aEvent: variant; aFinal, aUnlessClosed: boolean);
var
  wake: TOnGraphWake;
  v: variant;
begin
  v := aEvent;
  Lock.Lock;
  try
    // nothing is said after the final state
    if Closed and
       aUnlessClosed then
      exit;
    if aFinal then
      Closed := true;
    if Count = length(Events) then
      SetLength(Events, NextGrow(Count));
    inc(Count);
    TDocVariantData(v).AddValue('seq', First + Count);
    Events[Count - 1] := v;
  finally
    Lock.UnLock;
  end;
  wake := Service.fOnWake;
  if Assigned(wake) then
    try
      wake(Run);
    except
    end;
end;

procedure TGraphJob.PushState(const aState, aError: RawUtf8; aFinal,
  aUnlessClosed: boolean);
begin
  Push(_ObjFast([
    'kind', 'state',
    'state', aState,
    'error', aError]), aFinal, aUnlessClosed);
end;

procedure TGraphJob.ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
  const aNode: TGraphNodeResult);
var
  v: variant;
begin
  // an event only: the nodes of a run are those of its own graph, and what
  // the called graph gives is the output of the node which called it
  v := ToVariant(aNode);
  TDocVariantData(v).Delete('output');
  TDocVariantData(v).AddValue('kind', 'child');
  TDocVariantData(v).AddValue('parent', aParent);
  TDocVariantData(v).AddValue('graph', aGraph);
  if aItem >= 0 then
    TDocVariantData(v).AddValue('item', aItem);
  Push(v);
end;

function TGraphJob.Waits(const aNode: RawUtf8): boolean;
var
  n: PtrInt;
begin
  n := Graph.IndexOf(aNode);
  result := (n >= 0) and
            (FindPropName(WAITING_KINDS, Graph.Nodes[n].Kind) >= 0);
end;

procedure TGraphJob.Node(const aNode: TGraphNodeResult);
var
  v: variant;
begin
  Lock.Lock;
  try
    TDocVariantData(Nodes).AddOrUpdateValue(aNode.Id, ToVariant(aNode));
  finally
    Lock.UnLock;
  end;
  v := ToVariant(aNode);
  TDocVariantData(v).AddValue('kind', 'node');
  Push(v);
  // the state of a run is read from the database, not from its events:
  // stored again in full, so not for each node of a wide graph - the last
  // nodes are stored with the final state, or when the run waits
  if (GetTickCount64 - Stored >= PERSIST_MS) or
     ((aNode.State = gnRunning) and
      Waits(aNode.Id)) then
    Persist
  else
    Unstored := true;
end;

function TGraphJob.Ask(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
  out aNote: RawUtf8): boolean;
var
  i, n: PtrInt;
  stop: Int64;
  done: boolean;
begin
  result := false;
  Lock.Lock;
  try
    n := length(Asks);
    SetLength(Asks, n + 1);
    Asks[n].Node := aNode;
    Asks[n].Message := aMessage;
  finally
    Lock.UnLock;
  end;
  Push(_ObjFast([
    'kind', 'approval',
    'id', aNode,
    'message', aMessage]));
  stop := 0;
  if aTimeoutSeconds > 0 then
    stop := GetTickCount64 + Int64(aTimeoutSeconds) * 1000;
  done := false;
  // what was done before the question is seen while it waits
  Persist;
  Park(true);
  try
    repeat
      SleepHiRes(50);
      Lock.Lock;
      try
        for i := 0 to high(Asks) do
          if (Asks[i].Node = aNode) and
             Asks[i].Decided then
          begin
            done := true;
            result := Asks[i].Approved;
            aNote := Asks[i].Note;
          end;
      finally
        Lock.UnLock;
      end;
      if done then
        break;
      if Cancel.Cancelled then
        EGraph.RaiseU('cancelled');
      if (stop <> 0) and
         (GetTickCount64 > stop) then
        EGraph.RaiseUtf8('No answer in % seconds', [aTimeoutSeconds]);
    until false;
  finally
    Park(false);
    Lock.Lock;
    try
      n := 0;
      for i := 0 to high(Asks) do
        if Asks[i].Node <> aNode then
        begin
          if n <> i then
            Asks[n] := Asks[i];
          inc(n);
        end;
      SetLength(Asks, n);
    finally
      Lock.UnLock;
    end;
  end;
  Push(_ObjFast([
    'kind', 'approval',
    'id', aNode,
    'decided', true,
    'approved', result]));
end;

function TGraphJob.AskUser(const aNode, aMessage: RawUtf8;
  aTimeoutSeconds: integer; out aNote: RawUtf8): boolean;
begin
  result := Ask(aNode, aMessage, aTimeoutSeconds, aNote);
end;

procedure TGraphJob.Park(aParked: boolean);
var
  change: boolean;
begin
  Lock.Lock;
  try
    if aParked then
    begin
      inc(Parked);
      change := Parked = 1;
    end
    else
    begin
      dec(Parked);
      change := Parked = 0;
    end;
  finally
    Lock.UnLock;
  end;
  if not change then
    exit;
  if aParked then
  begin
    Service.fLock.Lock;
    dec(Service.fExecuting);
    Service.fLock.UnLock;
    exit;
  end;
  // back to work once there is a place - at once if it is being stopped,
  // so that it ends
  repeat
    Service.fLock.Lock;
    try
      if (Service.fMaxRuns <= 0) or
         (Service.fExecuting < Service.fMaxRuns) or
         Cancel.Cancelled then
      begin
        inc(Service.fExecuting);
        exit;
      end;
    finally
      Service.fLock.UnLock;
    end;
    SleepHiRes(20);
  until false;
end;

function TGraphJob.Queue: boolean;
var
  told: boolean;
begin
  // false if it was stopped before its turn
  result := true;
  told := false;
  repeat
    Service.fLock.Lock;
    try
      if (Service.fMaxRuns <= 0) or
         (Service.fExecuting < Service.fMaxRuns) then
      begin
        inc(Service.fExecuting);
        exit;
      end;
    finally
      Service.fLock.UnLock;
    end;
    if not told then
      PushState('queued', '');
    told := true;
    SleepHiRes(50);
  until Cancel.Cancelled;
  result := false;
end;

procedure TGraphJob.Execute;
var
  flow: TFlow;
  rec: TOrmGraphRun;
  results: TGraphNodeResultDynArray;
  state: TGraphRunState;
  error: RawUtf8;
  usd, limit: double;
  i: PtrInt;
  queued: boolean;
  handler: RawUtf8;
begin
  state := grFailed;
  error := '';
  usd := 0;
  queued := Queue;
  if not queued then
    state := grStopped
  else
  try
    flow := TFlow.Create(Service.fDatabase.Flows, GraphFlowName(Name, Run),
      Cancel);
    try
      flow.MaxUsd := Service.fMaxUsd;
      limit := GetExtended(pointer(_Safe(Graph.Settings)^.U[GRAPH_MAX_USD]));
      // a graph may ask for less than the service allows, never for more
      if (limit > 0) and
         ((flow.MaxUsd <= 0) or
          (limit < flow.MaxUsd)) then
        flow.MaxUsd := limit;
      rec := TOrmGraphRun.Create;
      try
        if Service.fDatabase.Graphs.LoadRun(Run, rec) then
        begin
          rec.Flow := flow.ID;
          Service.fDatabase.Graphs.SaveRun(rec);
        end;
      finally
        rec.Free;
      end;
      PushState('running', '');
      results := Service.fRunner.Execute(Graph, flow, Input, Node, self,
        Target);
      usd := flow.SpentUsd;
      if GraphSucceeded(results, Target <> '') then
        state := grCompleted
      else
      begin
        for i := 0 to high(results) do
          if results[i].State = gnFailed then
          begin
            FormatUtf8('%: %', [results[i].Id, results[i].Error], error);
            break;
          end;
        // nothing failed, but some nodes were not executed
        if error = '' then
          for i := 0 to high(results) do
            if results[i].State = gnBlocked then
            begin
              FormatUtf8('%: %', [results[i].Id, results[i].Error], error);
              break;
            end;
      end;
      if Cancel.Cancelled and
         (state <> grCompleted) then
      begin
        state := grStopped;
        error := '';
      end;
    finally
      flow.Free;
    end;
  except
    on E: Exception do
    begin
      state := grFailed;
      FormatUtf8('%: %', [E, E.Message], error);
    end;
  end;
  try
    Saving.Lock;
    try
      rec := TOrmGraphRun.Create;
      try
        if Service.fDatabase.Graphs.LoadRun(Run, rec) then
        begin
          rec.State := state;
          rec.Error := error;
          rec.Usd := usd;
          rec.EndedAt := UnixMSTimeUtc;
          Lock.Lock;
          try
            rec.Nodes := DetachedCopy(Nodes);
            // with the event of the final state
            rec.Seq := First + Count + 1;
          finally
            Lock.UnLock;
          end;
          Service.fDatabase.Graphs.SaveRun(rec);
        end;
      finally
        rec.Free;
      end;
    finally
      Saving.UnLock;
    end;
  except
    on E: Exception do
      // the run is not left as running without a word
      if error = '' then
        FormatUtf8('state not stored: %', [E.Message], error);
  end;
  if queued then
  begin
    Service.fLock.Lock;
    dec(Service.fExecuting);
    Service.fLock.UnLock;
  end;
  // a failure may start another graph, but not the failure of this one
  // - before this run is finished: it is then never waited for by the one
  // which starts the other
  handler := _Safe(Graph.Settings)^.U[GRAPH_ON_FAILURE];
  if (state = grFailed) and
     (handler <> '') and
     (_Safe(Input)^.GetValueIndex('failed') < 0) then
    try
      Service.Start(handler, _ObjFast(['failed', _ObjFast([
        'graph', Name,
        'run', Run,
        'error', error])]), 0);
    except
      // an unknown or invalid graph handles nothing
    end;
  // the run can be started again as soon as its last event is read
  Finished := true;
  PushState(ToText(state), error, {final=}true);
  Ended := true;
end;


{ TGraphService }

constructor TGraphService.Create(aDatabase: THarnessDatabase;
  aRegistry: TNodeRegistry);
var
  runs: TInt64DynArray;
  i: PtrInt;
begin
  inherited Create;
  fLock.Init;
  fDatabase := aDatabase;
  fRegistry := aRegistry;
  fRunner := TGraphRunner.Create(aRegistry);
  if aRegistry.Find('approval') = nil then
    aRegistry.Register(TApprovalNode.Create);
  // a run left as running belongs to a process which ended
  runs := fDatabase.Graphs.RunningRuns;
  for i := 0 to high(runs) do
    if OnlyWaited(runs[i]) then
      AddInt64(fWaited, runs[i]);
  fDatabase.Graphs.CloseRuns;
end;

destructor TGraphService.Destroy;
var
  i: PtrInt;
begin
  fLock.Lock;
  fClosing := true;
  fLock.UnLock;
  for i := 0 to high(fJobs) do
    TGraphJob(fJobs[i]).Cancel.Cancel;
  // no run is freed while another one is still executed
  for i := 0 to high(fJobs) do
    TGraphJob(fJobs[i]).Join;
  // only now: the threads read it
  fOnWake := nil;
  for i := 0 to high(fJobs) do
    fJobs[i].Free;
  fJobs := nil;
  fRunner.Free;
  fConsents.Free;
  fLock.Done;
  inherited Destroy;
end;

function TGraphService.OnlyWaited(aRun: Int64): boolean;
var
  rec: TOrmGraphRun;
  graph: TGraphDef;
  nodes: PDocVariantData;
  i, n: PtrInt;
begin
  result := false;
  rec := TOrmGraphRun.Create;
  graph := TGraphDef.Create;
  try
    if not fDatabase.Graphs.LoadRun(aRun, rec) then
      exit;
    try
      graph.FromJson(rec.Definition);
    except
      exit;
    end;
    nodes := _Safe(rec.Nodes);
    for i := 0 to nodes^.Count - 1 do
      if _Safe(nodes^.Values[i])^.U['state'] = 'running' then
      begin
        n := graph.IndexOf(nodes^.Names[i]);
        // anything else did something which is not known
        if (n < 0) or
           (FindPropName(WAITING_KINDS, graph.Nodes[n].Kind) < 0) then
        begin
          result := false;
          exit;
        end;
        result := true;
      end;
  finally
    graph.Free;
    rec.Free;
  end;
end;

function TGraphService.Recover: integer;
var
  runs: TInt64DynArray;
  input: variant;
  i: PtrInt;
begin
  result := 0;
  fLock.Lock;
  runs := fWaited;
  fWaited := nil;
  fLock.UnLock;
  for i := 0 to high(runs) do
    try
      Start('', input, runs[i]);
      inc(result);
    except
      // its graph was removed, or is not valid any more: it stays interrupted
    end;
end;

function TGraphService.GetConcurrency: integer;begin
  result := fRunner.Concurrency;
end;

procedure TGraphService.SetConcurrency(aValue: integer);
begin
  fRunner.Concurrency := aValue;
end;

function TGraphService.Active: TInt64DynArray;
var
  i: PtrInt;
begin
  result := nil;
  fLock.Lock;
  try
    for i := 0 to high(fJobs) do
      if not TGraphJob(fJobs[i]).Finished then
        AddInt64(result, TGraphJob(fJobs[i]).Run);
  finally
    fLock.UnLock;
  end;
end;

procedure TGraphService.UseVault(aVault: TStoredSecrets);
begin
  fRunner.Secrets := aVault;
  fVault := aVault;
end;

function TGraphService.CanStoreSecrets: boolean;
begin
  result := fVault <> nil;
end;

function TGraphService.SecretNames: TRawUtf8DynArray;
begin
  result := nil;
  if fVault <> nil then
    result := fVault.Names;
end;

procedure TGraphService.SetSecret(const aName: RawUtf8;
  const aValue: SpiUtf8);
begin
  SetSecretFor(aName, aValue, '');
end;

procedure TGraphService.SetSecretFor(const aName: RawUtf8;
  const aValue: SpiUtf8; const aHosts: RawUtf8);
begin
  if fVault = nil then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  fVault.Put(aName, aValue, aHosts);
end;

function TGraphService.TriggerStates(const aGraph: RawUtf8): variant;
var
  ask: TOnTriggerStates;
begin
  ask := fOnTriggerStates;
  if Assigned(ask) then
    result := ask(aGraph)
  else
    TDocVariantData(result).InitFast(dvArray);
end;

function TGraphService.FieldChoices(const aKind, aField: RawUtf8;
  const aParams: variant): variant;
var
  kind: INodeKind;
  choices: IFieldChoices;
  store: ICredentialStore;
begin
  kind := fRegistry.Find(aKind);
  if (kind = nil) or
     not Supports(kind, IFieldChoices, choices) then
    EGraph.RaiseUtf8('The kind [%] has nothing to offer for [%]',
      [aKind, aField]);
  store := nil;
  if fVault <> nil then
    store := fVault;
  result := choices.Choices(aField, aParams, store);
end;

function TGraphService.SecretHosts(const aName: RawUtf8): RawUtf8;
begin
  result := '';
  if fVault <> nil then
    result := fVault.Hosts(aName);
end;

function TGraphService.Credentials: variant;
begin
  if fVault <> nil then
    result := fVault.Credentials
  else
    TDocVariantData(result).InitFast(dvArray);
end;

procedure TGraphService.SetCredential(const aName: RawUtf8;
  const aFields: SpiUtf8; const aHosts: RawUtf8);
begin
  if fVault = nil then
    EGraph.RaiseU('No credential can be stored: this process has no key ' +
      'for them');
  fVault.PutCredential(aName, aFields, aHosts);
end;

function TGraphService.RemoveCredential(const aName: RawUtf8): boolean;
begin
  result := (fVault <> nil) and
            fVault.RemoveCredential(aName);
end;

procedure TGraphService.SetHttp(const aValue: IHttpPort);
begin
  fHttp := aValue;
end;

function TGraphService.Consents: TConsents;
begin
  // made when first asked: the vault and the port are both set by then
  fLock.Lock;
  try
    if (fConsents = nil) and
       (fVault <> nil) and
       (fHttp <> nil) then
    begin
      fConsents := TConsents.Create(fVault, fHttp);
      if fConsentLifeMs > 0 then
        fConsents.LifeMs := fConsentLifeMs;
    end;
    result := fConsents;
  finally
    fLock.UnLock;
  end;
  if result = nil then
    EGraph.RaiseU('No consent can be asked here: this process stores no ' +
      'credential, or calls no server');
end;

procedure TGraphService.SetConsentLifeMs(aValue: Int64);
begin
  fConsentLifeMs := aValue;
  if fConsents <> nil then
    fConsents.LifeMs := aValue;
end;

function TGraphService.ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
begin
  result := Consents.Start(aName, aRedirect);
end;

function TGraphService.ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
begin
  result := Consents.Finish(aState, aCode);
end;

function TGraphService.RemoveSecret(const aName: RawUtf8): boolean;
begin
  result := (fVault <> nil) and
            fVault.Remove(aName);
end;

function TGraphService.GetSecrets: ISecretStore;
begin
  result := fRunner.Secrets;
end;

procedure TGraphService.SetSecrets(const aValue: ISecretStore);
begin
  fVault := nil;
  fRunner.Secrets := aValue;
end;

function TGraphService.GetAttempts: integer;
begin
  result := fRunner.Attempts;
end;

procedure TGraphService.SetAttempts(aValue: integer);
begin
  fRunner.Attempts := aValue;
end;

function TGraphService.FindJob(aRun: Int64): TObject;
var
  i: PtrInt;
begin
  // the most recent execution of this run
  for i := high(fJobs) downto 0 do
    if TGraphJob(fJobs[i]).Run = aRun then
    begin
      result := fJobs[i];
      exit;
    end;
  result := nil;
end;

procedure TGraphService.Trim;
var
  i, n, finished: PtrInt;
begin
  finished := 0;
  for i := 0 to high(fJobs) do
    if TGraphJob(fJobs[i]).Finished then
      inc(finished);
  if finished <= KEPT_JOBS then
    exit;
  // the oldest ones are first
  n := 0;
  for i := 0 to high(fJobs) do
    // never a run whose thread may still ask for the lock held here
    if TGraphJob(fJobs[i]).Ended and
       TGraphJob(fJobs[i]).Thread.Finished and
       (TGraphJob(fJobs[i]).Pins = 0) and
       (finished > KEPT_JOBS) then
    begin
      fJobs[i].Free;
      dec(finished);
    end
    else
    begin
      fJobs[n] := fJobs[i];
      inc(n);
    end;
  SetLength(fJobs, n);
end;

procedure TGraphService.AgentEvent(const aEvent: TAgentEvent);
var
  owner: TObject;
  id, txt: RawUtf8;
begin
  // an agent works in the thread of its node: this run is alive
  // - in a graph which is called, its owner tells the run which called it
  if not CurrentGraphNode(owner, id) or
     not (owner is TGraphOwner) then
    exit;
  txt := aEvent.Text;
  Utf8TruncateToLength(txt, 2000);
  TGraphOwner(owner).AgentDoes(id, AGENT_TXT[aEvent.Kind], aEvent.Tool, txt);
end;

procedure TGraphJob.AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8);
begin
  Push(_ObjFast([
    'kind', 'agent',
    'id', aNode,
    'what', aWhat,
    'tool', aTool,
    'text', aText]));
end;

function TGraphService.WaitFor(aRun: Int64; aTimeoutMs: cardinal): boolean;
var
  job: TGraphJob;
  stop: Int64;
begin
  stop := GetTickCount64 + aTimeoutMs;
  repeat
    fLock.Lock;
    try
      job := TGraphJob(FindJob(aRun));
      // once its last event was given to whoever listens
      result := (job = nil) or
                job.Ended;
    finally
      fLock.UnLock;
    end;
    if result or
       (GetTickCount64 >= stop) then
      exit;
    SleepHiRes(5);
  until false;
end;

function TGraphService.Catalog: variant;
begin
  result := ToVariant(fRegistry.Catalog);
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

function TGraphService.IsActive(const aName: RawUtf8): boolean;
var
  graphs: TOrmGraphObjArray;
  i: PtrInt;
begin
  result := false;
  graphs := fDatabase.Graphs.Graphs({activeonly=}true);
  try
    for i := 0 to high(graphs) do
      if graphs[i].Name = aName then
        result := true;
  finally
    ObjArrayClear(graphs);
  end;
end;

procedure TGraphService.Save(const aName: RawUtf8; const aGraph: variant);
var
  g: TGraphDef;
  json, published: RawUtf8;
begin
  if TrimU(aName) = '' then
    EGraph.RaiseU('A graph needs a name');
  if PosExChar('/', aName) > 0 then
    EGraph.RaiseUtf8('[%] should not contain a slash', [aName]);
  g := TGraphDef.Create;
  try
    g.FromVariant(aGraph);
    json := g.ToJson;
    if IsActive(aName) then
    begin
      // its triggers go on with what was published
      if fDatabase.Graphs.LoadGraph(aName, published) and
         (published = json) then
        json := '';
      fDatabase.Graphs.SaveDraft(aName, json);
    end
    else
      fDatabase.Graphs.SaveGraph(aName, json);
  finally
    g.Free;
  end;
end;

function TGraphService.Load(const aName: RawUtf8): variant;
var
  json: RawUtf8;
begin
  // what is being written of it, if it is not what it executes
  if fDatabase.Graphs.LoadDraft(aName, json) or
     fDatabase.Graphs.LoadGraph(aName, json) then
    result := _JsonFast(json)
  else
    SetVariantNull(result);
end;

function TGraphService.Names: TRawUtf8DynArray;
begin
  result := fDatabase.Graphs.GraphNames;
end;

function TGraphService.Remove(const aName: RawUtf8): boolean;
begin
  result := fDatabase.Graphs.DeleteGraph(aName);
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

function TGraphService.GraphOf(aRun: Int64): RawUtf8;
var
  rec: TOrmGraphRun;
begin
  result := '';
  rec := TOrmGraphRun.Create;
  try
    if fDatabase.Graphs.LoadRun(aRun, rec) then
      result := rec.Graph;
  finally
    rec.Free;
  end;
end;
procedure TGraphService.Activate(const aName: RawUtf8; aActive: boolean);
var
  draft: RawUtf8;
begin
  if not fDatabase.Graphs.SetActive(aName, aActive) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
  // what came while it was not active is not new
  fDatabase.Graphs.DeleteTriggerStates(aName);
  // nothing starts it any more: what was written of it is what it is
  if not aActive and
     fDatabase.Graphs.LoadDraft(aName, draft) then
    fDatabase.Graphs.SaveGraph(aName, draft);
end;

procedure TGraphService.Publish(const aName: RawUtf8);
var
  draft: RawUtf8;
  g: TGraphDef;
  errors: TRawUtf8DynArray;
begin
  if not fDatabase.Graphs.LoadDraft(aName, draft) then
    EGraph.RaiseUtf8('[%] has nothing to publish', [aName]);
  g := TGraphDef.Create;
  try
    g.FromJson(draft);
    errors := ValidateGraph(g, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
  finally
    g.Free;
  end;
  fDatabase.Graphs.SaveGraph(aName, draft);
end;

procedure TGraphService.Discard(const aName: RawUtf8);
begin
  if not fDatabase.Graphs.SaveDraft(aName, '') then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
end;

function TGraphService.StartDraft(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  result := Launch(aName, aInput, aRun, '', {draft=}true);
end;

function TGraphService.Prune(aKeep: integer): integer;
var
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := 0;
  // from the runs, not from the graphs: a removed graph has runs too
  names := fDatabase.Graphs.RunGraphs;
  for i := 0 to high(names) do
    inc(result, fDatabase.Graphs.PruneRuns(names[i], aKeep));
end;

function TGraphService.Start(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  result := Launch(aName, aInput, aRun, '', {draft=}false);
end;

function TGraphService.StartUpTo(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8): Int64;
begin
  // only who writes a graph asks for this
  result := Launch(aName, aInput, aRun, aNode, {draft=}true);
end;

function TGraphService.Launch(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8; aDraft: boolean): Int64;
var
  job, previous: TGraphJob;
  rec: TOrmGraphRun;
  json, name: RawUtf8;
  errors: TRawUtf8DynArray;
begin
  if fClosing then
    EGraph.RaiseUtf8('% is closing', [self]);
  job := TGraphJob.Create;
  rec := TOrmGraphRun.Create;
  try
    name := aName;
    if aRun <> 0 then
    begin
      if not fDatabase.Graphs.LoadRun(aRun, rec) then
        EGraph.RaiseUtf8('Unknown run %', [aRun]);
      if name = '' then
        name := rec.Graph
      else if name <> rec.Graph then
        EGraph.RaiseUtf8('Run % is a run of [%]', [aRun, rec.Graph]);
    end;
    if not (aDraft and
            fDatabase.Graphs.LoadDraft(name, json)) and
       not fDatabase.Graphs.LoadGraph(name, json) then
      EGraph.RaiseUtf8('Unknown graph [%]', [name]);
    job.Graph := TGraphDef.Create;
    job.Graph.FromJson(json);
    errors := ValidateGraph(job.Graph, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
    if (aNode <> '') and
       (job.Graph.IndexOf(aNode) < 0) then
      EGraph.RaiseUtf8('Unknown node [%]', [aNode]);
    job.Target := aNode;
    fLock.Lock;
    try
      if fClosing then
        EGraph.RaiseUtf8('% is closing', [self]);
      if aRun <> 0 then
      begin
        previous := TGraphJob(FindJob(aRun));
        if (previous <> nil) and
           not previous.Finished then
          EGraph.RaiseUtf8('Run % is still running', [aRun]);
      end;
      rec.Graph := name;
      rec.State := grRunning;
      rec.Error := '';
      if (aRun = 0) or
         not VarIsEmptyOrNull(aInput) then
        rec.Input := aInput;
      if aRun = 0 then
        rec.StartedAt := UnixMSTimeUtc;
      rec.EndedAt := 0;
      // an execution is explained by the graph it executed
      rec.Definition := json;
      // up to a node: what is known of the other nodes is kept
      if (aNode = '') or
         not _Safe(rec.Nodes)^.IsObject then
        rec.Nodes := _ObjFast([])
      else
        job.Nodes := DetachedCopy(rec.Nodes);
      rec.Execution := rec.Execution + 1;
      job.First := rec.Seq;
      fDatabase.Graphs.SaveRun(rec);
      job.Service := self;
      job.Run := rec.IDValue;
      job.Name := name;
      job.Input := rec.Input;
      job.Cancel := TCancelToken.Create;
      Trim;
      job.Thread := TGraphThread.Create({suspended=}true);
      job.Thread.fJob := job;
      SetLength(fJobs, length(fJobs) + 1);
      fJobs[high(fJobs)] := job;
      result := job.Run;
      job := nil; // owned by fJobs
      TGraphJob(fJobs[high(fJobs)]).Thread.Start;
    finally
      fLock.UnLock;
    end;
  finally
    rec.Free;
    job.Free;
  end;
end;

procedure TGraphService.Decide(aRun: Int64; const aNode: RawUtf8;
  aApproved: boolean; const aNote: RawUtf8);
var
  job: TGraphJob;
  i: PtrInt;
  found: boolean;
begin
  found := false;
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if job <> nil then
    begin
      job.Lock.Lock;
      try
        for i := 0 to high(job.Asks) do
          if (job.Asks[i].Node = aNode) and
             not job.Asks[i].Decided then
          begin
            job.Asks[i].Approved := aApproved;
            job.Asks[i].Note := aNote;
            job.Asks[i].Decided := true;
            found := true;
          end;
      finally
        job.Lock.UnLock;
      end;
    end;
  finally
    fLock.UnLock;
  end;
  if not found then
    EGraph.RaiseUtf8('Node [%] of run % asked nothing', [aNode, aRun]);
end;

procedure TGraphService.Stop(aRun: Int64);
var
  job: TGraphJob;
begin
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if (job = nil) or
       job.Finished then
      exit;
    job.Cancel.Cancel;
    // not freed until its event is queued
    inc(job.Pins);
  finally
    fLock.UnLock;
  end;
  try
    job.PushState('stopping', '', false, {unlessclosed=}true);
  finally
    fLock.Lock;
    dec(job.Pins);
    fLock.UnLock;
  end;
end;

function TGraphService.Events(aRun: Int64; aAfter: integer): variant;
var
  job: TGraphJob;
  rec: TOrmGraphRun;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if job <> nil then
    begin
      job.Lock.Lock;
      try
        if aAfter < 0 then
          aAfter := 0;
        // the events of the previous executions are not kept
        if aAfter < job.First then
        begin
          TDocVariantData(result).AddItem(_ObjFast([
            'kind', 'lost',
            'seq', job.First]));
          aAfter := job.First;
        end;
        for i := aAfter - job.First to job.Count - 1 do
          TDocVariantData(result).AddItem(job.Events[i]);
      finally
        job.Lock.UnLock;
      end;
      exit;
    end;
  finally
    fLock.UnLock;
  end;
  // not in memory any more: its state is to be read with Run()
  rec := TOrmGraphRun.Create;
  try
    if fDatabase.Graphs.LoadRun(aRun, rec) and
       (aAfter < rec.Seq) then
      TDocVariantData(result).AddItem(_ObjFast([
        'kind', 'lost',
        'seq', rec.Seq]));
  finally
    rec.Free;
  end;
end;

function RunToVariant(aRun: TOrmGraphRun): variant;
begin
  result := _ObjFast([
    'id', aRun.IDValue,
    'graph', aRun.Graph,
    'state', ToText(aRun.State),
    'error', aRun.Error,
    'usd', aRun.Usd,
    'input', aRun.Input,
    'startedAt', aRun.StartedAt,
    'endedAt', aRun.EndedAt]);
end;

function TGraphService.Run(aRun: Int64): variant;
var
  rec: TOrmGraphRun;
  nodes: PDocVariantData;
  list, item: variant;
  job: TGraphJob;
  i: PtrInt;
begin
  SetVariantNull(result);
  // what its last nodes did may not be stored yet
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if (job <> nil) and
       job.Unstored and
       not job.Finished then
      inc(job.Pins)
    else
      job := nil;
  finally
    fLock.UnLock;
  end;
  if job <> nil then
    try
      job.Persist;
    finally
      fLock.Lock;
      dec(job.Pins);
      fLock.UnLock;
    end;
  rec := TOrmGraphRun.Create;
  try
    if not fDatabase.Graphs.LoadRun(aRun, rec) then
      exit;
    result := RunToVariant(rec);
    TDocVariantData(result).AddValue('execution', rec.Execution);
    // Events() of this run are numbered up to this one
    TDocVariantData(result).AddValue('seq', rec.Seq);
    TDocVariantData(result).AddValue('definition',
      _Json(rec.Definition, JSON_FAST_FLOAT));
    TDocVariantData(list).InitFast(dvArray);
    nodes := _Safe(rec.Nodes);
    for i := 0 to nodes^.Count - 1 do
    begin
      item := DetachedCopy(nodes^.Values[i]);
      // its process ended before this node
      if (rec.State <> grRunning) and
         (_Safe(item)^.U['state'] = 'running') then
      begin
        _Safe(item)^.U['state'] := 'failed';
        _Safe(item)^.U['error'] := 'interrupted';
      end;
      TDocVariantData(list).AddItem(item);
      VarClear(item);
    end;
    TDocVariantData(result).AddValue('nodes', list);
    // what waits for an answer, if the run is executed by this process
    VarClear(list);
    TDocVariantData(list).InitFast(dvArray);
    fLock.Lock;
    try
      job := TGraphJob(FindJob(aRun));
      if job <> nil then
      begin
        job.Lock.Lock;
        try
          for i := 0 to high(job.Asks) do
            if not job.Asks[i].Decided then
              TDocVariantData(list).AddItem(_ObjFast([
                'id', job.Asks[i].Node,
                'message', job.Asks[i].Message]));
        finally
          job.Lock.UnLock;
        end;
      end;
    finally
      fLock.UnLock;
    end;
    TDocVariantData(result).AddValue('approvals', list);
  finally
    rec.Free;
  end;
end;

function TGraphService.Runs(const aName: RawUtf8; aLimit: integer): variant;
var
  runs: TOrmGraphRunObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  runs := fDatabase.Graphs.Runs(aName, aLimit);
  try
    for i := 0 to high(runs) do
      TDocVariantData(result).AddItem(RunToVariant(runs[i]));
  finally
    ObjArrayClear(runs);
  end;
end;

end.
