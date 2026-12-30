/// the versions of the stored graphs via the mORMot ORM
// - part of the harness2-pascal project
unit harness.infra.store.version;

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.db.core,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.store,
  harness.dom.graph.store,
  harness.dom.graph.version;

type
  /// IGraphVersions over any IRestOrm storage
  // - the removal of a graph with its versions is the one of its
  // IGraphRepository
  TGraphVersionsOrm = class(TInterfacedObject, IGraphVersions)
  protected
    fOrm: IRestOrm;
    procedure Number(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    procedure Write(aGraph: TOrmGraph; aVersion: TOrmGraphVersion;
      const aFields: RawUtf8; const aStates: TInt64DynArray);
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    // IGraphVersions methods
    function Current(const aName: RawUtf8; aGraph: TOrmGraph): boolean;
    procedure Store(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    procedure Activate(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    procedure Approve(aGraph: TOrmGraph; aVersion: TOrmGraphVersion);
    function Load(const aName: RawUtf8; aNumber: integer;
      aVersion: TOrmGraphVersion): boolean;
    function List(const aName: RawUtf8;
      aLimit: integer): TOrmGraphVersionObjArray;
    function Prune(aKeep: integer): integer;
  end;


implementation

const
  /// what an approval writes of a graph
  APPROVAL = 'ToApprove,DraftToApprove';
  /// what a change of a graph writes
  // - its owner, and whether it is active, are changed by others
  WRITTEN = 'Name,Definition,Draft,UpdatedAt,Version,' + APPROVAL;


{ TGraphVersionsOrm }

constructor TGraphVersionsOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fOrm := aOrm;
end;

function TGraphVersionsOrm.Current(const aName: RawUtf8;
  aGraph: TOrmGraph): boolean;
begin
  result := fOrm.Retrieve('Name=?', [], [aName], aGraph);
end;

procedure TGraphVersionsOrm.Number(aGraph: TOrmGraph;
  aVersion: TOrmGraphVersion);
var
  last: Int64;
begin
  // a graph of this name may have been removed: its last number is still there
  // (or all its versions, if a program which knew none removed it), and is not
  // given again
  last := 0;
  fOrm.OneFieldValue(TOrmGraphVersion, 'max(Number)', 'Graph=?', [],
    [aGraph.Name], last);
  if last < aGraph.Version then
    last := aGraph.Version;
  aGraph.Version := last + 1;
  aVersion.Graph := aGraph.Name;
  aVersion.Number := aGraph.Version;
  aVersion.SavedAt := aGraph.UpdatedAt;
  aVersion.Draft := aGraph.Draft <> '';
  if aVersion.Draft then
  begin
    aVersion.Definition := aGraph.Draft;
    aVersion.ToApprove := aGraph.DraftToApprove;
  end
  else
  begin
    aVersion.Definition := aGraph.Definition;
    aVersion.ToApprove := aGraph.ToApprove;
  end;
end;

procedure TGraphVersionsOrm.Write(aGraph: TOrmGraph;
  aVersion: TOrmGraphVersion; const aFields: RawUtf8;
  const aStates: TInt64DynArray);
var
  batch: TRestBatch;
  i: PtrInt;
begin
  if aVersion <> nil then
    Number(aGraph, aVersion);
  // a batch is one transaction, which waits for the ones of the other threads
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    if aGraph.IDValue = 0 then
      batch.Add(aGraph, {senddata=}true)
    else
      batch.Update(aGraph, aFields);
    if aVersion <> nil then
      batch.Add(aVersion, {senddata=}true);
    for i := 0 to high(aStates) do
      batch.Delete(TOrmTriggerState, aStates[i]);
    if fOrm.BatchSend(batch) <> HTTP_SUCCESS then
      EHarnessStore.RaiseUtf8('%: [%] could not be stored', [self,
        aGraph.Name]);
  finally
    batch.Free;
  end;
end;

procedure TGraphVersionsOrm.Store(aGraph: TOrmGraph;
  aVersion: TOrmGraphVersion);
begin
  if aGraph.Name = '' then
    EHarnessStore.RaiseUtf8('%.Store: a name is required', [self]);
  aGraph.UpdatedAt := UnixMSTimeUtc;
  Write(aGraph, aVersion, WRITTEN, nil);
end;

procedure TGraphVersionsOrm.Activate(aGraph: TOrmGraph;
  aVersion: TOrmGraphVersion);
var
  states: TInt64DynArray;
begin
  if aVersion <> nil then
    aGraph.UpdatedAt := UnixMSTimeUtc;
  // a key is the graph, a slash, the node - and '0' follows '/'
  states := nil;
  fOrm.OneFieldValues(TOrmTriggerState, 'RowID', FormatUtf8(
    'Key>=? and Key<?', [], [aGraph.Name + '/', aGraph.Name + '0']), states);
  Write(aGraph, aVersion, WRITTEN + ',Active', states);
end;

procedure TGraphVersionsOrm.Approve(aGraph: TOrmGraph;
  aVersion: TOrmGraphVersion);
var
  batch: TRestBatch;
begin
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    batch.Update(aGraph, APPROVAL);
    if aVersion <> nil then
      batch.Update(aVersion, 'ToApprove,ApprovedBy,ApprovedAt');
    if fOrm.BatchSend(batch) <> HTTP_SUCCESS then
      EHarnessStore.RaiseUtf8('%: the approval of [%] could not be stored',
        [self, aGraph.Name]);
  finally
    batch.Free;
  end;
end;

function TGraphVersionsOrm.Load(const aName: RawUtf8; aNumber: integer;
  aVersion: TOrmGraphVersion): boolean;
begin
  result := fOrm.Retrieve('Graph=? and Number=? and SavedAt>0', [],
    [aName, aNumber], aVersion);
end;

function TGraphVersionsOrm.List(const aName: RawUtf8;
  aLimit: integer): TOrmGraphVersionObjArray;
begin
  result := nil;
  if aLimit <= 0 then
    aLimit := -1; // no limit for SQLite3
  fOrm.RetrieveListObjArray(result, TOrmGraphVersion,
    'Graph=? and SavedAt>0 order by Number desc limit ?', [aName, aLimit],
    'Graph,Number,SavedAt,Author,Origin,Draft,Restored,ToApprove,' +
    'ApprovedBy,ApprovedAt');
end;

function TGraphVersionsOrm.Prune(aKeep: integer): integer;
var
  ids: TInt64DynArray;
  batch: TRestBatch;
  i: PtrInt;
begin
  if aKeep < 1 then
    aKeep := 1;
  // the last number of a graph which was removed is not one of its versions
  ids := nil;
  fOrm.OneFieldValues(TOrmGraphVersion, 'RowID', FormatUtf8(
    'SavedAt>0 and (select count(*) from GraphVersion n where n.Graph=GraphVersion.Graph ' +
    'and n.Number>GraphVersion.Number)>=%', [aKeep]), ids);
  result := length(ids);
  if result = 0 then
    exit;
  batch := TRestBatch.Create(fOrm, TOrmGraphVersion, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    for i := 0 to high(ids) do
      batch.Delete(ids[i]);
    if fOrm.BatchSend(batch) <> HTTP_SUCCESS then
      EHarnessStore.RaiseUtf8('%.Prune failed', [self]);
  finally
    batch.Free;
  end;
end;

end.