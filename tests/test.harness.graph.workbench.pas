/// the cases of an agent node, executed again with another system prompt
unit test.harness.graph.workbench;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.dom.bench,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.app.evidence,
  harness.app.graph.workbench,
  test.harness.agent;

type
  /// a budget of calls which remembers what was asked when it was charged
  TFakeCampaignBudget = class(TInterfacedObject, ICampaignBudget)
  public
    Max, Used, AskedAtCharge: integer;
    /// not owned
    Client: TScriptedClient;
    procedure Charge;
    function Calls: integer;
    function Limit: integer;
  end;

  TTestGraphWorkbench = class(TSynTestCase)
  protected
    fScript: TScriptedClient;
    fClient: ILlmClient;
    fBudget: TFakeCampaignBudget;
    fBudgetKeep: ICampaignBudget;
    fBench: IWorkbench;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    /// the two cases of one agent, then the workbench of fBench
    procedure NewBench;
    /// no workbench is made of these cases, and its refusal quotes nothing
    procedure Refused(const aCases: variant; const aWhy: RawUtf8);
    /// Execute raises, and asks aRequests times
    procedure Fails(const aTask: RawUtf8; aHarness: TFileTree;
      aRequests: integer; const aWhy: RawUtf8);
  published
    procedure Cases;
    procedure Unsupported;
    procedure OneAnswer;
    procedure Budget;
    procedure TextOnly;
    procedure Judge;
    procedure Identity;
    procedure NothingPrivate;
  end;

implementation

const
  SYSTEM_TEXT = 'Answer with the name of a city.';
  PROMPT_1 = 'Which is the capital of France?';
  PROMPT_2 = 'Which is the capital of Italy?';
  EXPECTED_1 = 'PRIVATE-Paris';
  EXPECTED_2 = 'PRIVATE-Rome';
  MODEL = 'tiny.gguf';

function Definition(const aModel, aMore: RawUtf8): variant;
begin
  result := _JsonFast(FormatUtf8('{"description":"","model":"%",' +
    '"systemPrompt":"%","harness":"","allowSubAgents":false,"write":false,' +
    '"maxTurns":20,"maxUsd":0,"timeoutMs":0,"provider":"this computer",' +
    '"providerUrl":"","providerKey":""%}', [aModel, SYSTEM_TEXT, aMore]));
end;

function NewCase(aId: Int64; const aPrompt, aExpected: RawUtf8;
  const aDefinition: variant): variant;
begin
  result := _ObjFast([
    'id', aId,
    'run', aId + 100,
    'node', 'writer',
    'domain', 'geography',
    'holdout', aId = 8,
    'agent', 'clerk',
    'version', 3,
    'prompt', aPrompt,
    'definition', aDefinition,
    'expected', aExpected]);
end;

function TwoCases(const aModel: RawUtf8 = MODEL): variant;
begin
  result := _ArrFast([
    NewCase(7, PROMPT_1, EXPECTED_1, Definition(aModel, '')),
    NewCase(8, PROMPT_2, EXPECTED_2, Definition(aModel, ''))]);
end;

function OneCase(const aDefinition: variant): variant;
begin
  result := _ArrFast([NewCase(7, PROMPT_1, EXPECTED_1, aDefinition)]);
end;

/// the definition of the cases, with one member which says something else
function Changed(const aName: RawUtf8; const aValue: variant): variant;
begin
  result := Definition(MODEL, '');
  _Safe(result)^.AddOrUpdateValue(aName, aValue);
end;

function NewHarness(const aPrompt: RawUtf8): TFileTree;
begin
  result := TFileTree.Create;
  result.Write('AGENTS.md', aPrompt);
end;


{ TFakeCampaignBudget }

procedure TFakeCampaignBudget.Charge;
begin
  if Used >= Max then
    EGraph.RaiseU('The campaign has no call left');
  inc(Used);
  AskedAtCharge := Client.Count;
end;

function TFakeCampaignBudget.Calls: integer;
begin
  result := Used;
end;

function TFakeCampaignBudget.Limit: integer;
begin
  result := Max;
end;


{ TTestGraphWorkbench }

procedure TTestGraphWorkbench.MethodSetup;
begin
  fScript := TScriptedClient.Create;
  fClient := fScript;
  fBudget := TFakeCampaignBudget.Create;
  fBudgetKeep := fBudget;
  fBudget.Max := 10;
  fBudget.Client := fScript;
  fBudget.AskedAtCharge := -1;
end;

procedure TTestGraphWorkbench.MethodCleanUp;
begin
  fBench := nil;
  fBudgetKeep := nil;
  fBudget := nil;
  fClient := nil;
  fScript := nil;
end;

procedure TTestGraphWorkbench.NewBench;
begin
  fBench := TGraphWorkbench.Create(TwoCases, fClient, fBudgetKeep);
end;

procedure TTestGraphWorkbench.Refused(const aCases: variant;
  const aWhy: RawUtf8);
var
  bench: IWorkbench;
  msg: RawUtf8;
begin
  try
    bench := TGraphWorkbench.Create(aCases, fClient, fBudgetKeep);
    Check(false, aWhy);
  except
    on E: Exception do
    begin
      Check(E.InheritsFrom(EGraph), aWhy);
      msg := StringToUtf8(E.Message);
      Check(PosEx('PRIVATE', msg) = 0, aWhy);
      Check(PosEx('capital', msg) = 0, aWhy);
      Check(PosEx(SYSTEM_TEXT, msg) = 0, aWhy);
    end;
  end;
  CheckEqual(fScript.Count, 0, aWhy);
  CheckEqual(fBudget.Used, 0, aWhy);
end;

procedure TTestGraphWorkbench.Fails(const aTask: RawUtf8;
  aHarness: TFileTree; aRequests: integer; const aWhy: RawUtf8);
var
  rollout: TRollout;
  msg: RawUtf8;
begin
  rollout := TRollout.Create('base1', 'r1');
  try
    try
      fBench.Execute(aTask, aHarness, rollout, nil);
      Check(false, aWhy);
    except
      on E: Exception do
      begin
        msg := StringToUtf8(E.Message);
        Check(PosEx('PRIVATE', msg) = 0, aWhy);
        Check(PosEx('RAW-DETAIL', msg) = 0, aWhy);
      end;
    end;
    CheckEqual(fScript.Count, aRequests, aWhy);
    CheckEqual(rollout.Files.Count, 0, aWhy);
  finally
    rollout.Free;
  end;
end;

procedure TTestGraphWorkbench.Cases;
var
  tree: TFileTree;
  body: RawByteString;
begin
  NewBench;
  CheckEqual(RawUtf8ArrayToCsv(fBench.Tasks), '7,8', 'the decimal id of a case');
  CheckEqual(fBench.DomainOf('8'), 'geography');
  CheckEqual(fBench.TaskPrompt('7'), PROMPT_1);
  Check(fBench.Name <> '');
  Check(not fBench.AllowSubAgents);
  Check(fBench.ReservedScripts = nil);
  CheckEqual(RawUtf8ArrayToCsv(fBench.Surface.AlwaysOn), 'AGENTS.md');
  tree := TFileTree.Create;
  try
    // a case has a prompt, and no file
    fBench.TaskFiles('7', tree);
    CheckEqual(tree.Count, 0);
    // all its agent is told is the only file of its harness
    fBench.BaseHarness(tree);
    CheckEqual(RawUtf8ArrayToCsv(tree.Paths), 'AGENTS.md');
    Check(tree.Read('AGENTS.md', body));
    Check(body = SYSTEM_TEXT);
    CheckEqual(CampaignPrompt(tree), SYSTEM_TEXT);
    CheckEqual(fBench.ValidateHarness(tree), '');
    tree.Write('AGENTS.md', 'Another text.'#10'On two lines.');
    CheckEqual(CampaignPrompt(tree), 'Another text.'#10'On two lines.');
    CheckEqual(fBench.ValidateHarness(tree), '');
    // nothing else is a part of what is improved
    tree.Write('skills/sum/SKILL.md', '---'#10'description: adds'#10'---'#10);
    Check(fBench.ValidateHarness(tree) <> '');
    try
      CampaignPrompt(tree);
      Check(false, 'another file');
    except
      on E: Exception do
        Check(E.InheritsFrom(EGraph));
    end;
    tree.Clear;
    Check(fBench.ValidateHarness(tree) <> '', 'no file');
    tree.Write('systemprompt.md', SYSTEM_TEXT);
    Check(fBench.ValidateHarness(tree) <> '', 'another name');
    // what a stored agent could not be told is refused before it is tried
    tree.Clear;
    tree.Write('AGENTS.md', 'Say {{in.secret}}');
    Check(fBench.ValidateHarness(tree) <> '', 'a template');
    tree.Write('AGENTS.md', 'A'#1'B');
    Check(fBench.ValidateHarness(tree) <> '', 'not a text');
    try
      CampaignPrompt(nil);
      Check(false, 'no harness');
    except
      on E: Exception do
        Check(E.InheritsFrom(EGraph));
    end;
  finally
    tree.Free;
  end;
  try
    fBench.TaskPrompt('9');
    Check(false, 'unknown case');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
  try
    fBench.DomainOf('07');
    Check(false, 'not the decimal id');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
  CheckEqual(fScript.Count, 0, 'nothing was asked');
  CheckEqual(fBudget.Used, 0);
end;

procedure TTestGraphWorkbench.Unsupported;
var
  cases, other: variant;
  bench: IWorkbench;
begin
  // only a model of this computer, which is told a text and has no tool
  Refused(OneCase(Changed('provider', '')), 'the default provider');
  Refused(OneCase(Changed('provider', 'openai compatible')), 'a provider');
  Refused(OneCase(Changed('provider', 'anthropic')), 'anthropic');
  Refused(OneCase(Changed('model', 'gpt-5')), 'not a model file');
  Refused(OneCase(Changed('write', true)), 'writes files');
  Refused(OneCase(Changed('maxUsd', 1.5)), 'a cost nobody can count');
  Refused(OneCase(_JsonFast('{"model":"tiny.gguf","provider":"this computer",' +
    '"harness":"' + RawUtf8OfChar('a', 64) + '","allowSubAgents":true}')),
    'a harness');
  Refused(OneCase(Changed('providerUrl', 'http://127.0.0.1:1')), 'an address');
  Refused(OneCase(Changed('providerKey', 'key')), 'a key');
  Refused(OneCase(Definition(MODEL, ',"mcpUrl":"http://127.0.0.1:1"')),
    'a member no agent has');
  Refused(OneCase(Definition(MODEL, ',"tools":["run"]')), 'tools');
  Refused(OneCase('not a definition'), 'no definition');
  // what a case is
  Refused(_ArrFast([]), 'no case');
  Refused(_ObjFast(['id', 1]), 'not an array');
  Refused(_ArrFast([7]), 'a case is an object');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[1])^.I['id'] := 7;
  Refused(cases, 'twice the same case');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[1])^.I['id'] := 0;
  Refused(cases, 'no id');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.U['prompt'] := '  ';
  Refused(cases, 'no prompt');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.Delete('expected');
  Refused(cases, 'nothing to compare with');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.U['expected'] := ' '#10;
  Refused(cases, 'a blank answer');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.Delete('definition');
  Refused(cases, 'no definition');
  // a campaign is about one version of one agent
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[1])^.I['version'] := 4;
  Refused(cases, 'two versions');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[1])^.U['agent'] := 'other';
  Refused(cases, 'two agents');
  cases := TwoCases;
  other := Changed('systemPrompt', 'Another one.');
  _Safe(_Safe(cases)^.Values[1])^.AddOrUpdateValue('definition', other);
  Refused(cases, 'two definitions');
  // who answers and who counts are needed
  try
    bench := TGraphWorkbench.Create(TwoCases, nil, fBudgetKeep);
    Check(false, 'no client');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
  try
    bench := TGraphWorkbench.Create(TwoCases, fClient, nil);
    Check(false, 'no budget');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
end;

procedure TTestGraphWorkbench.OneAnswer;
var
  tree: TFileTree;
  rollout: TRollout;
  req: TLlmChatRequest;
  body: RawByteString;
begin
  NewBench;
  fScript.Say('Lyon');
  tree := NewHarness('Candidate text.');
  rollout := TRollout.Create('inv1', 'r1');
  try
    fBench.Execute('7', tree, rollout, nil);
    CheckEqual(fScript.Count, 1);
    CheckEqual(fBudget.Used, 1);
    CheckEqual(fBudget.AskedAtCharge, 0, 'charged before the model is asked');
    req := fScript.Request(0);
    CheckEqual(req.Model, MODEL);
    CheckEqual(length(req.Tools), 0, 'no tool');
    CheckEqual(length(req.Messages), 2);
    if length(req.Messages) = 2 then
    begin
      Check(req.Messages[0].Role = lrSystem);
      CheckEqual(req.Messages[0].Content, 'Candidate text.',
        'the text of the harness, and nothing more');
      Check(req.Messages[1].Role = lrUser);
      CheckEqual(req.Messages[1].Content, PROMPT_1);
    end;
    CheckEqual(RawUtf8ArrayToCsv(rollout.Files.Paths), 'answer.md');
    Check(rollout.Files.Read('answer.md', body));
    Check(body = 'Lyon');
    Check(rollout.Delivered);
    Check(rollout.Usd = 0, 'a model of this computer');
    Check(PosEx(PROMPT_1, rollout.Trajectory) > 0);
    Check(PosEx('Lyon', rollout.Trajectory) > 0);
    Check(PosEx('PRIVATE', rollout.Trajectory) = 0);
    // the harness is only read
    CheckEqual(RawUtf8ArrayToCsv(tree.Paths), 'AGENTS.md');
  finally
    rollout.Free;
    tree.Free;
  end;
  // an answer which was cut is something to learn from, and no deliverable
  fScript.Say('Ly', lfrLength);
  tree := NewHarness(SYSTEM_TEXT);
  rollout := TRollout.Create('base1', 'r2');
  try
    fBench.Execute('8', tree, rollout, nil);
    CheckEqual(fScript.Count, 2);
    CheckEqual(fScript.LastContent(1), PROMPT_2);
    CheckEqual(rollout.Files.Count, 0);
    Check(not rollout.Delivered);
    Check(PosEx(ToText(asTruncated), rollout.Trajectory) > 0);
  finally
    rollout.Free;
    tree.Free;
  end;
end;

procedure TTestGraphWorkbench.Budget;
var
  tree, wrong: TFileTree;
  rollout: TRollout;
  cancel: ICancelToken;
begin
  NewBench;
  fBudget.Max := 1;
  tree := NewHarness(SYSTEM_TEXT);
  wrong := NewHarness(SYSTEM_TEXT);
  wrong.Write('notes.md', 'x');
  rollout := TRollout.Create('base1', 'r1');
  try
    // what is refused is neither charged nor asked
    Fails('9', tree, 0, 'unknown case');
    Fails('7', wrong, 0, 'not a harness of one text');
    Fails('7', nil, 0, 'no harness');
    cancel := TCancelToken.Create;
    cancel.Cancel;
    try
      fBench.Execute('7', tree, rollout, cancel);
      Check(false, 'cancelled');
    except
      on E: Exception do
        Check(E.InheritsFrom(EGraph));
    end;
    CheckEqual(fBudget.Used, 0);
    CheckEqual(fScript.Count, 0);
    fScript.Say('Paris');
    fBench.Execute('7', tree, rollout, nil);
    CheckEqual(fBudget.Used, 1);
    CheckEqual(fScript.Count, 1);
    // no call is left: the model is not asked, and the budget says why
    fScript.Say('Rome');
    try
      fBench.Execute('8', tree, rollout, nil);
      Check(false, 'no call left');
    except
      on E: Exception do
        CheckEqual(StringToUtf8(E.Message), 'The campaign has no call left');
    end;
    CheckEqual(fBudget.Used, 1);
    CheckEqual(fScript.Count, 1, 'fail closed');
  finally
    rollout.Free;
    wrong.Free;
    tree.Free;
  end;
end;

procedure TTestGraphWorkbench.TextOnly;
var
  tree: TFileTree;
begin
  NewBench;
  tree := NewHarness(SYSTEM_TEXT);
  try
    // a model which calls a tool has none: it is not asked again
    fScript.Call('run_command', '{"command":"PRIVATE"}');
    Fails('7', tree, 1, 'a tool call');
    CheckEqual(fBudget.Used, 1);
    // a failure is neither tried again nor repeated as it was said
    fScript.Fail('HTTP 500 RAW-DETAIL');
    Fails('7', tree, 2, 'a failure');
    CheckEqual(fBudget.Used, 2, 'one call, one charge');
  finally
    tree.Free;
  end;
end;

procedure TTestGraphWorkbench.Judge;
var
  rollout: TRollout;
  grade: TGrade;

  function Passed(const aTask, aAnswer: RawUtf8): integer;
  begin
    rollout.Files.Clear;
    if aAnswer <> '' then
      rollout.Files.Write('answer.md', aAnswer);
    FillCharFast(grade, SizeOf(grade), 0);
    fBench.Score(aTask, rollout, nil, grade);
    CheckEqual(grade.Criteria, 1);
    Check(grade.Usd = 0);
    Check(grade.Priced);
    if aAnswer = '' then
      CheckEqual(rollout.Files.Count, 0)
    else
      CheckEqual(RawUtf8ArrayToCsv(rollout.Files.Paths), 'answer.md');
    CheckEqual(rollout.Trajectory, '', 'nothing is told of a verdict');
    result := grade.Passed;
  end;

begin
  NewBench;
  rollout := TRollout.Create('base1', 'r1');
  try
    CheckEqual(Passed('7', EXPECTED_1), 1);
    CheckEqual(Passed('7', EXPECTED_1), 1, 'the same verdict each time');
    CheckEqual(Passed('7', '  ' + EXPECTED_1 + #13#10), 1, 'what is around');
    CheckEqual(Passed('7', EXPECTED_2), 0, 'the answer of another case');
    CheckEqual(Passed('8', EXPECTED_2), 1);
    CheckEqual(Passed('7', LowerCaseU(EXPECTED_1)), 0, 'exact');
    CheckEqual(Passed('7', EXPECTED_1 + '.'), 0, 'exact');
    CheckEqual(Passed('7', 'The answer is ' + EXPECTED_1), 0, 'exact');
    CheckEqual(Passed('7', ''), 0, 'nothing was delivered');
    // only the answer is judged
    rollout.Files.Clear;
    rollout.Files.Write('other.md', EXPECTED_1);
    FillCharFast(grade, SizeOf(grade), 0);
    fBench.Score('7', rollout, nil, grade);
    CheckEqual(grade.Passed, 0);
  finally
    rollout.Free;
  end;
  CheckEqual(fScript.Count, 0, 'no model judges');
  CheckEqual(fBudget.Used, 0);
  Check(fBench.ScoreIdentity('7') <> '');
  Check(fBench.ScoreIdentity('7') <> fBench.ScoreIdentity('8'));
  Check(PosEx('PRIVATE', fBench.ScoreIdentity('7')) = 0);
end;

procedure TTestGraphWorkbench.Identity;
var
  other: IWorkbench;
  cases: variant;
  id: RawUtf8;
begin
  NewBench;
  id := fBench.Identity;
  Check(id <> '');
  Check(PosEx('PRIVATE', id) = 0);
  other := TGraphWorkbench.Create(TwoCases, fClient, fBudgetKeep);
  CheckEqual(other.Identity, id, 'the same cases');
  CheckEqual(other.ScoreIdentity('7'), fBench.ScoreIdentity('7'));
  other := TGraphWorkbench.Create(TwoCases('other.gguf'), fClient, fBudgetKeep);
  Check(other.Identity <> id, 'another model');
  // where a case comes from
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.I['run'] := 999;
  other := TGraphWorkbench.Create(cases, fClient, fBudgetKeep);
  Check(other.Identity <> id, 'another run');
  Check(other.ScoreIdentity('7') <> fBench.ScoreIdentity('7'));
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.U['node'] := 'reader';
  other := TGraphWorkbench.Create(cases, fClient, fBudgetKeep);
  Check(other.Identity <> id, 'another node');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.U['prompt'] := 'Which is the capital of Spain?';
  other := TGraphWorkbench.Create(cases, fClient, fBudgetKeep);
  Check(other.Identity <> id, 'another request');
  cases := TwoCases;
  _Safe(_Safe(cases)^.Values[0])^.I['version'] := 4;
  _Safe(_Safe(cases)^.Values[1])^.I['version'] := 4;
  other := TGraphWorkbench.Create(cases, fClient, fBudgetKeep);
  Check(other.Identity <> id, 'another version');
  other := TGraphWorkbench.Create(OneCase(Definition(MODEL, '')), fClient,
    fBudgetKeep);
  Check(other.Identity <> id, 'fewer cases');
  // what is tried is the harness, which is not a part of who executes it
  cases := _ArrFast([
    NewCase(7, PROMPT_1, EXPECTED_1, Changed('systemPrompt', 'Another one.')),
    NewCase(8, PROMPT_2, EXPECTED_2, Changed('systemPrompt', 'Another one.'))]);
  other := TGraphWorkbench.Create(cases, fClient, fBudgetKeep);
  CheckEqual(other.Identity, id, 'the text is the harness');
  Check(GRAPH_JUDGE_VERSION <> '');
  CheckEqual(fScript.Count, 0);
end;

procedure TTestGraphWorkbench.NothingPrivate;
var
  tree: TFileTree;
  rollout: TRollout;
  rollouts: TRolloutObjArray;
  evidence: TEvidence;
  grade: TGrade;
  i: PtrInt;
  all: RawUtf8;
begin
  NewBench;
  Check(fBench.SecretFiles = nil, 'an expected answer is never a file');
  fScript.Say('Lyon');
  tree := NewHarness(SYSTEM_TEXT);
  rollout := TRollout.Create('base1', 'r1');
  try
    fBench.Execute('7', tree, rollout, nil);
    rollout.Ok := true;
    FillCharFast(grade, SizeOf(grade), 0);
    fBench.Score('7', rollout, nil, grade);
    CheckEqual(grade.Passed, 0);
    SetLength(rollouts, 1);
    rollouts[0] := rollout;
    // all a model which improves the text may read
    evidence := TEvidence.Create(fBench, '7', rollouts, tree, nil, nil, nil);
    try
      all := evidence.Layout;
      for i := 0 to evidence.Files.Count - 1 do
        Append(all, [evidence.Files[i]^.Path, #10, evidence.Files[i]^.Content]);
      Check(PosEx(PROMPT_1, all) > 0, 'what was asked');
      Check(PosEx('Lyon', all) > 0, 'what was answered');
      Check(PosEx(SYSTEM_TEXT, all) > 0, 'what the agent is told');
      Check(PosEx('PRIVATE', all) = 0, 'never what was expected');
      Check(PosEx(PROMPT_2, all) = 0, 'nor another case');
      Check(PosEx('"run"', all) = 0);
    finally
      evidence.Free;
    end;
  finally
    rollout.Free;
    tree.Free;
  end;
  Check(PosEx('PRIVATE', fBench.Prompts('7').Work) = 0);
  Check(PosEx('capital', fBench.Prompts('7').Work) = 0);
end;

end.
