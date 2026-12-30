/// regression tests of the kinds of nodes, and the network they call
unit test.harness.graph.nodes;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.json,
  mormot.core.variants,
  mormot.net.http,
  mormot.net.server,
  mormot.net.client,
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.graph,
  harness.app.nodes,
  harness.app.nodes.files,
  harness.app.secrets,
  harness.infra.mail,
  harness.infra.sound,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// the kinds of nodes, and the network they call
  TTestGraphNodes = class(TGraphTest)
  protected
    fServed: integer;
    function OnServer(Ctxt: THttpServerRequestAbstract): cardinal;
  published
    procedure LogicNodes;
    procedure PortNodes;
    procedure Requests;
    procedure Network;
    procedure PublicOverTls;
    procedure Gmail;
    procedure Speech;
    procedure Sound;
  end;


implementation

{ TTestGraphNodes }

procedure TTestGraphNodes.LogicNodes;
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

procedure TTestGraphNodes.PortNodes;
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

procedure TTestGraphNodes.Requests;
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

function TTestGraphNodes.OnServer(Ctxt: THttpServerRequestAbstract): cardinal;
begin
  LockedInc32(@fServed);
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

procedure TTestGraphNodes.PublicOverTls;
var
  server: THttpServer;
  client: TSimpleHttpClient;
  direct: TPublicHttpClient;

  // returns what the client had as its status
  function Asked(aClient: TSimpleHttpClient; aTrusted: boolean): integer;
  begin
    try
      aClient.Options^.CreateTimeoutMS := 5000;
      aClient.Options^.TLS.IgnoreCertificateErrors := aTrusted;
      result := aClient.Request('https://127.0.0.1:18918/items', 'POST', '',
        'secret', 'text/plain', 0);
    finally
      aClient.Free;
    end;
  end;

begin
  server := THttpServer.Create('127.0.0.1:18918', nil, nil, 'test', 2, 30000,
    [hsoEnableTls]);
  try
    server.OnRequest := OnServer;
    server.WaitStartedHttps;
    fServed := 0;
    client := TSimpleHttpClient.Create({onlyclientsocket=}true);
    CheckEqual(Asked(client, {trusted=}true), 200, 'the server works');
    CheckEqual(fServed, 1);
    // nobody signed its certificate
    client := TSimpleHttpClient.Create({onlyclientsocket=}true);
    CheckEqual(Asked(client, {trusted=}false), 0, 'its certificate');
    CheckEqual(fServed, 1);
    // even with a good one, nothing is sent to an address which is not public
    direct := TPublicHttpClient.Create;
    try
      Check(hcoNoRetry in direct.Options^.RequestOptions);
      direct.Options^.TLS.IgnoreCertificateErrors := true;
      CheckEqual(direct.Request('https://127.0.0.1:18918/items', 'POST', '',
        'secret', 'text/plain', 0), 0);
      Check(direct.Refused);
      Check(PosEx('not at a public address',
        StringToUtf8(direct.LastError)) > 0);
    finally
      direct.Free;
    end;
    CheckEqual(fServed, 1, 'no request came');
  finally
    server.Free;
  end;
end;

procedure TTestGraphNodes.Network;
var
  server: THttpServer;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  d: PDocVariantData;
  v: variant;
  reach: THttpReach;
  direct: TPublicHttpClient;

  procedure Refused(const aWhy: RawUtf8; aPublic: boolean = false);
  begin
    try
      if aPublic then
        http.CallPublic(call, reply)
      else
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
    // what an agent wrote does not reach it, whatever the settings say
    Refused('is a local address', {public=}true);
    port.Reach := hrAll;
    Refused('is a local address', {public=}true);
    port.Allowed := nil;
    Refused('is a local address', {public=}true);
    call.Url := 'http://localhost:18917/items';
    Refused('is a local address', {public=}true);
    port.Reach := hrLocal;
    Refused('is a local address', {public=}true);
    call.Url := 'http://8.8.8.8/';
    Refused('is not a local address', {public=}true);
    port.Reach := hrSelection;
    Refused('not one of the allowed servers', {public=}true);
    port.Reach := hrPublic;
    port.CheckPublic('http://8.8.8.8/');
    Check(true, 'a public one is accepted');
    // a name which leads elsewhere once it was checked: the address which is
    // connected is what counts
    direct := TPublicHttpClient.Create;
    try
      CheckEqual(direct.Request('http://127.0.0.1:18917/items', 'GET', '', '',
        '', 0), 0);
      Check(direct.Refused);
    finally
      direct.Free;
    end;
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

procedure TTestGraphNodes.Gmail;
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

procedure TTestGraphNodes.Speech;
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

procedure TTestGraphNodes.Sound;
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

end.
