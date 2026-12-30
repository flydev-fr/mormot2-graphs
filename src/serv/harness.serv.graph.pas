/// IGraphService in the current process
// - part of the harness2-pascal project
unit harness.serv.graph;

{
  *****************************************************************************

    TGraphService stores the graphs, starts their runs and says what they do.

    A run is executed in a background thread: see harness.serv.graph.job. Its
    progress is read by Events, with the sequence number of the last event
    already received.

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
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.session,
  harness.app.graph,
  harness.app.graph.version,
  harness.app.graph.guard,
  harness.app.secrets,
  harness.infra.store.orm,
  harness.serv.graph.api,
  harness.serv.graph.job;

type
  /// who knows what the triggers of a graph say of themselves
  TOnTriggerStates = function(const aGraph: RawUtf8): variant of object;

  /// what starts a run: a user or a trigger, or the failure of a graph which
  // was approved, or was not
  TGraphCaller = (
    gcUser,
    gcApproved,
    gcToApprove);

  /// IGraphService in the current process
  TGraphService = class(TGraphJobHost, IGraphService)
  protected
    fRegistry: TNodeRegistry;
    fJobs: array of TObject;
    fClosing: boolean;
    fVault: TStoredSecrets;
    fOnTriggerStates: TOnTriggerStates;
    fWaited: TInt64DynArray;
    fHttp: IHttpPort;
    fConsents: TConsents;
    fConsentLifeMs: Int64;
    fWriter: TGraphWriter;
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

    function Launch(const aName: RawUtf8; const aInput: variant; aRun: Int64;
      const aNode: RawUtf8; aDraft: boolean;
      aCaller: TGraphCaller = gcUser): Int64;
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
    /// the last runs of all the graphs which a user of a server sees
    function RunsFor(const aUser: RawUtf8; aLimit: integer): variant;
    /// where the graphs are stored
    property Database: THarnessDatabase
      read fDatabase;
    /// changes the stored graphs, for who knows the user of the change: the
    // methods below have none
    property Writer: TGraphWriter
      read fWriter;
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
    function StartDraft(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function StartHandler(const aName: RawUtf8; const aInput: variant;
      aToApprove: boolean): Int64; override;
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


implementation

const
  /// finished runs kept in memory for Events()
  KEPT_JOBS = 20;
  AGENT_TXT: array[TAgentEventKind] of RawUtf8 = (
    'start', 'answer', 'tool call', 'tool result', 'retry', 'stop');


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
  fWriter := TGraphWriter.Create(aDatabase.Graphs, aDatabase.Versions,
    aRegistry);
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
  fWriter.Free;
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

function TGraphService.GetConcurrency: integer;
begin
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
begin
  fWriter.Activate(aName, aActive, GraphBy(''));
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

function TGraphService.StartHandler(const aName: RawUtf8;
  const aInput: variant; aToApprove: boolean): Int64;
const
  CALLER: array[boolean] of TGraphCaller = (
    gcApproved, gcToApprove);
begin
  result := Launch(aName, aInput, 0, '', {draft=}false, CALLER[aToApprove]);
end;

function TGraphService.StartUpTo(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8): Int64;
begin
  // only who writes a graph asks for this
  result := Launch(aName, aInput, aRun, aNode, {draft=}true);
end;

function TGraphService.Launch(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8; aDraft: boolean;
  aCaller: TGraphCaller): Int64;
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
    if not fDatabase.Graphs.LoadExecuted(name, aDraft, json,
         job.ToApprove) then
      EGraph.RaiseUtf8('Unknown graph [%]', [name]);
    job.Graph := TGraphDef.Create;
    job.Graph.FromJson(json);
    errors := ValidateGraph(job.Graph, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
    if (aNode <> '') and
       (job.Graph.IndexOf(aNode) < 0) then
      EGraph.RaiseUtf8('Unknown node [%]', [aNode]);
    // what an agent wrote does nothing which matters before a user read it,
    // whoever starts it
    if aCaller <> gcUser then
      CheckCalled(aCaller = gcToApprove, job.ToApprove, name, job.Graph,
        fRegistry, fDatabase.Graphs);
    if aCaller = gcToApprove then
      job.ToApprove := true
    else if job.ToApprove then
      CheckExecuted(name, job.Graph, fRegistry, fDatabase.Graphs);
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
      job.Thread.Job := job;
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

// aRuns is freed here
function RunsToVariant(var aRuns: TOrmGraphRunObjArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  try
    for i := 0 to high(aRuns) do
      TDocVariantData(result).AddItem(RunToVariant(aRuns[i]));
  finally
    ObjArrayClear(aRuns);
  end;
end;

function TGraphService.Runs(const aName: RawUtf8; aLimit: integer): variant;
var
  runs: TOrmGraphRunObjArray;
begin
  runs := fDatabase.Graphs.Runs(aName, aLimit);
  result := RunsToVariant(runs);
end;

function TGraphService.RunsFor(const aUser: RawUtf8;
  aLimit: integer): variant;
var
  runs: TOrmGraphRunObjArray;
begin
  runs := fDatabase.Graphs.RunsFor(aUser, aLimit);
  result := RunsToVariant(runs);
end;

end.
