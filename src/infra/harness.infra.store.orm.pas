/// SQLite3 persistence via the mORMot ORM
// - part of the harness2-pascal project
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
  mormot.crypt.core,
  mormot.orm.core,
  mormot.rest.sqlite3,
  mormot.db.raw.sqlite3,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow;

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
    function Steps(aFlow: TID): TOrmFlowStepObjArray;
    function Spent(aFlow: TID): double;
  end;

  /// owns the SQLite3 database, and publishes its repositories
  THarnessDatabase = class(TSynPersistent)
  protected
    fRest: TRestServerDB;
    fOrm: IRestOrm;
    fTrees: ITreeRepository;
    fSessions: ISessionRepository;
    fFlows: IFlowRepository;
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
    TOrmFlow, TOrmFlowStep], fn);
  if aFileName <> '' then
  begin
    fRest.DB.WalMode := true;
    fRest.DB.Synchronous := smNormal;
  end;
  fOrm := fRest.Orm;
  fTrees := TTreeRepositoryOrm.Create(fOrm);
  fSessions := TSessionRepositoryOrm.Create(fOrm);
  fFlows := TFlowRepositoryOrm.Create(fOrm);
  fRest.Server.CreateSqlMultiIndex(TOrmFlowStep, ['Flow', 'Key'], false);
  fRest.Server.CreateSqlMultiIndex(TOrmAgentSession, ['ParentSession'], false);
end;

destructor THarnessDatabase.Destroy;
begin
  fFlows := nil;
  fSessions := nil;
  fTrees := nil;
  fOrm := nil; // to be released before its fRest owner
  fRest.Free;
  inherited Destroy;
end;

end.
