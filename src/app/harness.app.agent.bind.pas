/// bind a graph to published agent revisions before it starts
unit harness.app.agent.bind;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.text,
  mormot.core.unicode,
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.store,
  harness.dom.agent.version,
  harness.app.agent.version,
  harness.app.swarm,
  harness.app.nodes.swarm,
  harness.app.nodes.agent,
  harness.app.flow;

/// a private catalogue follows neither a shared graph nor a new owner of
// the same graph name. The scope of a run is fixed at its first execution.
procedure BindAgents(aWriter: TAgentWriter; aSwarms: TSwarmWriter;
  aGraph: TGraphDef;
  const aAccess: TGraphAccess; const aUser: RawUtf8;
  aAllowed, aRecover: boolean; aRun: TOrmGraphRun);

implementation

procedure BindAgents(aWriter: TAgentWriter; aSwarms: TSwarmWriter;
  aGraph: TGraphDef;
  const aAccess: TGraphAccess; const aUser: RawUtf8;
  aAllowed, aRecover: boolean; aRun: TOrmGraphRun);
var
  i, j, count: PtrInt;
  version: integer;
  name, scope, key, why, entry: RawUtf8;
  swarm: boolean;
  history, previous, cache: PDocVariantData;
  rows, resolved, row, binding: variant;

  // Journal only the entry and immutable member pins. Provider settings and
  // prompts stay in the private catalogue throughout the run.
  procedure BindEntry(const aDefinition: variant);
  var
    entries, members, member: PDocVariantData;
    pins: variant;
    k: PtrInt;
  begin
    entries := _Safe(aDefinition)^.A['entryPoints'];
    if entries^.Count = 0 then
      EGraph.RaiseU('The swarm has no entry point');
    if entry = '' then
      entry := ValueText(entries^.Values[0]);
    k := entries^.Count - 1;
    while (k >= 0) and not IdemPropNameU(entry, ValueText(entries^.Values[k])) do
      dec(k);
    if k < 0 then
      EGraph.RaiseU('The swarm does not allow this entry point');
    entry := ValueText(entries^.Values[k]);
    members := _Safe(aDefinition)^.A['members'];
    TDocVariant.NewFast(pins, dvArray);
    for k := 0 to members^.Count - 1 do
    begin
      member := _Safe(members^.Values[k]);
      _Safe(pins)^.AddItem(_ObjFast(['agent', member^.U['agent'],
        'version', member^.I['version']]));
    end;
    _Safe(binding)^.AddValue('kind', 'swarm');
    _Safe(binding)^.AddValue('entryPoint', entry);
    _Safe(binding)^.AddValue('members', pins);
  end;

begin
  scope := AgentRunScope(aUser);
  if (aRun.AgentScope <> '') and
     (not aAllowed or (scope <> aRun.AgentScope)) then
    EGraph.RaiseU('This run belongs to another catalogue');
  rows := _ObjFast([]);
  cache := _Safe(rows);
  row := aRun.AgentVersions;
  history := _Safe(row);
  count := history^.Count;
  for i := 0 to high(aGraph.Nodes) do
    with aGraph.Nodes[i] do
    begin
      swarm := IdemPropNameU(Kind, 'swarm');
      if swarm then
        why := SwarmRefOf(Params, name, version, entry)
      else if IdemPropNameU(Kind, 'agent') then
        why := AgentRefOf(Params, name, version)
      else
        continue;
      if why <> '' then
        EGraph.RaiseUtf8('Node [%] %', [Id, why]);
      if name = '' then
        continue;
      if not aAllowed or aAccess.Shared or
         (AgentRunScope(aAccess.Owner) <> scope) then
        EGraph.RaiseU('A catalogue agent requires its owner''s private graph');
      if (aRun.IDValue <> 0) and (aRun.AgentScope = '') then
        EGraph.RaiseU('Start a new run to use a private agent');
      // Repeated references see the same publication even during an edit.
      key := Fingerprint([Kind, AgentKey(aUser, name), Int32ToUtf8(version)]);
      if not DocGet(rows, key, resolved) then
      begin
        if swarm then
          resolved := aSwarms.Resolve(aUser, name, version)
        else
          resolved := aWriter.Resolve(aUser, name, version);
        cache^.AddValue(key, resolved);
      end;
      version := _Safe(resolved)^.I['version'];
      if (version <= 0) or not DocGet(resolved, 'definition', AgentDefinition) then
        EGraph.RaiseUtf8('No published % definition', [Kind]);
      binding := _ObjFast(['execution', aRun.Execution + 1,
        'node', Id, 'name', name, 'version', version]);
      if swarm then
        BindEntry(AgentDefinition);
      AgentStamp := Fingerprint([scope, name, Int32ToUtf8(version),
        VariantSaveJson(AgentDefinition)]);
      if aRecover then
      begin
        // Never repeat paid work automatically with a different publication.
        j := count - 1;
        while j >= 0 do
        begin
          previous := _Safe(history^.Values[j]);
          if (previous^.I['execution'] = aRun.Execution) and
             (previous^.U['node'] = Id) then
            break;
          dec(j);
        end;
        if (j < 0) or (previous^.I['version'] <> version) or
           (previous^.U['name'] <> name) or
           ((previous^.U['kind'] = 'swarm') <> swarm) or
           (swarm and ((previous^.U['entryPoint'] <> entry) or
             (VariantSaveJson(previous^.Value['members']) <>
              VariantSaveJson(_Safe(binding)^.Value['members'])))) then
          EGraph.RaiseU('The agent changed since this run was interrupted');
      end;
      aRun.AgentScope := scope;
      if not history^.IsArray then
      begin
        TDocVariant.NewFast(row, dvArray);
        history := _Safe(row);
      end;
      history^.AddItem(binding);
    end;
  if aRun.AgentScope <> '' then
    aRun.AgentVersions := row;
end;

end.
