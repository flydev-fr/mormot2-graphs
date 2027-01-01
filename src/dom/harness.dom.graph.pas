/// graphs of nodes drawn by a user
// - part of the mormot2-graphs project
unit harness.dom.graph;

{
  *****************************************************************************

    - TGraphDef: nodes, and links between their ports, as stored in JSON
    - NodeSetting, and the settings of a node or of a whole graph
    - GraphOrder and ValidateGraph: what is wrong in a graph

    What a graph is made of has its own units, each over the previous ones:
    - harness.dom.graph.value: the values, and the templates which read them
    - harness.dom.graph.ports: outgoing requests, mails, secrets, credentials
    - harness.dom.graph.kinds: what a kind of node declares and executes
    and harness.dom.graph.store has the stored graphs and their runs.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.kinds;

type
  /// one node of a graph
  TGraphNode = record
    /// unique in the graph: letters, digits, '_' and '-'
    Id: RawUtf8;
    /// a TNodeKindInfo.Id
    Kind: RawUtf8;
    Title: RawUtf8;
    /// object with the parameters which are not at their default value
    Params: variant;
    /// bound by the launcher, never read from or written to graph JSON
    AgentDefinition: variant;
    /// Tools admitted at launch. Never read from, or written to, graph JSON.
    GraphToolBinding: variant;
    AgentStamp: RawUtf8;
    /// where an editor draws it: never read by the execution
    Layout: variant;
    /// how it is executed, whatever its kind: see the SETTING_ constants
    Settings: variant;
  end;
  TGraphNodeDynArray = array of TGraphNode;

  /// from an output port to an input port
  TGraphLink = record
    Source: RawUtf8;
    SourcePort: RawUtf8;
    Target: RawUtf8;
    TargetPort: RawUtf8;
  end;
  TGraphLinkDynArray = array of TGraphLink;

  /// a graph, as drawn
  TGraphDef = class(TSynPersistent)
  public
    Nodes: TGraphNodeDynArray;
    Links: TGraphLinkDynArray;
    /// what holds for the whole graph: see the GRAPH_ constants
    Settings: variant;
    /// raise EGraph if this is not the JSON of a graph
    // - only the structure is checked: see ValidateGraph()
    procedure FromJson(const aJson: RawUtf8);
    procedure FromVariant(const aValue: variant);
    function ToVariant: variant;
    function ToJson: RawUtf8;
    /// returns -1 if unknown
    function IndexOf(const aId: RawUtf8): PtrInt;
    function AddNode(const aId, aKind: RawUtf8;
      const aParams: RawUtf8 = ''): PtrInt;
    procedure AddLink(const aSource, aSourcePort, aTarget, aTargetPort: RawUtf8);
  end;

const
  /// TGraphDef.Settings: the graph to start when a run of this one fails
  // - it receives {"failed":{"graph":..,"run":..,"error":..}}
  GRAPH_ON_FAILURE = 'onFailure';
  /// TGraphDef.Settings: no new node starts once a run has cost this amount
  GRAPH_MAX_USD = 'maxUsd';
  /// TGraphNode.Settings: how many times a failed node is executed again
  SETTING_RETRIES = 'retries';
  /// TGraphNode.Settings: seconds before the first retry
  SETTING_RETRY_DELAY = 'retryDelay';
  /// TGraphNode.Settings: by how much the delay is multiplied at each retry
  SETTING_RETRY_BACKOFF = 'retryBackoff';
  /// TGraphNode.Settings: "stop" by default, or "continue" to follow the
  // error output instead of failing
  SETTING_ON_ERROR = 'onError';
  /// TGraphNode.Settings: "never" to execute the node at each execution of
  // its run, even if nothing changed
  SETTING_CACHE = 'cache';
  /// TGraphNode.Settings: its result is kept during a period of this many
  // seconds, counted from 1970 and not from its execution
  SETTING_CACHE_SECONDS = 'cacheSeconds';
  /// TGraphNode.Settings: true to give its first input as its output
  SETTING_DISABLED = 'disabled';
  /// TGraphNode.Settings: a value to be its output, instead of executing it
  SETTING_PIN = 'pin';
  /// TGraphNode.Settings: the output a pinned node follows - required when
  // its kind has several outputs
  SETTING_PIN_ROUTE = 'pinRoute';

/// a setting of a node as text - '' if not set
function NodeSetting(const aNode: TGraphNode; const aName: RawUtf8): RawUtf8;

/// what is wrong in a graph - returns nil if it can be executed
function ValidateGraph(aGraph: TGraphDef;
  aRegistry: TNodeRegistry): TRawUtf8DynArray;

/// indexes of the nodes so that each one is after the nodes it depends on
// - returns false if there is a loop
function GraphOrder(aGraph: TGraphDef; out aOrder: TIntegerDynArray): boolean;


implementation

{ TGraphDef }

procedure TGraphDef.FromJson(const aJson: RawUtf8);
var
  v: variant;
begin
  v := _Json(aJson, JSON_FAST_FLOAT);
  if not _Safe(v)^.IsObject then
    EGraph.RaiseU('A graph should be a JSON object');
  FromVariant(v);
end;

procedure TGraphDef.FromVariant(const aValue: variant);
var
  doc, list, item: PDocVariantData;
  i: PtrInt;
begin
  Nodes := nil;
  Links := nil;
  if not _SafeObject(aValue, doc) then
    EGraph.RaiseU('A graph should be a JSON object');
  if not DocGet(aValue, 'settings', Settings) or
     not _Safe(Settings)^.IsObject then
    Settings := _ObjFast([]);
  if doc^.GetAsArray('nodes', list) then
  begin
    SetLength(Nodes, list^.Count);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Node % should be a JSON object', [i + 1]);
      Nodes[i].Id := item^.U['id'];
      Nodes[i].Kind := item^.U['kind'];
      Nodes[i].Title := item^.U['title'];
      if not DocGet(list^.Values[i], 'params', Nodes[i].Params) or
         not _Safe(Nodes[i].Params)^.IsObject then
        Nodes[i].Params := _ObjFast([]);
      DocGet(list^.Values[i], 'layout', Nodes[i].Layout);
      if not DocGet(list^.Values[i], 'settings', Nodes[i].Settings) or
         not _Safe(Nodes[i].Settings)^.IsObject then
        Nodes[i].Settings := _ObjFast([]);
    end;
  end;
  if doc^.GetAsArray('links', list) then
  begin
    SetLength(Links, list^.Count);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Link % should be a JSON object', [i + 1]);
      Links[i].Source := item^.U['from'];
      Links[i].SourcePort := item^.U['fromPort'];
      Links[i].Target := item^.U['to'];
      Links[i].TargetPort := item^.U['toPort'];
    end;
  end;
end;

function TGraphDef.ToVariant: variant;
var
  n, l, item: variant;
  i: PtrInt;
begin
  TDocVariantData(n).InitFast(length(Nodes), dvArray);
  for i := 0 to high(Nodes) do
  begin
    item := _ObjFast([
      'id', Nodes[i].Id,
      'kind', Nodes[i].Kind]);
    if Nodes[i].Title <> '' then
      TDocVariantData(item).AddValueFromText('title', Nodes[i].Title);
    if _Safe(Nodes[i].Params)^.Count > 0 then
      TDocVariantData(item).AddValue('params', Nodes[i].Params);
    if not VarIsEmptyOrNull(Nodes[i].Layout) then
      TDocVariantData(item).AddValue('layout', Nodes[i].Layout);
    if _Safe(Nodes[i].Settings)^.Count > 0 then
      TDocVariantData(item).AddValue('settings', Nodes[i].Settings);
    TDocVariantData(n).AddItem(item);
    VarClear(item);
  end;
  TDocVariantData(l).InitFast(length(Links), dvArray);
  for i := 0 to high(Links) do
    TDocVariantData(l).AddItem(_ObjFast([
      'from', Links[i].Source,
      'fromPort', Links[i].SourcePort,
      'to', Links[i].Target,
      'toPort', Links[i].TargetPort]));
  result := _ObjFast([
    'nodes', n,
    'links', l]);
  if _Safe(Settings)^.Count > 0 then
    TDocVariantData(result).AddValue('settings', Settings);
end;

function TGraphDef.ToJson: RawUtf8;
begin
  result := VariantSaveJson(ToVariant);
end;

function TGraphDef.IndexOf(const aId: RawUtf8): PtrInt;
begin
  for result := 0 to high(Nodes) do
    if Nodes[result].Id = aId then
      exit;
  result := -1;
end;

function TGraphDef.AddNode(const aId, aKind, aParams: RawUtf8): PtrInt;
begin
  result := length(Nodes);
  SetLength(Nodes, result + 1);
  Nodes[result].Id := aId;
  Nodes[result].Kind := aKind;
  Nodes[result].Settings := _ObjFast([]);
  if aParams = '' then
    Nodes[result].Params := _ObjFast([])
  else
  begin
    Nodes[result].Params := _Json(aParams, JSON_FAST_FLOAT);
    if not _Safe(Nodes[result].Params)^.IsObject then
      EGraph.RaiseUtf8('Parameters of [%] should be a JSON object', [aId]);
  end;
end;

procedure TGraphDef.AddLink(const aSource, aSourcePort, aTarget,
  aTargetPort: RawUtf8);
var
  n: PtrInt;
begin
  n := length(Links);
  SetLength(Links, n + 1);
  Links[n].Source := aSource;
  Links[n].SourcePort := aSourcePort;
  Links[n].Target := aTarget;
  Links[n].TargetPort := aTargetPort;
end;

function GraphOrder(aGraph: TGraphDef; out aOrder: TIntegerDynArray): boolean;
var
  pending: TIntegerDynArray;
  i, s, t, n: PtrInt;
  found: boolean;
begin
  aOrder := nil;
  SetLength(pending, length(aGraph.Nodes));
  for i := 0 to high(aGraph.Links) do
  begin
    t := aGraph.IndexOf(aGraph.Links[i].Target);
    if (t >= 0) and
       (aGraph.IndexOf(aGraph.Links[i].Source) >= 0) then
      inc(pending[t]);
  end;
  n := 0;
  SetLength(aOrder, length(aGraph.Nodes));
  repeat
    found := false;
    for i := 0 to high(pending) do
      if pending[i] = 0 then
      begin
        pending[i] := -1;
        aOrder[n] := i;
        inc(n);
        found := true;
        for s := 0 to high(aGraph.Links) do
          if aGraph.Links[s].Source = aGraph.Nodes[i].Id then
          begin
            t := aGraph.IndexOf(aGraph.Links[s].Target);
            if (t >= 0) and
               (pending[t] > 0) then
              dec(pending[t]);
          end;
      end;
  until not found;
  result := n = length(aGraph.Nodes);
  if not result then
    aOrder := nil;
end;

function NodeSetting(const aNode: TGraphNode; const aName: RawUtf8): RawUtf8;
var
  v: variant;
begin
  if DocGet(aNode.Settings, aName, v) then
    result := ValueText(v)
  else
    result := '';
end;

function ValidId(const aId: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if aId = '' then
    exit;
  for i := 1 to length(aId) do
    if not (aId[i] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
      exit;
  result := true;
end;

function ValidateGraph(aGraph: TGraphDef;
  aRegistry: TNodeRegistry): TRawUtf8DynArray;
var
  infos: TNodeKindInfoDynArray;
  known: array of boolean;
  upstream: array of TIntegerDynArray;
  order: TIntegerDynArray;
  paths: TRawUtf8DynArray;
  kind: INodeKind;
  check: INodeCheck;
  name, head: RawUtf8;
  i, j, k, s, t, o, f: PtrInt;
  p: PUtf8Char;
  d: PDocVariantData;
  value: variant;

  procedure Error(const aFormat: RawUtf8; const aArgs: array of const);
  begin
    AddRawUtf8(result, FormatUtf8(aFormat, aArgs));
  end;

begin
  result := nil;
  if aGraph.Nodes = nil then
  begin
    Error('The graph has no node', []);
    exit;
  end;
  SetLength(infos, length(aGraph.Nodes));
  SetLength(known, length(aGraph.Nodes));
  for i := 0 to high(aGraph.Nodes) do
  begin
    name := aGraph.Nodes[i].Id;
    if not ValidId(name) then
      Error('Node % has an invalid identifier [%]', [i + 1, name])
    else if IdemPropNameU(name, 'run') then
      // {{$run}} is what the run received
      Error('A node can not be named [%]', [name])
    else
      // a template finds a node whatever its case
      for j := 0 to i - 1 do
        if IdemPropNameU(aGraph.Nodes[j].Id, name) then
        begin
          Error('Several nodes are named [%]', [name]);
          break;
        end;
    d := _Safe(aGraph.Nodes[i].Settings);
    for j := 0 to d^.Count - 1 do
      if FindPropName(['retries', 'retryDelay', 'retryBackoff', 'onError',
           'cache', 'cacheSeconds', 'disabled', 'pin', 'pinRoute'],
           d^.Names[j]) < 0 then
        Error('Node [%] has an unknown setting [%]', [name, d^.Names[j]]);
    head := NodeSetting(aGraph.Nodes[i], SETTING_ON_ERROR);
    if (head <> '') and
       (head <> 'stop') and
       (head <> 'continue') then
      Error('Node [%] has an unknown onError [%]', [name, head]);
    kind := aRegistry.Find(aGraph.Nodes[i].Kind);
    if kind = nil then
      Error('Node [%] has an unknown kind [%]', [name, aGraph.Nodes[i].Kind])
    else
    begin
      infos[i] := kind.Info;
      known[i] := true;
      // a pinned node follows one output, as it would if it was executed
      if DocGet(aGraph.Nodes[i].Settings, SETTING_PIN, value) and
         not VarIsEmptyOrNull(value) then
      begin
        head := NodeSetting(aGraph.Nodes[i], SETTING_PIN_ROUTE);
        if head = '' then
        begin
          if length(infos[i].Outputs) > 1 then
            Error('Node [%] is pinned, and should say which output it ' +
              'follows', [name]);
        end
        else if (head <> ERROR_PORT) and
                not HasPort(infos[i].Outputs, head) then
          Error('Node [%] is pinned to its unknown output [%]', [name, head]);
      end;
      VarClear(value);
    end;
  end;
  for i := 0 to high(aGraph.Links) do
    with aGraph.Links[i] do
    begin
      s := aGraph.IndexOf(Source);
      t := aGraph.IndexOf(Target);
      if s < 0 then
        Error('A link starts from the unknown node [%]', [Source])
      else if SourcePort = ERROR_PORT then
      begin
        if NodeSetting(aGraph.Nodes[s], SETTING_ON_ERROR) <> 'continue' then
          Error('Node [%] has an error link, but does not continue on error',
            [Source]);
      end
      else if known[s] and
              not HasPort(infos[s].Outputs, SourcePort) then
        Error('Node [%] has no output [%]', [Source, SourcePort]);
      if t < 0 then
        Error('A link ends at the unknown node [%]', [Target])
      else if known[t] and
              not HasPort(infos[t].Inputs, TargetPort) then
        Error('Node [%] has no input [%]', [Target, TargetPort]);
      if (s >= 0) and
         (s = t) then
        Error('Node [%] is linked to itself', [Source]);
    end;
  if result <> nil then
    exit;
  if not GraphOrder(aGraph, order) then
  begin
    Error('The graph has a loop', []);
    exit;
  end;
  // a template may only read the node inputs, or a node which is before it
  SetLength(upstream, length(aGraph.Nodes));
  for o := 0 to high(order) do
  begin
    i := order[o];
    for j := 0 to high(aGraph.Links) do
      if aGraph.Links[j].Target = aGraph.Nodes[i].Id then
      begin
        s := aGraph.IndexOf(aGraph.Links[j].Source);
        AddInteger(upstream[i], s, {nodup=}true);
        for k := 0 to high(upstream[s]) do
          AddInteger(upstream[i], upstream[s][k], {nodup=}true);
      end;
    d := _Safe(aGraph.Nodes[i].Params);
    for j := 0 to d^.Count - 1 do
    begin
      f := high(infos[i].Fields);
      while (f >= 0) and
            (infos[i].Fields[f].Name <> d^.Names[j]) do
        dec(f);
      if f < 0 then
      begin
        Error('Node [%] has an unknown parameter [%]',
          [aGraph.Nodes[i].Id, d^.Names[j]]);
        continue;
      end;
      if not VarIsStr(d^.Values[j]) or
         (infos[i].Fields[f].Kind in [nfRaw, nfSecret, nfCredential]) then
        continue;
      paths := TemplatePaths(ValueText(d^.Values[j]));
      for k := 0 to high(paths) do
      begin
        p := pointer(paths[k]);
        GetNextItem(p, '.', head);
        if head = '' then
          Error('Node [%] has an empty {{}} in [%]',
            [aGraph.Nodes[i].Id, d^.Names[j]])
        else if head[1] = '$' then
        begin
          name := copy(head, 2, maxInt);
          if name = 'run' then
            continue;
          s := aGraph.IndexOf(name);
          if s < 0 then
            Error('Node [%] reads the unknown node [%]',
              [aGraph.Nodes[i].Id, name])
          else if not IntegerScanExists(pointer(upstream[i]),
                    length(upstream[i]), s) then
            Error('Node [%] reads [%], which is not before it',
              [aGraph.Nodes[i].Id, name]);
        end
        else if not HasPort(infos[i].Inputs, head) then
          Error('Node [%] reads its unknown input [%]',
            [aGraph.Nodes[i].Id, head]);
      end;
    end;
    for f := 0 to high(infos[i].Fields) do
      if infos[i].Fields[f].Required then
      begin
        if DocGet(aGraph.Nodes[i].Params, infos[i].Fields[f].Name, value) then
          head := ValueText(value)
        else
          head := infos[i].Fields[f].Default;
        if TrimU(head) = '' then
          Error('Node [%] needs a value for [%]', [aGraph.Nodes[i].Id,
            infos[i].Fields[f].Caption]);
      end;
    kind := aRegistry.Find(aGraph.Nodes[i].Kind);
    if (kind <> nil) and
       (kind.QueryInterface(INodeCheck, check) = 0) then
    begin
      paths := check.Problems(aGraph.Nodes[i].Params);
      for k := 0 to high(paths) do
        Error('Node [%] %', [aGraph.Nodes[i].Id, paths[k]]);
    end;
  end;
end;

end.
