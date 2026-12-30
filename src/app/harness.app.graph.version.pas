/// writes the stored graphs, and keeps each change as a version
// - part of the harness2-pascal project
unit harness.app.graph.version;

{
  *****************************************************************************

    TGraphWriter is the only one which changes what a stored graph is: each
    change is a version, which says who made it and from where.

    A change may say which version its writer had read: it is refused when
    the graph is not at this version any more, so that nobody writes over what
    it did not see.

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
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.dom.graph.version;

type
  /// who changes a graph, and which version of it was read before
  TGraphBy = record
    /// the user of a server - '' in a program with no user
    Author: RawUtf8;
    /// what makes the change, as it says itself
    Origin: RawUtf8;
    /// the version which was read, or GRAPH_ANY_VERSION
    // - 0 for a graph which is not stored yet
    Base: integer;
  end;

  /// changes the stored graphs
  // - every method is thread-safe, and raises EGraph for what is refused
  TGraphWriter = class
  protected
    fGraphs: IGraphRepository;
    fVersions: IGraphVersions;
    fRegistry: TNodeRegistry;
    // one change at a time: what is read before it is still there when it is
    // stored
    fLock: TOSLock;
    procedure Need(const aName: RawUtf8; aGraph: TOrmGraph);
    procedure CheckBase(const aName: RawUtf8; aGraph: TOrmGraph;
      aBase: integer);
    function Change(const aBy: TGraphBy; aRestored: integer): TOrmGraphVersion;
    function Put(aGraph: TOrmGraph; const aDefinition, aDraft: RawUtf8;
      const aBy: TGraphBy; aRestored: integer = 0): integer;
    function Write(const aName, aJson: RawUtf8; const aBy: TGraphBy;
      aRestored: integer = 0): integer;
  public
    /// aRegistry is not owned
    constructor Create(const aGraphs: IGraphRepository;
      const aVersions: IGraphVersions; aRegistry: TNodeRegistry); reintroduce;
    destructor Destroy; override;
    /// store a graph, or the draft of an active one
    // - returns its version: the one it had if nothing changed
    function Save(const aName: RawUtf8; const aGraph: variant;
      const aBy: TGraphBy): integer;
    /// what was written of an active graph becomes what it executes
    function Publish(const aName: RawUtf8; const aBy: TGraphBy): integer;
    /// forget what was written of an active graph since it was published
    function Discard(const aName: RawUtf8; const aBy: TGraphBy): integer;
    /// let the triggers of a graph start it, or not
    procedure Activate(const aName: RawUtf8; aActive: boolean;
      const aBy: TGraphBy);
    /// write again what a graph was at a version
    function Restore(const aName: RawUtf8; aVersion: integer;
      const aBy: TGraphBy): integer;
    /// remove a graph with its versions - false if there is no such graph
    function Remove(const aName: RawUtf8): boolean;
    /// what is written of a graph, with its "version" - null if unknown
    function Load(const aName: RawUtf8): variant;
    /// what a graph was at a version, as Load gives it - null if unknown
    function LoadVersion(const aName: RawUtf8; aVersion: integer): variant;
    /// the last versions of a graph without what it was, last one first
    function Versions(const aName: RawUtf8; aLimit: integer): variant;
    function Prune(aKeep: integer): integer;
  end;

/// who changes a graph, for the methods of TGraphWriter
function GraphBy(const aAuthor: RawUtf8; const aOrigin: RawUtf8 = '';
  aBase: integer = GRAPH_ANY_VERSION): TGraphBy;


implementation

function GraphBy(const aAuthor, aOrigin: RawUtf8; aBase: integer): TGraphBy;
begin
  result.Author := aAuthor;
  result.Origin := TrimU(aOrigin);
  if result.Origin = '' then
    result.Origin := GRAPH_EDITOR;
  Utf8TruncateToLength(result.Origin, GRAPH_ORIGIN_MAX);
  result.Base := aBase;
end;

// a stored graph, with the number of its version
function Written(const aJson: RawUtf8; aVersion: integer): variant;
begin
  // a number is still a number once it is saved again
  result := _Json(aJson, JSON_FAST_FLOAT);
  if _Safe(result)^.IsObject then
    _Safe(result)^.AddOrUpdateValue('version', aVersion);
end;


{ TGraphWriter }

constructor TGraphWriter.Create(const aGraphs: IGraphRepository;
  const aVersions: IGraphVersions; aRegistry: TNodeRegistry);
begin
  inherited Create;
  fLock.Init;
  fGraphs := aGraphs;
  fVersions := aVersions;
  fRegistry := aRegistry;
end;

destructor TGraphWriter.Destroy;
begin
  fLock.Done;
  inherited Destroy;
end;

procedure TGraphWriter.Need(const aName: RawUtf8; aGraph: TOrmGraph);
begin
  if not fVersions.Current(aName, aGraph) then
    EGraph.RaiseUtf8('Unknown graph [%]', [aName]);
end;

procedure TGraphWriter.CheckBase(const aName: RawUtf8; aGraph: TOrmGraph;
  aBase: integer);
begin
  if (aBase < 0) or
     (aBase = aGraph.Version) then
    exit;
  if aGraph.IDValue = 0 then
    EGraph.RaiseUtf8('[%] was removed since its version % was read', [aName,
      aBase]);
  EGraph.RaiseUtf8('[%] changed: it is at version %, and version % was read. ' +
    'Load it again before writing it', [aName, aGraph.Version, aBase]);
end;

function TGraphWriter.Change(const aBy: TGraphBy;
  aRestored: integer): TOrmGraphVersion;
begin
  result := TOrmGraphVersion.Create;
  result.Author := aBy.Author;
  result.Origin := aBy.Origin;
  result.Restored := aRestored;
end;

function TGraphWriter.Put(aGraph: TOrmGraph; const aDefinition,
  aDraft: RawUtf8; const aBy: TGraphBy; aRestored: integer): integer;
var
  version: TOrmGraphVersion;
begin
  version := nil;
  try
    // an editor saves before each run: what did not change is no new version
    if (aGraph.Version = 0) or
       (aRestored > 0) or
       (aGraph.Definition <> aDefinition) or
       (aGraph.Draft <> aDraft) then
      version := Change(aBy, aRestored);
    aGraph.Definition := aDefinition;
    aGraph.Draft := aDraft;
    fVersions.Store(aGraph, version);
    result := aGraph.Version;
  finally
    version.Free;
  end;
end;

function TGraphWriter.Write(const aName, aJson: RawUtf8; const aBy: TGraphBy;
  aRestored: integer): integer;
var
  graph: TOrmGraph;
begin
  graph := TOrmGraph.Create;
  try
    fVersions.Current(aName, graph);
    CheckBase(aName, graph, aBy.Base);
    graph.Name := aName;
    if graph.Active and
       (graph.Definition <> aJson) then
      // its triggers go on with what was published
      result := Put(graph, graph.Definition, aJson, aBy, aRestored)
    else
      result := Put(graph, aJson, '', aBy, aRestored);
  finally
    graph.Free;
  end;
end;

function TGraphWriter.Save(const aName: RawUtf8; const aGraph: variant;
  const aBy: TGraphBy): integer;
var
  g: TGraphDef;
  json: RawUtf8;
begin
  if TrimU(aName) = '' then
    EGraph.RaiseU('A graph needs a name');
  if PosExChar('/', aName) > 0 then
    EGraph.RaiseUtf8('[%] should not contain a slash', [aName]);
  g := TGraphDef.Create;
  try
    g.FromVariant(aGraph);
    json := g.ToJson;
  finally
    g.Free;
  end;
  fLock.Lock;
  try
    result := Write(aName, json, aBy);
  finally
    fLock.UnLock;
  end;
end;

function TGraphWriter.Publish(const aName: RawUtf8;
  const aBy: TGraphBy): integer;
var
  graph: TOrmGraph;
  g: TGraphDef;
  errors: TRawUtf8DynArray;
begin
  graph := TOrmGraph.Create;
  g := TGraphDef.Create;
  fLock.Lock;
  try
    if not fVersions.Current(aName, graph) or
       (graph.Draft = '') then
      EGraph.RaiseUtf8('[%] has nothing to publish', [aName]);
    CheckBase(aName, graph, aBy.Base);
    g.FromJson(graph.Draft);
    errors := ValidateGraph(g, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
    result := Put(graph, graph.Draft, '', aBy);
  finally
    fLock.UnLock;
    g.Free;
    graph.Free;
  end;
end;

function TGraphWriter.Discard(const aName: RawUtf8;
  const aBy: TGraphBy): integer;
var
  graph: TOrmGraph;
begin
  graph := TOrmGraph.Create;
  fLock.Lock;
  try
    Need(aName, graph);
    CheckBase(aName, graph, aBy.Base);
    result := Put(graph, graph.Definition, '', aBy);
  finally
    fLock.UnLock;
    graph.Free;
  end;
end;

procedure TGraphWriter.Activate(const aName: RawUtf8; aActive: boolean;
  const aBy: TGraphBy);
var
  graph: TOrmGraph;
  version: TOrmGraphVersion;
begin
  graph := TOrmGraph.Create;
  version := nil;
  fLock.Lock;
  try
    Need(aName, graph);
    graph.Active := aActive;
    // nothing starts it any more: what was written of it is what it is
    if not aActive and
       (graph.Draft <> '') then
    begin
      graph.Definition := graph.Draft;
      graph.Draft := '';
      version := Change(aBy, {restored=}0);
    end;
    // what came while it was not active is not new
    fVersions.Activate(graph, version);
  finally
    fLock.UnLock;
    version.Free;
    graph.Free;
  end;
end;

function TGraphWriter.Restore(const aName: RawUtf8; aVersion: integer;
  const aBy: TGraphBy): integer;
var
  version: TOrmGraphVersion;
begin
  version := TOrmGraphVersion.Create;
  fLock.Lock;
  try
    if not fVersions.Load(aName, aVersion, version) then
      EGraph.RaiseUtf8('[%] has no version %', [aName, aVersion]);
    result := Write(aName, version.Definition, aBy, aVersion);
  finally
    fLock.UnLock;
    version.Free;
  end;
end;

function TGraphWriter.Remove(const aName: RawUtf8): boolean;
begin
  fLock.Lock;
  try
    result := fGraphs.DeleteGraph(aName);
  finally
    fLock.UnLock;
  end;
end;

function TGraphWriter.Load(const aName: RawUtf8): variant;
var
  graph: TOrmGraph;
begin
  SetVariantNull(result);
  graph := TOrmGraph.Create;
  try
    if not fVersions.Current(aName, graph) then
      exit;
    // what is being written of it, if it is not what it executes
    if graph.Draft <> '' then
      result := Written(graph.Draft, graph.Version)
    else
      result := Written(graph.Definition, graph.Version);
  finally
    graph.Free;
  end;
end;

function TGraphWriter.LoadVersion(const aName: RawUtf8;
  aVersion: integer): variant;
var
  version: TOrmGraphVersion;
begin
  SetVariantNull(result);
  version := TOrmGraphVersion.Create;
  try
    if fVersions.Load(aName, aVersion, version) then
      result := Written(version.Definition, version.Number);
  finally
    version.Free;
  end;
end;

function TGraphWriter.Versions(const aName: RawUtf8; aLimit: integer): variant;
var
  list: TOrmGraphVersionObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  list := fVersions.List(aName, aLimit);
  try
    for i := 0 to high(list) do
      TDocVariantData(result).AddItem(_ObjFast([
        'number', list[i].Number,
        'savedAt', list[i].SavedAt,
        'author', list[i].Author,
        'origin', list[i].Origin,
        'draft', list[i].Draft,
        'restored', list[i].Restored]));
  finally
    ObjArrayClear(list);
  end;
end;

function TGraphWriter.Prune(aKeep: integer): integer;
begin
  result := fVersions.Prune(aKeep);
end;

end.