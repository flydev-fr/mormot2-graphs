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
  harness.app.nodes.agent,
  harness.app.flow;

/// a private catalogue follows neither a shared graph nor a new owner of
// the same graph name. The scope of a run is fixed at its first execution.
procedure BindAgents(aWriter: TAgentWriter; aGraph: TGraphDef;
  const aAccess: TGraphAccess; const aUser: RawUtf8;
  aAllowed, aRecover: boolean; aRun: TOrmGraphRun);

implementation

procedure BindAgents(aWriter: TAgentWriter; aGraph: TGraphDef;
  const aAccess: TGraphAccess; const aUser: RawUtf8;
  aAllowed, aRecover: boolean; aRun: TOrmGraphRun);
var
  i, j, count: PtrInt;
  version: integer;
  name, scope, key, why: RawUtf8;
  history, previous, cache: PDocVariantData;
  rows, resolved, row: variant;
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
      if not IdemPropNameU(Kind, 'agent') then
        continue;
      why := AgentRefOf(Params, name, version);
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
      key := Fingerprint([AgentKey(aUser, name), Int32ToUtf8(version)]);
      if not DocGet(rows, key, resolved) then
      begin
        resolved := aWriter.Resolve(aUser, name, version);
        cache^.AddValue(key, resolved);
      end;
      version := _Safe(resolved)^.I['version'];
      if (version <= 0) or not DocGet(resolved, 'definition', AgentDefinition) then
        EGraph.RaiseU('No published agent definition');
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
           (previous^.U['name'] <> name) then
          EGraph.RaiseU('The agent changed since this run was interrupted');
      end;
      aRun.AgentScope := scope;
      if not history^.IsArray then
      begin
        TDocVariant.NewFast(row, dvArray);
        history := _Safe(row);
      end;
      history^.AddItem(_ObjFast(['execution', aRun.Execution + 1,
        'node', Id, 'name', name, 'version', version]));
    end;
  if aRun.AgentScope <> '' then
    aRun.AgentVersions := row;
end;

end.
