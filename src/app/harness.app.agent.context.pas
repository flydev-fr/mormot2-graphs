/// what one execution of an agent is given
// - part of the mormot2-graphs project
unit harness.app.agent.context;

{
  *****************************************************************************

    An agent works on files which are its own, with the rights, the limits,
    the cancellation and the budget of the execution which asked for it.
    IAgentExecutionContext holds them for one execution, and nothing of it
    is shared with another one.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.ai.llm.types,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent,
  harness.app.tools,
  harness.app.session;

type
  /// what one execution of an agent is given, and no other one
  // - not thread-safe: an execution has its own
  IAgentExecutionContext = interface
    ['{5C0E7F4A-93B1-4D6E-A2C7-1F8B6D3E9A54}']
    /// the files of this execution: a private copy, owned by the context
    function Workspace: TFileTree;
    /// what the agent may do with these files
    function Rights: TWorkspaceRights;
    /// what the agent may consume
    function Limits: TAgentLimits;
    /// stops the execution - may be nil
    function Cancel: ICancelToken;
    /// the budget this execution shares with others - nil if it has none
    function Meter: IAgentMeter;
    /// the tools of the files, within the rights
    // - they keep this context, hence its files, for as long as they are used
    function Tools: ILlmToolbox;
    /// copy the files of a harness beside the ones of the work
    // - aHarness is only read
    // - raise EAgent, and copy nothing, if a file is in both
    procedure Mount(aHarness: TFileTree);
    /// remove what Mount copied, whatever the agent did to it: the files of
    // a harness are never a result
    procedure Unmount;
  end;

  /// IAgentExecutionContext over files in memory
  TAgentExecutionContext = class(TInterfacedObject, IAgentExecutionContext)
  protected
    fWorkspace: TFileTree;
    fRights: TWorkspaceRights;
    fLimits: TAgentLimits;
    fProcess: IProcessRunner;
    fCancel: ICancelToken;
    fMeter: IAgentMeter;
    fMounted: TRawUtf8DynArray;
  public
    /// raise EAgent if wrRun is asked and aProcess is nil: nothing would run
    // the commands
    constructor Create(aRights: TWorkspaceRights; const aLimits: TAgentLimits;
      const aProcess: IProcessRunner; const aCancel: ICancelToken;
      const aMeter: IAgentMeter); reintroduce;
    destructor Destroy; override;
    // IAgentExecutionContext methods
    function Workspace: TFileTree;
    function Rights: TWorkspaceRights;
    function Limits: TAgentLimits;
    function Cancel: ICancelToken;
    function Meter: IAgentMeter;
    function Tools: ILlmToolbox;
    procedure Mount(aHarness: TFileTree);
    procedure Unmount;
  end;


implementation

type
  /// the tools of the files of a context, which they keep alive
  TContextToolbox = class(TWorkspaceToolbox)
  protected
    fContext: IAgentExecutionContext;
  end;


{ TAgentExecutionContext }

constructor TAgentExecutionContext.Create(aRights: TWorkspaceRights;
  const aLimits: TAgentLimits; const aProcess: IProcessRunner;
  const aCancel: ICancelToken; const aMeter: IAgentMeter);
begin
  inherited Create;
  if (wrRun in aRights) and
     (aProcess = nil) then
    EAgent.RaiseU('An agent may not run commands where nothing runs a program');
  fRights := aRights;
  fLimits := aLimits;
  fProcess := aProcess;
  fCancel := aCancel;
  fMeter := aMeter;
  fWorkspace := TFileTree.Create;
end;

destructor TAgentExecutionContext.Destroy;
begin
  fWorkspace.Free;
  inherited Destroy;
end;

function TAgentExecutionContext.Workspace: TFileTree;
begin
  result := fWorkspace;
end;

function TAgentExecutionContext.Rights: TWorkspaceRights;
begin
  result := fRights;
end;

function TAgentExecutionContext.Limits: TAgentLimits;
begin
  result := fLimits;
end;

function TAgentExecutionContext.Cancel: ICancelToken;
begin
  result := fCancel;
end;

function TAgentExecutionContext.Meter: IAgentMeter;
begin
  result := fMeter;
end;

function TAgentExecutionContext.Tools: ILlmToolbox;
var
  tools: TContextToolbox;
begin
  tools := TContextToolbox.Create(fWorkspace, fRights, fProcess, fCancel);
  result := tools;
  // the context does not keep its tools: they would never be released
  tools.fContext := self;
end;

procedure TAgentExecutionContext.Mount(aHarness: TFileTree);
var
  i: PtrInt;
  probe: TFileTree;
begin
  if aHarness = nil then
    exit;
  // everything is checked on a copy first: nothing is copied if one is refused
  probe := fWorkspace.Clone;
  try
    for i := 0 to aHarness.Count - 1 do
      with aHarness[i]^ do
        if probe.Exists(Path) then
          EAgent.RaiseUtf8('% is both in the harness and in the files of ' +
            'the work', [Path])
        else
          // also refuses two names which only differ by their case
          probe.Write(Path, Content);
    fWorkspace.Assign(probe);
  finally
    probe.Free;
  end;
  for i := 0 to aHarness.Count - 1 do
    AddRawUtf8(fMounted, aHarness[i]^.Path);
end;

procedure TAgentExecutionContext.Unmount;
var
  i: PtrInt;
begin
  for i := 0 to high(fMounted) do
    fWorkspace.Delete(fMounted[i]);
  fMounted := nil;
end;

end.
