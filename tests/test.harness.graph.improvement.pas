/// regression tests of the campaigns which improve a published agent
unit test.harness.graph.improvement;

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
  mormot.ai.llm.types,
  mormot.ai.llm.sse,
  mormot.ai.llm,
  harness.dom.agent,
  harness.dom.agent.definition,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.improvement,
  harness.app.session,
  harness.app.stage,
  harness.app.nodes,
  harness.app.nodes.agent,
  harness.app.agent.version,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.improvement,
  test.harness.graph.agents;

type
  /// a model which always gives the same answer, and calls nobody
  TSteadyClient = class(TInterfacedObject, ILlmClient)
  public
    Answer: RawUtf8;
    DelayMs: integer;
    Asked: integer;
    // ILlmClient methods
    function ChatComplete(const aRequest: TLlmChatRequest): TLlmChatResponse;
    procedure ChatStream(const aRequest: TLlmChatRequest;
      const aOnDelta: TLlmStreamDeltaEvent);
    function Config: TLlmProviderConfig;
  end;

  /// the service with a campaign which is played: what it charges, how long
  // it takes, what it reports and whether it fails are said by the test
  TScriptedImprovement = class(TImprovementService)
  public
    /// how many inferences the campaign asks its budget for
    Steps: integer;
    DelayMs: integer;
    /// how many were made
    Ran: integer;
    Fail: boolean;
    HadClient, CanCancelRequest: boolean;
    Report: variant;
    /// the cases the campaign was given
    Seen: variant;
  protected
    function Campaign(const aCases: variant; const aClient: ILlmClient;
      const aBudget: ICampaignBudget; const aCancel: ICancelToken): variant;
      override;
  end;

  /// the campaigns of harness.serv.improvement: inputs, owners, lifecycle
  TTestGraphImprovement = class(TSynTestCase)
  protected
    fFile: TFileName;
    fDb: THarnessDatabase;
    fClient: TSteadyClient;
    fKeep: ILlmClient;
    fProviders: TFakeProviders;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fRegistry: TNodeRegistry;
    fWriter: TAgentWriter;
    fSvc: TScriptedImprovement;
    fRuns: integer;
    procedure Open;
    procedure Shut;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    function Definition(const aPrompt: RawUtf8): variant;
    /// store a new version of an agent, approved and published
    function Publish(const aUser, aName: RawUtf8;
      const aDefinition: variant): integer;
    /// a case as the capture of a run would have stored it
    function NewCase(const aUser, aPrompt: RawUtf8; aHoldout: boolean;
      const aDomain: RawUtf8 = 'weather';
      const aAgent: RawUtf8 = 'helper'): Int64;
    function Ids(const aIds: array of Int64): variant;
    /// a campaign of two training cases and one held-out case
    function NewCampaign(const aUser: RawUtf8; aMaxCalls: integer = 20): Int64;
    function Played(const aCandidate: RawUtf8; aEligible,
      aFallback: boolean): variant;
    /// the state of a campaign once it does not run any more
    function Wait(const aUser: RawUtf8; aCampaign: Int64): RawUtf8;
    function State(const aUser: RawUtf8; aCampaign: Int64): RawUtf8;
    function Calls(const aUser: RawUtf8; aCampaign: Int64): integer;
    /// true if it is refused with an EGraph
    function NoCapture(const aUser: RawUtf8; aRun: Int64; const aNode, aDomain,
      aExpected: RawUtf8): boolean;
    function NoCampaign(const aUser: RawUtf8; const aCases: variant;
      aMaxCalls: integer): boolean;
    function NoStart(const aUser: RawUtf8; aCampaign: Int64): boolean;
    function NoResults(const aUser: RawUtf8; aCampaign: Int64): boolean;
    function NoCompare(const aUser: RawUtf8; aCampaign: Int64): boolean;
    function NoVersion(const aUser: RawUtf8; aCampaign: Int64): boolean;
    function NoDeleteCase(const aUser: RawUtf8; aCase: Int64): boolean;
    function NoDeleteCampaign(const aUser: RawUtf8; aCampaign: Int64): boolean;
    /// nothing private is in what a user is given
    procedure Shown(const aValue: variant; const aWhat: RawUtf8);
  published
    /// what is refused before anything is read or stored
    procedure Inputs;
    /// the cases of a campaign are of one agent, one version, one domain
    procedure SameSource;
    /// only a model of this computer which is told a text, with no tool
    procedure Settings;
    /// a case whose agent was published again is not used any more
    procedure StaleSource;
    /// the cases and the campaigns of a user are the ones of nobody else
    procedure Owners;
    /// a campaign runs in the background, and is followed
    procedure Lifecycle;
    /// no inference is made over the budget, and none is forgotten
    procedure Budget;
    procedure Cancellation;
    /// what a process left as running is stopped, and may be started again
    procedure Restart;
    /// a failure says nothing of what failed
    procedure Failure;
    /// the candidate becomes a draft which a user approves, or nothing
    procedure Candidate;
    /// the candidate of an agent which changed since is not written
    procedure CandidateStale;
    /// a user forgets its own cases and campaigns, one at a time
    procedure Deletion;
    /// a case from the run of a graph, and the campaign of harness.app.campaign
    procedure Capture;
  end;


implementation

const
  BASE = 'You answer in one short sentence.';
  BETTER = 'You answer in one short sentence, and you name the place.';
  MODEL = 'small.gguf';
  /// what no answer of the service may have
  HIDDEN = 'PRIVATE';
  REPORT_MEMBERS: array[0..10] of RawUtf8 = (
    'systemPrompt', 'baselinePrompt', 'eligible', 'fallback', 'calls',
    'baselineWins', 'candidateWins', 'regressions', 'baselineMs',
    'candidateMs', 'reason');
  SUMMARY_MEMBERS: array[0..7] of RawUtf8 = (
    'id', 'state', 'agent', 'version', 'domain', 'maxCalls', 'calls',
    'eligible');
  CASE_MEMBERS: array[0..6] of RawUtf8 = (
    'id', 'run', 'node', 'domain', 'holdout', 'agent', 'version');


{ TSteadyClient }

function TSteadyClient.ChatComplete(
  const aRequest: TLlmChatRequest): TLlmChatResponse;
begin
  LockedInc32(@Asked);
  if DelayMs > 0 then
    SleepHiRes(DelayMs);
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Content := Answer;
  result.FinishReason := lfrStop;
  result.Usage.PromptTokens := 10;
  result.Usage.CompletionTokens := 5;
  result.Usage.TotalTokens := 15;
end;

procedure TSteadyClient.ChatStream(const aRequest: TLlmChatRequest;
  const aOnDelta: TLlmStreamDeltaEvent);
var
  r: TLlmChatResponse;
  d: TLlmStreamDelta;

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
  d.ContentDelta := r.Content;
  Send;
  d.FinishReason := 'stop';
  Send;
  d.HasUsage := true;
  d.Usage := r.Usage;
  Send;
  d.Done := true;
  Send;
end;

function TSteadyClient.Config: TLlmProviderConfig;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
end;


{ TScriptedImprovement }

function TScriptedImprovement.Campaign(const aCases: variant;
  const aClient: ILlmClient; const aBudget: ICampaignBudget;
  const aCancel: ICancelToken): variant;
var
  i, left: integer;
begin
  Seen := aCases;
  HadClient := aClient <> nil;
  CanCancelRequest := Supports(aCancel, ILlmCancel);
  for i := 1 to Steps do
  begin
    if aCancel.Cancelled then
      EGraph.RaiseU('cancelled');
    // before the inference, as a campaign does
    aBudget.Charge;
    LockedInc32(@Ran);
    left := DelayMs;
    while (left > 0) and
          not aCancel.Cancelled do
    begin
      SleepHiRes(10);
      dec(left, 10);
    end;
  end;
  if Fail then
    EGraph.RaiseUtf8('% failure of the model at C:\models\%', [HIDDEN, MODEL]);
  result := Report;
end;


{ TTestGraphImprovement }

procedure TTestGraphImprovement.Open;
begin
  fDb := THarnessDatabase.Create(fFile);
  fClient := TSteadyClient.Create;
  fClient.Answer := 'It rains in Brest.';
  fKeep := fClient;
  fProviders := TFakeProviders.Create;
  fProviders.Script := fKeep;
  fRunner := TAgentRunner.Create(fKeep);
  fStage := TAgentStage.Create(fRunner, fDb.Trees, fDb.Sessions);
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, fStage, nil, fProviders.Client);
  fWriter := TAgentWriter.Create(fDb.AgentVersions, fDb.Trees);
  fSvc := TScriptedImprovement.Create(fDb, fWriter, fRegistry);
  fSvc.Steps := 4;
  fSvc.Report := Played(BETTER, true, false);
end;

procedure TTestGraphImprovement.Shut;
begin
  FreeAndNil(fSvc);
  FreeAndNil(fWriter);
  FreeAndNil(fRegistry);
  FreeAndNil(fStage);
  FreeAndNil(fRunner);
  FreeAndNil(fProviders);
  fKeep := nil;
  fClient := nil;
  FreeAndNil(fDb);
end;

procedure TTestGraphImprovement.MethodSetup;
begin
  fFile := TemporaryFileName;
  fRuns := 0;
  Open;
  Publish('', 'helper', Definition(BASE));
end;

procedure TTestGraphImprovement.MethodCleanUp;
begin
  Shut;
  DeleteFile(fFile);
end;

function TTestGraphImprovement.Definition(const aPrompt: RawUtf8): variant;
begin
  result := _ObjFast([
    'model', MODEL,
    'provider', AGENT_PROVIDER_LOCAL,
    'systemPrompt', aPrompt]);
end;

function TTestGraphImprovement.Publish(const aUser, aName: RawUtf8;
  const aDefinition: variant): integer;
var
  row: variant;
begin
  result := 0;
  row := fWriter.LoadAgent(aUser, aName, 0);
  if not VarIsEmptyOrNull(row) then
    result := _Safe(row)^.I['version'];
  result := fWriter.SaveAgentVersion(aUser, aName, aDefinition, result);
  fWriter.ApproveAgentVersion(aUser, aName, result);
  fWriter.PublishAgent(aUser, aName, result);
end;

function TTestGraphImprovement.NewCase(const aUser, aPrompt: RawUtf8;
  aHoldout: boolean; const aDomain, aAgent: RawUtf8): Int64;
var
  row: variant;
begin
  // what is published now, as the capture of a run reads it
  row := fWriter.Resolve(aUser, aAgent, 0);
  inc(fRuns);
  result := fDb.Improvements.AddCase(aUser, _ObjFast([
    'run', fRuns,
    'node', 'w',
    'domain', aDomain,
    'holdout', aHoldout,
    'agent', aAgent,
    'version', _Safe(row)^.I['version'],
    'prompt', FormatUtf8('% prompt: %', [HIDDEN, aPrompt]),
    'definition', _Safe(row)^.GetValueOrNull('definition'),
    'expected', FormatUtf8('% answer to %', [HIDDEN, aPrompt])]));
end;

function TTestGraphImprovement.Ids(const aIds: array of Int64): variant;
var
  i: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  for i := 0 to high(aIds) do
    _Safe(result)^.AddItem(aIds[i]);
end;

function TTestGraphImprovement.NewCampaign(const aUser: RawUtf8;
  aMaxCalls: integer): Int64;
var
  one, two, held: Int64;
begin
  one := NewCase(aUser, 'rain', false);
  two := NewCase(aUser, 'wind', false);
  held := NewCase(aUser, 'snow', true);
  result := _Safe(fSvc.CreateCampaign(aUser, Ids([one, two, held]),
    aMaxCalls))^.I['id'];
  Check(result > 0);
end;

function TTestGraphImprovement.Played(const aCandidate: RawUtf8;
  aEligible, aFallback: boolean): variant;
begin
  result := _ObjFast([
    'systemPrompt', aCandidate,
    'baselinePrompt', BASE,
    'eligible', aEligible,
    'fallback', aFallback,
    'calls', 4,
    'baselineWins', 0,
    'candidateWins', 1,
    'regressions', 0,
    'baselineMs', 12,
    'candidateMs', 11,
    'reason', 'better on the held-out cases',
    // what a campaign should not say, and what nobody is given anyway
    'trace', FormatUtf8('% transcript', [HIDDEN])]);
end;

function TTestGraphImprovement.State(const aUser: RawUtf8;
  aCampaign: Int64): RawUtf8;
begin
  result := _Safe(fSvc.CampaignResults(aUser, aCampaign))^.U['state'];
end;

function TTestGraphImprovement.Calls(const aUser: RawUtf8;
  aCampaign: Int64): integer;
begin
  result := _Safe(fSvc.CampaignResults(aUser, aCampaign))^.I['calls'];
end;

function TTestGraphImprovement.Wait(const aUser: RawUtf8;
  aCampaign: Int64): RawUtf8;
var
  i: integer;
begin
  for i := 1 to 1000 do
  begin
    result := State(aUser, aCampaign);
    if result <> 'running' then
      exit;
    SleepHiRes(10);
  end;
  Check(false, 'the campaign did not end');
end;

function TTestGraphImprovement.NoCapture(const aUser: RawUtf8; aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8): boolean;
begin
  result := false;
  try
    fSvc.CaptureCase(aUser, aRun, aNode, aDomain, aExpected, false);
  except
    on E: EGraph do
    begin
      result := true;
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'capture message');
    end;
  end;
end;

function TTestGraphImprovement.NoCampaign(const aUser: RawUtf8;
  const aCases: variant; aMaxCalls: integer): boolean;
begin
  result := false;
  try
    fSvc.CreateCampaign(aUser, aCases, aMaxCalls);
  except
    on E: EGraph do
    begin
      result := true;
      // why it is refused never repeats a prompt nor an expected answer
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'campaign message');
    end;
  end;
end;

function TTestGraphImprovement.NoStart(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  result := false;
  try
    fSvc.StartCampaign(aUser, aCampaign);
  except
    on E: EGraph do
    begin
      result := true;
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'start message');
    end;
  end;
end;

function TTestGraphImprovement.NoResults(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  result := false;
  try
    fSvc.CampaignResults(aUser, aCampaign);
  except
    on E: EGraph do
      result := true;
  end;
end;

function TTestGraphImprovement.NoCompare(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  result := false;
  try
    fSvc.CompareCandidate(aUser, aCampaign);
  except
    on E: EGraph do
      result := true;
  end;
end;

function TTestGraphImprovement.NoVersion(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  result := false;
  try
    fSvc.CreateCandidateVersion(aUser, aCampaign);
  except
    on E: EGraph do
    begin
      result := true;
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'version message');
    end;
  end;
end;

function TTestGraphImprovement.NoDeleteCase(const aUser: RawUtf8;
  aCase: Int64): boolean;
begin
  result := false;
  try
    fSvc.DeleteImprovementCase(aUser, aCase);
  except
    on E: EGraph do
    begin
      result := true;
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'case message');
    end;
  end;
end;

function TTestGraphImprovement.NoDeleteCampaign(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  result := false;
  try
    fSvc.DeleteCampaign(aUser, aCampaign);
  except
    on E: EGraph do
    begin
      result := true;
      Check(PosEx(HIDDEN, StringToUtf8(E.Message)) = 0, 'campaign message');
    end;
  end;
end;

procedure TTestGraphImprovement.Shown(const aValue: variant;
  const aWhat: RawUtf8);
var
  json: RawUtf8;
begin
  json := VariantSaveJson(aValue);
  Check(PosEx(HIDDEN, json) = 0, aWhat);
  Check(PosEx('"prompt"', json) = 0, aWhat);
  Check(PosEx('"expected"', json) = 0, aWhat);
  Check(PosEx('"definition"', json) = 0, aWhat);
  Check(PosEx('"cases"', json) = 0, aWhat);
end;

procedure TTestGraphImprovement.Inputs;
var
  one, two, held: Int64;
  long: RawUtf8;
  c: variant;
  i: PtrInt;
begin
  // a capture: the run, its node and the domain are said
  Check(NoCapture('', 0, 'w', 'weather', 'x'), 'no run');
  Check(NoCapture('', -3, 'w', 'weather', 'x'), 'negative run');
  Check(NoCapture('', 1, '', 'weather', 'x'), 'no node');
  Check(NoCapture('', 1, '  ', 'weather', 'x'), 'blank node');
  Check(NoCapture('', 1, 'w'#10'x', 'weather', 'x'), 'node of two lines');
  Check(NoCapture('', 1, 'w', '', 'x'), 'no domain');
  Check(NoCapture('', 1, 'w', 'a'#9'b', 'x'), 'domain with a tab');
  Check(NoCapture('', 1, 'w', 'a {{in}}', 'x'), 'domain with a template');
  SetLength(long, 101);
  FillCharFast(pointer(long)^, length(long), ord('d'));
  Check(NoCapture('', 1, 'w', long, 'x'), 'long domain');
  SetLength(long, 300);
  FillCharFast(pointer(long)^, length(long), ord('n'));
  Check(NoCapture('', 1, long, 'weather', 'x'), 'long node');
  SetLength(long, 70000);
  FillCharFast(pointer(long)^, length(long), ord('e'));
  Check(NoCapture('', 1, 'w', 'weather', long), 'long expected answer');
  Check(NoCapture('', 1, 'w', 'weather', 'a'#0'b'), 'expected is no text');
  // a run which is not there
  Check(NoCapture('', 987654, 'w', 'weather', 'x'), 'unknown run');
  CheckEqual(_Safe(fSvc.ListImprovementCases(''))^.Count, 0);
  // a campaign: some identifiers of cases, as numbers, each once
  one := NewCase('', 'rain', false);
  two := NewCase('', 'wind', false);
  held := NewCase('', 'snow', true);
  Check(NoCampaign('', null, 10), 'no cases');
  Check(NoCampaign('', 'text', 10), 'a text');
  Check(NoCampaign('', _ObjFast(['cases', Ids([one, held])]), 10), 'an object');
  Check(NoCampaign('', _ArrFast([]), 10), 'none');
  Check(NoCampaign('', Ids([one]), 10), 'one case');
  Check(NoCampaign('', _ArrFast([Int64ToUtf8(one), held]), 10), 'a text as id');
  Check(NoCampaign('', _ArrFast([one + 0.5, held]), 10), 'a fraction');
  Check(NoCampaign('', _ArrFast([true, held]), 10), 'a boolean');
  Check(NoCampaign('', _ArrFast([null, held]), 10), 'null');
  Check(NoCampaign('', _ArrFast([Ids([one]), held]), 10), 'an array');
  Check(NoCampaign('', Ids([one, 0, held]), 10), 'zero');
  Check(NoCampaign('', Ids([one, -held, held]), 10), 'negative');
  Check(NoCampaign('', Ids([one, held, one]), 10), 'twice');
  Check(NoCampaign('', Ids([one, held, 987654]), 10), 'unknown case');
  Check(NoCampaign('', Ids([one, held]), 0), 'no call');
  Check(NoCampaign('', Ids([one, held]), -1), 'negative calls');
  Check(NoCampaign('', Ids([one, held]), IMPROVEMENT_CALLS_MAX + 1), 'calls');
  c := Ids([]);
  for i := 0 to IMPROVEMENT_CAMPAIGN_CASES do
    _Safe(c)^.AddItem(one + 1000 + i);
  Check(NoCampaign('', c, 10), 'too many cases');
  CheckEqual(_Safe(fSvc.ListCampaigns(''))^.Count, 0, 'nothing was stored');
  // and what is accepted
  c := fSvc.CreateCampaign('', Ids([one, two, held]), IMPROVEMENT_CALLS_MAX);
  Check(_Safe(c)^.I['id'] > 0);
  CheckEqual(_Safe(c)^.U['state'], 'created');
  CheckEqual(_Safe(c)^.U['agent'], 'helper');
  CheckEqual(_Safe(c)^.I['version'], 1);
  CheckEqual(_Safe(c)^.U['domain'], 'weather');
  CheckEqual(_Safe(c)^.I['maxCalls'], IMPROVEMENT_CALLS_MAX);
  CheckEqual(_Safe(c)^.I['calls'], 0);
  Check(not _Safe(c)^.B['eligible']);
  CheckEqual(_Safe(c)^.Count, length(SUMMARY_MEMBERS));
  for i := 0 to high(SUMMARY_MEMBERS) do
    Check(_Safe(c)^.GetValueIndex(SUMMARY_MEMBERS[i]) >= 0, SUMMARY_MEMBERS[i]);
  Shown(c, 'created');
  // a campaign which is not there
  Check(NoStart('', 0));
  Check(NoStart('', -1));
  Check(NoStart('', 987654));
  Check(NoResults('', 987654));
  Check(NoCompare('', 987654));
  Check(NoVersion('', 987654));
  Check(not fSvc.StopCampaign('', _Safe(c)^.I['id']), 'it does not run');
  try
    fSvc.StopCampaign('', 987654);
    Check(false, 'unknown campaign');
  except
    on E: EGraph do
      Check(true);
  end;
end;

procedure TTestGraphImprovement.SameSource;
var
  one, two, held, other: Int64;
begin
  one := NewCase('', 'rain', false);
  two := NewCase('', 'wind', false);
  held := NewCase('', 'snow', true);
  // both sides are needed: what improves, and what it is judged on
  Check(NoCampaign('', Ids([one, two]), 10), 'no held-out case');
  other := NewCase('', 'hail', true);
  Check(NoCampaign('', Ids([held, other]), 10), 'no training case');
  // one domain
  other := NewCase('', 'tide', false, 'sea');
  Check(NoCampaign('', Ids([one, other, held]), 10), 'two domains');
  // one agent
  Publish('', 'other', Definition(BASE));
  other := NewCase('', 'fog', false, 'weather', 'other');
  Check(NoCampaign('', Ids([one, other, held]), 10), 'two agents');
  // what the model is judged on is nothing it was improved with
  other := NewCase('', 'rain', true);
  Check(NoCampaign('', Ids([one, two, other]), 10), 'a prompt of both sides');
  Check(NoCampaign('', Ids([one, held, other]), 10), 'a prompt of both sides');
  // the same prompt twice on one side is only a case which counts twice
  other := NewCase('', 'rain', false);
  Check(not NoCampaign('', Ids([one, other, held]), 10));
  Check(not NoCampaign('', Ids([one, two, held]), 10));
end;

procedure TTestGraphImprovement.Settings;
var
  train, held: Int64;

  procedure Refused(const aMember: RawUtf8; const aValue: variant;
    const aWhat: RawUtf8);
  var
    row, def: variant;
    a, b: Int64;
  begin
    // the same case, with one setting which a campaign does not follow
    row := fWriter.Resolve('', 'helper', 0);
    def := _Safe(row)^.GetValueOrNull('definition');
    def := _JsonFast(VariantSaveJson(def));
    _Safe(def)^.AddOrUpdateValue(aMember, aValue);
    inc(fRuns);
    a := fDb.Improvements.AddCase('', _ObjFast(['run', fRuns, 'node', 'w',
      'domain', 'weather', 'holdout', false, 'agent', 'helper', 'version', 1,
      'prompt', 'one ' + aWhat, 'definition', def, 'expected', 'x']));
    inc(fRuns);
    b := fDb.Improvements.AddCase('', _ObjFast(['run', fRuns, 'node', 'w',
      'domain', 'weather', 'holdout', true, 'agent', 'helper', 'version', 1,
      'prompt', 'two ' + aWhat, 'definition', def, 'expected', 'x']));
    Check(NoCampaign('', Ids([a, b]), 10), aWhat);
    // and beside cases which are sound
    Check(NoCampaign('', Ids([train, b]), 10), aWhat);
    Check(NoCampaign('', Ids([a, held]), 10), aWhat);
  end;

begin
  train := NewCase('', 'rain', false);
  held := NewCase('', 'snow', true);
  Check(not NoCampaign('', Ids([train, held]), 10));
  Refused('provider', AGENT_PROVIDER_OPENAI, 'a provider');
  Refused('provider', '', 'the default provider');
  Refused('provider', AGENT_PROVIDER_ANTHROPIC, 'anthropic');
  Refused('write', true, 'files');
  Refused('allowSubAgents', true, 'sub-agents');
  Refused('harness', '0123456789abcdef0123456789abcdef0123456789abcdef' +
    '0123456789abcdef', 'a harness');
  Refused('providerUrl', 'http://127.0.0.1:8089', 'an address');
  Refused('providerKey', 'KEY', 'a key');
  Refused('maxUsd', 1.5, 'a cost');
  Refused('timeoutMs', 1000, 'a timeout');
  Refused('model', 'gpt', 'no model file');
  Refused('model', '..\small.gguf', 'a path');
  Refused('tools', 'run_command', 'an unknown member');
  Refused('systemPrompt', 7, 'a prompt which is no text');
  CheckEqual(_Safe(fSvc.ListCampaigns(''))^.Count, 1);
end;

procedure TTestGraphImprovement.StaleSource;
var
  train, held, id: Int64;
begin
  train := NewCase('', 'rain', false);
  held := NewCase('', 'snow', true);
  id := _Safe(fSvc.CreateCampaign('', Ids([train, held]), 10))^.I['id'];
  // a draft changes nothing of what is published
  fWriter.SaveAgentVersion('', 'helper', Definition('A draft.'), 1);
  Check(not NoCampaign('', Ids([train, held]), 10), 'a draft');
  // the agent is published again: its cases are the ones of an older agent
  fWriter.ApproveAgentVersion('', 'helper', 2);
  fWriter.PublishAgent('', 'helper', 2);
  Check(NoCampaign('', Ids([train, held]), 10), 'published again');
  Check(NoStart('', id), 'published again');
  CheckEqual(State('', id), 'created');
  CheckEqual(fSvc.Ran, 0, 'nothing was asked');
  // the new cases are the ones of what is published now
  train := NewCase('', 'rain', false);
  held := NewCase('', 'snow', true);
  Check(not NoCampaign('', Ids([train, held]), 10));
end;

procedure TTestGraphImprovement.Owners;
var
  mine, theirs, none, a, b: Int64;
  list: variant;
begin
  Publish('alice', 'helper', Definition(BASE));
  Publish('bob', 'helper', Definition(BASE));
  mine := NewCampaign('alice');
  theirs := NewCampaign('bob');
  none := NewCampaign('');
  // each one has three cases and one campaign
  list := fSvc.ListImprovementCases('alice');
  CheckEqual(_Safe(list)^.Count, 3);
  Shown(list, 'cases');
  CheckEqual(_Safe(fSvc.ListImprovementCases('bob'))^.Count, 3);
  CheckEqual(_Safe(fSvc.ListImprovementCases(''))^.Count, 3);
  CheckEqual(_Safe(fSvc.ListImprovementCases('carol'))^.Count, 0);
  list := fSvc.ListCampaigns('alice');
  if CheckEqual(_Safe(list)^.Count, 1) then
    CheckEqual(_Safe(_Safe(list)^.Values[0])^.I['id'], mine);
  Shown(list, 'campaigns');
  CheckEqual(_Safe(fSvc.ListCampaigns('carol'))^.Count, 0);
  // the campaign of another user is one which is not there
  if theirs <> mine then
  begin
    Check(NoResults('alice', theirs));
    Check(NoStart('alice', theirs));
    Check(NoCompare('alice', theirs));
    Check(NoVersion('alice', theirs));
  end;
  if none <> mine then
  begin
    Check(NoResults('alice', none));
    Check(NoStart('alice', none));
  end;
  Check(NoResults('carol', mine));
  Check(NoStart('carol', mine));
  Check(NoCompare('carol', mine));
  Check(NoVersion('carol', mine));
  try
    fSvc.StopCampaign('carol', mine);
    Check(false, 'stopped by another user');
  except
    on E: EGraph do
      Check(true);
  end;
  // and so are its cases
  a := NewCase('alice', 'fog', false);
  b := NewCase('alice', 'hail', true);
  Check(not NoCampaign('alice', Ids([a, b]), 10));
  Check(NoCampaign('carol', Ids([a, b]), 10), 'the cases of alice');
  CheckEqual(_Safe(fSvc.ListCampaigns('carol'))^.Count, 0);
  // what one runs is only its own
  fSvc.StartCampaign('alice', mine);
  CheckEqual(Wait('alice', mine), 'completed');
  CheckEqual(State('bob', theirs), 'created');
  CheckEqual(State('', none), 'created');
  Check(NoCompare('bob', theirs), 'it did not run');
  // the candidate is a draft of the agent of alice, and of no other one
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('alice', mine))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.LoadAgent('alice', 'helper', 0))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.LoadAgent('bob', 'helper', 0))^.I['version'], 1);
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 1);
end;

procedure TTestGraphImprovement.Lifecycle;
var
  id: Int64;
  c, r: variant;
  i: PtrInt;
begin
  id := NewCampaign('', 10);
  Check(NoCompare('', id), 'it did not run');
  Check(NoVersion('', id), 'it did not run');
  r := fSvc.CampaignResults('', id);
  CheckEqual(_Safe(r)^.U['state'], 'created');
  Check(VarIsEmptyOrNull(_Safe(r)^.GetValueOrNull('report')), 'no report yet');
  // it starts, and who asked is answered at once
  fSvc.DelayMs := 60;
  c := fSvc.StartCampaign('', id);
  CheckEqual(_Safe(c)^.U['state'], 'running');
  CheckEqual(_Safe(c)^.I['id'], id);
  Shown(c, 'started');
  Check(NoStart('', id), 'it already runs');
  Check(NoCompare('', id), 'it still runs');
  Check(NoVersion('', id), 'it still runs');
  CheckEqual(_Safe(_Safe(fSvc.ListCampaigns(''))^.Values[0])^.U['state'],
    'running');
  CheckEqual(Wait('', id), 'completed');
  CheckEqual(fSvc.Ran, 4);
  Check(fSvc.HadClient);
  Check(fSvc.CanCancelRequest, 'an active model request can be stopped');
  // the model is the file of the agent, on this computer
  CheckEqual(fProviders.Kind, 'native');
  CheckEqual(fProviders.Url, MODEL);
  Check(fProviders.Key = '', 'no key');
  CheckEqual(fClient.Asked, 0, 'a played campaign asks no model');
  // the campaign was given the private cases, with their identifier
  if CheckEqual(_Safe(fSvc.Seen)^.Count, 3) then
    for i := 0 to 2 do
    begin
      c := _Safe(fSvc.Seen)^.Values[i];
      Check(_Safe(c)^.I['id'] > 0);
      Check(PosEx(HIDDEN, _Safe(c)^.U['prompt']) > 0);
      Check(PosEx(HIDDEN, _Safe(c)^.U['expected']) > 0);
      CheckEqual(_Safe(_Safe(c)^.GetValueOrNull('definition'))^.
        U['systemPrompt'], BASE);
    end;
  // what is shown of it
  r := fSvc.CampaignResults('', id);
  Shown(r, 'results');
  CheckEqual(_Safe(r)^.U['state'], 'completed');
  CheckEqual(_Safe(r)^.I['calls'], 4);
  CheckEqual(_Safe(r)^.I['maxCalls'], 10);
  Check(_Safe(r)^.B['eligible']);
  CheckEqual(_Safe(r)^.Count, length(SUMMARY_MEMBERS) + 1);
  c := fSvc.CompareCandidate('', id);
  Shown(c, 'comparison');
  CheckEqual(VariantSaveJson(c),
    VariantSaveJson(_Safe(r)^.GetValueOrNull('report')));
  CheckEqual(_Safe(c)^.Count, length(REPORT_MEMBERS), 'nothing else');
  for i := 0 to high(REPORT_MEMBERS) do
    Check(_Safe(c)^.GetValueIndex(REPORT_MEMBERS[i]) >= 0, REPORT_MEMBERS[i]);
  CheckEqual(_Safe(c)^.U['systemPrompt'], BETTER);
  CheckEqual(_Safe(c)^.U['baselinePrompt'], BASE);
  Check(_Safe(c)^.B['eligible']);
  Check(not _Safe(c)^.B['fallback']);
  CheckEqual(_Safe(c)^.I['candidateWins'], 1);
  CheckEqual(_Safe(c)^.I['baselineMs'], 12);
  CheckEqual(_Safe(c)^.U['reason'], 'better on the held-out cases');
  c := _Safe(fSvc.ListCampaigns(''))^.Values[0];
  CheckEqual(_Safe(c)^.U['state'], 'completed');
  CheckEqual(_Safe(c)^.Count, length(SUMMARY_MEMBERS));
  // a campaign which ended is not started again
  Check(NoStart('', id), 'completed');
  Check(not fSvc.StopCampaign('', id));
  CheckEqual(fSvc.Ran, 4);
  // one at a time: a model of this computer is asked by one campaign
  id := NewCampaign('', 10);
  fSvc.StartCampaign('', id);
  Check(NoStart('', NewCampaign('', 10)), 'another one runs');
  CheckEqual(Wait('', id), 'completed');
  // the cases of a campaign are the ones it was made with
  for i := 0 to 2 do
    CheckEqual(_Safe(_Safe(fSvc.ListImprovementCases(''))^.Values[i])^.Count,
      length(CASE_MEMBERS));
end;

procedure TTestGraphImprovement.Budget;
var
  id: Int64;
  r: variant;
begin
  // more is asked than what was allowed: the campaign fails, and the call
  // which was refused was not made
  id := NewCampaign('', 3);
  fSvc.Steps := 7;
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'failed');
  CheckEqual(fSvc.Ran, 3);
  r := fSvc.CampaignResults('', id);
  CheckEqual(_Safe(r)^.I['calls'], 3);
  Check(not _Safe(r)^.B['eligible']);
  Check(VarIsEmptyOrNull(_Safe(r)^.GetValueOrNull('report')));
  Shown(r, 'over the budget');
  Check(NoCompare('', id));
  Check(NoVersion('', id));
  Check(NoStart('', id), 'failed');
  // exactly what was allowed
  id := NewCampaign('', 7);
  fSvc.Ran := 0;
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  CheckEqual(fSvc.Ran, 7);
  CheckEqual(Calls('', id), 7);
end;

procedure TTestGraphImprovement.Cancellation;
var
  id: Int64;
  i, ran: integer;
begin
  id := NewCampaign('', 40);
  fSvc.Steps := 30;
  fSvc.DelayMs := 100;
  fSvc.StartCampaign('', id);
  for i := 1 to 300 do
    if fSvc.Ran > 0 then
      break
    else
      SleepHiRes(10);
  Check(fSvc.Ran > 0);
  Check(fSvc.StopCampaign('', id), 'it was running');
  CheckEqual(Wait('', id), 'stopped');
  ran := fSvc.Ran;
  Check(ran < 30, 'it did not go on');
  CheckEqual(Calls('', id), ran, 'what was asked is counted');
  Check(not fSvc.StopCampaign('', id), 'it does not run any more');
  Check(NoCompare('', id));
  Check(NoVersion('', id));
  Shown(fSvc.CampaignResults('', id), 'stopped');
  // a stopped campaign is started again, with what is left of its budget
  fSvc.Steps := 40 - ran;
  fSvc.DelayMs := 0;
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  CheckEqual(Calls('', id), 40);
  CheckEqual(fSvc.Ran, 40);
  // stopped once more, it has nothing left to be started with
  id := NewCampaign('', 2);
  fSvc.Steps := 5;
  fSvc.DelayMs := 400;
  fSvc.Ran := 0;
  fSvc.StartCampaign('', id);
  for i := 1 to 300 do
    if fSvc.Ran >= 2 then
      break
    else
      SleepHiRes(10);
  Check(fSvc.StopCampaign('', id));
  CheckEqual(Wait('', id), 'stopped');
  CheckEqual(Calls('', id), 2);
  Check(NoStart('', id), 'its budget is spent');
  CheckEqual(fSvc.Ran, 2);
end;

procedure TTestGraphImprovement.Restart;
var
  id, other: Int64;
  stored: variant;
  i: integer;
begin
  id := NewCampaign('', 6);
  other := NewCampaign('', 6);
  // the process ends while a campaign runs: it is stopped, not lost
  fSvc.Steps := 50;
  fSvc.DelayMs := 300;
  fSvc.StartCampaign('', id);
  for i := 1 to 300 do
    if fSvc.Ran > 0 then
      break
    else
      SleepHiRes(10);
  Shut;
  Open;
  CheckEqual(State('', id), 'stopped');
  Check(Calls('', id) >= 1);
  Check(Calls('', id) <= 6);
  CheckEqual(State('', other), 'created');
  // the process was killed: what it left as running is not running
  stored := fDb.Improvements.LoadCampaign('', other);
  _Safe(stored)^.Delete('id');
  _Safe(stored)^.AddOrUpdateValue('state', 'running');
  _Safe(stored)^.AddOrUpdateValue('calls', 4);
  fDb.Improvements.UpdateCampaign('', other, stored);
  Shut;
  Open;
  CheckEqual(_Safe(_Safe(fSvc.ListCampaigns(''))^.Values[0])^.U['state'],
    'stopped');
  CheckEqual(_Safe(_Safe(fSvc.ListCampaigns(''))^.Values[1])^.U['state'],
    'stopped');
  CheckEqual(State('', other), 'stopped');
  CheckEqual(Calls('', other), 4);
  Check(not fSvc.StopCampaign('', other));
  Check(NoCompare('', other));
  // it is started again, and what was asked before still counts
  fSvc.Steps := 2;
  fSvc.StartCampaign('', other);
  CheckEqual(Wait('', other), 'completed');
  CheckEqual(fSvc.Ran, 2);
  CheckEqual(Calls('', other), 6);
  Check(_Safe(fSvc.CompareCandidate('', other))^.B['eligible']);
  // and what is stored is what another process reads
  Shut;
  Open;
  CheckEqual(State('', other), 'completed');
  CheckEqual(_Safe(fSvc.CompareCandidate('', other))^.U['systemPrompt'],
    BETTER);
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('', other))^.I['version'], 2);
end;

procedure TTestGraphImprovement.Failure;
var
  id: Int64;
  r: variant;
begin
  id := NewCampaign('', 10);
  fSvc.Fail := true;
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'failed');
  r := fSvc.CampaignResults('', id);
  Shown(r, 'failed');
  Check(PosEx('models', VariantSaveJson(r)) = 0, 'no path');
  CheckEqual(_Safe(r)^.I['calls'], 4);
  Check(not _Safe(r)^.B['eligible']);
  Check(VarIsEmptyOrNull(_Safe(r)^.GetValueOrNull('report')));
  Shown(fSvc.ListCampaigns(''), 'failed, in the list');
  // nor is it kept: a failure may repeat what the model was asked
  Check(PosEx(HIDDEN, VariantSaveJson(_Safe(fDb.Improvements.LoadCampaign('',
    id))^.GetValueOrNull('report'))) = 0, 'failed, as stored');
  Check(PosEx('models', VariantSaveJson(fDb.Improvements.LoadCampaign('',
    id))) = 0, 'no path is stored');
  Check(NoCompare('', id));
  Check(NoVersion('', id));
  Check(NoStart('', id));
  // a report which is not one is a failure as well
  fSvc.Fail := false;
  fSvc.Report := 'done';
  id := NewCampaign('', 10);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'failed');
  // nobody here reaches a model of this computer
  Shut;
  Open;
  (fRegistry.Find('agent') as TAgentNode).OnClient := nil;
  id := NewCampaign('', 10);
  Check(NoStart('', id), 'no model');
  CheckEqual(State('', id), 'created');
  CheckEqual(fSvc.Ran, 0);
end;

procedure TTestGraphImprovement.Candidate;
var
  id: Int64;
  row, def, original: variant;
  f: TAgentField;
begin
  original := _Safe(fWriter.LoadAgent('', 'helper', 1))^.GetValueOrNull('definition');
  // a candidate which is not better is not written
  id := NewCampaign('');
  fSvc.Report := Played(BETTER, false, false);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  Check(not _Safe(fSvc.CampaignResults('', id))^.B['eligible']);
  Check(not _Safe(fSvc.CompareCandidate('', id))^.B['eligible']);
  Check(NoVersion('', id), 'not eligible');
  // nor the baseline which a campaign fell back to
  id := NewCampaign('');
  fSvc.Report := Played(BASE, true, true);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  Check(not _Safe(fSvc.CampaignResults('', id))^.B['eligible']);
  Check(NoVersion('', id), 'fallback');
  Check(not _Safe(fSvc.CompareCandidate('', id))^.B['eligible']);
  // nor a candidate which is the baseline, or nothing, or no text
  id := NewCampaign('');
  fSvc.Report := Played(BASE, true, false);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  Check(NoVersion('', id), 'the same prompt');
  id := NewCampaign('');
  fSvc.Report := Played('  ', true, false);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  Check(NoVersion('', id), 'no prompt');
  id := NewCampaign('');
  fSvc.Report := Played('Say {{in.secret}}.', true, false);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  Check(not _Safe(fSvc.CampaignResults('', id))^.B['eligible']);
  Check(NoVersion('', id), 'a prompt which a definition refuses');
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 1,
    'nothing was written');
  // a better one becomes a draft
  id := NewCampaign('');
  fSvc.Report := Played(BETTER, true, false);
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  row := fSvc.CreateCandidateVersion('', id);
  CheckEqual(_Safe(row)^.U['name'], 'helper');
  CheckEqual(_Safe(row)^.I['version'], 2);
  Check(not _Safe(row)^.B['approved'], 'a user approves it');
  CheckEqual(_Safe(row)^.I['published'], 1, 'what is published stays');
  Check(IdemPChar(pointer(_Safe(row)^.U['origin']), 'MCP:'),
    'it says that no user wrote it');
  CheckEqual(VariantSaveJson(row),
    VariantSaveJson(fWriter.LoadAgent('', 'helper', 2)), 'as LoadAgent');
  // only what the agent is told changed
  def := _Safe(row)^.GetValueOrNull('definition');
  CheckEqual(_Safe(def)^.U['systemPrompt'], BETTER);
  for f := low(TAgentField) to high(TAgentField) do
    if f <> afSystemPrompt then
      CheckEqual(VariantSaveJson(_Safe(def)^.GetValueOrNull(AGENT_FIELDS[f])),
        VariantSaveJson(_Safe(original)^.GetValueOrNull(AGENT_FIELDS[f])),
        AGENT_FIELDS[f]);
  // what runs is still the baseline
  row := fWriter.Resolve('', 'helper', 0);
  CheckEqual(_Safe(row)^.I['version'], 1);
  CheckEqual(_Safe(_Safe(row)^.GetValueOrNull('definition'))^.U['systemPrompt'],
    BASE);
  // asked again, it is the same draft
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('', id))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.ListAgentVersions('', 'helper'))^.Count, 2);
end;

procedure TTestGraphImprovement.CandidateStale;
var
  id, other, third: Int64;
  stored: variant;
begin
  id := NewCampaign('');
  other := NewCampaign('');
  third := NewCampaign('');
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  fSvc.StartCampaign('', other);
  CheckEqual(Wait('', other), 'completed');
  fSvc.Report := Played('Another candidate.', true, false);
  fSvc.StartCampaign('', third);
  CheckEqual(Wait('', third), 'completed');
  stored := fDb.Improvements.LoadCampaign('', third);
  _Safe(stored)^.U['evaluation'] := 'old judge';
  fDb.Improvements.UpdateCampaign('', third, stored);
  Check(not _Safe(fSvc.CampaignResults('', third))^.B['eligible']);
  Check(not _Safe(fSvc.CompareCandidate('', third))^.B['eligible']);
  Check(NoVersion('', third), 'an earlier judge');
  // a user writes the agent: the candidate would be written over what nobody
  // here read
  CheckEqual(fWriter.SaveAgentVersion('', 'helper', Definition('By hand.'), 1), 2);
  Check(NoVersion('', id), 'a draft of a user');
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.U['origin'], 'editor');
  // the agent is published again: the campaign improved an older one
  fWriter.ApproveAgentVersion('', 'helper', 2);
  fWriter.PublishAgent('', 'helper', 2);
  Check(NoVersion('', id), 'published again');
  Check(NoVersion('', other), 'published again');
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 2);
  Check(not _Safe(fSvc.CampaignResults('', id))^.B['eligible']);
  Check(not _Safe(fSvc.CompareCandidate('', id))^.B['eligible']);
  // what it found is still read
  CheckEqual(_Safe(fSvc.CompareCandidate('', id))^.U['systemPrompt'], BETTER);
  // the draft of another campaign is not written over either
  Shut;
  DeleteFile(fFile);
  fFile := TemporaryFileName;
  Open;
  Publish('', 'helper', Definition(BASE));
  id := NewCampaign('');
  other := NewCampaign('');
  fSvc.StartCampaign('', id);
  CheckEqual(Wait('', id), 'completed');
  fSvc.Report := Played('Another candidate.', true, false);
  fSvc.StartCampaign('', other);
  CheckEqual(Wait('', other), 'completed');
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('', id))^.I['version'], 2);
  Check(NoVersion('', other), 'the draft of another campaign');
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('', id))^.I['version'], 2);
  // once a user approved the draft, it is not the one of a campaign any more
  fWriter.ApproveAgentVersion('', 'helper', 2);
  Check(NoVersion('', id), 'approved since');
  CheckEqual(_Safe(fWriter.LoadAgent('', 'helper', 0))^.I['version'], 2);
end;

procedure TTestGraphImprovement.Deletion;
var
  mine, theirs, spare, used: Int64;
  list: variant;
  i: PtrInt;
begin
  Publish('alice', 'helper', Definition(BASE));
  Publish('bob', 'helper', Definition(BASE));
  mine := NewCampaign('alice');
  theirs := NewCampaign('bob');
  spare := NewCase('alice', 'fog', false);
  list := fSvc.ListImprovementCases('alice');
  CheckEqual(_Safe(list)^.Count, 4);
  used := _Safe(_Safe(list)^.Values[0])^.I['id'];
  // a case which is not there, or the one of another user
  Check(NoDeleteCase('alice', 0));
  Check(NoDeleteCase('alice', -1));
  Check(NoDeleteCase('alice', 987654));
  Check(NoDeleteCase('bob', spare), 'the case of alice');
  Check(NoDeleteCase('', spare), 'the case of alice');
  Check(NoDeleteCase('carol', spare), 'the case of alice');
  // a case of a campaign which is kept stays, whatever the campaign is
  Check(NoDeleteCase('alice', used), 'of a campaign');
  CheckEqual(_Safe(fSvc.ListImprovementCases('alice'))^.Count, 4);
  // one which no campaign names is removed, once
  Check(fSvc.DeleteImprovementCase('alice', spare));
  CheckEqual(_Safe(fSvc.ListImprovementCases('alice'))^.Count, 3);
  Check(NoDeleteCase('alice', spare), 'twice');
  // a campaign which is not there, or the one of another user
  Check(NoDeleteCampaign('alice', 0));
  Check(NoDeleteCampaign('alice', 987654));
  Check(NoDeleteCampaign('carol', mine), 'the campaign of alice');
  if theirs <> mine then
    Check(NoDeleteCampaign('alice', theirs), 'the campaign of bob');
  // one which runs is not removed
  fSvc.DelayMs := 60;
  fSvc.StartCampaign('alice', mine);
  Check(NoDeleteCampaign('alice', mine), 'it runs');
  CheckEqual(Wait('alice', mine), 'completed');
  Check(NoDeleteCase('alice', used), 'of a completed campaign');
  CheckEqual(_Safe(fSvc.CreateCandidateVersion('alice', mine))^.I['version'], 2);
  // it is removed alone: its cases and the draft of its agent stay
  Check(fSvc.DeleteCampaign('alice', mine));
  CheckEqual(_Safe(fSvc.ListCampaigns('alice'))^.Count, 0);
  Check(NoResults('alice', mine));
  Check(NoCompare('alice', mine));
  Check(NoVersion('alice', mine));
  Check(NoStart('alice', mine));
  Check(NoDeleteCampaign('alice', mine), 'twice');
  list := fSvc.ListImprovementCases('alice');
  CheckEqual(_Safe(list)^.Count, 3, 'no cascade');
  CheckEqual(_Safe(fWriter.LoadAgent('alice', 'helper', 0))^.I['version'], 2);
  CheckEqual(_Safe(fWriter.LoadAgent('alice', 'helper', 0))^.U['origin'],
    IMPROVEMENT_ORIGIN, 'the draft is still there');
  // its cases are then the ones of no campaign
  for i := 0 to _Safe(list)^.Count - 1 do
    Check(fSvc.DeleteImprovementCase('alice',
      _Safe(_Safe(list)^.Values[i])^.I['id']));
  CheckEqual(_Safe(fSvc.ListImprovementCases('alice'))^.Count, 0);
  // nothing of bob was touched
  CheckEqual(_Safe(fSvc.ListImprovementCases('bob'))^.Count, 3);
  CheckEqual(State('bob', theirs), 'created');
  // a campaign which was only created is removed as well
  Check(fSvc.DeleteCampaign('bob', theirs));
  CheckEqual(_Safe(fSvc.ListCampaigns('bob'))^.Count, 0);
  CheckEqual(_Safe(fSvc.ListImprovementCases('bob'))^.Count, 3);
end;

procedure TTestGraphImprovement.Capture;
var
  impl: TGraphService;
  svc: IGraphService;
  real: TImprovementService;
  g: TGraphDef;
  input, c, stored, list: variant;
  run, one, two, id: Int64;
  state: RawUtf8;
  i: integer;

  // a graph whose only agent is the published one, and one run of it
  function Ask(const aTopic: RawUtf8): Int64;
  var
    name: RawUtf8;
  begin
    name := 'ask-' + aTopic;
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'agent', VariantSaveJson(_ObjFast(['agentRef', 'helper',
      'prompt', FormatUtf8('What is the weather in %?', [aTopic])])));
    g.AddLink('t', 'out', 'w', 'in');
    svc.Save(name, g.ToVariant);
    result := svc.Start(name, input, 0);
    Check(impl.WaitFor(result, 10000));
    CheckEqual(_Safe(svc.Run(result))^.U['state'], 'completed');
  end;

begin
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  real := nil;
  g := TGraphDef.Create;
  try
    run := Ask('Brest');
    CheckEqual(fClient.Asked, 1, 'the model of this computer, which is played');
    // a case is what a node of a run was asked
    c := fSvc.CaptureCase('', run, 'w', 'weather', 'It rains in Brest.', false);
    Shown(c, 'captured');
    one := _Safe(c)^.I['id'];
    Check(one > 0);
    CheckEqual(_Safe(c)^.I['run'], run);
    CheckEqual(_Safe(c)^.U['node'], 'w');
    CheckEqual(_Safe(c)^.U['domain'], 'weather');
    Check(not _Safe(c)^.B['holdout']);
    CheckEqual(_Safe(c)^.U['agent'], 'helper');
    CheckEqual(_Safe(c)^.I['version'], 1);
    CheckEqual(_Safe(c)^.Count, length(CASE_MEMBERS));
    stored := fDb.Improvements.LoadCase('', one);
    Check(PosEx('Brest', _Safe(stored)^.U['prompt']) > 0);
    CheckEqual(_Safe(stored)^.U['expected'], 'It rains in Brest.');
    CheckEqual(_Safe(_Safe(stored)^.GetValueOrNull('definition'))^.
      U['systemPrompt'], BASE);
    // once
    Check(NoCapture('', run, 'w', 'weather', 'It rains in Brest.'), 'twice');
    Check(NoCapture('', run, 't', 'weather', 'x'), 'no agent');
    Check(NoCapture('', run, 'nobody', 'weather', 'x'), 'no such node');
    list := fSvc.ListImprovementCases('');
    CheckEqual(_Safe(list)^.Count, 1);
    CheckEqual(VariantSaveJson(_Safe(list)^.Values[0]), VariantSaveJson(c));
    // another run, which the candidate is judged on
    run := Ask('Quimper');
    c := fSvc.CaptureCase('', run, 'w', 'weather', 'It rains in Quimper.', true);
    two := _Safe(c)^.I['id'];
    Check(_Safe(c)^.B['holdout']);
    Check(two <> one);
    // the campaign of harness.app.campaign, with a model which is played:
    // whatever it finds, it ends within its budget and shows nothing private
    real := TImprovementService.Create(fDb, fWriter, fRegistry);
    fClient.Asked := 0;
    id := _Safe(real.CreateCampaign('', Ids([one, two]), 12))^.I['id'];
    real.StartCampaign('', id);
    for i := 1 to 2000 do
    begin
      c := real.CampaignResults('', id);
      if _Safe(c)^.U['state'] <> 'running' then
        break;
      SleepHiRes(10);
    end;
    state := _Safe(c)^.U['state'];
    Check((state = 'completed') or
          (state = 'failed'), state);
    Check(_Safe(c)^.I['calls'] <= 12);
    Check(fClient.Asked <= 12, 'no inference over the budget');
    Check(PosEx('Quimper', VariantSaveJson(c)) = 0, 'no prompt');
    if state = 'completed' then
      CheckEqual(_Safe(real.CompareCandidate('', id))^.Count,
        length(REPORT_MEMBERS));
  finally
    real.Free;
    svc := nil;
    g.Free;
  end;
end;

end.
