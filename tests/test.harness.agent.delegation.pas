/// regression tests for the delegations of the members of a swarm
// - i.e. harness.app.agent.delegation, and what TAgentRunner does of it
unit test.harness.agent.delegation;

interface

{$I mormot.defines.inc}

uses
  classes,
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
  harness.app.tools,
  harness.app.session,
  harness.app.agent.delegation,
  test.harness.agent;

type
  TTestAgentDelegation = class(TSynTestCase)
  protected
    fTree: TFileTree;
    fScript: TScriptedClient;
    fClient: ILlmClient;
    fAgent: TAgent;
    fRunner: TAgentRunner;
    fMeter: TFakeMeter;
    fMeterKeep: IAgentMeter;
    // who was built and with which right, as 'name:w;' or 'name:r;'
    fBuilt: RawUtf8;
    // who started, as 'start name;'
    fLog: RawUtf8;
    // the factory of the members fails, or gives nobody
    fBuildFails, fBuildNobody: boolean;
    // the first agent is run again while it runs, and what came of it
    fAgain: boolean;
    fCancel: ICancelToken;
    fNested: RawUtf8;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure OnEvent(const aEvent: TAgentEvent);
    function Build(const aName: RawUtf8; aCanWrite: boolean): TAgent;
    /// a new manager, with the swarm of these flows
    procedure Swarm(const aFlows: RawUtf8; aCanWrite: boolean = true;
      aDepth: integer = 4; aCalls: integer = 16);
    function Go: TOrmAgentSession;
    /// true if this definition is refused to a new manager
    function Refused(const aJson: RawUtf8): boolean;
  published
    procedure Delegates;
    procedure DirectEdgesOnly;
    procedure StrictArguments;
    procedure Loops;
    procedure Depth;
    procedure Calls;
    procedure WriteNeverWider;
    procedure CancelChain;
    procedure ConcurrentRecipient;
    procedure Gate;
    procedure SameRootTwice;
    procedure IndependentRuns;
    procedure SharedBudget;
    procedure ProviderFailure;
    procedure FactoryFailures;
    procedure Definitions;
    procedure SubAgentsStillWork;
  end;

implementation

const
  MEMBERS =
    '{"agent":"manager","version":1,"definition":{"description":"leads",' +
      '"model":"test-model","write":true}},' +
    '{"agent":"reviewer","version":2,"definition":{"description":"reads",' +
      '"model":"test-small"}},' +
    '{"agent":"coder","version":1,"definition":{"description":"writes",' +
      '"model":"test-small","write":true}},' +
    '{"agent":"auditor","version":3,"definition":{"description":"checks",' +
      '"model":"test-small","write":false}}';
  F_MANAGER_REVIEWER =
    '{"from":"manager","to":"reviewer","mode":"delegate"}';
  F_MANAGER_CODER =
    '{"from":"manager","to":"coder","mode":"delegate"}';
  F_REVIEWER_CODER =
    '{"from":"reviewer","to":"coder","mode":"delegate"}';
  F_REVIEWER_AUDITOR =
    '{"from":"reviewer","to":"auditor","mode":"delegate"}';
  F_REVIEWER_MANAGER =
    '{"from":"reviewer","to":"manager","mode":"delegate"}';
  F_CODER_MANAGER =
    '{"from":"coder","to":"manager","mode":"delegate"}';
  F_CODER_REVIEWER =
    '{"from":"coder","to":"reviewer","mode":"delegate"}';
  TO_REVIEWER = '{"agent":"reviewer","task":"review it"}';
  TO_CODER = '{"agent":"coder","task":"write it"}';
  TO_MANAGER = '{"agent":"manager","task":"lead it"}';
  WRITE_A = '{"path":"a","content":"1"}';

var
  /// how many agents of the factory were not freed yet
  Alive: integer;

type
  /// an agent of the factory, which tells when it is freed
  TCountedAgent = class(TAgent)
  public
    constructor Create(const aName, aModel, aSystemPrompt: RawUtf8;
      const aToolbox: ILlmToolbox);
    destructor Destroy; override;
  end;

constructor TCountedAgent.Create(const aName, aModel, aSystemPrompt: RawUtf8;
  const aToolbox: ILlmToolbox);
begin
  inherited Create(aName, aModel, aSystemPrompt, aToolbox);
  inc(Alive);
end;

destructor TCountedAgent.Destroy;
begin
  dec(Alive);
  inherited Destroy;
end;

function SwarmJson(const aFlows: RawUtf8; aDepth, aCalls: integer): RawUtf8;
begin
  result := FormatUtf8('{"members":[%],"entryPoints":["manager"],' +
    '"communicationFlows":[%],"maxDepth":%,"maxCalls":%,"maxUsd":0}',
    [MEMBERS, aFlows, aDepth, aCalls]);
end;

/// the parameters of the delegate tool of a request, or '' if it has none
function DelegateTool(const aRequest: TLlmChatRequest): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  for i := 0 to high(aRequest.Tools) do
    if aRequest.Tools[i].Name = DELEGATE_TOOL then
      result := aRequest.Tools[i].ParametersJson;
end;


{ TTestAgentDelegation }

procedure TTestAgentDelegation.MethodSetup;
begin
  Alive := 0;
  fTree := TFileTree.Create;
  fScript := TScriptedClient.Create;
  fClient := fScript;
  fRunner := TAgentRunner.Create(fClient);
  fRunner.Prices.Add('test-*', 1, 10); // 0.001 + 0.001 USD per turn
  fRunner.RetryDelayMs := 1;
  fRunner.OnEvent := OnEvent;
  fMeter := TFakeMeter.Create;
  fMeterKeep := fMeter;
  fMeter.Total := 1;
  fBuilt := '';
  fLog := '';
  fNested := '';
  fBuildFails := false;
  fBuildNobody := false;
  fAgain := false;
  fCancel := nil;
end;

procedure TTestAgentDelegation.MethodCleanUp;
begin
  FreeAndNil(fAgent);
  FreeAndNil(fRunner);
  fClient := nil;
  fMeterKeep := nil;
  fMeter := nil;
  FreeAndNil(fTree);
end;

procedure TTestAgentDelegation.OnEvent(const aEvent: TAgentEvent);
begin
  if aEvent.Kind <> aeStart then
    exit;
  Append(fLog, ['start ', aEvent.Agent, ';']);
  if (fCancel <> nil) and (aEvent.Agent = 'coder') then
    fCancel.Cancel;
  if not fAgain then
    exit;
  fAgain := false;
  try
    fRunner.Run(fAgent, 'again').Free;
    fNested := 'ran';
  except
    on E: EAgent do
      fNested := 'refused';
  end;
end;

function TTestAgentDelegation.Build(const aName: RawUtf8;
  aCanWrite: boolean): TAgent;
const
  RIGHT: array[boolean] of RawUtf8 = ('r', 'w');
var
  rights: TWorkspaceRights;
begin
  Append(fBuilt, [aName, ':', RIGHT[aCanWrite], ';']);
  result := nil;
  if fBuildFails then
    EAgent.RaiseU('the key sk-never-told is refused');
  if fBuildNobody then
    exit;
  rights := [wrRead];
  if aCanWrite then
    include(rights, wrWrite);
  result := TCountedAgent.Create(aName, 'test-small', 'x',
    TWorkspaceToolbox.Create(fTree, rights));
end;

procedure TTestAgentDelegation.Swarm(const aFlows: RawUtf8; aCanWrite: boolean;
  aDepth, aCalls: integer);
begin
  MethodCleanUp;
  MethodSetup;
  fAgent := TAgent.Create('manager', 'test-model', 'You lead.', nil);
  AttachSwarm(fAgent, _JsonFast(SwarmJson(aFlows, aDepth, aCalls)), aCanWrite,
    Build);
end;

function TTestAgentDelegation.Go: TOrmAgentSession;
begin
  result := fRunner.Run(fAgent, 'work', nil, fMeterKeep);
end;

function TTestAgentDelegation.Refused(const aJson: RawUtf8): boolean;
var
  a: TAgent;
begin
  result := false;
  a := TAgent.Create('manager', 'test-model', 'x', nil);
  try
    try
      AttachSwarm(a, _JsonFast(aJson), true, Build);
    except
      on E: EAgent do
        result := true;
    end;
    if result then
      Check(a.Delegation = nil, 'nothing is attached of what is refused');
  finally
    a.Free;
  end;
end;

procedure TTestAgentDelegation.Delegates;
var
  s: TOrmAgentSession;
  tool: RawUtf8;
begin
  Swarm(F_MANAGER_REVIEWER + ',' + F_MANAGER_CODER + ',' + F_REVIEWER_CODER +
    ',' + F_REVIEWER_AUDITOR + ',' + F_REVIEWER_MANAGER);
  // the names are the ones of the catalogue, whatever their case
  fScript.Call('delegate', '{"agent":"REVIEWER","task":"review it"}');
  fScript.Say('looks good'); // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(s.Answer, 'done');
    CheckEqual(fScript.Count, 3);
    CheckEqual(fScript.LastContent(1), 'review it');
    CheckEqual(fScript.LastContent(2), 'looks good');
    CheckEqual(fBuilt, 'reviewer:r;', 'its definition does not let it write');
    CheckEqual(fLog, 'start manager;start reviewer;');
    CheckEqual(length(s.Children), 1);
    if length(s.Children) = 1 then
    begin
      CheckEqual(s.Children[0].Agent, 'reviewer');
      CheckEqual(s.Children[0].Model, 'test-small');
      Check(s.Children[0].Stop = asCompleted);
      CheckSame(s.Children[0].Usd, 0.002);
    end;
    // each answer is paid once, by its session and by who shares the budget
    CheckSame(s.Usd, 0.006);
    CheckSame(fMeter.Mine, 0.006, 1e-9);
    CheckEqual(s.PromptTokens, 3000);
    // a member is shown who it may name, and nobody else
    tool := DelegateTool(fScript.Request(0));
    Check(PosEx('"enum":["reviewer","coder"]', tool) > 0, string(tool));
    Check(PosEx('"additionalProperties":false', tool) > 0, string(tool));
    // and never who waits for its answer
    tool := DelegateTool(fScript.Request(1));
    Check(PosEx('"enum":["coder","auditor"]', tool) > 0, string(tool));
    CheckEqual(Alive, 0, 'a member lives until its answer');
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.DirectEdgesOnly;
var
  s: TOrmAgentSession;
begin
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_AUDITOR);
  // a member which is not a neighbour, one which does not exist
  fScript.Call('delegate', '{"agent":"auditor","task":"check it"}');
  fScript.Call('delegate', '{"agent":"ghost","task":"haunt it"}');
  fScript.Call('delegate', '{"agent":"coder","task":"write it"}');
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted, 'the model can recover');
    CheckEqual(fScript.Count, 4);
    Check(StartWithExact(fScript.LastContent(1), 'Error: '));
    Check(StartWithExact(fScript.LastContent(2), 'Error: '));
    Check(StartWithExact(fScript.LastContent(3), 'Error: '));
    // who is not a neighbour is told as who does not exist
    CheckEqual(fScript.LastContent(1), fScript.LastContent(2));
    CheckEqual(fBuilt, '', 'nobody was built');
    CheckEqual(length(s.Children), 0);
    CheckEqual(fLog, 'start manager;');
  finally
    s.Free;
  end;
  // a member with no flow has no such tool, and is refused the same
  Swarm(F_REVIEWER_AUDITOR);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(DelegateTool(fScript.Request(0)), '');
    Check(StartWithExact(fScript.LastContent(1), 'Error: '));
    CheckEqual(fBuilt, '');
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.StrictArguments;
var
  s: TOrmAgentSession;
  i: integer;
begin
  Swarm(F_MANAGER_REVIEWER);
  // no right, no tool and no limit is given with a task
  fScript.Call('delegate',
    '{"agent":"reviewer","task":"review it","write":true}');
  fScript.Call('delegate', '{"agent":"reviewer","task":5}');
  fScript.Call('delegate', '{"agent":["reviewer"],"task":"review it"}');
  fScript.Call('delegate', '{"agent":"reviewer"}');
  fScript.Call('delegate', '{"agent":"reviewer","task":""}');
  fScript.Call('delegate', '["reviewer","review it"]');
  fScript.Call('delegate', '{"agent":"reviewer","task":"x"} junk');
  fScript.Call('delegate', '{"agent":"other","agent":"reviewer","task":"x"}');
  fScript.Call('delegate', '{"agent":"reviewer","task":"  "}');
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 10);
    for i := 1 to 9 do
      Check(StartWithExact(fScript.LastContent(i), 'Error: '));
    CheckEqual(fBuilt, '');
    CheckEqual(length(s.Children), 0);
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.Loops;
var
  s: TOrmAgentSession;
begin
  // who waits for an answer is not asked for another one
  Swarm(F_MANAGER_CODER + ',' + F_CODER_MANAGER);
  fScript.Call('delegate', TO_CODER);
  fScript.Call('delegate', TO_MANAGER); // coder
  fScript.Say('alone then');            // coder
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 4);
    CheckEqual(fBuilt, 'coder:w;');
    CheckEqual(fLog, 'start manager;start coder;');
    CheckEqual(DelegateTool(fScript.Request(1)), '',
      'the only one it may name waits for it');
    Check(StartWithExact(fScript.LastContent(2), 'Error: '));
    CheckEqual(length(s.Children), 1);
    if length(s.Children) = 1 then
      CheckEqual(length(s.Children[0].Children), 0);
    CheckEqual(Alive, 0);
  finally
    s.Free;
  end;
  // also further up: manager > reviewer > coder > reviewer
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER + ',' + F_CODER_REVIEWER +
    ',' + F_CODER_MANAGER);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER);    // reviewer
  fScript.Call('delegate', TO_REVIEWER); // coder
  fScript.Call('delegate', TO_MANAGER);  // coder
  fScript.Say('alone then');             // coder
  fScript.Say('reviewed');               // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 7);
    CheckEqual(fBuilt, 'reviewer:r;coder:r;');
    Check(StartWithExact(fScript.LastContent(3), 'Error: '));
    Check(StartWithExact(fScript.LastContent(4), 'Error: '));
    CheckEqual(Alive, 0);
  finally
    s.Free;
  end;
  // once it answered, it may be asked again
  Swarm(F_MANAGER_REVIEWER);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('first');
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('second');
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fBuilt, 'reviewer:r;reviewer:r;', 'a new one each time');
    CheckEqual(length(s.Children), 2);
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.Depth;
var
  s: TOrmAgentSession;
begin
  // maxDepth counts the delegations in a row
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER, true, 1);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER); // reviewer
  fScript.Say('alone then');          // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 4);
    CheckEqual(fBuilt, 'reviewer:r;');
    CheckEqual(DelegateTool(fScript.Request(1)), '', 'nobody below the last');
    Check(StartWithExact(fScript.LastContent(2), 'Error: '));
  finally
    s.Free;
  end;
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER, true, 2);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER); // reviewer
  fScript.Say('written');             // coder
  fScript.Say('reviewed');            // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 5);
    CheckEqual(fLog, 'start manager;start reviewer;start coder;');
    CheckEqual(length(s.Children), 1);
    if length(s.Children) = 1 then
    begin
      CheckEqual(length(s.Children[0].Children), 1);
      CheckSame(s.Children[0].Usd, 0.006);
    end;
    CheckSame(s.Usd, 0.010);
    CheckSame(fMeter.Mine, 0.010, 1e-9, 'each answer was told once');
    CheckEqual(Alive, 0);
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.Calls;
var
  s: TOrmAgentSession;
begin
  // maxCalls counts what the whole run delegates
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER, true, 4, 2);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER); // reviewer
  fScript.Say('written');             // coder
  fScript.Say('reviewed');            // reviewer
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('never again');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 6);
    CheckEqual(fBuilt, 'reviewer:r;coder:r;');
    Check(DelegateTool(fScript.Request(0)) <> '');
    CheckEqual(DelegateTool(fScript.Request(4)), DelegateTool(fScript.Request(0)));
    Check(StartWithExact(fScript.LastContent(5), 'Error: '));
    CheckEqual(length(s.Children), 1);
  finally
    s.Free;
  end;
  // what is refused was asked too: a model does not try names for ever
  Swarm(F_MANAGER_REVIEWER, true, 4, 2);
  fScript.Call('delegate', '{"agent":"ghost","task":"haunt it"}');
  fScript.Call('delegate', '{"agent":"auditor","task":"check it"}');
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 4);
    Check(StartWithExact(fScript.LastContent(3), 'Error: '));
    CheckEqual(fBuilt, '');
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.WriteNeverWider;
var
  s: TOrmAgentSession;
begin
  // a run which may not write has no member which does
  Swarm(F_MANAGER_CODER, false);
  fScript.Call('delegate', TO_CODER);
  fScript.Call('write_file', WRITE_A); // coder
  fScript.Say('could not');            // coder
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fBuilt, 'coder:r;');
    CheckEqual(fTree.Count, 0);
  finally
    s.Free;
  end;
  // nor below a member which may not
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER);  // reviewer
  fScript.Call('write_file', WRITE_A); // coder
  fScript.Say('could not');            // coder
  fScript.Say('reviewed');             // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fBuilt, 'reviewer:r;coder:r;');
    CheckEqual(fTree.Count, 0);
  finally
    s.Free;
  end;
  // it writes when everyone above does
  Swarm(F_MANAGER_CODER);
  fScript.Call('delegate', TO_CODER);
  fScript.Call('write_file', WRITE_A); // coder
  fScript.Say('written');              // coder
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fBuilt, 'coder:w;');
    Check(fTree.Exists('a'));
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.CancelChain;
var
  s: TOrmAgentSession;
begin
  Swarm(F_MANAGER_REVIEWER + ',' + F_REVIEWER_CODER);
  fCancel := TCancelToken.Create;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('delegate', TO_CODER);
  s := fRunner.Run(fAgent, 'work', fCancel);
  try
    CheckEqual(fScript.Count, 2);
    Check(s.Stop = asCancelled);
    CheckEqual(length(s.Children), 1);
    Check(s.Children[0].Stop = asCancelled);
    CheckEqual(length(s.Children[0].Children), 1);
    Check(s.Children[0].Children[0].Stop = asCancelled);
    CheckEqual(Alive, 0);
  finally
    s.Free;
    fCancel := nil;
  end;
end;

type
  TSecondCaller = class(TThread)
  public
    RunGate: IAgentDelegation;
    Caller: TAgent;
    Denied: boolean;
    procedure Execute; override;
  end;

procedure TSecondCaller.Execute;
begin
  try
    RunGate.Leave(RunGate.Enter(Caller, 'reviewer'));
  except
    on E: EAgentTool do
      Denied := true;
  end;
end;

procedure TTestAgentDelegation.ConcurrentRecipient;
var
  accessGate: IAgentDelegation;
  first: TAgent;
  second: TSecondCaller;
begin
  Swarm(F_MANAGER_REVIEWER);
  accessGate := fAgent.Delegation;
  accessGate.Start(fAgent);
  try
    first := accessGate.Enter(fAgent, 'reviewer');
    try
      second := TSecondCaller.Create(true);
      try
        second.RunGate := accessGate;
        second.Caller := fAgent;
        second.Start;
        second.WaitFor;
        Check(second.FatalException = nil);
        Check(second.Denied);
        CheckEqual(fBuilt, 'reviewer:r;');
      finally
        second.Free;
      end;
    finally
      accessGate.Leave(first);
    end;
    accessGate.Leave(accessGate.Enter(fAgent, 'reviewer'));
    CheckEqual(fBuilt, 'reviewer:r;reviewer:r;');
  finally
    accessGate.Stop(fAgent);
  end;
end;

procedure TTestAgentDelegation.Gate;
var
  run: IAgentDelegation;
  one, two, none: TAgent;
  refused: integer;
begin
  Swarm(F_MANAGER_REVIEWER + ',' + F_MANAGER_CODER);
  run := fAgent.Delegation;
  Check(run <> nil);
  // nobody is delegated to out of a run
  refused := 0;
  try
    none := run.Enter(fAgent, 'reviewer');
    run.Leave(none);
  except
    on E: EAgentTool do
      inc(refused);
  end;
  CheckEqual(refused, 1);
  run.Start(fAgent);
  try
    // the first agent has one run at a time
    try
      run.Start(fAgent);
    except
      on E: EAgent do
        inc(refused);
    end;
    CheckEqual(refused, 2);
    one := run.Enter(fAgent, 'reviewer');
    Check(one <> nil);
    Check(one.Delegation = run, 'it delegates within the same run');
    CheckEqual(Alive, 1);
    // a member which works is not asked by someone else
    try
      none := run.Enter(fAgent, 'reviewer');
      run.Leave(none);
    except
      on E: EAgentTool do
        inc(refused);
    end;
    CheckEqual(refused, 3);
    CheckEqual(Alive, 1);
    two := run.Enter(fAgent, 'coder');
    CheckEqual(Alive, 2);
    run.Leave(two);
    run.Leave(one);
    CheckEqual(Alive, 0);
    one := run.Enter(fAgent, 'reviewer');
    run.Leave(one);
    CheckEqual(Alive, 0);
    // an agent which is not of this run names nobody
    none := TAgent.Create('reviewer', 'test-small', 'x', nil);
    try
      try
        run.Leave(run.Enter(none, 'coder'));
      except
        on E: EAgentTool do
          inc(refused);
      end;
    finally
      none.Free;
    end;
    CheckEqual(refused, 4);
  finally
    run.Stop(fAgent);
  end;
  // only its first agent starts a run
  none := TAgent.Create('manager', 'test-model', 'x', nil);
  try
    try
      run.Start(none);
      run.Stop(none);
    except
      on E: EAgent do
        inc(refused);
    end;
  finally
    none.Free;
  end;
  CheckEqual(refused, 5);
  CheckEqual(fBuilt, 'reviewer:r;coder:w;reviewer:r;');
end;

procedure TTestAgentDelegation.SameRootTwice;
var
  s: TOrmAgentSession;
begin
  // the same agent is refused a second run while the first one works
  Swarm(F_MANAGER_REVIEWER);
  fAgain := true;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('looks good'); // reviewer
  fScript.Say('done');
  s := Go;
  try
    CheckEqual(fNested, 'refused');
    Check(s.Stop = asCompleted, 'and the first one goes on');
    CheckEqual(fScript.Count, 3);
    CheckEqual(fBuilt, 'reviewer:r;');
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.IndependentRuns;
var
  s: TOrmAgentSession;
  other: TAgent;
  i: integer;
begin
  // what a run delegated is not counted to the next one of the same agent
  Swarm(F_MANAGER_REVIEWER, true, 4, 1);
  for i := 1 to 2 do
  begin
    fScript.Call('delegate', TO_REVIEWER);
    fScript.Say('looks good'); // reviewer
    fScript.Call('delegate', TO_REVIEWER);
    fScript.Say('done');
  end;
  for i := 1 to 2 do
  begin
    s := Go;
    try
      Check(s.Stop = asCompleted);
      CheckEqual(length(s.Children), 1);
      CheckEqual(fScript.Count, 4 * i);
      Check(StartWithExact(fScript.LastContent(4 * i - 1), 'Error: '));
    finally
      s.Free;
    end;
  end;
  CheckEqual(fBuilt, 'reviewer:r;reviewer:r;');
  // nor to the run of another agent with the same swarm
  other := TAgent.Create('manager', 'test-model', 'You lead.', nil);
  try
    AttachSwarm(other, _JsonFast(SwarmJson(F_MANAGER_REVIEWER, 4, 1)), false,
      Build);
    Check(other.Delegation <> fAgent.Delegation);
    fScript.Call('delegate', TO_REVIEWER);
    fScript.Say('looks good'); // reviewer
    fScript.Say('done');
    s := fRunner.Run(other, 'work');
    try
      Check(s.Stop = asCompleted);
      CheckEqual(length(s.Children), 1);
    finally
      s.Free;
    end;
  finally
    other.Free;
  end;
  CheckEqual(Alive, 0);
end;

procedure TTestAgentDelegation.SharedBudget;
var
  s: TOrmAgentSession;
begin
  // a member only spends what remains to the run
  Swarm(F_MANAGER_REVIEWER);
  fMeter.Total := 0.005;
  fScript.Call('delegate', TO_REVIEWER); // 0.002
  fScript.Call('list_files', '{}');      // 0.004, reviewer
  fScript.Call('list_files', '{}');      // 0.006, reviewer
  fScript.Say('never reached');
  s := Go;
  try
    Check(s.Stop = asBudget);
    CheckEqual(fScript.Count, 3);
    CheckEqual(length(s.Children), 1);
    if length(s.Children) = 1 then
    begin
      Check(s.Children[0].Stop = asBudget);
      CheckSame(s.Children[0].Usd, 0.004);
    end;
    CheckSame(s.Usd, 0.006);
    CheckSame(fMeter.Mine, 0.006, 1e-9, 'each answer was told once');
    CheckEqual(Alive, 0);
  finally
    s.Free;
  end;
  // and so does the limit of the first agent, which the node sets
  Swarm(F_MANAGER_REVIEWER);
  fAgent.Limits.MaxUsd := 0.005;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Call('list_files', '{}'); // reviewer
  fScript.Call('list_files', '{}'); // reviewer
  fScript.Say('never reached');
  s := Go;
  try
    Check(s.Stop = asBudget);
    CheckEqual(fScript.Count, 3);
    CheckSame(s.Usd, 0.006);
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.ProviderFailure;
var
  s: TOrmAgentSession;
begin
  Swarm(F_MANAGER_REVIEWER);
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Fail('private provider detail');
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(length(s.Children), 1);
    Check(s.Children[0].Stop = asFailed);
    Check(StartWithExact(fScript.LastContent(2), 'Error: '));
    CheckEqual(PosEx('private provider detail', fScript.LastContent(2)), 0);
    CheckEqual(PosEx('private provider detail', s.Children[0].Error), 0);
  finally
    s.Free;
  end;
end;

procedure TTestAgentDelegation.FactoryFailures;
var
  s: TOrmAgentSession;
begin
  // why a member could not be made is not told to a model
  Swarm(F_MANAGER_REVIEWER);
  fBuildFails := true;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    Check(StartWithExact(fScript.LastContent(1), 'Error: '));
    CheckEqual(PosEx('sk-never-told', fScript.LastContent(1)), 0);
    CheckEqual(length(s.Children), 0);
  finally
    s.Free;
  end;
  // it may be asked again: nothing is left of what failed
  fBuildFails := false;
  fBuildNobody := true;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    Check(StartWithExact(fScript.LastContent(3), 'Error: '));
  finally
    s.Free;
  end;
  fBuildNobody := false;
  fScript.Call('delegate', TO_REVIEWER);
  fScript.Say('looks good'); // reviewer
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(length(s.Children), 1);
    CheckEqual(fScript.LastContent(6), 'looks good');
  finally
    s.Free;
  end;
  CheckEqual(Alive, 0);
end;

procedure TTestAgentDelegation.Definitions;
var
  a: TAgent;
  denied: boolean;
begin
  Check(not Refused(SwarmJson(F_MANAGER_REVIEWER, 4, 16)));
  Check(not Refused(SwarmJson('', 16, 256)));
  // the limits have a default value, and an end
  Check(not Refused('{"members":[' + MEMBERS + '],"entryPoints":["Manager"]}'));
  Check(Refused(SwarmJson(F_MANAGER_REVIEWER, 0, 16)));
  Check(Refused(SwarmJson(F_MANAGER_REVIEWER, 17, 16)));
  Check(Refused(SwarmJson(F_MANAGER_REVIEWER, 4, 0)));
  Check(Refused(SwarmJson(F_MANAGER_REVIEWER, 4, 257)));
  // a flow is a delegation between two members
  Check(Refused(SwarmJson(
    '{"from":"manager","to":"reviewer","mode":"message"}', 4, 16)));
  Check(Refused(SwarmJson('{"from":"manager","to":"reviewer"}', 4, 16)));
  Check(Refused(SwarmJson(
    '{"from":"manager","to":"ghost","mode":"delegate"}', 4, 16)));
  Check(Refused(SwarmJson(
    '{"from":"ghost","to":"manager","mode":"delegate"}', 4, 16)));
  Check(Refused(SwarmJson('"manager"', 4, 16)));
  // the first agent is a member which may be the first
  Check(Refused('{"members":[' + MEMBERS + '],"entryPoints":["reviewer"]}'));
  Check(Refused('{"members":[' + MEMBERS + ']}'));
  Check(Refused('{"members":[{"agent":"reviewer","version":1,"definition":' +
    '{"model":"m"}}],"entryPoints":["manager"]}'));
  // what was not resolved has the pins only
  Check(Refused('{"members":[{"agent":"manager","version":1}],' +
    '"entryPoints":["manager"]}'));
  Check(Refused('{"members":[{"agent":"manager","version":1,"definition":' +
    '{"model":"m"}},{"agent":"MANAGER","version":2,"definition":' +
    '{"model":"m"}}],"entryPoints":["manager"]}'));
  Check(Refused('{"members":[],"entryPoints":["manager"]}'));
  Check(Refused('[]'));
  CheckEqual(fBuilt, '', 'nobody is built before a run');
  // one swarm, and a way to make its members
  a := TAgent.Create('manager', 'test-model', 'x', nil);
  try
    denied := false;
    try
      AttachSwarm(a, _JsonFast(SwarmJson(F_MANAGER_REVIEWER, 4, 16)), true,
        nil);
    except
      on E: EAgent do
        denied := true;
    end;
    Check(denied);
    AttachSwarm(a, _JsonFast(SwarmJson(F_MANAGER_REVIEWER, 4, 16)), true,
      Build);
    denied := false;
    try
      AttachSwarm(a, _JsonFast(SwarmJson(F_MANAGER_REVIEWER, 4, 16)), true,
        Build);
    except
      on E: EAgent do
        denied := true;
    end;
    Check(denied);
  finally
    a.Free;
  end;
end;

procedure TTestAgentDelegation.SubAgentsStillWork;
var
  s: TOrmAgentSession;
  tool: RawUtf8;
  denied: boolean;
begin
  // an agent which owns its sub-agents delegates as it always did
  fAgent := TAgent.Create('main', 'test-model', 'x', nil);
  fAgent.AddSubAgent(TAgent.Create('sub', 'test-small', 'x', nil));
  fScript.Call('delegate', '{"agent":"sub","task":"do it","why":"asked"}');
  fScript.Say('did it'); // sub
  fScript.Say('done');
  s := Go;
  try
    Check(s.Stop = asCompleted);
    CheckEqual(fScript.Count, 3);
    CheckEqual(fScript.LastContent(2), 'did it');
    CheckEqual(length(s.Children), 1);
    CheckSame(s.Usd, 0.006);
    tool := DelegateTool(fScript.Request(0));
    Check(PosEx('"enum":["sub"]', tool) > 0, string(tool));
    CheckEqual(PosEx('additionalProperties', tool), 0, string(tool));
    CheckEqual(fBuilt, '');
  finally
    s.Free;
  end;
  // never both ways at once
  denied := false;
  AttachSwarm(fAgent, _JsonFast('{"members":[{"agent":"main","version":1,' +
    '"definition":{"model":"test-model"}}],"entryPoints":["main"]}'), true,
    Build);
  try
    Go.Free;
  except
    on E: EAgent do
      denied := true;
  end;
  Check(denied);
  CheckEqual(fScript.Count, 3, 'nothing was asked');
end;

end.
