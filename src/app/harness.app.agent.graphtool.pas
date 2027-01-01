/// the graphs an agent node calls as its tools
// - part of the mormot2-graphs project
unit harness.app.agent.graphtool;

{
  *****************************************************************************

    - TAgentGraphTools: the graphs which a node pinned, as the ILlmToolbox of
      its agent, for one execution of this node
    - GraphToolbox: the one of a node, nil when it pinned none

    A model is told the name, the description and the input schema which the
    graph published, and nothing else. What it gives is one strict JSON
    object which follows this schema; the graph is admitted again before each
    call, executed as it was admitted, and what it gave follows its output
    schema and is masked before the model reads it.

    Nothing of a refusal nor of a failure is said to the model: why is in the
    run of the graph, for its user.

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
  mormot.core.variants,
  mormot.crypt.core,
  mormot.ai.llm.types,
  mormot.ai.agent,
  harness.dom.agent.output,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.agent.validation,
  harness.app.graph.mask,
  harness.app.graph.guard,
  harness.app.graph.toolpolicy,
  harness.app.subgraph;

const
  /// how many times an execution of a node may call its graphs, refused
  // calls included
  MAX_GRAPH_TOOL_CALLS = 64;
  /// the length of the arguments of a call, and of what a graph gives, in
  // bytes of JSON
  MAX_GRAPH_TOOL_ARGS = 65536;
  MAX_GRAPH_TOOL_RESULT = 65536;

type
  /// one graph of a node, as its policy bound it
  TAgentGraphTool = record
    /// what a model calls, and the graph it is
    Name, Graph: RawUtf8;
    /// the binding as it was admitted when the run started
    Binding: variant;
    /// the schemas its graph published
    Input, Output: TAgentOutputPolicy;
    /// how many calls had arguments its schema accepts
    Calls: integer;
  end;

  /// the pinned graphs of one execution of an agent node
  // - not to be kept after the node ended: it holds its TNodeRun
  // - whatever is raised is an EAgentTool whose message is one of a few
  // fixed sentences: TAgentRunner gives it to the model
  TAgentGraphTools = class(TInterfacedObject, ILlmToolbox)
  protected
    fRun: TNodeRun;
    fRegistry: TNodeRegistry;
    fSub: TSubGraphNode;
    fKeep: INodeKind; // fSub stays alive
    fUser: RawUtf8;
    fTools: array of TAgentGraphTool;
    fList: TLlmToolDynArray;
    fCatalog: variant;
    fLock: TLightLock;
    fCalls: integer;
    procedure Add(const aBinding: variant);
    function Stopped: boolean;
    function CallKey(const aTool: TAgentGraphTool; aOrdinal: integer;
      const aInput: variant): RawUtf8;
    /// raise an exception if this graph is not a tool of this user any more
    // - aDef is empty, and receives what Run will execute
    procedure Admit(const aBinding: variant; aDef: TGraphDef); virtual;
    /// what the admitted graph gives for this input
    function Run(aDef: TGraphDef; const aGraph, aCallKey: RawUtf8;
      const aInput: variant): variant; virtual;
  public
    /// aRun.GraphToolBinding is {"user":..,"tools":[..]}, each tool as
    // BindGraphTools gave it
    // - raise EGraph if these are not the bindings of distinct graphs
    // - aRegistry and aSub are not owned
    constructor Create(aRun: TNodeRun; aRegistry: TNodeRegistry;
      aSub: TSubGraphNode); reintroduce;
    // ILlmToolbox methods
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;

/// the graphs which this execution of a node may call, as tools of its agent
// - nil when the node pinned none
// - raise EGraph if aRegistry has no graph.run to execute them, or if the
// bindings are not valid
function GraphToolbox(aRun: TNodeRun; aRegistry: TNodeRegistry): ILlmToolbox;


implementation

const
  // all a model is ever told of what went wrong
  ERR_UNKNOWN = 'unknown tool';
  ERR_NOT_EXECUTED = 'not executed';
  ERR_NO_CALL = 'no call of a graph is left in this execution';
  ERR_TOO_LONG = 'the arguments are too long';
  ERR_ARGUMENTS = 'invalid arguments: %';
  ERR_UNAVAILABLE = 'this tool is not available';
  ERR_FAILED = 'this tool failed';
  ERR_RESULT = 'this tool gave an invalid result';

/// true if an object has this member, whatever its case
function HasMember(const aObject: variant; const aName: RawUtf8): boolean;
var
  doc: PDocVariantData;
  i: PtrInt;
begin
  result := true;
  doc := _Safe(aObject);
  if doc^.IsObject then
    for i := 0 to doc^.Count - 1 do
      if IdemPropNameU(doc^.Names[i], aName) then
        exit;
  result := false;
end;

/// a value as one text, whatever the order of the members of its objects
// - it is only hashed: the same arguments then find the same execution
procedure Canonical(const aValue: variant; var aText: RawUtf8);
var
  doc: PDocVariantData;
  order: TIntegerDynArray;
  one: RawUtf8;
  i, j, k: PtrInt;
begin
  if not _Safe(aValue, doc) then
  begin
    one := VariantSaveJson(aValue);
    aText := FormatUtf8('%%:%', [aText, length(one), one]);
    exit;
  end;
  if doc^.IsArray then
  begin
    aText := FormatUtf8('%[%:', [aText, doc^.Count]);
    for i := 0 to doc^.Count - 1 do
      Canonical(doc^.Values[i], aText);
    aText := aText + ']';
    exit;
  end;
  // an object of an answer has a few members: they are sorted in place
  SetLength(order, doc^.Count);
  for i := 0 to doc^.Count - 1 do
  begin
    j := i;
    while (j > 0) and
          (StrComp(pointer(doc^.Names[order[j - 1]]),
             pointer(doc^.Names[i])) > 0) do
    begin
      order[j] := order[j - 1];
      dec(j);
    end;
    order[j] := i;
  end;
  aText := FormatUtf8('%{%:', [aText, doc^.Count]);
  for i := 0 to high(order) do
  begin
    k := order[i];
    aText := FormatUtf8('%%:%=', [aText, length(doc^.Names[k]), doc^.Names[k]]);
    Canonical(doc^.Values[k], aText);
  end;
  aText := aText + '}';
end;

/// a member of an object, null when it has none
function MemberOf(const aObject: variant; const aName: RawUtf8): variant;
begin
  if not DocGet(aObject, aName, result) then
    SetVariantNull(result);
end;

/// the schema of a binding as the policy of what has to follow it
function PolicyOf(const aSchema: variant; out aPolicy: TAgentOutputPolicy): boolean;
begin
  aPolicy.Rules := '';
  aPolicy.MaxRepairs := 0;
  result := _Safe(aSchema)^.IsObject;
  if not result then
    exit;
  aPolicy.Schema := VariantSaveJson(aSchema);
  result := CheckAgentPolicy(aPolicy) = '';
end;


{ TAgentGraphTools }

constructor TAgentGraphTools.Create(aRun: TNodeRun; aRegistry: TNodeRegistry;
  aSub: TSubGraphNode);
var
  given, tools: PDocVariantData;
  list: variant;
  i: PtrInt;
begin
  inherited Create;
  fRun := aRun;
  fRegistry := aRegistry;
  fSub := aSub;
  fKeep := aSub;
  given := _Safe(aRun.GraphToolBinding);
  fUser := given^.U['user'];
  list := MemberOf(aRun.GraphToolBinding, 'tools');
  if not _SafeArray(list, tools) then
    EGraph.RaiseUtf8('[%] can not call its graphs: they were not bound',
      [aRun.NodeId]);
  if tools^.Count > MAX_GRAPH_TOOLS then
    EGraph.RaiseUtf8('[%] can not call its graphs: they are more than %',
      [aRun.NodeId, MAX_GRAPH_TOOLS]);
  for i := 0 to tools^.Count - 1 do
    Add(tools^.Values[i]);
end;

procedure TAgentGraphTools.Add(const aBinding: variant);
var
  doc: PDocVariantData;
  tool: TAgentGraphTool;
  why: RawUtf8;
  i, n: PtrInt;
begin
  doc := _Safe(aBinding);
  tool.Name := doc^.U['name'];
  tool.Graph := doc^.U['graph'];
  tool.Calls := 0;
  why := '';
  if not doc^.IsObject or
     (TrimU(tool.Graph) = '') or
     (tool.Graph <> TrimU(tool.Graph)) or
     (doc^.I['version'] <= 0) or
     (doc^.I['graphId'] <= 0) then
    why := 'one of them is not a version of a stored graph'
  else if not AllowedGraphToolName(tool.Name) then
    why := 'the tool name is invalid or reserved'
  else if not PolicyOf(MemberOf(aBinding, 'inputSchema'), tool.Input) or
          not PolicyOf(MemberOf(aBinding, 'outputSchema'), tool.Output) then
    FormatUtf8('a schema of the tool of [%] is not one', [tool.Graph], why)
  else if HasMember(MemberOf(MemberOf(aBinding, 'inputSchema'), 'properties'),
            TRIGGER_MEMBER) then
    // a tool is started by its call, never as a trigger would
    FormatUtf8('[%] asks for %, which is not an argument',
      [tool.Graph, TRIGGER_MEMBER], why)
  else
    for i := 0 to high(fTools) do
      if IdemPropNameU(fTools[i].Graph, tool.Graph) then
        FormatUtf8('[%] is there twice', [tool.Graph], why)
      else if IdemPropNameU(fTools[i].Name, tool.Name) then
        FormatUtf8('[%] and [%] have the same name of tool',
          [fTools[i].Graph, tool.Graph], why);
  if why <> '' then
    EGraph.RaiseUtf8('[%] can not call its graphs: %', [fRun.NodeId, why]);
  // what is admitted again is what was bound, whatever becomes of aBinding
  tool.Binding := DetachedCopy(aBinding);
  n := length(fTools);
  SetLength(fTools, n + 1);
  fTools[n] := tool;
  SetLength(fList, n + 1);
  // the graph, its version and what it gives are not for a model
  fList[n].Name := tool.Name;
  fList[n].Description := doc^.U['description'];
  fList[n].ParametersJson := tool.Input.Schema;
end;

function TAgentGraphTools.Stopped: boolean;
begin
  result := (fRun.Cancel <> nil) and
            fRun.Cancel.Cancelled;
end;

function TAgentGraphTools.CallKey(const aTool: TAgentGraphTool;
  aOrdinal: integer; const aInput: variant): RawUtf8;
var
  doc: PDocVariantData;
  text: RawUtf8;
begin
  // the same call at the same place of another attempt has the same key, so
  // its graph is not executed twice; only hexadecimal digits, as a key may be
  // a part of the name of a journal
  doc := _Safe(aTool.Binding);
  FormatUtf8('%'#10'%'#10'%'#10'%:%'#10, [aOrdinal, doc^.I['graphId'],
    doc^.I['version'], length(aTool.Graph), aTool.Graph], text);
  Canonical(aInput, text);
  result := Sha256(text);
end;

procedure TAgentGraphTools.Admit(const aBinding: variant; aDef: TGraphDef);
begin
  LoadGraphTool(fSub.Graphs, fRegistry, fUser, aBinding, aDef);
end;

function TAgentGraphTools.Run(aDef: TGraphDef; const aGraph, aCallKey: RawUtf8;
  const aInput: variant): variant;
begin
  result := fSub.RunTool(fRun, aDef, aGraph, aCallKey, aInput);
end;

function TAgentGraphTools.List: TLlmToolDynArray;
begin
  result := fList;
end;

function TAgentGraphTools.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
var
  t, i: PtrInt;
  ordinal: integer;
  over: boolean;
  json, why, key, given: RawUtf8;
  input, output, checked: variant;
  def: TGraphDef;
  mask: TGraphMask;
begin
  result := '';
  // the exact name: what a model wrote is not said again
  t := -1;
  for i := 0 to high(fTools) do
    if fTools[i].Name = aName then
      t := i;
  if t < 0 then
    EAgentTool.RaiseU(ERR_UNKNOWN);
  if Stopped then
    EAgentTool.RaiseU(ERR_NOT_EXECUTED);
  fLock.Lock;
  inc(fCalls);
  over := fCalls > MAX_GRAPH_TOOL_CALLS;
  fLock.UnLock;
  if over then
    EAgentTool.RaiseU(ERR_NO_CALL);
  // one strict JSON object which follows the schema of the graph
  if length(aArgumentsJson) > MAX_GRAPH_TOOL_ARGS then
    EAgentTool.RaiseU(ERR_TOO_LONG);
  json := TrimU(aArgumentsJson);
  if json = '' then
    json := '{}'; // some models do not send any argument
  // the reason is made of the words of the schema, which the model was given
  why := CheckAgentOutput(fTools[t].Input, json, input);
  if why <> '' then
    EAgentTool.RaiseUtf8(ERR_ARGUMENTS, [why]);
  if HasMember(input, TRIGGER_MEMBER) then
    EAgentTool.RaiseUtf8(ERR_ARGUMENTS, [TRIGGER_MEMBER + ' is not an argument']);
  fLock.Lock;
  inc(fTools[t].Calls);
  ordinal := fTools[t].Calls;
  fLock.UnLock;
  key := CallKey(fTools[t], ordinal, input);
  def := TGraphDef.Create;
  try
    why := ERR_UNAVAILABLE;
    try
      // its user may have changed, unshared or closed it since the last call,
      // and what a previous attempt executed is not given without asking
      Admit(fTools[t].Binding, def);
      why := ERR_FAILED;
      if not Stopped then
        output := Run(def, fTools[t].Graph, key, input);
    except
      // what was raised names graphs, nodes and servers
      on Exception do
        if Stopped then
          EAgentTool.RaiseU(ERR_NOT_EXECUTED)
        else
          EAgentTool.RaiseU(why);
    end;
  finally
    def.Free;
  end;
  // the result of a stopped run is the one of nobody
  if Stopped then
    EAgentTool.RaiseU(ERR_NOT_EXECUTED);
  given := VariantSaveJson(output);
  if (length(given) > MAX_GRAPH_TOOL_RESULT) or
     (CheckAgentOutput(fTools[t].Output, given, checked) <> '') then
    EAgentTool.RaiseU(ERR_RESULT);
  // what follows its schema may still hold a secret of the user
  fLock.Lock;
  try
    if VarIsEmpty(fCatalog) then
      if fRegistry = nil then
        fCatalog := _ArrFast([])
      else
        fCatalog := ToVariant(fRegistry.Catalog);
  finally
    fLock.UnLock;
  end;
  mask := TGraphMask.Create(fCatalog);
  try
    result := VariantSaveJson(mask.Hide(checked));
  finally
    mask.Free;
  end;
end;

function GraphToolbox(aRun: TNodeRun; aRegistry: TNodeRegistry): ILlmToolbox;
var
  tools: PDocVariantData;
  list: variant;
  kind: INodeKind;
  sub: TObject;
begin
  result := nil;
  if (aRun = nil) or
     VarIsEmptyOrNull(aRun.GraphToolBinding) then
    exit;
  list := MemberOf(aRun.GraphToolBinding, 'tools');
  if _SafeArray(list, tools) and
     (tools^.Count = 0) then
    exit;
  sub := nil;
  kind := nil;
  if aRegistry <> nil then
    kind := aRegistry.Find(KIND_SUBGRAPH);
  if kind <> nil then
    sub := kind as TObject;
  if not (sub is TSubGraphNode) or
     (TSubGraphNode(sub).Graphs = nil) then
    EGraph.RaiseUtf8('[%] can not call a graph: this program executes none',
      [aRun.NodeId]);
  result := TAgentGraphTools.Create(aRun, aRegistry, TSubGraphNode(sub));
end;

end.
