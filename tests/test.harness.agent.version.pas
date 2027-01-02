/// regression tests of the stored agents and of their versions
unit test.harness.agent.version;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.test,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.graph.value,
  harness.dom.agent.definition,
  harness.dom.agent.version,
  harness.app.agent.version,
  harness.infra.store.orm;

type
  /// what is asked of a TAgentWriter, when only its refusal matters
  TAgentCall = (
    acApprove,
    acPublish,
    acRestore,
    acResolve);

  /// the stored agents: their definition, their versions and who sees them
  TTestAgentVersion = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fWriter: TAgentWriter;
    procedure Open(const aFileName: TFileName = '');
    procedure Close;
    /// an agent which is only a model, and what it is told
    function Sample(const aModel: RawUtf8; const aPrompt: RawUtf8 = ''): variant;
    /// what is refused of a definition, in one text - '' if it is valid
    function Problems(const aJson: RawUtf8): RawUtf8;
    /// what EGraph said when a definition was saved - '' if it was
    function Refusal(const aUser, aName: RawUtf8; const aDefinition: variant;
      aBase: integer): RawUtf8;
    /// what EGraph said of another call - '' if it was done
    function RefusedCall(aCall: TAgentCall; const aUser, aName: RawUtf8;
      aVersion: integer; aBase: integer = 0): RawUtf8;
    /// the model of what LoadAgent or Resolve gave - '' for null
    function ModelOf(const aRow: variant): RawUtf8;
    /// save, approve and publish: returns the version
    function Released(const aUser, aName, aModel: RawUtf8;
      aBase: integer): integer;
    /// the stored files of a harness of our own agents
    function HarnessFiles(aSubAgent, aValid: boolean): RawUtf8;
  published
    procedure Definitions;
    procedure Serialization;
    procedure Drafts;
    procedure StaleBase;
    procedure Restoring;
    procedure OldVersions;
    procedure Owners;
    procedure NamedSecrets;
    procedure Harnesses;
    procedure BothOrNone;
    procedure ManyWriters;
    procedure Restart;
  end;


implementation

const
  EDITH = 'edith';
  BOB = 'bob';
  /// a key of no provider, in the form of a real one
  FAKE_KEY = 'sk-test-00000000000000000000';


{ TTestAgentVersion }

procedure TTestAgentVersion.Open(const aFileName: TFileName);
begin
  fDb := THarnessDatabase.Create(aFileName);
  fWriter := TAgentWriter.Create(fDb.AgentVersions, fDb.Trees);
end;

procedure TTestAgentVersion.Close;
begin
  FreeAndNil(fWriter);
  FreeAndNil(fDb);
end;

function TTestAgentVersion.Sample(const aModel, aPrompt: RawUtf8): variant;
begin
  result := _ObjFast(['model', aModel, 'systemPrompt', aPrompt]);
end;

function TTestAgentVersion.Problems(const aJson: RawUtf8): RawUtf8;
begin
  result := RawUtf8ArrayToCsv(fWriter.ValidateAgent(
    _Json(aJson, JSON_FAST_FLOAT)), '; ');
end;

function TTestAgentVersion.Refusal(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer): RawUtf8;
begin
  result := '';
  try
    fWriter.SaveAgentVersion(aUser, aName, aDefinition, aBase);
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

function TTestAgentVersion.RefusedCall(aCall: TAgentCall; const aUser,
  aName: RawUtf8; aVersion, aBase: integer): RawUtf8;
begin
  result := '';
  try
    case aCall of
      acApprove:
        fWriter.ApproveAgentVersion(aUser, aName, aVersion);
      acPublish:
        fWriter.PublishAgent(aUser, aName, aVersion);
      acRestore:
        fWriter.RestoreAgentVersion(aUser, aName, aVersion, aBase);
      acResolve:
        fWriter.Resolve(aUser, aName, aVersion);
    end;
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

function TTestAgentVersion.ModelOf(const aRow: variant): RawUtf8;
begin
  result := _Safe(aRow)^.O['definition']^.U['model'];
end;

function TTestAgentVersion.Released(const aUser, aName, aModel: RawUtf8;
  aBase: integer): integer;
begin
  result := fWriter.SaveAgentVersion(aUser, aName, Sample(aModel), aBase);
  fWriter.ApproveAgentVersion(aUser, aName, result);
  fWriter.PublishAgent(aUser, aName, result);
end;

function TTestAgentVersion.HarnessFiles(aSubAgent,
  aValid: boolean): RawUtf8;
var
  tree: TFileTree;
begin
  tree := TFileTree.Create;
  try
    tree.Write('systemprompt.md', 'Be careful. When a contract is asked, ' +
      'load the `lease` skill.');
    if aValid then
      tree.Write('skills/lease/SKILL.md', '---'#10'name: lease'#10 +
        'description: drafts a lease'#10'---'#10'Ask for both parties.')
    else
      // a skill which would be dropped when it is loaded
      tree.Write('skills/lease/SKILL.md', 'Ask for both parties.');
    if aSubAgent then
      tree.Write('sub_agents/checker/AGENT.md', '---'#10'mode: subagent'#10 +
        'description: checks a lease'#10'---'#10'Read it twice.');
    result := fDb.Trees.SaveTree(tree);
  finally
    tree.Free;
  end;
end;

procedure TTestAgentVersion.Definitions;
begin
  Open;
  try
    // only a model is needed
    CheckEqual(Problems('{"model":"m"}'), '');
    Check(Problems('{}') <> '', 'no model');
    Check(Problems('{"model":""}') <> '');
    Check(Problems('{"model":"  "}') <> '');
    Check(Problems('"m"') <> '', 'not an object');
    Check(Problems('[{"model":"m"}]') <> '');
    Check(Problems('null') <> '');
    // every member at once
    CheckEqual(Problems('{"description":"d","model":"m","systemPrompt":' +
      '"Be brief.\nAnd kind.","harness":"","allowSubAgents":false,' +
      '"write":true,"maxTurns":1,"maxUsd":0.25,"timeoutMs":60000,' +
      '"provider":"","providerUrl":"","providerKey":""}'), '');
    // nothing which a definition does not have: who owns it and what state it
    // is in are never said by who writes it
    Check(Problems('{"model":"m","owner":"edith"}') <> '');
    Check(Problems('{"model":"m","user":"edith"}') <> '');
    Check(Problems('{"model":"m","approved":true}') <> '');
    Check(Problems('{"model":"m","published":1}') <> '');
    Check(Problems('{"model":"m","version":3}') <> '');
    Check(Problems('{"model":"m","name":"other"}') <> '');
    // nor a program, a tool, or a right to run commands
    Check(Problems('{"model":"m","program":"claude"}') <> '');
    Check(Problems('{"model":"m","account":"~/.claude"}') <> '');
    Check(Problems('{"model":"m","mcpUrl":"https://tools.example"}') <> '');
    Check(Problems('{"model":"m","mcpTools":"sum"}') <> '');
    Check(Problems('{"model":"m","allowRun":true}') <> '');
    Check(Problems('{"model":"m","localModel":"a.gguf"}') <> '');
    Check(Problems('{"model":"m","Model":"n"}') <> '', 'a name is exact');
    Check(Problems('{"model":"m","model":"n"}') <> '', 'twice');
    // each member has its type
    Check(Problems('{"model":7}') <> '');
    Check(Problems('{"model":"m","description":1}') <> '');
    Check(Problems('{"model":"m","systemPrompt":null}') <> '');
    Check(Problems('{"model":"m","systemPrompt":["a"]}') <> '');
    Check(Problems('{"model":"m","harness":5}') <> '');
    Check(Problems('{"model":"m","write":"true"}') <> '');
    Check(Problems('{"model":"m","write":1}') <> '');
    Check(Problems('{"model":"m","allowSubAgents":0}') <> '');
    Check(Problems('{"model":"m","maxTurns":"20"}') <> '');
    Check(Problems('{"model":"m","maxTurns":2.5}') <> '');
    Check(Problems('{"model":"m","maxTurns":true}') <> '');
    Check(Problems('{"model":"m","maxUsd":"1"}') <> '');
    Check(Problems('{"model":"m","maxUsd":false}') <> '');
    Check(Problems('{"model":"m","timeoutMs":1.5}') <> '');
    Check(Problems('{"model":"m","provider":3}') <> '');
    // what it may consume has an end
    CheckEqual(Problems(FormatUtf8('{"model":"m","maxTurns":%,"maxUsd":%,' +
      '"timeoutMs":%}', [AGENT_MAX_TURNS, AGENT_MAX_USD,
      AGENT_MAX_TIMEOUT_MS])), '');
    Check(Problems('{"model":"m","maxTurns":0}') <> '', 'no limit is none');
    Check(Problems('{"model":"m","maxTurns":-1}') <> '');
    Check(Problems(FormatUtf8('{"model":"m","maxTurns":%}',
      [AGENT_MAX_TURNS + 1])) <> '');
    Check(Problems('{"model":"m","maxUsd":-0.01}') <> '');
    Check(Problems('{"model":"m","maxUsd":1000000000}') <> '');
    Check(Problems('{"model":"m","maxUsd":1e300}') <> '');
    Check(Problems('{"model":"m","timeoutMs":-1}') <> '');
    Check(Problems(FormatUtf8('{"model":"m","timeoutMs":%}',
      [Int64(AGENT_MAX_TIMEOUT_MS) + 1])) <> '');
    // a definition is the same wherever it is used: it names no other value
    Check(Problems('{"model":"{{in.model}}"}') <> '');
    Check(Problems('{"model":"m","systemPrompt":"Say {{secret.KEY}}"}') <> '');
    Check(Problems('{"model":"m","description":"{{in}}"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"{{in.key}}"}') <> '');
    // what is one line is one line
    Check(Problems('{"model":"a\nb"}') <> '');
    Check(Problems('{"model":"m","description":"a\u0001b"}') <> '');
    Check(Problems('{"model":"m","systemPrompt":"a\u0001b"}') <> '');
    CheckEqual(Problems('{"model":"m","systemPrompt":"a\r\n\tb"}'), '');
    // a local provider can only be given a model file by name
    CheckEqual(Problems('{"model":"tiny.gguf","provider":"this computer"}'), '');
    Check(Problems('{"model":"../tiny.gguf","provider":"this computer"}') <> '');
    CheckEqual(Problems('{"model":"m","provider":"the default one"}'), '');
    CheckEqual(Problems('{"model":"m","provider":"anthropic"}'), '');
    CheckEqual(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"ANTHROPIC_KEY"}'), '');
    CheckEqual(Problems('{"model":"m","provider":"openai compatible",' +
      '"providerUrl":"https://llm.example/v1","providerKey":"LLM_KEY"}'), '');
    CheckEqual(Problems('{"model":"m","provider":"openai compatible",' +
      '"providerUrl":"http://127.0.0.1:8080/v1"}'), '');
    Check(Problems('{"model":"m","provider":"this computer"}') <> '');
    Check(Problems('{"model":"m","provider":"mistral"}') <> '');
    Check(Problems('{"model":"m","provider":"Anthropic"}') <> '');
    Check(Problems('{"model":"m","providerUrl":"https://llm.example"}') <> '',
      'an address, and no provider');
    Check(Problems('{"model":"m","providerKey":"LLM_KEY"}') <> '');
    Check(Problems('{"model":"m","provider":"the default one",' +
      '"providerKey":"LLM_KEY"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerUrl":' +
      '"ftp://llm.example"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerUrl":' +
      '"llm.example"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerUrl":' +
      '"https://user:pass@llm.example"}') <> '');
    // what it is told is its text, or its harness
    Check(Problems('{"model":"m","harness":"abc"}') <> '', 'not a hash');
    Check(Problems(FormatUtf8('{"model":"m","harness":"%"}',
      [RawUtf8OfChar('G', 64)])) <> '');
    Check(Problems(FormatUtf8('{"model":"m","systemPrompt":"Be brief.",' +
      '"harness":"%"}', [HarnessFiles(false, true)])) <> '', 'both');
    // the domain alone says the same of what needs no store
    Check(ValidateAgentDefinition(_Json('{"model":"m"}', JSON_FAST_FLOAT)) = nil);
    Check(ValidateAgentDefinition(_Json('{"model":"m","owner":"x"}',
      JSON_FAST_FLOAT)) <> nil);
    // the name of an agent
    Check(IsAgentName('a'));
    Check(IsAgentName('Lease-writer_2.1'));
    Check(IsAgentName(RawUtf8OfChar('a', AGENT_NAME_MAX)));
    Check(not IsAgentName(''));
    Check(not IsAgentName(RawUtf8OfChar('a', AGENT_NAME_MAX + 1)));
    Check(not IsAgentName('a b'));
    Check(not IsAgentName('a/b'));
    Check(not IsAgentName('.a'));
    Check(not IsAgentName('-a'));
    Check(not IsAgentName('{{a}}'));
    Check(not IsAgentName('a'#10));
    Check(not IsAgentName('d'#$C3#$A9'part'));
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.Serialization;
var
  row, all, def: variant;
  d: PDocVariantData;
  f: TAgentField;
  text: RawUtf8;
  usd: double;
begin
  Open;
  try
    // what is not said has its default, and each member its place
    CheckEqual(fWriter.SaveAgentVersion('', 'a', _Json('{"model":" m ",' +
      '"provider":"the default one"}', JSON_FAST_FLOAT), 0), 1);
    row := fWriter.LoadAgent('', 'a', 0);
    CheckEqual(_Safe(row)^.Count, 7);
    CheckEqual(_Safe(row)^.Names[0], 'name');
    CheckEqual(_Safe(row)^.Names[1], 'version');
    CheckEqual(_Safe(row)^.Names[2], 'approved');
    CheckEqual(_Safe(row)^.Names[3], 'published');
    CheckEqual(_Safe(row)^.Names[4], 'description');
    CheckEqual(_Safe(row)^.Names[5], 'definition');
    CheckEqual(_Safe(row)^.Names[6], 'origin');
    CheckEqual(_Safe(row)^.U['origin'], 'editor');
    CheckEqual(_Safe(row)^.U['name'], 'a');
    CheckEqual(_Safe(row)^.I['version'], 1);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 0);
    d := _Safe(row)^.O['definition'];
    CheckEqual(d^.Count, ord(high(TAgentField)) + 1);
    for f := low(TAgentField) to high(TAgentField) do
      CheckEqual(d^.Names[ord(f)], AGENT_FIELDS[f]);
    CheckEqual(d^.U['model'], 'm', 'trimmed');
    CheckEqual(d^.U['systemPrompt'], '');
    CheckEqual(d^.U['harness'], '');
    Check(not d^.B['write']);
    Check(not d^.B['allowSubAgents']);
    CheckEqual(d^.I['maxTurns'], 20);
    CheckEqual(d^.I['timeoutMs'], 0);
    CheckEqual(d^.U['provider'], '', 'the default one is none');
    CheckEqual(d^.U['providerUrl'], '');
    CheckEqual(d^.U['providerKey'], '');
    // saved again as it was read, it is the same version
    def := _Safe(row)^.Values[5];
    CheckEqual(fWriter.SaveAgentVersion('', 'a', def, 1), 1);
    CheckEqual(fWriter.SaveAgentVersion('', 'a', _Json('{"model":"m"}',
      JSON_FAST_FLOAT), 1), 1);
    CheckEqual(_Safe(fWriter.ListAgentVersions('', 'a'))^.Count, 1);
    // a number and a text of any language are the same once kept
    text := 'd'#$C3#$A9'part "ici" '#$E6#$97#$A5' }'#10'\';
    CheckEqual(fWriter.SaveAgentVersion('', 'a', _ObjFast([
      'description', ' d'#$C3#$A9'crit ',
      'model', 'm',
      'systemPrompt', text,
      'write', true,
      'maxTurns', 7,
      'maxUsd', 0.125,
      'timeoutMs', 90000,
      'provider', 'openai compatible',
      'providerUrl', 'https://llm.example/v1',
      'providerKey', 'LLM_KEY']), 1), 2);
    row := fWriter.LoadAgent('', 'a', 2);
    CheckEqual(_Safe(row)^.U['description'], 'd'#$C3#$A9'crit');
    d := _Safe(row)^.O['definition'];
    CheckEqual(d^.U['description'], 'd'#$C3#$A9'crit');
    CheckEqual(d^.U['systemPrompt'], text);
    Check(d^.B['write']);
    CheckEqual(d^.I['maxTurns'], 7);
    CheckEqual(d^.I['timeoutMs'], 90000);
    usd := 0;
    Check(VariantToDouble(d^.Values[ord(afMaxUsd)], usd));
    Check(abs(usd - 0.125) < 1E-12);
    CheckEqual(d^.U['provider'], 'openai compatible');
    CheckEqual(d^.U['providerUrl'], 'https://llm.example/v1');
    CheckEqual(d^.U['providerKey'], 'LLM_KEY');
    def := _Safe(row)^.Values[5];
    CheckEqual(fWriter.SaveAgentVersion('', 'a', def, 2), 2, 'as it was read');
    // a list has no definition
    all := fWriter.ListAgentDefinitions('');
    CheckEqual(_Safe(all)^.Count, 1);
    d := _Safe(_Safe(all)^.Values[0]);
    CheckEqual(d^.Count, 5);
    CheckEqual(d^.U['name'], 'a');
    CheckEqual(d^.I['version'], 2);
    Check(not d^.B['approved']);
    CheckEqual(d^.I['published'], 0);
    CheckEqual(d^.U['description'], 'd'#$C3#$A9'crit');
    Check(d^.GetValueIndex('definition') < 0);
    all := fWriter.ListAgentVersions('', 'a');
    CheckEqual(_Safe(all)^.Count, 2);
    d := _Safe(_Safe(all)^.Values[0]);
    CheckEqual(d^.Count, 7);
    CheckEqual(d^.U['origin'], 'editor');
    Check(not d^.B['wasPublished']);
    CheckEqual(d^.U['name'], 'a');
    CheckEqual(d^.I['version'], 2, 'last one first');
    CheckEqual(d^.U['description'], 'd'#$C3#$A9'crit');
    Check(d^.GetValueIndex('definition') < 0);
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.I['version'], 1);
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.U['description'], '');
    // nothing of what is unknown
    Check(VarIsNull(fWriter.LoadAgent('', 'b', 0)));
    Check(VarIsNull(fWriter.LoadAgent('', 'a', 3)));
    Check(VarIsNull(fWriter.LoadAgent('', 'a', -1)));
    Check(VarIsNull(fWriter.LoadAgent('', 'a b', 0)));
    CheckEqual(_Safe(fWriter.ListAgentVersions('', 'b'))^.Count, 0);
    CheckEqual(_Safe(fWriter.ListAgentVersions('', ''))^.Count, 0);
    // each agent has its own numbers, whatever the case of its name
    CheckEqual(fWriter.SaveAgentVersion('', 'h', Sample('one'), 0), 1);
    CheckEqual(fWriter.SaveAgentVersion('', 'H', Sample('two'), 1), 2);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(''))^.Count, 2);
    CheckEqual(ModelOf(fWriter.LoadAgent('', 'H', 1)), 'one');
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.Drafts;
var
  row, all: variant;
begin
  Open;
  try
    // what is written is a draft: nothing uses it
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m1'), 0), 1);
    row := fWriter.LoadAgent(EDITH, 'a', 0);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 0);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 1)));
    Check(RefusedCall(acPublish, EDITH, 'a', 1) <> '', 'a draft is not published');
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 0)));
    // approved is not published
    fWriter.ApproveAgentVersion(EDITH, 'a', 1);
    row := fWriter.LoadAgent(EDITH, 'a', 0);
    Check(_Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 0);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 1)));
    fWriter.PublishAgent(EDITH, 'a', 1);
    row := fWriter.Resolve(EDITH, 'a', 0);
    CheckEqual(ModelOf(row), 'm1');
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(_Safe(row)^.I['published'], 1);
    Check(_Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.Count, 7, 'as LoadAgent gives it');
    // what is written next is a draft again, and what is published stays
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m2'), 1), 2);
    row := fWriter.LoadAgent(EDITH, 'a', 0);
    CheckEqual(_Safe(row)^.I['version'], 2);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 1);
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm1');
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 2)));
    CheckEqual(_Safe(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Values[0])^.
      I['published'], 1);
    // only the last version is approved or published
    Check(RefusedCall(acApprove, EDITH, 'a', 1) <> '');
    Check(RefusedCall(acApprove, EDITH, 'a', 3) <> '');
    Check(RefusedCall(acApprove, EDITH, 'a', 0) <> '');
    Check(RefusedCall(acPublish, EDITH, 'a', 1) <> '');
    Check(RefusedCall(acPublish, EDITH, 'a', 3) <> '');
    Check(RefusedCall(acPublish, EDITH, 'a', 2) <> '', 'still a draft');
    Check(not _Safe(fWriter.LoadAgent(EDITH, 'a', 2))^.B['approved']);
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm1');
    fWriter.ApproveAgentVersion(EDITH, 'a', 2);
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm1', 'not yet');
    fWriter.PublishAgent(EDITH, 'a', 2);
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm2');
    // again is nothing more
    fWriter.ApproveAgentVersion(EDITH, 'a', 2);
    fWriter.PublishAgent(EDITH, 'a', 2);
    all := fWriter.ListAgentVersions(EDITH, 'a');
    CheckEqual(_Safe(all)^.Count, 2);
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.I['version'], 2);
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.I['published'], 2);
    Check(_Safe(_Safe(all)^.Values[0])^.B['approved']);
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.I['version'], 1);
    Check(_Safe(_Safe(all)^.Values[1])^.B['approved']);
    Check(_Safe(_Safe(all)^.Values[1])^.B['wasPublished']);
    // the same definition saved again keeps what it is
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m2'), 2), 2);
    Check(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.B['approved']);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.StaleBase;
var
  said: RawUtf8;
begin
  Open;
  try
    // an agent which should not be there yet
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('one'), 0), 1);
    said := Refusal(EDITH, 'a', Sample('refused'), 0);
    CheckEqual(said, '[a] changed: it is at version 1, and version 0 was ' +
      'read. Load it again before writing it');
    // two writers which read the same version: the second one is refused
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('two'), 1), 2);
    Check(PosEx('at version 2, and version 1 was read',
      Refusal(EDITH, 'a', Sample('refused'), 1)) > 0);
    Check(PosEx('at version 2, and version 3 was read',
      Refusal(EDITH, 'a', Sample('refused'), 3)) > 0);
    // nobody writes over what it did not read
    Check(Refusal(EDITH, 'a', Sample('refused'), -1) <> '');
    // the same definition, but from an old version
    Check(Refusal(EDITH, 'a', Sample('two'), 1) <> '');
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'a', 0)), 'two',
      'nothing was written');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 2);
    // a version of an agent which is not there
    CheckEqual(Refusal(EDITH, 'new', Sample('m'), 1), 'Unknown agent [new]');
    Check(VarIsNull(fWriter.LoadAgent(EDITH, 'new', 0)));
    // a restore too says what it read
    Check(RefusedCall(acRestore, EDITH, 'a', 1, 1) <> '');
    Check(RefusedCall(acRestore, EDITH, 'a', 1, -1) <> '');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 2);
    // what is not valid is no version
    Check(Refusal(EDITH, 'a', _Json('{"model":""}', JSON_FAST_FLOAT), 2) <> '');
    Check(Refusal(EDITH, 'a', _Json('{"model":"m","owner":"bob"}',
      JSON_FAST_FLOAT), 2) <> '');
    Check(Refusal(EDITH, 'a', 'm', 2) <> '');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 2);
    // nor what has no name
    Check(Refusal(EDITH, '', Sample('m'), 0) <> '');
    Check(Refusal(EDITH, 'a/b', Sample('m'), 0) <> '');
    Check(Refusal(EDITH, ' a', Sample('m'), 0) <> '');
    Check(Refusal(EDITH, 'a b', Sample('m'), 0) <> '');
    Check(Refusal(EDITH, '{{a}}', Sample('m'), 0) <> '');
    Check(Refusal(EDITH, RawUtf8OfChar('a', AGENT_NAME_MAX + 1), Sample('m'),
      0) <> '');
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Count, 1);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.Restoring;
var
  row: variant;
begin
  Open;
  try
    CheckEqual(Released(EDITH, 'a', 'm1', 0), 1);
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m2'), 1), 2);
    // what it was is written again: a new version, and a draft
    CheckEqual(fWriter.RestoreAgentVersion(EDITH, 'a', 1, 2), 3);
    row := fWriter.LoadAgent(EDITH, 'a', 0);
    CheckEqual(_Safe(row)^.I['version'], 3);
    CheckEqual(ModelOf(row), 'm1');
    Check(not _Safe(row)^.B['approved'], 'to be approved again');
    CheckEqual(_Safe(row)^.I['published'], 1);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 3)));
    // and the others are what they were
    row := fWriter.LoadAgent(EDITH, 'a', 1);
    CheckEqual(ModelOf(row), 'm1');
    Check(_Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'a', 2)), 'm2');
    Check(not _Safe(fWriter.LoadAgent(EDITH, 'a', 2))^.B['approved']);
    // the last one restored is a version too
    CheckEqual(fWriter.RestoreAgentVersion(EDITH, 'a', 3, 3), 4);
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 4);
    // what is not there is not restored
    Check(RefusedCall(acRestore, EDITH, 'a', 9, 4) <> '');
    Check(RefusedCall(acRestore, EDITH, 'a', 0, 4) <> '');
    CheckEqual(RefusedCall(acRestore, EDITH, 'ghost', 1, 0), 'Unknown agent [ghost]');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 4);
    // it is published as any other one
    fWriter.ApproveAgentVersion(EDITH, 'a', 4);
    fWriter.PublishAgent(EDITH, 'a', 4);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'a', 0))^.I['version'], 4);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.OldVersions;
var
  row: variant;
begin
  Open;
  try
    CheckEqual(Released(EDITH, 'a', 'm1', 0), 1);
    CheckEqual(Released(EDITH, 'a', 'm2', 1), 2);
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m3'), 2), 3);
    // with no number, what is published now
    row := fWriter.Resolve(EDITH, 'a', 0);
    CheckEqual(_Safe(row)^.I['version'], 2);
    CheckEqual(ModelOf(row), 'm2');
    // who named a version which was published still has it
    row := fWriter.Resolve(EDITH, 'a', 1);
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(ModelOf(row), 'm1');
    CheckEqual(_Safe(row)^.I['published'], 2, 'what is published now');
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 2)), 'm2');
    // but never one which was not
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 3)), 'a draft');
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 4)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', -1)));
    fWriter.ApproveAgentVersion(EDITH, 'a', 3);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 3)), 'approved only');
    // a version which was approved and replaced before it was published
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m4'), 3), 4);
    Check(RefusedCall(acPublish, EDITH, 'a', 3) <> '');
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 3)));
    CheckEqual(Released(EDITH, 'a', 'm5', 4), 5);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 3)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 4)));
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm5');
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 1)), 'm1');
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 2)), 'm2');
    // what a version is never changes, whatever is asked of the store
    try
      fDb.Orm.Execute('update AgentVersion set Definition=''{"model":"x"}''');
    except
      on Exception do
        ;
    end;
    try
      fDb.Orm.Execute('update AgentVersion set Number=Number+10');
    except
      on Exception do
        ;
    end;
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 1)), 'm1');
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'a', 4)), 'm4');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 5);
    // nothing of an agent which is not there
    Check(VarIsNull(fWriter.Resolve(EDITH, 'ghost', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a b', 0)));
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.Owners;
const
  // another user, whose name only differs by an accent
  ACCENT: RawUtf8 = #$C3#$A9'dith';
var
  users: TRawUtf8DynArray;
  i: PtrInt;
begin
  Open;
  try
    CheckEqual(Released(EDITH, 'helper', 'hers', 0), 1);
    // nobody else has it: neither an administrator, nor a program with no user
    users := TRawUtf8DynArrayFrom([BOB, 'admin', 'administrator', 'root',
      'local', '', ACCENT, 'edith ', 'edit', 'edithe', '%', '*']);
    for i := 0 to high(users) do
    begin
      CheckEqual(_Safe(fWriter.ListAgentDefinitions(users[i]))^.Count, 0);
      CheckEqual(_Safe(fWriter.ListAgentVersions(users[i], 'helper'))^.Count, 0);
      Check(VarIsNull(fWriter.LoadAgent(users[i], 'helper', 0)));
      Check(VarIsNull(fWriter.LoadAgent(users[i], 'helper', 1)));
      Check(VarIsNull(fWriter.Resolve(users[i], 'helper', 0)));
      Check(VarIsNull(fWriter.Resolve(users[i], 'helper', 1)));
      // and it is as an agent which nobody has
      CheckEqual(RefusedCall(acApprove, users[i], 'helper', 1),
        'Unknown agent [helper]');
      CheckEqual(RefusedCall(acPublish, users[i], 'helper', 1),
        'Unknown agent [helper]');
      CheckEqual(RefusedCall(acRestore, users[i], 'helper', 1, 1),
        'Unknown agent [helper]');
      CheckEqual(Refusal(users[i], 'helper', Sample('theirs'), 1),
        'Unknown agent [helper]');
      CheckEqual(RefusedCall(acApprove, users[i], 'ghost', 1),
        'Unknown agent [ghost]');
      CheckEqual(Refusal(users[i], 'ghost', Sample('theirs'), 1),
        'Unknown agent [ghost]');
    end;
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'helper', 0)), 'hers');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'helper'))^.Count, 1);
    // each one has its own agents, of any name
    CheckEqual(fWriter.SaveAgentVersion(BOB, 'helper', Sample('his'), 0), 1,
      'the name is not taken');
    CheckEqual(fWriter.SaveAgentVersion('', 'helper', Sample('nobody'), 0), 1);
    CheckEqual(fWriter.SaveAgentVersion(ACCENT, 'helper', Sample('accent'), 0), 1);
    CheckEqual(fWriter.SaveAgentVersion(BOB, 'helper', Sample('his two'), 1), 2);
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'helper', 0)), 'hers');
    CheckEqual(ModelOf(fWriter.LoadAgent(BOB, 'helper', 0)), 'his two');
    CheckEqual(ModelOf(fWriter.LoadAgent('', 'helper', 0)), 'nobody');
    CheckEqual(ModelOf(fWriter.LoadAgent(ACCENT, 'helper', 0)), 'accent');
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'helper', 0))^.I['version'], 1);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Count, 1);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(BOB))^.Count, 1);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(''))^.Count, 1);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(ACCENT))^.Count, 1);
    // what one publishes is not what another one uses
    Check(VarIsNull(fWriter.Resolve(BOB, 'helper', 0)));
    Check(VarIsNull(fWriter.Resolve(BOB, 'helper', 1)), 'hers was published');
    Check(RefusedCall(acApprove, BOB, 'helper', 1) <> '', 'his last one is 2');
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'helper', 0)), 'hers');
    // the name of a user has no case, as where it logs in
    CheckEqual(ModelOf(fWriter.LoadAgent('Edith', 'helper', 0)), 'hers');
    CheckEqual(ModelOf(fWriter.Resolve('EDITH', 'helper', 0)), 'hers');
    CheckEqual(fWriter.SaveAgentVersion('EDITH', 'other', Sample('m'), 0), 1);
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Count, 2);
    // a row of an agent says nothing of who has it
    Check(_Safe(fWriter.LoadAgent(EDITH, 'helper', 0))^.
      GetValueIndex('owner') < 0);
    Check(PosEx(EDITH, VariantSaveJson(fWriter.ListAgentDefinitions(EDITH)))
      = 0);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.NamedSecrets;
var
  said, stored: RawUtf8;
  raw: TRawUtf8DynArray;
begin
  Open;
  try
    // the key of a provider is the name of a stored secret, as for a node
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', _ObjFast([
      'model', 'm',
      'provider', 'anthropic',
      'providerKey', 'ANTHROPIC_KEY']), 0), 1);
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.O['definition']^.
      U['providerKey'], 'ANTHROPIC_KEY');
    CheckEqual(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"my.key-2_b"}'), '');
    // never what looks like the key itself
    said := Refusal(EDITH, 'a', _ObjFast([
      'model', 'm',
      'provider', 'anthropic',
      'providerKey', FAKE_KEY]), 1);
    Check(said <> '');
    CheckEqual(PosEx(FAKE_KEY, said), 0, 'a refusal never repeats it');
    CheckEqual(PosEx('0000', said), 0);
    Check(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"two words"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"#own.key"}') <> '');
    Check(Problems('{"model":"m","provider":"anthropic","providerKey":' +
      '"a/b"}') <> '');
    Check(Problems(FormatUtf8('{"model":"m","provider":"anthropic",' +
      '"providerKey":"%"}', [RawUtf8OfChar('k', 101)])) <> '');
    said := Refusal(EDITH, FAKE_KEY, Sample('m'), 0);
    Check(said <> '');
    CheckEqual(PosEx(FAKE_KEY, said), 0);
    // nor anywhere else
    Check(Problems(FormatUtf8('{"model":"%"}', [FAKE_KEY])) <> '');
    Check(Problems(FormatUtf8('{"model":"m","description":"with %"}',
      [FAKE_KEY])) <> '');
    Check(Problems(FormatUtf8('{"model":"m","systemPrompt":"Call it with ' +
      'the key %."}', [FAKE_KEY])) <> '');
    Check(Problems('{"model":"m","systemPrompt":"Send\nAuthorization: ' +
      'Bearer abcdefghij0123456789abcdef\nto it."}') <> '');
    Check(Problems('{"model":"m","provider":"openai compatible",' +
      '"providerUrl":"https://llm.example/v1?key=abcdef123456"}') <> '');
    said := Problems(FormatUtf8('{"model":"m","systemPrompt":"Use %"}',
      [FAKE_KEY]));
    CheckEqual(PosEx(FAKE_KEY, said), 0);
    // a sentence about a secret is not one
    CheckEqual(Problems('{"model":"m","systemPrompt":"Never repeat a ' +
      'password. A token: what a server gives once you are known."}'), '');
    // nothing of it was stored
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 1);
    raw := nil;
    fDb.Orm.OneFieldValues(TOrmAgentVersion, 'Definition', '1=1', raw);
    stored := RawUtf8ArrayToCsv(raw, #10);
    Check(PosEx('ANTHROPIC_KEY', stored) > 0);
    CheckEqual(PosEx(FAKE_KEY, stored), 0);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.Harnesses;
var
  plain, subs, bad, other, unknown, said: RawUtf8;
  tree: TFileTree;
begin
  Open;
  try
    plain := HarnessFiles(false, true);
    subs := HarnessFiles(true, true);
    bad := HarnessFiles(false, false);
    // the files of a harness of our own agents, and nothing else
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', _ObjFast([
      'model', 'm', 'harness', plain]), 0), 1);
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.O['definition']^.
      U['harness'], plain);
    // its sub-agents have to be allowed
    Check(Refusal(EDITH, 'a', _ObjFast(['model', 'm', 'harness', subs]),
      1) <> '');
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', _ObjFast([
      'model', 'm', 'harness', subs, 'allowSubAgents', true]), 1), 2);
    // and what it has is what an agent can be made from
    Check(Refusal(EDITH, 'a', _ObjFast(['model', 'm', 'harness', bad]),
      2) <> '');
    // any other stored files are as files which are not there: what a run
    // left, or what another user works on, is never told to an agent
    tree := TFileTree.Create;
    try
      tree.Write('systemprompt.md', 'Be careful.');
      tree.Write('notes/private.txt', 'what a run of somebody left');
      other := fDb.Trees.SaveTree(tree);
      tree.Clear;
      CheckEqual(length(fDb.Trees.SaveTree(tree)), 64, 'no file at all');
      unknown := RawUtf8OfChar('0', 64);
      said := Refusal(EDITH, 'b', _ObjFast(['model', 'm', 'harness',
        unknown]), 0);
      Check(said <> '');
      CheckEqual(Refusal(EDITH, 'b', _ObjFast(['model', 'm', 'harness',
        other]), 0), said, 'the same refusal');
      CheckEqual(Refusal(EDITH, 'b', _ObjFast(['model', 'm', 'harness',
        fDb.Trees.SaveTree(tree)]), 0), said);
      CheckEqual(PosEx('private', said), 0);
      CheckEqual(PosEx(unknown, said), 0);
      Check(Problems(FormatUtf8('{"model":"m","harness":"%"}', [other])) <> '');
      CheckEqual(Problems(FormatUtf8('{"model":"m","harness":"%"}', [plain])),
        '');
    finally
      tree.Free;
    end;
    Check(VarIsNull(fWriter.LoadAgent(EDITH, 'b', 0)));
    // it is checked again when the agent is used
    fWriter.ApproveAgentVersion(EDITH, 'a', 2);
    fWriter.PublishAgent(EDITH, 'a', 2);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'a', 0))^.O['definition']^.
      U['harness'], subs);
    Check(fDb.Orm.Execute(FormatUtf8('delete from TreeManifest where Hash=''%''',
      [subs])));
    said := RefusedCall(acResolve, EDITH, 'a', 0);
    Check(said <> '', 'its files are not there any more');
    CheckEqual(PosEx(subs, said), 0);
    Check(RefusedCall(acResolve, EDITH, 'a', 2) <> '');
    // who only reads it still does
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.I['version'], 2);
    // and it is not restored either
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m'), 2), 3);
    Check(RefusedCall(acRestore, EDITH, 'a', 2, 3) <> '');
    CheckEqual(fWriter.RestoreAgentVersion(EDITH, 'a', 1, 3), 4);
  finally
    Close;
  end;
end;

procedure TTestAgentVersion.BothOrNone;

  procedure Fails(const aName: RawUtf8; aBase: integer);
  begin
    try
      fWriter.SaveAgentVersion(EDITH, aName, Sample('lost'), aBase);
      Check(false, 'not stored');
    except
      on EHarnessStore do
        ;
    end;
  end;

begin
  Open;
  try
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('one'), 0), 1);
    // no version can be stored any more: the agent is not changed without it
    Check(fDb.Orm.Execute('create trigger NoVersion before insert on ' +
      'AgentVersion begin select raise(abort,''no version''); end'));
    Fails('a', 1);
    Fails('new', 0);
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.I['version'], 1);
    CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'a', 0)), 'one');
    Check(VarIsNull(fWriter.LoadAgent(EDITH, 'new', 0)));
    CheckEqual(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Count, 1);
    Check(fDb.Orm.Execute('drop trigger NoVersion'));
    // nor is there a version of what the agent did not become
    Check(fDb.Orm.Execute('create trigger NoAgent before update on Agent ' +
      'begin select raise(abort,''no agent''); end'));
    Fails('a', 1);
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'a'))^.Count, 1);
    // nor an approval of one and not of the other
    try
      fWriter.ApproveAgentVersion(EDITH, 'a', 1);
      Check(false, 'not approved');
    except
      on EHarnessStore do
        ;
    end;
    Check(not _Safe(fWriter.LoadAgent(EDITH, 'a', 1))^.B['approved']);
    Check(not _Safe(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Values[0])^.
      B['approved']);
    Check(fDb.Orm.Execute('drop trigger NoAgent'));
    fWriter.ApproveAgentVersion(EDITH, 'a', 1);
    Check(fDb.Orm.Execute('create trigger NoAgent before update on Agent ' +
      'begin select raise(abort,''no agent''); end'));
    try
      fWriter.PublishAgent(EDITH, 'a', 1);
      Check(false, 'not published');
    except
      on EHarnessStore do
        ;
    end;
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 1)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 0)));
    Check(fDb.Orm.Execute('drop trigger NoAgent'));
    // and the next change is as if nothing happened
    fWriter.PublishAgent(EDITH, 'a', 1);
    CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'one');
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('two'), 1), 2);
    CheckEqual(fWriter.SaveAgentVersion(EDITH, 'new', Sample('m'), 0), 1);
  finally
    Close;
  end;
end;

type
  TAgentWriterThread = class(TThread)
  protected
    procedure Execute; override;
  public
    Writer: TAgentWriter;
    Mine: RawUtf8;
    First, Won, Lost, Failed: integer;
  end;

procedure TAgentWriterThread.Execute;
var
  i, base: integer;
begin
  // an agent which nobody has yet: only one of them makes it
  try
    Writer.SaveAgentVersion(EDITH, 'fresh', _ObjFast(['model', Mine]), 0);
    inc(First);
  except
    on EGraph do
      ;
    on Exception do
      inc(Failed);
  end;
  for i := 1 to 25 do
    try
      base := _Safe(Writer.LoadAgent(EDITH, 'shared', 0))^.I['version'];
      Writer.SaveAgentVersion(EDITH, 'shared', _ObjFast([
        'model', Mine + UInt32ToUtf8(i)]), base);
      inc(Won);
      // the others go on while it is approved and published
      if i and 7 = 0 then
        try
          Writer.ApproveAgentVersion(EDITH, 'shared', base + 1);
          Writer.PublishAgent(EDITH, 'shared', base + 1);
        except
          on EGraph do
            ; // another one wrote since
        end;
    except
      on EGraph do
        inc(Lost);
      on Exception do
        inc(Failed);
    end;
end;

procedure TTestAgentVersion.ManyWriters;
var
  t: array[0 .. 3] of TAgentWriterThread;
  other: TAgentWriter;
  all, row: variant;
  models: TRawUtf8DynArray;
  i, won, first, live: PtrInt;
begin
  Open;
  // two writers of one database refuse each other as the threads of one do
  other := TAgentWriter.Create(fDb.AgentVersions, fDb.Trees);
  try
    fWriter.SaveAgentVersion(EDITH, 'shared', Sample('start'), 0);
    for i := 0 to high(t) do
    begin
      t[i] := TAgentWriterThread.Create({suspended=}true);
      if i and 1 = 0 then
        t[i].Writer := fWriter
      else
        t[i].Writer := other;
      t[i].Mine := FormatUtf8('w%-', [i]);
    end;
    for i := 0 to high(t) do
      t[i].Start;
    won := 0;
    first := 0;
    for i := 0 to high(t) do
    begin
      t[i].WaitFor;
      CheckEqual(t[i].Won + t[i].Lost, 25);
      CheckEqual(t[i].Failed, 0);
      inc(won, t[i].Won);
      inc(first, t[i].First);
      t[i].Free;
    end;
    CheckEqual(first, 1, 'one first version');
    CheckEqual(_Safe(fWriter.ListAgentVersions(EDITH, 'fresh'))^.Count, 1);
    // each save which was accepted is one version, and no number is missing
    Check(won >= 25);
    CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'shared', 0))^.I['version'],
      won + 1);
    all := fWriter.ListAgentVersions(EDITH, 'shared');
    CheckEqual(_Safe(all)^.Count, won + 1);
    models := nil;
    for i := 0 to _Safe(all)^.Count - 1 do
    begin
      CheckEqual(_Safe(_Safe(all)^.Values[i])^.I['version'], won + 1 - i);
      AddRawUtf8(models, ModelOf(fWriter.LoadAgent(EDITH, 'shared',
        won + 1 - i)));
    end;
    // and nobody wrote over what another one did
    QuickSortRawUtf8(models, length(models));
    for i := 1 to high(models) do
      Check(models[i] <> models[i - 1]);
    // what is published is a version which was approved
    live := _Safe(fWriter.LoadAgent(EDITH, 'shared', 0))^.I['published'];
    if live <> 0 then
    begin
      row := fWriter.Resolve(EDITH, 'shared', 0);
      CheckEqual(_Safe(row)^.I['version'], live);
      Check(_Safe(row)^.B['approved']);
    end;
  finally
    other.Free;
    Close;
  end;
end;

procedure TTestAgentVersion.Restart;
var
  fn: TFileName;
  files: RawUtf8;
  row, all: variant;
begin
  fn := TemporaryFileName;
  try
    Open(fn);
    try
      files := HarnessFiles(false, true);
      CheckEqual(Released(EDITH, 'a', 'm1', 0), 1);
      CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', _ObjFast([
        'description', 'writes leases',
        'model', 'm2',
        'harness', files,
        'maxUsd', 0.125,
        'provider', 'anthropic',
        'providerKey', 'ANTHROPIC_KEY']), 1), 2);
      fWriter.ApproveAgentVersion(EDITH, 'a', 2);
      CheckEqual(fWriter.SaveAgentVersion(BOB, 'a', Sample('his'), 0), 1);
    finally
      Close;
    end;
    // another process, later
    Open(fn);
    try
      row := fWriter.LoadAgent(EDITH, 'a', 0);
      CheckEqual(_Safe(row)^.I['version'], 2);
      Check(_Safe(row)^.B['approved']);
      CheckEqual(_Safe(row)^.I['published'], 1);
      CheckEqual(_Safe(row)^.U['description'], 'writes leases');
      CheckEqual(ModelOf(row), 'm2');
      CheckEqual(_Safe(row)^.O['definition']^.U['harness'], files);
      CheckEqual(_Safe(row)^.O['definition']^.U['providerKey'],
        'ANTHROPIC_KEY');
      CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm1');
      Check(VarIsNull(fWriter.Resolve(EDITH, 'a', 2)));
      all := fWriter.ListAgentVersions(EDITH, 'a');
      CheckEqual(_Safe(all)^.Count, 2);
      CheckEqual(_Safe(fWriter.ListAgentDefinitions(EDITH))^.Count, 1);
      CheckEqual(ModelOf(fWriter.LoadAgent(BOB, 'a', 0)), 'his');
      Check(VarIsNull(fWriter.Resolve(BOB, 'a', 0)));
      // and it goes on from where it was
      Check(Refusal(EDITH, 'a', Sample('m3'), 1) <> '');
      fWriter.PublishAgent(EDITH, 'a', 2);
      CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm2');
      CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 1)), 'm1');
      CheckEqual(fWriter.SaveAgentVersion(EDITH, 'a', Sample('m3'), 2), 3);
      CheckEqual(fWriter.RestoreAgentVersion(EDITH, 'a', 1, 3), 4);
    finally
      Close;
    end;
    Open(fn);
    try
      CheckEqual(_Safe(fWriter.LoadAgent(EDITH, 'a', 0))^.I['version'], 4);
      CheckEqual(ModelOf(fWriter.LoadAgent(EDITH, 'a', 0)), 'm1');
      CheckEqual(ModelOf(fWriter.Resolve(EDITH, 'a', 0)), 'm2');
    finally
      Close;
    end;
  finally
    DeleteFile(fn);
  end;
end;

end.
