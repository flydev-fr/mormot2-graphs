/// the kinds of nodes which decide, build and wait, and call nobody
// - part of the mormot2-graphs project
unit harness.app.nodes.logic;

{
  *****************************************************************************

    - condition: follow its "true" or its "false" output
    - switch: follow the output of the first case equal to its value
    - merge: one value from the values of all its links
    - map, filter: work on each item of an array
    - compose: build a text or a JSON value from a template
    - wait: give its input after some seconds
    - stop: end its branch, or fail the run

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.app.flow;

type
  /// condition
  // - its output is its input, sent to "true" or to "false"
  TConditionNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// compose
  // - its output is its "value" parameter: the parsed JSON if it is an object
  // or an array, or the text
  TComposeNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// switch: follow the output of the first case equal to its value
  TSwitchNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// wait: give its input after some seconds
  // - the wait starts again if the process is restarted meanwhile
  TWaitNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// merge: one value from the values of all its links
  TMergeNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// map: one value built for each item of an array
  // - {{item}} and {{index}} are known in its "each" parameter
  TMapNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// filter: the items of an array which match a condition
  TFilterNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// stop: end its branch quietly, or fail the run with a message
  TStopNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

/// compare two texts as the condition node does
// - raise EGraph on unknown operator
function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;


implementation

const
  OPERATORS: RawUtf8 = 'equals,differs,contains,starts with,ends with,is empty,' +
    'is not empty,greater than,less than';

function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;
var
  a, b: double;
  e1, e2: integer;
  cmp: integer;
begin
  case FindCsvIndex(pointer(OPERATORS), aOperator) of
    0:
      result := aValue = aOperand;
    1:
      result := aValue <> aOperand;
    2:
      result := (aOperand <> '') and
                (PosEx(aOperand, aValue) > 0);
    3:
      result := (aOperand <> '') and
                (copy(aValue, 1, length(aOperand)) = aOperand);
    4:
      result := (aOperand <> '') and
                (length(aValue) >= length(aOperand)) and
                (copy(aValue, length(aValue) - length(aOperand) + 1,
                   length(aOperand)) = aOperand);
    5:
      result := TrimU(aValue) = '';
    6:
      result := TrimU(aValue) <> '';
    7, 8:
      begin
        a := GetExtended(pointer(TrimU(aValue)), e1);
        b := GetExtended(pointer(TrimU(aOperand)), e2);
        // a threshold compared with nothing is a mistake, not a result
        if TrimU(aValue) = '' then
          EGraph.RaiseUtf8('Nothing to compare with [%]', [aOperand]);
        if (e1 = 0) and
           (e2 = 0) and
           (TrimU(aValue) <> '') and
           (TrimU(aOperand) <> '') then
          cmp := CompareFloat(a, b)
        else
          cmp := StrComp(pointer(aValue), pointer(aOperand));
        if FindCsvIndex(pointer(OPERATORS), aOperator) = 7 then
          result := cmp > 0
        else
          result := cmp < 0;
      end;
  else
    raise EGraph.CreateUtf8('Unknown operator [%]', [aOperator]);
  end;
end;


{ TComposeNode }

constructor TComposeNode.Create;
begin
  inherited Create('compose', 'Compose',
    'Builds a text or a JSON value', 'Logic',
    'document-edit-symbolic', 'teal');
  fInfo.Harmless := true;
  Help([
    'Builds a text, or a JSON value when what is written is JSON, with {{...}} in it. Use it to shape what the next node receives.']);
  AddInput('in', 'Value');
  AddOutput('out', 'Result');
  AddField('value', 'Value', nfJson, '{{in}}');
end;

procedure TComposeNode.Execute(aRun: TNodeRun);
begin
  if not DocGet(aRun.Params, 'value', aRun.Output) then
    RawUtf8ToVariant('', aRun.Output);
end;


{ TSwitchNode }

constructor TSwitchNode.Create;
begin
  inherited Create('switch', 'Switch', 'Follows the first case which matches',
    'Logic', 'view-list-symbolic', 'purple');
  fInfo.Harmless := true;
  Help([
    'Compares Value with each case, in order, and follows the output of the first which is equal; Otherwise when none is. It gives what it received.']);
  AddInput('in', 'Value');
  AddOutput('case1', 'Case 1');
  AddOutput('case2', 'Case 2');
  AddOutput('case3', 'Case 3');
  AddOutput('case4', 'Case 4');
  AddOutput('default', 'Otherwise');
  AddField('value', 'Value', nfText, '{{in}}');
  AddField('case1', 'Case 1');
  AddField('case2', 'Case 2');
  AddField('case3', 'Case 3');
  AddField('case4', 'Case 4');
end;

procedure TSwitchNode.Execute(aRun: TNodeRun);
var
  value, name: RawUtf8;
  i: integer;
begin
  value := aRun.Param('value');
  aRun.Route := 'default';
  for i := 1 to 4 do
  begin
    FormatUtf8('case%', [i], name);
    if (aRun.Param(name) <> '') and
       (aRun.Param(name) = value) then
    begin
      aRun.Route := name;
      break;
    end;
  end;
  aRun.Input('in', aRun.Output);
end;


{ TWaitNode }

constructor TWaitNode.Create;
begin
  inherited Create('wait', 'Wait', 'Gives its input after some seconds',
    'Logic', 'document-open-recent-symbolic', 'slate');
  fInfo.Harmless := true;
  Help([
    'Gives what it received after some seconds.']);
  AddInput('in', 'Value');
  AddOutput('out', 'Later');
  AddField('seconds', 'Seconds', nfNumber, '5');
end;

procedure TWaitNode.Execute(aRun: TNodeRun);
var
  left, since: Int64;
  err: integer;
begin
  left := Round(GetExtended(pointer(TrimU(aRun.Param('seconds'))), err) * 1000);
  if (err <> 0) or
     (left < 0) or
     (left > 24 * 3600 * 1000) then
    EGraph.RaiseUtf8('[%] is not a number of seconds, up to one day',
      [aRun.Param('seconds')]);
  // what was waited before the process left is not waited again
  if aRun.Host is TFlowContext then
  begin
    since := TFlowContext(aRun.Host).InterruptedSince;
    if since > 0 then
    begin
      since := UnixMSTimeUtc - since;
      if since > 0 then
        dec(left, since);
    end;
  end;
  left := GetTickCount64 + left;
  while GetTickCount64 < left do
  begin
    if (aRun.Cancel <> nil) and
       aRun.Cancel.Cancelled then
      EGraphFailure.RaiseCancelled;
    SleepHiRes(10);
  end;
  aRun.Input('in', aRun.Output);
end;


{ TMergeNode }

constructor TMergeNode.Create;
begin
  inherited Create('merge', 'Merge', 'One value from several links', 'Logic',
    'view-paged-symbolic', 'teal');
  fInfo.Harmless := true;
  Help([
    'Makes one value from the several links which arrive on its input.',
    '',
    'list: a list of the values. object: one object with the members of each. concat: one list from several lists. first: the first value which is given.']);
  AddInput('in', 'Values', 'json', {many=}true);
  AddOutput('out', 'Result');
  AddField('mode', 'Mode', nfChoice, 'list', 'list,object,concat,first');
end;

procedure TMergeNode.Execute(aRun: TNodeRun);
var
  mode: RawUtf8;
  given: variant;
  list, item: PDocVariantData;
  i, j: PtrInt;
begin
  mode := aRun.Param('mode');
  if not aRun.Input('in', given) then
    given := _ArrFast([]);
  list := _Safe(given);
  if mode = 'first' then
  begin
    if list^.Count > 0 then
      aRun.Output := list^.Values[0]
    else
      SetVariantNull(aRun.Output);
  end
  else if mode = 'object' then
  begin
    // the members of each object: the last one wins
    aRun.Output := _ObjFast([]);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Value % is not an object', [i + 1]);
      for j := 0 to item^.Count - 1 do
        TDocVariantData(aRun.Output).AddOrUpdateValue(item^.Names[j],
          item^.Values[j]);
    end;
  end
  else if mode = 'concat' then
  begin
    // the items of each array, one after the other
    aRun.Output := _ArrFast([]);
    for i := 0 to list^.Count - 1 do
      if _SafeArray(list^.Values[i], item) then
        for j := 0 to item^.Count - 1 do
          TDocVariantData(aRun.Output).AddItem(item^.Values[j])
      else
        TDocVariantData(aRun.Output).AddItem(list^.Values[i]);
  end
  else
    aRun.Output := given;
end;

/// what the templates of an item may read
procedure ItemScope(aRun: TNodeRun; var aScope: variant; const aItem: variant;
  aIndex: PtrInt);
begin
  // what the node received is copied once, not for each item of its list
  if not _Safe(aScope)^.IsObject then
  begin
    aScope := DetachedCopy(aRun.Inputs);
    if not _Safe(aScope)^.IsObject then
      aScope := _ObjFast([]);
    TDocVariantData(aScope).AddOrUpdateValue('$run', aRun.RunInput);
  end;
  TDocVariantData(aScope).AddOrUpdateValue('item', aItem);
  TDocVariantData(aScope).AddOrUpdateValue('index', aIndex);
end;

function ItemsOf(aRun: TNodeRun): PDocVariantData;
var
  v: variant;
begin
  if not DocGet(aRun.Params, 'items', v) or
     not _SafeArray(v, result) then
    EGraph.RaiseU('The items should be an array');
  // the array lives in the parameters of the run
  result := _Safe(_Safe(aRun.Params)^.Values[
    _Safe(aRun.Params)^.GetValueIndex('items')]);
end;


{ TMapNode }

constructor TMapNode.Create;
begin
  inherited Create('map', 'Map', 'Builds a value for each item of a list',
    'Logic', 'view-continuous-symbolic', 'teal');
  fInfo.Harmless := true;
  Help([
    'Builds a list from a list: "For each item" is written once, where {{item}} is the item, and filled for each one. Gives the list of the results.']);
  AddInput('in', 'List');
  AddOutput('out', 'Results');
  AddField('items', 'Items', nfJson, '{{in}}');
  AddField('each', 'For each item', nfRaw, '{{item}}');
end;

procedure TMapNode.Execute(aRun: TNodeRun);
var
  items: PDocVariantData;
  each, scope: variant;
  i: PtrInt;
begin
  items := ItemsOf(aRun);
  DocGet(aRun.Params, 'each', each);
  aRun.Output := _ArrFast([]);
  for i := 0 to items^.Count - 1 do
  begin
    ItemScope(aRun, scope, items^.Values[i], i);
    TDocVariantData(aRun.Output).AddItem(ExpandField(nfJson, each, scope));
  end;
end;


{ TFilterNode }

constructor TFilterNode.Create;
begin
  inherited Create('filter', 'Filter', 'Keeps the items which match', 'Logic',
    'edit-find-symbolic', 'teal');
  fInfo.Harmless := true;
  Help([
    'Keeps the items of a list for which the comparison is true: "Value of an item" is written with {{item}}. Gives the list of the kept items.']);
  When('operator!=is empty|is not empty', ['operand']);
  AddInput('in', 'List');
  AddOutput('out', 'Kept');
  AddField('items', 'Items', nfJson, '{{in}}');
  AddField('value', 'Value of an item', nfRaw, '{{item}}');
  AddField('operator', 'Operator', nfChoice, 'is not empty', OPERATORS);
  AddField('operand', 'Compared to', nfRaw);
end;

procedure TFilterNode.Execute(aRun: TNodeRun);
var
  items: PDocVariantData;
  value, operand, scope: variant;
  op: RawUtf8;
  i: PtrInt;
begin
  items := ItemsOf(aRun);
  DocGet(aRun.Params, 'value', value);
  if not DocGet(aRun.Params, 'operand', operand) then
    RawUtf8ToVariant('', operand);
  op := aRun.Param('operator');
  aRun.Output := _ArrFast([]);
  for i := 0 to items^.Count - 1 do
  begin
    ItemScope(aRun, scope, items^.Values[i], i);
    if ConditionMatch(ValueText(ExpandField(nfText, value, scope)), op,
         ValueText(ExpandField(nfText, operand, scope))) then
      TDocVariantData(aRun.Output).AddItem(items^.Values[i]);
  end;
end;


{ TStopNode }

constructor TStopNode.Create;
begin
  inherited Create('stop', 'Stop', 'Ends its branch, or fails the run',
    'Logic', 'process-stop-symbolic', 'red');
  fInfo.Harmless := true;
  Help([
    'Ends here: nothing after it is run. "end the branch" lets the other branches of the run go on and the run completes; "fail the run" fails it with the message.']);
  When('mode=fail the run', ['message']);
  AddInput('in', 'Value');
  AddOutput('out', 'Never');
  AddField('mode', 'Mode', nfChoice, 'end the branch',
    'end the branch,fail the run');
  AddField('message', 'Message');
end;

procedure TStopNode.Execute(aRun: TNodeRun);
begin
  if aRun.Param('mode') = 'fail the run' then
    EGraphFailure.RaiseKind('raised', 0, '%', [aRun.Param('message')]);
  // no link starts from this output: what follows is skipped
  aRun.Route := 'none';
  aRun.Input('in', aRun.Output);
end;


{ TConditionNode }

constructor TConditionNode.Create;
begin
  inherited Create('condition', 'Condition',
    'Follows one of its two outputs', 'Logic',
    'media-playlist-shuffle-symbolic', 'purple');
  fInfo.Harmless := true;
  Help([
    'Compares Value with "Compared to" and follows its True or its False output, giving what it received to the one it follows. The other output is not followed.']);
  When('operator!=is empty|is not empty', ['operand']);
  AddInput('in', 'Value');
  AddOutput('true', 'True');
  AddOutput('false', 'False');
  AddField('value', 'Value', nfText, '{{in}}');
  AddField('operator', 'Operator', nfChoice, 'is not empty', OPERATORS);
  AddField('operand', 'Compared to');
end;

procedure TConditionNode.Execute(aRun: TNodeRun);
begin
  if ConditionMatch(aRun.Param('value'), aRun.Param('operator'),
       aRun.Param('operand')) then
    aRun.Route := 'true'
  else
    aRun.Route := 'false';
  aRun.Input('in', aRun.Output);
end;

end.
