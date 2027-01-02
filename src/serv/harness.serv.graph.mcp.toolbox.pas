/// the tools of the graphs, for an agent which this process executes
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp.toolbox;

{
  *****************************************************************************

    - TGraphToolbox: the tools of the MCP server as the ILlmToolbox of an
      agent, with no server and no network

    An agent of this process then does what one which comes over HTTP does,
    with the same checks, and what it writes has the origin of an agent too.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.mcp,
  mormot.ai.llm.types,
  mormot.ai.agent,
  harness.app.tools,
  harness.app.mcp,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools;

type
  /// GRAPH_TOOLS as the tools of an agent of this process
  // - a failure is raised, as TAgentRunner expects: the model reads it
  TGraphToolbox = class(TInterfacedObject, ILlmToolbox)
  protected
    fServer: TMcpServer; // never started: the tools only ask it for its login
    fTools: array of IMcpTool;
    fList: TLlmToolDynArray;
    fCaller: RawUtf8;
  public
    /// only the tools of aScopes are listed - see TGraphGrantedSource for a
    // right which the user may take back
    // - aCaller is the name in the origin of what the agent writes and starts
    constructor Create(const aSource: IGraphSource; aScopes: TGraphMcpScopes;
      const aCaller: RawUtf8); reintroduce;
    destructor Destroy; override;
    // ILlmToolbox methods
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
  end;


implementation

constructor TGraphToolbox.Create(const aSource: IGraphSource;
  aScopes: TGraphMcpScopes; const aCaller: RawUtf8);
var
  tool: TGraphMcpTool;
  keep: IMcpTool;
  i, n: PtrInt;
begin
  inherited Create;
  fCaller := aCaller;
  fServer := TMcpServer.Create('harness-graphs', '1.0');
  for i := 0 to high(GRAPH_TOOLS) do
  begin
    tool := GRAPH_TOOLS[i].Create(fServer, aSource);
    keep := tool;
    if gsPlan in aScopes then
      tool.SetBuilder;
    if not (tool.Scope in aScopes) then
      continue;
    n := length(fTools);
    SetLength(fTools, n + 1);
    SetLength(fList, n + 1);
    fTools[n] := keep;
    fList[n].Name := tool.GetName;
    fList[n].Description := tool.GetDescription;
    fList[n].ParametersJson := VariantSaveJson(tool.GetInputSchema);
  end;
end;

destructor TGraphToolbox.Destroy;
begin
  fTools := nil; // before the server they know
  fServer.Free;
  inherited Destroy;
end;

function TGraphToolbox.List: TLlmToolDynArray;
begin
  result := fList;
end;

function TGraphToolbox.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
var
  nobody: TMcpAuthContext;
  args: TDocVariantData;
  answer: variant;
  i: PtrInt;
begin
  result := '';
  for i := 0 to high(fList) do
    if fList[i].Name = aName then
    begin
      ParseToolArgs(aArgumentsJson, args);
      Finalize(nobody);
      FillCharFast(nobody, SizeOf(nobody), 0);
      SetMcpCaller(fCaller);
      try
        answer := fTools[i].Execute(variant(args), nobody);
      finally
        SetMcpCaller('');
      end;
      result := McpText(answer);
      if _Safe(answer)^.B['isError'] then
        EAgentTool.RaiseU(result);
      exit;
    end;
  EAgentTool.RaiseUtf8('unknown tool "%"', [aName]);
end;

end.
