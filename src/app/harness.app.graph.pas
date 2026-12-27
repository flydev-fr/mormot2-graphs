/// durable execution of a graph of nodes
// - part of the harness2-pascal project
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
  harness.app.flow;

type
  TGraphNodeState = (
    gnPending,
    gnRunning,
    gnCompleted,
    gnFailed,
    gnSkipped);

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

  /// executes graphs
  // - Execute can be called from several threads, with distinct flows
  TGraphRunner = class(TSynPersistent)
  protected
    fRegistry: TNodeRegistry;
    fConcurrency, fAttempts: integer;
  public
    /// aRegistry is not owned
    constructor Create(aRegistry: TNodeRegistry); reintroduce;
    /// execute a graph over a flow, which is its journal
    // - raise EGraph if the graph is not valid
    // - returns one result per node, in the order of the graph
    // - aOnNode is called when a node starts, then with its final state
    // - TFlow.OnJournal is used by this method
    function Execute(aGraph: TGraphDef; aFlow: TFlow; const aInput: variant;
      const aOnNode: TOnGraphNode = nil): TGraphNodeResultDynArray;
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

/// true if no node failed
function GraphSucceeded(const aResults: TGraphNodeResultDynArray): boolean;

function ToVariant(const aNode: TGraphNodeResult): variant; overload;
function ToText(aState: TGraphNodeState): RawUtf8; overload;


implementation

const
  NODE_TXT: array[TGraphNodeState] of RawUtf8 = (
    'pending', 'running', 'completed', 'failed', 'skipped');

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
    'usd', aNode.Usd,
    'priced', aNode.Priced,
    'resumed', aNode.Resumed,
    'session', aNode.Session,
    'attempt', aNode.Attempt,
    'elapsedMs', aNode.ElapsedMs]);
end;

function GraphSucceeded(const aResults: TGraphNodeResultDynArray): boolean;
var
  i: PtrInt;
begin
  result := false;
  for i := 0 to high(aResults) do
    if aResults[i].State in [gnFailed, gnPending, gnRunning] then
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
    procedure Run(aContext: TFlowContext);
  end;

  /// one call of TGraphRunner.Execute
  TGraphExecution = class
  public
    Graph: TGraphDef;
    Input: variant;
    OnNode: TOnGraphNode;
    Results: TGraphNodeResultDynArray;
    procedure Journal(aFlow: TFlow; aStep: TOrmFlowStep);
    procedure Notify(aIndex: PtrInt);
  end;

procedure TNodeStep.Run(aContext: TFlowContext);
var
  run: TNodeRun;
begin
  run := TNodeRun.Create;
  try
    run.NodeId := Owner.Graph.Nodes[Index].Id;
    run.Params := Params;
    run.Inputs := Inputs;
    run.RunInput := Owner.Input;
    run.Cancel := aContext.Cancel;
    run.Attempt := aContext.Attempt;
    run.PreviousError := aContext.PreviousError;
    run.Host := aContext;
    run.Priced := true;
    try
      Kind.Execute(run);
    finally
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
end;

function TGraphRunner.Execute(aGraph: TGraphDef; aFlow: TFlow;
  const aInput: variant; const aOnNode: TOnGraphNode): TGraphNodeResultDynArray;
var
  exec: TGraphExecution;
  errors: TRawUtf8DynArray;
  ready: TIntegerDynArray;
  steps: TFlowStepDynArray;
  objs: array of TNodeStep;
  flowResults: TFlowResultDynArray;
  outputs: variant;
  given: RawUtf8;
  changed: boolean;
  i, n: PtrInt;

  function Final(aIndex: PtrInt): boolean;
  begin
    result := exec.Results[aIndex].State in [gnCompleted, gnFailed, gnSkipped];
  end;

  function IsAlive(const aLink: TGraphLink): boolean;
  var
    s: PtrInt;
  begin
    s := aGraph.IndexOf(aLink.Source);
    result := (exec.Results[s].State = gnCompleted) and
              ((exec.Results[s].Route = '') or
               (exec.Results[s].Route = aLink.SourcePort));
  end;

  /// 0 if some inputs are not known yet, 1 to execute, 2 to skip
  function Decide(aIndex: PtrInt): integer;
  var
    l, incoming, alive: PtrInt;
  begin
    result := 0;
    incoming := 0;
    alive := 0;
    for l := 0 to high(aGraph.Links) do
      if aGraph.Links[l].Target = aGraph.Nodes[aIndex].Id then
      begin
        if not Final(aGraph.IndexOf(aGraph.Links[l].Source)) then
          exit;
        inc(incoming);
        if IsAlive(aGraph.Links[l]) then
          inc(alive);
      end;
    if (incoming > 0) and
       (alive = 0) then
      result := 2
    else
      result := 1;
  end;

  /// the values received by each input port: several links make an array
  function InputsOf(aIndex: PtrInt): variant;
  var
    l, s, v: PtrInt;
    d: PDocVariantData;
    port: RawUtf8;
    several: TRawUtf8DynArray;
    list: variant;
  begin
    result := _ObjFast([]);
    d := @TDocVariantData(result);
    several := nil;
    for l := 0 to high(aGraph.Links) do
      if (aGraph.Links[l].Target = aGraph.Nodes[aIndex].Id) and
         IsAlive(aGraph.Links[l]) then
      begin
        s := aGraph.IndexOf(aGraph.Links[l].Source);
        port := aGraph.Links[l].TargetPort;
        v := d^.GetValueIndex(port);
        if v < 0 then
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
    given, d: PDocVariantData;
    scope, value: variant;
  begin
    // a copy: the inputs should not receive the other nodes
    scope := _CopyFast(aInputs);
    d := _Safe(scope);
    for p := 0 to TDocVariantData(outputs).Count - 1 do
      d^.AddValue(TDocVariantData(outputs).Names[p],
        TDocVariantData(outputs).Values[p]);
    d^.AddValue('$run', aInput);
    result := _ObjFast([]);
    given := _Safe(aGraph.Nodes[aIndex].Params);
    for f := 0 to high(aInfo.Fields) do
    begin
      if not DocGet(aGraph.Nodes[aIndex].Params, aInfo.Fields[f].Name, value) then
        RawUtf8ToVariant(aInfo.Fields[f].Default, value);
      if VarIsStr(value) then
        RawUtf8ToVariant(ExpandTemplate(ValueText(value), scope), value);
      TDocVariantData(result).AddValue(aInfo.Fields[f].Name, value);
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
    exec.OnNode := aOnNode;
    SetLength(exec.Results, length(aGraph.Nodes));
    for i := 0 to high(aGraph.Nodes) do
    begin
      exec.Results[i].Id := aGraph.Nodes[i].Id;
      exec.Results[i].Priced := true;
    end;
    TDocVariantData(outputs).InitFast(dvObject);
    aFlow.OnJournal := exec.Journal;
    try
      repeat
        // skipped nodes may let other nodes be decided
        ready := nil;
        repeat
          changed := false;
          for i := 0 to high(aGraph.Nodes) do
            if (exec.Results[i].State = gnPending) and
               (Decide(i) = 2) then
            begin
              exec.Results[i].State := gnSkipped;
              exec.Results[i].Error := 'no input';
              exec.Notify(i);
              changed := true;
            end;
        until not changed;
        for i := 0 to high(aGraph.Nodes) do
          if (exec.Results[i].State = gnPending) and
             (Decide(i) = 1) then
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
            try
              objs[n].Inputs := InputsOf(ready[i]);
              objs[n].Params := ParamsOf(ready[i], objs[n].Kind.Info,
                objs[n].Inputs);
            except
              on E: Exception do
              begin
                exec.Results[ready[i]].State := gnFailed;
                exec.Results[ready[i]].Error := StringToUtf8(E.Message);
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
            steps[n] := FlowStep(aGraph.Nodes[ready[i]].Id,
              Fingerprint([aGraph.Nodes[ready[i]].Kind,
                VariantSaveJson(objs[n].Params),
                VariantSaveJson(objs[n].Inputs), given]),
              objs[n].Run, fAttempts);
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
                  State := gnSkipped;
              else
                State := gnFailed;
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
