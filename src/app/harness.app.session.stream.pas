/// an answer of a model which is read while it is written
// - part of the mormot2-graphs project
unit harness.app.session.stream;

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.ai.llm.types,
  mormot.ai.llm;

type
  /// puts together what ILlmClient.ChatStream gives, as ChatComplete would
  // - override DoText to follow the text
  TStreamedAnswer = class
  protected
    fResponse: TLlmChatResponse;
    procedure OnDelta(const aDelta: TLlmStreamDelta);
    /// some more text of the answer
    procedure DoText(const aText: RawUtf8); virtual;
  public
    /// send a request, and return its whole answer once it is complete
    // - raise what ChatStream raises
    function Ask(const aClient: ILlmClient;
      const aRequest: TLlmChatRequest): TLlmChatResponse;
  end;


implementation

procedure TStreamedAnswer.DoText(const aText: RawUtf8);
begin
end;

procedure TStreamedAnswer.OnDelta(const aDelta: TLlmStreamDelta);
var
  i, n: PtrInt;
begin
  if aDelta.ContentDelta <> '' then
  begin
    Append(fResponse.Content, aDelta.ContentDelta);
    DoText(aDelta.ContentDelta);
  end;
  if aDelta.ReasoningDelta <> '' then
    Append(fResponse.Reasoning, aDelta.ReasoningDelta);
  if aDelta.HasToolCall and
     (aDelta.ToolCallIndex >= 0) and
     (aDelta.ToolCallIndex < 1000) then
  begin
    // several calls may come in turn: each has its index
    i := aDelta.ToolCallIndex;
    n := length(fResponse.ToolCalls);
    if i >= n then
      SetLength(fResponse.ToolCalls, i + 1);
    with fResponse.ToolCalls[i] do
    begin
      if aDelta.ToolCallId <> '' then
        Id := aDelta.ToolCallId;
      if aDelta.ToolCallName <> '' then
        Name := aDelta.ToolCallName;
      // the public mormot2-ai does not have it yet: Gemini needs it
      {$if declared(LlmToolCallExtraOf)}
      if aDelta.ToolCallExtraContent <> '' then
        ExtraContent := aDelta.ToolCallExtraContent;
      {$ifend}
      Append(ArgumentsJson, aDelta.ToolCallArgsDelta);
    end;
  end;
  if aDelta.FinishReason <> '' then
    fResponse.FinishReason := ToLlmFinishReason(aDelta.FinishReason);
  if aDelta.StopReason <> '' then
    fResponse.StopReason := aDelta.StopReason;
  if aDelta.HasUsage then
  begin
    fResponse.Usage := aDelta.Usage;
    fResponse.UsageDetail := aDelta.UsageDetail;
  end;
  if aDelta.ContainerId <> '' then
    fResponse.ContainerId := aDelta.ContainerId;
  if aDelta.Done and
     (aDelta.ProviderRaw <> '') then
  begin
    fResponse.ProviderRaw := aDelta.ProviderRaw;
    fResponse.ProviderRawKind := aDelta.ProviderRawKind;
  end;
end;

function TStreamedAnswer.Ask(const aClient: ILlmClient;
  const aRequest: TLlmChatRequest): TLlmChatResponse;
var
  i, n: PtrInt;
begin
  Finalize(fResponse);
  FillCharFast(fResponse, SizeOf(fResponse), 0);
  fResponse.Model := aRequest.Model;
  aClient.ChatStream(aRequest, OnDelta);
  // an index which was skipped is no call
  n := 0;
  for i := 0 to high(fResponse.ToolCalls) do
    if fResponse.ToolCalls[i].Name <> '' then
    begin
      if i <> n then
        fResponse.ToolCalls[n] := fResponse.ToolCalls[i];
      inc(n);
    end;
  if n <> length(fResponse.ToolCalls) then
    SetLength(fResponse.ToolCalls, n);
  result := fResponse;
end;

end.
