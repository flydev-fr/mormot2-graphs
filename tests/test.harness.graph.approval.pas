/// regression tests of what an agent wrote and a user approves
unit test.harness.graph.approval;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.ports,
  harness.dom.graph.store,
  harness.dom.graph.version,
  harness.app.graph.guard,
  harness.app.nodes,
  harness.app.subgraph,
  harness.infra.http,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// what a graph written by an agent may do, before and after a user
  // approved it
  TTestGraphApproval = class(TGraphTest)
  protected
    fImpl: TGraphService;
    fSvc: IGraphService;
    procedure OpenService;
    procedure CloseService;
    /// a graph with a manual start and one node
    function One(const aKind, aParams: RawUtf8;
      const aSettings: RawUtf8 = ''): variant;
    /// save as an agent does
    function Agent(const aName: RawUtf8; const aGraph: variant): integer;
    /// what List says of a graph
    function Listed(const aName, aWhat: RawUtf8): variant;
    /// "approved" as List, Load and Versions say it, which have to agree
    function Approved(const aName: RawUtf8): boolean;
    /// '' if it was executed to its end, or why not
    function Refusal(const aName: RawUtf8; aDraft: boolean = false): RawUtf8;
  published
    procedure WhoApproves;
    procedure Harmless;
    procedure Refused;
    procedure CalledGraphs;
    procedure WhenItFails;
    procedure PublicAddresses;
    procedure RemovedMeanwhile;
  end;


implementation

{ TTestGraphApproval }

procedure TTestGraphApproval.OpenService;
begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  RegisterPortNodes(fRegistry, TFakeMail.Create, Executable.ProgramFilePath);
  fImpl := TGraphService.Create(fDb, fRegistry);
  fImpl.Secrets := TFakeSecrets.Create;
  fSvc := fImpl;
end;

procedure TTestGraphApproval.CloseService;
begin
  fImpl := nil;
  fSvc := nil;
  Close;
end;

function TTestGraphApproval.One(const aKind, aParams,
  aSettings: RawUtf8): variant;
var
  g: TGraphDef;
begin
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('n', aKind, aParams);
    g.AddLink('t', 'out', 'n', 'in');
    if aSettings <> '' then
      g.Settings := _JsonFast(aSettings);
    result := g.ToVariant;
  finally
    g.Free;
  end;
end;

function TTestGraphApproval.Agent(const aName: RawUtf8;
  const aGraph: variant): integer;
begin
  result := fSvc.SaveVersion(aName, aGraph, GRAPH_ANY_VERSION, 'mcp:test');
end;

function TTestGraphApproval.Listed(const aName, aWhat: RawUtf8): variant;
var
  all: variant;
  i: PtrInt;
begin
  VarClear(result);
  all := fSvc.List;
  for i := 0 to _Safe(all)^.Count - 1 do
    if _Safe(_Safe(all)^.Values[i])^.U['name'] = aName then
      result := _Safe(_Safe(all)^.Values[i])^.Value[aWhat];
end;

function TTestGraphApproval.Approved(const aName: RawUtf8): boolean;
var
  graph, last: variant;
begin
  result := Listed(aName, 'approved');
  graph := fSvc.Load(aName);
  Check((_Safe(graph)^.GetValueIndex('approved') < 0) = result, aName);
  last := fSvc.Versions(aName, 1);
  Check(_Safe(_Safe(last)^.Values[0])^.B['approved'] = result, aName);
  CheckEqual(_Safe(_Safe(last)^.Values[0])^.I['number'],
    _Safe(graph)^.I['version'], aName);
end;

function TTestGraphApproval.Refusal(const aName: RawUtf8;
  aDraft: boolean): RawUtf8;
var
  id: Int64;
  before: integer;
  input: variant;
begin
  before := _Safe(fSvc.Runs('', 100))^.Count;
  try
    if aDraft then
      id := fSvc.StartDraft(aName, input, 0)
    else
      id := fSvc.Start(aName, input, 0);
    Check(fImpl.WaitFor(id, 15000));
    result := _Safe(fSvc.Run(id))^.U['error'];
  except
    on E: EGraph do
    begin
      StringToUtf8(E.Message, result);
      CheckEqual(_Safe(fSvc.Runs('', 100))^.Count, before, 'no run at all');
    end;
  end;
end;

procedure TTestGraphApproval.WhoApproves;
var
  all: variant;
  one1: PDocVariantData;
  json: RawUtf8;
  tosee: boolean;

  procedure Fails(aVersion: integer; const aWhy: RawUtf8);
  begin
    try
      fSvc.ApproveVersion('g', aVersion);
      Check(false, aWhy);
    except
      on E: EGraph do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, StringToUtf8(E.Message));
    end;
  end;

begin
  Check(IsAgentOrigin('mcp'));
  Check(IsAgentOrigin(' MCP:claude'));
  Check(not IsAgentOrigin('editor'));
  Check(not IsAgentOrigin(''));
  Check(not IsAgentOrigin('mc'));
  OpenService;
  try
    fSvc.Save('g', One('compose', '{"value":"one"}'));
    Check(Approved('g'), 'a user wrote it');
    CheckEqual(Agent('g', One('compose', '{"value":"two"}')), 2);
    Check(not Approved('g'));
    all := fSvc.LoadVersion('g', 1);
    Check(_Safe(all)^.GetValueIndex('approved') < 0);
    // only what was read is approved
    Fails(1, 'is at version 2, and version 1 was read');
    Fails(-1, 'should say the version');
    Check(not Approved('g'));
    fSvc.ApproveVersion('g', 2);
    Check(Approved('g'));
    all := fSvc.Versions('g', 1);
    one1 := _Safe(_Safe(all)^.Values[0]);
    Check(one1^.I['approvedAt'] > 0);
    CheckEqual(one1^.U['origin'], 'mcp:test', 'who wrote it stays');
    fSvc.ApproveVersion('g', 2);
    CheckEqual(integer(Listed('g', 'version')), 2, 'no new version');
    // an agent which writes it again changes nothing, and what it writes next
    // has to be approved again
    CheckEqual(Agent('g', fSvc.Load('g')), 2);
    Check(Approved('g'));
    CheckEqual(Agent('g', One('compose', '{"value":"three"}')), 3);
    Check(not Approved('g'));
    // a user who saves it as it is approves it
    fSvc.Save('g', fSvc.Load('g'));
    CheckEqual(integer(Listed('g', 'version')), 3);
    Check(Approved('g'));
    // what was approved once and is written again by an agent is a change
    CheckEqual(fSvc.RestoreVersion('g', 2, 3, 'mcp:test'), 4);
    Check(not Approved('g'));
    try
      fSvc.Activate('g', true);
      Check(false, 'nobody approved it');
    except
      on E: EGraph do
        Check(PosEx('An agent wrote version 4 of [g]',
          StringToUtf8(E.Message)) = 1);
    end;
    Check(not boolean(Listed('g', 'active')));
    CheckEqual(fSvc.RestoreVersion('g', 4, 4, ''), 5);
    Check(Approved('g'), 'a user restored it');
    // the draft of an active graph has its own approval
    fSvc.Activate('g', true);
    CheckEqual(Agent('g', One('compose', '{"value":"six"}')), 6);
    Check(not Approved('g'));
    Check(fDb.Graphs.LoadExecuted('g', {draft=}false, json, tosee));
    Check(not tosee, 'its triggers go on');
    Check(PosEx('"two"', json) > 0);
    Check(fDb.Graphs.LoadExecuted('g', {draft=}true, json, tosee));
    Check(tosee);
    // an agent which publishes would approve nothing
    CheckEqual(fSvc.PublishVersion('g', 6, 'mcp:test'), 7);
    Check(not Approved('g'));
    fSvc.ApproveVersion('g', 7);
    // forgetting a draft gives back what was approved
    Agent('g', One('compose', '{"value":"eight"}'));
    Check(not Approved('g'));
    fSvc.Discard('g');
    Check(Approved('g'));
    // who publishes it approves it
    Agent('g', One('compose', '{"value":"ten"}'));
    fSvc.Publish('g');
    Check(Approved('g'));
    Check(fDb.Graphs.LoadExecuted('g', {draft=}false, json, tosee));
    Check(not tosee);
    // a draft which becomes what the graph is stays as it was
    Agent('g', One('compose', '{"value":"twelve"}'));
    fSvc.Activate('g', false);
    Check(not Approved('g'));
    // a draft of an approved one may be approved alone
    fSvc.Save('g', fSvc.Load('g'));
    fSvc.Activate('g', true);
    CheckEqual(Agent('g', One('compose', '{"value":"14"}')), 14);
    fSvc.ApproveVersion('g', 14);
    Check(Approved('g'));
    Check(Listed('g', 'draft'), 'approved is not published');
    try
      fSvc.ApproveVersion('none', 0);
      Check(false, 'no such graph');
    except
      on E: EGraph do
        CheckEqual(StringToUtf8(E.Message), 'Unknown graph [none]');
    end;
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.Harmless;
var
  kinds: TNodeKindInfoDynArray;
  all: RawUtf8;
  g: TGraphDef;
  i: PtrInt;
begin
  OpenService;
  try
    // a kind which is added is not harmless until it says so, and this list
    // is the one of the documentation
    kinds := fRegistry.Catalog;
    all := '';
    for i := 0 to high(kinds) do
      if kinds[i].Harmless then
        all := all + kinds[i].Id + ' ';
    CheckEqual(all, 'trigger.manual http.request condition compose switch ' +
      'merge map filter wait stop trigger.schedule trigger.webhook graph.run ' +
      'approval ');
    Check(PosEx('"harmless":true', VariantSaveJson(fSvc.Catalog)) > 0);
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('c', 'compose', '{"value":"{\"n\":3}"}');
      g.AddNode('h', 'http.request', '{"url":"https://a.org/{{in.n}}"}');
      g.AddNode('f', 'filter', '{"items":"[1,2]"}');
      g.AddLink('t', 'out', 'c', 'in');
      g.AddLink('c', 'out', 'h', 'in');
      g.AddLink('c', 'out', 'f', 'in');
      Agent('g', g.ToVariant);
    finally
      g.Free;
    end;
    CheckEqual(length(fSvc.ApprovalReasons('g')), 0);
    CheckEqual(length(fHttp.Calls), 0);
    fHttp.Body := '{"ok":true}';
    CheckEqual(Refusal('g'), '');
    CheckEqual(length(fHttp.Calls), 1, 'it was executed');
    Check(not Approved('g'), 'and is still to be approved');
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.Refused;

  procedure Needs(const aKind, aParams, aWhy: RawUtf8);
  var
    why: TRawUtf8DynArray;
  begin
    Agent('g', One(aKind, aParams));
    why := fSvc.ApprovalReasons('g');
    if CheckFailed(length(why) = 1, RawUtf8ArrayToCsv(why)) then
      exit;
    Check(PosEx(aWhy, why[0]) > 0, why[0]);
    Check(PosEx(why[0], Refusal('g')) > 0, why[0]);
    Check(PosEx('An agent wrote [g] and no user approved it since', Refusal('g',
      {draft=}true)) = 1, why[0]);
  end;

const
  WITH_SECRET = '{"url":"https://a.org","auth":"bearer","secret":"TOKEN_X"}';
begin
  OpenService;
  try
    // each thing which matters
    Needs('http.request', WITH_SECRET, '[n] uses the secret [TOKEN_X]');
    Needs('http.request', '{"url":"https://a.org","auth":"credential",' +
      '"credential":"mine"}', '[n] uses the credential [mine]');
    Needs('http.request', '{"url":"https://a.org","headers":' +
      '"X-Api-Key: typed-1"}', 'a secret seems to be written in ' +
      'nodes[1].params.headers');
    Needs('email.send', '{"to":"a@b.org","subject":"x","body":"y"}',
      '[n] is of the kind [email.send], which does more than compute');
    Needs('file.read', '{"path":"a.txt"}', '[file.read]');
    Needs('file.write', '{"path":"a.txt","content":"x"}', '[file.write]');
    Needs('test.echo', '{"text":"x"}', '[test.echo]');
    // the same graph, once a user approved it
    CheckEqual(length(fHttp.Calls), 0, 'nothing was sent');
    CheckEqual(length(fHttp.Calls), fEcho.Count);
    Agent('g', One('http.request', WITH_SECRET));
    fHttp.Body := '{}';
    fSvc.ApproveVersion('g', Listed('g', 'version'));
    CheckEqual(Refusal('g'), '');
    CheckEqual(length(fHttp.Calls), 1);
    CheckEqual(length(fSvc.ApprovalReasons('g')), 1, 'it still does this');
    // the next change of an agent takes it back
    Agent('g', One('http.request', '{"url":"https://b.org","auth":"bearer",' +
      '"secret":"TOKEN_X"}'));
    Check(PosEx('uses the secret', Refusal('g')) > 0);
    CheckEqual(length(fHttp.Calls), 1);
    // what a user saves is executed at once, as before
    fSvc.Save('g', fSvc.Load('g'));
    CheckEqual(Refusal('g'), '');
    CheckEqual(length(fHttp.Calls), 2);
    // an active graph goes on with what was approved, not with its draft
    fSvc.Activate('g', true);
    Agent('g', One('test.echo', '{"text":"x"}'));
    CheckEqual(Refusal('g'), '');
    CheckEqual(length(fHttp.Calls), 3);
    Check(PosEx('[test.echo]', Refusal('g', {draft=}true)) > 0);
    CheckEqual(fEcho.Count, 0);
    // even up to a node which is harmless
    try
      fSvc.StartUpTo('g', Null, 0, 't');
      Check(false, 'refused');
    except
      on EGraph do
        ;
    end;
    try
      fSvc.ApprovalReasons('none');
      Check(false, 'no such graph');
    except
      on EGraph do
        ;
    end;
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.CalledGraphs;
var
  computed: variant;
begin
  OpenService;
  try
    fSvc.Save('safe', One('compose', '{"value":"{\"n\":3}"}'));
    fSvc.Save('mail', One('test.echo', '{"text":"sent"}'));
    fSvc.Save('deep', One('graph.run', '{"graph":"mail"}'));
    // what an agent wrote calls what is harmless only, whoever wrote it
    Agent('g', One('graph.run', '{"graph":"safe"}'));
    CheckEqual(Refusal('g'), '');
    Agent('g', One('graph.run', '{"graph":"deep"}'));
    Check(PosEx('[n] calls the graph [deep], which is not harmless',
      Refusal('g')) > 0);
    computed := One('graph.run', '{"graph":"{{in.name}}"}');
    Agent('g', computed);
    Check(PosEx('[n] computes the name of the graph it calls',
      Refusal('g')) > 0);
    CheckEqual(fEcho.Count, 0);
    // once approved, it calls what was approved
    fSvc.ApproveVersion('g', Listed('g', 'version'));
    Agent('g', One('graph.run', '{"graph":"deep"}'));
    fSvc.ApproveVersion('g', Listed('g', 'version'));
    CheckEqual(Refusal('g'), '');
    CheckEqual(fEcho.Count, 1);
    // but an agent does not change what an approved graph does by writing
    // what it calls: not even something harmless, which gets its values
    Agent('safe', One('http.request', '{"url":"https://a.org/{{in}}"}'));
    fSvc.Save('g', One('graph.run', '{"graph":"safe"}'));
    Check(PosEx('An agent wrote [safe] and no user approved it since',
      Refusal('g')) > 0);
    CheckEqual(length(fHttp.Calls), 0);
    // through another one too
    fSvc.Save('mail', One('test.echo', '{"text":"again"}'));
    Agent('mail', One('compose', '{"value":"other"}'));
    fSvc.Save('g', One('graph.run', '{"graph":"deep"}'));
    Check(PosEx('An agent wrote [mail]', Refusal('g')) > 0);
    // a graph which calls itself is refused by itself, not by the guard
    fSvc.Save('mail', One('compose', '{"value":"other"}'));
    Agent('loop', One('graph.run', '{"graph":"loop"}'));
    CheckEqual(length(fSvc.ApprovalReasons('loop')), 0);
    Check(PosEx('calls itself', Refusal('loop')) > 0);
    // an unknown one is told when it is called
    Agent('g', One('graph.run', '{"graph":"nowhere"}'));
    Check(PosEx('Unknown graph [nowhere]', Refusal('g')) > 0);
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.WhenItFails;
const
  FAILS = '{"mode":"fail the run","message":"no"}';

  /// how many runs there are of the graph which handles a failure
  function Handled: integer;
  begin
    // it starts before the run which failed is finished
    result := _Safe(fSvc.Runs('handler', 100))^.Count;
  end;

begin
  OpenService;
  try
    fSvc.Save('handler', One('test.echo', '{"text":"told"}'));
    fSvc.Save('g', One('stop', FAILS, '{"onFailure":"handler"}'));
    Check(Refusal('g') <> '');
    CheckEqual(Handled, 1);
    // of an agent, with something which is not harmless
    Agent('a', One('stop', FAILS, '{"onFailure":"handler"}'));
    Check(PosEx('when it fails, it calls the graph [handler], which is not ' +
      'harmless', Refusal('a')) > 0);
    CheckEqual(Handled, 1);
    // which was harmless when the run was started, or which an agent wrote
    Agent('handler', One('compose', '{"value":"told"}'));
    Check(Refusal('a') <> '');
    CheckEqual(Handled, 2, 'both are harmless');
    Check(Refusal('g') <> '');
    CheckEqual(Handled, 2, 'an approved graph starts what was approved');
    fSvc.Save('handler', fSvc.Load('handler'));
    Check(Refusal('g') <> '');
    CheckEqual(Handled, 3);
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.RemovedMeanwhile;

  function Approved(aVersion: integer): boolean;
  begin
    try
      fSvc.ApproveVersion('g', aVersion);
      result := true;
    except
      on EGraph do
        result := false;
    end;
  end;

begin
  OpenService;
  try
    // a user reads version 1, which is harmless
    Agent('g', One('compose', '{"value":"1"}'));
    CheckEqual(Listed('g', 'version'), 1);
    // the graph is another one when this user approves what was read
    Check(fSvc.Remove('g'));
    Agent('g', One('test.echo', '{"text":"x"}'));
    CheckEqual(Listed('g', 'version'), 2);
    Check(not Approved(1));
    Check(PosEx('[test.echo]', Refusal('g')) > 0);
    CheckEqual(fEcho.Count, 0);
    Check(Approved(2));
    CheckEqual(Refusal('g'), '');
    CheckEqual(fEcho.Count, 1);
  finally
    CloseService;
  end;
end;

procedure TTestGraphApproval.PublicAddresses;

  /// how many requests a graph sends, all of them for a public address or none
  function Sent(const aName: RawUtf8; aPublic: boolean): integer;
  var
    before, publics: integer;
  begin
    before := length(fHttp.Calls);
    publics := fHttp.PublicCalls;
    CheckEqual(Refusal(aName), '');
    result := length(fHttp.Calls) - before;
    if aPublic then
      CheckEqual(fHttp.PublicCalls - publics, result, aName)
    else
      CheckEqual(fHttp.PublicCalls, publics, aName);
  end;

var
  real: THttpPort;
  port: IHttpPort;
  registry: TNodeRegistry;
  impl: TGraphService;
  svc: IGraphService;
  url, said: RawUtf8;
  id: Int64;
  input: variant;
begin
  OpenService;
  try
    url := '{"url":"http://10.0.0.1/","method":"DELETE"}';
    Agent('g', One('http.request', url));
    CheckEqual(Sent('g', {public=}true), 1);
    fSvc.ApproveVersion('g', 1);
    CheckEqual(Sent('g', {public=}false), 1);
    // whoever wrote the graph which is called, the address comes from an agent
    fSvc.Save('get', One('http.request', '{"url":"{{in.at}}"}'));
    Agent('calls', One('graph.run',
      '{"graph":"get","input":"{\"at\":\"http://10.0.0.1/\"}"}'));
    CheckEqual(Sent('calls', {public=}true), 1);
    fSvc.ApproveVersion('calls', 1);
    CheckEqual(Sent('calls', {public=}false), 1);
    // the address of the tokens is one too
    fHttp.TokenStatus := 200;
    fHttp.TokenBody := '{"access_token":"abcdef","expires_in":300}';
    Agent('token', One('http.request', '{"url":"http://a.org/",' +
      '"auth":"oauth2","tokenUrl":"http://10.0.0.1/token",' +
      '"clientId":"me"}'));
    CheckEqual(Sent('token', {public=}true), 2);
    // over the real port, with a server which lets its graphs go anywhere
    real := THttpPort.Create(2000);
    real.Reach := hrAll;
    real.Allowed := TRawUtf8DynArray.Create('127.0.0.1');
    port := real;
    registry := TNodeRegistry.Create;
    try
      RegisterBaseNodes(registry, port, nil);
      impl := TGraphService.Create(fDb, registry);
      svc := impl;
      Agent('here', One('http.request', '{"url":"http://127.0.0.1:18916/"}'));
      id := svc.Start('here', input, 0);
      Check(impl.WaitFor(id, 15000));
      said := _Safe(svc.Run(id))^.U['error'];
      Check(PosEx('a graph written by an agent does not reach', said) > 0, said);
      svc.ApproveVersion('here', 1);
      id := svc.Start('here', input, 0);
      Check(impl.WaitFor(id, 15000));
      // it was tried: nobody listens there
      said := _Safe(svc.Run(id))^.U['error'];
      Check(PosEx('written by an agent', said) = 0, said);
      Check(said <> '');
      svc := nil;
    finally
      registry.Free;
    end;
  finally
    CloseService;
  end;
end;

end.
