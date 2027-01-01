/// the kind of node where a model works
// - part of the mormot2-graphs project
unit harness.app.nodes.agent;

{
  *****************************************************************************

    - agent: a model working on a prompt, and optionally on some stored files

    Who can open the tools of a server, run a program or reach a provider is
    given by callbacks: this unit knows none of them.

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
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.flow,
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
  // - its "files" input is the hash of some stored files, or the output of
  // another agent
  TAgentNode = class(TNodeKind, IFieldChoices, INodeCheck, IAgentSetup)
  protected
    fStage: TAgentStage;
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


implementation

const
  PROGRAMS: array[0..2] of RawUtf8 = ('claude', 'codex', 'agy');

{ TAgentNode }

constructor TAgentNode.Create(aStage: TAgentStage);
begin
  inherited Create('agent', 'Agent', 'A model working on a prompt', 'Agents',
    'avatar-default-symbolic', 'blue');
  When('program=the provider', ['provider', 'maxTurns']);
  When('program=claude|codex|agy', ['account']);
  When('program=the provider & provider=openai compatible|anthropic',
    ['providerUrl', 'providerKey']);
  When('program=the provider & provider=this computer',
    ['localModel', 'localDevice']);
  When('mcpUrl!=', ['mcpCredential', 'mcpTools']);
  Help([
    'A model works on the prompt, in turns, until it answers. Gives answer (its last text), tree (the files it wrote, when it may) and session.',
    '',
    'Prompt is what it is asked; {{in}} puts what the node receives in it. System prompt says how it should behave. Max turns and Max cost stop it.',
    '',
    'Where the model runs: "the provider" calls an API with the Provider, its address and the name of the stored secret which has its key; a program of this computer; or a model file of this computer.',
    '',
    'Model is the name its provider gives it. A provider has no default model: the graph is refused without one. Which providers have a key here, and which models they have, is only known by the user: ask for the name of the model, never invent one. A program (claude, codex, agy) uses its own model when none is named.',
    '',
    'With the address of a MCP server, "Tools it may call" is needed too: the names of its tools, separated by commas. The agent only gets these.',
    '',
    'With "May write files" it has the write_file tool, and its files are kept with the run. Tools of a MCP server can be added by its address.']);
  Gives(['answer', 'tree', 'session']);
  fStage := aStage;
  AddInput('in', 'Task');
  AddInput('files', 'Files', 'files');
  AddOutput('out', 'Answer');
  // with what its provider says it has, when it can be asked
  AddField('model', 'Model', nfLookup);
  AddField('system', 'System prompt', nfMultiline);
  AddField('prompt', 'Prompt', nfMultiline, '{{in}}');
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
  prog, provider: RawUtf8;
  own, local: boolean;

  function Has(const aName: RawUtf8): boolean;
  begin
    result := ParamOf(aParams, aName) <> '';
  end;

begin
  result := nil;
  prog := ParamOf(aParams, 'program');
  if prog = 'the provider' then
    prog := '';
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

procedure TAgentNode.Execute(aRun: TNodeRun);
var
  def: TAgentStageDef;
  res: TAgentStageResult;
  files: variant;
  tree, prompt, txt, server, tools, prog, kind, address, sent: RawUtf8;
  key: SpiUtf8;
  err: integer;
  cap, left: double;
begin
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs a workflow step', [self]);
  // the node identifier, not its title: renaming should not run it again
  def := AgentStageDef(aRun.NodeId, TrimU(aRun.Param('model')),
    aRun.Param('system'));
  // a program has its own default model
  prog := TrimU(aRun.Param('program'));
  if prog = 'the provider' then
    prog := '';
  if (prog = '') and
     (TrimU(aRun.Param('account')) <> '') then
    EGraph.RaiseUtf8('Node [%] names the account of a program, and no ' +
      'program', [aRun.NodeId]);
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
  res := fStage.Execute(TFlowContext(aRun.Host), def, prompt, tree);
  aRun.Output := _ObjFast([
    'answer', res.Answer,
    'tree', res.Tree,
    'session', res.Session]);
end;

end.
