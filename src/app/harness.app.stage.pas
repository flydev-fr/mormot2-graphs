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
  harness.dom.bench,
  harness.app.tools,
  harness.app.session,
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
  end;

  /// result of TAgentStage.Execute
  TAgentStageResult = record
    /// last text of the model
    Answer: RawUtf8;
    /// hash of the resulting files
    Tree: RawUtf8;
    /// the stored TOrmAgentSession
    Session: TID;
  end;

  /// executes agents from stored files to stored files
  // - thread-safe if the runner is
  TAgentStage = class(TSynPersistent)
  protected
    fRunner: TAgentRunner;
    fTrees: ITreeRepository;
    fSessions: ISessionRepository;
    fProcess: IProcessRunner;
  public
    /// aRunner is not owned - aProcess is only needed for wrRun
    constructor Create(aRunner: TAgentRunner; const aTrees: ITreeRepository;
      const aSessions: ISessionRepository;
      const aProcess: IProcessRunner = nil); reintroduce;
    /// whether an agent which names no provider of its own can run
    function HasProvider: boolean;
    /// run an agent over the aTree files, from a workflow step
    // - the cost, the session and the output are set to aContext
    // - raise EAgentStage if the agent did not complete: the session and its
    // files are stored anyway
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
end;

function AgentStageResult(const aOutput: variant): TAgentStageResult;
var
  d: PDocVariantData;
begin
  d := _Safe(aOutput);
  result.Answer := d^.U['answer'];
  result.Tree := d^.U['tree'];
  result.Session := d^.I['session'];
end;


type
  /// the tools of the files, then the ones which were added
  TJoinedToolbox = class(TInterfacedObject, ILlmToolbox)
  protected
    fFirst, fMore: ILlmToolbox;
  public
    constructor Create(const aFirst, aMore: ILlmToolbox);
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;

constructor TJoinedToolbox.Create(const aFirst, aMore: ILlmToolbox);
begin
  inherited Create;
  fFirst := aFirst;
  fMore := aMore;
end;

function TJoinedToolbox.List: TLlmToolDynArray;
var
  more: TLlmToolDynArray;
  n, i: PtrInt;
begin
  result := copy(fFirst.List);
  more := fMore.List;
  n := length(result);
  SetLength(result, n + length(more));
  for i := 0 to high(more) do
    result[n + i] := more[i];
end;

function TJoinedToolbox.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
var
  more: TLlmToolDynArray;
  i: PtrInt;
begin
  more := fMore.List;
  for i := 0 to high(more) do
    if more[i].Name = aName then
    begin
      result := fMore.Execute(aName, aArgumentsJson);
      exit;
    end;
  result := fFirst.Execute(aName, aArgumentsJson);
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
  fProcess := aProcess;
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
  tree: TFileTree;
  agent: TAgent;
  session: TOrmAgentSession;
  tools: ILlmToolbox;
begin
  agent := nil;
  session := nil;
  if fRunner = nil then
    EAgentStage.RaiseU('No provider of models is set up');
  if (aDef.Client = nil) and
     not fRunner.HasClient then
    EAgentStage.RaiseU('No provider of models is set up');
  tree := TFileTree.Create;
  try
    if (aTree <> '') and
       not fTrees.LoadTree(aTree, tree) then
      EAgentStage.RaiseUtf8('Unknown files %', [aTree]);
    tools := TWorkspaceToolbox.Create(tree, aDef.Rights, fProcess,
      aContext.Cancel);
    if aDef.Tools <> nil then
      tools := TJoinedToolbox.Create(tools, aDef.Tools);
    agent := TAgent.Create(aDef.Name, aDef.Model, aDef.SystemPrompt, tools);
    agent.Limits := aDef.Limits;
    agent.Client := aDef.Client;
    // what it costs is known to the other steps as it comes
    session := fRunner.Run(agent, aPrompt, aContext.Cancel,
      TStepMeter.Create(aContext));
    aContext.Usd := aContext.Usd + session.Usd;
    aContext.Priced := aContext.Priced and
                       session.Priced;
    session.TreeBefore := aTree;
    session.TreeAfter := fTrees.SaveTree(tree);
    result.Session := fSessions.Save(session);
    result.Answer := session.Answer;
    result.Tree := session.TreeAfter;
    aContext.Session := result.Session;
    if session.Stop <> asCompleted then
      EAgentStage.RaiseUtf8('Agent % stopped: % %',
        [aDef.Name, ToText(session.Stop), session.Error]);
    aContext.Output := _ObjFast([
      'answer', result.Answer,
      'tree', result.Tree,
      'session', result.Session]);
  finally
    session.Free;
    agent.Free;
    tree.Free;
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