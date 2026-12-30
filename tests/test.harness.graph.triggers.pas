/// regression tests of what starts the graphs by itself
unit test.harness.graph.triggers;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.text,
  mormot.core.variants,
  mormot.crypt.core,
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.nodes,
  harness.app.nodes.trigger,
  harness.app.secrets,
  harness.serv.triggers,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// what starts the graphs by itself
  TTestGraphTriggers = class(TGraphTest)
  published
    procedure Triggers;
    procedure Polling;
  end;


implementation

{ TTestGraphTriggers }

procedure TTestGraphTriggers.Triggers;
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


{ TFakePoll }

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


{ TTestGraphTriggers }

procedure TTestGraphTriggers.Polling;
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

end.
