/// the tools of the assistant which builds agents and teams with its user
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp.builder;

{
  *****************************************************************************

    - TListAgentsTool, TGetAgentTool, TValidateAgentTool: what plans (gsPlan)
    - TDraftAgentTool: draft_agent writes an agent as a draft (gsBuild)
    - TListSwarmsTool, TGetSwarmTool, TValidateSwarmTool, TDraftSwarmTool: the
      same for a swarm, which is a team of published agents

    They are for the assistant of a user who sits at the application: no
    configuration of a server gives gsPlan nor gsBuild.

    What is written is a draft with the origin of an agent. No tool approves
    it, publishes it, nor changes who may use it: only a user does. What an
    assistant may write of a definition is said by harness.app.builder.

    Whatever comes from a definition is read once more by TGraphMask before
    it is given: a secret which a user typed in a prompt is not shown.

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
  harness.dom.graph.value,
  harness.dom.agent.definition,
  harness.dom.swarm,
  harness.app.graph.mask,
  harness.app.builder,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool;

type
  /// parent of the tools of the assistant: each one is for the agents, or
  // for the swarms with fSwarm
  TBuilderTool = class(TGraphMcpTool)
  protected
    fSwarm: boolean;
    /// 'agent' or 'swarm'
    function What: RawUtf8;
    /// raise EGraph if aName could not be the name of one
    procedure CheckName(const aName: RawUtf8);
    /// as LoadAgent or LoadSwarm - null if it is not there
    function Stored(const aService: IGraphService; const aName: RawUtf8;
      aVersion: integer): variant;
    /// a definition with every member, as it would be stored
    function Normal(const aDefinition: variant): variant;
    /// what the service refuses of a definition which the policy allows
    function Refused(const aService: IGraphService;
      const aDefinition: variant): TRawUtf8DynArray;
    /// the members which aDefinition would change in what is stored, as an
    // array of {"field","before","after"} without their secrets
    // - aStored is what Stored gave: null for a new one
    function Changes(const aStored, aDefinition: variant;
      aMask: TGraphMask): variant;
  end;

  /// parent of list_agents and list_swarms
  TBuilderListTool = class(TBuilderTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  end;

  /// parent of get_agent and get_swarm
  TBuilderGetTool = class(TBuilderTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  end;

  /// parent of validate_agent and validate_swarm
  TBuilderValidateTool = class(TBuilderTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  end;

  /// parent of draft_agent and draft_swarm
  TBuilderDraftTool = class(TBuilderTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  end;

  /// list_agents
  TListAgentsTool = class(TBuilderListTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// get_agent
  TGetAgentTool = class(TBuilderGetTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// validate_agent
  TValidateAgentTool = class(TBuilderValidateTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// draft_agent
  TDraftAgentTool = class(TBuilderDraftTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// list_swarms
  TListSwarmsTool = class(TBuilderListTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// get_swarm
  TGetSwarmTool = class(TBuilderGetTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// validate_swarm
  TValidateSwarmTool = class(TBuilderValidateTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// draft_swarm
  TDraftSwarmTool = class(TBuilderDraftTool)
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

const
  /// how much of each value a diff gives, in bytes of its JSON, and of all
  // its values
  BUILDER_VALUE_MAX = 2000;
  BUILDER_DIFF_MAX = 32 shl 10;


implementation

const
  /// what is given of a stored agent or swarm
  ROW_DEFINITION = 'definition';
  ROW_VERSION = 'version';

  /// what the tools of an agent say of its definition
  AGENT_FORM =
    'The definition of an agent: {"model":"the name its provider gives to the model","description":"one line for who chooses it","systemPrompt":"all it is told","maxTurns":20,"maxUsd":0,"timeoutMs":0,"provider":""}. Only "model" is required. "maxTurns" is how many requests it makes at most (1 to 1000), "maxUsd" what it may cost and "timeoutMs" how long it may work, 0 for no limit of its own. "provider" is empty for the one which is set up here, or "openai compatible", "anthropic" or "this computer", whose model is the name of a GGUF file. No text has {{ }}.';
  AGENT_LIMITS =
    'Omit "write", "allowSubAgents", "harness", "providerUrl" and "providerKey". Only the user sets these. An edit keeps those settings and the provider of any configured address or key. Any other member is refused, and so is *** or what looks like a secret, a key or a password.';
  /// what the tools of a swarm say of its definition
  SWARM_FORM =
    'The definition of a swarm, which is a team of agents: {"members":[{"agent":"writer","version":2},{"agent":"reviewer","version":1}],"entryPoints":["writer"],"communicationFlows":[{"from":"writer","to":"reviewer","mode":"delegate"}],"maxDepth":4,"maxCalls":16,"maxUsd":0}. "members" and "entryPoints" are required. A member is an agent of list_agents pinned at a version of it which was published ("published" there): never a draft, and never what this agent is. "entryPoints" are the members which the user may talk to, and a flow lets one member delegate to another one. "maxDepth" (1 to 16) is how many delegations follow each other, "maxCalls" (1 to 256) how many a run makes, "maxUsd" what it may cost, 0 for no limit.';
  SWARM_LIMITS =
    'A member only has "agent" and "version". Any other member is refused, and so is *** or what looks like a secret.';
  DIFF_FORM =
    '"diff" has one {"field","before","after"} for each member which would change in what is stored, with every default written: "before" is null for what is not stored yet, and only the members which are not at their default are then given. A long value is cut, and what looks like a secret is ***.';

  NAME_PROPERTY =
    '"name":{"type":"string","description":"letters, digits, and _ . - ' +
    'only, from a letter or a digit"}';
  DEFINITION_PROPERTY =
    '"definition":{"type":"object","description":"the whole definition"}';

/// the argument [version] or [base] if it was given - aNone otherwise
function OptionalNumber(aArgs: PDocVariantData; const aName: RawUtf8;
  aNone: integer): integer;
begin
  result := aNone;
  if aArgs^.GetValueIndex(aName) >= 0 then
    result := NumberOf(aArgs, aName);
end;

/// some problems with nothing which looks like a secret
function Plain(const aProblems: TRawUtf8DynArray): TRawUtf8DynArray;
var
  i: PtrInt;
begin
  result := nil;
  for i := 0 to high(aProblems) do
    AddRawUtf8(result, MaskText(aProblems[i]), {nodup=}true);
end;


{ TBuilderTool }

function TBuilderTool.What: RawUtf8;
begin
  if fSwarm then
    result := 'swarm'
  else
    result := 'agent';
end;

procedure TBuilderTool.CheckName(const aName: RawUtf8);
begin
  // what looks like a key is not a name, and is not repeated
  if not IsAgentName(aName) or
     (MaskText(aName) <> aName) then
    EGraph.RaiseUtf8('The name of % has letters, digits, and _ . - only, ' +
      'from a letter or a digit, up to % characters', [What, AGENT_NAME_MAX]);
end;

function TBuilderTool.Stored(const aService: IGraphService;
  const aName: RawUtf8; aVersion: integer): variant;
begin
  if fSwarm then
    result := aService.LoadSwarm(aName, aVersion)
  else
    result := aService.LoadAgent(aName, aVersion);
  if not _Safe(result)^.IsObject then
    SetVariantNull(result);
end;

function TBuilderTool.Normal(const aDefinition: variant): variant;
var
  agent: TAgentDefinition;
  swarm: TSwarmDefinition;
begin
  // what is refused of it is left at its default: it is said apart
  if fSwarm then
  begin
    SwarmDefinitionFrom(aDefinition, swarm);
    result := SwarmDefinitionToVariant(swarm);
  end
  else
  begin
    AgentDefinitionFrom(aDefinition, agent);
    result := AgentDefinitionToVariant(agent);
  end;
end;

function TBuilderTool.Refused(const aService: IGraphService;
  const aDefinition: variant): TRawUtf8DynArray;
begin
  if fSwarm then
    result := aService.ValidateSwarm(aDefinition)
  else
    result := aService.ValidateAgent(aDefinition);
end;

function TBuilderTool.Changes(const aStored, aDefinition: variant;
  aMask: TGraphMask): variant;
var
  before, after: variant;
  was, becomes: PDocVariantData;
  old, value, shown: variant;
  known: boolean;
  left: integer;
  i, n: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  known := _Safe(aStored)^.IsObject;
  // both as they are stored: a member which is left out is at its default
  if known then
    before := Normal(_Safe(aStored)^.GetValueOrNull(ROW_DEFINITION))
  else
    before := Normal(_ObjFast([]));
  after := Normal(aDefinition);
  was := _Safe(before);
  becomes := _Safe(after);
  left := BUILDER_DIFF_MAX;
  n := 0;
  for i := 0 to becomes^.Count - 1 do
  begin
    value := becomes^.Values[i];
    old := Member(was, becomes^.Names[i]);
    if VariantSaveJson(old) = VariantSaveJson(value) then
      continue;
    if known then
      shown := Shortened(aMask.Hide(old, FormatUtf8('diff[%].before', [n])),
        BUILDER_VALUE_MAX, left)
    else
      SetVariantNull(shown);
    _Safe(result)^.AddItem(_ObjFast([
      'field', becomes^.Names[i],
      'before', shown,
      'after', Shortened(aMask.Hide(value, FormatUtf8('diff[%].after', [n])),
        BUILDER_VALUE_MAX, left)]));
    inc(n);
  end;
end;


{ TBuilderListTool }

function TBuilderListTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  list: variant;
  mask: TGraphMask;
begin
  if fSwarm then
    list := aService.ListSwarms
  else
    list := aService.ListAgentDefinitions;
  mask := TGraphMask.Create(_ArrFast([]));
  try
    // a description is a text which a user typed
    result := _ObjFast([What + 's', mask.Hide(list, What + 's')]);
    AddMasked(result, mask);
  finally
    mask.Free;
  end;
end;


{ TBuilderGetTool }

function TBuilderGetTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  row: variant;
  version: integer;
  mask: TGraphMask;
begin
  name := aArgs^.U['name'];
  CheckName(name);
  version := OptionalNumber(aArgs, ROW_VERSION, 0);
  row := Stored(aService, name, version);
  if VarIsNull(row) then
    if version = 0 then
      EGraph.RaiseUtf8('There is no % [%]: list_%s gives them', [What, name,
        What])
    else
      EGraph.RaiseUtf8('The % [%] has no version %', [What, name, version]);
  mask := TGraphMask.Create(_ArrFast([]));
  try
    result := mask.Hide(row, What);
    AddMasked(result, mask);
  finally
    mask.Free;
  end;
end;


{ TBuilderValidateTool }

function TBuilderValidateTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  definition, row, diff, effective: variant;
  problems, said: TRawUtf8DynArray;
  base, version: integer;
  mask: TGraphMask;
  i: PtrInt;
begin
  definition := JsonOf(aArgs, ROW_DEFINITION);
  problems := nil;
  SetVariantNull(row);
  name := aArgs^.U['name'];
  if name <> '' then
  begin
    CheckName(name);
    row := Stored(aService, name, 0);
    version := _Safe(row)^.I[ROW_VERSION];
    base := OptionalNumber(aArgs, 'base', version);
    if base <> version then
      if version = 0 then
        AddRawUtf8(problems, FormatUtf8('There is no % [%] yet: its base ' +
          'is 0', [What, name]))
      else
        AddRawUtf8(problems, FormatUtf8('[%] is at version %, and not at ' +
          '%: read it again', [name, version, base]));
  end
  else if aArgs^.GetValueIndex('base') >= 0 then
    AddRawUtf8(problems, '[base] is the version of what [name] names');
  said := BuilderProposal(row, definition, fSwarm, effective);
  // what an assistant may not write is not given to anything else
  if said = nil then
    said := Refused(aService, effective);
  for i := 0 to high(said) do
    AddRawUtf8(problems, said[i], {nodup=}true);
  mask := TGraphMask.Create(_ArrFast([]));
  try
    if _Safe(definition)^.IsObject then
      diff := Changes(row, effective, mask)
    else
      TDocVariant.NewFast(diff, dvArray);
    result := _ObjFast([
      'valid', problems = nil,
      'problems', TextsToVariant(Plain(problems)),
      'diff', diff]);
    AddMasked(result, mask);
  finally
    mask.Free;
  end;
end;


{ TBuilderDraftTool }

function TBuilderDraftTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  definition, row, diff, effective: variant;
  problems: TRawUtf8DynArray;
  base, version: integer;
  mask: TGraphMask;
begin
  name := aArgs^.U['name'];
  CheckName(name);
  base := NumberOf(aArgs, 'base');
  definition := JsonOf(aArgs, ROW_DEFINITION);
  row := Stored(aService, name, 0);
  problems := BuilderProposal(row, definition, fSwarm, effective);
  if problems = nil then
    problems := Refused(aService, effective);
  if problems <> nil then
    EGraph.RaiseUtf8('Not written, this % is refused: %', [What,
      RawUtf8ArrayToCsv(Plain(problems), '; ')]);
  // told before it is compared: what follows would be about another one
  // - it is checked again when it is stored
  version := _Safe(row)^.I[ROW_VERSION];
  if base <> version then
    if version = 0 then
      EGraph.RaiseUtf8('Not written: there is no % [%] yet, its base is 0',
        [What, name])
    else
      EGraph.RaiseUtf8('Not written: [%] is at version %, and not at %. ' +
        'Read it again with get_%', [name, version, base, What]);
  mask := TGraphMask.Create(_ArrFast([]));
  try
    diff := Changes(row, effective, mask);
    if fSwarm then
      version := aService.SaveSwarmDraft(name, definition, base, McpOrigin)
    else
      version := aService.SaveAgentDraft(name, definition, base, McpOrigin);
    result := _ObjFast([
      ROW_VERSION, version,
      'diff', diff]);
    AddMasked(result, mask);
  finally
    mask.Free;
  end;
end;


{ TListAgentsTool }

constructor TListAgentsTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsPlan, 'list_agents', [
    'Lists the agents which the user defined: "name", "version" (the last one, which may be a draft), "approved" (whether the user approved it), "published" (the version which is executed and which a swarm may pin, 0 if none is) and "description".',
    'An agent is a model with what it is told and what it may consume. Start here before you plan an agent or a swarm, then read one with get_agent.']);
end;


{ TGetAgentTool }

constructor TGetAgentTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsPlan, 'get_agent', [
    'Gives an agent of the user as list_agents does, with its "definition" and the "origin" of who wrote this version.',
    '"version" is the number to give as "base" to validate_agent and draft_agent. What looks like a secret is replaced by *** and "masked" says where: do not write *** back.',
    AGENT_FORM],
    '{' + NAME_PROPERTY + ',"version":{"type":"integer","minimum":0,' +
    '"description":"one of its versions - the last one if it is left out ' +
    'or 0"}}', 'name');
end;


{ TValidateAgentTool }

constructor TValidateAgentTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsPlan, 'validate_agent', [
    'Checks the definition of an agent and says what is wrong in it, and what it would change. Nothing is stored. Gives {"valid":true,"problems":[],"diff":[..]} when draft_agent would write it: call it again after each correction.',
    'With "name", the definition is compared with the last version of this agent, and "base" is checked to be this version. ' + DIFF_FORM,
    AGENT_FORM,
    AGENT_LIMITS],
    '{' + DEFINITION_PROPERTY + ',' + NAME_PROPERTY + ',' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, 0 for a new agent"}}', 'definition');
end;


{ TDraftAgentTool }

constructor TDraftAgentTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsBuild, 'draft_agent', [
    'Writes the definition of an agent as its next version, which is a draft: a new agent, or a new version of one which is there. Gives its "version" and the "diff" with what was stored.',
    'A draft changes nothing of what is executed: the user reads it, approves it and publishes it in the application. No tool does this, so say it to the user.',
    '"base" is the "version" get_agent gave, or 0 for a new agent. If it changed since, nothing is written: read it again. Omitted editable fields take their defaults. User-only settings are preserved. It is refused as validate_agent says.',
    DIFF_FORM,
    AGENT_FORM,
    AGENT_LIMITS],
    '{' + NAME_PROPERTY + ',' + DEFINITION_PROPERTY + ',' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, 0 for a new agent"}}', 'name,definition,base');
end;


{ TListSwarmsTool }

constructor TListSwarmsTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  fSwarm := true;
  inherited Create(aServer, aSource);
  Define(gsPlan, 'list_swarms', [
    'Lists the swarms which the user defined: "name", "version" (the last one, which may be a draft) and "published" (the version which is executed, 0 if none is).',
    'A swarm is a team of agents of list_agents, with who may delegate to whom. Read one with get_swarm.']);
end;


{ TGetSwarmTool }

constructor TGetSwarmTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  fSwarm := true;
  inherited Create(aServer, aSource);
  Define(gsPlan, 'get_swarm', [
    'Gives a swarm of the user as list_swarms does, with its "definition" and the "origin" of who wrote this version.',
    '"version" is the number to give as "base" to validate_swarm and draft_swarm. Its members are a name and a version: get_agent gives what each agent is.',
    SWARM_FORM],
    '{' + NAME_PROPERTY + ',"version":{"type":"integer","minimum":0,' +
    '"description":"one of its versions - the last one if it is left out ' +
    'or 0"}}', 'name');
end;


{ TValidateSwarmTool }

constructor TValidateSwarmTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  fSwarm := true;
  inherited Create(aServer, aSource);
  Define(gsPlan, 'validate_swarm', [
    'Checks the definition of a swarm and says what is wrong in it, and what it would change. Nothing is stored. Gives {"valid":true,"problems":[],"diff":[..]} when draft_swarm would write it: call it again after each correction.',
    'Each member is looked for among the agents of the user, at a version which was published: a draft of an agent is refused, and only the user publishes one.',
    'With "name", the definition is compared with the last version of this swarm, and "base" is checked to be this version. ' + DIFF_FORM,
    SWARM_FORM,
    SWARM_LIMITS],
    '{' + DEFINITION_PROPERTY + ',' + NAME_PROPERTY + ',' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, 0 for a new swarm"}}', 'definition');
end;


{ TDraftSwarmTool }

constructor TDraftSwarmTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  fSwarm := true;
  inherited Create(aServer, aSource);
  Define(gsBuild, 'draft_swarm', [
    'Writes the definition of a swarm as its next version, which is a draft: a new swarm, or a new version of one which is there. Gives its "version" and the "diff" with what was stored.',
    'A draft changes nothing of what is executed: the user reads it and publishes it in the application. No tool does this, so say it to the user.',
    '"base" is the "version" get_swarm gave, or 0 for a new swarm. If it changed since, nothing is written: read it again. Omitted editable fields take their defaults. User-only settings are preserved. It is refused as validate_swarm says, also when one of its agents is not pinned at a published version.',
    DIFF_FORM,
    SWARM_FORM,
    SWARM_LIMITS],
    '{' + NAME_PROPERTY + ',' + DEFINITION_PROPERTY + ',' +
    '"base":{"type":"integer","minimum":0,"description":"the version you ' +
    'read, 0 for a new swarm"}}', 'name,definition,base');
end;

end.
