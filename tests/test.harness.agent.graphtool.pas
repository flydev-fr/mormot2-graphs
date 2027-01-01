/// regression tests for the graphs an agent node calls as its tools
// - i.e. harness.app.agent.graphtool: what is admitted and what is executed
// are replaced here, so that nothing is stored nor run
unit test.harness.agent.graphtool;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm.types,
  mormot.ai.agent,
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.graph.mask,
  harness.app.graph.toolpolicy,
  harness.app.agent.graphtool;

type
  /// the tools of a node, which admit and execute nothing real
  TFakeGraphTools = class(TAgentGraphTools)
  protected
    procedure Admit(const aBinding: variant; aDef: TGraphDef); override;
    function Run(aDef: TGraphDef; const aGraph, aCallKey: RawUtf8;
      const aInput: variant): variant; override;
  public
    /// what was done, as 'admit lookup#7;run lookup;'
    Log: RawUtf8;
    /// the key and the input of each execution
    Keys, Inputs: TRawUtf8DynArray;
    /// the target is not admitted any more, or its execution fails
    Refuse, Fail: boolean;
    /// what the execution gives, as JSON
    Gives: RawUtf8;
    /// requested while the graph runs
    CancelInRun: ICancelToken;
  end;

  TTestAgentGraphTool = class(TSynTestCase)
  protected
    fRun: TNodeRun;
    fRegistry: TNodeRegistry;
    fFake: TFakeGraphTools;
    fBox: ILlmToolbox;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    /// the binding of one tool, as the policy gives it
    function Binding(const aGraph, aName: RawUtf8; aVersion: integer = 1;
      aId: Int64 = 7): variant;
    /// a new execution of the node with these tools
    procedure Node(const aTools: array of variant);
    /// true if these tools are refused when the node starts
    function Refused(const aTools: array of variant): boolean;
    /// what the model reads: the result, or 'Error: ' and what was raised
    function Call(const aName, aArguments: RawUtf8): RawUtf8;
  published
    procedure Nothing;
    procedure Listed;
    procedure BadBindings;
    procedure Arguments;
    procedure Executed;
    procedure Replayed;
    procedure NotAdmitted;
    procedure Failures;
    procedure BadOutput;
    procedure Masked;
    procedure Bounded;
    procedure Cancelled;
  end;


implementation

const
  IN_SCHEMA: RawUtf8 =
    '{"type":"object","properties":{"id":{"type":"integer"}},' +
    '"required":["id"],"additionalProperties":false}';
  OUT_SCHEMA: RawUtf8 =
    '{"type":"object","properties":{"total":{"type":"integer"},' +
    '"token":{"type":"string"},"note":{"type":"string"}},' +
    '"required":["total"],"additionalProperties":false}';
  /// what no message to a model may ever hold
  HIDDEN = 'zebra-9431';
  ERR_UNKNOWN = 'Error: unknown tool';
  ERR_NOT_EXECUTED = 'Error: not executed';
  ERR_UNAVAILABLE = 'Error: this tool is not available';
  ERR_FAILED = 'Error: this tool failed';
  ERR_RESULT = 'Error: this tool gave an invalid result';
  ERR_NO_CALL = 'Error: no call of a graph is left in this execution';


{ TFakeGraphTools }

procedure TFakeGraphTools.Admit(const aBinding: variant; aDef: TGraphDef);
begin
  Log := FormatUtf8('%admit %#%;', [Log, _Safe(aBinding)^.U['graph'],
    _Safe(aBinding)^.I['graphId']]);
  if Refuse then
    EGraph.RaiseUtf8('[%] waits for % to approve it',
      [_Safe(aBinding)^.U['graph'], HIDDEN]);
  // what is admitted is what is executed
  aDef.AddNode(_Safe(aBinding)^.U['graph'], 'value');
end;

function TFakeGraphTools.Run(aDef: TGraphDef; const aGraph, aCallKey: RawUtf8;
  const aInput: variant): variant;
begin
  Log := FormatUtf8('%run %;', [Log, aGraph]);
  if (length(aDef.Nodes) <> 1) or
     (aDef.Nodes[0].Id <> aGraph) then
    Log := Log + 'another definition;';
  AddRawUtf8(Keys, aCallKey);
  AddRawUtf8(Inputs, VariantSaveJson(aInput));
  if CancelInRun <> nil then
    CancelInRun.Cancel;
  if Fail then
    EGraph.RaiseUtf8('[%] failed at [n1]: % said no', [aGraph, HIDDEN]);
  result := _JsonFast(Gives);
end;


{ TTestAgentGraphTool }

procedure TTestAgentGraphTool.MethodSetup;
begin
  fRegistry := TNodeRegistry.Create;
  fRun := TNodeRun.Create;
  fRun.NodeId := 'agent1';
end;

procedure TTestAgentGraphTool.MethodCleanUp;
begin
  fBox := nil;
  fFake := nil;
  FreeAndNil(fRun);
  FreeAndNil(fRegistry);
end;

function TTestAgentGraphTool.Binding(const aGraph, aName: RawUtf8;
  aVersion: integer; aId: Int64): variant;
begin
  result := _ObjFast([
    'graph',        aGraph,
    'version',      aVersion,
    'graphId',      aId,
    'name',         aName,
    'description',  'Look up invoice',
    'inputSchema',  _JsonFast(IN_SCHEMA),
    'outputSchema', _JsonFast(OUT_SCHEMA)]);
end;

procedure TTestAgentGraphTool.Node(const aTools: array of variant);
var
  tools: variant;
  i: PtrInt;
begin
  fBox := nil;
  fFake := nil;
  tools := _ArrFast([]);
  for i := 0 to high(aTools) do
    TDocVariantData(tools).AddItem(aTools[i]);
  fRun.GraphToolBinding := _ObjFast(['user', '', 'tools', tools]);
  fFake := TFakeGraphTools.Create(fRun, fRegistry, nil);
  fBox := fFake;
  fFake.Gives := '{"total":42}';
end;

function TTestAgentGraphTool.Refused(const aTools: array of variant): boolean;
begin
  result := false;
  try
    Node(aTools);
  except
    on E: EGraph do
    begin
      result := true;
      // the error of a node names it
      Check(PosEx('agent1', StringToUtf8(E.Message)) > 0);
    end;
  end;
  fBox := nil;
  fFake := nil;
end;

function TTestAgentGraphTool.Call(const aName, aArguments: RawUtf8): RawUtf8;
begin
  try
    result := fBox.Execute(aName, aArguments);
  except
    on E: EAgentTool do
      // as TAgentRunner.CallTool tells its model
      result := 'Error: ' + StringToUtf8(E.Message);
    on E: Exception do
    begin
      // any other class would be told with its own words
      Check(false, E.ClassName);
      result := '';
    end;
  end;
  Check(PosEx(HIDDEN, result) = 0);
end;

procedure TTestAgentGraphTool.Nothing;
begin
  // a node with no graph as a tool has no such toolbox, and needs no graph.run
  Check(GraphToolbox(fRun, fRegistry) = nil);
  fRun.GraphToolBinding := _ObjFast(['user', '', 'tools', _ArrFast([])]);
  Check(GraphToolbox(fRun, fRegistry) = nil);
  // with one, the kind which executes the graphs has to be there
  fRun.GraphToolBinding := _ObjFast(['user', '',
    'tools', _ArrFast([Binding('lookup', 'lookup_invoice')])]);
  try
    GraphToolbox(fRun, fRegistry);
    Check(false);
  except
    on E: EGraph do
      Check(true);
  end;
end;

procedure TTestAgentGraphTool.Listed;
var
  list: TLlmToolDynArray;
  all: RawUtf8;
begin
  Node([Binding('zz-target', 'lookup_invoice', 3, 991177),
        Binding('other', 'other_tool')]);
  list := fBox.List;
  if not CheckEqual(length(list), 2) then
    exit;
  CheckEqual(list[0].Name, 'lookup_invoice');
  CheckEqual(list[0].Description, 'Look up invoice');
  CheckEqual(list[0].ParametersJson, VariantSaveJson(_JsonFast(IN_SCHEMA)));
  CheckEqual(list[1].Name, 'other_tool');
  // a model is told what to give, not which graph, version nor row it is
  all := list[0].Name + list[0].Description + list[0].ParametersJson;
  Check(PosEx('zz-target', all) = 0);
  Check(PosEx('991177', all) = 0);
  Check(PosEx('total', all) = 0);
  Check(PosEx(TRIGGER_MEMBER, all) = 0);
  CheckEqual(fFake.Log, '');
end;

procedure TTestAgentGraphTool.BadBindings;
var
  bad: variant;
  tools: array of variant;
  i: PtrInt;
begin
  Check(not Refused([Binding('lookup', 'lookup_invoice')]));
  // one tool per graph, one graph per name
  Check(Refused([Binding('lookup', 'a_tool'), Binding('lookup', 'b_tool')]));
  Check(Refused([Binding('one', 'a_tool'), Binding('two', 'a_tool')]));
  Check(Refused([Binding('one', 'a_tool'), Binding('two', 'A_Tool')]));
  // a name a provider accepts
  Check(Refused([Binding('lookup', '')]));
  Check(Refused([Binding('lookup', 'look up')]));
  Check(Refused([Binding('lookup', 'delegate')]));
  Check(Refused([Binding('lookup', 'read_file')]));
  Check(Refused([Binding('lookup', 'mcp_echo')]));
  Check(Refused([Binding('lookup', RawUtf8OfChar('a', 65))]));
  // an exact graph
  Check(Refused([Binding('', 'a_tool')]));
  Check(Refused([Binding('lookup', 'a_tool', 0)]));
  Check(Refused([Binding('lookup', 'a_tool', -1)]));
  Check(Refused([Binding('lookup', 'a_tool', 1, 0)]));
  // both schemas, in the subset which is checked
  bad := Binding('lookup', 'a_tool');
  TDocVariantData(bad).Delete('outputSchema');
  Check(Refused([bad]));
  bad := Binding('lookup', 'a_tool');
  TDocVariantData(bad).AddOrUpdateValue('inputSchema', IN_SCHEMA);
  Check(Refused([bad]), 'a schema is an object, not its text');
  bad := Binding('lookup', 'a_tool');
  TDocVariantData(bad).AddOrUpdateValue('inputSchema',
    _JsonFast('{"type":"object","minProperties":1}'));
  Check(Refused([bad]));
  bad := Binding('lookup', 'a_tool');
  TDocVariantData(bad).AddOrUpdateValue('outputSchema',
    _JsonFast('{"type":"array"}'));
  Check(Refused([bad]));
  // what names a trigger is never an argument
  bad := Binding('lookup', 'a_tool');
  TDocVariantData(bad).AddOrUpdateValue('inputSchema', _JsonFast(
    '{"type":"object","properties":{"_trigger":{"type":"string"}}}'));
  Check(Refused([bad]));
  // not a list of objects
  fRun.GraphToolBinding := _ObjFast(['user', '', 'tools', 'lookup']);
  try
    TFakeGraphTools.Create(fRun, fRegistry, nil).Free;
    Check(false);
  except
    on E: EGraph do
      Check(true);
  end;
  // no more than a model can choose from
  SetLength(tools, MAX_GRAPH_TOOLS);
  for i := 0 to high(tools) do
    tools[i] := Binding(FormatUtf8('g%', [i]), FormatUtf8('tool_%', [i]), 1, i + 1);
  Check(not Refused(tools));
  SetLength(tools, MAX_GRAPH_TOOLS + 1);
  tools[high(tools)] := Binding('last', 'tool_last', 1, 999);
  Check(Refused(tools));
end;

procedure TTestAgentGraphTool.Arguments;
var
  said: RawUtf8;
begin
  Node([Binding('lookup', 'lookup_invoice')]);
  // the exact name only
  CheckEqual(Call('lookup', '{"id":1}'), ERR_UNKNOWN);
  CheckEqual(Call('Lookup_Invoice', '{"id":1}'), ERR_UNKNOWN);
  CheckEqual(Call('lookup_invoice ', '{"id":1}'), ERR_UNKNOWN);
  CheckEqual(Call('', '{"id":1}'), ERR_UNKNOWN);
  CheckEqual(Call(HIDDEN, '{"id":1}'), ERR_UNKNOWN);
  // one strict JSON object which follows the schema
  Check(IdemPChar(pointer(Call('lookup_invoice', '')), 'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{}')), 'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '[1]')), 'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{id:1}')), 'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{"id":1} and more')),
    'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{"id":1,"id":2}')),
    'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{"id":1.5}')),
    'ERROR: INVALID ARGUMENTS'));
  Check(IdemPChar(pointer(Call('lookup_invoice', '{"id":1,"_trigger":"t1"}')),
    'ERROR: INVALID ARGUMENTS'));
  // what was given is never said again
  said := Call('lookup_invoice', '{"id":"' + HIDDEN + '"}');
  Check(IdemPChar(pointer(said), 'ERROR: INVALID ARGUMENTS'));
  said := Call('lookup_invoice', '{"id":1,"' + HIDDEN + '":true}');
  Check(IdemPChar(pointer(said), 'ERROR: INVALID ARGUMENTS'));
  // nor read when it is too long
  CheckEqual(Call('lookup_invoice', '{"id":1' +
    RawUtf8OfChar(' ', MAX_GRAPH_TOOL_ARGS) + '}'),
    'Error: the arguments are too long');
  // nothing was admitted nor executed for any of these
  CheckEqual(fFake.Log, '');
  // blanks around the object are not an error
  CheckEqual(Call('lookup_invoice', ' {"id" : 1} '), '{"total":42}');
  CheckEqual(fFake.Log, 'admit lookup#7;run lookup;');
  // a schema which lets anything in still lets no trigger in
  Node([_ObjFast(['graph', 'lookup', 'version', 1, 'graphId', 7,
    'name', 'lookup_invoice', 'description', 'Look up invoice',
    'inputSchema', _JsonFast('{"type":"object"}'),
    'outputSchema', _JsonFast(OUT_SCHEMA)])]);
  Check(IdemPChar(pointer(Call('lookup_invoice', '{"_trigger":"t1"}')),
    'ERROR: INVALID ARGUMENTS'));
  CheckEqual(fFake.Log, '');
  CheckEqual(Call('lookup_invoice', '{"any":"thing"}'), '{"total":42}');
end;

procedure TTestAgentGraphTool.Executed;
begin
  Node([Binding('lookup', 'lookup_invoice', 2, 7),
        Binding('other', 'other_tool', 1, 8)]);
  fFake.Gives := '{"total":42,"note":"paid"}';
  CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":42,"note":"paid"}');
  // admitted again before it is executed, then executed as it was admitted
  CheckEqual(fFake.Log, 'admit lookup#7;run lookup;');
  CheckEqual(length(fFake.Inputs), 1);
  CheckEqual(fFake.Inputs[0], '{"id":5}');
  // and so is each call, of each tool
  fFake.Gives := '{"total":1}';
  CheckEqual(Call('other_tool', '{"id":6}'), '{"total":1}');
  CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":1}');
  CheckEqual(fFake.Log, 'admit lookup#7;run lookup;admit other#8;run other;' +
    'admit lookup#7;run lookup;');
end;

procedure TTestAgentGraphTool.Replayed;
var
  first, second, third, other: RawUtf8;
  i: PtrInt;
begin
  Node([Binding('lookup', 'lookup_invoice'), Binding('other', 'other_tool', 1, 8)]);
  Call('lookup_invoice', '{"id":5}');
  Call('lookup_invoice', '{"id":5}');
  Call('lookup_invoice', '{"id":6}');
  Call('other_tool', '{"id":5}');
  if not CheckEqual(length(fFake.Keys), 4) then
    exit;
  first := fFake.Keys[0];
  second := fFake.Keys[1];
  third := fFake.Keys[2];
  other := fFake.Keys[3];
  // the same call twice in a turn is two executions
  Check(first <> second);
  Check(second <> third);
  Check(first <> other);
  // a key may be a part of the name of a journal, and says nothing
  CheckEqual(length(first), 64);
  for i := 1 to length(first) do
    Check(first[i] in ['0'..'9', 'a'..'f']);
  // the node is tried again: the same calls find what they did
  Node([Binding('lookup', 'lookup_invoice'), Binding('other', 'other_tool', 1, 8)]);
  // a refused call is none, and the other tool does not count
  Call('lookup_invoice', '{"id":"five"}');
  Call('other_tool', '{"id":5}');
  Call('lookup_invoice', ' { "id" : 5 } ');
  Call('lookup_invoice', '{"id":5}');
  if not CheckEqual(length(fFake.Keys), 3) then
    exit;
  CheckEqual(fFake.Keys[0], other);
  CheckEqual(fFake.Keys[1], first);
  CheckEqual(fFake.Keys[2], second);
  // other arguments at the same place are another execution
  Node([Binding('lookup', 'lookup_invoice')]);
  Call('lookup_invoice', '{"id":6}');
  Check(fFake.Keys[0] <> first);
  // and so are another version, and another graph with the same name
  Node([Binding('lookup', 'lookup_invoice', 2)]);
  Call('lookup_invoice', '{"id":5}');
  Check(fFake.Keys[0] <> first);
  Node([Binding('lookup', 'lookup_invoice', 1, 70)]);
  Call('lookup_invoice', '{"id":5}');
  Check(fFake.Keys[0] <> first);
  Node([Binding('lookup2', 'lookup_invoice')]);
  Call('lookup_invoice', '{"id":5}');
  Check(fFake.Keys[0] <> first);
end;

procedure TTestAgentGraphTool.NotAdmitted;
begin
  Node([Binding('lookup', 'lookup_invoice')]);
  CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":42}');
  // its user took it back meanwhile: the next call is refused, replayed or not
  fFake.Refuse := true;
  fFake.Log := '';
  CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_UNAVAILABLE);
  CheckEqual(Call('lookup_invoice', '{"id":6}'), ERR_UNAVAILABLE);
  CheckEqual(fFake.Log, 'admit lookup#7;admit lookup#7;');
  CheckEqual(length(fFake.Keys), 1);
  // and is executed when it is given back
  fFake.Refuse := false;
  CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":42}');
end;

procedure TTestAgentGraphTool.Failures;
begin
  Node([Binding('lookup', 'lookup_invoice')]);
  fFake.Fail := true;
  // why a graph failed is in its run, not in what a model reads
  CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_FAILED);
  CheckEqual(fFake.Log, 'admit lookup#7;run lookup;');
  fFake.Fail := false;
  CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":42}');
end;

procedure TTestAgentGraphTool.BadOutput;

  procedure Bad(const aGiven: RawUtf8);
  begin
    fFake.Gives := aGiven;
    CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_RESULT, aGiven);
  end;

begin
  Node([Binding('lookup', 'lookup_invoice')]);
  Bad('{}');
  Bad('{"total":"' + HIDDEN + '"}');
  Bad('{"total":1,"' + HIDDEN + '":2}');
  Bad('{"total":1.5}');
  Bad('[{"total":1}]');
  Bad('"' + HIDDEN + '"');
  Bad('12');
  Bad('null');
  Bad('{"total":1,"note":"' + RawUtf8OfChar('n', MAX_GRAPH_TOOL_RESULT) + '"}');
  fFake.Gives := '{"total":1,"note":"' + RawUtf8OfChar('n', 100) + '"}';
  CheckEqual(Call('lookup_invoice', '{"id":5}'), fFake.Gives);
end;

procedure TTestAgentGraphTool.Masked;
var
  said: RawUtf8;
begin
  Node([Binding('lookup', 'lookup_invoice')]);
  // what follows the schema may still be a secret of the user
  fFake.Gives := '{"total":3,"token":"' + HIDDEN + '","note":"Bearer ' +
    HIDDEN + '-abcdef0123456789"}';
  said := Call('lookup_invoice', '{"id":5}');
  Check(PosEx('"total":3', said) > 0);
  Check(PosEx(harness.app.graph.mask.MASKED, said) > 0);
  Check(PosEx('abcdef0123456789', said) = 0);
  CheckEqual(said, '{"total":3,"token":"***","note":"Bearer ***"}');
end;

procedure TTestAgentGraphTool.Bounded;
var
  i: integer;
begin
  CheckEqual(MAX_GRAPH_TOOL_CALLS, 64);
  Node([Binding('lookup', 'lookup_invoice'), Binding('other', 'other_tool', 1, 8)]);
  for i := 1 to MAX_GRAPH_TOOL_CALLS - 2 do
    CheckEqual(Call('lookup_invoice', FormatUtf8('{"id":%}', [i])), '{"total":42}');
  // a refused call of a tool is a call
  Check(IdemPChar(pointer(Call('lookup_invoice', '{}')), 'ERROR: INVALID ARGUMENTS'));
  CheckEqual(Call('other_tool', '{"id":1}'), '{"total":42}');
  CheckEqual(length(fFake.Keys), MAX_GRAPH_TOOL_CALLS - 1);
  fFake.Log := '';
  // all the tools of the node share what is left
  CheckEqual(Call('lookup_invoice', '{"id":1}'), ERR_NO_CALL);
  CheckEqual(Call('other_tool', '{"id":1}'), ERR_NO_CALL);
  CheckEqual(Call('other_tool', '{}'), ERR_NO_CALL);
  CheckEqual(fFake.Log, '');
  // another execution of the node has its own
  Node([Binding('lookup', 'lookup_invoice')]);
  CheckEqual(Call('lookup_invoice', '{"id":1}'), '{"total":42}');
end;

procedure TTestAgentGraphTool.Cancelled;
begin
  fRun.Cancel := TCancelToken.Create;
  try
    Node([Binding('lookup', 'lookup_invoice')]);
    CheckEqual(Call('lookup_invoice', '{"id":5}'), '{"total":42}');
    // stopped while its graph runs: what it gave is not given
    fFake.CancelInRun := fRun.Cancel;
    fFake.Log := '';
    CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_NOT_EXECUTED);
    CheckEqual(fFake.Log, 'admit lookup#7;run lookup;');
    // then nothing is admitted nor started
    fFake.Log := '';
    CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_NOT_EXECUTED);
    CheckEqual(Call('lookup_invoice', '{}'), ERR_NOT_EXECUTED);
    CheckEqual(fFake.Log, '');
    // a failure of a stopped run is not told as one
    fBox := nil;
    fFake := nil;
    fRun.Cancel := TCancelToken.Create;
    Node([Binding('lookup', 'lookup_invoice')]);
    fFake.CancelInRun := fRun.Cancel;
    fFake.Fail := true;
    CheckEqual(Call('lookup_invoice', '{"id":5}'), ERR_NOT_EXECUTED);
  finally
    fBox := nil;
    fFake := nil;
    fRun.Cancel := nil;
  end;
end;

end.
