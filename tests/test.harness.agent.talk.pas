/// regression tests for the conversations of an agent, turn after turn
unit test.harness.agent.talk;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.test,
  mormot.ai.llm.types,
  mormot.ai.llm,
  harness.dom.tree,
  harness.dom.agent,
  harness.app.tools,
  harness.app.session,
  test.harness.agent;

type
  TTestSessionTalk = class(TSynTestCase)
  protected
    fTree: TFileTree;
    fScript: TScriptedClient;
    fClient: ILlmClient;
    fAgent: TAgent;
    fRunner: TAgentRunner;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
  published
    procedure Continued;
    procedure ContinuedBudget;
    procedure Streamed;
    procedure CancelledRequest;
  end;


implementation

type
  /// answers only once its request is cancelled
  TPatientClient = class(TScriptedClient, ILlmClient)
  public
    Token: ICancelToken;
    Known: boolean;
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
  end;


procedure TTestSessionTalk.MethodSetup;
begin
  fTree := TFileTree.Create;
  fScript := TScriptedClient.Create;
  fClient := fScript;
  fAgent := TAgent.Create('main', 'test-model', 'You are a test.',
    TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite]));
  fRunner := TAgentRunner.Create(fClient);
  fRunner.Prices.Add('test-*', 1, 10); // 0.001 + 0.001 USD per turn
  fRunner.RetryDelayMs := 1;
end;

procedure TTestSessionTalk.MethodCleanUp;
begin
  FreeAndNil(fRunner);
  FreeAndNil(fAgent);
  fClient := nil;
  FreeAndNil(fTree);
end;

procedure TTestSessionTalk.Continued;
var
  s1, s2: TOrmAgentSession;
begin
  fScript.Say('one');
  fScript.Say('two');
  s1 := fRunner.Run(fAgent, 'first');
  try
    s2 := fRunner.Continue(fAgent, s1.Messages, 'second');
    try
      CheckEqual(s2.Answer, 'two');
      CheckEqual(s2.Turns, 1);
      CheckEqual(s2.Prompt, 'second');
      CheckEqual(length(s2.Messages), 5); // one system prompt only
      with fScript.Request(1) do
      begin
        CheckEqual(length(Messages), 4);
        Check(Messages[0].Role = lrSystem);
        CheckEqual(Messages[1].Content, 'first');
        CheckEqual(Messages[2].Content, 'one');
        CheckEqual(Messages[3].Content, 'second');
      end;
    finally
      s2.Free;
    end;
  finally
    s1.Free;
  end;
end;

procedure TTestSessionTalk.ContinuedBudget;
var
  s1, s2: TOrmAgentSession;
  meter: TFakeMeter;
  keep: IAgentMeter;
begin
  // the next turn of a conversation shares a budget as its first one does
  meter := TFakeMeter.Create;
  keep := meter;
  meter.Total := 1;
  fScript.Say('one');
  fScript.Say('two');
  fScript.NoUsage;
  s1 := fRunner.Run(fAgent, 'first', nil, keep);
  try
    Check(s1.Stop = asCompleted);
    // an answer which does not say its tokens
    s2 := fRunner.Continue(fAgent, s1.Messages, 'second', nil, keep);
    try
      Check(s2.Stop = asFailed);
      Check(not s2.Priced);
      Check(PosEx('budget', s2.Error) > 0, string(s2.Error));
    finally
      s2.Free;
    end;
    CheckEqual(fScript.Count, 2);
    CheckSame(meter.Mine, 0.002, 1e-9);
    // a model with no price is not asked
    fAgent.Model := 'unknown-model';
    try
      fRunner.Continue(fAgent, s1.Messages, 'third', nil, keep).Free;
      Check(false, 'no price');
    except
      on E: Exception do
        Check(E.ClassType = EAgent);
    end;
    CheckEqual(fScript.Count, 2, 'nobody was asked');
    // unless nothing limits what all may spend
    meter.Total := 1e300;
    fScript.Say('three');
    s2 := fRunner.Continue(fAgent, s1.Messages, 'third', nil, keep);
    try
      Check(s2.Stop = asCompleted);
      Check(not s2.Priced);
    finally
      s2.Free;
    end;
  finally
    s1.Free;
  end;
end;

procedure TTestSessionTalk.Streamed;
var
  s: TOrmAgentSession;
begin
  fRunner.Streaming := true;
  fScript.Call('write_file', '{"path":"a","content":"1"}');
  fScript.AndCall('write_file', '{"path":"b","content":"2"}');
  fScript.Fail('ChatStream: HTTP 503 - later');
  fScript.Say('it is done');
  s := fRunner.Run(fAgent, 'work');
  try
    // the same as when each answer comes at once
    Check(s.Stop = asCompleted, s.Error);
    CheckEqual(s.Answer, 'it is done');
    CheckEqual(s.Turns, 2);
    CheckEqual(s.PromptTokens, 2000);
    CheckSame(s.Usd, 0.004);
    CheckEqual(fTree.Count, 2);
    CheckEqual(length(s.Messages), 6);
    CheckEqual(s.Messages[2].ToolCalls[1].ArgumentsJson,
      '{"path":"b","content":"2"}');
    CheckEqual(s.Messages[4].ToolCallId, 'call_1_1');
  finally
    s.Free;
  end;
end;

function TPatientClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
begin
  Token.Cancel; // the user stops it now
  Known := (aRequest.Cancel <> nil) and
           aRequest.Cancel.Cancelled;
  ELlmClient.RaiseKind(lekCancelled, 0, '', false, 'cancelled', []);
end;

procedure TTestSessionTalk.CancelledRequest;
var
  s: TOrmAgentSession;
  patient: TPatientClient;
  keep: ILlmClient;
begin
  patient := TPatientClient.Create;
  keep := patient;
  patient.Token := TAgentCancel.Create;
  fAgent.Client := keep;
  s := fRunner.Run(fAgent, 'work', patient.Token);
  try
    Check(patient.Known, 'the request itself is told');
    Check(s.Stop = asCancelled);
  finally
    s.Free;
    fAgent.Client := nil;
  end;
end;

end.
