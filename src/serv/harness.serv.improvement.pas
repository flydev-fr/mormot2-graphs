/// the campaigns which improve a published agent from what it was asked
// - part of the mormot2-graphs project
unit harness.serv.improvement;

{
  *****************************************************************************

    - TImprovementService: the cases a user captured from the runs of its
      graphs, and the campaigns which look for a better system prompt

    A case is what one agent node of a completed run was asked, with the
    published version of the agent which answered. A campaign takes some cases
    of one agent, one version and one domain: the ones it improves with, and
    the held-out ones it is judged on, which share no prompt.

    Only an agent which is a model of this computer told a text is improved:
    no files, no tools, no provider, no limit a campaign would not follow.
    Anything else is refused, whoever stored it.

    A campaign runs in a thread, one at a time, and asks its model at most
    the calls it was allowed, over all its executions. What it found is only
    written as a draft of the agent, which a user approves and publishes, and
    only while the agent is still what the campaign read.

    Every method is given the user who asks first: the cases and the campaigns
    of another user are as ones which are not there. '' is a program with no
    user. What is returned has no prompt, no expected answer and no reason of
    a failure: only the system prompts which were compared.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.llm,
  harness.dom.agent,
  harness.dom.agent.definition,
  harness.dom.agent.version,
  harness.dom.graph.value,
  harness.dom.graph.version,
  harness.dom.graph.kinds,
  harness.dom.improvement,
  harness.app.graph.mask,
  harness.app.agent.version,
  harness.app.session,
  harness.app.nodes.agent,
  harness.app.graph.workbench,
  harness.app.graph.capture,
  harness.app.campaign,
  harness.infra.store.orm;

const
  /// how many cases a user keeps
  IMPROVEMENT_CASES_MAX = 1000;
  /// how many campaigns a user keeps
  IMPROVEMENT_CAMPAIGNS_MAX = 200;
  /// how many cases a campaign has at most
  IMPROVEMENT_CAMPAIGN_CASES = 64;
  /// how many times a campaign may ask its model at most
  IMPROVEMENT_CALLS_MAX = 1000;
  /// the longest domain and node of a case, in bytes
  IMPROVEMENT_DOMAIN_MAX = 100;
  IMPROVEMENT_NODE_MAX = 250;
  /// the longest expected answer of a case, in bytes
  IMPROVEMENT_EXPECTED_MAX = 65536;
  /// what is shown of why a campaign chose, in bytes
  IMPROVEMENT_REASON_MAX = 500;
  /// who wrote the draft of a candidate: never a user
  IMPROVEMENT_ORIGIN = GRAPH_AGENT + ':improvement';

  /// what a campaign is
  CAMPAIGN_CREATED = 'created';
  CAMPAIGN_RUNNING = 'running';
  CAMPAIGN_COMPLETED = 'completed';
  CAMPAIGN_FAILED = 'failed';
  CAMPAIGN_STOPPED = 'stopped';

type
  /// what the cases of a campaign have in common
  TImprovementSource = record
    Agent: RawUtf8;
    Version: integer;
    Domain: RawUtf8;
    /// the definition of this version, and AgentDefinitionToJson of it
    Def: TAgentDefinition;
    Settings: RawUtf8;
  end;

  /// the threads of the campaigns which run
  TImprovementJobs = array of TThread;

  /// the cases and the campaigns of the users
  // - every method is thread-safe, and raises EGraph for what is refused
  // - aUser is the user of a server who asks, as it was authenticated, and
  // never what a caller says of itself - '' in a program with no user
  // - to be freed before its database: it then stops what runs
  TImprovementService = class
  protected
    fLock: TOSLock;
    fClosing: boolean;
    fDatabase: THarnessDatabase;
    fStore: IImprovementStore;
    fWriter: TAgentWriter;
    fRegistry: TNodeRegistry;
    fJobs: TImprovementJobs;
    /// the whole work of a campaign: RunCampaign, which only a test replaces
    function Campaign(const aCases: variant; const aClient: ILlmClient;
      const aBudget: ICampaignBudget; const aCancel: ICancelToken): variant;
      virtual;
    procedure CheckOpen;
    procedure Reap;
    /// who makes the client of a model of this computer: the one of the
    // agent node, so that a campaign asks what a run would ask
    function Clients: TOnAgentClient;
    /// a campaign runs in a thread of this service - to be called once locked
    function Runs(const aUser: RawUtf8; aId: Int64): boolean;
    /// a stored campaign - raise EGraph if it is not one of this user
    function Load(const aUser: RawUtf8; aId: Int64): variant;
    procedure Keep(const aUser: RawUtf8; aId: Int64; const aCampaign: variant);
    /// Load, where what a process left as running is stopped - to be called
    // once locked
    function Need(const aUser: RawUtf8; aId: Int64): variant;
    /// Need, for who has no lock
    procedure CheckEvaluation(const aUser: RawUtf8; aId: Int64;
      var aCampaign: variant);
    function Read(const aUser: RawUtf8; aId: Int64): variant;
    /// what a stored case is of, its prompt and its side - raise EGraph for
    // one which a campaign can not use
    procedure CaseSource(const aCase: variant; aId: Int64;
      out aSource: TImprovementSource; out aPrompt: RawUtf8;
      out aHoldout: boolean);
    /// what a stored campaign is of
    procedure CampaignSource(const aCampaign: variant; aId: Int64;
      out aSource: TImprovementSource);
    /// the private cases of a campaign, and what they all are of
    // - raise EGraph unless they are of one agent, one version, one domain
    // and the same settings, with both sides and no prompt on both
    function Gather(const aUser: RawUtf8; const aIds: TInt64DynArray;
      out aSource: TImprovementSource): variant;
    /// raise EGraph unless what is published of an agent is still the
    // version and the settings of aSource
    procedure NeedCurrent(const aUser: RawUtf8;
      const aSource: TImprovementSource);
    /// a running campaign is about to ask its model once more: stored before
    // it does, so that no call is forgotten
    procedure Spent(const aUser: RawUtf8; aId: Int64; aCalls: integer);
    /// the thread of a campaign ended
    procedure Ended(aJob: TThread; const aState: RawUtf8;
      const aReport: variant);
  public
    /// aWriter and aRegistry are not owned: aRegistry is where the agent
    // node is, with who reaches a model of this computer (OnClient)
    constructor Create(aDatabase: THarnessDatabase; aWriter: TAgentWriter;
      aRegistry: TNodeRegistry); reintroduce;
    /// stop what runs, then wait for its end
    destructor Destroy; override;
    /// no campaign is started any more, and the ones which run are stopped
    procedure Shutdown;
    /// keep what an agent node of a completed run was asked as a case
    // - aDomain is what its campaign will be about; aExpected is the answer
    // a good agent gives; aHoldout is for a case a candidate is judged on
    // - returns {"id","run","node","domain","holdout","agent","version"}
    function CaptureCase(const aUser: RawUtf8; aRun: Int64; const aNode,
      aDomain, aExpected: RawUtf8; aHoldout: boolean): variant;
    /// a campaign over some cases, as an array of their identifiers
    // - aMaxCalls is how many times its model may be asked, all its
    // executions included
    // - returns {"id","state","agent","version","domain","maxCalls","calls",
    // "eligible"}
    function CreateCampaign(const aUser: RawUtf8; const aCases: variant;
      aMaxCalls: integer): variant;
    /// run a campaign in the background: one which was created, or stopped
    // - returns it as CreateCampaign does, with "state":"running"
    function StartCampaign(const aUser: RawUtf8; aCampaign: Int64): variant;
    /// ask a campaign to stop - returns false if it does not run
    // - what its model is computing is not interrupted
    function StopCampaign(const aUser: RawUtf8; aCampaign: Int64): boolean;
    /// a campaign as CreateCampaign gives it, with its "report" once it is
    // completed - null before
    function CampaignResults(const aUser: RawUtf8; aCampaign: Int64): variant;
    /// what a completed campaign found: {"systemPrompt","baselinePrompt",
    // "eligible","fallback","calls","baselineWins","candidateWins",
    // "regressions","baselineMs","candidateMs","reason"}
    function CompareCandidate(const aUser: RawUtf8; aCampaign: Int64): variant;
    /// write the candidate of a completed campaign as a draft of its agent
    // - only if it was found better, and while the agent is still what the
    // campaign read: nothing is approved nor published here
    // - returns the draft as TAgentWriter.LoadAgent gives it
    function CreateCandidateVersion(const aUser: RawUtf8;
      aCampaign: Int64): variant;
    /// the cases of a user, as CaptureCase gives them
    function ListImprovementCases(const aUser: RawUtf8): variant;
    /// the campaigns of a user, as CreateCampaign gives them
    function ListCampaigns(const aUser: RawUtf8): variant;
    /// forget a case - returns true once it is removed
    // - refused while a campaign of its user still names it: remove the
    // campaign first, nothing is removed for the caller
    function DeleteImprovementCase(const aUser: RawUtf8; aCase: Int64): boolean;
    /// forget a campaign which does not run - returns true once it is removed
    // - its cases stay, and so does the draft of an agent its candidate
    // became: only a user removes what is written of an agent
    function DeleteCampaign(const aUser: RawUtf8; aCampaign: Int64): boolean;
  end;


implementation

const
  /// the members of a stored campaign, beside the ones of a case
  M_STATE = 'state';
  M_AGENT = 'agent';
  M_VERSION = 'version';
  M_DOMAIN = 'domain';
  M_MAXCALLS = 'maxCalls';
  M_CALLS = 'calls';
  M_ELIGIBLE = 'eligible';
  M_CASES = 'cases';
  M_DEFINITION = 'definition';
  M_REPORT = 'report';
  M_RULES = 'evaluation';
  EVALUATION = GRAPH_WORKBENCH_VERSION + '/' + GRAPH_JUDGE_VERSION;
  M_PROMPT = 'systemPrompt';
  /// what the unsigned 64-bit integer of a variant is, for both compilers
  VAR_UINT64 = 21;

type
  /// the thread of one campaign
  TCampaignWorker = class(TThread)
  public
    Service: TImprovementService;
    User, Scope, Model: RawUtf8;
    Id: Int64;
    Cases: variant;
    OnClient: TOnAgentClient;
    Budget: ICampaignBudget;
    Cancel: ICancelToken;
    Done: integer;
    procedure Execute; override;
  end;

  /// the calls of a campaign, over all its executions
  // - a call is stored before its model is asked: a campaign which can not
  // say what it spent asks nothing
  TStoredBudget = class(TInterfacedObject, ICampaignBudget)
  protected
    fSafe: TOSLock;
    fService: TImprovementService;
    fUser: RawUtf8;
    fId: Int64;
    fBase: integer;
    fLeft: ICampaignBudget;
    fCancel: ICancelToken;
  public
    /// aBase is what the previous executions asked, of aLimit calls
    constructor Create(aService: TImprovementService; const aUser: RawUtf8;
      aId: Int64; aBase, aLimit: integer; const aCancel: ICancelToken);
    destructor Destroy; override;
    // ICampaignBudget methods
    procedure Charge;
    function Calls: integer;
    function Limit: integer;
  end;

/// what a variant really is, when it is one of another variant
function Direct(const aValue: variant): PVarData;
begin
  result := @aValue;
  while result^.VType = (varVariant or varByRef) do
    result := result^.VPointer;
end;

/// a number which was given as a whole number, and nothing else
function WholeOf(const aValue: variant; out aWhole: Int64): boolean;
begin
  aWhole := 0;
  case Direct(aValue)^.VType of
    varSmallint, varInteger, varShortInt, varByte, varWord, varLongWord,
    varInt64, VAR_UINT64:
      result := VariantToInt64(aValue, aWhole);
  else
    result := false;
  end;
end;

function IsTrue(aDoc: PDocVariantData; const aName: RawUtf8): boolean;
var
  v: PVarData;
  i: PtrInt;
begin
  result := false;
  i := aDoc^.GetValueIndex(aName);
  if i < 0 then
    exit;
  v := Direct(aDoc^.Values[i]);
  result := (v^.VType = varBoolean) and
            v^.VBoolean;
end;

/// a name or a domain: some text on one line, with nothing to be replaced
function OneLine(const aText: RawUtf8; aMax: integer): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aText = '') or
     (length(aText) > aMax) or
     not IsValidUtf8(aText) or
     (PosEx('{{', aText) > 0) then
    exit;
  for i := 1 to length(aText) do
    if (aText[i] < ' ') or
       (aText[i] = #127) then
      exit;
  result := true;
end;

procedure Put(var aDoc: variant; const aName: RawUtf8; const aValue: variant);
begin
  _Safe(aDoc)^.AddOrUpdateValue(aName, aValue);
end;

/// AgentDefinitionToJson of a stored definition - '' if it is not one
function SettingsOf(const aDefinition: variant): RawUtf8;
var
  def: TAgentDefinition;
begin
  result := '';
  if AgentDefinitionFrom(aDefinition, def) = nil then
    result := AgentDefinitionToJson(def);
end;

/// why a campaign does not improve the agent of a definition - '' if it does
// - what is allowed is listed: a model of this computer, and what it is told
function Unsupported(const aDefinition: variant;
  out aDef: TAgentDefinition): RawUtf8;
begin
  if AgentDefinitionFrom(aDefinition, aDef) <> nil then
    result := 'its definition is not the one of an agent'
  else if aDef.Provider <> AGENT_PROVIDER_LOCAL then
    result := 'provider: only an agent whose model is on this computer is ' +
      'improved'
  else if not IsAgentModelFile(aDef.Model) then
    result := 'model is not a model file of this computer'
  else if aDef.Harness <> '' then
    result := 'harness: only an agent which is told a system prompt is ' +
      'improved'
  else if aDef.AllowSubAgents then
    result := 'allowSubAgents: a campaign runs no sub-agent'
  else if aDef.MayWrite then
    result := 'write: a campaign gives no files and no tools'
  else if (aDef.ProviderUrl <> '') or
          (aDef.ProviderKey <> '') then
    result := 'a model of this computer has no address and no key'
  else if aDef.MaxUsd <> 0 then
    result := 'maxUsd: a campaign follows no limit of cost'
  else if aDef.TimeoutMs <> 0 then
    result := 'timeoutMs: a campaign follows no limit of time'
  else
    result := '';
end;

/// what a user is given of a case: nothing of what was asked nor expected
function PublicCase(aId: Int64; const aCase: variant): variant;
var
  c: PDocVariantData;
begin
  c := _Safe(aCase);
  result := _ObjFast([
    'id', aId,
    'run', c^.I['run'],
    'node', c^.U['node'],
    'domain', c^.U['domain'],
    'holdout', IsTrue(c, 'holdout'),
    'agent', c^.U['agent'],
    'version', c^.I['version']]);
end;

/// what a user is given of a campaign
function Summary(aId: Int64; const aCampaign: variant): variant;
var
  c: PDocVariantData;
begin
  c := _Safe(aCampaign);
  result := _ObjFast([
    'id', aId,
    M_STATE, c^.U[M_STATE],
    M_AGENT, c^.U[M_AGENT],
    M_VERSION, c^.I[M_VERSION],
    M_DOMAIN, c^.U[M_DOMAIN],
    M_MAXCALLS, c^.I[M_MAXCALLS],
    M_CALLS, c^.I[M_CALLS],
    M_ELIGIBLE, IsTrue(c, M_ELIGIBLE)]);
end;

/// what is kept and given of the report of a campaign: the members which
// are known here, and no other one
function PublicReport(const aReport: variant): variant;
var
  r: PDocVariantData;
  reason: RawUtf8;
begin
  r := _Safe(aReport);
  // one line of its own words, never what a model or a failure said whole
  reason := MaskText(TrimU(r^.U['reason']));
  Utf8TruncateToLength(reason, IMPROVEMENT_REASON_MAX);
  result := _ObjFast([
    M_PROMPT, MaskText(r^.U[M_PROMPT]),
    'baselinePrompt', MaskText(r^.U['baselinePrompt']),
    'eligible', IsTrue(r, 'eligible'),
    'fallback', IsTrue(r, 'fallback'),
    'calls', r^.I['calls'],
    'baselineWins', r^.I['baselineWins'],
    'candidateWins', r^.I['candidateWins'],
    'regressions', r^.I['regressions'],
    'baselineMs', r^.I['baselineMs'],
    'candidateMs', r^.I['candidateMs'],
    'reason', reason]);
end;

/// why the report of a campaign gives no new version of its agent - '' if it
// does, and aNew is then the agent with the candidate as its system prompt
// - nothing else of the agent changes: what it may do is what a user wrote
function NoCandidate(const aReport: variant; const aDef: TAgentDefinition;
  out aNew: TAgentDefinition): RawUtf8;
var
  r: PDocVariantData;
  prompt: RawUtf8;
  written: TAgentDefinition;
begin
  aNew := aDef;
  r := _Safe(aReport);
  prompt := r^.U[M_PROMPT];
  if not r^.IsObject then
    result := 'it has no report'
  else if IsTrue(r, 'fallback') then
    result := 'it kept the published system prompt'
  else if not IsTrue(r, 'eligible') then
    result := 'its candidate was not found better than what is published'
  else if (r^.I['regressions'] <> 0) or
          (r^.I['candidateWins'] <= r^.I['baselineWins']) then
    result := 'its candidate did not improve without a regression'
  else if TrimU(prompt) = '' then
    result := 'it has no candidate'
  else if TrimU(prompt) = TrimU(aDef.SystemPrompt) then
    result := 'its candidate is the published system prompt'
  else if MaskText(prompt) <> prompt then
    result := 'its candidate has what looks like a secret'
  else
  begin
    aNew.SystemPrompt := prompt;
    // read as anything which is written of an agent
    if (AgentDefinitionFrom(AgentDefinitionToVariant(aNew), written) <> nil) or
       (written.SystemPrompt <> prompt) then
      result := 'its candidate is not a system prompt which an agent may have'
    else
      result := '';
  end;
end;

/// the identifiers of the cases of a campaign, as they were given
procedure IdsOf(const aCases: variant; out aIds: TInt64DynArray);
var
  doc: PDocVariantData;
  id: Int64;
  i, j: PtrInt;
begin
  aIds := nil;
  doc := _Safe(aCases);
  if not doc^.IsArray then
    EGraph.RaiseU('The cases of a campaign are an array of their identifiers');
  if (doc^.Count < 2) or
     (doc^.Count > IMPROVEMENT_CAMPAIGN_CASES) then
    EGraph.RaiseUtf8('A campaign has from 2 to % cases: the ones it improves ' +
      'with, and the held-out ones it is judged on',
      [IMPROVEMENT_CAMPAIGN_CASES]);
  SetLength(aIds, doc^.Count);
  for i := 0 to doc^.Count - 1 do
  begin
    if not WholeOf(doc^.Values[i], id) or
       (id <= 0) then
      EGraph.RaiseU('The cases of a campaign are given by their identifiers, ' +
        'as whole numbers');
    for j := 0 to i - 1 do
      if aIds[j] = id then
        EGraph.RaiseUtf8('Case % is given twice', [id]);
    aIds[i] := id;
  end;
end;


{ TStoredBudget }

constructor TStoredBudget.Create(aService: TImprovementService;
  const aUser: RawUtf8; aId: Int64; aBase, aLimit: integer;
  const aCancel: ICancelToken);
begin
  inherited Create;
  fSafe.Init;
  fService := aService;
  fUser := aUser;
  fId := aId;
  fBase := aBase;
  fCancel := aCancel;
  // what is left of it is counted by the budget of any campaign
  fLeft := NewCampaignBudget(aLimit - aBase);
end;

destructor TStoredBudget.Destroy;
begin
  fLeft := nil;
  fSafe.Done;
  inherited Destroy;
end;

procedure TStoredBudget.Charge;
begin
  fSafe.Lock;
  try
    // a campaign which was stopped asks nothing more
    if fCancel.Cancelled then
      EGraph.RaiseU('The campaign was stopped');
    // raises when nothing is left
    fLeft.Charge;
    // raises when it can not be stored: the model is then not asked
    fService.Spent(fUser, fId, Calls);
  finally
    fSafe.UnLock;
  end;
end;

function TStoredBudget.Calls: integer;
begin
  result := fBase + fLeft.Calls;
  // a call which was refused is not one which was made
  if result > Limit then
    result := Limit;
end;

function TStoredBudget.Limit: integer;
begin
  result := fBase + fLeft.Limit;
end;


{ TCampaignWorker }

procedure TCampaignWorker.Execute;
var
  state: RawUtf8;
  report: variant;
  client: ILlmClient;
begin
  state := CAMPAIGN_FAILED;
  SetVariantNull(report);
  try
    try
      if not Cancel.Cancelled then
      begin
        // here, and not where it was started: a model may be long to load
        client := OnClient('native', Model, '');
        if client <> nil then
        begin
          report := Service.Campaign(Cases, client, Budget, Cancel);
          if _Safe(report)^.IsObject then
            state := CAMPAIGN_COMPLETED;
        end;
      end;
    except
      // why it failed may repeat a prompt, an answer or a path: none of it
      // is kept nor shown
      on E: Exception do
        state := CAMPAIGN_FAILED;
    end;
    // whatever it gave once it was asked to stop is not a whole campaign
    if Cancel.Cancelled then
      state := CAMPAIGN_STOPPED;
    try
      Service.Ended(self, state, report);
    except
      // it stays stored as running with no thread: Need stops it
    end;
  finally
    client := nil;
    VarClear(Cases);
    VarClear(report);
    InterlockedExchange(Done, 1);
  end;
end;


{ TImprovementService }

constructor TImprovementService.Create(aDatabase: THarnessDatabase;
  aWriter: TAgentWriter; aRegistry: TNodeRegistry);
begin
  inherited Create;
  fLock.Init;
  fDatabase := aDatabase;
  fStore := aDatabase.Improvements;
  fWriter := aWriter;
  fRegistry := aRegistry;
end;

destructor TImprovementService.Destroy;
begin
  Shutdown;
  fStore := nil;
  fLock.Done;
  inherited Destroy;
end;

procedure TImprovementService.Shutdown;
var
  jobs: TImprovementJobs;
  i: PtrInt;
begin
  fLock.Lock;
  try
    fClosing := true;
    jobs := fJobs;
    fJobs := nil;
    for i := 0 to high(jobs) do
      TCampaignWorker(jobs[i]).Cancel.Cancel;
  finally
    fLock.UnLock;
  end;
  // each one stores that it was stopped: not while the lock is held
  for i := 0 to high(jobs) do
  begin
    jobs[i].WaitFor;
    jobs[i].Free;
  end;
end;

function TImprovementService.Campaign(const aCases: variant;
  const aClient: ILlmClient; const aBudget: ICampaignBudget;
  const aCancel: ICancelToken): variant;
begin
  result := RunCampaign(aCases, aClient, aBudget, aCancel);
end;

procedure TImprovementService.CheckOpen;
begin
  if fClosing then
    EGraph.RaiseU('The improvement service is closing');
end;

procedure TImprovementService.Reap;
var
  i: PtrInt;
begin
  for i := high(fJobs) downto 0 do
    if InterlockedCompareExchange(TCampaignWorker(fJobs[i]).Done, 0, 0) <> 0 then
    begin
      fJobs[i].WaitFor;
      fJobs[i].Free;
      fJobs[i] := fJobs[high(fJobs)];
      SetLength(fJobs, high(fJobs));
    end;
end;

function TImprovementService.Clients: TOnAgentClient;
var
  kind: INodeKind;
  node: TObject;
begin
  result := nil;
  kind := nil;
  if fRegistry <> nil then
    kind := fRegistry.Find('agent');
  if kind <> nil then
  begin
    node := kind as TObject;
    if node is TAgentNode then
      result := TAgentNode(node).OnClient;
  end;
  if not Assigned(result) then
    EGraph.RaiseU('No model of this computer can be run here');
end;

function TImprovementService.Runs(const aUser: RawUtf8; aId: Int64): boolean;
var
  job: TCampaignWorker;
  scope: RawUtf8;
  i: PtrInt;
begin
  result := true;
  scope := AgentRunScope(aUser);
  for i := 0 to high(fJobs) do
  begin
    job := TCampaignWorker(fJobs[i]);
    if (job.Id = aId) and
       (job.Scope = scope) and
       (InterlockedCompareExchange(job.Done, 0, 0) = 0) then
      exit;
  end;
  result := false;
end;

function TImprovementService.Load(const aUser: RawUtf8; aId: Int64): variant;
var
  found: boolean;
begin
  VarClear(result);
  found := false;
  if aId > 0 then
    try
      result := fStore.LoadCampaign(aUser, aId);
      found := _Safe(result)^.IsObject;
    except
      // the campaign of another user is one which is not there
      on E: EGraph do
        found := false;
    end;
  if not found then
    EGraph.RaiseU('Unknown campaign');
end;

procedure TImprovementService.Keep(const aUser: RawUtf8; aId: Int64;
  const aCampaign: variant);
var
  data: variant;
begin
  // what is stored has no identifier of its own: a number stays a number
  data := _Json(VariantSaveJson(aCampaign), JSON_FAST_FLOAT);
  _Safe(data)^.Delete('id');
  fStore.UpdateCampaign(aUser, aId, data);
end;

function TImprovementService.Need(const aUser: RawUtf8; aId: Int64): variant;
begin
  result := Load(aUser, aId);
  if (_Safe(result)^.U[M_STATE] <> CAMPAIGN_RUNNING) or
     Runs(aUser, aId) then
    exit;
  // its thread ended since, and stored what it became - or it was the
  // thread of a process which is not there any more
  result := Load(aUser, aId);
  if _Safe(result)^.U[M_STATE] <> CAMPAIGN_RUNNING then
    exit;
  Put(result, M_STATE, CAMPAIGN_STOPPED);
  Keep(aUser, aId, result);
end;

// Keep comparisons readable for history. A new judge or baseline makes
// the previous verdict unusable, even before an editor asks for a draft.
procedure TImprovementService.CheckEvaluation(const aUser: RawUtf8; aId: Int64;
  var aCampaign: variant);
var
  source: TImprovementSource;
  report: variant;
begin
  if (_Safe(aCampaign)^.U[M_STATE] <> CAMPAIGN_COMPLETED) then
    exit;
  if _Safe(aCampaign)^.U[M_RULES] = EVALUATION then
    try
      CampaignSource(aCampaign, aId, source);
      NeedCurrent(aUser, source);
      exit;
    except
      on E: EGraph do
        ;
    end;
  Put(aCampaign, M_ELIGIBLE, false);
  report := _Safe(aCampaign)^.GetValueOrNull(M_REPORT);
  if _Safe(report)^.IsObject then
  begin
    Put(report, M_ELIGIBLE, false);
    Put(report, 'reason', 'The published agent or the evaluation changed. Run a new campaign.');
    Put(aCampaign, M_REPORT, report);
  end;
end;

function TImprovementService.Read(const aUser: RawUtf8; aId: Int64): variant;
begin
  fLock.Lock;
  try
    result := Need(aUser, aId);
    CheckEvaluation(aUser, aId, result);
  finally
    fLock.UnLock;
  end;
end;

procedure TImprovementService.CaseSource(const aCase: variant; aId: Int64;
  out aSource: TImprovementSource; out aPrompt: RawUtf8;
  out aHoldout: boolean);
var
  c: PDocVariantData;
  why: RawUtf8;
  version: Int64;
  i: PtrInt;
begin
  c := _Safe(aCase);
  aPrompt := '';
  aHoldout := false;
  aSource.Version := 0;
  why := '';
  if not c^.IsObject then
    why := 'it is not a case'
  else
  begin
    aSource.Agent := c^.U['agent'];
    aSource.Domain := c^.U['domain'];
    i := c^.GetValueIndex('prompt');
    if (i >= 0) and
       VarIsStr(c^.Values[i]) then
      aPrompt := VariantToUtf8(c^.Values[i]);
    aHoldout := IsTrue(c, 'holdout');
    i := c^.GetValueIndex('holdout');
    if not IsAgentName(aSource.Agent) then
      why := 'it names no agent'
    else if not WholeOf(c^.GetValueOrNull('version'), version) or
            (version <= 0) or
            (version > maxInt) then
      why := 'it has no version of its agent'
    else if not OneLine(aSource.Domain, IMPROVEMENT_DOMAIN_MAX) then
      why := 'it has no domain'
    else if (i < 0) or
            (Direct(c^.Values[i])^.VType <> varBoolean) then
      why := 'it does not say whether it is held out'
    else if TrimU(aPrompt) = '' then
      why := 'it has no prompt'
    else
    begin
      aSource.Version := integer(version);
      why := Unsupported(c^.GetValueOrNull(M_DEFINITION), aSource.Def);
      if why = '' then
        aSource.Settings := AgentDefinitionToJson(aSource.Def);
    end;
  end;
  if why = '' then
    exit;
  // a refusal names a member, and never repeats what a case has
  if aId > 0 then
    EGraph.RaiseUtf8('Case % is not used: %', [aId, why]);
  EGraph.RaiseUtf8('This run gives no case: %', [why]);
end;

procedure TImprovementService.CampaignSource(const aCampaign: variant;
  aId: Int64; out aSource: TImprovementSource);
var
  c: PDocVariantData;
  why: RawUtf8;
begin
  c := _Safe(aCampaign);
  aSource.Agent := c^.U[M_AGENT];
  aSource.Version := c^.I[M_VERSION];
  aSource.Domain := c^.U[M_DOMAIN];
  why := Unsupported(c^.GetValueOrNull(M_DEFINITION), aSource.Def);
  if (why = '') and
     (not IsAgentName(aSource.Agent) or
      (aSource.Version <= 0)) then
    why := 'it names no version of an agent';
  if why <> '' then
    EGraph.RaiseUtf8('Campaign % is not used: %', [aId, why]);
  aSource.Settings := AgentDefinitionToJson(aSource.Def);
end;

function TImprovementService.Gather(const aUser: RawUtf8;
  const aIds: TInt64DynArray; out aSource: TImprovementSource): variant;
var
  one: variant;
  source: TImprovementSource;
  prompt: RawUtf8;
  train, held: TRawUtf8DynArray;
  holdout, found: boolean;
  i: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  train := nil;
  held := nil;
  for i := 0 to high(aIds) do
  begin
    found := false;
    try
      one := fStore.LoadCase(aUser, aIds[i]);
      found := _Safe(one)^.IsObject;
    except
      // the case of another user is one which is not there
      on E: EGraph do
        found := false;
    end;
    if not found then
      EGraph.RaiseUtf8('Unknown case %', [aIds[i]]);
    CaseSource(one, aIds[i], source, prompt, holdout);
    if i = 0 then
      aSource := source
    // the name of an agent has no case
    else if not IdemPropNameU(source.Agent, aSource.Agent) or
            (source.Version <> aSource.Version) then
      EGraph.RaiseUtf8('Case % is of another agent, or of another version ' +
        'of it: a campaign improves one version of one agent', [aIds[i]])
    else if source.Domain <> aSource.Domain then
      EGraph.RaiseUtf8('Case % is of another domain: a campaign has one',
        [aIds[i]])
    else if source.Settings <> aSource.Settings then
      EGraph.RaiseUtf8('Case % was captured with other settings of its agent',
        [aIds[i]]);
    // the store says which case it gave
    Put(one, 'id', aIds[i]);
    _Safe(result)^.AddItem(one);
    if holdout then
      AddRawUtf8(held, Judged(prompt))
    else
      AddRawUtf8(train, Judged(prompt));
  end;
  if train = nil then
    EGraph.RaiseU('A campaign needs a case which is not held out: it ' +
      'improves with them');
  if held = nil then
    EGraph.RaiseU('A campaign needs a held-out case: its candidate is ' +
      'judged on them');
  // what a candidate is judged on is nothing it was improved with
  for i := 0 to high(held) do
    if FindRawUtf8(train, held[i]) >= 0 then
      EGraph.RaiseU('A held-out case asks what another case of this campaign ' +
        'asks: the two sides share no prompt');
end;

procedure TImprovementService.NeedCurrent(const aUser: RawUtf8;
  const aSource: TImprovementSource);
var
  row: variant;
begin
  // what runs when nobody names a version - raises if it may not be used
  row := fWriter.Resolve(aUser, aSource.Agent, 0);
  if VarIsEmptyOrNull(row) then
    EGraph.RaiseUtf8('The agent [%] is not published any more',
      [aSource.Agent]);
  if _Safe(row)^.I['version'] <> aSource.Version then
    EGraph.RaiseUtf8('[%] was published again: version % is not the one ' +
      'which runs any more. Capture cases from new runs', [aSource.Agent,
      aSource.Version]);
  if SettingsOf(_Safe(row)^.GetValueOrNull(M_DEFINITION)) <>
       aSource.Settings then
    EGraph.RaiseUtf8('Version % of [%] is not what these cases were ' +
      'captured with', [aSource.Version, aSource.Agent]);
end;

procedure TImprovementService.Spent(const aUser: RawUtf8; aId: Int64;
  aCalls: integer);
var
  c: variant;
begin
  fLock.Lock;
  try
    c := Load(aUser, aId);
    if _Safe(c)^.U[M_STATE] <> CAMPAIGN_RUNNING then
      EGraph.RaiseU('The campaign does not run any more');
    if (aCalls <= _Safe(c)^.I[M_CALLS]) or
       (aCalls > _Safe(c)^.I[M_MAXCALLS]) then
      EGraph.RaiseU('The campaign has no call left');
    Put(c, M_CALLS, aCalls);
    Keep(aUser, aId, c);
  finally
    fLock.UnLock;
  end;
end;

procedure TImprovementService.Ended(aJob: TThread; const aState: RawUtf8;
  const aReport: variant);
var
  job: TCampaignWorker;
  c, shown: variant;
  source: TImprovementSource;
  def: TAgentDefinition;
  state: RawUtf8;
  calls: Int64;
begin
  job := TCampaignWorker(aJob);
  state := aState;
  fLock.Lock;
  try
    c := Load(job.User, job.Id);
    // never less than what was stored before each call, never more than
    // what was allowed
    calls := job.Budget.Calls;
    if calls < _Safe(c)^.I[M_CALLS] then
      calls := _Safe(c)^.I[M_CALLS];
    if calls > _Safe(c)^.I[M_MAXCALLS] then
      calls := _Safe(c)^.I[M_MAXCALLS];
    Put(c, M_CALLS, calls);
    Put(c, M_ELIGIBLE, false);
    _Safe(c)^.Delete(M_REPORT);
    if state = CAMPAIGN_COMPLETED then
      try
        CampaignSource(c, job.Id, source);
        shown := PublicReport(aReport);
        if (_Safe(shown)^.U[M_PROMPT] <> _Safe(aReport)^.U[M_PROMPT]) or
           (NoCandidate(shown, source.Def, def) <> '') then
          Put(shown, M_ELIGIBLE, false);
        Put(c, M_RULES, EVALUATION);
        Put(c, M_REPORT, shown);
        Put(c, M_ELIGIBLE, IsTrue(_Safe(shown), M_ELIGIBLE));
      except
        on E: Exception do
        begin
          _Safe(c)^.Delete(M_REPORT);
          Put(c, M_ELIGIBLE, false);
          state := CAMPAIGN_FAILED;
        end;
      end;
    Put(c, M_STATE, state);
    Keep(job.User, job.Id, c);
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.CaptureCase(const aUser: RawUtf8; aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean): variant;
var
  node, domain, prompt: RawUtf8;
  list, data: variant;
  one: PDocVariantData;
  source: TImprovementSource;
  holdout: boolean;
  id: Int64;
  i: PtrInt;
begin
  if aRun <= 0 then
    EGraph.RaiseU('Say which run the case is captured from');
  node := TrimU(aNode);
  if not OneLine(node, IMPROVEMENT_NODE_MAX) then
    EGraph.RaiseUtf8('Say which agent node of the run is captured: its ' +
      'identifier, on one line, up to % bytes', [IMPROVEMENT_NODE_MAX]);
  domain := TrimU(aDomain);
  if not OneLine(domain, IMPROVEMENT_DOMAIN_MAX) then
    EGraph.RaiseUtf8('Say the domain of the case: one line, up to % bytes',
      [IMPROVEMENT_DOMAIN_MAX]);
  if (length(aExpected) > IMPROVEMENT_EXPECTED_MAX) or
     not IsValidUtf8(aExpected) or
     (PosExChar(#0, aExpected) > 0) then
    EGraph.RaiseUtf8('The expected answer is a text, up to % bytes',
      [IMPROVEMENT_EXPECTED_MAX]);
  fLock.Lock;
  try
    CheckOpen;
    list := fStore.Cases(aUser);
    if _Safe(list)^.Count >= IMPROVEMENT_CASES_MAX then
      EGraph.RaiseUtf8('% cases are kept at most', [IMPROVEMENT_CASES_MAX]);
    for i := 0 to _Safe(list)^.Count - 1 do
    begin
      one := _Safe(_Safe(list)^.Values[i]);
      if (one^.I['run'] = aRun) and
         (one^.U['node'] = node) then
        EGraph.RaiseUtf8('This node of run % is already case %', [aRun,
          one^.I['id']]);
    end;
    // who reads the run says whether it is one of this user, completed, and
    // what its agent was asked
    data := CaptureAgentCase(fDatabase.Graphs, fWriter, aUser, aRun, node,
      domain, aExpected, aHoldout, fDatabase.Sessions);
    CaseSource(data, 0, source, prompt, holdout);
    // a run of an agent which was published again since is an old story
    NeedCurrent(aUser, source);
    id := fStore.AddCase(aUser, data);
    result := PublicCase(id, data);
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.CreateCampaign(const aUser: RawUtf8;
  const aCases: variant; aMaxCalls: integer): variant;
var
  ids: TInt64DynArray;
  source: TImprovementSource;
  data, list: variant;
  id: Int64;
  i: PtrInt;
begin
  if (aMaxCalls < 1) or
     (aMaxCalls > IMPROVEMENT_CALLS_MAX) then
    EGraph.RaiseUtf8('A campaign asks its model from 1 to % times',
      [IMPROVEMENT_CALLS_MAX]);
  IdsOf(aCases, ids);
  fLock.Lock;
  try
    CheckOpen;
    if _Safe(fStore.Campaigns(aUser))^.Count >= IMPROVEMENT_CAMPAIGNS_MAX then
      EGraph.RaiseUtf8('% campaigns are kept at most',
        [IMPROVEMENT_CAMPAIGNS_MAX]);
    // read and checked now, and again when it starts
    Gather(aUser, ids, source);
    NeedCurrent(aUser, source);
    TDocVariant.NewFast(list, dvArray);
    for i := 0 to high(ids) do
      _Safe(list)^.AddItem(ids[i]);
    data := _ObjFast([
      M_STATE, CAMPAIGN_CREATED,
      M_AGENT, source.Agent,
      M_VERSION, source.Version,
      M_DOMAIN, source.Domain,
      M_MAXCALLS, aMaxCalls,
      M_CALLS, 0,
      M_ELIGIBLE, false,
      M_CASES, list,
      M_DEFINITION, AgentDefinitionToVariant(source.Def)]);
    id := fStore.AddCampaign(aUser, data);
    result := Summary(id, data);
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.StartCampaign(const aUser: RawUtf8;
  aCampaign: Int64): variant;
var
  c, cases: variant;
  ids: TInt64DynArray;
  source, found: TImprovementSource;
  state: RawUtf8;
  spent, limit: Int64;
  job: TCampaignWorker;
  ask: TOnAgentClient;
  i: PtrInt;
begin
  fLock.Lock;
  try
    CheckOpen;
    Reap;
    c := Need(aUser, aCampaign);
    state := _Safe(c)^.U[M_STATE];
    if state = CAMPAIGN_RUNNING then
      EGraph.RaiseUtf8('Campaign % already runs', [aCampaign]);
    if (state <> CAMPAIGN_CREATED) and
       (state <> CAMPAIGN_STOPPED) then
      EGraph.RaiseUtf8('Campaign % is %: only one which was created or ' +
        'stopped is started', [aCampaign, state]);
    // a model of this computer is asked by one campaign at a time
    for i := 0 to high(fJobs) do
      if InterlockedCompareExchange(TCampaignWorker(fJobs[i]).Done, 0, 0) = 0 then
        EGraph.RaiseU('Another campaign runs: wait for its end, or stop it');
    spent := _Safe(c)^.I[M_CALLS];
    limit := _Safe(c)^.I[M_MAXCALLS];
    if (limit < 1) or
       (limit > IMPROVEMENT_CALLS_MAX) or
       (spent < 0) then
      EGraph.RaiseUtf8('Campaign % is not used: it does not say its calls',
        [aCampaign]);
    if spent >= limit then
      EGraph.RaiseUtf8('Campaign % asked its model the % times it was ' +
        'allowed', [aCampaign, limit]);
    // its cases and its agent are read again: it starts from what is there
    // now, or it does not start
    CampaignSource(c, aCampaign, source);
    IdsOf(_Safe(c)^.GetValueOrNull(M_CASES), ids);
    cases := Gather(aUser, ids, found);
    if not IdemPropNameU(found.Agent, source.Agent) or
       (found.Version <> source.Version) or
       (found.Domain <> source.Domain) or
       (found.Settings <> source.Settings) then
      EGraph.RaiseUtf8('The cases of campaign % are not the ones it was ' +
        'created with', [aCampaign]);
    NeedCurrent(aUser, source);
    ask := Clients;
    job := TCampaignWorker.Create({suspended=}true);
    try
      job.FreeOnTerminate := false;
      job.Service := self;
      job.User := aUser;
      job.Scope := AgentRunScope(aUser);
      job.Id := aCampaign;
      job.Model := source.Def.Model;
      job.Cases := cases;
      job.OnClient := ask;
      job.Cancel := TAgentCancel.Create;
      job.Budget := TStoredBudget.Create(self, aUser, aCampaign, spent, limit,
        job.Cancel);
      Put(c, M_STATE, CAMPAIGN_RUNNING);
      Put(c, M_ELIGIBLE, false);
      _Safe(c)^.Delete(M_REPORT);
      Keep(aUser, aCampaign, c);
    except
      job.Free;
      raise;
    end;
    SetLength(fJobs, length(fJobs) + 1);
    fJobs[high(fJobs)] := job;
    job.Start;
    result := Summary(aCampaign, c);
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.StopCampaign(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
var
  job: TCampaignWorker;
  scope: RawUtf8;
  i: PtrInt;
begin
  result := false;
  scope := AgentRunScope(aUser);
  fLock.Lock;
  try
    // the campaign of another user is unknown, not one which does not run
    Need(aUser, aCampaign);
    for i := 0 to high(fJobs) do
    begin
      job := TCampaignWorker(fJobs[i]);
      if (job.Id = aCampaign) and
         (job.Scope = scope) and
         (InterlockedCompareExchange(job.Done, 0, 0) = 0) and
         not job.Cancel.Cancelled then
      begin
        job.Cancel.Cancel;
        result := true;
      end;
    end;
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.CampaignResults(const aUser: RawUtf8;
  aCampaign: Int64): variant;
var
  c, report: variant;
begin
  c := Read(aUser, aCampaign);
  result := Summary(aCampaign, c);
  SetVariantNull(report);
  if _Safe(c)^.U[M_STATE] = CAMPAIGN_COMPLETED then
    report := PublicReport(_Safe(c)^.GetValueOrNull(M_REPORT));
  _Safe(result)^.AddValue(M_REPORT, report);
end;

function TImprovementService.CompareCandidate(const aUser: RawUtf8;
  aCampaign: Int64): variant;
var
  c: variant;
begin
  c := Read(aUser, aCampaign);
  if _Safe(c)^.U[M_STATE] <> CAMPAIGN_COMPLETED then
    EGraph.RaiseUtf8('Campaign % compared nothing: it is %', [aCampaign,
      _Safe(c)^.U[M_STATE]]);
  result := PublicReport(_Safe(c)^.GetValueOrNull(M_REPORT));
end;

function TImprovementService.CreateCandidateVersion(const aUser: RawUtf8;
  aCampaign: Int64): variant;
var
  c, row: variant;
  source: TImprovementSource;
  def: TAgentDefinition;
  why, settings: RawUtf8;
  base, stored: integer;
begin
  c := Read(aUser, aCampaign);
  if _Safe(c)^.U[M_STATE] <> CAMPAIGN_COMPLETED then
    EGraph.RaiseUtf8('Campaign % has no candidate: it is %', [aCampaign,
      _Safe(c)^.U[M_STATE]]);
  CampaignSource(c, aCampaign, source);
  why := NoCandidate(_Safe(c)^.GetValueOrNull(M_REPORT), source.Def, def);
  if (why = '') and
     not IsTrue(_Safe(c), M_ELIGIBLE) then
    why := 'its candidate was not found better than what is published';
  if why <> '' then
    EGraph.RaiseUtf8('Campaign % gives no new version: %', [aCampaign, why]);
  settings := AgentDefinitionToJson(def);
  // read, checked and written with nobody else in between: the writer
  // enters the same store
  fDatabase.AgentVersions.Enter;
  try
    // what is published is still what the campaign improved
    NeedCurrent(aUser, source);
    row := fWriter.LoadAgent(aUser, source.Agent, 0);
    base := _Safe(row)^.I['version'];
    // nothing was written since, but the draft this campaign already gave
    if (base <> source.Version) and
       ((_Safe(row)^.U['origin'] <> IMPROVEMENT_ORIGIN) or
        IsTrue(_Safe(row), 'approved') or
        (SettingsOf(_Safe(row)^.GetValueOrNull(M_DEFINITION)) <> settings)) then
      EGraph.RaiseUtf8('[%] was written since campaign % read it: it is at ' +
        'version %, and the candidate would be written over what nobody ' +
        'compared', [source.Agent, aCampaign, base]);
    // a draft which says that no user wrote it: the writer refuses it if
    // the agent is not at this version any more
    stored := fWriter.SaveAgentDraft(aUser, source.Agent,
      AgentDefinitionToVariant(def), base, IMPROVEMENT_ORIGIN);
    result := fWriter.LoadAgent(aUser, source.Agent, stored);
    if VarIsEmptyOrNull(result) or
       IsTrue(_Safe(result), 'approved') or
       (_Safe(result)^.I['published'] <> source.Version) then
      EGraph.RaiseUtf8('The candidate of campaign % was not stored as a ' +
        'draft', [aCampaign]);
  finally
    fDatabase.AgentVersions.Leave;
  end;
end;

function TImprovementService.ListImprovementCases(
  const aUser: RawUtf8): variant;
var
  list: variant;
  i: PtrInt;
begin
  list := fStore.Cases(aUser);
  TDocVariant.NewFast(result, dvArray);
  for i := 0 to _Safe(list)^.Count - 1 do
    _Safe(result)^.AddItem(PublicCase(
      _Safe(_Safe(list)^.Values[i])^.I['id'], _Safe(list)^.Values[i]));
end;

function TImprovementService.ListCampaigns(const aUser: RawUtf8): variant;
var
  list, c: variant;
  id: Int64;
  i: PtrInt;
begin
  TDocVariant.NewFast(result, dvArray);
  fLock.Lock;
  try
    list := fStore.Campaigns(aUser);
    for i := 0 to _Safe(list)^.Count - 1 do
    begin
      c := _Safe(list)^.Values[i];
      id := _Safe(c)^.I['id'];
      // what a process left as running is stopped where it is read
      if (_Safe(c)^.U[M_STATE] = CAMPAIGN_RUNNING) and
         not Runs(aUser, id) then
        c := Need(aUser, id);
      CheckEvaluation(aUser, id, c);
      _Safe(result)^.AddItem(Summary(id, c));
    end;
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.DeleteImprovementCase(const aUser: RawUtf8;
  aCase: Int64): boolean;
var
  list: variant;
  c, ids: PDocVariantData;
  id: Int64;
  found: boolean;
  i, j: PtrInt;
begin
  // locked as CreateCampaign is: no campaign is made of it meanwhile
  fLock.Lock;
  try
    CheckOpen;
    found := false;
    if aCase > 0 then
      try
        found := _Safe(fStore.LoadCase(aUser, aCase))^.IsObject;
      except
        // the case of another user is one which is not there
        on E: EGraph do
          found := false;
      end;
    if not found then
      EGraph.RaiseUtf8('Unknown case %', [aCase]);
    // a campaign reads its cases again when it starts, whatever its state:
    // one which is kept keeps them
    list := fStore.Campaigns(aUser);
    for i := 0 to _Safe(list)^.Count - 1 do
    begin
      c := _Safe(_Safe(list)^.Values[i]);
      ids := _Safe(c^.GetValueOrNull(M_CASES));
      for j := 0 to ids^.Count - 1 do
        if WholeOf(ids^.Values[j], id) and
           (id = aCase) then
          EGraph.RaiseUtf8('Case % is one of campaign %: delete the campaign ' +
            'first', [aCase, c^.I['id']]);
    end;
    fStore.DeleteCase(aUser, aCase);
    result := true;
  finally
    fLock.UnLock;
  end;
end;

function TImprovementService.DeleteCampaign(const aUser: RawUtf8;
  aCampaign: Int64): boolean;
begin
  fLock.Lock;
  try
    CheckOpen;
    // what a process left as running is stopped here, and may be removed;
    // one which runs stores its state within this lock until its end
    if _Safe(Need(aUser, aCampaign))^.U[M_STATE] = CAMPAIGN_RUNNING then
      EGraph.RaiseUtf8('Campaign % runs: stop it, and wait for its end',
        [aCampaign]);
    // nothing else: its cases and what was written of its agent stay
    fStore.DeleteCampaign(aUser, aCampaign);
    result := true;
  finally
    fLock.UnLock;
  end;
end;

end.
