/// regression tests of the server of the graphs, its client and its users
unit test.harness.graph.server;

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
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.version,
  harness.app.graph.version,
  harness.app.subgraph,
  harness.app.secrets,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.daemon,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// the server of the graphs, its client and its users
  TTestGraphServer = class(TGraphTest)
  published
    procedure Remote;
    procedure Roles;
    procedure Owners;
    procedure UsersLive;
    procedure Agents;
  end;


implementation

{ TTestGraphServer }

procedure TTestGraphServer.Remote;
var
  impl: TGraphService;
  local, svc: IGraphService;
  server: TGraphServer;
  client: TGraphClient;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  g: TGraphDef;
  run, events: variant;
  id: Int64;
  i: integer;
begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  local := impl;
  server := nil;
  client := nil;
  g := Diamond;
  try
    // a server needs a real password
    try
      TGraphServer.Create(impl, 'me', 'short', 18920).Free;
      Check(false, 'short password');
    except
      on EGraphRemote do
        ;
    end;
    server := TGraphServer.Create(impl, 'me', 'a long enough password', 18920);
    // the wrong password, and the users every mORMot server has
    try
      TGraphClient.Create('127.0.0.1', 18920, 'me', 'another password').Free;
      Check(false, 'wrong password');
    except
      on EGraphRemote do
        ;
    end;
    try
      TGraphClient.Create('127.0.0.1', 18920, 'Admin', 'synopse').Free;
      Check(false, 'default user');
    except
      on EGraphRemote do
        ;
    end;
    // nothing is answered without a session
    port := THttpPort.Create(5000);
    http := port;
    port.Reach := hrAll;
    call.Method := 'GET';
    call.Url := 'http://127.0.0.1:18920/harness/GraphService/Names';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403);
    Check(PosEx('diamond', reply.Body) = 0);
    // the same service, from elsewhere
    client := TGraphClient.Create('127.0.0.1', 18920, 'me',
      'a long enough password');
    svc := client.Service;
    CheckEqual(_Safe(svc.Catalog)^.Count, _Safe(local.Catalog)^.Count);
    svc.Save('diamond', g.ToVariant);
    CheckEqual(RawUtf8ArrayToCsv(local.Names), 'diamond');
    CheckEqual(RawUtf8ArrayToCsv(svc.Names), 'diamond');
    CheckEqual(length(svc.Validate(g.ToVariant)), 0);
    run := svc.Load('diamond');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 5);
    CheckEqual(_Safe(_Safe(run)^.Value['links'])^.Count, 5, 'links by variable');
    Check(VarIsNull(svc.Load('nothing')));
    id := svc.Start('diamond', _Json('{"go":"yes","lat":48.8566137}',
      JSON_FAST_FLOAT), 0);
    Check(id > 0);
    for i := 1 to 200 do
    begin
      run := svc.Run(id);
      if _Safe(run)^.U['state'] <> 'running' then
        break;
      SleepHiRes(25);
    end;
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 5);
    // a number is still a number at the other end
    CheckEqual(VariantSaveJson(_Safe(_Safe(run)^.Value['input'])^.Value['lat']),
      '48.8566137');
    events := svc.Events(id, 0);
    Check(_Safe(events)^.Count >= 6);
    CheckEqual(_Safe(svc.Events(id, _Safe(events)^.Count))^.Count, 0);
    CheckEqual(_Safe(svc.List)^.Count, 1);
    CheckEqual(_Safe(svc.Runs('diamond', 10))^.Count, 1);
    // an error of the service is an error for the caller
    try
      svc.Start('nothing', run, 0);
      Check(false, 'unknown graph');
    except
      on E: EGraph do
        CheckEqual(StringToUtf8(E.Message), 'Unknown graph [nothing]');
    end;
  finally
    svc := nil;
    client.Free;
    server.Free;
    g.Free;
    local := nil;
    Close;
  end;
end;

procedure TTestGraphServer.Roles;
const
  PW = 'a long enough password';
  NAMES: array[TGraphRole] of RawUtf8 = ('vera', 'omar', 'edith', 'adam');
var
  impl: TGraphService;
  server: TGraphServer;
  users: TGraphUserDynArray;
  clients: array[TGraphRole] of TGraphClient;
  svc: array[TGraphRole] of IGraphService;
  vault: TStoredSecrets;
  keep: ISecretStore;
  role: TGraphRole;
  g: TGraphDef;
  def, input: variant;
  id: Int64;
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  one: TGraphClient;
  own: IGraphService;

  // which roles may do this, from the least one
  procedure May(aFrom: TGraphRole; const aWhat: RawUtf8; aCall: integer);
  var
    r: TGraphRole;
    done: boolean;
  begin
    for r := low(r) to high(r) do
    begin
      done := true;
      try
        case aCall of
          0:
            svc[r].List;
          1:
            svc[r].Run(id);
          2:
            svc[r].Start('plain', input, 0);
          3:
            svc[r].Save('by-' + NAMES[r], def);
          4:
            svc[r].SecretNames;
          5:
            svc[r].SetSecret('KEY_' + UpperCase(NAMES[r]), 'value-1');
          6:
            svc[r].Prune(100);
          7:
            svc[r].SetCredential('c-' + NAMES[r],
              '{"kind":"bearer","token":"tok-12345"}', '');
          8:
            svc[r].StartDraft('plain', input, 0);
          9:
            svc[r].Activate('plain', false);
          10:
            svc[r].Stop(id);
          11:
            svc[r].RemoveSecret('NOT_THERE');
          12:
            svc[r].LetAgentsRun('plain', true);
          13:
            svc[r].StartByAgent('plain', input, {draft=}false, 'mcp:a');
          14:
            svc[r].StartByAgent('plain', input, {draft=}true, 'mcp:a');
        end;
      except
        done := false;
      end;
      Check(done = (r >= aFrom), FormatUtf8('% as %', [aWhat, NAMES[r]]));
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  own := impl;
  server := nil;
  d := nil;
  one := nil;
  config := TGraphDaemonConfig.Create;
  FillCharFast(clients, SizeOf(clients), 0);
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    // every method which a role names is one of the service
    CheckEqual(length(GraphRoleMethods(grViewer)), 25);
    Check(length(GraphRoleMethods(grEditor)) > length(GraphRoleMethods(grOperator)));
    Check(GraphRoleMethods(grAdmin) = nil);
    users := nil;
    SetLength(users, 4);
    for role := low(role) to high(role) do
    begin
      users[ord(role)].Name := NAMES[role];
      users[ord(role)].Password := PW;
      users[ord(role)].Role := role;
    end;
    // a name twice, or a short password, starts nothing
    users[1].Name := 'VERA';
    try
      TGraphServer.CreateFor(impl, users, 18925).Free;
      Check(false, 'twice');
    except
      on EGraphRemote do
        ;
    end;
    users[1].Name := 'omar';
    users[2].Password := 'short';
    try
      TGraphServer.CreateFor(impl, users, 18925).Free;
      Check(false, 'short');
    except
      on EGraphRemote do
        ;
    end;
    users[2].Password := PW;
    server := TGraphServer.CreateFor(impl, users, 18925);
    for role := low(role) to high(role) do
    begin
      clients[role] := TGraphClient.Create('127.0.0.1', 18925, NAMES[role], PW);
      svc[role] := clients[role].Service;
    end;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    def := g.ToVariant;
    impl.Save('plain', def);
    id := impl.Start('plain', input, 0);
    Check(impl.WaitFor(id, 10000));
    May(grViewer, 'list', 0);
    May(grViewer, 'run', 1);
    May(grOperator, 'start', 2);
    May(grOperator, 'stop', 10);
    May(grEditor, 'save', 3);
    May(grEditor, 'start a draft', 8);
    May(grEditor, 'activate', 9);
    May(grEditor, 'names of the secrets', 4);
    May(grEditor, 'let the agents run', 12);
    May(grOperator, 'an agent starts', 13);
    May(grEditor, 'an agent starts a draft', 14);
    May(grAdmin, 'a secret', 5);
    May(grAdmin, 'remove a secret', 11);
    May(grAdmin, 'a credential', 7);
    May(grAdmin, 'prune', 6);
    // nothing of what was refused was done
    CheckEqual(RawUtf8ArrayToCsv(impl.SecretNames), 'KEY_ADAM');
    Check(PosEx('by-vera', RawUtf8ArrayToCsv(impl.Names)) = 0);
    Check(PosEx('by-omar', RawUtf8ArrayToCsv(impl.Names)) = 0);
    Check(PosEx('by-edith', RawUtf8ArrayToCsv(impl.Names)) > 0);
    for role := low(role) to high(role) do
    begin
      svc[role] := nil;
      FreeAndNil(clients[role]);
    end;
    FreeAndNil(server);
    // the same from the configuration of a daemon
    config.Database := '';
    config.Port := 18926;
    config.User := 'me';
    config.PasswordEnv := 'EDITOR_PW';
    config.Users := _JsonFast('[{"Name":"eve","PasswordEnv":"EDITOR_PW",' +
      '"Role":"owner"}]');
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath,
        TFakeSecrets.Create).Free;
      Check(false, 'no such role');
    except
      on EGraphDaemon do
        ;
    end;
    config.Users := _JsonFast('[{"Name":"eve","PasswordEnv":"NOT_SET",' +
      '"Role":"viewer"}]');
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath,
        TFakeSecrets.Create).Free;
      Check(false, 'no password');
    except
      on EGraphDaemon do
        ;
    end;
    config.Users := _JsonFast('[{"Name":"eve","PasswordEnv":"EDITOR_PW",' +
      '"Role":"Viewer"}]');
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath,
      TFakeSecrets.Create);
    one := TGraphClient.Create('127.0.0.1', 18926, 'eve', PW);
    Check(_Safe(one.Service.List)^.Count = 0);
    try
      one.Service.Save('hers', def);
      Check(false, 'a viewer writes nothing');
    except
      on Exception do
        ;
    end;
    FreeAndNil(one);
    one := TGraphClient.Create('127.0.0.1', 18926, 'me', PW);
    one.Service.Save('mine', def);
    CheckEqual(_Safe(one.Service.List)^.Count, 1);
  finally
    one.Free;
    d.Free;
    config.Free;
    for role := low(role) to high(role) do
    begin
      svc[role] := nil;
      clients[role].Free;
    end;
    server.Free;
    g.Free;
    own := nil;
    keep := nil;
    Close;
  end;
end;

procedure TTestGraphServer.Owners;
const
  PW = 'a long enough password';
  NAMES: array[0 .. 4] of RawUtf8 = ('adam', 'edith', 'eric', 'omar', 'vera');
  ROLES: array[0 .. 4] of TGraphRole = (grAdmin, grEditor, grEditor,
    grOperator, grViewer);
  ADAM = 0;
  EDITH = 1;
  ERIC = 2;
  OMAR = 3;
  VERA = 4;
var
  impl: TGraphService;
  own: IGraphService;
  server: TGraphServer;
  users: TGraphUserDynArray;
  clients: array[0 .. 4] of TGraphClient;
  svc: array[0 .. 4] of IGraphService;
  g: TGraphDef;
  def, input, calls, seen: variant;
  id, legacy: Int64;
  i: PtrInt;

  function Listed(aWho: integer; const aName: RawUtf8): PDocVariantData;
  var
    all: variant;
    n: PtrInt;
  begin
    all := svc[aWho].List;
    for n := 0 to _Safe(all)^.Count - 1 do
    begin
      result := _Safe(_Safe(all)^.Values[n]);
      if result^.U['name'] = aName then
      begin
        // kept while it is looked at
        calls := _Safe(all)^.Values[n];
        result := _Safe(calls);
        exit;
      end;
    end;
    result := nil;
  end;

  function Refused(aWho, aCall: integer; const aName: RawUtf8;
    const aSaid: RawUtf8 = ''): boolean;
  begin
    result := false;
    try
      case aCall of
        0:
          svc[aWho].Start(aName, input, 0);
        1:
          svc[aWho].Save(aName, def);
        2:
          svc[aWho].Activate(aName, true);
        3:
          svc[aWho].Share(aName, true);
        4:
          svc[aWho].Events(id, 0);
        5:
          svc[aWho].Stop(id);
        6:
          svc[aWho].Save(aName, calls);
        7:
          svc[aWho].StartDraft(aName, input, 0);
        8:
          svc[aWho].Publish(aName);
        9:
          svc[aWho].Start('legacy', input, id);
      end;
    except
      on E: Exception do
        result := (aSaid = '') or
                  (PosEx(aSaid, StringToUtf8(E.Message)) > 0);
    end;
  end;

  function Calling(const aGraph: RawUtf8): variant;
  var
    c: TGraphDef;
  begin
    c := TGraphDef.Create;
    try
      c.AddNode('t', 'trigger.manual');
      c.AddNode('call', 'graph.run', JsonEncode(['graph', aGraph]));
      c.AddLink('t', 'out', 'call', 'in');
      result := c.ToVariant;
    finally
      c.Free;
    end;
  end;

begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  impl := TGraphService.Create(fDb, fRegistry);
  own := impl;
  server := nil;
  FillCharFast(clients, SizeOf(clients), 0);
  g := TGraphDef.Create;
  try
    users := nil;
    SetLength(users, length(NAMES));
    for i := 0 to high(NAMES) do
    begin
      users[i].Name := NAMES[i];
      users[i].Password := PW;
      users[i].Role := ROLES[i];
    end;
    server := TGraphServer.CreateFor(impl, users, 18927);
    for i := 0 to high(NAMES) do
    begin
      clients[i] := TGraphClient.Create('127.0.0.1', 18927, NAMES[i], PW);
      svc[i] := clients[i].Service;
    end;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    def := g.ToVariant;
    // what was there before the users, and what an administrator writes
    impl.Save('legacy', def);
    svc[ADAM].Save('common', def);
    for i := 0 to high(NAMES) do
    begin
      Check(Listed(i, 'legacy') <> nil, 'legacy');
      Check(Listed(i, 'common') <> nil, 'common');
      Check(Listed(i, 'common')^.B['shared']);
      Check(Listed(i, 'common')^.B['canShare'] = (i = ADAM));
    end;
    // what an editor writes is its own, from the only write which stores it
    Check(fDb.Orm.Execute('create trigger OnlyOne before update on Graph ' +
      'begin select raise(abort,''another write''); end'));
    Check(fDb.Orm.Execute('create trigger Owned before insert on Graph when ' +
      'new.Owner<>''edith'' begin select raise(abort,''of nobody''); end'));
    svc[EDITH].Save('hers', def);
    Check(fDb.Orm.Execute('drop trigger Owned'));
    Check(fDb.Orm.Execute('drop trigger OnlyOne'));
    Check(Listed(EDITH, 'hers') <> nil);
    CheckEqual(Listed(EDITH, 'hers')^.U['owner'], 'edith');
    Check(not Listed(EDITH, 'hers')^.B['shared']);
    Check(Listed(EDITH, 'hers')^.B['canShare']);
    Check(Listed(ADAM, 'hers') <> nil, 'an administrator sees everything');
    Check(Listed(ADAM, 'hers')^.B['canShare']);
    for i := ERIC to VERA do
    begin
      Check(Listed(i, 'hers') = nil, NAMES[i]);
      Check(PosEx('hers', RawUtf8ArrayToCsv(svc[i].Names)) = 0);
      Check(VarIsEmptyOrNull(svc[i].Load('hers')));
      CheckEqual(_Safe(svc[i].Runs('hers', 10))^.Count, 0);
      Check(VarIsEmptyOrNull(svc[i].TriggerStates('hers')));
    end;
    Check(not VarIsEmptyOrNull(svc[EDITH].Load('hers')));
    Check(Refused(ERIC, 0, 'hers', 'Unknown graph'), 'start');
    Check(Refused(OMAR, 0, 'hers', 'Unknown graph'), 'start as an operator');
    Check(Refused(ERIC, 1, 'hers', 'is taken'), 'save');
    // even if it was stored after the server looked at this name
    try
      impl.Writer.Save('hers', def, GraphBy('eric', '', GRAPH_ANY_VERSION,
        'eric'));
      Check(false, 'taken meanwhile');
    except
      on E: EGraph do
        Check(PosEx('is taken', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(Listed(EDITH, 'hers')^.U['owner'], 'edith');
    Check(Refused(ERIC, 2, 'hers', 'Unknown graph'), 'activate');
    Check(Refused(ERIC, 3, 'hers', 'Unknown graph'), 'share');
    Check(Refused(ERIC, 7, 'hers', 'Unknown graph'), 'start a draft');
    Check(Refused(ERIC, 8, 'hers', 'Unknown graph'), 'publish');
    Check(not svc[ERIC].Remove('hers'), 'remove');
    Check(not VarIsEmptyOrNull(impl.Load('hers')), 'it is still there');
    // and so are its runs
    id := svc[EDITH].Start('hers', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc[EDITH].Run(id))^.U['state'], 'completed');
    CheckEqual(_Safe(svc[ADAM].Run(id))^.U['state'], 'completed');
    Check(_Safe(svc[EDITH].Events(id, 0))^.Count >= 0);
    CheckEqual(_Safe(svc[EDITH].Runs('hers', 10))^.Count, 1);
    Check(PosEx('"hers"', _Safe(svc[EDITH].Runs('', 50))^.ToJson) > 0);
    Check(PosEx('"hers"', _Safe(svc[ADAM].Runs('', 50))^.ToJson) > 0);
    for i := ERIC to VERA do
    begin
      Check(VarIsEmptyOrNull(svc[i].Run(id)), NAMES[i]);
      Check(PosEx('"hers"', _Safe(svc[i].Runs('', 50))^.ToJson) = 0, NAMES[i]);
    end;
    Check(Refused(ERIC, 4, '', 'Unknown run'), 'events');
    Check(Refused(OMAR, 5, '', 'Unknown run'), 'stop');
    Check(Refused(ERIC, 9, '', 'Unknown run'), 'a run of hers again');
    // the limit is the one of the runs which are seen, not of all of them
    CheckEqual(_Safe(svc[ERIC].Runs('', 2))^.Count, 0, 'nothing ran yet');
    legacy := svc[ERIC].Start('legacy', input, 0);
    Check(impl.WaitFor(legacy, 10000));
    for i := 1 to 3 do
      Check(impl.WaitFor(svc[EDITH].Start('hers', input, 0), 10000));
    for i := EDITH to VERA do
    begin
      seen := svc[i].Runs('', 2);
      if i = EDITH then
        CheckEqual(_Safe(seen)^.Count, 2)
      else
      begin
        CheckEqual(_Safe(seen)^.Count, 1, NAMES[i]);
        CheckEqual(_Safe(_Safe(seen)^.Values[0])^.I['id'], legacy);
      end;
    end;
    CheckEqual(_Safe(svc[ADAM].Runs('', 2))^.Count, 2);
    // a graph does not execute what its writer does not see
    calls := Calling('hers');
    Check(Refused(ERIC, 6, 'his', 'calls an unknown graph'), 'call');
    calls := Calling('{{in.name}}');
    Check(Refused(ERIC, 6, 'his', 'should name the graph'), 'a computed name');
    svc[ADAM].Save('any', calls);
    // nor as what it starts when it fails
    calls := g.ToVariant;
    _Safe(calls)^.AddOrUpdateValue('settings',
      _ObjFast(['onFailure', 'hers']));
    Check(Refused(ERIC, 6, 'his', 'onFailure names an unknown graph'),
      'on failure');
    _Safe(calls)^.AddOrUpdateValue('settings',
      _ObjFast(['onFailure', 'legacy']));
    Check(not Refused(ERIC, 6, 'his'), 'what everyone sees handles it');
    calls := Calling('legacy');
    Check(not Refused(ERIC, 6, 'his'), 'what everyone sees is called');
    calls := Calling('hers');
    Check(not Refused(EDITH, 6, 'hers-too'), 'its own is called');
    // shared, the other users have it for what their role allows
    Check(Refused(ERIC, 3, 'legacy', 'is not yours'), 'not his to share');
    svc[EDITH].Share('hers', true);
    for i := ERIC to VERA do
    begin
      Check(Listed(i, 'hers') <> nil, NAMES[i]);
      CheckEqual(Listed(i, 'hers')^.U['owner'], 'edith');
      Check(Listed(i, 'hers')^.B['shared']);
      Check(not Listed(i, 'hers')^.B['canShare']);
      CheckEqual(_Safe(svc[i].Run(id))^.U['state'], 'completed');
    end;
    Check(not Refused(OMAR, 0, 'hers'), 'an operator starts it');
    Check(Refused(VERA, 0, 'hers'), 'a viewer still starts nothing');
    Check(Refused(ERIC, 3, 'hers', 'is not yours'), 'its owner shares it');
    svc[EDITH].Share('hers', false);
    Check(Listed(ERIC, 'hers') = nil, 'kept again');
    Check(VarIsEmptyOrNull(svc[ERIC].Run(id)));
    // an administrator keeps for itself what belonged to nobody
    svc[ADAM].Share('legacy', false);
    Check(Listed(EDITH, 'legacy') = nil);
    CheckEqual(Listed(ADAM, 'legacy')^.U['owner'], 'adam');
    svc[ADAM].Share('legacy', true);
    Check(Listed(EDITH, 'legacy') <> nil);
    // a name is free again once its graph is removed
    Check(svc[EDITH].Remove('hers'));
    Check(not Refused(ERIC, 1, 'hers'), 'the name is free');
    CheckEqual(Listed(ERIC, 'hers')^.U['owner'], 'eric');
    Check(Listed(EDITH, 'hers') = nil);
    // a program with no user has nothing to share
    try
      impl.Share('legacy', true);
      Check(false, 'no user');
    except
      on EGraph do
        ;
    end;
  finally
    for i := 0 to high(NAMES) do
    begin
      svc[i] := nil;
      clients[i].Free;
    end;
    server.Free;
    g.Free;
    own := nil;
    Close;
  end;
end;

procedure TTestGraphServer.UsersLive;
const
  PW = 'a long enough password';
  PW2 = 'another long password';
var
  impl: TGraphService;
  own: IGraphService;
  server: TGraphServer;
  users: TGraphUserDynArray;
  adam, edith, nora: TGraphClient;
  g: TGraphDef;
  def: variant;
  hash: RawUtf8;
  config: TGraphDaemonConfig;
  d: TGraphDaemon;

  function Logs(const aName, aPassword: RawUtf8; aPort: integer = 18928): boolean;
  var
    c: TGraphClient;
  begin
    result := false;
    try
      c := TGraphClient.Create('127.0.0.1', aPort, aName, aPassword);
      try
        c.Service.Names;
        result := true;
      finally
        c.Free;
      end;
    except
      on Exception do
        ;
    end;
  end;

  function Saves(aClient: TGraphClient; const aName: RawUtf8): boolean;
  begin
    result := true;
    try
      aClient.Service.Save(aName, def);
    except
      result := false;
    end;
  end;

  function Lists(aClient: TGraphClient): boolean;
  begin
    result := true;
    try
      aClient.Service.List;
    except
      result := false;
    end;
  end;

  procedure Three;
  begin
    users := nil;
    SetLength(users, 3);
    users[0].Name := 'adam';
    users[0].Password := PW;
    users[0].Role := grAdmin;
    users[1].Name := 'edith';
    users[1].Password := PW;
    users[1].Role := grViewer;
    users[2].Name := 'nora';
    users[2].Hash := hash;
    users[2].Role := grEditor;
  end;

  function Refused: boolean;
  begin
    result := false;
    try
      server.SetUsers(users);
    except
      on EGraphRemote do
        result := true;
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  own := impl;
  server := nil;
  adam := nil;
  edith := nil;
  nora := nil;
  d := nil;
  config := TGraphDaemonConfig.Create;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    def := g.ToVariant;
    // what is kept of a password is not the password, and is for one name
    hash := GraphPasswordHash('nora', PW2);
    Check(hash[1] = '#');
    Check(PosEx(PW2, hash) = 0);
    Check(GraphPasswordHash('nora', PW2) <> hash, 'salted');
    try
      GraphPasswordHash('nora', 'short');
      Check(false, 'short');
    except
      on EGraphRemote do
        ;
    end;
    users := nil;
    SetLength(users, 2);
    users[0].Name := 'adam';
    users[0].Password := PW;
    users[0].Role := grAdmin;
    users[1].Name := 'edith';
    users[1].Password := PW;
    users[1].Role := grEditor;
    server := TGraphServer.CreateFor(impl, users, 18928);
    adam := TGraphClient.Create('127.0.0.1', 18928, 'adam', PW);
    edith := TGraphClient.Create('127.0.0.1', 18928, 'edith', PW);
    Check(Saves(edith, 'e1'));
    Check(not Logs('nora', PW2), 'not yet');
    // the users every server of the framework starts with are not there
    Check(not Logs('Admin', 'synopse'), 'Admin');
    Check(not Logs('Supervisor', 'synopse'), 'Supervisor');
    Check(not Logs('User', 'synopse'), 'User');
    // a new user, and another role for one who is logged in
    Three;
    server.SetUsers(users);
    Check(Lists(edith), 'logged in again by itself');
    Check(not Saves(edith, 'e2'), 'a viewer now');
    FreeAndNil(edith);
    edith := TGraphClient.Create('127.0.0.1', 18928, 'edith', PW);
    Check(not Saves(edith, 'e3'), 'a viewer who just logged in');
    Check(Lists(adam));
    Check(Saves(adam, 'a1'));
    Check(Logs('nora', PW2), 'by what is kept of her password');
    Check(not Logs('nora', PW), 'not by another password');
    Check(not Logs('nora', hash), 'not by what is kept');
    nora := TGraphClient.Create('127.0.0.1', 18928, 'nora', PW2);
    Check(Saves(nora, 'n1'));
    // what is wrong changes nothing
    Three;
    users[1].Password := 'short';
    Check(Refused, 'short');
    Three;
    users[2].Hash := 'not what is kept of a password';
    Check(Refused, 'not a hash');
    Three;
    users[2].Name := 'ADAM';
    Check(Refused, 'twice');
    users := nil;
    Check(Refused, 'nobody');
    Check(Saves(nora, 'n2'), 'still an editor');
    Check(Lists(edith));
    // a user who leaves is out at once
    Three;
    SetLength(users, 2);
    server.SetUsers(users);
    Check(not Lists(nora), 'gone');
    Check(not Logs('nora', PW2));
    Check(Lists(edith));
    FreeAndNil(nora);
    FreeAndNil(edith);
    FreeAndNil(adam);
    FreeAndNil(server);
    // the same from the configuration of a daemon
    config.Database := '';
    config.Port := 18929;
    config.User := 'me';
    config.PasswordEnv := 'EDITOR_PW';
    config.Users := _ObjFast([]);
    config.Users := _Arr([_ObjFast(['Name', 'nora', 'PasswordHash', hash,
      'Role', 'editor'])]);
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath,
      TFakeSecrets.Create);
    Check(Logs('nora', PW2, 18929));
    nora := TGraphClient.Create('127.0.0.1', 18929, 'nora', PW2);
    Check(Saves(nora, 'n3'));
    config.Users := _Arr([_ObjFast(['Name', 'nora', 'PasswordHash', hash,
      'Role', 'viewer']), _ObjFast(['Name', 'paul', 'PasswordHash',
      GraphPasswordHash('paul', PW2), 'Role', 'operator'])]);
    CheckEqual(d.SetUsers(config), 3);
    Check(Lists(nora));
    Check(not Saves(nora, 'n4'), 'a viewer now');
    Check(Logs('paul', PW2, 18929));
    Check(Logs('me', PW, 18929), 'the first user stays');
    config.Users := _Arr([_ObjFast(['Name', 'nora', 'Role', 'viewer'])]);
    try
      d.SetUsers(config);
      Check(false, 'no password');
    except
      on EGraphDaemon do
        ;
    end;
    Check(Logs('paul', PW2, 18929), 'nothing changed');
    // the first user too may have what is kept of its password
    config.PasswordEnv := '';
    config.PasswordHash := GraphPasswordHash('me', PW2);
    config.Users := _Arr([]);
    CheckEqual(d.SetUsers(config), 1);
    Check(Logs('me', PW2, 18929), 'the first user by its hash');
    Check(not Logs('me', PW, 18929));
    config.PasswordHash := '';
    config.PasswordEnv := 'EDITOR_PW';
    config.Users := _Arr([]);
    CheckEqual(d.SetUsers(config), 1);
    Check(not Lists(nora));
    Check(not Logs('paul', PW2, 18929));
  finally
    nora.Free;
    edith.Free;
    adam.Free;
    d.Free;
    config.Free;
    server.Free;
    g.Free;
    own := nil;
    Close;
  end;
end;

procedure TTestGraphServer.Agents;
const
  PW = 'a long enough password';
  NAMES: array[0 .. 4] of RawUtf8 = ('adam', 'edith', 'eric', 'omar', 'vera');
  ROLES: array[0 .. 4] of TGraphRole = (grAdmin, grEditor, grEditor,
    grOperator, grViewer);
  ADAM = 0;
  EDITH = 1;
  ERIC = 2;
  OMAR = 3;
  VERA = 4;
  READS = 3;
var
  impl: TGraphService;
  own, agent: IGraphService;
  server: TGraphServer;
  users: TGraphUserDynArray;
  clients: array[0 .. 4] of TGraphClient;
  svc: array[0 .. 4] of IGraphService;
  first, second, row, kept: variant;
  i, c: PtrInt;

  function Written(const aPrompt: RawUtf8): variant;
  begin
    result := _ObjFast(['description', 'Reads for ' + aPrompt,
      'model', 'test-model', 'systemPrompt', aPrompt]);
  end;

  // the row of a definition in what a user lists, nil if it is not there
  function Listed(const aService: IGraphService;
    const aName: RawUtf8): PDocVariantData;
  var
    n: PtrInt;
  begin
    kept := aService.ListAgentDefinitions;
    for n := 0 to _Safe(kept)^.Count - 1 do
    begin
      result := _Safe(_Safe(kept)^.Values[n]);
      if result^.U['name'] = aName then
        exit;
    end;
    result := nil;
  end;

  // the calls up to READS read, the other ones write
  function Refused(const aService: IGraphService; aCall: integer;
    aVersion: integer = 1; aBase: integer = 0): boolean;
  begin
    result := false;
    try
      case aCall of
        0:
          aService.ListAgentDefinitions;
        1:
          aService.LoadAgent('reader', 0);
        2:
          aService.ListAgentVersions('reader');
        3:
          aService.ValidateAgent(first);
        4:
          aService.SaveAgentVersion('reader', first, aBase);
        5:
          aService.RestoreAgentVersion('reader', aVersion, aBase);
        6:
          aService.ApproveAgentVersion('reader', aVersion);
        7:
          aService.PublishAgent('reader', aVersion);
      end;
    except
      on EGraph do
        result := true;
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  own := impl;
  server := nil;
  FillCharFast(clients, SizeOf(clients), 0);
  try
    users := nil;
    SetLength(users, length(NAMES));
    for i := 0 to high(NAMES) do
    begin
      users[i].Name := NAMES[i];
      users[i].Password := PW;
      users[i].Role := ROLES[i];
    end;
    server := TGraphServer.CreateFor(impl, users, 18931);
    for i := 0 to high(NAMES) do
    begin
      clients[i] := TGraphClient.Create('127.0.0.1', 18931, NAMES[i], PW);
      svc[i] := clients[i].Service;
    end;
    first := Written('You read.');
    second := Written('You read twice.');
    // what is wrong in a definition is said at the other end too
    CheckEqual(length(svc[VERA].ValidateAgent(first)), 0);
    Check(length(svc[VERA].ValidateAgent(_ObjFast(['systemPrompt', 'x']))) > 0,
      'no model');
    Check(length(svc[EDITH].ValidateAgent(_ObjFast(['model', 'test-model',
      'tools', _Arr(['shell'])]))) > 0, 'no other tool');
    CheckEqual(length(own.ValidateAgent(first)), 0);
    // nobody has any
    for i := 0 to high(NAMES) do
    begin
      CheckEqual(_Safe(svc[i].ListAgentDefinitions)^.Count, 0, NAMES[i]);
      Check(VarIsNull(svc[i].LoadAgent('reader', 0)), NAMES[i]);
      CheckEqual(_Safe(svc[i].ListAgentVersions('reader'))^.Count, 0,
        NAMES[i]);
    end;
    // a viewer and an operator read, and write nothing
    for i := OMAR to VERA do
      for c := 0 to 7 do
        Check(Refused(svc[i], c) = (c > READS),
          FormatUtf8('% calls %', [NAMES[i], c]));
    CheckEqual(_Safe(svc[OMAR].ListAgentDefinitions)^.Count, 0);
    CheckEqual(_Safe(svc[VERA].ListAgentDefinitions)^.Count, 0);
    // an editor writes its first version, which is a draft
    CheckEqual(svc[EDITH].SaveAgentVersion('reader', first, 0), 1);
    Check(Listed(svc[EDITH], 'reader') <> nil);
    with Listed(svc[EDITH], 'reader')^ do
    begin
      CheckEqual(I['version'], 1);
      Check(not B['approved']);
      CheckEqual(I['published'], 0);
      CheckEqual(U['description'], 'Reads for You read.');
    end;
    // it came back as it was written
    row := svc[EDITH].LoadAgent('reader', 0);
    CheckEqual(_Safe(row)^.U['name'], 'reader');
    CheckEqual(_Safe(row)^.I['version'], 1);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 0);
    CheckEqual(_Safe(row)^.O['definition']^.U['model'], 'test-model');
    CheckEqual(_Safe(row)^.O['definition']^.U['systemPrompt'], 'You read.');
    Check(VarIsNull(svc[EDITH].LoadAgent('reader', 2)), 'no such version');
    Check(VarIsNull(svc[EDITH].LoadAgent('other', 0)), 'no such agent');
    // it is hers alone: not of another editor, of an administrator, nor of
    // the program itself
    for i := 0 to high(NAMES) do
      if i <> EDITH then
      begin
        Check(Listed(svc[i], 'reader') = nil, NAMES[i]);
        Check(VarIsNull(svc[i].LoadAgent('reader', 0)), NAMES[i]);
        Check(VarIsNull(svc[i].LoadAgent('reader', 1)), NAMES[i]);
        CheckEqual(_Safe(svc[i].ListAgentVersions('reader'))^.Count, 0,
          NAMES[i]);
      end;
    Check(Listed(own, 'reader') = nil, 'no user');
    Check(VarIsNull(own.LoadAgent('reader', 0)), 'no user');
    // nobody else approves, publishes nor restores it
    for i := ADAM to ERIC do
      if i <> EDITH then
        for c := 5 to 7 do
          Check(Refused(svc[i], c, 1, 1), FormatUtf8('% calls %',
            [NAMES[i], c]));
    for c := 5 to 7 do
      Check(Refused(own, c, 1, 1), FormatUtf8('no user calls %', [c]));
    Check(not Listed(svc[EDITH], 'reader')^.B['approved']);
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['published'], 0);
    // the same name is another definition for each of them
    Check(Refused(svc[ERIC], 4, 0, 1), 'eric has no version 1');
    CheckEqual(svc[ERIC].SaveAgentVersion('reader', second, 0), 1);
    CheckEqual(svc[ADAM].SaveAgentVersion('reader', second, 0), 1);
    CheckEqual(own.SaveAgentVersion('reader', second, 0), 1);
    CheckEqual(_Safe(svc[ERIC].LoadAgent('reader', 0))^.O['definition']^.
      U['systemPrompt'], 'You read twice.');
    CheckEqual(_Safe(svc[EDITH].LoadAgent('reader', 0))^.O['definition']^.
      U['systemPrompt'], 'You read.');
    CheckEqual(_Safe(svc[EDITH].ListAgentDefinitions)^.Count, 1);
    CheckEqual(_Safe(svc[ADAM].ListAgentDefinitions)^.Count, 1);
    CheckEqual(_Safe(own.ListAgentDefinitions)^.Count, 1);
    // a draft is approved, then published: never the other way
    Check(Refused(svc[EDITH], 7), 'published before it is approved');
    Check(Refused(svc[EDITH], 6, 2), 'no such version to approve');
    svc[EDITH].ApproveAgentVersion('reader', 1);
    Check(Listed(svc[EDITH], 'reader')^.B['approved']);
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['published'], 0);
    Check(Refused(svc[EDITH], 7, 2), 'no such version to publish');
    svc[EDITH].PublishAgent('reader', 1);
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['published'], 1);
    CheckEqual(_Safe(svc[EDITH].LoadAgent('reader', 0))^.I['published'], 1);
    // what she approved says nothing of the ones of the others
    Check(not Listed(svc[ERIC], 'reader')^.B['approved']);
    CheckEqual(Listed(svc[ERIC], 'reader')^.I['published'], 0);
    Check(not Listed(own, 'reader')^.B['approved']);
    // only from the version which was read
    Check(Refused(svc[EDITH], 4, 0, 0), 'it is stored already');
    Check(Refused(svc[EDITH], 4, 0, 2), 'a version which is not there yet');
    CheckEqual(svc[EDITH].SaveAgentVersion('reader', second, 1), 2);
    Check(Refused(svc[EDITH], 4, 0, 1), 'the version before');
    // the new draft is not approved, and what was published stays so
    with Listed(svc[EDITH], 'reader')^ do
    begin
      CheckEqual(I['version'], 2);
      Check(not B['approved']);
      CheckEqual(I['published'], 1);
      CheckEqual(U['description'], 'Reads for You read twice.');
    end;
    // a version does not change
    CheckEqual(_Safe(svc[EDITH].LoadAgent('reader', 1))^.O['definition']^.
      U['systemPrompt'], 'You read.');
    CheckEqual(_Safe(svc[EDITH].LoadAgent('reader', 2))^.O['definition']^.
      U['systemPrompt'], 'You read twice.');
    CheckEqual(_Safe(svc[EDITH].LoadAgent('reader', 0))^.I['version'], 2);
    // only the last one is approved and published
    Check(Refused(svc[EDITH], 6, 1), 'an old version approved again');
    Check(Refused(svc[EDITH], 7, 1), 'an old version published again');
    Check(Refused(svc[EDITH], 7, 2), 'a draft published');
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['published'], 1);
    // what it was is written again as a new version, from what was read
    Check(Refused(svc[EDITH], 5, 1, 1), 'restored over another version');
    Check(Refused(svc[EDITH], 5, 7, 2), 'no such version to restore');
    CheckEqual(svc[EDITH].RestoreAgentVersion('reader', 1, 2), 3);
    row := svc[EDITH].LoadAgent('reader', 0);
    CheckEqual(_Safe(row)^.I['version'], 3);
    Check(not _Safe(row)^.B['approved']);
    CheckEqual(_Safe(row)^.I['published'], 1);
    CheckEqual(_Safe(row)^.O['definition']^.U['systemPrompt'], 'You read.');
    row := svc[EDITH].ListAgentVersions('reader');
    CheckEqual(_Safe(row)^.Count, 3);
    c := 0;
    for i := 0 to _Safe(row)^.Count - 1 do
      inc(c, _Safe(_Safe(row)^.Values[i])^.I['version']);
    CheckEqual(c, 1 + 2 + 3);
    svc[EDITH].ApproveAgentVersion('reader', 3);
    svc[EDITH].PublishAgent('reader', 3);
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['published'], 3);
    Check(Listed(svc[EDITH], 'reader')^.B['approved']);
    // a viewer reads its own, which are none
    CheckEqual(_Safe(svc[VERA].ListAgentDefinitions)^.Count, 0);
    CheckEqual(_Safe(svc[ERIC].ListAgentVersions('reader'))^.Count, 1);
    // the program itself goes the same way, with no user
    own.ApproveAgentVersion('reader', 1);
    own.PublishAgent('reader', 1);
    CheckEqual(Listed(own, 'reader')^.I['published'], 1);
    CheckEqual(own.SaveAgentVersion('reader', first, 1), 2);
    Check(Refused(own, 4, 0, 1), 'the version before, with no user');
    CheckEqual(own.RestoreAgentVersion('reader', 1, 2), 3);
    CheckEqual(_Safe(own.ListAgentVersions('reader'))^.Count, 3);
    CheckEqual(Listed(own, 'reader')^.I['published'], 1);
    CheckEqual(Listed(svc[ADAM], 'reader')^.I['version'], 1);
    // an agent has none of it, whoever its user is and whatever it may do
    agent := TGraphAgentGate.Create(impl, 'edith', grAdmin, {everygraph=}true,
      nil);
    for c := 0 to 7 do
      Check(Refused(agent, c, 3, 3), FormatUtf8('an agent calls %', [c]));
    agent := TGraphAgentGate.Create(impl, 'edith', grEditor, {everygraph=}true,
      nil);
    for c := 0 to 7 do
      Check(Refused(agent, c, 3, 3), FormatUtf8('her agent calls %', [c]));
    agent := TGraphLocalGate.Create(impl);
    for c := 0 to 7 do
      Check(Refused(agent, c, 3, 3), FormatUtf8('a local agent calls %', [c]));
    agent := nil;
    CheckEqual(Listed(svc[EDITH], 'reader')^.I['version'], 3);
    CheckEqual(Listed(own, 'reader')^.I['version'], 3);
    CheckEqual(_Safe(own.ListAgentDefinitions)^.Count, 1);
    // Test the role itself with a draft this user would otherwise be able
    // to restore, approve and publish.
    svc[ERIC].ApproveAgentVersion('reader', 1);
    users[ERIC].Role := grOperator;
    server.SetUsers(users);
    Check(Refused(svc[ERIC], 7, 1, 1));
    Check(Refused(svc[ERIC], 5, 1, 1));
    users[ERIC].Role := grEditor;
    server.SetUsers(users);
    CheckEqual(svc[ERIC].SaveAgentVersion('reader', first, 1), 2);
    users[ERIC].Role := grViewer;
    server.SetUsers(users);
    Check(Refused(svc[ERIC], 6, 2, 2));
    Check(not Listed(svc[ERIC], 'reader')^.B['approved']);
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
