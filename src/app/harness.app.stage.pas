/// run an agent over some stored files, as a workflow step
// - part of the harness2-pascal project
unit harness.app.stage;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.text,
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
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
    /// run an agent over the aTree files, from a workflow step
    // - the cost, the session and the output are set to aContext
    // - raise EAgentStage if the agent did not complete: the session and its
    // files are stored anyway
    function Execute(aContext: TFlowContext; const aDef: TAgentStageDef;
      const aPrompt, aTree: RawUtf8): TAgentStageResult;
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

function TAgentStage.Execute(aContext: TFlowContext;
  const aDef: TAgentStageDef; const aPrompt, aTree: RawUtf8): TAgentStageResult;
var
  tree: TFileTree;
  agent: TAgent;
  session: TOrmAgentSession;
begin
  agent := nil;
  session := nil;
  tree := TFileTree.Create;
  try
    if (aTree <> '') and
       not fTrees.LoadTree(aTree, tree) then
      EAgentStage.RaiseUtf8('Unknown files %', [aTree]);
    agent := TAgent.Create(aDef.Name, aDef.Model, aDef.SystemPrompt,
      TWorkspaceToolbox.Create(tree, aDef.Rights, fProcess, aContext.Cancel));
    agent.Limits := aDef.Limits;
    session := fRunner.Run(agent, aPrompt, aContext.Cancel);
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

end.
