/// durable execution of a graph of nodes
// - part of the mormot2-graphs project
unit harness.app.graph;

{
  *****************************************************************************

    Each node is one step of a TFlow, with the node identifier as key, and its
    parameters and inputs as fingerprint. So a graph which is executed again
    only runs the nodes which changed, and the nodes after them.

    Nodes are executed by waves: all the nodes whose inputs are known run
    together, then the next ones are computed. A node whose incoming links
    are all dead - their source failed, was skipped, or chose another output -
    is skipped, and so are the nodes which only depend on it.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.flow;

type
  /// what a node became
  // - gnSkipped is a node of a branch which was not taken
  // - gnBlocked is a node which was not executed: the run was cancelled or
  // out of budget, or one of its sources failed or was not executed
  TGraphNodeState = (
    gnPending,
    gnRunning,
    gnCompleted,
    gnFailed,
    gnSkipped,
    gnBlocked);

  /// what happened to one node
  TGraphNodeResult = record
    Id: RawUtf8;
    State: TGraphNodeState;
    /// the value produced by the node
    Output: variant;
    /// the only output which was followed, or ''
    Route: RawUtf8;
    /// why it failed or was skipped
    Error: RawUtf8;
    /// of which sort the failure is: see EGraphFailure, or "cancelled" for
    // an attempt stopped by its caller
    // - kept by the journal with each attempt, so that it is read back
    // - '' if the node did not fail, if it was not started, or if its failure
    // was stored before this was kept
    ErrorKind: RawUtf8;
    /// the number of the error a server answered, or 0
    ErrorStatus: integer;
    Usd: double;
    Priced: boolean;
    /// true if the node was not executed, thanks to the journal
    Resumed: boolean;
    /// the TOrmAgentSession of its last attempt, if any
    Session: TID;
    Attempt: integer;
    ElapsedMs: Int64;
  end;
  TGraphNodeResultDynArray = array of TGraphNodeResult;

  /// TGraphRunner.OnNode callback
  // - called from the thread of the node, and should not raise any exception
  TOnGraphNode = procedure(const aNode: TGraphNodeResult) of object;

  /// the aOwner of TGraphRunner.Execute inherits from it to be told what the
  // nodes of the graphs which its nodes call become
  TGraphOwner = class
  public
    /// an agent wrote the graph it owns, and no user approved it since: what
    // this graph calls has then to be harmless, and its nodes only reach
    // public addresses
    ToApprove: boolean;
    /// aParent is the node which called aGraph, or such nodes separated by /
    // - aItem is -1 unless the graph is called for each item
    // - called from the thread of the node, and should not raise any exception
    procedure ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
      const aNode: TGraphNodeResult); virtual; abstract;
    /// ask a user, and wait for the answer: true if it is a yes
    // - aNode is the node which asks, after the nodes which called its graph,
    // separated by / - with #index after one which calls for each item
    // - raise EGraph where nobody can be asked, which is the default
    function AskUser(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean; virtual;
    /// what the agent of a node does: aWhat is start, tool, turn..
    // - aNode is named as for AskUser
    // - called from the thread of the node, and should not raise any exception;
    // nothing is done by default
    procedure AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8); virtual;
  end;

  /// executes graphs
  // - Execute can be called from several threads, with distinct flows
  TGraphRunner = class(TSynPersistent)
  protected
    fRegistry: TNodeRegistry;
    fConcurrency, fAttempts: integer;
    fSecrets: ISecretStore;
  public
    /// aRegistry is not owned
    constructor Create(aRegistry: TNodeRegistry); reintroduce;
    /// execute a graph over a flow, which is its journal
    // - raise EGraph if the graph is not valid
    // - returns one result per node, in the order of the graph
    // - aOnNode is called when a node starts, then with its final state
    // - TFlow.OnJournal is used by this method
    function Execute(aGraph: TGraphDef; aFlow: TFlow; const aInput: variant;
      const aOnNode: TOnGraphNode = nil; aOwner: TObject = nil;
      const aTarget: RawUtf8 = ''): TGraphNodeResultDynArray;
    /// where the nodes read their secrets - the environment variables by
    // default
    property Secrets: ISecretStore
      read fSecrets write fSecrets;
    /// how many nodes may run at the same time - 4 by default
    property Concurrency: integer
      read fConcurrency write fConcurrency;
    /// how many times a node may be executed until it succeeds - 1 by default
    property Attempts: integer
      read fAttempts write fAttempts;
  end;

/// the state of each node of a flow, from its journal
// - a node which was never started is not returned
function JournalNodes(const aFlows: IFlowRepository;
  aFlow: TID): TGraphNodeResultDynArray;

/// the node executed by the current thread, and the aOwner of its Execute
// - returns false out of a node
function CurrentGraphNode(out aOwner: TObject; out aNodeId: RawUtf8): boolean;

/// true if no node failed, and none was left aside
// - aPartial accepts the nodes which were not asked, when a run stops at a node
function GraphSucceeded(const aResults: TGraphNodeResultDynArray;
  aPartial: boolean = false): boolean;

const
  /// what starts the name of an environment variable a graph may read
  ENV_SECRET_PREFIX = 'HARNESS_SECRET_';

type
  /// the secrets are some environment variables of the process
  TEnvSecrets = class(TInterfacedObject, ISecretStore)
  protected
    fPrefix: RawUtf8;
  public
    /// the secret [name] is the variable aPrefix + name: a graph can then
    // not read the other variables of the process
    constructor Create(const aPrefix: RawUtf8 = ENV_SECRET_PREFIX); reintroduce;
    /// such a secret is kept for no server: aHosts^ is always ''
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

function ToVariant(const aNode: TGraphNodeResult): variant; overload;
function ToText(aState: TGraphNodeState): RawUtf8; overload;


implementation

uses
  harness.app.graph.toolpolicy;

const
  NODE_TXT: array[TGraphNodeState] of RawUtf8 = (
    'pending', 'running', 'completed', 'failed', 'skipped', 'blocked');

function ToText(aState: TGraphNodeState): RawUtf8;
begin
  result := NODE_TXT[aState];
end;

function ToVariant(const aNode: TGraphNodeResult): variant;
begin
  result := _ObjFast([
    'id', aNode.Id,
    'state', NODE_TXT[aNode.State],
    'output', aNode.Output,
    'route', aNode.Route,
    'error', aNode.Error,
    'errorKind', aNode.ErrorKind,
    'errorStatus', aNode.ErrorStatus,
    'usd', aNode.Usd,
    'priced', aNode.Priced,
    'resumed', aNode.Resumed,
    'session', aNode.Session,
    'attempt', aNode.Attempt,
    'elapsedMs', aNode.ElapsedMs]);
end;

/// of which sort a failure is: see EGraphFailure
procedure FailureOf(E: Exception; out aKind: RawUtf8; out aStatus: integer);
var
  name: RawUtf8;
begin
  aStatus := 0;
  name := ClassNameShort(E)^;
  if E is EGraphFailure then
  begin
    aKind := EGraphFailure(E).Kind;
    aStatus := EGraphFailure(E).Status;
  end
  else if name = 'EMcpRefused' then
    aKind := 'credential'
  else if E is EGraph then
    aKind := 'node'
  else if name = 'EHttpPort' then
    aKind := 'network'
  else if (name = 'EAgentStage') or
          (name = 'EAgent') or
          (name = 'ECliProposer') or
          (name = 'ELlmClient') then
    aKind := 'agent'
  else
    aKind := 'internal';
end;

constructor TEnvSecrets.Create(const aPrefix: RawUtf8);
begin
  inherited Create;
  fPrefix := aPrefix;
end;

function TEnvSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
begin
  if aHosts <> nil then
    aHosts^ := '';
  aValue := '';
  result := false;
  if aName = '' then
    exit;
  StringToUtf8(GetEnvironmentVariable(Utf8ToString(fPrefix + aName)),
    RawUtf8(aValue));
  result := aValue <> '';
end;

function GraphSucceeded(const aResults: TGraphNodeResultDynArray;
  aPartial: boolean): boolean;
var
  i: PtrInt;
begin
  result := false;
  for i := 0 to high(aResults) do
    if (aResults[i].State in [gnFailed, gnRunning, gnBlocked]) or
       ((aResults[i].State = gnPending) and
        not aPartial) then
      exit;
  result := true;
end;

procedure FromStep(aStep: TOrmFlowStep; var aNode: TGraphNodeResult);
var
  d: PDocVariantData;
begin
  aNode.Id := aStep.Key;
  aNode.Resumed := false;
  aNode.Error := aStep.Error;
  aNode.ErrorKind := aStep.ErrorKind;
  aNode.ErrorStatus := aStep.ErrorStatus;
  aNode.Usd := aStep.Usd;
  aNode.Priced := aStep.Priced;
  aNode.Session := aStep.Session;
  aNode.Attempt := aStep.Attempt;
  aNode.ElapsedMs := aStep.ElapsedMs;
  VarClear(aNode.Output);
  aNode.Route := '';
  case aStep.State of
    fsRunning:
      aNode.State := gnRunning;
    fsCompleted:
      begin
        aNode.State := gnCompleted;
        d := _Safe(aStep.Output);
        DocGet(aStep.Output, 'value', aNode.Output);
        aNode.Route := d^.U['route'];
      end;
  else
    aNode.State := gnFailed;
  end;
  if (aStep.State = fsInterrupted) and
     (aNode.Error = '') then
    aNode.Error := 'interrupted';
end;

function JournalNodes(const aFlows: IFlowRepository;
  aFlow: TID): TGraphNodeResultDynArray;
var
  steps: TOrmFlowStepObjArray;
  i, j, n: PtrInt;
begin
  result := nil;
  steps := aFlows.Steps(aFlow);
  try
    n := 0;
    SetLength(result, length(steps));
    for i := 0 to high(steps) do
    begin
      j := n - 1;
      while (j >= 0) and
            (result[j].Id <> steps[i].Key) do
        dec(j);
      if j < 0 then
      begin
        j := n;
        inc(n);
      end;
      FromStep(steps[i], result[j]);
    end;
    SetLength(result, n);
  finally
    ObjArrayClear(steps);
  end;
end;

type
  TGraphExecution = class;

  /// one node, as a step
  TNodeStep = class
  public
    Owner: TGraphExecution;
    Index: PtrInt;
    Kind: INodeKind;
    Params, Inputs: variant;
    Mode: (nsRun, nsDisabled, nsPinned);
    Pin: variant;
    PinRoute: RawUtf8;
    OnErrorContinue: boolean;
    Attempts: integer;
    DelayMs: Int64;
    Backoff: double;
    procedure Run(aContext: TFlowContext);
  end;

  /// one call of TGraphRunner.Execute
  TGraphExecution = class
  public
    Graph: TGraphDef;
    Input: variant;
    Owner: TObject;
    Secrets: ISecretStore;
    OnNode: TOnGraphNode;
    Results: TGraphNodeResultDynArray;
    procedure Journal(aFlow: TFlow; aStep: TOrmFlowStep);
    procedure Notify(aIndex: PtrInt);
  end;

const
  /// no link starts from this output: the branch is not taken
  DEAD_ROUTE = 'none';

threadvar
  CurrentStep: pointer;

procedure TGraphOwner.AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8);
begin
end;

function TGraphOwner.AskUser(const aNode, aMessage: RawUtf8;
  aTimeoutSeconds: integer; out aNote: RawUtf8): boolean;
begin
  result := false;
  EGraph.RaiseUtf8('[%] can ask nobody here', [aNode]);
end;

function CurrentGraphNode(out aOwner: TObject; out aNodeId: RawUtf8): boolean;
var
  step: TNodeStep;
begin
  step := CurrentStep;
  result := step <> nil;
  if not result then
    exit;
  aOwner := step.Owner.Owner;
  aNodeId := step.Owner.Graph.Nodes[step.Index].Id;
end;

procedure TNodeStep.Run(aContext: TFlowContext);
var
  run: TNodeRun;
  previous: pointer;
  first: variant;
  route, fired: RawUtf8;
  wait: Int64;
  i: integer;
begin
  if Mode <> nsRun then
  begin
    SetVariantNull(first);
    route := DEAD_ROUTE;
    if Kind.Info.Inputs = nil then
    begin
      // a trigger: pinned, it still only fires for its own start
      fired := _Safe(Owner.Input)^.U[TRIGGER_MEMBER];
      if (Mode = nsPinned) and
         ((fired = '') or
          (fired = Owner.Graph.Nodes[Index].Id)) then
      begin
        first := Pin;
        route := PinRoute;
      end;
    end
    else if Mode = nsPinned then
    begin
      first := Pin;
      route := PinRoute;
    end
    else if length(Kind.Info.Outputs) = 1 then
      // as if it was replaced by a link, from its first input which has one
      for i := 0 to high(Kind.Info.Inputs) do
        if DocGet(Inputs, Kind.Info.Inputs[i].Name, first) then
        begin
          route := '';
          break;
        end;
    aContext.Output := _ObjFast([
      'value', first,
      'route', route]);
    exit;
  end;
  if (aContext.Attempt > 1) and
     (DelayMs > 0) then
  begin
    wait := DelayMs;
    for i := 3 to aContext.Attempt do
      wait := Round(wait * Backoff);
    // up to a time, not a count of naps which each last more than asked
    wait := GetTickCount64 + wait;
    while GetTickCount64 < wait do
    begin
      // the node was not executed: this attempt says nothing of the one
      // before, whose failure stays in the journal
      if (aContext.Cancel <> nil) and
         aContext.Cancel.Cancelled then
        EGraphFailure.RaiseCancelled;
      SleepHiRes(10);
    end;
  end;
  run := TNodeRun.Create;
  try
    run.NodeId := Owner.Graph.Nodes[Index].Id;
    // a node may change what it received: nothing is shared
    run.Params := DetachedCopy(Params);
    if Owner.Graph.Nodes[Index].AgentStamp <> '' then
      run.AgentDefinition := DetachedCopy(Owner.Graph.Nodes[Index].AgentDefinition);
    if _Safe(Owner.Graph.Nodes[Index].GraphToolBinding)^.IsObject then
      run.GraphToolBinding := DetachedCopy(Owner.Graph.Nodes[Index].GraphToolBinding);
    run.Inputs := DetachedCopy(Inputs);
    run.RunInput := DetachedCopy(Owner.Input);
    run.Cancel := aContext.Cancel;
    run.Attempt := aContext.Attempt;
    run.PreviousError := aContext.PreviousError;
    run.Host := aContext;
    run.Secrets := Owner.Secrets;
    run.PublicOnly := (Owner.Owner is TGraphOwner) and
                      TGraphOwner(Owner.Owner).ToApprove;
    // a store of secrets may also keep credentials
    if run.Secrets <> nil then
      run.Secrets.QueryInterface(ICredentialStore, run.Credentials);
    run.Priced := true;
    previous := CurrentStep;
    CurrentStep := self;
    try
      // a failure stays a failure in the journal, so that the next
      // execution tries again: its error output is followed by the runner
      try
        // The running notification or the last sleep may have cancelled us.
        if (run.Cancel <> nil) and run.Cancel.Cancelled then
          EGraphFailure.RaiseCancelled;
        Kind.Execute(run);
      except
        on E: Exception do
        begin
          // the journal keeps its sort with this attempt
          FailureOf(E, aContext.ErrorKind, aContext.ErrorStatus);
          raise;
        end;
      end;
    finally
      CurrentStep := previous;
      // a node may also have set them directly to the context
      aContext.Usd := aContext.Usd + run.Usd;
      aContext.Priced := aContext.Priced and
                         run.Priced;
      if run.Session <> 0 then
        aContext.Session := run.Session;
    end;
    aContext.Output := _ObjFast([
      'value', run.Output,
      'route', run.Route]);
  finally
    run.Free;
  end;
end;

procedure TGraphExecution.Notify(aIndex: PtrInt);
begin
  if Assigned(OnNode) then
    try
      OnNode(Results[aIndex]);
    except
    end;
end;

procedure TGraphExecution.Journal(aFlow: TFlow; aStep: TOrmFlowStep);
var
  node: TGraphNodeResult;
begin
  if not Assigned(OnNode) or
     (Graph.IndexOf(aStep.Key) < 0) then
    exit;
  FromStep(aStep, node);
  try
    OnNode(node);
  except
  end;
end;


{ TGraphRunner }

constructor TGraphRunner.Create(aRegistry: TNodeRegistry);
begin
  inherited Create;
  fRegistry := aRegistry;
  fConcurrency := 4;
  fAttempts := 1;
  fSecrets := TEnvSecrets.Create;
end;

function TGraphRunner.Execute(aGraph: TGraphDef; aFlow: TFlow;
  const aInput: variant; const aOnNode: TOnGraphNode;
  aOwner: TObject; const aTarget: RawUtf8): TGraphNodeResultDynArray;
var
  exec: TGraphExecution;
  errors: TRawUtf8DynArray;
  ready: TIntegerDynArray;
  steps: TFlowStepDynArray;
  objs: array of TNodeStep;
  flowResults: TFlowResultDynArray;
  outputs: variant;
  given, blocker, pinned, onError, fresh, stamp: RawUtf8;
  failed: variant;
  changed: boolean;
  decided, kindVersion: integer;
  needed: array of boolean;
  pin: variant;
  i, n, node, err: PtrInt;
  delay: double;

  function Final(aIndex: PtrInt): boolean;
  begin
    result := exec.Results[aIndex].State in
      [gnCompleted, gnFailed, gnSkipped, gnBlocked];
  end;

  function IsAlive(const aLink: TGraphLink): boolean;
  var
    s: PtrInt;
  begin
    s := aGraph.IndexOf(aLink.Source);
    result := exec.Results[s].State = gnCompleted;
    if not result then
      exit;
    if aLink.SourcePort = ERROR_PORT then
      result := exec.Results[s].Route = ERROR_PORT
    else
      result := (exec.Results[s].Route = '') or
                (exec.Results[s].Route = aLink.SourcePort);
  end;

  /// 0 if some inputs are not known yet, 1 to execute, 2 to skip, 3 if
  // a source failed or was not executed
  function Decide(aIndex: PtrInt; out aBlocker: RawUtf8): integer;
  var
    l, s, incoming, alive: PtrInt;
  begin
    result := 0;
    aBlocker := '';
    incoming := 0;
    alive := 0;
    for l := 0 to high(aGraph.Links) do
      if aGraph.Links[l].Target = aGraph.Nodes[aIndex].Id then
      begin
        s := aGraph.IndexOf(aGraph.Links[l].Source);
        if not Final(s) then
          exit;
        if (aBlocker = '') and
           (exec.Results[s].State in [gnFailed, gnBlocked]) then
          aBlocker := aGraph.Links[l].Source;
        inc(incoming);
        if IsAlive(aGraph.Links[l]) then
          inc(alive);
      end;
    if aBlocker <> '' then
      result := 3
    else if (incoming > 0) and
       (alive = 0) then
      result := 2
    else
      result := 1;
  end;

  /// the values received by each input port: several links make an array
  function InputsOf(aIndex: PtrInt): variant;
  var
    l, s, v, n, p: PtrInt;
    d: PDocVariantData;
    port: RawUtf8;
    info: TNodeKindInfo;
    sorted: TIntegerDynArray;
    many: boolean;
    several: TRawUtf8DynArray;
    list: variant;
  begin
    result := _ObjFast([]);
    d := @TDocVariantData(result);
    several := nil;
    info := fRegistry.Find(aGraph.Nodes[aIndex].Kind).Info;
    // the same links give the same value, wherever they were drawn first
    sorted := nil;
    for l := 0 to high(aGraph.Links) do
      if (aGraph.Links[l].Target = aGraph.Nodes[aIndex].Id) and
         IsAlive(aGraph.Links[l]) then
      begin
        n := length(sorted);
        SetLength(sorted, n + 1);
        while (n > 0) and
              (StrComp(pointer(aGraph.Links[sorted[n - 1]].Source),
                 pointer(aGraph.Links[l].Source)) > 0) do
        begin
          sorted[n] := sorted[n - 1];
          dec(n);
        end;
        sorted[n] := l;
      end;
    for n := 0 to high(sorted) do
      begin
        l := sorted[n];
        s := aGraph.IndexOf(aGraph.Links[l].Source);
        port := aGraph.Links[l].TargetPort;
        v := d^.GetValueIndex(port);
        many := false;
        for p := 0 to high(info.Inputs) do
          if info.Inputs[p].Name = port then
            many := info.Inputs[p].Many;
        if many and
           (v < 0) then
        begin
          // a list is a list, even with one link
          AddRawUtf8(several, port);
          TDocVariantData(list).InitFast(dvArray);
          TDocVariantData(list).AddItem(exec.Results[s].Output);
          d^.AddValue(port, list);
          VarClear(list);
        end
        else if v < 0 then
          d^.AddValue(port, exec.Results[s].Output)
        else if FindRawUtf8(several, port) >= 0 then
          TDocVariantData(d^.Values[v]).AddItem(exec.Results[s].Output)
        else
        begin
          AddRawUtf8(several, port);
          TDocVariantData(list).InitFast(dvArray);
          TDocVariantData(list).AddItem(d^.Values[v]);
          TDocVariantData(list).AddItem(exec.Results[s].Output);
          d^.Values[v] := list;
          VarClear(list);
        end;
      end;
  end;
  /// the parameters of a node, defaults included, templates replaced
  function ParamsOf(aIndex: PtrInt; const aInfo: TNodeKindInfo;
    const aInputs: variant): variant;
  var
    f, p: PtrInt;
    structured: boolean;
    d: PDocVariantData;
    scope, value, expanded: variant;
  begin
    // a copy: the inputs should not receive the other nodes
    scope := _CopyFast(aInputs);
    d := _Safe(scope);
    for p := 0 to TDocVariantData(outputs).Count - 1 do
      d^.AddValue(TDocVariantData(outputs).Names[p],
        TDocVariantData(outputs).Values[p]);
    d^.AddValue('$run', aInput);
    result := _ObjFast([]);
    structured := (aInfo.Id = 'agent') and
      (TrimU(_Safe(aGraph.Nodes[aIndex].Params)^.U['outputSchema']) <> '');
    for f := 0 to high(aInfo.Fields) do
    begin
      // A graph capability is literal. Only the binding made by the
      // service can supply it. Do not expand a name from the input.
      if (aInfo.Id = 'agent') and (aInfo.Fields[f].Name = 'graphTools') then
      begin
        if not _Safe(aGraph.Nodes[aIndex].GraphToolBinding)^.IsObject and
           ((GraphToolPins(aGraph.Nodes[aIndex].Params, value) <> '') or
            (_Safe(value)^.Count <> 0)) then
          EGraph.RaiseU('Graph tools require a private run started by its owner');
        VarClear(value);
        continue;
      end;
      // Old inline steps must keep the fingerprint they were paid for.
      if aInfo.Id = 'agent' then
        if AgentOutputField(aInfo.Fields[f].Name) then
        begin
          if not structured then
            continue;
        end
        else if aGraph.Nodes[aIndex].AgentStamp <> '' then
        begin
          if (aInfo.Fields[f].Name <> 'agentRef') and
             (aInfo.Fields[f].Name <> 'version') and
             (aInfo.Fields[f].Name <> 'prompt') then
            continue;
        end
        else if ((aInfo.Fields[f].Name = 'agentRef') or
                 (aInfo.Fields[f].Name = 'version')) and
                (TrimU(_Safe(aGraph.Nodes[aIndex].Params)^.U['agentRef']) = '') then
          continue;
      if not DocGet(aGraph.Nodes[aIndex].Params, aInfo.Fields[f].Name, value) then
        RawUtf8ToVariant(aInfo.Fields[f].Default, value);
      expanded := ExpandField(aInfo.Fields[f].Kind, value, scope);
      // a value does not make a choice which the node does not offer
      if (aInfo.Fields[f].Kind = nfChoice) and
         (aInfo.Fields[f].Choices <> nil) and
         (ValueText(expanded) <> '') and
         (FindPropName(aInfo.Fields[f].Choices, ValueText(expanded)) < 0) then
        EGraph.RaiseUtf8('[%] is not a choice of [%]', [ValueText(expanded),
          aInfo.Fields[f].Name]);
      TDocVariantData(result).AddValue(aInfo.Fields[f].Name, expanded);
      VarClear(expanded);
      VarClear(value);
    end;
  end;
begin
  result := nil;
  errors := ValidateGraph(aGraph, fRegistry);
  if errors <> nil then
    EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
  exec := TGraphExecution.Create;
  try
    exec.Graph := aGraph;
    exec.Input := aInput;
    exec.Owner := aOwner;
    exec.OnNode := aOnNode;
    SetLength(exec.Results, length(aGraph.Nodes));
    for i := 0 to high(aGraph.Nodes) do
    begin
      exec.Results[i].Id := aGraph.Nodes[i].Id;
      exec.Results[i].Priced := true;
    end;
    exec.Secrets := fSecrets;
    // up to a node: this node and what it needs
    SetLength(needed, length(aGraph.Nodes));
    node := aGraph.IndexOf(aTarget);
    if (aTarget <> '') and
       (node < 0) then
      EGraph.RaiseUtf8('Unknown node [%]', [aTarget]);
    for i := 0 to high(needed) do
      needed[i] := (node < 0) or
                   (i = node);
    if node >= 0 then
      repeat
        changed := false;
        for i := 0 to high(aGraph.Links) do
          if needed[aGraph.IndexOf(aGraph.Links[i].Target)] and
             not needed[aGraph.IndexOf(aGraph.Links[i].Source)] then
          begin
            needed[aGraph.IndexOf(aGraph.Links[i].Source)] := true;
            changed := true;
          end;
      until not changed;
    TDocVariantData(outputs).InitFast(dvObject);
    aFlow.OnJournal := exec.Journal;
    try
      repeat
        // skipped nodes may let other nodes be decided
        ready := nil;
        repeat
          changed := false;
          for i := 0 to high(aGraph.Nodes) do
            if needed[i] and
               (exec.Results[i].State = gnPending) then
            begin
              decided := Decide(i, blocker);
              if decided < 2 then
                continue;
              if decided = 3 then
              begin
                // a failure is not a branch which was not taken
                exec.Results[i].State := gnBlocked;
                FormatUtf8('% was not completed', [blocker],
                  exec.Results[i].Error);
              end
              else
              begin
                exec.Results[i].State := gnSkipped;
                exec.Results[i].Error := 'no input';
              end;
              exec.Notify(i);
              changed := true;
            end;
        until not changed;
        for i := 0 to high(aGraph.Nodes) do
          if needed[i] and
             (exec.Results[i].State = gnPending) and
             (Decide(i, blocker) = 1) then
            AddInteger(ready, i);
        if ready = nil then
          break;
        steps := nil;
        n := 0;
        SetLength(objs, length(ready));
        SetLength(steps, length(ready));
        try
          for i := 0 to high(ready) do
          begin
            objs[n] := TNodeStep.Create;
            objs[n].Owner := exec;
            objs[n].Index := ready[i];
            objs[n].Kind := fRegistry.Find(aGraph.Nodes[ready[i]].Kind);
            node := ready[i];
            pinned := '';
            if DocGet(aGraph.Nodes[node].Settings, SETTING_PIN, pin) and
               not VarIsEmptyOrNull(pin) then
            begin
              objs[n].Mode := nsPinned;
              objs[n].Pin := pin;
              objs[n].PinRoute := NodeSetting(aGraph.Nodes[node],
                SETTING_PIN_ROUTE);
              pinned := VariantSaveJson(pin) + objs[n].PinRoute;
            end
            else if IdemPropNameU(NodeSetting(aGraph.Nodes[node],
                      SETTING_DISABLED), 'true') then
              objs[n].Mode := nsDisabled;
            VarClear(pin);
            // a result which is not to be kept, or not for long
            fresh := '';
            if NodeSetting(aGraph.Nodes[node], SETTING_CACHE) = 'never' then
              fresh := Int64ToUtf8(UnixMSTimeUtc) + '.' +
                Int64ToUtf8(Random32)
            else
            begin
              err := GetInteger(pointer(NodeSetting(aGraph.Nodes[node],
                SETTING_CACHE_SECONDS)));
              if err > 0 then
                fresh := Int64ToUtf8(UnixTimeUtc div err);
            end;
            onError := NodeSetting(aGraph.Nodes[node], SETTING_ON_ERROR);
            objs[n].OnErrorContinue := onError = 'continue';
            objs[n].Attempts := fAttempts;
            err := GetInteger(pointer(NodeSetting(aGraph.Nodes[node],
              SETTING_RETRIES)));
            if err > 0 then
              objs[n].Attempts := err + 1;
            delay := GetExtended(pointer(NodeSetting(aGraph.Nodes[node],
              SETTING_RETRY_DELAY)));
            if delay > 0 then
              objs[n].DelayMs := Round(delay * 1000);
            objs[n].Backoff := GetExtended(pointer(NodeSetting(
              aGraph.Nodes[node], SETTING_RETRY_BACKOFF)));
            if objs[n].Backoff < 1 then
              objs[n].Backoff := 1;
            try
              objs[n].Inputs := InputsOf(ready[i]);
              if objs[n].Mode = nsRun then
                objs[n].Params := ParamsOf(ready[i], objs[n].Kind.Info,
                  objs[n].Inputs)
              else
                objs[n].Params := _ObjFast([]);
              stamp := objs[n].Kind.Stamp(objs[n].Params);
              if aGraph.Nodes[ready[i]].AgentStamp <> '' then
                stamp := Fingerprint([stamp, aGraph.Nodes[ready[i]].AgentStamp]);
              if _Safe(aGraph.Nodes[ready[i]].GraphToolBinding)^.IsObject then
                stamp := Fingerprint([stamp,
                  VariantSaveJson(aGraph.Nodes[ready[i]].GraphToolBinding)]);
            except
              on E: Exception do
              begin
                with exec.Results[ready[i]] do
                begin
                  Error := StringToUtf8(E.Message);
                  FailureOf(E, ErrorKind, ErrorStatus);
                  if objs[n].OnErrorContinue and
                     not ((aFlow.Cancel <> nil) and aFlow.Cancel.Cancelled) then
                  begin
                    // what could not be prepared is a failure as another,
                    // of a node which had no attempt
                    State := gnCompleted;
                    Route := ERROR_PORT;
                    Output := _ObjFast([
                      'message', Error,
                      'node', Id,
                      'kind', ErrorKind,
                      'status', ErrorStatus,
                      'attempt', 0]);
                    TDocVariantData(outputs).AddValue('$' + Id, Output);
                  end
                  else
                    State := gnFailed;
                end;
                exec.Notify(ready[i]);
                FreeAndNil(objs[n]);
                continue;
              end;
            end;
            // a node with no input may read what was given at start
            if TDocVariantData(objs[n].Inputs).Count = 0 then
              given := VariantSaveJson(aInput)
            else
              given := '';
            // so may a text which the node fills itself
            if given = '' then
              for err := 0 to high(objs[n].Kind.Info.Fields) do
                if (objs[n].Kind.Info.Fields[err].Kind = nfRaw) and
                   (PosEx('$run', ValueText(_Safe(objs[n].Params)^.Value[
                      objs[n].Kind.Info.Fields[err].Name])) > 0) then
                  given := VariantSaveJson(aInput);
            kindVersion := objs[n].Kind.Info.Version;
            if objs[n].Kind.Info.Id = 'agent' then
              if _Safe(objs[n].Params)^.U['outputSchema'] <> '' then
                // Only the tool-free finalization may be repeated.
                objs[n].Attempts := 1
              else if kindVersion = 2 then
                // Version 2 changes only nodes with an output contract.
                kindVersion := 1;
            steps[n] := FlowStep(aGraph.Nodes[ready[i]].Id,
              Fingerprint([aGraph.Nodes[ready[i]].Kind,
                VariantSaveJson(objs[n].Params),
                VariantSaveJson(objs[n].Inputs), given,
                Int32ToUtf8(kindVersion),
                Int32ToUtf8(ord(objs[n].Mode)), pinned, stamp, fresh]),
              objs[n].Run, objs[n].Attempts);
            inc(n);
          end;
          SetLength(steps, n);
          flowResults := aFlow.Parallel(steps, fConcurrency);
          for i := 0 to n - 1 do
            with exec.Results[objs[i].Index] do
            begin
              Usd := flowResults[i].Usd;
              Priced := flowResults[i].Priced;
              Resumed := flowResults[i].Resumed;
              Error := flowResults[i].Error;
              Attempt := flowResults[i].Attempts;
              case flowResults[i].State of
                fsCompleted:
                  begin
                    State := gnCompleted;
                    DocGet(flowResults[i].Output, 'value', Output);
                    Route := _Safe(flowResults[i].Output)^.U['route'];
                    TDocVariantData(outputs).AddValue('$' + Id, Output);
                  end;
                fsSkipped:
                  // cancelled, or out of budget
                  State := gnBlocked;
              else
                State := gnFailed;
                // of its last attempt, as its journal has it
                ErrorKind := flowResults[i].ErrorKind;
                ErrorStatus := flowResults[i].ErrorStatus;
                if objs[i].OnErrorContinue and
                   not ((aFlow.Cancel <> nil) and
                        aFlow.Cancel.Cancelled) then
                begin
                  // its error output is followed, with what went wrong
                  State := gnCompleted;
                  Route := ERROR_PORT;
                  Output := _ObjFast([
                    'message', Error,
                    'node', Id,
                    'kind', ErrorKind,
                    'status', ErrorStatus,
                    'attempt', Attempt]);
                  TDocVariantData(outputs).AddValue('$' + Id, Output);
                  exec.Notify(objs[i].Index);
                  continue;
                end;
              end;
              // an executed node was already notified from its journal
              if Resumed or
                 (flowResults[i].Attempts = 0) then
                exec.Notify(objs[i].Index);
            end;
        finally
          for i := 0 to high(objs) do
            objs[i].Free;
          objs := nil;
        end;
      until false;
    finally
      aFlow.OnJournal := nil;
    end;
    result := exec.Results;
  finally
    exec.Free;
  end;
end;

end.
