/// regression tests for the improvement of our own agents
unit test.harness.native;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm,
  mormot.ai.llm.types,
  mormot.ai.llm.sse,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.dom.bench,
  harness.app.tools,
  harness.app.session,
  harness.app.agent.context,
  harness.app.agent.factory,
  harness.app.native,
  harness.app.improve.result,
  harness.app.report,
  harness.infra.folder,
  harness.infra.process,
  harness.infra.python,
  harness.serv.host,
  test.harness.agent;

type
  /// answers like a model would, from the received messages
  TPlayedClient = class(TInterfacedObject, ILlmClient)
  protected
    fSafe: TLightLock;
  public
    Requests, Judged: integer;
    /// all received texts
    Seen: RawUtf8;
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
    procedure ChatStream(const aRequest: TLlmChatRequest;
      const aOnDelta: TLlmStreamDeltaEvent);
    function Config: TLlmProviderConfig;
  end;

  /// a tool which is not one of the files
  TOneTool = class(TInterfacedObject, ILlmToolbox)
  protected
    fTools: TLlmToolDynArray;
  public
    Calls: integer;
    constructor Create(const aName: RawUtf8);
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;

  TTestNative = class(TSynTestCase)
  protected
    fConfig: THarnessConfig;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure Refused(const aJson: RawUtf8);
  published
    procedure HarnessAgent;
    procedure AgentFactory;
    procedure Trajectory;
    procedure Verdicts;
    procedure Configuration;
    procedure WholeLoop;
    procedure PythonSyntax;
  end;

/// a harness with an always-on text, a skill and a sub-agent - result is
// owned by the caller
function NewTestHarness: TFileTree;


implementation

{ TPlayedClient }

function TPlayedClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
var
  sys, user: RawUtf8;
  first: boolean;
  i: PtrInt;

  procedure Call(const aTool, aArgs: RawUtf8);
  begin
    SetLength(result.ToolCalls, 1);
    result.ToolCalls[0].Id := 'c';
    result.ToolCalls[0].Name := aTool;
    result.ToolCalls[0].ArgumentsJson := aArgs;
    result.FinishReason := lfrToolCalls;
  end;

begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.FinishReason := lfrStop;
  result.Usage.PromptTokens := 1000;
  result.Usage.CompletionTokens := 100;
  sys := aRequest.Messages[0].Content;
  user := aRequest.Messages[1].Content;
  first := length(aRequest.Messages) = 2;
  fSafe.Lock;
  try
    inc(Requests);
    for i := 0 to high(aRequest.Messages) do
      if PosEx('You verify', sys) = 0 then
        Append(Seen, aRequest.Messages[i].Content);
    if PosEx('You verify', sys) = 1 then
      inc(Judged);
  finally
    fSafe.UnLock;
  end;
  if PosEx('You verify', sys) = 1 then
  begin
    if first then
      Call('read_file', '{"path":"result/hello.txt"}')
    else if PosEx('POLITE', aRequest.Messages[3].Content) > 0 then
      result.Content := '1: PASS'#10'2: PASS'
    else
      result.Content := '1: PASS'#10'2: FAIL';
  end
  else if PosEx('You study', sys) = 1 then
  begin
    if PosEx('```choice', user) > 0 then
      result.Content := '<why>polite</why>'#10'```choice'#10'A'#10'```'
    else if PosEx('context/adoption.json', user) > 0 then
      result.Content := '<edits>be polite</edits><experience>'#10 +
        'cue: any letter'#10'lesson: be polite'#10'evidence: it was not'#10 +
        '</experience>'
    else if first then
      Call('write_file', '{"path":"context/harness/guardrails.md",' +
        '"content":"Always be polite."}')
    else
      result.Content := '<notes>the agent was rude</notes>';
  end
  else if first then
    if PosEx('polite', sys) > 0 then
      Call('write_file', '{"path":"hello.txt","content":"POLITE"}')
    else
      Call('write_file', '{"path":"hello.txt","content":"RUDE"}')
  else
    result.Content := 'Done.';
end;

procedure TPlayedClient.ChatStream(const aRequest: TLlmChatRequest;
  const aOnDelta: TLlmStreamDeltaEvent);
begin
  ELlmClient.RaiseU('not used');
end;

function TPlayedClient.Config: TLlmProviderConfig;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
end;


{ TTestNative }

const
  CONFIG: RawUtf8 =
    '{"Name":"letters","Database":"","Work":"write a letter",' +
    '"Worker":{"Model":"small","MaxTurns":5},"Proposer":{"Model":"big"},' +
    '"Prices":[{"Model":"small","Input":1,"Output":2},' +
    '{"Model":"big","Input":10,"Output":20}],' +
    '"Secret":["answer.txt"],' +
    '"Tasks":[{"Name":"t1","Domain":"mail","Prompt":"Say hello",' +
    '"Criteria":["there is a file","it is courteous"]},' +
    '{"Name":"t2","Domain":"mail","Prompt":"Say goodbye"}]}';

procedure TTestNative.MethodSetup;
begin
  fConfig := THarnessConfig.Create;
end;

procedure TTestNative.MethodCleanUp;
begin
  FreeAndNil(fConfig);
end;

function NewTestHarness: TFileTree;
begin
  result := TFileTree.Create;
  result.Write('systemprompt.md', 'You are a clerk.');
  result.Write('skills/sum/SKILL.md',
    '---'#10'name: sum'#10'description: adds numbers'#10'---'#10'SECRET BODY');
  result.Write('sub_agents/bob/AGENT.md',
    '---'#10'mode: subagent'#10'description: reads a lot'#10'---'#10'Read.');
end;


{ TOneTool }

constructor TOneTool.Create(const aName: RawUtf8);
begin
  inherited Create;
  SetLength(fTools, 1);
  fTools[0].Name := aName;
  fTools[0].Description := 'Looks something up.';
  fTools[0].ParametersJson := '{"type":"object","properties":{}}';
end;

function TOneTool.List: TLlmToolDynArray;
begin
  result := fTools;
end;

function TOneTool.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
begin
  inc(Calls);
  result := 'found';
end;


procedure TTestNative.AgentFactory;
var
  tree: TFileTree;
  factory: TAgentFactory;
  context: IAgentExecutionContext;
  inputs: TAgentInputs;
  client: ILlmClient;
  a, sub: TAgent;
  limits: TAgentLimits;
  tools: TLlmToolDynArray;
  body: RawByteString;
begin
  FillCharFast(limits, SizeOf(limits), 0);
  limits.MaxTurns := 7;
  tree := NewTestHarness;
  factory := TAgentFactory.Create;
  try
    // a harness has no sub-agent unless they are allowed
    inputs := AgentInputs('w', 'm');
    inputs.Harness := tree;
    context := factory.NewContext([wrRead], limits, nil);
    try
      factory.NewAgent(inputs, context).Free;
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.InheritsFrom(EAgent));
    end;
    CheckEqual(context.Workspace.Count, 0, 'a refusal leaves no files');
    // the same text as anywhere else, and only the agent has what was added
    inputs.AllowSubAgents := true;
    inputs.Tools := TOneTool.Create('lookup');
    client := TScriptedClient.Create;
    inputs.Client := client;
    context.Workspace.Write('in', 'x');
    a := factory.NewAgent(inputs, context);
    try
      CheckEqual(a.SystemPrompt, HarnessPrompt(tree));
      CheckEqual(a.Limits.MaxTurns, 7);
      Check(a.Client = client);
      tools := a.Tools;
      CheckEqual(length(tools), 5, 'the files, what was added, the sub-agents');
      if length(tools) = 5 then
      begin
        CheckEqual(tools[0].Name, 'list_files');
        CheckEqual(tools[3].Name, 'lookup');
        CheckEqual(tools[4].Name, DELEGATE_TOOL);
      end;
      sub := a.SubAgent('bob');
      Check(sub <> nil);
      if sub <> nil then
      begin
        Check(sub.Client = client, 'answered by the same one');
        CheckEqual(sub.Limits.MaxTurns, 7);
        CheckEqual(sub.Model, 'm');
        tools := sub.Tools;
        CheckEqual(length(tools), 3, 'only the files');
      end;
      // the harness is beside the files, and is not the one which was given
      Check(context.Workspace.Exists('skills/sum/SKILL.md'));
      context.Workspace.Write('systemprompt.md', 'changed');
      Check(tree.Read('systemprompt.md', body));
      Check(body = 'You are a clerk.');
      context.Unmount;
      CheckEqual(RawUtf8ArrayToCsv(context.Workspace.Paths), 'in');
    finally
      a.Free;
    end;
    // a file of the work is never replaced: nothing is copied
    context := factory.NewContext([wrRead], limits, nil);
    context.Workspace.Write('systemprompt.md', 'mine');
    try
      context.Mount(tree);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.InheritsFrom(EAgent));
    end;
    CheckEqual(context.Workspace.Count, 1);
    // nor one which only differs by its case
    context := factory.NewContext([wrRead], limits, nil);
    context.Workspace.Write('SKILLS/note.md', 'mine');
    try
      context.Mount(tree);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.InheritsFrom(EFileTree));
    end;
    CheckEqual(context.Workspace.Count, 1);
    // commands need something which runs them
    context := nil;
    try
      context := factory.NewContext([wrRead, wrRun], limits, nil);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.InheritsFrom(EAgent));
    end;
    // a harness is all its agent is told
    inputs.SystemPrompt := 'And this.';
    try
      TAgentFactory.Build(inputs, nil, limits).Free;
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.InheritsFrom(EAgent));
    end;
    // with no harness, nothing is added to what was written
    inputs := AgentInputs('w', 'm');
    inputs.SystemPrompt := 'Just this.';
    a := TAgentFactory.Build(inputs, nil, limits);
    try
      CheckEqual(a.SystemPrompt, 'Just this.');
      CheckEqual(length(a.Tools), 0);
    finally
      a.Free;
    end;
  finally
    factory.Free;
    tree.Free;
  end;
end;

procedure TTestNative.HarnessAgent;
var
  tree: TFileTree;
  a: TAgent;
  tools: TLlmToolDynArray;
begin
  tree := NewTestHarness;
  try
    a := CreateHarnessAgent(tree, nil, AgentOptions('m'));
    try
      CheckEqual(a.SystemPrompt, HarnessPrompt(tree));
      Check(StartWithExact(a.SystemPrompt, 'You are a clerk.'));
      Check(PosEx('- sum (skills/sum/SKILL.md): adds numbers', a.SystemPrompt) > 0);
      Check(PosEx('SECRET BODY', a.SystemPrompt) = 0, 'on demand');
      Check(a.SubAgent('bob') <> nil);
      CheckEqual(a.SubAgent('bob').Description, 'reads a lot');
      tools := a.Tools;
      CheckEqual(length(tools), 1);
      CheckEqual(tools[0].Name, DELEGATE_TOOL);
    finally
      a.Free;
    end;
  finally
    tree.Free;
  end;
end;

procedure TTestNative.Trajectory;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  a: TAgent;
  s: TOrmAgentSession;
begin
  script := TScriptedClient.Create;
  client := script;
  script.Call('nope', '{"a":1}');
  script.Say('finished');
  runner := TAgentRunner.Create(client);
  a := TAgent.Create('x', 'm', 'sys', nil);
  s := runner.Run(a, 'do it');
  try
    CheckEqual(RenderTrajectory(s), '[REQUEST]'#10'do it'#10#10 +
      '[ACTION] nope {"a":1}'#10#10 +
      '[OBSERVATION]'#10'Error: unknown tool "nope"'#10#10 +
      '[AGENT]'#10'finished'#10#10);
    s.Stop := asMaxTurns;
    Check(EndWithExact(TrimU(RenderTrajectory(s)), '[STOPPED] ' +
      ToText(asMaxTurns)));
  finally
    s.Free;
    a.Free;
    runner.Free;
  end;
end;

procedure TTestNative.Verdicts;
var
  n: integer;
begin
  Check(ParseVerdicts('bla'#10'1: PASS'#10' 2 : fail '#10'3: PASS', 3, n));
  CheckEqual(n, 2);
  Check(not ParseVerdicts('1: PASS', 2, n), 'missing');
  Check(not ParseVerdicts('1: PASS'#10'1: FAIL', 1, n), 'contradictory');
  Check(ParseVerdicts('1: PASS'#10'1: PASS'#10'7: FAIL', 1, n));
  CheckEqual(n, 1);
  Check(not ParseVerdicts('', 0, n));
end;

procedure TTestNative.Refused(const aJson: RawUtf8);
var
  c: THarnessConfig;
begin
  c := THarnessConfig.Create;
  try
    c.FromJson(aJson);
    Check(false, aJson);
  except
    on E: Exception do
      Check(E.ClassType = EHarnessConfig, aJson);
  end;
  c.Free;
end;

procedure TTestNative.Configuration;
var
  dir: TFileName;
  host: THarnessHost;
begin
  fConfig.FromJson(CONFIG);
  CheckEqual(length(fConfig.Tasks), 2);
  CheckEqual(length(fConfig.Tasks[0].Criteria), 2);
  CheckEqual(fConfig.Prices[1].Model, 'big');
  CheckEqual(fConfig.Proposer.Model, 'big');
  CheckEqual(fConfig.Proposer.MaxTurns, 50, 'default');
  Check(fConfig.Parallel and fConfig.Sequential);
  // the supplied example should be valid
  FreeAndNil(fConfig);
  fConfig := THarnessConfig.Create;
  dir := MakePath([Executable.ProgramFilePath, '..', '..', 'examples', 'letters'],
    {endwithdelim=}true);
  fConfig.FromJson(StringFromFile(dir + 'harness2.json'));
  fConfig.Database := '';
  host := THarnessHost.Create(fConfig, dir);
  try
    CheckEqual(length(host.Improver.Streams), 1);
  finally
    host.Free;
  end;
  Refused('{');
  Refused('{}');
  Refused(StringReplaceAll(CONFIG, '"MaxTurns"', '"MaxTurn"'));
  Refused(StringReplaceAll(CONFIG, '"Name":"letters"', '"Nam":"letters"'));
end;

procedure TTestNative.WholeLoop;
var
  client: TPlayedClient;
  ref: ILlmClient;
  host: THarnessHost;
  all: TTaskResultObjArray;
  dir: TFileName;
  tree: TFileTree;
  requests: integer;
  usd: double;
  report: RawUtf8;
  m: PtrInt;
begin
  fConfig.FromJson(CONFIG);
  client := TPlayedClient.Create;
  ref := client;
  dir := NewTemporaryFolder;
  tree := TFileTree.Create;
  host := THarnessHost.Create(fConfig, dir, ref);
  try
    all := host.Run;
    CheckEqual(length(all), 2);
    CheckEqual(RawUtf8ArrayToCsv(all[0].Errors), '');
    CheckEqual(RawUtf8ArrayToCsv(all[1].Errors), '');
    Check(all[0].Status = tsOk);
    Check(all[0].Priced);
    Check(all[0].Usd > 0);
    for m := 0 to 1 do
    begin
      CheckEqual(all[0].Modes[m].Selection.Chosen.DeliverableText, 'POLITE');
      Check(all[0].Modes[m].Graded);
      CheckEqual(all[0].Modes[m].Grade.Passed, 2);
      Check(not all[1].Modes[m].Graded, 'no criteria');
    end;
    CheckEqual(all[0].Modes[0].Rollouts[0].DeliverableText, 'RUDE');
    Check(all[0].JudgeUsd > 0);
    usd := all[0].Usd;
    report := RenderReport(all, 1);
    CheckSame(all[0].Usd, usd, DOUBLE_SAME, 'results are not modified');
    Check(PosEx(Join(['cost: ', DoubleToStr(round((all[0].Usd + all[0].JudgeUsd +
      all[1].Usd) * 10000) / 10000), ' USD'#10]), report) > 0, report);
    CheckEqual(client.Judged, 4);
    Check(PosEx('courteous', client.Seen) = 0, 'criteria never leak');
    // everything is written at once, but only in a void folder
    ExportResults(all, dir + 'out');
    FolderToTree(dir + 'out', tree);
    Check(tree.Exists('results.json'));
    Check(tree.Exists('t1/agg/harness/guardrails.md'));
    Check(tree.Exists('t2/seq/output/hello.txt'));
    try
      ExportResults(all, dir + 'out');
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EHarnessConfig);
    end;
    ObjArrayClear(all);
    requests := client.Requests;
    all := host.Run;
    Check(all[0].Status = tsResumed);
    Check(all[0].Modes[0].Graded);
    CheckEqual(client.Requests, requests, 'nothing to pay twice');
    ObjArrayClear(all);
  finally
    host.Free;
    tree.Free;
    DeleteFolder(dir);
  end;
end;

procedure TTestNative.PythonSyntax;
var
  check: TPythonCheck;
begin
  check := TPythonCheck.Create(TProcessRunner.Create);
  try
    if not check.Available then
    begin
      AddConsole('python is not available');
      exit;
    end;
    self.Check(check.Check('a.py', 'x = 1'#10) = '');
    self.Check(PosEx('SyntaxError', check.Check('a.py', 'def broken(:'#10)) > 0);
  finally
    check.Free;
  end;
end;

end.
