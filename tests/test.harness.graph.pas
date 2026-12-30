/// regression tests for the graphs of nodes
unit test.harness.graph;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.crypt.core,
  mormot.core.test,
  mormot.orm.core,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.net.http,
  mormot.net.server,
  mormot.net.sock,
  harness.infra.http,
  harness.infra.cli,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.flow,
  harness.app.session,
  harness.app.stage,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.trigger,
  harness.app.nodes.logic,
  harness.app.nodes.files,
  harness.app.mcp,
  mormot.ai.mcp,
  mormot.ai.mcp.server,
  harness.app.subgraph,
  harness.app.secrets,
  harness.infra.mail,
  harness.serv.host,
  harness.infra.native,
  harness.infra.sound,
  harness.serv.triggers,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.daemon,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.agent;

type
  /// returns {"text": its text parameter}
  TEchoNode = class(TNodeKind)
  public
    Count: integer;
    DelayMs: integer;
    /// the text which makes it fail
    FailText: RawUtf8;
    Patient: boolean;
    Spoil: boolean;
    /// fails until this attempt
    FailUntil: integer;
    /// what each execution costs
    Usd: double;
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// scripted IHttpPort
  TFakeHttp = class(TInterfacedObject, IHttpPort)
  public
    Calls: array of THttpCall;
    Status: integer;
    Body: RawUtf8;
    /// what an URL with /token answers, and how many 401 come first
    TokenStatus: integer;
    TokenBody: RawUtf8;
    Refuse: integer;
    /// what a request with one of these texts in its URL or body answers
    Parts, Bodies: TRawUtf8DynArray;
    /// one more header of every answer
    Head: RawUtf8;
    Safe: TLightLock;
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
  end;

  TFakeMail = class(TInterfacedObject, IMailPort)
  public
    Sent: array of TMailMessage;
    procedure Send(const aMail: TMailMessage);
  end;

  TFakeSecrets = class(TInterfacedObject, ISecretStore)
  public
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  TTestGraph = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fRegistry: TNodeRegistry;
    fRunner: TGraphRunner;
    fEcho: TEchoNode;
    fHttp: TFakeHttp;
    fWoken: integer;
    fSlowRun: Int64;
    fSlowService: TGraphService;
    procedure Wake(aRun: Int64);
    procedure SlowWake(aRun: Int64);
    function OnServer(Ctxt: THttpServerRequestAbstract): cardinal;
    procedure Open;
    procedure Close;
    function Diamond: TGraphDef;
    function Run(aGraph: TGraphDef; const aFlow, aInput: RawUtf8;
      aCancel: ICancelToken = nil): TGraphNodeResultDynArray;
  published
    procedure Templates;
    procedure Conditions;
    procedure Validation;
    procedure Branches;
    procedure Failures;
    procedure Injection;
    procedure NodeSettings;
    procedure LogicNodes;
    procedure SubGraphs;
    procedure PortNodes;
    procedure Requests;
    procedure Network;
    procedure Agents;
    procedure AgentEvents;
    procedure Storage;
    procedure Service;
    procedure Triggers;
    procedure Humans;
    procedure Remote;
    procedure Daemon;
    procedure Vault;
    procedure BoundSecrets;
    procedure Recovery;
    procedure ChildEvents;
    procedure Credentials;
    procedure Consent;
    procedure Gmail;
    procedure Polling;
    procedure Mcp;
    procedure AgentTools;
    procedure AgentPrograms;
    procedure FailureKinds;
    procedure Drafts;
    procedure AgentProviders;
    procedure Speech;
    procedure Sound;
    procedure Rekey;
    procedure Roles;
    procedure Owners;
    procedure UsersLive;
    procedure CredentialEdit;
    procedure PruneSessions;
    procedure ApprovalInCalledGraph;
    procedure SharedBudget;
    procedure AgentLocalModels;
    procedure Trimming;
    procedure Review;
    procedure Hardening;
  end;

implementation

{ TEchoNode }

constructor TEchoNode.Create;
begin
  inherited Create('test.echo', 'Echo', 'Returns its text', 'Tests', '', '');
  AddInput('in', 'In');
  AddOutput('out', 'Out');
  AddField('text', 'Text', nfText, '{{in}}');
end;

procedure TEchoNode.Execute(aRun: TNodeRun);
var
  txt: RawUtf8;
  left: integer;
  v: variant;
begin
  LockedInc32(@Count);
  // what a careless connector would do
  if Spoil and
     aRun.Input('in', v) and
     _Safe(v)^.IsObject then
    _Safe(v)^.AddOrUpdateValue('a', 2);
  left := DelayMs;
  while left > 0 do
  begin
    if not Patient and
       (aRun.Cancel <> nil) and
       aRun.Cancel.Cancelled then
      EGraph.RaiseU('cancelled');
    SleepHiRes(10);
    dec(left, 10);
  end;
  if aRun.Attempt < FailUntil then
    EGraph.RaiseUtf8('attempt % is too early', [aRun.Attempt]);
  txt := aRun.Param('text');
  if (FailText <> '') and
     (txt = FailText) then
    EGraph.RaiseUtf8('% is not accepted', [txt]);
  aRun.Usd := Usd;
  aRun.Output := _ObjFast(['text', txt]);
end;


procedure TFakeMail.Send(const aMail: TMailMessage);
begin
  SetLength(Sent, length(Sent) + 1);
  Sent[high(Sent)] := aMail;
end;

function TFakeSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
begin
  if aHosts <> nil then
    aHosts^ := '';
  result := true;
  if aName = 'VOID' then
    aValue := ''
  else if aName = 'TOKEN_X' then
    aValue := 's3cr3t'
  else if aName = 'EDITOR_PW' then
    aValue := 'a long enough password'
  else
    result := false;
end;


{ TFakeHttp }

procedure TFakeHttp.Call(const aCall: THttpCall; out aReply: THttpReply);
var
  n: PtrInt;
begin
  Safe.Lock;
  try
    n := length(Calls);
    SetLength(Calls, n + 1);
    Calls[n] := aCall;
    aReply.Status := Status;
    aReply.Body := Body;
    aReply.Headers := 'Content-Type: application/json';
    if Head <> '' then
      aReply.Headers := aReply.Headers + #13#10 + Head;
    for n := 0 to high(Parts) do
      if (PosEx(Parts[n], aCall.Url) > 0) or
         (PosEx(Parts[n], aCall.Body) > 0) then
      begin
        aReply.Body := Bodies[n];
        break;
      end;
    if PosEx('/token', aCall.Url) > 0 then
    begin
      aReply.Status := TokenStatus;
      aReply.Body := TokenBody;
    end
    else if Refuse > 0 then
    begin
      dec(Refuse);
      aReply.Status := 401;
    end;
  finally
    Safe.UnLock;
  end;
end;


{ TTestGraph }

procedure TTestGraph.Wake(aRun: Int64);
begin
  LockedInc32(@fWoken);
end;

procedure TTestGraph.Open;
begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  fHttp := TFakeHttp.Create;
  fHttp.Status := 200;
  fHttp.Body := '{"ok":true,"items":[{"name":"first"},{"name":"second"}]}';
  RegisterBaseNodes(fRegistry, fHttp, nil);
  fEcho := TEchoNode.Create;
  fRegistry.Register(fEcho);
  fRunner := TGraphRunner.Create(fRegistry);
end;

procedure TTestGraph.Close;
begin
  FreeAndNil(fRunner);
  FreeAndNil(fRegistry);
  fEcho := nil;
  fHttp := nil;
  FreeAndNil(fDb);
end;

function TTestGraph.Diamond: TGraphDef;
begin
  result := TGraphDef.Create;
  result.AddNode('t', 'trigger.manual', '{"payload":"{\"go\":\"yes\"}"}');
  result.AddNode('c', 'condition',
    '{"value":"{{in.go}}","operator":"equals","operand":"yes"}');
  result.AddNode('a', 'test.echo', '{"text":"A {{in.go}}"}');
  result.AddNode('b', 'test.echo', '{"text":"B"}');
  result.AddNode('m', 'test.echo');
  result.AddLink('t', 'out', 'c', 'in');
  result.AddLink('c', 'true', 'a', 'in');
  result.AddLink('c', 'false', 'b', 'in');
  result.AddLink('a', 'out', 'm', 'in');
  result.AddLink('b', 'out', 'm', 'in');
end;

function TTestGraph.Run(aGraph: TGraphDef; const aFlow, aInput: RawUtf8;
  aCancel: ICancelToken): TGraphNodeResultDynArray;
var
  f: TFlow;
  input: variant;
begin
  if aInput <> '' then
    input := _Json(aInput, JSON_FAST_FLOAT);
  f := TFlow.Create(fDb.Flows, aFlow, aCancel);
  try
    result := fRunner.Execute(aGraph, f, input);
  finally
    f.Free;
  end;
end;

procedure TTestGraph.Templates;
var
  scope, v: variant;
  paths: TRawUtf8DynArray;
begin
  scope := _JsonFast('{"in":{"subject":"Hi","n":3,"tags":["x","y"],' +
    '"from":{"name":"Ann"}},"$a":{"answer":"ok"}}');
  CheckEqual(ExpandTemplate('plain', scope), 'plain');
  CheckEqual(ExpandTemplate('{{in.subject}}', scope), 'Hi');
  CheckEqual(ExpandTemplate('<{{ in.subject }}> {{in.n}}', scope), '<Hi> 3');
  CheckEqual(ExpandTemplate('{{in.tags.1}}/{{in.from.name}}', scope), 'y/Ann');
  CheckEqual(ExpandTemplate('{{in.from}}', scope), '{"name":"Ann"}');
  CheckEqual(ExpandTemplate('{{$a.answer}}!', scope), 'ok!');
  CheckEqual(ExpandTemplate('open {{ never closed', scope),
    'open {{ never closed');
  Check(ValueByPath(scope, 'in.tags.0', v));
  CheckEqual(ValueText(v), 'x');
  Check(not ValueByPath(scope, 'in.tags.2', v));
  Check(not ValueByPath(scope, 'in.subject.x', v));
  Check(not ValueByPath(scope, '', v));
  try
    ExpandTemplate('{{in.missing}}', scope);
    Check(false, 'missing');
  except
    on E: EGraph do
      Check(PosEx('in.missing', StringToUtf8(E.Message)) > 0);
  end;
  paths := TemplatePaths('{{a.b}} and {{ $c }}');
  CheckEqual(RawUtf8ArrayToCsv(paths), 'a.b,$c');
end;

procedure TTestGraph.Conditions;
begin
  Check(ConditionMatch('a', 'equals', 'a'));
  Check(not ConditionMatch('a', 'equals', 'A'));
  Check(ConditionMatch('a', 'differs', 'b'));
  Check(ConditionMatch('urgent: call', 'contains', 'urgent'));
  Check(not ConditionMatch('x', 'contains', ''));
  Check(ConditionMatch('invoice 12', 'starts with', 'invoice'));
  Check(ConditionMatch('a.pdf', 'ends with', '.pdf'));
  Check(not ConditionMatch('pdf', 'ends with', 'a.pdf'));
  Check(ConditionMatch('  ', 'is empty', ''));
  Check(ConditionMatch('x', 'is not empty', ''));
  Check(ConditionMatch('10', 'greater than', '9'), 'numbers');
  Check(ConditionMatch('2.5', 'less than', '10'));
  Check(ConditionMatch('b', 'greater than', 'a'), 'texts');
  try
    ConditionMatch('a', 'looks like', 'b');
    Check(false, 'operator');
  except
    on EGraph do
      ;
  end;
end;

procedure TTestGraph.Validation;
var
  g: TGraphDef;

  procedure Expect(const aError: RawUtf8);
  var
    e: TRawUtf8DynArray;
    all: RawUtf8;
  begin
    e := ValidateGraph(g, fRegistry);
    all := RawUtf8ArrayToCsv(e, '; ');
    if aError = '' then
      CheckEqual(all, '')
    else
      Check(PosEx(aError, all) > 0, all);
  end;

begin
  Open;
  try
    g := TGraphDef.Create;
    try
      Expect('no node');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      Expect('');
      g.FromJson(g.ToJson);
      Expect('');
      CheckEqual(length(g.Nodes), 5);
      CheckEqual(length(g.Links), 5);
      CheckEqual(_Safe(g.Nodes[1].Params)^.U['operator'], 'equals');
      g.AddNode('a', 'test.echo');
      Expect('Several nodes are named [a]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddNode('bad id', 'test.echo');
      Expect('invalid identifier');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddNode('x', 'unknown.kind');
      Expect('unknown kind [unknown.kind]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('a', 'nope', 'b', 'in');
      g.AddLink('a', 'out', 'b', 'nope');
      g.AddLink('a', 'out', 'ghost', 'in');
      Expect('Node [a] has no output [nope]');
      Expect('Node [b] has no input [nope]');
      Expect('unknown node [ghost]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('m', 'out', 'c', 'in');
      Expect('loop');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('a', 'out', 'a', 'in');
      Expect('linked to itself');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.Nodes[2].Params := _JsonFast('{"text":"{{$m.text}}"}');
      Expect('Node [a] reads [m], which is not before it');
      g.Nodes[2].Params := _JsonFast('{"text":"{{$t.go}} {{$run.go}}"}');
      Expect('');
      g.Nodes[2].Params := _JsonFast('{"text":"{{other.go}}"}');
      Expect('Node [a] reads its unknown input [other]');
      g.Nodes[2].Params := _JsonFast('{"text":"{{$nobody}}"}');
      Expect('unknown node [nobody]');
    finally
      g.Free;
    end;
    g := TGraphDef.Create;
    try
      try
        g.FromJson('[1,2]');
        Check(false, 'not an object');
      except
        on EGraph do
          ;
      end;
      g.FromJson('{"nodes":[{"id":"t","kind":"trigger.manual",' +
        '"layout":{"x":10,"y":20}}],"links":[]}');
      Expect('');
      CheckEqual(_Safe(g.Nodes[0].Layout)^.I['x'], 10);
      Check(PosEx('"layout":{"x":10,"y":20}', g.ToJson) > 0, 'layout is kept');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

function Find(const aResults: TGraphNodeResultDynArray;
  const aId: RawUtf8): TGraphNodeResult;
var
  i: PtrInt;
begin
  for i := 0 to high(aResults) do
    if aResults[i].Id = aId then
    begin
      result := aResults[i];
      exit;
    end;
  result.Id := '';
  result.State := gnPending;
end;

procedure TTestGraph.Branches;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  j: TGraphNodeResultDynArray;
  f: TID;
begin
  Open;
  try
    g := Diamond;
    try
      // the false branch is dead, and the join does not wait for it
      r := Run(g, 'd', '');
      CheckEqual(length(r), 5);
      Check(GraphSucceeded(r));
      Check(Find(r, 't').State = gnCompleted);
      CheckEqual(Find(r, 'c').Route, 'true');
      CheckEqual(_Safe(Find(r, 'a').Output)^.U['text'], 'A yes');
      Check(Find(r, 'b').State = gnSkipped);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"A yes"}');
      CheckEqual(fEcho.Count, 2);
      Check(not Find(r, 'a').Resumed);
      // nothing changed: nothing is executed
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 2);
      Check(Find(r, 't').Resumed);
      Check(Find(r, 'a').Resumed);
      Check(Find(r, 'm').Resumed);
      Check(Find(r, 'b').State = gnSkipped);
      // a title is not an input
      g.Nodes[2].Title := 'Renamed';
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 2, 'title');
      // an edited node, and what depends on it, are executed again
      g.Nodes[2].Params := _JsonFast('{"text":"edited"}');
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 4);
      Check(Find(r, 't').Resumed);
      Check(Find(r, 'c').Resumed);
      Check(not Find(r, 'a').Resumed);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"edited"}');
      // another input takes the other branch
      r := Run(g, 'd', '{"go":"no"}');
      Check(GraphSucceeded(r));
      CheckEqual(Find(r, 'c').Route, 'false');
      Check(Find(r, 'a').State = gnSkipped);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"B"}');
      CheckEqual(fEcho.Count, 6);
      // the journal tells the same story
      f := fDb.Flows.Open('d');
      j := JournalNodes(fDb.Flows, f);
      CheckEqual(length(j), 5, 'every node was started once');
      CheckEqual(Find(j, 'c').Route, 'false');
      CheckEqual(_Safe(Find(j, 'm').Output)^.U['text'], '{"text":"B"}');
      // two alive links to the same input make an array
      g.Nodes[1].Kind := 'test.echo';
      g.Nodes[1].Params := _JsonFast('{"text":"both"}');
      g.Links[1].SourcePort := 'out';
      g.Links[2].SourcePort := 'out';
      r := Run(g, 'both', '');
      Check(GraphSucceeded(r));
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'],
        '[{"text":"edited"},{"text":"B"}]');
      // a composed value is a text, or JSON when it is an object or an array
      g.AddNode('words', 'compose', '{"value":"Hello {{$t.go}}"}');
      g.AddNode('json', 'compose', '{"value":"{\"who\":\"{{$t.go}}\",\"n\":[1,2]}"}');
      g.AddNode('read', 'compose', '{"value":"{{in.who}} {{in.n.1}}"}');
      g.AddLink('t', 'out', 'words', 'in');
      g.AddLink('t', 'out', 'json', 'in');
      g.AddLink('json', 'out', 'read', 'in');
      r := Run(g, 'both', '');
      CheckEqual(ValueText(Find(r, 'words').Output), 'Hello yes');
      CheckEqual(_Safe(Find(r, 'json').Output)^.U['who'], 'yes');
      CheckEqual(ValueText(Find(r, 'read').Output), 'yes 2');
      // a node which is not linked is executed
      g.AddNode('alone', 'test.echo', '{"text":"{{$run.who}}"}');
      r := Run(g, 'both', '{"who":"me"}');
      CheckEqual(_Safe(Find(r, 'alone').Output)^.U['text'], 'me');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Injection;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  o: PDocVariantData;
  input: RawUtf8;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"a\":1}"}');
      g.AddNode('j', 'compose',
        '{"value":"{\"name\":\"{{$run.q}}\",\"at\":\"{{$run.lat}}\"}"}');
      g.AddNode('w', 'compose', '{"value":"{{$run.obj}}"}');
      g.AddNode('h', 'http.request',
        '{"url":"http://example.test/s?q={{$run.city}}","method":"POST",' +
        '"body":"{\"q\":\"{{$run.q}}\"}"}');
      g.AddNode('bad', 'http.request',
        '{"url":"http://example.test/","headers":"X-Name: {{$run.head}}"}');
      g.AddNode('s', 'test.echo', '{"text":"x"}');
      g.AddNode('x', 'test.echo', '{"text":"{{$t.a}}"}');
      g.AddLink('t', 'out', 's', 'in');
      g.AddLink('s', 'out', 'x', 'in');
      fEcho.Spoil := true;
      fHttp.Body := '{"lat":48.8566137}';
      input := '{"q":"a\",\"admin\":true,\"x\":\"","lat":48.8566137,' +
        '"obj":"{\"admin\":true}","city":"a&b=c","head":"me\r\nX-Evil: 1"}';
      r := Run(g, 'inj', input);
      // a value can not change the structure of a JSON field
      o := _Safe(Find(r, 'j').Output);
      CheckEqual(o^.U['name'], 'a","admin":true,"x":"');
      Check(o^.GetValueIndex('admin') < 0, 'no member from a value');
      // a number stays a number
      CheckEqual(VariantSaveJson(o^.Value['at']), '48.8566137');
      CheckEqual(VariantSaveJson(_Safe(_Safe(Find(r, 'h').Output)^.
        Value['body'])^.Value['lat']), '48.8566137');
      // a text stays a text
      Check(VarIsStr(Find(r, 'w').Output), 'not parsed');
      // a value can not add a parameter to an URL, nor a header
      CheckEqual(length(fHttp.Calls), 1);
      if length(fHttp.Calls) = 1 then
      begin
        CheckEqual(fHttp.Calls[0].Url, 'http://example.test/s?q=a%26b%3Dc');
        CheckEqual(fHttp.Calls[0].Body, '{"q":"a\",\"admin\":true,\"x\":\""}');
      end;
      Check(Find(r, 'bad').State = gnFailed, 'line feed in a header');
      // a node can not change what the other nodes read
      CheckEqual(_Safe(Find(r, 'x').Output)^.U['text'], '1');
      // and the journal keeps the numbers
      r := Run(g, 'inj', input);
      Check(Find(r, 'j').Resumed);
      CheckEqual(VariantSaveJson(_Safe(Find(r, 'j').Output)^.Value['at']),
        '48.8566137');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.NodeSettings;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  errors: TRawUtf8DynArray;
  f: TFlow;
  input: variant;
  n: integer;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"n\":1}"}');
      g.AddNode('x', 'test.echo', '{"text":"boom"}');
      g.AddNode('h', 'test.echo', '{"text":"{{in.message}}"}');
      g.AddNode('ok', 'test.echo');
      g.AddLink('t', 'out', 'x', 'in');
      g.AddLink('x', 'error', 'h', 'in');
      g.AddLink('x', 'out', 'ok', 'in');
      // an error link needs a node which continues
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 0);
      // a failure follows the error output, and the run goes on
      fEcho.FailText := 'boom';
      r := Run(g, 'err', '');
      Check(GraphSucceeded(r));
      Check(Find(r, 'x').State = gnCompleted);
      CheckEqual(Find(r, 'x').Route, 'error');
      CheckEqual(_Safe(Find(r, 'h').Output)^.U['text'], 'boom is not accepted');
      Check(Find(r, 'ok').State = gnSkipped);
      // without failure, the error output is not followed
      fEcho.FailText := '';
      r := Run(g, 'err2', '');
      CheckEqual(Find(r, 'x').Route, '');
      Check(Find(r, 'h').State = gnSkipped);
      Check(Find(r, 'ok').State = gnCompleted);
      // retries, with a delay
      g.Nodes[1].Settings := _JsonFast('{"retries":2,"retryDelay":0.05}');
      g.Links[1].SourcePort := 'out';
      fEcho.FailUntil := 3;
      r := Run(g, 'retry', '');
      Check(Find(r, 'x').State = gnCompleted);
      CheckEqual(Find(r, 'x').Attempt, 3);
      g.Nodes[1].Settings := _JsonFast('{"retries":1}');
      r := Run(g, 'retry2', '');
      Check(Find(r, 'x').State = gnFailed);
      CheckEqual(Find(r, 'x').Attempt, 2);
      fEcho.FailUntil := 0;
      // a disabled node is as a link
      g.Nodes[1].Settings := _JsonFast('{"disabled":true}');
      g.Nodes[3].Params := _JsonFast('{"text":"{{in.n}}"}');
      n := fEcho.Count;
      r := Run(g, 'off', '');
      CheckEqual(_Safe(Find(r, 'ok').Output)^.U['text'], '1');
      CheckEqual(fEcho.Count, n + 1, 'x was not executed, h has no message');
      // a pinned node gives its pin
      g.Nodes[1].Settings := _JsonFast('{"pin":{"n":7}}');
      n := fEcho.Count;
      r := Run(g, 'off', '');
      CheckEqual(_Safe(Find(r, 'ok').Output)^.U['text'], '7');
      CheckEqual(fEcho.Count, n + 1, 'x was not executed, h has no message');
      Check(Find(r, 't').Resumed);
      // up to a node
      g.Nodes[1].Settings := _ObjFast([]);
      f := TFlow.Create(fDb.Flows, 'partial');
      try
        r := fRunner.Execute(g, f, input, nil, nil, 'x');
      finally
        f.Free;
      end;
      Check(Find(r, 'x').State = gnCompleted);
      Check(Find(r, 'ok').State = gnPending);
      Check(GraphSucceeded(r, true));
      Check(not GraphSucceeded(r));
      // what a graph may not have
      g.Nodes[1].Settings := _JsonFast('{"onError":"maybe"}');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 1);
      g.Nodes[1].Settings := _ObjFast([]);
      g.Nodes[1].Params := _JsonFast('{"txet":"x"}');
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      Check(PosEx('unknown parameter [txet]', errors[0]) > 0);
      g.Nodes[1].Params := _ObjFast([]);
      g.AddNode('T', 'test.echo');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 1, 'same name');
      g.Nodes[4].Id := 'u';
      g.Nodes[4].Kind := 'http.request';
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      Check(PosEx('needs a value for [URL]', errors[0]) > 0);
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.LogicNodes;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
begin
  Open;
  try
    fRunner.Secrets := TFakeSecrets.Create;
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"list\":[{\"n\":1,' +
        '\"k\":\"a\"},{\"n\":5,\"k\":\"b\"},{\"n\":9,\"k\":\"c\"}],' +
        '\"kind\":\"b\",\"none\":\"\"}"}');
      g.AddNode('f', 'filter', '{"items":"{{in.list}}","value":"{{item.n}}",' +
        '"operator":"greater than","operand":"3"}');
      g.AddNode('m', 'map',
        '{"each":"{\"key\":\"{{item.k}}\",\"pos\":\"{{index}}\"}"}');
      g.AddNode('s', 'switch', '{"value":"{{in.kind}}","case1":"a","case2":"b"}');
      g.AddNode('a', 'test.echo', '{"text":"A"}');
      g.AddNode('b', 'test.echo', '{"text":"B"}');
      g.AddNode('mg', 'merge');
      g.AddNode('one', 'merge');
      g.AddNode('st', 'stop');
      g.AddNode('never', 'test.echo', '{"text":"never"}');
      g.AddNode('w', 'wait', '{"seconds":"0.05"}');
      g.AddNode('h', 'http.request', '{"url":"http://example.test/",' +
        '"headers":"X-A: 1","auth":"bearer","secret":"TOKEN_X"}');
      g.AddNode('nosecret', 'http.request', '{"url":"http://example.test/",' +
        '"auth":"header","secret":"MISSING"}');
      g.AddNode('cmp', 'condition',
        '{"value":"{{in.none}}","operator":"less than","operand":"5"}');
      g.AddLink('t', 'out', 'f', 'in');
      g.AddLink('f', 'out', 'm', 'in');
      g.AddLink('t', 'out', 's', 'in');
      g.AddLink('s', 'case1', 'a', 'in');
      g.AddLink('s', 'case2', 'b', 'in');
      g.AddLink('m', 'out', 'mg', 'in');
      g.AddLink('b', 'out', 'mg', 'in');
      g.AddLink('b', 'out', 'one', 'in');
      g.AddLink('t', 'out', 'st', 'in');
      g.AddLink('st', 'out', 'never', 'in');
      g.AddLink('t', 'out', 'w', 'in');
      g.AddLink('t', 'out', 'cmp', 'in');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      r := Run(g, 'logic', '');
      CheckEqual(_Safe(Find(r, 'f').Output)^.Count, 2);
      CheckEqual(VariantSaveJson(Find(r, 'm').Output),
        '[{"key":"b","pos":0},{"key":"c","pos":1}]');
      CheckEqual(Find(r, 's').Route, 'case2');
      Check(Find(r, 'a').State = gnSkipped);
      // a list is sorted by source, and is a list even with one link
      CheckEqual(VariantSaveJson(Find(r, 'mg').Output),
        '[{"text":"B"},[{"key":"b","pos":0},{"key":"c","pos":1}]]');
      CheckEqual(VariantSaveJson(Find(r, 'one').Output), '[{"text":"B"}]');
      Check(Find(r, 'st').State = gnCompleted);
      Check(Find(r, 'never').State = gnSkipped);
      CheckEqual(_Safe(Find(r, 'w').Output)^.U['kind'], 'b');
      // a secret is given to the server, and to nothing else
      Check(Find(r, 'h').State = gnCompleted);
      CheckEqual(length(fHttp.Calls), 1);
      if length(fHttp.Calls) = 1 then
        CheckEqual(fHttp.Calls[0].Headers,
          'X-A: 1'#13#10'Authorization: Bearer s3cr3t');
      Check(PosEx('s3cr3t', VariantSaveJson(Find(r, 'h').Output)) = 0);
      Check(Find(r, 'nosecret').State = gnFailed);
      Check(PosEx('[MISSING] is unknown', Find(r, 'nosecret').Error) > 0);
      // a threshold is not compared with nothing
      Check(Find(r, 'cmp').State = gnFailed);
      // the other modes of a merge
      g.Nodes[6].Params := _JsonFast('{"mode":"concat"}');
      g.Nodes[7].Params := _JsonFast('{"mode":"first"}');
      r := Run(g, 'logic', '');
      CheckEqual(VariantSaveJson(Find(r, 'mg').Output),
        '[{"text":"B"},{"key":"b","pos":0},{"key":"c","pos":1}]');
      CheckEqual(VariantSaveJson(Find(r, 'one').Output), '{"text":"B"}');
      Check(Find(r, 'm').Resumed);
      // a stop may also fail the run
      g.Nodes[8].Params := _JsonFast(
        '{"mode":"fail the run","message":"not today"}');
      r := Run(g, 'logic', '');
      Check(Find(r, 'st').State = gnFailed);
      CheckEqual(Find(r, 'st').Error, 'not today');
      Check(Find(r, 'never').State = gnBlocked);
      // an error does not show what is after the question mark
      fHttp.Status := 503;
      g.Nodes[11].Params := _JsonFast('{"url":"http://example.test/x?key=abc"}');
      r := Run(g, 'logic', '');
      Check(Find(r, 'h').State = gnFailed);
      Check(PosEx('abc', Find(r, 'h').Error) = 0, Find(r, 'h').Error);
      Check(PosEx('example.test/x', Find(r, 'h').Error) > 0);
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.SubGraphs;
var
  child, g: TGraphDef;
  r: TGraphNodeResultDynArray;
  n: integer;
begin
  Open;
  try
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    child := TGraphDef.Create;
    g := TGraphDef.Create;
    try
      child.AddNode('start', 'trigger.manual');
      child.AddNode('say', 'test.echo', '{"text":"hello {{in.name}}"}');
      child.AddLink('start', 'out', 'say', 'in');
      fDb.Graphs.SaveGraph('greet', child.ToJson);
      g.AddNode('t', 'trigger.manual',
        '{"payload":"{\"people\":[{\"name\":\"Ada\"},{\"name\":\"Bob\"}]}"}');
      g.AddNode('one', 'graph.run',
        '{"graph":"greet","input":"{\"name\":\"{{in.people.0.name}}\"}"}');
      g.AddNode('all', 'graph.run',
        '{"graph":"greet","input":"{{in.people}}","mode":"for each item"}');
      g.AddLink('t', 'out', 'one', 'in');
      g.AddLink('t', 'out', 'all', 'in');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      r := Run(g, 'graph/parent/1', '');
      Check(GraphSucceeded(r));
      CheckEqual(_Safe(Find(r, 'one').Output)^.U['text'], 'hello Ada');
      CheckEqual(VariantSaveJson(Find(r, 'all').Output),
        '[{"text":"hello Ada"},{"text":"hello Bob"}]');
      CheckEqual(fEcho.Count, 3);
      // nothing changed: nothing is executed
      r := Run(g, 'graph/parent/1', '');
      Check(Find(r, 'all').Resumed);
      CheckEqual(fEcho.Count, 3);
      // the called graph changed: its callers are executed again
      child.Nodes[1].Params := _JsonFast('{"text":"bye {{in.name}}"}');
      fDb.Graphs.SaveGraph('greet', child.ToJson);
      r := Run(g, 'graph/parent/1', '');
      Check(not Find(r, 'all').Resumed);
      CheckEqual(_Safe(Find(r, 'one').Output)^.U['text'], 'bye Ada');
      CheckEqual(fEcho.Count, 6);
      // a failure in the called graph is a failure of the node
      fEcho.FailText := 'bye Cy';
      g.Nodes[0].Params := _JsonFast(
        '{"payload":"{\"people\":[{\"name\":\"Ada\"},{\"name\":\"Bob\"},{\"name\":\"Cy\"},{\"name\":\"Di\"}]}"}');
      n := fEcho.Count;
      r := Run(g, 'graph/parent/1', '');
      Check(Find(r, 'all').State = gnFailed);
      Check(PosEx('[greet] failed at [say]', Find(r, 'all').Error) > 0);
      CheckEqual(fEcho.Count, n + 1, 'Ada and Bob are kept, Cy fails, Di is not tried');
      fEcho.FailText := '';
      r := Run(g, 'graph/parent/1', '');
      CheckEqual(_Safe(Find(r, 'all').Output)^.Count, 4);
      CheckEqual(fEcho.Count, n + 3, 'Cy and Di');
      // a graph which calls itself ends
      g.Nodes[1].Params := _JsonFast('{"graph":"loop"}');
      fDb.Graphs.SaveGraph('loop', g.ToJson);
      r := Run(g, 'graph/loop/1', '');
      Check(Find(r, 'one').State = gnFailed);
      Check(PosEx('calls itself', Find(r, 'one').Error) > 0, Find(r, 'one').Error);
      // an unknown graph
      g.Nodes[1].Params := _JsonFast('{"graph":"nothing"}');
      r := Run(g, 'graph/parent/2', '');
      Check(PosEx('Unknown graph [nothing]', Find(r, 'one').Error) > 0);
      // a result which is never kept
      g.Nodes[2].Settings := _JsonFast('{"cache":"never"}');
      r := Run(g, 'graph/parent/3', '');
      n := fEcho.Count;
      r := Run(g, 'graph/parent/3', '');
      Check(not Find(r, 'all').Resumed);
      Check(Find(r, 't').Resumed);
      CheckEqual(fEcho.Count, n, 'its own nodes are kept by their journal');
    finally
      g.Free;
      child.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.PortNodes;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  mail: TFakeMail;
  root: TFileName;
begin
  root := Executable.ProgramFilePath + 'graphfiles';
  DirectoryDelete(root, FILES_ALL, true);
  DirectoryDelete(root + PathDelim + 'sub', FILES_ALL, true);
  // no mail server unless one is named
  if GetEnvironmentVariable(SMTP_ENV_HOST) = '' then
    Check(SmtpFromEnvironment(nil) = nil);
  // only what is inside the folder
  Check(PosEx('graphfiles', StringToUtf8(GraphFileName(root, 'a.txt'))) > 0);
  try
    GraphFileName(root, '../a.txt');
    Check(false, 'parent');
  except
    on EGraph do
      ;
  end;
  try
    GraphFileName(root, 'sub/../../a.txt');
    Check(false, 'parent');
  except
    on EGraph do
      ;
  end;
  try
    GraphFileName(root, 'c:\windows\a.txt');
    Check(false, 'drive');
  except
    on EGraph do
      ;
  end;
  try
    GraphFileName(root, '/etc/passwd');
    Check(false, 'root');
  except
    on EGraph do
      ;
  end;
  Open;
  try
    mail := TFakeMail.Create;
    RegisterPortNodes(fRegistry, mail, root);
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual',
        '{"payload":"{\"who\":\"ada@example.org\",\"evil\":\"a@b.c\\r\\nBcc: x@y.z\"}"}');
      g.AddNode('w', 'file.write', '{"path":"sub/note.txt","content":"hello {{in.who}}"}');
      g.AddNode('more', 'file.write',
        '{"path":"sub\\note.txt","content":" again","mode":"append"}');
      g.AddNode('rd', 'file.read', '{"path":"sub/note.txt"}');
      g.AddNode('out', 'file.write', '{"path":"../out.txt","content":"x"}');
      g.AddNode('m', 'email.send',
        '{"to":"{{$t.who}}, bob@example.org","subject":"Note","body":"{{in.text}}"}');
      g.AddNode('bad', 'email.send', '{"to":"{{in.evil}}","subject":"x"}');
      g.AddNode('none', 'email.send', '{"to":"nobody","subject":"x"}');
      g.AddLink('t', 'out', 'w', 'in');
      g.AddLink('w', 'out', 'more', 'in');
      g.AddLink('more', 'out', 'rd', 'in');
      g.AddLink('rd', 'out', 'm', 'in');
      g.AddLink('t', 'out', 'out', 'in');
      g.AddLink('t', 'out', 'bad', 'in');
      g.AddLink('t', 'out', 'none', 'in');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      r := Run(g, 'ports', '');
      CheckEqual(_Safe(Find(r, 'rd').Output)^.U['text'],
        'hello ada@example.org again');
      CheckEqual(_Safe(Find(r, 'rd').Output)^.I['bytes'], 27);
      Check(Find(r, 'out').State = gnFailed, 'out of the folder');
      Check(not FileExists(Executable.ProgramFilePath + 'out.txt'));
      // one mail, with what was read
      CheckEqual(length(mail.Sent), 1);
      if length(mail.Sent) = 1 then
      begin
        CheckEqual(mail.Sent[0].Recipients, 'ada@example.org, bob@example.org');
        CheckEqual(mail.Sent[0].Text, 'hello ada@example.org again');
      end;
      Check(Find(r, 'bad').State = gnFailed, 'a line feed adds a recipient');
      Check(Find(r, 'none').State = gnFailed, 'not an address');
      // nothing changed: nothing is sent nor written again
      r := Run(g, 'ports', '');
      CheckEqual(length(mail.Sent), 1);
      CheckEqual(RawUtf8(StringFromFile(root + PathDelim + 'sub' + PathDelim +
        'note.txt')), 'hello ada@example.org again');
    finally
      g.Free;
    end;
  finally
    Close;
    DirectoryDelete(root + PathDelim + 'sub', FILES_ALL, true);
    DirectoryDelete(root, FILES_ALL, true);
  end;
end;

procedure TTestGraph.Failures;
var
  g, j: TGraphDef;
  r: TGraphNodeResultDynArray;
  cancel: ICancelToken;
  n: integer;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('x', 'test.echo', '{"text":"boom"}');
      g.AddNode('y', 'test.echo');
      g.AddNode('z', 'test.echo', '{"text":"side"}');
      g.AddLink('t', 'out', 'x', 'in');
      g.AddLink('x', 'out', 'y', 'in');
      g.AddLink('t', 'out', 'z', 'in');
      fEcho.FailText := 'boom';
      r := Run(g, 'f', '');
      Check(not GraphSucceeded(r));
      Check(Find(r, 'x').State = gnFailed);
      Check(PosEx('boom is not accepted', Find(r, 'x').Error) > 0);
      Check(Find(r, 'y').State = gnBlocked, 'after a failure');
      CheckEqual(Find(r, 'y').Error, 'x was not completed');
      Check(Find(r, 'z').State = gnCompleted, 'other branch');
      CheckEqual(fEcho.Count, 2);
      // once fixed, only what failed and what follows is executed
      fEcho.FailText := '';
      r := Run(g, 'f', '');
      Check(GraphSucceeded(r));
      Check(Find(r, 'z').Resumed);
      Check(not Find(r, 'x').Resumed);
      CheckEqual(_Safe(Find(r, 'y').Output)^.U['text'], '{"text":"boom"}');
      CheckEqual(fEcho.Count, 4);
      // a template without value fails its node, not the graph
      g.Nodes[1].Params := _JsonFast('{"text":"{{in.nothing}}"}');
      r := Run(g, 'f', '');
      Check(Find(r, 'x').State = gnFailed);
      Check(PosEx('in.nothing', Find(r, 'x').Error) > 0);
      Check(Find(r, 'y').State = gnBlocked);
      // a node does not run with a part of its inputs
      j := TGraphDef.Create;
      try
        j.AddNode('t', 'trigger.manual');
        j.AddNode('a', 'test.echo', '{"text":"bad"}');
        j.AddNode('b', 'test.echo', '{"text":"good"}');
        j.AddNode('send', 'test.echo');
        j.AddLink('t', 'out', 'a', 'in');
        j.AddLink('t', 'out', 'b', 'in');
        j.AddLink('a', 'out', 'send', 'in');
        j.AddLink('b', 'out', 'send', 'in');
        fEcho.FailText := 'bad';
        n := fEcho.Count;
        r := Run(j, 'join', '');
        fEcho.FailText := '';
        Check(Find(r, 'a').State = gnFailed);
        Check(Find(r, 'b').State = gnCompleted);
        Check(Find(r, 'send').State = gnBlocked, 'half of its inputs');
        CheckEqual(fEcho.Count, n + 2);
      finally
        j.Free;
      end;
      // a cancelled run starts nothing
      cancel := TCancelToken.Create;
      cancel.Cancel;
      r := Run(g, 'cancelled', '', cancel);
      Check(Find(r, 't').State = gnBlocked);
      CheckEqual(Find(r, 't').Error, 'cancelled');
      Check(Find(r, 'x').State = gnBlocked);
      Check(not GraphSucceeded(r), 'a cancelled run did not succeed');
      // an invalid graph is refused
      g.AddLink('y', 'out', 't', 'nope');
      try
        Run(g, 'invalid', '');
        Check(false, 'invalid');
      except
        on E: EGraph do
          Check(PosEx('has no input [nope]', StringToUtf8(E.Message)) > 0);
      end;
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Requests;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  o: PDocVariantData;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual',
        '{"payload":"{\"host\":\"example.test\",\"id\":7}"}');
      g.AddNode('h', 'http.request', '{"method":"post",' +
        '"url":"https://{{in.host}}/items/{{in.id}}",' +
        '"headers":"X-Trace: 1","body":"{\"id\":{{in.id}}}"}');
      g.AddNode('e', 'test.echo', '{"text":"{{in.body.items.1.name}}"}');
      g.AddLink('t', 'out', 'h', 'in');
      g.AddLink('h', 'out', 'e', 'in');
      r := Run(g, 'h', '');
      Check(GraphSucceeded(r));
      CheckEqual(length(fHttp.Calls), 1);
      CheckEqual(fHttp.Calls[0].Method, 'POST');
      CheckEqual(fHttp.Calls[0].Url, 'https://example.test/items/7');
      CheckEqual(fHttp.Calls[0].Headers, 'X-Trace: 1');
      CheckEqual(fHttp.Calls[0].Body, '{"id":7}');
      o := _Safe(Find(r, 'h').Output);
      CheckEqual(o^.I['status'], 200);
      Check(_Safe(o^.Value['body'])^.B['ok'], 'parsed body');
      CheckEqual(_Safe(Find(r, 'e').Output)^.U['text'], 'second');
      r := Run(g, 'h', '');
      CheckEqual(length(fHttp.Calls), 1, 'resumed');
      // an error status fails the node, unless asked otherwise
      fHttp.Status := 503;
      fHttp.Body := 'try later';
      r := Run(g, 'h503', '');
      Check(Find(r, 'h').State = gnFailed);
      Check(PosEx('returned 503: try later', Find(r, 'h').Error) > 0);
      Check(Find(r, 'e').State = gnBlocked);
      g.Nodes[1].Params := _JsonFast(
        '{"url":"http://example.test","failOnError":"false"}');
      g.Nodes[2].Params := _JsonFast('{"text":"{{in.status}} {{in.body}}"}');
      r := Run(g, 'h503', '');
      Check(GraphSucceeded(r));
      CheckEqual(fHttp.Calls[high(fHttp.Calls)].Method, 'GET');
      CheckEqual(_Safe(Find(r, 'e').Output)^.U['text'], '503 try later');
      // only web addresses
      g.Nodes[1].Params := _JsonFast('{"url":"file:///etc/passwd"}');
      r := Run(g, 'hfile', '');
      Check(Find(r, 'h').State = gnFailed);
      Check(PosEx('is not an http or https URL', Find(r, 'h').Error) > 0);
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

function TTestGraph.OnServer(Ctxt: THttpServerRequestAbstract): cardinal;
begin
  if Ctxt.Url = '/missing' then
  begin
    result := 404;
    exit;
  end;
  Ctxt.OutContent := FormatUtf8('{"method":"%","url":"%","body":%,"trace":"%"}',
    [Ctxt.Method, Ctxt.Url, QuotedStrJson(Ctxt.InContent),
     TrimU(RawUtf8(FindNameValue(pointer(Ctxt.InHeaders), 'X-TRACE: ')))]);
  Ctxt.OutContentType := 'application/json';
  Ctxt.OutCustomHeaders := 'Set-Cookie: sid=1'#13#10'X-Kept: yes';
  result := 200;
end;

procedure TTestGraph.Network;
var
  server: THttpServer;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  d: PDocVariantData;
  v: variant;
  reach: THttpReach;

  procedure Refused(const aWhy: RawUtf8);
  begin
    try
      http.Call(call, reply);
      Check(false, aWhy);
    except
      on E: EHttpPort do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, StringToUtf8(E.Message));
    end;
  end;

begin
  Check(IsLocalAddress('127.0.0.1'));
  Check(IsLocalAddress('10.1.2.3'));
  Check(IsLocalAddress('172.16.0.1'));
  Check(IsLocalAddress('172.31.255.255'));
  Check(not IsLocalAddress('172.32.0.1'));
  Check(IsLocalAddress('192.168.1.1'));
  Check(IsLocalAddress('169.254.169.254'), 'cloud metadata');
  Check(IsLocalAddress('100.64.0.1'));
  Check(IsLocalAddress('0.0.0.0'));
  Check(IsLocalAddress('224.0.0.1'));
  Check(not IsLocalAddress('8.8.8.8'));
  Check(not IsLocalAddress('93.184.216.34'));
  Check(IsLocalAddress('::1'));
  Check(IsLocalAddress('fe80::1'));
  Check(IsLocalAddress('fd00::1'));
  Check(IsLocalAddress('::ffff:127.0.0.1'));
  Check(not IsLocalAddress('2606:4700::1111'));
  Check(not IsLocalAddress('2001:4860:4860::8888'));
  Check(IsLocalAddress('64:ff9b::7f00:1'), 'an IPv4 address behind NAT64');
  Check(IsLocalAddress('2002:7f00:1::'), 'an IPv4 address behind 6to4');
  Check(IsLocalAddress('2001:0:4136:e378:8000:63bf:3fff:fdd2'), 'Teredo');
  Check(IsLocalAddress('::7f00:1'), 'an IPv4 compatible address');
  Check(IsLocalAddress('[::1]'));
  Check(IsLocalAddress('localhost'), 'a name is never seen as public');
  Check(IsLocalAddress(''));
  Check(HostAllowed('api.Example.org', '443',
    TRawUtf8DynArray.Create('*.example.org')));
  Check(not HostAllowed('example.org', '443',
    TRawUtf8DynArray.Create('*.example.org')));
  Check(not HostAllowed('evilexample.org', '443',
    TRawUtf8DynArray.Create('*.example.org')));
  Check(HostAllowed('example.org', '443',
    TRawUtf8DynArray.Create('other', 'example.org')));
  Check(HostAllowed('localhost', '11434',
    TRawUtf8DynArray.Create('localhost:11434')));
  Check(not HostAllowed('localhost', '80',
    TRawUtf8DynArray.Create('localhost:11434')));
  Check(not HostAllowed('localhost', '80', nil));
  Check(HttpReachFromText('Local', reach) and
        (reach = hrLocal));
  Check(not HttpReachFromText('everything', reach));
  CheckEqual(ToText(hrSelection), 'selection');
  server := THttpServer.Create('127.0.0.1:18917', nil, nil, 'test', 2);
  try
    server.OnRequest := OnServer;
    server.WaitStarted;
    port := THttpPort.Create(5000);
    http := port;
    // this machine is not reached unless asked
    call.Method := 'GET';
    call.Url := 'http://127.0.0.1:18917/items';
    Refused('local address');
    call.Url := 'http://localhost:18917/items';
    Refused('local address');
    call.Url := 'not a url';
    Refused('not a valid URL');
    port.Reach := hrSelection;
    call.Url := 'http://127.0.0.1:18917/items';
    Refused('not one of the allowed servers');
    port.Allowed := TRawUtf8DynArray.Create('127.0.0.1:18918', '*.example.org');
    Refused('not one of the allowed servers');
    port.Allowed := TRawUtf8DynArray.Create('127.0.0.1:18917');
    http.Call(call, reply);
    CheckEqual(reply.Status, 200, 'selected');
    port.Reach := hrPublic;
    http.Call(call, reply);
    CheckEqual(reply.Status, 200, 'a selected server is always allowed');
    // both at once, as a program does while its runs call servers
    port.Limit(hrSelection, TRawUtf8DynArray.Create('*.example.org'));
    Refused('not one of the allowed servers');
    port.Limit(hrPublic, TRawUtf8DynArray.Create('127.0.0.1:18917'));
    http.Call(call, reply);
    CheckEqual(reply.Status, 200, 'limited again');
    port.Allowed := nil;
    port.Reach := hrLocal;
    call.Url := 'http://8.8.8.8/';
    Refused('is not a local address');
    port.Reach := hrLocal;
    call.Method := 'POST';
    call.Url := 'http://127.0.0.1:18917/items?x=1';
    call.Headers := 'X-Trace: abc'#10'Content-Type: text/plain';
    call.Body := 'hello';
    http.Call(call, reply);
    CheckEqual(reply.Status, 200);
    v := _JsonFast(reply.Body);
    d := _Safe(v);
    CheckEqual(d^.U['method'], 'POST');
    CheckEqual(d^.U['url'], '/items?x=1');
    CheckEqual(d^.U['body'], 'hello');
    CheckEqual(d^.U['trace'], 'abc');
    Check(PosEx('application/json', reply.Headers) > 0, reply.Headers);
    // a cookie is not for a journal
    Check(PosEx('X-Kept', reply.Headers) > 0, reply.Headers);
    Check(PosEx('sid=1', reply.Headers) = 0, reply.Headers);
    // an answer which is too large is not kept
    port.MaxBody := 10;
    Refused('too large');
    port.MaxBody := 8 shl 20;
    call.Method := 'GET';
    call.Url := 'http://127.0.0.1:18917/missing';
    call.Headers := '';
    call.Body := '';
    http.Call(call, reply);
    CheckEqual(reply.Status, 404);
  finally
    server.Free;
  end;
  // nobody listens there
  port.Reach := hrAll;
  call.Url := 'http://127.0.0.1:18919/path?token=abc';
  try
    http.Call(call, reply);
    Check(false, 'refused');
  except
    on E: Exception do
    begin
      Check(not E.InheritsFrom(EGraph));
      // what is after the question mark may be a key
      Check(PosEx('abc', StringToUtf8(E.Message)) = 0, StringToUtf8(E.Message));
      Check(PosEx('18919/path', StringToUtf8(E.Message)) > 0);
    end;
  end;
end;

procedure TTestGraph.AgentEvents;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  echo: TEchoNode;
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input: variant;
  one, two: Int64;

  function Starts(aRun: Int64): integer;
  var
    events: variant;
    e: PDocVariantData;
    i: PtrInt;
  begin
    result := 0;
    events := svc.Events(aRun, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      if (e^.U['kind'] = 'agent') and
         (e^.U['what'] = 'start') then
      begin
        CheckEqual(e^.U['id'], 'writer');
        inc(result);
      end;
    end;
  end;

  function StartsOf(aRun: Int64; const aId: RawUtf8): integer;
  var
    events: variant;
    e: PDocVariantData;
    i: PtrInt;
  begin
    result := 0;
    events := svc.Events(aRun, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      if (e^.U['kind'] = 'agent') and
         (e^.U['what'] = 'start') and
         (e^.U['id'] = aId) then
        inc(result);
    end;
  end;
begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  echo := TEchoNode.Create;
  registry.Register(echo);
  impl := TGraphService.Create(fDb, registry);
  svc := impl;
  runner.OnEvent := impl.AgentEvent;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('slow', 'test.echo', '{"text":"x"}');
    g.AddNode('writer', 'agent', '{"model":"m","prompt":"Write."}');
    g.AddLink('t', 'out', 'slow', 'in');
    g.AddLink('t', 'out', 'writer', 'in');
    svc.Save('two', g.ToVariant);
    script.Say('one');
    script.Say('two');
    // two runs of the same graph, at the same time
    echo.DelayMs := 600;
    one := svc.Start('two', input, 0);
    SleepHiRes(200);
    two := svc.Start('two', input, 0);
    Check(impl.WaitFor(one, 10000));
    Check(impl.WaitFor(two, 10000));
    CheckEqual(_Safe(svc.Run(one))^.U['state'], 'completed');
    CheckEqual(_Safe(svc.Run(two))^.U['state'], 'completed');
    CheckEqual(Starts(one), 1, 'only its own agent');
    CheckEqual(Starts(two), 1, 'only its own agent');
    // the agent of a graph which is called is followed from the run
    registry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, registry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('writer', 'agent', '{"model":"m","prompt":"Write."}');
    g.AddLink('t', 'out', 'writer', 'in');
    svc.Save('inner', g.ToVariant);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"all\":[1,2]}"}');
    g.AddNode('call', 'graph.run', '{"graph":"inner"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"inner","mode":"for each item","input":"[1,2]"}');
    g.AddLink('t', 'out', 'call', 'in');
    g.AddLink('call', 'out', 'each', 'in');
    svc.Save('outer', g.ToVariant);
    script.Say('three');
    script.Say('four');
    script.Say('five');
    echo.DelayMs := 0;
    one := svc.Start('outer', input, 0);
    Check(impl.WaitFor(one, 10000));
    CheckEqual(_Safe(svc.Run(one))^.U['state'], 'completed');
    CheckEqual(StartsOf(one, 'call/writer'), 1, 'called once');
    CheckEqual(StartsOf(one, 'each#0/writer') + StartsOf(one, 'each#1/writer'), 2,
      'called for each item');
    CheckEqual(StartsOf(one, 'writer'), 0, 'none of its own');
    // closing while two runs are executed
    echo.DelayMs := 300;
    echo.Patient := true;
    svc.Start('two', input, 0);
    svc.Start('two', input, 0);
    SleepHiRes(50);
  finally
    runner.OnEvent := nil;
    svc := nil;
    g.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Agents;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  s: TOrmAgentSession;
  input: variant;
begin
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  runner.Prices.Add('*', 1, 10);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  RegisterBaseNodes(registry, nil, stage);
  Check(registry.Find('agent') <> nil);
  Check(registry.Find('http.request') = nil, 'no port, no kind');
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'agents');
  try
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"topic\":\"rain\"}"}');
    g.AddNode('writer', 'agent', '{"model":"m","system":"You write.",' +
      '"prompt":"Write about {{in.topic}}."}');
    g.AddNode('editor', 'agent', '{"model":"m",' +
      '"prompt":"Shorten: {{in.answer}}"}');
    g.AddLink('t', 'out', 'writer', 'in');
    g.AddLink('writer', 'out', 'editor', 'in');
    g.AddLink('writer', 'out', 'editor', 'files');
    script.Call('write_file', '{"path":"draft.txt","content":"It rains."}');
    script.Say('A long text about rain');
    script.Call('read_file', '{"path":"draft.txt"}');
    script.Say('Rain');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r));
    CheckEqual(script.Count, 4);
    CheckEqual(script.LastContent(0), 'Write about rain.');
    CheckEqual(script.LastContent(2), 'Shorten: A long text about rain');
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'A long text about rain');
    CheckEqual(_Safe(r[2].Output)^.U['answer'], 'Rain');
    Check(_Safe(r[1].Output)^.U['tree'] <> '', 'files are stored');
    CheckEqual(_Safe(r[2].Output)^.U['tree'], _Safe(r[1].Output)^.U['tree'],
      'the editor read the files of the writer, and changed nothing');
    Check(r[1].Usd > 0, 'cost');
    Check(r[1].Priced);
    CheckSame(f.SpentUsd, r[1].Usd + r[2].Usd);
    s := fDb.Sessions.Load(_Safe(r[2].Output)^.I['session']);
    try
      Check(s <> nil);
      CheckEqual(s.Agent, 'editor', 'the node identifier');
    finally
      s.Free;
    end;
    r := graphs.Execute(g, f, input);
    CheckEqual(script.Count, 4, 'resumed');
    Check(r[2].Resumed);
    // an agent without model fails
    g.Nodes[2].Params := _JsonFast('{"prompt":"x"}');
    r := graphs.Execute(g, f, input);
    Check(r[2].State = gnFailed);
    Check(PosEx('has no model', r[2].Error) > 0);
  finally
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Storage;
var
  json: RawUtf8;
  run: TOrmGraphRun;
  runs: TOrmGraphRunObjArray;
  id: TID;
begin
  fDb := THarnessDatabase.Create('');
  try
    Check(not fDb.Graphs.LoadGraph('one', json));
    fDb.Graphs.SaveGraph('one', '{"nodes":[]}');
    fDb.Graphs.SaveGraph('two', '{}');
    fDb.Graphs.SaveGraph('one', '{"nodes":[1]}');
    Check(fDb.Graphs.LoadGraph('one', json));
    CheckEqual(json, '{"nodes":[1]}');
    CheckEqual(RawUtf8ArrayToCsv(fDb.Graphs.GraphNames), 'one,two');
    Check(fDb.Graphs.DeleteGraph('two'));
    Check(not fDb.Graphs.DeleteGraph('two'));
    CheckEqual(RawUtf8ArrayToCsv(fDb.Graphs.GraphNames), 'one');
    run := TOrmGraphRun.Create;
    try
      run.Graph := 'one';
      run.State := grRunning;
      run.Input := _JsonFast('{"a":1}');
      fDb.Graphs.SaveRun(run);
      id := run.IDValue;
      Check(id <> 0);
      run.ClearProperties;
      run.Graph := 'other';
      run.State := grCompleted;
      fDb.Graphs.SaveRun(run);
    finally
      run.Free;
    end;
    fDb.Graphs.CloseRuns;
    run := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(id, run));
      Check(run.State = grStopped, 'left running by a previous process');
      CheckEqual(run.Error, 'interrupted');
      CheckEqual(_Safe(run.Input)^.I['a'], 1);
      Check(not fDb.Graphs.LoadRun(999, run));
    finally
      run.Free;
    end;
    runs := fDb.Graphs.Runs('', 10);
    CheckEqual(length(runs), 2);
    CheckEqual(runs[0].Graph, 'other', 'most recent first');
    ObjArrayClear(runs);
    runs := fDb.Graphs.Runs('one', 10);
    CheckEqual(length(runs), 1);
    ObjArrayClear(runs);
  finally
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Triggers;
var
  impl: TGraphService;
  svc: IGraphService;
  triggers, second: TGraphTriggers;
  g: TGraphDef;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  list, run: variant;
  t0: TDateTime;
  id: Int64;
  digest: TSha256Digest;

  function Node(const aId: RawUtf8): PDocVariantData;
  var
    nodes: PDocVariantData;
    i: PtrInt;
  begin
    nodes := _Safe(_Safe(run)^.Value['nodes']);
    for i := 0 to nodes^.Count - 1 do
    begin
      result := _Safe(nodes^.Values[i]);
      if result^.U['id'] = aId then
        exit;
    end;
    result := @DocVariantDataFake;
  end;

begin
  // when a schedule is due
  t0 := EncodeDate(2026, 3, 2) + EncodeTime(7, 0, 0, 0);
  Check(not ScheduleDue(_JsonFast('{"every":10}'), t0, t0 + 9 / 1440));
  Check(ScheduleDue(_JsonFast('{"every":10}'), t0, t0 + 10 / 1440));
  Check(ScheduleDue(_JsonFast('{"every":"2","unit":"hours"}'), t0, t0 + 2 / 24));
  Check(not ScheduleDue(_JsonFast('{"every":"2","unit":"hours"}'), t0,
    t0 + 1.9 / 24));
  Check(ScheduleDue(_JsonFast('{}'), t0, t0 + 15 / 1440), '15 minutes');
  Check(not ScheduleDue(_JsonFast('{"every":0}'), t0, t0 + 1));
  Check(not ScheduleDue(_JsonFast('{"at":"08:30"}'), t0, t0 + 89 / 1440));
  Check(ScheduleDue(_JsonFast('{"at":"08:30"}'), t0, t0 + 90 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"08:30"}'), t0 + 90 / 1440,
    t0 + 120 / 1440), 'once a day');
  Check(ScheduleDue(_JsonFast('{"at":"08:30"}'), t0 + 90 / 1440,
    t0 + 1 + 91 / 1440), 'the next day');
  Check(not ScheduleDue(_JsonFast('{"at":"25:00"}'), t0, t0 + 2));
  // only some days: the second of March 2026 is a Monday
  Check(ScheduleDue(_JsonFast('{"at":"08:30","days":"mon, wed"}'), t0,
    t0 + 90 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"08:30","days":"tue"}'), t0,
    t0 + 90 / 1440));
  Check(ScheduleDue(_JsonFast('{"at":"08:30","days":"tue"}'), t0,
    t0 + 1 + 90 / 1440), 'on Tuesday');
  Check(ScheduleDue(_JsonFast('{"at":"08:30","days":"Weekdays"}'), t0,
    t0 + 90 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"08:30","days":"weekends"}'), t0,
    t0 + 90 / 1440));
  Check(ScheduleDue(_JsonFast('{"at":"08:30","days":"weekends"}'), t0 + 4,
    t0 + 5 + 90 / 1440), 'on Saturday');
  // the time of another place: 08:30 here is 07:30 UTC, and 13:00 there
  Check(ScheduleDue(_JsonFast('{"at":"13:00","utcOffset":"5.5"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440));
  Check(ScheduleDue(_JsonFast('{"at":"13:00","utcOffset":"+5.5"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"08:30","utcOffset":"5.5"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440), 'not the time of this computer');
  Check(not ScheduleDue(_JsonFast('{"at":"13:00","utcOffset":"5.5"}'),
    t0 + 90 / 1440, t0 + 95 / 1440, t0 + 35 / 1440), 'once');
  Check(ScheduleDue(_JsonFast('{"at":"02:30","utcOffset":"-5"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440));
  // there it is still Sunday when it is Monday here
  Check(ScheduleDue(_JsonFast('{"at":"21:30","utcOffset":"-10","days":"sun"}'),
    t0, t0 + 90 / 1440, t0 + 30 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"21:30","utcOffset":"-10","days":"mon"}'),
    t0, t0 + 90 / 1440, t0 + 30 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"13:00","utcOffset":"east"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440));
  Check(not ScheduleDue(_JsonFast('{"at":"13:00","utcOffset":"20"}'), t0,
    t0 + 90 / 1440, t0 + 30 / 1440));
  CheckEqual(WebhookPath(_JsonFast('{"path":"/orders/new/"}')), 'orders/new');
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  triggers := TGraphTriggers.Create(svc, fDb.Graphs, TFakeSecrets.Create);
  g := TGraphDef.Create;
  try
    g.AddNode('clock', 'trigger.schedule', '{"every":10}');
    g.AddNode('hand', 'trigger.manual');
    g.AddNode('hook', 'trigger.webhook', '{"path":"orders","secret":"TOKEN_X"}');
    g.AddNode('tick', 'test.echo', '{"text":"tick {{in.firedAt}}"}');
    g.AddNode('byhand', 'test.echo', '{"text":"by hand"}');
    g.AddNode('order', 'test.echo', '{"text":"order {{in.body.id}} {{in.query}}"}');
    g.AddLink('clock', 'out', 'tick', 'in');
    g.AddLink('hand', 'out', 'byhand', 'in');
    g.AddLink('hook', 'out', 'order', 'in');
    svc.Save('timed', g.ToVariant);
    list := svc.List;
    CheckEqual(_Safe(list)^.Count, 1);
    Check(not _Safe(_Safe(list)^.Values[0])^.B['active']);
    CheckEqual(VariantSaveJson(_Safe(_Safe(list)^.Values[0])^.Value['triggers']),
      '["trigger.schedule","trigger.manual","trigger.webhook"]');
    // a graph which is not active is not started
    CheckEqual(triggers.Tick(t0), 0);
    CheckEqual(triggers.Tick(t0 + 1), 0);
    svc.Activate('timed', true);
    Check(_Safe(_Safe(svc.List)^.Values[0])^.B['active']);
    svc.Save('timed', g.ToVariant);
    Check(_Safe(_Safe(svc.List)^.Values[0])^.B['active'], 'kept when saved');
    try
      svc.Activate('nothing', true);
      Check(false, 'unknown');
    except
      on EGraph do
        ;
    end;
    // counted from when it is first seen
    CheckEqual(triggers.Tick(t0 + 2), 0);
    CheckEqual(triggers.Tick(t0 + 2 + 9 / 1440), 0);
    CheckEqual(triggers.Tick(t0 + 2 + 10 / 1440), 1);
    CheckEqual(triggers.Tick(t0 + 2 + 11 / 1440), 0);
    CheckEqual(triggers.Fired, 1);
    Check(impl.WaitFor(1, 10000));
    run := svc.Run(1);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    // only what follows the trigger which fired is executed
    Check(PosEx('tick 2026-03-04T07:10', _Safe(Node('tick')^.Value['output'])^.
      U['text']) = 1, _Safe(Node('tick')^.Value['output'])^.U['text']);
    CheckEqual(Node('byhand')^.U['state'], 'skipped');
    CheckEqual(Node('order')^.U['state'], 'skipped');
    CheckEqual(triggers.Tick(t0 + 2 + 20 / 1440), 1);
    Check(impl.WaitFor(2, 10000));
    // started by hand: every trigger gives what it has
    id := svc.Start('timed', _JsonFast('{"firedAt":"now","query":"q"}'), 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(Node('byhand')^.U['state'], 'completed');
    CheckEqual(_Safe(Node('tick')^.Value['output'])^.U['text'], 'tick now');
    // a webhook, on this machine only
    triggers.StartWebhooks(18918);
    port := THttpPort.Create(5000);
    http := port;
    port.Reach := hrAll;
    call.Method := 'POST';
    call.Url := 'http://127.0.0.1:18918/hook/timed/orders?source=shop';
    call.Body := '{"id":7}';
    call.Headers := 'X-Webhook-Secret: s3cr3t';
    http.Call(call, reply);
    CheckEqual(reply.Status, 202);
    id := _Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'];
    Check(id > 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(Node('order')^.Value['output'])^.U['text'],
      'order 7 source=shop');
    CheckEqual(Node('tick')^.U['state'], 'skipped');
    // a sender which signs what it sends, as GitHub does
    g.Nodes[2].Params := _JsonFast(
      '{"path":"orders","secret":"TOKEN_X","check":"signature"}');
    svc.Save('signed', g.ToVariant);
    svc.Activate('signed', true);
    call.Url := 'http://127.0.0.1:18918/hook/signed/orders';
    call.Headers := 'X-Webhook-Secret: s3cr3t';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'the secret itself is not a signature');
    HmacSha256('s3cr3t', call.Body, digest);
    call.Headers := 'X-Hub-Signature-256: sha256=' + Sha256DigestToString(digest);
    call.Body := '{"id":8}';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'another body than the one which was signed');
    call.Body := '{"id":7}';
    http.Call(call, reply);
    CheckEqual(reply.Status, 202, 'signed');
    Check(impl.WaitFor(_Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'], 10000));
    svc.Activate('signed', false);
    call.Url := 'http://127.0.0.1:18918/hook/timed/orders?source=shop';
    // the same request sent again starts nothing
    call.Headers := 'X-Webhook-Secret: s3cr3t'#13#10'Idempotency-Key: k1';
    http.Call(call, reply);
    CheckEqual(reply.Status, 202);
    id := _Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'];
    http.Call(call, reply);
    CheckEqual(reply.Status, 200);
    CheckEqual(_Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'], id);
    Check(_Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.B['duplicate']);
    Check(impl.WaitFor(id, 10000));
    // only POST, and never from the page of a browser
    call.Headers := 'X-Webhook-Secret: s3cr3t';
    call.Method := 'GET';
    http.Call(call, reply);
    CheckEqual(reply.Status, 405);
    call.Method := 'DELETE';
    http.Call(call, reply);
    CheckEqual(reply.Status, 405);
    call.Method := 'POST';
    call.Headers := 'X-Webhook-Secret: s3cr3t'#13#10'Origin: https://evil.example';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'a page of a browser');
    // a name may be encoded in the address
    call.Headers := 'X-Webhook-Secret: s3cr3t';
    call.Url := 'http://127.0.0.1:18918/hook/tim%65d/orders';
    http.Call(call, reply);
    CheckEqual(reply.Status, 202, 'encoded');
    Check(impl.WaitFor(_Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'], 10000));
    // a secret which is void opens nothing
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('hook', 'trigger.webhook', '{"path":"x","secret":"VOID"}');
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('hook', 'out', 'e', 'in');
    svc.Save('void', g.ToVariant);
    svc.Activate('void', true);
    call.Headers := '';
    call.Url := 'http://127.0.0.1:18918/hook/void/x';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'a void secret');
    call.Headers := 'X-Webhook-Secret: ';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'a void secret');
    // without a secret: on this machine only
    g.Nodes[0].Params := _JsonFast('{"path":"x"}');
    svc.Save('free', g.ToVariant);
    svc.Activate('free', true);
    call.Headers := '';
    call.Url := 'http://127.0.0.1:18918/hook/free/x';
    triggers.NeedSecret := true;
    http.Call(call, reply);
    CheckEqual(reply.Status, 403, 'no secret, out of this machine');
    triggers.NeedSecret := false;
    // no more runs at once than what was said
    CheckEqual(length(svc.Active), 0);
    fEcho.DelayMs := 400;
    triggers.MaxActive := 1;
    http.Call(call, reply);
    CheckEqual(reply.Status, 202);
    id := _Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'];
    CheckEqual(length(svc.Active), 1);
    if length(svc.Active) = 1 then
      CheckEqual(svc.Active[0], id);
    http.Call(call, reply);
    CheckEqual(reply.Status, 429, 'too many runs');
    Check(impl.WaitFor(id, 10000));
    fEcho.DelayMs := 0;
    http.Call(call, reply);
    CheckEqual(reply.Status, 202);
    Check(impl.WaitFor(_Safe(_Json(reply.Body, JSON_FAST_FLOAT))^.I['run'], 10000));
    triggers.MaxActive := 50;
    svc.Activate('void', false);
    svc.Activate('free', false);
    svc.Remove('void');
    svc.Remove('free');
    // a port which is taken is said, and another one can then be used
    second := TGraphTriggers.Create(svc, fDb.Graphs, TFakeSecrets.Create);
    try
      try
        second.StartWebhooks(18918);
        Check(false, 'port taken');
      except
        on E: Exception do
          ;
      end;
      second.StartWebhooks(18917);
      call.Url := 'http://127.0.0.1:18917/hook/nothing/x';
      http.Call(call, reply);
      CheckEqual(reply.Status, 404, 'the other port answers');
    finally
      second.Free;
    end;
    call.Url := 'http://127.0.0.1:18918/hook/timed/orders?source=shop';
    // the wrong secret, the wrong path, the wrong graph
    call.Headers := 'X-Webhook-Secret: s3cr3T';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403);
    call.Headers := '';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403);
    call.Headers := 'X-Webhook-Secret: s3cr3t';
    call.Url := 'http://127.0.0.1:18918/hook/timed/other';
    http.Call(call, reply);
    CheckEqual(reply.Status, 404);
    call.Url := 'http://127.0.0.1:18918/hook/nothing/orders';
    http.Call(call, reply);
    CheckEqual(reply.Status, 404);
    call.Url := 'http://127.0.0.1:18918/elsewhere';
    http.Call(call, reply);
    CheckEqual(reply.Status, 404);
    // too large
    call.Url := 'http://127.0.0.1:18918/hook/timed/orders';
    triggers.MaxBody := 4;
    http.Call(call, reply);
    CheckEqual(reply.Status, 413);
    triggers.MaxBody := 1 shl 20;
    // not active any more
    svc.Activate('timed', false);
    http.Call(call, reply);
    CheckEqual(reply.Status, 404);
    CheckEqual(triggers.Tick(t0 + 3), 0);
    // old runs are forgotten, with their journal
    CheckEqual(_Safe(svc.Runs('timed', 100))^.Count, 6);
    // with the runs of the graphs which were removed
    CheckEqual(svc.Prune(1), 6);
    CheckEqual(_Safe(svc.Runs('timed', 100))^.Count, 1);
    Check(VarIsNull(svc.Run(1)));
    CheckEqual(svc.Prune(1), 0);
  finally
    g.Free;
    triggers.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraph.Humans;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  run, events, input: variant;
  id, other: Int64;
  i: PtrInt;
  queued: boolean;

  function Node(const aId: RawUtf8): PDocVariantData;
  var
    nodes: PDocVariantData;
    n: PtrInt;
  begin
    nodes := _Safe(_Safe(run)^.Value['nodes']);
    for n := 0 to nodes^.Count - 1 do
    begin
      result := _Safe(nodes^.Values[n]);
      if result^.U['id'] = aId then
        exit;
    end;
    result := @DocVariantDataFake;
  end;

  function Asked(aRun: Int64): boolean;
  var
    n: integer;
  begin
    for n := 1 to 100 do
    begin
      run := svc.Run(aRun);
      result := _Safe(_Safe(run)^.Value['approvals'])^.Count = 1;
      if result then
        exit;
      SleepHiRes(50);
    end;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // a run waits for an answer
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"to\":\"Ada\"}"}');
    g.AddNode('ask', 'approval', '{"message":"Send to {{in.to}}?"}');
    g.AddNode('yes', 'test.echo', '{"text":"sent to {{in.value.to}}"}');
    g.AddNode('no', 'test.echo', '{"text":"kept: {{in.note}}"}');
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    g.AddLink('ask', 'rejected', 'no', 'in');
    svc.Save('ask', g.ToVariant);
    id := svc.Start('ask', input, 0);
    Check(Asked(id));
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['approvals'])^.Values[0])^.
      U['message'], 'Send to Ada?');
    CheckEqual(_Safe(run)^.U['state'], 'running');
    try
      svc.Decide(id, 't', true, '');
      Check(false, 'asked nothing');
    except
      on EGraph do
        ;
    end;
    svc.Decide(id, 'ask', false, 'not now');
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(Node('no')^.Value['output'])^.U['text'], 'kept: not now');
    CheckEqual(Node('yes')^.U['state'], 'skipped');
    CheckEqual(_Safe(_Safe(run)^.Value['approvals'])^.Count, 0);
    // an answer is kept: the same run does not ask again
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
    // another run, another answer
    other := svc.Start('ask', input, 0);
    Check(Asked(other));
    svc.Decide(other, 'ask', true, '');
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(Node('yes')^.Value['output'])^.U['text'], 'sent to Ada');
    // a run which waits can be stopped
    g.Nodes[0].Params := _JsonFast('{"payload":"{\"to\":\"Bob\"}"}');
    svc.Save('ask', g.ToVariant);
    other := svc.Start('ask', input, 0);
    Check(Asked(other));
    svc.Stop(other);
    Check(impl.WaitFor(other, 10000));
    CheckEqual(_Safe(svc.Run(other))^.U['state'], 'stopped');
    // an answer which does not come
    g.Nodes[1].Params := _JsonFast('{"message":"?","timeout":1}');
    svc.Save('ask', g.ToVariant);
    other := svc.Start('ask', input, 0);
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('No answer in 1 seconds', Node('ask')^.U['error']) > 0);
    // one run at a time: the other one waits for its turn
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    svc.Save('slow', g.ToVariant);
    impl.MaxRuns := 1;
    fEcho.DelayMs := 300;
    id := svc.Start('slow', input, 0);
    other := svc.Start('slow', input, 0);
    Check(impl.WaitFor(id, 10000));
    Check(impl.WaitFor(other, 10000));
    fEcho.DelayMs := 0;
    impl.MaxRuns := 0;
    queued := false;
    // whichever of both took the place first
    events := svc.Events(other, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
      if _Safe(_Safe(events)^.Values[i])^.U['state'] = 'queued' then
        queued := true;
    events := svc.Events(id, 0);
    for i := 0 to _Safe(events)^.Count - 1 do
      if _Safe(_Safe(events)^.Values[i])^.U['state'] = 'queued' then
        queued := true;
    Check(queued);
    CheckEqual(_Safe(svc.Run(other))^.U['state'], 'completed');
    // a failure starts the graph which handles it, once
    g.Nodes[1].Params := _JsonFast('{"text":"{{in.failed.graph}}: {{in.failed.error}}"}');
    g.Settings := _JsonFast('{"onFailure":"handler"}');
    svc.Save('handler', g.ToVariant);
    g.Nodes[1].Params := _JsonFast('{"text":"boom"}');
    svc.Save('bad', g.ToVariant);
    CheckEqual(_Safe(_Safe(svc.Load('bad'))^.Value['settings'])^.U['onFailure'],
      'handler');
    fEcho.FailText := 'boom';
    id := svc.Start('bad', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    for i := 1 to 100 do
      if _Safe(svc.Runs('handler', 10))^.Count = 0 then
        SleepHiRes(50);
    CheckEqual(_Safe(svc.Runs('handler', 10))^.Count, 1);
    other := _Safe(_Safe(svc.Runs('handler', 10))^.Values[0])^.I['id'];
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(Node('e')^.Value['output'])^.U['text'],
      'bad: e: boom is not accepted');
    fEcho.FailText := '';
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraph.Remote;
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

procedure TTestGraph.Daemon;
var
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  client: TGraphClient;
  svc: IGraphService;
  secrets: ISecretStore;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  g: TGraphDef;
  run, catalog: variant;
  kinds: RawUtf8;
  id: Int64;
  i: integer;
  name: TFileName;
begin
  secrets := TFakeSecrets.Create;
  d := nil;
  client := nil;
  config := TGraphDaemonConfig.Create;
  g := TGraphDef.Create;
  try
    // a configuration file, with what it does not say
    name := Executable.ProgramFilePath + 'graphd.test.json';
    FileFromString('{"Database":"","Port":18922,"User":"me",' +
      '"PasswordEnv":"EDITOR_PW","WebhookPort":18923,"MaxRuns":2,' +
      '"SecretsKeyEnv":"EDITOR_PW",' +
      '"Reach":"selection","Allowed":["127.0.0.1:18923"]}', name);
    LoadDaemonConfig(config, name);
    DeleteFile(name);
    CheckEqual(config.Listen, '127.0.0.1');
    CheckEqual(config.WebhookListen, '127.0.0.1');
    CheckEqual(config.Port, 18922);
    CheckEqual(length(config.Allowed), 1);
    // editors without a password are refused before anything starts
    config.PasswordEnv := 'NOT_SET_ANYWHERE';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets).Free;
      Check(false, 'no password');
    except
      on EGraphDaemon do
        ;
    end;
    config.PasswordEnv := 'EDITOR_PW';
    // a folder of models gives agents, with no other provider
    config.Models := 'graphd.nomodels';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets).Free;
      Check(false, 'no such folder');
    except
      on EGraphDaemon do
        ;
    end;
    name := Executable.ProgramFilePath + 'graphd.models';
    ForceDirectories(name);
    FileFromString('x', name + PathDelim + 'tiny.gguf');
    config.Models := 'graphd.models';
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
    try
      Check(PosEx('"id":"agent"', VariantSaveJson(d.Service.Catalog)) > 0);
      CheckEqual(VariantSaveJson(d.Service.FieldChoices('agent', 'localModel',
        _JsonFast('{}'))), '[{"value":"tiny.gguf","text":"tiny.gguf"}]');
    finally
      FreeAndNil(d);
      DirectoryDelete(name, FILES_ALL, false);
    end;
    config.Models := '';
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
    // no model, no folder, no mail server: their kinds are not there
    catalog := d.Service.Catalog;
    kinds := ' ';
    for i := 0 to _Safe(catalog)^.Count - 1 do
      kinds := kinds + _Safe(_Safe(catalog)^.Values[i])^.U['id'] + ' ';
    Check(PosEx(' http.request ', kinds) > 0);
    Check(PosEx(' graph.run ', kinds) > 0);
    Check(PosEx(' approval ', kinds) > 0);
    // with no provider of its own, each agent names its provider and its key
    Check(PosEx(' agent ', kinds) > 0);
    Check(PosEx(' file.write ', kinds) = 0);
    if GetEnvironmentVariable(SMTP_ENV_HOST) = '' then
      Check(PosEx(' email.send ', kinds) = 0);
    Check(PosEx('http.request, ', d.Describe) > 0, d.Describe);
    CheckEqual(d.Recovered, 0);
    // an editor draws a graph which calls its own webhook
    client := TGraphClient.Create('127.0.0.1', 18922, 'me',
      'a long enough password');
    svc := client.Service;
    // a credential is stored and listed from far away, never given back
    svc.SetCredential('far', '{"kind":"bearer","token":"tok-far-1"}', 'example.org');
    CheckEqual(VariantSaveJson(svc.Credentials),
      '[{"name":"far","hosts":"example.org","kind":"bearer"}]');
    Check(svc.RemoveCredential('far'));
    CheckEqual(_Safe(svc.Credentials)^.Count, 0);
    g.AddNode('hook', 'trigger.webhook', '{"path":"in","secret":"TOKEN_X"}');
    g.AddNode('e', 'compose', '{"value":"{\"got\":\"{{in.body.n}}\"}"}');
    g.AddLink('hook', 'out', 'e', 'in');
    svc.Save('target', g.ToVariant);
    svc.Activate('target', true);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request',
      '{"method":"POST","url":"http://127.0.0.1:18923/hook/target/in",' +
      '"auth":"header","authHeader":"X-Webhook-Secret","secret":"TOKEN_X",' +
      '"body":"{\"n\":7}"}');
    g.AddLink('t', 'out', 'call', 'in');
    CheckEqual(RawUtf8ArrayToCsv(svc.Validate(g.ToVariant)), '');
    svc.Save('caller', g.ToVariant);
    id := svc.Start('caller', run, 0);
    for i := 1 to 200 do
    begin
      run := svc.Run(id);
      if _Safe(run)^.U['state'] <> 'running' then
        break;
      SleepHiRes(25);
    end;
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    // the webhook started the other graph, with what was sent
    id := 0;
    for i := 1 to 200 do
    begin
      run := svc.Runs('target', 10);
      if _Safe(run)^.Count = 1 then
      begin
        id := _Safe(_Safe(run)^.Values[0])^.I['id'];
        run := svc.Run(id);
        if _Safe(run)^.U['state'] <> 'running' then
          break;
      end;
      SleepHiRes(25);
    end;
    Check(id <> 0);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    Check(PosEx('"got":7', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    // the secret is nowhere in what an editor can read
    Check(PosEx('s3cr3t', VariantSaveJson(svc.Run(id))) = 0);
    Check(PosEx('s3cr3t', VariantSaveJson(svc.Events(id, 0))) = 0);
    // a server which is not allowed is not called
    port := THttpPort.Create(5000);
    http := port;
    port.Reach := hrAll;
    call.Method := 'POST';
    call.Url := 'http://127.0.0.1:18923/hook/target/in';
    call.Headers := 'X-Webhook-Secret: wrong';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403);
    d.Idle;
  finally
    svc := nil;
    client.Free;
    d.Free;
    g.Free;
    config.Free;
  end;
end;

procedure TTestGraph.Vault;
var
  env: ISecretStore;
  vault, other: TStoredSecrets;
  keep, keepOther: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  value: SpiUtf8;
  one, two: RawByteString;
  run, input: variant;
  id: Int64;
begin
  env := TFakeSecrets.Create;
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    Check(IsSecretName('GMAIL_TOKEN-2.a'));
    Check(not IsSecretName(''));
    Check(not IsSecretName('a b'));
    Check(not IsSecretName(SECRETS_SALT));
    // a short key is refused
    try
      TStoredSecrets.Create(fDb.Graphs, 'short', env).Free;
      Check(false, 'short key');
    except
      on EGraph do
        ;
    end;
    // without a vault nothing is stored
    CheckEqual(length(svc.SecretNames), 0);
    try
      svc.SetSecret('API', 'v');
      Check(false, 'no vault');
    except
      on EGraph do
        ;
    end;
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', env);
    keep := vault;
    impl.UseVault(vault);
    Check(vault.Writable);
    // stored, listed by name, read by the nodes only
    svc.SetSecret('API', 'k-12345');
    svc.SetSecret('OTHER', 'k-12345');
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API,OTHER');
    Check(vault.Get('API', value));
    CheckEqual(value, 'k-12345');
    // what is not stored is asked to the environment
    Check(vault.Get('TOKEN_X', value));
    CheckEqual(value, 's3cr3t');
    Check(not vault.Get('NOTHING', value));
    // the database has no value, and the same value is not stored twice alike
    Check(fDb.Graphs.LoadSecret('API', one));
    Check(fDb.Graphs.LoadSecret('OTHER', two));
    Check(PosEx('k-12345', one) = 0);
    Check(one <> two);
    Check(length(one) > length('k-12345'));
    // a stored value does not work under another name
    fDb.Graphs.SaveSecret('OTHER', one);
    Check(not vault.Get('OTHER', value));
    CheckEqual(value, '');
    // nor with another key
    other := TStoredSecrets.Create(fDb.Graphs, 'another master key, as long', nil);
    keepOther := other;
    Check(not other.Get('API', value));
    CheckEqual(value, '');
    keepOther := nil;
    // refused names and values
    try
      svc.SetSecret('a b', 'v');
      Check(false, 'name');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecret('VOID', '');
      Check(false, 'void');
    except
      on EGraph do
        ;
    end;
    // replaced, then used by a node
    svc.SetSecret('API', 'k-67890');
    Check(vault.Get('API', value));
    CheckEqual(value, 'k-67890');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request',
      '{"url":"https://api.example.org/x","auth":"bearer","secret":"API"}');
    g.AddLink('t', 'out', 'call', 'in');
    svc.Save('call', g.ToVariant);
    id := svc.Start('call', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(length(http.Calls), 1);
    if length(http.Calls) = 1 then
      Check(PosEx('Authorization: Bearer k-67890', http.Calls[0].Headers) > 0,
        'the node has the value');
    Check(PosEx('k-67890', VariantSaveJson(run)) = 0);
    Check(PosEx('k-67890', VariantSaveJson(svc.Events(id, 0))) = 0);
    // a token is asked once from the refresh token, then used again
    svc.SetSecret('G_SECRET', 'client-s3cret');
    svc.SetSecret('G_REFRESH', 'refresh-t0ken');
    http.TokenStatus := 200;
    http.TokenBody := '{"access_token":"at-1","expires_in":3600}';
    g.Nodes[1].Params := _JsonFast('{"url":"https://api.example.org/mail",' +
      '"auth":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me.apps","clientSecret":"G_SECRET",' +
      '"refreshToken":"G_REFRESH","scope":"mail.send"}');
    svc.Save('oauth', g.ToVariant);
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(length(http.Calls), 3);
    if length(http.Calls) = 3 then
    begin
      CheckEqual(http.Calls[1].Url, 'https://auth.example.org/token');
      CheckEqual(http.Calls[1].Body, 'grant_type=refresh_token&refresh_token=' +
        'refresh-t0ken&client_id=me.apps&client_secret=client-s3cret&' +
        'scope=mail.send');
      Check(PosEx('Authorization: Bearer at-1', http.Calls[2].Headers) > 0);
    end;
    Check(PosEx('at-1', VariantSaveJson(run)) = 0);
    Check(PosEx('refresh-t0ken', VariantSaveJson(run)) = 0);
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(length(http.Calls), 4, 'the token is kept');
    // a token refused before its time is asked again, once
    http.TokenBody := '{"access_token":"at-2","expires_in":3600}';
    http.Refuse := 1;
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
    CheckEqual(length(http.Calls), 7);
    if length(http.Calls) = 7 then
      Check(PosEx('Authorization: Bearer at-2', http.Calls[6].Headers) > 0);
    // what the server of the tokens refuses is said, without the secrets
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","error_description":"expired",' +
      '"echo":"refresh-t0ken"}';
    http.Refuse := 1;
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('returned 400 invalid_grant: expired', VariantSaveJson(run)) > 0,
      VariantSaveJson(run));
    Check(PosEx('refresh-t0ken', VariantSaveJson(run)) = 0);
    svc.RemoveSecret('G_SECRET');
    svc.RemoveSecret('G_REFRESH');
    // removed
    Check(svc.RemoveSecret('API'));
    Check(not svc.RemoveSecret('API'));
    Check(not svc.RemoveSecret(SECRETS_SALT));
    Check(not vault.Get('API', value));
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'OTHER');
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.BoundSecrets;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  value: SpiUtf8;
  hosts, host, hport: RawUtf8;
  stored: RawByteString;
  input: variant;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('bound', g.ToVariant);
    id := svc.Start('bound', input, 0);
    Check(impl.WaitFor(id, 10000));
    res := svc.Run(id);
    result := VariantSaveJson(res);
    Check(PosEx('k-12345', result) = 0, 'no value in a run');
    Check(PosEx('k-12345', VariantSaveJson(svc.Events(id, 0))) = 0);
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed ' + result
    else
      result := 'completed';
  end;

  procedure Refused(const aParams: RawUtf8);
  var
    before: integer;
    said: RawUtf8;
  begin
    before := length(http.Calls);
    said := Call(aParams);
    Check(PosEx('may not be sent to', said) > 0, said);
    CheckEqual(length(http.Calls), before, aParams);
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"at-9","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // the server of an URL, as the one who calls it will see it
    Check(UrlServer('https://Api.Example.org/x?y', host, hport));
    CheckEqual(host, 'api.example.org');
    CheckEqual(hport, '443');
    Check(UrlServer('http://localhost:8080', host, hport));
    CheckEqual(host, 'localhost');
    CheckEqual(hport, '8080');
    Check(not UrlServer('https://api.example.org@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org#@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org?@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org\@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org:44x/', host, hport));
    Check(not UrlServer('ftp://api.example.org/', host, hport));
    Check(not UrlServer('https:///x', host, hport));
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetSecretFor('API', 'k-12345',
      ' Api.Example.org , *.trusted.test,local.test:8443');
    CheckEqual(svc.SecretHosts('API'),
      'api.example.org,*.trusted.test,local.test:8443');
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API');
    Check(vault.Get('API', value, @hosts));
    CheckEqual(value, 'k-12345');
    CheckEqual(hosts, 'api.example.org,*.trusted.test,local.test:8443');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request');
    g.AddLink('t', 'out', 'call', 'in');
    // sent to its servers
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"bearer",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(Call('{"url":"https://a.b.trusted.test/x","auth":"header",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(Call('{"url":"https://local.test:8443/x","auth":"basic",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(length(http.Calls), 3);
    // and to no other
    Refused('{"url":"https://evil.test/x","auth":"bearer","secret":"API"}');
    Refused('{"url":"https://trusted.test.evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://local.test/x","auth":"bearer","secret":"API"}');
    Refused('{"url":"https://api.example.org@evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://api.example.org#@evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://evil.test/x","auth":"header","authHeader":"X-K",' +
      '"secret":"API"}');
    // the token it gives is not sent elsewhere either
    Refused('{"url":"https://evil.test/mail","auth":"oauth2",' +
      '"tokenUrl":"https://api.example.org/token","clientId":"me",' +
      '"clientSecret":"API"}');
    Refused('{"url":"https://api.example.org/mail","auth":"oauth2",' +
      '"tokenUrl":"https://evil.test/token","clientId":"me",' +
      '"refreshToken":"API"}');
    CheckEqual(Call('{"url":"https://x.trusted.test/mail","auth":"oauth2",' +
      '"tokenUrl":"https://api.example.org/token","clientId":"me",' +
      '"clientSecret":"API"}'), 'completed');
    // its servers are not a secret, but they can not be changed in the database
    Check(fDb.Graphs.LoadSecret('API#hosts', stored));
    fDb.Graphs.SaveSecret('API#hosts', 'evil.test');
    Check(not vault.Get('API', value, @hosts));
    CheckEqual(value, '');
    fDb.Graphs.DeleteSecret('API#hosts');
    Check(not vault.Get('API', value));
    fDb.Graphs.SaveSecret('API#hosts', stored);
    Check(vault.Get('API', value));
    // refused servers
    try
      svc.SetSecretFor('BAD', 'v-12345', 'https://api.example.org');
      Check(false, 'an address');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', '*');
      Check(false, 'any');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', '*.');
      Check(false, 'any domain');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', 'a b');
      Check(false, 'a space');
    except
      on EGraph do
        ;
    end;
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API');
    // written again without servers, it may go anywhere as before
    svc.SetSecret('API', 'k-12345');
    CheckEqual(svc.SecretHosts('API'), '');
    Check(not fDb.Graphs.LoadSecret('API#hosts', stored));
    CheckEqual(Call('{"url":"https://evil.test/x","auth":"bearer",' +
      '"secret":"API"}'), 'completed');
    // removed with its servers
    svc.SetSecretFor('API', 'k-12345', 'api.example.org');
    Check(svc.RemoveSecret('API'));
    Check(not fDb.Graphs.LoadSecret('API#hosts', stored));
    CheckEqual(svc.SecretHosts('API'), '');
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Recovery;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  res, input: variant;
  ask, waited, busy, tix: Int64;
  before: integer;
  rec: TOrmGraphRun;
  steps: TOrmFlowStepObjArray;

  function Stored(aRun: Int64; const aNode: RawUtf8): RawUtf8;
  var
    rec: TOrmGraphRun;
  begin
    rec := TOrmGraphRun.Create;
    try
      result := '';
      if fDb.Graphs.LoadRun(aRun, rec) then
        result := _Safe(_Safe(rec.Nodes)^.Value[aNode])^.U['state'];
    finally
      rec.Free;
    end;
  end;

  function Reaches(aRun: Int64; const aNode, aState: RawUtf8): boolean;
  var
    n: integer;
  begin
    result := true;
    for n := 1 to 200 do
      if Stored(aRun, aNode) = aState then
        exit
      else
        SleepHiRes(10);
    result := false;
  end;

  function Asked(aRun: Int64): boolean;
  var
    n: integer;
  begin
    result := true;
    for n := 1 to 100 do
    begin
      res := svc.Run(aRun);
      if _Safe(_Safe(res)^.Value['approvals'])^.Count = 1 then
        exit;
      SleepHiRes(20);
    end;
    result := false;
  end;

  // what the database has when the process ends without a word
  procedure Crash(const aRuns: array of Int64);
  var
    recs: array of TOrmGraphRun;
    n: PtrInt;
  begin
    SetLength(recs, length(aRuns));
    for n := 0 to high(aRuns) do
    begin
      recs[n] := TOrmGraphRun.Create;
      Check(fDb.Graphs.LoadRun(aRuns[n], recs[n]));
      Check(recs[n].State = grRunning);
    end;
    svc := nil;
    for n := 0 to high(aRuns) do
    begin
      fDb.Graphs.SaveRun(recs[n]);
      recs[n].Free;
    end;
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
  end;

begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"to\":\"Ada\"}"}');
    g.AddNode('first', 'test.echo', '{"text":"for {{in.to}}"}');
    g.AddNode('ask', 'approval', '{"message":"Send?"}');
    g.AddNode('yes', 'test.echo', '{"text":"sent"}');
    g.AddLink('t', 'out', 'first', 'in');
    g.AddLink('first', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    svc.Save('ask', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"0.6"}');
    g.AddNode('after', 'test.echo', '{"text":"later"}');
    g.AddLink('t', 'out', 'w', 'in');
    g.AddLink('w', 'out', 'after', 'in');
    svc.Save('wait', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('slow', 'test.echo', '{"text":"working"}');
    g.AddLink('t', 'out', 'slow', 'in');
    svc.Save('busy', g.ToVariant);
    ask := svc.Start('ask', input, 0);
    Check(Asked(ask));
    waited := svc.Start('wait', input, 0);
    // a node which waits is stored at once, not with the next one
    Check(Reaches(waited, 'w', 'running'), 'the wait is stored');
    fEcho.DelayMs := 3000;
    busy := svc.Start('busy', input, 0);
    SleepHiRes(100);
    svc.Run(busy);
    CheckEqual(Stored(busy, 'slow'), 'running');
    before := fEcho.Count;
    Crash([ask, waited, busy]);
    fEcho.DelayMs := 0;
    // nothing is executed again before it is asked for
    CheckEqual(_Safe(svc.Run(ask))^.U['state'], 'stopped');
    CheckEqual(_Safe(svc.Run(ask))^.U['error'], 'interrupted');
    CheckEqual(length(svc.Active), 0);
    // the runs which only waited go on: the one which worked does not, since
    // what it did is not known
    CheckEqual(impl.Recover, 2);
    CheckEqual(impl.Recover, 0, 'once');
    CheckEqual(_Safe(svc.Run(busy))^.U['state'], 'stopped');
    CheckEqual(_Safe(svc.Run(busy))^.U['error'], 'interrupted');
    Check(Asked(ask), 'asks again');
    CheckEqual(_Safe(res)^.U['state'], 'running');
    CheckEqual(_Safe(res)^.I['execution'], 2);
    svc.Decide(ask, 'ask', true, 'ok');
    Check(impl.WaitFor(ask, 10000));
    res := svc.Run(ask);
    CheckEqual(_Safe(res)^.U['state'], 'completed', VariantSaveJson(res));
    Check(impl.WaitFor(waited, 10000));
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    // "first" was done before: only "yes" and "after" were executed
    CheckEqual(fEcho.Count, before + 2);
    // a wait which the process left goes on from where it was
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"2"}');
    g.AddLink('t', 'out', 'w', 'in');
    svc.Save('long', g.ToVariant);
    waited := svc.Start('long', input, 0);
    Check(Reaches(waited, 'w', 'running'));
    SleepHiRes(1200);
    Crash([waited]);
    // as the journal is when the process ends without a word
    rec := TOrmGraphRun.Create;
    try
      Check(fDb.Graphs.LoadRun(waited, rec));
      steps := fDb.Flows.Steps(rec.Flow);
      try
        for before := 0 to high(steps) do
          if steps[before].State <> fsCompleted then
          begin
            steps[before].State := fsInterrupted;
            steps[before].Error := '';
            fDb.Flows.Save(steps[before]);
          end;
      finally
        ObjArrayClear(steps);
      end;
    finally
      rec.Free;
    end;
    tix := GetTickCount64;
    CheckEqual(impl.Recover, 1);
    Check(impl.WaitFor(waited, 10000));
    tix := GetTickCount64 - tix;
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    Check(tix < 1500, 'what was waited is not waited again');
    Check(tix > 300, 'and the rest is');
    // started again by hand, it waits from its beginning
    waited := svc.Start('long', input, 0);
    Check(Reaches(waited, 'w', 'running'));
    svc.Stop(waited);
    Check(impl.WaitFor(waited, 10000));
    SleepHiRes(300);
    tix := GetTickCount64;
    svc.Start('', input, waited);
    Check(impl.WaitFor(waited, 10000));
    tix := GetTickCount64 - tix;
    CheckEqual(_Safe(svc.Run(waited))^.U['state'], 'completed');
    Check(tix >= 1900, 'a stopped wait is a new one');
    // a graph which was removed meanwhile leaves its run as it is
    ask := svc.Start('ask', input, 0);
    Check(Asked(ask));
    svc.Remove('ask');
    Crash([ask]);
    CheckEqual(impl.Recover, 0);
    CheckEqual(_Safe(svc.Run(ask))^.U['error'], 'interrupted');
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraph.ChildEvents;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  events, input: variant;
  id: Int64;

  // how many events say this of a node of a called graph
  function Said(const aParent, aGraph, aNode, aState: RawUtf8;
    aItem: integer = -2): integer;
  var
    list, e: PDocVariantData;
    n: PtrInt;
  begin
    result := 0;
    list := _Safe(events);
    for n := 0 to list^.Count - 1 do
    begin
      e := _Safe(list^.Values[n]);
      if e^.U['kind'] = 'child' then
        Check(e^.GetValueIndex('output') < 0, 'no value');
      if (e^.U['kind'] = 'child') and
         (e^.U['parent'] = aParent) and
         (e^.U['graph'] = aGraph) and
         (e^.U['id'] = aNode) and
         (e^.U['state'] = aState) and
         ((aItem = -2) or
          (e^.GetValueOrDefault('item', -1) = aItem)) then
        inc(result);
    end;
  end;

begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('say', 'test.echo', '{"text":"leaf {{in.n}}"}');
    g.AddLink('t', 'out', 'say', 'in');
    svc.Save('leaf', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('down', 'graph.run', '{"graph":"leaf","input":"{{in}}"}');
    g.AddNode('bad', 'test.echo', '{"text":"{{in.text}}"}');
    g.AddLink('t', 'out', 'down', 'in');
    g.AddLink('down', 'out', 'bad', 'in');
    svc.Save('middle', g.ToVariant);
    g.Free;
    g := TGraphDef.Create;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"list\":[{\"n\":1},{\"n\":2}]}"}');
    g.AddNode('once', 'graph.run', '{"graph":"middle","input":"{\"n\":7}"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"leaf","input":"{{$t.list}}","mode":"for each item"}');
    g.AddLink('t', 'out', 'once', 'in');
    g.AddLink('once', 'out', 'each', 'in');
    svc.Save('top', g.ToVariant);
    id := svc.Start('top', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed',
      VariantSaveJson(svc.Run(id)));
    events := svc.Events(id, 0);
    // the nodes of a called graph are told with the node which called it
    CheckEqual(Said('once', 'middle', 't', 'running'), 1);
    CheckEqual(Said('once', 'middle', 't', 'completed'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'running'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'completed'), 1);
    CheckEqual(Said('once', 'middle', 'bad', 'completed', -1), 1);
    // and those of the graph it calls with both
    CheckEqual(Said('once/down', 'leaf', 'say', 'running'), 1);
    CheckEqual(Said('once/down', 'leaf', 'say', 'completed'), 1);
    // each item says which one it is
    CheckEqual(Said('each', 'leaf', 'say', 'completed', 0), 1);
    CheckEqual(Said('each', 'leaf', 'say', 'completed', 1), 1);
    CheckEqual(Said('each', 'leaf', 'say', 'completed'), 2);
    // they are not nodes of the run, and carry no value
    Check(PosEx('"say"', VariantSaveJson(_Safe(svc.Run(id))^.Value['nodes'])) = 0);
    Check(PosEx('leaf 7', VariantSaveJson(events)) > 0, 'the caller has it');
    CheckEqual(Said('once', 'middle', 'nothing', 'completed'), 0);
    // a failure down there is seen where it happens
    fEcho.FailText := 'leaf 7';
    id := svc.Start('top', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    events := svc.Events(id, 0);
    CheckEqual(Said('once/down', 'leaf', 'say', 'failed'), 1);
    CheckEqual(Said('once', 'middle', 'down', 'failed'), 1);
    fEcho.FailText := '';
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraph.Credentials;
var
  vault, again: TStoredSecrets;
  keep, keepAgain: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  json: SpiUtf8;
  hosts, said: RawUtf8;
  stored: RawByteString;
  list, input: variant;
  one: PDocVariantData;
  last: RawUtf8;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
    all: RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('cred', g.ToVariant);
    id := svc.Start('cred', input, 0);
    Check(impl.WaitFor(id, 10000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    all := last + VariantSaveJson(svc.Events(id, 0));
    Check(PosEx('s3cret', all) = 0, 'no secret of a client');
    Check(PosEx('refresh-', all) = 0, 'no refresh token');
    Check(PosEx('at-', all) = 0, 'no token');
    Check(PosEx('k3y9z', all) = 0, 'no key');
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed ' + last
    else
      result := 'completed';
  end;

  procedure Refused(const aName: RawUtf8; const aFields: SpiUtf8;
    const aHosts: RawUtf8);
  begin
    try
      svc.SetCredential(aName, aFields, aHosts);
      Check(false, aFields);
    except
      on EGraph do
        ;
    end;
  end;

  function Sent(aCall: PtrInt): RawUtf8;
  begin
    result := '';
    if aCall < length(http.Calls) then
      result := http.Calls[aCall].Headers + #13#10 + http.Calls[aCall].Body;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"at-1","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // without a vault nothing is stored
    CheckEqual(_Safe(svc.Credentials)^.Count, 0);
    Refused('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('gmail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"clientSecret":"client-s3cret","refreshToken":"refresh-1",' +
      '"scope":"mail.send"}', 'Api.Example.org');
    // listed with what is not a secret
    list := svc.Credentials;
    CheckEqual(_Safe(list)^.Count, 1);
    one := _Safe(_Safe(list)^.Values[0]);
    CheckEqual(one^.U['name'], 'gmail');
    CheckEqual(one^.U['kind'], 'oauth2');
    CheckEqual(one^.U['hosts'], 'api.example.org');
    CheckEqual(one^.U['tokenUrl'], 'https://auth.example.org/token');
    CheckEqual(one^.U['clientId'], 'me.apps');
    CheckEqual(one^.U['scope'], 'mail.send');
    Check(one^.B['renewable'], 'has a refresh token');
    said := VariantSaveJson(list);
    Check(PosEx('s3cret', said) = 0);
    Check(PosEx('refresh-1', said) = 0);
    // it is not a secret which a node could ask by name
    CheckEqual(length(svc.SecretNames), 0);
    Check(not vault.Get('gmail', json));
    Check(fDb.Graphs.LoadSecret('gmail#cred', stored));
    Check(PosEx('refresh-1', stored) = 0);
    Check(PosEx('me.apps', stored) = 0);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request');
    g.AddLink('t', 'out', 'call', 'in');
    // a token is asked, then used
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 2);
    if length(http.Calls) = 2 then
    begin
      CheckEqual(http.Calls[0].Url, 'https://auth.example.org/token');
      CheckEqual(http.Calls[0].Body, 'grant_type=refresh_token&refresh_token=' +
        'refresh-1&client_id=me.apps&client_secret=client-s3cret&' +
        'scope=mail.send');
      Check(PosEx('Authorization: Bearer at-1', http.Calls[1].Headers) > 0);
    end;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 3, 'the token is kept');
    // the server gives another refresh token: it is the one which is stored
    http.TokenBody := '{"access_token":"at-2","expires_in":3600,' +
      '"refresh_token":"refresh-2"}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 6);
    Check(PosEx('refresh_token=refresh-1&', Sent(4)) > 0, Sent(4));
    Check(PosEx('Authorization: Bearer at-2', Sent(5)) > 0);
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refresh-2"', json) > 0, 'stored back');
    CheckEqual(hosts, 'api.example.org');
    http.TokenBody := '{"access_token":"at-3","expires_in":3600}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 9);
    Check(PosEx('refresh_token=refresh-2&', Sent(7)) > 0, Sent(7));
    Check(PosEx('Authorization: Bearer at-3', Sent(8)) > 0);
    // and it is there for the next process
    again := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keepAgain := again;
    Check(again.GetCredential('gmail', json, hosts));
    Check(PosEx('"refresh-2"', json) > 0);
    keepAgain := nil;
    // only sent to its servers
    CheckEqual(length(http.Calls), 9);
    said := Call('{"url":"https://evil.test/mail","auth":"credential",' +
      '"credential":"gmail"}');
    Check(PosEx('may not be sent to evil.test', said) > 0, said);
    CheckEqual(length(http.Calls), 9);
    // what the server of the tokens refuses is said
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","echo":"refresh-2"}';
    http.Refuse := 1;
    said := Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}');
    Check(PosEx('returned 400 invalid_grant', said) > 0, said);
    http.TokenStatus := 200;
    // the other kinds
    svc.SetCredential('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    svc.SetCredential('login', '{"kind":"basic","user":"ada",' +
      '"password":"pw-k3y9z"}', '*.example.org');
    svc.SetCredential('head', '{"kind":"header","header":"X-Api-Key",' +
      '"value":"v-k3y9z"}', '');
    CheckEqual(_Safe(svc.Credentials)^.Count, 4);
    Check(PosEx('k3y9z', VariantSaveJson(svc.Credentials)) = 0);
    Check(PosEx('"user":"ada"', VariantSaveJson(svc.Credentials)) > 0);
    // a server which sends back what it received gives nothing to the journal
    http.Body := '{"seen":"tok-k3y9z"}';
    CheckEqual(Call('{"url":"https://anywhere.test/x","auth":"credential",' +
      '"credential":"key"}'), 'completed');
    Check(PosEx('Authorization: Bearer tok-k3y9z', Sent(high(http.Calls))) > 0);
    Check(PosEx('***', last) > 0, last);
    http.Body := '{"seen":"pw-k3y9z"}';
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"login"}'), 'completed');
    Check(PosEx('***', last) > 0, last);
    http.Body := '{"seen":"v-k3y9z"}';
    Check(PosEx('Authorization: Basic YWRhOnB3LWszeTl6',
      Sent(high(http.Calls))) > 0);
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"head"}'), 'completed');
    Check(PosEx('X-Api-Key: v-k3y9z', Sent(high(http.Calls))) > 0);
    Check(PosEx('***', last) > 0, last);
    http.Body := '{}';
    // unknown, or not named
    said := Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"nothing"}');
    Check(PosEx('The credential [nothing] is unknown', said) > 0, said);
    said := Call('{"url":"https://api.example.org/x","auth":"credential"}');
    Check(PosEx('needs a credential', said) > 0, said);
    // refused
    Refused('a b', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    Refused('bad', '{"kind":"nothing","token":"tok-k3y9z"}', '');
    Refused('bad', '{"kind":"bearer"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok-k3y9z","more":"x"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok' + #10 + 'k3y9z"}', '');
    Refused('bad', '{"kind":"basic","user":"a:b","password":"pw-k3y9z"}', '');
    Refused('bad', '{"kind":"header","header":"X Key","value":"v-k3y9z"}', '');
    Refused('bad', '{"kind":"oauth2","clientId":"me"}', '');
    Refused('bad', '{"kind":"oauth2","tokenUrl":"ftp://x/token","clientId":"me"}', '');
    Refused('bad', '{"kind":"oauth2","tokenUrl":"https://auth.example.org/token"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok-k3y9z"}', 'https://x');
    Refused('bad', 'not json', '');
    CheckEqual(_Safe(svc.Credentials)^.Count, 4);
    // replaced, then removed with its servers
    svc.SetCredential('login', '{"kind":"basic","user":"bob",' +
      '"password":"pw-k3y9z"}', '');
    Check(PosEx('"user":"bob"', VariantSaveJson(svc.Credentials)) > 0);
    Check(not fDb.Graphs.LoadSecret('login#cred#hosts', stored));
    Check(svc.RemoveCredential('gmail'));
    Check(not svc.RemoveCredential('gmail'));
    Check(not fDb.Graphs.LoadSecret('gmail#cred', stored));
    Check(not fDb.Graphs.LoadSecret('gmail#cred#hosts', stored));
    CheckEqual(_Safe(svc.Credentials)^.Count, 3);
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Consent;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  json: SpiUtf8;
  url, state, challenge, verifier, hosts, body: RawUtf8;
  digest: THash256;

  function Param(const aUrl, aName: RawUtf8): RawUtf8;
  var
    i, j: PtrInt;
  begin
    result := '';
    i := PosEx(aName + '=', aUrl);
    if i = 0 then
      exit;
    inc(i, length(aName) + 1);
    j := PosEx('&', aUrl, i);
    if j = 0 then
      j := length(aUrl) + 1;
    result := UrlDecode(copy(aUrl, i, j - i));
  end;

  procedure Refused(const aState, aCode, aWhy: RawUtf8);
  begin
    try
      svc.ConsentCode(aState, aCode);
      Check(false, aWhy);
    except
      on E: EGraph do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, StringToUtf8(E.Message));
    end;
  end;

  procedure NoUrl(const aName, aRedirect: RawUtf8);
  begin
    try
      svc.ConsentUrl(aName, aRedirect);
      Check(false, aName + ' ' + aRedirect);
    except
      on EGraph do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('gmail', '{"kind":"oauth2",' +
      '"authUrl":"https://auth.example.org/authorize",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"clientSecret":"client-s3cret","scope":"mail.send mail.read",' +
      '"authParams":"access_type=offline&prompt=consent"}', 'api.example.org');
    svc.SetCredential('plain', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps"}', '');
    svc.SetCredential('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    // without the port which calls the server of the tokens, no consent
    NoUrl('gmail', 'http://127.0.0.1:5000/callback');
    impl.Http := port;
    // only for an oauth2 credential which says where the user consents
    NoUrl('nothing', 'http://127.0.0.1:5000/callback');
    NoUrl('key', 'http://127.0.0.1:5000/callback');
    NoUrl('plain', 'http://127.0.0.1:5000/callback');
    // and back to this machine, or to an https address
    NoUrl('gmail', 'http://evil.test/callback');
    NoUrl('gmail', 'ftp://127.0.0.1/callback');
    NoUrl('gmail', '');
    // the address the user opens
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    Check(PosEx('https://auth.example.org/authorize?response_type=code&', url) = 1,
      url);
    CheckEqual(Param(url, 'client_id'), 'me.apps');
    CheckEqual(Param(url, 'redirect_uri'), 'http://127.0.0.1:5000/callback');
    CheckEqual(Param(url, 'scope'), 'mail.send mail.read');
    CheckEqual(Param(url, 'code_challenge_method'), 'S256');
    CheckEqual(Param(url, 'access_type'), 'offline');
    CheckEqual(Param(url, 'prompt'), 'consent');
    state := Param(url, 'state');
    challenge := Param(url, 'code_challenge');
    Check(length(state) >= 40, 'a state which can not be guessed');
    CheckEqual(length(challenge), 43);
    Check(PosEx('s3cret', url) = 0, 'no secret in what the browser sees');
    Check(state <> Param(svc.ConsentUrl('gmail',
      'http://127.0.0.1:5000/callback'), 'state'), 'never twice the same');
    CheckEqual(length(http.Calls), 0);
    // what the server of the consent gives back is refused if it is not ours
    Refused('not-a-state', 'code-1', 'not expected');
    Refused(state, '', 'no code');
    CheckEqual(length(http.Calls), 0);
    // the state was used: it is asked again
    Refused(state, 'code-1', 'not expected');
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    state := Param(url, 'state');
    challenge := Param(url, 'code_challenge');
    // the code is exchanged for a refresh token, which is stored
    http.TokenBody := '{"access_token":"at-1","expires_in":3600,' +
      '"refresh_token":"refresh-new"}';
    CheckEqual(svc.ConsentCode(state, 'code-2'), 'gmail');
    CheckEqual(length(http.Calls), 1);
    if length(http.Calls) = 1 then
    begin
      CheckEqual(http.Calls[0].Url, 'https://auth.example.org/token');
      body := '&' + http.Calls[0].Body;
      CheckEqual(Param(body, '&grant_type'), 'authorization_code');
      CheckEqual(Param(body, '&code'), 'code-2');
      CheckEqual(Param(body, '&redirect_uri'), 'http://127.0.0.1:5000/callback');
      CheckEqual(Param(body, '&client_id'), 'me.apps');
      CheckEqual(Param(body, '&client_secret'), 'client-s3cret');
      // who exchanges the code is who asked for it
      verifier := Param(body, '&code_verifier');
      Check(length(verifier) >= 43);
      digest := Sha256Digest(verifier);
      CheckEqual(BinToBase64uri(@digest, SizeOf(digest)), challenge);
    end;
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refreshToken":"refresh-new"', json) > 0);
    CheckEqual(hosts, 'api.example.org');
    Check(_Safe(_Safe(svc.Credentials)^.Values[0])^.B['renewable']);
    // once
    Refused(state, 'code-2', 'not expected');
    CheckEqual(length(http.Calls), 1);
    // a server which gives no refresh token is said so, and nothing changes
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    http.TokenBody := '{"access_token":"at-2","expires_in":3600}';
    Refused(Param(url, 'state'), 'code-3', 'no refresh token');
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refreshToken":"refresh-new"', json) > 0);
    // what it refuses is said, without what it sends back
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","echo":"client-s3cret"}';
    try
      svc.ConsentCode(Param(url, 'state'), 'code-4');
      Check(false, 'refused by the server');
    except
      on E: EGraph do
      begin
        Check(PosEx('400 invalid_grant', StringToUtf8(E.Message)) > 0,
          StringToUtf8(E.Message));
        Check(PosEx('s3cret', StringToUtf8(E.Message)) = 0);
      end;
    end;
    http.TokenStatus := 200;
    // an answer which comes too late is refused
    impl.ConsentLifeMs := 1;
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    SleepHiRes(30);
    http.TokenBody := '{"access_token":"at-5","refresh_token":"refresh-late"}';
    Refused(Param(url, 'state'), 'code-5', 'too late');
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('refresh-late', json) = 0);
    // an https address is where a server receives the answer
    impl.ConsentLifeMs := 600000;
    url := svc.ConsentUrl('gmail', 'https://graphs.example.org/consent');
    CheckEqual(Param(url, 'redirect_uri'), 'https://graphs.example.org/consent');
  finally
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.SlowWake(aRun: Int64);
begin
  // a listener which is slow for one run, and asks the service as they do
  if aRun = fSlowRun then
    SleepHiRes(300);
  if fSlowService <> nil then
    fSlowService.Events(aRun, 0);
end;

procedure TTestGraph.Gmail;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  input: variant;
  last, mime, meta: RawUtf8;
  before: PtrInt;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
    all: RawUtf8;
  begin
    before := length(http.Calls);
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('mail', g.ToVariant);
    id := svc.Start('mail', input, 0);
    Check(impl.WaitFor(id, 10000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    all := last + VariantSaveJson(svc.Events(id, 0));
    Check(PosEx('s3cret', all) = 0, 'no secret of a client');
    Check(PosEx('refresh-', all) = 0, 'no refresh token');
    Check(PosEx('tok-', all) = 0, 'no token');
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed'
    else
      result := 'completed';
  end;

  function Raw(aCall: PtrInt): RawUtf8;
  begin
    result := '';
    if aCall < length(http.Calls) then
      result := Base64uriToBin(
        _Safe(_JsonFast(http.Calls[aCall].Body))^.U['raw']);
  end;

  procedure Route(const aPart, aBody: RawUtf8);
  var
    n: PtrInt;
  begin
    n := length(http.Parts);
    SetLength(http.Parts, n + 1);
    SetLength(http.Bodies, n + 1);
    http.Parts[n] := aPart;
    http.Bodies[n] := aBody;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{"id":"m9","threadId":"t9"}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"tok-1","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('box', '{"kind":"oauth2",' +
      '"tokenUrl":"https://oauth2.example.org/token","clientId":"me.apps",' +
      '"clientSecret":"client-s3cret","refreshToken":"refresh-1"}',
      'gmail.googleapis.com');
    svc.SetCredential('other', '{"kind":"oauth2",' +
      '"tokenUrl":"https://oauth2.example.org/token","clientId":"me.apps",' +
      '"refreshToken":"refresh-2"}', 'api.example.org');
    svc.SetCredential('key', '{"kind":"bearer","token":"tok-key"}', '');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'gmail');
    g.AddLink('t', 'out', 'm', 'in');
    // a mail is sent as the account of the credential
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"ada@example.org, bob@example.org",' +
      '"subject":"R\u00e9sum\u00e9 of the week, with a subject which is long ' +
      'enough to need more than one word","body":"Bonjour \u00e9t\u00e9"}'),
      'completed', last);
    CheckEqual(length(http.Calls), 2);
    if length(http.Calls) = 2 then
    begin
      CheckEqual(http.Calls[0].Url, 'https://oauth2.example.org/token');
      CheckEqual(http.Calls[1].Method, 'POST');
      CheckEqual(http.Calls[1].Url,
        'https://gmail.googleapis.com/gmail/v1/users/me/messages/send');
      Check(PosEx('Authorization: Bearer tok-1', http.Calls[1].Headers) > 0);
      Check(PosEx('Content-Type: application/json', http.Calls[1].Headers) > 0);
      mime := Raw(1);
      Check(PosEx('To: ada@example.org, bob@example.org'#13#10, mime) = 1, mime);
      Check(PosEx(#13#10'Subject: =?UTF-8?B?', mime) > 0, mime);
      Check(PosEx('?='#13#10' =?UTF-8?B?', mime) > 0, 'several words');
      Check(PosEx(#13#10'Content-Type: text/plain; charset=UTF-8'#13#10, mime) > 0);
      Check(PosEx(#13#10#13#10 + BinToBase64('Bonjour ' + #$c3#$a9't'#$c3#$a9) +
        #13#10, mime) > 0, mime);
      Check(PosEx('From:', mime) = 0);
    end;
    Check(PosEx('"id":"m9"', last) > 0, last);
    Check(PosEx('"sent":true', last) > 0);
    // the token is kept, a plain subject stays as it is
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"ada@example.org","subject":"Plain","body":"<b>x</b>",' +
      '"html":"true"}'), 'completed', last);
    CheckEqual(length(http.Calls), 3);
    mime := Raw(2);
    Check(PosEx(#13#10'Subject: Plain'#13#10, mime) > 0, mime);
    Check(PosEx('Content-Type: text/html; charset=UTF-8', mime) > 0);
    // a value adds no recipient and no header
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"ada@example.org\r\nBcc: eve@example.org","subject":"x"}'),
      'failed');
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"ada@example.org","subject":"x\nBcc: eve@example.org"}'),
      'failed');
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"not an address","subject":"x"}'), 'failed');
    CheckEqual(Call('{"operation":"send","credential":"box",' +
      '"to":"ada@example.org","subject":""}'), 'failed');
    CheckEqual(length(http.Calls), 3, 'nothing was sent');
    // a search gives the headers of each mail
    meta := '{"id":"m1","threadId":"t1","snippet":"Hello there",' +
      '"labelIds":["INBOX","UNREAD"],' +
      '"payload":{"headers":[{"name":"from","value":"Ada <ada@example.org>"},' +
      '{"name":"Subject","value":"Weekly"},{"name":"Date","value":"Mon"}]}}';
    Route('messages?', '{"messages":[{"id":"m1"},{"id":"m2"},{"id":"m3"}]}');
    Route('messages/m', meta);
    CheckEqual(Call('{"operation":"search","credential":"box",' +
      '"query":"from:ada is:unread","max":"2"}'), 'completed', last);
    CheckEqual(length(http.Calls) - before, 3, 'the list, then two mails');
    if length(http.Calls) - before = 3 then
    begin
      CheckEqual(http.Calls[before].Url, 'https://gmail.googleapis.com/gmail/' +
        'v1/users/me/messages?maxResults=2&q=from%3Aada+is%3Aunread');
      CheckEqual(http.Calls[before].Method, 'GET');
      Check(PosEx('/messages/m1?format=metadata', http.Calls[before + 1].Url) > 0);
      Check(PosEx('/messages/m2?format=metadata', http.Calls[before + 2].Url) > 0);
    end;
    Check(PosEx('"count":2', last) > 0, last);
    Check(PosEx('"from":"Ada <ada@example.org>"', last) > 0, last);
    Check(PosEx('"subject":"Weekly"', last) > 0);
    Check(PosEx('"snippet":"Hello there"', last) > 0);
    Check(PosEx('"unread":true', last) > 0, 'not read yet');
    Check(PosEx('"labels":["INBOX","UNREAD"]', last) > 0);
    // an identifier given by the server is not a path
    http.Bodies[0] := '{"messages":[{"id":"../../drafts"}]}';
    CheckEqual(Call('{"operation":"search","credential":"box"}'), 'failed');
    CheckEqual(length(http.Calls) - before, 1, 'the list only');
    Check(PosEx('is not the identifier of a mail', last) > 0, last);
    // a mail is read with its text, found among its parts
    http.Bodies[1] := '{"id":"m1","threadId":"t1","snippet":"Hello",' +
      '"payload":{"mimeType":"multipart/alternative","headers":[' +
      '{"name":"Subject","value":"Weekly"}],"parts":[' +
      '{"mimeType":"text/html","body":{"data":"' +
      BinToBase64uri('<p>Hello</p>') + '"}},' +
      '{"mimeType":"text/plain","body":{"data":"' +
      BinToBase64uri('Hello from the plain part') + '"}}]}}';
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'completed', last);
    CheckEqual(length(http.Calls) - before, 1);
    Check(PosEx('/messages/m1?format=full', http.Calls[before].Url) > 0);
    Check(PosEx('"text":"Hello from the plain part"', last) > 0, last);
    Check(PosEx('"html"', last) = 0);
    http.Bodies[1] := '{"id":"m1","payload":{"mimeType":"text/html",' +
      '"body":{"data":"' + BinToBase64uri('<p>Only</p>') + '"}}}';
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'completed', last);
    Check(PosEx('"html":"<p>Only</p>"', last) > 0, last);
    Check(PosEx('"text":"Only"', last) > 0, last);
    // a page is also given as what a reader sees of it
    http.Bodies[1] := '{"id":"m1","snippet":"short","payload":{"mimeType":"text/html",' +
      '"body":{"data":"' + BinToBase64uri('<html><style>p{color:red}</style>' +
      '<p>Dear  Ada,</p><div>1 &lt; 2 &amp; <b>bold</b><br>next</div></html>') +
      '"}}}';
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'completed', last);
    Check(PosEx('"text":"Dear Ada,\n\n1 < 2 & bold\nnext"', last) > 0, last);
    Check(PosEx('color:red', StringReplaceAll(last, '"html":', '')) > 0);
    // a mail without any part has its first words
    http.Bodies[1] := '{"id":"m1","snippet":"only a snippet","payload":{}}';
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'completed', last);
    Check(PosEx('"text":"only a snippet"', last) > 0, last);
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1/../x"}'),
      'failed');
    CheckEqual(Call('{"operation":"read","credential":"box","id":""}'),
      'failed');
    CheckEqual(length(http.Calls) - before, 0);
    // a token which is refused is asked again, once
    http.TokenBody := '{"access_token":"tok-2","expires_in":3600}';
    http.Refuse := 1;
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'completed', last);
    CheckEqual(length(http.Calls) - before, 3);
    if length(http.Calls) - before = 3 then
    begin
      Check(PosEx('Bearer tok-1', http.Calls[before].Headers) > 0);
      CheckEqual(http.Calls[before + 1].Url, 'https://oauth2.example.org/token');
      Check(PosEx('Bearer tok-2', http.Calls[before + 2].Headers) > 0);
    end;
    // what Google says of an error, and nothing more
    http.Status := 403;
    http.Bodies[1] := '{"error":{"code":403,"message":"Insufficient ' +
      'Permission for tok-2","details":"refresh-1"}}';
    CheckEqual(Call('{"operation":"read","credential":"box","id":"m1"}'),
      'failed');
    Check(PosEx('Gmail returned 403: Insufficient Permission', last) > 0, last);
    http.Status := 200;
    // a credential kept for another server, or of another kind, or none
    CheckEqual(Call('{"operation":"read","credential":"other","id":"m1"}'),
      'failed');
    Check(PosEx('may not be sent', last) > 0, last);
    CheckEqual(Call('{"operation":"read","credential":"key","id":"m1"}'),
      'failed');
    Check(PosEx('is not an OAuth2 one', last) > 0, last);
    CheckEqual(Call('{"operation":"read","credential":"nobody","id":"m1"}'),
      'failed');
    CheckEqual(length(http.Calls) - before, 0);
    CheckEqual(Call('{"operation":"erase","credential":"box"}'), 'failed');
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

type
  /// IPollTrigger which gives what the test wrote in it
  TFakePoll = class(TNodeKind, IPollTrigger)
  public
    Items: RawUtf8;
    Fail: boolean;
    Asked: integer;
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    function PollEvery(const aParams: variant): integer;
    function Poll(const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;

constructor TFakePoll.Create;
begin
  inherited Create('trigger.fake', 'Fake', 'Asks the test', 'Triggers', '', '');
  AddOutput('out', 'Item');
  AddField('what', 'What');
end;

procedure TFakePoll.Execute(aRun: TNodeRun);
var
  item: variant;
begin
  if not TriggerFires(aRun) then
    exit;
  if DocGet(aRun.RunInput, POLL_ITEM, item) then
    aRun.Output := item
  else
    aRun.Output := _ObjFast([]);
end;

function TFakePoll.PollEvery(const aParams: variant): integer;
begin
  result := 60;
end;

function TFakePoll.Poll(const aParams: variant;
  const aCredentials: ICredentialStore): variant;
begin
  inc(Asked);
  if Fail then
    EGraph.RaiseU('the server is away');
  result := _Json(Items, JSON_FAST);
end;

procedure TTestGraph.Polling;
var
  impl: TGraphService;
  svc: IGraphService;
  triggers, again: TGraphTriggers;
  vault: TStoredSecrets;
  keep: ISecretStore;
  http: TFakeHttp;
  port: IHttpPort;
  fake: TFakePoll;
  before: integer;
  g: TGraphDef;
  t0, minute: TDateTime;
  runs: variant;
  said: RawUtf8;

  function Texts: RawUtf8;
  var
    list, one: PDocVariantData;
    nodes: PDocVariantData;
    i, n: PtrInt;
    id: Int64;
  begin
    // what the node after the trigger wrote, for each run, the first one first
    result := '';
    runs := svc.Runs('polled', 50);
    list := _Safe(runs);
    for i := list^.Count - 1 downto 0 do
    begin
      id := _Safe(list^.Values[i])^.I['id'];
      Check(impl.WaitFor(id, 10000));
      one := _Safe(svc.Run(id));
      nodes := _Safe(one^.Value['nodes']);
      for n := 0 to nodes^.Count - 1 do
        if _Safe(nodes^.Values[n])^.U['id'] = 'say' then
          result := result + _Safe(_Safe(nodes^.Values[n])^.Value['output'])^.U['text'] + '|';
    end;
  end;

begin
  minute := 1 / 1440;
  t0 := EncodeDate(2026, 3, 2) + EncodeTime(7, 0, 0, 0);
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"tok-1","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  fEcho := TEchoNode.Create;
  fRegistry.Register(fEcho);
  fake := TFakePoll.Create;
  fRegistry.Register(fake);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
  keep := vault;
  impl.UseVault(vault);
  triggers := TGraphTriggers.Create(svc, fDb.Graphs, keep);
  g := TGraphDef.Create;
  try
    g.AddNode('new', 'trigger.fake', '{"what":"a"}');
    g.AddNode('say', 'test.echo', '{"text":"{{in.id}} {{in.subject}}"}');
    g.AddLink('new', 'out', 'say', 'in');
    svc.Save('polled', g.ToVariant);
    svc.Activate('polled', true);
    fake.Items := '[{"id":"m2","subject":"two"},{"id":"m1","subject":"one"}]';
    // without the kinds of the nodes nothing is asked
    CheckEqual(triggers.PollTick(t0), 0);
    CheckEqual(fake.Asked, 0);
    triggers.Kinds := fRegistry;
    // what is there the first time starts nothing
    CheckEqual(triggers.PollTick(t0), 0);
    CheckEqual(fake.Asked, 1);
    // not asked again before its time
    fake.Items := '[{"id":"m3","subject":"three"},{"id":"m2","subject":"two"}]';
    CheckEqual(triggers.PollTick(t0 + minute / 2), 0);
    CheckEqual(fake.Asked, 1);
    // one run for what is new, the oldest first
    fake.Items := '[{"id":"m4","subject":"four"},{"id":"m3","subject":"three"},' +
      '{"id":"m2","subject":"two"},{"subject":"no id"}]';
    CheckEqual(triggers.PollTick(t0 + minute), 2);
    CheckEqual(fake.Asked, 2);
    CheckEqual(Texts, 'm3 three|m4 four|');
    CheckEqual(triggers.Fired, 2);
    // nothing new, then a mail which was already seen comes back
    CheckEqual(triggers.PollTick(t0 + 2 * minute), 0);
    fake.Items := '[{"id":"m1","subject":"one"}]';
    CheckEqual(triggers.PollTick(t0 + 3 * minute), 0);
    // a server which is away is asked again, and what came meanwhile is found
    fake.Fail := true;
    fake.Items := '[{"id":"m5","subject":"five"}]';
    CheckEqual(triggers.PollTick(t0 + 4 * minute), 0);
    CheckEqual(triggers.PollError('polled', 'new'), 'the server is away');
    CheckEqual(_Safe(svc.TriggerStates('polled'))^.Count, 0, 'nobody to ask');
    impl.OnTriggerStates := triggers.States;
    said := VariantSaveJson(svc.TriggerStates('polled'));
    Check(PosEx('"node":"new"', said) > 0, said);
    Check(PosEx('"error":"the server is away"', said) > 0, said);
    Check(PosEx('"ready":true', said) > 0, said);
    Check(PosEx('"askedAt":"2026-03-02T07:04:00"', said) > 0, said);
    CheckEqual(_Safe(svc.TriggerStates('pol'))^.Count, 0, 'another graph');
    fake.Fail := false;
    CheckEqual(triggers.PollTick(t0 + 5 * minute), 1);
    CheckEqual(triggers.PollError('polled', 'new'), '');
    // too many runs which are not finished: found again the next time
    CheckEqual(Texts, 'm3 three|m4 four|m5 five|');
    triggers.MaxActive := 1;
    fEcho.DelayMs := 400;
    fake.Items := '[{"id":"m7","subject":"seven"},{"id":"m6","subject":"six"}]';
    CheckEqual(triggers.PollTick(t0 + 6 * minute), 1);
    Check(PosEx('m6 six|', Texts) > 0);
    CheckEqual(triggers.PollTick(t0 + 7 * minute), 1);
    fEcho.DelayMs := 0;
    triggers.MaxActive := 50;
    CheckEqual(Texts, 'm3 three|m4 four|m5 five|m6 six|m7 seven|');
    // another question starts from what is there
    g.Nodes[0].Params := _JsonFast('{"what":"b"}');
    svc.Save('polled', g.ToVariant);
    // an active graph: its trigger asks the new question once it is published
    svc.Publish('polled');
    fake.Items := '[{"id":"m9","subject":"nine"}]';
    CheckEqual(triggers.PollTick(t0 + 7 * minute + minute / 4), 0);
    fake.Items := '[{"id":"m10","subject":"ten"},{"id":"m9","subject":"nine"}]';
    CheckEqual(triggers.PollTick(t0 + 9 * minute), 1);
    // started by a user, the trigger gives nothing
    Check(impl.WaitFor(svc.Start('polled', runs, 0), 10000));
    // another process, later: what came since then is new, the rest is not
    again := TGraphTriggers.Create(svc, fDb.Graphs, keep);
    try
      again.Kinds := fRegistry;
      before := fake.Asked;
      fake.Items := '[{"id":"m12","subject":"twelve"},' +
        '{"id":"m11","subject":"eleven"},{"id":"m10","subject":"ten"}]';
      CheckEqual(again.PollTick(t0 + 60 * minute), 2, 'caught up');
      CheckEqual(fake.Asked, before + 1);
      CheckEqual(again.PollTick(t0 + 62 * minute), 0);
    finally
      again.Free;
    end;
    // a graph which was not active for a while starts from what is there
    svc.Activate('polled', false);
    svc.Activate('polled', true);
    again := TGraphTriggers.Create(svc, fDb.Graphs, keep);
    try
      again.Kinds := fRegistry;
      fake.Items := '[{"id":"m13","subject":"thirteen"},' +
        '{"id":"m12","subject":"twelve"}]';
      CheckEqual(again.PollTick(t0 + 70 * minute), 0, 'nothing is new');
      fake.Items := '[{"id":"m14","subject":"fourteen"},' +
        '{"id":"m13","subject":"thirteen"}]';
      CheckEqual(again.PollTick(t0 + 72 * minute), 1);
    finally
      again.Free;
    end;
    // a graph which is not active is not asked
    svc.Activate('polled', false);
    fake.Asked := 0;
    CheckEqual(triggers.PollTick(t0 + 20 * minute), 0);
    CheckEqual(fake.Asked, 0);
    // the mails of a Google account
    svc.SetCredential('box', '{"kind":"oauth2",' +
      '"tokenUrl":"https://oauth2.example.org/token","clientId":"me.apps",' +
      '"refreshToken":"refresh-1"}', 'gmail.googleapis.com');
    g.Nodes[0].Kind := 'trigger.gmail';
    g.Nodes[0].Params := _JsonFast(
      '{"credential":"box","query":"is:unread","every":"2","max":"3"}');
    g.Nodes[1].Params := _JsonFast('{"text":"{{in.id}} {{in.subject}} {{in.from}}"}');
    svc.Save('mails', g.ToVariant);
    svc.Activate('mails', true);
    SetLength(http.Parts, 3);
    SetLength(http.Bodies, 3);
    http.Parts[0] := 'messages?';
    http.Bodies[0] := '{"messages":[{"id":"a1"}]}';
    http.Parts[1] := 'messages/a1';
    http.Bodies[1] := '{"id":"a1","payload":{"headers":[' +
      '{"name":"Subject","value":"Old"},{"name":"From","value":"x@example.org"}]}}';
    http.Parts[2] := 'messages/a2';
    http.Bodies[2] := '{"id":"a2","snippet":"the whole text","payload":{"headers":[' +
      '{"name":"Subject","value":"Fresh"},{"name":"From","value":"ada@example.org"}]}}';
    CheckEqual(triggers.PollTick(t0 + 30 * minute), 0);
    CheckEqual(triggers.PollError('mails', 'new'), '');
    CheckEqual(length(http.Calls), 2, 'the token, then the list only');
    if length(http.Calls) >= 2 then
    begin
      CheckEqual(http.Calls[1].Url, 'https://gmail.googleapis.com/gmail/v1/' +
        'users/me/messages?maxResults=3&q=is%3Aunread');
      Check(PosEx('Bearer tok-1', http.Calls[1].Headers) > 0);
    end;
    CheckEqual(triggers.PollTick(t0 + 31 * minute), 0, 'every two minutes');
    http.Bodies[0] := '{"messages":[{"id":"a2"},{"id":"a1"}]}';
    CheckEqual(triggers.PollTick(t0 + 32 * minute), 1);
    runs := svc.Runs('mails', 5);
    CheckEqual(_Safe(runs)^.Count, 1);
    Check(impl.WaitFor(_Safe(_Safe(runs)^.Values[0])^.I['id'], 10000));
    said := VariantSaveJson(svc.Run(_Safe(_Safe(runs)^.Values[0])^.I['id']));
    Check(PosEx('a2 Fresh ada@example.org', said) > 0, said);
    Check(PosEx('"text":"the whole text"', said) > 0, said);
    Check(PosEx('tok-1', said) = 0);
    // started by a user, it gives the most recent mail to try the graph with
    runs := _ObjFast([]);
    Check(impl.WaitFor(svc.Start('mails', runs, 0), 10000));
    runs := svc.Runs('mails', 5);
    CheckEqual(_Safe(runs)^.Count, 2);
    said := VariantSaveJson(svc.Run(_Safe(_Safe(runs)^.Values[0])^.I['id']));
    Check(PosEx('a2 Fresh ada@example.org', said) > 0, said);
    Check(PosEx('"state":"completed"', said) > 0, said);
    http.Bodies[0] := '{}';
    Check(impl.WaitFor(svc.Start('mails', runs, 0), 10000));
    runs := svc.Runs('mails', 5);
    said := VariantSaveJson(svc.Run(_Safe(_Safe(runs)^.Values[0])^.I['id']));
    Check(PosEx('No mail matches the search', said) > 0, said);
    http.Bodies[0] := '{"messages":[{"id":"a2"},{"id":"a1"}]}';
    // a credential which is not there is said, and asked again later
    svc.RemoveCredential('box');
    CheckEqual(triggers.PollTick(t0 + 34 * minute), 0);
    Check(PosEx('is unknown', triggers.PollError('mails', 'new')) > 0);
  finally
    g.Free;
    impl.OnTriggerStates := nil;
    triggers.Free;
    svc := nil;
    keep := nil;
    port := nil;
    fEcho := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

type
  /// a tool of a real server: adds two numbers, or says that it failed
  TSumTool = class(TInterfacedObject, IMcpTool)
  public
    function GetName: RawUtf8;
    function GetDescription: RawUtf8;
    function GetInputSchema: variant;
    function Execute(const Args: variant; const AuthCtx: TMcpAuthContext): variant;
  end;

function TSumTool.GetName: RawUtf8;
begin
  result := 'sum';
end;

function TSumTool.GetDescription: RawUtf8;
begin
  result := 'Adds two numbers';
end;

function TSumTool.GetInputSchema: variant;
begin
  result := _JsonFast('{"type":"object","properties":{"a":{"type":"integer"},' +
    '"b":{"type":"integer"}},"required":["a","b"]}');
end;

function TSumTool.Execute(const Args: variant;
  const AuthCtx: TMcpAuthContext): variant;
var
  a, b: Int64;
begin
  a := _Safe(Args)^.I['a'];
  b := _Safe(Args)^.I['b'];
  if a < 0 then
    result := _ObjFast([
      'content', _ArrFast([_ObjFast(['type', 'text', 'text', 'no negative number'])]),
      'isError', true])
  else
    result := _ObjFast([
      'content', _ArrFast([_ObjFast(['type', 'text',
        'text', FormatUtf8('% + % = %', [a, b, a + b])])])]);
end;

procedure TTestGraph.Mcp;
var
  impl: TGraphService;
  svc: IGraphService;
  vault: TStoredSecrets;
  keep: ISecretStore;
  http: TFakeHttp;
  port: IHttpPort;
  real: THttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  g: TGraphDef;
  input: variant;
  last, url, all: RawUtf8;
  before, tcp, i: PtrInt;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    if http <> nil then
      before := length(http.Calls);
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('tools', g.ToVariant);
    id := svc.Start('tools', input, 0);
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    Check(PosEx('tok-', last + VariantSaveJson(svc.Events(id, 0))) = 0, 'no token');
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed'
    else
      result := 'completed';
  end;

  procedure Route(const aPart, aBody: RawUtf8);
  var
    n: PtrInt;
  begin
    n := length(http.Parts);
    SetLength(http.Parts, n + 1);
    SetLength(http.Bodies, n + 1);
    http.Parts[n] := aPart;
    http.Bodies[n] := aBody;
  end;

begin
  // a real server of the revision without a handshake
  http := nil;
  server := TMcpServer.Create('GraphTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    server.RegisterTool(TSumTool.Create);
    server.Start;
    tcp := 21300 + integer(GetTickCount64 mod 500);
    for i := 0 to 19 do
    begin
      transport := TMcpStreamableHttpTransport.Create(server);
      try
        transport.Port := tcp + i;
        transport.BindAddress := '127.0.0.1';
        transport.Start;
        tcp := tcp + i;
        break;
      except
        FreeAndNil(transport);
      end;
    end;
    Check(transport <> nil, 'a port for the server');
    FormatUtf8('http://127.0.0.1:%/mcp', [tcp], url);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'mcp.call');
    g.AddLink('t', 'out', 'm', 'in');
    if transport <> nil then
    begin
      CheckEqual(Call(FormatUtf8('{"url":"%","operation":"list"}', [url])),
        'completed', last);
      Check(PosEx('"count":1', last) > 0, last);
      Check(PosEx('"name":"sum"', last) > 0, last);
      Check(PosEx('"description":"Adds two numbers"', last) > 0);
      Check(PosEx('"required":["a","b"]', last) > 0, last);
      // what an editor asks to offer the names of the tools
      CheckEqual(VariantSaveJson(svc.FieldChoices('mcp.call', 'tool',
        _ObjFast(['url', url]))), '[{"value":"sum","text":"Adds two numbers"}]');
      try
        svc.FieldChoices('mcp.call', 'url', _ObjFast(['url', url]));
        Check(false, 'another field');
      except
        on EGraph do
          ;
      end;
      try
        svc.FieldChoices('compose', 'value', _ObjFast(['url', url]));
        Check(false, 'another kind');
      except
        on EGraph do
          ;
      end;
      try
        svc.FieldChoices('mcp.call', 'tool', _ObjFast(['url', '']));
        Check(false, 'no address');
      except
        on EGraph do
          ;
      end;
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum",' +
        '"arguments":"{\"a\":40,\"b\":2}"}', [url])), 'completed', last);
      Check(PosEx('"text":"40 + 2 = 42"', last) > 0, last);
      // said at once, without the handshake which this server refuses
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","protocol":"2026-07-28",' +
        '"arguments":"{\"a\":1,\"b\":2}"}', [url])), 'completed', last);
      Check(PosEx('"text":"1 + 2 = 3"', last) > 0, last);
      // a tool which says that it failed fails the node
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum",' +
        '"arguments":"{\"a\":-1,\"b\":2}"}', [url])), 'failed');
      Check(PosEx('The tool [sum] failed: no negative number', last) > 0, last);
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"nothing"}', [url])), 'failed');
      Check(PosEx('The MCP server answered:', last) > 0, last);
      // the other revision is not spoken by this server
      CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","protocol":"2025-06-18",' +
        '"arguments":"{\"a\":1,\"b\":2}"}', [url])), 'failed');
    end;
    // what is refused before any call
    CheckEqual(Call('{"url":"ftp://x/mcp","tool":"sum"}'), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":""}', [url])), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":"a b"}', [url])), 'failed');
    CheckEqual(Call(FormatUtf8('{"url":"%","tool":"sum","arguments":"[1]"}',
      [url])), 'failed');
  finally
    g.Free;
    svc := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
  // a scripted server of the revision with a handshake and a session
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"tok-1","expires_in":3600}';
  http.Head := 'Mcp-Session-Id: sess-7';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('tools', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"refreshToken":"refresh-1"}', 'mcp.example.org');
    svc.SetCredential('other', '{"kind":"bearer","token":"tok-other"}',
      'api.example.org');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'mcp.call');
    g.AddLink('t', 'out', 'm', 'in');
    Route('"initialize"', '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":' +
      '"2025-03-26","capabilities":{},"serverInfo":{"name":"old"}}}');
    // the answer comes as events, after a notification of the server
    Route('"tools/call"', 'event: message'#10'data: {"jsonrpc":"2.0","method":' +
      '"notifications/progress","params":{}}'#10#10'event: message'#10 +
      'data: {"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text",' +
      '"text":"first"},{"type":"image","data":"AAAA"},{"type":"text",' +
      '"text":"second"}],"structuredContent":{"total":2}}}'#10#10);
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search","arguments":"{\"q\":\"x\"}"}'), 'completed', last);
    Check(PosEx('"text":"first\nsecond"', last) > 0, last);
    Check(PosEx('"structured":{"total":2}', last) > 0, last);
    // the token, the handshake, its notification, the call, the end
    CheckEqual(length(http.Calls) - before, 5);
    if length(http.Calls) - before = 5 then
    begin
      CheckEqual(http.Calls[before].Url, 'https://auth.example.org/token');
      Check(PosEx('"method":"initialize"', http.Calls[before + 1].Body) > 0);
      Check(PosEx('"protocolVersion":"2025-06-18"', http.Calls[before + 1].Body) > 0);
      Check(PosEx('Authorization: Bearer tok-1', http.Calls[before + 1].Headers) > 0);
      Check(PosEx('Mcp-Session-Id', http.Calls[before + 1].Headers) = 0);
      Check(PosEx('"method":"notifications/initialized"',
        http.Calls[before + 2].Body) > 0);
      Check(PosEx('"id"', http.Calls[before + 2].Body) = 0);
      all := http.Calls[before + 3].Headers;
      Check(PosEx('Mcp-Session-Id: sess-7', all) > 0, all);
      Check(PosEx('MCP-Protocol-Version: 2025-03-26', all) > 0, all);
      Check(PosEx('Mcp-Method', all) = 0);
      all := http.Calls[before + 3].Body;
      Check(PosEx('"name":"search"', all) > 0, all);
      Check(PosEx('_meta', all) = 0, all);
      CheckEqual(http.Calls[before + 4].Method, 'DELETE');
      Check(PosEx('Mcp-Session-Id: sess-7', http.Calls[before + 4].Headers) > 0);
    end;
    // a token which is refused is asked again, once
    http.TokenBody := '{"access_token":"tok-2","expires_in":3600}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search"}'), 'completed', last);
    Check(PosEx('Bearer tok-2', http.Calls[high(http.Calls)].Headers) > 0);
    // what the server says of an error
    http.Bodies[1] := '{"jsonrpc":"2.0","id":2,"error":{"code":-32602,' +
      '"message":"Unknown tool: search"}}';
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"tools",' +
      '"tool":"search"}'), 'failed');
    Check(PosEx('The MCP server answered: Unknown tool: search', last) > 0, last);
    before := length(http.Calls);
    try
      svc.FieldChoices('mcp.call', 'tool', _ObjFast([
        'url', 'https://mcp.example.org/mcp', 'credential', 'other']));
      Check(false, 'kept for another server');
    except
      on E: EGraph do
        Check(PosEx('may not be sent', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(length(http.Calls), before, 'nothing was sent');
    // a credential kept for another server is not sent to this one
    CheckEqual(Call('{"url":"https://mcp.example.org/mcp","credential":"other",' +
      '"tool":"search"}'), 'failed');
    Check(PosEx('may not be sent', last) > 0, last);
    CheckEqual(length(http.Calls) - before, 0);
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

type
  /// a tool which an agent was not allowed
  TEraseTool = class(TInterfacedObject, IMcpTool)
  public
    function GetName: RawUtf8;
    function GetDescription: RawUtf8;
    function GetInputSchema: variant;
    function Execute(const Args: variant; const AuthCtx: TMcpAuthContext): variant;
  end;

var
  EraseCalls: integer;

function TEraseTool.GetName: RawUtf8;
begin
  result := 'erase';
end;

function TEraseTool.GetDescription: RawUtf8;
begin
  result := 'Erases everything';
end;

function TEraseTool.GetInputSchema: variant;
begin
  result := _JsonFast('{"type":"object","properties":{}}');
end;

function TEraseTool.Execute(const Args: variant;
  const AuthCtx: TMcpAuthContext): variant;
begin
  inc(EraseCalls);
  result := _ObjFast([
    'content', _ArrFast([_ObjFast(['type', 'text', 'text', 'erased'])])]);
end;

procedure TTestGraph.AgentTools;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  real: THttpPort;
  port: IHttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  choices: IFieldChoices;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  tools: TLlmToolDynArray;
  input: variant;
  url, names, said: RawUtf8;
  tcp, i: PtrInt;

  procedure Fails(const aParams, aWhy: RawUtf8);
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    r := graphs.Execute(g, f, input);
    Check(r[1].State = gnFailed, aWhy);
    Check(PosEx(aWhy, r[1].Error) > 0, r[1].Error);
  end;

begin
  EraseCalls := 0;
  server := TMcpServer.Create('AgentTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(registry, port, stage);
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'agenttools');
  try
    server.RegisterTool(TSumTool.Create);
    server.RegisterTool(TEraseTool.Create);
    server.Start;
    tcp := 21900 + integer(GetTickCount64 mod 500);
    for i := 0 to 19 do
    begin
      transport := TMcpStreamableHttpTransport.Create(server);
      try
        transport.Port := tcp + i;
        transport.BindAddress := '127.0.0.1';
        transport.Start;
        tcp := tcp + i;
        break;
      except
        FreeAndNil(transport);
      end;
    end;
    Check(transport <> nil, 'a port for the server');
    if transport = nil then
      exit;
    FormatUtf8('http://127.0.0.1:%/mcp', [tcp], url);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent', FormatUtf8('{"model":"m","prompt":"Add.",' +
      '"mcpUrl":"%","mcpTools":" sum ,"}', [url]));
    g.AddLink('t', 'out', 'a', 'in');
    script.Call('mcp_sum', '{"a":2,"b":3}');
    script.Call('mcp_erase', '{}');
    script.Call('mcp_sum', '{"a":-1,"b":1}');
    script.Call('read_file', '{"path":"none.txt"}');
    script.Say('It is 5');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(script.Count, 5);
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'It is 5');
    // the model is told the tool which was named, and not the other one
    tools := script.Request(0).Tools;
    names := '';
    for i := 0 to high(tools) do
    begin
      names := names + ' ' + tools[i].Name;
      if tools[i].Name = 'mcp_sum' then
      begin
        CheckEqual(tools[i].Description, 'Adds two numbers');
        Check(PosEx('"required":["a","b"]', tools[i].ParametersJson) > 0,
          tools[i].ParametersJson);
      end;
    end;
    Check(PosEx(' mcp_sum', names) > 0, names);
    Check(PosEx(' read_file', names) > 0, names);
    Check(PosEx('erase', names) = 0, names);
    // what the server answered goes back to the model
    CheckEqual(script.LastContent(1), '2 + 3 = 5');
    said := script.LastContent(2);
    Check(PosEx('Error:', said) = 1, said);
    Check(PosEx('unknown tool', said) > 0, said);
    CheckEqual(EraseCalls, 0, 'a tool which was not named is not called');
    CheckEqual(script.LastContent(3), 'Error: no negative number');
    Check(PosEx('Error:', script.LastContent(4)) = 1, 'the tools of the files');
    // what the editor offers for the field
    Check(Supports(registry.Find('agent'), IFieldChoices, choices));
    said := VariantSaveJson(choices.Choices('mcpTools',
      _ObjFast(['mcpUrl', url]), nil));
    Check(PosEx('"value":"sum"', said) > 0, said);
    Check(PosEx('"value":"erase"', said) > 0, said);
    choices := nil;
    // what is refused before the model is asked anything
    Fails(FormatUtf8('{"model":"m","prompt":"x","mcpUrl":"%",' +
      '"mcpTools":"sum,nothing"}', [url]), 'The server has no tool [nothing]');
    Fails(FormatUtf8('{"model":"m","prompt":"x","mcpUrl":"%"}', [url]),
      'say which of its tools');
    Fails('{"model":"m","prompt":"x","mcpTools":"sum"}', 'and no server');
    Fails('{"model":"m","prompt":"x","mcpUrl":"ftp://127.0.0.1/mcp",' +
      '"mcpTools":"sum"}', 'is not an http or https URL');
    CheckEqual(script.Count, 5, 'the model was not asked');
    CheckEqual(EraseCalls, 0);
  finally
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    runner.Free;
    port := nil;
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
end;

type
  /// what stands for an agent program
  TFakeProgram = class(TInterfacedObject, IProcessRunner)
  public
    Command, Input, Config: RawUtf8;
    Runs: integer;
    function Run(const aCommand: RawUtf8; aTree: TFileTree;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString = ''): TProcessResult;
  end;

function TFakeProgram.Run(const aCommand: RawUtf8; aTree: TFileTree;
  aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString): TProcessResult;
var
  body: RawByteString;
begin
  inc(Runs);
  Command := aCommand;
  Input := aInput;
  Config := '';
  if aTree.Read(CLI_MCP_FILE, body) then
    Config := body;
  aTree.Write('out.txt', 'written');
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.State := psExited;
  result.Output := '{"stop_reason":"end_turn","total_cost_usd":0.25,' +
    '"usage":{"input_tokens":6,"output_tokens":2},"is_error":false,' +
    '"num_turns":2,"subtype":"success","result":"HELLO","type":"result"}'#10;
end;

procedure TTestGraph.AgentPrograms;
var
  fake: TFakeProgram;
  process: IProcessRunner;
  prices: TModelPrices;
  programs: TCliPrograms;
  stage: TAgentStage;
  registry: TNodeRegistry;
  graphs: TGraphRunner;
  real: THttpPort;
  port: IHttpPort;
  server: TMcpServer;
  transport: TMcpStreamableHttpTransport;
  g: TGraphDef;
  f: TFlow;
  r: TGraphNodeResultDynArray;
  tree: TFileTree;
  s: TOrmAgentSession;
  input: variant;
  url, account: RawUtf8;
  body: RawByteString;
  tcp, i: PtrInt;

  procedure Fails(const aParams, aWhy: RawUtf8);
  var
    before: integer;
  begin
    before := fake.Runs;
    g.Nodes[1].Params := _JsonFast(aParams);
    r := graphs.Execute(g, f, input);
    Check(r[1].State = gnFailed, aWhy);
    Check(PosEx(aWhy, r[1].Error) > 0, r[1].Error);
    CheckEqual(fake.Runs, before, 'the program was not started');
  end;

begin
  server := TMcpServer.Create('ProgramTestServer', '1.0');
  transport := nil;
  fDb := THarnessDatabase.Create('');
  fake := TFakeProgram.Create;
  process := fake;
  prices := TModelPrices.Create;
  programs := TCliPrograms.Create(prices, fDb.Trees, fDb.Sessions, process);
  // no provider of models at all
  stage := TAgentStage.Create(nil, fDb.Trees, fDb.Sessions);
  registry := TNodeRegistry.Create;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  RegisterBaseNodes(registry, port, stage, programs.Proposer);
  graphs := TGraphRunner.Create(registry);
  g := TGraphDef.Create;
  f := TFlow.Create(fDb.Flows, 'programs');
  tree := TFileTree.Create;
  try
    server.RegisterTool(TSumTool.Create);
    server.Start;
    tcp := 22500 + integer(GetTickCount64 mod 500);
    for i := 0 to 19 do
    begin
      transport := TMcpStreamableHttpTransport.Create(server);
      try
        transport.Port := tcp + i;
        transport.BindAddress := '127.0.0.1';
        transport.Start;
        tcp := tcp + i;
        break;
      except
        FreeAndNil(transport);
      end;
    end;
    Check(transport <> nil, 'a port for the server');
    if transport = nil then
      exit;
    FormatUtf8('http://127.0.0.1:%/mcp', [tcp], url);
    account := StringToUtf8(Executable.ProgramFilePath);
    g.AddNode('t', 'trigger.manual');
    // through a program, with its account, and nothing else
    g.AddNode('a', 'agent', JsonEncode(['prompt', 'Say hello.',
      'system', 'You shout.', 'program', 'claude', 'account', account,
      'maxUsd', '2']));
    g.AddLink('t', 'out', 'a', 'in');
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(fake.Runs, 1);
    CheckEqual(_Safe(r[1].Output)^.U['answer'], 'HELLO');
    Check(PosEx('claude -p ', fake.Command) = 1, fake.Command);
    Check(PosEx('--safe-mode', fake.Command) > 0, fake.Command);
    Check(PosEx('--restricted', fake.Command) > 0, fake.Command);
    Check(PosEx('--max-budget-usd 2', fake.Command) > 0, fake.Command);
    Check(PosEx('mcp', fake.Command) = PosEx('--strict-mcp-config',
      fake.Command) + 9, 'no server');
    Check(PosEx('Bash', fake.Command) = 0, 'no command');
    Check(PosEx('You shout.', fake.Input) > 0, fake.Input);
    Check(PosEx('Say hello.', fake.Input) > 0, fake.Input);
    CheckEqual(fake.Config, '');
    CheckSame(r[1].Usd, 0.25);
    Check(r[1].Priced);
    Check(fDb.Trees.LoadTree(_Safe(r[1].Output)^.U['tree'], tree));
    Check(tree.Read('out.txt', body), 'what it wrote is kept');
    s := fDb.Sessions.Load(_Safe(r[1].Output)^.I['session']);
    try
      Check(s <> nil);
      if s <> nil then
        CheckEqual(s.Agent, 'claude');
    finally
      s.Free;
    end;
    // with the tools of a server which are named
    g.Nodes[1].Params := _JsonFast(JsonEncode(['prompt', 'Add.',
      'program', 'claude', 'write', false, 'mcpUrl', url, 'mcpTools', 'sum']));
    r := graphs.Execute(g, f, input);
    Check(GraphSucceeded(r), r[1].Error);
    CheckEqual(fake.Runs, 2);
    Check(PosEx('--safe-mode', fake.Command) = 0, fake.Command);
    Check(PosEx('--disable-slash-commands', fake.Command) > 0, fake.Command);
    Check(PosEx('--strict-mcp-config', fake.Command) > 0, fake.Command);
    Check(PosEx('--restricted', fake.Command) > 0, fake.Command);
    Check(PosEx(' --mcp-config .harness-mcp.json', fake.Command) > 0,
      fake.Command);
    Check(PosEx(' --allowedTools mcp__harness__sum', fake.Command) > 0,
      fake.Command);
    Check(PosEx('"harness":{"type":"http","url":"' + url + '"}',
      fake.Config) > 0, fake.Config);
    CheckEqual(_Safe(r[1].Output)^.U['tree'], '',
      'what it wrote is not kept, and the file of the server neither');
    // what is refused before the program starts
    Fails(JsonEncode(['prompt', 'x', 'program', 'claude', 'mcpUrl', url,
      'mcpTools', 'sum,nothing']), 'The server has no tool [nothing]');
    Fails(JsonEncode(['prompt', 'x', 'program', 'codex', 'mcpUrl', url,
      'mcpTools', 'sum']), 'can not be given the tools of a server');
    Fails(JsonEncode(['prompt', 'x', 'program', 'claude', 'mcpUrl', url,
      'mcpTools', 'sum', 'mcpCredential', 'key']), 'credential');
    Fails('{"prompt":"x","program":"claude","model":"a;b"}',
      'Invalid model name');
    Fails('{"prompt":"x","program":"claude","account":"/no/such/folder"}',
      'Unknown configuration folder');
    Fails('{"prompt":"x","account":"somewhere","model":"m"}', 'no program');
    Fails('{"prompt":"x","model":"m"}', 'No provider of models is set up');
    Fails('{"prompt":"x"}', 'has no model');
  finally
    tree.Free;
    f.Free;
    g.Free;
    graphs.Free;
    registry.Free;
    stage.Free;
    programs.Free;
    prices.Free;
    process := nil;
    port := nil;
    FreeAndNil(fDb);
    transport.Free;
    server.Free;
  end;
end;

procedure TTestGraph.FailureKinds;
var
  g, g2: TGraphDef;
  r: TGraphNodeResultDynArray;
  before: integer;

  function Said(const aFlow, aParams, aSettings: RawUtf8): RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    g.Nodes[1].Settings := _JsonFast(aSettings);
    r := Run(g, aFlow, '');
    result := _Safe(Find(r, 'k').Output)^.U['text'];
  end;

begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('h', 'http.request', '{"url":"https://example.test/a"}');
      g.AddNode('k', 'test.echo',
        '{"text":"{{in.kind}} {{in.status}} {{in.attempt}} {{in.node}}"}');
      g.AddLink('t', 'out', 'h', 'in');
      g.AddLink('h', 'error', 'k', 'in');
      // a server which answers an error
      fHttp.Status := 404;
      fHttp.Body := 'nothing here';
      CheckEqual(Said('k1', '{"url":"https://example.test/a"}',
        '{"onError":"continue"}'), 'status 404 1 h');
      CheckEqual(Find(r, 'h').ErrorKind, 'status');
      CheckEqual(Find(r, 'h').ErrorStatus, 404);
      Check(PosEx('returned 404', Find(r, 'h').Error) > 0);
      Check(PosEx('"errorKind":"status"',
        VariantSaveJson(ToVariant(Find(r, 'h')))) > 0);
      // the last attempt is the one which is told
      before := length(fHttp.Calls);
      CheckEqual(Said('k2', '{"url":"https://example.test/b"}',
        '{"onError":"continue","retries":2,"retryDelay":0}'), 'status 404 3 h');
      CheckEqual(length(fHttp.Calls), before + 3);
      // what the node was given is not what it needs
      CheckEqual(Said('k3', '{"url":"file:///etc/passwd"}',
        '{"onError":"continue"}'), 'node 0 1 h');
      // a credential which is not stored
      CheckEqual(Said('k4', '{"url":"https://example.test/c",' +
        '"auth":"credential","credential":"nobody"}',
        '{"onError":"continue"}'), 'credential 0 1 h');
      // without an error output to follow, the node says it too
      g2 := TGraphDef.Create;
      try
        g2.AddNode('t', 'trigger.manual');
        g2.AddNode('h', 'http.request', '{"url":"https://example.test/d"}');
        g2.AddLink('t', 'out', 'h', 'in');
        r := Run(g2, 'k5', '');
      finally
        g2.Free;
      end;
      Check(Find(r, 'h').State = gnFailed);
      CheckEqual(Find(r, 'h').ErrorKind, 'status');
      CheckEqual(Find(r, 'h').ErrorStatus, 404);
      // a failure which the graph asked for
      g.Nodes[1].Kind := 'stop';
      CheckEqual(Said('k6', '{"mode":"fail the run","message":"enough"}',
        '{"onError":"continue"}'), 'raised 0 1 h');
      CheckEqual(Find(r, 'h').Error, 'enough');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Drafts;
var
  impl: TGraphService;
  svc: IGraphService;
  input: variant;

  function Graph(const aSaid: RawUtf8; const aKind: RawUtf8 = 'compose'): variant;
  var
    g: TGraphDef;
  begin
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('c', aKind, JsonEncode(['value', aSaid]));
      g.AddLink('t', 'out', 'c', 'in');
      result := g.ToVariant;
    finally
      g.Free;
    end;
  end;

  function Said(aRun: Int64): RawUtf8;
  var
    json: RawUtf8;
    w: PtrInt;
  begin
    Check(impl.WaitFor(aRun, 15000));
    json := VariantSaveJson(svc.Run(aRun));
    result := '?';
    for w := 1 to 4 do
      if PosEx(FormatUtf8('"output":"word%"', [w]), json) > 0 then
        FormatUtf8('word%', [w], result);
    if PosEx('"state":"completed"', json) = 0 then
      result := 'failed';
  end;

  function Written: RawUtf8;
  var
    loaded: variant;
    w: PtrInt;
  begin
    loaded := svc.Load('g');
    result := '?';
    for w := 1 to 4 do
      if PosEx(FormatUtf8('"value":"word%"', [w]),
           VariantSaveJson(loaded)) > 0 then
        FormatUtf8('word%', [w], result);
  end;

  function HasDraft: boolean;
  var
    list: variant;
  begin
    list := svc.List;
    result := _Safe(_Safe(list)^.Values[0])^.B['draft'];
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  try
    // a graph which nothing starts has one writing only
    svc.Save('g', Graph('word1'));
    Check(not HasDraft);
    CheckEqual(Written, 'word1');
    svc.Save('g', Graph('word2'));
    Check(not HasDraft);
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2');
    try
      svc.Publish('g');
      Check(false, 'nothing to publish');
    except
      on E: EGraph do
        Check(PosEx('nothing to publish', StringToUtf8(E.Message)) > 0);
    end;
    // once active, what is written is a draft
    svc.Activate('g', true);
    svc.Save('g', Graph('word2'));
    Check(not HasDraft, 'the same as what is published');
    svc.Save('g', Graph('word3'));
    Check(HasDraft);
    CheckEqual(Written, 'word3', 'who writes reads the draft');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2', 'triggers');
    CheckEqual(Said(svc.StartDraft('g', input, 0)), 'word3', 'who writes');
    CheckEqual(Said(svc.StartUpTo('g', input, 0, 'c')), 'word3');
    // forgotten
    svc.Discard('g');
    Check(not HasDraft);
    CheckEqual(Written, 'word2');
    CheckEqual(Said(svc.StartDraft('g', input, 0)), 'word2');
    // a draft which is not valid is not published
    svc.Save('g', Graph('word4', 'not.a.kind'));
    Check(HasDraft);
    try
      svc.Publish('g');
      Check(false, 'not valid');
    except
      on E: EGraph do
        Check(PosEx('Invalid graph', StringToUtf8(E.Message)) > 0);
    end;
    Check(HasDraft, 'kept');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word2');
    // published
    svc.Save('g', Graph('word3'));
    svc.Publish('g');
    Check(not HasDraft);
    CheckEqual(Written, 'word3');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word3');
    // nothing starts it any more: what was written is what it is
    svc.Save('g', Graph('word4'));
    Check(HasDraft);
    svc.Activate('g', false);
    Check(not HasDraft);
    CheckEqual(Written, 'word4');
    CheckEqual(Said(svc.Start('g', input, 0)), 'word4');
    // and active again, a draft again
    svc.Activate('g', true);
    svc.Save('g', Graph('word1'));
    Check(HasDraft);
    CheckEqual(Said(svc.Start('g', input, 0)), 'word4');
  finally
    svc := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

type
  /// stands for who reaches the providers of models
  TFakeProviders = class
  public
    Script: ILlmClient;
    Asked: integer;
    Kind, Url: RawUtf8;
    Key: SpiUtf8;
    function Client(const aKind, aUrl: RawUtf8; const aKey: SpiUtf8): ILlmClient;
  end;

function TFakeProviders.Client(const aKind, aUrl: RawUtf8;
  const aKey: SpiUtf8): ILlmClient;
begin
  inc(Asked);
  Kind := aKind;
  Url := aUrl;
  Key := aKey;
  result := Script;
end;

procedure TTestGraph.AgentProviders;
var
  impl: TGraphService;
  svc: IGraphService;
  vault: TStoredSecrets;
  keep: ISecretStore;
  own, usual: TScriptedClient;
  ownRef, usualRef: ILlmClient;
  providers: TFakeProviders;
  clients: TLlmClients;
  runner: TAgentRunner;
  stage: TAgentStage;
  real: THttpPort;
  port: IHttpPort;
  g: TGraphDef;
  input: variant;
  last: RawUtf8;

  function Run(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('a', g.ToVariant);
    id := svc.Start('a', input, 0);
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    Check(PosEx('sk-secret', last + VariantSaveJson(svc.Events(id, 0))) = 0,
      'the key is not told');
    result := _Safe(res)^.U['state'];
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  own := TScriptedClient.Create;
  ownRef := own;
  usual := TScriptedClient.Create;
  usualRef := usual;
  providers := TFakeProviders.Create;
  providers.Script := ownRef;
  runner := TAgentRunner.Create(usualRef);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage, nil, providers.Client);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetSecretFor('paid', 'sk-secret-1', 'api.anthropic.com');
    svc.SetSecret('free', 'sk-secret-2');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // the provider of the program, as before
    usual.Say('usual');
    CheckEqual(Run('{"model":"m","prompt":"one"}'), 'completed', last);
    CheckEqual(usual.Count, 1);
    CheckEqual(providers.Asked, 0);
    // a model on this computer: an address, and no key
    own.Say('local');
    CheckEqual(Run('{"model":"llama","prompt":"two",' +
      '"provider":"openai compatible",' +
      '"providerUrl":"http://127.0.0.1:11434/v1"}'), 'completed', last);
    CheckEqual(providers.Asked, 1);
    CheckEqual(providers.Kind, 'openai');
    CheckEqual(providers.Url, 'http://127.0.0.1:11434/v1');
    CheckEqual(providers.Key, '');
    CheckEqual(own.Count, 1);
    CheckEqual(usual.Count, 1, 'not the usual one');
    Check(PosEx('"answer":"local"', last) > 0, last);
    // the official address, with a key kept for it
    own.Say('paid');
    CheckEqual(Run('{"model":"big","prompt":"three","provider":"anthropic",' +
      '"providerKey":"paid"}'), 'completed', last);
    CheckEqual(providers.Kind, 'anthropic');
    CheckEqual(providers.Url, '');
    CheckEqual(providers.Key, 'sk-secret-1');
    // a key which is kept for another server is not given to this one
    CheckEqual(Run('{"model":"big","prompt":"four",' +
      '"provider":"openai compatible","providerUrl":"https://elsewhere.test/v1",' +
      '"providerKey":"paid"}'), 'failed', last);
    Check(PosEx('may not be sent', last) > 0, last);
    CheckEqual(providers.Asked, 2, 'nobody was asked');
    CheckEqual(Run('{"model":"big","prompt":"five",' +
      '"provider":"openai compatible","providerKey":"paid"}'), 'failed', last);
    CheckEqual(providers.Asked, 2);
    // what is not said, or said twice
    CheckEqual(Run('{"model":"m","prompt":"six",' +
      '"providerUrl":"http://127.0.0.1:1/v1"}'), 'failed', last);
    Check(PosEx('does not say which', last) > 0, last);
    CheckEqual(Run('{"model":"m","prompt":"seven","provider":"anthropic",' +
      '"program":"claude"}'), 'failed', last);
    Check(PosEx('it has no provider', last) > 0, last);
    CheckEqual(Run('{"model":"m","prompt":"eight",' +
      '"provider":"openai compatible","providerUrl":"file:///etc/passwd"}'),
      'failed', last);
    CheckEqual(own.Count, 2);
    CheckEqual(usual.Count, 1);
    // who makes the clients: the same one for the same provider, and an
    // address which may not be called is refused
    clients := TLlmClients.Create;
    real := THttpPort.Create(5000);
    port := real;
    try
      clients.OnUrl := real.Check;
      Check(clients.Client('openai', '', 'k1') =
        clients.Client('openai', '', 'k1'));
      Check(clients.Client('openai', '', 'k1') <>
        clients.Client('openai', '', 'k2'));
      Check(clients.Client('anthropic', '', 'k1') <>
        clients.Client('openai', '', 'k1'));
      try
        clients.Client('openai', 'http://127.0.0.1:11434/v1', '');
        Check(false, 'a local address is not allowed by default');
      except
        on E: Exception do
          Check(PosEx('local address', StringToUtf8(E.Message)) > 0);
      end;
      real.Reach := hrLocal;
      Check(clients.Client('openai', 'http://127.0.0.1:11434/v1', '') <> nil);
      try
        clients.Client('other', '', '');
        Check(false, 'an unknown kind');
      except
        on E: Exception do
          ;
      end;
    finally
      clients.Free;
      port := nil;
    end;
  finally
    g.Free;
    svc := nil;
    keep := nil;
    FreeAndNil(fRegistry);
    stage.Free;
    runner.Free;
    providers.Free;
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Speech;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  root: TFileName;
  sound, body: RawByteString;
  before: integer;
  o: PDocVariantData;
begin
  root := Executable.ProgramFilePath + 'graphspeech';
  DirectoryDelete(root + PathDelim + 'sub', FILES_ALL, true);
  DirectoryDelete(root, FILES_ALL, true);
  Open;
  try
    RegisterPortNodes(fRegistry, nil, root, fHttp);
    Check(fRegistry.Find('speech') <> nil);
    g := TGraphDef.Create;
    try
      sound := 'RIFF'#0#1#2#255#254#0'WAVEfmt ';
      fHttp.Body := sound;
      fHttp.Head := 'Content-Type: audio/wav';
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"who\":\"Ada\"}"}');
      g.AddNode('s', 'speech', '{"url":"http://voices.test:8092/",' +
        '"text":"Bonjour {{in.who}}","voice":"ff_siwis","path":"sub/said.wav"}');
      g.AddLink('t', 'out', 's', 'in');
      r := Run(g, 's1', '');
      Check(GraphSucceeded(r), Find(r, 's').Error);
      CheckEqual(fHttp.Calls[high(fHttp.Calls)].Method, 'POST');
      CheckEqual(fHttp.Calls[high(fHttp.Calls)].Url,
        'http://voices.test:8092/v1/audio/speech');
      body := fHttp.Calls[high(fHttp.Calls)].Body;
      Check(PosEx('"input":"Bonjour Ada"', body) > 0, body);
      Check(PosEx('"voice":"ff_siwis"', body) > 0, body);
      Check(PosEx('"response_format":"wav"', body) > 0, body);
      Check(PosEx('"model"', body) = 0, 'what is not said is not sent');
      Check(PosEx('"speed"', body) = 0);
      Check(PosEx('"language"', body) = 0);
      o := _Safe(Find(r, 's').Output);
      CheckEqual(o^.U['path'], 'sub/said.wav');
      CheckEqual(o^.I['bytes'], length(sound));
      CheckEqual(o^.U['type'], 'audio/wav');
      body := StringFromFile(root + PathDelim + 'sub' + PathDelim + 'said.wav');
      Check(body = sound, 'the sound is written as it came');
      // an address which already says where, and what else may be asked
      g.Nodes[1].Params := _JsonFast('{"url":"https://api.voices.test/v1",' +
        '"text":"Hello","voice":"vivian","model":"big","language":"English",' +
        '"speed":"1.5","format":"mp3","path":"hello.mp3"}');
      r := Run(g, 's2', '');
      Check(GraphSucceeded(r), Find(r, 's').Error);
      CheckEqual(fHttp.Calls[high(fHttp.Calls)].Url,
        'https://api.voices.test/v1/audio/speech');
      body := fHttp.Calls[high(fHttp.Calls)].Body;
      Check(PosEx('"model":"big"', body) > 0, body);
      Check(PosEx('"language":"English"', body) > 0, body);
      Check(PosEx('"speed":1.5', body) > 0, body);
      Check(PosEx('"response_format":"mp3"', body) > 0, body);
      // a server which refuses
      fHttp.Status := 500;
      fHttp.Body := 'no such voice';
      g.Nodes[1].Params := _JsonFast('{"url":"http://voices.test:8092",' +
        '"text":"Bonjour","path":"no.wav"}');
      r := Run(g, 's3', '');
      Check(Find(r, 's').State = gnFailed);
      CheckEqual(Find(r, 's').ErrorKind, 'status');
      CheckEqual(Find(r, 's').ErrorStatus, 500);
      Check(PosEx('returned 500: no such voice', Find(r, 's').Error) > 0);
      Check(not FileExists(root + PathDelim + 'no.wav'));
      // what is refused before the server is asked
      fHttp.Status := 200;
      fHttp.Body := sound;
      before := length(fHttp.Calls);
      g.Nodes[1].Params := _JsonFast('{"url":"http://voices.test:8092",' +
        '"text":"Bonjour","path":"../out.wav"}');
      r := Run(g, 's4', '');
      Check(Find(r, 's').State = gnFailed);
      g.Nodes[1].Params := _JsonFast('{"url":"http://voices.test:8092",' +
        '"text":"  ","path":"a.wav"}');
      r := Run(g, 's5', '');
      Check(Find(r, 's').State = gnFailed);
      Check(PosEx('No text to say', Find(r, 's').Error) > 0);
      g.Nodes[1].Params := _JsonFast('{"url":"file:///c:/x",' +
        '"text":"Bonjour","path":"a.wav"}');
      r := Run(g, 's6', '');
      Check(Find(r, 's').State = gnFailed);
      CheckEqual(length(fHttp.Calls), before, 'nobody was asked');
      // a server which gives nothing
      fHttp.Body := '';
      g.Nodes[1].Params := _JsonFast('{"url":"http://voices.test:8092",' +
        '"text":"Bonjour","path":"a.wav"}');
      r := Run(g, 's7', '');
      Check(Find(r, 's').State = gnFailed);
      CheckEqual(Find(r, 's').ErrorKind, 'tool');
    finally
      g.Free;
    end;
  finally
    Close;
    DirectoryDelete(root + PathDelim + 'sub', FILES_ALL, true);
    DirectoryDelete(root, FILES_ALL, true);
  end;
end;

type
  TFakeModels = class
  public
    Asked: integer;
    Name: RawUtf8;
    Gpu: boolean;
    Script: ILlmClient;
    function Names: TRawUtf8DynArray;
    function Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
  end;

function TFakeModels.Names: TRawUtf8DynArray;
begin
  result := nil;
  SetLength(result, 2);
  result[0] := 'big.gguf';
  result[1] := 'small.gguf';
end;

function TFakeModels.Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
begin
  inc(Asked);
  Name := aName;
  Gpu := aGpu;
  result := Script;
end;

procedure TTestGraph.AgentLocalModels;
var
  impl: TGraphService;
  svc: IGraphService;
  own, usual: TScriptedClient;
  ownRef, usualRef: ILlmClient;
  models: TFakeModels;
  clients: TLlmClients;
  native: TNativeModels;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input, offered: variant;
  last: RawUtf8;
  folder: TFileName;
  names: TRawUtf8DynArray;

  function Run(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('a', g.ToVariant);
    id := svc.Start('a', input, 0);
    Check(impl.WaitFor(id, 15000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    result := _Safe(res)^.U['state'];
  end;

  procedure Refused(const aName: RawUtf8);
  begin
    try
      native.Client(aName, false);
      Check(false, aName);
    except
      on ENativeModels do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  own := TScriptedClient.Create;
  ownRef := own;
  usual := TScriptedClient.Create;
  usualRef := usual;
  models := TFakeModels.Create;
  models.Script := ownRef;
  clients := TLlmClients.Create;
  clients.OnNative := models.Client;
  runner := TAgentRunner.Create(usualRef);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage, nil, clients.Client, models.Names);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent');
    g.AddLink('t', 'out', 'a', 'in');
    // what the editor offers
    offered := svc.FieldChoices('agent', 'localModel', _JsonFast('{}'));
    CheckEqual(_Safe(offered)^.Count, 2);
    CheckEqual(_Safe(_Safe(offered)^.Values[1])^.U['value'], 'small.gguf');
    // a model of this computer, on the processor
    own.Say('from here');
    CheckEqual(Run('{"prompt":"one","provider":"this computer",' +
      '"localModel":"small.gguf"}'), 'completed', last);
    CheckEqual(models.Asked, 1);
    CheckEqual(models.Name, 'small.gguf');
    Check(not models.Gpu);
    CheckEqual(own.Count, 1);
    CheckEqual(usual.Count, 0, 'the usual provider was not asked');
    Check(PosEx('from here', last) > 0, last);
    // and on the graphics card
    own.Say('faster');
    CheckEqual(Run('{"prompt":"two","provider":"this computer",' +
      '"localModel":"big.gguf","localDevice":"gpu"}'), 'completed', last);
    CheckEqual(models.Name, 'big.gguf');
    Check(models.Gpu);
    // what makes no sense is refused before any model is loaded
    CheckEqual(Run('{"prompt":"x","provider":"this computer"}'), 'failed');
    Check(PosEx('has no model', last) > 0, last);
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf","providerUrl":"http://a.test"}'), 'failed');
    Check(PosEx('no address', last) > 0, last);
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf","program":"claude"}'), 'failed');
    CheckEqual(Run('{"model":"m","prompt":"x","provider":"anthropic",' +
      '"localModel":"small.gguf"}'), 'failed');
    Check(PosEx('another provider', last) > 0, last);
    CheckEqual(models.Asked, 2, 'no model was asked for them');
    // who has no model says so
    clients.OnNative := nil;
    CheckEqual(Run('{"prompt":"x","provider":"this computer",' +
      '"localModel":"small.gguf"}'), 'failed');
    Check(PosEx('No model of this computer', last) > 0, last);
    // the folder of models: only its own GGUF files, by their name
    folder := Executable.ProgramFilePath + 'graphmodels';
    DirectoryDelete(folder, FILES_ALL, true);
    ForceDirectories(folder);
    FileFromString('x', folder + PathDelim + 'b.gguf');
    FileFromString('x', folder + PathDelim + 'A.gguf');
    FileFromString('x', folder + PathDelim + 'notes.txt');
    native := TNativeModels.Create(folder);
    try
      names := native.Names;
      CheckEqual(length(names), 2);
      CheckEqual(names[0], 'A.gguf');
      CheckEqual(names[1], 'b.gguf');
      Refused('');
      Refused('notes.txt');
      Refused('missing.gguf');
      Refused('..\b.gguf');
      Refused('../b.gguf');
      Refused('sub/b.gguf');
      Refused('c:b.gguf');
      Refused('.gguf');
    finally
      native.Free;
      DirectoryDelete(folder, FILES_ALL, true);
    end;
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    clients.Free;
    models.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.SharedBudget;
var
  impl: TGraphService;
  svc: IGraphService;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input, res: variant;
  id: Int64;
  i: integer;
  nodes: RawUtf8;
begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  // 0.002 for each answer
  runner.Prices.Add('*', 1, 10);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    impl.Concurrency := 2;
    // two agents at the same time, which would never stop by themselves
    for i := 1 to 40 do
      script.Call('list_files', '{}');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a1', 'agent', '{"model":"m","prompt":"one","maxTurns":"20"}');
    g.AddNode('a2', 'agent', '{"model":"m","prompt":"two","maxTurns":"20"}');
    g.AddLink('t', 'out', 'a1', 'in');
    g.AddLink('t', 'out', 'a2', 'in');
    g.Settings := _JsonFast('{"maxUsd":0.005}');
    svc.Save('pair', g.ToVariant);
    id := svc.Start('pair', input, 0);
    Check(impl.WaitFor(id, 20000));
    res := svc.Run(id);
    nodes := VariantSaveJson(res);
    CheckEqual(_Safe(res)^.U['state'], 'failed', nodes);
    Check(PosEx('budget', nodes) > 0, nodes);
    // 0.005 is three answers: each agent may end the answer it was in
    Check(script.Count >= 3, 'the budget was used');
    Check(script.Count <= 4, 'and both agents stopped on it');
    Check(_Safe(res)^.D['usd'] <= 0.008 + 1e-9, nodes);
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.ApprovalInCalledGraph;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input, run: variant;
  id: Int64;
  asks: PDocVariantData;
  first, events: RawUtf8;

  function Asked(aRun: Int64; aCount: integer): boolean;
  var
    n: integer;
  begin
    for n := 1 to 100 do
    begin
      run := svc.Run(aRun);
      asks := _Safe(_Safe(run)^.Value['approvals']);
      result := asks^.Count = aCount;
      if result then
        exit;
      SleepHiRes(50);
    end;
  end;

begin
  Open;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // the graph which is called asks
    g.AddNode('t', 'trigger.manual');
    g.AddNode('ask', 'approval', '{"message":"Keep {{in.n}}?"}');
    g.AddNode('yes', 'test.echo', '{"text":"kept {{in.value.n}}"}');
    g.AddNode('no', 'test.echo', '{"text":"dropped {{in.value.n}}: {{in.note}}"}');
    g.AddLink('t', 'out', 'ask', 'in');
    g.AddLink('ask', 'approved', 'yes', 'in');
    g.AddLink('ask', 'rejected', 'no', 'in');
    svc.Save('kid', g.ToVariant);
    // called once
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"n\":7}"}');
    g.AddNode('call', 'graph.run', '{"graph":"kid","input":"{{in}}"}');
    g.AddLink('t', 'out', 'call', 'in');
    svc.Save('caller', g.ToVariant);
    id := svc.Start('caller', input, 0);
    Check(Asked(id, 1), 'the question went up to the run');
    CheckEqual(_Safe(asks^.Values[0])^.U['id'], 'call/ask');
    CheckEqual(_Safe(asks^.Values[0])^.U['message'], 'Keep 7?');
    svc.Decide(id, 'call/ask', true, '');
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    Check(PosEx('kept 7', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    events := VariantSaveJson(svc.Events(id, 0));
    Check(PosEx('"id":"call/ask"', events) > 0, events);
    // called for each item, one after the other: each one asks
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual',
      '{"payload":"{\"list\":[{\"n\":1},{\"n\":2}]}"}');
    g.AddNode('each', 'graph.run',
      '{"graph":"kid","input":"{{in.list}}","mode":"for each item"}');
    g.AddLink('t', 'out', 'each', 'in');
    svc.Save('several', g.ToVariant);
    impl.Concurrency := 1;
    id := svc.Start('several', input, 0);
    Check(Asked(id, 1));
    first := _Safe(asks^.Values[0])^.U['id'];
    CheckEqual(first, 'each#0/ask');
    svc.Decide(id, first, true, '');
    Check(Asked(id, 1));
    if asks^.Count = 1 then
    begin
      CheckEqual(_Safe(asks^.Values[0])^.U['id'], 'each#1/ask');
      svc.Decide(id, 'each#1/ask', false, 'too many');
    end;
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    Check(PosEx('kept 1', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    Check(PosEx('dropped 2: too many', VariantSaveJson(run)) > 0);
    // a question which nobody answers stops with its run
    id := svc.Start('caller', input, 0);
    Check(Asked(id, 1));
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    Check(_Safe(svc.Run(id))^.U['state'] <> 'completed');
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

procedure TTestGraph.PruneSessions;
var
  impl: TGraphService;
  svc: IGraphService;
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  stage: TAgentStage;
  g: TGraphDef;
  input: variant;
  one, two: Int64;
  s: TOrmAgentSession;

  function SessionOf(aRun: Int64): Int64;
  var
    nodes: PDocVariantData;
    n: integer;
  begin
    result := 0;
    nodes := _Safe(_Safe(svc.Run(aRun))^.Value['nodes']);
    for n := 0 to nodes^.Count - 1 do
      if _Safe(nodes^.Values[n])^.U['id'] = 'a' then
        result := _Safe(_Safe(nodes^.Values[n])^.Value['output'])^.I['session'];
  end;

  function Known(aSession: Int64): boolean;
  begin
    s := fDb.Sessions.Load(aSession);
    result := s <> nil;
    s.Free;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  stage := TAgentStage.Create(runner, fDb.Trees, fDb.Sessions);
  RegisterBaseNodes(fRegistry, nil, stage);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'agent', '{"model":"m","prompt":"work"}');
    g.AddLink('t', 'out', 'a', 'in');
    svc.Save('talk', g.ToVariant);
    script.Say('first');
    one := svc.Start('talk', input, 0);
    Check(impl.WaitFor(one, 10000));
    script.Say('second');
    two := svc.Start('talk', input, 0);
    Check(impl.WaitFor(two, 10000));
    one := SessionOf(one);
    two := SessionOf(two);
    Check(one <> 0);
    Check(two <> 0);
    Check(one <> two);
    Check(Known(one));
    Check(Known(two));
    // the session of a run goes with it
    CheckEqual(svc.Prune(1), 1);
    Check(not Known(one), 'forgotten with its run');
    Check(Known(two), 'the run which is kept keeps its own');
  finally
    g.Free;
    svc := nil;
    stage.Free;
    runner.Free;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.CredentialEdit;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  json, value: SpiUtf8;
  hosts: RawUtf8;

  function Stored(const aName, aMember: RawUtf8): RawUtf8;
  begin
    result := '';
    if vault.GetCredential(aName, json, hosts) then
      result := _Safe(_Json(json, JSON_FAST))^.U[aMember];
  end;

  procedure Refused(const aFields, aHosts: RawUtf8);
  begin
    try
      vault.PutCredential('mail', aFields, aHosts);
      Check(false, aFields);
    except
      on EGraph do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me",' +
      '"clientSecret":"cs-1","refreshToken":"rt-1","scope":"read"}',
      'api.example.org');
    // what is not secret is changed, what is secret is kept
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"scope":"read","authUrl":"https://auth.example.org/ask"}',
      'api.example.org');
    CheckEqual(Stored('mail', 'clientId'), 'me-2');
    CheckEqual(Stored('mail', 'authUrl'), 'https://auth.example.org/ask');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-1');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // an empty secret is one which is not given
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"clientSecret":"","refreshToken":"","scope":"read"}', 'api.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-1');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // a secret which is given replaces the stored one
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"clientSecret":"cs-2","scope":"read"}', 'api.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-2');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // another scope needs another consent: the client is kept, not its token
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"scope":"read write"}', 'api.example.org');
    CheckEqual(Stored('mail', 'scope'), 'read write');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-2');
    CheckEqual(Stored('mail', 'refreshToken'), '');
    Check(not _Safe(_Safe(vault.Credentials)^.Values[0])^.B['renewable']);
    // a kept secret never follows to other servers
    Refused('{"kind":"oauth2","tokenUrl":"https://evil.example.net/token",' +
      '"clientId":"me-2","scope":"read write"}', 'api.example.org');
    Refused('{"kind":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me-2","scope":"read write"}', 'api.example.org,evil.example.net');
    Refused('{"kind":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me-2","scope":"read write"}', '');
    CheckEqual(Stored('mail', 'tokenUrl'), 'https://auth.example.org/token');
    CheckEqual(hosts, 'api.example.org', 'nothing was written');
    // with its secrets given again, anything changes
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://other.example.org/token","clientId":"me-3",' +
      '"clientSecret":"cs-3","refreshToken":"rt-3"}', 'other.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-3');
    CheckEqual(hosts, 'other.example.org');
    // another kind keeps nothing
    Refused('{"kind":"bearer"}', 'other.example.org');
    vault.PutCredential('mail', '{"kind":"bearer","token":"tok-1"}',
      'other.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), '');
    // a bearer token is kept when only its note of servers is the same
    vault.PutCredential('mail', '{"kind":"bearer"}', 'other.example.org');
    CheckEqual(Stored('mail', 'token'), 'tok-1');
    Refused('{"kind":"bearer"}', 'elsewhere.example.org');
    // a plain secret may go to fewer servers with the value it had
    vault.Put('KEY', 'v-1', 'a.example.org, b.example.org');
    vault.Put('KEY', '', 'a.example.org');
    Check(vault.Get('KEY', value, @hosts));
    CheckEqual(value, 'v-1');
    CheckEqual(hosts, 'a.example.org');
    try
      vault.Put('KEY', '', 'b.example.org');
      Check(false, 'another server');
    except
      on EGraph do
        ;
    end;
    try
      vault.Put('KEY', '', '');
      Check(false, 'any server');
    except
      on EGraph do
        ;
    end;
    Check(vault.Get('KEY', value, @hosts));
    CheckEqual(hosts, 'a.example.org', 'nothing was written');
    vault.Put('ANYWHERE', 'v-2', '');
    vault.Put('ANYWHERE', '', 'x.example.org');
    Check(vault.Get('ANYWHERE', value, @hosts));
    CheckEqual(value, 'v-2');
    CheckEqual(hosts, 'x.example.org');
    try
      vault.Put('NEVER_STORED', '', '');
      Check(false, 'no value');
    except
      on EGraph do
        ;
    end;
    FillZero(value);
    keep := nil;
  finally
    FillZero(json);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Roles;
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
    CheckEqual(length(GraphRoleMethods(grViewer)), 11);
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

procedure TTestGraph.Rekey;
const
  OLD_KEY = 'the first master key 0123';
  NEW_KEY = 'another master key 4567';
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  value, json: SpiUtf8;
  hosts: RawUtf8;
  raw: RawByteString;

  procedure Reopen(const aKey: RawUtf8);
  begin
    keep := nil;
    vault := TStoredSecrets.Create(fDb.Graphs, aKey, nil);
    keep := vault;
  end;

begin
  fDb := THarnessDatabase.Create('');
  try
    Reopen(OLD_KEY);
    vault.Put('API_KEY', 'value-one', '');
    vault.Put('BOUND', 'value-two', 'api.example.org');
    vault.PutCredential('mail', '{"kind":"bearer","token":"tok-777"}',
      'mail.example.org');
    // what makes no sense changes nothing
    try
      vault.Rekey('short');
      Check(false, 'short');
    except
      on EGraph do
        ;
    end;
    try
      vault.Rekey(OLD_KEY);
      Check(false, 'the same');
    except
      on EGraph do
        ;
    end;
    CheckEqual(vault.Rekey(NEW_KEY), 3);
    // this process goes on with the new key
    Check(vault.Get('API_KEY', value, nil));
    CheckEqual(value, 'value-one');
    vault.Put('LATER', 'value-three', '');
    // another process needs the new key: the old one reads nothing
    Reopen(OLD_KEY);
    Check(not vault.Get('API_KEY', value, nil));
    Check(not vault.GetCredential('mail', json, hosts));
    Reopen(NEW_KEY);
    Check(vault.Get('API_KEY', value, nil));
    CheckEqual(value, 'value-one');
    Check(vault.Get('BOUND', value, @hosts));
    CheckEqual(value, 'value-two');
    CheckEqual(hosts, 'api.example.org', 'its servers are still sealed with it');
    Check(vault.Get('LATER', value, nil));
    CheckEqual(value, 'value-three');
    Check(vault.GetCredential('mail', json, hosts));
    Check(PosEx('tok-777', json) > 0);
    CheckEqual(hosts, 'mail.example.org');
    // one row which the present key can not read: nothing is changed
    Check(fDb.Graphs.LoadSecret('BOUND', raw));
    raw[length(raw)] := AnsiChar(ord(raw[length(raw)]) xor 1);
    fDb.Graphs.SaveSecret('BOUND', raw);
    try
      vault.Rekey(OLD_KEY);
      Check(false, 'a row which is not read');
    except
      on E: EGraph do
        Check(PosEx('nothing was changed', StringToUtf8(E.Message)) > 0);
    end;
    Reopen(NEW_KEY);
    Check(vault.Get('API_KEY', value, nil), 'still the key which was there');
    CheckEqual(value, 'value-one');
    // without a key there is nothing to change
    Reopen('');
    try
      vault.Rekey(NEW_KEY);
      Check(false, 'no key');
    except
      on EGraph do
        ;
    end;
    keep := nil;
  finally
    FillZero(value);
    FillZero(json);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraph.Sound;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  root: TFileName;
  wav: RawByteString;
  n: cardinal;

  procedure Add32(aValue: cardinal);
  begin
    Append(wav, @aValue, 4);
  end;

begin
  // one second of silence: 8000 Hz, 8 bits, one channel
  wav := 'RIFF';
  Add32(36 + 8000);
  Append(wav, 'WAVEfmt ');
  Add32(16);
  Add32($00010001);
  Add32(8000);
  Add32(8000);
  Add32($00080001);
  Append(wav, 'data');
  Add32(8000);
  n := length(wav);
  SetLength(wav, n + 8000);
  FillCharFast(PByteArray(wav)[n], 8000, 128);
  CheckSame(WavSeconds(wav), 1);
  CheckSame(WavSeconds(copy(wav, 1, 44 + 4000)), 0.5, 1e-9, 'what is there');
  CheckSame(WavSeconds('not a sound'), 0);
  CheckSame(WavSeconds(''), 0);
  CheckSame(WavSeconds('RIFF' + #0#0#0#0 + 'WAVEdata' + #8#0#0#0 +
    '12345678901234567890123456789012'), 0, 1e-9, 'no format');
  root := Executable.ProgramFilePath + 'graphsound';
  DirectoryDelete(root, FILES_ALL, true);
  ForceDirectories(root);
  Open;
  try
    RegisterSoundNodes(fRegistry, '');
    Check(fRegistry.Find('sound.play') = nil, 'no folder, no kind');
    RegisterSoundNodes(fRegistry, root);
    Check(fRegistry.Find('sound.play') <> nil);
    FileFromString('not a sound', root + PathDelim + 'note.txt');
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('p', 'sound.play', '{"path":"missing.wav"}');
      g.AddLink('t', 'out', 'p', 'in');
      // what is refused before anything is played
      r := Run(g, 'p1', '');
      Check(Find(r, 'p').State = gnFailed);
      Check(PosEx('There is no file', Find(r, 'p').Error) > 0);
      g.Nodes[1].Params := _JsonFast('{"path":"note.txt"}');
      r := Run(g, 'p2', '');
      Check(Find(r, 'p').State = gnFailed);
      Check(PosEx('not a WAV sound', Find(r, 'p').Error) > 0);
      g.Nodes[1].Params := _JsonFast('{"path":"{\"status\":200,\"body\":{}}"}');
      r := Run(g, 'p4', '');
      Check(Find(r, 'p').State = gnFailed);
      Check(PosEx('is not one', Find(r, 'p').Error) > 0, 'a value is not a path');
      g.Nodes[1].Params := _JsonFast('{"path":"../note.txt"}');
      r := Run(g, 'p3', '');
      Check(Find(r, 'p').State = gnFailed);
    finally
      g.Free;
    end;
  finally
    Close;
    DirectoryDelete(root, FILES_ALL, true);
  end;
end;

procedure TTestGraph.Owners;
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
  def, input, calls: variant;
  id: Int64;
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
    // what an editor writes is its own
    svc[EDITH].Save('hers', def);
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
    for i := ERIC to VERA do
      Check(VarIsEmptyOrNull(svc[i].Run(id)), NAMES[i]);
    Check(Refused(ERIC, 4, '', 'Unknown run'), 'events');
    Check(Refused(OMAR, 5, '', 'Unknown run'), 'stop');
    Check(Refused(ERIC, 9, '', 'Unknown run'), 'a run of hers again');
    // a graph does not execute what its writer does not see
    calls := Calling('hers');
    Check(Refused(ERIC, 6, 'his', 'calls an unknown graph'), 'call');
    calls := Calling('{{in.name}}');
    Check(Refused(ERIC, 6, 'his', 'should name the graph'), 'a computed name');
    svc[ADAM].Save('any', calls);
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

procedure TTestGraph.UsersLive;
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

procedure TTestGraph.Trimming;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  input: variant;
  long, id: Int64;
  i: integer;
begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    svc.Save('short', g.ToVariant);
    g.AddNode('e', 'test.echo', '{"text":"x"}');
    g.AddLink('t', 'out', 'e', 'in');
    svc.Save('long', g.ToVariant);
    g.Nodes[1].Params := _JsonFast('{"text":"boom"}');
    g.Settings := _JsonFast('{"onFailure":"short"}');
    svc.Save('bad', g.ToVariant);
    // the oldest run ends while its listener is slow, and others are started
    fSlowService := impl;
    impl.OnWake := SlowWake;
    fEcho.DelayMs := 200;
    long := svc.Start('long', input, 0);
    fSlowRun := long;
    fEcho.DelayMs := 0;
    for i := 1 to 21 do
    begin
      id := svc.Start('short', input, 0);
      Check(impl.WaitFor(id, 10000));
    end;
    Check(impl.WaitFor(long, 10000));
    for i := 1 to 3 do
    begin
      id := svc.Start('short', input, 0);
      Check(impl.WaitFor(id, 10000));
    end;
    CheckEqual(_Safe(svc.Run(long))^.U['state'], 'completed');
    // a failed run which starts another one, with many finished runs
    fSlowRun := 0;
    fEcho.FailText := 'boom';
    for i := 1 to 3 do
    begin
      id := svc.Start('bad', input, 0);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(svc.Run(id))^.U['state'], 'failed');
    end;
    fEcho.FailText := '';
    id := svc.Start('short', input, 0);
    Check(impl.WaitFor(id, 10000));
  finally
    g.Free;
    // the service waits for its runs, and for what they tell
    svc := nil;
    fSlowService := nil;
    Close;
  end;
end;

procedure TTestGraph.Review;
var
  g, kid: TGraphDef;
  r: TGraphNodeResultDynArray;
  scope, v, input: variant;
  n: integer;
  impl: TGraphService;
  svc: IGraphService;
  id: Int64;

  function Refused(aKind: TNodeFieldKind; const aText: RawUtf8): boolean;
  var
    res, value: variant;
  begin
    result := false;
    RawUtf8ToVariant(aText, value);
    try
      res := ExpandField(aKind, value, scope);
    except
      on EGraph do
        result := true;
    end;
  end;

begin
  Open;
  g := TGraphDef.Create;
  kid := TGraphDef.Create;
  try
    // a pinned node with several outputs follows the one it is told
    g.AddNode('t', 'trigger.manual');
    g.AddNode('c', 'condition', '{"value":"a","operator":"equals","operand":"a"}');
    g.AddNode('yes', 'test.echo', '{"text":"yes"}');
    g.AddNode('no', 'test.echo', '{"text":"no"}');
    g.AddLink('t', 'out', 'c', 'in');
    g.AddLink('c', 'true', 'yes', 'in');
    g.AddLink('c', 'false', 'no', 'in');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1}}');
    Check(ValidateGraph(g, fRegistry) <> nil, 'a pin without its output');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1},"pinRoute":"maybe"}');
    Check(ValidateGraph(g, fRegistry) <> nil, 'a pin to an unknown output');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1},"pinRoute":"false"}');
    CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
    r := Run(g, 'pinned', '');
    Check(Find(r, 'yes').State = gnSkipped, 'not both outputs');
    Check(Find(r, 'no').State = gnCompleted);
    // disabled with several outputs: none is followed
    g.Nodes[1].Settings := _JsonFast('{"disabled":true}');
    r := Run(g, 'off', '');
    Check(Find(r, 'yes').State = gnSkipped);
    Check(Find(r, 'no').State = gnSkipped);
    // a disabled trigger starts nothing
    g.Nodes[1].Settings := _JsonFast('{}');
    g.Nodes[0].Settings := _JsonFast('{"disabled":true}');
    r := Run(g, 'notrigger', '');
    Check(Find(r, 'c').State = gnSkipped, 'a disabled trigger fired');
    Check(Find(r, 'yes').State = gnSkipped);
    // nor does a pinned trigger which is not the one which fired
    g.Nodes[0].Settings := _JsonFast('{"pin":{"a":1}}');
    r := Run(g, 'othertrigger', '{"_trigger":"another"}');
    Check(Find(r, 'c').State = gnSkipped, 'a pinned trigger fired');
    r := Run(g, 'thistrigger', '{"_trigger":"t"}');
    Check(Find(r, 'yes').State = gnCompleted);
    // what started a graph does not stop the graphs it calls
    kid.AddNode('start', 'trigger.manual');
    kid.AddNode('e', 'test.echo', '{"text":"kid {{in.n}}"}');
    kid.AddLink('start', 'out', 'e', 'in');
    fDb.Graphs.SaveGraph('kid', kid.ToJson);
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('hook', 'trigger.manual');
    g.AddNode('sub', 'graph.run', '{"graph":"kid"}');
    g.AddLink('hook', 'out', 'sub', 'in');
    r := Run(g, 'caller', '{"_trigger":"hook","n":4}');
    Check(Find(r, 'sub').State = gnCompleted);
    CheckEqual(_Safe(Find(r, 'sub').Output)^.U['text'], 'kid 4');
    // a failure which continues is tried again by the next execution
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"boom"}');
    g.AddNode('h', 'test.echo', '{"text":"handled {{in.message}}"}');
    g.AddNode('after', 'test.echo', '{"text":"after"}');
    g.AddLink('t', 'out', 'e', 'in');
    g.AddLink('e', 'error', 'h', 'in');
    g.AddLink('e', 'out', 'after', 'in');
    g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
    fEcho.FailText := 'boom';
    r := Run(g, 'again', '');
    CheckEqual(Find(r, 'e').Route, 'error');
    Check(Find(r, 'e').Error <> '', 'a failure which continues is shown');
    Check(Find(r, 'h').State = gnCompleted);
    Check(Find(r, 'after').State = gnSkipped);
    fEcho.FailText := '';
    n := fEcho.Count;
    r := Run(g, 'again', '');
    CheckEqual(Find(r, 'e').Route, '', 'tried again');
    CheckEqual(Find(r, 'e').Error, '');
    Check(Find(r, 'after').State = gnCompleted);
    Check(Find(r, 'h').State = gnSkipped);
    CheckEqual(fEcho.Count, n + 2);
    // changing what a failure does runs nothing again
    g.Nodes[1].Settings := _JsonFast('{"onError":"stop"}');
    g.Links[1].SourcePort := 'out';
    n := fEcho.Count;
    r := Run(g, 'again', '');
    Check(Find(r, 'e').Resumed, 'onError is not a reason to run again');
    CheckEqual(fEcho.Count, n, 'nothing again');
    // a parameter without a value is a failure which continues too
    g.Links[1].SourcePort := 'error';
    g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
    g.Nodes[1].Params := _JsonFast('{"text":"{{in.missing}}"}');
    r := Run(g, 'novalue', '');
    CheckEqual(Find(r, 'e').Route, 'error');
    Check(Find(r, 'h').State = gnCompleted, 'the error branch is followed');
    Check(PosEx('has no value', _Safe(Find(r, 'h').Output)^.U['text']) > 0);
    // what looks like JSON and is not is refused, not filled as a text
    scope := _JsonFast('{"in":{"n":"1,\"admin\":true","p":"../../admin?x=1",' +
      '"u":"https://other.example.org/a?b=1","a":"q?z","m":"GET\r\nX-A: 1"}}');
    // a value out of quotes is one value, whatever it contains
    RawUtf8ToVariant('{"n":{{in.n}},"t":"a {{in.n}}"}', v);
    v := ExpandField(nfJson, v, scope);
    CheckEqual(_Safe(v)^.Count, 2, 'no member from a value');
    CheckEqual(_Safe(v)^.U['n'], '1,"admin":true');
    CheckEqual(_Safe(v)^.U['t'], 'a 1,"admin":true');
    Check(Refused(nfJson, '{"n":"{{in.n}}",}'));
    Check(not Refused(nfJson, '{"n":"{{in.n}}"}'));
    Check(not Refused(nfJson, 'plain {{in.a}}'));
    // a value does not leave its place in the path of an URL
    RawUtf8ToVariant('https://x.example.org/users/{{in.p}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://x.example.org/users/..%2F..%2Fadmin%3Fx%3D1');
    RawUtf8ToVariant('https://x.example.org/{{in.a}}/y?k={{in.a}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://x.example.org/q%3Fz/y?k=q%3Fz');
    // but a whole URL may come from a value
    RawUtf8ToVariant('{{in.u}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://other.example.org/a?b=1');
    // a choice is one of its choices
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"m\":\"GET\\r\\nX-A: 1\"}"}');
    g.AddNode('c', 'condition', '{"value":"a","operator":"{{in.m}}","operand":"a"}');
    g.AddLink('t', 'out', 'c', 'in');
    r := Run(g, 'choice', '');
    Check(Find(r, 'c').State = gnFailed, 'a choice out of its list');
    // the budget of the service is not raised by a graph
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
    try
      impl.MaxUsd := 1;
      impl.Concurrency := 1;
      fEcho.Usd := 1;
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('e1', 'test.echo', '{"text":"1"}');
      g.AddNode('e2', 'test.echo', '{"text":"2 {{in.text}}"}');
      g.AddNode('e3', 'test.echo', '{"text":"3 {{in.text}}"}');
      g.AddLink('t', 'out', 'e1', 'in');
      g.AddLink('e1', 'out', 'e2', 'in');
      g.AddLink('e2', 'out', 'e3', 'in');
      g.Settings := _JsonFast('{"maxUsd":100}');
      svc.Save('greedy', g.ToVariant);
      n := fEcho.Count;
      id := svc.Start('greedy', input, 0);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(fEcho.Count, n + 1, 'the smallest budget');
      Check(_Safe(svc.Run(id))^.U['state'] <> 'completed');
      // and it holds inside the graphs which are called
      impl.MaxUsd := 2;
      g.Settings := _JsonFast('{}');
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"list\":[{\"n\":1},{\"n\":2},{\"n\":3},{\"n\":4},{\"n\":5}]}"}');
      g.AddNode('each', 'graph.run',
        '{"graph":"kid","input":"{{in.list}}","mode":"for each item"}');
      g.AddLink('t', 'out', 'each', 'in');
      svc.Save('spender', g.ToVariant);
      n := fEcho.Count;
      id := svc.Start('spender', input, 0);
      Check(impl.WaitFor(id, 10000));
      v := svc.Run(id);
      CheckEqual(fEcho.Count, n + 2, _Safe(v)^.U['error']);
      Check(_Safe(v)^.U['state'] <> 'completed', 'out of budget');
    finally
      fEcho.Usd := 0;
      svc := nil;
    end;
  finally
    fEcho.FailText := '';
    kid.Free;
    g.Free;
    Close;
  end;
end;

procedure TTestGraph.Hardening;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  env: ISecretStore;
  value: SpiUtf8;
  impl: TGraphService;
  svc: IGraphService;
  input, seen: variant;
  n, i: integer;
  t: Int64;
  id, other: Int64;
begin
  // a graph does not read any variable of the environment
  env := TEnvSecrets.Create;
  Check(not env.Get('PATH', value), 'only what was meant as a secret');
  Check(value = '');
  env := TEnvSecrets.Create('');
  Check(env.Get('PATH', value), 'unless its host says so');
  env := nil;
  // a time which was missed by hours is not caught up
  Check(ScheduleDue(_JsonFast('{"at":"09:00"}'), 46000 + 8 / 24,
    46000 + 9 / 24 + 1 / 1440), 'on time');
  Check(not ScheduleDue(_JsonFast('{"at":"09:00"}'), 46000 + 8 / 24,
    46000 + 12 / 24), 'three hours late');
  // a clock which is set back does not leave an hour without a start
  Check(ScheduleDue(_JsonFast('{"every":"15","unit":"minutes"}'),
    46000 + 3 / 24, 46000 + 2 / 24 + 10 / 1440), 'clock set back');
  Open;
  g := TGraphDef.Create;
  try
    // a server which sends back what it received does not put a secret
    // into the journal
    fRunner.Secrets := TFakeSecrets.Create;
    fHttp.Body := '{"youSent":"Bearer s3cr3t","again":"s3cr3t"}';
    g.AddNode('t', 'trigger.manual');
    g.AddNode('h', 'http.request',
      '{"url":"http://example.test/echo","auth":"bearer","secret":"TOKEN_X"}');
    g.AddLink('t', 'out', 'h', 'in');
    r := Run(g, 'mask', '');
    Check(Find(r, 'h').State = gnCompleted, Find(r, 'h').Error);
    Check(PosEx('s3cr3t', VariantSaveJson(Find(r, 'h').Output)) = 0, 'masked');
    Check(PosEx('youSent', VariantSaveJson(Find(r, 'h').Output)) > 0);
    // "run" is what the run received, not a node
    g.Nodes[1].Id := 'run';
    g.Links[0].Target := 'run';
    Check(ValidateGraph(g, fRegistry) <> nil, 'a node named run');
    // a wait lasts what it says
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('w', 'wait', '{"seconds":"0.6"}');
    g.AddLink('t', 'out', 'w', 'in');
    t := GetTickCount64;
    r := Run(g, 'wait', '');
    t := GetTickCount64 - t;
    Check(Find(r, 'w').State = gnCompleted);
    Check((t >= 580) and (t < 800), FormatUtf8('% ms for 600', [t]));
    // a graph which calls itself runs nothing
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"once"}');
    g.AddNode('again', 'graph.run', '{"graph":"ping"}');
    g.AddLink('t', 'out', 'e', 'in');
    g.AddLink('e', 'out', 'again', 'in');
    g.Nodes[2].Params := _JsonFast('{"graph":"pong"}');
    fDb.Graphs.SaveGraph('ping', g.ToJson);
    g.Nodes[2].Params := _JsonFast('{"graph":"ping"}');
    fDb.Graphs.SaveGraph('pong', g.ToJson);
    n := fEcho.Count;
    r := Run(g, 'recursive', '');
    Check(Find(r, 'again').State = gnFailed);
    Check(PosEx('ping > pong > ping', Find(r, 'again').Error) > 0,
      Find(r, 'again').Error);
    CheckEqual(fEcho.Count, n + 1, 'only the node before the call');
    // moving a node of a called graph runs nothing again
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('start', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"leaf"}');
    g.AddLink('start', 'out', 'e', 'in');
    fDb.Graphs.SaveGraph('leaf', g.ToJson);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('sub', 'graph.run', '{"graph":"leaf","input":"{}"}');
    g.AddLink('t', 'out', 'sub', 'in');
    r := Run(g, 'moved', '');
    Check(Find(r, 'sub').State = gnCompleted, Find(r, 'sub').Error);
    n := fEcho.Count;
    fDb.Graphs.SaveGraph('leaf', '{"nodes":[{"id":"start","kind":' +
      '"trigger.manual","layout":{"x":500,"y":90}},{"id":"e","kind":' +
      '"test.echo","params":{"text":"leaf"},"layout":{"x":10,"y":20}}],' +
      '"links":[{"from":"start","fromPort":"out","to":"e","toPort":"in"}]}');
    r := Run(g, 'moved', '');
    Check(Find(r, 'sub').Resumed, 'a layout is not what a graph does');
    CheckEqual(fEcho.Count, n);
    // a question which waits does not keep the others waiting
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
    try
      impl.MaxRuns := 1;
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('ask', 'approval', '{"message":"ok?"}');
      g.AddLink('t', 'out', 'ask', 'in');
      svc.Save('asking', g.ToVariant);
      g.Nodes[1].Kind := 'test.echo';
      g.Nodes[1].Params := _JsonFast('{"text":"x"}');
      svc.Save('quick', g.ToVariant);
      id := svc.Start('asking', input, 0);
      for i := 1 to 100 do
      begin
        seen := svc.Run(id);
        if _Safe(_Safe(seen)^.Value['approvals'])^.Count = 1 then
          break;
        SleepHiRes(20);
      end;
      other := svc.Start('quick', input, 0);
      Check(impl.WaitFor(other, 3000), 'not kept waiting by a question');
      CheckEqual(_Safe(svc.Run(other))^.U['state'], 'completed');
      svc.Decide(id, 'ask', true, '');
      Check(impl.WaitFor(id, 10000));
      CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
      impl.MaxRuns := 0;
      Check(not svc.CanStoreSecrets, 'no key was given');
      // a setting which does not exist is not ignored without a word
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('e1', 'test.echo', '{"text":"1"}');
      g.AddNode('e2', 'test.echo', '{"text":"2 {{in.text}}"}');
      g.AddLink('t', 'out', 'e1', 'in');
      g.AddLink('e1', 'out', 'e2', 'in');
      g.Nodes[1].Settings := _JsonFast('{"retry":2}');
      Check(ValidateGraph(g, fRegistry) <> nil, 'an unknown setting');
      g.Nodes[1].Settings := _JsonFast('{"retries":2}');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      // running up to a node keeps what is known of the others
      svc.Save('partial', g.ToVariant);
      id := svc.Start('partial', input, 0);
      Check(impl.WaitFor(id, 10000));
      seen := svc.Run(id);
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 3);
      Check(_Safe(seen)^.I['seq'] > 0, 'where to read the events from');
      CheckEqual(_Safe(seen)^.I['seq'], _Safe(svc.Events(id, 0))^.Count);
      svc.StartUpTo('partial', input, id, 'e1');
      Check(impl.WaitFor(id, 10000));
      seen := svc.Run(id);
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 3, 'e2 is kept');
      // many nodes with large outputs: the state of the run is not written
      // again in full for each of them
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      for i := 1 to 300 do
      begin
        g.AddNode(FormatUtf8('n%', [i]), 'test.echo',
          FormatUtf8('{"text":"% %"}', [i, RawUtf8OfChar('x', 20000)]));
        g.AddLink('t', 'out', FormatUtf8('n%', [i]), 'in');
      end;
      svc.Save('wide', g.ToVariant);
      t := GetTickCount64;
      other := svc.Start('wide', input, 0);
      Check(impl.WaitFor(other, 60000));
      t := GetTickCount64 - t;
      seen := svc.Run(other);
      CheckEqual(_Safe(seen)^.U['state'], 'completed');
      CheckEqual(_Safe(_Safe(seen)^.Value['nodes'])^.Count, 301);
      Check(t < 4000, FormatUtf8('% ms for 300 nodes', [t]));
      svc.Remove('wide');
      // the runs of a graph which was removed are forgotten too
      Check(svc.Remove('partial'));
      CheckEqual(_Safe(svc.Runs('partial', 10))^.Count, 1);
      Check(svc.Prune(0) >= 1);
      CheckEqual(_Safe(svc.Runs('partial', 10))^.Count, 0, 'no orphan');
    finally
      svc := nil;
    end;
    // a long list costs its length, not its square
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'map', '{"items":"{{in.list}}","each":"{\"n\":\"{{item.n}}\",\"at\":\"{{index}}\"}"}');
    g.AddNode('f', 'filter', '{"items":"{{in}}","value":"{{item.at}}","operator":"equals","operand":"7"}');
    g.AddLink('t', 'out', 'm', 'in');
    g.AddLink('m', 'out', 'f', 'in');
    TDocVariantData(input).InitFast(dvArray);
    for i := 1 to 6000 do
      TDocVariantData(input).AddItem(_ObjFast(['n', i, 'pad',
        'some text which makes each item a little heavier than a number']));
    input := _ObjFast(['list', input]);
    t := GetTickCount64;
    r := Run(g, 'long', VariantSaveJson(input));
    t := GetTickCount64 - t;
    CheckEqual(_Safe(Find(r, 'm').Output)^.Count, 6000, Find(r, 'm').Error);
    CheckEqual(VariantSaveJson(Find(r, 'f').Output), '[{"n":8,"at":7}]');
    Check(t < 1500, FormatUtf8('% ms for 6000 items', [t]));
    VarClear(input);
    // what a run received is a reason to compute again what reads it
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('m', 'map', '{"items":"{{in.list}}","each":"{{item}} {{$run.suffix}}"}');
    g.AddLink('t', 'out', 'm', 'in');
    r := Run(g, 'raw', '{"list":["x"],"suffix":"a"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x a"]');
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('c', 'compose', '{"value":"fixed"}');
    g.AddNode('m', 'map', '{"items":"[\"x\"]","each":"{{item}} {{$run.suffix}}"}');
    g.AddLink('t', 'out', 'c', 'in');
    g.AddLink('c', 'out', 'm', 'in');
    r := Run(g, 'raw2', '{"suffix":"a"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x a"]');
    r := Run(g, 'raw2', '{"suffix":"b"}');
    CheckEqual(VariantSaveJson(Find(r, 'm').Output), '["x b"]', 'not the old one');
  finally
    g.Free;
    Close;
  end;
end;

procedure TTestGraph.Service;
var
  impl: TGraphService;
  svc: IGraphService;
  g: TGraphDef;
  catalog, events, run, runs, loaded, input: variant;
  errors: TRawUtf8DynArray;
  id, other: Int64;
  i, seq: PtrInt;
  e: PDocVariantData;
  kinds, states: RawUtf8;
begin
  Open;
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  impl.OnWake := Wake;
  g := Diamond;
  try
    // what an editor needs to fill its palette
    catalog := svc.Catalog;
    CheckEqual(_Safe(catalog)^.Count, 17);
    kinds := '';
    for i := 0 to _Safe(catalog)^.Count - 1 do
      kinds := kinds + _Safe(_Safe(catalog)^.Values[i])^.U['id'] + ' ';
    CheckEqual(kinds, 'trigger.manual http.request gmail condition compose switch ' +
      'merge map filter wait stop trigger.schedule trigger.webhook trigger.gmail mcp.call test.echo ' +
      'approval ');
    e := _Safe(_Safe(catalog)^.Values[3]);
    CheckEqual(_Safe(e^.Value['outputs'])^.Count, 2);
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[1])^.U['kind'], 'choice');
    // what a kind always gives is told before any run, and nothing when it varies
    CheckEqual(_Safe(_Safe(catalog)^.Values[1])^.A['gives']^.ToCsv, 'status,body,headers');
    CheckEqual(_Safe(e^.Value['gives'])^.Count, 0);
    Check(PosEx('status', _Safe(_Safe(catalog)^.Values[1])^.U['help']) > 0);
    Check(e^.U['help'] <> '');
    // a field tells when it is of use, for an editor to show it only then
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[2])^.U['when'],
      'operator!=is empty|is not empty');
    CheckEqual(_Safe(_Safe(e^.Value['fields'])^.Values[0])^.U['when'], '');
    // a draft can be stored, even if it can not be executed yet
    g.AddNode('x', 'unknown.kind');
    errors := svc.Validate(g.ToVariant);
    CheckEqual(length(errors), 1);
    svc.Save('draft', g.ToVariant);
    try
      svc.Start('draft', input, 0);
      Check(false, 'invalid');
    except
      on E: EGraph do
        Check(PosEx('unknown kind', StringToUtf8(E.Message)) > 0);
    end;
    try
      svc.Start('nothing', input, 0);
      Check(false, 'unknown');
    except
      on EGraph do
        ;
    end;
    try
      svc.Save('a/b', g.ToVariant);
      Check(false, 'slash');
    except
      on EGraph do
        ;
    end;
    SetLength(g.Nodes, 5);
    CheckEqual(length(svc.Validate(g.ToVariant)), 0);
    svc.Save('diamond', g.ToVariant);
    CheckEqual(RawUtf8ArrayToCsv(svc.Names), 'diamond,draft');
    Check(svc.Remove('draft'));
    loaded := svc.Load('diamond');
    CheckEqual(_Safe(_Safe(loaded)^.Value['nodes'])^.Count, 5);
    Check(VarIsNull(svc.Load('draft')));
    // a run, followed by its events
    id := svc.Start('diamond', _JsonFast('{"go":"yes"}'), 0);
    Check(id <> 0);
    Check(impl.WaitFor(id, 10000));
    events := svc.Events(id, 0);
    Check(_Safe(events)^.Count >= 6);
    states := '';
    seq := 0;
    for i := 0 to _Safe(events)^.Count - 1 do
    begin
      e := _Safe(_Safe(events)^.Values[i]);
      inc(seq);
      CheckEqual(e^.I['seq'], seq);
      if e^.U['kind'] = 'state' then
        states := states + e^.U['state'] + ' '
      else if (e^.U['kind'] = 'node') and
              (e^.U['id'] = 'm') and
              (e^.U['state'] = 'completed') then
      begin
        CheckEqual(_Safe(e^.Value['output'])^.U['text'], '{"text":"A yes"}');
        Check(not e^.B['resumed'], 'executed');
      end;
    end;
    CheckEqual(states, 'running completed ');
    CheckEqual(_Safe(svc.Events(id, seq))^.Count, 0, 'nothing new');
    CheckEqual(_Safe(svc.Events(id, seq - 1))^.Count, 1);
    Check(fWoken >= seq);
    CheckEqual(fEcho.Count, 2);
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(run)^.U['graph'], 'diamond');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 5, 'b is listed as skipped');
    CheckEqual(_Safe(run)^.I['execution'], 1);
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['definition'])^.Value['nodes'])^.Count, 5);
    CheckEqual(_Safe(_Safe(run)^.Value['input'])^.U['go'], 'yes');
    Check(VarIsNull(svc.Run(999)));
    // the same run again: nothing is executed
    other := svc.Start('', input, id);
    CheckEqual(other, id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(fEcho.Count, 2);
    // the numbers of the events go on, and a late reader is told
    events := svc.Events(id, 0);
    e := _Safe(_Safe(events)^.Values[0]);
    CheckEqual(e^.U['kind'], 'lost');
    CheckEqual(e^.I['seq'], seq);
    e := _Safe(_Safe(events)^.Values[1]);
    CheckEqual(e^.I['seq'], seq + 1);
    e := _Safe(_Safe(events)^.Values[2]);
    Check(e^.B['resumed'], 'events of the last execution');
    CheckEqual(_Safe(svc.Events(id, seq))^.Count, _Safe(events)^.Count - 1);
    CheckEqual(_Safe(svc.Run(id))^.I['execution'], 2);
    // a new run is another journal
    other := svc.Start('diamond', _JsonFast('{"go":"no"}'), 0);
    Check(other <> id);
    Check(impl.WaitFor(other, 10000));
    CheckEqual(fEcho.Count, 4);
    runs := svc.Runs('diamond', 10);
    CheckEqual(_Safe(runs)^.Count, 2);
    CheckEqual(_Safe(_Safe(runs)^.Values[0])^.I['id'], other);
    // a failed run says which node failed
    fEcho.FailText := 'B';
    other := svc.Start('diamond', _JsonFast('{"go":"no"}'), 0);
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('b: B is not accepted', _Safe(run)^.U['error']) > 0);
    fEcho.FailText := '';
    // a stopped run can be started again
    fEcho.DelayMs := 400;
    id := svc.Start('diamond', _JsonFast('{"go":"stop"}'), 0);
    SleepHiRes(100);
    try
      svc.Start('', input, id);
      Check(false, 'still running');
    except
      on EGraph do
        ;
    end;
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'stopped');
    fEcho.DelayMs := 0;
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['input'])^.U['go'], 'stop',
      'the input of the run is kept');
    // stopped while its node ends normally: what follows was not executed
    fEcho.DelayMs := 300;
    fEcho.Patient := true;
    id := svc.Start('diamond', _JsonFast('{"go":"yes"}'), 0);
    SleepHiRes(100);
    svc.Stop(id);
    Check(impl.WaitFor(id, 10000));
    fEcho.DelayMs := 0;
    fEcho.Patient := false;
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'stopped');
    // up to a node: what is after it, or beside it, is left
    other := svc.StartUpTo('diamond', _JsonFast('{"go":"yes"}'), 0, 'a');
    Check(impl.WaitFor(other, 10000));
    run := svc.Run(other);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 3, 't, c and a');
    try
      svc.StartUpTo('diamond', input, 0, 'nope');
      Check(false, 'unknown node');
    except
      on EGraph do
        ;
    end;
    // a run tells what its last execution did, with the graph it executed
    loaded := g.ToVariant;
    _Safe(loaded)^.A_['nodes']^.Delete(4);
    _Safe(loaded)^.A_['links']^.Delete(4);
    _Safe(loaded)^.A_['links']^.Delete(3);
    svc.Save('diamond', loaded);
    svc.Start('', input, id);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    CheckEqual(_Safe(_Safe(run)^.Value['nodes'])^.Count, 4, 'm was removed');
    CheckEqual(_Safe(_Safe(_Safe(run)^.Value['definition'])^.Value['nodes'])^.
      Count, 4);
    // events which are not in memory any more
    e := _Safe(_Safe(svc.Events(1, 0))^.Values[0]);
    Check((e^.U['kind'] = 'lost') or (e^.U['kind'] = 'state'));
  finally
    g.Free;
    svc := nil;
    Close;
  end;
end;

end.
