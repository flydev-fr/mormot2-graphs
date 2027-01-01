/// regression tests for harness.app.tools and harness.app.session
unit test.harness.agent;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.orm.core,
  mormot.ai.llm.types,
  mormot.ai.llm.sse,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.app.tools,
  harness.app.session,
  harness.infra.process,
  harness.infra.store.orm;

type
  /// scripted ILlmClient, which also records the received requests
  TScriptedClient = class(TInterfacedObject, ILlmClient)
  protected
    fSteps: array of record
      Response: TLlmChatResponse;
      Error: RawUtf8;
      DelayMs: integer;
    end;
    fRequests: array of TLlmChatRequest;
    // several agents may ask at once
    fSafe: TLightLock;
    function NewStep: PtrInt;
  public
    /// answer some text
    procedure Say(const aText: RawUtf8; aFinish: TLlmFinishReason = lfrStop;
      aDelayMs: integer = 0);
    /// ask for a tool
    procedure Call(const aTool, aArgs: RawUtf8;
      aFinish: TLlmFinishReason = lfrToolCalls);
    /// ask for another tool within the same turn
    procedure AndCall(const aTool, aArgs: RawUtf8);
    /// raise an ELlmClient
    procedure Fail(const aMessage: RawUtf8);
    /// the last answer does not say the tokens it counted
    procedure NoUsage;
    function Count: integer;
    /// last message content of a given request
    function LastContent(aRequest: integer): RawUtf8;
    function Request(aIndex: integer): TLlmChatRequest;
    // ILlmClient methods
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
    procedure ChatStream(const aRequest: TLlmChatRequest;
      const aOnDelta: TLlmStreamDeltaEvent);
    function Config: TLlmProviderConfig;
  end;

  /// a budget which others share, and what they already spent of it
  TFakeMeter = class(TInterfacedObject, IAgentMeter)
  public
    Total, Others, Mine: double;
    procedure Spent(aUsd: double);
    function Left: double;
  end;

  /// what a callback of the runner does to the limits of its session
  TTestAct = (
    taNone,
    taCancel,
    taWait,
    taDrain);

  TTestTools = class(TSynTestCase)
  protected
    fTree: TFileTree;
    fTools: ILlmToolbox;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    function Refused(const aTool, aArgs: RawUtf8): RawUtf8;
  published
    procedure Files;
    procedure Edit;
    procedure Search;
    procedure Confinement;
    procedure Rights;
    procedure Limits;
  end;

  TTestSession = class(TSynTestCase)
  protected
    fTree: TFileTree;
    fScript: TScriptedClient;
    fClient: ILlmClient;
    fAgent: TAgent;
    fRunner: TAgentRunner;
    fCancel: ICancelToken;
    fDenied: RawUtf8;
    // what the callbacks were told, and what one of them does
    fLog, fActAt: RawUtf8;
    fAct: TTestAct;
    fMeter: TFakeMeter;
    fMeterKeep: IAgentMeter;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    function OnPermission(const aAgent, aTool, aArgs: RawUtf8;
      out aReason: RawUtf8): boolean;
    procedure OnEventCancel(const aEvent: TAgentEvent);
    procedure OnEventAct(const aEvent: TAgentEvent);
    procedure Act(const aKey: RawUtf8);
    /// a new session whose callback aAt cancels it, waits until after its
    // timeout, or lets the others spend the budget they share
    procedure Scenario(aAct: TTestAct; const aAt: RawUtf8; aSub: boolean);
    function RunScenario: TOrmAgentSession;
  published
    procedure Conversation;
    procedure ToolErrors;
    procedure Truncated;
    procedure MaxTurns;
    procedure Timeout;
    procedure Budget;
    procedure SharedBudget;
    procedure SharedBudgetPrices;
    procedure Cancellation;
    procedure Permissions;
    procedure Retries;
    procedure SubAgents;
    procedure SubAgentsShareLimits;
    procedure LimitsInCallbacks;
    procedure LimitsDuringRetry;
    procedure DelegateInCallbacks;
    procedure DelegateBudget;
    procedure DelegateAtLimit;
    procedure CancelDuringList;
    procedure DelegatePermissions;
    procedure Persistence;
  end;

  TTestProcess = class(TSynTestCase)
  published
    procedure RunAndHarvest;
    procedure Environment;
    procedure TimeoutKills;
    procedure Cancel;
    procedure OutputIsBounded;
    procedure AsTool;
  end;

implementation

{ TScriptedClient }

function TScriptedClient.NewStep: PtrInt;
begin
  result := length(fSteps);
  SetLength(fSteps, result + 1);
  fSteps[result].Response.Usage.PromptTokens := 1000;
  fSteps[result].Response.Usage.CompletionTokens := 100;
  fSteps[result].Response.Usage.TotalTokens := 1100;
end;

procedure TScriptedClient.Say(const aText: RawUtf8; aFinish: TLlmFinishReason;
  aDelayMs: integer);
var
  n: PtrInt;
begin
  n := NewStep;
  fSteps[n].Response.Content := aText;
  fSteps[n].Response.FinishReason := aFinish;
  fSteps[n].DelayMs := aDelayMs;
end;

procedure TScriptedClient.Call(const aTool, aArgs: RawUtf8;
  aFinish: TLlmFinishReason);
var
  n: PtrInt;
begin
  n := NewStep;
  fSteps[n].Response.FinishReason := aFinish;
  AndCall(aTool, aArgs);
end;

procedure TScriptedClient.AndCall(const aTool, aArgs: RawUtf8);
var
  n: PtrInt;
begin
  with fSteps[high(fSteps)].Response do
  begin
    n := length(ToolCalls);
    SetLength(ToolCalls, n + 1);
    ToolCalls[n].Id := FormatUtf8('call_%_%', [length(fSteps), n]);
    ToolCalls[n].Name := aTool;
    ToolCalls[n].ArgumentsJson := aArgs;
  end;
end;

procedure TScriptedClient.Fail(const aMessage: RawUtf8);
var
  n: PtrInt;
begin
  n := NewStep; // may reallocate fSteps[]
  fSteps[n].Error := aMessage;
end;

procedure TScriptedClient.NoUsage;
begin
  FillCharFast(fSteps[high(fSteps)].Response.Usage, SizeOf(TLlmUsage), 0);
end;

function TScriptedClient.Count: integer;
begin
  result := length(fRequests);
end;

function TScriptedClient.Request(aIndex: integer): TLlmChatRequest;
begin
  result := fRequests[aIndex];
end;

function TScriptedClient.LastContent(aRequest: integer): RawUtf8;
begin
  with fRequests[aRequest] do
    result := Messages[high(Messages)].Content;
end;

function TScriptedClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
var
  n: PtrInt;
  delay: integer;
  error: RawUtf8;
begin
  fSafe.Lock;
  try
    n := length(fRequests);
    SetLength(fRequests, n + 1);
    fRequests[n] := aRequest;
    if n > high(fSteps) then
      ELlmClient.RaiseUtf8('unexpected request #%', [n]);
    delay := fSteps[n].DelayMs;
    error := fSteps[n].Error;
    result := fSteps[n].Response;
  finally
    fSafe.UnLock;
  end;
  if delay > 0 then
    SleepHiRes(delay);
  if error <> '' then
    ELlmClient.RaiseUtf8('%', [error]);
end;

procedure TScriptedClient.ChatStream(const aRequest: TLlmChatRequest;
  const aOnDelta: TLlmStreamDeltaEvent);
var
  r: TLlmChatResponse;
  d: TLlmStreamDelta;
  i, half: PtrInt;

  procedure Send;
  begin
    aOnDelta(d);
    Finalize(d);
    FillCharFast(d, SizeOf(d), 0);
  end;

begin
  r := ChatComplete(aRequest);
  Finalize(d);
  FillCharFast(d, SizeOf(d), 0);
  half := length(r.Content) div 2;
  if half > 0 then
  begin
    d.ContentDelta := copy(r.Content, 1, half);
    Send;
    d.ContentDelta := copy(r.Content, half + 1, maxInt);
    Send;
  end;
  // the calls begin one after the other, then their arguments come mixed
  for i := 0 to high(r.ToolCalls) do
  begin
    d.HasToolCall := true;
    d.ToolCallIndex := i;
    d.ToolCallId := r.ToolCalls[i].Id;
    d.ToolCallName := r.ToolCalls[i].Name;
    d.ToolCallArgsDelta := copy(r.ToolCalls[i].ArgumentsJson, 1, 3);
    Send;
  end;
  for i := 0 to high(r.ToolCalls) do
  begin
    d.HasToolCall := true;
    d.ToolCallIndex := i;
    d.ToolCallArgsDelta := copy(r.ToolCalls[i].ArgumentsJson, 4, maxInt);
    Send;
  end;
  case r.FinishReason of
    lfrStop:
      d.FinishReason := 'stop';
    lfrToolCalls:
      d.FinishReason := 'tool_calls';
    lfrLength:
      d.FinishReason := 'length';
  end;
  Send;
  d.HasUsage := true;
  d.Usage := r.Usage;
  Send;
  d.Done := true;
  Send;
end;

function TScriptedClient.Config: TLlmProviderConfig;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
end;

{ TTestTools }

procedure TTestTools.MethodSetup;
begin
  fTree := TFileTree.Create;
  fTools := TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite]);
end;

procedure TTestTools.MethodCleanUp;
begin
  fTools := nil;
  FreeAndNil(fTree);
end;

function TTestTools.Refused(const aTool, aArgs: RawUtf8): RawUtf8;
begin
  result := '';
  try
    fTools.Execute(aTool, aArgs);
    Check(false, 'should raise');
  except
    on E: Exception do
      result := StringToUtf8(E.Message);
  end;
end;

procedure TTestTools.Files;
begin
  fTools.Execute('write_file', '{"path":"a/b.txt","content":"one\ntwo\nthree"}');
  fTools.Execute('write_file', '{"path":"c.txt","content":""}');
  CheckEqual(fTools.Execute('list_files', '{}'), 'a/b.txt (13 bytes)'#10'c.txt (0 bytes)'#10);
  CheckEqual(fTools.Execute('list_files', '{"folder":"a"}'), 'a/b.txt (13 bytes)'#10);
  CheckEqual(fTools.Execute('read_file', '{"path":"a/b.txt"}'), 'one'#10'two'#10'three');
  CheckEqual(fTools.Execute('read_file', '{"path":"a/b.txt","offset":2,"limit":1}'), 'two'#10);
  fTools.Execute('delete_file', '{"path":"c.txt"}');
  Check(not fTree.Exists('c.txt'));
  Check(Refused('delete_file', '{"path":"c.txt"}') <> '');
  Check(PosEx('no such file', Refused('read_file', '{"path":"nope"}')) > 0);
  Check(Refused('read_file', 'not json') <> '');
  Check(Refused('read_file', '[]') <> '');
  Check(Refused('read_file', '{}') <> '');
  Check(Refused('write_file', '{"path":"x"}') <> '', 'content is mandatory');
  Check(not fTree.Exists('x'));
  Check(Refused('nope', '{}') <> '');
  fTree.Write('bin', #0#1#2);
  Check(PosEx('binary', Refused('read_file', '{"path":"bin"}')) > 0);
end;

procedure TTestTools.Edit;
var
  s: RawByteString;
begin
  fTree.Write('a', 'x y x');
  Check(PosEx('2 times', Refused('edit_file',
    '{"path":"a","old_text":"x","new_text":"z"}')) > 0);
  Check(PosEx('not found', Refused('edit_file',
    '{"path":"a","old_text":"q","new_text":"z"}')) > 0);
  Check(Refused('edit_file', '{"path":"a","old_text":"","new_text":"z"}') <> '');
  fTools.Execute('edit_file', '{"path":"a","old_text":"y x","new_text":"Y"}');
  Check(fTree.Read('a', s));
  CheckEqual(s, 'x Y');
  fTree.Write('a', 'x y x');
  fTools.Execute('edit_file',
    '{"path":"a","old_text":"x","new_text":"xx","replace_all":true}');
  Check(fTree.Read('a', s));
  CheckEqual(s, 'xx y xx');
end;

procedure TTestTools.Search;
begin
  fTree.Write('a', 'hello'#13#10'world');
  fTree.Write('d/b', 'say hello');
  fTree.Write('bin', #0'hello');
  CheckEqual(fTools.Execute('search_files', '{"text":"hello"}'),
    'a:1: hello'#10'd/b:1: say hello'#10);
  CheckEqual(fTools.Execute('search_files', '{"text":"hello","folder":"d"}'),
    'd/b:1: say hello'#10);
  CheckEqual(fTools.Execute('search_files', '{"text":"none"}'), 'no match');
end;

procedure TTestTools.Confinement;
begin
  Refused('write_file', '{"path":"../x","content":"y"}');
  Refused('write_file', '{"path":"C:/x","content":"y"}');
  Refused('write_file', '{"path":"/etc/x","content":"y"}');
  Refused('read_file', '{"path":"../../secret"}');
  CheckEqual(fTree.Count, 0);
end;

procedure TTestTools.Rights;
var
  i: PtrInt;
begin
  CheckEqual(length(fTools.List), 6);
  fTools := TWorkspaceToolbox.Create(fTree, [wrRead]);
  CheckEqual(length(fTools.List), 3);
  for i := 0 to high(fTools.List) do
    Check(_Safe(_JsonFast(fTools.List[i].ParametersJson))^.U['type'] = 'object');
  Refused('write_file', '{"path":"x","content":"y"}');
  Refused('run_command', '{"command":"dir"}');
  CheckEqual(fTree.Count, 0);
end;

procedure TTestTools.Limits;
var
  box: TWorkspaceToolbox;
  s: RawUtf8;
begin
  box := TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite]);
  fTools := box;
  box.MaxTreeSize := 10;
  fTools.Execute('write_file', '{"path":"a","content":"12345678"}');
  Refused('write_file', '{"path":"b","content":"123"}');
  fTools.Execute('write_file', '{"path":"a","content":"1234567890"}');
  CheckEqual(fTree.TotalSize, 10);
  box.MaxResultSize := 5;
  s := fTools.Execute('read_file', '{"path":"a"}');
  Check(StartWithExact(s, '12345'#10'[truncated'), string(s));
end;

{ TTestSession }

const
  SCENARIO_TIMEOUT = 100;
  // how the session of a scenario ends
  SCENARIO_STOP: array[taCancel .. taDrain] of TAgentStop = (
    asCancelled,
    asTimeout,
    asBudget);
  WRITE_A = '{"path":"a","content":"1"}';
  WRITE_B = '{"path":"b","content":"2"}';
  TO_SUB = '{"agent":"sub","task":"t"}';

procedure TTestSession.MethodSetup;
begin
  fTree := TFileTree.Create;
  fScript := TScriptedClient.Create;
  fClient := fScript;
  fAgent := TAgent.Create('main', 'test-model', 'You are a test.',
    TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite]));
  fRunner := TAgentRunner.Create(fClient);
  fRunner.Prices.Add('test-*', 1, 10); // 0.001 + 0.001 USD per turn
  fRunner.RetryDelayMs := 1;
  fCancel := TCancelToken.Create;
  fDenied := '';
  fLog := '';
  fActAt := '';
  fAct := taNone;
end;

procedure TTestSession.MethodCleanUp;
begin
  fMeterKeep := nil;
  fMeter := nil;
  FreeAndNil(fRunner);
  FreeAndNil(fAgent);
  fClient := nil;
  fCancel := nil;
  FreeAndNil(fTree);
end;

function TTestSession.OnPermission(const aAgent, aTool, aArgs: RawUtf8;
  out aReason: RawUtf8): boolean;
begin
  Act(FormatUtf8('ask % %', [aAgent, aTool]));
  result := (aTool <> fDenied) and
            (FormatUtf8('%:%', [aAgent, aTool]) <> fDenied);
  if not result then
    aReason := 'not today';
end;

procedure TTestSession.OnEventAct(const aEvent: TAgentEvent);
begin
  if (aEvent.Kind = aeAnswer) and (aEvent.Agent = 'sub') and
     (fActAt = 'fail answer') then
    raise Exception.Create('observer failed');
  case aEvent.Kind of
    aeStart:
      Act(FormatUtf8('start %', [aEvent.Agent]));
    aeToolCall:
      Act(FormatUtf8('call % %', [aEvent.Agent, aEvent.Tool]));
    aeRetry:
      Act(FormatUtf8('retry %', [aEvent.Agent]));
  end;
end;

procedure TTestSession.Act(const aKey: RawUtf8);
begin
  Append(fLog, [aKey, ';']);
  if aKey <> fActAt then
    exit;
  case fAct of
    taCancel:
      fCancel.Cancel;
    taWait:
      SleepHiRes(SCENARIO_TIMEOUT + 80);
    taDrain:
      fMeter.Others := fMeter.Total;
  end;
end;

procedure TTestSession.Scenario(aAct: TTestAct; const aAt: RawUtf8;
  aSub: boolean);
begin
  MethodCleanUp;
  MethodSetup;
  fAct := aAct;
  fActAt := aAt;
  fRunner.OnEvent := OnEventAct;
  fRunner.OnPermission := OnPermission;
  fMeter := TFakeMeter.Create;
  fMeterKeep := fMeter;
  fMeter.Total := 1;
  if aAct = taWait then
    fAgent.Limits.TimeoutMs := SCENARIO_TIMEOUT;
  // the sub-agent has no limit of its own: the ones of its parent hold
  if aSub then
    fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x',
      TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite])));
end;

function TTestSession.RunScenario: TOrmAgentSession;
begin
  result := fRunner.Run(fAgent, 'work', fCancel, fMeterKeep);
end;

procedure TTestSession.OnEventCancel(const aEvent: TAgentEvent);
begin
  if aEvent.Kind = aeToolCall then
    fCancel.Cancel;
end;

procedure TTestSession.Conversation;
var
  s: TOrmAgentSession;
begin
  fScript.Call('write_file', '{"path":"a","content":"1"}');
  fScript.AndCall('write_file', '{"path":"b","content":"2"}');
  fScript.Say('done');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted);
    CheckEqual(s.Answer, 'done');
    CheckEqual(s.Turns, 2);
    CheckEqual(s.PromptTokens, 2000);
    CheckEqual(s.CompletionTokens, 200);
    CheckSame(s.Usd, 0.004);
    Check(s.Priced);
    CheckEqual(fTree.Count, 2);
    CheckEqual(length(s.Messages), 6); // system user assistant tool tool assistant
    Check(s.Messages[2].Role = lrAssistant);
    CheckEqual(s.Messages[4].ToolCallId, 'call_1_1');
    CheckEqual(length(fScript.Request(1).Messages), 5);
    CheckEqual(fScript.Request(0).Model, 'test-model');
    CheckEqual(length(fScript.Request(0).Tools), 6);
  finally
    s.Free;
  end;
end;

procedure TTestSession.ToolErrors;
var
  s: TOrmAgentSession;
begin
  fScript.Call('read_file', '{"path":"nope"}');
  fScript.Call('unknown', '{}');
  fScript.Say('ok');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted, 'the model can recover from any tool error');
    Check(StartWithExact(fScript.LastContent(1), 'Error: '));
    Check(StartWithExact(fScript.LastContent(2), 'Error: '));
  finally
    s.Free;
  end;
end;

procedure TTestSession.Truncated;
var
  s: TOrmAgentSession;
begin
  // a truncated tool call should never be executed
  fScript.Call('write_file', '{"path":"a","content":"1"}', lfrLength);
  fScript.Say('partial', lfrLength);
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asTruncated);
    CheckEqual(s.Answer, 'partial');
    CheckEqual(fTree.Count, 0);
    Check(PosEx('truncated', fScript.LastContent(1)) > 0);
  finally
    s.Free;
  end;
  MethodCleanUp;
  MethodSetup;
  fScript.Say('', lfrContentFilter);
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asFailed);
    Check(s.Error <> '');
  finally
    s.Free;
  end;
end;

procedure TTestSession.MaxTurns;
var
  s: TOrmAgentSession;
begin
  fScript.Call('list_files', '{}');
  fScript.Call('list_files', '{}');
  fAgent.Limits.MaxTurns := 2;
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asMaxTurns);
    CheckEqual(s.Turns, 2);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
end;

procedure TTestSession.Timeout;
var
  s: TOrmAgentSession;
begin
  fScript.Call('list_files', '{}');
  fScript.fSteps[0].DelayMs := 60;
  fAgent.Limits.TimeoutMs := 30;
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asTimeout);
    CheckEqual(fScript.Count, 1);
    Check(s.ElapsedMs >= 30);
  finally
    s.Free;
  end;
end;

procedure TFakeMeter.Spent(aUsd: double);
begin
  Mine := Mine + aUsd;
end;

function TFakeMeter.Left: double;
begin
  result := Total - Others - Mine;
end;
procedure TTestSession.SharedBudget;
var
  s: TOrmAgentSession;
  meter: TFakeMeter;
  keep: IAgentMeter;
begin
  // another one already spent 0.002 of the 0.005 which they share
  meter := TFakeMeter.Create;
  keep := meter;
  meter.Total := 0.005;
  meter.Others := 0.002;
  fScript.Call('list_files', '{}');
  fScript.Call('list_files', '{}');
  fScript.Call('list_files', '{}');
  fScript.Say('too expensive');
  s := fRunner.Run(fAgent, 'work', nil, keep);
  try
    Check(s.Stop = asBudget);
    CheckSame(s.Usd, 0.004);
    CheckSame(meter.Mine, 0.004, 1e-9, 'each answer was told');
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
end;

procedure TTestSession.SharedBudgetPrices;
var
  s: TOrmAgentSession;
  meter: TFakeMeter;
  keep: IAgentMeter;

  procedure Refused(const aWhy: string);
  begin
    try
      fRunner.Run(fAgent, 'work', nil, keep).Free;
      Check(false, aWhy);
    except
      on E: Exception do
        Check(E.ClassType = EAgent, aWhy);
    end;
    CheckEqual(fScript.Count, 0, 'nobody was asked');
  end;

begin
  // the agent has no MaxUsd of its own: the budget is the one it shares
  meter := TFakeMeter.Create;
  keep := meter;
  meter.Total := 1;
  // a model with no price is not asked
  fAgent.Model := 'unknown-model';
  Refused('no price');
  // nor an agent which may delegate to one
  fAgent.Model := 'test-model';
  fAgent.AddSubAgent(TAgent.Create('sub', 'unknown-small', 'x', nil));
  Refused('no price for a sub-agent');
  // an answer which does not say its tokens is not free of charge, also
  // when it is the last one
  MethodCleanUp;
  MethodSetup;
  fScript.Say('how much was it?');
  fScript.NoUsage;
  s := fRunner.Run(fAgent, 'work', nil, keep);
  try
    Check(s.Stop = asFailed);
    Check(not s.Priced);
    Check(PosEx('budget', s.Error) > 0, string(s.Error));
    CheckEqual(fScript.Count, 1);
  finally
    s.Free;
  end;
  // nor the one of the last agent: who delegated to it stops too
  MethodCleanUp;
  MethodSetup;
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fScript.Call('delegate', '{"agent":"sub","task":"t"}');
  fScript.Say('from sub');
  fScript.NoUsage;
  fScript.Say('never reached');
  s := fRunner.Run(fAgent, 'work', nil, keep);
  try
    Check(s.Stop = asFailed);
    Check(not s.Priced);
    Check(PosEx('budget', s.Error) > 0, string(s.Error));
    CheckEqual(length(s.Children), 1);
    if length(s.Children) = 1 then
      Check(s.Children[0].Stop = asFailed);
    CheckEqual(fScript.Count, 2, 'nothing more is spent');
    CheckSame(meter.Mine, 0.002, 1e-9, 'what was known was told');
  finally
    s.Free;
  end;
  // a meter with no limit asks for nothing
  MethodCleanUp;
  MethodSetup;
  meter.Total := 1e300;
  meter.Mine := 0;
  fAgent.Model := 'unknown-model';
  fScript.Say('ok');
  fScript.NoUsage;
  s := fRunner.Run(fAgent, 'work', nil, keep);
  try
    Check(s.Stop = asCompleted);
    Check(not s.Priced);
  finally
    s.Free;
  end;
end;

procedure TTestSession.Budget;
var
  s: TOrmAgentSession;
begin
  fScript.Call('list_files', '{}');
  fScript.Call('list_files', '{}');
  fScript.Say('too expensive');
  fAgent.Limits.MaxUsd := 0.003;
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asBudget);
    CheckSame(s.Usd, 0.004);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
  // a budget can not be enforced without any price
  fAgent.Model := 'unknown-model';
  try
    fRunner.Run(fAgent, 'work').Free;
    Check(false, 'should raise');
  except
    on E: Exception do
      Check(E.ClassType = EAgent);
  end;
  CheckEqual(fScript.Count, 2);
  // unknown prices are reported as such, not as free of charge
  fAgent.Limits.MaxUsd := 0;
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted);
    Check(not s.Priced);
  finally
    s.Free;
  end;
end;

procedure TTestSession.Cancellation;
var
  s: TOrmAgentSession;
begin
  fScript.Call('write_file', '{"path":"a","content":"1"}');
  fScript.AndCall('write_file', '{"path":"b","content":"2"}');
  fRunner.OnEvent := OnEventCancel; // cancel as the first tool is announced
  s := fRunner.Run(fAgent, 'work', fCancel);
  try
    Check(s.Stop = asCancelled);
    CheckEqual(fScript.Count, 1);
    CheckEqual(fTree.Count, 0, 'no tool is executed once cancelled');
    CheckEqual(length(s.Messages), 5, 'each tool call has its result');
  finally
    s.Free;
  end;
  s := fRunner.Run(fAgent, 'work', fCancel);
  try
    Check(s.Stop = asCancelled);
    CheckEqual(fScript.Count, 1);
  finally
    s.Free;
  end;
end;

procedure TTestSession.Permissions;
var
  s: TOrmAgentSession;
begin
  fRunner.OnPermission := OnPermission;
  fDenied := 'write_file';
  fScript.Call('write_file', '{"path":"a","content":"1"}');
  fScript.Call('list_files', '{}');
  fScript.Say('ok');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fTree.Count, 0);
    Check(PosEx('not today', fScript.LastContent(1)) > 0);
    CheckEqual(fScript.LastContent(2), 'no file');
  finally
    s.Free;
  end;
end;

procedure TTestSession.Retries;
var
  s: TOrmAgentSession;
begin
  fScript.Fail('ChatComplete: HTTP 429 - slow down');
  fScript.Fail('ChatComplete: HTTP 503 - later');
  fScript.Say('ok');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted);
    CheckEqual(s.Turns, 1);
    CheckEqual(fScript.Count, 3);
  finally
    s.Free;
  end;
  MethodCleanUp;
  MethodSetup;
  fScript.Fail('ChatComplete: HTTP 401 - who are you?');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asFailed, 'no retry on a definitive error');
    Check(PosEx('401', s.Error) > 0);
    CheckEqual(fScript.Count, 1);
  finally
    s.Free;
  end;
  MethodCleanUp;
  MethodSetup;
  fRunner.MaxRetries := 1;
  fScript.Fail('ChatComplete: HTTP 500 - oops');
  fScript.Fail('ChatComplete: HTTP 500 - oops');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asFailed);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
end;

procedure TTestSession.SubAgents;
var
  s: TOrmAgentSession;
  sub: TAgent;
begin
  sub := TAgent.Create('reader', 'test-small', 'You only read.',
    TWorkspaceToolbox.Create(fTree, [wrRead]));
  sub.Description := 'reads files';
  fAgent.AddSubAgent(sub);
  fTree.Write('a', 'secret');
  fScript.Call('delegate', '{"agent":"reader","task":"read a"}');
  fScript.Call('read_file', '{"path":"a"}'); // sub-agent
  fScript.Say('it is secret');               // sub-agent
  fScript.Call('delegate', '{"agent":"nobody","task":"x"}');
  fScript.Say('done');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Request(1).Model, 'test-small');
    CheckEqual(fScript.LastContent(1), 'read a');
    CheckEqual(length(fScript.Request(1).Messages), 2, 'isolated context');
    CheckEqual(length(fScript.Request(1).Tools), 3, 'no nested delegate');
    CheckEqual(length(fScript.Request(0).Tools), 7);
    CheckEqual(fScript.LastContent(3), 'it is secret');
    Check(StartWithExact(fScript.LastContent(4), 'Error: '));
    CheckEqual(length(s.Children), 1);
    CheckEqual(s.Children[0].Agent, 'reader');
    CheckEqual(s.Children[0].Turns, 2);
    CheckEqual(s.Turns, 3);
    CheckSame(s.Children[0].Usd, 0.004);
    CheckSame(s.Usd, 0.010, DOUBLE_SAME, 'includes the sub-agents');
  finally
    s.Free;
  end;
end;

procedure TTestSession.SubAgentsShareLimits;
var
  s: TOrmAgentSession;
begin
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fAgent.Limits.MaxUsd := 0.003;
  fScript.Call('delegate', '{"agent":"sub","task":"t"}'); // 0.002
  fScript.Call('nothing', '{}');                          // 0.004 in sub
  fScript.Say('never reached');
  s := fRunner.Run(fAgent, 'work');
  try
    Check(s.Stop = asBudget);
    CheckEqual(length(s.Children), 1);
    Check(s.Children[0].Stop = asBudget);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
end;

procedure TTestSession.LimitsInCallbacks;
var
  s: TOrmAgentSession;
  act: TTestAct;
  asked: boolean;
begin
  // a session which ends while a tool is announced, or while someone is
  // asked to approve it, does not execute this tool
  for act := taCancel to taDrain do
    for asked := false to true do
    begin
      if asked then
        Scenario(act, 'ask main write_file', false)
      else
        Scenario(act, 'call main write_file', false);
      fScript.Call('write_file', WRITE_A);
      fScript.AndCall('write_file', WRITE_B);
      fScript.Say('never reached');
      s := RunScenario;
      try
        Check(s.Stop = SCENARIO_STOP[act]);
        CheckEqual(fTree.Count, 0, 'nothing was written');
        CheckEqual(fScript.Count, 1);
        if asked then
          CheckEqual(fLog, 'start main;call main write_file;' +
            'ask main write_file;')
        else
          CheckEqual(fLog, 'start main;call main write_file;',
            'nobody is asked any more');
        CheckEqual(length(s.Messages), 5, 'each tool call has its result');
        if length(s.Messages) = 5 then
        begin
          CheckEqual(s.Messages[3].Content, 'Error: not executed');
          CheckEqual(s.Messages[4].Content, 'Error: not executed');
        end;
      finally
        s.Free;
      end;
    end;
  // an approval which changes nothing lets the tool run
  Scenario(taNone, '', false);
  fScript.Call('write_file', WRITE_A);
  fScript.Say('done');
  s := RunScenario;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fTree.Count, 1);
  finally
    s.Free;
  end;
end;

procedure TTestSession.LimitsDuringRetry;
var
  s: TOrmAgentSession;
  act: TTestAct;
begin
  // no request is sent again once the session ended, even with no delay
  for act := taCancel to taDrain do
  begin
    Scenario(act, 'retry main', false);
    fRunner.RetryDelayMs := 0;
    fScript.Fail('ChatComplete: HTTP 429 - slow down');
    fScript.Say('never reached');
    s := RunScenario;
    try
      Check(s.Stop = SCENARIO_STOP[act]);
      CheckEqual(fScript.Count, 1);
      CheckEqual(s.Turns, 0);
    finally
      s.Free;
    end;
  end;
end;

procedure TTestSession.DelegateInCallbacks;
var
  s: TOrmAgentSession;
  act: TTestAct;
  asked: boolean;
begin
  for act := taCancel to taDrain do
  begin
    // no sub-agent starts once its parent ended, also when it ended while
    // the delegation was announced or approved
    for asked := false to true do
    begin
      if asked then
        Scenario(act, 'ask main delegate', true)
      else
        Scenario(act, 'call main delegate', true);
      fScript.Call('delegate', TO_SUB);
      fScript.Say('never reached');
      s := RunScenario;
      try
        Check(s.Stop = SCENARIO_STOP[act]);
        CheckEqual(fScript.Count, 1, 'the sub-agent asked nothing');
        CheckEqual(length(s.Children), 0);
        CheckEqual(PosEx('start sub', fLog), 0, string(fLog));
        Check((PosEx('ask main delegate', fLog) > 0) = asked, string(fLog));
        CheckEqual(length(s.Messages), 4);
      finally
        s.Free;
      end;
    end;
    // the token, the time and the budget of the parent are the ones of its
    // sub-agent: its tool is not executed either
    for asked := false to true do
    begin
      if asked then
        Scenario(act, 'ask sub write_file', true)
      else
        Scenario(act, 'call sub write_file', true);
      fScript.Call('delegate', TO_SUB);
      fScript.Call('write_file', WRITE_A); // sub-agent
      fScript.Say('never reached');
      s := RunScenario;
      try
        Check(s.Stop = SCENARIO_STOP[act]);
        CheckEqual(fScript.Count, 2);
        CheckEqual(fTree.Count, 0, 'nothing was written');
        CheckEqual(length(s.Children), 1);
        if length(s.Children) = 1 then
        begin
          Check(s.Children[0].Stop = SCENARIO_STOP[act]);
          CheckEqual(s.Children[0].Turns, 1);
        end;
        Check((PosEx('ask sub write_file', fLog) > 0) = asked, string(fLog));
      finally
        s.Free;
      end;
    end;
  end;
end;

procedure TTestSession.DelegateBudget;
var
  s: TOrmAgentSession;
  shared: boolean;
begin
  // a sub-agent may only spend what remains to its parent, of its own
  // budget or of the one it shares, whatever its own limit is
  for shared := false to true do
  begin
    Scenario(taNone, '', true);
    fAgent.SubAgent('sub').Limits.MaxUsd := 1;
    if shared then
      fMeter.Total := 0.005
    else
      fAgent.Limits.MaxUsd := 0.005;
    fScript.Call('delegate', TO_SUB);    // 0.002
    fScript.Call('list_files', '{}');    // 0.004, in sub
    fScript.Call('write_file', WRITE_A); // 0.006, in sub
    fScript.Say('never reached');
    s := RunScenario;
    try
      Check(s.Stop = asBudget);
      CheckEqual(fScript.Count, 3);
      CheckEqual(fTree.Count, 0, 'nothing is executed over the budget');
      CheckEqual(length(s.Children), 1);
      if length(s.Children) = 1 then
      begin
        Check(s.Children[0].Stop = asBudget);
        CheckEqual(s.Children[0].Turns, 2);
        CheckSame(s.Children[0].Usd, 0.004);
      end;
      CheckSame(s.Usd, 0.006);
      CheckSame(fMeter.Mine, 0.006, 1e-9, 'each answer was told once');
    finally
      s.Free;
    end;
  end;
  // nothing is left to delegate with
  Scenario(taNone, '', true);
  fMeter.Total := 0.0015;
  fScript.Call('delegate', TO_SUB);
  fScript.Say('never reached');
  s := RunScenario;
  try
    Check(s.Stop = asBudget);
    CheckEqual(fScript.Count, 1);
    CheckEqual(length(s.Children), 0);
    CheckEqual(fLog, 'start main;');
  finally
    s.Free;
  end;
end;

procedure TTestSession.DelegateAtLimit;
var
  s: TOrmAgentSession;
  scenarioIndex: integer;
begin
  for scenarioIndex := 0 to 2 do
  begin
    Scenario(taNone, '', true);
    if scenarioIndex = 1 then
      fActAt := 'fail answer';
    if scenarioIndex = 2 then
    begin
      fRunner.Prices.Add('special', 0.01, 0);
      fAgent.Limits.MaxUsd := 0.00201;
    end
    else
    begin
      fRunner.Prices.Add('special', 14, 10);
      fAgent.Limits.MaxUsd := 0.017;
    end;
    fAgent.SubAgent('sub').Model := 'special';
    fScript.Call('delegate', TO_SUB); // 0.002
    fScript.Call('write_file', WRITE_A); // all that remains
    fScript.Say('never reached');
    s := fRunner.Run(fAgent, 'work');
    try
      Check(s.Stop = asBudget);
      CheckSame(s.Usd, fAgent.Limits.MaxUsd);
      CheckEqual(fScript.Count, 2);
      CheckEqual(length(s.Children), 1);
      Check(not fTree.Exists('a'));
    finally
      s.Free;
    end;
  end;
end;

type
  TCancelOnList = class(TInterfacedObject, ILlmToolbox)
    Cancel: ICancelToken;
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;

function TCancelOnList.List: TLlmToolDynArray;
begin
  Cancel.Cancel;
  result := nil;
end;

function TCancelOnList.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
begin
  result := '';
end;

procedure TTestSession.CancelDuringList;
var
  tools: TCancelOnList;
  s: TOrmAgentSession;
begin
  tools := TCancelOnList.Create;
  tools.Cancel := fCancel;
  FreeAndNil(fAgent);
  fAgent := TAgent.Create('main', 'test-model', 'x', tools);
  fScript.Say('never reached');
  s := fRunner.Run(fAgent, 'work', fCancel);
  try
    Check(s.Stop = asCancelled);
    CheckEqual(fScript.Count, 0);
  finally
    s.Free;
  end;
end;

procedure TTestSession.DelegatePermissions;
var
  s: TOrmAgentSession;
begin
  // each tool is asked for the agent which calls it
  Scenario(taNone, '', true);
  fDenied := 'sub:write_file';
  fScript.Call('write_file', WRITE_A);
  fScript.Call('delegate', TO_SUB);
  fScript.Call('write_file', WRITE_B); // sub-agent
  fScript.Say('could not');            // sub-agent
  fScript.Say('done');
  s := RunScenario;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 5);
    Check(fTree.Exists('a'));
    Check(not fTree.Exists('b'), 'refused to the sub-agent only');
    Check(PosEx('not today', fScript.LastContent(3)) > 0);
    CheckEqual(fScript.LastContent(4), 'could not');
    CheckEqual(fLog, 'start main;call main write_file;ask main write_file;' +
      'call main delegate;ask main delegate;start sub;call sub write_file;' +
      'ask sub write_file;');
  finally
    s.Free;
  end;
  // a delegation which is refused starts no sub-agent
  Scenario(taNone, '', true);
  fDenied := 'delegate';
  fScript.Call('delegate', TO_SUB);
  fScript.Say('done');
  s := RunScenario;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 2);
    CheckEqual(length(s.Children), 0);
    Check(PosEx('not today', fScript.LastContent(1)) > 0);
    CheckEqual(PosEx('start sub', fLog), 0, string(fLog));
  finally
    s.Free;
  end;
end;

procedure TTestSession.Persistence;
var
  db: THarnessDatabase;
  s, r: TOrmAgentSession;
  id: TID;
  sub: TIDDynArray;
begin
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fScript.Call('delegate', '{"agent":"sub","task":"t"}');
  fScript.Say('from sub');
  fScript.Say('done');
  db := THarnessDatabase.Create('');
  s := fRunner.Run(fAgent, 'work');
  try
    s.TreeAfter := db.Trees.SaveTree(fTree);
    id := db.Sessions.Save(s);
    Check(id <> 0);
    r := db.Sessions.Load(id);
    Check(r <> nil);
    if r <> nil then
    try
      CheckEqual(r.Agent, 'main');
      CheckEqual(r.Answer, 'done');
      Check(r.Stop = asCompleted);
      CheckSame(r.Usd, s.Usd);
      CheckEqual(r.TreeAfter, s.TreeAfter);
      CheckEqual(_Safe(r.Transcript)^.Count, 5);
      CheckEqual(_Safe(_Safe(r.Transcript)^.Values[1])^.U['content'], 'work');
      Check(r.StartedAt > 0);
    finally
      r.Free;
    end;
    sub := db.Sessions.ChildrenOf(id);
    CheckEqual(length(sub), 1);
    r := db.Sessions.Load(sub[0]);
    try
      CheckEqual(r.Answer, 'from sub');
      CheckEqual(r.ParentSession, id);
    finally
      r.Free;
    end;
    Check(db.Sessions.Load(12345) = nil);
  finally
    s.Free;
    db.Free;
  end;
end;

{ TTestProcess }

const
  {$ifdef OSWINDOWS}
  CMD_ENV = 'set';
  CMD_WAIT = 'ping -n 30 127.0.0.1';
  CMD_FLOOD = 'for /L %i in (1,1,20000) do @echo 0123456789';
  CMD_TOUCH = 'type in.txt> out.txt& del in.txt& echo said& exit 3';
  {$else}
  CMD_ENV = 'env';
  CMD_WAIT = 'sleep 30';
  CMD_FLOOD = 'yes 0123456789 | head -n 20000';
  CMD_TOUCH = 'cat in.txt> out.txt; rm in.txt; echo said; exit 3';
  {$endif OSWINDOWS}

procedure TTestProcess.RunAndHarvest;
var
  t: TFileTree;
  r: TProcessResult;
  run: IProcessRunner;
  s: RawByteString;
begin
  run := TProcessRunner.Create;
  t := TFileTree.Create;
  try
    t.Write('in.txt', 'content');
    r := run.Run(CMD_TOUCH, t, 10000, nil);
    Check(r.State = psExited);
    CheckEqual(r.ExitCode, 3);
    CheckEqual(TrimU(r.Output), 'said');
    CheckEqual(RawUtf8ArrayToCsv(t.Paths), 'out.txt');
    Check(t.Read('out.txt', s));
    CheckEqual(TrimU(s), 'content');
  finally
    t.Free;
  end;
end;

procedure TTestProcess.Environment;
var
  t: TFileTree;
  r: TProcessResult;
  run: IProcessRunner;
  home: RawUtf8;
begin
  // secrets of the host, e.g. API keys, are not visible from the sub-process
  run := TProcessRunner.Create;
  t := TFileTree.Create;
  try
    r := run.Run(CMD_ENV, t, 10000, nil);
    Check(r.State = psExited);
    Check(PosEx('PATH=', UpperCaseU(r.Output)) > 0);
    {$ifdef OSWINDOWS}
    Check(GetEnvironmentVariable('APPDATA') <> '');
    CheckEqual(PosEx('APPDATA=', UpperCaseU(r.Output)), 0);
    home := 'USERPROFILE=' + StringToUtf8(GetEnvironmentVariable('USERPROFILE'));
    {$else}
    home := 'HOME=' + StringToUtf8(GetEnvironmentVariable('HOME'));
    {$endif OSWINDOWS}
    r.Output := StringReplaceAll(r.Output, #13, '');
    Check(PosEx(home + #10, r.Output) = 0, 'has its own home');
  finally
    t.Free;
  end;
end;

procedure TTestProcess.TimeoutKills;
var
  t: TFileTree;
  r: TProcessResult;
  run: IProcessRunner;
  start: Int64;
begin
  run := TProcessRunner.Create;
  t := TFileTree.Create;
  try
    start := GetTickCount64;
    r := run.Run(CMD_WAIT, t, 200, nil);
    Check(r.State = psTimeout);
    Check(GetTickCount64 - start < 5000);
  finally
    t.Free;
  end;
end;

procedure TTestProcess.Cancel;
var
  t: TFileTree;
  r: TProcessResult;
  run: IProcessRunner;
  token: ICancelToken;
begin
  run := TProcessRunner.Create;
  token := TCancelToken.Create;
  token.Cancel;
  t := TFileTree.Create;
  try
    r := run.Run(CMD_WAIT, t, 20000, token);
    Check(r.State = psCancelled);
  finally
    t.Free;
  end;
end;

procedure TTestProcess.OutputIsBounded;
var
  t: TFileTree;
  r: TProcessResult;
  p: TProcessRunner;
  run: IProcessRunner;
begin
  p := TProcessRunner.Create;
  run := p;
  p.MaxOutput := 1000;
  t := TFileTree.Create;
  try
    r := run.Run(CMD_FLOOD, t, 30000, nil);
    Check(r.State = psExited);
    CheckEqual(length(r.Output), 1000);
    Check(r.Truncated);
  finally
    t.Free;
  end;
end;

procedure TTestProcess.AsTool;
var
  t: TFileTree;
  box: ILlmToolbox;
  s: RawUtf8;
begin
  t := TFileTree.Create;
  try
    box := TWorkspaceToolbox.Create(t, [wrRead, wrRun], TProcessRunner.Create);
    CheckEqual(length(box.List), 4);
    s := box.Execute('run_command', '{"command":"echo hi> f.txt&echo there"}');
    Check(StartWithExact(s, 'exit code 0'#10), string(s));
    Check(PosEx('there', s) > 0);
    Check(t.Exists('f.txt'));
    box := nil;
  finally
    t.Free;
  end;
end;

end.
