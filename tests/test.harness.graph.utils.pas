/// what the regression tests of the graphs share
unit test.harness.graph.utils;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.flow,
  harness.app.graph,
  harness.app.nodes,
  mormot.ai.mcp,
  harness.infra.store.orm;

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
    /// how many of them were only for a public address
    PublicCalls: integer;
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
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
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

  /// a tool of a real server: adds two numbers, or says that it failed
  TSumTool = class(TInterfacedObject, IMcpTool)
  public
    function GetName: RawUtf8;
    function GetDescription: RawUtf8;
    function GetInputSchema: variant;
    function Execute(const Args: variant; const AuthCtx: TMcpAuthContext): variant;
  end;

  /// what the tests of the graphs share: a store, the kinds of nodes with an
  // IHttpPort which calls nobody, and a runner
  TGraphTest = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fRegistry: TNodeRegistry;
    fRunner: TGraphRunner;
    fEcho: TEchoNode;
    fHttp: TFakeHttp;
    fWoken: integer;
    procedure Wake(aRun: Int64);
    procedure Open;
    procedure Close;
    function Diamond: TGraphDef;
    function Run(aGraph: TGraphDef; const aFlow, aInput: RawUtf8;
      aCancel: ICancelToken = nil): TGraphNodeResultDynArray;
  end;

/// the result of a node - with a void Id if it is not there
function Find(const aResults: TGraphNodeResultDynArray;
  const aId: RawUtf8): TGraphNodeResult;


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


{ TFakeMail }

procedure TFakeMail.Send(const aMail: TMailMessage);
begin
  SetLength(Sent, length(Sent) + 1);
  Sent[high(Sent)] := aMail;
end;


{ TFakeSecrets }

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

procedure TFakeHttp.CallPublic(const aCall: THttpCall;
  out aReply: THttpReply);
begin
  LockedInc32(@PublicCalls);
  Call(aCall, aReply);
end;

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


{ TSumTool }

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


{ TGraphTest }

procedure TGraphTest.Wake(aRun: Int64);
begin
  LockedInc32(@fWoken);
end;

procedure TGraphTest.Open;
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

procedure TGraphTest.Close;
begin
  FreeAndNil(fRunner);
  FreeAndNil(fRegistry);
  fEcho := nil;
  fHttp := nil;
  FreeAndNil(fDb);
end;

function TGraphTest.Diamond: TGraphDef;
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

function TGraphTest.Run(aGraph: TGraphDef; const aFlow, aInput: RawUtf8;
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

end.
