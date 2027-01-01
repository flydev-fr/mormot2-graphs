/// regression tests for the structured answer of an agent
// - i.e. TAgentRunner.RunStructured and what TAgentStage gives of it
unit test.harness.agent.finalize;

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
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.agent.output,
  harness.dom.flow,
  harness.app.tools,
  harness.app.agent.validation,
  harness.app.session,
  harness.app.flow,
  harness.app.stage,
  harness.infra.store.orm,
  test.harness.agent;

type
  TTestAgentFinalize = class(TSynTestCase)
  protected
    fTree: TFileTree;
    fScript: TScriptedClient;
    fClient: ILlmClient;
    fAgent: TAgent;
    fRunner: TAgentRunner;
    fCancel: ICancelToken;
    // the answer whose notification cancels the session
    fCancelAt: RawUtf8;
    fPolicy: TAgentOutputPolicy;
    fOut: TAgentOutputResult;
    // what a step of a flow runs
    fStage: TAgentStage;
    fDef: TAgentStageDef;
    fFiles: RawUtf8;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure Again;
    procedure OnEvent(const aEvent: TAgentEvent);
    procedure OnAgent(aContext: TFlowContext);
    function Go(const aMeter: IAgentMeter = nil): TOrmAgentSession;
  published
    procedure Finalizes;
    procedure Repairs;
    procedure RepairLimit;
    procedure ToolCallsRefused;
    procedure TurnsAndAnswers;
    procedure Cost;
    procedure Cancellation;
    procedure Disabled;
    procedure SubAgents;
    procedure Stage;
  end;

implementation

const
  SCHEMA = '{"type":"object","properties":{"total":{"type":"number"},' +
    '"name":{"type":"string"}},"required":["total"],' +
    '"additionalProperties":false}';
  RULES = '[{"path":"total","op":"gte","value":0}]';
  WRITE_A = '{"path":"a","content":"1"}';


{ TTestAgentFinalize }

procedure TTestAgentFinalize.MethodSetup;
begin
  fTree := TFileTree.Create;
  fScript := TScriptedClient.Create;
  fClient := fScript;
  fAgent := TAgent.Create('main', 'test-model', 'You are a test.',
    TWorkspaceToolbox.Create(fTree, [wrRead, wrWrite]));
  fRunner := TAgentRunner.Create(fClient);
  fRunner.Prices.Add('test-*', 1, 10); // 0.001 + 0.001 USD per turn
  fRunner.RetryDelayMs := 1;
  fRunner.OnEvent := OnEvent;
  fCancel := TCancelToken.Create;
  fCancelAt := '';
  fPolicy.Schema := SCHEMA;
  fPolicy.Rules := RULES;
  fPolicy.MaxRepairs := 0;
end;

procedure TTestAgentFinalize.MethodCleanUp;
begin
  FreeAndNil(fRunner);
  FreeAndNil(fAgent);
  fClient := nil;
  fCancel := nil;
  FreeAndNil(fTree);
end;

procedure TTestAgentFinalize.Again;
begin
  MethodCleanUp;
  MethodSetup;
end;

procedure TTestAgentFinalize.OnEvent(const aEvent: TAgentEvent);
begin
  if (aEvent.Kind = aeAnswer) and
     (fCancelAt <> '') and
     (aEvent.Text = fCancelAt) then
    fCancel.Cancel;
end;

procedure TTestAgentFinalize.OnAgent(aContext: TFlowContext);
begin
  fStage.Execute(aContext, fDef, 'work', fFiles);
end;

function TTestAgentFinalize.Go(const aMeter: IAgentMeter): TOrmAgentSession;
begin
  result := fRunner.RunStructured(fAgent, 'work', fPolicy, fOut, fCancel,
    aMeter);
end;

procedure TTestAgentFinalize.Finalizes;
var
  s: TOrmAgentSession;
  last: TLlmChatRequest;
  i: PtrInt;
begin
  fScript.Call('write_file', WRITE_A);
  fScript.Say('done');
  fScript.Say('{"total":3,"name":"x"}');
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    CheckEqual(s.Answer, 'done', 'the answer of the work is kept');
    CheckEqual(s.Turns, 3, 'the last request is a turn as any other');
    CheckEqual(s.PromptTokens, 3000);
    CheckEqual(s.CompletionTokens, 300);
    CheckSame(s.Usd, 0.006);
    Check(s.Priced);
    CheckEqual(fOut.Repairs, 0);
    CheckEqual(_Safe(fOut.Value)^.I['total'], 3);
    CheckEqual(_Safe(fOut.Value)^.U['name'], 'x');
    CheckEqual(fTree.Count, 1, 'the work was done once');
    CheckEqual(fScript.Count, 3);
    CheckEqual(length(fScript.Request(0).Tools), 6);
    // what is asked last: the model, what was said, and no tool at all
    last := fScript.Request(2);
    CheckEqual(last.Model, 'test-model');
    CheckEqual(length(last.Tools), 0, 'no tool');
    CheckEqual(length(last.Messages), 6);
    for i := 0 to high(last.Messages) do
    begin
      Check(last.Messages[i].Role <> lrTool);
      Check(last.Messages[i].ToolCalls = nil);
    end;
    CheckEqual(last.Messages[0].Content, 'You are a test.');
    CheckEqual(last.Messages[1].Content, 'work');
    Check(last.Messages[2].Role = lrAssistant);
    Check(last.Messages[3].Role = lrUser);
    Check(PosEx('write_file', last.Messages[3].Content) > 0);
    CheckEqual(last.Messages[4].Content, 'done');
    Check(last.Messages[5].Role = lrUser);
    CheckEqual(last.Messages[5].Content, AgentOutputPrompt(fPolicy));
    // the record has everything: system user assistant tool assistant, then
    // what was asked last and its answer
    CheckEqual(length(s.Messages), 7);
    Check(s.Messages[5].Role = lrUser);
    CheckEqual(s.Messages[6].Content, '{"total":3,"name":"x"}');
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.Repairs;
var
  s: TOrmAgentSession;
  why: RawUtf8;
  v: variant;
begin
  fPolicy.MaxRepairs := 2;
  fScript.Say('done');
  fScript.Say('not json');
  fScript.Say('{"total":-1}');
  fScript.Say('{"total":2}');
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    CheckEqual(s.Answer, 'done');
    CheckEqual(fOut.Repairs, 2);
    CheckEqual(_Safe(fOut.Value)^.I['total'], 2);
    CheckEqual(s.Turns, 4);
    CheckSame(s.Usd, 0.008);
    CheckEqual(fScript.Count, 4);
    // each repair is told why, with what was answered before it
    why := CheckAgentOutput(fPolicy, 'not json', v);
    Check(why <> '');
    Check(PosEx(why, fScript.LastContent(2)) > 0, 'reason of the schema');
    // system user assistant, then what was asked, answered, and why not
    CheckEqual(length(fScript.Request(2).Messages), 6);
    CheckEqual(fScript.Request(2).Messages[4].Content, 'not json');
    why := CheckAgentOutput(fPolicy, '{"total":-1}', v);
    Check(why <> '');
    Check(PosEx(why, fScript.LastContent(3)) > 0, 'reason of the rule');
    CheckEqual(length(fScript.Request(3).Messages), 8);
    CheckEqual(length(fScript.Request(3).Tools), 0);
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.RepairLimit;
var
  s: TOrmAgentSession;
begin
  // none: one request, and no other
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(s.Error <> '');
    CheckEqual(s.Answer, 'done', 'the answer is kept when it has no value');
    CheckEqual(fScript.Count, 2);
    CheckSame(s.Usd, 0.004, 1e-9, 'what failed was paid');
    Check(VarIsEmptyOrNull(fOut.Value));
    CheckEqual(fOut.Repairs, 0);
  finally
    s.Free;
  end;
  // one: two requests
  Again;
  fPolicy.MaxRepairs := 1;
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":"one"}');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(s.Error <> '');
    CheckEqual(fScript.Count, 3);
    CheckEqual(s.Turns, 3);
    CheckSame(s.Usd, 0.006);
    Check(VarIsEmptyOrNull(fOut.Value));
  finally
    s.Free;
  end;
  // never more than MAX_AGENT_REPAIRS
  Again;
  fPolicy.MaxRepairs := MAX_AGENT_REPAIRS + 1;
  fScript.Say('done');
  try
    Go.Free;
    Check(false, 'too many repairs');
  except
    on E: Exception do
      Check(E.InheritsFrom(EAgent), string(E.ClassName));
  end;
  CheckEqual(fScript.Count, 0, 'refused before any request');
end;

procedure TTestAgentFinalize.ToolCallsRefused;
var
  s: TOrmAgentSession;
  i: PtrInt;
begin
  // a tool which is asked for is not executed, and is an answer to repair
  fPolicy.MaxRepairs := 1;
  fScript.Say('done');
  fScript.Call('write_file', WRITE_A);
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    CheckEqual(fTree.Count, 0, 'not executed');
    CheckEqual(fOut.Repairs, 1);
    CheckEqual(fScript.Count, 3);
    for i := 0 to high(s.Messages) do
    begin
      Check(s.Messages[i].Role <> lrTool);
      Check(s.Messages[i].ToolCalls = nil, 'no call waits for its result');
    end;
    Check(fScript.Request(2).Messages[
      high(fScript.Request(2).Messages)].Role = lrUser);
    for i := 1 to high(fScript.Request(2).Messages) do
      Check(fScript.Request(2).Messages[i - 1].Role <>
            fScript.Request(2).Messages[i].Role);
  finally
    s.Free;
  end;
  // and it is the failure of a session with no repair
  Again;
  fScript.Say('done');
  fScript.Call('write_file', WRITE_A);
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(s.Error <> '');
    CheckEqual(s.Answer, 'done');
    CheckEqual(fTree.Count, 0);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
  // nor is a sub-agent called
  Again;
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fScript.Say('done');
  fScript.Call(DELEGATE_TOOL, '{"agent":"sub","task":"t"}');
  s := Go;
  try
    Check(s.Stop = asFailed);
    CheckEqual(length(s.Children), 0);
    CheckEqual(fScript.Count, 2);
    CheckEqual(length(fScript.Request(1).Tools), 0, 'nobody to delegate to');
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.TurnsAndAnswers;
var
  s: TOrmAgentSession;
begin
  // the turns of the work and the ones which follow are counted together
  fPolicy.MaxRepairs := 3;
  fAgent.Limits.MaxTurns := 2;
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asMaxTurns);
    CheckEqual(s.Turns, 2);
    CheckEqual(fScript.Count, 2);
    CheckEqual(s.Answer, 'done');
    Check(VarIsEmptyOrNull(fOut.Value));
  finally
    s.Free;
  end;
  // The work itself must not start when no final turn can fit.
  Again;
  fAgent.Limits.MaxTurns := 1;
  fScript.Call('write_file', WRITE_A);
  try
    Go.Free;
    Check(false);
  except
    on E: EAgent do
      Check(Pos('two turns', E.Message) > 0);
  end;
  CheckEqual(fScript.Count, 0);
  CheckEqual(fTree.Count, 0);
  // a value which is cut is none, as the blocked one
  Again;
  fScript.Say('done');
  fScript.Say('{"total":', lfrLength);
  s := Go;
  try
    Check(s.Stop = asTruncated);
    CheckEqual(s.Answer, 'done');
    Check(VarIsEmptyOrNull(fOut.Value));
  finally
    s.Free;
  end;
  Again;
  fScript.Say('done');
  fScript.Say('', lfrContentFilter);
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(s.Error <> '');
  finally
    s.Free;
  end;
  // a request which fails is the failure of the session, which is returned
  Again;
  fScript.Say('done');
  fScript.Fail('HTTP 400 bad request');
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(PosEx('400', s.Error) > 0);
    CheckEqual(s.Answer, 'done');
    CheckSame(s.Usd, 0.002);
  finally
    s.Free;
  end;
  // and one which may succeed later is sent again
  Again;
  fScript.Say('done');
  fScript.Fail('HTTP 503 busy');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    CheckEqual(fOut.Repairs, 0, 'a retry is not a repair');
    CheckEqual(s.Turns, 2);
    CheckEqual(fScript.Count, 3);
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.Cost;
var
  s: TOrmAgentSession;
  meter: TFakeMeter;
  keep: IAgentMeter;
begin
  // its own budget: what follows the work is spent of it
  fPolicy.MaxRepairs := 3;
  fAgent.Limits.MaxUsd := 0.003;
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asBudget);
    CheckSame(s.Usd, 0.004);
    CheckEqual(fScript.Count, 2);
    CheckEqual(s.Answer, 'done');
  finally
    s.Free;
  end;
  // a budget which others share is told each cost
  Again;
  fPolicy.MaxRepairs := 3;
  meter := TFakeMeter.Create;
  keep := meter;
  meter.Total := 0.005;
  meter.Others := 0.002;
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":1}');
  s := Go(keep);
  try
    Check(s.Stop = asBudget);
    CheckSame(meter.Mine, 0.004, 1e-9, 'each answer was told');
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
  // nothing is asked once the work spent it all
  Again;
  meter := TFakeMeter.Create;
  keep := meter;
  meter.Total := 0.0015;
  fScript.Say('done');
  fScript.Say('{"total":1}');
  s := Go(keep);
  try
    Check(s.Stop = asBudget);
    CheckEqual(fScript.Count, 1);
    CheckEqual(s.Answer, 'done');
    CheckSame(meter.Mine, 0.002);
  finally
    s.Free;
  end;
  // a cost which is not known ends it, when a budget counts on it
  Again;
  fPolicy.MaxRepairs := 3;
  fAgent.Limits.MaxUsd := 1;
  fScript.Say('done');
  fScript.Say('nope');
  fScript.NoUsage;
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asFailed);
    Check(not s.Priced);
    Check(PosEx('budget', s.Error) > 0);
    CheckEqual(fScript.Count, 2);
  finally
    s.Free;
  end;
  // with no budget, it is only said
  Again;
  fScript.Say('done');
  fScript.Say('{"total":1}');
  fScript.NoUsage;
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    Check(not s.Priced);
    CheckSame(s.Usd, 0.002);
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.Cancellation;
var
  s: TOrmAgentSession;
begin
  // cancelled when the work ends: nothing more is asked
  fCancelAt := 'done';
  fScript.Say('done');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asCancelled);
    CheckEqual(fScript.Count, 1);
    CheckEqual(s.Answer, 'done');
    CheckSame(s.Usd, 0.002);
    Check(VarIsEmptyOrNull(fOut.Value));
  finally
    s.Free;
  end;
  // cancelled before a repair: it is not asked
  Again;
  fPolicy.MaxRepairs := 3;
  fCancelAt := 'nope';
  fScript.Say('done');
  fScript.Say('nope');
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asCancelled);
    CheckEqual(fScript.Count, 2);
    CheckSame(s.Usd, 0.004, 1e-9, 'what was answered is paid');
  finally
    s.Free;
  end;
  // A cancellation delivered with a valid result still wins.
  Again;
  fCancelAt := '{"total":1}';
  fScript.Say('done');
  fScript.Say(fCancelAt);
  s := Go;
  try
    Check(s.Stop = asCancelled);
    Check(VarIsEmptyOrNull(fOut.Value));
    CheckSame(s.Usd, 0.004);
  finally
    s.Free;
  end;
  // the time of the session is the one of its last requests too
  Again;
  fPolicy.MaxRepairs := 3;
  fAgent.Limits.TimeoutMs := 40;
  fScript.Say('done');
  fScript.Say('nope', lfrStop, 80);
  fScript.Say('{"total":1}');
  s := Go;
  try
    Check(s.Stop = asTimeout);
    CheckEqual(fScript.Count, 2);
    CheckEqual(s.Answer, 'done');
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.Disabled;
var
  s: TOrmAgentSession;
begin
  // no schema: the session of Run, request for request
  fPolicy.Schema := '';
  fPolicy.Rules := '';
  fScript.Call('write_file', WRITE_A);
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(s.Answer, 'done');
    CheckEqual(s.Turns, 2);
    CheckEqual(fScript.Count, 2);
    CheckEqual(length(s.Messages), 5);
    Check(VarIsEmptyOrNull(fOut.Value));
    CheckEqual(fOut.Repairs, 0);
  finally
    s.Free;
  end;
  // rules or repairs with no schema are a mistake, said before any request
  Again;
  fPolicy.Schema := '';
  fScript.Say('done');
  try
    Go.Free;
    Check(false, 'rules alone');
  except
    on E: Exception do
      Check(E.InheritsFrom(EAgent), string(E.ClassName));
  end;
  CheckEqual(fScript.Count, 0);
  // as a schema which is not one
  Again;
  fPolicy.Schema := '{"type":"array"}';
  fPolicy.Rules := '';
  fScript.Say('done');
  try
    Go.Free;
    Check(false, 'not an object');
  except
    on E: Exception do
      Check(E.InheritsFrom(EAgent), string(E.ClassName));
  end;
  CheckEqual(fScript.Count, 0);
end;

procedure TTestAgentFinalize.SubAgents;
var
  s: TOrmAgentSession;
begin
  // only the agent which was asked gives the value: the ones it delegates to
  // answer it as they always did
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fScript.Call(DELEGATE_TOOL, '{"agent":"sub","task":"t"}');
  fScript.Say('from sub');
  fScript.Say('done');
  fScript.Say('{"total":4}');
  s := Go;
  try
    Check(s.Stop = asCompleted, string(s.Error));
    CheckEqual(fScript.Count, 4);
    CheckEqual(length(s.Children), 1, 'delegated once');
    CheckEqual(s.Children[0].Turns, 1);
    CheckEqual(s.Turns, 3);
    CheckSame(s.Usd, 0.008);
    CheckEqual(_Safe(fOut.Value)^.I['total'], 4);
    CheckEqual(fScript.Request(3).Model, 'test-model');
    CheckEqual(length(fScript.Request(3).Tools), 0);
  finally
    s.Free;
  end;
end;

procedure TTestAgentFinalize.Stage;
var
  db: THarnessDatabase;
  script: TScriptedClient;
  f: TFlow;
  r: TFlowResult;
  res: TAgentStageResult;
  s: TOrmAgentSession;
  steps: TOrmFlowStepObjArray;
  plain: RawUtf8;
  o: PDocVariantData;
begin
  db := THarnessDatabase.Create('');
  fStage := TAgentStage.Create(fRunner, db.Trees, db.Sessions);
  f := TFlow.Create(db.Flows, 'x');
  try
    fFiles := '';
    fDef := AgentStageDef('writer', 'test-model', 'You write.');
    // nothing changes for who asks for no value
    plain := AgentFingerprint(fDef, 'work', '');
    fScript.Say('plain');
    r := f.TryStep('plain', plain, OnAgent, 1);
    Check(r.State = fsCompleted, string(r.Error));
    o := _Safe(r.Output);
    CheckEqual(o^.Count, 3, 'answer tree session');
    Check(not o^.Exists('result'));
    Check(not o^.Exists('validation'));
    CheckEqual(fScript.Count, 1);
    // a value: another work, and two more members
    fDef.OutputPolicy := fPolicy;
    fDef.OutputPolicy.MaxRepairs := 1;
    CheckNotEqual(AgentFingerprint(fDef, 'work', ''), plain);
    fScript.Say('done');
    fScript.Say('nope');
    fScript.Say('{"total":5}');
    r := f.TryStep('w', AgentFingerprint(fDef, 'work', ''), OnAgent, 1);
    Check(r.State = fsCompleted, string(r.Error));
    o := _Safe(r.Output);
    CheckEqual(o^.U['answer'], 'done');
    CheckEqual(o^.O['result']^.I['total'], 5);
    Check(o^.O['validation']^.B['valid']);
    CheckEqual(o^.O['validation']^.I['repairs'], 1);
    res := AgentStageResult(r.Output);
    CheckEqual(res.Answer, 'done');
    CheckEqual(res.Structured.Repairs, 1);
    CheckEqual(_Safe(res.Structured.Value)^.I['total'], 5);
    CheckSame(f.SpentUsd, 0.008, 1e-9, 'the work, the value and its repair');
    s := db.Sessions.Load(res.Session);
    try
      CheckEqual(s.Answer, 'done');
      CheckEqual(s.Turns, 3);
      CheckSame(s.Usd, 0.006);
    finally
      s.Free;
    end;
    // a value which is never valid: the step fails, and what it cost and
    // said is stored
    fDef.OutputPolicy.MaxRepairs := 0;
    fScript.Say('done again');
    fScript.Say('nope');
    r := f.TryStep('bad', AgentFingerprint(fDef, 'other', ''), OnAgent, 1);
    Check(r.State = fsFailed);
    Check(r.Error <> '');
    CheckSame(f.SpentUsd, 0.012, 1e-9, 'a failure is paid');
    steps := db.Flows.Steps(f.ID);
    try
      if not CheckFailed(length(steps) = 3) and
         not CheckFailed(steps[2].Session <> 0, 'stored for audit') then
      begin
        s := db.Sessions.Load(steps[2].Session);
        try
          Check(s.Stop = asFailed);
          CheckEqual(s.Answer, 'done again');
          CheckSame(s.Usd, 0.004);
          Check(s.Error <> '');
        finally
          s.Free;
        end;
      end;
    finally
      ObjArrayClear(steps);
    end;
    // an agent which has its own client, e.g. the model of this computer, is
    // asked its value as the others
    script := TScriptedClient.Create;
    fDef.Client := script;
    fDef.OutputPolicy.MaxRepairs := 0;
    script.Say('local');
    script.Say('{"total":6}');
    r := f.TryStep('own', AgentFingerprint(fDef, 'local', ''), OnAgent, 1);
    Check(r.State = fsCompleted, string(r.Error));
    CheckEqual(script.Count, 2);
    CheckEqual(length(script.Request(1).Tools), 0);
    CheckEqual(_Safe(r.Output)^.O['result']^.I['total'], 6);
    CheckEqual(_Safe(r.Output)^.O['validation']^.I['repairs'], 0);
    fDef.Client := nil;
    // the limit of the repairs is not a part of the work
    fDef.OutputPolicy.MaxRepairs := 1;
    plain := AgentFingerprint(fDef, 'work', '');
    fDef.OutputPolicy.MaxRepairs := 2;
    CheckEqual(AgentFingerprint(fDef, 'work', ''), plain);
    fDef.OutputPolicy.Rules := '';
    CheckNotEqual(AgentFingerprint(fDef, 'work', ''), plain);
  finally
    f.Free;
    fStage.Free;
    db.Free;
  end;
end;

end.
