/// the kind of node where a model works
// - part of the mormot2-graphs project
unit harness.app.nodes.agent;

{
  *****************************************************************************

    - agent: a model working on a prompt, and optionally on some stored files

    Who can open the tools of a server, run a program or reach a provider is
    given by callbacks: this unit knows none of them.

    A node which names an agent of the catalogue (agentRef) only keeps its
    prompt and its files: the definition which its launcher resolved decides
    of everything else. This unit reads no catalogue.

    A node may ask for an answer which is a value of a given shape (its
    output contract): it is the one of the node, with or without an agent of
    the catalogue, and is written in the graph. Who checks it is the stage.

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
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.bench,
  harness.dom.agent.output,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.flow,
  harness.app.agent.validation,
  harness.app.stage;

type
  /// who opens the tools of a server for an agent
  // - aTools are the only ones the agent may call, separated by commas
  TOnAgentTools = function(const aStore: ICredentialStore;
    const aUrl, aCredential, aTools, aProtocol: RawUtf8): ILlmToolbox of object;
  /// who runs an agent through a program: as TCliPrograms.Proposer
  TOnAgentProgram = function(const aProgram, aModel, aAccount: RawUtf8;
    aMaxUsd: double; const aMcpUrl, aMcpTools: RawUtf8): IProposer of object;
  /// who makes the client of a provider of models: 'openai' for any
  // compatible server, or 'anthropic' - aUrl is '' for the official one
  TOnAgentClient = function(const aKind, aUrl: RawUtf8;
    const aKey: SpiUtf8): ILlmClient of object;
  /// who names the model files of this computer
  TOnAgentModels = function: TRawUtf8DynArray of object;
  /// who says whether a program can be used here: 'ready', or why not
  TOnAgentProgramState = function(const aProgram: RawUtf8): RawUtf8 of object;

  /// what the agent kind is told of where it runs, once it is registered
  IAgentSetup = interface
    ['{9A3D5E71-4C28-4B6F-8E05-2D7B1C9F6A34}']
    /// the provider of the agents which name none: its key is read from the
    // environment variable aKeyEnv when its models are asked
    procedure SetDefaultProvider(const aKind, aUrl, aKeyEnv: RawUtf8);
    procedure SetProgramState(const aOnState: TOnAgentProgramState);
    /// how the models of a provider are asked - nil: they can not be
    procedure SetHttp(const aHttp: IHttpPort);
  end;
  /// who says which tools a server has: as IFieldChoices.Choices
  TOnAgentChoices = function(const aField: RawUtf8; const aParams: variant;
    const aCredentials: ICredentialStore): variant of object;

  /// agent
  // - its output is {"answer":"...","tree":"...","session":123}
  // - with an output contract, also "result" (the value which was checked)
  // and "validation":{"valid":true,"repairs":N}
  // - its "files" input is the hash of some stored files, or the output of
  // another agent
  TAgentNode = class(TNodeKind, IFieldChoices, INodeCheck, IAgentSetup)
  protected
    fStage: TAgentStage;
    fRegistry: TNodeRegistry;
    fHttp: IHttpPort;
    fDefaultKind, fDefaultUrl, fDefaultKeyEnv: RawUtf8;
    fOnProgramState: TOnAgentProgramState;
    fOnTools: TOnAgentTools;
    fOnChoices: TOnAgentChoices;
    fOnProgram: TOnAgentProgram;
    fOnClient: TOnAgentClient;
    fOnModels: TOnAgentModels;
    /// the models a provider says it has, for the "model" field
    function ModelsOf(const aParams: variant;
      const aCredentials: ICredentialStore): variant;
    /// the parameters of a node which runs as the agent aRef of the catalogue
    // - only its prompt is the one of the node: everything else comes from
    // TNodeRun.AgentDefinition, or from what an agent has when it says nothing
    // - raise EGraph if no launcher gave this definition, or if it is not one
    function FromCatalogue(aRun: TNodeRun; const aRef: RawUtf8;
      out aHarness: RawUtf8; out aSubAgents: boolean;
      out aTimeoutMs: cardinal): variant;
    /// run the agent which aRun.Params describe, and nothing else
    // - aHarness, aSubAgents and aTimeoutMs are never parameters of a node
    procedure Work(aRun: TNodeRun; const aHarness: RawUtf8;
      aSubAgents: boolean; aTimeoutMs: cardinal);
  public
    /// aStage is not owned
    constructor Create(aStage: TAgentStage); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    // IAgentSetup methods
    procedure SetDefaultProvider(const aKind, aUrl, aKeyEnv: RawUtf8);
    procedure SetProgramState(const aOnState: TOnAgentProgramState);
    procedure SetHttp(const aHttp: IHttpPort);
    // INodeCheck methods
    /// what Execute would refuse, as far as the parameters tell it
    function Problems(const aParams: variant): TRawUtf8DynArray;
    // IFieldChoices methods
    /// the tools of the server, for the "mcpTools" field, the files for
    // "localModel", and what can be used here for "provider" and "program"
    function Choices(const aField: RawUtf8; const aParams: variant;
      const aCredentials: ICredentialStore): variant;
    /// set by who knows the Model Context Protocol - without it, an agent
    // which names a server fails
    property OnTools: TOnAgentTools
      read fOnTools write fOnTools;
    property Registry: TNodeRegistry read fRegistry write fRegistry;
    property OnChoices: TOnAgentChoices
      read fOnChoices write fOnChoices;
    /// set by who can run programs - without it, an agent which names one
    // fails
    property OnProgram: TOnAgentProgram
      read fOnProgram write fOnProgram;
    /// set by who can reach providers - without it, an agent which names
    // one fails
    property OnClient: TOnAgentClient
      read fOnClient write fOnClient;
    /// e.g. TNativeModels.Names: what the editor offers as models of this
    // computer
    property OnModels: TOnAgentModels
      read fOnModels write fOnModels;
  end;

const
  /// the parameter of an agent node which names an agent of the catalogue
  AGENT_REF = 'agentRef';
  /// the parameter which pins one of its versions - 0 or none is the
  // published one
  AGENT_REF_VERSION = 'version';
  /// the parameter which is the task of an agent node, and what it is when
  // the graph does not say it: what the node receives
  AGENT_PROMPT = 'prompt';
  AGENT_PROMPT_DEFAULT = '{{in}}';
  /// the parameters of the output contract of an agent node: a JSON Schema
  // and some rules, each as JSON written as a text, and how many times the
  // model may correct its answer
  AGENT_OUTPUT_SCHEMA = 'outputSchema';
  AGENT_OUTPUT_RULES = 'outputRules';
  AGENT_MAX_REPAIRS = 'maxRepairs';

/// which agent of the catalogue the parameters of an agent node name
// - aParams are the ones of the graph, or the ones a run received
// - aName is '' for a node which has its own parameters; aVersion is 0 for
// the published version
// - returns what is wrong, as the end of a sentence which begins with the
// node, or '': a name and a version are written in the graph, never made
// from a template, and a version is a whole number which is not negative
// - who starts a run reads the agent to resolve with it, so that what is
// resolved is what the node checks
function AgentRefOf(const aParams: variant; out aName: RawUtf8;
  out aVersion: integer): RawUtf8;

/// the output contract which the parameters of an agent node ask for
// - aParams are the ones of the graph, or the ones a run received
// - aPolicy.Schema is '' for a node which asks for none: its answer is then
// a text, as it always was
// - returns what is wrong, as the end of a sentence which begins with the
// node, or '': a contract is written in the graph as a text, never made from
// a template, and CheckAgentPolicy accepts it
function AgentContractOf(const aParams: variant;
  out aPolicy: TAgentOutputPolicy): RawUtf8;

/// the task an agent node gives to its model, as a run fills it
// - aParams are the ones of the graph, and aScope is what its templates
// read: what the node received by port, the outputs of the nodes before it
// as '$' and their identifier, and what the run was given as '$run'
// - raise EGraph if a template has no value
// - what a failed attempt adds to it is not part of it
function AgentPromptOf(const aParams, aScope: variant): RawUtf8;


implementation

uses
  harness.app.graph.toolpolicy,
  harness.app.agent.graphtool;

const
  PROGRAMS: array[0..2] of RawUtf8 = ('claude', 'codex', 'agy');
  /// what a node with an agent of the catalogue does not decide
  INLINE_ONLY = AGENT_REF + '=';
  /// the turns of an agent of the catalogue which says nothing
  CATALOGUE_TURNS = 20;
  /// what a node decides of its answer, with or without the catalogue
  CONTRACT: array[0..2] of RawUtf8 = (
    AGENT_OUTPUT_SCHEMA, AGENT_OUTPUT_RULES, AGENT_MAX_REPAIRS);
  /// why a program has no output contract
  NO_PROGRAM_CONTRACT = 'runs through a program, which gives no structured ' +
    'output: an output schema needs a provider or a model of this computer';

function AgentRefOf(const aParams: variant; out aName: RawUtf8;
  out aVersion: integer): RawUtf8;
var
  value: variant;
  txt: RawUtf8;
  whole: boolean;
  i: PtrInt;
begin
  result := '';
  aName := '';
  aVersion := 0;
  if not DocGet(aParams, AGENT_REF, value) or
     VarIsEmptyOrNull(value) then
    exit;
  if not VarIsStr(value) then
  begin
    result := 'names its agent of the catalogue with what is not a name';
    exit;
  end;
  aName := TrimU(ValueText(value));
  if aName = '' then
    exit;
  if (PosEx('{{', aName) > 0) or
     (PosEx('}}', aName) > 0) then
    result := 'names its agent of the catalogue with a template: it is a ' +
      'name written in the graph, which no input chooses'
  else
    for i := 1 to length(aName) do
      if aName[i] < ' ' then
        result := 'names its agent of the catalogue with what is not a name';
  if result <> '' then
    exit;
  VarClear(value);
  if not DocGet(aParams, AGENT_REF_VERSION, value) or
     VarIsEmptyOrNull(value) then
    exit;
  // a number of the graph, or its digits: no sign, no fraction, no template
  txt := TrimU(ValueText(value));
  if txt = '' then
    exit;
  whole := (length(txt) < 10) or
           ((length(txt) = 10) and (txt <= '2147483647'));
  for i := 1 to length(txt) do
    if not (txt[i] in ['0'..'9']) then
      whole := false;
  if whole then
    aVersion := GetInteger(pointer(txt))
  else
    result := 'pins a version of its agent which is not a whole number, 0 ' +
      'or more: 0 is the published one';
end;

function AgentContractOf(const aParams: variant;
  out aPolicy: TAgentOutputPolicy): RawUtf8;
var
  why, txt: RawUtf8;
  value: variant;

  // JSON which the graph has as a text, and which no input may change
  function Written(const aName, aWhat: RawUtf8): RawUtf8;
  var
    v: variant;
  begin
    result := '';
    if (why <> '') or
       not DocGet(aParams, aName, v) or
       VarIsEmptyOrNull(v) then
      exit;
    if not VarIsStr(v) then
    begin
      FormatUtf8('gives its % as what is not a text: it is JSON written ' +
        'as a text', [aWhat], why);
      exit;
    end;
    result := TrimU(ValueText(v));
    if PosEx('{{', result) = 0 then
      exit;
    result := '';
    FormatUtf8('makes its % from a template: what is checked is written ' +
      'in the graph, and no input chooses it', [aWhat], why);
  end;

begin
  why := '';
  aPolicy.MaxRepairs := 0;
  aPolicy.Schema := Written(AGENT_OUTPUT_SCHEMA, 'output schema');
  aPolicy.Rules := Written(AGENT_OUTPUT_RULES, 'output rules');
  if why = '' then
  begin
    // a number of the graph, or its digit: no sign, no fraction, no template
    txt := '';
    if DocGet(aParams, AGENT_MAX_REPAIRS, value) then
      txt := TrimU(ValueText(value));
    if txt <> '' then
      if (length(txt) = 1) and
         (txt[1] >= '0') and
         (ord(txt[1]) <= ord('0') + MAX_AGENT_REPAIRS) then
        aPolicy.MaxRepairs := ord(txt[1]) - ord('0')
      else
        FormatUtf8('allows a number of repairs which is not a whole number ' +
          'from 0 to %', [MAX_AGENT_REPAIRS], why);
  end;
  if why = '' then
  begin
    // the only judge of a schema and of its rules
    txt := CheckAgentPolicy(aPolicy);
    if txt <> '' then
      FormatUtf8('has an output contract which is refused: %', [txt], why);
  end;
  result := why;
end;

function AgentPromptOf(const aParams, aScope: variant): RawUtf8;
var
  value: variant;
begin
  if not DocGet(aParams, AGENT_PROMPT, value) then
    RawUtf8ToVariant(AGENT_PROMPT_DEFAULT, value);
  result := ValueText(ExpandField(nfMultiline, value, aScope));
end;


{ TAgentNode }

constructor TAgentNode.Create(aStage: TAgentStage);
begin
  inherited Create('agent', 'Agent', 'A model working on a prompt', 'Agents',
    'avatar-default-symbolic', 'blue');
  fInfo.Version := 2;
  // The catalogue supplies the worker. The graph supplies its task.
  // Inline settings stay available when the reference is cleared.
  When(AGENT_REF + '!=', [AGENT_REF_VERSION]);
  When(INLINE_ONLY, ['model', 'system', 'maxUsd', 'write', 'program',
    'mcpUrl']);
  When(INLINE_ONLY + ' & program=the provider', ['provider', 'maxTurns', 'graphTools']);
  When(INLINE_ONLY + ' & program=claude|codex|agy', ['account']);
  When(INLINE_ONLY +
    ' & program=the provider & provider=openai compatible|anthropic',
    ['providerUrl', 'providerKey']);
  When(INLINE_ONLY + ' & program=the provider & provider=this computer',
    ['localModel', 'localDevice']);
  When(INLINE_ONLY + ' & mcpUrl!=', ['mcpCredential', 'mcpTools']);
  // Keep the rules and repair count editable after the schema is cleared.
  Help([
    'A model works on the prompt, in turns, until it answers. Gives answer (its last text), tree (the files it wrote, when it may) and session.',
    '',
    'Prompt is what it is asked; {{in}} puts what the node receives in it. System prompt says how it should behave. Max turns and Max cost stop it.',
    '',
    'Output schema asks for a JSON object in a separate turn without tools. Read it with {{in.result.total}}. The original answer stays in answer.',
    'Use type, properties, required, items, enum and additionalProperties. Rules can check individual fields, for example [{"path":"total","op":"gte","value":0}].',
    'Allow at least two turns for structured output. Each repair uses another turn without tools. A failed check stops the node even if retries are set.',
    'Read validation.valid and validation.repairs to see the outcome.',
    'Write the schema and rules as literal JSON text. External programs cannot use this option.',
    '',
    'With "Agent of the catalogue", the node runs as this agent of its user: its model, its system prompt or its harness, its provider, its limits and whether it writes files are the ones of its definition. The node then only gives the prompt, the files and its output schema, rules and repairs: nothing else it says is used, and it has no program and no tools of a server. Version is 0 for the published version, or the number of a version which was published. The name and the version are written in the graph, never made from {{..}}. An agent which was not published does not run.',
    '',
    'Without an agent of the catalogue, the node says everything itself:',
    '',
    'Where the model runs: "the provider" calls an API with the Provider, its address and the name of the stored secret which has its key; a program of this computer; or a model file of this computer.',
    '',
    'Model is the name its provider gives it. A provider has no default model: the graph is refused without one. Which providers have a key here, and which models they have, is only known by the user: ask for the name of the model, never invent one. A program (claude, codex, agy) uses its own model when none is named.',
    '',
    'Graph tools names the graphs this model may call, for example [{"graph":"lookup","version":1}]. Each needs a published tool contract and permission to run for agents. The graph runs as part of this step. Use a private graph without a program or an MCP server.',
    '',
    'With the address of a MCP server, "Tools it may call" is needed too: the names of its tools, separated by commas. The agent only gets these.',
    '',
    'With "May write files" it has the write_file tool, and its files are kept with the run. Tools of a MCP server can be added by its address.']);
  Gives(['answer', 'tree', 'session']);
  fStage := aStage;
  AddInput('in', 'Task');
  AddInput('files', 'Files', 'files');
  AddOutput('out', 'Answer');
  AddField(AGENT_REF, 'Agent of the catalogue (empty: the node says all)');
  AddField(AGENT_REF_VERSION, 'Version (0: the published one)', nfNumber, '0');
  // with what its provider says it has, when it can be asked
  AddField('model', 'Model', nfLookup);
  AddField('system', 'System prompt', nfMultiline);
  AddField(AGENT_PROMPT, 'Prompt', nfMultiline, AGENT_PROMPT_DEFAULT);
  // given as written: what is checked is never filled by a value
  AddField(AGENT_OUTPUT_SCHEMA,
    'Output schema (JSON)', nfRaw);
  AddField(AGENT_OUTPUT_RULES, 'Output rules (JSON)', nfRaw);
  AddField(AGENT_MAX_REPAIRS, 'Max repairs (0 to 3)',
    nfNumber, '0');
  AddField('maxTurns', 'Max turns', nfNumber, '20');
  AddField('maxUsd', 'Max cost, USD', nfNumber, '0');
  AddField('write', 'May write files', nfBoolean, 'true');
  AddField('program', 'Runs through', nfChoice, 'the provider',
    'the provider,claude,codex,agy');
  AddField('account', 'Folder of its account');
  AddField('provider', 'Provider', nfChoice, 'the default one',
    'the default one,openai compatible,anthropic,this computer');
  AddField('providerUrl', 'Address (empty: the official one)');
  AddField('providerKey', 'Secret which has its key', nfSecret);
  AddField('localModel', 'File of the model', nfLookup);
  AddField('localDevice', 'Computes on', nfChoice, 'cpu',
    'cpu,gpu');
  AddField('graphTools', 'Graph tools (JSON list of graphs and versions)', nfRaw);
  AddField('mcpUrl', 'Tools: address of a MCP server', nfUrl);
  AddField('mcpCredential', 'Credential of this server', nfCredential);
  AddField('mcpTools', 'Tools it may call', nfLookups);
end;

procedure TAgentNode.SetDefaultProvider(const aKind, aUrl, aKeyEnv: RawUtf8);
begin
  fDefaultKind := aKind;
  fDefaultUrl := aUrl;
  fDefaultKeyEnv := aKeyEnv;
end;

procedure TAgentNode.SetProgramState(const aOnState: TOnAgentProgramState);
begin
  fOnProgramState := aOnState;
end;

procedure TAgentNode.SetHttp(const aHttp: IHttpPort);
begin
  fHttp := aHttp;
end;

function TAgentNode.ModelsOf(const aParams: variant;
  const aCredentials: ICredentialStore): variant;
const
  OFFICIAL: array[boolean] of RawUtf8 = (
    'https://api.openai.com/v1', 'https://api.anthropic.com/v1');
var
  provider, kind, address, name, hosts, id: RawUtf8;
  key: SpiUtf8;
  secrets: ISecretStore;
  call: THttpCall;
  reply: THttpReply;
  said: TDocVariantData;
  list: PDocVariantData;
  byAgent, usual: boolean;
  i: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  // true for who is no user: an address of its choice then gets no secret
  // which is kept for any server, and is a public one
  byAgent := _Safe(aParams)^.B['public'];
  provider := ParamOf(aParams, 'provider');
  if provider = 'this computer' then
  begin
    result := Choices('localModel', aParams, aCredentials);
    exit;
  end;
  if fHttp = nil then
    EGraph.RaiseU('The models of a provider can not be asked here');
  key := '';
  try
    usual := (provider <> 'openai compatible') and
             (provider <> 'anthropic');
    if usual then
    begin
      if (fStage = nil) or
         not fStage.HasProvider then
        EGraph.RaiseU('No provider of models is set up here: name one, ' +
          'with the stored secret which has its key');
      kind := fDefaultKind;
      address := fDefaultUrl;
      if fDefaultKeyEnv <> '' then
        key := TrimU(StringToUtf8(GetEnvironmentVariable(
          Utf8ToString(fDefaultKeyEnv))));
    end
    else
    begin
      kind := 'openai';
      if provider = 'anthropic' then
        kind := 'anthropic';
      address := ParamOf(aParams, 'providerUrl');
      if (address <> '') and
         not IdemPChar(pointer(address), 'HTTP://') and
         not IdemPChar(pointer(address), 'HTTPS://') then
        EGraph.RaiseUtf8('[%] is not an http or https URL', [address]);
      name := ParamOf(aParams, 'providerKey');
      if name <> '' then
      begin
        if not Supports(aCredentials, ISecretStore, secrets) or
           not secrets.Get(name, key, @hosts) then
          EGraph.RaiseUtf8('The secret [%] is unknown', [name]);
        if address = '' then
          KeptFor('secret', name, hosts, OFFICIAL[kind = 'anthropic'])
        else
        begin
          KeptFor('secret', name, hosts, address);
          if byAgent and
             (hosts = '') then
            EGraph.RaiseUtf8('The secret [%] is kept for any server: only ' +
              'a user sends it to an address which is not the official one. ' +
              'Ask the user for the name of the model', [name]);
        end;
      end;
    end;
    if address = '' then
      address := OFFICIAL[kind = 'anthropic'];
    while (address <> '') and
          (address[length(address)] = '/') do
      SetLength(address, length(address) - 1);
    call.Method := 'GET';
    call.Url := address + '/models';
    call.Headers := '';
    if key <> '' then
      if kind = 'anthropic' then
        call.Headers := Join(['x-api-key: ', key, #13#10,
          'anthropic-version: 2023-06-01'])
      else
        call.Headers := Join(['Authorization: Bearer ', key]);
    call.Body := '';
    try
      // the usual provider was chosen by who runs this program
      if byAgent and
         not usual then
        fHttp.CallPublic(call, reply)
      else
        fHttp.Call(call, reply);
    finally
      FillZero(call.Headers);
    end;
  finally
    FillZero(key);
  end;
  if reply.Status <> 200 then
    EGraph.RaiseUtf8('The provider answered % when asked for its models',
      [reply.Status]);
  {%H-}said.Init;
  if not said.InitJson(reply.Body, JSON_FAST) then
    EGraph.RaiseU('The provider gave no list of models');
  list := said.A['data'];
  if list^.Count = 0 then
    list := said.A['models'];
  for i := 0 to list^.Count - 1 do
  begin
    id := _Safe(list^.Values[i])^.U['id'];
    if id = '' then
      id := _Safe(list^.Values[i])^.U['name'];
    if IdemPChar(pointer(id), 'MODELS/') then
      delete(id, 1, 7);
    if id <> '' then
      _Safe(result)^.AddItem(_ObjFast(['value', id, 'text', id]));
  end;
end;

function TAgentNode.Choices(const aField: RawUtf8; const aParams: variant;
  const aCredentials: ICredentialStore): variant;
var
  names: TRawUtf8DynArray;
  list: TDocVariantData;
  state: RawUtf8;
  i: PtrInt;
begin
  if aField = 'model' then
  begin
    result := ModelsOf(aParams, aCredentials);
    exit;
  end;
  if aField = 'localModel' then
  begin
    if not Assigned(fOnModels) then
      EGraph.RaiseU('No model of this computer can be run here');
    names := fOnModels();
    list.InitFast(length(names), dvArray);
    for i := 0 to high(names) do
      list.AddItem(_ObjFast(['value', names[i], 'text', names[i]]));
    result := variant(list);
    exit;
  end;
  if aField = 'provider' then
  begin
    list.InitFast(4, dvArray);
    if (fStage <> nil) and
       fStage.HasProvider then
      list.AddItem(_ObjFast(['value', 'the default one',
        'text', 'set up here: only the model is to be named']));
    if Assigned(fOnClient) then
    begin
      list.AddItem(_ObjFast(['value', 'openai compatible',
        'text', 'with its address, and the stored secret which has its key']));
      list.AddItem(_ObjFast(['value', 'anthropic',
        'text', 'with the stored secret which has its key']));
      if Assigned(fOnModels) then
        list.AddItem(_ObjFast(['value', 'this computer',
          'text', 'a model file: see the choices of localModel']));
    end;
    result := variant(list);
    exit;
  end;
  if aField = 'program' then
  begin
    list.InitFast(3, dvArray);
    if Assigned(fOnProgram) then
      for i := 0 to high(PROGRAMS) do
      begin
        state := 'not checked';
        if Assigned(fOnProgramState) then
          state := fOnProgramState(PROGRAMS[i]);
        list.AddItem(_ObjFast(['value', PROGRAMS[i], 'text', state]));
      end;
    result := variant(list);
    exit;
  end;
  if (aField <> 'mcpTools') or
     not Assigned(fOnChoices) then
    EGraph.RaiseUtf8('The agent node has nothing to offer for [%]', [aField]);
  result := fOnChoices('tool', _ObjFast([
    'url', _Safe(aParams)^.U['mcpUrl'],
    'credential', _Safe(aParams)^.U['mcpCredential'],
    'public', _Safe(aParams)^.B['public']]), aCredentials);
end;

function TAgentNode.Problems(const aParams: variant): TRawUtf8DynArray;
var
  prog, provider, ref, why, refused: RawUtf8;
  policy: TAgentOutputPolicy;
  version: integer;
  own, local: boolean;
  pins: variant;

  function Has(const aName: RawUtf8): boolean;
  begin
    result := ParamOf(aParams, aName) <> '';
  end;

begin
  result := nil;
  // a contract is never a template: all of it is sure before a run
  refused := AgentContractOf(aParams, policy);
  why := GraphToolPins(aParams, pins);
  if why <> '' then
    AddRawUtf8(result, why);
  why := AgentRefOf(aParams, ref, version);
  if (_Safe(pins)^.Count > 0) and
     ((ref <> '') or Has('mcpUrl') or
      (Has('program') and (ParamOf(aParams, 'program') <> 'the provider'))) then
    AddRawUtf8(result, 'needs an inline provider without MCP for graph tools');
  if (why <> '') or
     (ref <> '') then
  begin
    // what the node had before it named an agent is not used: it says
    // nothing, so that it needs no erasing
    if why <> '' then
      AddRawUtf8(result, why);
    if not Has('prompt') then
      AddRawUtf8(result, 'has an empty prompt');
    // but how it answers is what the node says
    if refused <> '' then
      AddRawUtf8(result, refused);
    exit;
  end;
  if refused <> '' then
    AddRawUtf8(result, refused);
  if (policy.Schema <> '') and (ParamOf(aParams, 'maxTurns') = '1') then
    AddRawUtf8(result, 'needs at least two turns for a structured answer');
  prog := ParamOf(aParams, 'program');
  if prog = 'the provider' then
    prog := '';
  if (prog <> '') and
     Has(AGENT_OUTPUT_SCHEMA) then
    AddRawUtf8(result, NO_PROGRAM_CONTRACT);
  provider := ParamOf(aParams, 'provider');
  local := provider = 'this computer';
  own := (provider = 'openai compatible') or
         (provider = 'anthropic');
  if (prog = '') and
     Has('account') then
    AddRawUtf8(result, 'names the account of a program, and no program');
  if prog <> '' then
  begin
    if local or own then
      AddRawUtf8(result, 'runs through a program: it has no provider');
  end
  else if local then
  begin
    if not Has('localModel') then
      AddRawUtf8(result, 'does not say which model of this computer');
  end
  else if not Has('model') then
    AddRawUtf8(result, 'has no model: a provider has no default one, so ' +
      'name it, or ask the user which one');
  if not Has('prompt') then
    AddRawUtf8(result, 'has an empty prompt');
  if Has('mcpTools') and
     not Has('mcpUrl') then
    AddRawUtf8(result, 'names tools, and no server');
  if Has('mcpUrl') and
     not Has('mcpTools') then
    AddRawUtf8(result, 'names a server: say which of its tools the agent ' +
      'may call, in mcpTools, separated by commas');
  if local and
     (Has('providerUrl') or
      Has('providerKey')) then
    AddRawUtf8(result, 'has a model of this computer, which has no address ' +
      'and no key');
  if own and
     Has('localModel') then
    AddRawUtf8(result, 'names a model of this computer, and another provider');
  if not local and
     not own and
     (Has('providerUrl') or
      Has('providerKey')) then
    AddRawUtf8(result, 'gives the address or the key of a provider, and ' +
      'does not say which');
end;

function TAgentNode.FromCatalogue(aRun: TNodeRun; const aRef: RawUtf8;
  out aHarness: RawUtf8; out aSubAgents: boolean;
  out aTimeoutMs: cardinal): variant;
const
  USUAL = 'the default one';
  LOCAL = 'this computer';
var
  d: PDocVariantData;
  model, localModel, system, provider: RawUtf8;
  turns, timeout: Int64;
  usd: double;
  said: variant;
  i: PtrInt;
begin
  aHarness := '';
  aSubAgents := false;
  aTimeoutMs := 0;
  // only who starts the run knows the agents of its user, and which of
  // their versions were published
  d := _Safe(aRun.AgentDefinition);
  if not d^.IsObject or
     (d^.Count = 0) then
    EGraph.RaiseUtf8('Node [%] runs as the agent [%] of the catalogue, ' +
      'which was not given to it: only who starts a run resolves it, for ' +
      'the user of this run', [aRun.NodeId, aRef]);
  model := TrimU(d^.U['model']);
  if model = '' then
    EGraph.RaiseUtf8('Node [%]: the agent [%] of the catalogue has no model',
      [aRun.NodeId, aRef]);
  system := d^.U['systemPrompt'];
  aHarness := TrimU(d^.U['harness']);
  if (aHarness <> '') and
     (TrimU(system) <> '') then
    EGraph.RaiseUtf8('Node [%]: the agent [%] of the catalogue has a system ' +
      'prompt and a harness: it is one or the other', [aRun.NodeId, aRef]);
  // sub-agents are the ones of a harness
  aSubAgents := (aHarness <> '') and
                d^.B['allowSubAgents'];
  provider := TrimU(d^.U['provider']);
  if provider = '' then
    provider := USUAL
  else if (provider <> USUAL) and
          (provider <> 'openai compatible') and
          (provider <> 'anthropic') and
          (provider <> LOCAL) then
    EGraph.RaiseUtf8('Node [%]: the agent [%] of the catalogue names an ' +
      'unknown provider', [aRun.NodeId, aRef]);
  // a model of this computer is its file
  localModel := '';
  if provider = LOCAL then
  begin
    localModel := model;
    model := '';
  end;
  turns := d^.I['maxTurns'];
  if (turns <= 0) or
     (turns > maxInt) then
    turns := CATALOGUE_TURNS;
  usd := d^.D['maxUsd'];
  if not (usd > 0) then
    usd := 0;
  timeout := d^.I['timeoutMs'];
  if timeout < 0 then
    timeout := 0
  else if timeout > high(cardinal) then
    timeout := high(cardinal);
  aTimeoutMs := timeout;
  // every parameter which Work reads is set here: what has no member is
  // void, as the account of a program or the server of some tools
  result := _ObjFast([
    'prompt',      aRun.Param('prompt'),
    'model',       model,
    'system',      system,
    'maxTurns',    Int64ToUtf8(turns),
    'maxUsd',      DoubleToStr(usd),
    'write',       BOOL_UTF8[d^.B['write']],
    'program',     'the provider',
    'provider',    provider,
    'providerUrl', TrimU(d^.U['providerUrl']),
    'providerKey', TrimU(d^.U['providerKey']),
    'localModel',  localModel,
    'localDevice', 'cpu']);
  // how it answers is the contract of the node, as it was written: a
  // definition says who works, the node what it needs from this work
  for i := 0 to high(CONTRACT) do
    if DocGet(aRun.Params, CONTRACT[i], said) then
      _Safe(result)^.AddValue(CONTRACT[i], said);
end;

procedure TAgentNode.Execute(aRun: TNodeRun);
var
  ref, why, harness: RawUtf8;
  version: integer;
  subAgents: boolean;
  timeoutMs: cardinal;
  given, catalogue: variant;
begin
  why := AgentRefOf(aRun.Params, ref, version);
  if why <> '' then
    EGraph.RaiseUtf8('Node [%] %', [aRun.NodeId, why]);
  if ref = '' then
  begin
    Work(aRun, '', false, 0);
    exit;
  end;
  // before anything is asked, opened or paid: nothing the node says beside
  // its prompt reaches Work, which only knows the parameters it is given
  catalogue := FromCatalogue(aRun, ref, harness, subAgents, timeoutMs);
  given := aRun.Params;
  aRun.Params := catalogue;
  try
    Work(aRun, harness, subAgents, timeoutMs);
  finally
    // what the node was given is what its journal may show
    aRun.Params := given;
  end;
end;

procedure TAgentNode.Work(aRun: TNodeRun; const aHarness: RawUtf8;
  aSubAgents: boolean; aTimeoutMs: cardinal);
var
  def: TAgentStageDef;
  res: TAgentStageResult;
  files: variant;
  tree, prompt, txt, server, tools, prog, kind, address, sent, why: RawUtf8;
  key: SpiUtf8;
  err: integer;
  cap, left: double;
  structured: boolean;
begin
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs a workflow step', [self]);
  // the node identifier, not its title: renaming should not run it again
  def := AgentStageDef(aRun.NodeId, TrimU(aRun.Param('model')),
    aRun.Param('system'));
  def.HarnessTree := aHarness;
  def.AllowSubAgents := aSubAgents;
  def.Limits.TimeoutMs := aTimeoutMs;
  // a program has its own default model
  prog := TrimU(aRun.Param('program'));
  if prog = 'the provider' then
    prog := '';
  if (prog = '') and
     (TrimU(aRun.Param('account')) <> '') then
    EGraph.RaiseUtf8('Node [%] names the account of a program, and no ' +
      'program', [aRun.NodeId]);
  // how it answers, before anything is asked, opened or paid: a contract
  // which the validation did not see is refused here as well
  why := AgentContractOf(aRun.Params, def.OutputPolicy);
  if why <> '' then
    EGraph.RaiseUtf8('Node [%] %', [aRun.NodeId, why]);
  structured := def.OutputPolicy.Schema <> '';
  // a program answers as it wants, and nobody here may ask it again
  if structured and
     (prog <> '') then
    EGraph.RaiseUtf8('Node [%] %', [aRun.NodeId, NO_PROGRAM_CONTRACT]);
  // a model of this computer is its file
  if (def.Model = '') and
     (aRun.Param('provider') = 'this computer') then
    def.Model := TrimU(aRun.Param('localModel'));
  if (def.Model = '') and
     (prog = '') then
    EGraph.RaiseUtf8('Node [%] has no model', [aRun.NodeId]);
  if not aRun.ParamBool('write') then
    def.Rights := [wrRead];
  def.Limits.MaxTurns := aRun.ParamInt('maxTurns', 20);
  if structured and (def.Limits.MaxTurns = 1) then
    EGraph.RaiseUtf8('Node [%] needs at least two turns for a structured answer',
      [aRun.NodeId]);
  txt := TrimU(aRun.Param('maxUsd'));
  def.Limits.MaxUsd := GetExtended(pointer(txt), err);
  if (txt = '') or
     (err <> 0) then
    def.Limits.MaxUsd := 0;
  tree := '';
  if aRun.Input('files', files) then
    if VarIsStr(files) then
      tree := ValueText(files)
    else
      tree := _Safe(files)^.U['tree'];
  prompt := aRun.Param('prompt');
  if TrimU(prompt) = '' then
    EGraph.RaiseUtf8('Node [%] has an empty prompt', [aRun.NodeId]);
  if aRun.PreviousError <> '' then
    prompt := FormatUtf8('%'#10#10'Your previous attempt failed: %',
      [prompt, aRun.PreviousError]);
  // Tool discovery can contact a server and renew a credential.
  // Reject unsupported program capabilities before either happens.
  if prog <> '' then
  begin
    if not Assigned(fOnProgram) then
      EGraph.RaiseUtf8('Node [%]: nobody here runs a program', [aRun.NodeId]);
    if TrimU(aRun.Param('mcpCredential')) <> '' then
      EGraph.RaiseUtf8('Node [%]: a program can not be given the credential ' +
        'of a server of tools', [aRun.NodeId]);
  end;
  if _Safe(aRun.GraphToolBinding)^.IsObject then
  begin
    if (prog <> '') or (TrimU(aRun.Param('mcpUrl')) <> '') or
       (fRegistry = nil) then
      EGraph.RaiseU('Graph tools require an inline provider without MCP');
    TFlowContext(aRun.Host).MaxUsd := def.Limits.MaxUsd;
    def.Tools := GraphToolbox(aRun, fRegistry);
  end;
  // the tools of a server: only the ones which are named
  server := TrimU(aRun.Param('mcpUrl'));
  tools := TrimU(aRun.Param('mcpTools'));
  if (server = '') and
     (tools <> '') then
    EGraph.RaiseUtf8('Node [%] names tools, and no server', [aRun.NodeId]);
  if server <> '' then
  begin
    if tools = '' then
      EGraph.RaiseUtf8('Node [%] names a server: say which of its tools ' +
        'the agent may call', [aRun.NodeId]);
    if not Assigned(fOnTools) then
      EGraph.RaiseUtf8('Node [%]: nobody here calls a server of tools',
        [aRun.NodeId]);
    def.Tools := fOnTools(aRun.Credentials, server,
      TrimU(aRun.Param('mcpCredential')), tools, '');
  end;
  // a provider of its own, e.g. a model on this computer
  kind := aRun.Param('provider');
  if kind = 'openai compatible' then
    kind := 'openai'
  else if kind = 'this computer' then
    if aRun.Param('localDevice') = 'gpu' then
      kind := 'native-gpu'
    else
      kind := 'native'
  else if kind <> 'anthropic' then
    kind := '';
  address := TrimU(aRun.Param('providerUrl'));
  if (kind = 'native') or
     (kind = 'native-gpu') then
  begin
    if (address <> '') or
       (TrimU(aRun.Param('providerKey')) <> '') then
      EGraph.RaiseUtf8('Node [%]: a model of this computer has no address ' +
        'and no key', [aRun.NodeId]);
    if prog <> '' then
      EGraph.RaiseUtf8('Node [%] runs through a program: it has no provider',
        [aRun.NodeId]);
    if not Assigned(fOnClient) then
      EGraph.RaiseUtf8('Node [%]: nobody here reaches a provider',
        [aRun.NodeId]);
    address := TrimU(aRun.Param('localModel'));
    if address = '' then
      EGraph.RaiseUtf8('Node [%] does not say which model of this computer',
        [aRun.NodeId]);
    def.Client := fOnClient(kind, address, '');
    // what the journal and the costs show
    if def.Model = '' then
      def.Model := address;
    kind := '';
    address := '';
  end
  else if TrimU(aRun.Param('localModel')) <> '' then
    if kind <> '' then
      EGraph.RaiseUtf8('Node [%] names a model of this computer, and ' +
        'another provider', [aRun.NodeId]);
  if (kind = '') and
     ((address <> '') or
      (TrimU(aRun.Param('providerKey')) <> '')) then
    EGraph.RaiseUtf8('Node [%] gives the address or the key of a provider, ' +
      'and does not say which', [aRun.NodeId]);
  if kind <> '' then
  begin
    if prog <> '' then
      EGraph.RaiseUtf8('Node [%] runs through a program: it has no provider',
        [aRun.NodeId]);
    if not Assigned(fOnClient) then
      EGraph.RaiseUtf8('Node [%]: nobody here reaches a provider',
        [aRun.NodeId]);
    if (address <> '') and
       not IdemPChar(pointer(address), 'HTTP://') and
       not IdemPChar(pointer(address), 'HTTPS://') then
      EGraph.RaiseUtf8('[%] is not an http or https URL', [address]);
    // the key is only given for the server it is kept for
    sent := address;
    if sent = '' then
      if kind = 'anthropic' then
        sent := 'https://api.anthropic.com'
      else
        sent := 'https://api.openai.com';
    key := '';
    if TrimU(aRun.Param('providerKey')) <> '' then
      key := aRun.Secret('providerKey', sent);
    try
      def.Client := fOnClient(kind, address, key);
    finally
      FillZero(key);
    end;
  end;
  if prog <> '' then
  begin
    // the server was asked, and has these tools: the program calls it itself
    def.Tools := nil;
    if TrimU(def.SystemPrompt) <> '' then
      prompt := FormatUtf8('%'#10#10'%', [def.SystemPrompt, prompt]);
    // a program tells its cost at its end: what it may spend is kept aside
    // from now, for the nodes which run at the same time
    cap := def.Limits.MaxUsd;
    left := TFlowContext(aRun.Host).Flow.LeftUsd;
    if left < NO_FLOW_LIMIT then
    begin
      if left <= 0 then
        EGraph.RaiseUtf8('Node [%] is not executed: the budget is spent',
          [aRun.NodeId]);
      if (cap <= 0) or
         (cap > left) then
        cap := left;
      TFlowContext(aRun.Host).Spending(cap);
    end;
    res := fStage.ExecuteWith(TFlowContext(aRun.Host),
      fOnProgram(prog, def.Model, TrimU(aRun.Param('account')),
        cap, server, tools),
      aRun.NodeId, prompt, tree, aRun.ParamBool('write'));
    aRun.Output := _ObjFast([
      'answer', res.Answer,
      'tree', res.Tree,
      'session', res.Session]);
    exit;
  end;
  fStage.Execute(TFlowContext(aRun.Host), def, prompt, tree);
  aRun.Output := TFlowContext(aRun.Host).Output;
end;

end.
