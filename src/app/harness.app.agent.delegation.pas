/// who the members of a swarm delegate to during one run
// - part of the mormot2-graphs project
unit harness.app.agent.delegation;

{
  *****************************************************************************

    A swarm is some agents and the flows between them: who may delegate to
    whom. It is not a tree, so that no agent owns another one: AttachSwarm
    gives the first agent of a run what answers, at each delegation, whether
    it is allowed and by which new agent it is done.

    What a run holds is its own: how many delegations it made, and who works
    now. Two runs share nothing, and a member has no memory of a previous
    delegation.

    - a member only names the ones a flow leads to from itself, and this is
      checked at each call whatever its model was shown
    - who waits for an answer is never asked for another one: no loop
    - maxDepth counts the delegations in a row, maxCalls the ones of the run,
      refused ones included
    - a member writes only if its definition, and everyone above it, does
    - a member which works is not asked by someone else meanwhile

    The cost, the time and the cancellation of a run are the ones of its
    sessions: see TAgentRunner.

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
  harness.app.tools,
  harness.app.session;

type
  /// makes the agent of a member of a swarm, for one delegation
  // - aName is the one of the definition of the swarm
  // - the result is a new instance each time, which is freed once it answered
  // - it writes only if aCanWrite, whatever its own definition says
  // - it is given no sub-agent: who it delegates to is set on return
  TBuildSwarmAgent = function(const aName: RawUtf8;
    aCanWrite: boolean): TAgent of object;

/// let the first agent of a run delegate as its swarm says
// - aDefinition is the resolved one: each of its members has the "definition"
// of its agent, which is read for its description and its right to write
// - aRoot is the member it is named after, one of the entryPoints, and
// aRootCanWrite what it may itself: nobody below writes if it does not
// - to be called once on an agent, before TAgentRunner.Run: aBuild is then
// called from the thread of the run, each time a delegation is allowed
// - raise EAgent for a definition which can not be followed
procedure AttachSwarm(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; aBuild: TBuildSwarmAgent);


implementation

const
  SWARM_DEPTH_DEFAULT = 4;
  SWARM_DEPTH_MAX = 16;
  SWARM_CALLS_DEFAULT = 16;
  SWARM_CALLS_MAX = 256;
  SWARM_MODE = 'delegate';

type
  /// one member, and the ones a flow leads to from it
  TSwarmMember = record
    Name, Description: RawUtf8;
    MayWrite: boolean;
    Flows: TIntegerDynArray;
  end;

  /// one agent which works now: the first one, or the one of a delegation
  TSwarmWork = record
    /// never used twice in a run
    Id: integer;
    /// the Id of who waits for its answer - 0 for the first agent
    Parent: integer;
    Member: integer;
    /// how many delegations led to it
    Depth: integer;
    CanWrite: boolean;
    /// nil while it is being made
    Agent: TAgent;
  end;

  /// what one run knows of its swarm
  TSwarmRun = class(TInterfacedObject, IAgentDelegation)
  protected
    fSafe: TLightLock;
    fMember: array of TSwarmMember;
    fWork: array of TSwarmWork;
    // not owned: it owns this instance
    fRoot: TAgent;
    fRootMember: integer;
    fRootCanWrite, fRunning: boolean;
    fMaxDepth, fMaxCalls, fCalls, fLastId: integer;
    fBuild: TBuildSwarmAgent;
    procedure Read(const aDefinition: variant);
    function MemberOf(const aName: RawUtf8): integer;
    // the ones below are called within fSafe
    function WorkOf(aAgent: TAgent): integer;
    function WorkById(aId: integer): integer;
    function Works(aMember: integer): boolean;
    function Waits(aWork, aMember: integer): boolean;
    procedure Drop(aWork: integer);
    function Reserve(aFrom: TAgent; const aTo: RawUtf8; out aName: RawUtf8;
      out aCanWrite: boolean): integer;
  public
    constructor Create(aRoot: TAgent; const aDefinition: variant;
      aRootCanWrite: boolean; aBuild: TBuildSwarmAgent); reintroduce;
    // IAgentDelegation methods
    procedure Start(aRoot: TAgent);
    procedure Stop(aRoot: TAgent);
    procedure Targets(aFrom: TAgent;
      out aNames, aDescriptions: TRawUtf8DynArray);
    function Enter(aFrom: TAgent; const aTo: RawUtf8): TAgent;
    procedure Leave(aAgent: TAgent);
  end;


/// a member of an object which is itself an object or an array
function Part(aDoc: PDocVariantData; const aName: RawUtf8;
  out aPart: PDocVariantData): boolean;
var
  i: PtrInt;
begin
  result := false;
  aPart := nil;
  i := aDoc^.GetValueIndex(aName);
  if i < 0 then
    exit;
  aPart := _Safe(aDoc^.Values[i]);
  result := aPart^.IsObject or
            aPart^.IsArray;
end;

/// a member of an object which is a text - '' for anything else
function TextOf(aDoc: PDocVariantData; const aName: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  i := aDoc^.GetValueIndex(aName);
  if (i >= 0) and
     (TVarData(aDoc^.Values[i]).VType = varString) then
    VariantToUtf8(aDoc^.Values[i], result);
end;

/// a member of an object which is true - false for anything else
function IsTrue(aDoc: PDocVariantData; const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  i := aDoc^.GetValueIndex(aName);
  result := (i >= 0) and
            (TVarData(aDoc^.Values[i]).VType = varBoolean) and
            TVarData(aDoc^.Values[i]).VBoolean;
end;

/// a limit of a swarm, which has a default value and an end
function LimitOf(aDoc: PDocVariantData; const aName: RawUtf8;
  aDefault, aMax: integer): integer;
var
  i: PtrInt;
begin
  result := aDefault;
  i := aDoc^.GetValueIndex(aName);
  if i < 0 then
    exit;
  if not (TVarData(aDoc^.Values[i]).VType in
           [varSmallint, varInteger, varShortInt, varByte, varWord,
            varLongWord, varInt64]) or
     not VariantToInteger(aDoc^.Values[i], result) or
     (result < 1) or
     (result > aMax) then
    EAgent.RaiseUtf8('The % of a swarm is a number from 1 to %',
      [aName, aMax]);
end;


{ TSwarmRun }

constructor TSwarmRun.Create(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; aBuild: TBuildSwarmAgent);
begin
  inherited Create;
  fRoot := aRoot;
  fRootCanWrite := aRootCanWrite;
  fBuild := aBuild;
  Read(aDefinition);
end;

procedure TSwarmRun.Read(const aDefinition: variant);
var
  doc, list, one, def: PDocVariantData;
  i, j, n, f, t: PtrInt;
  name: RawUtf8;
  entry, known: boolean;
begin
  doc := _Safe(aDefinition);
  if not doc^.IsObject then
    EAgent.RaiseU('The definition of a swarm is an object');
  fMaxDepth := LimitOf(doc, 'maxDepth', SWARM_DEPTH_DEFAULT, SWARM_DEPTH_MAX);
  fMaxCalls := LimitOf(doc, 'maxCalls', SWARM_CALLS_DEFAULT, SWARM_CALLS_MAX);
  // its members, as they were resolved for this run
  if not Part(doc, 'members', list) or
     not list^.IsArray or
     (list^.Count = 0) then
    EAgent.RaiseU('A swarm has members');
  SetLength(fMember, list^.Count);
  for i := 0 to list^.Count - 1 do
  begin
    one := _Safe(list^.Values[i]);
    name := TextOf(one, 'agent');
    if name = '' then
      EAgent.RaiseUtf8('The member #% of the swarm names no agent', [i + 1]);
    if MemberOf(name) >= 0 then
      EAgent.RaiseUtf8('The swarm has the member [%] twice', [name]);
    if not Part(one, 'definition', def) or
       not def^.IsObject then
      EAgent.RaiseUtf8('The member [%] of the swarm was not resolved: it ' +
        'has no definition', [name]);
    fMember[i].Name := name;
    fMember[i].Description := TextOf(def, 'description');
    fMember[i].MayWrite := IsTrue(def, 'write');
  end;
  // who may delegate to whom: nothing else is a flow yet
  i := doc^.GetValueIndex('communicationFlows');
  if i >= 0 then
  begin
    list := _Safe(doc^.Values[i]);
    if not list^.IsArray then
      EAgent.RaiseU('The flows of a swarm are an array');
    for i := 0 to list^.Count - 1 do
    begin
      one := _Safe(list^.Values[i]);
      if not one^.IsObject then
        EAgent.RaiseUtf8('The flow #% of the swarm is not an object', [i + 1]);
      if TextOf(one, 'mode') <> SWARM_MODE then
        EAgent.RaiseUtf8('The flow #% of the swarm is not a delegation',
          [i + 1]);
      f := MemberOf(TextOf(one, 'from'));
      t := MemberOf(TextOf(one, 'to'));
      if (f < 0) or
         (t < 0) then
        EAgent.RaiseUtf8('The flow #% of the swarm is not between two of ' +
          'its members', [i + 1]);
      known := false;
      n := length(fMember[f].Flows);
      for j := 0 to n - 1 do
        if fMember[f].Flows[j] = t then
          known := true;
      if known then
        continue;
      SetLength(fMember[f].Flows, n + 1);
      fMember[f].Flows[n] := t;
    end;
  end;
  // the first agent is a member which may be the first
  fRootMember := MemberOf(fRoot.Name);
  if fRootMember < 0 then
    EAgent.RaiseUtf8('Agent [%] is not a member of the swarm', [fRoot.Name]);
  entry := false;
  if Part(doc, 'entryPoints', list) and
     list^.IsArray then
    for i := 0 to list^.Count - 1 do
      if (TVarData(list^.Values[i]).VType = varString) and
         IdemPropNameU(VariantToUtf8(list^.Values[i]), fRoot.Name) then
        entry := true;
  if not entry then
    EAgent.RaiseUtf8('Agent [%] is not an entry point of the swarm',
      [fRoot.Name]);
end;

function TSwarmRun.MemberOf(const aName: RawUtf8): integer;
begin
  // the names of the catalogue of agents do not tell their case apart
  if aName <> '' then
    for result := 0 to high(fMember) do
      if IdemPropNameU(fMember[result].Name, aName) then
        exit;
  result := -1;
end;

function TSwarmRun.WorkOf(aAgent: TAgent): integer;
begin
  if aAgent <> nil then
    for result := 0 to high(fWork) do
      if fWork[result].Agent = aAgent then
        exit;
  result := -1;
end;

function TSwarmRun.WorkById(aId: integer): integer;
begin
  for result := 0 to high(fWork) do
    if fWork[result].Id = aId then
      exit;
  result := -1;
end;

function TSwarmRun.Works(aMember: integer): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 0 to high(fWork) do
    if fWork[i].Member = aMember then
      exit;
  result := false;
end;

function TSwarmRun.Waits(aWork, aMember: integer): boolean;
begin
  // aWork itself, then everyone who waits for its answer
  result := true;
  while aWork >= 0 do
  begin
    if fWork[aWork].Member = aMember then
      exit;
    if fWork[aWork].Parent = 0 then
      break;
    aWork := WorkById(fWork[aWork].Parent);
  end;
  result := false;
end;

procedure TSwarmRun.Drop(aWork: integer);
var
  i: PtrInt;
begin
  for i := aWork to high(fWork) - 1 do
    fWork[i] := fWork[i + 1];
  SetLength(fWork, length(fWork) - 1);
end;

procedure TSwarmRun.Start(aRoot: TAgent);
var
  why: RawUtf8;
begin
  why := '';
  fSafe.Lock;
  try
    if aRoot <> fRoot then
      why := 'is not the first agent of its swarm'
    else if fRunning then
      why := 'is running already: a swarm has one run at a time'
    else
    begin
      // what is counted is the one of this run
      fRunning := true;
      fCalls := 0;
      inc(fLastId);
      SetLength(fWork, 1);
      fWork[0].Id := fLastId;
      fWork[0].Parent := 0;
      fWork[0].Member := fRootMember;
      fWork[0].Depth := 0;
      fWork[0].CanWrite := fRootCanWrite;
      fWork[0].Agent := fRoot;
    end;
  finally
    fSafe.UnLock;
  end;
  if why <> '' then
    EAgent.RaiseUtf8('Agent [%] %', [aRoot.Name, why]);
end;

procedure TSwarmRun.Stop(aRoot: TAgent);
var
  w: integer;
begin
  fSafe.Lock;
  try
    if aRoot <> fRoot then
      exit;
    // nobody works below any more: each one left with its answer
    w := WorkOf(fRoot);
    if w >= 0 then
      Drop(w);
    fRunning := false;
  finally
    fSafe.UnLock;
  end;
end;

procedure TSwarmRun.Targets(aFrom: TAgent;
  out aNames, aDescriptions: TRawUtf8DynArray);
var
  w, member, depth, t: integer;
  i, n: PtrInt;
begin
  aNames := nil;
  aDescriptions := nil;
  fSafe.Lock;
  try
    w := WorkOf(aFrom);
    if w >= 0 then
    begin
      member := fWork[w].Member;
      depth := fWork[w].Depth;
    end
    else if aFrom = fRoot then
    begin
      // before its run: what it will be shown first
      member := fRootMember;
      depth := 0;
    end
    else
      exit;
    // Requests with a delegate call in their history still need its tool
    // declaration. Reserve enforces the call limit even on the last turn.
    if depth >= fMaxDepth then
      exit;
    n := 0;
    SetLength(aNames, length(fMember[member].Flows));
    SetLength(aDescriptions, length(aNames));
    for i := 0 to high(fMember[member].Flows) do
    begin
      t := fMember[member].Flows[i];
      if (t = member) or
         Works(t) then
        continue;
      aNames[n] := fMember[t].Name;
      aDescriptions[n] := fMember[t].Description;
      inc(n);
    end;
    SetLength(aNames, n);
    SetLength(aDescriptions, n);
  finally
    fSafe.UnLock;
  end;
end;

function TSwarmRun.Reserve(aFrom: TAgent; const aTo: RawUtf8;
  out aName: RawUtf8; out aCanWrite: boolean): integer;
var
  w, t, n: integer;
  i: PtrInt;
  flow: boolean;
begin
  if not fRunning then
    EAgentTool.RaiseU('nobody is delegated to out of a run');
  w := WorkOf(aFrom);
  if w < 0 then
    EAgentTool.RaiseU('this agent delegates to nobody');
  // what is refused below was asked too, and is counted
  if fCalls >= fMaxCalls then
    EAgentTool.RaiseUtf8('no delegation is left: this run had its % ones',
      [fMaxCalls]);
  inc(fCalls);
  // a member which is not a neighbour is told as one which does not exist
  t := MemberOf(aTo);
  flow := false;
  if t >= 0 then
    for i := 0 to high(fMember[fWork[w].Member].Flows) do
      if fMember[fWork[w].Member].Flows[i] = t then
        flow := true;
  if not flow then
    EAgentTool.RaiseU('this agent can not be delegated to from here');
  if fWork[w].Depth >= fMaxDepth then
    EAgentTool.RaiseUtf8('no more than % delegations in a row: do it ' +
      'yourself', [fMaxDepth]);
  if Waits(w, t) then
    EAgentTool.RaiseUtf8('agent "%" waits for this answer: it can not be ' +
      'asked for another one', [fMember[t].Name]);
  if Works(t) then
    EAgentTool.RaiseUtf8('agent "%" works for someone else now',
      [fMember[t].Name]);
  aName := fMember[t].Name;
  // the right to write is never wider than the one of who asks
  aCanWrite := fWork[w].CanWrite and
               fMember[t].MayWrite;
  inc(fLastId);
  result := fLastId;
  n := length(fWork);
  SetLength(fWork, n + 1);
  fWork[n].Id := result;
  fWork[n].Parent := fWork[w].Id;
  fWork[n].Member := t;
  fWork[n].Depth := fWork[w].Depth + 1;
  fWork[n].CanWrite := aCanWrite;
  fWork[n].Agent := nil;
end;

function TSwarmRun.Enter(aFrom: TAgent; const aTo: RawUtf8): TAgent;
var
  id, w: integer;
  name: RawUtf8;
  canWrite, ours, kept: boolean;
begin
  result := nil;
  fSafe.Lock;
  try
    id := Reserve(aFrom, aTo, name, canWrite);
  finally
    fSafe.UnLock;
  end;
  // its place is kept meanwhile: making an agent may take some time
  try
    result := fBuild(name, canWrite);
  except
    // never the text of the exception: it may quote what is secret
    result := nil;
  end;
  ours := false;
  kept := false;
  fSafe.Lock;
  try
    w := WorkById(id);
    // one which works already would be freed twice, and heard twice
    ours := (result <> nil) and
            (result <> fRoot) and
            (WorkOf(result) < 0);
    if w >= 0 then
      if ours then
      begin
        fWork[w].Agent := result;
        kept := true;
      end
      else
        Drop(w);
  finally
    fSafe.UnLock;
  end;
  if kept then
  begin
    // it delegates in its turn as this run says, and as nothing else does
    result.Delegation := self;
    exit;
  end;
  if ours then
    result.Free;
  result := nil;
  EAgentTool.RaiseUtf8('agent "%" is not available', [name]);
end;

procedure TSwarmRun.Leave(aAgent: TAgent);
var
  w: integer;
begin
  fSafe.Lock;
  try
    w := WorkOf(aAgent);
    if (w >= 0) and
       (aAgent = fRoot) then
      w := -1; // the first agent is the one of its caller
    if w >= 0 then
      Drop(w);
  finally
    fSafe.UnLock;
  end;
  // only what Enter gave is freed
  if w >= 0 then
    aAgent.Free;
end;


procedure AttachSwarm(aRoot: TAgent; const aDefinition: variant;
  aRootCanWrite: boolean; aBuild: TBuildSwarmAgent);
begin
  if aRoot = nil then
    EAgent.RaiseU('A swarm needs its first agent');
  if not Assigned(aBuild) then
    EAgent.RaiseUtf8('The swarm of agent [%] has no way to make its members',
      [aRoot.Name]);
  if aRoot.Delegation <> nil then
    EAgent.RaiseUtf8('Agent [%] has a swarm already', [aRoot.Name]);
  // nothing is attached of a definition which is refused
  aRoot.Delegation := TSwarmRun.Create(aRoot, aDefinition, aRootCanWrite,
    aBuild);
end;

end.
