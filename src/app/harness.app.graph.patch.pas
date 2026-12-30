/// changes a graph as a list of small operations says
// - part of the harness2-pascal project
unit harness.app.graph.patch;

{
  *****************************************************************************

    A model writes a few operations with less mistakes than a whole graph, and
    what it does not name stays as it is: a value which was hidden to it, the
    place of a node, a setting it does not know.

    An operation is an object with its "op", see PATCH_OPS. All of them are
    applied in their order, or none.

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
  harness.dom.graph.value;

type
  /// what an operation does
  TGraphPatchOp = (
    poAddNode,
    poRemoveNode,
    poSetParams,
    poSetSettings,
    poSetTitle,
    poRenameNode,
    poMoveNode,
    poConnect,
    poDisconnect,
    poSetGraphSettings);

const
  /// how each operation is written in its "op"
  PATCH_OPS: array[TGraphPatchOp] of RawUtf8 = (
    'add_node', 'remove_node', 'set_params', 'set_settings', 'set_title',
    'rename_node', 'move_node', 'connect', 'disconnect',
    'set_graph_settings');
  /// the members of each operation, beside its "op": the ones which may be
  // left out are after the bar
  PATCH_MEMBERS: array[TGraphPatchOp] of RawUtf8 = (
    'node|', 'id|', 'id,params|', 'id,settings|', 'id,title|',
    'id,to|', 'id,x,y|', 'from,to|fromPort,toPort',
    'from,to|fromPort,toPort', 'settings|');
  /// how many operations are applied at once
  PATCH_MAX = 200;

/// a graph once these operations are applied to it, in their order
// - aGraph is not changed - raise EGraph if one of them can not be applied:
// the message says which one and why
// - the result may not be a valid graph: see ValidateGraph
function PatchGraph(const aGraph, aOperations: variant): variant;


implementation

type
  TGraphPatch = class
  public
    Def: TGraphDef;
    procedure CheckMembers(aOp: TGraphPatchOp; aItem: PDocVariantData);
    function Node(const aId: RawUtf8): PtrInt;
    procedure AddNode(aNode: PDocVariantData);
    procedure RemoveNode(aIndex: PtrInt);
    procedure Rename(aIndex: PtrInt; const aTo: RawUtf8);
    procedure RenameIn(var aValue: variant; const aFrom, aTo: RawUtf8);
    procedure Move(aIndex: PtrInt; const aX, aY: variant);
    procedure Connect(aItem: PDocVariantData);
    procedure Disconnect(aItem: PDocVariantData);
    procedure Apply(aOp: TGraphPatchOp; aItem: PDocVariantData);
  end;

const
  ID_CHARS = ['a'..'z', 'A'..'Z', '0'..'9', '_', '-'];

/// write each member of aFrom into aTo: null removes it
procedure Merge(var aTo: variant; aFrom: PDocVariantData);
var
  target: PDocVariantData;
  i: PtrInt;
begin
  if not _SafeObject(aTo, target) then
  begin
    aTo := _ObjFast([]);
    target := _Safe(aTo);
  end;
  for i := 0 to aFrom^.Count - 1 do
    if VarIsEmptyOrNull(aFrom^.Values[i]) then
      target^.Delete(aFrom^.Names[i])
    else
      target^.AddOrUpdateValue(aFrom^.Names[i], aFrom^.Values[i]);
end;

/// a member which should be an object
function ObjectOf(aItem: PDocVariantData; const aName: RawUtf8): PDocVariantData;
var
  i: PtrInt;
begin
  result := nil;
  i := aItem^.GetValueIndex(aName);
  if (i < 0) or
     not _SafeObject(aItem^.Values[i], result) then
    EGraph.RaiseUtf8('"%" should be an object', [aName]);
end;

/// the text of a template whose node was renamed
function RenameTemplates(const aText, aFrom, aTo: RawUtf8): RawUtf8;
var
  i, j, k, len: PtrInt;
begin
  result := aText;
  i := 1;
  repeat
    i := PosEx('{{', result, i);
    if i = 0 then
      exit;
    inc(i, 2);
    len := length(result);
    j := i;
    while (j <= len) and
          (result[j] = ' ') do
      inc(j);
    if (j > len) or
       (result[j] <> '$') then
      continue;
    inc(j);
    k := j;
    while (k <= len) and
          (result[k] in ID_CHARS) do
      inc(k);
    // a template finds a node whatever its case
    if IdemPropNameU(copy(result, j, k - j), aFrom) then
    begin
      result := copy(result, 1, j - 1) + aTo + copy(result, k, maxInt);
      i := j + length(aTo);
    end;
  until false;
end;


{ TGraphPatch }

procedure TGraphPatch.CheckMembers(aOp: TGraphPatchOp; aItem: PDocVariantData);
var
  needed, optional: RawUtf8;
  i, n: PtrInt;
  names: TRawUtf8DynArray;
begin
  Split(PATCH_MEMBERS[aOp], '|', needed, optional);
  for i := 0 to aItem^.Count - 1 do
    if (aItem^.Names[i] <> 'op') and
       (FindCsvIndex(pointer(needed), aItem^.Names[i]) < 0) and
       (FindCsvIndex(pointer(optional), aItem^.Names[i]) < 0) then
      EGraph.RaiseUtf8('it has no member "%": it takes %',
        [aItem^.Names[i], StringReplaceAll(TrimU(needed + ' ' + optional),
         [' ', ',', ',', ', '])]);
  names := nil;
  CsvToRawUtf8DynArray(pointer(needed), names);
  for i := 0 to high(names) do
  begin
    n := aItem^.GetValueIndex(names[i]);
    if (n < 0) or
       VarIsEmptyOrNull(aItem^.Values[n]) then
      EGraph.RaiseUtf8('it needs "%"', [names[i]]);
  end;
end;

function TGraphPatch.Node(const aId: RawUtf8): PtrInt;
var
  i: PtrInt;
  known: RawUtf8;
begin
  result := Def.IndexOf(aId);
  if result >= 0 then
    exit;
  known := '';
  for i := 0 to high(Def.Nodes) do
    if length(known) < 500 then
    begin
      if known <> '' then
        known := known + ', ';
      known := known + Def.Nodes[i].Id;
    end;
  EGraph.RaiseUtf8('there is no node [%]: the nodes are %', [aId, known]);
end;

procedure TGraphPatch.AddNode(aNode: PDocVariantData);
var
  one: TGraphDef;
  i, n: PtrInt;
begin
  for i := 0 to aNode^.Count - 1 do
    if FindPropName(['id', 'kind', 'title', 'params', 'settings', 'layout'],
         aNode^.Names[i]) < 0 then
      EGraph.RaiseUtf8('a node has no member "%": its parameters are in ' +
        '"params"', [aNode^.Names[i]]);
  one := TGraphDef.Create;
  try
    // read as any other node is
    one.FromVariant(_ObjFast(['nodes', _ArrFast([variant(aNode^)])]));
    if (one.Nodes[0].Id = '') or
       (one.Nodes[0].Kind = '') then
      EGraph.RaiseU('a node needs an "id" and a "kind"');
    for i := 0 to high(Def.Nodes) do
      if IdemPropNameU(Def.Nodes[i].Id, one.Nodes[0].Id) then
        EGraph.RaiseUtf8('there is already a node [%]', [Def.Nodes[i].Id]);
    n := length(Def.Nodes);
    SetLength(Def.Nodes, n + 1);
    Def.Nodes[n] := one.Nodes[0];
  finally
    one.Free;
  end;
end;

procedure TGraphPatch.RemoveNode(aIndex: PtrInt);
var
  id: RawUtf8;
  i, n: PtrInt;
begin
  id := Def.Nodes[aIndex].Id;
  for i := aIndex to high(Def.Nodes) - 1 do
    Def.Nodes[i] := Def.Nodes[i + 1];
  SetLength(Def.Nodes, length(Def.Nodes) - 1);
  n := 0;
  for i := 0 to high(Def.Links) do
    if (Def.Links[i].Source <> id) and
       (Def.Links[i].Target <> id) then
    begin
      Def.Links[n] := Def.Links[i];
      inc(n);
    end;
  SetLength(Def.Links, n);
end;

procedure TGraphPatch.RenameIn(var aValue: variant; const aFrom, aTo: RawUtf8);
var
  doc: PDocVariantData;
  before, after: RawUtf8;
  i: PtrInt;
begin
  if _Safe(aValue, doc) then
  begin
    for i := 0 to doc^.Count - 1 do
      RenameIn(doc^.Values[i], aFrom, aTo);
    exit;
  end;
  if not VarIsStr(aValue) then
    exit;
  before := ValueText(aValue);
  after := RenameTemplates(before, aFrom, aTo);
  if after <> before then
    RawUtf8ToVariant(after, aValue);
end;

procedure TGraphPatch.Rename(aIndex: PtrInt; const aTo: RawUtf8);
var
  id: RawUtf8;
  i: PtrInt;
begin
  id := Def.Nodes[aIndex].Id;
  for i := 0 to high(Def.Nodes) do
    if (i <> aIndex) and
       IdemPropNameU(Def.Nodes[i].Id, aTo) then
      EGraph.RaiseUtf8('there is already a node [%]', [Def.Nodes[i].Id]);
  Def.Nodes[aIndex].Id := aTo;
  for i := 0 to high(Def.Links) do
  begin
    if Def.Links[i].Source = id then
      Def.Links[i].Source := aTo;
    if Def.Links[i].Target = id then
      Def.Links[i].Target := aTo;
  end;
  // {{$id.member}} is read by the nodes after it
  for i := 0 to high(Def.Nodes) do
    RenameIn(Def.Nodes[i].Params, id, aTo);
end;

procedure TGraphPatch.Move(aIndex: PtrInt; const aX, aY: variant);
var
  x, y: double;
begin
  if not VariantToDouble(aX, x) or
     not VariantToDouble(aY, y) then
    EGraph.RaiseU('"x" and "y" should be numbers');
  Merge(Def.Nodes[aIndex].Layout, _Safe(_ObjFast(['x', aX, 'y', aY])));
end;

function PortOf(aItem: PDocVariantData; const aName, aDefault: RawUtf8): RawUtf8;
begin
  result := aItem^.U[aName];
  if result = '' then
    result := aDefault;
end;

procedure TGraphPatch.Connect(aItem: PDocVariantData);
var
  link: TGraphLink;
  i: PtrInt;
begin
  link.Source := Def.Nodes[Node(aItem^.U['from'])].Id;
  link.Target := Def.Nodes[Node(aItem^.U['to'])].Id;
  link.SourcePort := PortOf(aItem, 'fromPort', 'out');
  link.TargetPort := PortOf(aItem, 'toPort', 'in');
  for i := 0 to high(Def.Links) do
    if (Def.Links[i].Source = link.Source) and
       (Def.Links[i].Target = link.Target) and
       (Def.Links[i].SourcePort = link.SourcePort) and
       (Def.Links[i].TargetPort = link.TargetPort) then
      EGraph.RaiseUtf8('[%] and [%] are already linked by these ports',
        [link.Source, link.Target]);
  Def.AddLink(link.Source, link.SourcePort, link.Target, link.TargetPort);
end;

procedure TGraphPatch.Disconnect(aItem: PDocVariantData);
var
  source, target, sourceport, targetport: RawUtf8;
  i, n: PtrInt;
begin
  source := Def.Nodes[Node(aItem^.U['from'])].Id;
  target := Def.Nodes[Node(aItem^.U['to'])].Id;
  // with no port, whatever they are
  sourceport := aItem^.U['fromPort'];
  targetport := aItem^.U['toPort'];
  n := 0;
  for i := 0 to high(Def.Links) do
    if (Def.Links[i].Source <> source) or
       (Def.Links[i].Target <> target) or
       ((sourceport <> '') and
        (Def.Links[i].SourcePort <> sourceport)) or
       ((targetport <> '') and
        (Def.Links[i].TargetPort <> targetport)) then
    begin
      Def.Links[n] := Def.Links[i];
      inc(n);
    end;
  if n = length(Def.Links) then
    EGraph.RaiseUtf8('there is no such link from [%] to [%]', [source,
      target]);
  SetLength(Def.Links, n);
end;

procedure TGraphPatch.Apply(aOp: TGraphPatchOp; aItem: PDocVariantData);
var
  n: PtrInt;
begin
  CheckMembers(aOp, aItem);
  n := -1;
  if aItem^.GetValueIndex('id') >= 0 then
    n := Node(aItem^.U['id']);
  case aOp of
    poAddNode:
      AddNode(ObjectOf(aItem, 'node'));
    poRemoveNode:
      RemoveNode(n);
    poSetParams:
      Merge(Def.Nodes[n].Params, ObjectOf(aItem, 'params'));
    poSetSettings:
      Merge(Def.Nodes[n].Settings, ObjectOf(aItem, 'settings'));
    poSetTitle:
      Def.Nodes[n].Title := aItem^.U['title'];
    poRenameNode:
      Rename(n, aItem^.U['to']);
    poMoveNode:
      Move(n, aItem^.Values[aItem^.GetValueIndex('x')],
        aItem^.Values[aItem^.GetValueIndex('y')]);
    poConnect:
      Connect(aItem);
    poDisconnect:
      Disconnect(aItem);
    poSetGraphSettings:
      Merge(Def.Settings, ObjectOf(aItem, 'settings'));
  end;
end;

function OpNames: RawUtf8;
var
  op: TGraphPatchOp;
begin
  result := PATCH_OPS[low(op)];
  for op := succ(low(op)) to high(op) do
    result := result + ', ' + PATCH_OPS[op];
end;

function PatchGraph(const aGraph, aOperations: variant): variant;
var
  patch: TGraphPatch;
  list, item: PDocVariantData;
  op: TGraphPatchOp;
  name: RawUtf8;
  i, o: PtrInt;
begin
  if not _SafeArray(aOperations, list) or
     (list^.Count = 0) then
    EGraph.RaiseU('The operations should be an array of objects');
  if list^.Count > PATCH_MAX then
    EGraph.RaiseUtf8('% operations are too many at once: % at most',
      [list^.Count, PATCH_MAX]);
  patch := TGraphPatch.Create;
  try
    patch.Def := TGraphDef.Create;
    patch.Def.FromVariant(DetachedCopy(aGraph));
    for i := 0 to list^.Count - 1 do
    begin
      name := '?';
      try
        if not _SafeObject(list^.Values[i], item) then
          EGraph.RaiseU('it should be an object');
        name := item^.U['op'];
        o := FindRawUtf8(PATCH_OPS, name);
        if o < 0 then
          EGraph.RaiseUtf8('"op" should be one of %',
            [OpNames]);
        op := TGraphPatchOp(o);
        patch.Apply(op, item);
      except
        on E: EGraph do
          EGraph.RaiseUtf8('Operation % (%): %. Nothing was changed', [i + 1,
            name, E.Message]);
      end;
    end;
    result := patch.Def.ToVariant;
  finally
    patch.Def.Free;
    patch.Free;
  end;
end;

end.
