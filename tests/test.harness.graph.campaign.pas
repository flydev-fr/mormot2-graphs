/// regression tests of the campaign which improves the prompt of one agent
unit test.harness.graph.campaign;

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
  mormot.ai.llm.sse,
  mormot.ai.llm.types,
  mormot.ai.llm,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.app.campaign.session,
  harness.app.campaign;

type
  /// what the model of a test answers to the sessions of a campaign
  TCampaignReply = (
    /// a new prompt, a choice and a lesson
    crGood,
    /// the first proposal is too long, and the next ones are good
    crLong,
    /// a proposal with no prompt
    crNoPrompt,
    /// the prompt which the agent already has
    crSame,
    /// no choice between the outputs
    crNoChoice,
    /// a call of a tool, and nobody has one
    crTool,
    /// the model fails
    crDown);

  /// a model which answers from what it receives, and calls nobody
  // - a session of the campaign is known by its system prompt; anything else
  // is an agent which works: it says the last word it was asked, in upper
  // case when its own prompt says so
  TCampaignClient = class(TInterfacedObject, ILlmClient)
  protected
    fSafe: TLightLock;
    fLong: boolean;
  public
    Reply: TCampaignReply;
    Requests, Sessions: integer;
    /// true if a request came with a tool
    Tooled: boolean;
    /// all that the sessions were given
    Seen: RawUtf8;
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
    procedure ChatStream(const aRequest: TLlmChatRequest;
      const aOnDelta: TLlmStreamDeltaEvent);
    function Config: TLlmProviderConfig;
  end;

  /// cases which are words to say: the agent says them as its prompt tells
  // - calls no model, and charges the budget as a real execution would
  TCampaignBench = class(TInterfacedObject, IWorkbench)
  protected
    fTasks: TRawUtf8DynArray;
    fBudget: ICampaignBudget;
    fActive: integer;
  public
    Executed, MaxActive: integer;
    /// how many calls more than one an execution asks for
    Greedy, FailAt: integer;
    constructor Create(const aTasks: array of RawUtf8;
      const aBudget: ICampaignBudget); reintroduce;
    // IWorkbench methods
    function Name: RawUtf8;
    function Identity: RawUtf8;
    function Surface: TSurface;
    function Tasks: TRawUtf8DynArray;
    function DomainOf(const aTask: RawUtf8): RawUtf8;
    function TaskPrompt(const aTask: RawUtf8): RawUtf8;
    procedure TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
    function Prompts(const aTask: RawUtf8): TWorkPrompts;
    function SecretFiles: TRawUtf8DynArray;
    procedure BaseHarness(aHarness: TFileTree);
    function ValidateHarness(aHarness: TFileTree): RawUtf8;
    function AllowSubAgents: boolean;
    function ReservedScripts: TRawUtf8DynArray;
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken);
    function ScoreIdentity(const aTask: RawUtf8): RawUtf8;
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade);
  end;

  /// the campaign of one agent: what it proposes, what it may call, and when
  // its candidate may be kept
  TTestGraphCampaign = class(TSynTestCase)
  protected
    fClient: TCampaignClient;
    fClientRef: ILlmClient;
    fBudget: ICampaignBudget;
    fCancel: ICancelToken;
    fCampaign: TCampaign;
    fTrain, fHeld: TCampaignBench;
    fTrainRef, fHeldRef: IWorkbench;
    fReport: variant;
    procedure MethodCleanUp; override;
    /// a campaign over some words to learn from and some reserved ones
    procedure Start(aReply: TCampaignReply; const aTrain, aHeld: array of RawUtf8;
      aLimit: integer);
    /// run it, with what the reserved words have to give
    function Go(const aExpected: variant): PDocVariantData;
    /// what a campaign which proposes nothing always says
    procedure Refused(aReport: PDocVariantData; const aWhy: RawUtf8);
    /// a call which the service has to refuse
    procedure Invalid(const aCases: variant; const aWhy: RawUtf8);
  published
    /// a better prompt is proposed, with 4k executions and 3k sessions a case
    procedure Improves;
    /// no session ever reads a reserved case, nor an expected answer
    procedure EvidenceIsolation;
    /// a selection which fell back proposes nothing
    procedure NoPromotionOnFallback;
    /// a proposal which is not a prompt, or the model which fails
    procedure FailedSessions;
    /// a candidate which loses a reserved case is not kept
    procedure Regression;
    /// a candidate has to answer more reserved cases than the present prompt
    procedure StrictImprovement;
    /// the calls of everyone are counted, and never go over their limit
    procedure GlobalBudget;
    /// one case never takes more than its share
    procedure TaskBound;
    /// stopped before it starts, it calls nobody
    procedure Cancellation;
    /// the sessions have no tool, and a call of one is a failure
    procedure TextOnly;
    /// the report only has its members, and no failure as the model said it
    procedure Report;
    /// what the cases of a campaign have to be
    procedure Inputs;
    /// the whole campaign over stored cases, as the service starts it
    procedure WholeCampaign;
  end;


implementation

const
  BASE_PROMPT = 'Answer briefly.';
  NEW_PROMPT = 'Always answer in upper case.';
  // what one case to learn from costs when nothing is tried again
  TASK_CALLS = 16;

{ TCampaignClient }

function TCampaignClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
var
  sys, user, said: RawUtf8;
  session, long: boolean;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.FinishReason := lfrStop;
  if aRequest.Messages <> nil then
  begin
    if aRequest.Messages[0].Role = lrSystem then
      sys := aRequest.Messages[0].Content;
    user := aRequest.Messages[high(aRequest.Messages)].Content;
  end;
  session := sys = CAMPAIGN_SESSION_PROMPT;
  long := false;
  fSafe.Lock;
  try
    inc(Requests);
    if aRequest.Tools <> nil then
      Tooled := true;
    if session then
    begin
      inc(Sessions);
      Append(Seen, user, #10);
      if (Reply = crLong) and
         not fLong then
      begin
        fLong := true;
        long := true;
      end;
    end;
  finally
    fSafe.UnLock;
  end;
  if not session then
  begin
    // an agent at work
    said := SplitRight(TrimU(user), ' ');
    if PosEx('upper case', sys) > 0 then
      said := UpperCaseU(said);
    result.Content := said;
    exit;
  end;
  if Reply = crDown then
    ELlmClient.RaiseU('model down with its private words');
  if Reply = crTool then
  begin
    SetLength(result.ToolCalls, 1);
    result.ToolCalls[0].Id := 'c';
    result.ToolCalls[0].Name := 'write_file';
    result.ToolCalls[0].ArgumentsJson := '{}';
    result.FinishReason := lfrToolCalls;
  end
  else if PosEx('Choose exactly one of', user) > 0 then
    if Reply = crNoChoice then
      result.Content := 'They are all fine.'
    else
      result.Content := '<why>It does what was asked.</why>'#10 +
        '```choice'#10'A'#10'```'
  else if PosEx('context/adoption.json', user) > 0 then
    result.Content := '<edits>'#10'component: AGENTS.md'#10 +
      'change: asks for upper case'#10'verdict: helped'#10'</edits>'#10 +
      '<experience>'#10'cue: When a word is asked for'#10 +
      'lesson: Say it in upper case.'#10 +
      'evidence: The execution of the new prompt shouted the word.'#10 +
      'confidence: high'#10'</experience>'
  else if long then
    result.Content := '<notes>much more</notes><prompt>' +
      RawUtf8OfChar('x', 9000) + '</prompt>'
  else
    case Reply of
      crNoPrompt:
        result.Content := '<notes>nothing to change</notes>';
      crSame:
        result.Content := '<notes>kept</notes><prompt>' + BASE_PROMPT +
          '</prompt>';
    else
      result.Content := '<notes>The agent did not shout.</notes>'#10 +
        '<prompt>'#10 + NEW_PROMPT + #10'</prompt>';
    end;
end;

procedure TCampaignClient.ChatStream(const aRequest: TLlmChatRequest;
  const aOnDelta: TLlmStreamDeltaEvent);
begin
  ELlmClient.RaiseU('not used');
end;

function TCampaignClient.Config: TLlmProviderConfig;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
end;


{ TCampaignBench }

constructor TCampaignBench.Create(const aTasks: array of RawUtf8;
  const aBudget: ICampaignBudget);
begin
  inherited Create;
  fTasks := TRawUtf8DynArrayFrom(aTasks);
  fBudget := aBudget;
end;

function TCampaignBench.Name: RawUtf8;
begin
  result := 'words';
end;

function TCampaignBench.Identity: RawUtf8;
begin
  result := 'test';
end;

function TCampaignBench.Surface: TSurface;
begin
  result := HarnessSurface(skCodex);
end;

function TCampaignBench.Tasks: TRawUtf8DynArray;
begin
  result := fTasks;
end;

function TCampaignBench.DomainOf(const aTask: RawUtf8): RawUtf8;
begin
  result := 'words';
end;

function TCampaignBench.TaskPrompt(const aTask: RawUtf8): RawUtf8;
begin
  result := 'Say ' + aTask;
end;

procedure TCampaignBench.TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
begin
end;

function TCampaignBench.Prompts(const aTask: RawUtf8): TWorkPrompts;
begin
  result := WorkPrompts('say the word which is asked for');
end;

function TCampaignBench.SecretFiles: TRawUtf8DynArray;
begin
  result := nil;
end;

procedure TCampaignBench.BaseHarness(aHarness: TFileTree);
begin
  aHarness.Write('AGENTS.md', BASE_PROMPT);
end;

function TCampaignBench.ValidateHarness(aHarness: TFileTree): RawUtf8;
begin
  result := '';
end;

function TCampaignBench.AllowSubAgents: boolean;
begin
  result := false;
end;

function TCampaignBench.ReservedScripts: TRawUtf8DynArray;
begin
  result := nil;
end;

procedure TCampaignBench.Execute(const aTask: RawUtf8; aHarness: TFileTree;
  aRollout: TRollout; const aCancel: ICancelToken);
var
  n, i: integer;
  prompt: RawByteString;
  said: RawUtf8;
begin
  n := InterlockedIncrement(fActive);
  try
    if n > MaxActive then
      MaxActive := n;
    for i := 0 to Greedy do
      fBudget.Charge;
    if InterlockedIncrement(Executed) = FailAt then
      EHarness.RaiseU('failed execution');
    aHarness.Read('AGENTS.md', prompt);
    said := aTask;
    if PosEx('upper case', prompt) > 0 then
      said := UpperCaseU(said);
    aRollout.Files.Write('answer.md', said);
    aRollout.Trajectory := Join(['[REQUEST]'#10'Say ', aTask,
      #10#10'[AGENT]'#10, said, #10]);
    aRollout.Delivered := true;
  finally
    InterlockedDecrement(fActive);
  end;
end;

function TCampaignBench.ScoreIdentity(const aTask: RawUtf8): RawUtf8;
begin
  result := '';
end;

procedure TCampaignBench.Score(const aTask: RawUtf8; aRollout: TRollout;
  const aCancel: ICancelToken; var aGrade: TGrade);
begin
  EHarness.RaiseU('a campaign judges by itself');
end;


{ TTestGraphCampaign }

procedure TTestGraphCampaign.MethodCleanUp;
begin
  VarClear(fReport);
  fTrainRef := nil;
  fHeldRef := nil;
  fTrain := nil;
  fHeld := nil;
  FreeAndNil(fCampaign);
  fClientRef := nil;
  fClient := nil;
  fBudget := nil;
  fCancel := nil;
end;

procedure TTestGraphCampaign.Start(aReply: TCampaignReply;
  const aTrain, aHeld: array of RawUtf8; aLimit: integer);
begin
  MethodCleanUp;
  fClient := TCampaignClient.Create;
  fClientRef := fClient;
  fClient.Reply := aReply;
  fBudget := NewCampaignBudget(aLimit);
  fCancel := TCancelToken.Create;
  fCampaign := TCampaign.Create(fClientRef, 'tiny.gguf', fBudget, fCancel);
  fTrain := TCampaignBench.Create(aTrain, fCampaign.Budget);
  fTrainRef := fTrain;
  fHeld := TCampaignBench.Create(aHeld, fCampaign.Budget);
  fHeldRef := fHeld;
end;

function TTestGraphCampaign.Go(const aExpected: variant): PDocVariantData;
begin
  fReport := fCampaign.Run(fTrainRef, fHeldRef, aExpected);
  result := _Safe(fReport);
  CheckEqual(result^.I['calls'], fBudget.Calls, 'every call is told');
  Check(fBudget.Calls <= fBudget.Limit, 'never over the limit');
  CheckEqual(result^.U['baselinePrompt'], BASE_PROMPT);
end;

procedure TTestGraphCampaign.Refused(aReport: PDocVariantData;
  const aWhy: RawUtf8);
begin
  Check(not aReport^.B['eligible'], aWhy);
  Check(aReport^.B['fallback'], aWhy);
  CheckEqual(aReport^.U['systemPrompt'], '', aWhy);
  Check(aReport^.U['reason'] <> '', aWhy);
  CheckEqual(fHeld.Executed, 0, 'no reserved case is spent for nothing');
end;

procedure TTestGraphCampaign.Improves;
var
  r: PDocVariantData;
begin
  Start(crGood, ['hello', 'thanks'], ['bye', 'quiet'], 100);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Check(r^.B['eligible'], r^.U['reason']);
  Check(not r^.B['fallback']);
  Check(PosEx(NEW_PROMPT, r^.U['systemPrompt']) > 0, r^.U['systemPrompt']);
  CheckEqual(r^.I['baselineWins'], 0);
  CheckEqual(r^.I['candidateWins'], 2);
  CheckEqual(r^.I['regressions'], 0);
  Check(r^.I['baselineMs'] >= 0);
  Check(r^.I['candidateMs'] >= 0);
  // by case: 4k executions, 3k sessions, one blind selection and its lesson
  CheckEqual(CAMPAIGN_K, 2);
  CheckEqual(fTrain.Executed, 2 * 4 * CAMPAIGN_K);
  CheckEqual(fClient.Sessions, 2 * (3 * CAMPAIGN_K + 2));
  CheckEqual(fClient.Requests, fClient.Sessions, 'the bench calls no model');
  // each reserved case once with each prompt
  CheckEqual(fHeld.Executed, 2 * 2);
  CheckEqual(fBudget.Calls, 2 * TASK_CALLS + 4);
  CheckEqual(CampaignCallsNeeded(2, 2), 2 * TASK_CALLS + 4);
  CheckEqual(fTrain.MaxActive, 1, 'one call at a time');
  CheckEqual(fHeld.MaxActive, 1);
  // the selector saw anonymous outputs, never where they come from
  Check(PosEx('context/candidates/A.md', fClient.Seen) > 0);
  Check(PosEx('context/candidates/agg', fClient.Seen) = 0);
  // the second case knows what the first one taught
  Check(PosEx('context/library/INDEX.md', fClient.Seen) > 0);
end;

procedure TTestGraphCampaign.EvidenceIsolation;
var
  r: PDocVariantData;
begin
  Start(crGood, ['hello'], ['bye', 'quiet'], 100);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Check(r^.B['eligible'], r^.U['reason']);
  Check(PosEx('Say hello', fClient.Seen) > 0, 'the case to learn from');
  Check(PosEx('Say bye', fClient.Seen) = 0, 'a reserved case');
  Check(PosEx('Say quiet', fClient.Seen) = 0, 'a reserved case');
  Check(PosEx('BYE', fClient.Seen) = 0, 'an expected answer');
  Check(PosEx('QUIET', fClient.Seen) = 0, 'an expected answer');
  CheckEqual(fHeld.Executed, 4, 'only compared, never improved');
end;

procedure TTestGraphCampaign.NoPromotionOnFallback;
var
  r: PDocVariantData;
begin
  Start(crNoChoice, ['hello', 'thanks'], ['bye'], 100);
  r := Go(_ObjFast(['bye', 'BYE']));
  // the outputs were good, and nobody chose one
  Refused(r, 'no choice');
  CheckEqual(fTrain.Executed, 4 * CAMPAIGN_K, 'the next case is not started');
end;

procedure TTestGraphCampaign.FailedSessions;
var
  i: integer;
begin
  for i := 1 to 4 * CAMPAIGN_K do
  begin
    Start(crGood, ['hello'], ['bye'], 100);
    fTrain.FailAt := i;
    Refused(Go(_ObjFast(['bye', 'BYE'])), 'incomplete learning evidence');
  end;
  Start(crGood, ['hello'], ['bye'], 100);
  fHeld.FailAt := 1;
  Check(not Go(_ObjFast(['bye', 'BYE']))^.B['eligible']);
  Start(crGood, ['hello'], ['one'#10'two'], 100);
  Check(Go(_ObjFast(['one'#10'two', 'ONE'#13#10'TWO']))^.B['eligible']);
  Start(crNoPrompt, ['hello'], ['bye'], 100);
  Refused(Go(_ObjFast(['bye', 'BYE'])), 'no prompt');
  Start(crDown, ['hello'], ['bye'], 100);
  Refused(Go(_ObjFast(['bye', 'BYE'])), 'model down');
  Check(fClient.Sessions > 0);
  CheckEqual(fBudget.Calls, fClient.Sessions + fTrain.Executed,
    'a call which failed is counted');
end;

procedure TTestGraphCampaign.Regression;
var
  r: PDocVariantData;
begin
  Start(crGood, ['hello'], ['bye', 'quiet'], 100);
  // the present prompt answers "quiet" as expected, the candidate shouts it
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'quiet']));
  Check(not r^.B['eligible']);
  Check(not r^.B['fallback'], 'a candidate was chosen');
  CheckEqual(r^.I['baselineWins'], 1);
  CheckEqual(r^.I['candidateWins'], 1);
  CheckEqual(r^.I['regressions'], 1);
  // as many more as it lost is still a loss
  Start(crGood, ['hello'], ['bye', 'quiet', 'night'], 100);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'quiet', 'night', 'NIGHT']));
  CheckEqual(r^.I['candidateWins'], 2);
  CheckEqual(r^.I['baselineWins'], 1);
  CheckEqual(r^.I['regressions'], 1);
  Check(not r^.B['eligible'], 'more cases, and one lost');
end;

procedure TTestGraphCampaign.StrictImprovement;
var
  r: PDocVariantData;
begin
  // neither prompt gives what is expected
  Start(crGood, ['hello'], ['bye'], 100);
  r := Go(_ObjFast(['bye', 'Bye']));
  Check(not r^.B['eligible']);
  CheckEqual(r^.I['baselineWins'], 0);
  CheckEqual(r^.I['candidateWins'], 0);
  CheckEqual(r^.I['regressions'], 0);
  // the judge is exact, but for the spaces around
  Start(crGood, ['hello'], ['bye'], 100);
  r := Go(_ObjFast(['bye', ' BYE'#10]));
  Check(r^.B['eligible'], r^.U['reason']);
  // the candidate is the prompt of the agent: nothing to compare
  Start(crSame, ['hello'], ['bye'], 100);
  r := Go(_ObjFast(['bye', 'bye']));
  Check(not r^.B['eligible']);
  Check(not r^.B['fallback']);
  CheckEqual(fHeld.Executed, 0);
  CheckEqual(r^.I['candidateWins'], 0);
end;

procedure TTestGraphCampaign.GlobalBudget;
var
  r: PDocVariantData;
  needed: integer;
begin
  needed := CampaignCallsNeeded(2, 2);
  // not enough for all the cases: nobody is called
  Start(crGood, ['hello', 'thanks'], ['bye', 'quiet'], needed - 1);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Refused(r, 'too small');
  CheckEqual(fBudget.Calls, 0);
  CheckEqual(fClient.Requests, 0);
  CheckEqual(fTrain.Executed, 0);
  // just enough
  Start(crGood, ['hello', 'thanks'], ['bye', 'quiet'], needed);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Check(r^.B['eligible'], r^.U['reason']);
  CheckEqual(fBudget.Calls, needed);
  // one proposal had to be written again: the last call is refused, and the
  // comparison which is not whole proposes nothing
  Start(crLong, ['hello', 'thanks'], ['bye', 'quiet'], needed);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Check(not r^.B['eligible']);
  Check(not r^.B['fallback']);
  CheckEqual(fBudget.Calls, needed);
  CheckEqual(fClient.Sessions, 2 * (3 * CAMPAIGN_K + 2) + 1);
  CheckEqual(fHeld.Executed, 3);
  // with one call more, it is whole
  Start(crLong, ['hello', 'thanks'], ['bye', 'quiet'], needed + 1);
  r := Go(_ObjFast(['bye', 'BYE', 'quiet', 'QUIET']));
  Check(r^.B['eligible'], r^.U['reason']);
  CheckEqual(fBudget.Calls, needed + 1);
end;

procedure TTestGraphCampaign.TaskBound;
var
  r: PDocVariantData;
begin
  Start(crGood, ['hello'], ['bye'], 1000);
  // out of a case, nobody may call
  try
    fCampaign.Budget.Charge;
    Check(false, 'should raise');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph), E.ClassName);
  end;
  CheckEqual(fBudget.Calls, 0);
  CheckEqual(fCampaign.Budget.Limit, 1000);
  // an execution which asks for more and more calls
  fTrain.Greedy := 500;
  r := Go(_ObjFast(['bye', 'BYE']));
  Refused(r, 'greedy');
  CheckEqual(fBudget.Calls, CAMPAIGN_TASK_CALLS, 'the share of one case');
  CheckEqual(fCampaign.Budget.Calls, fBudget.Calls);
  CheckEqual(fClient.Requests, 0);
  // and a reserved case has two of them
  Start(crGood, ['hello'], ['bye'], 1000);
  fHeld.Greedy := 500;
  r := Go(_ObjFast(['bye', 'BYE']));
  Check(not r^.B['eligible']);
  CheckEqual(fBudget.Calls, TASK_CALLS + CAMPAIGN_HOLDOUT_CALLS);
  CheckEqual(fHeld.Executed, 0);
end;

procedure TTestGraphCampaign.Cancellation;
var
  r: PDocVariantData;
begin
  Start(crGood, ['hello'], ['bye'], 100);
  fCancel.Cancel;
  r := Go(_ObjFast(['bye', 'BYE']));
  Refused(r, 'stopped');
  CheckEqual(fBudget.Calls, 0);
  CheckEqual(fClient.Requests, 0);
  CheckEqual(fTrain.Executed, 0);
end;

procedure TTestGraphCampaign.TextOnly;
var
  files: TFileTree;
begin
  files := TFileTree.Create;
  try
    files.Write('context/harness/AGENTS.md', StringOfChar('x', 7100) + 'LAST');
    Check(PosEx('LAST', PrintFiles(files)) > 0, 'the complete prompt');
    files.Write('context/harness/AGENTS.md', StringOfChar('x', 49000));
    try
      PrintFiles(files);
      Check(false, 'oversize prompt');
    except
      on E: EGraph do
        Check(true);
    end;
  finally
    files.Free;
  end;
  Start(crGood, ['hello'], ['bye'], 100);
  Check(Go(_ObjFast(['bye', 'BYE']))^.B['eligible']);
  Check(not fClient.Tooled, 'no tool is ever given');
  Start(crTool, ['hello'], ['bye'], 100);
  Refused(Go(_ObjFast(['bye', 'BYE'])), 'a tool was called');
  Check(not fClient.Tooled);
end;

procedure TTestGraphCampaign.Report;
var
  r: PDocVariantData;
  json: RawUtf8;
  i: PtrInt;
const
  MEMBERS: array[0..10] of RawUtf8 = (
    'systemPrompt', 'baselinePrompt', 'eligible', 'fallback', 'calls',
    'baselineWins', 'candidateWins', 'regressions', 'baselineMs',
    'candidateMs', 'reason');
begin
  Start(crDown, ['hello'], ['bye'], 100);
  r := Go(_ObjFast(['bye', 'BYE']));
  CheckEqual(r^.Count, length(MEMBERS));
  for i := 0 to high(MEMBERS) do
    Check(r^.Exists(MEMBERS[i]), MEMBERS[i]);
  json := r^.ToJson;
  Check(PosEx('model down', json) = 0, 'a failure as it was said');
  Check(PosEx('private words', json) = 0);
  Check(PosEx('Say ', json) = 0, 'the request of a case');
  Check(PosEx('BYE', json) = 0, 'an expected answer');
  Start(crGood, ['hello'], ['bye'], 100);
  r := Go(_ObjFast(['bye', 'BYE']));
  CheckEqual(r^.Count, length(MEMBERS));
  json := r^.ToJson;
  Check(PosEx('Say ', json) = 0);
  Check(PosEx('BYE', json) = 0);
  Check(PosEx('hello', json) = 0);
end;

function NewCase(aId: Int64; const aWord, aExpected: RawUtf8;
  aHoldout: boolean): variant;
begin
  result := _ObjFast([
    'id', aId,
    'run', 100 + aId,
    'node', 'clerk',
    'domain', 'words',
    'holdout', aHoldout,
    'agent', 'clerk',
    'version', 1,
    'prompt', 'Say ' + aWord,
    'definition', _ObjFast([
      'provider', 'this computer',
      'model', 'tiny.gguf',
      'systemPrompt', BASE_PROMPT]),
    'expected', aExpected]);
end;

procedure TTestGraphCampaign.Invalid(const aCases: variant; const aWhy: RawUtf8);
begin
  try
    RunCampaign(aCases, fClientRef, fBudget, fCancel);
    Check(false, aWhy);
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph), aWhy);
  end;
  CheckEqual(fBudget.Calls, 0, aWhy);
  CheckEqual(fClient.Requests, 0, aWhy);
end;

procedure TTestGraphCampaign.Inputs;
var
  one, other: variant;
begin
  Start(crGood, [], [], 100);
  Invalid(_ObjFast([]), 'not a list');
  Invalid(_ArrFast([]), 'no case');
  Invalid(_ArrFast([1, 2]), 'numbers are not cases');
  Invalid(_ArrFast([NewCase(1, 'hello', 'HELLO', false)]), 'nothing reserved');
  Invalid(_ArrFast([NewCase(1, 'bye', 'BYE', true)]), 'nothing to learn from');
  Invalid(_ArrFast([NewCase(1, 'hello', '', false),
    NewCase(2, 'bye', '', true)]), 'a reserved case with no answer');
  Invalid(_ArrFast([NewCase(1, 'hello', '', false),
    NewCase(1, 'bye', 'BYE', true)]), 'the same case twice');
  Invalid(_ArrFast([NewCase(0, 'hello', '', false),
    NewCase(2, 'bye', 'BYE', true)]), 'a case with no number');
  one := NewCase(1, 'hello', '', false);
  _Safe(one)^.U['prompt'] := '';
  Invalid(_ArrFast([one, NewCase(2, 'bye', 'BYE', true)]), 'no request');
  other := NewCase(2, 'bye', 'BYE', true);
  _Safe(other)^.U['agent'] := 'someone else';
  Invalid(_ArrFast([NewCase(1, 'hello', '', false), other]), 'two agents');
  other := NewCase(2, 'bye', 'BYE', true);
  _Safe(other)^.I['version'] := 2;
  Invalid(_ArrFast([NewCase(1, 'hello', '', false), other]), 'two versions');
  other := NewCase(2, 'bye', 'BYE', true);
  _Safe(other)^.U['domain'] := 'letters';
  Invalid(_ArrFast([NewCase(1, 'hello', '', false), other]), 'two domains');
  // nobody to call, or nothing to count the calls
  try
    RunCampaign(_ArrFast([NewCase(1, 'hello', '', false),
      NewCase(2, 'bye', 'BYE', true)]), nil, fBudget, fCancel);
    Check(false, 'no model');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
  try
    RunCampaign(_ArrFast([NewCase(1, 'hello', '', false),
      NewCase(2, 'bye', 'BYE', true)]), fClientRef, nil, fCancel);
    Check(false, 'no budget');
  except
    on E: Exception do
      Check(E.InheritsFrom(EGraph));
  end;
  CheckEqual(fClient.Requests, 0);
end;

procedure TTestGraphCampaign.WholeCampaign;
var
  r: PDocVariantData;
  cases: variant;
begin
  Start(crGood, [], [], 100);
  // what is expected of a case to learn from is never read: it is not BYE
  cases := _ArrFast([
    NewCase(11, 'hello', 'TRAIN-KEY-1', false),
    NewCase(12, 'thanks', 'TRAIN-KEY-2', false),
    NewCase(13, 'bye', 'BYE', true),
    NewCase(14, 'quiet', 'QUIET', true)]);
  fReport := RunCampaign(cases, fClientRef, fBudget, fCancel);
  r := _Safe(fReport);
  Check(r^.B['eligible'], r^.U['reason']);
  Check(not r^.B['fallback']);
  Check(PosEx(NEW_PROMPT, r^.U['systemPrompt']) > 0, r^.U['systemPrompt']);
  Check(PosEx(BASE_PROMPT, r^.U['baselinePrompt']) > 0);
  CheckEqual(r^.I['baselineWins'], 0);
  CheckEqual(r^.I['candidateWins'], 2);
  CheckEqual(r^.I['regressions'], 0);
  CheckEqual(r^.I['calls'], fBudget.Calls);
  CheckEqual(fBudget.Calls, CampaignCallsNeeded(2, 2));
  CheckEqual(fClient.Requests, fBudget.Calls, 'charged before each call');
  CheckEqual(fClient.Sessions, 2 * (3 * CAMPAIGN_K + 2));
  Check(not fClient.Tooled);
  // the sessions read the cases to learn from, and nothing else
  Check(PosEx('Say hello', fClient.Seen) > 0);
  Check(PosEx('TRAIN-KEY', fClient.Seen) = 0, 'an expected answer');
  Check(PosEx('Say bye', fClient.Seen) = 0, 'a reserved case');
  Check(PosEx('Say quiet', fClient.Seen) = 0, 'a reserved case');
  Check(PosEx('BYE', fClient.Seen) = 0);
  // the cases of the caller are as they were
  CheckEqual(_Safe(_Safe(cases)^.Values[0])^.U['expected'], 'TRAIN-KEY-1');
  // stopped, it calls nobody
  Start(crGood, [], [], 100);
  fCancel.Cancel;
  fReport := RunCampaign(cases, fClientRef, fBudget, fCancel);
  Check(not _Safe(fReport)^.B['eligible']);
  CheckEqual(fBudget.Calls, 0);
  CheckEqual(fClient.Requests, 0);
end;

end.
