/// composition of all layers from a JSON configuration
// - part of the harness2-pascal project
unit harness.serv.host;

{
  *****************************************************************************

    The only unit which knows every implementation: database, model provider,
    process execution, and the improvement loop using them as interfaces.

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
  mormot.core.data,
  mormot.core.rtti,
  mormot.core.json,
  mormot.core.variants,
  mormot.crypt.core,
  mormot.ai.llm,
  mormot.ai.llm.openai,
  mormot.ai.llm.anthropic,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.app.session,
  harness.app.native,
  harness.app.evidence,
  harness.app.improve,
  harness.app.improve.result,
  harness.infra.folder,
  harness.infra.process,
  harness.infra.cli,
  harness.infra.python,
  harness.infra.store.orm;

type
  /// exception raised on invalid configuration
  EHarnessConfig = class(ESynException);

  /// how to reach the models
  TProviderConfig = class(TSynPersistent)
  protected
    fKind, fBaseUrl, fApiKeyEnv: RawUtf8;
    fTimeoutSeconds: integer;
  public
    constructor Create; override;
  published
    /// 'openai' (by default) for any compatible server, or 'anthropic'
    property Kind: RawUtf8
      read fKind write fKind;
    /// default is the official URL of this kind
    property BaseUrl: RawUtf8
      read fBaseUrl write fBaseUrl;
    /// name of the environment variable containing the API key
    // - the key itself should never be part of the configuration
    property ApiKeyEnv: RawUtf8
      read fApiKeyEnv write fApiKeyEnv;
    /// maximum duration of one request - default 600
    property TimeoutSeconds: integer
      read fTimeoutSeconds write fTimeoutSeconds;
  end;

  /// settings of one agent
  TAgentConfig = class(TSynPersistent)
  protected
    fModel, fCli, fConfigDir: RawUtf8;
    fAllowRun: boolean;
    fMaxTurns, fMaxTokens, fTimeoutSeconds: integer;
    fMaxUsd: double;
  public
    constructor Create; override;
    function Options(const aDefaultModel: RawUtf8): TAgentOptions;
  published
    /// default is the Worker model
    property Model: RawUtf8
      read fModel write fModel;
    /// use an installed program instead of the Provider: claude, codex or agy
    // - only for the Proposer and the Selector
    // - MaxTurns is then ignored, and Model may be void for its default one
    property Cli: RawUtf8
      read fCli write fCli;
    /// optional configuration folder of this program, i.e. which account to use
    // - set as CLAUDE_CONFIG_DIR or CODEX_HOME, e.g. '~/.claude-work'
    property ConfigDir: RawUtf8
      read fConfigDir write fConfigDir;
    /// allow this agent to execute commands on this computer
    property AllowRun: boolean
      read fAllowRun write fAllowRun;
    property MaxTurns: integer
      read fMaxTurns write fMaxTurns;
    property MaxTokens: integer
      read fMaxTokens write fMaxTokens;
    property TimeoutSeconds: integer
      read fTimeoutSeconds write fTimeoutSeconds;
    property MaxUsd: double
      read fMaxUsd write fMaxUsd;
  end;

  /// USD per million tokens
  TPriceConfig = class(TSynPersistent)
  protected
    fModel: RawUtf8;
    fInput, fOutput: double;
  published
    /// a name or a pattern, e.g. 'gpt-5*'
    property Model: RawUtf8
      read fModel write fModel;
    property Input: double
      read fInput write fInput;
    property Output: double
      read fOutput write fOutput;
  end;
  TPriceConfigObjArray = array of TPriceConfig;

  /// one task
  TTaskConfig = class(TSynPersistent)
  protected
    fName, fDomain, fPrompt, fFiles: RawUtf8;
    fCriteria: TRawUtf8DynArray;
  published
    property Name: RawUtf8
      read fName write fName;
    property Domain: RawUtf8
      read fDomain write fDomain;
    property Prompt: RawUtf8
      read fPrompt write fPrompt;
    /// optional folder of the source files
    property Files: RawUtf8
      read fFiles write fFiles;
    /// what is verified on the selected output - never seen by the other models
    property Criteria: TRawUtf8DynArray
      read fCriteria write fCriteria;
  end;
  TTaskConfigObjArray = array of TTaskConfig;

  /// content of the JSON configuration
  // - all folders are relative to the configuration file
  THarnessConfig = class(TSynAutoCreateFields)
  protected
    fName, fDatabase, fHarness, fTag, fWork, fDomainWord, fDeliverableWord,
      fDomainGuidance, fSelectionChecks: RawUtf8;
    fProvider: TProviderConfig;
    fWorker, fProposer, fSelector, fJudge: TAgentConfig;
    fPrices: TPriceConfigObjArray;
    fK, fConcurrency, fDomainConcurrency: integer;
    fSeed: Int64;
    fParallel, fSequential: boolean;
    fMaxTaskUsd: double;
    fSecret: TRawUtf8DynArray;
    fTasks: TTaskConfigObjArray;
  public
    constructor Create; override;
    /// parse some JSON, or raise EHarnessConfig
    // - unknown properties are refused
    procedure FromJson(const aJson: RawUtf8);
  published
    property Name: RawUtf8
      read fName write fName;
    /// SQLite3 file - default 'harness2.db'
    property Database: RawUtf8
      read fDatabase write fDatabase;
    property Provider: TProviderConfig
      read fProvider;
    /// the agent to be improved
    property Worker: TAgentConfig
      read fWorker;
    /// the agent which improves the harness
    property Proposer: TAgentConfig
      read fProposer;
    /// the agent which selects the outputs and writes the experience
    property Selector: TAgentConfig
      read fSelector;
    /// the agent which verifies the selected outputs
    property Judge: TAgentConfig
      read fJudge;
    property Prices: TPriceConfigObjArray
      read fPrices write fPrices;
    /// folder of the initial harness
    property Harness: RawUtf8
      read fHarness write fHarness;
    /// what the tasks are about, e.g. 'draft a lease contract'
    property Work: RawUtf8
      read fWork write fWork;
    property DomainWord: RawUtf8
      read fDomainWord write fDomainWord;
    property DeliverableWord: RawUtf8
      read fDeliverableWord write fDeliverableWord;
    property DomainGuidance: RawUtf8
      read fDomainGuidance write fDomainGuidance;
    property SelectionChecks: RawUtf8
      read fSelectionChecks write fSelectionChecks;
    /// number of candidates or rounds
    property K: integer
      read fK write fK;
    property Parallel: boolean
      read fParallel write fParallel;
    property Sequential: boolean
      read fSequential write fSequential;
    /// -1 for the regular order of the tasks
    property Seed: Int64
      read fSeed write fSeed;
    property Tag: RawUtf8
      read fTag write fTag;
    property Concurrency: integer
      read fConcurrency write fConcurrency;
    property DomainConcurrency: integer
      read fDomainConcurrency write fDomainConcurrency;
    property MaxTaskUsd: double
      read fMaxTaskUsd write fMaxTaskUsd;
    /// patterns of the source files hidden from the models
    property Secret: TRawUtf8DynArray
      read fSecret write fSecret;
    property Tasks: TTaskConfigObjArray
      read fTasks write fTasks;
  end;

  /// executes a configuration
  THarnessHost = class(TSynPersistent)
  protected
    fDatabase: THarnessDatabase;
    fRunner: TAgentRunner;
    fExecutor: TAgentExecutor;
    fPython: TPythonCheck;
    fBench: IWorkbench;
    fImprover: TImprover;
    function NewProposer(aAgent: TAgentConfig;
      const aDefaultModel: RawUtf8): IProposer;
  public
    /// aClient would replace the Provider settings
    constructor Create(aConfig: THarnessConfig; const aFolder: TFileName;
      const aClient: ILlmClient = nil); reintroduce;
    destructor Destroy; override;
    /// improve all tasks, then evaluate the selected outputs
    // - to be freed by ObjArrayClear()
    function Run: TTaskResultObjArray;
    property Improver: TImprover
      read fImprover;
    property Database: THarnessDatabase
      read fDatabase;
    /// executes the Worker and the Judge, e.g. to follow them by its OnEvent
    property Runner: TAgentRunner
      read fRunner;
  end;

/// the client of a provider
// - raise EHarnessConfig if its kind is unknown, or its key is not set
type
  /// called before a provider is reached - should raise if it may not be
  TOnProviderUrl = procedure(const aUrl: RawUtf8) of object;

  /// gives the client of a model of this computer, from the name of its file
  TOnNativeModel = function(const aName: RawUtf8; aGpu: boolean): ILlmClient of object;

  /// makes and keeps the clients of the providers which agents name
  // - thread-safe
  TLlmClients = class
  protected
    fSafe: TOSLock;
    fKeys: TRawUtf8DynArray;
    fClients: array of ILlmClient;
    fOnUrl: TOnProviderUrl;
    fOnNative: TOnNativeModel;
    fTimeoutSeconds: integer;
  public
    constructor Create;
    destructor Destroy; override;
    /// aKind is 'openai' for any compatible server, or 'anthropic' - aUrl is
    // '' for the official one, and aKey '' for a server which asks none
    function Client(const aKind, aUrl: RawUtf8; const aKey: SpiUtf8): ILlmClient;
    /// e.g. THttpPort.Check: an address which is given is checked first
    property OnUrl: TOnProviderUrl
      read fOnUrl write fOnUrl;
    /// e.g. TNativeModels.Client: the kinds 'native' and 'native-gpu' are then
    // known, and aUrl is the name of a model file
    property OnNative: TOnNativeModel
      read fOnNative write fOnNative;
    /// 300 by default
    property TimeoutSeconds: integer
      read fTimeoutSeconds write fTimeoutSeconds;
  end;

/// the client of a provider, from its kind, its address and its key
function NewLlmClientOf(const aKind, aUrl: RawUtf8; const aKey: SpiUtf8;
  aTimeoutSeconds: integer): ILlmClient;
function NewLlmClient(aProvider: TProviderConfig): ILlmClient;

/// raise EHarnessConfig if this folder contains any file
procedure CheckVoidFolder(const aFolder: TFileName);

/// write the selected harnesses and outputs into a new or void folder
procedure ExportResults(const aResults: TTaskResultObjArray;
  const aFolder: TFileName);


implementation

{ TProviderConfig }

constructor TProviderConfig.Create;
begin
  inherited Create;
  fKind := 'openai';
  fTimeoutSeconds := 600;
end;


{ TAgentConfig }

constructor TAgentConfig.Create;
begin
  inherited Create;
  fMaxTurns := 50;
end;

function TAgentConfig.Options(const aDefaultModel: RawUtf8): TAgentOptions;
begin
  result := AgentOptions(fModel);
  if fModel = '' then
    result.Model := aDefaultModel;
  result.AllowRun := fAllowRun;
  result.Limits.MaxTurns := fMaxTurns;
  result.Limits.MaxTokens := fMaxTokens;
  result.Limits.TimeoutMs := fTimeoutSeconds * 1000;
  result.Limits.MaxUsd := fMaxUsd;
end;


{ THarnessConfig }

constructor THarnessConfig.Create;
begin
  inherited Create;
  fName := 'work';
  fDatabase := 'harness2.db';
  fDomainWord := 'domain';
  fDeliverableWord := 'deliverable';
  fK := 1;
  fSeed := -1;
  fParallel := true;
  fSequential := true;
  fConcurrency := 2;
  fDomainConcurrency := 1;
end;

procedure THarnessConfig.FromJson(const aJson: RawUtf8);
begin
  if not ObjectLoadJson(self, RemoveCommentsFromJson(aJson)) then
    EHarnessConfig.RaiseU('Invalid JSON configuration, or unknown property');
  if fWork = '' then
    EHarnessConfig.RaiseU('"Work" is required: what are the tasks about?');
  if fWorker.Model = '' then
    EHarnessConfig.RaiseU('"Worker":{"Model":...} is required');
  if fTasks = nil then
    EHarnessConfig.RaiseU('"Tasks" is required');
  if (fWorker.Cli <> '') or
     (fJudge.Cli <> '') then
    EHarnessConfig.RaiseU('"Cli" is only for the "Proposer" and the "Selector"');
  if not (fParallel or fSequential) then
    EHarnessConfig.RaiseU('"Parallel" or "Sequential" should be true');
end;


{ THarnessHost }

function NewLlmClientOf(const aKind, aUrl: RawUtf8; const aKey: SpiUtf8;
  aTimeoutSeconds: integer): ILlmClient;
var
  c: TLlmProviderConfig;
begin
  if aKind = 'anthropic' then
    c := AnthropicConfig(aKey)
  else if aKind = 'openai' then
  begin
    c := OpenAIConfig(aKey);
    if aKey = '' then
      c.AuthScheme := lasNone;
  end
  else
    EHarnessConfig.RaiseUtf8('Unknown provider kind [%]', [aKind]);
  if aUrl <> '' then
    c.BaseUrl := aUrl;
  c.TimeoutMs := aTimeoutSeconds * 1000;
  if aKind = 'anthropic' then
    result := TAnthropicClient.Create(c)
  else
    result := TLlmClient.Create(c);
end;


{ TLlmClients }

constructor TLlmClients.Create;
begin
  inherited Create;
  fSafe.Init;
  fTimeoutSeconds := 300;
end;

destructor TLlmClients.Destroy;
begin
  fClients := nil;
  fSafe.Done;
  inherited Destroy;
end;

function TLlmClients.Client(const aKind, aUrl: RawUtf8;
  const aKey: SpiUtf8): ILlmClient;
var
  key: RawUtf8;
  i: PtrInt;
begin
  if (aKind = 'native') or
     (aKind = 'native-gpu') then
  begin
    if not Assigned(fOnNative) then
      EHarnessConfig.RaiseU('No model of this computer can be run here');
    // it keeps its own models
    result := fOnNative(aUrl, aKind = 'native-gpu');
    exit;
  end;
  if (aUrl <> '') and
     Assigned(fOnUrl) then
    fOnUrl(aUrl);
  // the key itself is not kept as such
  key := FormatUtf8('%|%|%', [aKind, aUrl, Sha256(aKey)]);
  fSafe.Lock;
  try
    for i := 0 to high(fKeys) do
      if fKeys[i] = key then
      begin
        result := fClients[i];
        exit;
      end;
    result := NewLlmClientOf(aKind, aUrl, aKey, fTimeoutSeconds);
    i := length(fKeys);
    SetLength(fKeys, i + 1);
    SetLength(fClients, i + 1);
    fKeys[i] := key;
    fClients[i] := result;
  finally
    fSafe.UnLock;
  end;
end;
function NewLlmClient(aProvider: TProviderConfig): ILlmClient;
var
  c: TLlmProviderConfig;
  key: RawUtf8;
begin
  if aProvider.ApiKeyEnv <> '' then
  begin
    key := TrimU(StringToUtf8(GetEnvironmentVariable(
      Utf8ToString(aProvider.ApiKeyEnv))));
    if key = '' then
      EHarnessConfig.RaiseUtf8('% environment variable is not set',
        [aProvider.ApiKeyEnv]);
  end;
  if aProvider.Kind = 'anthropic' then
    c := AnthropicConfig(key)
  else if aProvider.Kind = 'openai' then
  begin
    c := OpenAIConfig(key);
    if key = '' then
      c.AuthScheme := lasNone;
  end
  else
    EHarnessConfig.RaiseUtf8('Unknown provider kind [%]', [aProvider.Kind]);
  if aProvider.BaseUrl <> '' then
    c.BaseUrl := aProvider.BaseUrl;
  c.TimeoutMs := aProvider.TimeoutSeconds * 1000;
  if aProvider.Kind = 'anthropic' then
    result := TAnthropicClient.Create(c)
  else
    result := TLlmClient.Create(c);
end;

/// folder names are relative to the configuration file
function Located(const aRoot: TFileName; const aName: RawUtf8): TFileName;
begin
  result := NormalizeFileName(Utf8ToString(aName));
  if (result <> '') and
     (result[1] <> PathDelim) and
     (Pos(':', result) = 0) then
    result := IncludeTrailingPathDelimiter(aRoot) + result;
end;

procedure LoadFolder(const aRoot: TFileName; const aName: RawUtf8;
  aTree: TFileTree);
var
  dir: TFileName;
begin
  if aName = '' then
    exit;
  dir := Located(aRoot, aName);
  if not DirectoryExists(dir) then
    EHarnessConfig.RaiseUtf8('Unknown folder %', [dir]);
  FolderToTree(dir, aTree);
end;

function THarnessHost.NewProposer(aAgent: TAgentConfig;
  const aDefaultModel: RawUtf8): IProposer;
var
  o: TCliOptions;
begin
  if aAgent.Cli = '' then
  begin
    if aAgent.ConfigDir <> '' then
      EHarnessConfig.RaiseU('"ConfigDir" needs "Cli"');
    result := TAgentProposer.Create(fExecutor, aAgent.Options(aDefaultModel));
    exit;
  end;
  if aAgent.MaxTokens > 0 then
    EHarnessConfig.RaiseU('"MaxTokens" is not supported with "Cli"');
  o := CliOptions(CliKind(aAgent.Cli));
  o.Model := aAgent.Model;
  o.ConfigDir := Utf8ToString(aAgent.ConfigDir);
  o.AllowRun := aAgent.AllowRun;
  o.MaxUsd := aAgent.MaxUsd;
  if aAgent.TimeoutSeconds > 0 then
    o.TimeoutMs := aAgent.TimeoutSeconds * 1000;
  result := TCliProposer.Create(o, fRunner.Prices, fDatabase.Trees,
    fDatabase.Sessions);
end;

constructor THarnessHost.Create(aConfig: THarnessConfig;
  const aFolder: TFileName; const aClient: ILlmClient);
var
  client: ILlmClient;
  process: IProcessRunner;
  proposer, selector: IProposer;
  selecting: TAgentConfig;
  prompts: TWorkPrompts;
  worker, study: TAgentOptions;
  bench: TAgentWorkbench;
  task: TAgentTask;
  tree, base: TFileTree;
  db: TFileName;
  err: RawUtf8;
  census: THarnessCensus;
  modes: THarnessModes;
  i: PtrInt;
begin
  inherited Create;
  client := aClient;
  if client = nil then
    client := NewLlmClient(aConfig.Provider);
  if aConfig.Database <> '' then
    db := Located(aFolder, aConfig.Database);
  fDatabase := THarnessDatabase.Create(db);
  if aConfig.Worker.AllowRun or
     aConfig.Proposer.AllowRun or
     aConfig.Selector.AllowRun then // also used to check the scripts
    process := TProcessRunner.Create;
  fRunner := TAgentRunner.Create(client);
  for i := 0 to high(aConfig.Prices) do
    with aConfig.Prices[i] do
      fRunner.Prices.Add(Model, Input, Output);
  fExecutor := TAgentExecutor.Create(fRunner, fDatabase.Trees,
    fDatabase.Sessions, process);
  prompts := WorkPrompts(aConfig.Work);
  prompts.DomainWord := aConfig.DomainWord;
  prompts.DeliverableWord := aConfig.DeliverableWord;
  prompts.DomainGuidance := aConfig.DomainGuidance;
  prompts.SelectionChecks := aConfig.SelectionChecks;
  CheckWorkPrompts(prompts);
  worker := aConfig.Worker.Options('');
  bench := TAgentWorkbench.Create(aConfig.Name, fExecutor, worker,
    aConfig.Judge.Options(worker.Model), prompts);
  fBench := bench;
  bench.Secret := aConfig.Secret;
  for i := 0 to high(aConfig.Tasks) do
    with aConfig.Tasks[i] do
    begin
      if (Name = '') or
         (Prompt = '') then
        EHarnessConfig.RaiseUtf8('Task #% needs a name and a prompt', [i + 1]);
      task := TAgentTask.Create(Name, Domain, Prompt);
      try
        if Domain = '' then
          task.Domain := 'default';
        task.Criteria := Criteria;
        LoadFolder(aFolder, Files, task.Files);
        bench.Add(task);
        task := nil;
      finally
        task.Free;
      end;
    end;
  // fail now, rather than after some paid executions
  base := nil;
  tree := TFileTree.Create;
  try
    LoadFolder(aFolder, aConfig.Harness, tree);
    base := fBench.Surface.Extract(tree);
    if base.Count > 0 then
      err := fBench.Surface.Validate(base, fBench.AllowSubAgents,
        fBench.ReservedScripts, nil, census);
    if err <> '' then
      EHarnessConfig.RaiseUtf8('Invalid initial harness: %', [err]);
    bench.Base.Assign(base);
  finally
    base.Free;
    tree.Free;
  end;
  study := aConfig.Proposer.Options(worker.Model);
  proposer := NewProposer(aConfig.Proposer, worker.Model);
  selecting := aConfig.Selector;
  if (selecting.Cli = '') and
     (selecting.Model = '') and
     (aConfig.Proposer.Cli <> '') then
    selecting := aConfig.Proposer; // same program and account by default
  selector := NewProposer(selecting, study.Model);
  fImprover := TImprover.Create(fDatabase.Flows, fDatabase.Trees, fBench,
    proposer, selector);
  modes := [];
  if aConfig.Parallel then
    include(modes, hmParallel);
  if aConfig.Sequential then
    include(modes, hmSequential);
  fImprover.Modes := modes;
  fImprover.K := aConfig.K;
  fImprover.Seed := aConfig.Seed;
  fImprover.Tag := aConfig.Tag;
  fImprover.Concurrency := aConfig.Concurrency;
  fImprover.DomainConcurrency := aConfig.DomainConcurrency;
  fImprover.MaxTaskUsd := aConfig.MaxTaskUsd;
  if process <> nil then
  begin
    fPython := TPythonCheck.Create(process);
    if fPython.Available then
      fImprover.OnCheckScript := fPython.Check;
  end;
end;

destructor THarnessHost.Destroy;
begin
  fImprover.Free;
  fPython.Free;
  fBench := nil; // before the objects it uses
  fExecutor.Free;
  fRunner.Free;
  fDatabase.Free;
  inherited Destroy;
end;

function THarnessHost.Run: TTaskResultObjArray;
var
  i: PtrInt;
begin
  result := fImprover.RunAll(fImprover.Streams);
  for i := 0 to high(result) do
    fImprover.Judge(result[i]);
end;

procedure CheckVoidFolder(const aFolder: TFileName);
var
  existing: TFileTree;
begin
  if not DirectoryExists(aFolder) then
    exit;
  existing := TFileTree.Create;
  try
    FolderToTree(aFolder, existing);
    if existing.Count > 0 then
      EHarnessConfig.RaiseUtf8('% is not void', [aFolder]);
  finally
    existing.Free;
  end;
end;

procedure ExportResults(const aResults: TTaskResultObjArray;
  const aFolder: TFileName);
var
  all: TFileTree;
  summary: TDocVariantData;
  folder: RawUtf8;
  i, j: PtrInt;
begin
  CheckVoidFolder(aFolder);
  all := TFileTree.Create;
  try
    summary.InitFast(length(aResults), dvArray);
    for i := 0 to high(aResults) do
    begin
      summary.AddItem(aResults[i].ToVariant);
      for j := 0 to high(aResults[i].Modes) do
        with aResults[i].Modes[j] do
          if Selection.Ok then
          begin
            folder := Join([StringReplaceAll(aResults[i].Task, '/', '__'), '/',
              ToText(Mode)]);
            AddFolder(all, folder + '/harness',
              Stage(Selection.ChosenLabel).Harness);
            AddFolder(all, folder + '/output', Selection.Chosen.Files);
            all.Write(folder + '/trajectory.md', Selection.Chosen.Trajectory);
          end;
    end;
    all.Write('results.json', summary.ToJson('', '', jsonHumanReadable));
    TreeToFolder(all, aFolder);
  finally
    all.Free;
  end;
end;

initialization
  Rtti.RegisterObjArray(TypeInfo(TPriceConfigObjArray), TPriceConfig);
  Rtti.RegisterObjArray(TypeInfo(TTaskConfigObjArray), TTaskConfig);

end.
