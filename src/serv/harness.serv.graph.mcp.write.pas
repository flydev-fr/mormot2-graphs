/// the tools which let an agent write graphs
// - part of the harness2-pascal project
unit harness.serv.graph.mcp.write;

{
  *****************************************************************************

    - TSaveGraphTool: save_graph writes a whole graph
    - TPatchGraphTool: patch_graph changes some parts of a stored one
    - TRestoreVersionTool: restore_version writes again what a graph was

    What an agent writes is the graph of someone else, so whatever the right
    it was given these tools refuse:
    - a value which was hidden to the agent, or a secret which it typed
    - what lets a node start a program of this computer
    - a graph which is not valid, or which changed since the agent read it

    The rest is stored as a version which says that an agent wrote it: until
    a user approves it, only what is harmless in it is executed, see
    harness.app.graph.guard.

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
  mormot.ai.mcp,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.app.graph.mask,
  harness.app.graph.patch,
  harness.app.graph.version,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool;

type
  /// parent of the tools which write a graph
  TGraphWriteTool = class(TGraphMcpTool)
  protected
    /// raise EGraph if an agent gives a value which was hidden to it, or
    // what no graph has
    procedure CheckGiven(const aValue: variant; const aWhat: RawUtf8);
    /// raise EGraph if a secret is written in a graph
    procedure CheckSecrets(const aService: IGraphService;
      const aGraph: variant);
    /// raise EGraph if a graph lets a node start a program which the stored
    // one does not
    procedure CheckPrograms(const aGraph, aStored: variant);
    procedure CheckValid(const aService: IGraphService; const aGraph: variant);
    /// the stored graph, which should be at the version the agent read
    function Stored(const aService: IGraphService; const aName: RawUtf8;
      aBase: integer): variant;
    /// what the agent has to know of the version which was written
    function Answer(const aService: IGraphService; const aName: RawUtf8;
      aVersion, aBase: integer): variant;
  end;

  /// save_graph
  TSaveGraphTool = class(TGraphWriteTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// patch_graph
  TPatchGraphTool = class(TGraphWriteTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// restore_version
  TRestoreVersionTool = class(TGraphWriteTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;


implementation

const
  /// the parameters of an agent node which start a program of this computer,
  // with the rights of who runs the graph, and choose its account
  PROGRAM_PARAMS: array[0..1] of RawUtf8 = (
    'program', 'account');
  /// the value of "program" which starts none
  NO_PROGRAM = 'the provider';
  /// what lets an agent execute commands: no graph has it, but in code
  ALLOW_RUN = 'allowrun';

/// where a value has a text, or a member of this name - '' if nowhere
// - aName is in lower case, and compared without '-' nor '_'
function Whereabouts(const aValue: variant; const aText, aName,
  aPath: RawUtf8): RawUtf8;
var
  doc: PDocVariantData;
  path: RawUtf8;
  i: PtrInt;
begin
  result := '';
  if not _Safe(aValue, doc) then
  begin
    if (aText <> '') and
       (PosEx(aText, ValueText(aValue)) > 0) then
      result := aPath;
    exit;
  end;
  for i := 0 to doc^.Count - 1 do
  begin
    if doc^.IsArray then
      path := FormatUtf8('%[%]', [aPath, i])
    else
    begin
      path := aPath + '.' + doc^.Names[i];
      if ((aText <> '') and
          (PosEx(aText, doc^.Names[i]) > 0)) or
         ((aName <> '') and
          (StringReplaceAll(LowerCaseU(doc^.Names[i]), ['_', '', '-', '']) =
           aName)) then
      begin
        result := path;
        exit;
      end;
    end;
    result := Whereabouts(doc^.Values[i], aText, aName, path);
    if result <> '' then
      exit;
  end;
end;


/// true if one of these nodes has aValue as this member of its aPart, or as
// this member of its own if aPart is ''
function NodesHave(aNodes: PDocVariantData; const aPart, aName: RawUtf8;
  const aValue: variant): boolean;
var
  node: PDocVariantData;
  json: RawUtf8;
  i, n: PtrInt;
begin
  result := true;
  json := VariantSaveJson(aValue);
  for i := 0 to aNodes^.Count - 1 do
  begin
    node := _Safe(aNodes^.Values[i]);
    if aPart <> '' then
      node := node^.O[aPart];
    n := node^.GetValueIndex(aName);
    if (n >= 0) and
       (VariantSaveJson(node^.Values[n]) = json) then
      exit;
  end;
  result := false;
end;

/// what a graph has which was not already in the stored one
// - a user may have typed a secret there: the agent did not write it
function WithoutStored(const aGraph, aStored: variant): variant;
const
  PARTS: array[0..1] of RawUtf8 = (
    'params', 'settings');
var
  nodes, was, node, part: PDocVariantData;
  i, p, m: PtrInt;
begin
  result := DetachedCopy(aGraph);
  nodes := _Safe(result)^.A['nodes'];
  was := _Safe(aStored)^.A['nodes'];
  for i := 0 to nodes^.Count - 1 do
  begin
    node := _Safe(nodes^.Values[i]);
    if NodesHave(was, '', 'title', node^.GetValueOrNull('title')) then
      node^.Delete('title');
    for p := 0 to high(PARTS) do
    begin
      part := node^.O[PARTS[p]];
      for m := part^.Count - 1 downto 0 do
        if NodesHave(was, PARTS[p], part^.Names[m], part^.Values[m]) then
          part^.Delete(m);
    end;
  end;
  if VariantSaveJson(_Safe(result)^.GetValueOrNull('settings')) =
       VariantSaveJson(_Safe(aStored)^.GetValueOrNull('settings')) then
    _Safe(result)^.Delete('settings');
end;


{ TGraphWriteTool }

procedure TGraphWriteTool.CheckGiven(const aValue: variant;
  const aWhat: RawUtf8);
var
  where: RawUtf8;
begin
  where := Whereabouts(aValue, MASKED, '', aWhat);
  if where <> '' then
    EGraph.RaiseUtf8('% has %: a value which was hidden to you. Written ' +
      'back, it would replace the real one. Use patch_graph, and do not ' +
      'name this member: it then stays as it is', [where, MASKED]);
  where := Whereabouts(aValue, '', ALLOW_RUN, aWhat);
  if where <> '' then
    EGraph.RaiseUtf8('% is refused: no agent may let another one execute ' +
      'commands', [where]);
end;

procedure TGraphWriteTool.CheckSecrets(const aService: IGraphService;
  const aGraph: variant);
var
  mask: TGraphMask;
begin
  mask := TGraphMask.Create(aService.Catalog);
  try
    mask.Hide(aGraph, 'graph');
    if mask.Paths <> nil then
      EGraph.RaiseUtf8('A secret seems to be written in %: a graph only has ' +
        'the name of a secret or of a credential. Ask the user to store it, ' +
        'then write its name in the field of the node which is for it',
        [RawUtf8ArrayToCsv(mask.Paths, ', ')]);
  finally
    mask.Free;
  end;
end;

procedure TGraphWriteTool.CheckPrograms(const aGraph, aStored: variant);
var
  def, was: TGraphDef;
  before, after: RawUtf8;
  i, p, n: PtrInt;
begin
  def := TGraphDef.Create;
  was := TGraphDef.Create;
  try
    def.FromVariant(aGraph);
    if _Safe(aStored)^.IsObject then
      was.FromVariant(aStored);
    for i := 0 to high(def.Nodes) do
      for p := 0 to high(PROGRAM_PARAMS) do
      begin
        // of any kind: one which does not know it is not valid
        after := TrimU(_Safe(def.Nodes[i].Params)^.U[PROGRAM_PARAMS[p]]);
        if (after = '') or
           (after = NO_PROGRAM) then
          continue;
        // what a user wrote stays, in this node only
        before := '';
        n := was.IndexOf(def.Nodes[i].Id);
        if (n >= 0) and
           (was.Nodes[n].Kind = def.Nodes[i].Kind) then
          before := TrimU(_Safe(was.Nodes[n].Params)^.U[PROGRAM_PARAMS[p]]);
        if after <> before then
          EGraph.RaiseUtf8('[%] sets "%", which starts a program of this ' +
            'computer: only a user writes it, in the editor. Leave it out: ' +
            'the node then uses the provider', [def.Nodes[i].Id,
            PROGRAM_PARAMS[p]]);
      end;
  finally
    was.Free;
    def.Free;
  end;
end;

procedure TGraphWriteTool.CheckValid(const aService: IGraphService;
  const aGraph: variant);
var
  problems: TRawUtf8DynArray;
begin
  problems := aService.Validate(aGraph);
  if problems <> nil then
    EGraph.RaiseUtf8('Not written, the graph is not valid: %',
      [RawUtf8ArrayToCsv(problems, '; ')]);
end;

function TGraphWriteTool.Stored(const aService: IGraphService;
  const aName: RawUtf8; aBase: integer): variant;
var
  known: boolean;
begin
  result := aService.Load(aName);
  known := _Safe(result)^.IsObject;
  // told before anything else: what follows would be about another graph
  // - it is checked again when it is stored
  CheckGraphBase(aName, known, _Safe(result)^.I['version'], aBase);
end;

function TGraphWriteTool.Answer(const aService: IGraphService;
  const aName: RawUtf8; aVersion, aBase: integer): variant;
var
  last: variant;
  one: PDocVariantData;
begin
  result := _ObjFast([
    'name', aName,
    'version', aVersion,
    'changed', aVersion <> aBase]);
  last := aService.Versions(aName, 1);
  if _Safe(last)^.Count = 0 then
    exit;
  one := _Safe(_Safe(last)^.Values[0]);
  if one^.I['number'] <> aVersion then
    // somebody else already wrote it: what is there is not this version
    exit;
  _Safe(result)^.AddValue('draft', one^.B['draft']);
  _Safe(result)^.AddValue('approved', one^.B['approved']);
  AddApproval(result, aService, aName);
end;


{ TSaveGraphTool }

constructor TSaveGraphTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsWrite, 'save_graph', [
    'Writes a whole graph: a new one, or a new version of one which is there. To change a few things of a graph which is there, use patch_graph.',
    '- "graph" has the form which validate_graph describes, and is refused if it is not valid.',
    '- "base" is the "version" get_graph gave, or 0 for a new graph. If somebody changed the graph since, nothing is written: read it again.',
    '- a graph which is active goes on with what was published: what you write is its draft ("draft":true), which only a user publishes.',
    '- a secret or a credential is only written by its name, never its value. A graph with *** is refused. Only a user lets an agent node start a program ("program", "account").',
    'Gives the new version, whether it is approved, and what a user has to approve before it is executed ("toApprove").'],
    '{"name":{"type":"string","description":"the name of the graph, without ' +
    'a slash"},"graph":' + GRAPH_ARGUMENT + ',' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, 0 for a new graph"}}', 'name,graph,base');
end;

function TSaveGraphTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  graph, stored: variant;
  base: integer;
begin
  name := aArgs^.U['name'];
  base := NumberOf(aArgs, 'base');
  graph := JsonOf(aArgs, 'graph');
  if not _Safe(graph)^.IsObject or
     (_Safe(graph)^.GetValueIndex('nodes') < 0) then
    EGraph.RaiseU('[graph] should be an object with "nodes"');
  CheckGiven(graph, 'graph');
  CheckSecrets(aService, graph);
  stored := self.Stored(aService, name, base);
  CheckPrograms(graph, stored);
  CheckValid(aService, graph);
  result := Answer(aService, name, aService.SaveVersion(name, graph, base,
    McpOrigin), base);
end;


{ TPatchGraphTool }

constructor TPatchGraphTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsWrite, 'patch_graph', [
    'Changes some parts of a stored graph. What you do not name stays as it is, also the values which were hidden to you as ***.',
    '"operations" is an array, applied in its order: all of them, or none if one can not be applied or if the graph is then not valid. Each one is an object with "op":',
    '- {"op":"add_node","node":{"id":"get","kind":"http.request","title":"Read","params":{"url":"https://example.org"}}}: the same members as in a graph',
    '- {"op":"remove_node","id":"get"}: with its links',
    '- {"op":"set_params","id":"get","params":{"method":"POST","body":null}}: only these parameters, null removes one',
    '- {"op":"set_settings","id":"get","settings":{"retries":2,"onError":"continue"}}: only these settings, null removes one',
    '- {"op":"set_title","id":"get","title":"Read the page"}',
    '- {"op":"rename_node","id":"get","to":"read"}: its links and the {{$get...}} of the other nodes follow',
    '- {"op":"move_node","id":"get","x":300,"y":120}: where an editor draws it',
    '- {"op":"connect","from":"start","to":"get"}: from the port "out" to the port "in", or {"fromPort":"yes","toPort":"in"}',
    '- {"op":"disconnect","from":"start","to":"get"}: every link between them, or only the ones of "fromPort" and "toPort"',
    '- {"op":"set_graph_settings","settings":{"maxUsd":1}}: only these settings of the graph, null removes one',
    '"base", the drafts, the approval and what is refused are as for save_graph.'],
    '{"name":{"type":"string","description":"the name of the graph"},' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, as get_graph gave it"},"operations":{"type":"array","minItems":1,' +
    '"items":{"type":"object","properties":{"op":{"type":"string","enum":["' +
    'add_node","remove_node","set_params","set_settings","set_title",' +
    '"rename_node","move_node","connect","disconnect","set_graph_settings"' +
    ']},"id":{"type":"string"},"node":{"type":"object"},"params":{"type":' +
    '"object"},"settings":{"type":"object"},"title":{"type":"string"},' +
    '"to":{"type":"string"},"from":{"type":"string"},"fromPort":{"type":' +
    '"string"},"toPort":{"type":"string"},"x":{"type":"number"},"y":' +
    '{"type":"number"}},"required":["op"]}}}', 'name,base,operations');
end;

function TPatchGraphTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  operations, stored, graph: variant;
  base: integer;
begin
  name := aArgs^.U['name'];
  base := NumberOf(aArgs, 'base');
  operations := JsonOf(aArgs, 'operations');
  stored := aService.Load(name);
  if not _Safe(stored)^.IsObject then
    EGraph.RaiseUtf8('There is no graph [%]: save_graph writes a new one',
      [name]);
  CheckGraphBase(name, {stored=}true, _Safe(stored)^.I['version'], base);
  // what the agent gives, and not what was already there
  CheckGiven(operations, 'operations');
  graph := PatchGraph(stored, operations);
  // which parameter is the name of a secret is only known in its node, not
  // in an operation
  CheckSecrets(aService, WithoutStored(graph, stored));
  CheckPrograms(graph, stored);
  CheckValid(aService, graph);
  result := Answer(aService, name, aService.SaveVersion(name, graph, base,
    McpOrigin), base);
end;


{ TRestoreVersionTool }

constructor TRestoreVersionTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsWrite, 'restore_version', [
    'Writes again what a graph was at one of its versions, as a new version: nothing is lost. The draft of an active graph is written, as save_graph does.',
    'A user has to approve it again, even if this version was approved.'],
    '{"name":{"type":"string","description":"the name of the graph"},' +
    '"version":{"type":"integer","description":"the version to have again, ' +
    'as list_versions gives it"},"base":{"type":"integer","description":' +
    '"the present version of the graph, as get_graph gave it"}}',
    'name,version,base');
end;

function TRestoreVersionTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  graph, stored: variant;
  version, base: integer;
begin
  name := aArgs^.U['name'];
  version := NumberOf(aArgs, 'version');
  base := NumberOf(aArgs, 'base');
  stored := self.Stored(aService, name, base);
  graph := aService.LoadVersion(name, version);
  if not _Safe(graph)^.IsObject then
    EGraph.RaiseUtf8('[%] has no version %: list_versions gives them', [name,
      version]);
  // a user may have removed a program since
  CheckPrograms(graph, stored);
  CheckValid(aService, graph);
  result := Answer(aService, name, aService.RestoreVersion(name, version,
    base, McpOrigin), base);
end;

end.
