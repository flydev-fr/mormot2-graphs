/// a case to improve an agent, from what a stored run kept of one node
// - part of the mormot2-graphs project
unit harness.app.graph.capture;

{
  *****************************************************************************

    - CaptureAgentCase: the prompt an agent node gave to its model in a run
      which completed, the version of the agent it ran as, and its settings

    A case is replayed later against a model of this computer, with a text
    and nothing else. So a node is only captured when its answer was surely
    the one of this prompt and of this version, and when the agent had nothing
    but its system prompt: anything else is refused, and nothing is guessed.

    A run keeps no prompt. It is made again as the runner made it, from the
    graph this run executed and from the outputs of the nodes before this one.

    The run has to be the one of the catalogue of who asks: the run of another
    user is as one which is not there.

    The stored session confirms that the model answered once, without an
    intervening call to a file tool, and received the reconstructed prompt.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.dom.agent,
  harness.dom.agent.output,
  harness.dom.agent.definition,
  harness.dom.agent.version,
  harness.app.graph,
  harness.app.graph.mask,
  harness.app.graph.toolpolicy,
  harness.app.agent.version,
  harness.app.nodes.agent;

const
  /// the longest expected answer of a case, in bytes: as its prompt
  CASE_EXPECTED_MAX = AGENT_PROMPT_MAX;

/// what the node aNode of the run aRun was asked, as a case of aDomain
// - returns {"run","node","domain","holdout","agent","version","prompt",
// "definition","expected"}, with no "id": who stores it numbers it
// - "prompt" is what the model received, "agent" and "version" the version
// of the agent of the catalogue this execution was bound to, "definition"
// every setting of this version, as TAgentWriter.LoadAgent gives it
// - aExpected is the answer a user wants - '' for the one the run gave
// - aDomain is a name as the one of an agent: letters, digits and _ . -
// - aUser is the user who asks, as it was authenticated - '' in a program
// with no user
// - raise EGraph for a run which is not a completed one of the catalogue of
// this user, for a node which is not an agent of the catalogue that answered
// at its first attempt, for a version which was not approved and published,
// and for an agent which is more than a model of this computer with a system
// prompt: see the top of this unit
// - all of it is private to this user: the prompt has what the run was given
function CaptureAgentCase(const aGraphs: IGraphRepository;
  aWriter: TAgentWriter; const aUser: RawUtf8; aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean;
  const aSessions: ISessionRepository): variant;


implementation

const
  /// the only port a captured node receives something by: its task
  TASK_PORT = 'in';

/// what a node became in a run - nil if the run says nothing of it
function ResultOf(const aNodes: variant; const aId: RawUtf8): PDocVariantData;
var
  nodes: PDocVariantData;
  i: PtrInt;
begin
  result := nil;
  nodes := _Safe(aNodes);
  if not nodes^.IsObject then
    exit;
  i := nodes^.GetValueIndex(aId);
  if (i >= 0) and
     _Safe(nodes^.Values[i])^.IsObject then
    result := _Safe(nodes^.Values[i]);
end;

function Completed(aResult: PDocVariantData): boolean;
begin
  result := (aResult <> nil) and
            (aResult^.U['state'] = ToText(gnCompleted));
end;

/// the output of a node which completed
function OutputOf(aResult: PDocVariantData): variant;
begin
  if not DocGet(variant(aResult^), 'output', result) then
    SetVariantNull(result);
end;

/// the run of this user, if it may be captured
procedure LoadRun(const aGraphs: IGraphRepository; const aUser: RawUtf8;
  aRun: Int64; aRec: TOrmGraphRun);
begin
  // a run is bound to one catalogue at its first execution, and only its
  // owner starts it: one with no catalogue has no agent to capture, and the
  // same is said of all, so that nothing tells which runs another user has
  if (aRun <= 0) or
     not aGraphs.LoadRun(aRun, aRec) or
     (aRec.AgentScope <> AgentRunScope(aUser)) then
    EGraph.RaiseUtf8('Run % is unknown, or ran no agent of your catalogue',
      [aRun]);
  if aRec.Target <> '' then
    EGraph.RaiseUtf8('Run % was only executed up to a node', [aRun]);
  if aRec.State <> grCompleted then
    EGraph.RaiseUtf8('Run % is not captured: only a run which completed has ' +
      'an answer to compare with', [aRun]);
  // what an agent gave to a run is not what a user works on
  if aRec.Origin <> '' then
    EGraph.RaiseUtf8('Run % is not captured: an agent started it, and not ' +
      'a user', [aRun]);
  if aRec.Caller = gcToApprove then
    EGraph.RaiseUtf8('Run % is not captured: it was started by the failure ' +
      'of a graph which nobody approved', [aRun]);
end;

/// the node to capture in the graph a run executed, once nothing it says
// by itself is refused
function CapturedNode(aGraph: TGraphDef; aRec: TOrmGraphRun;
  const aNode: RawUtf8; out aRef: RawUtf8; out aPinned: integer): PtrInt;
var
  i, found: PtrInt;
  why: RawUtf8;
  policy: TAgentOutputPolicy;
  pins, pin, answer: variant;
  done: PDocVariantData;
begin
  result := -1;
  found := 0;
  for i := 0 to high(aGraph.Nodes) do
    if aGraph.Nodes[i].Id = aNode then
    begin
      result := i;
      inc(found);
    end;
  // what was asked is not repeated: it is a node of this graph or nothing
  if (aNode = '') or
     (found <> 1) then
    EGraph.RaiseUtf8('Run % has not one node of this name: the node of a ' +
      'graph it calls is not captured', [aRec.IDValue]);
  with aGraph.Nodes[result] do
  begin
    if not IdemPropNameU(Kind, 'agent') then
      EGraph.RaiseUtf8('Node [%] is not an agent', [Id]);
    why := AgentRefOf(Params, aRef, aPinned);
    if why <> '' then
      EGraph.RaiseUtf8('Node [%] %', [Id, why]);
    if aRef = '' then
      EGraph.RaiseUtf8('Node [%] says everything of its agent itself: only ' +
        'an agent of the catalogue has versions to improve', [Id]);
    // a value which is checked and repaired is more than an answer
    why := AgentContractOf(Params, policy);
    if (why <> '') or
       (policy.Schema <> '') or
       (policy.Rules <> '') then
      EGraph.RaiseUtf8('Node [%] asks for a structured answer, which a case ' +
        'does not have', [Id]);
    why := GraphToolPins(Params, pins);
    if (why <> '') or
       (_Safe(pins)^.Count <> 0) then
      EGraph.RaiseUtf8('Node [%] names graphs as tools: an agent with tools ' +
        'is not captured', [Id]);
    // its output has then to be what its model answered
    if DocGet(Settings, SETTING_PIN, pin) and
       not VarIsEmptyOrNull(pin) then
      EGraph.RaiseUtf8('Node [%] is pinned: its output is not an answer of ' +
        'its model', [Id]);
    if IdemPropNameU(NodeSetting(aGraph.Nodes[result], SETTING_DISABLED),
         'true') then
      EGraph.RaiseUtf8('Node [%] is disabled: it asked no model', [Id]);
    for i := 0 to high(aGraph.Links) do
      if (aGraph.Links[i].Target = Id) and
         (aGraph.Links[i].TargetPort <> TASK_PORT) then
        EGraph.RaiseUtf8('Node [%] receives files: an agent which works on ' +
          'files is not captured', [Id]);
    done := ResultOf(aRec.Nodes, Id);
    if not Completed(done) then
      EGraph.RaiseUtf8('Node [%] did not complete in run %',
        [Id, aRec.IDValue]);
    if done^.U['route'] <> '' then
      EGraph.RaiseUtf8('Node [%] failed in run %: its output is an error, ' +
        'and not an answer', [Id, aRec.IDValue]);
    // a second attempt is told why the first one failed, which nobody kept
    // as it was told
    if done^.B['resumed'] or (done^.I['attempt'] <> 1) then
      EGraph.RaiseUtf8('Node [%] has no fresh first attempt', [Id]);
    if not DocGet(OutputOf(done), 'answer', answer) or
       not VarIsStr(answer) then
      EGraph.RaiseUtf8('Node [%] gave no answer in run %', [Id, aRec.IDValue]);
  end;
end;

/// the version of its agent a node ran as at the last execution of a run
function BoundVersion(aRec: TOrmGraphRun; const aNode: TGraphNode;
  const aRef: RawUtf8; aPinned: integer): integer;
var
  history, bound: PDocVariantData;
  name: RawUtf8;
  i, found: PtrInt;
begin
  result := 0;
  found := 0;
  name := '';
  history := _Safe(aRec.AgentVersions);
  if history^.IsArray then
    for i := 0 to history^.Count - 1 do
    begin
      bound := _Safe(history^.Values[i]);
      // the stored answer is the one of the last execution
      if (bound^.I['execution'] <> aRec.Execution) or
         (bound^.U['node'] <> aNode.Id) then
        continue;
      // a team, or the graphs it was given as tools
      if bound^.U['kind'] <> '' then
        EGraph.RaiseUtf8('Node [%] ran with tools or as a team: it is not ' +
          'captured', [aNode.Id]);
      // a run which went on by itself is bound again, to the same version
      if found = 0 then
      begin
        name := bound^.U['name'];
        result := bound^.I['version'];
      end
      else if (bound^.U['name'] <> name) or
              (bound^.I['version'] <> result) then
        EGraph.RaiseUtf8('Run % does not say which version of its agent ' +
          'node [%] ran as: it kept several', [aRec.IDValue, aNode.Id]);
      inc(found);
    end;
  if (found = 0) or
     (result <= 0) then
    EGraph.RaiseUtf8('Run % does not say which version of its agent node ' +
      '[%] ran as', [aRec.IDValue, aNode.Id]);
  // what was bound is what the graph of this run names
  if (name <> aRef) or
     ((aPinned <> 0) and
      (aPinned <> result)) then
    EGraph.RaiseUtf8('Run % was not bound to the agent node [%] names: it ' +
      'is not captured', [aRec.IDValue, aNode.Id]);
end;

/// the settings of a version which was executed, if a case may have them
function PinnedDefinition(aWriter: TAgentWriter; const aUser, aRef: RawUtf8;
  aVersion: integer; const aNode: RawUtf8; out aName: RawUtf8): TAgentDefinition;
var
  row, stored: variant;
  problems: TRawUtf8DynArray;
begin
  // a version never changes, and only one which was published is executed:
  // read as who starts a run reads it, for the owner of this catalogue only
  row := aWriter.Resolve(aUser, aRef, aVersion);
  if not _Safe(row)^.IsObject or
     (_Safe(row)^.I['version'] <> aVersion) or
     not _Safe(row)^.B['approved'] or
     not DocGet(row, 'definition', stored) then
    EGraph.RaiseUtf8('Node [%] ran as a version of its agent which is not ' +
      'one a user approved and published', [aNode]);
  problems := AgentDefinitionFrom(stored, result);
  if problems <> nil then
    EGraph.RaiseUtf8('Node [%] ran as a version of its agent which can not ' +
      'be used: %', [aNode, RawUtf8ArrayToCsv(problems, '; ')]);
  aName := _Safe(row)^.U['name'];
  // a case is a text given to a model of this computer, and its answer:
  // what an agent has beside it would not be there when it is replayed
  if result.Provider <> AGENT_PROVIDER_LOCAL then
    EGraph.RaiseUtf8('The agent of node [%] does not run on a model of this ' +
      'computer: only such an agent is improved here', [aNode]);
  if not IsAgentModelFile(result.Model) or
     (result.ProviderUrl <> '') or
     (result.ProviderKey <> '') then
    EGraph.RaiseUtf8('The agent of node [%] names more than a model file of ' +
      'this computer', [aNode]);
  if result.Harness <> '' then
    EGraph.RaiseUtf8('The agent of node [%] has a harness: only one with a ' +
      'system prompt is improved here', [aNode]);
  if result.AllowSubAgents then
    EGraph.RaiseUtf8('The agent of node [%] may have sub-agents: it is not ' +
      'captured', [aNode]);
  if result.MayWrite then
    EGraph.RaiseUtf8('The agent of node [%] may write files: only one which ' +
      'answers with a text is improved here', [aNode]);
end;

/// what the templates of a node read, as the runner gave it to them
function ScopeOf(aGraph: TGraphDef; aRec: TOrmGraphRun; aIndex: PtrInt): variant;
var
  before: array of boolean;
  sorted: TIntegerDynArray;
  scope: PDocVariantData;
  source: PDocVariantData;
  list: variant;
  id: RawUtf8;
  i, l, n, s, v: PtrInt;
  changed, several, alive: boolean;
begin
  id := aGraph.Nodes[aIndex].Id;
  // the nodes it depends on had all ended when it started. Any other one
  // ended before or after: what it gave is not known to have been there
  SetLength(before, length(aGraph.Nodes));
  repeat
    changed := false;
    for l := 0 to high(aGraph.Links) do
    begin
      n := aGraph.IndexOf(aGraph.Links[l].Target);
      s := aGraph.IndexOf(aGraph.Links[l].Source);
      if (n < 0) or
         (s < 0) then
        EGraph.RaiseUtf8('Run % executed a graph with a link to no node',
          [aRec.IDValue]);
      if ((n = aIndex) or before[n]) and
         not before[s] then
      begin
        before[s] := true;
        changed := true;
      end;
    end;
  until not changed;
  if before[aIndex] then
    EGraph.RaiseUtf8('Run % executed a graph with a loop', [aRec.IDValue]);
  result := _ObjFast([]);
  scope := _Safe(result);
  // the same links give the same value, wherever they were drawn first
  sorted := nil;
  for l := 0 to high(aGraph.Links) do
    if aGraph.Links[l].Target = id then
    begin
      source := ResultOf(aRec.Nodes, aGraph.Links[l].Source);
      alive := Completed(source);
      if alive then
        if aGraph.Links[l].SourcePort = ERROR_PORT then
          alive := source^.U['route'] = ERROR_PORT
        else
          alive := (source^.U['route'] = '') or
                   (source^.U['route'] = aGraph.Links[l].SourcePort);
      if not alive then
        continue;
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
  // its task has one value, or the list of them when several links give one
  several := false;
  for n := 0 to high(sorted) do
  begin
    source := ResultOf(aRec.Nodes, aGraph.Links[sorted[n]].Source);
    v := scope^.GetValueIndex(TASK_PORT);
    if v < 0 then
      scope^.AddValue(TASK_PORT, OutputOf(source))
    else if several then
      TDocVariantData(scope^.Values[v]).AddItem(OutputOf(source))
    else
    begin
      several := true;
      TDocVariantData(list).InitFast(dvArray);
      TDocVariantData(list).AddItem(scope^.Values[v]);
      TDocVariantData(list).AddItem(OutputOf(source));
      scope^.Values[v] := list;
      VarClear(list);
    end;
  end;
  for i := 0 to high(aGraph.Nodes) do
    if before[i] then
    begin
      source := ResultOf(aRec.Nodes, aGraph.Nodes[i].Id);
      if not Completed(source) then
        continue;
      // how a node failed is what a server or a program said: it is never
      // kept in a case, which lasts longer than its run
      if source^.U['route'] = ERROR_PORT then
        EGraph.RaiseUtf8('Node [%] comes after the failure of node [%] in ' +
          'run %: what it was asked is not captured',
          [id, aGraph.Nodes[i].Id, aRec.IDValue]);
      scope^.AddValue('$' + aGraph.Nodes[i].Id, OutputOf(source));
    end;
  scope^.AddValue('$run', aRec.Input);
end;

/// a text which a case may keep
procedure CheckKept(const aText, aWhat, aNode: RawUtf8);
begin
  if TrimU(aText) = '' then
    EGraph.RaiseUtf8('Node [%] has no %', [aNode, aWhat]);
  if not IsValidUtf8(aText) then
    EGraph.RaiseUtf8('The % of node [%] is not a text in UTF-8',
      [aWhat, aNode]);
  if length(aText) > CASE_EXPECTED_MAX then
    EGraph.RaiseUtf8('The % of node [%] is longer than % bytes',
      [aWhat, aNode, CASE_EXPECTED_MAX]);
  // a case is kept long after its run, and nobody removes a secret from it
  if MaskText(aText) <> aText then
    EGraph.RaiseUtf8('The % of node [%] has what looks like a secret: it ' +
      'is not captured', [aWhat, aNode]);
end;

function CaptureAgentCase(const aGraphs: IGraphRepository;
  aWriter: TAgentWriter; const aUser: RawUtf8; aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean;
  const aSessions: ISessionRepository): variant;
var
  original: TOrmAgentSession;
  rec: TOrmGraphRun;
  graph: TGraphDef;
  def: TAgentDefinition;
  ref, name, prompt, expected: RawUtf8;
  pinned, version: integer;
  scope: variant;
  known: boolean;
  n: PtrInt;
begin
  if (aGraphs = nil) or
     (aWriter = nil) then
    EGraph.RaiseU('No case is captured here: the runs or the agents are ' +
      'not stored');
  if not IsAgentName(aDomain) then
    EGraph.RaiseUtf8('The domain of a case is a name of letters, digits, ' +
      'and _ . - only, from a letter or a digit, up to % characters',
      [AGENT_NAME_MAX]);
  rec := TOrmGraphRun.Create;
  graph := TGraphDef.Create;
  try
    LoadRun(aGraphs, aUser, aRun, rec);
    // the graph as this run executed it, and not as it is now
    graph.FromJson(rec.Definition);
    n := CapturedNode(graph, rec, aNode, ref, pinned);
    version := BoundVersion(rec, graph.Nodes[n], ref, pinned);
    def := PinnedDefinition(aWriter, aUser, ref, version, graph.Nodes[n].Id,
      name);
    scope := ScopeOf(graph, rec, n);
    known := true;
    try
      prompt := AgentPromptOf(graph.Nodes[n].Params, scope);
    except
      on EGraph do
        known := false;
    end;
    if not known then
      EGraph.RaiseUtf8('Node [%] reads in its prompt what is not the output ' +
        'of a node before it: what it was asked in run % is not known',
        [graph.Nodes[n].Id, aRun]);
    CheckKept(prompt, 'prompt', graph.Nodes[n].Id);
    // A read-only agent may still have asked a file tool. Only the single
    // answer whose request matches the run can be replayed as text.
    if aSessions = nil then
      EGraph.RaiseU('No stored agent sessions');
    original := aSessions.Load(
      ResultOf(rec.Nodes, graph.Nodes[n].Id)^.I['session']);
    try
      if (original = nil) or
         (original.Stop <> asCompleted) or
         (original.Turns <> 1) or
         (original.Model <> def.Model) or
         (original.Prompt <> prompt) or
         (original.Answer <> _Safe(OutputOf(ResultOf(rec.Nodes,
            graph.Nodes[n].Id)))^.U['answer']) then
        EGraph.RaiseUtf8('Node [%] has no matching single-turn text session',
          [graph.Nodes[n].Id]);
    finally
      original.Free;
    end;
    expected := aExpected;
    if TrimU(expected) = '' then
      // nothing better was said than what the run answered
      expected := _Safe(OutputOf(ResultOf(rec.Nodes, graph.Nodes[n].Id)))^.
        U['answer'];
    CheckKept(expected, 'expected answer', graph.Nodes[n].Id);
    result := _ObjFast([
      'run',        aRun,
      'node',       graph.Nodes[n].Id,
      'domain',     aDomain,
      'holdout',    aHoldout,
      'agent',      name,
      'version',    version,
      'prompt',     prompt,
      'definition', AgentDefinitionToVariant(def),
      'expected',   expected]);
  finally
    graph.Free;
    rec.Free;
  end;
end;

end.
