/// the kind of node where the agents of a swarm work together
// - part of the mormot2-graphs project
unit harness.app.nodes.swarm;

{
  *****************************************************************************

    - swarm: one agent of a swarm of the catalogue works on a prompt, and may
      delegate to the members which the swarm lets it call

    A node only names its swarm (swarmRef), one of its versions, and who
    begins: the definition which its launcher resolved, with the definition
    of each member, decides of everything else. This unit reads no catalogue,
    and a node gives no model, no tool and no right.

    The agent which begins works on the files of the step, as the agent of
    an agent node. Every other one is made for one delegation, with its own
    copy of the files the step was given: what it has to give is its answer.
    Who delegates to whom, how deep and how many times is decided by
    harness.app.agent.delegation, which asks this unit for each agent.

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
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.agent,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.flow,
  harness.app.session,
  harness.app.agent.context,
  harness.app.agent.delegation,
  harness.app.nodes.agent,
  harness.app.stage;

type
  /// swarm
  // - its output is {"answer":"...","tree":"...","session":123}, the ones of
  // the agent which began
  // - its "files" input is the hash of some stored files, or the output of
  // an agent
  TSwarmNode = class(TNodeKind, INodeCheck)
  protected
    fStage: TAgentStage;
    fOnClient: TOnAgentClient;
    /// let aRoot delegate within the swarm: AttachSwarm, once for a run
    // - aBuild makes the agent of one delegation
    procedure Attach(aRoot: TAgent; const aDefinition: variant;
      aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent); virtual;
  public
    /// aStage is not owned
    constructor Create(aStage: TAgentStage); reintroduce;
    /// raise EGraph, before anybody is asked, if no launcher gave the swarm
    // with its members to TNodeRun.AgentDefinition, or if it is not one
    procedure Execute(aRun: TNodeRun); override;
    // INodeCheck methods
    /// what Execute would refuse, as far as the parameters tell it
    function Problems(const aParams: variant): TRawUtf8DynArray;
    /// Use the same provider, workspace and delegation rules as a graph.
    function Converse(aRun: TNodeRun; const aEntry, aPrompt: RawUtf8;
      aJournal: TAgentJournal; aMaxUsd: double): TOrmAgentSession;
    /// set by who can reach providers - without it, a member which names
    // one fails
    property OnClient: TOnAgentClient
      read fOnClient write fOnClient;
  end;

const
  /// the parameter of a swarm node which names a swarm of the catalogue
  SWARM_REF = 'swarmRef';
  /// the parameter which pins one of its versions - 0 or none is the
  // published one
  SWARM_REF_VERSION = 'version';
  /// the parameter which names the member which begins - none is the first
  // entry point of the swarm
  SWARM_ENTRY = 'entryPoint';

/// which swarm of the catalogue the parameters of a swarm node name
// - aParams are the ones of the graph, or the ones a run received
// - aVersion is 0 for the published version; aEntry is '' for the first
// entry point of the swarm
// - returns what is wrong, as the end of a sentence which begins with the
// node, or '': the three are written in the graph, never made from a
// template, a swarm is always named, and a version is a whole number which
// is not negative
// - who starts a run reads the swarm to resolve with it, so that what is
// resolved is what the node checks
function SwarmRefOf(const aParams: variant; out aName: RawUtf8;
  out aVersion: integer; out aEntry: RawUtf8): RawUtf8;


implementation

const
  /// the turns of a member which says nothing, as an agent of the catalogue
  MEMBER_TURNS = 20;
  USUAL = 'the default one';
  LOCAL = 'this computer';

/// a name of the graph: a text with no template and no control character
// - returns what is wrong with it, or ''
function Written(const aParams: variant; const aField, aWhat: RawUtf8;
  out aName: RawUtf8): RawUtf8;
var
  value: variant;
  i: PtrInt;
begin
  result := '';
  aName := '';
  if not DocGet(aParams, aField, value) or
     VarIsEmptyOrNull(value) then
    exit;
  if not VarIsStr(value) then
  begin
    FormatUtf8('names its % with what is not a name', [aWhat], result);
    exit;
  end;
  aName := TrimU(ValueText(value));
  if (PosEx('{{', aName) > 0) or
     (PosEx('}}', aName) > 0) then
    FormatUtf8('names its % with a template: it is a name written in the ' +
      'graph, which no input chooses', [aWhat], result)
  else
    for i := 1 to length(aName) do
      if aName[i] < ' ' then
        FormatUtf8('names its % with what is not a name', [aWhat], result);
end;

function SwarmRefOf(const aParams: variant; out aName: RawUtf8;
  out aVersion: integer; out aEntry: RawUtf8): RawUtf8;
var
  value: variant;
  txt: RawUtf8;
  whole: boolean;
  i: PtrInt;
begin
  aVersion := 0;
  aEntry := '';
  result := Written(aParams, SWARM_REF, 'swarm of the catalogue', aName);
  if result <> '' then
    exit;
  if aName = '' then
  begin
    result := 'names no swarm of the catalogue: it has no agent of its own';
    exit;
  end;
  // a number of the graph, or its digits: no sign, no fraction, no template
  if DocGet(aParams, SWARM_REF_VERSION, value) and
     not VarIsEmptyOrNull(value) then
  begin
    txt := TrimU(ValueText(value));
    if txt <> '' then
    begin
      whole := (length(txt) < 10) or
               ((length(txt) = 10) and (txt <= '2147483647'));
      for i := 1 to length(txt) do
        if not (txt[i] in ['0'..'9']) then
          whole := false;
      if not whole then
      begin
        result := 'pins a version of its swarm which is not a whole number, ' +
          '0 or more: 0 is the published one';
        exit;
      end;
      aVersion := GetInteger(pointer(txt));
    end;
  end;
  result := Written(aParams, SWARM_ENTRY, 'entry point', aEntry);
end;

/// two names of the catalogue which are the same one: only the case of the
// letters A to Z does not count, as for its agents
function SameName(const aOne, aOther: RawUtf8): boolean;
var
  i: PtrInt;
  a, b: AnsiChar;
begin
  result := false;
  if length(aOne) <> length(aOther) then
    exit;
  for i := 1 to length(aOne) do
  begin
    a := aOne[i];
    b := aOther[i];
    if a in ['A'..'Z'] then
      inc(a, 32);
    if b in ['A'..'Z'] then
      inc(b, 32);
    if a <> b then
      exit;
  end;
  result := true;
end;


type
  /// a member which may work in a run, once its definition was read
  TSwarmMember = record
    /// who it is, with the rights and the limits of its definition
    Def: TAgentStageDef;
    /// 'openai', 'anthropic', 'native', or '' for the provider of the runner
    Kind: RawUtf8;
    /// the address of its provider, or the file of its model
    Address: RawUtf8;
    /// the name of the stored secret which has its key - never its value
    KeyName: RawUtf8;
  end;

  /// the swarm of one execution of a node: who may work, and how each is made
  TSwarmWork = class
  protected
    fNode: TSwarmNode;
    fRun: TNodeRun;
    fSwarm: RawUtf8;
    fTree: RawUtf8;
    fRootWrites: boolean;
    /// the one which begins, then the ones it reaches
    fMembers: array of TSwarmMember;
    procedure Refuse(const aFormat: RawUtf8; const aArgs: array of const);
    function Find(const aName: RawUtf8): PtrInt;
    /// read the definition of a member, and open nothing
    procedure ReadMember(const aName: RawUtf8; aDef: PDocVariantData;
      out aMember: TSwarmMember);
    /// who answers a member: its key is read here, and kept nowhere
    procedure Connect(var aMember: TSwarmMember);
  public
    constructor Create(aNode: TSwarmNode; aRun: TNodeRun;
      const aSwarm, aTree: RawUtf8);
    /// everything which can be known of who may work, before anybody does
    // - returns what the entry agent is made from
    function Prepare(const aEntry: RawUtf8): TAgentStageDef;
    /// TOnStageAgent: the entry agent is made, and did not work yet
    procedure Attach(aAgent: TAgent; const aContext: IAgentExecutionContext);
    /// TBuildSwarmAgent: a new agent for one delegation, owned by the caller
    function Build(const aName: RawUtf8; aCanWrite: boolean): TAgent;
  end;


{ TSwarmWork }

constructor TSwarmWork.Create(aNode: TSwarmNode; aRun: TNodeRun;
  const aSwarm, aTree: RawUtf8);
begin
  inherited Create;
  fNode := aNode;
  fRun := aRun;
  fSwarm := aSwarm;
  fTree := aTree;
end;

procedure TSwarmWork.Refuse(const aFormat: RawUtf8;
  const aArgs: array of const);
begin
  EGraph.RaiseUtf8('Node [%]: the swarm [%] of the catalogue %',
    [fRun.NodeId, fSwarm, FormatUtf8(aFormat, aArgs)]);
end;

function TSwarmWork.Find(const aName: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  result := -1;
  for i := 0 to high(fMembers) do
    if SameName(fMembers[i].Def.Name, aName) then
    begin
      result := i;
      exit;
    end;
end;

procedure TSwarmWork.ReadMember(const aName: RawUtf8; aDef: PDocVariantData;
  out aMember: TSwarmMember);
var
  model, system, harness, provider: RawUtf8;
  turns, timeout: Int64;
  usd: double;
begin
  // only who starts the run knows the agents of its user, and which of
  // their versions the swarm pins
  if not aDef^.IsObject or
     (aDef^.Count = 0) then
    Refuse('has the member [%], which has no definition: only who starts ' +
      'a run gives it', [aName]);
  model := TrimU(aDef^.U['model']);
  if model = '' then
    Refuse('has the member [%], which has no model', [aName]);
  system := aDef^.U['systemPrompt'];
  harness := TrimU(aDef^.U['harness']);
  if (harness <> '') and
     (TrimU(system) <> '') then
    Refuse('has the member [%], which has a system prompt and a harness: ' +
      'it is one or the other', [aName]);
  aMember.Def := AgentStageDef(aName, model, system);
  aMember.Def.HarnessTree := harness;
  // who a member delegates to is what the swarm says, never its harness
  aMember.Def.AllowSubAgents := false;
  // and it runs no program, whatever its definition would say
  aMember.Def.Rights := [wrRead];
  if aDef^.B['write'] then
    include(aMember.Def.Rights, wrWrite);
  turns := aDef^.I['maxTurns'];
  if (turns <= 0) or
     (turns > maxInt) then
    turns := MEMBER_TURNS;
  aMember.Def.Limits.MaxTurns := integer(turns);
  usd := aDef^.D['maxUsd'];
  if not (usd > 0) then
    usd := 0;
  aMember.Def.Limits.MaxUsd := usd;
  timeout := aDef^.I['timeoutMs'];
  if timeout < 0 then
    timeout := 0
  else if timeout > high(cardinal) then
    timeout := high(cardinal);
  aMember.Def.Limits.TimeoutMs := cardinal(timeout);
  // its provider, as the agent node reads the one of an agent
  provider := TrimU(aDef^.U['provider']);
  aMember.Address := TrimU(aDef^.U['providerUrl']);
  aMember.KeyName := TrimU(aDef^.U['providerKey']);
  aMember.Kind := '';
  if (provider = '') or
     (provider = USUAL) then
  begin
    if (aMember.Address <> '') or
       (aMember.KeyName <> '') then
      Refuse('has the member [%], which gives the address or the key of a ' +
        'provider, and does not say which', [aName]);
    if not fNode.fStage.HasProvider then
      Refuse('has the member [%], which names no provider: none is set up ' +
        'here', [aName]);
    exit;
  end;
  if provider = LOCAL then
  begin
    if (aMember.Address <> '') or
       (aMember.KeyName <> '') then
      Refuse('has the member [%]: a model of this computer has no address ' +
        'and no key', [aName]);
    // a model of this computer is its file, on the processor
    aMember.Kind := 'native';
    aMember.Address := model;
  end
  else if provider = 'openai compatible' then
    aMember.Kind := 'openai'
  else if provider = 'anthropic' then
    aMember.Kind := 'anthropic'
  else
    Refuse('has the member [%], which names an unknown provider', [aName]);
  if not Assigned(fNode.fOnClient) then
    Refuse('has the member [%]: nobody here reaches a provider', [aName]);
  if (aMember.Kind <> 'native') and
     (aMember.Address <> '') and
     not IdemPChar(pointer(aMember.Address), 'HTTP://') and
     not IdemPChar(pointer(aMember.Address), 'HTTPS://') then
    Refuse('has the member [%], whose provider has an address which is ' +
      'not an http or https URL', [aName]);
end;

procedure TSwarmWork.Connect(var aMember: TSwarmMember);
var
  sent, hosts: RawUtf8;
  key: SpiUtf8;
begin
  if aMember.Kind = '' then
    exit;
  if aMember.Kind = 'native' then
  begin
    aMember.Def.Client := fNode.fOnClient(aMember.Kind, aMember.Address, '');
    exit;
  end;
  // the key is only given for the server it is kept for
  sent := aMember.Address;
  if sent = '' then
    if aMember.Kind = 'anthropic' then
      sent := 'https://api.anthropic.com'
    else
      sent := 'https://api.openai.com';
  key := '';
  try
    if aMember.KeyName <> '' then
    begin
      if (fRun.Secrets = nil) or
         not fRun.Secrets.Get(aMember.KeyName, key, @hosts) then
        EGraphFailure.RaiseKind('credential', 0,
          'The secret [%] is unknown', [aMember.KeyName]);
      KeptFor('secret', aMember.KeyName, hosts, sent);
    end;
    aMember.Def.Client := fNode.fOnClient(aMember.Kind, aMember.Address, key);
  finally
    FillZero(key);
  end;
end;

function TSwarmWork.Prepare(const aEntry: RawUtf8): TAgentStageDef;
var
  d, members, entries, flows, flow: PDocVariantData;
  entry, name, caller: RawUtf8;
  usd: double;
  i, m, done: PtrInt;

  // the member of this name as the swarm has it, or -1
  function Listed(const aName: RawUtf8): PtrInt;
  var
    l: PtrInt;
  begin
    result := -1;
    for l := 0 to members^.Count - 1 do
      if SameName(TrimU(_Safe(members^.Values[l])^.U['agent']), aName) then
      begin
        result := l;
        exit;
      end;
  end;

  // one more which may work, with the name its member gives it
  procedure Add(aListed: PtrInt);
  var
    definition: variant;
    n: PtrInt;
  begin
    name := TrimU(_Safe(members^.Values[aListed])^.U['agent']);
    if not DocGet(members^.Values[aListed], 'definition', definition) then
      VarClear(definition);
    n := length(fMembers);
    SetLength(fMembers, n + 1);
    ReadMember(name, _Safe(definition), fMembers[n]);
  end;

begin
  // only who starts the run knows the swarms of its user, which of their
  // versions were published, and the agents they pin
  d := _Safe(fRun.AgentDefinition);
  members := d^.A['members'];
  if not d^.IsObject or
     (members^.Count = 0) then
    EGraph.RaiseUtf8('Node [%] runs the swarm [%] of the catalogue, which ' +
      'was not given to it: only who starts a run resolves it, for the user ' +
      'of this run', [fRun.NodeId, fSwarm]);
  // who begins: what the node names, among the ones the swarm lets begin
  entries := d^.A['entryPoints'];
  if entries^.Count = 0 then
    Refuse('has no entry point', []);
  entry := '';
  if aEntry = '' then
    entry := TrimU(ValueText(entries^.Values[0]))
  else
    for i := 0 to entries^.Count - 1 do
      if SameName(TrimU(ValueText(entries^.Values[i])), aEntry) then
        entry := aEntry;
  if entry = '' then
    Refuse('has [%], which is not an entry point of it', [aEntry]);
  m := Listed(entry);
  if m < 0 then
    Refuse('begins with [%], which is not one of its members', [entry]);
  Add(m);
  // then who it reaches, by the delegations the swarm allows: nobody else
  // is read, connected nor ever made
  flows := d^.A['communicationFlows'];
  done := 0;
  while done < length(fMembers) do
  begin
    caller := fMembers[done].Def.Name;
    inc(done);
    for i := 0 to flows^.Count - 1 do
    begin
      flow := _Safe(flows^.Values[i]);
      if (flow^.U['mode'] <> 'delegate') or
         not SameName(TrimU(flow^.U['from']), caller) then
        continue;
      name := TrimU(flow^.U['to']);
      if Find(name) >= 0 then
        continue;
      m := Listed(name);
      if m < 0 then
        Refuse('lets [%] delegate to [%], which is not one of its members',
          [caller, name]);
      Add(m);
    end;
  end;
  // a harness which is refused is so for all, before anybody works
  for i := 0 to high(fMembers) do
    fNode.fStage.CheckHarness(fMembers[i].Def);
  // at last who answers each of them, with the keys this needs
  for i := 0 to high(fMembers) do
    Connect(fMembers[i]);
  result := fMembers[0].Def;
  fRootWrites := wrWrite in result.Rights;
  // what the swarm may spend is also a limit of who begins, which pays
  // for the ones it calls
  usd := d^.D['maxUsd'];
  if (usd > 0) and
     ((result.Limits.MaxUsd <= 0) or
      (usd < result.Limits.MaxUsd)) then
    result.Limits.MaxUsd := usd;
  result.OnAgent := Attach;
end;

procedure TSwarmWork.Attach(aAgent: TAgent;
  const aContext: IAgentExecutionContext);
begin
  fNode.Attach(aAgent, fRun.AgentDefinition, fRootWrites, Build);
end;

function TSwarmWork.Build(const aName: RawUtf8; aCanWrite: boolean): TAgent;
var
  def: TAgentStageDef;
  i: PtrInt;
begin
  i := -1;
  if aName <> '' then
    i := Find(aName);
  if i < 0 then
    Refuse('has nobody named [%] whom its entry point reaches', [aName]);
  def := fMembers[i].Def;
  // no more than who asks: what was given to read is not written for it
  if not aCanWrite then
    exclude(def.Rights, wrWrite);
  // its own copy of what the step was given, and nothing of what the others
  // did: it is lost with this agent
  result := fNode.fStage.NewMember(def, fTree, fRun.Cancel);
end;


{ TSwarmNode }

constructor TSwarmNode.Create(aStage: TAgentStage);
begin
  inherited Create('swarm', 'Swarm', 'The agents of a swarm work on a prompt',
    'Agents', 'system-users-symbolic', 'blue');
  Help([
    'One agent of a swarm of the catalogue works on the prompt, and may ask the other members which the swarm lets it call, one after the other. Gives answer (the last text of the agent which began), tree (the files it wrote, when it may) and session.',
    '',
    'Swarm is the name of a swarm of its user. Version is 0 for the published version, or the number of a version which was published. Entry point names the member which begins: empty is the first entry point of the swarm. The three are written in the graph, never made from {{..}}. A swarm which was not published does not run.',
    '',
    'Prompt is what the first agent is asked; {{in}} puts what the node receives in it.',
    '',
    'The models, the system prompts or the harnesses, the providers, the limits and whether an agent writes files are the ones of the agents which the swarm pins: the node says none of them. Who may call whom, how deep, how many times and for how much is what the swarm says.',
    '',
    'Only the agent which began keeps its files. Every other one reads a copy of the files the node was given, and gives back its answer only. An agent which is called never writes when the one which calls it may not.',
    '',
    'It does not run programs, has no tools of a MCP server, and a harness with sub-agents is refused: the members of the swarm are the only ones an agent delegates to.']);
  Gives(['answer', 'tree', 'session']);
  fStage := aStage;
  AddInput('in', 'Task');
  AddInput('files', 'Files', 'files');
  AddOutput('out', 'Answer');
  AddField(SWARM_REF, 'Swarm of the catalogue');
  AddField(SWARM_REF_VERSION, 'Version (0: the published one)', nfNumber, '0');
  AddField(SWARM_ENTRY, 'Entry point (empty: the first one)');
  AddField('prompt', 'Prompt', nfMultiline, '{{in}}');
end;

procedure TSwarmNode.Attach(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; const aBuild: TBuildSwarmAgent);
begin
  AttachSwarm(aRoot, aDefinition, aRootCanWrite, aBuild);
end;

function TSwarmNode.Problems(const aParams: variant): TRawUtf8DynArray;
var
  name, entry, why: RawUtf8;
  version: integer;
begin
  result := nil;
  why := SwarmRefOf(aParams, name, version, entry);
  if why <> '' then
    AddRawUtf8(result, why);
  if ParamOf(aParams, 'prompt') = '' then
    AddRawUtf8(result, 'has an empty prompt');
end;

function TSwarmNode.Converse(aRun: TNodeRun; const aEntry, aPrompt: RawUtf8;
  aJournal: TAgentJournal; aMaxUsd: double): TOrmAgentSession;
var
  work: TSwarmWork;
  root: TAgentStageDef;
  agent: TAgent;
begin
  work := TSwarmWork.Create(self, aRun, aRun.NodeId, '');
  try
    root := work.Prepare(aEntry);
    if (aMaxUsd > 0) and
       ((root.Limits.MaxUsd <= 0) or (root.Limits.MaxUsd > aMaxUsd)) then
      root.Limits.MaxUsd := aMaxUsd;
    agent := fStage.NewMember(root, '', aRun.Cancel);
    try
      agent.Journal := aJournal;
      work.Attach(agent, nil);
      result := fStage.Runner.Run(agent, aPrompt, aRun.Cancel);
    finally
      agent.Free;
    end;
  finally
    work.Free;
  end;
end;

procedure TSwarmNode.Execute(aRun: TNodeRun);
var
  work: TSwarmWork;
  root: TAgentStageDef;
  files: variant;
  name, entry, why, tree, prompt: RawUtf8;
  version: integer;
begin
  why := SwarmRefOf(aRun.Params, name, version, entry);
  if why <> '' then
    EGraph.RaiseUtf8('Node [%] %', [aRun.NodeId, why]);
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs a workflow step', [self]);
  prompt := aRun.Param('prompt');
  if TrimU(prompt) = '' then
    EGraph.RaiseUtf8('Node [%] has an empty prompt', [aRun.NodeId]);
  if aRun.PreviousError <> '' then
    prompt := FormatUtf8('%'#10#10'Your previous attempt failed: %',
      [prompt, aRun.PreviousError]);
  tree := '';
  if aRun.Input('files', files) then
    if VarIsStr(files) then
      tree := ValueText(files)
    else
      tree := _Safe(files)^.U['tree'];
  work := TSwarmWork.Create(self, aRun, name, tree);
  try
    // before anything is asked or paid: nothing the node says beside its
    // prompt and its files is read from here on
    root := work.Prepare(entry);
    // the agents it delegates to are freed before it is, by who made them
    fStage.Execute(TFlowContext(aRun.Host), root, prompt, tree);
    aRun.Output := TFlowContext(aRun.Host).Output;
  finally
    work.Free;
  end;
end;

end.
