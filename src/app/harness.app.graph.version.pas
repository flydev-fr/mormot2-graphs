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

    What an agent writes has to be approved. A user approves what a graph is
    by saving, restoring or publishing it, or by Approve - and what an agent
    writes next has to be approved again.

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

const
  /// a user writes a graph which another one keeps for itself
  GRAPH_TAKEN = 'The name [%] is taken: choose another one';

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
    /// who owns a graph which is not stored yet, and sees no graph which
    // another user keeps for itself
    // - '' for who sees them all, and writes graphs which belong to nobody
    Owner: RawUtf8;
  end;
  PGraphBy = ^TGraphBy;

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
      aToApprove, aDraftToApprove: boolean; const aBy: TGraphBy;
      aRestored: integer = 0): integer;
    procedure Approved(aGraph: TOrmGraph; const aBy: TGraphBy);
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
    /// a user approves what an agent wrote
    // - aBy.Base is the version which was read: it is required, or something
    // which nobody read could be approved
    procedure Approve(const aName: RawUtf8; const aBy: TGraphBy);
    /// what was written of an active graph becomes what it executes
    function Publish(const aName: RawUtf8; const aBy: TGraphBy): integer;
    /// forget what was written of an active graph since it was published
    function Discard(const aName: RawUtf8; const aBy: TGraphBy): integer;
    /// let the triggers of a graph start it, or not
    // - they do not start what an agent wrote and nobody approved
    procedure Activate(const aName: RawUtf8; aActive: boolean;
      const aBy: TGraphBy);
    /// write again what a graph was at a version
    function Restore(const aName: RawUtf8; aVersion: integer;
      const aBy: TGraphBy): integer;
    /// remove a graph with its versions - false if there is no such graph
    function Remove(const aName: RawUtf8): boolean;
    /// what is written of a graph, with its "version" - null if unknown
    // - and "approved": false if an agent wrote it and nobody approved it
    // - and "runByAgents": true if a user lets the agents start it
    function Load(const aName: RawUtf8): variant;
    /// what a graph was at a version, as Load gives it - null if unknown
    function LoadVersion(const aName: RawUtf8; aVersion: integer): variant;
    /// the last versions of a graph without what it was, last one first
    function Versions(const aName: RawUtf8; aLimit: integer): variant;
    function Prune(aKeep: integer): integer;
  end;

/// who changes a graph, for the methods of TGraphWriter
function GraphBy(const aAuthor: RawUtf8; const aOrigin: RawUtf8 = '';
  aBase: integer = GRAPH_ANY_VERSION; const aOwner: RawUtf8 = ''): TGraphBy;

/// raise EGraph if a graph is not at the version which its writer read
// - aVersion is 0 for a graph which was never written, or is not stored:
// see aStored
procedure CheckGraphBase(const aName: RawUtf8; aStored: boolean;
  aVersion, aBase: integer);


implementation

function GraphBy(const aAuthor, aOrigin: RawUtf8; aBase: integer;
  const aOwner: RawUtf8): TGraphBy;
begin
  result.Author := aAuthor;
  result.Origin := TrimU(aOrigin);
  if result.Origin = '' then
    result.Origin := GRAPH_EDITOR;
  Utf8TruncateToLength(result.Origin, GRAPH_ORIGIN_MAX);
  result.Base := aBase;
  result.Owner := aOwner;
end;

procedure CheckGraphBase(const aName: RawUtf8; aStored: boolean;
  aVersion, aBase: integer);
begin
  if (aBase < 0) or
     (aBase = aVersion) then
    exit;
  if not aStored then
    EGraph.RaiseUtf8('[%] was removed since its version % was read', [aName,
      aBase]);
  EGraph.RaiseUtf8('[%] changed: it is at version %, and version % was read. ' +
    'Load it again before writing it', [aName, aVersion, aBase]);
end;

// a stored graph, with the number of its version
function Written(const aJson: RawUtf8; aVersion: integer;
  aToApprove: boolean): variant;
begin
  // a number is still a number once it is saved again
  result := _Json(aJson, JSON_FAST_FLOAT);
  if not _Safe(result)^.IsObject then
    exit;
  _Safe(result)^.AddOrUpdateValue('version', aVersion);
  if aToApprove then
    _Safe(result)^.AddOrUpdateValue('approved', false);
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
  CheckGraphBase(aName, aGraph.IDValue <> 0, aGraph.Version, aBase);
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
  aDraft: RawUtf8; aToApprove, aDraftToApprove: boolean; const aBy: TGraphBy;
  aRestored: integer): integer;
var
  version: TOrmGraphVersion;
  changed: boolean;
begin
  changed := (aGraph.ToApprove <> aToApprove) or
             (aGraph.DraftToApprove <> aDraftToApprove);
  aGraph.ToApprove := aToApprove;
  aGraph.DraftToApprove := aDraftToApprove;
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
    if changed and
       (version = nil) then
      // a user saved what an agent wrote, as it is
      Approved(aGraph, aBy)
    else
      fVersions.Store(aGraph, version);
    result := aGraph.Version;
  finally
    version.Free;
  end;
end;

procedure TGraphWriter.Approved(aGraph: TOrmGraph; const aBy: TGraphBy);
var
  version: TOrmGraphVersion;
begin
  version := TOrmGraphVersion.Create;
  try
    if not fVersions.Load(aGraph.Name, aGraph.Version, version) then
      FreeAndNil(version)
    else
    begin
      version.ToApprove := false;
      version.ApprovedBy := aBy.Author;
      version.ApprovedAt := UnixMSTimeUtc;
    end;
    fVersions.Approve(aGraph, version);
  finally
    version.Free;
  end;
end;

function TGraphWriter.Write(const aName, aJson: RawUtf8; const aBy: TGraphBy;
  aRestored: integer): integer;
var
  graph: TOrmGraph;
  toapprove: boolean;
begin
  graph := TOrmGraph.Create;
  try
    if not fVersions.Current(aName, graph) then
      // stored with the graph: nobody else ever sees it before
      graph.Owner := aBy.Owner
    else if (aBy.Owner <> '') and
            (graph.Owner <> '') and
            not graph.Shared and
            not IdemPropNameU(graph.Owner, aBy.Owner) then
      // it may have been stored since the caller looked at this name
      EGraph.RaiseUtf8(GRAPH_TAKEN, [aName]);
    CheckBase(aName, graph, aBy.Base);
    // what a user writes is approved - an agent takes nothing back from what
    // is there by writing it again
    toapprove := IsAgentOrigin(aBy.Origin);
    if toapprove and
       (aRestored = 0) and
       (graph.IDValue <> 0) then
      if graph.Definition = aJson then
        toapprove := graph.ToApprove
      else if graph.Draft = aJson then
        toapprove := graph.DraftToApprove;
    graph.Name := aName;
    if graph.Active and
       (graph.Definition <> aJson) then
      // its triggers go on with what was published
      result := Put(graph, graph.Definition, aJson, graph.ToApprove,
        toapprove, aBy, aRestored)
    else
      result := Put(graph, aJson, '', toapprove, false, aBy, aRestored);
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

procedure TGraphWriter.Approve(const aName: RawUtf8; const aBy: TGraphBy);
var
  graph: TOrmGraph;
begin
  if aBy.Base < 0 then
    EGraph.RaiseUtf8('The approval of [%] should say the version which was ' +
      'read', [aName]);
  if IsAgentOrigin(aBy.Origin) then
    EGraph.RaiseUtf8('Only a user may approve [%]', [aName]);
  graph := TOrmGraph.Create;
  fLock.Lock;
  try
    Need(aName, graph);
    CheckBase(aName, graph, aBy.Base);
    if graph.Draft <> '' then
    begin
      // what it executes meanwhile is another graph
      if not graph.DraftToApprove then
        exit;
      graph.DraftToApprove := false;
    end
    else
    begin
      if not graph.ToApprove then
        exit;
      graph.ToApprove := false;
    end;
    Approved(graph, aBy);
  finally
    fLock.UnLock;
    graph.Free;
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
    // who publishes it approves it, unless it is an agent
    result := Put(graph, graph.Draft, '', IsAgentOrigin(aBy.Origin) and
      graph.DraftToApprove, false, aBy);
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
    result := Put(graph, graph.Definition, '', graph.ToApprove, false, aBy);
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
    if aActive and
       graph.ToApprove then
      EGraph.RaiseUtf8('An agent wrote version % of [%], and nobody approved ' +
        'it: approve it, or save it, before its triggers start it',
        [graph.Version, aName]);
    graph.Active := aActive;
    // nothing starts it any more: what was written of it is what it is
    if not aActive and
       (graph.Draft <> '') then
    begin
      graph.Definition := graph.Draft;
      graph.Draft := '';
      graph.ToApprove := graph.DraftToApprove;
      graph.DraftToApprove := false;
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
      result := Written(graph.Draft, graph.Version, graph.DraftToApprove)
    else
      result := Written(graph.Definition, graph.Version, graph.ToApprove);
    if graph.RunByAgents and
       _Safe(result)^.IsObject then
      _Safe(result)^.AddOrUpdateValue('runByAgents', true);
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
      result := Written(version.Definition, version.Number,
        version.ToApprove);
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
        'restored', list[i].Restored,
        'approved', not list[i].ToApprove,
        'approvedBy', list[i].ApprovedBy,
        'approvedAt', list[i].ApprovedAt]));
  finally
    ObjArrayClear(list);
  end;
end;

function TGraphWriter.Prune(aKeep: integer): integer;
begin
  result := fVersions.Prune(aKeep);
end;

end.