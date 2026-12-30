/// lets a local agent read and check the graphs of a database, over stdio
// - part of the harness2-pascal project
program graphmcp;

{$I mormot.defines.inc}

{$ifdef OSWINDOWS}
  {$apptype console}
{$endif OSWINDOWS}

uses
  {$I mormot.uses.inc}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.db.raw.sqlite3.static,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools,
  harness.serv.graph.mcp;

var
  source: IGraphSource;
  server: TGraphMcpServer;

begin
  // stdout is the protocol: whatever is said to a user goes to stderr
  if (ParamCount <> 1) or
     (copy(ParamStr(1), 1, 1) = '-') then
  begin
    writeln(StdErr, 'Lets an agent read and check the graphs of a database, ',
      'with the Model Context Protocol over stdio.');
    writeln(StdErr, 'Usage: graphmcp <file of the database>');
    ExitCode := 2;
    exit;
  end;
  server := nil;
  try
    source := TGraphFile.Create(ParamStr(1));
    server := TGraphMcpServer.Create(source, [gsRead]);
    server.RunStdio;
  except
    on E: Exception do
    begin
      writeln(StdErr, E.ClassName, ': ', E.Message);
      ExitCode := 3;
    end;
  end;
  server.Free;
end.
