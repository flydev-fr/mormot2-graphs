/// regression tests of the conversations of a server: its users, its client, its agents
unit test.harness.graph.conversationserver;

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
  mormot.core.test,
  mormot.ai.llm,
  mormot.ai.llm.types,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.app.session,
  harness.app.stage,
  harness.app.nodes,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.client,
  harness.serv.remote.gate,
  test.harness.agent;

const
  CONV_ADAM = 0;
  CONV_EDITH = 1;
  CONV_ERIC = 2;
  CONV_OMAR = 3;
  CONV_VERA = 4;

type
  /// the conversations with the published agents and swarms, as the users of
  // a server are given them through its client, with a scripted model
  TTestGraphConversationServer = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fScript: TScriptedClient;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fRegistry: TNodeRegistry;
    fImpl: TGraphService;
    fOwn: IGraphService;
    fServer: TGraphServer;
    fUsers: TGraphUserDynArray;
    fClients: array[CONV_ADAM .. CONV_VERA] of TGraphClient;
    fSvc: array[CONV_ADAM .. CONV_VERA] of IGraphService;
    // what the last Read ended with, and the last refusal
    fHead: variant;
    fCursor: Int64;
    fSaid: RawUtf8;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    /// a published agent of this user, at its next version
    procedure Publish(const aService: IGraphService; const aName: RawUtf8;
      aVersion: integer);
    /// the header of a conversation once no turn is executed
    function WaitIdle(const aService: IGraphService; aId: Int64): variant;
    /// one turn, from the revision which is read now to its end
    function Turn(const aService: IGraphService; aId: Int64;
      const aRequest, aText: RawUtf8): variant;
    /// every page after aAfter, as one array: sets fHead and fCursor
    function Read(const aService: IGraphService; aId: Int64; aEvents: boolean;
      aLimit: integer; const aFirst: RawUtf8 = ''; const aSecond: RawUtf8 = '';
      aAfter: Int64 = 0): variant;
    function Count(const aItems: variant; const aKind: RawUtf8): integer;
    function Text(const aItems: variant; aIndex: integer): RawUtf8;
    function HasText(const aItems: variant; const aText: RawUtf8): boolean;
    /// one of the seven calls, which did nothing: sets fSaid
    function Refused(const aService: IGraphService; aCall: integer;
      aId: Int64 = 0; aRevision: Int64 = 0; aTurn: Int64 = 0): boolean;
    function RefusedCreate(const aService: IGraphService;
      const aKind, aName: RawUtf8; aVersion: integer;
      const aEntry: RawUtf8): boolean;
  published
    /// a turn from the other end: its revision, its retry, its pages
    procedure Talk;
    /// what a conversation is pinned to, and what can not begin one
    procedure Pinned;
    /// one turn at a time, which is stopped, and a conversation which ends
    procedure Cancelled;
    /// a conversation is the one of its user, whatever the role of another
    procedure Owners;
    /// an operator talks, a viewer and an agent do not
    procedure Roles;
    /// a swarm: what its user sees, and what two of its members told
    procedure Team;
  end;


implementation

const
  PW = 'a long enough password';
  PORT = 18966;
  NAMES: array[CONV_ADAM .. CONV_VERA] of RawUtf8 = (
    'adam', 'edith', 'eric', 'omar', 'vera');
  CONV_ROLES: array[CONV_ADAM .. CONV_VERA] of TGraphRole = (
    grAdmin, grEditor, grEditor, grOperator, grViewer);
  // the calls of Refused
  CALL_LIST = 0;
  CALL_CREATE = 1;
  CALL_SEND = 2;
  CALL_ITEMS = 3;
  CALL_EVENTS = 4;
  CALL_CANCEL = 5;
  CALL_CLOSE = 6;
  CALL_LAST = CALL_CLOSE;

function Num(const aValue: variant; const aName: RawUtf8): Int64;
begin
  result := _Safe(aValue)^.I[aName];
end;

function Txt(const aValue: variant; const aName: RawUtf8): RawUtf8;
begin
  result := _Safe(aValue)^.U[aName];
end;


{ TTestGraphConversationServer }

procedure TTestGraphConversationServer.MethodSetup;
var
  i: PtrInt;
begin
  fDb := THarnessDatabase.Create('');
  fScript := TScriptedClient.Create;
  fRunner := TAgentRunner.Create(fScript);
  fRunner.Prices.Add('test-*', 1, 10);
  fStage := TAgentStage.Create(fRunner, fDb.Trees, fDb.Sessions);
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, fStage);
  fImpl := TGraphService.Create(fDb, fRegistry);
  fOwn := fImpl;
  fUsers := nil;
  SetLength(fUsers, length(NAMES));
  for i := 0 to high(NAMES) do
  begin
    fUsers[i].Name := NAMES[i];
    fUsers[i].Password := PW;
    fUsers[i].Role := CONV_ROLES[i];
  end;
  fServer := TGraphServer.CreateFor(fImpl, fUsers, PORT);
  for i := 0 to high(NAMES) do
  begin
    fClients[i] := TGraphClient.Create('127.0.0.1', PORT, NAMES[i], PW);
    fSvc[i] := fClients[i].Service;
  end;
  fCursor := 0;
  fSaid := '';
end;

procedure TTestGraphConversationServer.MethodCleanUp;
var
  i: PtrInt;
begin
  VarClear(fHead);
  for i := 0 to high(NAMES) do
  begin
    fSvc[i] := nil;
    FreeAndNil(fClients[i]);
  end;
  FreeAndNil(fServer);
  fOwn := nil;
  fImpl := nil;
  FreeAndNil(fRegistry);
  FreeAndNil(fStage);
  FreeAndNil(fRunner);
  FreeAndNil(fDb);
end;

procedure TTestGraphConversationServer.Publish(const aService: IGraphService;
  const aName: RawUtf8; aVersion: integer);
begin
  CheckEqual(aService.SaveAgentVersion(aName, _ObjFast([
    'model', FormatUtf8('test-%-%', [aName, aVersion]),
    'systemPrompt', 'Private instruction.',
    'write', false]), aVersion - 1), aVersion);
  aService.ApproveAgentVersion(aName, aVersion);
  aService.PublishAgent(aName, aVersion);
end;

function TTestGraphConversationServer.WaitIdle(const aService: IGraphService;
  aId: Int64): variant;
var
  limit: Int64;
begin
  limit := GetTickCount64 + 10000;
  repeat
    VarClear(result);
    result := aService.ConversationEvents(aId, 0, 1);
    if Txt(result, 'state') <> 'running' then
      break;
    SleepHiRes(20);
  until GetTickCount64 > limit;
  CheckEqual(Txt(result, 'state'), 'idle', 'the turn came to its end');
end;

function TTestGraphConversationServer.Turn(const aService: IGraphService;
  aId: Int64; const aRequest, aText: RawUtf8): variant;
var
  sent: variant;
  revision: Int64;
begin
  revision := Num(aService.ConversationEvents(aId, 0, 1), 'revision');
  sent := aService.SendMessage(aId, revision, aRequest, aText);
  CheckEqual(Num(sent, 'id'), aId);
  Check(Num(sent, 'turn') > 0, 'a turn');
  Check(Num(sent, 'revision') > revision, 'what was said is an event');
  result := WaitIdle(aService, aId);
  CheckEqual(Num(result, 'turn'), Num(sent, 'turn'));
  Check(Num(result, 'revision') > Num(sent, 'revision'), 'and so is its end');
end;

function TTestGraphConversationServer.Read(const aService: IGraphService;
  aId: Int64; aEvents: boolean; aLimit: integer; const aFirst, aSecond: RawUtf8;
  aAfter: Int64): variant;
var
  page: variant;
  items: PDocVariantData;
  after, last, seq, cursor: Int64;
  i, pages: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  after := aAfter;
  last := aAfter;
  pages := 0;
  repeat
    VarClear(page);
    if aEvents then
      page := aService.ConversationEvents(aId, after, aLimit)
    else
      page := aService.ConversationItems(aId, after, aLimit, aFirst, aSecond);
    CheckEqual(Num(page, 'id'), aId, 'a page has what its conversation is');
    items := _Safe(page)^.A['items'];
    Check(items^.Count <= aLimit, 'no more than what was asked');
    for i := 0 to items^.Count - 1 do
    begin
      seq := Num(items^.Values[i], 'seq');
      Check(seq > last, 'in their order, each one once');
      last := seq;
      TDocVariantData(result).AddItem(items^.Values[i]);
    end;
    // where it stopped reading, which may be after what it gave
    cursor := Num(page, 'cursor');
    Check(cursor >= last, 'the cursor is not before what was given');
    Check(cursor >= after, 'nor before where it began');
    Check(cursor <= Num(page, 'revision'), 'nor after the last event');
    if _Safe(page)^.B['more'] then
      Check(cursor > after, 'a page which is not the last moves on');
    after := cursor;
    inc(pages);
  until not _Safe(page)^.B['more'] or
        (pages > 500);
  Check(pages <= 500, 'the pages come to an end');
  fCursor := after;
  VarClear(fHead);
  fHead := page;
end;

function TTestGraphConversationServer.Count(const aItems: variant;
  const aKind: RawUtf8): integer;
var
  i: PtrInt;
begin
  result := 0;
  for i := 0 to _Safe(aItems)^.Count - 1 do
    if Txt(_Safe(aItems)^.Values[i], 'kind') = aKind then
      inc(result);
end;

function TTestGraphConversationServer.Text(const aItems: variant;
  aIndex: integer): RawUtf8;
begin
  result := '';
  if aIndex < _Safe(aItems)^.Count then
    result := _Safe(_Safe(aItems)^.Values[aIndex])^.O['payload']^.U['text'];
end;

function TTestGraphConversationServer.HasText(const aItems: variant;
  const aText: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 0 to _Safe(aItems)^.Count - 1 do
    if Text(aItems, i) = aText then
      exit;
  result := false;
end;

function TTestGraphConversationServer.Refused(const aService: IGraphService;
  aCall: integer; aId, aRevision, aTurn: Int64): boolean;
begin
  result := false;
  fSaid := '';
  try
    case aCall of
      CALL_LIST:
        aService.ListConversations;
      CALL_CREATE:
        aService.CreateConversation('agent', 'helper', 0, '');
      CALL_SEND:
        aService.SendMessage(aId, aRevision, 'refused', 'Not said.');
      CALL_ITEMS:
        aService.ConversationItems(aId, 0, 10, '', '');
      CALL_EVENTS:
        aService.ConversationEvents(aId, 0, 10);
      CALL_CANCEL:
        // a turn which is not stopped is as good as a refusal
        result := not aService.CancelTurn(aId, aTurn, false);
      CALL_CLOSE:
        aService.CloseConversation(aId, aRevision);
    end;
  except
    on E: EGraph do
    begin
      result := true;
      StringToUtf8(E.Message, fSaid);
    end;
  end;
end;

function TTestGraphConversationServer.RefusedCreate(
  const aService: IGraphService; const aKind, aName: RawUtf8;
  aVersion: integer; const aEntry: RawUtf8): boolean;
begin
  result := false;
  fSaid := '';
  try
    aService.CreateConversation(aKind, aName, aVersion, aEntry);
  except
    on E: EGraph do
    begin
      result := true;
      StringToUtf8(E.Message, fSaid);
    end;
  end;
end;

procedure TTestGraphConversationServer.Talk;
var
  edith: IGraphService;
  head, sent, again, items, events, paged: variant;
  id, created, first: Int64;
  i: PtrInt;
  remembered: boolean;
begin
  edith := fSvc[CONV_EDITH];
  Publish(edith, 'helper', 1);
  CheckEqual(_Safe(edith.ListConversations)^.Count, 0);
  // a conversation begins with nothing said, and nobody asked
  head := edith.CreateConversation('agent', 'helper', 0, '');
  id := Num(head, 'id');
  Check(id > 0);
  CheckEqual(Txt(head, 'kind'), 'agent');
  CheckEqual(Txt(head, 'name'), 'helper');
  CheckEqual(Num(head, 'version'), 1, 'the one which is published now');
  CheckEqual(Txt(head, 'entry'), 'helper');
  CheckEqual(Txt(head, 'state'), 'idle');
  CheckEqual(Num(head, 'turn'), 0);
  created := Num(head, 'revision');
  CheckEqual(fScript.Count, 0);
  CheckEqual(_Safe(edith.ListConversations)^.Count, 1);
  CheckEqual(Num(_Safe(edith.ListConversations)^.Values[0], 'id'), id);
  CheckEqual(_Safe(Read(edith, id, {events=}false, 200))^.Count, 0);
  // what is said is accepted at once, and answered later
  fScript.Say('Hello Edith.');
  sent := edith.SendMessage(id, created, 'r-1', 'Hi');
  CheckEqual(Num(sent, 'id'), id);
  Check(Num(sent, 'turn') > 0);
  Check(Num(sent, 'revision') > created);
  head := WaitIdle(edith, id);
  CheckEqual(Num(head, 'turn'), Num(sent, 'turn'));
  CheckEqual(fScript.Count, 1);
  CheckEqual(fScript.LastContent(0), 'Hi');
  CheckEqual(fScript.Request(0).Model, 'test-helper-1');
  // the same request again, as after an answer which was lost, says nothing
  again := edith.SendMessage(id, created, 'r-1', 'Hi');
  CheckEqual(Num(again, 'id'), id);
  CheckEqual(Num(again, 'turn'), Num(sent, 'turn'), 'the turn it began');
  head := WaitIdle(edith, id);
  CheckEqual(fScript.Count, 1, 'nobody was asked twice');
  // another one is only accepted from what was read last
  Check(Refused(edith, CALL_SEND, id, created), 'an old revision');
  Check(Refused(edith, CALL_SEND, id, Num(head, 'revision') + 1),
    'a revision which is not there yet');
  Check(Refused(edith, CALL_SEND, id + 1000, 0), 'no such conversation');
  CheckEqual(fScript.Count, 1);
  CheckEqual(Num(WaitIdle(edith, id), 'revision'), Num(head, 'revision'),
    'a refusal is no event');
  // the messages are what was said and what was answered
  items := Read(edith, id, {events=}false, 200);
  CheckEqual(_Safe(items)^.Count, 2);
  CheckEqual(Txt(_Safe(items)^.Values[0], 'kind'), 'user');
  CheckEqual(Text(items, 0), 'Hi');
  CheckEqual(Txt(_Safe(items)^.Values[1], 'kind'), 'assistant');
  CheckEqual(Text(items, 1), 'Hello Edith.');
  for i := 0 to 1 do
    CheckEqual(Num(_Safe(items)^.Values[i], 'turn'), Num(sent, 'turn'));
  CheckEqual(Txt(fHead, 'state'), 'idle', 'a page has the header');
  CheckEqual(Num(fHead, 'revision'), Num(head, 'revision'));
  first := fCursor;
  // the events are all that happened, the messages among them
  events := Read(edith, id, {events=}true, 200);
  Check(_Safe(events)^.Count > 2);
  CheckEqual(Count(events, 'user'), 1);
  CheckEqual(Count(events, 'assistant'), 1);
  CheckEqual(Count(events, 'run.started'), 1);
  CheckEqual(Count(events, 'run.completed'), 1);
  CheckEqual(Count(events, 'run.failed'), 0);
  CheckEqual(Num(_Safe(events)^.Values[_Safe(events)^.Count - 1], 'seq'),
    Num(head, 'revision'), 'the revision is the last event');
  CheckEqual(fCursor, Num(head, 'revision'), 'all of them were read');
  // page after page, from the cursor of the one before
  paged := Read(edith, id, {events=}false, 1);
  CheckEqual(_Safe(paged)^.Count, 2);
  CheckEqual(Text(paged, 1), 'Hello Edith.');
  paged := Read(edith, id, {events=}true, 1);
  CheckEqual(_Safe(paged)^.Count, _Safe(events)^.Count);
  paged := Read(edith, id, {events=}true, 3);
  CheckEqual(_Safe(paged)^.Count, _Safe(events)^.Count);
  // from 1 to 200 at once
  try
    edith.ConversationItems(id, 0, 0, '', '');
    Check(false, 'no item asked');
  except
    on EGraph do
      Check(true);
  end;
  try
    edith.ConversationItems(id, 0, 201, '', '');
    Check(false, 'too many items asked');
  except
    on EGraph do
      Check(true);
  end;
  try
    edith.ConversationEvents(id, 0, 0);
    Check(false, 'no event asked');
  except
    on EGraph do
      Check(true);
  end;
  try
    edith.ConversationEvents(id, 0, 201);
    Check(false, 'too many events asked');
  except
    on EGraph do
      Check(true);
  end;
  // the next turn knows what was said before
  fScript.Say('Fine.');
  head := Turn(edith, id, 'r-2', 'And you?');
  CheckEqual(fScript.Count, 2);
  CheckEqual(fScript.LastContent(1), 'And you?');
  remembered := false;
  with fScript.Request(1) do
    for i := 0 to high(Messages) do
      if Messages[i].Content = 'Hello Edith.' then
        remembered := true;
  Check(remembered, 'its model is given the conversation');
  // only what is new comes after the cursor which was kept
  items := Read(edith, id, {events=}false, 200, '', '', first);
  CheckEqual(_Safe(items)^.Count, 2);
  CheckEqual(Text(items, 0), 'And you?');
  CheckEqual(Text(items, 1), 'Fine.');
  CheckEqual(_Safe(Read(edith, id, {events=}false, 200))^.Count, 4);
  CheckEqual(_Safe(Read(edith, id, {events=}false, 200, '', '',
    Num(head, 'revision')))^.Count, 0, 'nothing after the end');
  CheckEqual(Count(Read(edith, id, {events=}true, 200), 'run.completed'), 2);
  // a request is known in its conversation only
  fScript.Say('Hello again.');
  head := edith.CreateConversation('agent', 'helper', 0, '');
  Check(Num(head, 'id') <> id);
  Turn(edith, Num(head, 'id'), 'r-1', 'Hi');
  CheckEqual(fScript.Count, 3, 'the same identifier, elsewhere');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 2);
  CheckEqual(Num(_Safe(edith.ListConversations)^.Values[0], 'id'),
    Num(head, 'id'), 'the last one first');
  // nothing private of its agent is in what is read
  Check(PosEx('Private instruction.', VariantSaveJson(
    Read(edith, id, {events=}true, 200))) = 0);
end;

procedure TTestGraphConversationServer.Pinned;
var
  edith: IGraphService;
  head, other: variant;
  id: Int64;
begin
  edith := fSvc[CONV_EDITH];
  // what is not a published agent of who asks begins nothing
  Check(RefusedCreate(edith, 'agent', 'helper', 0, ''), 'no such agent');
  CheckEqual(edith.SaveAgentVersion('helper', _ObjFast([
    'model', 'test-helper-1']), 0), 1);
  Check(RefusedCreate(edith, 'agent', 'helper', 0, ''), 'a draft');
  Check(RefusedCreate(edith, 'agent', 'helper', 1, ''), 'a draft by number');
  edith.ApproveAgentVersion('helper', 1);
  Check(RefusedCreate(edith, 'agent', 'helper', 0, ''), 'not published');
  edith.PublishAgent('helper', 1);
  Check(RefusedCreate(edith, 'agent', 'helper', 2, ''), 'no such version');
  Check(RefusedCreate(edith, 'agent', 'helper', -1, ''), 'no such number');
  Check(RefusedCreate(edith, 'agent', 'helper', 0, 'helper'),
    'an agent has no entry');
  Check(RefusedCreate(edith, 'graph', 'helper', 0, ''), 'not a kind');
  Check(RefusedCreate(edith, '', 'helper', 0, ''), 'no kind');
  Check(RefusedCreate(edith, 'agent', '', 0, ''), 'no name');
  Check(RefusedCreate(edith, 'swarm', 'helper', 0, ''), 'not a swarm');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 0, 'nothing began');
  // it keeps the version which was published when it began
  head := edith.CreateConversation('agent', 'helper', 0, '');
  id := Num(head, 'id');
  CheckEqual(Num(head, 'version'), 1);
  fScript.Say('One.');
  Turn(edith, id, 'r-1', 'Who?');
  CheckEqual(fScript.Request(0).Model, 'test-helper-1');
  Publish(edith, 'helper', 2);
  fScript.Say('Still one.');
  head := Turn(edith, id, 'r-2', 'And now?');
  CheckEqual(Num(head, 'version'), 1, 'what is published later is not it');
  CheckEqual(fScript.Request(1).Model, 'test-helper-1');
  // another one begins with what is published now, or with what was
  other := edith.CreateConversation('agent', 'helper', 0, '');
  CheckEqual(Num(other, 'version'), 2);
  fScript.Say('Two.');
  Turn(edith, Num(other, 'id'), 'r-1', 'Who?');
  CheckEqual(fScript.Request(2).Model, 'test-helper-2');
  other := edith.CreateConversation('agent', 'helper', 1, '');
  CheckEqual(Num(other, 'version'), 1, 'a version which was published');
  fScript.Say('One again.');
  Turn(edith, Num(other, 'id'), 'r-1', 'Who?');
  CheckEqual(fScript.Request(3).Model, 'test-helper-1');
  Check(RefusedCreate(edith, 'agent', 'helper', 3, ''), 'no such version');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 3);
end;

procedure TTestGraphConversationServer.Cancelled;
var
  edith: IGraphService;
  head, sent, events, items: variant;
  id: Int64;
begin
  edith := fSvc[CONV_EDITH];
  Publish(edith, 'helper', 1);
  head := edith.CreateConversation('agent', 'helper', 0, '');
  id := Num(head, 'id');
  Check(Refused(edith, CALL_CANCEL, id, 0, 1), 'no turn to stop');
  // while its model is asked, nothing else is said and it is not closed
  fScript.Say('Too late.', lfrStop, 800);
  sent := edith.SendMessage(id, Num(head, 'revision'), 'r-1', 'Wait.');
  CheckEqual(Txt(sent, 'state'), 'running');
  Check(Refused(edith, CALL_SEND, id, Num(sent, 'revision')),
    'one turn at a time');
  head := edith.ConversationEvents(id, 0, 1);
  CheckEqual(Txt(head, 'state'), 'running');
  Check(Refused(edith, CALL_SEND, id, Num(head, 'revision')),
    'one turn at a time, from what was just read');
  Check(Refused(edith, CALL_CLOSE, id, Num(head, 'revision')),
    'a conversation is closed when it is idle');
  Check(Refused(edith, CALL_CANCEL, id, 0, Num(sent, 'turn') + 1000),
    'another turn');
  // it is stopped at once
  Check(edith.CancelTurn(id, Num(sent, 'turn'), {afterturn=}false));
  head := WaitIdle(edith, id);
  events := Read(edith, id, {events=}true, 200);
  CheckEqual(Count(events, 'run.started'), 1);
  CheckEqual(Count(events, 'run.cancelled'), 1);
  CheckEqual(Count(events, 'run.completed'), 0);
  Check(not edith.CancelTurn(id, Num(sent, 'turn'), false), 'it is over');
  Check(not HasText(Read(edith, id, false, 200), 'Too late.'));
  // and the conversation goes on
  fScript.Say('Back.');
  head := Turn(edith, id, 'r-2', 'Again.');
  events := Read(edith, id, {events=}true, 200);
  CheckEqual(Count(events, 'run.completed'), 1);
  Check(HasText(Read(edith, id, {events=}false, 200), 'Back.'));
  // stopped after what its model answers now: this answer is kept
  fScript.Say('Last.', lfrStop, 400);
  sent := edith.SendMessage(id, Num(head, 'revision'), 'r-3', 'Once more.');
  Check(edith.CancelTurn(id, Num(sent, 'turn'), {afterturn=}true));
  head := WaitIdle(edith, id);
  items := Read(edith, id, {events=}false, 200);
  Check(HasText(items, 'Once more.'));
  Check(HasText(items, 'Last.'), 'what its model said was not lost');
  // closed from what was read, and then only read
  Check(Refused(edith, CALL_CLOSE, id, Num(head, 'revision') - 1),
    'an old revision');
  Check(Refused(edith, CALL_CLOSE, id + 1000, 0), 'no such conversation');
  CheckEqual(Txt(edith.ConversationEvents(id, 0, 1), 'state'), 'idle');
  edith.CloseConversation(id, Num(head, 'revision'));
  head := edith.ConversationEvents(id, 0, 1);
  CheckEqual(Txt(head, 'state'), 'closed');
  Check(Refused(edith, CALL_SEND, id, Num(head, 'revision')),
    'nothing is said any more');
  CheckEqual(_Safe(Read(edith, id, {events=}false, 200))^.Count,
    _Safe(items)^.Count, 'it is still read');
  CheckEqual(Txt(fHead, 'state'), 'closed');
end;

procedure TTestGraphConversationServer.Owners;
var
  edith, agent: IGraphService;
  head, mine: variant;
  id, revision: Int64;
  i, c, asked: PtrInt;
begin
  edith := fSvc[CONV_EDITH];
  Publish(edith, 'helper', 1);
  head := edith.CreateConversation('agent', 'helper', 0, '');
  id := Num(head, 'id');
  fScript.Say('For Edith only.');
  head := Turn(edith, id, 'r-1', 'A secret of Edith.');
  revision := Num(head, 'revision');
  asked := fScript.Count;
  // it is hers alone: not of another editor, of an operator, of an
  // administrator, nor of the program itself
  for i := 0 to high(NAMES) do
    if (i <> CONV_EDITH) and
       (i <> CONV_VERA) then
    begin
      CheckEqual(_Safe(fSvc[i].ListConversations)^.Count, 0, NAMES[i]);
      // nor has any of them her agent
      for c := CALL_CREATE to CALL_LAST do
        Check(Refused(fSvc[i], c, id, revision, Num(head, 'turn')),
          FormatUtf8('% calls %', [NAMES[i], c]));
    end;
  CheckEqual(_Safe(fOwn.ListConversations)^.Count, 0, 'no user');
  for c := CALL_CREATE to CALL_LAST do
    Check(Refused(fOwn, c, id, revision, Num(head, 'turn')),
      FormatUtf8('no user calls %', [c]));
  // a viewer has none of it, and an agent neither, whoever its user is
  for c := CALL_LIST to CALL_LAST do
  begin
    Check(Refused(fSvc[CONV_VERA], c, id, revision, Num(head, 'turn')),
      FormatUtf8('a viewer calls %', [c]));
    Check(PosEx('does not allow', fSaid) > 0, fSaid);
  end;
  agent := TGraphAgentGate.Create(fImpl, 'edith', grAdmin, {everygraph=}true,
    nil);
  for c := CALL_LIST to CALL_LAST do
  begin
    Check(Refused(agent, c, id, revision, Num(head, 'turn')),
      FormatUtf8('an agent calls %', [c]));
    Check(PosEx('not for an agent', fSaid) > 0, fSaid);
  end;
  agent := TGraphAgentGate.Create(fImpl, 'edith', grEditor, {everygraph=}true,
    nil);
  for c := CALL_LIST to CALL_LAST do
    Check(Refused(agent, c, id, revision, Num(head, 'turn')),
      FormatUtf8('her agent calls %', [c]));
  agent := TGraphLocalGate.Create(fImpl);
  for c := CALL_LIST to CALL_LAST do
  begin
    Check(Refused(agent, c, id, revision, Num(head, 'turn')),
      FormatUtf8('a local agent calls %', [c]));
    Check(PosEx('not for an agent', fSaid) > 0, fSaid);
  end;
  agent := nil;
  // nothing of it moved, and nobody was asked
  CheckEqual(fScript.Count, asked);
  head := edith.ConversationEvents(id, 0, 1);
  CheckEqual(Num(head, 'revision'), revision);
  CheckEqual(Txt(head, 'state'), 'idle');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 1);
  // the same agent name is another agent for each of them, and so are
  // their conversations
  Publish(fSvc[CONV_ERIC], 'helper', 1);
  Publish(fOwn, 'helper', 1);
  fScript.Say('For Eric.');
  mine := fSvc[CONV_ERIC].CreateConversation('agent', 'helper', 0, '');
  Check(Num(mine, 'id') <> id);
  Turn(fSvc[CONV_ERIC], Num(mine, 'id'), 'r-1', 'Hi');
  Check(Refused(edith, CALL_ITEMS, Num(mine, 'id')), 'not the one of Edith');
  Check(Refused(fSvc[CONV_ADAM], CALL_EVENTS, Num(mine, 'id')),
    'nor of an administrator');
  CheckEqual(_Safe(fSvc[CONV_ERIC].ListConversations)^.Count, 1);
  CheckEqual(_Safe(edith.ListConversations)^.Count, 1);
  CheckEqual(_Safe(fSvc[CONV_ADAM].ListConversations)^.Count, 0);
  // the program itself talks with no user, and its own agents
  fScript.Say('For nobody.');
  mine := fOwn.CreateConversation('agent', 'helper', 0, '');
  Turn(fOwn, Num(mine, 'id'), 'r-1', 'Hi');
  CheckEqual(_Safe(fOwn.ListConversations)^.Count, 1);
  CheckEqual(Text(Read(fOwn, Num(mine, 'id'), {events=}false, 200), 1),
    'For nobody.');
  Check(Refused(edith, CALL_ITEMS, Num(mine, 'id')), 'not the one of a user');
  Check(Refused(fSvc[CONV_ADAM], CALL_ITEMS, Num(mine, 'id')),
    'nor of an administrator');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 1);
  Check(not HasText(Read(edith, id, {events=}true, 200), 'For nobody.'));
end;

procedure TTestGraphConversationServer.Roles;
var
  eric: IGraphService;
  head: variant;
  id: Int64;
  c: PtrInt;
begin
  eric := fSvc[CONV_ERIC];
  Publish(eric, 'helper', 1);
  head := eric.CreateConversation('agent', 'helper', 0, '');
  id := Num(head, 'id');
  fScript.Say('As an editor.');
  head := Turn(eric, id, 'r-1', 'Hi');
  // an operator who has no agent reads an empty list, and begins nothing
  CheckEqual(_Safe(fSvc[CONV_OMAR].ListConversations)^.Count, 0);
  Check(Refused(fSvc[CONV_OMAR], CALL_CREATE), 'no agent of its own');
  Check(PosEx('does not allow', fSaid) = 0, fSaid);
  // the role counts at each call: an operator goes on with what it began
  fUsers[CONV_ERIC].Role := grOperator;
  fServer.SetUsers(fUsers);
  CheckEqual(_Safe(eric.ListConversations)^.Count, 1);
  fScript.Say('As an operator.');
  head := Turn(eric, id, 'r-2', 'Still there?');
  CheckEqual(Text(Read(eric, id, {events=}false, 200), 3), 'As an operator.');
  CheckEqual(Count(Read(eric, id, {events=}true, 200), 'run.completed'), 2);
  head := eric.CreateConversation('agent', 'helper', 0, '');
  eric.CloseConversation(Num(head, 'id'), Num(head, 'revision'));
  CheckEqual(Txt(eric.ConversationEvents(Num(head, 'id'), 0, 1), 'state'),
    'closed');
  Check(not eric.CancelTurn(id, 1, false), 'an operator may stop, not now');
  // a viewer does not, even for what it began with another role
  fUsers[CONV_ERIC].Role := grViewer;
  fServer.SetUsers(fUsers);
  for c := CALL_LIST to CALL_LAST do
  begin
    Check(Refused(eric, c, id, 0, 1), FormatUtf8('a viewer calls %', [c]));
    Check(PosEx('does not allow', fSaid) > 0, fSaid);
  end;
  CheckEqual(fScript.Count, 2);
  // and it is all there when its role comes back
  fUsers[CONV_ERIC].Role := grEditor;
  fServer.SetUsers(fUsers);
  CheckEqual(_Safe(eric.ListConversations)^.Count, 2);
  CheckEqual(_Safe(Read(eric, id, {events=}false, 200))^.Count, 4);
  fScript.Say('As an editor again.');
  Turn(eric, id, 'r-3', 'And now?');
  CheckEqual(fScript.Count, 3);
end;

procedure TTestGraphConversationServer.Team;
var
  edith: IGraphService;
  head, items, events, pair: variant;
  id: Int64;
  i: PtrInt;
begin
  edith := fSvc[CONV_EDITH];
  Publish(edith, 'manager', 1);
  Publish(edith, 'reviewer', 1);
  CheckEqual(edith.SaveSwarmVersion('audit', _JsonFast('{"members":[{"agent":' +
    '"manager","version":1},{"agent":"reviewer","version":1}],' +
    '"entryPoints":["manager"],"communicationFlows":[{"from":"manager",' +
    '"to":"reviewer","mode":"delegate"}],"maxCalls":1,"maxDepth":1,' +
    '"maxUsd":0.1}'), 0), 1);
  // only a published swarm, by one of its entry points
  Check(RefusedCreate(edith, 'swarm', 'audit', 0, ''), 'a draft');
  edith.PublishSwarm('audit', 1);
  Check(RefusedCreate(edith, 'swarm', 'audit', 2, ''), 'no such version');
  Check(RefusedCreate(edith, 'swarm', 'audit', 0, 'nobody'), 'not a member');
  Check(RefusedCreate(edith, 'swarm', 'audit', 0, 'reviewer'),
    'a member which is no entry point');
  Check(RefusedCreate(edith, 'agent', 'audit', 0, ''), 'not an agent');
  Check(RefusedCreate(fSvc[CONV_ERIC], 'swarm', 'audit', 0, ''),
    'the swarm of another user');
  Check(RefusedCreate(fSvc[CONV_ADAM], 'swarm', 'audit', 0, ''),
    'the swarm of a user, for an administrator');
  CheckEqual(_Safe(edith.ListConversations)^.Count, 0);
  head := edith.CreateConversation('swarm', 'audit', 0, 'manager');
  CheckEqual(Txt(head, 'kind'), 'swarm');
  CheckEqual(Txt(head, 'name'), 'audit');
  CheckEqual(Num(head, 'version'), 1);
  CheckEqual(Txt(head, 'entry'), 'manager');
  head := edith.CreateConversation('swarm', 'audit', 0, '');
  id := Num(head, 'id');
  CheckEqual(Txt(head, 'kind'), 'swarm');
  CheckEqual(Num(head, 'version'), 1);
  // its manager asks its reviewer, then answers the user
  fScript.Call('delegate', '{"agent":"reviewer","task":"Check the item."}');
  fScript.Say('Checked.');
  fScript.Say('Accepted.');
  head := Turn(edith, id, 'r-1', 'Check.');
  CheckEqual(fScript.Count, 3);
  CheckEqual(fScript.Request(0).Model, 'test-manager-1');
  CheckEqual(fScript.Request(1).Model, 'test-reviewer-1');
  CheckEqual(fScript.LastContent(1), 'Check the item.');
  // the user sees what it said and what it was answered
  items := Read(edith, id, {events=}false, 200);
  CheckEqual(_Safe(items)^.Count, 2);
  CheckEqual(Txt(_Safe(items)^.Values[0], 'kind'), 'user');
  CheckEqual(Text(items, 0), 'Check.');
  CheckEqual(Txt(_Safe(items)^.Values[1], 'kind'), 'assistant');
  CheckEqual(Text(items, 1), 'Accepted.');
  Check(not HasText(items, 'Checked.'), 'not what its members told');
  Check(not HasText(items, 'Check the item.'));
  // two members are read apart, whichever is named first
  pair := Read(edith, id, {events=}false, 200, 'manager', 'reviewer');
  CheckEqual(_Safe(pair)^.Count, 2);
  Check(HasText(pair, 'Check the item.'));
  Check(HasText(pair, 'Checked.'));
  Check(not HasText(pair, 'Accepted.'), 'not what the user was told');
  Check(not HasText(pair, 'Check.'));
  for i := 0 to _Safe(pair)^.Count - 1 do
    Check((Txt(_Safe(pair)^.Values[i], 'kind') = 'user') or
          (Txt(_Safe(pair)^.Values[i], 'kind') = 'assistant'),
      'only messages');
  CheckEqual(_Safe(Read(edith, id, {events=}false, 200, 'reviewer',
    'manager'))^.Count, 2);
  CheckEqual(_Safe(Read(edith, id, {events=}false, 1, 'manager',
    'reviewer'))^.Count, 2, 'page after page too');
  // the events have them all, with the tool which made one ask the other
  events := Read(edith, id, {events=}true, 200);
  Check(_Safe(events)^.Count > 4);
  Check(Count(events, 'tool.started') >= 1);
  CheckEqual(Count(events, 'tool.started'), Count(events, 'tool.completed'));
  Check(Count(events, 'run.started') >= 1);
  Check(Count(events, 'run.completed') >= 1);
  CheckEqual(Count(events, 'run.failed'), 0);
  Check(HasText(events, 'Accepted.'));
  Check(HasText(events, 'Checked.'));
  CheckEqual(_Safe(Read(edith, id, {events=}true, 2))^.Count,
    _Safe(events)^.Count);
  // what its agents are is in none of it
  Check(PosEx('Private instruction.', VariantSaveJson(events)) = 0);
  Check(PosEx('test-manager', VariantSaveJson(events)) = 0);
  // nor is any of it the one of somebody else
  Check(Refused(fSvc[CONV_ERIC], CALL_ITEMS, id));
  Check(Refused(fSvc[CONV_ADAM], CALL_EVENTS, id));
end;

end.
