/// lets an agent of this computer use the graphs, over stdio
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
  mormot.core.unicode,
  mormot.core.text,
  mormot.db.raw.sqlite3.static,
  harness.serv.graph.mcp.tool,
  harness.serv.graph.mcp.tools,
  harness.serv.graph.mcp;

const
  /// stdout is the protocol: whatever is said to a user goes to stderr
  USAGE: array[0..13] of string = (
    'Lets an agent use graphs, with the Model Context Protocol over stdio.',
    '',
    'graphmcp <file of the database>',
    '  reads and checks the graphs of a file which no program has open.',
    '',
    'graphmcp --server <host:port> --user <name> --password-env <variable>',
    '         [--https] [--scopes graph:read,graph:write,graph:run]',
    '  uses the graphs of a graphd which runs, with the rights of this user.',
    '',
    '  --password-env  the NAME of the environment variable which has the',
    '                  password: never write the password itself',
    '  --https         needed when the server is not this computer',
    '  --scopes        what the agent may do: graph:read by default',
    '');

var
  source: IGraphSource;
  server: TGraphMcpServer;
  scopes: TGraphMcpScopes;
  address, user, password, given: RawUtf8;
  name: TFileName;
  https: boolean;
  i: PtrInt;

begin
  with Executable.Command do
  begin
    name := ArgFile(0, 'database', {optional=}true);
    Get(['server'], address);
    Get(['user'], user);
    Get(['password-env'], password);
    Get(['scopes'], given);
    https := Option(['https']);
    if (DetectUnknown <> '') or
       ((name = '') = (address = '')) then
    begin
      for i := 0 to high(USAGE) do
        writeln(StdErr, USAGE[i]);
      ExitCode := 2;
      exit;
    end;
  end;
  server := nil;
  try
    scopes := McpScopesFromText(given);
    if address <> '' then
      source := TGraphRemote.Create(address, user, password, https)
    else
    begin
      if scopes <> [gsRead] then
        raise EGraphMcp.CreateU('The file of a database is only read: use ' +
          '--server for the other rights');
      source := TGraphFile.Create(name);
    end;
    server := TGraphMcpServer.Create(source, scopes);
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
