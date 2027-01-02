/// the runs of the graphs: started, followed and stopped
// - part of the mormot2-graphs project
unit harness.serv.graph.runs;

{
  *****************************************************************************

    TGraphRunHost is the part of TGraphService which executes the graphs.

    A run is executed in a background thread: see harness.serv.graph.job. Its
    progress is read by Events, with the sequence number of the last event
    already received.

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
  mormot.core.variants,
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.session,
  harness.app.graph,
  harness.app.graph.guard,
  harness.dom.graph.version,
  harness.app.graph.version,
  harness.app.agent.version,
  harness.app.agent.bind,
  harness.app.swarm,
  harness.serv.graph.job,
  harness.serv.graph.secrets;

type
  /// what TGraphService executes
  TGraphRunHost = class(TGraphSecretHost)
  protected
    fAgentWriter: TAgentWriter;
    fSwarmWriter: TSwarmWriter;
    fRemote: boolean;
    fJobs: array of TObject;
    fClosing: boolean;
    fWaited: TInt64DynArray;
    /// the runs which the previous process left are stopped as interrupted
    procedure OpenRuns;
    /// ask every run to stop, and wait for them
    procedure CloseRuns;
    function OnlyWaited(aRun: Int64): boolean;
    function FindJob(aRun: Int64): TObject;
    /// raise EGraph if this agent did not start a run - in fLock, as Launch
    // changes who started it
    procedure CheckStarter(aRun: Int64; const aBy: TGraphBy);
    /// aBy is nil for a user, who stops any run
    procedure StopJob(aRun: Int64; aBy: PGraphBy);
    procedure Trim;
    function GetConcurrency: integer;
    procedure SetConcurrency(aValue: integer);
    function GetAttempts: integer;
    procedure SetAttempts(aValue: integer);
    /// aSame is for a run which goes on by itself: raise EGraph, with nothing
    // changed, if its graph is not what its last execution executed
    function Launch(const aName: RawUtf8; const aInput: variant; aRun: Int64;
      const aNode: RawUtf8; aDraft: boolean;
      aCaller: TGraphCaller = gcUser; const aOrigin: RawUtf8 = '';
      const aAuthor: RawUtf8 = ''; aSame: boolean = false;
      const aUser: RawUtf8 = ''): Int64;
  public
    property AgentWriter: TAgentWriter read fAgentWriter;
    /// changes the stored swarms, for who knows the user of the change
    // - its members are agents of AgentWriter, which it does not own
    property SwarmWriter: TSwarmWriter read fSwarmWriter;
    property Remote: boolean read fRemote write fRemote;
    function StartAs(const aUser, aName: RawUtf8; const aInput: variant;
      aRun: Int64; const aNode: RawUtf8; aDraft: boolean): Int64;
    /// to be set to TAgentRunner.OnEvent, to follow what the agents do
    procedure AgentEvent(const aEvent: TAgentEvent);
    /// the graph of a run - '' if there is no such run
    function GraphOf(aRun: Int64; aScope: PRawUtf8 = nil): RawUtf8;
    /// the last runs of all the graphs which a user of a server sees
    function RunsFor(const aUser: RawUtf8; aLimit: integer;
      const aGraph: RawUtf8 = ''; aAdmin: boolean = false): variant;
    /// go on with the runs which the previous process left while they only
    // waited, for an approval or in a wait node - returns how many
    // - what they had done is not executed again, an approval asks again, and
    // a wait resumes for the time left
    // - each one is started as its last execution was: its draft or not, up
    // to its node, for its agent or for the graph which failed, and with
    // every check of a start
    // - a run which was executing anything else stays interrupted: what its
    // node did is not known - and so does one whose definition changed,
    // or which was stored before it was kept how it was started
    // - to be called once, when the nodes and the secrets are all set
    function Recover(const aOperators: TRawUtf8DynArray = nil;
      const aEditors: TRawUtf8DynArray = nil): integer;
    /// wait for the end of a run of this process - returns false on timeout
    function WaitFor(aRun: Int64; aTimeoutMs: cardinal): boolean;
    function StartHandler(const aName: RawUtf8; const aInput: variant;
      aToApprove: boolean): Int64; override;
    /// StartByAgent and StopByAgent, for who knows the user of the agent
    function StartFor(const aName: RawUtf8; const aInput: variant;
      aDraft: boolean; const aBy: TGraphBy): Int64;
    procedure StopFor(aRun: Int64; const aBy: TGraphBy);
    // IGraphService methods
    function Start(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function StartDraft(const aName: RawUtf8; const aInput: variant;
      aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant;
      aRun: Int64; const aNode: RawUtf8): Int64;
    function StartByAgent(const aName: RawUtf8; const aInput: variant;
      aDraft: boolean; const aOrigin: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean;
      const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    procedure StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
    function Events(aRun: Int64; aAfter: integer): variant;
    function Run(aRun: Int64): variant;
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    function Active: TInt64DynArray;
    function Prune(aKeep: integer): integer;
    /// no new node of a run starts once it has cost this amount - 0 for none
    // - the previous executions of the same run are included
    property MaxUsd: double
      read fMaxUsd write fMaxUsd;
    /// how many runs are executed at once, the others waiting - 0 for all
    property MaxRuns: integer
      read fMaxRuns write fMaxRuns;
    property Concurrency: integer
      read GetConcurrency write SetConcurrency;
    property Attempts: integer
      read GetAttempts write SetAttempts;
    /// called from a background thread each time an event is queued
    property OnWake: TOnGraphWake
      read fOnWake write fOnWake;
  end;


implementation

const
  /// finished runs kept in memory for Events()
  KEPT_JOBS = 20;
  AGENT_TXT: array[TAgentEventKind] of RawUtf8 = (
    'start', 'answer', 'tool call', 'tool result', 'retry', 'stop', 'text');


{ TGraphRunHost }

procedure TGraphRunHost.OpenRuns;
var
  runs: TInt64DynArray;
  i: PtrInt;
begin
  // a run left as running belongs to a process which ended
  fAgentWriter := TAgentWriter.Create(fDatabase.AgentVersions, fDatabase.Trees);
  fSwarmWriter := TSwarmWriter.Create(fDatabase.SwarmVersions, fAgentWriter);
  runs := fDatabase.Graphs.RunningRuns;
  for i := 0 to high(runs) do
    if OnlyWaited(runs[i]) then
      AddInt64(fWaited, runs[i]);
  fDatabase.Graphs.CloseRuns;
end;

procedure TGraphRunHost.CloseRuns;
var
  i: PtrInt;
begin
  fLock.Lock;
  fClosing := true;
  fLock.UnLock;
  for i := 0 to high(fJobs) do
    TGraphJob(fJobs[i]).Cancel.Cancel;
  // no run is freed while another one is still executed
  for i := 0 to high(fJobs) do
    TGraphJob(fJobs[i]).Join;
  // only now: the threads read it
  fOnWake := nil;
  for i := 0 to high(fJobs) do
    fJobs[i].Free;
  fJobs := nil;
  // before the agents it reads
  FreeAndNil(fSwarmWriter);
  FreeAndNil(fAgentWriter);
end;

function TGraphRunHost.OnlyWaited(aRun: Int64): boolean;
var
  rec: TOrmGraphRun;
  graph: TGraphDef;
  nodes: PDocVariantData;
  i, n: PtrInt;
begin
  result := false;
  rec := TOrmGraphRun.Create;
  graph := TGraphDef.Create;
  try
    if not fDatabase.Graphs.LoadRun(aRun, rec) then
      exit;
    try
      graph.FromJson(rec.Definition);
    except
      exit;
    end;
    nodes := _Safe(rec.Nodes);
    for i := 0 to nodes^.Count - 1 do
      if _Safe(nodes^.Values[i])^.U['state'] = 'running' then
      begin
        n := graph.IndexOf(nodes^.Names[i]);
        // anything else did something which is not known
        if (n < 0) or
           (FindPropName(WAITING_KINDS, graph.Nodes[n].Kind) < 0) then
        begin
          result := false;
          exit;
        end;
        result := true;
      end;
  finally
    graph.Free;
    rec.Free;
  end;
end;

function TGraphRunHost.Recover(const aOperators,
  aEditors: TRawUtf8DynArray): integer;
var
  user: RawUtf8;
  runs: TInt64DynArray;
  rec: TOrmGraphRun;
  input: variant;
  i: PtrInt;
begin
  result := 0;
  fLock.Lock;
  runs := fWaited;
  fWaited := nil;
  fLock.UnLock;
  rec := TOrmGraphRun.Create;
  try
    for i := 0 to high(runs) do
      try
        if not fDatabase.Graphs.LoadRun(runs[i], rec) then
          continue;
        // how it was started is not known: as a user it could do more than
        // what started it was allowed to
        if rec.Caller = gcUnknown then
          continue;
        user := copy(rec.AgentScope, 2, MaxInt);
        // A stored owner is no proof that an account still has access.
        if (rec.AgentScope <> '') and (fRemote or (user <> '')) then
          if (rec.Origin <> '') or
             (FindPropName(aOperators, user) < 0) or
             ((rec.Draft or (rec.Target <> '')) and
              (FindPropName(aEditors, user) < 0)) then
            continue;
        // as it was started: the run of an agent is still its own, and the
        // one of a failure is still checked as what its graph calls
        Launch('', input, runs[i], rec.Target, rec.Draft, rec.Caller,
          rec.Origin, rec.Author, {same=}true, user);
        inc(result);
      except
        // its graph was removed or written again, is not valid any more, or
        // may not be started this way any more: it stays interrupted
      end;
  finally
    rec.Free;
  end;
end;

function TGraphRunHost.GetConcurrency: integer;
begin
  result := fRunner.Concurrency;
end;

procedure TGraphRunHost.SetConcurrency(aValue: integer);
begin
  fRunner.Concurrency := aValue;
end;

function TGraphRunHost.Active: TInt64DynArray;
var
  i: PtrInt;
begin
  result := nil;
  fLock.Lock;
  try
    for i := 0 to high(fJobs) do
      if not TGraphJob(fJobs[i]).Finished then
        AddInt64(result, TGraphJob(fJobs[i]).Run);
  finally
    fLock.UnLock;
  end;
end;

function TGraphRunHost.GetAttempts: integer;
begin
  result := fRunner.Attempts;
end;

procedure TGraphRunHost.SetAttempts(aValue: integer);
begin
  fRunner.Attempts := aValue;
end;

function TGraphRunHost.FindJob(aRun: Int64): TObject;
var
  i: PtrInt;
begin
  // the most recent execution of this run
  for i := high(fJobs) downto 0 do
    if TGraphJob(fJobs[i]).Run = aRun then
    begin
      result := fJobs[i];
      exit;
    end;
  result := nil;
end;

procedure TGraphRunHost.Trim;
var
  i, n, finished: PtrInt;
begin
  finished := 0;
  for i := 0 to high(fJobs) do
    if TGraphJob(fJobs[i]).Finished then
      inc(finished);
  if finished <= KEPT_JOBS then
    exit;
  // the oldest ones are first
  n := 0;
  for i := 0 to high(fJobs) do
    // never a run whose thread may still ask for the lock held here
    if TGraphJob(fJobs[i]).Ended and
       TGraphJob(fJobs[i]).Thread.Finished and
       (TGraphJob(fJobs[i]).Pins = 0) and
       (finished > KEPT_JOBS) then
    begin
      fJobs[i].Free;
      dec(finished);
    end
    else
    begin
      fJobs[n] := fJobs[i];
      inc(n);
    end;
  SetLength(fJobs, n);
end;

procedure TGraphRunHost.AgentEvent(const aEvent: TAgentEvent);
var
  owner: TObject;
  id, txt: RawUtf8;
begin
  // an agent works in the thread of its node: this run is alive
  // - in a graph which is called, its owner tells the run which called it
  if not CurrentGraphNode(owner, id) or
     not (owner is TGraphOwner) then
    exit;
  txt := aEvent.Text;
  Utf8TruncateToLength(txt, 2000);
  TGraphOwner(owner).AgentDoes(id, AGENT_TXT[aEvent.Kind], aEvent.Tool, txt);
end;

function TGraphRunHost.WaitFor(aRun: Int64; aTimeoutMs: cardinal): boolean;
var
  job: TGraphJob;
  stop: Int64;
begin
  stop := GetTickCount64 + aTimeoutMs;
  repeat
    fLock.Lock;
    try
      job := TGraphJob(FindJob(aRun));
      // once its last event was given to whoever listens
      result := (job = nil) or
                job.Ended;
    finally
      fLock.UnLock;
    end;
    if result or
       (GetTickCount64 >= stop) then
      exit;
    SleepHiRes(5);
  until false;
end;

function TGraphRunHost.GraphOf(aRun: Int64; aScope: PRawUtf8): RawUtf8;
var
  rec: TOrmGraphRun;
begin
  result := '';
  rec := TOrmGraphRun.Create;
  try
    if fDatabase.Graphs.LoadRun(aRun, rec) then
    begin
      result := rec.Graph;
      if aScope <> nil then
        aScope^ := rec.AgentScope;
    end;
  finally
    rec.Free;
  end;
end;

function TGraphRunHost.StartDraft(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  result := Launch(aName, aInput, aRun, '', {draft=}true);
end;

function TGraphRunHost.Prune(aKeep: integer): integer;
var
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := 0;
  // from the runs, not from the graphs: a removed graph has runs too
  names := fDatabase.Graphs.RunGraphs;
  for i := 0 to high(names) do
    inc(result, fDatabase.Graphs.PruneRuns(names[i], aKeep));
end;

function TGraphRunHost.StartAs(const aUser, aName: RawUtf8;
  const aInput: variant; aRun: Int64; const aNode: RawUtf8;
  aDraft: boolean): Int64;
begin
  result := Launch(aName, aInput, aRun, aNode, aDraft, gcUser, '', '',
    false, aUser);
end;

function TGraphRunHost.Start(const aName: RawUtf8; const aInput: variant;
  aRun: Int64): Int64;
begin
  result := Launch(aName, aInput, aRun, '', {draft=}false);
end;

function TGraphRunHost.StartHandler(const aName: RawUtf8;
  const aInput: variant; aToApprove: boolean): Int64;
const
  CALLER: array[boolean] of TGraphCaller = (
    gcApproved, gcToApprove);
begin
  result := Launch(aName, aInput, 0, '', {draft=}false, CALLER[aToApprove]);
end;

function TGraphRunHost.StartUpTo(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8): Int64;
begin
  // only who writes a graph asks for this
  result := Launch(aName, aInput, aRun, aNode, {draft=}true);
end;

// who calls for an agent has to say so
procedure NeedAgent(const aBy: TGraphBy);
begin
  if not IsAgentOrigin(aBy.Origin) then
    EGraph.RaiseUtf8('[%] is not the origin of an agent: it should begin ' +
      'with [%]', [aBy.Origin, GRAPH_AGENT]);
end;

function TGraphRunHost.StartFor(const aName: RawUtf8; const aInput: variant;
  aDraft: boolean; const aBy: TGraphBy): Int64;
begin
  NeedAgent(aBy);
  result := Launch(aName, aInput, 0, '', aDraft, gcUser, aBy.Origin,
    aBy.Author, false, aBy.Author);
end;

function TGraphRunHost.StartByAgent(const aName: RawUtf8;
  const aInput: variant; aDraft: boolean; const aOrigin: RawUtf8): Int64;
begin
  result := StartFor(aName, aInput, aDraft, GraphBy('', aOrigin));
end;

procedure TGraphRunHost.CheckStarter(aRun: Int64; const aBy: TGraphBy);
var
  job: TGraphJob;
  rec: TOrmGraphRun;
  origin, author: RawUtf8;
begin
  // its last execution, which is the one to stop
  job := TGraphJob(FindJob(aRun));
  if job <> nil then
  begin
    origin := job.Origin;
    author := job.Author;
  end
  else
  begin
    rec := TOrmGraphRun.Create;
    try
      if not fDatabase.Graphs.LoadRun(aRun, rec) then
        EGraph.RaiseUtf8('Unknown run %', [aRun]);
      origin := rec.Origin;
      author := rec.Author;
    finally
      rec.Free;
    end;
  end;
  if not IsAgentOrigin(origin) then
    EGraph.RaiseUtf8('No agent started the run %: only a user stops it',
      [aRun]);
  // the name of an agent is what it says: it only tells the agents of a
  // same user apart, where nobody logs in
  if not IdemPropNameU(author, aBy.Author) or
     (((aBy.Author = '') or
       IdemPropNameU(aBy.Author, GRAPH_LOCAL_USER)) and
      (origin <> aBy.Origin)) then
    EGraph.RaiseUtf8('Another agent started the run %: only this one, or ' +
      'a user, stops it', [aRun]);
end;

procedure TGraphRunHost.StopFor(aRun: Int64; const aBy: TGraphBy);
begin
  NeedAgent(aBy);
  StopJob(aRun, @aBy);
end;

procedure TGraphRunHost.StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
begin
  StopFor(aRun, GraphBy('', aOrigin));
end;

function TGraphRunHost.Launch(const aName: RawUtf8; const aInput: variant;
  aRun: Int64; const aNode: RawUtf8; aDraft: boolean;
  aCaller: TGraphCaller; const aOrigin, aAuthor: RawUtf8;
  aSame: boolean; const aUser: RawUtf8): Int64;
var
  access: TGraphAccess;
  job, previous: TGraphJob;
  rec: TOrmGraphRun;
  json, name: RawUtf8;
  errors: TRawUtf8DynArray;
  allowed: boolean;
begin
  if fClosing then
    EGraph.RaiseUtf8('% is closing', [self]);
  job := TGraphJob.Create;
  rec := TOrmGraphRun.Create;
  try
    name := aName;
    if aRun <> 0 then
    begin
      if not fDatabase.Graphs.LoadRun(aRun, rec) then
        EGraph.RaiseUtf8('Unknown run %', [aRun]);
      if name = '' then
        name := rec.Graph
      else if name <> rec.Graph then
        EGraph.RaiseUtf8('Run % is a run of [%]', [aRun, rec.Graph]);
    end;
    if not fDatabase.Graphs.LoadExecuted(name, aDraft, json,
         job.ToApprove, @allowed, @access) then
      EGraph.RaiseUtf8('Unknown graph [%]', [name]);
    // what was done is only reused by the graph which did it: nobody chose
    // to execute another one with this run
    if aSame and
       ((aRun = 0) or
        (json <> rec.Definition)) then
      EGraph.RaiseUtf8('[%] was written since run % was interrupted: it ' +
        'does not go on by itself', [name, aRun]);
    // Check the same snapshot used for execution. The desktop Run mode
    // cannot use the harmless draft exception of external graph clients.
    if StartWithExact(aOrigin, GRAPH_BUILDER) and
       (aDraft or job.ToApprove or not allowed) then
      EGraph.RaiseU('Run needs an approved graph with permission to run it');
    // what nobody approved is only executed if it is harmless: see below
    if (aOrigin <> '') and
       not job.ToApprove and
       not allowed then
      EGraph.RaiseUtf8('[%] is not started by an agent: no user allowed it. ' +
        'No tool does this: ask the user to let the agents run this graph in ' +
        'the editor, or to start it there', [name]);
    job.Graph := TGraphDef.Create;
    job.Graph.FromJson(json);
    errors := ValidateGraph(job.Graph, fRegistry);
    if errors <> nil then
      EGraph.RaiseUtf8('Invalid graph: %', [RawUtf8ArrayToCsv(errors, '; ')]);
    if (aNode <> '') and
       (job.Graph.IndexOf(aNode) < 0) then
      EGraph.RaiseUtf8('Unknown node [%]', [aNode]);
    // what an agent wrote does nothing which matters before a user read it,
    // whoever starts it
    if aCaller <> gcUser then
      CheckCalled(aCaller = gcToApprove, job.ToApprove, name, job.Graph,
        fRegistry, fDatabase.Graphs);
    if aCaller = gcToApprove then
      job.ToApprove := true
    else if job.ToApprove then
      CheckExecuted(name, job.Graph, fRegistry, fDatabase.Graphs);
    BindAgents(fAgentWriter, fSwarmWriter, job.Graph, access, aUser,
      (aCaller = gcUser) and ((aUser <> '') or not fRemote),
      aSame, rec);
    BindAgentTools(fDatabase.Graphs, fRegistry, job.Graph, access, aUser,
      (aCaller = gcUser) and (aOrigin = '') and not job.ToApprove and
      ((aUser <> '') or not fRemote) and
      (_Safe(aInput)^.GetValueIndex(TRIGGER_MEMBER) < 0) and
      (_Safe(rec.Input)^.GetValueIndex(TRIGGER_MEMBER) < 0), aSame, rec);
    job.Target := aNode;
    fLock.Lock;
    try
      if fClosing then
        EGraph.RaiseUtf8('% is closing', [self]);
      if aRun <> 0 then
      begin
        previous := TGraphJob(FindJob(aRun));
        if (previous <> nil) and
           not previous.Finished then
          EGraph.RaiseUtf8('Run % is still running', [aRun]);
      end;
      rec.Graph := name;
      rec.State := grRunning;
      // a user who executes the run of an agent again makes it its own
      rec.Origin := aOrigin;
      rec.Author := aAuthor;
      // how this execution was started, for Recover
      rec.Draft := aDraft;
      rec.Target := aNode;
      rec.Caller := aCaller;
      rec.Error := '';
      if (aRun = 0) or
         not VarIsEmptyOrNull(aInput) then
        rec.Input := aInput;
      if aRun = 0 then
        rec.StartedAt := UnixMSTimeUtc;
      rec.EndedAt := 0;
      // an execution is explained by the graph it executed
      rec.Definition := json;
      // up to a node: what is known of the other nodes is kept
      if (aNode = '') or
         not _Safe(rec.Nodes)^.IsObject then
        rec.Nodes := _ObjFast([])
      else
        job.Nodes := DetachedCopy(rec.Nodes);
      rec.Execution := rec.Execution + 1;
      job.First := rec.Seq;
      fDatabase.Graphs.SaveRun(rec);
      job.Service := self;
      job.Run := rec.IDValue;
      job.Name := name;
      job.Origin := aOrigin;
      job.Author := aAuthor;
      job.Input := rec.Input;
      job.Cancel := TCancelToken.Create;
      Trim;
      job.Thread := TGraphThread.Create({suspended=}true);
      job.Thread.Job := job;
      SetLength(fJobs, length(fJobs) + 1);
      fJobs[high(fJobs)] := job;
      result := job.Run;
      job := nil; // owned by fJobs
      TGraphJob(fJobs[high(fJobs)]).Thread.Start;
    finally
      fLock.UnLock;
    end;
  finally
    rec.Free;
    job.Free;
  end;
end;

procedure TGraphRunHost.Decide(aRun: Int64; const aNode: RawUtf8;
  aApproved: boolean; const aNote: RawUtf8);
var
  job: TGraphJob;
  i: PtrInt;
  found: boolean;
begin
  found := false;
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if job <> nil then
    begin
      job.Lock.Lock;
      try
        for i := 0 to high(job.Asks) do
          if (job.Asks[i].Node = aNode) and
             not job.Asks[i].Decided then
          begin
            job.Asks[i].Approved := aApproved;
            job.Asks[i].Note := aNote;
            job.Asks[i].Decided := true;
            found := true;
          end;
      finally
        job.Lock.UnLock;
      end;
    end;
  finally
    fLock.UnLock;
  end;
  if not found then
    EGraph.RaiseUtf8('Node [%] of run % asked nothing', [aNode, aRun]);
end;

procedure TGraphRunHost.Stop(aRun: Int64);
begin
  StopJob(aRun, nil);
end;

procedure TGraphRunHost.StopJob(aRun: Int64; aBy: PGraphBy);
var
  job: TGraphJob;
begin
  fLock.Lock;
  try
    if aBy <> nil then
      CheckStarter(aRun, aBy^);
    job := TGraphJob(FindJob(aRun));
    if (job = nil) or
       job.Finished then
      exit;
    job.Cancel.Cancel;
    // not freed until its event is queued
    inc(job.Pins);
  finally
    fLock.UnLock;
  end;
  try
    job.PushState('stopping', '', false, {unlessclosed=}true);
  finally
    fLock.Lock;
    dec(job.Pins);
    fLock.UnLock;
  end;
end;

function TGraphRunHost.Events(aRun: Int64; aAfter: integer): variant;
var
  job: TGraphJob;
  rec: TOrmGraphRun;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if job <> nil then
    begin
      job.Lock.Lock;
      try
        if aAfter < 0 then
          aAfter := 0;
        // the events of the previous executions are not kept
        if aAfter < job.First then
        begin
          TDocVariantData(result).AddItem(_ObjFast([
            'kind', 'lost',
            'seq', job.First]));
          aAfter := job.First;
        end;
        for i := aAfter - job.First to job.Count - 1 do
          TDocVariantData(result).AddItem(job.Events[i]);
      finally
        job.Lock.UnLock;
      end;
      exit;
    end;
  finally
    fLock.UnLock;
  end;
  // not in memory any more: its state is to be read with Run()
  rec := TOrmGraphRun.Create;
  try
    if fDatabase.Graphs.LoadRun(aRun, rec) and
       (aAfter < rec.Seq) then
      TDocVariantData(result).AddItem(_ObjFast([
        'kind', 'lost',
        'seq', rec.Seq]));
  finally
    rec.Free;
  end;
end;

function RunToVariant(aRun: TOrmGraphRun): variant;
begin
  result := _ObjFast([
    'id', aRun.IDValue,
    'graph', aRun.Graph,
    'state', ToText(aRun.State),
    'error', aRun.Error,
    'usd', aRun.Usd,
    'input', aRun.Input,
    'startedAt', aRun.StartedAt,
    'endedAt', aRun.EndedAt,
    'origin', aRun.Origin,
    'author', aRun.Author]);
end;

function TGraphRunHost.Run(aRun: Int64): variant;
var
  rec: TOrmGraphRun;
  nodes: PDocVariantData;
  list, item: variant;
  job: TGraphJob;
  i: PtrInt;
begin
  SetVariantNull(result);
  // what its last nodes did may not be stored yet
  fLock.Lock;
  try
    job := TGraphJob(FindJob(aRun));
    if (job <> nil) and
       job.Unstored and
       not job.Finished then
      inc(job.Pins)
    else
      job := nil;
  finally
    fLock.UnLock;
  end;
  if job <> nil then
    try
      job.Persist;
    finally
      fLock.Lock;
      dec(job.Pins);
      fLock.UnLock;
    end;
  rec := TOrmGraphRun.Create;
  try
    if not fDatabase.Graphs.LoadRun(aRun, rec) then
      exit;
    result := RunToVariant(rec);
    TDocVariantData(result).AddValue('execution', rec.Execution);
    if rec.AgentScope <> '' then
      TDocVariantData(result).AddValue('agentVersions', rec.AgentVersions);
    // Events() of this run are numbered up to this one
    TDocVariantData(result).AddValue('seq', rec.Seq);
    TDocVariantData(result).AddValue('definition',
      _Json(rec.Definition, JSON_FAST_FLOAT));
    TDocVariantData(list).InitFast(dvArray);
    nodes := _Safe(rec.Nodes);
    for i := 0 to nodes^.Count - 1 do
    begin
      item := DetachedCopy(nodes^.Values[i]);
      // its process ended before this node
      if (rec.State <> grRunning) and
         (_Safe(item)^.U['state'] = 'running') then
      begin
        _Safe(item)^.U['state'] := 'failed';
        _Safe(item)^.U['error'] := 'interrupted';
      end;
      TDocVariantData(list).AddItem(item);
      VarClear(item);
    end;
    TDocVariantData(result).AddValue('nodes', list);
    // what waits for an answer, if the run is executed by this process
    VarClear(list);
    TDocVariantData(list).InitFast(dvArray);
    fLock.Lock;
    try
      job := TGraphJob(FindJob(aRun));
      if job <> nil then
      begin
        job.Lock.Lock;
        try
          for i := 0 to high(job.Asks) do
            if not job.Asks[i].Decided then
              TDocVariantData(list).AddItem(_ObjFast([
                'id', job.Asks[i].Node,
                'message', job.Asks[i].Message]));
        finally
          job.Lock.UnLock;
        end;
      end;
    finally
      fLock.UnLock;
    end;
    TDocVariantData(result).AddValue('approvals', list);
  finally
    rec.Free;
  end;
end;

// aRuns is freed here
function RunsToVariant(var aRuns: TOrmGraphRunObjArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  try
    for i := 0 to high(aRuns) do
      TDocVariantData(result).AddItem(RunToVariant(aRuns[i]));
  finally
    ObjArrayClear(aRuns);
  end;
end;

function TGraphRunHost.Runs(const aName: RawUtf8; aLimit: integer): variant;
var
  runs: TOrmGraphRunObjArray;
begin
  runs := fDatabase.Graphs.Runs(aName, aLimit);
  result := RunsToVariant(runs);
end;

function TGraphRunHost.RunsFor(const aUser: RawUtf8;
  aLimit: integer; const aGraph: RawUtf8; aAdmin: boolean): variant;
var
  runs: TOrmGraphRunObjArray;
begin
  runs := fDatabase.Graphs.RunsFor(aUser, aLimit, aGraph, aAdmin);
  result := RunsToVariant(runs);
end;

end.
