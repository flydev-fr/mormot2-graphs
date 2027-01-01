/// regression tests for the structured answer an agent is asked for
unit test.harness.agent.output;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  harness.dom.agent.output,
  harness.app.agent.validation;

type
  TTestAgentOutput = class(TSynTestCase)
  protected
    function Policy(const aSchema: RawUtf8; const aRules: RawUtf8 = '';
      aRepairs: integer = 0): TAgentOutputPolicy;
    /// the error of an answer against the schema of an invoice
    function Answer(const aAnswer: RawUtf8; const aRules: RawUtf8 = ''): RawUtf8;
    /// the error of a schema
    function Schema(const aSchema: RawUtf8): RawUtf8;
    /// the error of rules over the schema of an invoice
    function Rules(const aRules: RawUtf8): RawUtf8;
  published
    procedure Disabled;
    procedure Repairs;
    procedure SchemaSubset;
    procedure SchemaRefused;
    procedure RulesChecked;
    procedure StrictJson;
    procedure Numbers;
    procedure Conforms;
    procedure Refused;
    procedure RulesApplied;
    procedure NothingEchoed;
    procedure Bounded;
    procedure Prompt;
  end;


implementation

const
  INVOICE: RawUtf8 =
    '{"type":"object","required":["invoice","ok"],"additionalProperties":false,' +
    '"properties":{"invoice":{"type":"object","required":["total"],' +
    '"additionalProperties":false,"properties":{"total":{"type":"number"},' +
    '"currency":{"enum":["EUR","USD"]},"lines":{"type":"array","items":' +
    '{"type":"object","required":["label"],"properties":{"label":' +
    '{"type":"string"},"qty":{"type":"integer"}}}}}},' +
    '"ok":{"type":"boolean"},"note":{"type":"string"}}}';
  GOOD: RawUtf8 =
    '{"invoice":{"total":12.5,"lines":[{"label":"a","qty":2}]},"ok":true}';


function TTestAgentOutput.Policy(const aSchema, aRules: RawUtf8;
  aRepairs: integer): TAgentOutputPolicy;
begin
  result.Schema := aSchema;
  result.Rules := aRules;
  result.MaxRepairs := aRepairs;
end;

function TTestAgentOutput.Answer(const aAnswer, aRules: RawUtf8): RawUtf8;
var
  value: variant;
begin
  result := CheckAgentOutput(Policy(INVOICE, aRules), aAnswer, value);
  // a refused answer never gives a value
  Check((result = '') or VarIsEmptyOrNull(value));
end;

function TTestAgentOutput.Schema(const aSchema: RawUtf8): RawUtf8;
begin
  result := CheckAgentPolicy(Policy(aSchema));
end;

function TTestAgentOutput.Rules(const aRules: RawUtf8): RawUtf8;
begin
  result := CheckAgentPolicy(Policy(INVOICE, aRules));
end;

procedure TTestAgentOutput.Disabled;
var
  value: variant;
begin
  CheckEqual(MAX_AGENT_REPAIRS, 3);
  // no schema: nothing is asked, nothing is checked
  CheckEqual(CheckAgentPolicy(Policy('')), '');
  CheckEqual(AgentOutputPrompt(Policy('')), '');
  CheckEqual(CheckAgentOutput(Policy(''), 'plain words', value), '');
  Check(VarIsEmptyOrNull(value));
  // rules and repairs mean nothing without a schema
  Check(CheckAgentPolicy(Policy('', '[]')) <> '');
  Check(CheckAgentPolicy(Policy('', '', 1)) <> '');
  Check(CheckAgentOutput(Policy('', '', 1), GOOD, value) <> '');
  CheckEqual(AgentOutputPrompt(Policy('', '', 1)), '');
end;

procedure TTestAgentOutput.Repairs;
var
  i: integer;
begin
  for i := 0 to MAX_AGENT_REPAIRS do
    CheckEqual(CheckAgentPolicy(Policy(INVOICE, '', i)), '');
  Check(CheckAgentPolicy(Policy(INVOICE, '', -1)) <> '');
  Check(CheckAgentPolicy(Policy(INVOICE, '', MAX_AGENT_REPAIRS + 1)) <> '');
end;

procedure TTestAgentOutput.SchemaSubset;
begin
  CheckEqual(Schema(INVOICE), '');
  Check(Schema('{"type":"object","required":["a","b","a"],' +
    '"properties":{"a":{"type":"number"},"b":{"type":"string"}}}') <> '');
  CheckEqual(Schema('{"type":"object"}'), '');
  CheckEqual(Schema(' { "type" : "object" , "title":"t", "description":"d" } '), '');
  CheckEqual(Schema('{"type":"object","additionalProperties":true}'), '');
  CheckEqual(Schema('{"type":"object","properties":{"a":{"type":"null"},' +
    '"b":{"type":"array"},"c":{"type":"integer","enum":[1,2]},' +
    '"d":{"enum":["x",1,true,null]}}}'), '');
end;

procedure TTestAgentOutput.SchemaRefused;
begin
  // the root is an object
  Check(Schema('{"type":"array"}') <> '');
  Check(Schema('{"type":"string"}') <> '');
  Check(Schema('{}') <> '');
  Check(Schema('[]') <> '');
  Check(Schema('"object"') <> '');
  // malformed
  Check(Schema(' ') <> '');
  Check(Schema('{"type":"object"') <> '');
  Check(Schema('{"type":"object"} {}') <> '');
  Check(Schema('{"type":"object","type":"object"}') <> '');
  // what this subset does not know is refused, never ignored
  Check(Schema('{"type":"object","$ref":"#/a"}') <> '');
  Check(Schema('{"type":"object","anyOf":[]}') <> '');
  Check(Schema('{"type":"object","minProperties":1}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"number","minimum":0}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"string","pattern":"x"}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":["string","null"]}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"date"}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":true}}') <> '');
  Check(Schema('{"type":"object","properties":[]}') <> '');
  Check(Schema('{"type":"object","additionalProperties":{"type":"string"}}') <> '');
  // a keyword with the wrong type
  Check(Schema('{"type":"object","required":"a"}') <> '');
  Check(Schema('{"type":"object","required":[1]}') <> '');
  Check(Schema('{"type":"object","required":["a"]}') <> '', 'not declared');
  Check(Schema('{"type":"object","required":["a","a"],"properties":{"a":{"type":"string"}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"string","items":{"type":"string"}}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"string","properties":{}}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"array","items":[]}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"enum":[]}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"enum":"x"}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"enum":[{}]}}}') <> '');
  Check(Schema('{"type":"object","properties":{"a":{"type":"integer","enum":["x"]}}}') <> '');
  Check(Schema('{"type":"object","properties":{"":{"type":"string"}}}') <> '');
end;

procedure TTestAgentOutput.RulesChecked;
begin
  CheckEqual(Rules('[]'), '');
  CheckEqual(Rules('[{"path":"invoice.total","op":"gte","value":0}]'), '');
  CheckEqual(Rules('[{"path":"invoice.total","op":"lte","value":1e6},' +
    '{"path":"note","op":"nonempty"},{"path":"ok","op":"eq","value":true},' +
    '{"path":"invoice.currency","op":"eq","value":"EUR"},' +
    '{"path":"invoice.lines","op":"nonempty"}]'), '');
  // malformed
  Check(Rules(' ') <> '');
  Check(Rules('{}') <> '');
  Check(Rules('[1]') <> '');
  Check(Rules('[{"path":"note","op":"nonempty"}] x') <> '');
  Check(Rules('[{"path":"note","path":"note","op":"nonempty"}]') <> '');
  // operators
  Check(Rules('[{"path":"note","op":"matches","value":"a"}]') <> '');
  Check(Rules('[{"path":"note","op":"GTE","value":1}]') <> '');
  Check(Rules('[{"path":"note"}]') <> '');
  Check(Rules('[{"op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"note","op":"nonempty","value":1}]') <> '', 'no value');
  Check(Rules('[{"path":"invoice.total","op":"gte"}]') <> '', 'a value');
  Check(Rules('[{"path":"invoice.total","op":"gte","value":"0"}]') <> '');
  Check(Rules('[{"path":"invoice.total","op":"eq","value":[1]}]') <> '');
  Check(Rules('[{"path":"invoice.total","op":"eq","value":null}]') <> '');
  Check(Rules('[{"path":"note","op":"nonempty","why":"x"}]') <> '');
  // what an operator may compare
  Check(Rules('[{"path":"note","op":"gte","value":1}]') <> '');
  Check(Rules('[{"path":"invoice.total","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"note","op":"eq","value":1}]') <> '');
  Check(Rules('[{"path":"invoice","op":"eq","value":1}]') <> '');
  // a path is one the schema declares
  Check(Rules('[{"path":"","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"nothing","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"invoice.","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":".note","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"invoice.lines.label","op":"nonempty"}]') <> '');
  Check(Rules('[{"path":"note.length","op":"gte","value":1}]') <> '');
  Check(Rules('[{"path":1,"op":"nonempty"}]') <> '');
end;

procedure TTestAgentOutput.StrictJson;
var
  value: variant;
  text: RawUtf8;
begin
  // one JSON object and nothing else
  Check(CheckAgentOutput(Policy('{"type":"object","properties":' +
    '{"total":{"type":"number"}}}'), '{"Total":"bad"}', value) <> '');
  Check(Answer('') <> '');
  Check(Answer('Here it is') <> '');
  Check(Answer(GOOD + ' thanks') <> '');
  Check(Answer(GOOD + GOOD) <> '');
  Check(Answer('```json'#10 + GOOD + #10'```') <> '');
  Check(Answer('[' + GOOD + ']') <> '');
  Check(Answer('"text"') <> '');
  CheckEqual(Answer(#13#10' '#9 + GOOD + #10), '');
  // strict JSON
  Check(Answer('{invoice:{"total":1},"ok":true}') <> '');
  Check(Answer('{''invoice'':{''total'':1},''ok'':true}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true') <> '');
  Check(Answer('{"invoice":{"total":1} "ok":true}') <> '');
  Check(Answer('{"invoice":{"total":01},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":+1},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1.},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":.5},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":NaN},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1e999},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":-1e99999},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1.8e308},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":True}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"a\x"}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"\ud800"}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"\u12"}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"a'#10'b"}') <> '');
  SetLength(text, 1);
  text[1] := AnsiChar($ff); // never a byte of UTF-8
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"a' + text +
    'b"}') <> '', 'utf8');
  Check(Answer('{"invoice":{"total":1},"ok":true /* c */}') <> '');
  // a name given twice says nothing of which one counts
  Check(Answer('{"invoice":{"total":1},"ok":true,"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1,"total":2},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"a","Note":"b"}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":"a","n\u006fte":"b"}') <> '');
  // escapes are decoded
  CheckEqual(CheckAgentOutput(Policy(INVOICE), '{"invoice":{"total":-1.5e1},' +
    '"ok":false,"note":"a\u00e9\n\"\ud83d\ude00"}', value), '');
  text := _Safe(value)^.U['note'];
  CheckEqual(length(text), 9);
  if length(text) = 9 then
  begin
    Check(text[1] = 'a');
    CheckEqual(ord(text[2]), $c3);
    CheckEqual(ord(text[3]), $a9);
    CheckEqual(ord(text[4]), 10);
    Check(text[5] = '"');
    CheckEqual(ord(text[6]), $f0);
    CheckEqual(ord(text[9]), $80);
  end;
  CheckEqual(VariantSaveJson(_Safe(value)^.Values[0]), '{"total":-15}');
end;

procedure TTestAgentOutput.Numbers;
const
  MINIMUM = '[{"path":"invoice.total","op":"gte","value":9007199254740993}]';
  MAXIMUM = '[{"path":"invoice.total","op":"lte","value":9007199254740992}]';
var
  v: variant;
begin
  Check(Answer('{"invoice":{"total":9007199254740992},"ok":true}', MINIMUM) <> '');
  Check(Answer('{"invoice":{"total":9007199254740993},"ok":true}', MAXIMUM) <> '');
  Check(Answer('{"invoice":{"total":9223372036854775808},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":-9223372036854775809},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":-1e-999},"ok":true}') <> '');
  CheckEqual(CheckAgentOutput(Policy(INVOICE),
    '{"invoice":{"total":9223372036854775807},"ok":true}', v), '');
  CheckEqual(_Safe(v)^.O['invoice']^.I['total'], high(Int64));
  CheckEqual(CheckAgentOutput(Policy(INVOICE),
    '{"invoice":{"total":-9223372036854775808},"ok":true}', v), '');
  CheckEqual(_Safe(v)^.O['invoice']^.I['total'], low(Int64));
end;

procedure TTestAgentOutput.Conforms;
var
  value: variant;
begin
  CheckEqual(CheckAgentOutput(Policy(INVOICE), GOOD, value), '');
  // the value is the answer, in its order
  CheckEqual(VariantSaveJson(value), GOOD);
  CheckEqual(Answer('{"ok":false,"invoice":{"total":0}}'), '');
  CheckEqual(Answer('{"ok":false,"invoice":{"total":3,"currency":"USD","lines":[]}}'), '');
  // an integer is a number, and a number with no fraction an integer
  CheckEqual(Answer('{"ok":true,"invoice":{"total":1,"lines":[{"label":"a","qty":2.0}]}}'), '');
  // what the schema of the lines does not close is free
  CheckEqual(Answer('{"ok":true,"invoice":{"total":1,"lines":[{"label":"a","more":[1,{"x":null}]}]}}'), '');
  CheckEqual(CheckAgentOutput(Policy('{"type":"object"}'), '{"any":[1,"a",null]}', value), '');
  CheckEqual(VariantSaveJson(value), '{"any":[1,"a",null]}');
  CheckEqual(CheckAgentOutput(Policy('{"type":"object"}'), '{}', value), '');
  CheckEqual(VariantSaveJson(value), '{}');
end;

procedure TTestAgentOutput.Refused;
var
  why: RawUtf8;
begin
  // required
  why := Answer('{"invoice":{"total":1}}');
  Check(Pos('ok', why) > 0, 'names what is missing');
  why := Answer('{"invoice":{},"ok":true}');
  Check(Pos('invoice', why) > 0);
  Check(Pos('total', why) > 0);
  Check(Answer('{"invoice":{"total":1,"lines":[{"qty":1}]},"ok":true}') <> '');
  // names are exact
  Check(Answer('{"Invoice":{"total":1},"ok":true}') <> '');
  // types
  why := Answer('{"invoice":{"total":"12"},"ok":true}');
  Check(Pos('invoice.total', why) > 0, 'says where');
  Check(Answer('{"invoice":{"total":null},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":true},"ok":true}') <> '');
  Check(Answer('{"invoice":[],"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":"true"}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":1}') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":5}') <> '');
  Check(Answer('{"invoice":{"total":1,"lines":{}},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1,"lines":["a"]},"ok":true}') <> '');
  why := Answer('{"invoice":{"total":1,"lines":[{"label":"a"},{"label":"b","qty":1.5}]},"ok":true}');
  Check(Pos('invoice.lines[1].qty', why) > 0, 'says which item');
  // enum
  Check(Answer('{"invoice":{"total":1,"currency":"GBP"},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1,"currency":"eur"},"ok":true}') <> '');
  Check(Answer('{"invoice":{"total":1,"currency":1},"ok":true}') <> '');
  // additionalProperties false
  Check(Answer('{"invoice":{"total":1},"ok":true,"extra":1}') <> '');
  Check(Answer('{"invoice":{"total":1,"vat":2},"ok":true}') <> '');
end;

procedure TTestAgentOutput.RulesApplied;
const
  ONE = '{"invoice":{"total":%,"currency":"EUR","lines":[%]},"ok":%,"note":"%"}';
  LINE = '{"label":"a"}';
var
  value: variant;
  why: RawUtf8;
begin
  CheckEqual(Answer(FormatUtf8(ONE, [0, LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"gte","value":0}]'), '');
  why := Answer(FormatUtf8(ONE, [-1, LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"gte","value":0}]');
  Check(Pos('invoice.total', why) > 0);
  CheckEqual(Answer(FormatUtf8(ONE, ['99.5', LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"lte","value":99.5}]'), '');
  Check(Answer(FormatUtf8(ONE, ['99.6', LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"lte","value":99.5}]') <> '');
  // eq
  CheckEqual(Answer(FormatUtf8(ONE, ['10.0', LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"eq","value":10},' +
    '{"path":"ok","op":"eq","value":true},' +
    '{"path":"invoice.currency","op":"eq","value":"EUR"}]'), '');
  Check(Answer(FormatUtf8(ONE, [10, LINE, 'false', 'n']),
    '[{"path":"ok","op":"eq","value":true}]') <> '');
  Check(Answer(FormatUtf8(ONE, [10, LINE, 'true', 'n']),
    '[{"path":"note","op":"eq","value":"N"}]') <> '', 'exact text');
  // nonempty
  CheckEqual(Answer(FormatUtf8(ONE, [1, LINE, 'true', 'n']),
    '[{"path":"note","op":"nonempty"},{"path":"invoice.lines","op":"nonempty"},' +
    '{"path":"invoice","op":"nonempty"}]'), '');
  Check(Answer(FormatUtf8(ONE, [1, LINE, 'true', '']),
    '[{"path":"note","op":"nonempty"}]') <> '');
  Check(Answer(FormatUtf8(ONE, [1, LINE, 'true', '  ']),
    '[{"path":"note","op":"nonempty"}]') <> '', 'blank');
  Check(Answer(FormatUtf8(ONE, [1, '', 'true', 'n']),
    '[{"path":"invoice.lines","op":"nonempty"}]') <> '');
  // a rule needs its value, even where the schema does not require it
  Check(Answer(GOOD, '[{"path":"note","op":"nonempty"}]') <> '');
  Check(Answer('{"invoice":{"total":1},"ok":true}',
    '[{"path":"invoice.currency","op":"eq","value":"EUR"}]') <> '');
  // every rule counts, and the schema comes first
  Check(Answer(FormatUtf8(ONE, [5, LINE, 'true', 'n']),
    '[{"path":"invoice.total","op":"gte","value":0},' +
    '{"path":"invoice.total","op":"lte","value":4}]') <> '');
  // wrong rules refuse any answer
  Check(CheckAgentOutput(Policy(INVOICE, '[{"path":"x","op":"nonempty"}]'),
    GOOD, value) <> '');
  Check(VarIsEmptyOrNull(value));
end;

procedure TTestAgentOutput.NothingEchoed;
const
  SEEN = 'Zq9-never-shown';

  procedure Hidden(const aAnswer: RawUtf8; const aRules: RawUtf8 = '');
  var
    why: RawUtf8;
  begin
    why := Answer(aAnswer, aRules);
    Check(why <> '');
    Check(Pos(SEEN, why) = 0, 'a value of the answer is never in its error');
    Check(length(why) < 300, 'concise');
  end;

begin
  Hidden(SEEN);
  Hidden('{"invoice":{"total":"' + SEEN + '"},"ok":true}');
  Hidden('{"invoice":{"total":1},"ok":true,"' + SEEN + '":1}');
  Hidden('{"invoice":{"total":1,"currency":"' + SEEN + '"},"ok":true}');
  Hidden('{"invoice":{"total":1},"ok":true,"note":"' + SEEN + '"} ' + SEEN);
  Hidden('{"invoice":{"total":1},"ok":true,"note":"' + SEEN + '","note":1}');
  Hidden('{"invoice":{"total":1},"ok":true,"note":"' + SEEN + '"',
    '[{"path":"note","op":"eq","value":"other"}]');
  Hidden('{"invoice":{"total":1},"ok":true,"note":"' + SEEN + '"}',
    '[{"path":"note","op":"eq","value":"other"}]');
  Hidden('{"invoice":{"total":1,"lines":[{"label":5,"' + SEEN + '":2}]},"ok":true}');
end;

procedure TTestAgentOutput.Bounded;
var
  deep, wide, big: RawUtf8;
  i: integer;
  value: variant;
begin
  // an answer nested without end
  deep := '';
  for i := 1 to 200 do
    deep := deep + '[';
  Check(Answer('{"invoice":{"total":1},"ok":true,"note":' + deep) <> '');
  for i := 1 to 200 do
    deep := deep + ']';
  Check(CheckAgentOutput(Policy('{"type":"object"}'), '{"a":' + deep + '}',
    value) <> '');
  CheckEqual(CheckAgentOutput(Policy('{"type":"object"}'), '{"a":[[[[1]]]]}',
    value), '');
  // a schema nested without end
  deep := '{"type":"string"}';
  for i := 1 to 40 do
    deep := '{"type":"object","properties":{"a":' + deep + '}}';
  Check(Schema(deep) <> '');
  deep := '{"type":"string"}';
  for i := 1 to 4 do
    deep := '{"type":"object","properties":{"a":' + deep + '}}';
  CheckEqual(Schema(deep), '');
  // sizes
  big := '';
  for i := 1 to 5000 do
    big := big + '          ';
  Check(Schema('{"type":"object"}' + big) <> '', 'a schema of 50,000 bytes');
  Check(Rules('[]' + big) <> '');
  wide := '';
  for i := 1 to 200 do
    wide := FormatUtf8('%{"path":"note","op":"nonempty"},', [wide]);
  Check(Rules('[' + wide + '{"path":"note","op":"nonempty"}]') <> '', 'too many');
  big := '';
  for i := 1 to 3000 do
    big := big + '{"label":"abcdefghijklmnopqrstuvwxyz","qty":1},';
  Check(Answer('{"invoice":{"total":1,"lines":[' + big +
    '{"label":"a"}]},"ok":true}') = '', 'a long answer is one');
  wide := '';
  for i := 1 to 5000 do
    wide := FormatUtf8('%"k%":1,', [wide, i]);
  Check(CheckAgentOutput(Policy('{"type":"object"}'), '{' + wide + '"z":1}',
    value) <> '', 'too many properties');
end;

procedure TTestAgentOutput.Prompt;
var
  text: RawUtf8;
begin
  text := AgentOutputPrompt(Policy(INVOICE));
  Check(Pos('JSON', text) > 0);
  Check(Pos('"additionalProperties":false', text) > 0, 'the schema is given');
  Check(Pos('currency', text) > 0);
  text := AgentOutputPrompt(Policy(INVOICE,
    '[{"path":"invoice.total","op":"gte","value":0},{"path":"note","op":"nonempty"}]', 2));
  Check(Pos('invoice.total', text) > 0, 'the rules are given');
  Check(Pos('note', text) > 0);
  // the same words for the same policy: a cached prompt stays one
  CheckEqual(text, AgentOutputPrompt(Policy(INVOICE,
    '[{"path":"invoice.total","op":"gte","value":0},{"path":"note","op":"nonempty"}]', 2)));
  // nothing is asked in the name of a wrong policy
  CheckEqual(AgentOutputPrompt(Policy('{"type":"array"}')), '');
  CheckEqual(AgentOutputPrompt(Policy(INVOICE, '[{"path":"x","op":"nonempty"}]')), '');
end;

end.
