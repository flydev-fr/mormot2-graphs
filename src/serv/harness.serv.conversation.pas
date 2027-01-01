/// Private, version-pinned conversations over the graph service
unit harness.serv.conversation;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.core.unicode,
  mormot.core.variants,
  mormot.orm.core,
  mormot.ai.llm.types,
  harness.dom.agent,
  harness.dom.agent.version,
  harness.dom.conversation,
  harness.dom.graph.kinds,
  harness.dom.graph.value,
  harness.app.agent.version,
  harness.app.conversation,
  harness.app.graph,
  harness.app.graph.mask,
  harness.app.nodes.swarm,
  harness.app.session,
  harness.app.swarm,
  harness.serv.graph.job;

type
  TConversationHub = class
  protected
    fLock: TOSLock;
    fClosing: boolean;
    fStore: IConversationStore;
    fAgents: TAgentWriter;
    fSwarms: TSwarmWriter;
    fRegistry: TNodeRegistry;
    fRunner: TGraphRunner;
    fHost: TGraphJobHost;
    fJobs: array of TThread;
    function Resolve(const aUser: RawUtf8; aRow: TOrmConversation): variant;
    procedure Need(const aUser: RawUtf8; aId: Int64; aRow: TOrmConversation);
    function Page(const aUser: RawUtf8; aId, aAfter: Int64; aLimit: integer;
      const aFirst, aSecond: RawUtf8; aEvents: boolean): variant;
    procedure Reap;
    procedure CheckOpen;
  public
    constructor Create(const aStore: IConversationStore; aAgents: TAgentWriter;
      aSwarms: TSwarmWriter; aRegistry: TNodeRegistry; aRunner: TGraphRunner;
      aHost: TGraphJobHost);
    destructor Destroy; override;
    procedure Shutdown;
    function ListConversations(const aUser: RawUtf8): variant;
    function CreateConversation(const aUser, aKind, aName: RawUtf8;
      aVersion: integer; const aEntry: RawUtf8): variant;
    function SendMessage(const aUser: RawUtf8; aConversation, aRevision: Int64;
      const aRequest, aText: RawUtf8): variant;
    function ConversationItems(const aUser: RawUtf8; aConversation,
      aAfter: Int64; aLimit: integer; const aFirst, aSecond: RawUtf8): variant;
    function ConversationEvents(const aUser: RawUtf8; aConversation,
      aAfter: Int64; aLimit: integer): variant;
    function CancelTurn(const aUser: RawUtf8; aConversation, aTurn: Int64;
      aAfterTurn: boolean): boolean;
    procedure CloseConversation(const aUser: RawUtf8; aConversation, aRevision: Int64);
  end;

implementation

const
  MAX_TURN_THREADS = 64;
  MAX_PROMPT_BYTES = 65536;
  HISTORY_MESSAGES = 96;

type
  TConversationWorker = class(TThread)
  public
    Hub: TConversationHub;
    Row: TOrmConversation;
    Definition: variant;
    Prompt: RawUtf8;
    Cancel: ICancelToken;
    Later, Done: integer;
    Broken: boolean;
    procedure Execute; override;
    destructor Destroy; override;
  end;

  /// Bound to one worker. Delegations are synchronous and never share a journal
  // with another turn. Public payloads never contain raw provider messages.
  TTurnJournal = class(TAgentJournal)
  public
    Job: TConversationWorker;
    Rows: TOrmConversationItemObjArray;
    Stack: TRawUtf8DynArray;
    procedure EnterChild; override;
    procedure LeaveChild; override;
    procedure Add(const aKind, aAgent, aCaller, aCall: RawUtf8;
      const aPayload: variant; const aProtocol: RawUtf8 = '');
    function History(const aAgent, aCaller: RawUtf8): TLlmMessageDynArray; override;
    procedure Message(const aAgent, aCaller: RawUtf8;
      const aMessage: TLlmMessage); override;
    procedure Calling(const aAgent, aCaller: RawUtf8;
      const aCall: TLlmToolCall); override;
    function FinishRound: boolean; override;
    destructor Destroy; override;
  end;

function Header(aRow: TOrmConversation): variant;
begin
  result := _ObjFast(['id', aRow.IDValue, 'kind', aRow.Kind,
    'name', aRow.Name, 'entry', aRow.Entry, 'version', aRow.Version,
    'revision', aRow.Revision, 'turn', aRow.Turn, 'state', aRow.State]);
end;

function RootRun(aId, aTurn: Int64): RawUtf8;
begin
  result := FormatUtf8('c%/t%', [aId, aTurn]);
end;

procedure TTurnJournal.EnterChild;
begin
  AddRawUtf8(Stack, FormatUtf8('%/s%', [RootRun(Job.Row.IDValue, Job.Row.Turn),
    Job.Row.Revision + 1]));
end;

procedure TTurnJournal.LeaveChild;
begin
  SetLength(Stack, high(Stack));
end;

procedure TTurnJournal.Add(const aKind, aAgent, aCaller, aCall: RawUtf8;
  const aPayload: variant; const aProtocol: RawUtf8);
var
  item: TOrmConversationItem;
begin
  item := TOrmConversationItem.Create;
  try
    item.Kind := aKind;
    if Stack <> nil then
    begin
      item.RunId := Stack[high(Stack)];
      if high(Stack) > 0 then
        item.ParentRunId := Stack[high(Stack) - 1]
      else
        item.ParentRunId := RootRun(Job.Row.IDValue, Job.Row.Turn);
    end;
    item.AgentId := aAgent;
    item.CallerAgentId := aCaller;
    item.ToolCallId := aCall;
    item.Payload := aPayload;
    item.Protocol := aProtocol;
    try
      Job.Hub.fStore.Append(Job.Row, item);
    except
      // Even if a delegate translates the error into a tool result, no
      // further tool may run without a durable record of the preceding one.
      Job.Broken := true;
      Job.Cancel.Cancel;
      raise;
    end;
  finally
    item.Free;
  end;
end;

function TTurnJournal.History(const aAgent, aCaller: RawUtf8): TLlmMessageDynArray;
begin
  Add('agent.started', aAgent, aCaller, '', _ObjFast([]));
  result := ConversationHistory(Rows, aAgent, aCaller, HISTORY_MESSAGES);
end;

procedure TTurnJournal.Message(const aAgent, aCaller: RawUtf8;
  const aMessage: TLlmMessage);
var
  kind, text: RawUtf8;
  payload: variant;
  saved: TLlmMessage;
  i: PtrInt;
begin
  case aMessage.Role of
    lrUser: kind := 'user';
    lrAssistant: kind := 'assistant';
    lrTool: kind := 'tool.completed';
  else
    exit;
  end;
  if aMessage.Role = lrTool then
    payload := _ObjFast(['tool', aMessage.Name,
      'failed', StartWithExact(aMessage.Content, 'Error: ')])
  else
  begin
    text := MaskText(aMessage.Content);
    payload := _ObjFast(['text', text]);
  end;
  saved := aMessage;
  saved.Content := MaskText(saved.Content);
  saved.Reasoning := MaskText(saved.Reasoning);
  if saved.ToolCalls <> nil then
  begin
    saved.ToolCalls := copy(aMessage.ToolCalls);
    for i := 0 to high(saved.ToolCalls) do
      saved.ToolCalls[i].ArgumentsJson := MaskText(saved.ToolCalls[i].ArgumentsJson);
  end;
  Add(kind, aAgent, aCaller, aMessage.ToolCallId, payload,
    ConversationProtocol(saved));
  if (aMessage.Role = lrTool) and (aMessage.Name = DELEGATE_TOOL) then
    Add('delegation.completed', aAgent, aCaller, aMessage.ToolCallId, payload);
end;

procedure TTurnJournal.Calling(const aAgent, aCaller: RawUtf8;
  const aCall: TLlmToolCall);
begin
  Add('tool.started', aAgent, aCaller, aCall.Id, _ObjFast(['tool', aCall.Name]));
  if aCall.Name = DELEGATE_TOOL then
    Add('delegation.started', aAgent, aCaller, aCall.Id, _ObjFast([]));
end;

function TTurnJournal.FinishRound: boolean;
begin
  result := InterlockedCompareExchange(Job.Later, 0, 0) <> 0;
end;

destructor TTurnJournal.Destroy;
begin
  ObjArrayClear(Rows);
  inherited Destroy;
end;

destructor TConversationWorker.Destroy;
begin
  inherited Destroy;
  Row.Free;
end;

procedure TConversationWorker.Execute;
var
  log: TTurnJournal;
  run: TNodeRun;
  session: TOrmAgentSession;
  node: INodeKind;
  status, reason: RawUtf8;
  slot: boolean;
begin
  if Terminated or (Row = nil) then
    exit;
  log := TTurnJournal.Create;
  log.Job := self;
  slot := false;
  session := nil;
  run := nil;
  status := 'run.failed';
  reason := 'failed';
  try
    try
      log.Add('run.started', Row.Entry, '', '', _ObjFast([]));
      while not Cancel.Cancelled do
      begin
        slot := Hub.fHost.TrySlot;
        if slot then
          break;
        SleepHiRes(20);
      end;
      if slot and not Cancel.Cancelled then
      begin
        log.Rows := Hub.fStore.Read(Row.Owner, Row.IDValue, 0, 0);
        run := TNodeRun.Create;
        run.NodeId := Row.Name;
        run.Cancel := Cancel;
        run.Secrets := Hub.fRunner.Secrets;
        run.AgentDefinition := Definition;
        node := Hub.fRegistry.Find('swarm');
        session := (node as TSwarmNode).Converse(run, Row.Entry, Prompt, log,
          Hub.fHost.TurnLimit);
        reason := ToText(session.Stop);
        log.Add('usage.updated', Row.Entry, '', '', _ObjFast([
          'usd', session.Usd, 'priced', session.Priced,
          'promptTokens', session.PromptTokens,
          'completionTokens', session.CompletionTokens]));
        case session.Stop of
          asCompleted: status := 'run.completed';
          asCancelled: status := 'run.cancelled';
        end;
      end;
    except
      // A provider exception may include a URL, a header or a whole answer.
      on E: Exception do
        status := 'run.failed';
    end;
    if Broken then
    begin
      reason := 'journal';
      status := 'run.failed';
    end
    else if Cancel.Cancelled and ((session = nil) or (session.Stop <> asCompleted)) then
    begin
      status := 'run.cancelled';
      reason := 'cancelled';
    end;
    Row.State := 'idle';
    log.Add(status, Row.Entry, '', '', _ObjFast(['reason', reason]));
  finally
    if slot then
      Hub.fHost.LeaveSlot;
    session.Free;
    run.Free;
    log.Free;
    VarClear(Definition);
    Prompt := '';
    InterlockedExchange(Done, 1);
  end;
end;

constructor TConversationHub.Create(const aStore: IConversationStore;
  aAgents: TAgentWriter; aSwarms: TSwarmWriter; aRegistry: TNodeRegistry;
  aRunner: TGraphRunner; aHost: TGraphJobHost);
begin
  inherited Create;
  fLock.Init;
  fStore := aStore;
  fAgents := aAgents;
  fSwarms := aSwarms;
  fRegistry := aRegistry;
  fRunner := aRunner;
  fHost := aHost;
  // The read-only graphmcp database deliberately opens no conversation tables.
  if fStore <> nil then
    fStore.Interrupt;
end;

procedure TConversationHub.CheckOpen;
begin
  if fClosing then
    EGraph.RaiseU('The conversation service is closing');
end;

procedure TConversationHub.Shutdown;
var
  jobs: array of TThread;
  i: PtrInt;
begin
  fLock.Lock;
  try
    fClosing := true;
    jobs := fJobs;
    fJobs := nil;
    for i := 0 to high(jobs) do
      TConversationWorker(jobs[i]).Cancel.Cancel;
  finally
    fLock.UnLock;
  end;
  for i := 0 to high(jobs) do
  begin
    jobs[i].WaitFor;
    jobs[i].Free;
  end;
end;

destructor TConversationHub.Destroy;
begin
  Shutdown;
  fLock.Done;
  inherited Destroy;
end;

procedure TConversationHub.Reap;
var
  i: PtrInt;
begin
  for i := high(fJobs) downto 0 do
    if InterlockedCompareExchange(TConversationWorker(fJobs[i]).Done, 0, 0) <> 0 then
    begin
      fJobs[i].Free;
      fJobs[i] := fJobs[high(fJobs)];
      SetLength(fJobs, high(fJobs));
    end;
end;

procedure TConversationHub.Need(const aUser: RawUtf8; aId: Int64;
  aRow: TOrmConversation);
var
  i: PtrInt;
  job: TConversationWorker;
  item: TOrmConversationItem;
begin
  CheckOpen;
  if (fStore = nil) or not fStore.Load(AgentRunScope(aUser), aId, aRow) then
    EGraph.RaiseU('Unknown conversation');
  if aRow.State <> CONVERSATION_RUNNING then
    exit;
  // Under fLock, a running turn without a worker could not commit its
  // final event. Re-read once the worker has finished to avoid a stale page.
  for i := 0 to high(fJobs) do
  begin
    job := TConversationWorker(fJobs[i]);
    if (job.Row.IDValue = aId) and (job.Row.Turn = aRow.Turn) and
       (InterlockedCompareExchange(job.Done, 0, 0) = 0) then
      exit;
  end;
  if not fStore.Load(AgentRunScope(aUser), aId, aRow) then
    EGraph.RaiseU('Unknown conversation');
  if aRow.State = CONVERSATION_RUNNING then
  begin
    item := TOrmConversationItem.Create;
    try
      item.Kind := 'run.interrupted';
      aRow.State := CONVERSATION_IDLE;
      fStore.Append(aRow, item);
    finally
      item.Free;
    end;
  end;
end;

function TConversationHub.Resolve(const aUser: RawUtf8;
  aRow: TOrmConversation): variant;
var
  resolved, def, member: variant;
  list: PDocVariantData;
  i: PtrInt;
begin
  if (fStore = nil) or (fRegistry.Find('swarm') = nil) then
    EGraph.RaiseU('This service has no conversation runner');
  if aRow.Kind = 'agent' then
    resolved := fAgents.Resolve(aUser, aRow.Name, aRow.Version)
  else if aRow.Kind = 'swarm' then
    resolved := fSwarms.Resolve(aUser, aRow.Name, aRow.Version)
  else
    EGraph.RaiseU('Choose an agent or a swarm');
  if not DocGet(resolved, 'definition', def) then
    EGraph.RaiseU('A conversation needs a published version');
  aRow.Version := _Safe(resolved)^.I['version'];
  aRow.Name := _Safe(resolved)^.U['name'];
  if aRow.Kind = 'agent' then
  begin
    if (aRow.Entry <> '') and not IdemPropNameU(aRow.Entry, aRow.Name) then
      EGraph.RaiseU('Only a swarm can choose an entry point');
    aRow.Entry := aRow.Name;
    member := _ObjFast(['agent', aRow.Name, 'version', aRow.Version,
      'definition', def]);
    result := _ObjFast(['members', _ArrFast([member]),
      'entryPoints', _ArrFast([aRow.Name])]);
    exit;
  end;
  result := def;
  list := _Safe(def)^.A['entryPoints'];
  for i := 0 to list^.Count - 1 do
    if (aRow.Entry = '') or IdemPropNameU(aRow.Entry, ValueText(list^.Values[i])) then
    begin
      aRow.Entry := ValueText(list^.Values[i]);
      exit;
    end;
  EGraph.RaiseU('Unknown entry point for this swarm');
end;

function TConversationHub.CreateConversation(const aUser, aKind, aName: RawUtf8;
  aVersion: integer; const aEntry: RawUtf8): variant;
var
  row: TOrmConversation;
begin
  row := TOrmConversation.Create;
  fLock.Lock;
  try
    CheckOpen;
    if (aKind = 'agent') and (aEntry <> '') then
      EGraph.RaiseU('Only a swarm can choose an entry point');
    row.Owner := AgentRunScope(aUser);
    row.Kind := aKind;
    row.Name := aName;
    row.Version := aVersion;
    row.Entry := aEntry;
    Resolve(aUser, row);
    fStore.CreateConversation(row);
    result := Header(row);
  finally
    fLock.UnLock;
    row.Free;
  end;
end;

function TConversationHub.ListConversations(const aUser: RawUtf8): variant;
var
  rows: TOrmConversationObjArray;
  i: PtrInt;
begin
  if fStore = nil then
    EGraph.RaiseU('This service has no conversation store');
  fLock.Lock;
  try
    CheckOpen;
    rows := fStore.List(AgentRunScope(aUser));
  finally
    fLock.UnLock;
  end;
  try
    TDocVariant.NewFast(result, dvArray);
    for i := high(rows) downto 0 do
      _Safe(result)^.AddItem(Header(rows[i]));
  finally
    ObjArrayClear(rows);
  end;
end;

function TConversationHub.SendMessage(const aUser: RawUtf8;
  aConversation, aRevision: Int64; const aRequest, aText: RawUtf8): variant;
var
  row: TOrmConversation;
  item: TOrmConversationItem;
  job: TConversationWorker;
  def: variant;
  clean: RawUtf8;
  i: PtrInt;
begin
  if (TrimU(aRequest) = '') or (length(aRequest) > 128) or
     (TrimU(aText) = '') or (length(aText) > MAX_PROMPT_BYTES) then
    EGraph.RaiseU('Supply a request id and a message up to 64 KiB');
  for i := 1 to length(aRequest) do
    if not (aRequest[i] in ['a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-', ':', '{', '}']) then
      EGraph.RaiseU('Use a simple request identifier');
  clean := MaskText(aText);
  row := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  fLock.Lock;
  try
    Reap;
    Need(aUser, aConversation, row);
    if fStore.Request(row.Owner, aConversation, aRequest, item) then
    begin
      if _Safe(item.Payload)^.U['text'] <> clean then
        EGraph.RaiseU('This request id was used for another message');
      result := Header(row);
      _Safe(result)^.AddValue('acceptedTurn', item.Turn);
      exit;
    end;
    if (row.Revision <> aRevision) or (row.State <> 'idle') then
      EGraph.RaiseU('The conversation changed or is not idle. Read it again');
    if length(fJobs) >= MAX_TURN_THREADS then
      EGraph.RaiseU('Too many conversations are waiting');
    def := Resolve(aUser, row);
    item.Kind := 'user';
    item.Request := aRequest;
    item.AgentId := row.Entry;
    item.Payload := _ObjFast(['text', clean, 'requestId', aRequest]);
    item.Protocol := ConversationProtocol(LlmMessage(lrUser, clean));
    row.Turn := row.Turn + 1;
    row.State := 'running';
    job := TConversationWorker.Create(true);
    try
      job.Hub := self;
      job.Cancel := TAgentCancel.Create;
      job.Definition := def;
      job.Prompt := clean;
      fStore.Append(row, item);
      result := Header(row);
      _Safe(result)^.AddValue('acceptedTurn', row.Turn);
      job.Row := row;
      row := nil;
      SetLength(fJobs, length(fJobs) + 1);
      try
        job.Start;
      except
        SetLength(fJobs, high(fJobs));
        raise;
      end;
      fJobs[high(fJobs)] := job;
      job := nil;
    finally
      job.Free;
    end;
  finally
    fLock.UnLock;
    item.Free;
    row.Free;
  end;
end;

function TConversationHub.CancelTurn(const aUser: RawUtf8;
  aConversation, aTurn: Int64; aAfterTurn: boolean): boolean;
var
  row: TOrmConversation;
  job: TConversationWorker;
  i: PtrInt;
begin
  result := false;
  row := TOrmConversation.Create;
  fLock.Lock;
  try
    Need(aUser, aConversation, row);
    if (row.Turn <> aTurn) or (row.State <> 'running') then
      exit;
    for i := 0 to high(fJobs) do
    begin
      job := TConversationWorker(fJobs[i]);
      if (job.Row.IDValue = aConversation) and (job.Row.Turn = aTurn) then
      begin
        if aAfterTurn then
          InterlockedExchange(job.Later, 1)
        else
          job.Cancel.Cancel;
        result := true;
        exit;
      end;
    end;
  finally
    fLock.UnLock;
    row.Free;
  end;
end;

procedure TConversationHub.CloseConversation(const aUser: RawUtf8;
  aConversation, aRevision: Int64);
var
  row: TOrmConversation;
  item: TOrmConversationItem;
begin
  row := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  fLock.Lock;
  try
    Need(aUser, aConversation, row);
    if (row.Revision <> aRevision) or (row.State <> 'idle') then
      EGraph.RaiseU('Only the current idle conversation can be closed');
    row.State := 'closed';
    item.Kind := 'conversation.closed';
    item.Payload := _ObjFast([]);
    fStore.Append(row, item);
  finally
    fLock.UnLock;
    item.Free;
    row.Free;
  end;
end;

function TConversationHub.Page(const aUser: RawUtf8; aId, aAfter: Int64;
  aLimit: integer; const aFirst, aSecond: RawUtf8; aEvents: boolean): variant;
var
  row: TOrmConversation;
  rows: TOrmConversationItemObjArray;
  item: TOrmConversationItem;
  items, value: variant;
  i: PtrInt;
  cursor: Int64;
begin
  if (aAfter < 0) or (aLimit < 1) or (aLimit > 200) then
    EGraph.RaiseU('Use a nonnegative cursor and 1 to 200 items');
  if ((aFirst = '') <> (aSecond = '')) or
     ((aFirst <> '') and IdemPropNameU(aFirst, aSecond)) then
    EGraph.RaiseU('A pair needs two different members');
  row := TOrmConversation.Create;
  try
    fLock.Lock;
    try
      Need(aUser, aId, row);
    finally
      fLock.UnLock;
    end;
    if aAfter > row.Revision then
      EGraph.RaiseU('Unknown conversation cursor');
    result := Header(row);
    cursor := aAfter;
    TDocVariant.NewFast(items, dvArray);
    // Keep a fixed high-water mark even while another thread appends.
    while (cursor < row.Revision) and (_Safe(items)^.Count < aLimit) do
    begin
      rows := fStore.Read(row.Owner, aId, cursor, aLimit);
      try
        if rows = nil then
          EGraph.RaiseU('The conversation journal is incomplete');
        for i := 0 to high(rows) do
        begin
          item := rows[i];
          if item.Seq > row.Revision then
            break;
          cursor := item.Seq;
          if not aEvents and
             (not ConversationPair(aFirst, aSecond, item.AgentId, item.CallerAgentId) or
              ((item.Kind <> 'user') and (item.Kind <> 'assistant')) or
              (_Safe(item.Payload)^.U['text'] = '')) then
            continue;
          if (item.RunId = '') and (item.Turn > 0) then
            item.RunId := RootRun(aId, item.Turn);
          value := _ObjFast(['conversationId', aId, 'seq', item.Seq,
            'runId', item.RunId, 'parentRunId', item.ParentRunId,
            'turn', item.Turn, 'kind', item.Kind, 'agentId', item.AgentId,
            'callerAgentId', item.CallerAgentId, 'toolCallId', item.ToolCallId,
            'payload', item.Payload]);
          _Safe(items)^.AddItem(value);
          if _Safe(items)^.Count = aLimit then
            break;
        end;
      finally
        ObjArrayClear(rows);
      end;
    end;
    _Safe(result)^.AddValue('items', items);
    _Safe(result)^.AddValue('cursor', cursor);
    _Safe(result)^.AddValue('more', cursor < row.Revision);
  finally
    row.Free;
  end;
end;

function TConversationHub.ConversationItems(const aUser: RawUtf8;
  aConversation, aAfter: Int64; aLimit: integer;
  const aFirst, aSecond: RawUtf8): variant;
begin
  result := Page(aUser, aConversation, aAfter, aLimit, aFirst, aSecond, false);
end;

function TConversationHub.ConversationEvents(const aUser: RawUtf8;
  aConversation, aAfter: Int64; aLimit: integer): variant;
begin
  result := Page(aUser, aConversation, aAfter, aLimit, '', '', true);
end;

end.
