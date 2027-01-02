/// regression tests of the swarms of a server: its users, its client, its agents
unit test.harness.graph.swarmserver;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.app.swarm,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// the swarms, as the users of a server and their agents are given them
  TTestGraphSwarmServer = class(TGraphTest)
  published
    /// who reads, writes and publishes a swarm, from the version it read
    procedure Swarms;
  end;


implementation

{ TTestGraphSwarmServer }

procedure TTestGraphSwarmServer.Swarms;
const
  PW = 'a long enough password';
  PORT = 18963;
  NAMES: array[0 .. 4] of RawUtf8 = ('adam', 'edith', 'eric', 'omar', 'vera');
  ROLES: array[0 .. 4] of TGraphRole = (grAdmin, grEditor, grEditor,
    grOperator, grViewer);
  ADAM = 0;
  EDITH = 1;
  ERIC = 2;
  OMAR = 3;
  VERA = 4;
  // the calls up to READS read, the other ones write
  READS = 2;
  CALLS = 6;
  SECRET_PROMPT = 'You manage in private.';
var
  impl: TGraphService;
  own, agent: IGraphService;
  server: TGraphServer;
  users: TGraphUserDynArray;
  clients: array[0 .. 4] of TGraphClient;
  svc: array[0 .. 4] of IGraphService;
  first, second, row, kept: variant;
  members: PDocVariantData;
  said: RawUtf8;
  i, c: PtrInt;

  // a team of two, whose manager delegates to its reviewer
  function Team(aCalls: integer): variant;
  begin
    result := _JsonFast(FormatUtf8('{"members":[{"agent":"manager",' +
      '"version":1},{"agent":"reviewer","version":2}],' +
      '"entryPoints":["manager"],"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"delegate"}],"maxDepth":4,"maxCalls":%,' +
      '"maxUsd":0}', [aCalls]));
  end;

  // the published agents which Team pins: manager at 1, reviewer at 2
  procedure Staff(const aService: IGraphService);
  begin
    CheckEqual(aService.SaveAgentVersion('manager', _ObjFast([
      'model', 'test-model', 'systemPrompt', SECRET_PROMPT]), 0), 1);
    aService.ApproveAgentVersion('manager', 1);
    aService.PublishAgent('manager', 1);
    CheckEqual(aService.SaveAgentVersion('reviewer', _ObjFast([
      'model', 'test-model', 'systemPrompt', 'You review.']), 0), 1);
    aService.ApproveAgentVersion('reviewer', 1);
    aService.PublishAgent('reviewer', 1);
    CheckEqual(aService.SaveAgentVersion('reviewer', _ObjFast([
      'model', 'test-model', 'systemPrompt', 'You review twice.']), 1), 2);
    aService.ApproveAgentVersion('reviewer', 2);
    aService.PublishAgent('reviewer', 2);
  end;

  // the row of a swarm in what a user lists, nil if it is not there
  function Listed(const aService: IGraphService;
    const aName: RawUtf8): PDocVariantData;
  var
    n: PtrInt;
  begin
    kept := aService.ListSwarms;
    for n := 0 to _Safe(kept)^.Count - 1 do
    begin
      result := _Safe(_Safe(kept)^.Values[n]);
      if IdemPropNameU(result^.U['name'], aName) then
        exit;
    end;
    result := nil;
  end;

  function Refused(const aService: IGraphService; aCall: integer;
    aVersion: integer = 1; aBase: integer = 0): boolean;
  begin
    result := false;
    said := '';
    try
      case aCall of
        0:
          aService.ListSwarms;
        1:
          aService.LoadSwarm('team', 0);
        2:
          aService.ValidateSwarm(first);
        3:
          aService.SaveSwarmVersion('team', first, aBase);
        4:
          aService.PublishSwarm('team', aVersion);
        5:
          aService.SaveAgentDraft('proposal', _ObjFast(['model', 'test-model']),
            0, 'mcp:designer');
        6:
          aService.SaveSwarmDraft('proposal', first, 0, 'mcp:designer');
      end;
    except
      on E: EGraph do
      begin
        result := true;
        StringToUtf8(E.Message, said);
      end;
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  own := impl;
  server := nil;
  FillCharFast(clients, SizeOf(clients), 0);
  try
    Check(impl.SwarmWriter <> nil, 'the run host has a writer of swarms');
    users := nil;
    SetLength(users, length(NAMES));
    for i := 0 to high(NAMES) do
    begin
      users[i].Name := NAMES[i];
      users[i].Password := PW;
      users[i].Role := ROLES[i];
    end;
    server := TGraphServer.CreateFor(impl, users, PORT);
    for i := 0 to high(NAMES) do
    begin
      clients[i] := TGraphClient.Create('127.0.0.1', PORT, NAMES[i], PW);
      svc[i] := clients[i].Service;
    end;
    first := Team(16);
    second := Team(8);
    Staff(svc[EDITH]);
    // what is wrong in a swarm is said at the other end too
    CheckEqual(length(svc[EDITH].ValidateSwarm(first)), 0,
      RawUtf8ArrayToCsv(svc[EDITH].ValidateSwarm(first), '; '));
    Check(length(svc[EDITH].ValidateSwarm(_JsonFast('{"members":[{"agent":' +
      '"manager","version":1},{"agent":"reviewer","version":2}],' +
      '"entryPoints":["manager"],"communicationFlows":[{"from":"manager",' +
      '"to":"reviewer","mode":"chat"}]}'))) > 0, 'only delegate');
    Check(length(svc[EDITH].ValidateSwarm(_JsonFast('{"members":[{"agent":' +
      '"manager"}],"entryPoints":["manager"]}'))) > 0, 'a pin is mandatory');
    // its members are the agents of who asks: the ones of Edith are nobody
    // else's, whatever the role
    Check(length(svc[ERIC].ValidateSwarm(first)) > 0, 'another editor');
    Check(length(svc[ADAM].ValidateSwarm(first)) > 0, 'an administrator');
    Check(length(svc[VERA].ValidateSwarm(first)) > 0, 'a viewer');
    Check(length(own.ValidateSwarm(first)) > 0, 'no user');
    // nobody has any
    for i := 0 to high(NAMES) do
    begin
      CheckEqual(_Safe(svc[i].ListSwarms)^.Count, 0, NAMES[i]);
      Check(VarIsNull(svc[i].LoadSwarm('team', 0)), NAMES[i]);
    end;
    CheckEqual(_Safe(own.ListSwarms)^.Count, 0);
    // a viewer and an operator read, and write nothing
    for i := OMAR to VERA do
      for c := 0 to CALLS do
        Check(Refused(svc[i], c) = (c > READS),
          FormatUtf8('% calls %: %', [NAMES[i], c, said]));
    // nor does who has no such agents, with the right to write
    Check(Refused(svc[ERIC], 3), 'the members of another user');
    Check(Refused(svc[ADAM], 3), 'the members of another user');
    Check(Refused(own, 3), 'the members of a user');
    CheckEqual(_Safe(svc[ERIC].ListSwarms)^.Count, 0);
    // an editor writes its first version, which is a draft
    CheckEqual(svc[EDITH].SaveSwarmVersion('team', first, 0), 1);
    Check(Listed(svc[EDITH], 'team') <> nil);
    with Listed(svc[EDITH], 'team')^ do
    begin
      CheckEqual(I['version'], 1);
      CheckEqual(I['published'], 0);
    end;
    // it came back as it was written, with pins and nothing of the agents
    row := svc[EDITH].LoadSwarm('team', 0);
    Check(IdemPropNameU(_Safe(row)^.U['name'], 'team'));
    CheckEqual(_Safe(row)^.I['version'], 1);
    CheckEqual(_Safe(row)^.I['published'], 0);
    CheckEqual(_Safe(row)^.O['definition']^.I['maxCalls'], 16);
    CheckEqual(_Safe(row)^.O['definition']^.A['entryPoints']^.Count, 1);
    CheckEqual(_Safe(row)^.O['definition']^.A['communicationFlows']^.Count, 1);
    members := _Safe(row)^.O['definition']^.A['members'];
    CheckEqual(members^.Count, 2);
    for i := 0 to members^.Count - 1 do
      with _Safe(members^.Values[i])^ do
      begin
        Check(I['version'] > 0, 'a pin');
        Check(GetValueIndex('definition') < 0, 'only a pin');
      end;
    Check(PosEx(SECRET_PROMPT, VariantSaveJson(row)) = 0);
    Check(PosEx('test-model', VariantSaveJson(row)) = 0);
    Check(PosEx('test-model', VariantSaveJson(svc[EDITH].ListSwarms)) = 0);
    Check(not VarIsNull(svc[EDITH].LoadSwarm('TEAM', 1)), 'as the catalogue');
    Check(VarIsNull(svc[EDITH].LoadSwarm('team', 2)), 'no such version');
    Check(VarIsNull(svc[EDITH].LoadSwarm('other', 0)), 'no such swarm');
    // it is hers alone: not of another editor, of an administrator, nor of
    // the program itself
    for i := 0 to high(NAMES) do
      if i <> EDITH then
      begin
        Check(Listed(svc[i], 'team') = nil, NAMES[i]);
        Check(VarIsNull(svc[i].LoadSwarm('team', 0)), NAMES[i]);
        Check(VarIsNull(svc[i].LoadSwarm('team', 1)), NAMES[i]);
      end;
    Check(Listed(own, 'team') = nil, 'no user');
    Check(VarIsNull(own.LoadSwarm('team', 0)), 'no user');
    // nobody else publishes it
    Check(Refused(svc[ADAM], 4), 'an administrator publishes it');
    Check(Refused(svc[ERIC], 4), 'another editor publishes it');
    Check(Refused(own, 4), 'no user publishes it');
    CheckEqual(Listed(svc[EDITH], 'team')^.I['published'], 0);
    // only what a launcher resolves has what its agents are, for its user
    row := impl.SwarmWriter.Resolve('edith', 'team', 0);
    Check(VarIsNull(row), 'a draft is not executed');
    Check(Refused(svc[EDITH], 4, 2), 'no such version to publish');
    svc[EDITH].PublishSwarm('team', 1);
    CheckEqual(Listed(svc[EDITH], 'team')^.I['published'], 1);
    CheckEqual(_Safe(svc[EDITH].LoadSwarm('team', 0))^.I['published'], 1);
    row := impl.SwarmWriter.Resolve('edith', 'team', 0);
    Check(not VarIsNull(row), 'published');
    CheckEqual(_Safe(row)^.I['version'], 1);
    members := _Safe(row)^.O['definition']^.A['members'];
    CheckEqual(members^.Count, 2);
    for i := 0 to members^.Count - 1 do
      CheckEqual(_Safe(members^.Values[i])^.O['definition']^.U['model'],
        'test-model');
    Check(VarIsNull(impl.SwarmWriter.Resolve('eric', 'team', 0)));
    Check(VarIsNull(impl.SwarmWriter.Resolve('adam', 'team', 1)));
    Check(VarIsNull(impl.SwarmWriter.Resolve('', 'team', 0)));
    // and a service still gives pins, once it is published
    Check(PosEx('test-model',
      VariantSaveJson(svc[EDITH].LoadSwarm('team', 1))) = 0);
    // only from the version which was read
    Check(Refused(svc[EDITH], 3, 0, 0), 'it is stored already');
    Check(Refused(svc[EDITH], 3, 0, 2), 'a version which is not there yet');
    CheckEqual(svc[EDITH].SaveSwarmVersion('team', second, 1), 2);
    Check(Refused(svc[EDITH], 3, 0, 1), 'the version before');
    // the new draft is not published, and what was published stays so
    with Listed(svc[EDITH], 'team')^ do
    begin
      CheckEqual(I['version'], 2);
      CheckEqual(I['published'], 1);
    end;
    CheckEqual(_Safe(impl.SwarmWriter.Resolve('edith', 'team', 0))^.
      I['version'], 1, 'what is executed did not move');
    // a version does not change
    CheckEqual(_Safe(svc[EDITH].LoadSwarm('team', 1))^.O['definition']^.
      I['maxCalls'], 16);
    CheckEqual(_Safe(svc[EDITH].LoadSwarm('team', 2))^.O['definition']^.
      I['maxCalls'], 8);
    CheckEqual(_Safe(svc[EDITH].LoadSwarm('team', 0))^.I['version'], 2);
    // only the last one is published
    Check(Refused(svc[EDITH], 4, 1), 'an old version published again');
    Check(Refused(svc[EDITH], 4, 3), 'a version which is not there');
    CheckEqual(Listed(svc[EDITH], 'team')^.I['published'], 1);
    svc[EDITH].PublishSwarm('team', 2);
    CheckEqual(Listed(svc[EDITH], 'team')^.I['published'], 2);
    CheckEqual(_Safe(impl.SwarmWriter.Resolve('edith', 'team', 0))^.
      O['definition']^.I['maxCalls'], 8);
    CheckEqual(_Safe(impl.SwarmWriter.Resolve('edith', 'team', 1))^.
      O['definition']^.I['maxCalls'], 16, 'a pinned version');
    // the same name is another swarm for each of them
    Staff(svc[ERIC]);
    Staff(own);
    Check(Refused(svc[ERIC], 3, 0, 2), 'eric has no version 2');
    CheckEqual(svc[ERIC].SaveSwarmVersion('team', second, 0), 1);
    CheckEqual(own.SaveSwarmVersion('team', second, 0), 1);
    CheckEqual(Listed(svc[ERIC], 'team')^.I['published'], 0);
    CheckEqual(Listed(own, 'team')^.I['published'], 0);
    CheckEqual(Listed(svc[EDITH], 'team')^.I['version'], 2);
    Check(Listed(svc[ADAM], 'team') = nil);
    own.PublishSwarm('team', 1);
    CheckEqual(Listed(own, 'team')^.I['published'], 1);
    CheckEqual(Listed(svc[ERIC], 'team')^.I['published'], 0);
    // an agent has none of it, whoever its user is and whatever it may do
    agent := TGraphAgentGate.Create(impl, 'edith', grAdmin, {everygraph=}true,
      nil);
    for c := 0 to CALLS do
    begin
      Check(Refused(agent, c, 2, 2), FormatUtf8('an agent calls %', [c]));
      Check(PosEx('not for an agent', said) > 0, said);
    end;
    agent := TGraphAgentGate.Create(impl, 'edith', grEditor, {everygraph=}true,
      nil);
    for c := 0 to CALLS do
      Check(Refused(agent, c, 2, 2), FormatUtf8('her agent calls %', [c]));
    agent := TGraphLocalGate.Create(impl);
    for c := 0 to CALLS do
      Check(Refused(agent, c, 1, 1), FormatUtf8('a local agent calls %', [c]));
    agent := nil;
    CheckEqual(Listed(svc[EDITH], 'team')^.I['version'], 2);
    CheckEqual(Listed(own, 'team')^.I['version'], 1);
    // the role counts at each call, for a draft its user could publish
    users[ERIC].Role := grOperator;
    server.SetUsers(users);
    Check(Refused(svc[ERIC], 4, 1, 1), 'an operator publishes');
    Check(Refused(svc[ERIC], 3, 1, 1), 'an operator writes');
    Check(Listed(svc[ERIC], 'team') <> nil, 'and still reads');
    CheckEqual(Listed(svc[ERIC], 'team')^.I['published'], 0);
    users[ERIC].Role := grEditor;
    server.SetUsers(users);
    svc[ERIC].PublishSwarm('team', 1);
    CheckEqual(Listed(svc[ERIC], 'team')^.I['published'], 1);
    CheckEqual(svc[EDITH].SaveAgentDraft('manager', _ObjFast([
      'model', 'test-model', 'systemPrompt', SECRET_PROMPT]), 1, 'mcp:designer'), 2);
    row := svc[EDITH].LoadAgent('manager', 0);
    CheckEqual(_Safe(row)^.U['origin'], 'mcp:designer');
    CheckEqual(_Safe(row)^.I['published'], 1);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(svc[ERIC].LoadAgent('manager', 0))^.I['version'], 1);
    CheckEqual(svc[EDITH].SaveSwarmDraft('team', second, 2, 'mcp:designer'), 3);
    row := svc[EDITH].LoadSwarm('team', 0);
    CheckEqual(_Safe(row)^.U['origin'], 'mcp:designer');
    CheckEqual(_Safe(row)^.I['published'], 2);
    CheckEqual(_Safe(svc[ERIC].LoadSwarm('team', 0))^.I['version'], 1);
    try
      svc[EDITH].SaveAgentDraft('manager', _ObjFast([
        'model', 'test-model', 'write', true]), 2, 'mcp:designer');
      Check(false, 'the remote service must enforce the policy too');
    except
      on E: EGraph do
        CheckEqual(_Safe(svc[EDITH].LoadAgent('manager', 0))^.I['version'], 2);
    end;
  finally
    agent := nil;
    for i := 0 to high(NAMES) do
    begin
      svc[i] := nil;
      clients[i].Free;
    end;
    server.Free;
    own := nil;
    Close;
  end;
end;

end.
