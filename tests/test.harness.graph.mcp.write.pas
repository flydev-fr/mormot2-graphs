/// regression tests of the agents which write and run graphs
unit test.harness.graph.mcp.write;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.crypt.core,
  mormot.ai.mcp,
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.version,
  harness.app.graph.patch,
  harness.app.mcp,
  harness.app.nodes,
  harness.app.nodes.agent,
  harness.app.subgraph,
  harness.serv.daemon,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.transport,
  harness.serv.graph.mcp,
  test.harness.graph.mcp.server,
  test.harness.graph.utils;

type
  /// what an agent may write and run, and what it may not
  TTestGraphMcpWrite = class(TGraphMcpTest)
  protected
    procedure AddKinds; override;
    /// a manual start and one node, as JSON
    function One(const aKind, aParams: RawUtf8): RawUtf8;
    function Save(const aName, aGraph: RawUtf8; aBase: integer): RawUtf8;
    function Patch(const aName: RawUtf8; aBase: integer;
      const aOperations: RawUtf8): RawUtf8;
    /// true if save_graph is refused for this reason, and wrote nothing
    function NotSaved(const aName, aGraph: RawUtf8; aBase: integer;
      const aWhy: RawUtf8): boolean;
    /// true if patch_graph is refused for this reason, and wrote nothing
    function NotPatched(const aName: RawUtf8; aBase: integer;
      const aOperations, aWhy: RawUtf8): boolean;
    /// the graph as it is stored
    function Stored(const aName: RawUtf8): RawUtf8;
    /// '' if run_graph started it, and it ended well
    function RunIt(const aName: RawUtf8; aDraft: boolean = false): RawUtf8;
  published
    procedure Operations;
    procedure SaveGraph;
    procedure PatchStored;
    procedure Secrets;
    procedure Programs;
    procedure Versions;
    procedure Approval;
    procedure Allowed;
    procedure RunAndStop;
    procedure Rights;
    procedure OlderClients;
    procedure RunningServer;
    procedure LocalAgents;
  end;


implementation

const
  ALL_RIGHTS = [gsRead, gsWrite, gsRun];
  /// a secret by its form
  KEY_GITHUB = 'ghp_0123456789abcdefghijABCDEFGHIJ012345';

type
  /// the passwords of the test: made by each execution
  TRandomSecrets = class(TInterfacedObject, ISecretStore)
  public
    Names: TRawUtf8DynArray;
    Values: TRawUtf8DynArray;
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

function TRandomSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
var
  i: PtrInt;
begin
  if aHosts <> nil then
    aHosts^ := '';
  result := PosEx('NONE', aName) = 0;
  if not result then
    exit;
  i := FindRawUtf8(Names, aName);
  if i < 0 then
  begin
    i := AddRawUtf8(Names, aName);
    AddRawUtf8(Values, TAesPrng.Main.FillRandomHex(16));
    i := high(Names);
  end;
  aValue := Values[i];
end;


{ TTestGraphMcpWrite }

procedure TTestGraphMcpWrite.AddKinds;
begin
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  RegisterPortNodes(fRegistry, TFakeMail.Create, Executable.ProgramFilePath);
  // never executed here
  fRegistry.Register(TAgentNode.Create(nil));
end;

function TTestGraphMcpWrite.One(const aKind, aParams: RawUtf8): RawUtf8;
begin
  FormatUtf8('{"nodes":[{"id":"t","kind":"trigger.manual"},' +
    '{"id":"n","kind":"%","params":%}],"links":[{"from":"t","fromPort":"out",' +
    '"to":"n","toPort":"in"}]}', [aKind, aParams], result);
end;

function TTestGraphMcpWrite.Save(const aName, aGraph: RawUtf8;
  aBase: integer): RawUtf8;
begin
  Call('save_graph', FormatUtf8('{"name":"%","graph":%,"base":%}', [aName,
    aGraph, aBase]));
  result := fText;
end;

function TTestGraphMcpWrite.Patch(const aName: RawUtf8; aBase: integer;
  const aOperations: RawUtf8): RawUtf8;
begin
  Call('patch_graph', FormatUtf8('{"name":"%","base":%,"operations":[%]}',
    [aName, aBase, aOperations]));
  result := fText;
end;

function TTestGraphMcpWrite.Stored(const aName: RawUtf8): RawUtf8;
begin
  result := VariantSaveJson(fService.Load(aName));
end;

function TTestGraphMcpWrite.NotSaved(const aName, aGraph: RawUtf8;
  aBase: integer; const aWhy: RawUtf8): boolean;
var
  before: RawUtf8;
begin
  before := Stored(aName);
  Save(aName, aGraph, aBase);
  result := fFailed and
            (PosEx(aWhy, fText) > 0) and
            (Stored(aName) = before);
end;

function TTestGraphMcpWrite.NotPatched(const aName: RawUtf8; aBase: integer;
  const aOperations, aWhy: RawUtf8): boolean;
var
  before: RawUtf8;
begin
  before := Stored(aName);
  Patch(aName, aBase, aOperations);
  result := fFailed and
            (PosEx(aWhy, fText) > 0) and
            (Stored(aName) = before);
end;

function TTestGraphMcpWrite.RunIt(const aName: RawUtf8;
  aDraft: boolean): RawUtf8;
var
  res: variant;
  id: Int64;
begin
  res := Call('run_graph', FormatUtf8('{"name":"%","draft":%,"input":{"n":7}}',
    [aName, BOOL_UTF8[aDraft]]));
  if fFailed then
  begin
    result := fText;
    exit;
  end;
  id := _Safe(res)^.I['run'];
  Check(id > 0, fText);
  Check(fImpl.WaitFor(id, 15000));
  res := Call('get_run', FormatUtf8('{"run":%}', [id]));
  result := _Safe(res)^.U['error'];
  if (result = '') and
     (_Safe(res)^.U['state'] <> 'completed') then
    result := fText;
end;

procedure TTestGraphMcpWrite.Operations;
const
  GRAPH = '{"nodes":[{"id":"a","kind":"k","params":{"x":1,"y":"keep"},' +
    '"layout":{"x":10,"y":20,"w":5}},{"id":"b","kind":"k","params":' +
    '{"t":"{{$a.text}} {{ $A }} {{$ab.x}} $a.x","in":["{{$a.n}}"]},' +
    '"settings":{"retries":1}}],"links":[{"from":"a","fromPort":"out",' +
    '"to":"b","toPort":"in"}]}';

  function Done(const aOperations: RawUtf8): RawUtf8;
  begin
    try
      result := VariantSaveJson(PatchGraph(_JsonFastFloat(GRAPH),
        _JsonFastFloat('[' + aOperations + ']')));
    except
      on E: EGraph do
        StringToUtf8(E.Message, result);
    end;
  end;

  procedure Has(const aOperations, aPart: RawUtf8; aThere: boolean = true);
  var
    done1: RawUtf8;
  begin
    done1 := Done(aOperations);
    Check(PosEx('Operation', done1) = 0, done1);
    Check((PosEx(aPart, done1) > 0) = aThere, done1);
  end;

  procedure Fails(const aOperations, aWhy: RawUtf8);
  var
    done1: RawUtf8;
  begin
    done1 := Done(aOperations);
    Check(PosEx(aWhy, done1) > 0, done1);
    Check(PosEx('Nothing was changed', done1) > 0, done1);
  end;

begin
  Has('{"op":"add_node","node":{"id":"c","kind":"z","params":{"q":2}}}',
    '"params":{"q":2}');
  Has('{"op":"remove_node","id":"a"}', '"from"', false);
  Has('{"op":"set_params","id":"a","params":{"x":null,"z":3}}',
    '"params":{"y":"keep","z":3}');
  Has('{"op":"set_settings","id":"b","settings":{"onError":"continue"}}',
    '"settings":{"retries":1,"onError":"continue"}');
  Has('{"op":"set_title","id":"b","title":"Two"}', '"title":"Two"');
  // the links and the templates follow, and nothing which looks like them
  Has('{"op":"rename_node","id":"a","to":"first"}', '"from":"first"');
  Has('{"op":"rename_node","id":"a","to":"first"}',
    '"{{$first.text}} {{ $first }} {{$ab.x}} $a.x"');
  Has('{"op":"rename_node","id":"a","to":"first"}', '["{{$first.n}}"]');
  Has('{"op":"move_node","id":"a","x":300,"y":1.5}', '"x":300,"y":1.5,"w":5');
  Has('{"op":"connect","from":"b","to":"a","fromPort":"no"}',
    '"fromPort":"no"');
  Has('{"op":"disconnect","from":"a","to":"b"}', '"from"', false);
  Has('{"op":"disconnect","from":"a","to":"b","fromPort":"out"}', '"from"',
    false);
  Has('{"op":"set_graph_settings","settings":{"maxUsd":2}}', '"maxUsd":2');
  // in their order: each one sees what was done before it
  Has('{"op":"add_node","node":{"id":"c","kind":"z"}},' +
    '{"op":"connect","from":"b","to":"c"},' +
    '{"op":"rename_node","id":"c","to":"last"}', '"to":"last"');
  // which one, and why
  Fails('{"op":"set_title","id":"a","title":"x"},{"op":"remove_node","id":"z"}',
    'Operation 2 (remove_node): there is no node [z]: the nodes are a, b');
  Fails('{"op":"add_node","node":{"id":"A","kind":"k"}}', 'already a node [a]');
  Fails('{"op":"add_node","node":{"id":"c"}}', 'needs an "id" and a "kind"');
  Fails('{"op":"add_node","node":{"id":"c","kind":"k","url":"x"}}',
    'has no member "url"');
  Fails('{"op":"rename_node","id":"a","to":"b"}', 'already a node [b]');
  Fails('{"op":"connect","from":"a","to":"b"}', 'already linked');
  Fails('{"op":"disconnect","from":"b","to":"a"}', 'no such link');
  Fails('{"op":"disconnect","from":"a","to":"b","toPort":"x"}', 'no such link');
  Fails('{"op":"move_node","id":"a","x":"left","y":1}', 'should be numbers');
  Fails('{"op":"set_params","id":"a"}', 'needs "params"');
  Fails('{"op":"set_params","id":"a","params":"x"}', 'should be an object');
  Fails('{"op":"set_title","id":"a","title":"x","text":"y"}',
    'no member "text"');
  Fails('{"op":"nope"}', 'should be one of add_node, remove_node');
  Fails('"add"', 'should be an object');
  CheckEqual(Done(''), 'The operations should be an array of objects');
end;

procedure TTestGraphMcpWrite.SaveGraph;
var
  res: variant;
begin
  OpenServer(ALL_RIGHTS);
  try
    // a new one
    Save('new', One('compose', '{"value":"one"}'), 0);
    Check(not fFailed, fText);
    CheckEqual(copy(fText, 1, 72), '{"name":"new","version":1,"changed":true,' +
      '"draft":false,"approved":false,');
    Check(PosEx('"next":"It only has harmless nodes', fText) > 0, fText);
    // who wrote it
    res := fService.Versions('new', 1);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:test');
    // a client may say anything of itself, or nothing: it is an agent
    fClient := 'edi\"tor<b>\n';
    Save('new', One('compose', '{"value":"two"}'), 1);
    res := fService.Versions('new', 1);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:editorb');
    fClient := '';
    Save('new', One('compose', '{"value":"three"}'), 2);
    res := fService.Versions('new', 1);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp');
    CheckEqual(McpOrigin, 'mcp', 'forgotten once it is answered');
    // written on what was read
    Check(NotSaved('new', One('compose', '{"value":"x"}'), 1,
      'is at version 3'), fText);
    Check(NotSaved('new', One('compose', '{"value":"x"}'), 0, 'version 3'),
      fText);
    Check(NotSaved('none', One('compose', '{"value":"x"}'), 4, '[none]'), fText);
    Check(NotSaved('new', One('compose', '{"value":"x"}'), -1, '[base]'), fText);
    Check(Refused('save_graph', '{"name":"new","graph":{"nodes":[]}}',
      'needs the argument [base]'), fText);
    // the same graph is not a new version
    Save('new', One('compose', '{"value":"three"}'), 3);
    Check(PosEx('"version":3,"changed":false', fText) > 0, fText);
    // what is not valid is not stored, and the agent knows why
    Check(NotSaved('new', One('nope', '{}'), 3,
      'the graph is not valid: Node [n] has an unknown kind [nope]'), fText);
    Check(NotSaved('new', '{"links":[]}', 3, 'an object with "nodes"'), fText);
    Check(NotSaved('new', '"text"', 3, 'an object with "nodes"'), fText);
    // some models write it as a text
    Save('new', '"{\"nodes\":[{\"id\":\"t\",\"kind\":\"trigger.manual\"}]}"', 3);
    Check(PosEx('"version":4', fText) > 0, fText);
    // an active graph goes on with what a user published
    fService.Save('live', _JsonFast(One('compose', '{"value":"published"}')));
    fService.Activate('live', true);
    fService.LetAgentsRun('live', true);
    Save('live', One('compose', '{"value":"written"}'), 1);
    Check(PosEx('"draft":true,"approved":false', fText) > 0, fText);
    CheckEqual(RunIt('live'), '');
    Check(PosEx('published', fText) > 0, 'what was published');
    CheckEqual(RunIt('live', {draft=}true), '');
    Check(PosEx('written', fText) > 0, 'what was written');
    // and there is no tool which removes, shares, publishes or activates
    res := _JsonFast(fServer.Server.ExecuteRequest('{"jsonrpc":"2.0","id":1,' +
      '"method":"tools/list","params":{"_meta":{' +
      '"io.modelcontextprotocol/protocolVersion":"2026-07-28",' +
      '"io.modelcontextprotocol/clientCapabilities":{}}}}'));
    CheckEqual(_Safe(res)^.O['result']^.A['tools']^.Count, 17);
    Call('publish_graph', '{"name":"live"}');
    CheckEqual(fText, '', 'no such tool');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.PatchStored;
begin
  OpenServer(ALL_RIGHTS);
  try
    fService.Save('g', _JsonFast(One('http.request',
      '{"url":"https://a.org/x?api_key=typed-1","method":"GET"}')));
    // what was hidden stays, since the stored graph is what changes
    Call('get_graph', '{"name":"g"}');
    Check(PosEx('api_key=***', fText) > 0, fText);
    Check(PosEx('"version":1,"approved":true', fText) > 0, fText);
    Patch('g', 1, '{"op":"set_params","id":"n","params":{"method":"HEAD"}}');
    Check(not fFailed, fText);
    Check(PosEx('"version":2', fText) > 0, fText);
    Check(PosEx('"api_key=typed-1"', Stored('g')) = 0);
    Check(PosEx('api_key=typed-1', Stored('g')) > 0, Stored('g'));
    Check(PosEx('"method":"HEAD"', Stored('g')) > 0, Stored('g'));
    // it is still a secret which an agent makes the graph use
    Check(PosEx('"toApprove":["a secret seems to be written', fText) > 0, fText);
    Check(PosEx('typed-1', fText) = 0, fText);
    // all of them or none
    Check(NotPatched('g', 2, '{"op":"set_title","id":"n","title":"x"},' +
      '{"op":"remove_node","id":"zz"}', 'Operation 2 (remove_node)'), fText);
    Check(NotPatched('g', 2, '{"op":"set_title","id":"n","title":"x"},' +
      '{"op":"add_node","node":{"id":"c","kind":"nope"}}',
      'not valid: Node [c] has an unknown kind [nope]'), fText);
    Check(NotPatched('g', 2, '{"op":"connect","from":"t","to":"n",' +
      '"fromPort":"zz"}', 'has no output [zz]'), fText);
    // written on what was read
    Check(NotPatched('g', 1, '{"op":"set_title","id":"n","title":"x"}',
      'it is at version 2, and version 1 was read'), fText);
    Check(NotPatched('none', 1, '{"op":"set_title","id":"n","title":"x"}',
      'no graph [none]'), fText);
    Check(NotPatched('g', 2, '', 'operations'), fText);
    // several at once
    Patch('g', 2, '{"op":"add_node","node":{"id":"w","kind":"compose",' +
      '"params":{"value":"{{$n.status}}"}}},{"op":"connect","from":"n",' +
      '"to":"w"},{"op":"rename_node","id":"n","to":"get"},' +
      '{"op":"move_node","id":"w","x":40,"y":50}');
    Check(not fFailed, fText);
    Check(PosEx('{{$get.status}}', Stored('g')) > 0, Stored('g'));
    Check(PosEx('"from":"get"', Stored('g')) > 0, Stored('g'));
    Check(PosEx('api_key=typed-1', Stored('g')) > 0, 'and still there');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Secrets;
begin
  OpenServer(ALL_RIGHTS);
  try
    fService.Save('g', _JsonFast(One('compose', '{"value":"one"}')));
    // what was hidden is not written back, wherever it is
    Check(NotSaved('g', One('http.request',
      '{"url":"https://a.org/x?api_key=***"}'), 1,
      'graph.nodes[1].params.url has ***: a value which was hidden to you'),
      fText);
    Check(PosEx('Use patch_graph, and do not name this member', fText) > 0);
    Check(NotSaved('g', '{"nodes":[{"id":"t","kind":"trigger.manual",' +
      '"title":"a *** b"}]}', 1, 'graph.nodes[0].title has ***'), fText);
    Check(NotSaved('g', '{"nodes":[{"id":"t","kind":"trigger.manual",' +
      '"settings":{"pin":{"***":1}}}]}', 1, 'has ***'), fText);
    Check(NotPatched('g', 1, '{"op":"set_params","id":"n",' +
      '"params":{"value":"***"}}', 'operations[0].params.value has ***'), fText);
    // the value of a secret, by its place or by its form
    Check(NotSaved('g', One('http.request', '{"url":"https://a.org",' +
      '"headers":"X-Api-Key: typed"}'), 1, 'A secret seems to be written in ' +
      'graph.nodes[1].params.headers'), fText);
    Check(NotSaved('g', One('compose', '{"value":"' + KEY_GITHUB + '"}'), 1,
      'A secret seems to be written'), fText);
    Check(PosEx(KEY_GITHUB, fText) = 0, 'not repeated');
    Check(NotPatched('g', 1, '{"op":"add_node","node":{"id":"h",' +
      '"kind":"http.request","params":{"url":"https://a.org","auth":"bearer",' +
      '"secret":"' + KEY_GITHUB + '"}}}', 'A secret seems to be written'),
      fText);
    Check(PosEx(KEY_GITHUB, fText) = 0, 'not repeated');
    Check(NotPatched('g', 1, '{"op":"set_params","id":"n",' +
      '"params":{"value":"https://a.org?password=abcdef"}}',
      'A secret seems to be written'), fText);
    // its name may be written, and is then to approve
    Save('g', One('http.request', '{"url":"https://a.org","auth":"bearer",' +
      '"secret":"TOKEN_X"}'), 1);
    Check(not fFailed, fText);
    Check(PosEx('[n] uses the secret [TOKEN_X]', fText) > 0, fText);
    Check(PosEx('No tool does this: ask the user', fText) > 0, fText);
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Programs;
const
  WHY = 'which starts a program of this computer: only a user writes it';
begin
  OpenServer(ALL_RIGHTS);
  try
    // what lets an agent execute commands, however it is written
    Check(NotSaved('g', One('agent', '{"prompt":"a","AllowRun":true}'), 0,
      'graph.nodes[1].params.AllowRun is refused: no agent may let another'),
      fText);
    Check(NotSaved('g', '{"nodes":[{"id":"t","kind":"trigger.manual"}],' +
      '"settings":{"allow_run":false}}', 0, 'graph.settings.allow_run'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a","program":"codex"}'), 0,
      '[n] sets "program", ' + WHY), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a","program":"the provider",' +
      '"account":"C:\\me","model":"m"}'), 0,
      '[n] sets "account"'), fText);
    // what could not run is told when it is written, not at the first run
    Check(NotSaved('g', One('agent', '{"prompt":"a"}'), 0,
      '[n] has no model: a provider has no default one'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a","model":"m",' +
      '"mcpUrl":"https://tools.example.org/mcp"}'), 0,
      '[n] names a server: say which of its tools the agent may call'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a","model":"m",' +
      '"mcpTools":"sum"}'), 0, '[n] names tools, and no server'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"","model":"m"}'), 0,
      '[n] has an empty prompt'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a","model":"m",' +
      '"providerUrl":"https://api.example.org/v1"}'), 0,
      'and does not say which'), fText);
    Check(NotSaved('g', One('agent', '{"prompt":"a",' +
      '"provider":"this computer"}'), 0,
      'does not say which model of this computer'), fText);
    Call('validate_graph', '{"graph":' + One('agent', '{"prompt":"a"}') + '}');
    Check(PosEx('"valid":false', fText) > 0, fText);
    Check(PosEx('[n] has no model', fText) > 0, fText);
    Call('validate_graph', '{"graph":' +
      One('agent', '{"prompt":"{{in}}","model":"{{in.model}}"}') + '}');
    Check(PosEx('"valid":true', fText) > 0, 'what is computed is not judged');
    Call('describe_kind', '{"kind":"agent"}');
    Check(PosEx('A provider has no default model', fText) > 0, fText);
    // what can be used here is told, by name only
    Call('get_setup', '{}');
    Check(not fFailed, fText);
    Check(PosEx('"secrets":[', fText) > 0, fText);
    Check(PosEx('"providers":[', fText) > 0, fText);
    Check(PosEx('"programs":[', fText) > 0, fText);
    Check(PosEx('"localModels":[', fText) > 0, fText);
    Check(PosEx('"credentials":[', fText) > 0, fText);
    // computed ones are not better
    Check(NotSaved('g', One('agent', '{"prompt":"a","program":"{{in.p}}"}'), 0,
      WHY), fText);
    // what a user wrote stays, but does not spread nor change
    fService.Save('g', _JsonFast(One('agent',
      '{"prompt":"a","program":"codex","account":"C:\\me"}')));
    Check(NotPatched('g', 1, '{"op":"set_params","id":"n",' +
      '"params":{"program":"claude"}}', WHY), fText);
    Check(NotPatched('g', 1, '{"op":"set_params","id":"n",' +
      '"params":{"account":"C:\\you"}}', WHY), fText);
    Check(NotPatched('g', 1, '{"op":"add_node","node":{"id":"m",' +
      '"kind":"agent","params":{"prompt":"b","program":"codex"}}}', WHY), fText);
    Check(NotPatched('g', 1, '{"op":"rename_node","id":"n","to":"z"}', WHY),
      fText);
    Check(NotPatched('g', 1, '{"op":"set_settings","id":"n",' +
      '"settings":{"Allow-Run":true}}', 'Allow-Run is refused'), fText);
    Patch('g', 1, '{"op":"set_params","id":"n","params":{"prompt":"b"}}');
    Check(not fFailed, fText);
    // but it is not executed as it is now
    Check(PosEx('[n] is of the kind [agent]', fText) > 0, fText);
    Check(PosEx('no user approved it since', RunIt('g')) > 0, fText);
    // the agent may remove it, but not have it again by an older version
    Patch('g', 2, '{"op":"set_params","id":"n","params":{"program":null,' +
      '"account":null,"model":"m"}}');
    Check(not fFailed, fText);
    Check(Refused('restore_version', '{"name":"g","version":1,"base":3}', WHY),
      fText);
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Versions;
var
  res: variant;
  one1: PDocVariantData;
begin
  OpenServer(ALL_RIGHTS);
  try
    fService.Save('g', _JsonFast(One('http.request',
      '{"url":"https://a.org/x?api_key=typed-1"}')));
    Save('g', One('compose', '{"value":"two"}'), 1);
    Save('g', One('compose', '{"value":"three"}'), 2);
    res := Call('list_versions', '{"name":"g"}');
    Check(not fFailed, fText);
    CheckEqual(_Safe(res)^.A['versions']^.Count, 3, fText);
    one1 := _Safe(_Safe(res)^.A['versions']^.Values[0]);
    CheckEqual(one1^.I['number'], 3, fText);
    Check(not one1^.B['approved'], fText);
    CheckEqual(one1^.U['origin'], 'mcp:test');
    one1 := _Safe(_Safe(res)^.A['versions']^.Values[2]);
    Check(one1^.B['approved'], fText);
    Call('list_versions', '{"name":"g","limit":1}');
    Check(PosEx('"number":2', fText) = 0, fText);
    Check(Refused('list_versions', '{"name":"none"}', '[none]'), fText);
    // one of them, without its secrets
    Call('get_version', '{"name":"g","version":1}');
    Check(not fFailed, fText);
    Check(PosEx('api_key=***', fText) > 0, fText);
    Check(PosEx('typed-1', fText) = 0, fText);
    Check(Refused('get_version', '{"name":"g","version":9}', 'no version 9'),
      fText);
    // again as it was, which is one more version, to be approved
    Call('restore_version', '{"name":"g","version":2,"base":3}');
    Check(not fFailed, fText);
    Check(PosEx('"version":4,"changed":true', fText) > 0, fText);
    Check(PosEx('"approved":false', fText) > 0, fText);
    Check(PosEx('"two"', Stored('g')) > 0, Stored('g'));
    Check(Refused('restore_version', '{"name":"g","version":2,"base":3}',
      'is at version 4'), fText);
    Check(Refused('restore_version', '{"name":"g","version":9,"base":4}',
      'no version 9'), fText);
    // what a user wrote is the one of an agent once an agent restores it
    Call('restore_version', '{"name":"g","version":1,"base":4}');
    Check(PosEx('"approved":false', fText) > 0, fText);
    Check(PosEx('"toApprove":["a secret', fText) > 0, fText);
    Check(PosEx('api_key=typed-1', Stored('g')) > 0, 'and not its mask');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Approval;
const
  WITH_SECRET = '{"url":"https://a.org","auth":"bearer","secret":"TOKEN_X"}';

  procedure Unapproved(const aKind, aParams, aWhy: RawUtf8);
  begin
    Save('n-' + aKind, One(aKind, aParams), 0);
    Check(not fFailed, fText);
    Check(PosEx(aWhy, fText) > 0, fText);
    Check(PosEx('no user approved it since, so it is not executed: ' + aWhy,
      RunIt('n-' + aKind)) > 0, fText);
  end;

begin
  OpenServer(ALL_RIGHTS);
  fImpl.Secrets := TFakeSecrets.Create;
  fHttp.Status := 200;
  fHttp.Body := '{}';
  try
    // harmless: it is executed at once
    Save('plain', One('compose', '{"value":"one"}'), 0);
    CheckEqual(RunIt('plain'), '');
    Save('open', One('http.request', '{"url":"https://a.org"}'), 0);
    CheckEqual(RunIt('open'), '');
    // what is not
    Unapproved('email.send', '{"to":"a@b.org","subject":"s","body":"t"}',
      '[n] is of the kind [email.send]');
    Unapproved('file.write', '{"path":"a.txt","content":"t"}',
      '[n] is of the kind [file.write]');
    Unapproved('mcp.call', '{"url":"https://a.org/mcp","tool":"x"}',
      '[n] is of the kind [mcp.call]');
    Unapproved('agent', '{"prompt":"a","model":"m"}', '[n] is of the kind [agent]');
    Save('key', One('http.request', WITH_SECRET), 0);
    Check(PosEx('[n] uses the secret [TOKEN_X]', RunIt('key')) > 0, fText);
    // a graph which calls one which is not
    Save('calls', One('graph.run', '{"graph":"key"}'), 0);
    Check(PosEx('calls the graph [key], which is not harmless',
      RunIt('calls')) > 0, fText);
    // the agent can tell the user what to do
    Call('get_graph', '{"name":"key"}');
    Check(PosEx('"approved":false', fText) > 0, fText);
    Check(PosEx('"toApprove":["[n] uses the secret [TOKEN_X]"]', fText) > 0,
      fText);
    Check(PosEx('approve it or to save it there', fText) > 0, fText);
    // and a user does it, for what was read
    fService.ApproveVersion('key', 1);
    fService.LetAgentsRun('key', true);
    CheckEqual(RunIt('key'), '');
    Check(PosEx('no user approved it', RunIt('calls')) > 0, fText);
    fService.ApproveVersion('calls', 1);
    fService.LetAgentsRun('calls', true);
    CheckEqual(RunIt('calls'), '');
    Call('get_graph', '{"name":"key"}');
    Check(PosEx('"approved":true', fText) > 0, fText);
    Check(PosEx('toApprove', fText) = 0, fText);
    // what an agent writes later has to be approved again
    Patch('key', 1, '{"op":"set_params","id":"n",' +
      '"params":{"url":"https://b.org"}}');
    Check(not fFailed, fText);
    Check(PosEx('no user approved it since', RunIt('key')) > 0, fText);
    // the one which calls it was approved, and does not call it now
    Check(PosEx('no user approved it since', RunIt('calls')) > 0, fText);
    // saved by a user, as it is
    fService.Save('key', fService.Load('key'));
    CheckEqual(RunIt('key'), '');
    // the draft of an active graph has its own approval
    fService.Activate('key', true);
    Patch('key', 2, '{"op":"set_params","id":"n",' +
      '"params":{"url":"https://c.org"}}');
    Check(PosEx('"draft":true', fText) > 0, fText);
    CheckEqual(RunIt('key'), '', 'what was published');
    Check(PosEx('no user approved it since', RunIt('key', {draft=}true)) > 0,
      fText);
    fService.Publish('key');
    CheckEqual(RunIt('key'), '');
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Allowed;
const
  NO_USER = 'no user allowed it';

  /// what the two tools which show it say
  function Shown(const aName: RawUtf8): RawUtf8;
  var
    res: variant;
    i: PtrInt;
  begin
    res := Call('get_graph', FormatUtf8('{"name":"%"}', [aName]));
    result := BOOL_UTF8[_Safe(res)^.B['runByAgents']];
    Check(_Safe(res)^.O['graph']^.GetValueIndex('runByAgents') < 0);
    res := Call('list_graphs');
    for i := 0 to _Safe(res)^.A['graphs']^.Count - 1 do
      with _Safe(_Safe(res)^.A['graphs']^.Values[i])^ do
        if U['name'] = aName then
          CheckEqual(BOOL_UTF8[B['runByAgents']], result, fText);
  end;

var
  graph: variant;
begin
  OpenServer(ALL_RIGHTS);
  try
    // a new graph of a user: an agent does not start it, whatever it does
    fService.Save('mine', _JsonFast(One('compose', '{"value":1}')));
    CheckEqual(Shown('mine'), 'false');
    Check(Refused('run_graph', '{"name":"mine"}', NO_USER), fText);
    Check(PosEx('ask the user to let the agents run', fText) > 0, fText);
    Check(Refused('run_graph', '{"name":"mine","draft":true}', NO_USER),
      fText);
    CheckEqual(_Safe(fService.Runs('mine', 0))^.Count, 0, 'nothing began');
    // a user starts it as before
    Check(fImpl.WaitFor(fService.Start('mine', _ObjFast([]), 0), 15000));
    // allowed: with any input
    fService.LetAgentsRun('mine', true);
    CheckEqual(Shown('mine'), 'true');
    CheckEqual(RunIt('mine'), '');
    // no writing changes it, neither the one of an agent...
    fService.LetAgentsRun('mine', false);
    Save('mine', '{"runByAgents":true,"nodes":[{"id":"t","kind":' +
      '"trigger.manual"}]}', 1);
    Check(not fFailed, fText);
    CheckEqual(Shown('mine'), 'false');
    Patch('mine', 2, '{"op":"set_graph_settings","settings":' +
      '{"runByAgents":true}}');
    CheckEqual(Shown('mine'), 'false');
    Call('restore_version', FormatUtf8('{"name":"mine","version":1,' +
      '"base":%}', [_Safe(fService.Load('mine'))^.I['version']]));
    Check(not fFailed, fText);
    CheckEqual(Shown('mine'), 'false');
    // ...nor the one of a user, who may save what Load gave
    fService.LetAgentsRun('mine', true);
    graph := fService.Load('mine');
    Check(_Safe(graph)^.B['runByAgents']);
    fService.LetAgentsRun('mine', false);
    fService.Save('mine', graph);
    CheckEqual(Shown('mine'), 'false');
    fService.LetAgentsRun('mine', true);
    fService.Save('mine', _JsonFast(One('compose', '{"value":2}')));
    fService.Activate('mine', true);
    fService.Activate('mine', false);
    CheckEqual(Shown('mine'), 'true', 'kept with the graph');
    // what an agent wrote and nobody approved is tried without it
    Save('try', One('compose', '{"value":1}'), 0);
    CheckEqual(RunIt('try'), '');
    CheckEqual(Shown('try'), 'false');
    // once it is approved, it is the graph of a user
    fService.ApproveVersion('try', 1);
    Check(PosEx(NO_USER, RunIt('try')) > 0, fText);
    // the draft of an agent is tried, and not what was published
    fService.Activate('try', true);
    Save('try', One('compose', '{"value":2}'), 1);
    CheckEqual(RunIt('try', {draft=}true), '');
    Check(PosEx(NO_USER, RunIt('try')) > 0, fText);
    // it is not given to another graph of this name
    fService.LetAgentsRun('try', true);
    Check(fService.Remove('try'));
    fService.Save('try', _JsonFast(One('compose', '{"value":1}')));
    CheckEqual(Shown('try'), 'false');
    try
      fService.LetAgentsRun('none', true);
      Check(false, 'unknown');
    except
      on E: EGraph do
        Check(PosEx('[none]', StringToUtf8(E.Message)) > 0);
    end;
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.RunAndStop;
var
  res: variant;
  id: Int64;
begin
  OpenServer(ALL_RIGHTS);
  try
    Save('g', One('compose', '{"value":"{{$run.n}}"}'), 0);
    CheckEqual(RunIt('g'), '');
    Check(PosEx('"output":7', fText) > 0, fText);
    Check(Refused('run_graph', '{"name":"none"}', 'none'), fText);
    Check(Refused('run_graph', '{}', 'needs the argument [name]'), fText);
    Check(Refused('stop_run', '{"run":999}', 'no run 999'), fText);
    Check(Refused('stop_run', '{"run":"x"}', '[run]'), fText);
    // one which waits
    Save('slow', One('test.echo', '{"text":"x"}'), 0);
    fService.ApproveVersion('slow', 1);
    fService.LetAgentsRun('slow', true);
    fEcho.DelayMs := 20000;
    res := Call('run_graph', '{"name":"slow"}');
    Check(not fFailed, fText);
    id := _Safe(res)^.I['run'];
    Check(PosEx('"state":"running"', fText) > 0, fText);
    res := Call('stop_run', FormatUtf8('{"run":%}', [id]));
    Check(not fFailed, fText);
    CheckEqual(_Safe(res)^.U['graph'], 'slow', fText);
    Check(fImpl.WaitFor(id, 15000));
    res := Call('stop_run', FormatUtf8('{"run":%}', [id]));
    Check(_Safe(res)^.U['state'] <> 'running', fText);
    Check(_Safe(res)^.U['state'] <> 'completed', fText);
    // the one of a user is not stopped by an agent
    id := fService.Start('slow', _ObjFast([]), 0);
    Check(Refused('stop_run', FormatUtf8('{"run":%}', [id]),
      'No agent started the run'), fText);
    CheckEqual(_Safe(fService.Run(id))^.U['state'], 'running');
    fService.Stop(id);
    Check(fImpl.WaitFor(id, 15000));
    // nor the one of another agent, where nobody logs in
    res := Call('run_graph', '{"name":"slow"}');
    id := _Safe(res)^.I['run'];
    Call('get_run', FormatUtf8('{"run":%}', [id]));
    Check(PosEx('"origin":"mcp:test","author":""', fText) > 0, fText);
    Call('list_runs', '{"graph":"slow","limit":1}');
    Check(PosEx('"origin":"mcp:test"', fText) > 0, fText);
    fClient := 'other';
    Check(Refused('stop_run', FormatUtf8('{"run":%}', [id]),
      'Another agent started the run'), fText);
    CheckEqual(_Safe(fService.Run(id))^.U['state'], 'running');
    fClient := 'test';
    Call('stop_run', FormatUtf8('{"run":%}', [id]));
    Check(not fFailed, fText);
    Check(fImpl.WaitFor(id, 15000));
    // a user who executes it again makes it its own
    fService.Start('', _ObjFast([]), id);
    Check(Refused('stop_run', FormatUtf8('{"run":%}', [id]),
      'No agent started the run'), fText);
    CheckEqual(_Safe(fService.Run(id))^.U['origin'], '');
    fService.Stop(id);
    Check(fImpl.WaitFor(id, 15000));
    // who calls for an agent says so
    try
      fService.StartByAgent('slow', _ObjFast([]), false, 'editor');
      Check(false, 'not an agent');
    except
      on E: EGraph do
        Check(PosEx('not the origin of an agent', StringToUtf8(E.Message)) > 0);
    end;
    try
      fService.StopByAgent(id, '');
      Check(false, 'not an agent');
    except
      on E: EGraph do
        Check(PosEx('not the origin of an agent', StringToUtf8(E.Message)) > 0);
    end;
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.Rights;

  procedure Wrong(const aText, aWhy: RawUtf8);
  begin
    try
      McpScopesFromText(aText);
      Check(false, aText);
    except
      on E: EGraphMcp do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, StringToUtf8(E.Message));
    end;
  end;

  /// '' if this tool exists
  function Missing(const aTool: RawUtf8): boolean;
  begin
    Call(aTool, '{}');
    result := fText = '';
  end;

var
  config: TGraphDaemonConfig;
begin
  Check(McpScopesFromText('') = [gsRead]);
  Check(McpScopesFromText(' graph:run , graph:write') = [gsWrite, gsRun]);
  Check(McpScopesFromText('graph:read,graph:write,graph:run') = ALL_RIGHTS);
  Wrong('graph:read,graph:activate', 'given to no agent');
  Wrong('builder:plan', 'private to the editor');
  Wrong('graph:read,builder:build', 'private to the editor');
  Wrong('graph', '[graph] is not a right');
  Wrong('*', '[*] is not a right');
  // the tools of a right which was not given do not exist
  OpenServer([gsRead]);
  try
    CheckEqual(fServer.ToolCount, 12);
    Check(not Missing('get_graph'));
    Check(Missing('save_graph'));
    Check(Missing('patch_graph'));
    Check(Missing('restore_version'));
    Check(Missing('run_graph'));
    Check(Missing('stop_run'));
  finally
    CloseServer;
  end;
  OpenServer([gsRead, gsWrite]);
  try
    CheckEqual(fServer.ToolCount, 15);
    Check(not Missing('patch_graph'));
    Check(Missing('run_graph'));
  finally
    CloseServer;
  end;
  OpenServer([gsRead, gsRun]);
  try
    CheckEqual(fServer.ToolCount, 14);
    Check(Missing('save_graph'));
    Check(not Missing('run_graph'));
  finally
    CloseServer;
  end;
  // a server which may not give them does not start
  config := TGraphDaemonConfig.Create;
  try
    CheckEqual(config.McpScopes, 'graph:read');
    config.Database := '';
    config.McpPort := 22430;
    config.McpScopes := 'graph:read,graph:activate';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath,
        TRandomSecrets.Create).Free;
      Check(false, 'started');
    except
      on E: EGraphMcp do
        Check(PosEx('given to no agent', StringToUtf8(E.Message)) > 0);
    end;
  finally
    config.Free;
  end;
end;

procedure TTestGraphMcpWrite.OlderClients;
var
  real: THttpPort;
  port: IHttpPort;
  client, other: TMcpClient;
  res: variant;
  call1: THttpCall;
  reply: THttpReply;

  function Post(const aBody, aHeaders: RawUtf8): integer;
  begin
    call1.Method := 'POST';
    call1.Url := fServer.Url;
    call1.Headers := 'Content-Type: application/json'#13#10 +
      'Accept: application/json, text/event-stream' + aHeaders;
    call1.Body := aBody;
    port.Call(call1, reply);
    result := reply.Status;
  end;

begin
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  OpenServer(ALL_RIGHTS);
  try
    if CheckFailed(Listening(22440)) then
      exit;
    // with the handshake which Claude Code and Codex begin with
    client := TMcpClient.Create(port, fServer.Url, '');
    other := TMcpClient.Create(port, fServer.Url, '', MCP_MODERN);
    try
      client.Open;
      Check(not client.Modern);
      res := client.Tools;
      CheckEqual(_Safe(res)^.Count, 17);
      Check(PosEx('_meta', VariantSaveJson(res)) = 0);
      res := client.Call('save_graph', _JsonFast('{"name":"g","graph":' +
        One('compose', '{"value":1}') + ',"base":0}'));
      Check(PosEx('"version":1', McpText(res)) > 0, McpText(res));
      // its name was only given with the handshake
      res := fService.Versions('g', 1);
      CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:harness');
      other.Open;
      res := other.Call('save_graph', _JsonFast('{"name":"h","graph":' +
        One('compose', '{"value":1}') + ',"base":0}'));
      res := fService.Versions('h', 1);
      CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:harness');
      client.Close;
    finally
      other.Free;
      client.Free;
    end;
    // a session which is not known: the client begins again
    CheckEqual(Post('{"jsonrpc":"2.0","id":1,"method":"tools/list"}',
      #13#10'Mcp-Session-Id: 0123456789abcdef'), 404);
    // no handshake and no revision
    CheckEqual(Post('{"jsonrpc":"2.0","id":1,"method":"tools/list"}', ''), 400);
    CheckEqual(Post('not json', ''), 400);
    // the web page of another site
    CheckEqual(Post('{"jsonrpc":"2.0","id":1,"method":"initialize","params":' +
      '{"protocolVersion":"2025-06-18"}}', #13#10'Origin: https://a.org'), 403);
    // the answer to an "initialize" names the session, and nothing is
    // listened to
    CheckEqual(Post('{"jsonrpc":"2.0","id":1,"method":"initialize","params":' +
      '{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":' +
      '{"name":"a","version":"1"}}}', ''), 200);
    Check(PosEx('"protocolVersion":"2025-06-18"', reply.Body) > 0, reply.Body);
    Check(PosEx('MCP-SESSION-ID: ', UpperCaseU(reply.Headers)) > 0,
      reply.Headers);
    call1.Method := 'GET';
    call1.Body := '';
    port.Call(call1, reply);
    CheckEqual(reply.Status, 405);
  finally
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.RunningServer;
const
  PORT = 18941;
  NAMES: array[0..3] of RawUtf8 = (
    'vera', 'oscar', 'eddy', 'anna');
  ROLES: array[0..3] of TGraphRole = (
    grViewer, grOperator, grEditor, grEditor);
var
  secrets: ISecretStore;
  users: TGraphUserDynArray;
  server: TGraphServer;
  local: TGraphMcpServer;
  res: variant;
  id: Int64;
  i: PtrInt;

  /// the tools with the rights of this user
  procedure As_(const aUser: RawUtf8);
  begin
    if fServer <> local then
      fServer.Free;
    fServer := nil;
    fServer := TGraphMcpServer.Create(TGraphRemote.Create(
      FormatUtf8('127.0.0.1:%', [PORT]), aUser, 'PW_' + aUser, false, secrets),
      ALL_RIGHTS);
    fServer.Server.Start;
  end;

  procedure NoServer(const aAddress, aUser, aVariable, aWhy: RawUtf8);
  begin
    try
      TGraphRemote.Create(aAddress, aUser, aVariable, false, secrets).Free;
      Check(false, aWhy);
    except
      on E: Exception do
        Check((aWhy = '') or (PosEx(aWhy, StringToUtf8(E.Message)) > 0),
          StringToUtf8(E.Message));
    end;
  end;

begin
  secrets := TRandomSecrets.Create;
  OpenServer(ALL_RIGHTS);
  local := fServer;
  server := nil;
  try
    SetLength(users, length(NAMES));
    for i := 0 to high(users) do
    begin
      users[i].Name := NAMES[i];
      users[i].Role := ROLES[i];
      Check(secrets.Get('PW_' + NAMES[i], users[i].Password));
    end;
    server := TGraphServer.CreateFor(fImpl, users, PORT, '127.0.0.1');
    // an editor writes, as itself
    As_('eddy');
    Save('mine', One('compose', '{"value":"one"}'), 0);
    Check(not fFailed, fText);
    Check(PosEx('"version":1', fText) > 0, fText);
    Patch('mine', 1, '{"op":"set_params","id":"n","params":{"value":"two"}}');
    Check(not fFailed, fText);
    res := fService.Versions('mine', 1);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['author'], 'eddy');
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:test');
    // the refusals of the service are the same from there
    Check(Refused('patch_graph', '{"name":"mine","base":1,"operations":[' +
      '{"op":"set_title","id":"n","title":"x"}]}', 'is at version 2'), fText);
    CheckEqual(RunIt('mine'), '');
    Save('key', One('http.request', '{"url":"https://a.org","auth":"bearer",' +
      '"secret":"TOKEN_X"}'), 0);
    Check(PosEx('no user approved it since', RunIt('key')) > 0, fText);
    // another editor neither sees it nor writes it
    As_('anna');
    Call('list_graphs');
    CheckEqual(fText, '{"graphs":[]}');
    Check(Refused('get_graph', '{"name":"mine"}', 'no graph [mine]'), fText);
    Check(Refused('list_versions', '{"name":"mine"}', '[mine]'), fText);
    Call('patch_graph', '{"name":"mine","base":2,"operations":[' +
      '{"op":"set_title","id":"n","title":"x"}]}');
    Check(fFailed, fText);
    Call('save_graph', '{"name":"mine","base":0,"graph":' +
      One('compose', '{"value":"x"}') + '}');
    Check(fFailed, fText);
    Call('run_graph', '{"name":"mine"}');
    Check(fFailed, fText);
    CheckEqual(_Safe(fService.Load('mine'))^.I['version'], 2);
    // a viewer reads what is shared, whatever the scopes
    fService.Save('shared', _JsonFast(One('compose', '{"value":"one"}')));
    fService.LetAgentsRun('shared', true);
    As_('vera');
    Call('get_graph', '{"name":"shared"}');
    Check(not fFailed, fText);
    Check(Refused('save_graph', '{"name":"shared","base":1,"graph":' +
      One('compose', '{"value":"x"}') + '}', 'role of this user'), fText);
    Check(Refused('run_graph', '{"name":"shared"}', 'role of this user'),
      fText);
    // an operator runs, and does not write
    As_('oscar');
    CheckEqual(RunIt('shared'), '');
    Check(Refused('run_graph', '{"name":"shared","draft":true}',
      'role of this user'), fText);
    Call('patch_graph', '{"name":"shared","base":1,"operations":[' +
      '{"op":"set_title","id":"n","title":"x"}]}');
    Check(fFailed, fText);
    CheckEqual(_Safe(fService.Load('shared'))^.I['version'], 1);
    // a run belongs to the user whose agent started it, whatever this agent
    // says of itself
    fService.Save('slow', _JsonFast(One('test.echo', '{"text":"x"}')));
    fService.LetAgentsRun('slow', true);
    fEcho.DelayMs := 20000;
    res := Call('run_graph', '{"name":"slow"}');
    id := _Safe(res)^.I['run'];
    Check(id > 0, fText);
    As_('eddy');
    Check(Refused('stop_run', FormatUtf8('{"run":%}', [id]),
      'Another agent started the run'), fText);
    CheckEqual(_Safe(fService.Run(id))^.U['state'], 'running');
    CheckEqual(_Safe(fService.Run(id))^.U['author'], 'oscar');
    As_('oscar');
    fClient := 'renamed';
    Call('stop_run', FormatUtf8('{"run":%}', [id]));
    Check(not fFailed, fText);
    Check(fImpl.WaitFor(id, 15000));
    // what can not be connected to
    NoServer('127.0.0.1', 'eddy', 'PW_eddy', 'the address and the port');
    NoServer('example.org:443', 'eddy', 'PW_eddy', 'only reached with https');
    NoServer('127.0.0.1:18941', 'eddy', 'NONE_pw', '[NONE_pw] has none');
    NoServer('127.0.0.1:18941', '', 'PW_eddy', 'A user is needed');
    NoServer('127.0.0.1:18941', 'eddy', 'PW_other', '');
  finally
    if fServer <> local then
      fServer.Free;
    fServer := local;
    server.Free;
    CloseServer;
  end;
end;

procedure TTestGraphMcpWrite.LocalAgents;
var
  res: variant;
  id: Int64;
begin
  // as graphd serves the agents of its computer
  OpenServer(ALL_RIGHTS);
  fServer.Free;
  fServer := nil;
  fServer := TGraphMcpServer.Create(TGraphSource.Create(
    TGraphLocalGate.Create(fImpl)), ALL_RIGHTS);
  try
    fServer.Server.Start;
    // they see everything, and what they write belongs to nobody
    Check(fDb.Graphs.SetGraphOwner('none', 'edith', false) = false);
    fService.Save('hers', _JsonFast(One('test.echo', '{"text":"x"}')));
    Check(fDb.Graphs.SetGraphOwner('hers', 'edith', false));
    Call('get_graph', '{"name":"hers"}');
    Check(not fFailed, fText);
    Save('mine', One('compose', '{"value":1}'), 0);
    Check(not fFailed, fText);
    res := fService.Versions('mine', 1);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['author'], GRAPH_LOCAL_USER);
    CheckEqual(_Safe(_Safe(res)^.Values[0])^.U['origin'], 'mcp:test');
    CheckEqual(_Safe(fService.List)^.Count, 2);
    // the same author for all: a run is told apart by its origin
    fService.LetAgentsRun('hers', true);
    fEcho.DelayMs := 20000;
    res := Call('run_graph', '{"name":"hers"}');
    id := _Safe(res)^.I['run'];
    Check(id > 0, fText);
    CheckEqual(_Safe(fService.Run(id))^.U['author'], GRAPH_LOCAL_USER);
    fClient := 'other';
    Check(Refused('stop_run', FormatUtf8('{"run":%}', [id]),
      'Another agent started the run'), fText);
    fClient := 'test';
    Call('stop_run', FormatUtf8('{"run":%}', [id]));
    Check(not fFailed, fText);
    Check(fImpl.WaitFor(id, 15000));
  finally
    CloseServer;
  end;
end;

end.
