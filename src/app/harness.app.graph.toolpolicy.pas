/// which graphs an agent node may call as its tools
// - part of the mormot2-graphs project
unit harness.app.graph.toolpolicy;

{
  *****************************************************************************

    An agent node names graphs, each at one version, and its model calls
    them as tools. Such a graph is a business tool: it takes an object and
    gives an object, both as it declares them, and does nothing else.

    - GraphToolPins: what a node names, as it is written
    - BindGraphTools: what a run may call, checked when it starts
    - LoadGraphTool: the graph of one call, checked again for this call

    A graph is admitted by one reading of it, and always by the same rules:
    its user sees it, a user approved it and lets the agents run it, it is at
    the version which was named with no draft over it, it works by itself
    (no agent, no swarm, no tool of a server, no other graph, nothing started
    when it fails) and it publishes a tool whose schemas are closed.

    A graph which its user does not see is as one which is not there.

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
  harness.dom.agent.output,
  harness.dom.agent.version,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.agent.json,
  harness.app.agent.validation,
  harness.app.graph.guard;

const
  /// the parameter of an agent node which names its graphs
  // - a JSON array such as [{"graph":"lookup","version":1}]
  GRAPH_TOOLS_PARAM = 'graphTools';
  /// TGraphDef.Settings: the tool a graph publishes, as an object with its
  // "name", "description", "inputSchema" and "outputSchema"
  GRAPH_TOOL_SETTING = 'graphTool';
  /// how many graphs a node may name
  MAX_GRAPH_TOOLS = 16;
  /// the longest text of the parameter, in bytes
  MAX_GRAPH_TOOLS_SIZE = 8192;
  /// the longest name of a tool
  MAX_GRAPH_TOOL_NAME = 48;
  /// the longest description of a tool, in bytes
  MAX_GRAPH_TOOL_DESCRIPTION = 1024;

/// A model must see a distinct name for each graph and workspace tool.
function AllowedGraphToolName(const aName: RawUtf8): boolean;

/// the graphs a node names in its parameters: why they are refused, or ''
// - aPins is null when the node names none, or else an array of
// {"graph","version"} in the order they were written
// - the parameter is a text which holds one JSON array, or this array: it is
// read as it is written, and no {{..}} computes any of it
function GraphToolPins(const aParams: variant; out aPins: variant): RawUtf8;

/// what a run may call for its user: one binding for each pin, as
// {"graph","version","graphId","name","description","inputSchema",
// "outputSchema"}, the schemas being objects
// - aUser is who the run works for, '' where nobody logs in
// - aPins comes from GraphToolPins: it is checked again
// - raise EGraph if one of these graphs is not admitted: none is then given
function BindGraphTools(const aGraphs: IGraphRepository;
  aRegistry: TNodeRegistry; const aUser: RawUtf8;
  const aPins: variant): variant;

/// the graph of one call of a tool, admitted again for this call
// - aBinding is one of BindGraphTools: what is stored now has to be this
// graph, at this version, with this tool
// - raise EGraph if it is not, and aDef is then left with nothing
procedure LoadGraphTool(const aGraphs: IGraphRepository;
  aRegistry: TNodeRegistry; const aUser: RawUtf8; const aBinding: variant;
  aDef: TGraphDef);


implementation

const
  /// the longest name of a stored graph
  MAX_GRAPH_NAME = 250;
  /// the tools an agent may have beside the ones of its graphs
  KEPT_NAMES: array[0..8] of RawUtf8 = (
    'delegate', 'mcp', 'list_files', 'read_file', 'search_files',
    'write_file', 'edit_file', 'delete_file', 'run_command');
  KEPT_STARTS: array[0..1] of RawUtf8 = (
    'mcp_', 'workspace');
  /// what a binding is made of
  BOUND: array[0..6] of RawUtf8 = (
    'graph', 'version', 'graphId', 'name', 'description', 'inputSchema',
    'outputSchema');
  NOT_BOUND = 'A tool is not bound to its graph';


{ values }

/// a member by its name as it is written: another case is another name
function Exact(const aDoc: variant; const aName: RawUtf8;
  out aValue: variant): boolean;
var
  doc: PDocVariantData;
  i: PtrInt;
begin
  result := false;
  doc := _Safe(aDoc);
  if not doc^.IsObject then
    exit;
  for i := 0 to doc^.Count - 1 do
    if doc^.Names[i] = aName then
    begin
      aValue := doc^.Values[i];
      result := true;
      exit;
    end;
end;

/// a whole number which was written as one: neither a text nor 1.0
function Whole(const aValue: variant; out aInt: Int64): boolean;
begin
  aInt := 0;
  result := false;
  case VarType(aValue) and varTypeMask of
    varSmallint, varInteger, varShortInt, varByte, varWord, varLongWord,
    varInt64:
      result := VariantToInt64(aValue, aInt);
  end;
end;

function IsTrue(const aValue: variant; out aBool: boolean): boolean;
begin
  aBool := false;
  result := (VarType(aValue) and varTypeMask) = varBoolean;
  if result then
    aBool := aValue;
end;

/// a text of one line, which may be shown and sent as it is
function OneLine(const aText: RawUtf8; aMax: integer): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (TrimU(aText) = '') or
     (length(aText) > aMax) or
     not IsValidUtf8(aText) then
    exit;
  for i := 1 to length(aText) do
    if (aText[i] < ' ') or
       (aText[i] = #127) then
      exit;
  result := true;
end;


{ pins }

/// one {"graph","version"}: why it is not one, or ''
function ReadPin(const aPin: variant; out aGraph: RawUtf8;
  out aVersion: integer): RawUtf8;
var
  doc: PDocVariantData;
  graph, version: variant;
  number: Int64;
begin
  aGraph := '';
  aVersion := 0;
  result := '';
  doc := _Safe(aPin);
  if not doc^.IsObject then
    result := 'it is not an object'
  else if (doc^.Count <> 2) or
          not Exact(aPin, 'graph', graph) or
          not Exact(aPin, 'version', version) then
    // a name which would be ignored may be the one its author meant
    result := 'it has a "graph" and a "version", and nothing else'
  else if not VarIsStr(graph) then
    result := 'its "graph" is not the name of a graph'
  else
  begin
    aGraph := ValueText(graph);
    if not OneLine(aGraph, MAX_GRAPH_NAME) or
       (TrimU(aGraph) <> aGraph) then
      result := 'its "graph" is not the name of a graph'
    else if PosEx('{{', aGraph) > 0 then
      result := 'its "graph" is a name as it is stored: no {{..}} computes it'
    else if not Whole(version, number) or
            (number <= 0) or
            (number > MaxInt) then
      result := 'its "version" is the number of one version, from 1'
    else
      aVersion := number;
  end;
  if result <> '' then
    aGraph := '';
end;

/// the pins of an array which was parsed: why they are refused, or ''
// - aPins is null for an array of none
function ReadPins(const aValue: variant; out aPins: variant): RawUtf8;
var
  list: PDocVariantData;
  pins: variant;
  names: TRawUtf8DynArray;
  graph, why: RawUtf8;
  version: integer;
  i, j: PtrInt;
begin
  SetVariantNull(aPins);
  result := '';
  list := _Safe(aValue);
  if not list^.IsArray then
  begin
    result := 'The graph tools are a JSON array of {"graph","version"}';
    exit;
  end;
  if list^.Count > MAX_GRAPH_TOOLS then
  begin
    FormatUtf8('The graph tools are more than %', [MAX_GRAPH_TOOLS], result);
    exit;
  end;
  if list^.Count = 0 then
    exit;
  TDocVariantData(pins).InitFast(list^.Count, dvArray);
  SetLength(names, list^.Count);
  for i := 0 to list^.Count - 1 do
  begin
    why := ReadPin(list^.Values[i], graph, version);
    if why = '' then
      // a graph is found whatever the case of its name
      for j := 0 to i - 1 do
        if IdemPropNameU(names[j], graph) then
          why := 'its graph is already one of them';
    if why <> '' then
    begin
      // what was written is not said again
      FormatUtf8('Graph tool %: %', [i + 1, why], result);
      exit;
    end;
    names[i] := graph;
    TDocVariantData(pins).AddItem(_ObjFast([
      'graph', graph,
      'version', version]));
  end;
  aPins := pins;
end;

function GraphToolPins(const aParams: variant; out aPins: variant): RawUtf8;
var
  value, parsed: variant;
  written, why: RawUtf8;
begin
  SetVariantNull(aPins);
  result := '';
  if not DocGet(aParams, GRAPH_TOOLS_PARAM, value) or
     VarIsEmptyOrNull(value) then
    exit;
  if not VarIsStr(value) then
  begin
    // the array itself
    result := ReadPins(value, aPins);
    exit;
  end;
  written := ValueText(value);
  if TrimU(written) = '' then
    exit;
  if length(written) > MAX_GRAPH_TOOLS_SIZE then
    result := 'The graph tools are too long'
  else if PosEx('{{', written) > 0 then
    // what a run received never chooses which graph an agent calls
    result := 'The graph tools are read as they are written: no {{..}} ' +
      'computes them'
  else
  begin
    why := StrictJson(written, parsed);
    if why <> '' then
      // the reason is of the parser: it holds nothing of the text
      FormatUtf8('The graph tools are a JSON array of {"graph","version"}: %',
        [why], result)
    else
      result := ReadPins(parsed, aPins);
  end;
end;


{ what a graph publishes }

function KeptName(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 0 to high(KEPT_NAMES) do
    if aName = KEPT_NAMES[i] then
      exit;
  for i := 0 to high(KEPT_STARTS) do
    if copy(aName, 1, length(KEPT_STARTS[i])) = KEPT_STARTS[i] then
      exit;
  result := false;
end;

function ToolName(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or
     (length(aName) > MAX_GRAPH_TOOL_NAME) or
     not (aName[1] in ['a'..'z']) then
    exit;
  for i := 2 to length(aName) do
    if not (aName[i] in ['a'..'z', '0'..'9', '_']) then
      exit;
  result := true;
end;

function AllowedGraphToolName(const aName: RawUtf8): boolean;
begin
  result := ToolName(aName) and not KeptName(aName);
end;

/// true if each object a schema describes refuses what it does not declare
// - the schema was checked: it is not nested deeper than it may be
function Closed(const aSchema: variant): boolean;
var
  kind, value: variant;
  list: PDocVariantData;
  extra: boolean;
  i: PtrInt;
begin
  result := false;
  if Exact(aSchema, 'type', kind) and
     (ValueText(kind) = 'object') then
  begin
    if not Exact(aSchema, 'additionalProperties', value) or
       not IsTrue(value, extra) or
       extra then
      exit;
    if Exact(aSchema, 'properties', value) then
    begin
      list := _Safe(value);
      for i := 0 to list^.Count - 1 do
        if not Closed(list^.Values[i]) then
          exit;
    end;
  end
  else if Exact(aSchema, 'items', value) and
          not Closed(value) then
    exit;
  result := true;
end;

/// one schema of a tool: why it is refused, or ''
// - aWhat is 'input' or 'output'
// - aSchema is then a copy which shares nothing with the graph
function ReadSchema(const aValue: variant; const aWhat: RawUtf8;
  out aSchema: variant): RawUtf8;
var
  policy: TAgentOutputPolicy;
  why: RawUtf8;
begin
  result := '';
  if not _Safe(aValue)^.IsObject then
  begin
    FormatUtf8('its % schema is not an object', [aWhat], result);
    exit;
  end;
  // as the answer of an agent: what is not known is refused, not ignored
  policy.Schema := VariantSaveJson(aValue);
  policy.Rules := '';
  policy.MaxRepairs := 0;
  why := CheckAgentPolicy(policy);
  if why <> '' then
  begin
    // the words of this check name the schema of an answer
    FormatUtf8('its % schema is refused as the one of an answer would be: %',
      [aWhat, why], result);
    exit;
  end;
  aSchema := _Json(policy.Schema, JSON_FAST_FLOAT);
  if not _Safe(aSchema)^.IsObject then
    FormatUtf8('its % schema is not an object', [aWhat], result)
  else if not Closed(aSchema) then
    FormatUtf8('its % schema has to say "additionalProperties": false for ' +
      'each object, so that nothing goes through which it does not declare',
      [aWhat], result);
end;

/// the tool which the settings of a graph publish: why it is refused, or ''
function ReadTool(const aSettings: variant; out aName, aDescription: RawUtf8;
  out aInput, aOutput: variant): RawUtf8;
var
  tool, name, description, input, output, props: variant;
  doc: PDocVariantData;
  i: PtrInt;
begin
  aName := '';
  aDescription := '';
  result := '';
  if not Exact(aSettings, GRAPH_TOOL_SETTING, tool) or
     not _Safe(tool)^.IsObject then
  begin
    result := 'it publishes no tool: its settings have no "graphTool" object';
    exit;
  end;
  if (_Safe(tool)^.Count <> 4) or
     not Exact(tool, 'name', name) or
     not Exact(tool, 'description', description) or
     not Exact(tool, 'inputSchema', input) or
     not Exact(tool, 'outputSchema', output) then
  begin
    result := 'its "graphTool" has a "name", a "description", an ' +
      '"inputSchema" and an "outputSchema", and nothing else';
    exit;
  end;
  if not VarIsStr(name) or
     not ToolName(ValueText(name)) then
    FormatUtf8('the name of its tool is 1 to % lowercase letters, digits or ' +
      'underscores, and begins with a letter', [MAX_GRAPH_TOOL_NAME], result)
  else if KeptName(ValueText(name)) then
    result := 'the name of its tool is the one of another tool of an agent'
  else if not VarIsStr(description) or
          not OneLine(ValueText(description), MAX_GRAPH_TOOL_DESCRIPTION) then
    FormatUtf8('the description of its tool is one line of text, of % bytes ' +
      'at most', [MAX_GRAPH_TOOL_DESCRIPTION], result)
  else
    result := ReadSchema(input, 'input', aInput);
  if result = '' then
    result := ReadSchema(output, 'output', aOutput);
  if result <> '' then
    exit;
  // what names the trigger of a run is never what a model chose
  if Exact(aInput, 'properties', props) then
  begin
    doc := _Safe(props);
    for i := 0 to doc^.Count - 1 do
      if IdemPropNameU(doc^.Names[i], TRIGGER_MEMBER) then
      begin
        FormatUtf8('its input schema declares "%", which a run keeps for ' +
          'itself', [TRIGGER_MEMBER], result);
        exit;
      end;
  end;
  aName := ValueText(name);
  aDescription := ValueText(description);
end;


{ admission }

/// a kind of node which a tool may not have: it has to work by itself
function Forbidden(const aKind: RawUtf8): boolean;
begin
  result := IdemPropNameU(aKind, 'agent') or
            IdemPropNameU(aKind, 'swarm') or
            IdemPropNameU(aKind, KIND_SUBGRAPH) or
            IdemPChar(pointer(aKind), 'MCP');
end;

procedure Nothing(aDef: TGraphDef);
begin
  aDef.Nodes := nil;
  aDef.Links := nil;
  VarClear(aDef.Settings);
end;

/// the only way a graph becomes a tool: read once, then checked
// - aDef receives the graph as it was read, and aBinding what it is bound by
// - raise EGraph, and says the same of a graph which is not there and of one
// which aUser does not see
procedure Admit(const aGraphs: IGraphRepository; aRegistry: TNodeRegistry;
  const aUser, aGraph: RawUtf8; aVersion: integer; aDef: TGraphDef;
  out aBinding: variant);
var
  json, name, description, why: RawUtf8;
  toapprove, byagents: boolean;
  access: TGraphAccess;
  errors: TRawUtf8DynArray;
  input, output, handler, parsed: variant;
  i: PtrInt;

  procedure Refuse(const aWhy: RawUtf8);
  begin
    EGraph.RaiseUtf8('The graph [%] can not be a tool of this agent: %',
      [aGraph, aWhy]);
  end;

begin
  if (aGraphs = nil) or
     (aRegistry = nil) or
     (aDef = nil) then
    EGraph.RaiseU('The tools of an agent need the stored graphs and the ' +
      'kinds of nodes');
  Nothing(aDef);
  access.Owner := '';
  access.Shared := false;
  access.Version := 0;
  access.HasDraft := false;
  access.GraphId := 0;
  toapprove := true;
  byagents := false;
  // all of it at once: what is checked is what was read with the definition
  if not aGraphs.LoadExecuted(aGraph, {draft=}false, json, toapprove,
       @byagents, @access) or
     not (access.Shared or
          (AgentRunScope(access.Owner) = AgentRunScope(aUser))) then
    EGraph.RaiseUtf8('The graph [%] can not be a tool of this agent: its ' +
      'user has no such graph', [aGraph]);
  // from here its user sees it, and may be told what is wrong with it
  if toapprove then
    Refuse('an agent wrote it and no user approved it since');
  if not byagents then
    Refuse('no user lets the agents run it');
  if access.Version <= 0 then
    Refuse('it has no version');
  if access.Version <> aVersion then
    Refuse(FormatUtf8('it is not at its version %', [aVersion]));
  if access.HasDraft then
    Refuse('it has a draft which is not published');
  if access.GraphId <= 0 then
    Refuse('its store does not say which graph it is');
  try
    // The usual graph reader accepts extensions and may truncate a string
    // at a NUL. The tool contract must have one unambiguous interpretation.
    if StrictJson(json, parsed) = '' then
      aDef.FromVariant(parsed);
  except
    Nothing(aDef);
  end;
  if aDef.Nodes = nil then
    Refuse('it is not a graph which can be executed');
  try
    if DocGet(aDef.Settings, GRAPH_ON_FAILURE, handler) and
       not VarIsEmptyOrNull(handler) and
       (TrimU(ValueText(handler)) <> '') then
      Refuse('it starts another graph when it fails');
    for i := 0 to high(aDef.Nodes) do
      if Forbidden(aDef.Nodes[i].Kind) then
        Refuse('it has an agent, a swarm, a tool of a MCP server or a call ' +
          'to another graph, and a tool works by itself');
    errors := ValidateGraph(aDef, aRegistry);
    if errors <> nil then
      Refuse(FormatUtf8('it is not valid: %', [errors[0]]));
    why := ReadTool(aDef.Settings, name, description, input, output);
    if why <> '' then
      Refuse(why);
  except
    Nothing(aDef);
    raise;
  end;
  aBinding := _ObjFast([
    'graph', aGraph,
    'version', aVersion,
    'graphId', access.GraphId,
    'name', name,
    'description', description,
    'inputSchema', input,
    'outputSchema', output]);
end;

function BindGraphTools(const aGraphs: IGraphRepository;
  aRegistry: TNodeRegistry; const aUser: RawUtf8;
  const aPins: variant): variant;
var
  pins, bound, binding: variant;
  list, pin, one, other: PDocVariantData;
  def: TGraphDef;
  why: RawUtf8;
  i, j: PtrInt;
begin
  TDocVariantData(bound).InitFast(0, dvArray);
  if not VarIsEmptyOrNull(aPins) then
  begin
    why := ReadPins(aPins, pins);
    if why <> '' then
      EGraph.RaiseU(why);
    list := _Safe(pins);
    def := TGraphDef.Create;
    try
      for i := 0 to list^.Count - 1 do
      begin
        pin := _Safe(list^.Values[i]);
        Admit(aGraphs, aRegistry, aUser, pin^.U['graph'], pin^.I['version'],
          def, binding);
        one := _Safe(binding);
        for j := 0 to i - 1 do
        begin
          other := _Safe(TDocVariantData(bound).Values[j]);
          // two names which the store finds as one
          if other^.I['graphId'] = one^.I['graphId'] then
            EGraph.RaiseUtf8('The graphs [%] and [%] are one graph: it is ' +
              'one tool of this agent', [other^.U['graph'], one^.U['graph']]);
          if other^.U['name'] = one^.U['name'] then
            EGraph.RaiseUtf8('The graphs [%] and [%] both publish the tool ' +
              '[%]: an agent tells its tools by their name',
              [other^.U['graph'], one^.U['graph'], one^.U['name']]);
        end;
        TDocVariantData(bound).AddItem(binding);
        VarClear(binding);
      end;
    finally
      def.Free;
    end;
  end;
  result := bound;
end;

/// true if a binding is the one which was just made of its graph
function SameBinding(const aFresh, aBinding: variant): boolean;
var
  fresh, given: variant;
  i: PtrInt;
begin
  result := false;
  if _Safe(aBinding)^.Count <> length(BOUND) then
    exit;
  for i := 0 to high(BOUND) do
    if not Exact(aFresh, BOUND[i], fresh) or
       not Exact(aBinding, BOUND[i], given) or
       // a text is not a number, and a schema is its members in their order
       (VariantSaveJson(fresh) <> VariantSaveJson(given)) then
      exit;
  result := true;
end;

procedure LoadGraphTool(const aGraphs: IGraphRepository;
  aRegistry: TNodeRegistry; const aUser: RawUtf8; const aBinding: variant;
  aDef: TGraphDef);
var
  graph, version, fresh: variant;
  name: RawUtf8;
  number: Int64;
begin
  if aDef = nil then
    EGraph.RaiseU(NOT_BOUND);
  Nothing(aDef);
  // no graph is read for what BindGraphTools did not give
  if not _Safe(aBinding)^.IsObject or
     not Exact(aBinding, 'graph', graph) or
     not VarIsStr(graph) or
     not Exact(aBinding, 'version', version) or
     not Whole(version, number) or
     (number <= 0) or
     (number > MaxInt) then
    EGraph.RaiseU(NOT_BOUND);
  name := ValueText(graph);
  if not OneLine(name, MAX_GRAPH_NAME) then
    EGraph.RaiseU(NOT_BOUND);
  try
    Admit(aGraphs, aRegistry, aUser, name, number, aDef, fresh);
    if not SameBinding(fresh, aBinding) then
      EGraph.RaiseUtf8('The graph [%] can not be a tool of this agent: it ' +
        'is not what it was when the run started', [name]);
  except
    Nothing(aDef);
    raise;
  end;
end;

end.
