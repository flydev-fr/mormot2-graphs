/// the tools which let an agent run graphs
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp.run;

{
  *****************************************************************************

    - TRunGraphTool: run_graph starts a graph
    - TStopRunTool: stop_run stops a run which the same agent started

    What an agent wrote and no user approved is refused by the service itself
    when it does more than compute: see harness.app.graph.guard. These tools
    have no rule of their own, so that none can be forgotten here.

    A question which a run asks is for a user: no tool answers it.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  variants,
  mormot.core.base,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.mcp,
  harness.dom.graph.value,
  harness.dom.graph.version,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool;

type
  /// run_graph
  TRunGraphTool = class(TGraphMcpTool)
  public
    procedure SetBuilder; override;
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;

  /// stop_run
  TStopRunTool = class(TGraphMcpTool)
  protected
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; override;
  public
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); override;
  end;


implementation

function RunOrigin(aBuilder: boolean): RawUtf8;
begin
  result := McpOrigin;
  if aBuilder then
    if length(result) > length(GRAPH_AGENT) + 1 then
      result := GRAPH_BUILDER + copy(result, length(GRAPH_AGENT) + 2, MaxInt)
    else
      result := GRAPH_BUILDER + 'assistant';
end;

{ TRunGraphTool }

constructor TRunGraphTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsRun, 'run_graph', [
    'Starts a graph and gives the number of its run at once, without waiting for its end: call get_run until its state is no longer running.',
    '- "input" is what the graph receives: any JSON value, usually an object, which {{$run.member}} reads.',
    '- "draft" is true to execute what is written of an active graph and is not published yet. Without it, what was published is executed.',
    'What an agent wrote and no user approved is refused if it uses a secret or a credential, sends a mail, starts an agent or a program, calls a tool, reads or writes a file, or calls a graph which does: the reason is given, and get_graph says it too. Its http requests only reach public addresses.',
    'A graph which is approved is only started if a user lets the agents run it ("runByAgents" of get_graph and list_graphs). No tool does this: ask the user. What you write and nobody approved yet needs no such permission, as long as it is harmless.',
    'A run may stop at a question for a user ("approvals" of get_run): no tool answers it.'],
    '{"name":{"type":"string","description":"the name of the graph"},' +
    '"input":{"description":"what the graph receives"},' +
    '"draft":{"type":"boolean","description":"false by default"}}', 'name');
end;

procedure TRunGraphTool.SetBuilder;
begin
  inherited SetBuilder;
  fDescription := 'Start the approved version of a graph for which the user ' +
    'enabled Agents may run it. Drafts are refused. Pass its name and an ' +
    'optional JSON input. Use get_run with the returned run number to check progress.';
end;

function TRunGraphTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  name: RawUtf8;
  run: Int64;
begin
  name := aArgs^.U['name'];
  run := aService.StartByAgent(name, Member(aArgs, 'input'),
    aArgs^.B['draft'], RunOrigin(fBuilder));
  result := _ObjFast([
    'name', name,
    'run', run,
    'state', 'running']);
end;


{ TStopRunTool }

constructor TStopRunTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create(aServer, aSource);
  Define(gsRun, 'stop_run', [
    'Stops a run which you started with run_graph, and no other one: no other node of it is started, and the ones which are being executed end by themselves. Gives the state of the run now: call get_run for its end.'],
    '{"run":{"type":"integer","description":"the number of the run, as ' +
    'run_graph gives it"}}', 'run');
end;

function TStopRunTool.Work(const aService: IGraphService;
  aArgs: PDocVariantData): variant;
var
  run: variant;
  id: Int64;
begin
  if not VariantToInt64(Member(aArgs, 'run'), id) or
     (id <= 0) then
    EGraph.RaiseU('[run] is the number of a run: list_runs gives them');
  run := aService.Run(id);
  if not _Safe(run)^.IsObject then
    EGraph.RaiseUtf8('There is no run %: list_runs gives them', [id]);
  if _Safe(run)^.U['state'] = 'running' then
  begin
    aService.StopByAgent(id, RunOrigin(fBuilder));
    run := aService.Run(id);
  end;
  result := _ObjFast([
    'run', id,
    'graph', _Safe(run)^.U['graph'],
    'state', _Safe(run)^.U['state']]);
end;

end.
