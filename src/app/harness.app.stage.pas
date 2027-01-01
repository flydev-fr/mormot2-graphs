/// run an agent over some stored files, as a workflow step
// - part of the mormot2-graphs project
unit harness.app.stage;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.text,
  mormot.core.variants,
  mormot.orm.core,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.agent.output,
  harness.dom.bench,
  harness.app.tools,
  harness.app.session,
  harness.app.agent.context,
  harness.app.agent.factory,
  harness.app.flow;

type
  /// exception raised when an agent did not complete its work
  EAgentStage = class(EAgent);

  /// definition of an agent working on its own copy of some files
  TAgentStageDef = record
    Name: RawUtf8;
    Model: RawUtf8;
    SystemPrompt: RawUtf8;
    Rights: TWorkspaceRights;
    Limits: TAgentLimits;
    /// more tools than the ones of the files, or nil
    Tools: ILlmToolbox;
    /// who answers, when it is not the provider of the runner
    Client: ILlmClient;
    /// hash of the stored files of a harness, or '' for SystemPrompt alone
    // - the agent is then made as the one of a TAgentWorkbench task: told the
    // always-on text and the skills of the harness, with SystemPrompt void
    // - its files are beside the ones of the work while the agent runs, and
    // never in what it leaves
    // - only set by code: no parameter of a node gives it
    HarnessTree: RawUtf8;
    /// let the harness have sub-agents - false by default, and it is then
    // refused with any
    // - they have the files, the model, the limits and the Client of the
    // agent, and never its Tools
    AllowSubAgents: boolean;
    /// the value the agent has to give once its work is done
    // - nothing is asked, and nothing changes, with no Schema
    // - it is asked to who answered the work, the Client included, with no
    // tool: see TAgentRunner.RunStructured
    OutputPolicy: TAgentOutputPolicy;
  end;

  /// result of TAgentStage.Execute
  TAgentStageResult = record
    /// last text of the model
    Answer: RawUtf8;
    /// hash of the resulting files
    Tree: RawUtf8;
    /// the stored TOrmAgentSession
    Session: TID;
    /// the checked value of TAgentStageDef.OutputPolicy, and how many times
    // it was asked again - no value if none was asked
    Structured: TAgentOutputResult;
  end;

  /// executes agents from stored files to stored files
  // - thread-safe if the runner is
  TAgentStage = class(TSynPersistent)
  protected
    fRunner: TAgentRunner;
    fTrees: ITreeRepository;
    fSessions: ISessionRepository;
    fFactory: TAgentFactory;
  public
    /// aRunner is not owned - aProcess is only needed for wrRun
    constructor Create(aRunner: TAgentRunner; const aTrees: ITreeRepository;
      const aSessions: ISessionRepository;
      const aProcess: IProcessRunner = nil); reintroduce;
    destructor Destroy; override;
    /// whether an agent which names no provider of its own can run
    function HasProvider: boolean;
    /// run an agent over the aTree files, from a workflow step
    // - the cost, the session and the output are set to aContext
    // - raise EAgentStage if the agent did not complete: the session and its
    // files are stored anyway
    // - with an OutputPolicy, the output also has its "result" and
    // "validation":{"valid":true,"repairs":N}, and an agent which gave no
    // valid value did not complete
    // - raise EAgent before any request if wrRun is asked and nothing here
    // runs a program, if the harness of aDef is refused, or if its
    // OutputPolicy is not valid
    function Execute(aContext: TFlowContext; const aDef: TAgentStageDef;
      const aPrompt, aTree: RawUtf8): TAgentStageResult;
    /// run a session of aProposer over the aTree files, from a workflow step
    // - what it wrote is only kept if aKeepFiles is true
    // - the cost, the session and the output are set to aContext
    function ExecuteWith(aContext: TFlowContext; const aProposer: IProposer;
      const aLabel, aPrompt, aTree: RawUtf8;
      aKeepFiles: boolean): TAgentStageResult;
  end;

/// default agent definition: read and write files, 50 turns
function AgentStageDef(const aName, aModel, aSystemPrompt: RawUtf8): TAgentStageDef;

/// step fingerprint of an agent, its prompt, and its files
// - with a harness, also of its files and of what it may have
// - with an OutputPolicy, also of its schema and of its rules
function AgentFingerprint(const aDef: TAgentStageDef;
  const aPrompt, aTree: RawUtf8): RawUtf8;

/// retrieve the result of a TAgentStage step from its output
function AgentStageResult(const aOutput: variant): TAgentStageResult;


implementation

function AgentStageDef(const aName, aModel, aSystemPrompt: RawUtf8): TAgentStageDef;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Name := aName;
  result.Model := aModel;
  result.SystemPrompt := aSystemPrompt;
  result.Rights := [wrRead, wrWrite];
  result.Limits.MaxTurns := 50;
end;

function AgentFingerprint(const aDef: TAgentStageDef;
  const aPrompt, aTree: RawUtf8): RawUtf8;
begin
  // limits are not included: raising them should not run finished steps again
  result := Fingerprint([aDef.Name, aDef.Model, aDef.SystemPrompt,
    CardinalToHexLower(byte(aDef.Rights)), aPrompt, aTree]);
  // an agent with no harness keeps the fingerprint it always had
  if aDef.HarnessTree <> '' then
    result := Fingerprint([result, aDef.HarnessTree,
      UInt32ToUtf8(ord(aDef.AllowSubAgents)), AGENT_RUNTIME_PROMPT]);
  // as one which gives no value: how many repairs it may have is a limit
  if aDef.OutputPolicy.Schema <> '' then
    result := Fingerprint([result, aDef.OutputPolicy.Schema,
      aDef.OutputPolicy.Rules]);
end;

function AgentStageResult(const aOutput: variant): TAgentStageResult;
var
  d: PDocVariantData;
begin
  d := _Safe(aOutput);
  result.Answer := d^.U['answer'];
  result.Tree := d^.U['tree'];
  result.Session := d^.I['session'];
  // both are only there when a value was asked
  result.Structured.Value := d^.GetValueOrEmpty('result');
  result.Structured.Repairs := d^.O['validation']^.I['repairs'];
end;


{ TAgentStage }

constructor TAgentStage.Create(aRunner: TAgentRunner;
  const aTrees: ITreeRepository; const aSessions: ISessionRepository;
  const aProcess: IProcessRunner);
begin
  inherited Create;
  fRunner := aRunner;
  fTrees := aTrees;
  fSessions := aSessions;
  fFactory := TAgentFactory.Create(aProcess);
end;

destructor TAgentStage.Destroy;
begin
  fFactory.Free;
  inherited Destroy;
end;

type
  /// the budget of a flow, as a session sees it from one of its steps
  TStepMeter = class(TInterfacedObject, IAgentMeter)
  protected
    fContext: TFlowContext;
  public
    constructor Create(aContext: TFlowContext);
    procedure Spent(aUsd: double);
    function Left: double;
  end;

constructor TStepMeter.Create(aContext: TFlowContext);
begin
  inherited Create;
  fContext := aContext;
end;

procedure TStepMeter.Spent(aUsd: double);
begin
  fContext.Spending(aUsd);
end;

function TStepMeter.Left: double;
begin
  result := fContext.Flow.LeftUsd;
end;

function TAgentStage.HasProvider: boolean;
begin
  result := (fRunner <> nil) and
            fRunner.HasClient;
end;

function TAgentStage.Execute(aContext: TFlowContext;
  const aDef: TAgentStageDef; const aPrompt, aTree: RawUtf8): TAgentStageResult;
var
  context: IAgentExecutionContext;
  inputs: TAgentInputs;
  skills: TFileTree;
  agent: TAgent;
  session: TOrmAgentSession;
  output: variant;
begin
  agent := nil;
  session := nil;
  result.Structured.Repairs := 0;
  if fRunner = nil then
    EAgentStage.RaiseU('No provider of models is set up');
  if (aDef.Client = nil) and
     not fRunner.HasClient then
    EAgentStage.RaiseU('No provider of models is set up');
  // its own files, and the budget of the flow: what it costs is known to
  // the other steps as it comes
  context := fFactory.NewContext(aDef.Rights, aDef.Limits, aContext.Cancel,
    TStepMeter.Create(aContext));
  skills := nil;
  try
    if (aTree <> '') and
       not fTrees.LoadTree(aTree, context.Workspace) then
      EAgentStage.RaiseUtf8('Unknown files %', [aTree]);
    inputs := AgentInputs(aDef.Name, aDef.Model);
    inputs.SystemPrompt := aDef.SystemPrompt;
    inputs.Tools := aDef.Tools;
    inputs.Client := aDef.Client;
    if aDef.HarnessTree <> '' then
    begin
      // a copy of what is stored, which nothing here changes
      skills := TFileTree.Create;
      if not fTrees.LoadTree(aDef.HarnessTree, skills) then
        EAgentStage.RaiseUtf8('Unknown harness %', [aDef.HarnessTree]);
      inputs.Harness := skills;
      inputs.AllowSubAgents := aDef.AllowSubAgents;
    end;
    agent := fFactory.NewAgent(inputs, context);
    // the value is asked to the same agent, within its limits and the budget
    // of the flow; with no schema this is Run
    session := fRunner.RunStructured(agent, aPrompt, aDef.OutputPolicy,
      result.Structured, context.Cancel, context.Meter);
    aContext.Usd := aContext.Usd + session.Usd;
    aContext.Priced := aContext.Priced and
                       session.Priced;
    // what the harness brought is not a result, even if the agent wrote it
    context.Unmount;
    session.TreeBefore := aTree;
    session.TreeAfter := fTrees.SaveTree(context.Workspace);
    result.Session := fSessions.Save(session);
    result.Answer := session.Answer;
    result.Tree := session.TreeAfter;
    aContext.Session := result.Session;
    if session.Stop <> asCompleted then
      EAgentStage.RaiseUtf8('Agent % stopped: % %',
        [aDef.Name, ToText(session.Stop), session.Error]);
    output := _ObjFast([
      'answer', result.Answer,
      'tree', result.Tree,
      'session', result.Session]);
    if aDef.OutputPolicy.Schema <> '' then
    begin
      // only a valid value comes here: any other one stopped the agent
      TDocVariantData(output).AddValue('result', result.Structured.Value);
      TDocVariantData(output).AddValue('validation', _ObjFast([
        'valid', true,
        'repairs', result.Structured.Repairs]));
    end;
    aContext.Output := output;
  finally
    session.Free;
    agent.Free;
    skills.Free;
  end;
end;

function TAgentStage.ExecuteWith(aContext: TFlowContext;
  const aProposer: IProposer; const aLabel, aPrompt, aTree: RawUtf8;
  aKeepFiles: boolean): TAgentStageResult;
var
  tree: TFileTree;
  reply: TProposerReply;
begin
  FillCharFast(reply, SizeOf(reply), 0);
  reply.Priced := true;
  tree := TFileTree.Create;
  try
    if (aTree <> '') and
       not fTrees.LoadTree(aTree, tree) then
      EAgentStage.RaiseUtf8('Unknown files %', [aTree]);
    try
      aProposer.Call(aLabel, aPrompt, tree, aContext.Cancel, reply);
    finally
      // a session which failed was paid too
      aContext.Usd := aContext.Usd + reply.Usd;
      aContext.Priced := aContext.Priced and
                         reply.Priced;
      if reply.Session <> 0 then
        aContext.Session := reply.Session;
    end;
    result.Session := reply.Session;
    result.Answer := reply.Text;
    // a proposer gives its text only: no value is asked to it
    result.Structured.Repairs := 0;
    if aKeepFiles then
      result.Tree := fTrees.SaveTree(tree)
    else
      result.Tree := aTree;
    aContext.Output := _ObjFast([
      'answer', result.Answer,
      'tree', result.Tree,
      'session', result.Session]);
  finally
    tree.Free;
  end;
end;

end.