/// a node which executes another stored graph
// - part of the mormot2-graphs project
unit harness.app.subgraph;

{
  *****************************************************************************

    graph.run executes a stored graph as one node of another graph, once, or
    once for each item of a list: this is how a graph loops.

    Each execution has its own journal, named after the journal and the node
    which called it, so it is resumed as any other graph. A change in the
    called graph, or in a graph it calls, executes the node again.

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
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.flow,
  harness.app.graph,
  harness.app.graph.guard;

const
  /// how many graphs may call each other, a graph calling itself included
  SUBGRAPH_MAX_DEPTH = 8;

type
  /// graph.run
  // - its output is the output of the last node of the called graph, or an
  // object with one member per last node if there are several, and an array
  // of these when it is executed for each item
  TSubGraphNode = class(TNodeKind)
  protected
    fGraphs: IGraphRepository;
    fFlows: IFlowRepository;
    fRegistry: TNodeRegistry;
    fStampLock: TLightLock;
    fStamping: TRawUtf8DynArray;
    function DeepStamp(const aName: RawUtf8; aDepth: integer): RawUtf8;
    function Loop(const aName: RawUtf8; var aChain: TRawUtf8DynArray): boolean;
    function RunOne(aRun: TNodeRun; aDef: TGraphDef;
      const aGraph, aFlow: RawUtf8; const aInput: variant;
      aFollow: TObject): variant;
  public
    /// aRegistry is not owned, and is the one this kind is registered to
    constructor Create(const aGraphs: IGraphRepository;
      const aFlows: IFlowRepository; aRegistry: TNodeRegistry); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    function Stamp(const aParams: variant): RawUtf8; override;
    property Graphs: IGraphRepository read fGraphs;
    /// Execute the exact definition just admitted by the tool policy.
    function RunTool(aRun: TNodeRun; aDef: TGraphDef;
      const aGraph, aCallKey: RawUtf8; const aInput: variant): variant;
  end;


implementation

type
  /// tells the owner of a run what the nodes of a called graph become
  TSubFollower = class(TGraphOwner)
  public
    Owner: TGraphOwner;
    Parent, Graph: RawUtf8;
    Item: integer;
    procedure Node(const aNode: TGraphNodeResult);
    procedure ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
      const aNode: TGraphNodeResult); override;
    function AskUser(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean; override;
    procedure AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8); override;
  end;

procedure TSubFollower.AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8);
var
  where: RawUtf8;
begin
  // who follows the run is told where its agent works
  if Item >= 0 then
    FormatUtf8('%#%/%', [Parent, Item, aNode], where)
  else
    FormatUtf8('%/%', [Parent, aNode], where);
  Owner.AgentDoes(where, aWhat, aTool, aText);
end;

function TSubFollower.AskUser(const aNode, aMessage: RawUtf8;
  aTimeoutSeconds: integer; out aNote: RawUtf8): boolean;
var
  where: RawUtf8;
begin
  // who follows the run is asked, and is told where the question comes from
  if Item >= 0 then
    FormatUtf8('%#%/%', [Parent, Item, aNode], where)
  else
    FormatUtf8('%/%', [Parent, aNode], where);
  result := Owner.AskUser(where, aMessage, aTimeoutSeconds, aNote);
end;

procedure TSubFollower.Node(const aNode: TGraphNodeResult);
begin
  Owner.ChildNode(Parent, Graph, Item, aNode);
end;

procedure TSubFollower.ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
  const aNode: TGraphNodeResult);
begin
  // a graph called by the called graph: both nodes say where
  Owner.ChildNode(Parent + '/' + aParent, aGraph, aItem, aNode);
end;

constructor TSubGraphNode.Create(const aGraphs: IGraphRepository;
  const aFlows: IFlowRepository; aRegistry: TNodeRegistry);
begin
  inherited Create('graph.run', 'Run a graph',
    'Executes another graph, once or for each item', 'Logic',
    'media-playlist-repeat-symbolic', 'purple');
  fInfo.Harmless := true;
  Help([
    'Runs another stored graph and gives what that run gave. Input is what this graph receives as the payload of its start.',
    '',
    'once: one run. for each item: Input is a list, the graph runs once for each item and a list of the results is given. This is how a graph loops.']);
  fGraphs := aGraphs;
  fFlows := aFlows;
  fRegistry := aRegistry;
  AddInput('in', 'Input');
  AddOutput('out', 'Result');
  AddField('graph', 'Graph');
  AddField('input', 'Input', nfJson, '{{in}}');
  AddField('mode', 'Mode', nfChoice, 'once', 'once,for each item');
  Required(['graph']);
end;

function TSubGraphNode.Loop(const aName: RawUtf8;
  var aChain: TRawUtf8DynArray): boolean;
var
  json, called: RawUtf8;
  def: TGraphDef;
  i: PtrInt;
begin
  // true if aName is called again by what it calls: aChain is then how
  result := FindRawUtf8(aChain, aName) >= 0;
  AddRawUtf8(aChain, aName);
  if result or
     not fGraphs.LoadGraph(aName, json) then
    exit;
  def := TGraphDef.Create;
  try
    try
      def.FromJson(json);
    except
      exit;
    end;
    for i := 0 to high(def.Nodes) do
      if def.Nodes[i].Kind = fInfo.Id then
      begin
        called := TrimU(_Safe(def.Nodes[i].Params)^.U['graph']);
        // a name which is computed is only known when it runs
        if (called <> '') and
           (PosEx('{{', called) = 0) and
           Loop(called, aChain) then
        begin
          result := true;
          exit;
        end;
      end;
  finally
    def.Free;
  end;
  SetLength(aChain, length(aChain) - 1);
end;

function TSubGraphNode.DeepStamp(const aName: RawUtf8;
  aDepth: integer): RawUtf8;
var
  json: RawUtf8;
  def: TGraphDef;
  doc: variant;
  nodes: PDocVariantData;
  i: PtrInt;
begin
  result := '';
  if (aDepth > SUBGRAPH_MAX_DEPTH) or
     (FindRawUtf8(fStamping, aName) >= 0) or
     not fGraphs.LoadGraph(aName, json) then
    exit;
  // each graph once, and not where its nodes are drawn
  AddRawUtf8(fStamping, aName);
  doc := _Json(json, JSON_FAST_FLOAT);
  nodes := _Safe(_Safe(doc)^.Value['nodes']);
  for i := 0 to nodes^.Count - 1 do
    _Safe(nodes^.Values[i])^.Delete('layout');
  result := VariantSaveJson(doc);
  def := TGraphDef.Create;
  try
    try
      def.FromJson(json);
    except
      exit;
    end;
    // what this graph calls is a part of what it does
    for i := 0 to high(def.Nodes) do
      if def.Nodes[i].Kind = fInfo.Id then
        result := result + DeepStamp(TrimU(
          _Safe(def.Nodes[i].Params)^.U['graph']), aDepth + 1);
  finally
    def.Free;
  end;
end;

function TSubGraphNode.Stamp(const aParams: variant): RawUtf8;
begin
  fStampLock.Lock;
  try
    fStamping := nil;
    result := DeepStamp(TrimU(_Safe(aParams)^.U['graph']), 1);
    fStamping := nil;
  finally
    fStampLock.UnLock;
  end;
  result := CardinalToHexLower(crc32c(0, pointer(result), length(result)));
end;

function TSubGraphNode.RunOne(aRun: TNodeRun; aDef: TGraphDef;
  const aGraph, aFlow: RawUtf8; const aInput: variant;
  aFollow: TObject): variant;
var
  runner: TGraphRunner;
  flow: TFlow;
  results: TGraphNodeResultDynArray;
  last: TIntegerDynArray;
  i, l: PtrInt;
  final: boolean;
  given: variant;
  parent: TFlow;
  left, limit: double;
begin
  // what started the caller is not what starts this graph
  given := DetachedCopy(aInput);
  if _Safe(given)^.IsObject then
    _Safe(given)^.Delete(TRIGGER_MEMBER);
  runner := TGraphRunner.Create(fRegistry);
  flow := TFlow.Create(fFlows, aFlow, aRun.Cancel);
  try
    runner.Secrets := aRun.Secrets;
    // what is left of the budget of the caller is the budget of this graph
    parent := TFlowContext(aRun.Host).Flow;
    left := TFlowContext(aRun.Host).LeftUsd;
    // what is spent here is told to the caller as it comes
    flow.Outer := TFlowContext(aRun.Host);
    if left < NO_FLOW_LIMIT then
    begin
      if left <= 0 then
        EGraph.RaiseUtf8('[%] is not executed: the budget of % USD is spent',
          [aGraph, parent.MaxUsd]);
      // its own limit counts what its previous executions cost
      flow.MaxUsd := flow.SpentUsd + left;
    end;
    if _Safe(aRun.GraphToolBinding)^.IsObject then
    begin
      limit := GetExtended(pointer(_Safe(aDef.Settings)^.U[GRAPH_MAX_USD]));
      if (limit > 0) and ((flow.MaxUsd <= 0) or (limit < flow.MaxUsd)) then
        flow.MaxUsd := limit;
    end;
    if aFollow = nil then
      results := runner.Execute(aDef, flow, given)
    else
      results := runner.Execute(aDef, flow, given, TSubFollower(aFollow).Node,
        aFollow);
    for i := 0 to high(results) do
      if not results[i].Resumed then
      begin
        aRun.Usd := aRun.Usd + results[i].Usd;
        if not results[i].Priced then
          aRun.Priced := false;
      end;
    for i := 0 to high(results) do
      if results[i].State = gnFailed then
        EGraph.RaiseUtf8('[%] failed at [%]: %', [aGraph, results[i].Id,
          results[i].Error]);
    for i := 0 to high(results) do
      if results[i].State <> gnCompleted then
        if results[i].State <> gnSkipped then
          EGraph.RaiseUtf8('[%] did not execute [%]: %', [aGraph,
            results[i].Id, results[i].Error]);
    // what it gives is what its last nodes gave
    last := nil;
    for i := 0 to high(aDef.Nodes) do
    begin
      final := results[i].State = gnCompleted;
      for l := 0 to high(aDef.Links) do
        if aDef.Links[l].Source = aDef.Nodes[i].Id then
          final := false;
      if final then
        AddInteger(last, i);
    end;
    if length(last) = 1 then
      result := results[last[0]].Output
    else
    begin
      result := _ObjFast([]);
      for i := 0 to high(last) do
        TDocVariantData(result).AddValue(results[last[i]].Id,
          results[last[i]].Output);
    end;
  finally
    flow.Free;
    runner.Free;
  end;
end;

function TSubGraphNode.RunTool(aRun: TNodeRun; aDef: TGraphDef;
  const aGraph, aCallKey: RawUtf8; const aInput: variant): variant;
var
  owner: TObject;
  id, journal: RawUtf8;
  follow: TSubFollower;
begin
  if not (aRun.Host is TFlowContext) or
     not CurrentGraphNode(owner, id) or
     not (owner is TGraphOwner) or
     TGraphOwner(owner).ToApprove or
     (owner is TSubFollower) or (id <> aRun.NodeId) then
    EGraph.RaiseU('A graph tool needs an approved parent run');
  follow := TSubFollower.Create;
  try
    follow.Owner := TGraphOwner(owner);
    follow.Graph := aGraph;
    follow.Item := -1;
    // Two calls to the same graph must not answer each other's questions.
    follow.Parent := FormatUtf8('%/%/%', [id, aGraph, aCallKey]);
    journal := FormatUtf8('%/%/@tool/%',
      [TFlowContext(aRun.Host).Flow.Name, id, aCallKey]);
    result := RunOne(aRun, aDef, aGraph, journal, aInput, follow);
  finally
    follow.Free;
  end;
end;

procedure TSubGraphNode.Execute(aRun: TNodeRun);
var
  name, base, json: RawUtf8;
  def: TGraphDef;
  errors, chain: TRawUtf8DynArray;
  input: variant;
  items: PDocVariantData;
  i, depth: PtrInt;
  owner: TObject;
  toapprove, caller: boolean;
  id: RawUtf8;
  follow: TSubFollower;
begin
  name := TrimU(aRun.Param('graph'));
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs the journal of its run', [self]);
  FormatUtf8('%/%', [TFlowContext(aRun.Host).Flow.Name, aRun.NodeId], base);
  // each graph inside a graph adds its node to the name of the journal
  depth := 0;
  for i := 1 to length(base) do
    if base[i] = '/' then
      inc(depth);
  if depth > SUBGRAPH_MAX_DEPTH * 2 + 2 then
    EGraph.RaiseUtf8('[%] is called from too many graphs: does it call ' +
      'itself?', [name]);
  chain := nil;
  if Loop(name, chain) then
    EGraph.RaiseUtf8('[%] calls itself: %', [name,
      RawUtf8ArrayToCsv(chain, ' > ')]);
  if not fGraphs.LoadExecuted(name, {draft=}false, json, toapprove) then
    EGraph.RaiseUtf8('Unknown graph [%]', [name]);
  // who follows this run is told what the called graph does
  caller := false;
  follow := nil;
  if CurrentGraphNode(owner, id) and
     (owner is TGraphOwner) then
  begin
    caller := TGraphOwner(owner).ToApprove;
    follow := TSubFollower.Create;
    follow.Owner := TGraphOwner(owner);
    // so are the graphs it calls in turn
    follow.ToApprove := caller;
    follow.Parent := id;
    follow.Graph := name;
    follow.Item := -1;
  end;
  def := TGraphDef.Create;
  try
    def.FromJson(json);
    CheckCalled(caller, toapprove, name, def, fRegistry, fGraphs);
    // A subgraph does not carry its caller's catalogue identity.
    for i := 0 to high(def.Nodes) do
      if IdemPropNameU(def.Nodes[i].Kind, 'swarm') or
         (IdemPropNameU(def.Nodes[i].Kind, 'agent') and
          (TrimU(_Safe(def.Nodes[i].Params)^.U['agentRef']) <> '')) then
        EGraph.RaiseU('A subgraph cannot use a private agent');
    errors := ValidateGraph(def, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('[%] is not valid: %', [name,
        RawUtf8ArrayToCsv(errors, '; ')]);
    if not DocGet(aRun.Params, 'input', input) then
      SetVariantNull(input);
    if aRun.Param('mode') = 'for each item' then
    begin
      if not _SafeArray(input, items) then
        EGraph.RaiseU('The input should be an array, to run for each item');
      aRun.Output := _ArrFast([]);
      for i := 0 to items^.Count - 1 do
      begin
        if (aRun.Cancel <> nil) and
           aRun.Cancel.Cancelled then
          EGraphFailure.RaiseCancelled;
        if follow <> nil then
          follow.Item := i;
        TDocVariantData(aRun.Output).AddItem(RunOne(aRun, def, name,
          FormatUtf8('%/%', [base, i]), items^.Values[i], follow));
      end;
    end
    else
      aRun.Output := RunOne(aRun, def, name, base, input, follow);
  finally
    follow.Free;
    def.Free;
  end;
end;

end.
