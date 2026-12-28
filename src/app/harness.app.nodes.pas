/// the kinds of nodes which need no connector
// - part of the harness2-pascal project
unit harness.app.nodes;

{
  *****************************************************************************

    - trigger.manual: where a graph started by a user begins
    - http.request: call a server
    - agent: a model working on a prompt, and optionally on some stored files
    - condition: follow its "true" or its "false" output
    - compose: build a text or a JSON value from a template

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.agent,
  harness.dom.graph,
  harness.app.tools,
  harness.app.flow,
  harness.app.stage;

type
  /// trigger.manual
  // - its output is its "payload" parameter, a JSON object, where the members
  // of the value given at start are added or replaced
  TManualTriggerNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// http.request
  // - its output is {"status":200,"body":...,"headers":"..."}, where body is
  // the parsed JSON, or the text if it is not JSON
  THttpRequestNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
  public
    constructor Create(const aHttp: IHttpPort); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// agent
  // - its output is {"answer":"...","tree":"...","session":123}
  // - its "files" input is the hash of some stored files, or the output of
  // another agent
  TAgentNode = class(TNodeKind)
  protected
    fStage: TAgentStage;
  public
    /// aStage is not owned
    constructor Create(aStage: TAgentStage); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// condition
  // - its output is its input, sent to "true" or to "false"
  TConditionNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// compose
  // - its output is its "value" parameter: the parsed JSON if it is an object
  // or an array, or the text
  TComposeNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

/// compare two texts as the condition node does
// - raise EGraph on unknown operator
function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;

/// register the kinds of this unit
// - aHttp or aStage may be nil: their kind is then not available
procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage);


implementation

const
  OPERATORS: RawUtf8 = 'equals,differs,contains,starts with,ends with,is empty,' +
    'is not empty,greater than,less than';

procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage);
begin
  aRegistry.Register(TManualTriggerNode.Create);
  if aHttp <> nil then
    aRegistry.Register(THttpRequestNode.Create(aHttp));
  if aStage <> nil then
    aRegistry.Register(TAgentNode.Create(aStage));
  aRegistry.Register(TConditionNode.Create);
  aRegistry.Register(TComposeNode.Create);
end;

function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;
var
  a, b: double;
  e1, e2: integer;
  cmp: integer;
begin
  case FindCsvIndex(pointer(OPERATORS), aOperator) of
    0:
      result := aValue = aOperand;
    1:
      result := aValue <> aOperand;
    2:
      result := (aOperand <> '') and
                (PosEx(aOperand, aValue) > 0);
    3:
      result := (aOperand <> '') and
                (copy(aValue, 1, length(aOperand)) = aOperand);
    4:
      result := (aOperand <> '') and
                (length(aValue) >= length(aOperand)) and
                (copy(aValue, length(aValue) - length(aOperand) + 1,
                   length(aOperand)) = aOperand);
    5:
      result := TrimU(aValue) = '';
    6:
      result := TrimU(aValue) <> '';
    7, 8:
      begin
        a := GetExtended(pointer(TrimU(aValue)), e1);
        b := GetExtended(pointer(TrimU(aOperand)), e2);
        if (e1 = 0) and
           (e2 = 0) and
           (TrimU(aValue) <> '') and
           (TrimU(aOperand) <> '') then
          cmp := CompareFloat(a, b)
        else
          cmp := StrComp(pointer(aValue), pointer(aOperand));
        if FindCsvIndex(pointer(OPERATORS), aOperator) = 7 then
          result := cmp > 0
        else
          result := cmp < 0;
      end;
  else
    raise EGraph.CreateUtf8('Unknown operator [%]', [aOperator]);
  end;
end;


{ TManualTriggerNode }

constructor TManualTriggerNode.Create;
begin
  inherited Create('trigger.manual', 'Manual start',
    'Starts when a user runs the graph', 'Triggers',
    'media-playback-start-symbolic', 'green');
  AddOutput('out', 'Start');
  AddField('payload', 'Payload', nfJson, '{}');
end;

procedure TManualTriggerNode.Execute(aRun: TNodeRun);
var
  given: PDocVariantData;
  i: PtrInt;
begin
  if not DocGet(aRun.Params, 'payload', aRun.Output) or
     (VarIsStr(aRun.Output) and
      (TrimU(ValueText(aRun.Output)) = '')) then
    aRun.Output := _ObjFast([]);
  if not _Safe(aRun.Output)^.IsObject then
    EGraph.RaiseU('The payload should be a JSON object');
  if _SafeObject(aRun.RunInput, given) then
    for i := 0 to given^.Count - 1 do
      TDocVariantData(aRun.Output).AddOrUpdateValue(given^.Names[i],
        given^.Values[i]);
end;


{ THttpRequestNode }

constructor THttpRequestNode.Create(const aHttp: IHttpPort);
begin
  inherited Create('http.request', 'HTTP request',
    'Calls a server and returns its answer', 'Network',
    'network-transmit-receive-symbolic', 'orange');
  fHttp := aHttp;
  AddInput('in', 'Call');
  AddOutput('out', 'Answer');
  AddField('method', 'Method', nfChoice, 'GET', 'GET,POST,PUT,PATCH,DELETE');
  AddField('url', 'URL', nfUrl);
  AddField('headers', 'Headers', nfHeaders);
  AddField('body', 'Body', nfJson);
  AddField('failOnError', 'Fail on error status', nfBoolean, 'true');
end;

procedure THttpRequestNode.Execute(aRun: TNodeRun);
var
  call: THttpCall;
  reply: THttpReply;
  body: variant;
  short: RawUtf8;
begin
  call.Method := UpperCaseU(TrimU(aRun.Param('method')));
  call.Url := TrimU(aRun.Param('url'));
  call.Headers := TrimU(aRun.Param('headers'));
  call.Body := aRun.Param('body');
  if call.Method = '' then
    call.Method := 'GET';
  if not IdemPChar(pointer(call.Url), 'HTTP://') and
     not IdemPChar(pointer(call.Url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [call.Url]);
  fHttp.Call(call, reply);
  if aRun.ParamBool('failOnError') and
     ((reply.Status < 200) or
      (reply.Status >= 400)) then
  begin
    short := reply.Body;
    Utf8TruncateToLength(short, 300);
    EGraph.RaiseUtf8('% % returned %: %', [call.Method, call.Url,
      reply.Status, short]);
  end;
  body := _Json(reply.Body, JSON_FAST_FLOAT);
  if not _Safe(body)^.IsObject and
     not _Safe(body)^.IsArray then
    RawUtf8ToVariant(reply.Body, body);
  aRun.Output := _ObjFast([
    'status', reply.Status,
    'body', body,
    'headers', reply.Headers]);
end;


{ TAgentNode }

constructor TAgentNode.Create(aStage: TAgentStage);
begin
  inherited Create('agent', 'Agent', 'A model working on a prompt', 'Agents',
    'avatar-default-symbolic', 'blue');
  fStage := aStage;
  AddInput('in', 'Task');
  AddInput('files', 'Files', 'files');
  AddOutput('out', 'Answer');
  AddField('model', 'Model');
  AddField('system', 'System prompt', nfMultiline);
  AddField('prompt', 'Prompt', nfMultiline, '{{in}}');
  AddField('maxTurns', 'Max turns', nfNumber, '20');
  AddField('maxUsd', 'Max cost, USD', nfNumber, '0');
  AddField('write', 'May write files', nfBoolean, 'true');
end;

procedure TAgentNode.Execute(aRun: TNodeRun);
var
  def: TAgentStageDef;
  res: TAgentStageResult;
  files: variant;
  tree, prompt, txt: RawUtf8;
  err: integer;
begin
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs a workflow step', [self]);
  // the node identifier, not its title: renaming should not run it again
  def := AgentStageDef(aRun.NodeId, TrimU(aRun.Param('model')),
    aRun.Param('system'));
  if def.Model = '' then
    EGraph.RaiseUtf8('Node [%] has no model', [aRun.NodeId]);
  if not aRun.ParamBool('write') then
    def.Rights := [wrRead];
  def.Limits.MaxTurns := aRun.ParamInt('maxTurns', 20);
  txt := TrimU(aRun.Param('maxUsd'));
  def.Limits.MaxUsd := GetExtended(pointer(txt), err);
  if (txt = '') or
     (err <> 0) then
    def.Limits.MaxUsd := 0;
  tree := '';
  if aRun.Input('files', files) then
    if VarIsStr(files) then
      tree := ValueText(files)
    else
      tree := _Safe(files)^.U['tree'];
  prompt := aRun.Param('prompt');
  if TrimU(prompt) = '' then
    EGraph.RaiseUtf8('Node [%] has an empty prompt', [aRun.NodeId]);
  if aRun.PreviousError <> '' then
    prompt := FormatUtf8('%'#10#10'Your previous attempt failed: %',
      [prompt, aRun.PreviousError]);
  res := fStage.Execute(TFlowContext(aRun.Host), def, prompt, tree);
  aRun.Output := _ObjFast([
    'answer', res.Answer,
    'tree', res.Tree,
    'session', res.Session]);
end;


{ TComposeNode }

constructor TComposeNode.Create;
begin
  inherited Create('compose', 'Compose',
    'Builds a text or a JSON value', 'Logic',
    'document-edit-symbolic', 'teal');
  AddInput('in', 'Value');
  AddOutput('out', 'Result');
  AddField('value', 'Value', nfJson, '{{in}}');
end;

procedure TComposeNode.Execute(aRun: TNodeRun);
begin
  if not DocGet(aRun.Params, 'value', aRun.Output) then
    RawUtf8ToVariant('', aRun.Output);
end;


{ TConditionNode }

constructor TConditionNode.Create;
begin
  inherited Create('condition', 'Condition',
    'Follows one of its two outputs', 'Logic',
    'media-playlist-shuffle-symbolic', 'purple');
  AddInput('in', 'Value');
  AddOutput('true', 'True');
  AddOutput('false', 'False');
  AddField('value', 'Value', nfText, '{{in}}');
  AddField('operator', 'Operator', nfChoice, 'is not empty', OPERATORS);
  AddField('operand', 'Compared to');
end;

procedure TConditionNode.Execute(aRun: TNodeRun);
begin
  if ConditionMatch(aRun.Param('value'), aRun.Param('operator'),
       aRun.Param('operand')) then
    aRun.Route := 'true'
  else
    aRun.Route := 'false';
  aRun.Input('in', aRun.Output);
end;

end.
