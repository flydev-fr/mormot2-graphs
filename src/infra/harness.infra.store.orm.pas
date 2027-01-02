/// SQLite3 persistence via the mORMot ORM
// - part of the mormot2-graphs project
unit harness.infra.store.orm;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.buffers,
  mormot.crypt.core,
  mormot.db.core,
  mormot.orm.core,
  mormot.rest.sqlite3,
  mormot.db.raw.sqlite3,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.agent.version,
  harness.dom.swarm.version,
  harness.dom.flow,
  harness.dom.graph.store,
  harness.dom.graph.version,
  harness.dom.client,
  harness.dom.conversation,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.infra.store.version,
  harness.infra.store.conversation,
  harness.infra.store.client;

type
  /// ITreeRepository over any IRestOrm storage
  TTreeRepositoryOrm = class(TInterfacedObject, ITreeRepository)
  protected
    fOrm: IRestOrm;
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    // ITreeRepository methods
    function SaveBlob(const aContent: RawByteString): RawUtf8;
    function LoadBlob(const aHash: RawUtf8; out aContent: RawByteString): boolean;
    function SaveTree(aTree: TFileTree): RawUtf8;
    function LoadTree(const aHash: RawUtf8; aTree: TFileTree): boolean;
    function BlobCount: Int64;
  end;

  /// ISessionRepository over any IRestOrm storage
  TSessionRepositoryOrm = class(TInterfacedObject, ISessionRepository)
  protected
    fOrm: IRestOrm;
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    // ISessionRepository methods
    function Save(aSession: TOrmAgentSession): TID;
    function Load(aID: TID): TOrmAgentSession;
    function ChildrenOf(aID: TID): TIDDynArray;
  end;

  /// IFlowRepository over any IRestOrm storage
  TFlowRepositoryOrm = class(TInterfacedObject, IFlowRepository)
  protected
    fOrm: IRestOrm;
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    // IFlowRepository methods
    function Open(const aName: RawUtf8): TID;
    procedure Save(aStep: TOrmFlowStep);
    function FindCompleted(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aStep: TOrmFlowStep): boolean;
    function InterruptedSince(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aBefore: TID): Int64;
    function Steps(aFlow: TID): TOrmFlowStepObjArray;
    function Spent(aFlow: TID): double;
  end;

  /// IGraphRepository over any IRestOrm storage
  TGraphRepositoryOrm = class(TInterfacedObject, IGraphRepository)
  protected
    fOrm: IRestOrm;
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    // IGraphRepository methods
    procedure SaveGraph(const aName, aDefinition: RawUtf8);
    function LoadGraph(const aName: RawUtf8; out aDefinition: RawUtf8): boolean;
    function LoadDraft(const aName: RawUtf8; out aDraft: RawUtf8): boolean;
    function LoadExecuted(const aName: RawUtf8; aDraft: boolean;
      out aDefinition: RawUtf8; out aToApprove: boolean;
      aRunByAgents: PBoolean = nil; aAccess: PGraphAccess = nil): boolean;
    function DeleteGraph(const aName: RawUtf8): boolean;
    function GraphNames: TRawUtf8DynArray;
    procedure SaveRun(aRun: TOrmGraphRun);
    function LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
    function Runs(const aGraph: RawUtf8; aLimit: integer): TOrmGraphRunObjArray;
    function RunsFor(const aUser: RawUtf8;
      aLimit: integer; const aGraph: RawUtf8 = '';
      aAdmin: boolean = false): TOrmGraphRunObjArray;
    function RunningRuns: TInt64DynArray;
    procedure CloseRuns;
    function Graphs(aActiveOnly: boolean): TOrmGraphObjArray;
    function GraphOwner(const aName: RawUtf8; out aOwner: RawUtf8;
      out aShared: boolean): boolean;
    function SetGraphOwner(const aName, aOwner: RawUtf8;
      aShared: boolean): boolean;
    function SetGraphRunByAgents(const aName: RawUtf8;
      aAllowed: boolean): boolean;
    function PruneRuns(const aGraph: RawUtf8; aKeep: integer): integer;
    function RunGraphs: TRawUtf8DynArray;
    procedure SaveSecret(const aName: RawUtf8; const aValue: RawByteString);
    function LoadSecret(const aName: RawUtf8; out aValue: RawByteString): boolean;
    function DeleteSecret(const aName: RawUtf8): boolean;
    procedure SaveSecrets(const aNames: TRawUtf8DynArray;
      const aValues: TRawByteStringDynArray);
    function SecretNames: TRawUtf8DynArray;
    procedure SaveTriggerState(const aKey, aState: RawUtf8);
    function LoadTriggerState(const aKey: RawUtf8; out aState: RawUtf8): boolean;
  end;

  /// what is stored with its versions, by the user it belongs to
  // - one per database and per kind: its lock is the one of every writer
  TOwnedVersionsOrm = class(TInterfacedObject)
  protected
    fOrm: IRestOrm;
    // one change at a time: what is read before it is still there when it is
    // stored
    fLock: TOSLock;
    /// what the messages of Send name: 'agent' or 'swarm'
    fWhat: RawUtf8;
    procedure Send(aBatch: TRestBatch; const aName: RawUtf8);
  public
    constructor Create(const aOrm: IRestOrm); reintroduce; virtual;
    destructor Destroy; override;
    /// nobody else changes what is stored here until Leave
    procedure Enter;
    procedure Leave;
  end;

  /// IAgentVersions over any IRestOrm storage
  TAgentVersionsOrm = class(TOwnedVersionsOrm, IAgentVersions)
  public
    constructor Create(const aOrm: IRestOrm); override;
    // IAgentVersions methods
    function Current(const aOwner, aName: RawUtf8; aAgent: TOrmAgent): boolean;
    function Load(const aOwner, aName: RawUtf8; aNumber: integer;
      aVersion: TOrmAgentVersion): boolean;
    function Agents(const aOwner: RawUtf8): TOrmAgentObjArray;
    function Versions(const aOwner, aName: RawUtf8): TOrmAgentVersionObjArray;
    procedure Store(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
    procedure Approve(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
    procedure Publish(aAgent: TOrmAgent; aVersion: TOrmAgentVersion);
  end;

  /// ISwarmVersions over any IRestOrm storage
  TSwarmVersionsOrm = class(TOwnedVersionsOrm, ISwarmVersions)
  public
    constructor Create(const aOrm: IRestOrm); override;
    // ISwarmVersions methods
    function Current(const aOwner, aName: RawUtf8; aSwarm: TOrmSwarm): boolean;
    function Load(const aOwner, aName: RawUtf8; aNumber: integer;
      aVersion: TOrmSwarmVersion): boolean;
    function Swarms(const aOwner: RawUtf8): TOrmSwarmObjArray;
    procedure Store(aSwarm: TOrmSwarm; aVersion: TOrmSwarmVersion);
    procedure Publish(aSwarm: TOrmSwarm; aVersion: TOrmSwarmVersion);
  end;

  /// IImprovementStore over any IRestOrm storage
  // - one per database: its lock is the one of every reader and writer
  TImprovementStoreOrm = class(TInterfacedObject, IImprovementStore)
  protected
    fOrm: IRestOrm;
    // one operation at a time: what UpdateCampaign reads before it writes is
    // still there when it is stored
    fLock: TOSLock;
    /// what is stored of a document: an object, with no id
    procedure SetData(aRow: TOrmImprovement; const aData: variant;
      const aWhat: RawUtf8);
    /// what is given of a row: its document after its id
    function Given(aRow: TOrmImprovement): variant;
    /// the row of this user, or EGraph - to be called within the lock
    procedure Need(aRow: TOrmImprovement; const aUser: RawUtf8; aId: Int64;
      const aWhat: RawUtf8);
    function Add(aTable: TOrmImprovementClass; const aUser: RawUtf8;
      const aData: variant; const aWhat: RawUtf8): Int64;
    function Load(aTable: TOrmImprovementClass; const aUser: RawUtf8;
      aId: Int64; const aWhat: RawUtf8): variant;
    function List(aTable: TOrmImprovementClass; const aUser: RawUtf8): variant;
    procedure Remove(aTable: TOrmImprovementClass; const aUser: RawUtf8;
      aId: Int64; const aWhat: RawUtf8);
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    destructor Destroy; override;
    // IImprovementStore methods
    function AddCase(const aUser: RawUtf8; const aData: variant): Int64;
    function LoadCase(const aUser: RawUtf8; aId: Int64): variant;
    function Cases(const aUser: RawUtf8): variant;
    function AddCampaign(const aUser: RawUtf8; const aData: variant): Int64;
    function LoadCampaign(const aUser: RawUtf8; aId: Int64): variant;
    function Campaigns(const aUser: RawUtf8): variant;
    procedure UpdateCampaign(const aUser: RawUtf8; aId: Int64;
      const aData: variant);
    procedure DeleteCase(const aUser: RawUtf8; aId: Int64);
    procedure DeleteCampaign(const aUser: RawUtf8; aId: Int64);
  end;

  /// owns the SQLite3 database, and publishes its repositories
  THarnessDatabase = class(TSynPersistent)
  protected
    fRest: TRestServerDB;
    fOrm: IRestOrm;
    fTrees: ITreeRepository;
    fSessions: ISessionRepository;
    fFlows: IFlowRepository;
    fGraphs: IGraphRepository;
    fVersions: IGraphVersions;
    fClients: IGraphClients;
    fAgentVersions: IAgentVersions;
    fSwarmVersions: ISwarmVersions;
    fConversations: IConversationStore;
    fImprovements: IImprovementStore;
  public
    /// open or create a database file - '' would stay in memory
    constructor Create(const aFileName: TFileName); reintroduce;
    destructor Destroy; override;
    /// low-level access to the storage
    property Orm: IRestOrm
      read fOrm;
    /// the file contents and trees
    property Trees: ITreeRepository
      read fTrees;
    /// the agent sessions
    property Sessions: ISessionRepository
      read fSessions;
    /// the workflows journal
    property Flows: IFlowRepository
      read fFlows;
    /// the graphs and their executions
    property Graphs: IGraphRepository
      read fGraphs;
    /// the graphs, each change with its version
    property Versions: IGraphVersions
      read fVersions;
    /// the agents which the users of a server connected
    property Clients: IGraphClients
      read fClients;
    /// the agents of the users, each change with its version
    property AgentVersions: IAgentVersions
      read fAgentVersions;
    /// the swarms of the users, each change with its version
    property SwarmVersions: ISwarmVersions
      read fSwarmVersions;
    /// the conversations of the users, each with its items
    property Conversations: IConversationStore
      read fConversations;
    /// the cases and the campaigns of the users, for a better agent
    property Improvements: IImprovementStore
      read fImprovements;
  end;


implementation


{ TTreeRepositoryOrm }

constructor TTreeRepositoryOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fOrm := aOrm;
end;

function TTreeRepositoryOrm.SaveBlob(const aContent: RawByteString): RawUtf8;
var
  rec: TOrmFileBlob;
begin
  result := Sha256(aContent);
  if fOrm.OneFieldValue(TOrmFileBlob, 'ID', 'Hash=?', [], [result]) <> '' then
    exit;
  rec := TOrmFileBlob.Create;
  try
    rec.Hash := result;
    rec.Size := length(aContent);
    rec.Content := aContent;
    // a single INSERT with its blob: no row may exist without its content
    if (fOrm.AddWithBlobs(rec) = 0) and
       // another thread may just have stored the same content
       (fOrm.OneFieldValue(TOrmFileBlob, 'ID', 'Hash=?', [], [result]) = '') then
      EHarnessStore.RaiseUtf8('%.SaveBlob failed for %', [self, result]);
  finally
    rec.Free;
  end;
end;

function TTreeRepositoryOrm.LoadBlob(const aHash: RawUtf8;
  out aContent: RawByteString): boolean;
var
  id: Int64;
  blob: RawBlob;
begin
  result := false;
  if not fOrm.OneFieldValue(TOrmFileBlob, 'ID', 'Hash=?', [], [aHash], id) then
    exit;
  if not fOrm.RetrieveBlob(TOrmFileBlob, id, 'Content', blob) or
     (Sha256(blob) <> aHash) then
    EHarnessStore.RaiseUtf8('%.LoadBlob: corrupted content %', [self, aHash]);
  aContent := blob;
  result := true;
end;

function TTreeRepositoryOrm.SaveTree(aTree: TFileTree): RawUtf8;
var
  rec: TOrmTreeManifest;
  files: RawUtf8;
  i: PtrInt;
begin
  files := '';
  // contents first: an interrupted save never leaves an incomplete tree
  for i := 0 to aTree.Count - 1 do
    Append(files, [SaveBlob(aTree[i]^.Content), ' ', aTree[i]^.Path, #10]);
  result := Sha256(files);
  if fOrm.OneFieldValue(TOrmTreeManifest, 'ID', 'Hash=?', [], [result]) <> '' then
    exit;
  rec := TOrmTreeManifest.Create;
  try
    rec.Hash := result;
    rec.Files := files;
    if (fOrm.Add(rec, {senddata=}true) = 0) and
       (fOrm.OneFieldValue(TOrmTreeManifest, 'ID', 'Hash=?', [], [result]) = '') then
      EHarnessStore.RaiseUtf8('%.SaveTree failed for %', [self, result]);
  finally
    rec.Free;
  end;
end;

function TTreeRepositoryOrm.LoadTree(const aHash: RawUtf8; aTree: TFileTree): boolean;
var
  rec: TOrmTreeManifest;
  loaded: TFileTree;
  p: PUtf8Char;
  line: RawUtf8;
  content: RawByteString;
begin
  result := false;
  rec := TOrmTreeManifest.Create;
  loaded := TFileTree.Create;
  try
    if not fOrm.Retrieve('Hash=?', [], [aHash], rec) then
      exit;
    if Sha256(rec.Files) <> aHash then
      EHarnessStore.RaiseUtf8('%.LoadTree: corrupted tree %', [self, aHash]);
    p := pointer(rec.Files);
    while p <> nil do
    begin
      line := GetNextLine(p, p);
      if line = '' then
        break;
      if not LoadBlob(copy(line, 1, 64), content) then
        EHarnessStore.RaiseUtf8('%.LoadTree: missing content for %', [self, line]);
      loaded.Write(copy(line, 66, maxInt), content);
    end;
    aTree.Assign(loaded);
    result := true;
  finally
    loaded.Free;
    rec.Free;
  end;
end;

function TTreeRepositoryOrm.BlobCount: Int64;
begin
  result := fOrm.TableRowCount(TOrmFileBlob);
end;


{ TSessionRepositoryOrm }

constructor TSessionRepositoryOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fOrm := aOrm;
end;

function TSessionRepositoryOrm.Save(aSession: TOrmAgentSession): TID;
var
  i: PtrInt;
begin
  result := fOrm.Add(aSession, {senddata=}true);
  if result = 0 then
    EHarnessStore.RaiseUtf8('%.Save failed for %', [self, aSession.Agent]);
  for i := 0 to high(aSession.Children) do
  begin
    aSession.Children[i].ParentSession := result;
    Save(aSession.Children[i]);
  end;
end;

function TSessionRepositoryOrm.Load(aID: TID): TOrmAgentSession;
begin
  result := TOrmAgentSession.Create;
  if fOrm.Retrieve(aID, result) then
    exit;
  FreeAndNil(result);
end;

function TSessionRepositoryOrm.ChildrenOf(aID: TID): TIDDynArray;
begin
  result := nil;
  fOrm.OneFieldValues(TOrmAgentSession, 'RowID',
    FormatUtf8('ParentSession=? order by RowID', [], [aID]),
    TInt64DynArray(result));
end;

{ TFlowRepositoryOrm }

constructor TFlowRepositoryOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fOrm := aOrm;
end;

function TFlowRepositoryOrm.Open(const aName: RawUtf8): TID;
var
  rec: TOrmFlow;
begin
  rec := TOrmFlow.Create;
  try
    if fOrm.Retrieve('Name=?', [], [aName], rec) then
    begin
      result := rec.IDValue;
      if not fOrm.ExecuteFmt('update FlowStep set State=? where Flow=? and State=?',
          [], [ord(fsInterrupted), result, ord(fsRunning)]) then
        EHarnessStore.RaiseUtf8('%.Open failed for [%]', [self, aName]);
      exit;
    end;
    rec.Name := aName;
    rec.CreatedAt := UnixMSTimeUtc;
    result := fOrm.Add(rec, {senddata=}true);
    if result = 0 then
      EHarnessStore.RaiseUtf8('%.Open failed for [%]', [self, aName]);
  finally
    rec.Free;
  end;
end;

procedure TFlowRepositoryOrm.Save(aStep: TOrmFlowStep);
var
  ok: boolean;
begin
  if aStep.IDValue = 0 then
    ok := fOrm.Add(aStep, {senddata=}true) <> 0
  else
    ok := fOrm.Update(aStep);
  if not ok then
    EHarnessStore.RaiseUtf8('%.Save failed for [%]', [self, aStep.Key]);
end;

function TFlowRepositoryOrm.FindCompleted(aFlow: TID;
  const aKey, aFingerprint: RawUtf8; aStep: TOrmFlowStep): boolean;
begin
  result := fOrm.Retrieve(
    'Flow=? and Key=? and Fingerprint=? and State=? order by RowID desc limit 1',
    [], [aFlow, aKey, aFingerprint, ord(fsCompleted)], aStep);
end;

function TFlowRepositoryOrm.InterruptedSince(aFlow: TID;
  const aKey, aFingerprint: RawUtf8; aBefore: TID): Int64;
var
  list: TOrmFlowStepObjArray;
  i: PtrInt;
begin
  result := 0;
  list := nil;
  fOrm.RetrieveListObjArray(list, TOrmFlowStep,
    'Flow=? and Key=? and Fingerprint=? and RowID<? order by RowID desc limit 50',
    [aFlow, aKey, aFingerprint, aBefore]);
  try
    for i := 0 to high(list) do
      if list[i].State = fsInterrupted then
        result := list[i].StartedAt
      else
        break;
  finally
    ObjArrayClear(list);
  end;
end;

function TFlowRepositoryOrm.Steps(aFlow: TID): TOrmFlowStepObjArray;
begin
  result := nil;
  fOrm.RetrieveListObjArray(result, TOrmFlowStep, 'Flow=? order by RowID', [aFlow]);
end;

function TFlowRepositoryOrm.Spent(aFlow: TID): double;
var
  usd: RawUtf8;
begin
  usd := fOrm.OneFieldValue(TOrmFlowStep, 'sum(Usd)', 'Flow=?', [], [aFlow]);
  result := GetExtended(pointer(usd));
end;


{ TGraphRepositoryOrm }

constructor TGraphRepositoryOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fOrm := aOrm;
end;

procedure TGraphRepositoryOrm.SaveGraph(const aName, aDefinition: RawUtf8);
var
  rec: TOrmGraph;
  ok: boolean;
begin
  if aName = '' then
    EHarnessStore.RaiseUtf8('%.SaveGraph: a name is required', [self]);
  rec := TOrmGraph.Create;
  try
    fOrm.Retrieve('Name=?', [], [aName], rec);
    rec.Name := aName;
    rec.Definition := aDefinition;
    rec.Draft := '';
    rec.ToApprove := false;
    rec.DraftToApprove := false;
    rec.UpdatedAt := UnixMSTimeUtc;
    if rec.IDValue = 0 then
      ok := fOrm.Add(rec, {senddata=}true) <> 0
    else
      ok := fOrm.Update(rec);
    if not ok then
      EHarnessStore.RaiseUtf8('%.SaveGraph failed for [%]', [self, aName]);
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.LoadGraph(const aName: RawUtf8;
  out aDefinition: RawUtf8): boolean;
var
  rec: TOrmGraph;
begin
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec);
    if result then
      aDefinition := rec.Definition;
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.LoadExecuted(const aName: RawUtf8;
  aDraft: boolean; out aDefinition: RawUtf8; out aToApprove: boolean;
  aRunByAgents: PBoolean; aAccess: PGraphAccess): boolean;
var
  rec: TOrmGraph;
begin
  aToApprove := true;
  if aRunByAgents <> nil then
    aRunByAgents^ := false;
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec);
    if not result then
      exit;
    if aRunByAgents <> nil then
      aRunByAgents^ := rec.RunByAgents;
    if aAccess <> nil then
    begin
      aAccess^.Owner := rec.Owner;
      aAccess^.Shared := rec.Shared;
      aAccess^.GraphId := rec.IDValue;
      aAccess^.Version := rec.Version;
      aAccess^.HasDraft := rec.Draft <> '';
    end;
    if aDraft and
       (rec.Draft <> '') then
    begin
      aDefinition := rec.Draft;
      aToApprove := rec.DraftToApprove;
    end
    else
    begin
      aDefinition := rec.Definition;
      aToApprove := rec.ToApprove;
    end;
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.LoadDraft(const aName: RawUtf8;
  out aDraft: RawUtf8): boolean;
var
  rec: TOrmGraph;
begin
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec) and
              (rec.Draft <> '');
    if result then
      aDraft := rec.Draft;
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.DeleteGraph(const aName: RawUtf8): boolean;
var
  graph: TOrmGraph;
  last: TOrmGraphVersion;
  versions: TInt64DynArray;
  number: Int64;
  batch: TRestBatch;
  i: PtrInt;
begin
  result := false;
  batch := nil;
  graph := TOrmGraph.Create;
  last := TOrmGraphVersion.Create;
  try
    if not fOrm.Retrieve('Name=?', [], [aName], graph, 'RowID,Name,Version') then
      exit;
    number := 0;
    fOrm.OneFieldValue(TOrmGraphVersion, 'max(Number)', 'Graph=?', [],
      [aName], number);
    if number < graph.Version then
      number := graph.Version;
    // who read one of its versions never takes the one of another graph of
    // this name for it
    last.Graph := graph.Name;
    last.Number := number;
    versions := nil;
    fOrm.OneFieldValues(TOrmGraphVersion, 'RowID',
      FormatUtf8('Graph=?', [], [aName]), versions);
    // a graph with its versions, or none of them: as many rows as there are in
    // one transaction
    batch := TRestBatch.Create(fOrm, nil, maxInt,
      [boExtendedJson, boRollbackOnError]);
    for i := 0 to high(versions) do
      batch.Delete(TOrmGraphVersion, versions[i]);
    batch.Delete(TOrmGraph, graph.IDValue);
    if number > 0 then
      batch.Add(last, {senddata=}true);
    if fOrm.BatchSend(batch) <> HTTP_SUCCESS then
      EHarnessStore.RaiseUtf8('%: [%] could not be removed', [self, aName]);
    result := true;
  finally
    batch.Free;
    last.Free;
    graph.Free;
  end;
end;

function TGraphRepositoryOrm.RunGraphs: TRawUtf8DynArray;
var
  all: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := nil;
  all := nil;
  fOrm.OneFieldValues(TOrmGraphRun, 'Graph', '1=1 order by Graph', all);
  for i := 0 to high(all) do
    if (i = 0) or
       (all[i] <> all[i - 1]) then
      AddRawUtf8(result, all[i]);
end;

procedure TGraphRepositoryOrm.SaveSecret(const aName: RawUtf8;
  const aValue: RawByteString);
var
  rec: TOrmSecret;
  ok: boolean;
begin
  rec := TOrmSecret.Create;
  try
    fOrm.Retrieve('Name=?', [], [aName], rec);
    rec.Name := aName;
    rec.Value := BinToBase64(aValue);
    rec.UpdatedAt := UnixMSTimeUtc;
    if rec.IDValue = 0 then
      ok := fOrm.Add(rec, {senddata=}true) <> 0
    else
      ok := fOrm.Update(rec);
    if not ok then
      EHarnessStore.RaiseUtf8('%.SaveSecret failed for [%]', [self, aName]);
  finally
    rec.Free;
  end;
end;

procedure TGraphRepositoryOrm.SaveSecrets(const aNames: TRawUtf8DynArray;
  const aValues: TRawByteStringDynArray);
const
  // no user here: one writer of the secrets at a time
  SESSION = 1;
var
  i: PtrInt;
begin
  if length(aNames) <> length(aValues) then
    EHarnessStore.RaiseUtf8('%.SaveSecrets: % names for % values', [self,
      length(aNames), length(aValues)]);
  if not fOrm.TransactionBegin(TOrmSecret, SESSION) then
    EHarnessStore.RaiseUtf8('%.SaveSecrets: the database is busy', [self]);
  try
    for i := 0 to high(aNames) do
      SaveSecret(aNames[i], aValues[i]);
    fOrm.Commit(SESSION, {raise=}true);
  except
    fOrm.RollBack(SESSION);
    raise;
  end;
end;
function TGraphRepositoryOrm.LoadSecret(const aName: RawUtf8;
  out aValue: RawByteString): boolean;
var
  rec: TOrmSecret;
begin
  aValue := '';
  rec := TOrmSecret.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec);
    if result then
      aValue := Base64ToBin(rec.Value);
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.DeleteSecret(const aName: RawUtf8): boolean;
var
  id: Int64;
begin
  id := GetInt64(pointer(fOrm.OneFieldValue(TOrmSecret, 'RowID', 'Name=?',
    [], [aName])));
  result := (id <> 0) and
            fOrm.Delete(TOrmSecret, id);
end;

procedure TGraphRepositoryOrm.SaveTriggerState(const aKey, aState: RawUtf8);
var
  rec: TOrmTriggerState;
begin
  rec := TOrmTriggerState.Create;
  try
    fOrm.Retrieve('Key=?', [], [aKey], rec);
    if aState = '' then
    begin
      if rec.IDValue <> 0 then
        fOrm.Delete(TOrmTriggerState, rec.IDValue);
      exit;
    end;
    rec.Key := aKey;
    rec.State := aState;
    rec.UpdatedAt := UnixMSTimeUtc;
    if rec.IDValue = 0 then
      fOrm.Add(rec, {senddata=}true)
    else
      fOrm.Update(rec);
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.LoadTriggerState(const aKey: RawUtf8;
  out aState: RawUtf8): boolean;
var
  rec: TOrmTriggerState;
begin
  rec := TOrmTriggerState.Create;
  try
    result := fOrm.Retrieve('Key=?', [], [aKey], rec);
    if result then
      aState := rec.State;
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.SecretNames: TRawUtf8DynArray;
begin
  result := nil;
  fOrm.OneFieldValues(TOrmSecret, 'Name', '1=1 order by Name', result);
end;

function TGraphRepositoryOrm.GraphNames: TRawUtf8DynArray;
begin
  result := nil;
  fOrm.OneFieldValues(TOrmGraph, 'Name', '1=1 order by Name', result);
end;

procedure TGraphRepositoryOrm.SaveRun(aRun: TOrmGraphRun);
var
  ok: boolean;
begin
  if aRun.IDValue = 0 then
    ok := fOrm.Add(aRun, {senddata=}true) <> 0
  else
    ok := fOrm.Update(aRun);
  if not ok then
    EHarnessStore.RaiseUtf8('%.SaveRun failed for [%]', [self, aRun.Graph]);
end;

function TGraphRepositoryOrm.LoadRun(aID: TID; aRun: TOrmGraphRun): boolean;
begin
  result := fOrm.Retrieve(aID, aRun);
end;

function TGraphRepositoryOrm.Runs(const aGraph: RawUtf8;
  aLimit: integer): TOrmGraphRunObjArray;
begin
  result := nil;
  if aLimit <= 0 then
    aLimit := 50;
  if aGraph = '' then
    fOrm.RetrieveListObjArray(result, TOrmGraphRun,
      '1=1 order by RowID desc limit ?', [aLimit])
  else
    fOrm.RetrieveListObjArray(result, TOrmGraphRun,
      'Graph=? order by RowID desc limit ?', [aGraph, aLimit]);
end;

function TGraphRepositoryOrm.RunsFor(const aUser: RawUtf8;
  aLimit: integer; const aGraph: RawUtf8;
  aAdmin: boolean): TOrmGraphRunObjArray;
begin
  result := nil;
  if aLimit <= 0 then
    aLimit := 50;
  // filtered here, so that the limit is the one of what the user sees
  // - "nocase" folds the ASCII letters only, as the names of the users do
  fOrm.RetrieveListObjArray(result, TOrmGraphRun,
    '(AgentScope is null or AgentScope='''' or AgentScope=? collate binary) ' +
    'and (?='''' or Graph=?) and (?=1 or Graph not in ' +
    '(select Name from Graph where Owner<>'''' and Shared=0 ' +
    'and Owner<>? collate nocase)) order by RowID desc limit ?',
    [AgentRunScope(aUser), aGraph, aGraph, ord(aAdmin), aUser, aLimit]);
end;

function TGraphRepositoryOrm.RunningRuns: TInt64DynArray;
begin
  result := nil;
  fOrm.OneFieldValues(TOrmGraphRun, 'RowID',
    FormatUtf8('State=% order by RowID', [ord(grRunning)]), result);
end;

procedure TGraphRepositoryOrm.CloseRuns;
begin
  if not fOrm.ExecuteFmt(
      'update GraphRun set State=?, Error=? where State=?',
      [], [ord(grStopped), 'interrupted', ord(grRunning)]) then
    EHarnessStore.RaiseUtf8('%.CloseRuns failed', [self]);
end;


function TGraphRepositoryOrm.Graphs(aActiveOnly: boolean): TOrmGraphObjArray;
begin
  result := nil;
  if aActiveOnly then
    fOrm.RetrieveListObjArray(result, TOrmGraph, 'Active=? order by Name', [1])
  else
    fOrm.RetrieveListObjArray(result, TOrmGraph, '1=1 order by Name', []);
end;

function TGraphRepositoryOrm.GraphOwner(const aName: RawUtf8;
  out aOwner: RawUtf8; out aShared: boolean): boolean;
var
  rec: TOrmGraph;
begin
  aOwner := '';
  aShared := true;
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec, 'Owner,Shared');
    if not result then
      exit;
    aOwner := rec.Owner;
    // what belongs to nobody is for everyone
    aShared := rec.Shared or
               (rec.Owner = '');
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.SetGraphOwner(const aName, aOwner: RawUtf8;
  aShared: boolean): boolean;
var
  rec: TOrmGraph;
begin
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec);
    if not result then
      exit;
    rec.Owner := aOwner;
    rec.Shared := aShared;
    result := fOrm.Update(rec, 'Owner,Shared');
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.SetGraphRunByAgents(const aName: RawUtf8;
  aAllowed: boolean): boolean;
var
  rec: TOrmGraph;
begin
  rec := TOrmGraph.Create;
  try
    result := fOrm.Retrieve('Name=?', [], [aName], rec, 'RowID,RunByAgents');
    if not result then
      exit;
    rec.RunByAgents := aAllowed;
    // only this: another thread may write the graph now
    result := fOrm.Update(rec, 'RunByAgents');
  finally
    rec.Free;
  end;
end;

function TGraphRepositoryOrm.PruneRuns(const aGraph: RawUtf8;
  aKeep: integer): integer;
var
  runs: TOrmGraphRunObjArray;
  name: RawUtf8;
  i: PtrInt;
begin
  result := 0;
  if aKeep < 0 then
    aKeep := 0;
  runs := nil;
  fOrm.RetrieveListObjArray(runs, TOrmGraphRun,
    'Graph=? order by RowID desc', [aGraph]);
  try
    for i := aKeep to high(runs) do
    begin
      if runs[i].State = grRunning then
        continue;
      // its journal, and the journals of the graphs it called
      FormatUtf8('graph/%/%', [aGraph, runs[i].IDValue], name);
      // A retained step may refer to a parent of the session being pruned.
      // Walk up from each root first, then down only through unshared branches.
      // UNION stops a cycle. The range includes only names starting with
      // name + '/', even when the graph name has multibyte characters.
      if not fOrm.ExecuteFmt('with recursive ' +
        'gone(id) as (select RowID from Flow where Name=? or ' +
          '(Name>=? and Name<?)), ' +
        'roots(id) as (select Session from FlowStep where Session<>0 and ' +
          'Flow in (select id from gone)), ' +
        'parents(root,id) as (select id,id from roots union ' +
          'select p.root,s.ParentSession from parents p join AgentSession s ' +
          'on s.RowID=p.id where s.ParentSession<>0), ' +
        'discard(id) as (select id from roots where id not in ' +
          '(select root from parents p where exists (select 1 from FlowStep ' +
          'where Session=p.id and Flow not in (select id from gone))) ' +
          'union select s.RowID from discard d join AgentSession s ' +
          'on s.ParentSession=d.id where not exists (select 1 from FlowStep ' +
          'where Session=s.RowID and Flow not in (select id from gone))) ' +
        'delete from AgentSession where RowID in (select id from discard)', [],
        [name, name + '/', name + '0']) then
        EHarnessStore.RaiseUtf8('Could not prune sessions of run %', [runs[i].IDValue]);
      if not fOrm.ExecuteFmt('delete from FlowStep where Flow in (select RowID ' +
        'from Flow where Name=? or (Name>=? and Name<?))', [],
        [name, name + '/', name + '0']) then
        EHarnessStore.RaiseUtf8('Could not prune steps of run %', [runs[i].IDValue]);
      if not fOrm.ExecuteFmt('delete from Flow where Name=? or (Name>=? and Name<?)',
        [], [name, name + '/', name + '0']) then
        EHarnessStore.RaiseUtf8('Could not prune flows of run %', [runs[i].IDValue]);
      if fOrm.Delete(TOrmGraphRun, runs[i].IDValue) then
        inc(result);
    end;
  finally
    ObjArrayClear(runs);
  end;
end;


{ TOwnedVersionsOrm }

constructor TOwnedVersionsOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fLock.Init;
  fOrm := aOrm;
end;

destructor TOwnedVersionsOrm.Destroy;
begin
  fLock.Done;
  inherited Destroy;
end;

procedure TOwnedVersionsOrm.Enter;
begin
  fLock.Lock;
end;

procedure TOwnedVersionsOrm.Leave;
begin
  fLock.UnLock;
end;

procedure TOwnedVersionsOrm.Send(aBatch: TRestBatch; const aName: RawUtf8);
begin
  // a batch is one transaction, which waits for the ones of the other threads
  if fOrm.BatchSend(aBatch) <> HTTP_SUCCESS then
    EHarnessStore.RaiseUtf8('%: the % [%] could not be stored', [self, fWhat,
      aName]);
end;


{ TAgentVersionsOrm }

const
  /// what a new version writes of an agent which is already there
  // - its owner and its name never change, nor what is published
  AGENT_WRITTEN = 'Version,Approved,Description,UpdatedAt';
  /// all a list of versions needs
  AGENT_VERSION_LISTED = 'Agent,Number,SavedAt,Restored,Origin,Approved,' +
    'ApprovedAt,WasPublished,PublishedAt,Description';
  /// what a version is never changes: the store itself refuses it, whoever
  // asks
  AGENT_VERSION_FROZEN = 'create trigger if not exists AgentVersionFrozen ' +
    'before update of Agent,Number,SavedAt,Restored,Description,Definition ' +
    'on AgentVersion begin select raise(abort,''a version of an agent ' +
    'never changes''); end';
  /// who made a version never changes either
  // - a trigger of its own: a database which was made before an origin was
  // kept already has the other one, which is not made again
  AGENT_VERSION_ORIGIN_FROZEN = 'create trigger if not exists ' +
    'AgentVersionOriginFrozen before update of Origin on AgentVersion begin ' +
    'select raise(abort,''a version of an agent never changes''); end';

constructor TAgentVersionsOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create(aOrm);
  fWhat := 'agent';
end;

function TAgentVersionsOrm.Current(const aOwner, aName: RawUtf8;
  aAgent: TOrmAgent): boolean;
var
  key: RawUtf8;
begin
  key := AgentKey(aOwner, aName);
  result := fOrm.Retrieve('Key=?', [], [key], aAgent);
  // the key is what says whose agent it is: a row which does not say the
  // same is given to nobody
  if result and
     ((aAgent.Key <> key) or
      (AgentKey(aAgent.Owner, aAgent.Name) <> key)) then
    EHarnessStore.RaiseUtf8('%: a stored agent is not the one of its key',
      [self]);
end;

function TAgentVersionsOrm.Load(const aOwner, aName: RawUtf8;
  aNumber: integer; aVersion: TOrmAgentVersion): boolean;
var
  key: RawUtf8;
begin
  key := AgentKey(aOwner, aName);
  result := (aNumber > 0) and
            fOrm.Retrieve('Agent=? and Number=?', [], [key, aNumber],
              aVersion) and
            (aVersion.Agent = key) and
            (aVersion.Number = aNumber);
end;

function TAgentVersionsOrm.Agents(const aOwner: RawUtf8): TOrmAgentObjArray;
var
  key: RawUtf8;
  i, n: PtrInt;
begin
  result := nil;
  key := AgentOwnerKey(aOwner);
  fOrm.RetrieveListObjArray(result, TOrmAgent, 'OwnerKey=? order by Name',
    [key]);
  // as Current: nothing of another user, whatever the store gave
  n := 0;
  for i := 0 to high(result) do
    if (result[i].OwnerKey = key) and
       (AgentOwnerKey(result[i].Owner) = key) then
    begin
      result[n] := result[i];
      inc(n);
    end
    else
      result[i].Free;
  SetLength(result, n);
end;

function TAgentVersionsOrm.Versions(const aOwner,
  aName: RawUtf8): TOrmAgentVersionObjArray;
begin
  result := nil;
  fOrm.RetrieveListObjArray(result, TOrmAgentVersion,
    'Agent=? order by Number desc', [AgentKey(aOwner, aName)],
    AGENT_VERSION_LISTED);
end;

procedure TAgentVersionsOrm.Store(aAgent: TOrmAgent;
  aVersion: TOrmAgentVersion);
var
  batch: TRestBatch;
begin
  if aAgent.Name = '' then
    EHarnessStore.RaiseUtf8('%.Store: a name is required', [self]);
  // what it is found by is computed here, never given
  aAgent.Key := AgentKey(aAgent.Owner, aAgent.Name);
  aAgent.OwnerKey := AgentOwnerKey(aAgent.Owner);
  aAgent.UpdatedAt := UnixMSTimeUtc;
  aAgent.Version := aAgent.Version + 1;
  aAgent.Approved := false;
  aAgent.Description := aVersion.Description;
  aVersion.Agent := aAgent.Key;
  aVersion.Number := aAgent.Version;
  aVersion.SavedAt := aAgent.UpdatedAt;
  // a new version is a draft, which nothing used yet
  aVersion.Approved := false;
  aVersion.ApprovedAt := 0;
  aVersion.WasPublished := false;
  aVersion.PublishedAt := 0;
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    if aAgent.IDValue = 0 then
      batch.Add(aAgent, {senddata=}true)
    else
      batch.Update(aAgent, AGENT_WRITTEN);
    // a number is never given twice for an agent: see its unique index
    batch.Add(aVersion, {senddata=}true);
    Send(batch, aAgent.Name);
  finally
    batch.Free;
  end;
end;

procedure TAgentVersionsOrm.Approve(aAgent: TOrmAgent;
  aVersion: TOrmAgentVersion);
var
  batch: TRestBatch;
begin
  aAgent.UpdatedAt := UnixMSTimeUtc;
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    batch.Update(aAgent, 'Approved,UpdatedAt');
    batch.Update(aVersion, 'Approved,ApprovedAt');
    Send(batch, aAgent.Name);
  finally
    batch.Free;
  end;
end;

procedure TAgentVersionsOrm.Publish(aAgent: TOrmAgent;
  aVersion: TOrmAgentVersion);
var
  batch: TRestBatch;
begin
  aAgent.UpdatedAt := UnixMSTimeUtc;
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    batch.Update(aAgent, 'PublishedVersion,UpdatedAt');
    batch.Update(aVersion, 'WasPublished,PublishedAt');
    Send(batch, aAgent.Name);
  finally
    batch.Free;
  end;
end;


{ TSwarmVersionsOrm }

const
  /// what a new version writes of a swarm which is already there
  // - its owner and its name never change, nor what is published
  SWARM_WRITTEN = 'Version,UpdatedAt';
  /// what a version is never changes: the store itself refuses it, whoever
  // asks
  SWARM_VERSION_FROZEN = 'create trigger if not exists SwarmVersionFrozen ' +
    'before update of Swarm,Number,SavedAt,Definition on SwarmVersion begin ' +
    'select raise(abort,''a version of a swarm never changes''); end';
  /// who made a version never changes either, as for an agent
  SWARM_VERSION_ORIGIN_FROZEN = 'create trigger if not exists ' +
    'SwarmVersionOriginFrozen before update of Origin on SwarmVersion begin ' +
    'select raise(abort,''a version of a swarm never changes''); end';

constructor TSwarmVersionsOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create(aOrm);
  fWhat := 'swarm';
end;

function TSwarmVersionsOrm.Current(const aOwner, aName: RawUtf8;
  aSwarm: TOrmSwarm): boolean;
var
  key: RawUtf8;
begin
  // as an agent is found, in the table of the swarms
  key := AgentKey(aOwner, aName);
  result := fOrm.Retrieve('Key=?', [], [key], aSwarm);
  // the key is what says whose swarm it is: a row which does not say the
  // same is given to nobody
  if result and
     ((aSwarm.Key <> key) or
      (AgentKey(aSwarm.Owner, aSwarm.Name) <> key)) then
    EHarnessStore.RaiseUtf8('%: a stored swarm is not the one of its key',
      [self]);
end;

function TSwarmVersionsOrm.Load(const aOwner, aName: RawUtf8;
  aNumber: integer; aVersion: TOrmSwarmVersion): boolean;
var
  key: RawUtf8;
begin
  key := AgentKey(aOwner, aName);
  result := (aNumber > 0) and
            fOrm.Retrieve('Swarm=? and Number=?', [], [key, aNumber],
              aVersion) and
            (aVersion.Swarm = key) and
            (aVersion.Number = aNumber);
end;

function TSwarmVersionsOrm.Swarms(const aOwner: RawUtf8): TOrmSwarmObjArray;
var
  key: RawUtf8;
  i, n: PtrInt;
begin
  result := nil;
  key := AgentOwnerKey(aOwner);
  fOrm.RetrieveListObjArray(result, TOrmSwarm, 'OwnerKey=? order by Name',
    [key]);
  // as Current: nothing of another user, whatever the store gave
  n := 0;
  for i := 0 to high(result) do
    if (result[i].OwnerKey = key) and
       (AgentOwnerKey(result[i].Owner) = key) then
    begin
      result[n] := result[i];
      inc(n);
    end
    else
      result[i].Free;
  SetLength(result, n);
end;

procedure TSwarmVersionsOrm.Store(aSwarm: TOrmSwarm;
  aVersion: TOrmSwarmVersion);
var
  batch: TRestBatch;
begin
  if aSwarm.Name = '' then
    EHarnessStore.RaiseUtf8('%.Store: a name is required', [self]);
  // what it is found by is computed here, never given
  aSwarm.Key := AgentKey(aSwarm.Owner, aSwarm.Name);
  aSwarm.OwnerKey := AgentOwnerKey(aSwarm.Owner);
  aSwarm.UpdatedAt := UnixMSTimeUtc;
  aSwarm.Version := aSwarm.Version + 1;
  aVersion.Swarm := aSwarm.Key;
  aVersion.Number := aSwarm.Version;
  aVersion.SavedAt := aSwarm.UpdatedAt;
  // a new version is a draft, which nothing used yet
  aVersion.WasPublished := false;
  aVersion.PublishedAt := 0;
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    if aSwarm.IDValue = 0 then
      batch.Add(aSwarm, {senddata=}true)
    else
      batch.Update(aSwarm, SWARM_WRITTEN);
    // a number is never given twice for a swarm: see its unique index
    batch.Add(aVersion, {senddata=}true);
    Send(batch, aSwarm.Name);
  finally
    batch.Free;
  end;
end;

procedure TSwarmVersionsOrm.Publish(aSwarm: TOrmSwarm;
  aVersion: TOrmSwarmVersion);
var
  batch: TRestBatch;
begin
  aSwarm.UpdatedAt := UnixMSTimeUtc;
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    batch.Update(aSwarm, 'PublishedVersion,UpdatedAt');
    batch.Update(aVersion, 'WasPublished,PublishedAt');
    Send(batch, aSwarm.Name);
  finally
    batch.Free;
  end;
end;


{ TImprovementStoreOrm }

const
  /// what the messages name
  IMPROVEMENT_CASE = 'case';
  IMPROVEMENT_CAMPAIGN = 'campaign';

constructor TImprovementStoreOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fLock.Init;
  fOrm := aOrm;
end;

destructor TImprovementStoreOrm.Destroy;
begin
  fLock.Done;
  inherited Destroy;
end;

procedure TImprovementStoreOrm.SetData(aRow: TOrmImprovement;
  const aData: variant; const aWhat: RawUtf8);
var
  src: PDocVariantData;
  doc: variant;
  i: PtrInt;
begin
  src := _Safe(aData);
  if not src^.IsObject then
    EGraph.RaiseUtf8('An improvement % is stored as an object', [aWhat]);
  // a copy: what was given is not changed, and the id is the one of the row
  TDocVariantData(doc).InitFast(dvObject);
  for i := 0 to src^.Count - 1 do
    if not PropNameEquals(src^.Names[i], 'id') then
      TDocVariantData(doc).AddValue(src^.Names[i], src^.Values[i]);
  aRow.Data := doc;
end;

function TImprovementStoreOrm.Given(aRow: TOrmImprovement): variant;
var
  src: PDocVariantData;
  i: PtrInt;
begin
  result := _ObjFast(['id', aRow.IDValue]);
  src := _Safe(aRow.Data);
  for i := 0 to src^.Count - 1 do
    if not PropNameEquals(src^.Names[i], 'id') then
      TDocVariantData(result).AddValue(src^.Names[i], src^.Values[i]);
end;

procedure TImprovementStoreOrm.Need(aRow: TOrmImprovement;
  const aUser: RawUtf8; aId: Int64; const aWhat: RawUtf8);
begin
  // one message for what is not there and for what is the one of another
  // - compared here: a text compares in the store as its collation says
  if (aId <= 0) or
     not fOrm.Retrieve(aId, aRow) or
     (aRow.IDValue <> aId) or
     (aRow.OwnerKey <> AgentOwnerKey(aUser)) then
    EGraph.RaiseUtf8('The improvement % % is unknown', [aWhat, aId]);
end;

function TImprovementStoreOrm.Add(aTable: TOrmImprovementClass;
  const aUser: RawUtf8; const aData: variant; const aWhat: RawUtf8): Int64;
var
  row: TOrmImprovement;
begin
  row := aTable.Create;
  try
    SetData(row, aData, aWhat);
    row.OwnerKey := AgentOwnerKey(aUser);
    fLock.Lock;
    try
      result := fOrm.Add(row, {senddata=}true);
    finally
      fLock.UnLock;
    end;
    if result <= 0 then
      EHarnessStore.RaiseUtf8('%: an improvement % could not be stored',
        [self, aWhat]);
  finally
    row.Free;
  end;
end;

function TImprovementStoreOrm.Load(aTable: TOrmImprovementClass;
  const aUser: RawUtf8; aId: Int64; const aWhat: RawUtf8): variant;
var
  row: TOrmImprovement;
begin
  row := aTable.Create;
  try
    fLock.Lock;
    try
      Need(row, aUser, aId, aWhat);
    finally
      fLock.UnLock;
    end;
    result := Given(row);
  finally
    row.Free;
  end;
end;

function TImprovementStoreOrm.List(aTable: TOrmImprovementClass;
  const aUser: RawUtf8): variant;
var
  rows: TOrmImprovementObjArray;
  all: variant;
  key: RawUtf8;
  i: PtrInt;
begin
  TDocVariantData(all).InitFast(dvArray);
  key := AgentOwnerKey(aUser);
  rows := nil;
  try
    fLock.Lock;
    try
      fOrm.RetrieveListObjArray(rows, aTable, 'OwnerKey=? order by RowID',
        [key]);
    finally
      fLock.UnLock;
    end;
    // as Need: nothing of another user, whatever the store gave
    for i := 0 to high(rows) do
      if rows[i].OwnerKey = key then
        TDocVariantData(all).AddItem(Given(rows[i]));
  finally
    ObjArrayClear(rows);
  end;
  result := all;
end;

procedure TImprovementStoreOrm.Remove(aTable: TOrmImprovementClass;
  const aUser: RawUtf8; aId: Int64; const aWhat: RawUtf8);
var
  row: TOrmImprovement;
begin
  row := aTable.Create;
  try
    fLock.Lock;
    try
      // whose it is, read and removed with nobody in between
      Need(row, aUser, aId, aWhat);
      if not fOrm.Delete(aTable, aId) then
        EHarnessStore.RaiseUtf8('%: the improvement % % could not be removed',
          [self, aWhat, aId]);
    finally
      fLock.UnLock;
    end;
  finally
    row.Free;
  end;
end;

function TImprovementStoreOrm.AddCase(const aUser: RawUtf8;
  const aData: variant): Int64;
begin
  result := Add(TOrmImprovementCase, aUser, aData, IMPROVEMENT_CASE);
end;

function TImprovementStoreOrm.LoadCase(const aUser: RawUtf8;
  aId: Int64): variant;
begin
  result := Load(TOrmImprovementCase, aUser, aId, IMPROVEMENT_CASE);
end;

function TImprovementStoreOrm.Cases(const aUser: RawUtf8): variant;
begin
  result := List(TOrmImprovementCase, aUser);
end;

function TImprovementStoreOrm.AddCampaign(const aUser: RawUtf8;
  const aData: variant): Int64;
begin
  result := Add(TOrmImprovementCampaign, aUser, aData, IMPROVEMENT_CAMPAIGN);
end;

function TImprovementStoreOrm.LoadCampaign(const aUser: RawUtf8;
  aId: Int64): variant;
begin
  result := Load(TOrmImprovementCampaign, aUser, aId, IMPROVEMENT_CAMPAIGN);
end;

function TImprovementStoreOrm.Campaigns(const aUser: RawUtf8): variant;
begin
  result := List(TOrmImprovementCampaign, aUser);
end;

procedure TImprovementStoreOrm.UpdateCampaign(const aUser: RawUtf8;
  aId: Int64; const aData: variant);
var
  row, next: TOrmImprovementCampaign;
begin
  row := TOrmImprovementCampaign.Create;
  next := TOrmImprovementCampaign.Create;
  try
    // refused before anything is read, and before the lock
    SetData(next, aData, IMPROVEMENT_CAMPAIGN);
    fLock.Lock;
    try
      Need(row, aUser, aId, IMPROVEMENT_CAMPAIGN);
      // only its document: whose it is never changes
      next.IDValue := aId;
      if not fOrm.Update(next, 'Data') then
        EHarnessStore.RaiseUtf8('%: the improvement campaign % could not ' +
          'be stored', [self, aId]);
    finally
      fLock.UnLock;
    end;
  finally
    next.Free;
    row.Free;
  end;
end;

procedure TImprovementStoreOrm.DeleteCase(const aUser: RawUtf8; aId: Int64);
begin
  Remove(TOrmImprovementCase, aUser, aId, IMPROVEMENT_CASE);
end;

procedure TImprovementStoreOrm.DeleteCampaign(const aUser: RawUtf8;
  aId: Int64);
begin
  Remove(TOrmImprovementCampaign, aUser, aId, IMPROVEMENT_CAMPAIGN);
end;


{ THarnessDatabase }

constructor THarnessDatabase.Create(const aFileName: TFileName);
var
  fn: TFileName;
begin
  inherited Create;
  fn := aFileName;
  if fn = '' then
    fn := SQLITE_MEMORY_DATABASE_NAME;
  fRest := TRestServerDB.CreateSqlite3([
    TOrmFileBlob, TOrmTreeManifest, TOrmAgentSession,
    TOrmFlow, TOrmFlowStep, TOrmGraph, TOrmGraphRun, TOrmSecret,
    TOrmTriggerState, TOrmGraphVersion, TOrmGraphClient,
    TOrmAgent, TOrmAgentVersion, TOrmSwarm, TOrmSwarmVersion,
    TOrmConversation, TOrmConversationItem,
    TOrmImprovementCase, TOrmImprovementCampaign], fn);
  // a stored number is read back as a number, not as a text
  fRest.Model.SetVariantFieldsDocVariantOptions(JSON_FAST_FLOAT);
  if aFileName <> '' then
  begin
    fRest.DB.WalMode := true;
    fRest.DB.Synchronous := smNormal;
  end;
  fOrm := fRest.Orm;
  fTrees := TTreeRepositoryOrm.Create(fOrm);
  fSessions := TSessionRepositoryOrm.Create(fOrm);
  fFlows := TFlowRepositoryOrm.Create(fOrm);
  fGraphs := TGraphRepositoryOrm.Create(fOrm);
  fVersions := TGraphVersionsOrm.Create(fOrm);
  fClients := TGraphClientsOrm.Create(fOrm);
  fAgentVersions := TAgentVersionsOrm.Create(fOrm);
  fSwarmVersions := TSwarmVersionsOrm.Create(fOrm);
  fConversations := TConversationStoreOrm.Create(fOrm);
  fImprovements := TImprovementStoreOrm.Create(fOrm);
  fRest.Server.CreateSqlMultiIndex(TOrmFlowStep, ['Flow', 'Key'], false);
  // PruneRuns asks which steps still name a session, for each run it forgets
  fRest.Server.CreateSqlMultiIndex(TOrmFlowStep, ['Session'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmAgentSession, ['ParentSession'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmGraphRun, ['Graph'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmGraphVersion, ['Graph', 'Number'], true);
  fRest.Server.CreateSqlMultiIndex(TOrmAgent, ['OwnerKey'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmAgentVersion, ['Agent', 'Number'], true);
  // what only guards more is not what a database fails to open for
  fOrm.Execute(AGENT_VERSION_FROZEN);
  fOrm.Execute(AGENT_VERSION_ORIGIN_FROZEN);
  fRest.Server.CreateSqlMultiIndex(TOrmSwarm, ['OwnerKey'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmSwarmVersion, ['Swarm', 'Number'], true);
  fOrm.Execute(SWARM_VERSION_FROZEN);
  fOrm.Execute(SWARM_VERSION_ORIGIN_FROZEN);
  fRest.Server.CreateSqlMultiIndex(TOrmConversation, ['Owner'], false);
  // Interrupt asks which ones were running, each time a process starts
  fRest.Server.CreateSqlMultiIndex(TOrmConversation, ['State'], false);
  // a sequence is given once in a conversation, whoever writes: a second
  // writer of the same revision stores nothing
  fRest.Server.CreateSqlMultiIndex(TOrmConversationItem,
    ['Conversation', 'Seq'], true);
  fOrm.Execute(CONVERSATION_REQUEST_ONCE);
  fRest.Server.CreateSqlMultiIndex(TOrmImprovementCase, ['OwnerKey'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmImprovementCampaign, ['OwnerKey'],
    false);
end;

destructor THarnessDatabase.Destroy;
begin
  fImprovements := nil;
  fConversations := nil;
  fSwarmVersions := nil;
  fAgentVersions := nil;
  fClients := nil;
  fVersions := nil;
  fGraphs := nil;
  fFlows := nil;
  fSessions := nil;
  fTrees := nil;
  fOrm := nil; // to be released before its fRest owner
  fRest.Free;
  inherited Destroy;
end;

end.
