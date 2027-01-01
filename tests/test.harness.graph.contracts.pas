/// the output contract of an agent node
unit test.harness.graph.contracts;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.infra.http,
  harness.infra.cli,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.flow,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.agent,
  mormot.ai.mcp,
  mormot.ai.mcp.server,
  harness.app.subgraph,
  harness.app.secrets,
  harness.serv.host,
  harness.infra.native,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  mormot.ai.agent,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.toolbox,
  test.harness.agent,
  test.harness.graph.agents,
  test.harness.graph.utils;

type
  TTestGraphContracts = class(TGraphTest)
  published
    /// outputSchema, outputRules and maxRepairs: what an editor is told, and
    // what is refused before a run
    procedure AgentContractFields;
    /// an answer which is a checked value: given to the next node, corrected,
    // or a failure - through a provider, this computer and the catalogue
    procedure AgentContracts;
  end;

implementation

const
  /// an invoice: nested members, a choice, an array, and nothing else
  CONTRACT_SCHEMA = '{"type":"object","required":["invoice"],' +
    '"additionalProperties":false,"properties":{"invoice":{"type":"object",' +
    '"required":["total","state"],"additionalProperties":false,' +
    '"properties":{"total":{"type":"number"},' +
    '"state":{"type":"string","enum":["open","paid"]},' +
    '"lines":{"type":"array","items":{"type":"string"}}}}}}';
  /// what no schema says of its values
  CONTRACT_RULES = '[{"path":"invoice.total","op":"gte","value":0},' +
    '{"path":"invoice.state","op":"nonempty"}]';

type
  /// executes an agent node as the step of a flow, with no runner: the
  // definition which only a launcher gives is set here
  TContractAgent = class
  public
    Kind: INodeKind;
    Params, Definition, Output: variant;
    /// what the node was given, once it is done
    Kept: RawUtf8;
    procedure Step(aContext: TFlowContext);
  end;

procedure TContractAgent.Step(aContext: TFlowContext);
var
  run: TNodeRun;
begin
  VarClear(Output);
  run := TNodeRun.Create;
  try
    run.NodeId := 'a';
    run.Params := Params;
    run.Inputs := _ObjFast([]);
    run.Cancel := aContext.Cancel;
    run.Attempt := 1;
    run.Host := aContext;
    run.Priced := true;
    run.AgentDefinition := Definition;
    try
      Kind.Execute(run);
    finally
      Kept := VariantSaveJson(run.Params);
    end;
    Output := run.Output;
    aContext.Output := run.Output;
  finally
    run.Free;
  end;
end;

/// a member of what a node gave, as the template of the next node reads it
function Member(const aOutput: variant; const aPath: RawUtf8): RawUtf8;
var
  v: variant;
begin
  if ValueByPath(aOutput, aPath, v) then
    result := ValueText(v)
  else
    result := '<none>';
end;

procedure TTestGraphContracts.AgentContractFields;
var
  stage: TAgentStage;
  registry: TNodeRegistry;
  info: TNodeKindInfo;
  g: TGraphDef;

  function Field(const aName: RawUtf8): TNodeField;
  var
    i: PtrInt;
  begin
    for i := 0 to high(info.Fields) do
      if info.Fields[i].Name = aName then
      begin
        result := info.Fields[i];
        exit;
      end;
    Check(false, aName);
    Finalize(result);
    FillCharFast(result, SizeOf(result), 0);
  end;

  function Problems(const aParams: RawUtf8): RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    result := RawUtf8ArrayToCsv(ValidateGraph(g, registry), '; ');
  end;

  procedure Valid(const aParams: RawUtf8);
  begin
    CheckEqual(Problems(aParams), '', aParams);
  end;

  procedure Refused(const aParams, aWhy: RawUtf8);
  var
    said: RawUtf8;
  begin
    said := Problems(aParams);
    Check(PosEx(aWhy, said) > 0, aParams + ': ' + said);
    Check(PosEx('Node [a] ', said) = 1, said);
  end;

  // a node with its own model, and this contract
  function Own(const aSchema, aRules: RawUtf8; const aRepairs: variant): RawUtf8;
  begin
    result := JsonEncode(['model', 'm', 'outputSchema', aSchema,
      'outputRules', aRules, 'maxRepairs', aRepairs]);
  end;

begin
  fDb := THarnessDatabase.Create('');
  stage := TAgentStage.Create(nil, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  g := TGraphDef.Create;
  try
    info := registry.Find('agent').Info;
    // what an editor is told: a contract is written, never filled by a value
    Check(Field('outputSchema').Kind = nfRaw, 'given as written');
    CheckEqual(Field('outputSchema').Default, '', 'a text by default');
    CheckEqual(Field('outputSchema').When, '', 'with or without the catalogue');
    Check(not Field('outputSchema').Required);
    Check(Field('outputRules').Kind = nfRaw);
    CheckEqual(Field('outputRules').Default, '');
    CheckEqual(Field('outputRules').When, '');
    Check(Field('maxRepairs').Kind = nfNumber);
    CheckEqual(Field('maxRepairs').Default, '0');
    CheckEqual(Field('maxRepairs').When, '');
    Check(PosEx('schema', info.Help) > 0, 'the help says it');
    Check(PosEx('validation', info.Help) > 0, 'and what it gives');
    // what every agent gives did not move: result is only there with a schema
    CheckEqual(RawUtf8ArrayToCsv(info.Gives), 'answer,tree,session');
    CheckEqual(Field('prompt').Default, '{{in}}');
    CheckEqual(Field('agentRef').When, '');
    CheckEqual(Field('version').When, 'agentRef!=');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // no contract, as before
    Valid('{"model":"m"}');
    Valid('{"model":"m","outputSchema":"","outputRules":"","maxRepairs":0}');
    Valid('{"model":"m","outputSchema":null,"outputRules":null,' +
      '"maxRepairs":null}');
    Valid('{"model":"m","outputSchema":"  ","maxRepairs":""}');
    // a schema, with or without rules and repairs
    Valid(JsonEncode(['model', 'm', 'outputSchema', CONTRACT_SCHEMA]));
    Valid(Own(CONTRACT_SCHEMA, CONTRACT_RULES, 0));
    Valid(Own(CONTRACT_SCHEMA, CONTRACT_RULES, 3));
    Refused(JsonEncode(['model', 'm', 'outputSchema', CONTRACT_SCHEMA,
      'maxTurns', 1]), 'two turns');
    Valid(Own(CONTRACT_SCHEMA, '', '2'));
    Valid(Own(CONTRACT_SCHEMA, CONTRACT_RULES, ' 1 '));
    Valid(Own('{"type":"object","properties":{"a":{"type":"string"},' +
      '"n":{"type":"number"}}}', '[{"path":"a","op":"eq","value":"x"},' +
      '{"path":"n","op":"lte","value":9}]', 1));
    // as the contract of a node which runs as an agent of the catalogue
    Valid(JsonEncode(['agentRef', 'writer', 'version', 2,
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', CONTRACT_RULES,
      'maxRepairs', 3]));
    Refused(JsonEncode(['agentRef', 'writer', 'outputSchema', 'nothing']),
      'output contract');
    Refused(JsonEncode(['agentRef', 'writer', 'outputRules', CONTRACT_RULES]),
      'output contract');
    Refused(JsonEncode(['agentRef', 'writer', 'outputSchema', '{{in.schema}}']),
      'template');
    Refused(JsonEncode(['agentRef', '{{in.name}}',
      'outputSchema', CONTRACT_SCHEMA]), 'template');
    // what is no schema of this kind
    Refused(Own('nothing', '', 0), 'output contract');
    Refused(Own('{"type":"object"', '', 0), 'output contract');
    Refused(Own('[]', '', 0), 'output contract');
    Refused(Own('"object"', '', 0), 'output contract');
    Refused(Own('{"type":"array","items":{"type":"string"}}', '', 0),
      'output contract');
    Refused(Own('{"type":"string"}', '', 0), 'output contract');
    // a constraint which would not be checked is not accepted
    Refused(Own('{"type":"object","properties":{"a":{"type":"string",' +
      '"pattern":"^a"}}}', '', 0), 'output contract');
    Refused(Own('{"type":"object","properties":{"a":{"type":"number",' +
      '"minimum":1}}}', '', 0), 'output contract');
    Refused(Own('{"type":"object","properties":{"a":{"$ref":"#/b"}}}', '', 0),
      'output contract');
    Refused(Own('{"type":"object","properties":{"a":{"type":"date"}}}', '', 0),
      'output contract');
    // nor are rules which are none
    Refused(Own(CONTRACT_SCHEMA, 'nothing', 0), 'output contract');
    Refused(Own(CONTRACT_SCHEMA, '{"path":"invoice.total","op":"gte",' +
      '"value":0}', 0), 'output contract');
    Refused(Own(CONTRACT_SCHEMA, '[{"path":"invoice.total","op":"between",' +
      '"value":0}]', 0), 'output contract');
    Refused(Own(CONTRACT_SCHEMA, '[{"op":"gte","value":0}]', 0),
      'output contract');
    Refused(Own(CONTRACT_SCHEMA, '["invoice.total"]', 0), 'output contract');
    // rules and repairs are the ones of a schema
    Refused(Own('', CONTRACT_RULES, 0), 'output contract');
    Refused(Own('', '', 2), 'output contract');
    // a contract is written in the graph: no input chooses what is checked
    Refused(Own('{{in.schema}}', '', 0), 'template');
    Refused(Own('{"type":"object","required":["{{in.name}}"]}', '', 0),
      'template');
    Refused(Own(CONTRACT_SCHEMA, '{{in.rules}}', 0), 'template');
    Refused(Own(CONTRACT_SCHEMA, '[{"path":"invoice.total","op":"gte",' +
      '"value":{{in.least}}}]', 0), 'template');
    Refused(Own(CONTRACT_SCHEMA, '', '{{in.times}}'), 'repairs');
    // it is JSON written as a text, as its field says
    Refused('{"model":"m","outputSchema":{"type":"object"}}', 'not a text');
    Refused('{"model":"m","outputSchema":7}', 'not a text');
    Refused('{"model":"m","outputSchema":true}', 'not a text');
    Refused('{"model":"m","outputSchema":"{\"type\":\"object\"}",' +
      '"outputRules":[{"path":"a","op":"nonempty"}]}', 'not a text');
    // a few repairs, which are a whole number
    Refused(Own(CONTRACT_SCHEMA, '', 4), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', -1), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', 1.5), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', '10'), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', '+1'), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', 'many'), 'repairs');
    Refused(Own(CONTRACT_SCHEMA, '', true), 'repairs');
    // a program answers as it wants: it is refused with a contract
    Refused(JsonEncode(['program', 'claude', 'outputSchema', CONTRACT_SCHEMA]),
      'structured');
    Refused(JsonEncode(['program', 'codex', 'model', 'm',
      'outputSchema', CONTRACT_SCHEMA, 'maxRepairs', 1]), 'structured');
    Valid('{"program":"claude"}');
    // a model of this computer has one as any provider
    Valid(JsonEncode(['provider', 'this computer', 'localModel', 'small.gguf',
      'outputSchema', CONTRACT_SCHEMA, 'maxRepairs', 1]));
    Valid(JsonEncode(['provider', 'anthropic', 'model', 'big',
      'outputSchema', CONTRACT_SCHEMA]));
    // what was refused before still is
    Refused(JsonEncode(['prompt', 'x', 'outputSchema', CONTRACT_SCHEMA]),
      'has no model');
  finally
    g.Free;
    registry.Free;
    stage.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphContracts.AgentContracts;
var
  script, own: TScriptedClient;
  client, ownRef: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  fake: TFakeProgram;
  process: IProcessRunner;
  prices: TModelPrices;
  programs: TCliPrograms;
  providers: TFakeProviders;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  direct: TContractAgent;
  g, solo: TGraphDef;
  f, alone: TFlow;
  r: TGraphNodeResultDynArray;
  step: TFlowResult;
  tree: TFileTree;
  input: variant;
  name, why: RawUtf8;
  asked, steps, version: integer;

  // a node of the usual provider, with the contract of an invoice
  function Contract(const aPrompt: RawUtf8; aRepairs: integer): RawUtf8;
  begin
    result := JsonEncode(['model', 'm', 'prompt', aPrompt,
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', CONTRACT_RULES,
      'maxRepairs', aRepairs]);
  end;

  procedure RunAlone(const aParams: RawUtf8);
  begin
    solo.Nodes[1].Params := _JsonFast(aParams);
    r := graphs.Execute(solo, alone, input);
  end;

  // the model was asked aTurns times, and what it said is no result
  procedure Fails(const aParams: RawUtf8; aTurns: integer;
    const aWhat: RawUtf8);
  begin
    asked := script.Count;
    RunAlone(aParams);
    Check(r[1].State = gnFailed, aWhat);
    Check(r[1].Error <> '', aWhat);
    CheckEqual(script.Count, asked + aTurns, aWhat);
    CheckEqual(Member(r[1].Output, 'result'), '<none>', aWhat);
  end;

  // refused by what the parameters tell: nobody is asked, nothing is started
  procedure Refused(const aParams, aWhy: RawUtf8);
  var
    before, beforeOwn, beforeAsked, beforeRuns: integer;
  begin
    before := script.Count;
    beforeOwn := own.Count;
    beforeAsked := providers.Asked;
    beforeRuns := fake.Runs;
    try
      RunAlone(aParams);
      Check(r[1].State = gnFailed, aWhy);
      Check(PosEx(aWhy, r[1].Error) > 0, r[1].Error);
    except
      on E: Exception do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, E.Message);
    end;
    CheckEqual(script.Count, before, aWhy);
    CheckEqual(own.Count, beforeOwn, aWhy);
    CheckEqual(providers.Asked, beforeAsked, aWhy);
    CheckEqual(fake.Runs, beforeRuns, 'the program was not started');
  end;

  // as a step, with the definition a launcher would give
  function Given(const aParams, aDefinition: RawUtf8): boolean;
  begin
    direct.Params := _JsonFast(aParams);
    direct.Definition := _JsonFast(aDefinition);
    inc(steps);
    step := alone.TryStep(FormatUtf8('given%', [steps]), '', direct.Step);
    result := step.State = fsCompleted;
    // what the node was given is what its journal may show
    CheckEqual(direct.Kept, VariantSaveJson(direct.Params), 'untouched');
  end;

begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  own := TScriptedClient.Create;
  ownRef := own;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  fake := TFakeProgram.Create;
  process := fake;
  prices := TModelPrices.Create;
  programs := TCliPrograms.Create(prices, fDb.Trees, fDb.Sessions, process);
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage, programs.Proposer, providers.Client);
  graphs := TGraphRunner.Create(registry);
  direct := TContractAgent.Create;
  direct.Kind := registry.Find('agent');
  g := TGraphDef.Create;
  solo := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'contracts');
  alone := TFlow.Create(fDb.Flows, 'contract alone');
  tree := TFileTree.Create;
  steps := 0;
  try
    // an agent which bills, and one which is told what was billed
    g.AddNode('t', 'trigger.manual');
    g.AddNode('bill', 'agent', Contract('Bill the rain.', 1));
    g.AddNode('tell', 'agent', '{"model":"m","write":false,"prompt":' +
      '"Total {{in.result.invoice.total}}, {{in.result.invoice.state}}, ' +
      'after {{in.validation.repairs}} repair, valid {{in.validation.valid}}."}');
    g.AddLink('t', 'out', 'bill', 'in');
    g.AddLink('bill', 'out', 'tell', 'in');
    // it works with its tools, answers with a sentence, then as it was asked
    script.Call('write_file', '{"path":"bill.txt","content":"12"}');
    script.Say('The total is twelve.');
    script.Say('{}');
    script.Say('{"invoice":{"total":12,"state":"open","lines":["rain"]}}');
    script.Say('Noted.');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error + r[2].Error);
    // the correction is one more answer: no tool is called again for it
    CheckEqual(script.Count, 5, 'its work, its answer, one repair, the next');
    Check(_Safe(r[1].Output)^.U['answer'] <> '', 'still its text');
    Check(_Safe(r[1].Output)^.I['session'] <> 0);
    CheckEqual(_Safe(r[1].Output)^.Count, 5,
      'answer, tree, session, result, validation');
    CheckEqual(Member(r[1].Output, 'result.invoice.total'), '12');
    CheckEqual(Member(r[1].Output, 'result.invoice.state'), 'open');
    CheckEqual(Member(r[1].Output, 'result.invoice.lines.0'), 'rain');
    CheckEqual(VariantSaveJson(_Safe(r[1].Output)^.Value['validation']),
      '{"valid":true,"repairs":1}');
    Check(fDb.Trees.LoadTree(_Safe(r[1].Output)^.U['tree'], tree));
    Check(tree.Exists('bill.txt'), 'what it wrote before is kept');
    // the next node reads the value, not a text it would have to parse
    CheckEqual(script.LastContent(4),
      'Total 12, open, after 1 repair, valid true.');
    CheckEqual(_Safe(r[2].Output)^.U['answer'], 'Noted.');
    CheckEqual(_Safe(r[2].Output)^.Count, 3, 'no contract, nothing more');
    // what was checked is kept with the run: nobody is asked again
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r));
    CheckEqual(script.Count, 5, 'resumed');
    Check(r[1].Resumed);
    CheckEqual(Member(r[1].Output, 'result.invoice.total'), '12');
    CheckEqual(Member(r[1].Output, 'validation.repairs'), '1');
    // alone, and right at once: no repair
    solo.AddNode('t', 'trigger.manual');
    solo.AddNode('one', 'agent');
    solo.AddLink('t', 'out', 'one', 'in');
    script.Say('Zero.');
    script.Say('{"invoice":{"total":0,"state":"paid"}}');
    RunAlone(Contract('Bill nothing.', 3));
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.Count, 7);
    CheckEqual(Member(r[1].Output, 'result.invoice.total'), '0');
    CheckEqual(VariantSaveJson(_Safe(r[1].Output)^.Value['validation']),
      '{"valid":true,"repairs":0}');
    // without a contract nothing moved: its prompt, and what it gives
    script.Say('plain');
    RunAlone('{"model":"m","prompt":"Say it."}');
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.LastContent(script.Count - 1), 'Say it.');
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'plain');
    CheckEqual(_Safe(r[1].Output)^.Count, 3, 'answer, tree, session');
    script.Say('{"invoice":{"total":-5}}');
    RunAlone('{"model":"m","prompt":"Say it again.","outputSchema":"",' +
      '"outputRules":" ","maxRepairs":0}');
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.LastContent(script.Count - 1), 'Say it again.');
    CheckEqual(_Safe(r[1].Output)^.U['answer'], '{"invoice":{"total":-5}}',
      'a text which nobody checks');
    CheckEqual(_Safe(r[1].Output)^.Count, 3);
    CheckEqual(script.Count, 9);
    script.Say('Work finished.');
    script.Say('It is twelve.');
    Fails(Contract('No JSON.', 0), 2, 'no repair is allowed');
    script.Say('Work finished.');
    script.Say('{"invoice":{"total":-3,"state":"open"}}');
    script.Say('{"invoice":{"total":-2,"state":"open"}}');
    script.Say('{"invoice":{"total":-1,"state":"open"}}');
    Fails(Contract('Always less.', 2), 4, 'two repairs, and no more');
    script.Say('Three.');
    script.Say('{"invoice":{"total":-3,"state":"open"}}');
    script.Say('{"invoice":{"total":3,"state":"open"}}');
    asked := script.Count;
    RunAlone(Contract('Less, then more.', 2));
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.Count, asked + 3);
    CheckEqual(Member(r[1].Output, 'result.invoice.total'), '3');
    CheckEqual(Member(r[1].Output, 'validation.repairs'), '1');
    // a provider of its own
    own.Say('Three.');
    own.Say('{"invoice":{"total":3,"state":"paid","lines":["a","b"]}}');
    RunAlone(JsonEncode(['model', 'llama', 'prompt', 'Bill it there.',
      'provider', 'openai compatible',
      'providerUrl', 'http://127.0.0.1:11434/v1',
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', CONTRACT_RULES]));
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(providers.Asked, 1);
    CheckEqual(providers.Kind, 'openai');
    CheckEqual(own.Count, 2);
    CheckEqual(Member(r[1].Output, 'result.invoice.lines.1'), 'b');
    CheckEqual(VariantSaveJson(_Safe(r[1].Output)^.Value['validation']),
      '{"valid":true,"repairs":0}');
    // a model of this computer, which is corrected as the others
    own.Say('Three.');
    own.Say('{}');
    own.Say('{"invoice":{"total":3,"state":"paid"}}');
    RunAlone(JsonEncode(['prompt', 'Bill it here.', 'provider', 'this computer',
      'localModel', 'small.gguf', 'outputSchema', CONTRACT_SCHEMA,
      'maxRepairs', 1]));
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(providers.Asked, 2);
    CheckEqual(providers.Kind, 'native');
    CheckEqual(providers.Url, 'small.gguf');
    CheckEqual(own.Count, 5);
    CheckEqual(Member(r[1].Output, 'result.invoice.state'), 'paid');
    CheckEqual(Member(r[1].Output, 'validation.repairs'), '1');
    own.Say('Three.');
    own.Say('{}');
    asked := own.Count;
    RunAlone(JsonEncode(['prompt', 'Bill it here, once.',
      'provider', 'this computer', 'localModel', 'small.gguf',
      'outputSchema', CONTRACT_SCHEMA]));
    Check(r[1].State = gnFailed, 'no repair by default');
    CheckEqual(own.Count, asked + 2);
    // a contract which is none is refused before anybody is asked
    Refused(JsonEncode(['model', 'm', 'prompt', 'x', 'outputSchema', 'nothing']),
      'output contract');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x', 'outputSchema',
      '{"type":"object","properties":{"a":{"type":"string","pattern":"^a"}}}']),
      'output contract');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x',
      'outputRules', CONTRACT_RULES]), 'output contract');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x', 'maxRepairs', 2]),
      'output contract');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x',
      'outputSchema', CONTRACT_SCHEMA, 'outputRules',
      '[{"path":"invoice.total","op":"between","value":0}]']),
      'output contract');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x',
      'outputSchema', CONTRACT_SCHEMA, 'maxRepairs', 4]), 'repairs');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x',
      'outputSchema', '{{in.schema}}']), 'template');
    Refused(JsonEncode(['model', 'm', 'prompt', 'x',
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', '{{in.rules}}']),
      'template');
    Refused('{"model":"m","prompt":"x","outputSchema":{"type":"object"}}',
      'not a text');
    Refused(JsonEncode(['model', 'llama', 'prompt', 'x',
      'provider', 'openai compatible',
      'providerUrl', 'http://127.0.0.1:11434/v1',
      'outputSchema', 'nothing']), 'output contract');
    // a program answers as it wants: none is started with a contract
    Refused(JsonEncode(['prompt', 'x', 'program', 'claude',
      'outputSchema', CONTRACT_SCHEMA]), 'structured');
    Refused(JsonEncode(['prompt', 'x', 'program', 'codex', 'model', 'gpt',
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', CONTRACT_RULES,
      'maxRepairs', 1]), 'structured');
    CheckEqual(fake.Runs, 0);
    RunAlone('{"prompt":"Say hello.","program":"claude"}');
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(fake.Runs, 1, 'and is started as before without one');
    CheckEqual(_Safe(r[1].Output)^.Count, 3);
    // an agent of the catalogue: the contract is the one of the node, and
    // everything else the one of its definition
    script.Say('Seven.');
    script.Say('{}');
    script.Say('{"invoice":{"total":7,"state":"open"}}');
    asked := script.Count;
    Check(Given(JsonEncode(['agentRef', 'writer', 'version', 2,
      'prompt', 'Bill.', 'model', 'other', 'program', 'claude',
      'outputSchema', CONTRACT_SCHEMA, 'outputRules', CONTRACT_RULES,
      'maxRepairs', 1]),
      '{"model":"cat-m","systemPrompt":"Bill only."}'), step.Error);
    CheckEqual(script.Count, asked + 3);
    CheckEqual(script.Request(asked).Model, 'cat-m');
    CheckEqual(fake.Runs, 1, 'no program of the node');
    CheckEqual(Member(direct.Output, 'result.invoice.total'), '7');
    CheckEqual(VariantSaveJson(_Safe(direct.Output)^.Value['validation']),
      '{"valid":true,"repairs":1}');
    CheckEqual(_Safe(direct.Output)^.Count, 5);
    // which agent it is, and which of its versions, is still what it says
    why := AgentRefOf(direct.Params, name, version);
    CheckEqual(why, '');
    CheckEqual(name, 'writer');
    CheckEqual(version, 2);
    // with no contract it gives what it always gave
    script.Say('Seven.');
    Check(Given('{"agentRef":"writer","prompt":"Bill."}',
      '{"model":"cat-m"}'), step.Error);
    CheckEqual(_Safe(direct.Output)^.U['answer'], 'Seven.');
    CheckEqual(_Safe(direct.Output)^.Count, 3);
    // its own provider is asked, and checked the same
    own.Say('Eight.');
    own.Say('{"invoice":{"total":8,"state":"paid"}}');
    asked := own.Count;
    Check(Given(JsonEncode(['agentRef', 'writer', 'prompt', 'Bill there.',
      'outputSchema', CONTRACT_SCHEMA]),
      '{"model":"llama","provider":"openai compatible",' +
      '"providerUrl":"http://127.0.0.1:11434/v1"}'), step.Error);
    CheckEqual(own.Count, asked + 2);
    CheckEqual(Member(direct.Output, 'result.invoice.total'), '8');
    // what it answers wrong is its failure, as for any node
    script.Say('Seven.');
    script.Say('{}');
    asked := script.Count;
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'Bill once.',
      'outputSchema', CONTRACT_SCHEMA]), '{"model":"cat-m"}'));
    Check(step.Error <> '');
    CheckEqual(script.Count, asked + 2);
    // and a contract which is none asks nobody, whatever the definition
    asked := script.Count;
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'x',
      'outputSchema', 'nothing']), '{"model":"cat-m"}'));
    Check(PosEx('output contract', step.Error) > 0, step.Error);
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'x',
      'outputSchema', '{{in.schema}}']), '{"model":"cat-m"}'));
    Check(PosEx('template', step.Error) > 0, step.Error);
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'x',
      'outputRules', CONTRACT_RULES]), '{"model":"cat-m"}'));
    Check(PosEx('output contract', step.Error) > 0, step.Error);
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'x',
      'outputSchema', CONTRACT_SCHEMA, 'maxRepairs', 9]), '{"model":"cat-m"}'));
    Check(PosEx('repairs', step.Error) > 0, step.Error);
    // a contract is no way around the catalogue
    Check(not Given(JsonEncode(['agentRef', 'writer', 'prompt', 'x',
      'outputSchema', CONTRACT_SCHEMA]), '{}'));
    Check(PosEx('was not given', step.Error) > 0, step.Error);
    CheckEqual(script.Count, asked, 'nobody was asked');
  finally
    tree.Free;
    alone.Free;
    f.Free;
    solo.Free;
    g.Free;
    direct.Free;
    graphs.Free;
    registry.Free;
    providers.Free;
    programs.Free;
    prices.Free;
    process := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

end.
