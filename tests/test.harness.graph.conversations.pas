/// private conversations across real service lifetimes
unit test.harness.graph.conversations;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.core.unicode,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm.types,
  harness.dom.agent.version,
  harness.dom.conversation,
  harness.dom.graph.kinds,
  harness.dom.graph.value,
  harness.app.session,
  harness.app.stage,
  harness.app.nodes,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.agent;

type
  TTestGraphConversations = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fRunner: TAgentRunner;
    fStage: TAgentStage;
    fRegistry: TNodeRegistry;
    fScript: TScriptedClient;
    fImpl: TGraphService;
    fSvc: IGraphService;
    fFile: TFileName;
    fCancel, fLater: boolean;
    fId: Int64;
    procedure Open;
    procedure Shut;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure Publish(const aName: RawUtf8);
    function NewChat: Int64;
    function Wait(aId: Int64): variant;
    procedure Event(const aEvent: TAgentEvent);
  published
    procedure Restart;
    procedure Team;
    procedure Cancellation;
    procedure Shutdown;
    procedure Orphan;
    procedure Cursor;
  end;

implementation

procedure TTestGraphConversations.Open;
begin
  fDb := THarnessDatabase.Create(fFile);
  fScript := TScriptedClient.Create;
  fRunner := TAgentRunner.Create(fScript);
  fRunner.Prices.Add('test-*', 1, 10);
  fStage := TAgentStage.Create(fRunner, fDb.Trees, fDb.Sessions);
  fRegistry := TNodeRegistry.Create;
  RegisterBaseNodes(fRegistry, nil, fStage);
  fImpl := TGraphService.Create(fDb, fRegistry);
  fSvc := fImpl;
end;

procedure TTestGraphConversations.Shut;
begin
  fSvc := nil;
  FreeAndNil(fRegistry);
  FreeAndNil(fStage);
  FreeAndNil(fRunner);
  FreeAndNil(fDb);
end;

procedure TTestGraphConversations.Publish(const aName: RawUtf8);
begin
  fSvc.SaveAgentVersion(aName, _ObjFast(['model', 'test-model',
    'systemPrompt', 'Never copy this private instruction.']), 0);
  fSvc.ApproveAgentVersion(aName, 1);
  fSvc.PublishAgent(aName, 1);
end;

function TTestGraphConversations.NewChat: Int64;
begin
  result := _Safe(fSvc.CreateConversation('agent', 'lead', 0, ''))^.I['id'];
end;

procedure TTestGraphConversations.MethodSetup;
begin
  fFile := TemporaryFileName;
  Open;
  Publish('lead');
  fId := NewChat;
  fCancel := false;
end;

procedure TTestGraphConversations.MethodCleanUp;
begin
  Shut;
  DeleteFile(fFile);
end;

function TTestGraphConversations.Wait(aId: Int64): variant;
var
  i: integer;
begin
  for i := 1 to 500 do
  begin
    result := fSvc.ConversationEvents(aId, 0, 200);
    if _Safe(result)^.U['state'] <> 'running' then
      exit;
    SleepHiRes(10);
  end;
  Check(false, 'the turn did not finish');
end;

procedure TTestGraphConversations.Restart;
var
  other, rev: Int64;
  page: variant;
  req: TLlmChatRequest;
begin
  other := NewChat;
  fScript.Call('list_files', '{}');
  fScript.Say('first answer');
  fSvc.SendMessage(fId, 0, 'one', 'first question');
  page := Wait(fId);
  Check(PosEx('run.completed', VariantSaveJson(page)) > 0, VariantSaveJson(page));
  CheckEqual(PosEx('private instruction', VariantSaveJson(page)), 0);
  rev := _Safe(page)^.I['revision'];
  Shut;
  Open;
  CheckEqual(_Safe(fSvc.ListConversations)^.Count, 2);
  CheckEqual(_Safe(fSvc.SendMessage(fId, 0, 'one', 'first question'))^.I['turn'], 1);
  CheckEqual(fScript.Count, 0);
  fScript.Say('second answer');
  fSvc.SendMessage(fId, rev, 'two', 'next question');
  page := Wait(fId);
  Check(PosEx('run.completed', VariantSaveJson(page)) > 0);
  req := fScript.Request(0);
  if CheckEqual(length(req.Messages), 6) then
  begin
    CheckEqual(req.Messages[1].Content, 'first question');
    CheckEqual(length(req.Messages[2].ToolCalls), 1);
    Check(req.Messages[3].Role = lrTool);
    CheckEqual(req.Messages[3].ToolCallId, req.Messages[2].ToolCalls[0].Id);
    CheckEqual(req.Messages[4].Content, 'first answer');
    CheckEqual(req.Messages[5].Content, 'next question');
  end;
  fScript.Say('alone');
  fSvc.SendMessage(other, 0, 'one', 'different thread');
  Wait(other);
  CheckEqual(length(fScript.Request(1).Messages), 2);
  CheckEqual(_Safe(fSvc.ConversationItems(fId, 0, 100, '', ''))^.A['items']^.Count, 4);
  fSvc.CloseConversation(fId, _Safe(page)^.I['revision']);
  try
    fSvc.SendMessage(fId, _Safe(page)^.I['revision'] + 1, 'closed', 'no');
    Check(false);
  except
    on E: EGraph do
      Check(true);
  end;
end;

procedure TTestGraphConversations.Team;
var
  id, rev: Int64;
  page: variant;
  s: RawUtf8;
begin
  Publish('reviewer');
  fSvc.SaveSwarmVersion('duo', _JsonFast('{"members":[{"agent":"lead","version":1},' +
    '{"agent":"reviewer","version":1}],"entryPoints":["lead"],' +
    '"communicationFlows":[{"from":"lead","to":"reviewer","mode":"delegate"}]}'), 0);
  fSvc.PublishSwarm('duo', 1);
  id := _Safe(fSvc.CreateConversation('swarm', 'duo', 0, ''))^.I['id'];
  fScript.Call('delegate', '{"agent":"reviewer","task":"check privately"}');
  fScript.Say('private answer');
  fScript.Say('public answer');
  fSvc.SendMessage(id, 0, 'one', 'help');
  page := Wait(id);
  rev := _Safe(page)^.I['revision'];
  Check(PosEx('delegation.completed', VariantSaveJson(page)) > 0);
  s := VariantSaveJson(fSvc.ConversationItems(id, 0, 100, '', ''));
  Check(PosEx('private answer', s) = 0);
  Check(PosEx('public answer', s) > 0);
  s := VariantSaveJson(fSvc.ConversationItems(id, 0, 100, 'reviewer', 'lead'));
  Check(PosEx('private answer', s) > 0);
  Check(PosEx('check privately', s) > 0);
  Check(PosEx(FormatUtf8('"parentRunId":"c%/t1"', [id]), s) > 0);
  Check(PosEx(FormatUtf8('"runId":"c%/t1/s', [id]), s) > 0);
  Check(PosEx('public answer', s) = 0);
  fScript.Call('delegate', '{"agent":"reviewer","task":"again"}');
  fScript.Say('checked');
  fScript.Say('done');
  fSvc.SendMessage(id, rev, 'two', 'more');
  Wait(id);
  if CheckEqual(length(fScript.Request(4).Messages), 4) then
    CheckEqual(fScript.Request(4).Messages[2].Content, 'private answer');
end;

procedure TTestGraphConversations.Event(const aEvent: TAgentEvent);
begin
  if fCancel and (aEvent.Kind = aeToolCall) then
  begin
    fCancel := false;
    fSvc.CancelTurn(fId, 1, fLater);
  end;
end;

procedure TTestGraphConversations.Cancellation;
var
  i: integer;
  page: variant;
  s: RawUtf8;
begin
  fRunner.OnEvent := Event;
  for i := 0 to 1 do
  begin
    fId := NewChat;
    fCancel := true;
    fLater := i = 1;
    fScript.Call('list_files', '{}');
    fSvc.SendMessage(fId, 0, 'one', 'check');
    page := Wait(fId);
    s := VariantSaveJson(page);
    Check(PosEx('run.cancelled', s) > 0, s);
    CheckEqual(fScript.Count, i + 1);
    Check(not fSvc.CancelTurn(fId, 1, false));
    Check(not fCancel);
  end;
end;

procedure TTestGraphConversations.Shutdown;
var
  other: Int64;
begin
  other := NewChat;
  fScript.Say('late', lfrStop, 300);
  fSvc.SendMessage(fId, 0, 'pending', 'start');
  fImpl.Conversations.Shutdown;
  try
    fSvc.SendMessage(other, 0, 'late', 'start');
    Check(false);
  except
    on E: EGraph do
      Check(true);
  end;
  Shut;
  Open;
  Check(PosEx('run.cancelled', VariantSaveJson(fSvc.ConversationEvents(fId, 0, 100))) > 0);
  CheckEqual(_Safe(fSvc.ConversationEvents(other, 0, 100))^.I['revision'], 0);
end;

procedure TTestGraphConversations.Orphan;
var
  row: TOrmConversation;
  item: TOrmConversationItem;
  page: variant;
begin
  row := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  try
    Check(fDb.Conversations.Load(AgentRunScope(''), fId, row));
    row.Turn := 1;
    row.State := CONVERSATION_RUNNING;
    item.Kind := 'run.started';
    fDb.Conversations.Append(row, item);
    page := fSvc.ConversationEvents(fId, 0, 100);
    CheckEqual(_Safe(page)^.U['state'], 'idle');
    Check(PosEx('run.interrupted', VariantSaveJson(page)) > 0);
    CheckEqual(_Safe(fSvc.ConversationEvents(fId, 0, 100))^.I['revision'], 2);
    fScript.Say('Recovered');
    fSvc.SendMessage(fId, 2, 'retry', 'next');
    Wait(fId);
    CheckEqual(fScript.Count, 1);
  finally
    item.Free;
    row.Free;
  end;
end;

procedure TTestGraphConversations.Cursor;
var
  page: variant;
  cursor, last: Int64;
  n: integer;
begin
  fScript.Say('reply', lfrStop, 100);
  fSvc.SendMessage(fId, 0, 'once', 'question');
  fSvc.SendMessage(fId, 0, 'once', 'question');
  try
    fSvc.SendMessage(fId, 0, 'different', 'stale');
    Check(false);
  except
    on E: EGraph do
      Check(true);
  end;
  page := Wait(fId);
  CheckEqual(fScript.Count, 1);
  last := _Safe(page)^.I['revision'];
  cursor := 0;
  n := 0;
  repeat
    page := fSvc.ConversationEvents(fId, cursor, 1);
    CheckEqual(_Safe(page)^.A['items']^.Count, 1);
    CheckEqual(_Safe(page)^.I['cursor'], cursor + 1);
    inc(n);
    cursor := _Safe(page)^.I['cursor'];
  until not _Safe(page)^.B['more'] or (n > 100);
  CheckEqual(cursor, last);
  CheckEqual(_Safe(fSvc.ConversationEvents(fId, cursor, 1))^.A['items']^.Count, 0);
end;

end.
