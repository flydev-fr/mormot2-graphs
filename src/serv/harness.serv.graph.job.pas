/// one run of a graph in execution, as TGraphService starts it
// - part of the mormot2-graphs project
unit harness.serv.graph.job;

{
  *****************************************************************************

    - TGraphJob: the thread of a run, its events, its state as it is stored,
      its place between the other runs, and the questions it asks
    - TApprovalNode: the kind of node which asks a user, through its run
    - TGraphJobHost: what a run knows of the service

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.flow,
  harness.app.graph,
  harness.infra.store.orm;

type
  /// TGraphService.OnWake callback
  TOnGraphWake = procedure(aRun: Int64) of object;

  TGraphJob = class;

  /// what a run in execution needs of the service which started it
  // - parent of TGraphService: a run only knows this part of it
  TGraphJobHost = class(TInterfacedObject)
  protected
    fDatabase: THarnessDatabase;
    fRunner: TGraphRunner;
    fLock: TOSLock;
    fMaxUsd: double;
    fMaxRuns, fExecuting: integer;
    fOnWake: TOnGraphWake;
  public
    /// Conversations and graph jobs share the service's execution slots.
    function TrySlot: boolean;
    procedure LeaveSlot;
    function TurnLimit: double;
    /// a run which failed starts the graph its own one names for this
    // - aToApprove is true if an agent wrote the one which failed, and nobody
    // approved it since
    function StartHandler(const aName: RawUtf8; const aInput: variant;
      aToApprove: boolean): Int64; virtual; abstract;
  end;

  /// approval: waits for the answer of a user, then follows its "approved"
  // or its "rejected" output
  // - registered by TGraphService, and only executed by its runs
  TApprovalNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  TGraphAsk = record
    Node, Message, Note: RawUtf8;
    Decided, Approved: boolean;
  end;

  TGraphThread = class(TThread)
  protected
    procedure Execute; override;
  public
    /// to be set before it starts
    Job: TGraphJob;
  end;

  /// one run in execution, or just finished
  TGraphJob = class(TGraphOwner)
  public
    Service: TGraphJobHost;
    Run: Int64;
    Name: RawUtf8;
    Target: RawUtf8;
    /// the agent which started this execution, and its user
    Origin, Author: RawUtf8;
    Graph: TGraphDef;
    Input: variant;
    Cancel: ICancelToken;
    Thread: TGraphThread;
    Lock: TLightLock;
    Events: TVariantDynArray;
    Count: integer;
    /// the number of the last event of the previous executions
    First: integer;
    /// what each node became, by identifier
    Nodes: variant;
    Saving: TOSLock;
    Finished: boolean;
    /// its thread has nothing left to do: it asks no lock any more
    Ended: boolean;
    /// its thread was waited for: twice is an error on POSIX
    Joined: boolean;
    /// when the state of its nodes was last stored, and if it changed since
    Stored: Int64;
    Unstored: boolean;
    /// its final state was queued
    Closed: boolean;
    /// how many callers use it out of the lock of the service
    Pins: integer;
    /// the approvals which wait for an answer
    Asks: array of TGraphAsk;
    /// how many of them: a run which only waits for a user leaves its
    // place to another run
    Parked: integer;
    constructor Create;
    destructor Destroy; override;
    procedure Persist;
    procedure Push(const aEvent: variant; aFinal: boolean = false;
      aUnlessClosed: boolean = false);
    procedure PushState(const aState, aError: RawUtf8; aFinal: boolean = false;
      aUnlessClosed: boolean = false);
    procedure Node(const aNode: TGraphNodeResult);
    procedure ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
      const aNode: TGraphNodeResult); override;
    /// true for a node which does nothing but wait
    function Waits(const aNode: RawUtf8): boolean;
    procedure Join;
    function Ask(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean;
    function AskUser(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
      out aNote: RawUtf8): boolean; override;
    procedure AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8); override;
    function Queue: boolean;
    procedure Park(aParked: boolean);
    procedure Execute;
  end;

const
  /// the kinds of nodes which only wait: a run interrupted while it executed
  // nothing else can go on
  WAITING_KINDS: array[0..1] of RawUtf8 = (
    'approval', 'wait');

/// name of the flow which is the journal of a run
function GraphFlowName(const aGraph: RawUtf8; aRun: Int64): RawUtf8;


implementation

const
  /// the state of the nodes of a run is stored at most this often
  PERSIST_MS = 200;

function GraphFlowName(const aGraph: RawUtf8; aRun: Int64): RawUtf8;
begin
  FormatUtf8('graph/%/%', [aGraph, aRun], result);
end;


{ TApprovalNode }

constructor TApprovalNode.Create;
begin
  inherited Create('approval', 'Approval', 'Waits for the answer of a user',
    'Logic', 'emblem-ok-symbolic', 'yellow');
  fInfo.Harmless := true;
  Help([
    'Stops here and asks its question to a user, in the editor. Approved or Rejected is then followed, with what the node received. With a number of seconds, it gives up after them and the run fails.']);
  AddInput('in', 'Value');
  AddOutput('approved', 'Approved');
  AddOutput('rejected', 'Rejected');
  AddField('message', 'Question', nfMultiline, 'Continue?');
  AddField('timeout', 'Give up after (seconds)', nfNumber, '0');
end;

procedure TApprovalNode.Execute(aRun: TNodeRun);
var
  owner: TObject;
  id, note: RawUtf8;
  input: variant;
begin
  // inside a graph which is called, the question goes up to the run
  if not CurrentGraphNode(owner, id) or
     not (owner is TGraphOwner) then
    EGraph.RaiseUtf8('% needs a run which someone follows', [self]);
  if TGraphOwner(owner).AskUser(id, aRun.Param('message'),
       aRun.ParamInt('timeout'), note) then
    aRun.Route := 'approved'
  else
    aRun.Route := 'rejected';
  if not aRun.Input('in', input) then
    SetVariantNull(input);
  aRun.Output := _ObjFast([
    'approved', aRun.Route = 'approved',
    'note', note,
    'value', input]);
end;


{ TGraphThread }

procedure TGraphThread.Execute;
begin
  Job.Execute;
end;


{ TGraphJob }

constructor TGraphJob.Create;
begin
  inherited Create;
  Saving.Init;
  TDocVariantData(Nodes).InitFast(dvObject);
end;

procedure TGraphJob.Persist;
var
  rec: TOrmGraphRun;
begin
  Saving.Lock;
  try
    Stored := GetTickCount64;
    Unstored := false;
    rec := TOrmGraphRun.Create;
    try
      if not Service.fDatabase.Graphs.LoadRun(Run, rec) then
        exit;
      Lock.Lock;
      try
        rec.Nodes := DetachedCopy(Nodes);
        rec.Seq := First + Count;
      finally
        Lock.UnLock;
      end;
      Service.fDatabase.Graphs.SaveRun(rec);
    finally
      rec.Free;
    end;
  finally
    Saving.UnLock;
  end;
end;

procedure TGraphJob.Join;
begin
  if (Thread = nil) or
     Joined then
    exit;
  Joined := true;
  Thread.WaitFor;
end;

destructor TGraphJob.Destroy;
begin
  if Thread <> nil then
  begin
    Join;
    Thread.Free;
  end;
  Graph.Free;
  Saving.Done;
  inherited Destroy;
end;

procedure TGraphJob.Push(const aEvent: variant; aFinal, aUnlessClosed: boolean);
var
  wake: TOnGraphWake;
  v: variant;
begin
  v := aEvent;
  Lock.Lock;
  try
    // nothing is said after the final state
    if Closed and
       aUnlessClosed then
      exit;
    if aFinal then
      Closed := true;
    if Count = length(Events) then
      SetLength(Events, NextGrow(Count));
    inc(Count);
    TDocVariantData(v).AddValue('seq', First + Count);
    Events[Count - 1] := v;
  finally
    Lock.UnLock;
  end;
  wake := Service.fOnWake;
  if Assigned(wake) then
    try
      wake(Run);
    except
    end;
end;

procedure TGraphJob.PushState(const aState, aError: RawUtf8; aFinal,
  aUnlessClosed: boolean);
begin
  Push(_ObjFast([
    'kind', 'state',
    'state', aState,
    'error', aError]), aFinal, aUnlessClosed);
end;

procedure TGraphJob.ChildNode(const aParent, aGraph: RawUtf8; aItem: integer;
  const aNode: TGraphNodeResult);
var
  v: variant;
begin
  // an event only: the nodes of a run are those of its own graph, and what
  // the called graph gives is the output of the node which called it
  v := ToVariant(aNode);
  TDocVariantData(v).Delete('output');
  TDocVariantData(v).AddValue('kind', 'child');
  TDocVariantData(v).AddValue('parent', aParent);
  TDocVariantData(v).AddValue('graph', aGraph);
  if aItem >= 0 then
    TDocVariantData(v).AddValue('item', aItem);
  Push(v);
end;

function TGraphJob.Waits(const aNode: RawUtf8): boolean;
var
  n: PtrInt;
begin
  n := Graph.IndexOf(aNode);
  result := (n >= 0) and
            (FindPropName(WAITING_KINDS, Graph.Nodes[n].Kind) >= 0);
end;

procedure TGraphJob.Node(const aNode: TGraphNodeResult);
var
  v: variant;
begin
  Lock.Lock;
  try
    TDocVariantData(Nodes).AddOrUpdateValue(aNode.Id, ToVariant(aNode));
  finally
    Lock.UnLock;
  end;
  v := ToVariant(aNode);
  TDocVariantData(v).AddValue('kind', 'node');
  Push(v);
  // the state of a run is read from the database, not from its events:
  // stored again in full, so not for each node of a wide graph - the last
  // nodes are stored with the final state, or when the run waits
  if (GetTickCount64 - Stored >= PERSIST_MS) or
     ((aNode.State = gnRunning) and
      Waits(aNode.Id)) then
    Persist
  else
    Unstored := true;
end;

function TGraphJob.Ask(const aNode, aMessage: RawUtf8; aTimeoutSeconds: integer;
  out aNote: RawUtf8): boolean;
var
  i, n: PtrInt;
  stop: Int64;
  done: boolean;
begin
  result := false;
  Lock.Lock;
  try
    n := length(Asks);
    SetLength(Asks, n + 1);
    Asks[n].Node := aNode;
    Asks[n].Message := aMessage;
  finally
    Lock.UnLock;
  end;
  Push(_ObjFast([
    'kind', 'approval',
    'id', aNode,
    'message', aMessage]));
  stop := 0;
  if aTimeoutSeconds > 0 then
    stop := GetTickCount64 + Int64(aTimeoutSeconds) * 1000;
  done := false;
  // what was done before the question is seen while it waits
  Persist;
  Park(true);
  try
    repeat
      SleepHiRes(50);
      Lock.Lock;
      try
        for i := 0 to high(Asks) do
          if (Asks[i].Node = aNode) and
             Asks[i].Decided then
          begin
            done := true;
            result := Asks[i].Approved;
            aNote := Asks[i].Note;
          end;
      finally
        Lock.UnLock;
      end;
      if done then
        break;
      if Cancel.Cancelled then
        EGraphFailure.RaiseCancelled;
      if (stop <> 0) and
         (GetTickCount64 > stop) then
        EGraph.RaiseUtf8('No answer in % seconds', [aTimeoutSeconds]);
    until false;
  finally
    Park(false);
    Lock.Lock;
    try
      n := 0;
      for i := 0 to high(Asks) do
        if Asks[i].Node <> aNode then
        begin
          if n <> i then
            Asks[n] := Asks[i];
          inc(n);
        end;
      SetLength(Asks, n);
    finally
      Lock.UnLock;
    end;
  end;
  Push(_ObjFast([
    'kind', 'approval',
    'id', aNode,
    'decided', true,
    'approved', result]));
end;

function TGraphJob.AskUser(const aNode, aMessage: RawUtf8;
  aTimeoutSeconds: integer; out aNote: RawUtf8): boolean;
begin
  result := Ask(aNode, aMessage, aTimeoutSeconds, aNote);
end;

procedure TGraphJob.Park(aParked: boolean);
var
  change: boolean;
begin
  Lock.Lock;
  try
    if aParked then
    begin
      inc(Parked);
      change := Parked = 1;
    end
    else
    begin
      dec(Parked);
      change := Parked = 0;
    end;
  finally
    Lock.UnLock;
  end;
  if not change then
    exit;
  if aParked then
  begin
    Service.fLock.Lock;
    dec(Service.fExecuting);
    Service.fLock.UnLock;
    exit;
  end;
  // back to work once there is a place - at once if it is being stopped,
  // so that it ends
  repeat
    Service.fLock.Lock;
    try
      if (Service.fMaxRuns <= 0) or
         (Service.fExecuting < Service.fMaxRuns) or
         Cancel.Cancelled then
      begin
        inc(Service.fExecuting);
        exit;
      end;
    finally
      Service.fLock.UnLock;
    end;
    SleepHiRes(20);
  until false;
end;

procedure TGraphJob.AgentDoes(const aNode, aWhat, aTool, aText: RawUtf8);
begin
  Push(_ObjFast([
    'kind', 'agent',
    'id', aNode,
    'what', aWhat,
    'tool', aTool,
    'text', aText]));
end;

function TGraphJobHost.TrySlot: boolean;
begin
  fLock.Lock;
  try
    result := (fMaxRuns <= 0) or (fExecuting < fMaxRuns);
    if result then
      inc(fExecuting);
  finally
    fLock.UnLock;
  end;
end;

procedure TGraphJobHost.LeaveSlot;
begin
  fLock.Lock;
  dec(fExecuting);
  fLock.UnLock;
end;

function TGraphJobHost.TurnLimit: double;
begin
  result := fMaxUsd;
end;

function TGraphJob.Queue: boolean;
var
  told: boolean;
begin
  // false if it was stopped before its turn
  result := true;
  told := false;
  repeat
    if Service.TrySlot then
      exit;
    if not told then
      PushState('queued', '');
    told := true;
    SleepHiRes(50);
  until Cancel.Cancelled;
  result := false;
end;

procedure TGraphJob.Execute;
var
  flow: TFlow;
  rec: TOrmGraphRun;
  results: TGraphNodeResultDynArray;
  state: TGraphRunState;
  error: RawUtf8;
  usd, limit: double;
  i: PtrInt;
  queued: boolean;
  handler: RawUtf8;
begin
  state := grFailed;
  error := '';
  usd := 0;
  queued := Queue;
  if not queued then
    state := grStopped
  else
  try
    flow := TFlow.Create(Service.fDatabase.Flows, GraphFlowName(Name, Run),
      Cancel);
    try
      flow.MaxUsd := Service.fMaxUsd;
      limit := GetExtended(pointer(_Safe(Graph.Settings)^.U[GRAPH_MAX_USD]));
      // a graph may ask for less than the service allows, never for more
      if (limit > 0) and
         ((flow.MaxUsd <= 0) or
          (limit < flow.MaxUsd)) then
        flow.MaxUsd := limit;
      rec := TOrmGraphRun.Create;
      try
        if Service.fDatabase.Graphs.LoadRun(Run, rec) then
        begin
          rec.Flow := flow.ID;
          Service.fDatabase.Graphs.SaveRun(rec);
        end;
      finally
        rec.Free;
      end;
      PushState('running', '');
      results := Service.fRunner.Execute(Graph, flow, Input, Node, self,
        Target);
      usd := flow.SpentUsd;
      if GraphSucceeded(results, Target <> '') then
        state := grCompleted
      else
      begin
        for i := 0 to high(results) do
          if results[i].State = gnFailed then
          begin
            FormatUtf8('%: %', [results[i].Id, results[i].Error], error);
            break;
          end;
        // nothing failed, but some nodes were not executed
        if error = '' then
          for i := 0 to high(results) do
            if results[i].State = gnBlocked then
            begin
              FormatUtf8('%: %', [results[i].Id, results[i].Error], error);
              break;
            end;
      end;
      if Cancel.Cancelled and
         (state <> grCompleted) then
      begin
        state := grStopped;
        error := '';
      end;
    finally
      flow.Free;
    end;
  except
    on E: Exception do
    begin
      state := grFailed;
      FormatUtf8('%: %', [E, E.Message], error);
    end;
  end;
  try
    Saving.Lock;
    try
      rec := TOrmGraphRun.Create;
      try
        if Service.fDatabase.Graphs.LoadRun(Run, rec) then
        begin
          rec.State := state;
          rec.Error := error;
          rec.Usd := usd;
          rec.EndedAt := UnixMSTimeUtc;
          Lock.Lock;
          try
            rec.Nodes := DetachedCopy(Nodes);
            // with the event of the final state
            rec.Seq := First + Count + 1;
          finally
            Lock.UnLock;
          end;
          Service.fDatabase.Graphs.SaveRun(rec);
        end;
      finally
        rec.Free;
      end;
    finally
      Saving.UnLock;
    end;
  except
    on E: Exception do
      // the run is not left as running without a word
      if error = '' then
        FormatUtf8('state not stored: %', [E.Message], error);
  end;
  if queued then
    Service.LeaveSlot;
  // a failure may start another graph, but not the failure of this one
  // - before this run is finished: it is then never waited for by the one
  // which starts the other
  handler := _Safe(Graph.Settings)^.U[GRAPH_ON_FAILURE];
  if (state = grFailed) and
     (handler <> '') and
     (_Safe(Input)^.GetValueIndex('failed') < 0) then
    try
      Service.StartHandler(handler, _ObjFast(['failed', _ObjFast([
        'graph', Name,
        'run', Run,
        'error', error])]), ToApprove);
    except
      // an unknown or invalid graph handles nothing
    end;
  // the run can be started again as soon as its last event is read
  Finished := true;
  PushState(ToText(state), error, {final=}true);
  Ended := true;
end;

end.
