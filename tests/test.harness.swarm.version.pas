/// regression tests of the stored swarms and of their versions
unit test.harness.swarm.version;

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
  harness.dom.store,
  harness.dom.graph.value,
  harness.dom.swarm,
  harness.dom.swarm.version,
  harness.app.agent.version,
  harness.app.swarm,
  harness.infra.store.orm;

type
  /// the stored swarms: their definition, their versions, the agents they
  // name and who sees them
  TTestSwarmVersion = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fAgents: TAgentWriter;
    fWriter: TSwarmWriter;
    procedure Open(const aFileName: TFileName = '');
    procedure Close;
    /// save, approve and publish an agent: returns its version
    function Released(const aUser, aName, aModel: RawUtf8; aBase: integer;
      aWrite: boolean = false): integer;
    /// manager at 1, reviewer at 1 and 2, and a draft of reviewer at 3
    procedure Team(const aUser: RawUtf8);
    /// what is refused of a definition, in one text - '' if it is valid
    function Problems(const aJson: RawUtf8;
      const aUser: RawUtf8 = 'edith'): RawUtf8;
    /// what EGraph said when a definition was saved - '' if it was
    function Refusal(const aUser, aName, aJson: RawUtf8;
      aBase: integer): RawUtf8;
    function RefusedPublish(const aUser, aName: RawUtf8;
      aVersion: integer): RawUtf8;
    function RefusedResolve(const aUser, aName: RawUtf8;
      aVersion: integer): RawUtf8;
    function Save(const aUser, aName, aJson: RawUtf8; aBase: integer): integer;
    /// a member of what LoadSwarm or Resolve gave
    function Member(const aRow: variant; aIndex: integer): PDocVariantData;
  published
    procedure Definitions;
    procedure Serialization;
    procedure References;
    procedure Publication;
    procedure Resolving;
    procedure StaleBase;
    procedure Owners;
    procedure BothOrNone;
    procedure Restart;
  end;


implementation

const
  EDITH = 'edith';
  BOB = 'bob';
  /// a key of no provider, in the form of a real one
  FAKE_KEY = 'sk-test-00000000000000000000';
  MANAGER_1 = '{"agent":"manager","version":1}';
  REVIEWER_2 = '{"agent":"reviewer","version":2}';
  /// one agent, which is where it starts
  ALONE = '{"members":[' + MANAGER_1 + '],"entryPoints":["manager"]}';
  PAIR = '"members":[' + MANAGER_1 + ',' + REVIEWER_2 + '],' +
    '"entryPoints":["manager"]';
  /// the definition of the contract, every member said
  WHOLE = '{' + PAIR + ',"communicationFlows":[{"from":"manager","to":' +
    '"reviewer","mode":"delegate"}],"maxDepth":4,"maxCalls":16,"maxUsd":0}';


{ TTestSwarmVersion }

procedure TTestSwarmVersion.Open(const aFileName: TFileName);
begin
  fDb := THarnessDatabase.Create(aFileName);
  fAgents := TAgentWriter.Create(fDb.AgentVersions, fDb.Trees);
  fWriter := TSwarmWriter.Create(fDb.SwarmVersions, fAgents);
end;

procedure TTestSwarmVersion.Close;
begin
  FreeAndNil(fWriter);
  FreeAndNil(fAgents);
  FreeAndNil(fDb);
end;

function TTestSwarmVersion.Released(const aUser, aName, aModel: RawUtf8;
  aBase: integer; aWrite: boolean): integer;
begin
  result := fAgents.SaveAgentVersion(aUser, aName, _ObjFast([
    'model', aModel, 'write', aWrite]), aBase);
  fAgents.ApproveAgentVersion(aUser, aName, result);
  fAgents.PublishAgent(aUser, aName, result);
end;

procedure TTestSwarmVersion.Team(const aUser: RawUtf8);
begin
  CheckEqual(Released(aUser, 'manager', 'big', 0, {write=}true), 1);
  CheckEqual(Released(aUser, 'reviewer', 'r1', 0), 1);
  CheckEqual(Released(aUser, 'reviewer', 'r2', 1), 2);
  CheckEqual(fAgents.SaveAgentVersion(aUser, 'reviewer', _ObjFast([
    'model', 'r3']), 2), 3);
end;

function TTestSwarmVersion.Problems(const aJson, aUser: RawUtf8): RawUtf8;
begin
  result := RawUtf8ArrayToCsv(fWriter.ValidateSwarm(aUser,
    _Json(aJson, JSON_FAST_FLOAT)), '; ');
end;

function TTestSwarmVersion.Save(const aUser, aName, aJson: RawUtf8;
  aBase: integer): integer;
begin
  result := fWriter.SaveSwarmVersion(aUser, aName,
    _Json(aJson, JSON_FAST_FLOAT), aBase);
end;

function TTestSwarmVersion.Refusal(const aUser, aName, aJson: RawUtf8;
  aBase: integer): RawUtf8;
begin
  result := '';
  try
    Save(aUser, aName, aJson, aBase);
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

function TTestSwarmVersion.RefusedPublish(const aUser, aName: RawUtf8;
  aVersion: integer): RawUtf8;
begin
  result := '';
  try
    fWriter.PublishSwarm(aUser, aName, aVersion);
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

function TTestSwarmVersion.RefusedResolve(const aUser, aName: RawUtf8;
  aVersion: integer): RawUtf8;
begin
  result := '';
  try
    fWriter.Resolve(aUser, aName, aVersion);
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

function TTestSwarmVersion.Member(const aRow: variant;
  aIndex: integer): PDocVariantData;
var
  members: PDocVariantData;
begin
  members := _Safe(_Safe(aRow)^.O['definition']^.Values[ord(sfMembers)]);
  result := _Safe(members^.Values[aIndex]);
end;

procedure TTestSwarmVersion.Definitions;
begin
  Open;
  try
    Team(EDITH);
    CheckEqual(Problems(WHOLE), '');
    CheckEqual(Problems(ALONE), '', 'no flow, and every limit by default');
    CheckEqual(Problems('{' + PAIR + ',"communicationFlows":[]}'), '');
    // two agents may delegate to each other: a loop is refused when it runs
    CheckEqual(Problems('{' + PAIR + ',"communicationFlows":[{"from":' +
      '"manager","to":"reviewer","mode":"delegate"},{"from":"reviewer",' +
      '"to":"manager","mode":"delegate"}]}'), '');
    CheckEqual(Problems('{"members":[' + MANAGER_1 + ',' + REVIEWER_2 +
      '],"entryPoints":["manager","reviewer"]}'), '');
    // a name has no case, as in the catalogue
    CheckEqual(Problems('{"members":[{"agent":"Manager","version":1},' +
      REVIEWER_2 + '],"entryPoints":["MANAGER"],"communicationFlows":[' +
      '{"from":"manager","to":"REVIEWER","mode":"delegate"}]}'), '');
    // what it is
    Check(Problems('"manager"') <> '');
    Check(Problems('[' + ALONE + ']') <> '');
    Check(Problems('null') <> '');
    Check(Problems('{}') <> '');
    Check(Problems('{"members":[' + MANAGER_1 + ']}') <> '', 'no entry');
    Check(Problems('{"entryPoints":["manager"]}') <> '', 'no member');
    Check(Problems('{"members":[],"entryPoints":[]}') <> '');
    Check(Problems('{"members":' + MANAGER_1 + ',"entryPoints":["manager"]}')
      <> '');
    Check(Problems('{"members":[' + MANAGER_1 + '],"entryPoints":"manager"}')
      <> '');
    Check(Problems('{"members":[' + MANAGER_1 + '],"entryPoints":[]}') <> '');
    Check(Problems('{"members":["manager"],"entryPoints":["manager"]}') <> '');
    // nothing which a definition does not have
    Check(Problems('{' + PAIR + ',"owner":"edith"}') <> '');
    Check(Problems('{' + PAIR + ',"name":"team"}') <> '');
    Check(Problems('{' + PAIR + ',"version":2}') <> '');
    Check(Problems('{' + PAIR + ',"published":1}') <> '');
    Check(Problems('{' + PAIR + ',"tools":["run"]}') <> '');
    Check(Problems('{' + PAIR + ',"allowRun":true}') <> '');
    Check(Problems('{' + PAIR + ',"sharedResources":[]}') <> '', 'not yet');
    Check(Problems('{' + PAIR + ',"messages":[]}') <> '');
    Check(Problems('{' + PAIR + ',"MaxDepth":2}') <> '', 'a name is exact');
    Check(Problems('{' + PAIR + ',"maxDepth":2,"maxDepth":3}') <> '', 'twice');
    Check(Problems('{' + PAIR + ',' + PAIR + '}') <> '');
    // a member is an agent at a version, and nothing of its own
    Check(Problems('{"members":[{"agent":"manager"}],"entryPoints":' +
      '["manager"]}') <> '', 'a pin is mandatory');
    Check(Problems('{"members":[{"version":1}],"entryPoints":["manager"]}')
      <> '');
    Check(Problems('{"members":[{"agent":"manager","version":0}],' +
      '"entryPoints":["manager"]}') <> '', 'what is published now is no pin');
    Check(Problems('{"members":[{"agent":"manager","version":-1}],' +
      '"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":"manager","version":"1"}],' +
      '"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":"manager","version":1.5}],' +
      '"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":"manager","version":true}],' +
      '"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":7,"version":1}],"entryPoints":' +
      '["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":"","version":1}],"entryPoints":' +
      '[""]}') <> '');
    Check(Problems('{"members":[{"agent":"a b","version":1}],"entryPoints":' +
      '["a b"]}') <> '');
    Check(Problems('{"members":[{"agent":"{{in}}","version":1}],' +
      '"entryPoints":["{{in}}"]}') <> '');
    Check(Problems('{"members":[{"agent":"manager","version":1,"write":' +
      'true}],"entryPoints":["manager"]}') <> '', 'no right of its own');
    Check(Problems('{"members":[{"agent":"manager","version":1,"tools":' +
      '["run"]}],"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[{"agent":"manager","version":1,' +
      '"definition":{"model":"m"}}],"entryPoints":["manager"]}') <> '',
      'never what Resolve gave');
    Check(Problems('{"members":[{"agent":"manager","version":1,"version":' +
      '1}],"entryPoints":["manager"]}') <> '');
    Check(Problems('{"members":[' + MANAGER_1 + ',' + MANAGER_1 +
      '],"entryPoints":["manager"]}') <> '', 'twice');
    Check(Problems('{"members":[' + MANAGER_1 + ',{"agent":"MANAGER",' +
      '"version":1}],"entryPoints":["manager"]}') <> '', 'whatever its case');
    // it starts at a member
    Check(Problems('{"members":[' + MANAGER_1 + '],"entryPoints":' +
      '["reviewer"]}') <> '');
    Check(Problems('{"members":[' + MANAGER_1 + '],"entryPoints":[1]}') <> '');
    Check(Problems('{"members":[' + MANAGER_1 + '],"entryPoints":' +
      '["manager","Manager"]}') <> '');
    // a flow goes from a member to another one, and only delegates
    Check(Problems('{' + PAIR + ',"communicationFlows":{}}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":["manager"]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"ghost","mode":"delegate"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"ghost",' +
      '"to":"manager","mode":"delegate"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"mode":"delegate"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"to":"manager",' +
      '"mode":"delegate"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer"}]}') <> '', 'it says how');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"chat"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"Delegate"}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":1}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"manager","mode":"delegate"}]}') <> '', 'to itself');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"delegate","parallel":true}]}') <> '');
    Check(Problems('{' + PAIR + ',"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"delegate"},{"from":"Manager","to":' +
      '"reviewer","mode":"delegate"}]}') <> '', 'twice');
    // what it may consume has an end
    CheckEqual(Problems(FormatUtf8('{%,"maxDepth":1,"maxCalls":1,' +
      '"maxUsd":0.25}', [PAIR])), '');
    CheckEqual(Problems(FormatUtf8('{%,"maxDepth":%,"maxCalls":%,' +
      '"maxUsd":%}', [PAIR, SWARM_MAX_DEPTH, SWARM_MAX_CALLS,
      SWARM_MAX_USD])), '');
    Check(Problems('{' + PAIR + ',"maxDepth":0}') <> '');
    Check(Problems('{' + PAIR + ',"maxDepth":17}') <> '');
    Check(Problems('{' + PAIR + ',"maxDepth":"4"}') <> '');
    Check(Problems('{' + PAIR + ',"maxDepth":2.5}') <> '');
    Check(Problems('{' + PAIR + ',"maxDepth":null}') <> '');
    Check(Problems('{' + PAIR + ',"maxCalls":0}') <> '');
    Check(Problems('{' + PAIR + ',"maxCalls":257}') <> '');
    Check(Problems('{' + PAIR + ',"maxCalls":true}') <> '');
    Check(Problems('{' + PAIR + ',"maxUsd":-0.01}') <> '');
    Check(Problems('{' + PAIR + ',"maxUsd":10000.5}') <> '');
    Check(Problems('{' + PAIR + ',"maxUsd":1e300}') <> '');
    Check(Problems('{' + PAIR + ',"maxUsd":"1"}') <> '');
    Check(Problems('{' + PAIR + ',"maxUsd":false}') <> '');
    // the domain alone says the same of what needs no store
    Check(ValidateSwarmDefinition(_Json(WHOLE, JSON_FAST_FLOAT)) = nil);
    Check(ValidateSwarmDefinition(_Json('{"members":[{"agent":"nobody",' +
      '"version":9}],"entryPoints":["nobody"]}', JSON_FAST_FLOAT)) = nil);
    Check(ValidateSwarmDefinition(_Json('{' + PAIR + ',"owner":"x"}',
      JSON_FAST_FLOAT)) <> nil);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.Serialization;
var
  row, all, def: variant;
  d, m: PDocVariantData;
  f: TSwarmField;
  usd: double;
begin
  Open;
  try
    Team('');
    // what is not said has its default, and each member its place
    CheckEqual(Save('', 'team', '{"members":[{"agent":"Manager","version":1}' +
      ',' + REVIEWER_2 + '],"entryPoints":["MANAGER"],"communicationFlows":' +
      '[{"mode":"delegate","to":"REVIEWER","from":"manager"}]}', 0), 1);
    row := fWriter.LoadSwarm('', 'team', 0);
    CheckEqual(_Safe(row)^.Count, 5);
    CheckEqual(_Safe(row)^.Names[0], 'name');
    CheckEqual(_Safe(row)^.Names[1], 'version');
    CheckEqual(_Safe(row)^.Names[2], 'published');
    CheckEqual(_Safe(row)^.Names[3], 'definition');
    CheckEqual(_Safe(row)^.Names[4], 'origin');
    CheckEqual(_Safe(row)^.U['origin'], 'editor');
    CheckEqual(_Safe(row)^.U['name'], 'team');
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(_Safe(row)^.I['published'], 0);
    d := _Safe(row)^.O['definition'];
    CheckEqual(d^.Count, ord(high(TSwarmField)) + 1);
    for f := low(TSwarmField) to high(TSwarmField) do
      CheckEqual(d^.Names[ord(f)], SWARM_FIELDS[f]);
    CheckEqual(d^.I['maxDepth'], SWARM_DEFAULT_DEPTH);
    CheckEqual(d^.I['maxCalls'], SWARM_DEFAULT_CALLS);
    usd := 1;
    Check(VariantToDouble(d^.Values[ord(sfMaxUsd)], usd));
    Check(usd = 0);
    // only pins: a member is its agent and its version
    m := Member(row, 0);
    CheckEqual(m^.Count, 2);
    CheckEqual(m^.Names[0], 'agent');
    CheckEqual(m^.Names[1], 'version');
    CheckEqual(m^.U['agent'], 'Manager', 'as it was written');
    CheckEqual(m^.I['version'], 1);
    CheckEqual(Member(row, 1)^.U['agent'], 'reviewer');
    CheckEqual(Member(row, 1)^.I['version'], 2);
    // the others name it as its member does
    m := _Safe(d^.Values[ord(sfEntryPoints)]);
    CheckEqual(m^.Count, 1);
    CheckEqual(VariantToUtf8(m^.Values[0]), 'Manager');
    m := _Safe(d^.Values[ord(sfFlows)]);
    CheckEqual(m^.Count, 1);
    m := _Safe(m^.Values[0]);
    CheckEqual(m^.Count, 3);
    CheckEqual(m^.Names[0], 'from');
    CheckEqual(m^.Names[1], 'to');
    CheckEqual(m^.Names[2], 'mode');
    CheckEqual(m^.U['from'], 'Manager');
    CheckEqual(m^.U['to'], 'reviewer');
    CheckEqual(m^.U['mode'], 'delegate');
    // saved again as it was read, it is the same version
    def := _Safe(row)^.Values[3];
    CheckEqual(fWriter.SaveSwarmVersion('', 'team', def, 1), 1);
    CheckEqual(Save('', 'team', '{"members":[{"agent":"Manager","version":1}' +
      ',' + REVIEWER_2 + '],"entryPoints":["Manager"],"communicationFlows":' +
      '[{"from":"Manager","to":"reviewer","mode":"delegate"}],"maxDepth":4,' +
      '"maxCalls":16,"maxUsd":0}', 1), 1);
    // a number is the same once kept
    CheckEqual(Save('', 'team', '{' + PAIR + ',"maxDepth":2,"maxCalls":5,' +
      '"maxUsd":0.125}', 1), 2);
    row := fWriter.LoadSwarm('', 'team', 2);
    d := _Safe(row)^.O['definition'];
    CheckEqual(d^.I['maxDepth'], 2);
    CheckEqual(d^.I['maxCalls'], 5);
    Check(VariantToDouble(d^.Values[ord(sfMaxUsd)], usd));
    Check(abs(usd - 0.125) < 1E-12);
    CheckEqual(_Safe(d^.Values[ord(sfFlows)])^.Count, 0);
    def := _Safe(row)^.Values[3];
    CheckEqual(fWriter.SaveSwarmVersion('', 'team', def, 2), 2);
    // 0 is the last one, and the others are what they were
    CheckEqual(_Safe(fWriter.LoadSwarm('', 'team', 0))^.I['version'], 2);
    CheckEqual(_Safe(fWriter.LoadSwarm('', 'team', 1))^.O['definition']^.
      I['maxDepth'], SWARM_DEFAULT_DEPTH);
    // a list has no definition
    all := fWriter.ListSwarms('');
    CheckEqual(_Safe(all)^.Count, 1);
    d := _Safe(_Safe(all)^.Values[0]);
    CheckEqual(d^.Count, 3);
    CheckEqual(d^.U['name'], 'team');
    CheckEqual(d^.I['version'], 2);
    CheckEqual(d^.I['published'], 0);
    // nothing of what is unknown
    Check(VarIsNull(fWriter.LoadSwarm('', 'other', 0)));
    Check(VarIsNull(fWriter.LoadSwarm('', 'team', 3)));
    Check(VarIsNull(fWriter.LoadSwarm('', 'team', -1)));
    Check(VarIsNull(fWriter.LoadSwarm('', 'te am', 0)));
    Check(VarIsNull(fWriter.LoadSwarm('', '', 0)));
    // each swarm has its own numbers, whatever the case of its name, and a
    // swarm may have the name of an agent
    CheckEqual(Save('', 'Manager', ALONE, 0), 1);
    CheckEqual(Save('', 'MANAGER', '{' + PAIR + '}', 1), 2);
    CheckEqual(_Safe(fWriter.ListSwarms(''))^.Count, 2);
    CheckEqual(_Safe(fWriter.LoadSwarm('', 'manager', 0))^.U['name'],
      'Manager');
    CheckEqual(_Safe(fAgents.ListAgentDefinitions(''))^.Count, 2);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.References;
var
  said: RawUtf8;
begin
  Open;
  try
    Team(EDITH);
    // a member is a version of an agent which was published
    CheckEqual(Problems('{"members":[{"agent":"reviewer","version":1}],' +
      '"entryPoints":["reviewer"]}'), '', 'it once was');
    said := Problems('{"members":[{"agent":"reviewer","version":3}],' +
      '"entryPoints":["reviewer"]}');
    Check(said <> '', 'a draft');
    Check(PosEx('members[0]', said) > 0);
    CheckEqual(Problems('{"members":[{"agent":"reviewer","version":4}],' +
      '"entryPoints":["reviewer"]}'), said, 'as one which is not there');
    Check(Problems('{"members":[' + MANAGER_1 + ',{"agent":"ghost",' +
      '"version":1}],"entryPoints":["manager"]}') <> '');
    // of the same user
    Check(Problems(ALONE, BOB) <> '');
    Check(Problems(ALONE, '') <> '');
    CheckEqual(Problems(ALONE, 'EDITH'), '');
    // and it is not written without them
    Check(Refusal(EDITH, 'team', '{"members":[{"agent":"reviewer",' +
      '"version":3}],"entryPoints":["reviewer"]}', 0) <> '');
    Check(Refusal(BOB, 'team', ALONE, 0) <> '');
    Check(VarIsNull(fWriter.LoadSwarm(EDITH, 'team', 0)));
    Check(VarIsNull(fWriter.LoadSwarm(BOB, 'team', 0)));
    // never a name which looks like a key
    said := Problems('{"members":[{"agent":"' + FAKE_KEY + '","version":1}],' +
      '"entryPoints":["' + FAKE_KEY + '"]}');
    Check(said <> '');
    CheckEqual(PosEx(FAKE_KEY, said), 0, 'a refusal never repeats it');
    CheckEqual(PosEx('0000', said), 0);
    said := Refusal(EDITH, FAKE_KEY, ALONE, 0);
    Check(said <> '');
    CheckEqual(PosEx('0000', said), 0);
    CheckEqual(RefusedPublish(EDITH, FAKE_KEY, 1), 'Unknown swarm');
    Check(VarIsNull(fWriter.LoadSwarm(EDITH, FAKE_KEY, 0)));
    CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 0);
    // they are checked again when it is published, and when it is used
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + '}', 0), 1);
    CheckEqual(Save(EDITH, 'solo', ALONE, 0), 1);
    fWriter.PublishSwarm(EDITH, 'solo', 1);
    Check(fDb.Orm.Execute('delete from Agent'));
    Check(RefusedPublish(EDITH, 'team', 1) <> '');
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['published'], 0);
    said := RefusedResolve(EDITH, 'solo', 0);
    Check(said <> '', 'its agent is not there any more');
    Check(RefusedResolve(EDITH, 'solo', 1) <> '');
    // who only reads it still does
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'solo', 0))^.I['published'], 1);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.Publication;
var
  row: variant;
begin
  Open;
  try
    Team(EDITH);
    // what is written is a draft: nothing uses it
    CheckEqual(Save(EDITH, 'team', ALONE, 0), 1);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 1)));
    // it is published as it is: nobody approves it first
    fWriter.PublishSwarm(EDITH, 'team', 1);
    row := fWriter.Resolve(EDITH, 'team', 0);
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(_Safe(row)^.I['published'], 1);
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['published'], 1);
    // what is written next is a draft again, and what is published stays
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + '}', 1), 2);
    row := fWriter.LoadSwarm(EDITH, 'team', 0);
    CheckEqual(_Safe(row)^.I['version'], 2);
    CheckEqual(_Safe(row)^.I['published'], 1);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 1);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 2)));
    CheckEqual(_Safe(_Safe(fWriter.ListSwarms(EDITH))^.Values[0])^.
      I['published'], 1);
    // only the last version is published, by its exact number
    Check(RefusedPublish(EDITH, 'team', 1) <> '');
    Check(RefusedPublish(EDITH, 'team', 3) <> '');
    Check(RefusedPublish(EDITH, 'team', 0) <> '');
    Check(RefusedPublish(EDITH, 'team', -1) <> '');
    CheckEqual(RefusedPublish(EDITH, 'ghost', 1), 'Unknown swarm [ghost]');
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 1);
    fWriter.PublishSwarm(EDITH, 'team', 2);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 2);
    // again is nothing more
    fWriter.PublishSwarm(EDITH, 'team', 2);
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 2);
    // who named a version which was published still has it
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + ',"maxDepth":2}', 2), 3);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 1))^.I['version'], 1);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 1))^.I['published'], 2,
      'what is published now');
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 2))^.I['version'], 2);
    // but never one which was not
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 3)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 4)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', -1)));
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + ',"maxDepth":3}', 3), 4);
    Check(RefusedPublish(EDITH, 'team', 3) <> '', 'replaced before it was');
    fWriter.PublishSwarm(EDITH, 'team', 4);
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 3)));
    // the same definition saved again keeps what it is
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + ',"maxDepth":3}', 4), 4);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 4);
    // what a version is never changes, whatever is asked of the store
    try
      fDb.Orm.Execute('update SwarmVersion set Definition=''{}''');
    except
      on Exception do
        ;
    end;
    try
      fDb.Orm.Execute('update SwarmVersion set Number=Number+10');
    except
      on Exception do
        ;
    end;
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 3))^.O['definition']^.
      I['maxDepth'], 2);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 1))^.I['version'], 1);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.Resolving;
var
  row, def: variant;
  d, m: PDocVariantData;
begin
  Open;
  try
    Team(EDITH);
    CheckEqual(Save(EDITH, 'team', WHOLE, 0), 1);
    fWriter.PublishSwarm(EDITH, 'team', 1);
    // what is executed has each agent as it was at its version
    row := fWriter.Resolve(EDITH, 'team', 0);
    CheckEqual(_Safe(row)^.Count, 4);
    CheckEqual(_Safe(row)^.U['name'], 'team');
    d := _Safe(row)^.O['definition'];
    CheckEqual(d^.Count, ord(high(TSwarmField)) + 1);
    CheckEqual(d^.I['maxDepth'], 4);
    CheckEqual(d^.I['maxCalls'], 16);
    CheckEqual(_Safe(d^.Values[ord(sfMembers)])^.Count, 2);
    m := Member(row, 0);
    CheckEqual(m^.Count, 3);
    CheckEqual(m^.Names[2], 'definition');
    CheckEqual(m^.U['agent'], 'manager');
    CheckEqual(m^.I['version'], 1);
    CheckEqual(m^.O['definition']^.U['model'], 'big');
    Check(m^.O['definition']^.B['write']);
    m := Member(row, 1);
    CheckEqual(m^.I['version'], 2);
    CheckEqual(m^.O['definition']^.U['model'], 'r2');
    Check(not m^.O['definition']^.B['write']);
    CheckEqual(_Safe(_Safe(d^.Values[ord(sfFlows)])^.Values[0])^.U['to'],
      'reviewer');
    // and it is never what is written: a definition only has pins
    def := _Safe(row)^.Values[3];
    try
      fWriter.SaveSwarmVersion(EDITH, 'team', def, 1);
      Check(false, 'refused');
    except
      on EGraph do
        ;
    end;
    Check(fWriter.ValidateSwarm(EDITH, def) <> nil);
    // any other answer only has them
    CheckEqual(Member(fWriter.LoadSwarm(EDITH, 'team', 0), 0)^.Count, 2);
    CheckEqual(Member(fWriter.LoadSwarm(EDITH, 'team', 1), 1)^.Count, 2);
    Check(PosEx('"model"', VariantSaveJson(fWriter.ListSwarms(EDITH))) = 0);
    // an agent which is published again is not the one of the swarm
    fAgents.ApproveAgentVersion(EDITH, 'reviewer', 3);
    fAgents.PublishAgent(EDITH, 'reviewer', 3);
    CheckEqual(Released(EDITH, 'manager', 'bigger', 1), 2);
    row := fWriter.Resolve(EDITH, 'team', 0);
    CheckEqual(Member(row, 0)^.O['definition']^.U['model'], 'big');
    CheckEqual(Member(row, 1)^.O['definition']^.U['model'], 'r2');
    // until a version of the swarm says so
    CheckEqual(Save(EDITH, 'team', '{"members":[{"agent":"manager",' +
      '"version":2},{"agent":"reviewer","version":3}],"entryPoints":' +
      '["manager"]}', 1), 2);
    CheckEqual(Member(fWriter.Resolve(EDITH, 'team', 0), 1)^.
      O['definition']^.U['model'], 'r2', 'a draft');
    fWriter.PublishSwarm(EDITH, 'team', 2);
    row := fWriter.Resolve(EDITH, 'team', 0);
    CheckEqual(Member(row, 0)^.O['definition']^.U['model'], 'bigger');
    CheckEqual(Member(row, 1)^.O['definition']^.U['model'], 'r3');
    CheckEqual(Member(fWriter.Resolve(EDITH, 'team', 1), 1)^.
      O['definition']^.U['model'], 'r2');
    // nothing of a swarm which is not there
    Check(VarIsNull(fWriter.Resolve(EDITH, 'ghost', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'te am', 0)));
    Check(VarIsNull(fWriter.Resolve(EDITH, '', 0)));
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.StaleBase;
begin
  Open;
  try
    Team(EDITH);
    // a swarm which should not be there yet
    CheckEqual(Save(EDITH, 'team', ALONE, 0), 1);
    CheckEqual(Refusal(EDITH, 'team', '{' + PAIR + '}', 0),
      '[team] changed: it is at version 1, and version 0 was read. Load it ' +
      'again before writing it');
    // two writers which read the same version: the second one is refused
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + '}', 1), 2);
    Check(PosEx('at version 2, and version 1 was read',
      Refusal(EDITH, 'team', ALONE, 1)) > 0);
    Check(PosEx('at version 2, and version 3 was read',
      Refusal(EDITH, 'team', ALONE, 3)) > 0);
    Check(Refusal(EDITH, 'team', ALONE, -1) <> '');
    // the same definition, but from an old version
    Check(Refusal(EDITH, 'team', '{' + PAIR + '}', 1) <> '');
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 2);
    // a version of a swarm which is not there
    CheckEqual(Refusal(EDITH, 'new', ALONE, 1), 'Unknown swarm [new]');
    Check(VarIsNull(fWriter.LoadSwarm(EDITH, 'new', 0)));
    // what is not valid is no version
    Check(Refusal(EDITH, 'team', '{}', 2) <> '');
    Check(Refusal(EDITH, 'team', '{' + PAIR + ',"owner":"bob"}', 2) <> '');
    Check(Refusal(EDITH, 'team', '"manager"', 2) <> '');
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 2);
    // nor what has no name
    Check(Refusal(EDITH, '', ALONE, 0) <> '');
    Check(Refusal(EDITH, 'a/b', ALONE, 0) <> '');
    Check(Refusal(EDITH, ' a', ALONE, 0) <> '');
    Check(Refusal(EDITH, '{{a}}', ALONE, 0) <> '');
    Check(Refusal(EDITH, RawUtf8OfChar('a', 101), ALONE, 0) <> '');
    CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 1);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.Owners;
const
  // another user, whose name only differs by an accent
  ACCENT: RawUtf8 = #$C3#$A9'dith';
var
  users: TRawUtf8DynArray;
  i: PtrInt;
begin
  Open;
  try
    Team(EDITH);
    CheckEqual(Save(EDITH, 'team', ALONE, 0), 1);
    fWriter.PublishSwarm(EDITH, 'team', 1);
    // nobody else has it: neither an administrator, nor a program with no user
    users := TRawUtf8DynArrayFrom([BOB, 'admin', 'root', 'local', '', ACCENT,
      'edith ', 'edit', '%', '*']);
    for i := 0 to high(users) do
    begin
      // with the same agents of their own
      Released(users[i], 'manager', 'theirs', 0);
      CheckEqual(_Safe(fWriter.ListSwarms(users[i]))^.Count, 0);
      Check(VarIsNull(fWriter.LoadSwarm(users[i], 'team', 0)));
      Check(VarIsNull(fWriter.LoadSwarm(users[i], 'team', 1)));
      Check(VarIsNull(fWriter.Resolve(users[i], 'team', 0)));
      Check(VarIsNull(fWriter.Resolve(users[i], 'team', 1)));
      // and it is as a swarm which nobody has
      CheckEqual(RefusedPublish(users[i], 'team', 1), 'Unknown swarm [team]');
      CheckEqual(Refusal(users[i], 'team', ALONE, 1), 'Unknown swarm [team]');
      CheckEqual(Refusal(users[i], 'ghost', ALONE, 1), 'Unknown swarm [ghost]');
    end;
    // each one has its own swarms, of any name, with its own agents
    CheckEqual(Save(BOB, 'team', ALONE, 0), 1, 'the name is not taken');
    CheckEqual(Save(BOB, 'team', '{"members":[' + MANAGER_1 +
      '],"entryPoints":["manager"],"maxDepth":2}', 1), 2);
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 1);
    CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 1);
    CheckEqual(_Safe(fWriter.ListSwarms(BOB))^.Count, 1);
    // what one publishes is not what another one uses
    Check(VarIsNull(fWriter.Resolve(BOB, 'team', 0)));
    Check(VarIsNull(fWriter.Resolve(BOB, 'team', 1)), 'hers was published');
    fWriter.PublishSwarm(BOB, 'team', 2);
    CheckEqual(Member(fWriter.Resolve(BOB, 'team', 0), 0)^.O['definition']^.
      U['model'], 'theirs');
    CheckEqual(Member(fWriter.Resolve(EDITH, 'team', 0), 0)^.O['definition']^.
      U['model'], 'big');
    // the name of a user has no case, as where it logs in
    CheckEqual(_Safe(fWriter.LoadSwarm('Edith', 'team', 0))^.I['version'], 1);
    CheckEqual(_Safe(fWriter.Resolve('EDITH', 'team', 0))^.I['version'], 1);
    CheckEqual(Save('EDITH', 'other', ALONE, 0), 1);
    CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 2);
    // a row of a swarm says nothing of who has it
    Check(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.GetValueIndex('owner')
      < 0);
    Check(PosEx(EDITH, VariantSaveJson(fWriter.ListSwarms(EDITH))) = 0);
    Check(PosEx(EDITH, VariantSaveJson(fWriter.Resolve(EDITH, 'team', 0)))
      = 0);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.BothOrNone;

  procedure Fails(const aName: RawUtf8; aBase: integer);
  begin
    try
      Save(EDITH, aName, '{' + PAIR + '}', aBase);
      Check(false, 'not stored');
    except
      on EHarnessStore do
        ;
    end;
  end;

begin
  Open;
  try
    Team(EDITH);
    CheckEqual(Save(EDITH, 'team', ALONE, 0), 1);
    // no version can be stored any more: the swarm is not changed without it
    Check(fDb.Orm.Execute('create trigger NoVersion before insert on ' +
      'SwarmVersion begin select raise(abort,''no version''); end'));
    Fails('team', 1);
    Fails('new', 0);
    CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 1);
    Check(VarIsNull(fWriter.LoadSwarm(EDITH, 'new', 0)));
    CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 1);
    Check(fDb.Orm.Execute('drop trigger NoVersion'));
    // nor is there a version of what the swarm did not become
    Check(fDb.Orm.Execute('create trigger NoSwarm before update on Swarm ' +
      'begin select raise(abort,''no swarm''); end'));
    Fails('team', 1);
    Check(VarIsNull(fWriter.LoadSwarm(EDITH, 'team', 2)));
    // nor a publication of one and not of the other
    try
      fWriter.PublishSwarm(EDITH, 'team', 1);
      Check(false, 'not published');
    except
      on EHarnessStore do
        ;
    end;
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 1)));
    Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 0)));
    Check(fDb.Orm.Execute('drop trigger NoSwarm'));
    // and the next change is as if nothing happened
    fWriter.PublishSwarm(EDITH, 'team', 1);
    CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 1);
    CheckEqual(Save(EDITH, 'team', '{' + PAIR + '}', 1), 2);
    CheckEqual(Save(EDITH, 'new', ALONE, 0), 1);
  finally
    Close;
  end;
end;

procedure TTestSwarmVersion.Restart;
var
  fn: TFileName;
  row: variant;
begin
  fn := TemporaryFileName;
  try
    Open(fn);
    try
      Team(EDITH);
      Released(BOB, 'manager', 'his', 0);
      CheckEqual(Save(EDITH, 'team', ALONE, 0), 1);
      fWriter.PublishSwarm(EDITH, 'team', 1);
      CheckEqual(Save(EDITH, 'team', WHOLE, 1), 2);
      CheckEqual(Save(BOB, 'team', ALONE, 0), 1);
    finally
      Close;
    end;
    // another process, later
    Open(fn);
    try
      row := fWriter.LoadSwarm(EDITH, 'team', 0);
      CheckEqual(_Safe(row)^.I['version'], 2);
      CheckEqual(_Safe(row)^.I['published'], 1);
      CheckEqual(Member(row, 1)^.U['agent'], 'reviewer');
      row := fWriter.Resolve(EDITH, 'team', 0);
      CheckEqual(_Safe(row)^.I['version'], 1);
      CheckEqual(Member(row, 0)^.O['definition']^.U['model'], 'big');
      Check(VarIsNull(fWriter.Resolve(EDITH, 'team', 2)));
      Check(VarIsNull(fWriter.Resolve(BOB, 'team', 0)));
      CheckEqual(_Safe(fWriter.ListSwarms(EDITH))^.Count, 1);
      // and it goes on from where it was
      Check(Refusal(EDITH, 'team', ALONE, 1) <> '');
      fWriter.PublishSwarm(EDITH, 'team', 2);
      CheckEqual(Member(fWriter.Resolve(EDITH, 'team', 0), 1)^.
        O['definition']^.U['model'], 'r2');
      CheckEqual(Save(EDITH, 'team', ALONE, 2), 3);
    finally
      Close;
    end;
    Open(fn);
    try
      CheckEqual(_Safe(fWriter.LoadSwarm(EDITH, 'team', 0))^.I['version'], 3);
      CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 0))^.I['version'], 2);
      CheckEqual(_Safe(fWriter.Resolve(EDITH, 'team', 1))^.I['version'], 1);
    finally
      Close;
    end;
  finally
    DeleteFile(fn);
  end;
end;

end.
