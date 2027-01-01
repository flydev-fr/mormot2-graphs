/// the values of the graphs, and the templates which read them
// - part of the mormot2-graphs project
unit harness.dom.graph.value;

{
  *****************************************************************************

    - EGraph and EGraphFailure: what a user did wrong, and how a node failed
    - DocGet, ValueText, ValueByPath: read a value, or a part of it
    - TNodeFieldKind, ExpandTemplate, ExpandField: the templates of the
      parameters of a node, replaced as the kind of each parameter requires

    The first of the units of the graphs: the other ones are over it.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.json,
  mormot.core.variants;

type
  /// exception raised on invalid graph or node parameter
  EGraph = class(ESynException);

  /// a node which failed, and says of which sort its failure is
  // - "status": a server answered an error, whose number is Status
  // - "credential": a credential or a token could not be had
  // - "tool": a tool or a program said that it failed
  // - "raised": the graph itself asked for a failure
  // - "cancelled": a running attempt was stopped by its caller
  // - other failures are "network" (a server could not be reached, or may
  // not be), "agent", "node" (what the node was given is not what it needs)
  // or "internal"
  EGraphFailure = class(EGraph)
  protected
    fKind: RawUtf8;
    fStatus: integer;
  public
    class procedure RaiseKind(const aKind: RawUtf8; aStatus: integer;
      const aFormat: RawUtf8; const aArgs: array of const);
    class procedure RaiseCancelled;
    property Kind: RawUtf8
      read fKind;
    property Status: integer
      read fStatus;
  end;

  /// how a parameter is edited, and how the values of its templates are
  // written into it
  // - nfJson is a JSON object or array, whose templates are replaced in
  // its text members, so that a value never changes its structure - a
  // member, or a whole field, made of one template receives the value itself
  // - nfUrl encodes the values written after its first question mark
  // - nfHeaders refuses a value with a line feed
  // - nfRaw is given as written: its node replaces its templates itself
  // - nfSecret is the name of a secret, which the node asks when it runs
  // - nfCredential is the name of a credential, asked in the same way
  // - nfLookup is a text whose usual values can be asked to its kind of node,
  // when it is a IFieldChoices
  // - nfLookups is several such values, separated by commas
  TNodeFieldKind = (
    nfText,
    nfMultiline,
    nfNumber,
    nfBoolean,
    nfChoice,
    nfJson,
    nfUrl,
    nfHeaders,
    nfRaw,
    nfSecret,
    nfCredential,
    nfLookup,
    nfLookups);

/// replace each {{path}} of a text by its value in aScope
// - a path is made of names and array indexes separated by dots
// - a text value is used as such, any other value as JSON
// - raise EGraph if a path has no value
function ExpandTemplate(const aText: RawUtf8; const aScope: variant): RawUtf8;

/// the value of a parameter, from its text or JSON, as its kind requires
// - raise EGraph if a path has no value, or if a value is not accepted
function ExpandField(aKind: TNodeFieldKind; const aValue: variant;
  const aScope: variant): variant;

/// a copy which shares nothing with its source
function DetachedCopy(const aValue: variant): variant;

/// the paths of the {{path}} of a text
function TemplatePaths(const aText: RawUtf8): TRawUtf8DynArray;

/// a value as text: a string as such, anything else as JSON
function ValueText(const aValue: variant): RawUtf8;

/// retrieve a value from its path - returns false if there is none
function ValueByPath(const aScope: variant; const aPath: RawUtf8;
  out aValue: variant): boolean;

/// retrieve a member of an object - returns false if there is none
function DocGet(const aDoc: variant; const aName: RawUtf8;
  out aValue: variant): boolean;

function ToText(aKind: TNodeFieldKind): RawUtf8; overload;


implementation

const
  FIELD_TXT: array[TNodeFieldKind] of RawUtf8 = (
    'text', 'multiline', 'number', 'boolean', 'choice', 'json', 'url',
    'headers', 'raw', 'secret', 'credential', 'lookup',
    'lookups');

function ToText(aKind: TNodeFieldKind): RawUtf8;
begin
  result := FIELD_TXT[aKind];
end;

function DocGet(const aDoc: variant; const aName: RawUtf8;
  out aValue: variant): boolean;
var
  d: PDocVariantData;
  i: PtrInt;
begin
  result := false;
  if not _SafeObject(aDoc, d) then
    exit;
  i := d^.GetValueIndex(aName);
  if i < 0 then
    exit;
  aValue := d^.Values[i];
  result := true;
end;

function ValueText(const aValue: variant): RawUtf8;
begin
  if VarIsEmptyOrNull(aValue) then
    result := ''
  else if VarIsStr(aValue) then
    VariantToUtf8(aValue, result)
  else
    result := VariantSaveJson(aValue);
end;

function ValueByPath(const aScope: variant; const aPath: RawUtf8;
  out aValue: variant): boolean;
var
  p: PUtf8Char;
  name: RawUtf8;
  d: PDocVariantData;
  cur: variant;
  i: PtrInt;
  err: integer;
begin
  result := false;
  cur := aScope;
  p := pointer(aPath);
  if p = nil then
    exit;
  repeat
    GetNextItem(p, '.', name);
    if not _SafeObject(cur, d) and
       not _SafeArray(cur, d) then
      exit;
    if d^.IsObject then
      i := d^.GetValueIndex(name)
    else
    begin
      i := GetInteger(pointer(name), err);
      if (err <> 0) or
         (i < 0) or
         (i >= d^.Count) or
         (name = '') then
        i := -1;
    end;
    if i < 0 then
      exit;
    cur := d^.Values[i];
  until p = nil;
  aValue := cur;
  result := true;
end;

/// returns false at the end of the text
function NextTemplate(var aPos: PtrInt; const aText: RawUtf8;
  out aStart, aStop: PtrInt; out aPath: RawUtf8): boolean;
begin
  result := false;
  aStart := PosEx('{{', aText, aPos);
  if aStart = 0 then
    exit;
  aStop := PosEx('}}', aText, aStart + 2);
  if aStop = 0 then
    exit;
  aPath := TrimU(copy(aText, aStart + 2, aStop - aStart - 2));
  aPos := aStop + 2;
  result := true;
end;

function TemplatePaths(const aText: RawUtf8): TRawUtf8DynArray;
var
  pos, start, stop: PtrInt;
  path: RawUtf8;
begin
  result := nil;
  pos := 1;
  while NextTemplate(pos, aText, start, stop, path) do
    AddRawUtf8(result, path);
end;

function DetachedCopy(const aValue: variant): variant;
begin
  result := VariantLoadJson(VariantSaveJson(aValue), @JSON_[mFastFloat], true);
end;

type
  TExpandMode = (emText, emUrl, emHeaders);

function ExpandText(const aText: RawUtf8; const aScope: variant;
  aMode: TExpandMode): RawUtf8;
var
  pos, start, stop, done: PtrInt;
  path, txt: RawUtf8;
  value: variant;
begin
  result := '';
  pos := 1;
  done := 1;
  while NextTemplate(pos, aText, start, stop, path) do
  begin
    if not ValueByPath(aScope, path, value) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    result := result + copy(aText, done, start - done);
    txt := ValueText(value);
    case aMode of
      emUrl:
        // a value stays where it was written: in a part of the path, or
        // in a value of the query
        txt := StringReplaceAll(UrlEncode(txt), '+', '%20');
      emHeaders:
        if (PosExChar(#13, txt) > 0) or
           (PosExChar(#10, txt) > 0) then
          EGraph.RaiseUtf8('{{%}} has a line feed, refused in a header',
            [path]);
    end;
    result := result + txt;
    done := pos;
  end;
  if done = 1 then
    result := aText
  else
    result := result + copy(aText, done, maxInt);
end;

function ExpandTemplate(const aText: RawUtf8; const aScope: variant): RawUtf8;
begin
  result := ExpandText(aText, aScope, emText);
end;

/// true if the whole text is one {{path}}
function OneTemplate(const aText: RawUtf8; out aPath: RawUtf8): boolean;
var
  txt: RawUtf8;
  pos, start, stop: PtrInt;
begin
  txt := TrimU(aText);
  pos := 1;
  result := NextTemplate(pos, txt, start, stop, aPath) and
            (start = 1) and
            (pos = length(txt) + 1);
end;

procedure ExpandTree(var aValue: variant; const aScope: variant);
var
  d: PDocVariantData;
  path: RawUtf8;
  found: variant;
  i: PtrInt;
begin
  d := _Safe(aValue);
  if d^.IsObject or
     d^.IsArray then
  begin
    for i := 0 to d^.Count - 1 do
      ExpandTree(d^.Values[i], aScope);
    exit;
  end;
  if not VarIsStr(aValue) then
    exit;
  if OneTemplate(ValueText(aValue), path) then
  begin
    if not ValueByPath(aScope, path, found) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    aValue := DetachedCopy(found);
  end
  else
    RawUtf8ToVariant(ExpandText(ValueText(aValue), aScope, emText), aValue);
end;

/// a JSON text where each {{path}} is replaced by one JSON value, or by
// escaped characters when it is inside a string
function ExpandJsonText(const aText: RawUtf8; const aScope: variant): RawUtf8;
var
  pos, start, stop, done, i: PtrInt;
  path, txt: RawUtf8;
  value: variant;
  quoted, escaped: boolean;
begin
  result := '';
  pos := 1;
  done := 1;
  quoted := false;
  escaped := false;
  while NextTemplate(pos, aText, start, stop, path) do
  begin
    // is this one inside a string?
    for i := done to start - 1 do
      if escaped then
        escaped := false
      else if aText[i] = '\' then
        escaped := quoted
      else if aText[i] = '"' then
        quoted := not quoted;
    if not ValueByPath(aScope, path, value) then
      EGraph.RaiseUtf8('{{%}} has no value', [path]);
    result := result + copy(aText, done, start - done);
    if quoted then
    begin
      txt := QuotedStrJson(ValueText(value));
      result := result + copy(txt, 2, length(txt) - 2);
    end
    else
      result := result + VariantSaveJson(value);
    done := pos;
  end;
  result := result + copy(aText, done, maxInt);
end;

function ExpandField(aKind: TNodeFieldKind; const aValue: variant;
  const aScope: variant): variant;
var
  txt, path: RawUtf8;
  found: variant;
begin
  VarClear(result);
  if aKind = nfJson then
  begin
    if VarIsStr(aValue) then
    begin
      txt := ValueText(aValue);
      result := _Json(txt, JSON_FAST_FLOAT);
      if not _Safe(result)^.IsObject and
         not _Safe(result)^.IsArray then
      begin
        // what was meant as JSON is not filled as a text: a value could
        // then add members
        path := TrimU(txt);
        // a text which starts with a {{value}} is a text
        if (path <> '') and
           (path[1] in ['{', '[']) and
           (copy(path, 1, 2) <> '{{') then
        begin
          // written as JSON with values out of quotes: each one is then
          // one JSON value, whatever it contains
          result := _Json(ExpandJsonText(txt, aScope), JSON_FAST_FLOAT);
          if not _Safe(result)^.IsObject and
             not _Safe(result)^.IsArray then
            EGraph.RaiseU('A JSON parameter is not valid JSON');
          exit;
        end;
        // not JSON: a text, or the value of one template
        RawUtf8ToVariant(txt, result);
      end;
    end
    else
      result := DetachedCopy(aValue);
    ExpandTree(result, aScope);
    exit;
  end;
  if not VarIsStr(aValue) then
  begin
    result := aValue;
    exit;
  end;
  txt := ValueText(aValue);
  case aKind of
    nfUrl:
      // a whole URL may come from a value, but not a part of one
      if OneTemplate(txt, path) then
      begin
        if not ValueByPath(aScope, path, found) then
          EGraph.RaiseUtf8('{{%}} has no value', [path]);
        txt := ValueText(found);
      end
      else
        txt := ExpandText(txt, aScope, emUrl);
    nfHeaders:
      txt := ExpandText(txt, aScope, emHeaders);
    nfRaw,
    nfSecret,
    nfCredential:
      ;
  else
    txt := ExpandText(txt, aScope, emText);
  end;
  RawUtf8ToVariant(txt, result);
end;


{ EGraphFailure }

class procedure EGraphFailure.RaiseCancelled;
begin
  RaiseKind('cancelled', 0, 'cancelled', []);
end;

class procedure EGraphFailure.RaiseKind(const aKind: RawUtf8; aStatus: integer;
  const aFormat: RawUtf8; const aArgs: array of const);
var
  e: EGraphFailure;
begin
  e := CreateUtf8(aFormat, aArgs);
  e.fKind := aKind;
  e.fStatus := aStatus;
  raise e;
end;

end.
