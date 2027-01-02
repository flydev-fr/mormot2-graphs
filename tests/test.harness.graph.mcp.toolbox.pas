/// regression tests of the tools of the graphs given by their own process
unit test.harness.graph.mcp.toolbox;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.graph,
  harness.dom.graph.ports,
  harness.dom.agent,
  harness.infra.http,
  harness.app.mcp,
  harness.app.session,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.toolbox,
  harness.serv.graph.mcp,
  test.harness.agent,
  test.harness.graph.utils,
  test.harness.graph.mcp.server;

type
  /// an assistant of the process which has the graphs
  TTestGraphMcpToolbox = class(TGraphMcpTest)
  protected
    fEvents: RawUtf8;
    procedure OnEvent(const aEvent: TAgentEvent);
    function Failure(const aTools: ILlmToolbox; const aTool,
      aArgs: RawUtf8): RawUtf8;
  published
    procedure InProcess;
    procedure BuilderRun;
    procedure Granted;
    procedure OverHttp;
    procedure Assistant;
  end;


implementation

const
  REFUSAL = 'the user gives it with the switch "May run graphs"';
  EMPTY = '{"name":"note","base":0,"graph":{"nodes":[{"id":"t",' +
    '"kind":"trigger.manual"}],"links":[]}}';

procedure TTestGraphMcpToolbox.OnEvent(const aEvent: TAgentEvent);
begin
  case aEvent.Kind of
    aeText:
      Append(fEvents, ['+', aEvent.Text]);
    aeAnswer:
      Append(fEvents, ['=', aEvent.Text, ';']);
    aeToolCall:
      Append(fEvents, ['>', aEvent.Tool, ' ', aEvent.Id, ';']);
    aeToolResult:
      if aEvent.Failed then
        Append(fEvents, ['!', aEvent.Tool, ' ', aEvent.Id, ';'])
      else
        Append(fEvents, ['<', aEvent.Tool, ' ', aEvent.Id, ';']);
  end;
end;

function TTestGraphMcpToolbox.Failure(const aTools: ILlmToolbox;
  const aTool, aArgs: RawUtf8): RawUtf8;
begin
  result := '';
  try
    aTools.Execute(aTool, aArgs);
    Check(false, 'should raise');
  except
    on E: Exception do
      result := StringToUtf8(E.Message);
  end;
end;

procedure TTestGraphMcpToolbox.InProcess;
var
  tools: ILlmToolbox;
  list: TLlmToolDynArray;
  said, info: RawUtf8;
  i: PtrInt;
begin
  OpenServer;
  try
    tools := TGraphToolbox.Create(TGraphSource.Create(fService),
      [gsRead, gsWrite], 'assistant test');
    list := tools.List;
    CheckEqual(length(list), 15, 'neither run_graph nor stop_run');
    for i := 0 to high(list) do
    begin
      Check(list[i].Description <> '');
      CheckEqual(_Safe(_JsonFast(list[i].ParametersJson))^.U['type'], 'object');
    end;
    said := tools.Execute('save_graph', EMPTY);
    Check(PosEx('"version":1', said) > 0, said);
    info := VariantSaveJson(fService.Versions('note', 0));
    Check(PosEx('"origin":"mcp:assistant test"', info) > 0, info);
    // what an agent wrote has to be approved, wherever the agent is
    Check(_Safe(fService.Load('note'))^.GetValueIndex('approved') >= 0);
    Check(PosEx('no graph [x]', Failure(tools, 'get_graph',
      '{"name":"x"}')) > 0);
    Check(PosEx('unknown tool', Failure(tools, 'run_graph',
      '{"name":"note"}')) > 0);
    Check(Failure(tools, 'get_graph', 'not json') <> '');
    // nothing is left of its name
    CheckEqual(McpOrigin, 'mcp');
  finally
    tools := nil;
    CloseServer;
  end;
end;

procedure TTestGraphMcpToolbox.BuilderRun;
const
  NAME = '{"name":"note"}';
var
  tools: ILlmToolbox;
  said: RawUtf8;
begin
  OpenServer;
  try
    tools := TGraphToolbox.Create(TGraphSource.Create(fService),
      [gsRead, gsPlan, gsWrite, gsBuild], 'designer');
    tools.Execute('save_graph', EMPTY);
    tools := TGraphToolbox.Create(TGraphSource.Create(fService),
      [gsRead, gsPlan, gsRun], 'designer');
    Check(PosEx('approved graph', Failure(tools, 'run_graph', NAME)) > 0);
    fService.LetAgentsRun('note', true);
    Check(PosEx('approved graph', Failure(tools, 'run_graph', NAME)) > 0);
    fService.ApproveVersion('note', 1);
    Check(PosEx('approved graph', Failure(tools, 'run_graph',
      '{"name":"note","draft":true}')) > 0);
    fService.LetAgentsRun('note', false);
    Check(PosEx('approved graph', Failure(tools, 'run_graph', NAME)) > 0);
    fService.LetAgentsRun('note', true);
    said := tools.Execute('run_graph', NAME);
    Check(_Safe(_JsonFast(said))^.I['run'] > 0, said);
  finally
    tools := nil;
    CloseServer;
  end;
end;

procedure TTestGraphMcpToolbox.Granted;
var
  source: TGraphGrantedSource;
  keep: IGraphSource;
  tools: ILlmToolbox;
  said: RawUtf8;
begin
  OpenServer;
  try
    source := TGraphGrantedSource.Create(fService, [gsRead, gsWrite], REFUSAL);
    keep := source;
    tools := TGraphToolbox.Create(keep, [gsRead, gsWrite, gsRun], 'assistant');
    tools.Execute('save_graph', EMPTY);
    said := Failure(tools, 'run_graph', '{"name":"note"}');
    Check(PosEx('graph:run is not given', said) > 0, said);
    Check(PosEx(REFUSAL, said) > 0, said);
    CheckEqual(_Safe(fService.Runs('note', 10))^.Count, 0);
    // the user allows it, then not any more
    source.Grant([gsRead, gsWrite, gsRun]);
    said := tools.Execute('run_graph', '{"name":"note"}');
    Check(PosEx('"run":', said) > 0, said);
    CheckEqual(_Safe(fService.Runs('note', 10))^.Count, 1);
    Check(fImpl.WaitFor(_Safe(_JsonFast(said))^.I['run'], 10000));
    source.Grant([gsRead]);
    Check(PosEx('graph:run', Failure(tools, 'run_graph',
      '{"name":"note"}')) > 0);
    Check(PosEx('graph:write', Failure(tools, 'save_graph', EMPTY)) > 0);
    tools.Execute('get_graph', '{"name":"note"}');
    // the service is not kept once closed
    source.Close;
    Check(PosEx('closed', Failure(tools, 'get_graph',
      '{"name":"note"}')) > 0);
  finally
    tools := nil;
    keep := nil;
    CloseServer;
  end;
end;

procedure TTestGraphMcpToolbox.OverHttp;
var
  server: TGraphMcpServer;
  real: THttpPort;
  port: IHttpPort;
  info: RawUtf8;

  function Save(const aToken: RawUtf8): boolean;
  var
    client: TMcpClient;
  begin
    result := false;
    client := TMcpClient.Create(port, server.Url,
      'Authorization: Bearer ' + aToken, MCP_MODERN);
    try
      try
        client.Open;
        result := PosEx('"version":1', McpText(client.Call('save_graph',
          _JsonFast(EMPTY)))) > 0;
      except
        on E: Exception do
          fText := StringToUtf8(E.Message);
      end;
    finally
      client.Free;
    end;
  end;

begin
  OpenServer;
  real := THttpPort.Create(5000);
  real.Reach := hrLocal;
  port := real;
  server := TGraphMcpServer.Create(TGraphSource.Create(fService),
    [gsRead, gsWrite]);
  try
    server.Caller := 'assistant claude';
    server.NeedToken('0123456789abcdef');
    server.StartHttpAnywhere;
    Check(StartWithExact(server.Url, 'http://127.0.0.1:'), server.Url);
    Check(not Save('nope'));
    Check(PosEx('401', fText) > 0, fText);
    CheckEqual(length(fService.Names), 0);
    Check(Save('0123456789abcdef'), fText);
    info := VariantSaveJson(fService.Versions('note', 0));
    Check(PosEx('"origin":"mcp:assistant claude"', info) > 0,
      'not the name it gives itself');
  finally
    server.Free;
    port := nil;
    CloseServer;
  end;
end;

procedure TTestGraphMcpToolbox.Assistant;
var
  script: TScriptedClient;
  client: ILlmClient;
  runner: TAgentRunner;
  agent: TAgent;
  one, two: TOrmAgentSession;
begin
  OpenServer;
  one := nil;
  two := nil;
  script := TScriptedClient.Create;
  client := script;
  runner := TAgentRunner.Create(client);
  agent := TAgent.Create('assistant', 'm', 'You help with a graph.',
    TGraphToolbox.Create(TGraphSource.Create(fService), [gsRead, gsWrite],
      'assistant m'));
  try
    runner.Streaming := true;
    runner.OnEvent := OnEvent;
    script.Call('save_graph', EMPTY);
    script.AndCall('get_graph', '{"name":"x"}');
    script.Say('it is written');
    script.Say('nothing else');
    fEvents := '';
    one := runner.Run(agent, 'write a graph');
    Check(one.Stop = asCompleted, one.Error);
    CheckEqual(fEvents, '=;>save_graph call_1_0;<save_graph call_1_0;' +
      '>get_graph call_1_1;!get_graph call_1_1;+it is +written=it is written;');
    CheckEqual(length(fService.Names), 1);
    fEvents := '';
    two := runner.Continue(agent, one.Messages, 'what else?');
    Check(two.Stop = asCompleted, two.Error);
    CheckEqual(fEvents, '+nothin+g else=nothing else;');
    with script.Request(2) do
    begin
      // system user call result result answer user
      CheckEqual(length(Messages), 7);
      Check(Messages[0].Role = lrSystem);
      Check(Messages[1].Role = lrUser);
      CheckEqual(Messages[6].Content, 'what else?');
    end;
    CheckEqual(length(two.Messages), 8);
  finally
    one.Free;
    two.Free;
    agent.Free;
    runner.Free;
    client := nil;
    CloseServer;
  end;
end;

end.
