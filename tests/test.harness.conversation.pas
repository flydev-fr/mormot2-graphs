/// regression tests for what a stored conversation gives back to its agents
unit test.harness.conversation;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.rtti,
  mormot.core.variants,
  mormot.core.test,
  mormot.ai.llm.types,
  harness.dom.graph.value,
  harness.dom.conversation,
  harness.app.conversation;

type
  TTestConversation = class(TSynTestCase)
  protected
    fRows: TOrmConversationItemObjArray;
    fSeq: Int64;
    procedure MethodCleanUp; override;
    /// one more row, which the test owns
    function Event(aTurn: Int64; const aKind: RawUtf8;
      const aAgent: RawUtf8 = 'main';
      const aCaller: RawUtf8 = ''): TOrmConversationItem;
    function Said(aTurn: Int64; const aKind: RawUtf8;
      const aMessage: TLlmMessage; const aAgent: RawUtf8 = 'main';
      const aCaller: RawUtf8 = ''): TOrmConversationItem;
    /// a whole turn: a question, its answer and how it ended
    procedure Turn(aTurn: Int64; const aQuestion, aAnswer: RawUtf8);
    function Calling(const aIds: array of RawUtf8): TLlmMessage;
    function Answered(const aId, aText: RawUtf8): TLlmMessage;
  published
    procedure Fidelity;
    procedure Pairing;
    procedure Incomplete;
    procedure Delegated;
    procedure ReusedCalls;
    procedure Compaction;
  end;


implementation

procedure TTestConversation.MethodCleanUp;
begin
  ObjArrayClear(fRows);
  fSeq := 0;
end;

function TTestConversation.Event(aTurn: Int64; const aKind, aAgent,
  aCaller: RawUtf8): TOrmConversationItem;
begin
  result := TOrmConversationItem.Create;
  inc(fSeq);
  result.Conversation := 1;
  result.Seq := fSeq;
  result.Turn := aTurn;
  result.Kind := aKind;
  result.AgentId := aAgent;
  result.CallerAgentId := aCaller;
  ObjArrayAdd(fRows, result);
end;

function TTestConversation.Said(aTurn: Int64; const aKind: RawUtf8;
  const aMessage: TLlmMessage; const aAgent,
  aCaller: RawUtf8): TOrmConversationItem;
begin
  result := Event(aTurn, aKind, aAgent, aCaller);
  result.ToolCallId := aMessage.ToolCallId;
  result.Protocol := ConversationProtocol(aMessage);
end;

procedure TTestConversation.Turn(aTurn: Int64;
  const aQuestion, aAnswer: RawUtf8);
begin
  Said(aTurn, CONV_KIND_USER, LlmMessage(lrUser, aQuestion));
  Said(aTurn, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, aAnswer));
  Event(aTurn, CONV_KIND_COMPLETED);
end;

function TTestConversation.Calling(
  const aIds: array of RawUtf8): TLlmMessage;
var
  i: PtrInt;
begin
  result := LlmMessage(lrAssistant, '');
  SetLength(result.ToolCalls, length(aIds));
  for i := 0 to high(aIds) do
  begin
    result.ToolCalls[i].Id := aIds[i];
    result.ToolCalls[i].Name := 'write_file';
    result.ToolCalls[i].ArgumentsJson := FormatUtf8('{"path":"%"}', [aIds[i]]);
  end;
end;

function TTestConversation.Answered(const aId, aText: RawUtf8): TLlmMessage;
begin
  result := LlmMessage(lrTool, aText);
  result.ToolCallId := aId;
  result.Name := 'write_file';
end;

procedure TTestConversation.Fidelity;
var
  m, back: TLlmMessage;
  text, other: RawUtf8;
begin
  m := LlmMessage(lrAssistant,
    UnicodeStringToUtf8('d'#$00E9'j'#$00E0' '#$65E5#$672C) + #13#10'"quoted"'#9'\');
  m.Name := 'main';
  SetLength(m.ToolCalls, 2);
  m.ToolCalls[0].Id := 'call_1';
  m.ToolCalls[0].Name := 'write_file';
  m.ToolCalls[0].ArgumentsJson := '{"path":"a","content":"1\n2"}';
  m.ToolCalls[1].Id := 'call_2';
  m.ToolCalls[1].Name := 'read_file';
  // what a model wrote is kept as it wrote it, valid or not
  m.ToolCalls[1].ArgumentsJson := '{"path": "b" ,';
  {$if declared(LlmToolCallExtraOf)}
  m.ToolCalls[1].ExtraContent := '{"google":{"thought_signature":"abc"}}';
  {$ifend}
  text := ConversationProtocol(m);
  Check(text <> '');
  Check(ConversationMessage(text, back));
  Check(back.Role = lrAssistant);
  CheckEqual(back.Content, m.Content);
  CheckEqual(back.Name, 'main');
  CheckEqual(length(back.ToolCalls), 2);
  CheckEqual(back.ToolCalls[0].Id, 'call_1');
  CheckEqual(back.ToolCalls[0].ArgumentsJson, '{"path":"a","content":"1\n2"}');
  CheckEqual(back.ToolCalls[1].Name, 'read_file');
  CheckEqual(back.ToolCalls[1].ArgumentsJson, '{"path": "b" ,');
  {$if declared(LlmToolCallExtraOf)}
  CheckEqual(back.ToolCalls[1].ExtraContent,
    '{"google":{"thought_signature":"abc"}}');
  {$ifend}
  // every field of the record, also the ones this test does not name
  Check(RecordEquals(m, back, TypeInfo(TLlmMessage)), 'whole record');
  CheckEqual(ConversationProtocol(back), text, 'stable');
  // the result of a tool
  m := Answered('call_1', 'done');
  Check(ConversationMessage(ConversationProtocol(m), back));
  Check(back.Role = lrTool);
  CheckEqual(back.ToolCallId, 'call_1');
  CheckEqual(back.Name, 'write_file');
  CheckEqual(back.Content, 'done');
  // an empty one
  m := LlmMessage(lrUser, '');
  Check(ConversationMessage(ConversationProtocol(m), back));
  Check(back.Role = lrUser);
  CheckEqual(back.Content, '');
  // what can not be restored whole is refused, and gives nothing
  back := LlmMessage(lrUser, 'before');
  Check(not ConversationMessage('', back));
  CheckEqual(back.Content, '');
  Check(not ConversationMessage('{"role":"user","content":"x"}', back));
  Check(not ConversationMessage(copy(text, 1, length(text) - 3), back),
    'cut');
  // not its last character, whose last bits may be none of the message
  other := text;
  if other[length(other) - 5] = 'A' then
    other[length(other) - 5] := 'B'
  else
    other[length(other) - 5] := 'A';
  Check(not ConversationMessage(other, back), 'changed');
  CheckEqual(back.Content, '');
  Check(back.ToolCalls = nil);
  // another layout of the record, as another version of the library has
  other := text;
  other[2] := '9';
  Check(not ConversationMessage(other, back), 'layout');
  Check(not ConversationMessage('m1.1.1.' + copy(text, PosEx('.', text, 4),
    maxInt), back), 'sizes');
end;

procedure TTestConversation.Pairing;
begin
  // what the user sees: only what nobody delegated
  Check(ConversationPair('', '', 'main', ''));
  Check(ConversationPair('main', '', 'main', ''));
  Check(ConversationPair('', 'main', 'other', ''));
  Check(not ConversationPair('', '', 'worker', 'main'));
  Check(not ConversationPair('main', '', 'worker', 'main'));
  Check(not ConversationPair('', 'main', 'worker', 'main'));
  // two agents: what one asked the other, whoever asked
  Check(ConversationPair('main', 'worker', 'worker', 'main'));
  Check(ConversationPair('worker', 'main', 'worker', 'main'));
  Check(ConversationPair('MAIN', 'Worker', 'worker', 'main'));
  Check(not ConversationPair('main', 'worker', 'worker', ''));
  Check(not ConversationPair('main', 'worker', 'main', ''));
  Check(not ConversationPair('main', 'worker', 'worker', 'other'));
  Check(not ConversationPair('main', 'worker', 'other', 'main'));
  Check(not ConversationPair('main', 'worker', 'main', 'main'));
  Check(not ConversationPair('main', 'worker', 'mainworker', ''));
end;

procedure TTestConversation.Incomplete;
var
  h: TLlmMessageDynArray;
  row: TOrmConversationItem;
  i: PtrInt;
begin
  Check(ConversationHistory(nil, 'main', '', 0) = nil);
  // a turn which is not ended is the one which is asked now
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, 'q1'));
  Check(ConversationHistory(fRows, 'main', '', 0) = nil, 'current');
  Said(1, CONV_KIND_USER, LlmMessage(lrSystem, 'old rules'));
  Said(1, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'a1'));
  Event(1, CONV_KIND_COMPLETED);
  // stopped while its second tool was working
  Said(2, CONV_KIND_USER, LlmMessage(lrUser, 'q2'));
  Said(2, CONV_KIND_ASSISTANT, Calling(['c1', 'c2', 'c3']));
  Event(2, CONV_KIND_TOOL_STARTED).ToolCallId := 'c1';
  Said(2, CONV_KIND_TOOL, Answered('c1', 'written'));
  Event(2, CONV_KIND_TOOL_STARTED).ToolCallId := 'c2';
  // a result nobody asked for is not given to a provider
  Said(2, CONV_KIND_TOOL, Answered('c7', 'stray'));
  Event(2, CONV_KIND_INTERRUPTED);
  // failed before any answer
  Said(3, CONV_KIND_USER, LlmMessage(lrUser, 'q3'));
  Event(3, CONV_KIND_FAILED);
  // cancelled after its answer: nothing is missing
  Said(4, CONV_KIND_USER, LlmMessage(lrUser, 'q4'));
  Said(4, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'a4'));
  Event(4, CONV_KIND_CANCELLED);
  // the turn of now
  Said(5, CONV_KIND_USER, LlmMessage(lrUser, 'q5'));
  Said(5, CONV_KIND_ASSISTANT, Calling(['c9']));
  h := ConversationHistory(fRows, 'main', '', 0);
  CheckEqual(length(h), 12);
  if length(h) <> 12 then
    exit;
  for i := 0 to high(h) do
    Check(h[i].Role <> lrSystem, 'no stale system message');
  CheckEqual(h[0].Content, 'q1');
  CheckEqual(h[1].Content, 'a1');
  CheckEqual(h[2].Content, 'q2');
  Check(h[3].Role = lrAssistant);
  CheckEqual(length(h[3].ToolCalls), 3);
  CheckEqual(h[3].ToolCalls[1].ArgumentsJson, '{"path":"c2"}');
  // the result which came
  Check(h[4].Role = lrTool);
  CheckEqual(h[4].ToolCallId, 'c1');
  CheckEqual(h[4].Content, 'written');
  // each call without one gets an error, and no tool was called for it
  Check(h[5].Role = lrTool);
  CheckEqual(h[5].ToolCallId, 'c2');
  CheckEqual(h[5].Name, 'write_file');
  Check(IdemPChar(pointer(h[5].Content), 'ERROR'), 'an error');
  Check(PosEx('unknown', h[5].Content) > 0, 'it had started');
  Check(h[6].Role = lrTool);
  CheckEqual(h[6].ToolCallId, 'c3');
  Check(IdemPChar(pointer(h[6].Content), 'ERROR'), 'an error');
  Check(PosEx('never started', h[6].Content) > 0, 'it had not');
  // and the model is told why no answer follows
  Check(h[7].Role = lrAssistant);
  Check(h[7].ToolCalls = nil);
  Check(PosEx('interrupted', h[7].Content) > 0);
  CheckEqual(h[8].Content, 'q3');
  Check(h[9].Role = lrAssistant);
  Check(PosEx('failed', h[9].Content) > 0);
  CheckEqual(h[10].Content, 'q4');
  CheckEqual(h[11].Content, 'a4');
  // a message which can not be read again stops everything
  row := Said(6, CONV_KIND_USER, LlmMessage(lrUser, 'q6'));
  CheckEqual(length(ConversationHistory(fRows, 'main', '', 0)), 12,
    'turn 5 has no end');
  row.Protocol := copy(row.Protocol, 1, length(row.Protocol) - 2);
  CheckEqual(length(ConversationHistory(fRows, 'main', '', 0)), 12,
    'neither has turn 6');
  Event(6, CONV_KIND_COMPLETED);
  try
    ConversationHistory(fRows, 'main', '', 0);
    Check(false, 'unreadable');
  except
    on E: Exception do
    begin
      Check(E.ClassType = EGraph, string(E.ClassName));
      Check(PosEx('q6', StringToUtf8(E.Message)) = 0, 'no content');
    end;
  end;
  row.Protocol := '';
  try
    ConversationHistory(fRows, 'main', '', 0);
    Check(false, 'no protocol');
  except
    on E: Exception do
      Check(E.ClassType = EGraph, string(E.ClassName));
  end;
end;

procedure TTestConversation.Delegated;
var
  h: TLlmMessageDynArray;
begin
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, 'q1'));
  Said(1, CONV_KIND_ASSISTANT, Calling(['d1']));
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, 'sub question'), 'worker', 'main');
  Said(1, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'sub answer'),
    'worker', 'main');
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, 'else'), 'other', 'main');
  Said(1, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'else answer'),
    'other', 'main');
  Said(1, CONV_KIND_TOOL, Answered('d1', 'sub answer'));
  Said(1, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'a1'));
  Event(1, CONV_KIND_COMPLETED);
  // what the user sees
  h := ConversationHistory(fRows, 'main', '', 0);
  CheckEqual(length(h), 4);
  if length(h) = 4 then
  begin
    CheckEqual(h[0].Content, 'q1');
    CheckEqual(h[2].ToolCallId, 'd1');
    CheckEqual(h[3].Content, 'a1');
  end;
  // what two agents told each other, and nothing of the others
  h := ConversationHistory(fRows, 'worker', 'main', 0);
  CheckEqual(length(h), 2);
  if length(h) = 2 then
  begin
    CheckEqual(h[0].Content, 'sub question');
    CheckEqual(h[1].Content, 'sub answer');
  end;
  Check(ConversationHistory(fRows, 'MAIN', 'Worker', 0) = nil);
  h := ConversationHistory(fRows, 'other', 'main', 0);
  CheckEqual(length(h), 2);
  if length(h) = 2 then
    CheckEqual(h[1].Content, 'else answer');
  Check(ConversationHistory(fRows, 'worker', 'other', 0) = nil);
end;

procedure TTestConversation.ReusedCalls;
var
  h: TLlmMessageDynArray;
begin
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, '/decision keep the label'));
  Said(1, CONV_KIND_ASSISTANT, Calling(['same']));
  Event(1, CONV_KIND_TOOL_STARTED).ToolCallId := 'same';
  Said(1, CONV_KIND_TOOL, Answered('same', 'ok'));
  Said(1, CONV_KIND_ASSISTANT, Calling(['same', '', 'other']));
  Event(1, CONV_KIND_TOOL_STARTED, 'worker', 'main').ToolCallId := 'other';
  Event(1, CONV_KIND_INTERRUPTED);
  h := ConversationHistory(fRows, 'main', '', 0);
  if CheckEqual(length(h), 8) then
  begin
    Check(PosEx('never started', h[4].Content) > 0);
    Check(PosEx('unknown', h[5].Content) > 0);
    Check(PosEx('never started', h[6].Content) > 0);
  end;
  Turn(2, 'next', 'ok');
  h := ConversationHistory(fRows, 'main', '', 2);
  Check(PosEx('keep the label', h[0].Content) > 0);
end;

procedure TTestConversation.Compaction;
var
  h: TLlmMessageDynArray;
  i: PtrInt;
begin
  Said(1, CONV_KIND_USER, LlmMessage(lrUser, 'q1'));
  Said(1, CONV_KIND_ASSISTANT, LlmMessage(lrAssistant, 'a1'));
  Event(1, CONV_KIND_DECISION).Payload := _ObjFast(['text', 'use sqlite']);
  Event(1, CONV_KIND_DECISION).Payload := _ObjFast(['other', 1]); // no text
  Event(1, CONV_KIND_COMPLETED);
  Said(2, CONV_KIND_USER, LlmMessage(lrUser, 'q2'));
  Said(2, CONV_KIND_ASSISTANT, Calling(['c9']));
  Event(2, CONV_KIND_INTERRUPTED);
  Turn(3, 'q3', 'a3');
  Turn(4, 'q4', 'a4');
  Said(5, CONV_KIND_USER, LlmMessage(lrUser, 'q5'));
  // everything: 3 + 4 + 2 + 2
  h := ConversationHistory(fRows, 'main', '', 0);
  CheckEqual(length(h), 11);
  if length(h) = 11 then
  begin
    CheckEqual(h[1].Content, 'a1');
    Check(h[2].Role = lrUser);
    Check(PosEx('use sqlite', h[2].Content) > 0);
    CheckEqual(h[3].Content, 'q2');
    CheckEqual(h[5].ToolCallId, 'c9');
    Check(h[6].Role = lrAssistant);
    CheckEqual(h[10].Content, 'a4');
  end;
  CheckEqual(length(ConversationHistory(fRows, 'main', '', 11)), 11);
  CheckEqual(length(ConversationHistory(fRows, 'main', '', 1000)), 11);
  // the last two turns, what was decided and the calls with no result
  for i := 4 to 7 do
  begin
    h := ConversationHistory(fRows, 'main', '', i);
    CheckEqual(length(h), 8);
    if length(h) <> 8 then
      continue;
    Check(h[0].Role = lrUser);
    Check(PosEx('use sqlite', h[0].Content) > 0);
    Check(PosEx('q1', h[0].Content) = 0);
    Check(h[1].Role = lrAssistant);
    CheckEqual(length(h[1].ToolCalls), 1);
    CheckEqual(h[1].ToolCalls[0].Id, 'c9');
    Check(h[2].Role = lrTool);
    CheckEqual(h[2].ToolCallId, 'c9');
    Check(h[3].Role = lrAssistant);
    Check(h[3].ToolCalls = nil);
    CheckEqual(h[4].Content, 'q3');
    CheckEqual(h[5].Content, 'a3');
    CheckEqual(h[6].Content, 'q4');
    CheckEqual(h[7].Content, 'a4');
  end;
  // a turn is whole or is not there: the last one always is
  for i := 1 to 3 do
  begin
    h := ConversationHistory(fRows, 'main', '', i);
    CheckEqual(length(h), 6);
    if length(h) = 6 then
    begin
      CheckEqual(h[1].ToolCalls[0].Id, 'c9');
      CheckEqual(h[4].Content, 'q4');
      CheckEqual(h[5].Content, 'a4');
    end;
  end;
  // the group with no result is whole within its turn too
  h := ConversationHistory(fRows, 'main', '', 8);
  CheckEqual(length(h), 9);
  if length(h) = 9 then
  begin
    Check(PosEx('use sqlite', h[0].Content) > 0);
    CheckEqual(h[1].Content, 'q2');
    CheckEqual(length(h[2].ToolCalls), 1);
    CheckEqual(h[3].ToolCallId, 'c9');
    Check(h[4].Role = lrAssistant);
    CheckEqual(h[5].Content, 'q3');
  end;
  // nothing is said of turns which left nothing to keep
  ObjArrayClear(fRows);
  fSeq := 0;
  Turn(1, 'q1', 'a1');
  Turn(2, 'q2', 'a2');
  Turn(3, 'q3', 'a3');
  h := ConversationHistory(fRows, 'main', '', 2);
  CheckEqual(length(h), 2);
  if length(h) = 2 then
    CheckEqual(h[0].Content, 'q3');
  CheckEqual(length(ConversationHistory(fRows, 'main', '', 5)), 4);
end;

end.
