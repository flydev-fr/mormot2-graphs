/// the one way an agent which works is made
// - part of the mormot2-graphs project
unit harness.app.agent.factory;

{
  *****************************************************************************

    A step of a graph and a task of a workbench both make their agent here:
    from the same harness, model, client, limits and rights, it is told the
    same text, and has the same skills, sub-agents and tools.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.app.tools,
  harness.app.session,
  harness.app.agent.context;

const
  /// what is told to any agent made from a harness, after its own text
  // - part of the identity of what such an agent does
  AGENT_RUNTIME_PROMPT: RawUtf8 =
    'You work on a set of files, only available through the supplied tools: ' +
    'use relative paths. What you have to deliver should be written as files.';

type
  /// everything an agent is made from, once it was resolved
  TAgentInputs = record
    Name: RawUtf8;
    Model: RawUtf8;
    /// all the agent is told, when it has no harness
    SystemPrompt: RawUtf8;
    /// its always-on text, skills and sub-agents - or nil
    // - only read, and not owned
    Harness: TFileTree;
    /// false refuses a harness which has sub-agents
    AllowSubAgents: boolean;
    /// more tools than the ones of the files, or nil
    // - never given to a sub-agent
    Tools: ILlmToolbox;
    /// who answers the agent and its sub-agents, when it is not the provider
    // of the runner
    Client: ILlmClient;
  end;

  /// makes the agents which work, and what each of their executions is given
  // - thread-safe
  TAgentFactory = class(TSynPersistent)
  protected
    fProcess: IProcessRunner;
  public
    /// aProcess is only needed for wrRun
    constructor Create(const aProcess: IProcessRunner = nil); reintroduce;
    /// what one execution is given: its own files, still to be filled
    // - raise EAgent if wrRun is asked and nothing here runs a program
    function NewContext(aRights: TWorkspaceRights; const aLimits: TAgentLimits;
      const aCancel: ICancelToken;
      const aMeter: IAgentMeter = nil): IAgentExecutionContext;
    /// the agent of an execution - result is owned by the caller
    // - the files of its harness are first copied beside the ones of
    // aContext, which should already be there: raise EAgent if one is in both
    function NewAgent(const aInputs: TAgentInputs;
      const aContext: IAgentExecutionContext): TAgent;
    /// make an agent over some tools of files - result is owned by the caller
    // - aFiles may be nil; the files of the harness are supposed to be
    // reachable through it
    // - raise EAgent on a harness with sub-agents which may not have any,
    // or with a system prompt of its own
    class function Build(const aInputs: TAgentInputs; const aFiles: ILlmToolbox;
      const aLimits: TAgentLimits): TAgent;
  end;

/// void inputs: no harness, no sub-agent, the provider of the runner
function AgentInputs(const aName, aModel: RawUtf8): TAgentInputs;

/// all an agent made from this harness is told: its always-on text, the
// runtime rules, and where its skills are
function HarnessPrompt(aHarness: TFileTree): RawUtf8;


implementation

function AgentInputs(const aName, aModel: RawUtf8): TAgentInputs;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Name := aName;
  result.Model := aModel;
end;

function HarnessPrompt(aHarness: TFileTree): RawUtf8;
var
  surface: TSurface;
  names: TRawUtf8DynArray;
  path, desc: RawUtf8;
  body: RawByteString;
  i: PtrInt;
begin
  surface := HarnessSurface(skNative);
  result := Join([TrimU(surface.AlwaysOnText(aHarness)), #10#10,
    AGENT_RUNTIME_PROMPT]);
  names := surface.SkillNames(aHarness);
  if names <> nil then
  begin
    Append(result, #10#10'Available skills - read the file of a skill before ' +
      'doing what it is about:');
    for i := 0 to high(names) do
    begin
      path := Join([surface.SkillDir, '/', names[i], '/SKILL.md']);
      aHarness.Read(path, body);
      if not FrontMatter(body, 'description', {word=}false, desc) then
        desc := names[i];
      Append(result, [#10'- ', names[i], ' (', path, '): ', desc]);
    end;
  end;
  result := TrimU(result);
end;


type
  /// the tools of the files, then the ones which were added
  TJoinedToolbox = class(TInterfacedObject, ILlmToolbox)
  protected
    fFirst, fMore: ILlmToolbox;
  public
    constructor Create(const aFirst, aMore: ILlmToolbox);
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;

constructor TJoinedToolbox.Create(const aFirst, aMore: ILlmToolbox);
begin
  inherited Create;
  fFirst := aFirst;
  fMore := aMore;
end;

function TJoinedToolbox.List: TLlmToolDynArray;
var
  more: TLlmToolDynArray;
  n, i: PtrInt;
begin
  result := copy(fFirst.List);
  more := fMore.List;
  n := length(result);
  SetLength(result, n + length(more));
  for i := 0 to high(more) do
    result[n + i] := more[i];
end;

function TJoinedToolbox.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
var
  more: TLlmToolDynArray;
  i: PtrInt;
begin
  more := fMore.List;
  for i := 0 to high(more) do
    if more[i].Name = aName then
    begin
      result := fMore.Execute(aName, aArgumentsJson);
      exit;
    end;
  result := fFirst.Execute(aName, aArgumentsJson);
end;


{ TAgentFactory }

constructor TAgentFactory.Create(const aProcess: IProcessRunner);
begin
  inherited Create;
  fProcess := aProcess;
end;

function TAgentFactory.NewContext(aRights: TWorkspaceRights;
  const aLimits: TAgentLimits; const aCancel: ICancelToken;
  const aMeter: IAgentMeter): IAgentExecutionContext;
begin
  result := TAgentExecutionContext.Create(aRights, aLimits, fProcess, aCancel,
    aMeter);
end;

function TAgentFactory.NewAgent(const aInputs: TAgentInputs;
  const aContext: IAgentExecutionContext): TAgent;
begin
  // Refusing a harness must leave the workspace as the caller gave it.
  result := Build(aInputs, aContext.Tools, aContext.Limits);
  try
    aContext.Mount(aInputs.Harness);
  except
    result.Free;
    raise;
  end;
end;

class function TAgentFactory.Build(const aInputs: TAgentInputs;
  const aFiles: ILlmToolbox; const aLimits: TAgentLimits): TAgent;
var
  tools: ILlmToolbox;
  names: TRawUtf8DynArray;
  desc: RawUtf8;
  body: RawByteString;
  sub: TAgent;
  i: PtrInt;
begin
  tools := aFiles;
  if aInputs.Tools <> nil then
    if tools = nil then
      tools := aInputs.Tools
    else
      tools := TJoinedToolbox.Create(tools, aInputs.Tools);
  if aInputs.Harness = nil then
  begin
    // nothing is added to what the caller wrote
    result := TAgent.Create(aInputs.Name, aInputs.Model, aInputs.SystemPrompt,
      tools);
    result.Limits := aLimits;
    result.Client := aInputs.Client;
    exit;
  end;
  if TrimU(aInputs.SystemPrompt) <> '' then
    EAgent.RaiseUtf8('Agent [%] has a harness, which is all it is told: it ' +
      'has no other system prompt', [aInputs.Name]);
  names := HarnessSurface(skNative).SubAgentNames(aInputs.Harness);
  if (names <> nil) and
     not aInputs.AllowSubAgents then
    EAgent.RaiseUtf8('The harness of agent [%] has sub-agents, which it may ' +
      'not have: %', [aInputs.Name, RawUtf8ArrayToCsv(names, ', ')]);
  result := TAgent.Create(aInputs.Name, aInputs.Model,
    HarnessPrompt(aInputs.Harness), tools);
  try
    result.Limits := aLimits;
    result.Client := aInputs.Client;
    for i := 0 to high(names) do
    begin
      aInputs.Harness.Read(Join(['sub_agents/', names[i], '/AGENT.md']), body);
      if not FrontMatter(body, 'description', {word=}false, desc) then
        desc := names[i];
      // only the files: what was added for the agent is not for the ones it
      // delegates to
      sub := TAgent.Create(names[i], aInputs.Model,
        Join([body, #10#10, AGENT_RUNTIME_PROMPT]), aFiles);
      sub.Description := desc;
      sub.Limits := aLimits;
      sub.Client := aInputs.Client;
      result.AddSubAgent(sub);
    end;
  except
    result.Free;
    raise;
  end;
end;

end.
