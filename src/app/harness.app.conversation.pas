/// what a stored conversation gives back to the agents which go on with it
// - part of the mormot2-graphs project
unit harness.app.conversation;

{
  *****************************************************************************

    A conversation is stored as items: what was said, with its whole message
    in Protocol, and what happened, with none. This unit writes and reads
    Protocol, and makes of the items of the turns which ended the messages a
    model is given before the next one.

    Nothing is executed here: a tool which gave no result before its run
    stopped gets an error as its result, and is never called again.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.data,
  mormot.core.rtti,
  mormot.core.variants,
  mormot.ai.llm.types,
  harness.dom.graph.value,
  harness.dom.conversation;

const
  /// the kinds of items which hold a message in Protocol
  CONV_KIND_USER = 'user';
  CONV_KIND_ASSISTANT = 'assistant';
  CONV_KIND_TOOL = 'tool.completed';
  /// a tool begins: an event, with its ToolCallId and no Protocol
  CONV_KIND_TOOL_STARTED = 'tool.started';
  /// what was decided, as Payload.text: it outlives the messages of its turn
  CONV_KIND_DECISION = 'decision';
  /// the kinds of items which end a turn
  CONV_KIND_COMPLETED = 'run.completed';
  CONV_KIND_INTERRUPTED = 'run.interrupted';
  CONV_KIND_FAILED = 'run.failed';
  CONV_KIND_CANCELLED = 'run.cancelled';

/// the private text of a whole message, for TOrmConversationItem.Protocol
// - every field of the record is kept, as the library of this program
// declares it: no provider is known here
function ConversationProtocol(const aMessage: TLlmMessage): RawUtf8;

/// the message a Protocol holds
// - false, with an empty message, when it is not exactly what
// ConversationProtocol wrote for a record of the same layout: a message is
// restored whole or not at all
function ConversationMessage(const aProtocol: RawUtf8;
  out aMessage: TLlmMessage): boolean;

/// does an item of aAgent, asked by aCaller, belong to what two agents said
// - with no first or no second name, only what nobody delegated: the
// conversation its user sees
// - with both, only what one asked the other, in either direction
// - names are compared with no case
function ConversationPair(const aFirst, aSecond, aAgent,
  aCaller: RawUtf8): boolean;

/// the messages of the turns which ended, in the order they were said
// - aRows are all the items of one conversation, by ascending Seq
// - with no aCaller, what its user sees. A delegate only recalls its own
// work for this caller, never the reverse direction.
// - the turn with no end yet is the one which is asked now: it gives nothing
// - a call whose tool gave no result gets an error as its result, and a turn
// which stopped before its answer says so: no tool is called from here
// - aMaxMessages > 0 keeps the most recent turns which fit, each one whole
// and at least the last; of the older ones remain what was decided and the
// calls with no result, which do not count
// - no system message is given: the agent of now has its own
// - raise EGraph when a message can not be restored: a conversation does not
// go on with a part of what was said
function ConversationHistory(const aRows: TOrmConversationItemObjArray;
  const aAgent, aCaller: RawUtf8; aMaxMessages: integer): TLlmMessageDynArray;


implementation

const
  /// bumped when what ConversationProtocol writes changes
  PROTOCOL_VERSION = 'm1';

  TOOL_NEVER_STARTED = 'Error: not executed. The run stopped before this ' +
    'tool was called: it never started, and the call is not made again.';
  TOOL_NO_RESULT = 'Error: no result. The run stopped while this tool was ' +
    'working: whether it took effect is unknown, and the call is not made ' +
    'again. Check before relying on it.';
  DECIDED = 'Already decided earlier in this conversation (a record of it, ' +
    'not a new request): ';
  EARLIER = 'Earlier turns of this conversation are not shown whole. What ' +
    'follows is a record of them, not a new request.';
  EARLIER_DECIDED = #10'Already decided:';
  EARLIER_CALLS = #10'The tool calls which follow never gave a result.';

type
  PLlmMessageOf = ^TLlmMessage;

  /// what one turn gives
  TTurnOf = record
    Turn: Int64;
    /// the kind of the item which ended it, or '' for the one of now
    Ended: RawUtf8;
    /// the messages as they were stored, then as a provider accepts them
    Raw, Messages: TLlmMessageDynArray;
    /// the calls with no result, each with all its results
    Pending: TLlmMessageDynArray;
    Decisions, Pinned: TRawUtf8DynArray;
    /// the ToolCallId of the tools which began
    Started: array of TRawUtf8DynArray;
    Asking: PtrInt;
    Kept: boolean;
  end;
  TTurnOfDynArray = array of TTurnOf;

/// the record of the library changes with its version: what another layout
// wrote is not read as this one
function Layout: RawUtf8;
begin
  FormatUtf8('%.%.%.', [PROTOCOL_VERSION, SizeOf(TLlmMessage),
    SizeOf(TLlmToolCall)], result);
end;

procedure NoMessage(var aMessage: TLlmMessage);
begin
  Finalize(aMessage);
  FillCharFast(aMessage, SizeOf(aMessage), 0);
end;

function ConversationProtocol(const aMessage: TLlmMessage): RawUtf8;
var
  bin: RawByteString;
begin
  bin := RecordSave(aMessage, TypeInfo(TLlmMessage));
  result := Layout + CardinalToHex(crc32c(0, pointer(bin), length(bin))) +
    '.' + BinToBase64uri(bin);
end;

function ConversationMessage(const aProtocol: RawUtf8;
  out aMessage: TLlmMessage): boolean;
var
  head: RawUtf8;
  bin: RawByteString;
  n: PtrInt;
begin
  result := false;
  NoMessage(aMessage);
  head := Layout;
  n := length(head);
  // layout, 8 hexadecimal digits of the checksum, a dot, the record
  if (length(aProtocol) <= n + 9) or
     (aProtocol[n + 9] <> '.') or
     not CompareMem(pointer(aProtocol), pointer(head), n) then
    exit;
  bin := Base64uriToBin(copy(aProtocol, n + 10, maxInt));
  if (bin = '') or
     (copy(aProtocol, n + 1, 8) <>
       CardinalToHex(crc32c(0, pointer(bin), length(bin)))) then
    exit;
  try
    // all of it is a record, and the record says all of it again
    result := RecordLoad(aMessage, bin, TypeInfo(TLlmMessage)) and
              (RecordSave(aMessage, TypeInfo(TLlmMessage)) = bin);
  except
    result := false;
  end;
  if not result then
    NoMessage(aMessage);
end;

function ConversationPair(const aFirst, aSecond, aAgent,
  aCaller: RawUtf8): boolean;
begin
  if (aFirst = '') or
     (aSecond = '') then
    result := aCaller = ''
  else if (aAgent = '') or
          (aCaller = '') then
    result := false
  else
    result := (SameTextU(aFirst, aAgent) and SameTextU(aSecond, aCaller)) or
              (SameTextU(aFirst, aCaller) and SameTextU(aSecond, aAgent));
end;

procedure Push(var aMessages: TLlmMessageDynArray; const aMessage: TLlmMessage);
var
  n: PtrInt;
begin
  n := length(aMessages);
  SetLength(aMessages, n + 1);
  aMessages[n] := aMessage;
end;

function IsEnd(const aKind: RawUtf8): boolean;
begin
  result := (aKind = CONV_KIND_COMPLETED) or
            (aKind = CONV_KIND_INTERRUPTED) or
            (aKind = CONV_KIND_FAILED) or
            (aKind = CONV_KIND_CANCELLED);
end;

function IsSaid(const aKind: RawUtf8): boolean;
begin
  result := (aKind = CONV_KIND_USER) or
            (aKind = CONV_KIND_ASSISTANT) or
            (aKind = CONV_KIND_TOOL);
end;

/// what the model is told of a turn which has no answer of its own
function NoAnswer(const aEnded: RawUtf8): RawUtf8;
var
  how: RawUtf8;
begin
  if aEnded = CONV_KIND_INTERRUPTED then
    how := 'was interrupted before its answer'
  else if aEnded = CONV_KIND_FAILED then
    how := 'failed before its answer'
  else if aEnded = CONV_KIND_CANCELLED then
    how := 'was cancelled before its answer'
  else
    how := 'ended with no answer';
  FormatUtf8('[This turn %. Nothing of it is run again: a tool call with no ' +
    'result was not made again.]', [how], result);
end;

/// make of the stored messages of a turn which ended what a provider accepts
// - each call has one result, the results follow their calls, and the turn
// ends with what its model said
procedure Mend(var aTurn: TTurnOf);
var
  i, j, c, first, asking: PtrInt;
  asked: PLlmMessageOf;
  done: array of boolean;
  pending: boolean;
  m: TLlmMessage;
begin
  i := 0;
  while i <= high(aTurn.Raw) do
  begin
    asking := i;
    asked := @aTurn.Raw[i];
    inc(i);
    if asked^.Role = lrTool then
      continue; // a result which no call of this turn asked for
    Push(aTurn.Messages, asked^);
    if (asked^.Role <> lrAssistant) or
       (asked^.ToolCalls = nil) then
      continue;
    first := high(aTurn.Messages);
    done := nil;
    SetLength(done, length(asked^.ToolCalls));
    while (i <= high(aTurn.Raw)) and
          (aTurn.Raw[i].Role = lrTool) do
    begin
      for c := 0 to high(done) do
        if not done[c] and
           (asked^.ToolCalls[c].Id = aTurn.Raw[i].ToolCallId) then
        begin
          done[c] := true;
          Push(aTurn.Messages, aTurn.Raw[i]);
          break;
        end;
      inc(i);
    end;
    pending := false;
    for c := 0 to high(done) do
      if not done[c] then
      begin
        pending := true;
        if (asked^.ToolCalls[c].Id = '') or
           (FindRawUtf8(aTurn.Started[asking], asked^.ToolCalls[c].Id) >= 0) then
          m := LlmMessage(lrTool, TOOL_NO_RESULT)
        else
          m := LlmMessage(lrTool, TOOL_NEVER_STARTED);
        m.ToolCallId := asked^.ToolCalls[c].Id;
        m.Name := asked^.ToolCalls[c].Name;
        Push(aTurn.Messages, m);
      end;
    if pending then
      for j := first to high(aTurn.Messages) do
        Push(aTurn.Pending, aTurn.Messages[j]);
  end;
  aTurn.Raw := nil;
  if (aTurn.Messages <> nil) and
     (aTurn.Messages[high(aTurn.Messages)].Role <> lrAssistant) then
    Push(aTurn.Messages, LlmMessage(lrAssistant, NoAnswer(aTurn.Ended)));
end;

function ConversationHistory(const aRows: TOrmConversationItemObjArray;
  const aAgent, aCaller: RawUtf8; aMaxMessages: integer): TLlmMessageDynArray;
var
  turns: TTurnOfDynArray;
  row: TOrmConversationItem;
  i, j, t, cost, used: PtrInt;
  m: TLlmMessage;
  text, decided: RawUtf8;
  calls, full: boolean;

  function TurnOf(aTurn: Int64): PtrInt;
  var
    k: PtrInt;
  begin
    for k := high(turns) downto 0 do
      if turns[k].Turn = aTurn then
      begin
        result := k;
        exit;
      end;
    result := length(turns);
    SetLength(turns, result + 1);
    turns[result].Turn := aTurn;
  end;

begin
  result := nil;
  // which turns ended, whoever spoke in them
  for i := 0 to high(aRows) do
    if aRows[i] <> nil then
    begin
      t := TurnOf(aRows[i].Turn);
      if IsEnd(aRows[i].Kind) then
        turns[t].Ended := aRows[i].Kind;
    end;
  // Rows arrive in sequence order. Walk the turns only once.
  t := 0;
  for i := 0 to high(aRows) do
  begin
    row := aRows[i];
    if row = nil then
      continue;
    while turns[t].Turn <> row.Turn do
      inc(t);
    if turns[t].Ended = '' then
      continue;
    if aCaller = '' then
    begin
      if row.CallerAgentId <> '' then
        continue;
    end
    else if not SameTextU(aAgent, row.AgentId) or
            not SameTextU(aCaller, row.CallerAgentId) then
      continue;
    if row.Kind = CONV_KIND_TOOL_STARTED then
    begin
      if turns[t].Started <> nil then
        AddRawUtf8(turns[t].Started[turns[t].Asking], row.ToolCallId);
    end
    else if IsSaid(row.Kind) then
    begin
      // never a part of what was said: its number, and nothing of it
      if not ConversationMessage(row.Protocol, m) then
        raise EGraph.CreateUtf8('The conversation can not go on: its item % ' +
          '(%) can not be read again by this version', [row.Seq, row.Kind]);
      // Only a direct user message may pin a decision. A delegate or a
      // tool cannot give its text a longer lifetime in the common view.
      if (aCaller = '') and (m.Role = lrUser) and
         StartWithExact(m.Content, '/decision ') then
        AddRawUtf8(turns[t].Pinned, TrimU(copy(m.Content, 11, MaxInt)));
      if m.Role = lrAssistant then
      begin
        turns[t].Asking := length(turns[t].Raw);
        SetLength(turns[t].Started, turns[t].Asking + 1);
      end;
      if m.Role <> lrSystem then
        Push(turns[t].Raw, m);
    end
    else if row.Kind = CONV_KIND_DECISION then
    begin
      text := TrimU(_Safe(row.Payload)^.U['text']);
      if text <> '' then
        AddRawUtf8(turns[t].Decisions, text);
    end;
  end;
  // the most recent turns which fit, each one whole
  used := 0;
  full := false;
  for t := high(turns) downto 0 do
    if turns[t].Ended <> '' then
    begin
      Mend(turns[t]);
      cost := length(turns[t].Messages) + length(turns[t].Decisions);
      if full or
         (cost = 0) then
        continue;
      // the last one is always given; an older one which would fit is not
      // put back before one which did not
      if (aMaxMessages > 0) and
         (used > 0) and
         (used + cost > aMaxMessages) then
      begin
        full := true;
        continue;
      end;
      turns[t].Kept := true;
      inc(used, cost);
    end;
  // of the older ones, what was decided and the calls with no result
  decided := '';
  calls := false;
  for t := 0 to high(turns) do
    if (turns[t].Ended <> '') and
       not turns[t].Kept then
    begin
      for j := 0 to high(turns[t].Pinned) do
        decided := decided + #10'- ' + turns[t].Pinned[j];
      for j := 0 to high(turns[t].Decisions) do
        decided := decided + #10'- ' + turns[t].Decisions[j];
      if turns[t].Pending <> nil then
        calls := true;
    end;
  if (decided <> '') or
     calls then
  begin
    text := EARLIER;
    if decided <> '' then
      text := text + EARLIER_DECIDED + decided;
    if calls then
      text := text + EARLIER_CALLS;
    Push(result, LlmMessage(lrUser, text));
  end;
  for t := 0 to high(turns) do
    if turns[t].Ended <> '' then
      if turns[t].Kept then
      begin
        for j := 0 to high(turns[t].Messages) do
          Push(result, turns[t].Messages[j]);
        for j := 0 to high(turns[t].Decisions) do
          Push(result, LlmMessage(lrUser, DECIDED + turns[t].Decisions[j]));
      end
      else if turns[t].Pending <> nil then
      begin
        // a group is whole, and is followed by what its model would say
        for j := 0 to high(turns[t].Pending) do
          Push(result, turns[t].Pending[j]);
        Push(result, LlmMessage(lrAssistant, NoAnswer(turns[t].Ended)));
      end;
end;

end.
