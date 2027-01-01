/// check the structured answer of an agent against its schema and its rules
// - part of the mormot2-graphs project
unit harness.app.agent.validation;

{
  *****************************************************************************

    - the subset of JSON Schema an answer may be asked to follow
    - the business rules over the values of the answer

   An error is one short sentence made of words of the policy: it is sent
   back to the model and shown to the user, so it never holds anything the
   answer said.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.text,
  mormot.core.unicode,
  mormot.core.variants,
  harness.dom.agent.output;

/// why a policy can not be used, or '' when it can
// - with no Schema the policy asks for nothing: Rules and MaxRepairs are
// then refused
// - Schema is the JSON Schema of an object, with "type" (one name), "enum"
// (scalars), "properties", "required", "additionalProperties" (a boolean),
// "items" (one schema), "title" and "description": any other keyword is
// refused, since an ignored constraint would let a wrong answer through
// - Rules is a JSON array of {"path","op","value"} with "eq", "gte", "lte"
// and "nonempty" (which has no value); a path names properties the schema
// declares, separated by dots, and never goes through an array
function CheckAgentPolicy(const aPolicy: TAgentOutputPolicy): RawUtf8;

/// why an answer does not follow its policy, or '' when it does
// - the answer is one JSON object and nothing else: no text around it, no
// name twice in an object, even with another case
// - a rule whose path is not in the answer is not met
// - aValue is the object of the answer, only set when it is accepted; with
// no Schema nothing is checked and aValue stays unassigned
function CheckAgentOutput(const aPolicy: TAgentOutputPolicy;
  const aAnswer: RawUtf8; out aValue: variant): RawUtf8;

/// what tells a model how to answer, '' with no Schema or a wrong policy
function AgentOutputPrompt(const aPolicy: TAgentOutputPolicy): RawUtf8;


implementation

uses
  harness.app.agent.json;

const
  /// how many values an enum may list
  MAX_ENUM = 64;
  /// the longest name of a property a schema may declare: it is in errors
  MAX_NAME = 64;
  /// the longest value of a rule shown in an error
  MAX_SHOWN = 48;

type
  TJsonKind = (
    jkNull,
    jkBoolean,
    jkInteger,
    jkNumber,
    jkString,
    jkArray,
    jkObject);

  TRuleOp = (
    roEq,
    roGte,
    roLte,
    roNonEmpty);

  /// one business rule, as read from its object
  TRule = record
    Path: RawUtf8;
    Op: TRuleOp;
    Value: variant;
  end;

const
  TYPE_NAMES: array[TJsonKind] of RawUtf8 = (
    'null', 'boolean', 'integer', 'number', 'string', 'array', 'object');
  OP_NAMES: array[TRuleOp] of RawUtf8 = (
    'eq', 'gte', 'lte', 'nonempty');
  SCALARS = [jkNull, jkBoolean, jkInteger, jkNumber, jkString];
  NUMBERS = [jkInteger, jkNumber];


{ values }

function KindOf(const aValue: variant): TJsonKind;
var
  doc: PDocVariantData;
begin
  doc := _Safe(aValue);
  if doc^.IsObject then
    result := jkObject
  else if doc^.IsArray then
    result := jkArray
  else
    case VarType(aValue) and varTypeMask of
      varEmpty, varNull:
        result := jkNull;
      varBoolean:
        result := jkBoolean;
      varSmallint, varInteger, varShortInt, varByte, varWord, varLongWord,
      varInt64:
        result := jkInteger;
      varSingle, varDouble, varCurrency:
        result := jkNumber;
    else
      result := jkString;
    end;
end;

function AsDouble(const aValue: variant): double;
begin
  result := aValue;
end;

function AsInt64(const aValue: variant): Int64;
begin
  result := aValue;
end;

function AsBoolean(const aValue: variant): boolean;
begin
  result := aValue;
end;

function TextOf(const aValue: variant): RawUtf8;
begin
  if KindOf(aValue) <> jkString then
    result := ''
  else
    VariantToUtf8(aValue, result);
end;

/// the index of a member by its exact name, -1 when there is none
function Find(const aObject: variant; const aName: RawUtf8): PtrInt;
var
  doc: PDocVariantData;
  i: PtrInt;
begin
  doc := _Safe(aObject);
  if doc^.IsObject then
    for i := 0 to doc^.Count - 1 do
      if doc^.Names[i] = aName then
      begin
        result := i;
        exit;
      end;
  result := -1;
end;

/// the member of an object by its exact name
function Member(const aObject: variant; const aName: RawUtf8;
  out aValue: variant): boolean;
var
  at: PtrInt;
begin
  at := Find(aObject, aName);
  result := at >= 0;
  if result then
    aValue := _Safe(aObject)^.Values[at];
end;

/// whether a value is of a type of JSON Schema
function Fits(aType: TJsonKind; const aValue: variant): boolean;
var
  kind: TJsonKind;
begin
  kind := KindOf(aValue);
  case aType of
    jkNumber:
      result := kind in NUMBERS;
    jkInteger:
      // 2.0 is an integer for JSON Schema
      result := (kind = jkInteger) or
                ((kind = jkNumber) and (Frac(AsDouble(aValue)) = 0));
  else
    result := kind = aType;
  end;
end;

function CompareNumbers(const aLeft, aRight: variant): integer;
var
  a, b: Int64;
  x, y: double;
begin
  if (KindOf(aLeft) <> jkInteger) or (KindOf(aRight) <> jkInteger) then
  begin
    x := AsDouble(aLeft);
    y := AsDouble(aRight);
    if x < y then
      exit(-1);
    if x > y then
      exit(1);
    if KindOf(aLeft) = KindOf(aRight) then
      exit(0);
    // A mixed pair can compare equal after rounding the integer to double.
    if x >= 9223372036854775808.0 then
      if KindOf(aLeft) = jkInteger then
        exit(-1)
      else
        exit(1);
  end;
  a := AsInt64(aLeft);
  b := AsInt64(aRight);
  result := ord(a > b) - ord(a < b);
end;

function SameScalar(const aLeft, aRight: variant): boolean;
var
  left, right: TJsonKind;
begin
  left := KindOf(aLeft);
  right := KindOf(aRight);
  if (left in NUMBERS) and (right in NUMBERS) then
    result := CompareNumbers(aLeft, aRight) = 0
  else if left <> right then
    result := false
  else
    case left of
      jkNull:
        result := true;
      jkBoolean:
        result := AsBoolean(aLeft) = AsBoolean(aRight);
      jkString:
        result := TextOf(aLeft) = TextOf(aRight);
    else
      result := false;
    end;
end;

/// how an error names a place of the answer
function Place(const aPath: RawUtf8): RawUtf8;
begin
  if aPath = '' then
    result := 'the answer'
  else
    result := aPath;
end;

function Sub(const aPath, aName: RawUtf8): RawUtf8;
begin
  if aPath = '' then
    result := aName
  else
    result := aPath + '.' + aName;
end;

/// follows a path of names separated by dots
// - through the "properties" of a schema, or through the objects of a value
function Walk(const aRoot: variant; aPath: RawUtf8; aSchema: boolean;
  out aAt: variant): boolean;
var
  name: RawUtf8;
  i: PtrInt;
  last: boolean;
  cur, next: variant;
begin
  result := false;
  cur := aRoot;
  repeat
    i := Pos('.', aPath);
    last := i = 0;
    if last then
      name := aPath
    else
    begin
      name := Copy(aPath, 1, i - 1);
      Delete(aPath, 1, i);
    end;
    if name = '' then
      exit;
    if aSchema then
    begin
      if not Member(cur, 'properties', next) then
        exit;
      cur := next;
    end;
    if not Member(cur, name, next) then
      exit;
    cur := next;
  until last;
  aAt := cur;
  result := true;
end;


{ schema }

function TypeOf(const aName: RawUtf8; out aKind: TJsonKind): boolean;
var
  kind: TJsonKind;
begin
  result := true;
  for kind := low(kind) to high(kind) do
    if TYPE_NAMES[kind] = aName then
    begin
      aKind := kind;
      exit;
    end;
  aKind := jkNull;
  result := false;
end;

/// the "type" of a schema which was checked, false when it has none
function SchemaKind(const aSchema: variant; out aKind: TJsonKind): boolean;
var
  name: variant;
begin
  aKind := jkNull;
  result := Member(aSchema, 'type', name) and
            TypeOf(TextOf(name), aKind);
end;

/// a keyword of a schema is shown only when it looks like one
function Keyword(const aName: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := 'a keyword';
  if (aName = '') or (length(aName) > 32) then
    exit;
  for i := 1 to length(aName) do
    if not (aName[i] in ['a'..'z', 'A'..'Z', '$', '_']) then
      exit;
  result := '"' + aName + '"';
end;

function PlainName(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or (length(aName) > MAX_NAME) then
    exit;
  for i := 1 to length(aName) do
    if aName[i] < ' ' then
      exit;
  result := true;
end;

function CheckSchema(const aSchema: variant; const aPath: RawUtf8;
  aDepth: integer): RawUtf8;
var
  doc, list: PDocVariantData;
  i, j, k: PtrInt;
  kind: TJsonKind;
  typed: boolean;
  key, name: RawUtf8;
  value, props: variant;

  function Wrong(const aWhy: RawUtf8): RawUtf8;
  begin
    result := FormatUtf8('Output schema, %: %', [Place(aPath), aWhy]);
  end;

begin
  result := '';
  if aDepth > MAX_AGENT_SCHEMA_DEPTH then
  begin
    result := 'The output schema is nested too deep';
    exit;
  end;
  if KindOf(aSchema) <> jkObject then
  begin
    result := Wrong('its schema is not an object');
    exit;
  end;
  doc := _Safe(aSchema);
  kind := jkNull;
  typed := Member(aSchema, 'type', value);
  if typed and not TypeOf(TextOf(value), kind) then
  begin
    // several types at once are not known either
    result := Wrong('its "type" is not one known type');
    exit;
  end;
  if not typed and (Find(aSchema, 'enum') < 0) then
  begin
    result := Wrong('a "type" or an "enum" is needed');
    exit;
  end;
  for i := 0 to doc^.Count - 1 do
  begin
    key := doc^.Names[i];
    value := doc^.Values[i];
    if key = 'type' then
      continue
    else if (key = 'title') or (key = 'description') then
    begin
      if KindOf(value) <> jkString then
        result := Wrong('a description is a text');
    end
    else if key = 'properties' then
    begin
      if not typed or (kind <> jkObject) then
        result := Wrong('only an object has "properties"')
      else if KindOf(value) <> jkObject then
        result := Wrong('"properties" is not an object')
      else
      begin
        list := _Safe(value);
        for j := 0 to list^.Count - 1 do
        begin
          name := list^.Names[j];
          if not PlainName(name) then
            result := Wrong('the name of a property is empty or too long')
          else
            result := CheckSchema(list^.Values[j], Sub(aPath, name), aDepth + 1);
          if result <> '' then
            exit;
        end;
      end;
    end
    else if key = 'required' then
    begin
      list := _Safe(value);
      if not typed or (kind <> jkObject) then
        result := Wrong('only an object has "required"')
      else if not list^.IsArray then
        result := Wrong('"required" is not an array')
      else
        for j := 0 to list^.Count - 1 do
        begin
          name := TextOf(list^.Values[j]);
          // a name with a typo would refuse every answer
          if (name = '') or
             not Member(aSchema, 'properties', props) or
             (Find(props, name) < 0) then
            result := Wrong('"required" names what "properties" does not declare')
          else
            for k := 0 to j - 1 do
              if TextOf(list^.Values[k]) = name then
                result := Wrong('"required" names a property twice');
          if result <> '' then
            exit;
        end;
    end
    else if key = 'additionalProperties' then
    begin
      if not typed or (kind <> jkObject) then
        result := Wrong('only an object has "additionalProperties"')
      else if KindOf(value) <> jkBoolean then
        result := Wrong('"additionalProperties" is true or false');
    end
    else if key = 'items' then
    begin
      if not typed or (kind <> jkArray) then
        result := Wrong('only an array has "items"')
      else if KindOf(value) <> jkObject then
        result := Wrong('"items" is not one schema')
      else
        result := CheckSchema(value, aPath + '[]', aDepth + 1);
    end
    else if key = 'enum' then
    begin
      list := _Safe(value);
      if typed and not (kind in SCALARS) then
        result := Wrong('an "enum" lists texts, numbers, booleans or null')
      else if not list^.IsArray or (list^.Count = 0) or
              (list^.Count > MAX_ENUM) then
        result := Wrong(FormatUtf8('"enum" is an array of 1 to % values',
          [MAX_ENUM]))
      else
        for j := 0 to list^.Count - 1 do
          if not (KindOf(list^.Values[j]) in SCALARS) then
            result := Wrong('an "enum" lists texts, numbers, booleans or null')
          else if typed and not Fits(kind, list^.Values[j]) then
            result := Wrong('a value of its "enum" is not of its "type"');
    end
    else
      result := Wrong(FormatUtf8('% is not supported', [Keyword(key)]));
    if result <> '' then
      exit;
  end;
end;

/// why a value does not follow a schema which was checked
function Match(const aSchema, aValue: variant; const aPath: RawUtf8): RawUtf8;
var
  kind: TJsonKind;
  doc, list: PDocVariantData;
  i, at: PtrInt;
  name: RawUtf8;
  part, props: variant;
  found, closed: boolean;
begin
  result := '';
  if SchemaKind(aSchema, kind) and not Fits(kind, aValue) then
  begin
    result := FormatUtf8('%: % expected', [Place(aPath), TYPE_NAMES[kind]]);
    exit;
  end;
  if Member(aSchema, 'enum', part) then
  begin
    list := _Safe(part);
    found := false;
    for i := 0 to list^.Count - 1 do
      if SameScalar(list^.Values[i], aValue) then
      begin
        found := true;
        break;
      end;
    if not found then
    begin
      result := FormatUtf8('%: it is not one of the values of its enum',
        [Place(aPath)]);
      exit;
    end;
  end;
  doc := _Safe(aValue);
  if doc^.IsObject then
  begin
    if Member(aSchema, 'required', part) then
    begin
      list := _Safe(part);
      for i := 0 to list^.Count - 1 do
      begin
        name := TextOf(list^.Values[i]);
        if Find(aValue, name) < 0 then
        begin
          result := FormatUtf8('%: the required property "%" is missing',
            [Place(aPath), name]);
          exit;
        end;
      end;
    end;
    closed := Member(aSchema, 'additionalProperties', part) and
              not AsBoolean(part);
    if not Member(aSchema, 'properties', props) then
      VarClear(props);
    for i := 0 to doc^.Count - 1 do
    begin
      name := doc^.Names[i];
      at := Find(props, name);
      if at >= 0 then
        // a declared name: it may be in the error
        result := Match(_Safe(props)^.Values[at], doc^.Values[i],
          Sub(aPath, name))
      else if _Safe(props)^.GetValueIndex(name) >= 0 then
        // A template would see this value under the declared name.
        result := FormatUtf8('%: a property differs from its schema in case',
          [Place(aPath)])
      else if closed then
        // its name is of the answer: it is not said
        result := FormatUtf8('%: it has a property its schema does not declare',
          [Place(aPath)]);
      if result <> '' then
        exit;
    end;
  end
  else if doc^.IsArray and Member(aSchema, 'items', part) then
    for i := 0 to doc^.Count - 1 do
    begin
      result := Match(part, doc^.Values[i], FormatUtf8('%[%]', [aPath, i]));
      if result <> '' then
        exit;
    end;
end;


{ rules }

/// reads a rule from its object: why it is not one, or ''
function ReadRule(const aRule: variant; out aInto: TRule): RawUtf8;
var
  doc: PDocVariantData;
  i: PtrInt;
  key, name: RawUtf8;
  op: TRuleOp;
  known, valued: boolean;
begin
  result := '';
  aInto.Path := '';
  aInto.Op := roEq;
  doc := _Safe(aRule);
  if not doc^.IsObject then
  begin
    result := 'it is not an object';
    exit;
  end;
  name := '';
  valued := false;
  for i := 0 to doc^.Count - 1 do
  begin
    key := doc^.Names[i];
    if key = 'path' then
      aInto.Path := TextOf(doc^.Values[i])
    else if key = 'op' then
      name := TextOf(doc^.Values[i])
    else if key = 'value' then
    begin
      aInto.Value := doc^.Values[i];
      valued := true;
    end
    else
    begin
      result := 'it only has "path", "op" and "value"';
      exit;
    end;
  end;
  known := false;
  for op := low(op) to high(op) do
    if OP_NAMES[op] = name then
    begin
      aInto.Op := op;
      known := true;
    end;
  if aInto.Path = '' then
    result := 'its "path" is missing'
  else if length(aInto.Path) > MAX_NAME * MAX_AGENT_SCHEMA_DEPTH then
    result := 'its "path" is too long'
  else if not known then
    result := 'its "op" is not eq, gte, lte nor nonempty'
  else if aInto.Op = roNonEmpty then
  begin
    if valued then
      result := '"nonempty" has no "value"';
  end
  else if not valued then
    result := 'its "value" is missing'
  else if aInto.Op = roEq then
  begin
    if not (KindOf(aInto.Value) in [jkBoolean, jkInteger, jkNumber, jkString]) then
      result := '"eq" compares a text, a number or a boolean';
  end
  else if not (KindOf(aInto.Value) in NUMBERS) then
    result := 'its "value" is not a number';
end;

/// why the rules of a policy can not be used over its schema
function CheckRules(const aRules, aSchema: variant): RawUtf8;
var
  list: PDocVariantData;
  i: PtrInt;
  rule: TRule;
  kind: TJsonKind;
  at: variant;
  why: RawUtf8;
begin
  result := '';
  list := _Safe(aRules);
  if not list^.IsArray then
  begin
    result := 'The output rules are not a JSON array';
    exit;
  end;
  if list^.Count > MAX_AGENT_RULES then
  begin
    result := FormatUtf8('The output rules are more than %', [MAX_AGENT_RULES]);
    exit;
  end;
  for i := 0 to list^.Count - 1 do
  begin
    why := ReadRule(list^.Values[i], rule);
    if why = '' then
      if not Walk(aSchema, rule.Path, {schema=}true, at) then
        why := 'its "path" is not declared by the schema'
      else if SchemaKind(at, kind) then
        // a rule which can never be met is a mistake of its author
        case rule.Op of
          roGte, roLte:
            if not (kind in NUMBERS) then
              why := 'its "path" is not a number';
          roNonEmpty:
            if not (kind in [jkString, jkArray, jkObject]) then
              why := 'its "path" is not a text, an array nor an object';
          roEq:
            if not (kind in SCALARS) or not Fits(kind, rule.Value) then
              why := 'its "value" is not of the type of its "path"';
        end;
    if why <> '' then
    begin
      result := FormatUtf8('Output rule %: %', [i + 1, why]);
      exit;
    end;
  end;
end;

/// the value of a rule, which is of the policy and may be said when short
function Shown(const aValue: variant): RawUtf8;
begin
  result := VariantSaveJson(aValue);
  if length(result) > MAX_SHOWN then
    result := 'the value of its rule';
end;

/// why an answer which follows its schema does not follow the rules
function ApplyRules(const aRules, aValue: variant): RawUtf8;
var
  list: PDocVariantData;
  i: PtrInt;
  rule: TRule;
  at: variant;
  kind: TJsonKind;
  met: boolean;
begin
  result := '';
  list := _Safe(aRules);
  for i := 0 to list^.Count - 1 do
  begin
    if ReadRule(list^.Values[i], rule) <> '' then
      continue; // checked with the policy
    if not Walk(aValue, rule.Path, {schema=}false, at) then
    begin
      result := FormatUtf8('%: it is missing and a rule needs it', [rule.Path]);
      exit;
    end;
    kind := KindOf(at);
    case rule.Op of
      roEq:
        if not SameScalar(at, rule.Value) then
          result := FormatUtf8('%: it has to equal %',
            [rule.Path, Shown(rule.Value)]);
      roGte:
        if not (kind in NUMBERS) or
           (CompareNumbers(at, rule.Value) < 0) then
          result := FormatUtf8('%: it has to be a number of at least %',
            [rule.Path, Shown(rule.Value)]);
      roLte:
        if not (kind in NUMBERS) or
           (CompareNumbers(at, rule.Value) > 0) then
          result := FormatUtf8('%: it has to be a number of at most %',
            [rule.Path, Shown(rule.Value)]);
      roNonEmpty:
        begin
          case kind of
            jkNull:
              met := false;
            jkString:
              met := TrimU(TextOf(at)) <> '';
            jkArray, jkObject:
              met := _Safe(at)^.Count > 0;
          else
            met := true;
          end;
          if not met then
            result := FormatUtf8('%: it has to be filled', [rule.Path]);
        end;
    end;
    if result <> '' then
      exit;
  end;
end;


{ policy }

/// reads and checks a policy: aSchema stays unassigned when it asks nothing
function Prepare(const aPolicy: TAgentOutputPolicy;
  out aSchema, aRules: variant): RawUtf8;
var
  why: RawUtf8;
  kind: TJsonKind;
begin
  result := '';
  if aPolicy.Schema = '' then
  begin
    if (aPolicy.Rules <> '') or (aPolicy.MaxRepairs <> 0) then
      result := 'Output rules and repairs need an output schema';
    exit;
  end;
  if (aPolicy.MaxRepairs < 0) or (aPolicy.MaxRepairs > MAX_AGENT_REPAIRS) then
    result := FormatUtf8('The repairs of an answer are 0 to %',
      [MAX_AGENT_REPAIRS])
  else if length(aPolicy.Schema) > MAX_AGENT_SCHEMA_SIZE then
    result := 'The output schema is too long'
  else if length(aPolicy.Rules) > MAX_AGENT_RULES_SIZE then
    result := 'The output rules are too long';
  if result <> '' then
    exit;
  why := StrictJson(aPolicy.Schema, aSchema);
  if why <> '' then
  begin
    result := FormatUtf8('Output schema: %', [why]);
    exit;
  end;
  result := CheckSchema(aSchema, '', 0);
  if result <> '' then
    exit;
  if not SchemaKind(aSchema, kind) or (kind <> jkObject) then
  begin
    result := 'The output schema has to be the one of an object';
    exit;
  end;
  if aPolicy.Rules = '' then
    exit;
  why := StrictJson(aPolicy.Rules, aRules);
  if why <> '' then
    result := FormatUtf8('Output rules: %', [why])
  else
    result := CheckRules(aRules, aSchema);
end;

function CheckAgentPolicy(const aPolicy: TAgentOutputPolicy): RawUtf8;
var
  schema, rules: variant;
begin
  result := Prepare(aPolicy, schema, rules);
end;

function CheckAgentOutput(const aPolicy: TAgentOutputPolicy;
  const aAnswer: RawUtf8; out aValue: variant): RawUtf8;
var
  schema, rules, value: variant;
  why: RawUtf8;
begin
  VarClear(aValue);
  result := Prepare(aPolicy, schema, rules);
  if (result <> '') or (aPolicy.Schema = '') then
    exit;
  if length(aAnswer) > MAX_AGENT_ANSWER_SIZE then
  begin
    result := 'The answer is too long';
    exit;
  end;
  why := StrictJson(aAnswer, value);
  if why <> '' then
  begin
    result := FormatUtf8('The answer has to be one JSON object only: %', [why]);
    exit;
  end;
  result := Match(schema, value, '');
  if (result = '') and (aPolicy.Rules <> '') then
    result := ApplyRules(rules, value);
  if result = '' then
    aValue := value;
end;

function AgentOutputPrompt(const aPolicy: TAgentOutputPolicy): RawUtf8;
var
  schema, rules: variant;
  list: PDocVariantData;
  i: PtrInt;
  rule: TRule;
begin
  result := '';
  if (aPolicy.Schema = '') or (Prepare(aPolicy, schema, rules) <> '') then
    exit;
  result := 'Your final answer is one JSON object and nothing else: no text ' +
    'before nor after it, no code fence, no comment. It follows this JSON ' +
    'Schema:'#10 + VariantSaveJson(schema);
  list := _Safe(rules);
  if list^.Count = 0 then
    exit;
  result := result + #10'Each of these values is in it and follows its rule:';
  for i := 0 to list^.Count - 1 do
    if ReadRule(list^.Values[i], rule) = '' then
      case rule.Op of
        roEq:
          result := FormatUtf8('%'#10'- % equals %',
            [result, rule.Path, VariantSaveJson(rule.Value)]);
        roGte:
          result := FormatUtf8('%'#10'- % is at least %',
            [result, rule.Path, VariantSaveJson(rule.Value)]);
        roLte:
          result := FormatUtf8('%'#10'- % is at most %',
            [result, rule.Path, VariantSaveJson(rule.Value)]);
        roNonEmpty:
          result := FormatUtf8('%'#10'- % is not empty', [result, rule.Path]);
      end;
end;

end.
