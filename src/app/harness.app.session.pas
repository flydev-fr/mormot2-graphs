/// execution of tool-calling agents, with limits and sub-agents
// - part of the mormot2-graphs project
unit harness.app.session;

{
  *****************************************************************************

    TLlmAgent from mormot.ai.agent is a minimal tool loop. TAgentRunner adds
    what an unattended execution needs: turns, time and cost limits,
    cancellation, permissions, retries, sub-agents and a full record.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.datetime,
  mormot.net.sock,
  mormot.orm.core,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.agent,
  harness.app.tools,
  harness.app.session.stream;

const
  /// name of the tool used to call a sub-agent
  DELEGATE_TOOL = 'delegate';

type
  /// definition of an agent: model, instructions, tools and limits
  TAgent = class
  protected
    fName, fSystemPrompt: RawUtf8;
    fToolbox: ILlmToolbox;
    fSubAgents: array of TAgent;
  public
    /// what this agent may consume in each session
    Limits: TAgentLimits;
    /// the model name
    Model: RawUtf8;
    /// tells a parent agent when to delegate some work to this one
    Description: RawUtf8;
    /// who answers this agent, when it is not the client of the runner
    Client: ILlmClient;
    /// aToolbox may be nil
    constructor Create(const aName, aModel, aSystemPrompt: RawUtf8;
      const aToolbox: ILlmToolbox);
    destructor Destroy; override;
    /// allow this agent to delegate some work - aAgent will be owned
    procedure AddSubAgent(aAgent: TAgent);
    /// search a sub-agent by name - returns nil if unknown
    function SubAgent(const aName: RawUtf8): TAgent;
    /// all tools, including the one calling the sub-agents
    function Tools: TLlmToolDynArray;
    property Name: RawUtf8
      read fName;
    property SystemPrompt: RawUtf8
      read fSystemPrompt;
  end;

  TAgentEventKind = (
    aeStart,
    aeAnswer,
    aeToolCall,
    aeToolResult,
    aeRetry,
    aeStop,
    aeText);

  /// notification of an agent progress
  // - aeText is a part of an answer which is being written, and is followed by
  // the aeAnswer of its whole text - or by aeRetry, and it is then written
  // again: see TAgentRunner.Streaming
  TAgentEvent = record
    Kind: TAgentEventKind;
    Agent: RawUtf8;
    /// the tool name, for aeToolCall/aeToolResult
    Tool: RawUtf8;
    /// the answer, arguments, result or error
    Text: RawUtf8;
    /// what tells several calls of a tool apart
    Id: RawUtf8;
    /// true for the aeToolResult of a call which failed
    Failed: boolean;
  end;

  /// TAgentRunner.OnEvent callback
  TOnAgentEvent = procedure(const aEvent: TAgentEvent) of object;

  /// TAgentRunner.OnPermission callback
  // - should return true to allow this tool call, or false with aReason
  TOnAgentPermission = function(const aAgent, aTool, aArgs: RawUtf8;
    out aReason: RawUtf8): boolean of object;

  /// a cancellation which also stops the request which is being answered
  // - with a mere ICancelToken, a session only ends between two requests
  TAgentCancel = class(TLlmCancel, ICancelToken)
  end;

  /// counts what a session costs against a budget which others share
  // - e.g. the steps of a flow which run at the same time
  // - should be thread-safe
  IAgentMeter = interface
    ['{6B0F0C5E-2B7C-4C55-9B0B-5B1B5B8E7A21}']
    /// called after each answer which has a known cost
    procedure Spent(aUsd: double);
    /// what may still be spent by all: the session stops once it is not
    // above zero
    // - 1e300 or more when nothing limits it: below, a session refuses a
    // cost which is not known
    function Left: double;
  end;

  /// execute some agents
  // - Run() can be called from several threads, if the client, the toolboxes
  // and the callbacks can
  TAgentRunner = class(TSynPersistent)
  protected
    fClient: ILlmClient;
    fPrices: TModelPrices;
    fMaxRetries: integer;
    fRetryDelayMs: cardinal;
    fStreaming: boolean;
    fOnEvent: TOnAgentEvent;
    fOnPermission: TOnAgentPermission;
    procedure Notify(aKind: TAgentEventKind; const aAgent, aTool, aText: RawUtf8;
      const aId: RawUtf8 = ''; aFailed: boolean = false);
    procedure CheckAgent(aAgent: TAgent; aBudget: boolean);
    function Execute(aAgent: TAgent; const aHistory: TLlmMessageDynArray;
      const aPrompt: RawUtf8; const aCancel: ICancelToken; aDeadline: Int64;
      aBudget: double; const aMeter: IAgentMeter;
      aDelegated: boolean = false): TOrmAgentSession;
    function Ask(aAgent: TAgent; const aRequest: TLlmChatRequest;
      const aCancel: ICancelToken; aDeadline: Int64;
      const aMeter: IAgentMeter): TLlmChatResponse;
    function CallTool(aAgent: TAgent; aSession: TOrmAgentSession;
      const aCall: TLlmToolCall; const aCancel: ICancelToken;
      aDeadline: Int64; aBudget: double; const aMeter: IAgentMeter): RawUtf8;
  public
    constructor Create(const aClient: ILlmClient); reintroduce;
    destructor Destroy; override;
    /// run a new session until its end, and return its record
    // - the result is owned by the caller
    // - raise EAgent on invalid definition: anything happening during the
    // execution is reported in the Stop and Error properties
    // - aMeter is told each cost as it comes, and stops the session once
    // nothing is left of a budget which others share
    // - when this budget has a limit, it is as a MaxUsd of the agent: a model
    // with no price raises EAgent, sub-agents included, and an answer which
    // does not say its tokens ends the session as asFailed
    function Run(aAgent: TAgent; const aPrompt: RawUtf8;
      const aCancel: ICancelToken = nil;
      const aMeter: IAgentMeter = nil): TOrmAgentSession;
    /// run a new session which goes on with the messages of a previous one
    // - aHistory is its Messages: what the model, the tools and the user said
    // is sent again, but not its system prompt, since aAgent has its own
    // - Messages of the result then has the whole conversation, to be given
    // to the next call
    // - aMeter is as for Run
    function Continue(aAgent: TAgent; const aHistory: TLlmMessageDynArray;
      const aPrompt: RawUtf8; const aCancel: ICancelToken = nil;
      const aMeter: IAgentMeter = nil): TOrmAgentSession;
    /// false if only an agent with its own client can be answered
    function HasClient: boolean;
    /// the models cost, needed for TAgentLimits.MaxUsd
    property Prices: TModelPrices
      read fPrices;
    /// how many times a request is sent again on temporary error - default 3
    property MaxRetries: integer
      read fMaxRetries write fMaxRetries;
    /// initial delay between retries, then doubled - default 1000
    property RetryDelayMs: cardinal
      read fRetryDelayMs write fRetryDelayMs;
    /// read each answer while it is written, with the aeText events
    // - false by default. Some providers then do not say the tokens they
    // count: the session has no price, and a budget can not be enforced
    property Streaming: boolean
      read fStreaming write fStreaming;
    /// called before each tool execution
    property OnPermission: TOnAgentPermission
      read fOnPermission write fOnPermission;
    /// called at each step
    property OnEvent: TOnAgentEvent
      read fOnEvent write fOnEvent;
  end;

/// check if a failed request may succeed later
// - i.e. on network errors, or HTTP status 408, 409, 425, 429 and 5xx
function IsTemporaryError(E: Exception): boolean;


implementation

const
  NO_BUDGET = 1e300;

function IsTemporaryError(E: Exception): boolean;
var
  msg: RawUtf8;
  i, status: PtrInt;
begin
  result := E.InheritsFrom(ENetSock);
  if result then
    exit;
  msg := StringToUtf8(E.Message);
  i := PosEx('HTTP ', msg);
  if i = 0 then
    exit;
  status := GetInteger(@PUtf8Char(pointer(msg))[i + 4]);
  case status of
    408, 409, 425, 429, 500 .. 599:
      result := true;
  end;
end;

function Expired(aDeadline: Int64): boolean;
begin
  result := (aDeadline <> 0) and
            (GetTickCount64 >= aDeadline);
end;

function IsCancelled(const aCancel: ICancelToken): boolean;
begin
  result := (aCancel <> nil) and
            aCancel.Cancelled;
end;


{ TAgent }

constructor TAgent.Create(const aName, aModel, aSystemPrompt: RawUtf8;
  const aToolbox: ILlmToolbox);
begin
  inherited Create;
  fName := aName;
  Model := aModel;
  fSystemPrompt := aSystemPrompt;
  fToolbox := aToolbox;
  Limits.MaxTurns := 50;
end;

destructor TAgent.Destroy;
var
  i: PtrInt;
begin
  for i := 0 to high(fSubAgents) do
    fSubAgents[i].Free;
  inherited Destroy;
end;

procedure TAgent.AddSubAgent(aAgent: TAgent);
var
  n: PtrInt;
begin
  if SubAgent(aAgent.Name) <> nil then
    EAgent.RaiseUtf8('Duplicated sub-agent [%]', [aAgent.Name]);
  n := length(fSubAgents);
  SetLength(fSubAgents, n + 1);
  fSubAgents[n] := aAgent;
end;

function TAgent.SubAgent(const aName: RawUtf8): TAgent;
var
  i: PtrInt;
begin
  for i := 0 to high(fSubAgents) do
  begin
    result := fSubAgents[i];
    if result.Name = aName then
      exit;
  end;
  result := nil;
end;

function TAgent.Tools: TLlmToolDynArray;
var
  n, i: PtrInt;
  desc: RawUtf8;
  names: TDocVariantData;
begin
  result := nil;
  if fToolbox <> nil then
    result := copy(fToolbox.List);
  if fSubAgents = nil then
    exit;
  desc := 'Delegate a task to another agent, which does not see this ' +
    'conversation, and return its answer. Available agents:';
  names.InitFast(dvArray);
  for i := 0 to high(fSubAgents) do
  begin
    Append(desc, [#10'- ', fSubAgents[i].Name, ': ', fSubAgents[i].Description]);
    names.AddItemText(fSubAgents[i].Name);
  end;
  n := length(result);
  SetLength(result, n + 1);
  result[n].Name := DELEGATE_TOOL;
  result[n].Description := desc;
  result[n].ParametersJson := Join(['{"type":"object","properties":{"agent":' +
    '{"type":"string","enum":', names.ToJson, '},"task":{"type":"string",' +
    '"description":"complete and self-sufficient instructions"}},' +
    '"required":["agent","task"]}']);
end;


{ TAgentRunner }

constructor TAgentRunner.Create(const aClient: ILlmClient);
begin
  inherited Create;
  fClient := aClient;
  fPrices := TModelPrices.Create;
  fMaxRetries := 3;
  fRetryDelayMs := 1000;
end;

function TAgentRunner.HasClient: boolean;
begin
  result := fClient <> nil;
end;

destructor TAgentRunner.Destroy;
begin
  fPrices.Free;
  inherited Destroy;
end;

procedure TAgentRunner.Notify(aKind: TAgentEventKind;
  const aAgent, aTool, aText, aId: RawUtf8; aFailed: boolean);
var
  e: TAgentEvent;
begin
  if not Assigned(fOnEvent) then
    exit;
  e.Kind := aKind;
  e.Agent := aAgent;
  e.Tool := aTool;
  e.Text := aText;
  e.Id := aId;
  e.Failed := aFailed;
  fOnEvent(e);
end;

procedure TAgentRunner.CheckAgent(aAgent: TAgent; aBudget: boolean);
var
  i: PtrInt;
  t: TLlmToolDynArray;
begin
  if aAgent.Model = '' then
    EAgent.RaiseUtf8('No model for agent [%]', [aAgent.Name]);
  aBudget := aBudget or
             (aAgent.Limits.MaxUsd > 0);
  if aBudget and
     not fPrices.Known(aAgent.Model) then
    EAgent.RaiseUtf8('A budget needs a price for model [%] of agent [%]',
      [aAgent.Model, aAgent.Name]);
  if aAgent.fSubAgents = nil then
    exit;
  if aAgent.fToolbox <> nil then
  begin
    t := aAgent.fToolbox.List;
    for i := 0 to high(t) do
      if t[i].Name = DELEGATE_TOOL then
        EAgent.RaiseUtf8('Reserved tool name [%] in agent [%]',
          [DELEGATE_TOOL, aAgent.Name]);
  end;
  for i := 0 to high(aAgent.fSubAgents) do
    CheckAgent(aAgent.fSubAgents[i], aBudget);
end;

/// true if what a session shares with others has a limit
// - it then needs every cost as its own MaxUsd does: what is not known
// would be spent out of the budget of all
function Shared(const aMeter: IAgentMeter): boolean;
begin
  result := (aMeter <> nil) and
            (aMeter.Left < NO_BUDGET);
end;

/// true once nothing more may be asked nor executed for aSession, whose Stop
// then says why
// - to be asked again after anything which takes time or calls someone else:
// a notification or an approval may cancel the session, last until after its
// deadline, or let the others spend what they share
function Stopped(aSession: TOrmAgentSession; const aCancel: ICancelToken;
  aDeadline: Int64; aBudget: double; const aMeter: IAgentMeter): boolean;
begin
  if aSession.Stop <> asNone then
    // it already ended, and for this reason
  else if IsCancelled(aCancel) then
    aSession.Stop := asCancelled
  else if Expired(aDeadline) then
    aSession.Stop := asTimeout
  else if (aSession.Usd >= aBudget) or
          ((aMeter <> nil) and
           (aMeter.Left <= 0)) then
    aSession.Stop := asBudget;
  result := aSession.Stop <> asNone;
end;

function TAgentRunner.Run(aAgent: TAgent; const aPrompt: RawUtf8;
  const aCancel: ICancelToken; const aMeter: IAgentMeter): TOrmAgentSession;
begin
  CheckAgent(aAgent, Shared(aMeter));
  result := Execute(aAgent, nil, aPrompt, aCancel, 0, NO_BUDGET, aMeter);
end;

function TAgentRunner.Continue(aAgent: TAgent;
  const aHistory: TLlmMessageDynArray; const aPrompt: RawUtf8;
  const aCancel: ICancelToken; const aMeter: IAgentMeter): TOrmAgentSession;
begin
  CheckAgent(aAgent, Shared(aMeter));
  result := Execute(aAgent, aHistory, aPrompt, aCancel, 0, NO_BUDGET, aMeter);
end;

type
  /// an answer whose text is told to TAgentRunner.OnEvent
  TNotifiedAnswer = class(TStreamedAnswer)
  protected
    fRunner: TAgentRunner;
    fAgent: RawUtf8;
    procedure DoText(const aText: RawUtf8); override;
  end;

procedure TNotifiedAnswer.DoText(const aText: RawUtf8);
begin
  fRunner.Notify(aeText, fAgent, '', aText);
end;

function TAgentRunner.Ask(aAgent: TAgent; const aRequest: TLlmChatRequest;
  const aCancel: ICancelToken; aDeadline: Int64;
  const aMeter: IAgentMeter): TLlmChatResponse;
var
  retry: integer;
  delay, next: Int64;
  client: ILlmClient;
  stream: TNotifiedAnswer;
begin
  client := aAgent.Client;
  if client = nil then
    client := fClient;
  retry := 0;
  delay := fRetryDelayMs;
  repeat
    try
      if client = nil then
        EAgent.RaiseU('No provider of models is set up');
      if fStreaming then
      begin
        stream := TNotifiedAnswer.Create;
        try
          stream.fRunner := self;
          stream.fAgent := aAgent.Name;
          result := stream.Ask(client, aRequest);
        finally
          stream.Free;
        end;
      end
      else
        result := client.ChatComplete(aRequest);
      exit;
    except
      on E: Exception do
      begin
        if (retry >= fMaxRetries) or
           not IsTemporaryError(E) then
          raise;
        Notify(aeRetry, aAgent.Name, '', StringToUtf8(E.Message));
        next := GetTickCount64 + delay;
        repeat
          // also with no delay, and after it: who was told of this retry
          // may have ended the session, and nothing is then sent again
          if IsCancelled(aCancel) or
             Expired(aDeadline) or
             ((aMeter <> nil) and
              (aMeter.Left <= 0)) then
            raise;
          if GetTickCount64 >= next then
            break;
          SleepHiRes(MinPtrInt(20, delay));
        until false;
      end;
    end;
    inc(retry);
    delay := delay * 2;
  until false;
end;

function TAgentRunner.CallTool(aAgent: TAgent; aSession: TOrmAgentSession;
  const aCall: TLlmToolCall; const aCancel: ICancelToken; aDeadline: Int64;
  aBudget: double; const aMeter: IAgentMeter): RawUtf8;
var
  reason: RawUtf8;
  args: TDocVariantData;
  sub: TAgent;
  child: TOrmAgentSession;
  failed: boolean;
  n: PtrInt;
begin
  failed := false;
  try
    Notify(aeToolCall, aAgent.Name, aCall.Name, aCall.ArgumentsJson, aCall.Id);
    // who was told may have ended the session: nobody is then asked
    if Stopped(aSession, aCancel, aDeadline, aBudget, aMeter) then
      EAgentTool.RaiseU('not executed');
    if Assigned(fOnPermission) then
    begin
      if not fOnPermission(aAgent.Name, aCall.Name, aCall.ArgumentsJson,
           reason) then
        EAgentTool.RaiseUtf8('permission denied: %', [reason]);
      // an approval may come late: it is none for a session which ended
      // meanwhile, so that no tool is executed and no sub-agent starts
      if Stopped(aSession, aCancel, aDeadline, aBudget, aMeter) then
        EAgentTool.RaiseU('not executed');
    end;
    if (aCall.Name = DELEGATE_TOOL) and
       (aAgent.fSubAgents <> nil) then
    begin
      ParseToolArgs(aCall.ArgumentsJson, args);
      sub := aAgent.SubAgent(ToolArg(args, 'agent'));
      if sub = nil then
        EAgentTool.RaiseUtf8('unknown agent "%"', [args.U['agent']]);
      child := Execute(sub, nil, ToolArg(args, 'task'), aCancel, aDeadline,
        aBudget - aSession.Usd, aMeter, true);
      n := length(aSession.Children);
      SetLength(aSession.Children, n + 1);
      aSession.Children[n] := child;
      aSession.PromptTokens := aSession.PromptTokens + child.PromptTokens;
      aSession.CompletionTokens :=
        aSession.CompletionTokens + child.CompletionTokens;
      aSession.Usd := aSession.Usd + child.Usd;
      aSession.Priced := aSession.Priced and
                         child.Priced;
      result := child.Answer;
      if child.Stop <> asCompleted then
        result := FormatUtf8('Error: agent "%" stopped: % %'#10'%',
          [sub.Name, ToText(child.Stop), child.Error, child.Answer]);
    end
    else if aAgent.fToolbox = nil then
      EAgentTool.RaiseUtf8('unknown tool "%"', [aCall.Name])
    else
      result := aAgent.fToolbox.Execute(aCall.Name, aCall.ArgumentsJson);
  except
    on E: Exception do
    begin
      // let the model recover
      failed := true;
      result := 'Error: ' + StringToUtf8(E.Message);
    end;
  end;
  Notify(aeToolResult, aAgent.Name, aCall.Name, result, aCall.Id, failed);
end;

function TAgentRunner.Execute(aAgent: TAgent;
  const aHistory: TLlmMessageDynArray; const aPrompt: RawUtf8;
  const aCancel: ICancelToken; aDeadline: Int64;
  aBudget: double; const aMeter: IAgentMeter;
  aDelegated: boolean): TOrmAgentSession;
var
  req: TLlmChatRequest;
  resp: TLlmChatResponse;
  msg: TLlmMessage;
  start, own: Int64;
  i: PtrInt;
  usd: double;
  session: TOrmAgentSession;

  function Exhausted: boolean;
  begin
    result := Stopped(session, aCancel, aDeadline, aBudget, aMeter);
  end;

  // a cost which is not known, of this agent or of one it delegated to,
  // ends the session when a budget counts on it: its own or a shared one
  procedure Unenforced;
  begin
    if session.Priced or
       (session.Stop <> asNone) or
       not ((aBudget < NO_BUDGET) or
            Shared(aMeter)) then
      exit;
    if fPrices.Known(aAgent.Model) then
      session.Error := 'no usage reported: the budget can not be enforced'
    else
      session.Error := FormatUtf8('no price for model [%]: the budget can ' +
        'not be enforced', [aAgent.Model]);
    session.Stop := asFailed;
  end;

begin
  start := GetTickCount64;
  // a sub-agent is also restricted by what remains to its parent
  if aAgent.Limits.TimeoutMs <> 0 then
  begin
    own := start + aAgent.Limits.TimeoutMs;
    if (aDeadline = 0) or
       (own < aDeadline) then
      aDeadline := own;
  end;
  if (aAgent.Limits.MaxUsd > 0) and
     (aAgent.Limits.MaxUsd < aBudget) then
    // Account for rounding once, at the scale of the original limit.
    // A child's remaining share may be orders of magnitude smaller.
    aBudget := aAgent.Limits.MaxUsd * (1 - 1e-15);
  session := TOrmAgentSession.Create;
  try
    session.StartedAt := UnixMSTimeUtc;
    session.Agent := aAgent.Name;
    session.Model := aAgent.Model;
    session.Prompt := aPrompt;
    session.Priced := true;
    if aAgent.SystemPrompt <> '' then
      session.AddMessage(LlmMessage(lrSystem, aAgent.SystemPrompt));
    for i := 0 to high(aHistory) do
      if aHistory[i].Role <> lrSystem then
        session.AddMessage(aHistory[i]);
    session.AddMessage(LlmMessage(lrUser, aPrompt));
    Notify(aeStart, aAgent.Name, '', aPrompt);
    while not Exhausted do
    begin
      if (aAgent.Limits.MaxTurns > 0) and
         (session.Turns >= aAgent.Limits.MaxTurns) then
      begin
        session.Stop := asMaxTurns;
        break;
      end;
      req := LlmChatRequest(aAgent.Model, copy(session.Messages));
      req.Tools := aAgent.Tools;
      req.MaxTokens := aAgent.Limits.MaxTokens;
      // a TAgentCancel also stops the request itself
      if aCancel <> nil then
        Supports(aCancel, ILlmCancel, req.Cancel);
      // Listing tools may itself have waited for an external service.
      if Exhausted then
        break;
      try
        resp := Ask(aAgent, req, aCancel, aDeadline, aMeter);
      except
        on E: Exception do
        begin
          session.Error := StringToUtf8(E.Message);
          if not Exhausted then // may have been interrupted between retries
            session.Stop := asFailed;
          break;
        end;
      end;
      session.Turns := session.Turns + 1;
      session.PromptTokens := session.PromptTokens + resp.Usage.PromptTokens;
      session.CompletionTokens :=
        session.CompletionTokens + resp.Usage.CompletionTokens;
      if fPrices.Cost(aAgent.Model, resp.Usage, usd) and
         (resp.Usage.PromptTokens + resp.Usage.CompletionTokens > 0) then
      begin
        session.Usd := session.Usd + usd;
        if aMeter <> nil then
          aMeter.Spent(usd);
      end
      else
      begin
        session.Priced := false;
        Unenforced;
      end;
      if resp.Content <> '' then
        session.Answer := resp.Content;
      msg := LlmMessage(lrAssistant, resp.Content);
      msg.ToolCalls := resp.ToolCalls;
      session.AddMessage(msg);
      Notify(aeAnswer, aAgent.Name, '', resp.Content);
      if resp.ToolCalls = nil then
      begin
        if session.Stop = asNone then
          case resp.FinishReason of
            lfrLength:
              session.Stop := asTruncated;
            lfrContentFilter:
              begin
                session.Error := 'answer blocked by the provider';
                session.Stop := asFailed;
              end;
          else
            session.Stop := asCompleted;
          end;
        break;
      end;
      for i := 0 to high(resp.ToolCalls) do
      begin
        // each call needs its session, for the conversation to remain valid
        if resp.FinishReason = lfrLength then
          msg := LlmMessage(lrTool, 'Error: not executed, since your answer ' +
            'was truncated: use smaller steps')
        else if Exhausted then
          msg := LlmMessage(lrTool, 'Error: not executed')
        else
        begin
          msg := LlmMessage(lrTool, CallTool(aAgent, session,
            resp.ToolCalls[i], aCancel, aDeadline, aBudget, aMeter));
          // what a sub-agent spent may not be known
          Unenforced;
        end;
        msg.ToolCallId := resp.ToolCalls[i].Id;
        msg.Name := resp.ToolCalls[i].Name;
        session.AddMessage(msg);
      end;
    end;
    session.ElapsedMs := GetTickCount64 - start;
    session.FillTranscript;
    Notify(aeStop, aAgent.Name, '', ToText(session.Stop));
    result := session;
  except
    on E: Exception do
    begin
      if not aDelegated then
      begin
        session.Free;
        raise;
      end;
      // The parent can recover from a tool error. Even when an observer
      // failed after the answer, it must first account for the child's cost.
      session.Stop := asFailed;
      session.Error := StringToUtf8(E.ClassName);
      session.ElapsedMs := GetTickCount64 - start;
      result := session;
    end;
  end;
end;

end.
