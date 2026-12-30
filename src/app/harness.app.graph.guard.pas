/// what a graph which an agent wrote may execute before a user approves it
// - part of the harness2-pascal project
unit harness.app.graph.guard;

{
  *****************************************************************************

    A graph which an agent wrote is the graph of someone else. Until a user
    approves it, it may only compute, wait and call public addresses: it is
    not executed if it names a secret or a credential, sends a mail, runs a
    program or an agent, calls a tool, or reads or writes a file.

    - NeedsApproval: what is not harmless in a graph
    - CheckExecuted: what is refused when a run starts
    - CheckCalled: what is refused when a graph calls another one

    A kind of node which does not say that it is harmless is not: a new kind
    needs nothing here to be refused.

    A graph which was approved only calls what was approved: an agent may not
    change what it does by writing one of the graphs it calls.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.graph.mask;

const
  /// the kind which calls another graph - see harness.app.subgraph
  KIND_SUBGRAPH = 'graph.run';

/// what a graph does which needs the approval of a user - nil if it is
// harmless
// - one line per reason, which names the node: a secret, a credential, a kind
// which is not harmless, a graph it calls which is not harmless
// - it does not say who wrote the graph
function NeedsApproval(aGraph: TGraphDef; aRegistry: TNodeRegistry;
  const aGraphs: IGraphRepository): TRawUtf8DynArray;

/// raise EGraph if a graph which an agent wrote may not be executed yet
procedure CheckExecuted(const aName: RawUtf8; aGraph: TGraphDef;
  aRegistry: TNodeRegistry; const aGraphs: IGraphRepository);

/// raise EGraph if a graph may not call another one
// - aCallerToApprove and aToApprove are true for the graph of an agent which
// was not approved: the one which calls, and the one which is called
procedure CheckCalled(aCallerToApprove, aToApprove: boolean;
  const aName: RawUtf8; aGraph: TGraphDef; aRegistry: TNodeRegistry;
  const aGraphs: IGraphRepository);


implementation

type
  /// reads a graph, then the ones it calls
  TGuard = class
  public
    Registry: TNodeRegistry;
    Graphs: IGraphRepository;
    Catalog: variant;
    /// each graph is read once, whatever calls it
    Known: TRawUtf8DynArray;
    function Reasons(aGraph: TGraphDef): TRawUtf8DynArray;
    function Called(const aName: RawUtf8; out aWhy: RawUtf8): boolean;
  end;

function TGuard.Called(const aName: RawUtf8; out aWhy: RawUtf8): boolean;
var
  json: RawUtf8;
  toapprove: boolean;
  def: TGraphDef;
begin
  // true if aName is harmless - what it does is not told: who asks may not
  // see this graph
  result := true;
  if (aName = '') or
     (FindPropName(Known, aName) >= 0) then
    exit;
  AddRawUtf8(Known, aName);
  // an unknown graph does nothing: it is read again when it is called
  if not Graphs.LoadExecuted(aName, {draft=}false, json, toapprove) then
    exit;
  def := TGraphDef.Create;
  try
    try
      def.FromJson(json);
      result := Reasons(def) = nil;
    except
      result := false;
    end;
  finally
    def.Free;
  end;
  if not result then
    FormatUtf8('calls the graph [%], which is not harmless', [aName], aWhy);
end;

function TGuard.Reasons(aGraph: TGraphDef): TRawUtf8DynArray;
var
  mask: TGraphMask;
  info: TNodeKindInfo;
  kind: INodeKind;
  name, why: RawUtf8;
  i, f: PtrInt;

  procedure Add(const aFormat: RawUtf8; const aArgs: array of const);
  begin
    AddRawUtf8(result, FormatUtf8('[%] ', [aGraph.Nodes[i].Id]) +
      FormatUtf8(aFormat, aArgs));
  end;

begin
  result := nil;
  for i := 0 to high(aGraph.Nodes) do
  begin
    kind := Registry.Find(aGraph.Nodes[i].Kind);
    if kind = nil then
    begin
      Add('is of the unknown kind [%]', [aGraph.Nodes[i].Kind]);
      continue;
    end;
    info := kind.Info;
    if not info.Harmless then
      Add('is of the kind [%], which does more than compute', [info.Id]);
    for f := 0 to high(info.Fields) do
      if info.Fields[f].Kind in [nfSecret, nfCredential] then
      begin
        name := TrimU(_Safe(aGraph.Nodes[i].Params)^.U[info.Fields[f].Name]);
        if name <> '' then
          // maybe the secret itself, where its name should be
          Add('uses the % [%]', [ToText(info.Fields[f].Kind), MaskText(name)]);
      end;
    if info.Id <> KIND_SUBGRAPH then
      continue;
    name := TrimU(_Safe(aGraph.Nodes[i].Params)^.U['graph']);
    if PosEx('{{', name) > 0 then
      Add('computes the name of the graph it calls', [])
    else if not Called(name, why) then
      Add('%', [why]);
  end;
  // a secret which was typed anywhere
  if VarIsEmpty(Catalog) then
    Catalog := ToVariant(Registry.Catalog);
  mask := TGraphMask.Create(Catalog);
  try
    mask.Hide(aGraph.ToVariant);
    if mask.Paths <> nil then
      AddRawUtf8(result, FormatUtf8('a secret seems to be written in %',
        [RawUtf8ArrayToCsv(mask.Paths, ', ')]));
  finally
    mask.Free;
  end;
  // and what it starts when it fails
  name := TrimU(_Safe(aGraph.Settings)^.U[GRAPH_ON_FAILURE]);
  if not Called(name, why) then
    AddRawUtf8(result, FormatUtf8('when it fails, it %', [why]));
end;

function NeedsApproval(aGraph: TGraphDef; aRegistry: TNodeRegistry;
  const aGraphs: IGraphRepository): TRawUtf8DynArray;
var
  guard: TGuard;
begin
  guard := TGuard.Create;
  try
    guard.Registry := aRegistry;
    guard.Graphs := aGraphs;
    result := guard.Reasons(aGraph);
  finally
    guard.Free;
  end;
end;

procedure CheckExecuted(const aName: RawUtf8; aGraph: TGraphDef;
  aRegistry: TNodeRegistry; const aGraphs: IGraphRepository);
var
  why: TRawUtf8DynArray;
begin
  why := NeedsApproval(aGraph, aRegistry, aGraphs);
  if why <> nil then
    EGraph.RaiseUtf8('An agent wrote [%] and no user approved it since, so ' +
      'it is not executed: %. A user should read it, then approve it or save ' +
      'it', [aName, RawUtf8ArrayToCsv(why, '; ')]);
end;

procedure CheckCalled(aCallerToApprove, aToApprove: boolean;
  const aName: RawUtf8; aGraph: TGraphDef; aRegistry: TNodeRegistry;
  const aGraphs: IGraphRepository);
begin
  if aCallerToApprove then
  begin
    // whoever wrote what it calls
    if NeedsApproval(aGraph, aRegistry, aGraphs) <> nil then
      EGraph.RaiseUtf8('[%] is not harmless: a graph which an agent wrote ' +
        'may not call it before a user approves this graph', [aName]);
  end
  else if aToApprove then
    EGraph.RaiseUtf8('An agent wrote [%] and no user approved it since: a ' +
      'graph which was approved does not call it. A user should read it, ' +
      'then approve it or save it', [aName]);
end;

end.
