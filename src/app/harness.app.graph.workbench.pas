/// the cases of an agent node, as the work whose system prompt is improved
// - part of the mormot2-graphs project
unit harness.app.graph.workbench;

{
  *****************************************************************************

    - TGraphWorkbench: IWorkbench over the captured cases of one agent
    - CampaignPrompt: the system prompt which a harness of a campaign is

    A case is what a node of a finished run asked to its agent, and the answer
    which was expected of it. Its agent is one version of an agent of the
    catalogue which is a model of this computer, told a text, with no tool:
    anything else is refused when the workbench is made, before any call.

    What is improved is this text alone. The harness of a campaign is one
    file, AGENTS.md, which is the system prompt: nothing is added to it.

    An execution is one answer of the model, charged to the budget of the
    campaign before it is asked. An answer is judged with no model: it is the
    expected one, or it is not. What was expected stays here: it is in no
    prompt, no trajectory, no identity and no message.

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
  mormot.ai.llm.types,
  mormot.ai.llm.sse,
  mormot.ai.llm,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.agent.definition,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.app.session,
  harness.app.agent.factory,
  harness.app.flow;

const
  /// the only file of the harness of a campaign: the system prompt
  CAMPAIGN_PROMPT_FILE = 'AGENTS.md';
  /// how an answer is judged: answers are judged again when it changes
  // - exact-1: the answer is the expected text, byte for byte, once both
  // have the same line ends and nothing blank around
  GRAPH_JUDGE_VERSION = 'exact-1';
  /// how a case is executed: cases are executed again when it changes
  GRAPH_WORKBENCH_VERSION = 'graph-workbench-1';

type
  /// one case of a TGraphWorkbench
  TGraphCase = record
    Id: Int64;
    /// the decimal Id
    Task: RawUtf8;
    Domain: RawUtf8;
    /// what the node asked
    Prompt: RawUtf8;
    /// what is compared with an answer - never given to anybody
    Expected: RawUtf8;
    /// the fingerprint of where it comes from: its run, node, agent and
    // request, and nothing of what was expected
    Source: RawUtf8;
  end;
  TGraphCaseDynArray = array of TGraphCase;

  /// IWorkbench executing the captured cases of one version of one agent
  // - aCases are the private ones of IImprovementStore, with their id
  // - thread-safe, if the client and the budget are
  TGraphWorkbench = class(TInterfacedObject, IWorkbench)
  protected
    fCases: TGraphCaseDynArray;
    fAgent, fBase, fIdentity: RawUtf8;
    fVersion: integer;
    fDef: TAgentDefinition;
    fClient: ILlmClient;
    fBudget: ICampaignBudget;
    fRunner: TAgentRunner;
    function CaseOf(const aTask: RawUtf8): PtrInt;
  public
    /// raise EGraph, before anything is asked, on cases which are not the
    // ones of one version of one agent, or whose agent is not a model of
    // this computer which is told a text and has no tool
    constructor Create(const aCases: variant; const aClient: ILlmClient;
      const aBudget: ICampaignBudget; aLearning: boolean = false); reintroduce;
    destructor Destroy; override;
    // IWorkbench methods
    function Name: RawUtf8;
    /// the provider, the model, its limits, where each case comes from, and
    // the versions of the execution and of the judge
    function Identity: RawUtf8;
    function Surface: TSurface;
    /// the decimal id of each case, in the order they were given
    function Tasks: TRawUtf8DynArray;
    function DomainOf(const aTask: RawUtf8): RawUtf8;
    function TaskPrompt(const aTask: RawUtf8): RawUtf8;
    /// a case has no file
    procedure TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
    function Prompts(const aTask: RawUtf8): TWorkPrompts;
    function SecretFiles: TRawUtf8DynArray;
    /// AGENTS.md, which is the system prompt of the agent of the cases
    procedure BaseHarness(aHarness: TFileTree);
    /// '' for AGENTS.md alone, with a text which an agent could be told
    function ValidateHarness(aHarness: TFileTree): RawUtf8;
    function AllowSubAgents: boolean;
    function ReservedScripts: TRawUtf8DynArray;
    /// one answer of the model to the request of a case, told the text of
    // aHarness: the budget is charged once, before it is asked
    // - raise what the budget raised, and nothing is then asked
    // - raise EGraph if the model failed, was stopped or asked for a tool:
    // its message never repeats what the model or its provider said
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken);
    function ScoreIdentity(const aTask: RawUtf8): RawUtf8;
    /// one criterion: the answer is the expected one - no model is asked
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade);
  end;

/// the system prompt which the harness of a campaign is
// - raise EGraph if aHarness is not AGENTS.md alone, with a text which the
// definition of an agent could have
function CampaignPrompt(aHarness: TFileTree): RawUtf8;

function Judged(const aText: RawUtf8): RawUtf8;

/// why the agent of this definition can not be the one of a campaign, or ''
// - only a model of this computer which is told a text: no harness, no
// sub-agent, no right to write, no cost, no address and no key
// - never repeats a value of the definition
function CampaignAgentRefusal(const aDefinition: variant;
  out aDef: TAgentDefinition): RawUtf8;


implementation

const
  ANSWER_FILE = 'answer.md';

type
  /// who answers one execution: once, and never with tools
  // - a model of a case has none, so that a second request would be the
  // result of a tool which nobody executed
  TOneAnswerClient = class(TInterfacedObject, ILlmClient)
  protected
    fClient: ILlmClient;
    fAsked: integer;
    procedure Once(const aRequest: TLlmChatRequest);
  public
    constructor Create(const aClient: ILlmClient);
    // ILlmClient methods
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
    procedure ChatStream(const aRequest: TLlmChatRequest;
      const aOnDelta: TLlmStreamDeltaEvent);
    function Config: TLlmProviderConfig;
  end;

constructor TOneAnswerClient.Create(const aClient: ILlmClient);
begin
  inherited Create;
  fClient := aClient;
end;

procedure TOneAnswerClient.Once(const aRequest: TLlmChatRequest);
begin
  if aRequest.Tools <> nil then
    EGraph.RaiseU('A case is answered with a text: its model has no tool');
  inc(fAsked);
  if fAsked > 1 then
    EGraph.RaiseU('A case is one answer of its model: it is not asked again');
end;

function TOneAnswerClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
begin
  Once(aRequest);
  result := fClient.ChatComplete(aRequest);
end;

procedure TOneAnswerClient.ChatStream(const aRequest: TLlmChatRequest;
  const aOnDelta: TLlmStreamDeltaEvent);
begin
  Once(aRequest);
  fClient.ChatStream(aRequest, aOnDelta);
end;

function TOneAnswerClient.Config: TLlmProviderConfig;
begin
  result := fClient.Config;
end;


/// Materialize adds the surface documentation to a rollout. Only the
// unmodified files generated by the surface may accompany the prompt.
function PromptOnly(aHarness: TFileTree; const aBody: RawByteString): boolean;
var
  source, materialized: TFileTree;
begin
  result := aHarness.Count = 1;
  if result then
    exit;
  source := TFileTree.Create;
  try
    source.Write(CAMPAIGN_PROMPT_FILE, aBody);
    materialized := HarnessSurface(skCodex).Materialize(source);
    try
      result := aHarness.Equals(materialized);
    finally
      materialized.Free;
    end;
  finally
    source.Free;
  end;
end;

/// why a harness is not the system prompt of a campaign, or ''
function PromptRefusal(aHarness: TFileTree; out aPrompt: RawUtf8): RawUtf8;
var
  body: RawByteString;
  i: PtrInt;
begin
  aPrompt := '';
  result := '';
  if (aHarness = nil) or
     not aHarness.Read(CAMPAIGN_PROMPT_FILE, body) or
     not PromptOnly(aHarness, body) then
  begin
    result := 'the harness of this agent is ' + CAMPAIGN_PROMPT_FILE +
      ' alone, which is its system prompt: it has no other file';
    exit;
  end;
  // as the systemPrompt of the definition of an agent is read: what is
  // tried is what can be stored as its next version
  if not IsValidUtf8(body) then
    result := CAMPAIGN_PROMPT_FILE + ' is not a text in UTF-8'
  else if length(body) > AGENT_PROMPT_MAX then
    FormatUtf8('% is longer than % bytes', [CAMPAIGN_PROMPT_FILE,
      AGENT_PROMPT_MAX], result)
  else if PosEx('{{', body) > 0 then
    result := CAMPAIGN_PROMPT_FILE + ' names another value with {{ }}, ' +
      'which an agent does not have'
  else
    for i := 1 to length(body) do
      if (body[i] < ' ') and
         not (body[i] in [#9, #10, #13]) then
      begin
        result := CAMPAIGN_PROMPT_FILE + ' has a character which is not of ' +
          'a text';
        break;
      end;
  if result = '' then
    aPrompt := body;
end;

function CampaignPrompt(aHarness: TFileTree): RawUtf8;
var
  why: RawUtf8;
begin
  why := PromptRefusal(aHarness, result);
  if why <> '' then
    EGraph.RaiseUtf8('A campaign can not use this harness: %', [why]);
end;

function CampaignAgentRefusal(const aDefinition: variant;
  out aDef: TAgentDefinition): RawUtf8;
var
  problems: TRawUtf8DynArray;
begin
  // the only reader of a definition: a member it does not know is refused
  problems := AgentDefinitionFrom(aDefinition, aDef);
  if problems <> nil then
    result := problems[0]
  else if aDef.Provider <> AGENT_PROVIDER_LOCAL then
    result := 'only an agent whose model is on this computer is improved ' +
      'here: no provider is called'
  else if aDef.Harness <> '' then
    result := 'an agent which has a harness is not improved here: only a ' +
      'system prompt is'
  else if aDef.AllowSubAgents then
    result := 'an agent which may have sub-agents is not improved here'
  else if aDef.MayWrite then
    result := 'an agent which may write files is not improved here: a case ' +
      'is answered with a text'
  else if aDef.MaxUsd > 0 then
    result := 'an agent which has a limit of cost is not improved here: ' +
      'what a model of this computer costs is not counted'
  else if (aDef.ProviderUrl <> '') or
          (aDef.ProviderKey <> '') then
    result := 'a model of this computer has no address and no key'
  else
    result := '';
end;

/// a member which is a text
function TextMember(aCase: PDocVariantData; const aName: RawUtf8;
  out aText: RawUtf8): boolean;
var
  i: PtrInt;
begin
  aText := '';
  i := aCase^.GetValueIndex(aName);
  result := (i >= 0) and
            VarIsStr(aCase^.Values[i]);
  if result then
    VariantToUtf8(aCase^.Values[i], aText);
end;

/// what is compared: the same line ends, and nothing blank around
function Judged(const aText: RawUtf8): RawUtf8;
begin
  result := TrimU(StringReplaceAll(aText, #13#10, #10));
end;


{ TGraphWorkbench }

constructor TGraphWorkbench.Create(const aCases: variant;
  const aClient: ILlmClient; const aBudget: ICampaignBudget; aLearning: boolean);
var
  list, c: PDocVariantData;
  def: TAgentDefinition;
  parts: TRawUtf8DynArray;
  agent, node, why, json, first: RawUtf8;
  version: integer;
  run: Int64;
  i, j, d: PtrInt;
begin
  inherited Create;
  // fail closed: nobody answers, or nobody counts, and nothing is executed
  if aClient = nil then
    EGraph.RaiseU('A campaign needs the model of this computer which answers');
  if aBudget = nil then
    EGraph.RaiseU('A campaign needs a budget of calls');
  list := _Safe(aCases);
  if not list^.IsArray or
     (list^.Count = 0) then
    EGraph.RaiseU('A campaign needs at least one case');
  SetLength(fCases, list^.Count);
  first := '';
  for i := 0 to list^.Count - 1 do
  begin
    c := _Safe(list^.Values[i]);
    if not c^.IsObject then
      EGraph.RaiseUtf8('The case #% of a campaign is not one', [i + 1]);
    with fCases[i] do
    begin
      Id := c^.I['id'];
      if Id <= 0 then
        EGraph.RaiseUtf8('The case #% of a campaign has no id', [i + 1]);
      Task := Int64ToUtf8(Id);
      for j := 0 to i - 1 do
        if fCases[j].Id = Id then
          EGraph.RaiseUtf8('The case % is given twice', [Id]);
      if not TextMember(c, 'prompt', Prompt) or
         (TrimU(Prompt) = '') then
        EGraph.RaiseUtf8('The case % has no request', [Id]);
      // nothing to compare with would make every answer a wrong one
      if aLearning then
        Expected := ''
      else if not TextMember(c, 'expected', Expected) or
         (Judged(Expected) = '') then
        EGraph.RaiseUtf8('The case % has no expected answer', [Id]);
      Domain := TrimU(c^.U['domain']);
      agent := TrimU(c^.U['agent']);
      version := c^.I['version'];
      if (agent = '') or
         (version <= 0) then
        EGraph.RaiseUtf8('The case % does not say which version of which ' +
          'agent answered', [Id]);
      d := c^.GetValueIndex('definition');
      if d < 0 then
        EGraph.RaiseUtf8('The case % has no definition of its agent', [Id]);
      why := CampaignAgentRefusal(c^.Values[d], def);
      if why <> '' then
        EGraph.RaiseUtf8('The case % can not be executed: %', [Id, why]);
      // one campaign improves one text: the one of one version of one agent
      json := AgentDefinitionToJson(def);
      if i = 0 then
      begin
        fAgent := agent;
        fVersion := version;
        fDef := def;
        first := json;
      end
      else if (agent <> fAgent) or
              (version <> fVersion) or
              (json <> first) then
        EGraph.RaiseUtf8('The case % is of another agent, or of another of ' +
          'its versions: a campaign is about one', [Id]);
      run := c^.I['run'];
      node := c^.U['node'];
      Source := Fingerprint([Task, Int64ToUtf8(run), node, agent,
        Int32ToUtf8(version), Prompt]);
    end;
  end;
  fBase := fDef.SystemPrompt;
  fClient := aClient;
  fBudget := aBudget;
  // no client of its own: every request goes through the one of its
  // execution, which answers once - and a failure is never asked again, since
  // each request is a call of the budget
  fRunner := TAgentRunner.Create(nil);
  fRunner.MaxRetries := 0;
  // who executes, not what is tried: the text of the harness is apart
  parts := TRawUtf8DynArrayFrom([GRAPH_WORKBENCH_VERSION, fDef.Provider,
    fDef.Model, Int32ToUtf8(fDef.MaxTurns), Int32ToUtf8(fDef.TimeoutMs),
    GRAPH_JUDGE_VERSION]);
  for i := 0 to high(fCases) do
    AddRawUtf8(parts, fCases[i].Source);
  fIdentity := Fingerprint(parts);
end;

destructor TGraphWorkbench.Destroy;
begin
  fRunner.Free;
  inherited Destroy;
end;

function TGraphWorkbench.CaseOf(const aTask: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  result := -1;
  for i := 0 to high(fCases) do
    if fCases[i].Task = aTask then
    begin
      result := i;
      exit;
    end;
  EGraph.RaiseU('Unknown case of the campaign');
end;

function TGraphWorkbench.Name: RawUtf8;
begin
  result := 'graph';
end;

function TGraphWorkbench.Identity: RawUtf8;
begin
  result := fIdentity;
end;

function TGraphWorkbench.Surface: TSurface;
begin
  // the one whose always-on text is AGENTS.md alone
  result := HarnessSurface(skCodex);
end;

function TGraphWorkbench.Tasks: TRawUtf8DynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(fCases));
  for i := 0 to high(result) do
    result[i] := fCases[i].Task;
end;

function TGraphWorkbench.DomainOf(const aTask: RawUtf8): RawUtf8;
begin
  result := fCases[CaseOf(aTask)].Domain;
end;

function TGraphWorkbench.TaskPrompt(const aTask: RawUtf8): RawUtf8;
begin
  result := fCases[CaseOf(aTask)].Prompt;
end;

procedure TGraphWorkbench.TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
begin
  CaseOf(aTask);
  aFiles.Clear;
end;

function TGraphWorkbench.Prompts(const aTask: RawUtf8): TWorkPrompts;
begin
  result := WorkPrompts('answer a request with a text, as the agent of a ' +
    'step of an automated workflow: it has no tool and no file, and all it ' +
    'is told beside the request is ' + CAMPAIGN_PROMPT_FILE);
  result.DeliverableWord := 'answer';
end;

function TGraphWorkbench.SecretFiles: TRawUtf8DynArray;
begin
  // what is expected of a case is never a file
  result := nil;
end;

procedure TGraphWorkbench.BaseHarness(aHarness: TFileTree);
begin
  aHarness.Clear;
  aHarness.Write(CAMPAIGN_PROMPT_FILE, fBase);
end;

function TGraphWorkbench.ValidateHarness(aHarness: TFileTree): RawUtf8;
var
  prompt: RawUtf8;
begin
  result := PromptRefusal(aHarness, prompt);
end;

function TGraphWorkbench.AllowSubAgents: boolean;
begin
  result := false;
end;

function TGraphWorkbench.ReservedScripts: TRawUtf8DynArray;
begin
  result := nil;
end;

procedure TGraphWorkbench.Execute(const aTask: RawUtf8; aHarness: TFileTree;
  aRollout: TRollout; const aCancel: ICancelToken);
var
  c: PtrInt;
  inputs: TAgentInputs;
  limits: TAgentLimits;
  agent: TAgent;
  session: TOrmAgentSession;
  story: RawUtf8;
begin
  c := CaseOf(aTask);
  // everything which is refused is refused before a call is counted
  inputs := AgentInputs(fAgent, fDef.Model);
  inputs.SystemPrompt := CampaignPrompt(aHarness);
  if (aCancel <> nil) and
     aCancel.Cancelled then
    EGraph.RaiseU('The campaign was stopped');
  // what its published version says, as far as an answer with no tool and
  // no cost has limits
  FillCharFast(limits, SizeOf(limits), 0);
  limits.MaxTurns := fDef.MaxTurns;
  limits.TimeoutMs := fDef.TimeoutMs;
  inputs.Client := TOneAnswerClient.Create(fClient);
  // no harness, no tool, no file: nothing is added to the text
  agent := TAgentFactory.Build(inputs, nil, limits);
  session := nil;
  try
    // before the inference, and it raises when no call is left
    fBudget.Charge;
    session := fRunner.Run(agent, fCases[c].Prompt, aCancel);
    // a model of this computer is paid by nobody
    aRollout.Usd := 0;
    aRollout.Priced := true;
    // never what a provider or a model said of a failure
    if session.Stop in [asNone, asFailed, asCancelled] then
      EGraph.RaiseUtf8('The model did not answer the case %: %',
        [aTask, ToText(session.Stop)]);
    story := Join(['[REQUEST]'#10, fCases[c].Prompt, #10#10]);
    if session.Answer <> '' then
      Append(story, ['[AGENT]'#10, session.Answer, #10#10]);
    // reaching a limit is not an error: this is something to learn from
    if session.Stop <> asCompleted then
      Append(story, ['[STOPPED] ', ToText(session.Stop), #10]);
    aRollout.Trajectory := story;
    aRollout.Files.Clear;
    if (session.Stop = asCompleted) and
       (TrimU(session.Answer) <> '') then
      aRollout.Files.Write(ANSWER_FILE, session.Answer);
    aRollout.Delivered := aRollout.Files.Count > 0;
  finally
    session.Free;
    agent.Free;
  end;
end;

function TGraphWorkbench.ScoreIdentity(const aTask: RawUtf8): RawUtf8;
begin
  // a stored case never changes: what was expected is not needed here, and
  // is in nothing which is kept beside a result
  result := Fingerprint([GRAPH_JUDGE_VERSION, fCases[CaseOf(aTask)].Source]);
end;

procedure TGraphWorkbench.Score(const aTask: RawUtf8; aRollout: TRollout;
  const aCancel: ICancelToken; var aGrade: TGrade);
var
  c: PtrInt;
  answer: RawByteString;
begin
  c := CaseOf(aTask);
  aGrade.Criteria := 1;
  aGrade.Passed := 0;
  aGrade.Usd := 0;
  aGrade.Priced := true;
  aGrade.Session := 0;
  if (fCases[c].Expected <> '') and
     aRollout.Files.Read(ANSWER_FILE, answer) and
     (Judged(answer) = Judged(fCases[c].Expected)) then
    aGrade.Passed := 1;
end;

end.
