/// regression tests for the conversations with the installed agent programs
// - the lines of codex 0.179.0 and claude 2.1.353 are the ones they write
unit test.harness.cli.talk;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.variants,
  mormot.core.test,
  harness.dom.agent,
  harness.app.session,
  harness.infra.cli,
  harness.infra.cli.talk,
  harness.infra.process;

type
  /// a program whose output is known
  TPlayedTalk = class(TCliTalk)
  protected
    function Run(const aCommand: RawUtf8; const aInput: RawByteString;
      const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
      const aCancel: ICancelToken;
      const aOnText: TOnProcessText): TProcessResult; override;
    function Installed: boolean; override;
  public
    Missing: boolean;
    /// what each command answers, by what it begins with
    CheckOutput, FeaturesOutput, HelpOutput, TurnOutput, TurnErrors: RawUtf8;
    TurnExit, CheckExit, FeaturesExit: integer;
    TurnState, CheckState, FeaturesState, HelpState: TProcessState;
    /// cancelled while the features are asked, which still end well
    CancelFeatures: ICancelToken;
    Command, Input, Variables: RawUtf8;
    /// the files of the void folder which agy reads, as they are in a turn
    ServerFile, SettingsFile: RawUtf8;
    Turns: integer;
    function ServerFileName: TFileName;
  end;

  /// a conversation with a real process, which is no agent
  TShellTalk = class(TCliTalk)
  protected
    function Run(const aCommand: RawUtf8; const aInput: RawByteString;
      const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
      const aCancel: ICancelToken;
      const aOnText: TOnProcessText): TProcessResult; override;
    function Installed: boolean; override;
  public
    Shell: RawUtf8;
  end;

  /// programs whose state is known
  TPlayedStates = class(TCliProgramStates)
  protected
    function Ask(aKind: TCliKind): RawUtf8; override;
  public
    Asked: integer;
  end;

  TTestCliTalk = class(TSynTestCase)
  protected
    fEvents: RawUtf8;
    fCancel: ICancelToken;
    procedure OnEvent(const aEvent: TAgentEvent);
    procedure OnCancel(const aEvent: TAgentEvent);
    procedure Refused(const aOptions: TCliTalkOptions; const aSession: RawUtf8);
  published
    procedure Commands;
    procedure Claude;
    procedure Codex;
    procedure Agy;
    procedure Turns;
    procedure Unfinished;
    procedure SignedIn;
    procedure Reasons;
    procedure RealProcess;
  end;


implementation

const
  URL = 'http://127.0.0.1:50123/mcp';
  FEATURES: RawUtf8 =
    'apply_patch_freeform      removed            false'#10 +
    'shell_tool                stable             true'#10 +
    'shell_zsh_fork            removed            false'#10 +
    'multi_agent               deprecated         true'#10 +
    'unified_exec              stable             true'#10;
  CODEX_TURN: RawUtf8 =
    '{"type":"thread.started","thread_id":"0197-ab"}'#10 +
    '{"type":"turn.started"}'#10 +
    '{"type":"item.completed","item":{"id":"item_0","type":"reasoning",' +
      '"text":"hidden"}}'#10 +
    '{"type":"item.started","item":{"id":"item_1","type":"mcp_tool_call",' +
      '"server":"graphs","tool":"get_graph","arguments":{"name":"a"},' +
      '"result":null,"error":null,"status":"in_progress"}}'#10 +
    '{"type":"item.completed","item":{"id":"item_1","type":"mcp_tool_call",' +
      '"server":"graphs","tool":"get_graph","arguments":{"name":"a"},' +
      '"result":{"content":[{"type":"text","text":"{\"name\":\"a\"}"}],' +
      '"structured_content":null},"error":null,"status":"completed"}}'#10 +
    '{"type":"item.completed","item":{"id":"item_2","type":"mcp_tool_call",' +
      '"server":"graphs","tool":"run_graph","arguments":{"name":"a"},' +
      '"result":null,"error":{"message":"not given"},"status":"failed"}}'#10 +
    '{"type":"item.completed","item":{"id":"item_3","type":"agent_message",' +
      '"text":"done"}}'#10 +
    '{"type":"turn.completed","usage":{"input_tokens":100,' +
      '"cached_input_tokens":80,"output_tokens":7}}'#10;
  CLAUDE_TURN: RawUtf8 =
    '{"type":"system","subtype":"init","session_id":"5f-1","tools":[],' +
      '"mcp_servers":[{"name":"graphs","status":"connected"}]}'#10 +
    '{"type":"stream_event","session_id":"5f-1","event":{"type":' +
      '"content_block_delta","index":0,"delta":{"type":"text_delta",' +
      '"text":"I l"}}}'#10 +
    '{"type":"stream_event","session_id":"5f-1","event":{"type":' +
      '"content_block_delta","index":0,"delta":{"type":"text_delta",' +
      '"text":"ook"}}}'#10 +
    '{"type":"assistant","session_id":"5f-1","message":{"content":[' +
      '{"type":"text","text":"I look"}]}}'#10 +
    '{"type":"assistant","session_id":"5f-1","message":{"content":[' +
      '{"type":"tool_use","id":"t1","name":"mcp__graphs__get_graph",' +
      '"input":{"name":"a"}}]}}'#10 +
    '{"type":"user","session_id":"5f-1","message":{"content":[' +
      '{"type":"tool_result","tool_use_id":"t1","content":[' +
      '{"type":"text","text":"no graph"}],"is_error":true}]}}'#10 +
    '{"type":"assistant","session_id":"5f-1","message":{"content":[' +
      '{"type":"text","text":"done"}]}}'#10 +
    '{"type":"result","subtype":"success","is_error":false,"result":"done",' +
      '"session_id":"5f-1","total_cost_usd":0.25,"usage":{"input_tokens":6,' +
      '"cache_creation_input_tokens":3,"cache_read_input_tokens":1,' +
      '"output_tokens":5}}'#10;


{ TPlayedStates }

function TPlayedStates.Ask(aKind: TCliKind): RawUtf8;
begin
  inc(Asked);
  if aKind = ckCodex then
    result := 'not signed in'
  else
    result := 'ready';
end;


{ TPlayedTalk }

function TPlayedTalk.Installed: boolean;
begin
  result := not Missing;
end;

function TPlayedTalk.ServerFileName: TFileName;
begin
  result := fFolder + 'work' + PathDelim + CLI_TALK_AGY_FOLDER + PathDelim +
    CLI_TALK_AGY_FILE;
end;

function TPlayedTalk.Run(const aCommand: RawUtf8; const aInput: RawByteString;
  const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
  const aCancel: ICancelToken; const aOnText: TOnProcessText): TProcessResult;
var
  i: PtrInt;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  if PosEx('status', aCommand) > 0 then
  begin
    result.Output := CheckOutput;
    result.ExitCode := CheckExit;
    result.State := CheckState;
  end
  else if PosEx(' features ', aCommand) > 0 then
  begin
    result.Output := FeaturesOutput;
    result.ExitCode := FeaturesExit;
    result.State := FeaturesState;
    if CancelFeatures <> nil then
      CancelFeatures.Cancel;
  end
  else if EndWithExact(aCommand, ' --help') then
  begin
    result.Output := HelpOutput;
    result.State := HelpState;
  end
  else
  begin
    inc(Turns);
    Command := aCommand;
    Input := aInput;
    Variables := RawUtf8ArrayToCsv(aVariables, '|');
    ServerFile := StringFromFile(ServerFileName);
    SettingsFile := StringFromFile(fFolder + 'work' + PathDelim +
      CLI_TALK_SETTINGS);
    result.Output := TurnOutput;
    result.Errors := TurnErrors;
    result.ExitCode := TurnExit;
    result.State := TurnState;
    // cut anywhere, as a pipe does
    i := 1;
    while i <= length(TurnOutput) do
    begin
      aOnText(copy(TurnOutput, i, 37));
      inc(i, 37);
    end;
  end;
end;


{ TShellTalk }

function TShellTalk.Installed: boolean;
begin
  result := true;
end;

function TShellTalk.Run(const aCommand: RawUtf8; const aInput: RawByteString;
  const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
  const aCancel: ICancelToken; const aOnText: TOnProcessText): TProcessResult;
begin
  result := inherited Run(Shell, aInput, aVariables, aTimeoutMs, aCancel,
    aOnText);
end;


{ TTestCliTalk }

procedure TTestCliTalk.OnEvent(const aEvent: TAgentEvent);
const
  TXT: array[TAgentEventKind] of RawUtf8 = (
    'start', 'answer', 'call', 'result', 'retry', 'stop', 'text');
begin
  Append(fEvents, [TXT[aEvent.Kind], ' ', aEvent.Tool, '<', aEvent.Text, '>']);
  if aEvent.Failed then
    Append(fEvents, '!');
  Append(fEvents, #10);
end;

procedure TTestCliTalk.OnCancel(const aEvent: TAgentEvent);
begin
  OnEvent(aEvent);
  fCancel.Cancel;
end;

procedure TTestCliTalk.Refused(const aOptions: TCliTalkOptions;
  const aSession: RawUtf8);
begin
  try
    CliTalkCommand(aOptions, aSession, URL, nil);
    Check(false, 'should raise');
  except
    on E: Exception do
      Check(E.ClassType = ECliProposer);
  end;
end;

procedure TTestCliTalk.Commands;
var
  o: TCliTalkOptions;
  cmd: RawUtf8;
  k: TCliKind;
begin
  for k := ckClaude to ckCodex do
  begin
    o := CliTalkOptions(k, ['get_graph', 'patch_graph']);
    cmd := CliTalkCommand(o, '', URL, ['shell_tool']);
    Check(PosEx('dangerous', cmd) = 0, 'protections are kept');
    Check(PosEx('--model', cmd) = 0);
    Check(PosEx('Bearer', cmd) = 0);
    o.Model := 'big-1.5';
    Check(PosEx(' --model big-1.5', CliTalkCommand(o, '', URL, nil)) > 0);
    o.Model := 'x & calc';
    Refused(o, '');
    o.Model := '--evil';
    Refused(o, '');
    o.Model := '';
    Refused(o, 'a b');
    Refused(o, '--last');
    o.Tools := nil;
    Refused(o, '');
    o.Tools := TRawUtf8DynArrayFrom(['a"b']);
    Refused(o, '');
  end;
  // agy is told its server and what it may do by two files
  o := CliTalkOptions(ckAgy, ['get_graph', 'patch_graph']);
  cmd := CliTalkCommand(o, '', URL, nil);
  Check(StartWithExact(cmd, 'agy --no-server --disable-slash-commands '));
  Check(PosEx(' --settings ' + CLI_TALK_SETTINGS + ' ', cmd) > 0);
  Check(PosEx(' --input-format stream-json --output-format stream-json',
    cmd) > 0);
  Check(PosEx('--conversation', cmd) = 0);
  Check(PosEx(URL, cmd) = 0, 'it is in the file');
  Check(EndWithExact(cmd, ' --print ""'));
  cmd := CliTalkCommand(o, 'f181-7e15', URL, nil);
  Check(PosEx(' --conversation f181-7e15 ', cmd) > 0, cmd);
  o.Model := 'big-1.5';
  Check(EndWithExact(CliTalkCommand(o, '', URL, nil),
    ' --model big-1.5 --print ""'));
  o.Model := 'x & calc';
  Refused(o, '');
  o.Model := '';
  Refused(o, 'a b');
  o.Tools := nil;
  Refused(o, '');
  cmd := CliTalkAgyServerFile(URL, 'the-token', ['get_graph', 'patch_graph']);
  Check(PosEx('"serverUrl":"' + URL + '"', cmd) > 0, cmd);
  Check(PosEx('"Authorization":"Bearer the-token"', cmd) > 0, cmd);
  // the server may have more tools: only the ones of the caller are enabled
  Check(PosEx('"enabledTools":["get_graph","patch_graph"]', cmd) > 0, cmd);
  cmd := CliTalkAgySettings;
  Check(PosEx('"allow":["mcp(graphs/*)"]', cmd) > 0, cmd);
  Check(PosEx('"deny":["read_file(*)","write_file(*)","command(*)",' +
    '"execute_url(*)","read_url(*)"]', cmd) > 0, cmd);
  // claude has no tool of its own
  o := CliTalkOptions(ckClaude, ['get_graph', 'patch_graph']);
  cmd := CliTalkCommand(o, '5f-1', URL, nil);
  Check(PosEx(' --tools "" ', cmd) > 0);
  Check(PosEx(' --restricted ', cmd) > 0);
  Check(PosEx(' --strict-mcp-config ', cmd) > 0);
  Check(PosEx(' --allowedTools mcp__graphs__get_graph,' +
    'mcp__graphs__patch_graph', cmd) > 0);
  Check(PosEx(' --resume 5f-1', cmd) > 0);
  Check(PosEx(URL, cmd) = 0, 'it is in the file');
  cmd := CliTalkServerFile(URL);
  Check(PosEx(URL, cmd) > 0);
  Check(PosEx('"Bearer ${' + CLI_TALK_TOKEN + '}"', cmd) > 0, cmd);
  // codex
  CheckEqual(RawUtf8ArrayToCsv(CodexFeatures(FEATURES)),
    'shell_tool,multi_agent,unified_exec');
  Check(CodexFeatures('') = nil);
  o := CliTalkOptions(ckCodex, ['get_graph']);
  cmd := CliTalkCommand(o, '', URL, ['shell_tool', 'unified_exec']);
  Check(StartWithExact(cmd, 'codex exec --json '));
  Check(PosEx(' -c sandbox_mode=read-only ', cmd) > 0);
  Check(PosEx(' --disable shell_tool --disable unified_exec ', cmd) > 0);
  Check(PosEx('.url=' + URL, cmd) > 0);
  Check(PosEx('.bearer_token_env_var=' + CLI_TALK_TOKEN, cmd) > 0);
  // the server may have more tools: only the ones of the caller are enabled
  Check(PosEx(' -c "mcp_servers.graphs.enabled_tools=[''get_graph'']"',
    cmd) > 0, cmd);
  Check(PosEx('save_graph', cmd) = 0);
  Check(PosEx('run_graph', cmd) = 0);
  Check(PosEx(' -c skills.include_instructions=false ', cmd) > 0);
  Check(EndWithExact(cmd, ' -'));
  cmd := CliTalkCommand(o, '', URL, ['shell_tool'], true);
  Check(StartWithExact(cmd, 'codex exec --no-subagents --json '));
  cmd := CliTalkCommand(o, '0197-ab', URL, ['shell_tool'], true);
  Check(StartWithExact(cmd, 'codex exec resume 0197-ab --json '));
  Check(PosEx('.enabled_tools=[''get_graph'']"', cmd) > 0, 'resumed too');
  o.Tools := TRawUtf8DynArrayFrom(['get_graph', 'patch_graph']);
  cmd := CliTalkCommand(o, '0197-ab', URL, ['shell_tool'], true);
  Check(PosEx('.enabled_tools=[''get_graph'',''patch_graph'']"', cmd) > 0, cmd);
  Check(PosEx(' -c sandbox_mode=read-only ', cmd) > 0);
end;

procedure TTestCliTalk.Claude;
var
  r: TCliTalkReader;
  i: PtrInt;
begin
  fEvents := '';
  r := TCliTalkReader.Create(ckClaude, OnEvent);
  try
    for i := 1 to length(CLAUDE_TURN) do
      r.OnText(CLAUDE_TURN[i]);
    CheckEqual(fEvents,
      'text <I l>'#10'text <ook>'#10'answer <I look>'#10 +
      'call get_graph<{"name":"a"}>'#10'result get_graph<no graph>!'#10 +
      'answer <done>'#10);
    CheckEqual(r.Session, '5f-1');
    CheckEqual(r.Server, 'connected');
    Check(r.Ended);
    Check(r.Spoke);
    CheckEqual(r.Turn.Error, '');
    CheckEqual(r.Turn.PromptTokens, 10);
    CheckEqual(r.Turn.CompletionTokens, 5);
    Check(r.Turn.HasUsd);
    CheckSame(r.Turn.Usd, 0.25);
  finally
    r.Free;
  end;
end;

procedure TTestCliTalk.Codex;
var
  r: TCliTalkReader;
begin
  fEvents := '';
  r := TCliTalkReader.Create(ckCodex, OnEvent);
  try
    r.OnText('some notice'#13#10 + CODEX_TURN);
    CheckEqual(fEvents,
      'call get_graph<{"name":"a"}>'#10'result get_graph<{"name":"a"}>'#10 +
      'call run_graph<{"name":"a"}>'#10'result run_graph<not given>!'#10 +
      'answer <done>'#10);
    CheckEqual(r.Session, '0197-ab');
    Check(r.Ended);
    CheckEqual(r.Turn.PromptTokens, 100);
    Check(not r.Turn.HasUsd);
    // what it does by itself is not hidden
    fEvents := '';
    r.OnLine('{"type":"item.completed","item":{"id":"item_9",' +
      '"type":"command_execution","command":"dir","aggregated_output":"x",' +
      '"status":"completed"}}');
    Check(PosEx('call command_execution<', fEvents) = 1, fEvents);
    Check(PosEx('result command_execution<x>', fEvents) > 0, fEvents);
    fEvents := '';
    r.OnLine('{"type":"item.completed","item":{"id":"item_10",' +
      '"type":"tool_call","tool":"exec"}}');
    Check(PosEx('call codex.exec<', fEvents) = 1, fEvents);
  finally
    r.Free;
  end;
end;

procedure TTestCliTalk.Agy;
const
  ID = '"conversation_id":"f181-7e15"';
  STEP = '{"event":"step_update","step_update":{' + ID + ',"step_index":';
  // as agy 1.6.4 wrote them
  AGY_TURN: RawUtf8 =
    '{"event":"init",' + ID + ',"init":{"cwd":"c:\\x","tools":' +
      '["call_mcp_tool","run_command"],"permission_mode":"request-review"}}'#10 +
    STEP + '0,"state":"DONE","step_type":"user_input"}}'#10 +
    STEP + '3,"state":"ACTIVE","step_type":"tool","tool_name":"read_file",' +
      '"tool_info":{"name":"read_file","parameters":{"Path":' +
      '"c:\\h\\.gemini\\antigravity-cli\\mcp\\graphs\\get_graph.json"}}}}'#10 +
    STEP + '3,"state":"ERROR","step_type":"tool","tool_name":"read_file",' +
      '"tool_info":{"name":"read_file","parameters":{"Path":' +
      '"c:\\h\\.gemini\\antigravity-cli\\mcp\\graphs\\get_graph.json"},' +
      '"error":{"type":"TOOL_ERROR","message":"Permission denied"}}}}'#10 +
    STEP + '5,"state":"ACTIVE","step_type":"tool","tool_name":' +
      '"call_mcp_tool","tool_info":{"name":"call_mcp_tool","parameters":' +
      '{"Arguments":{"name":"a"},"ServerName":"graphs","ToolName":' +
      '"get_graph"}}}}'#10 +
    STEP + '5,"state":"DONE","step_type":"tool","tool_name":' +
      '"call_mcp_tool","duration_seconds":0.7,"tool_info":{"name":' +
      '"call_mcp_tool","parameters":{"Arguments":{"name":"a"},"ServerName":' +
      '"graphs","ToolName":"get_graph"},"output":"{\"name\":\"a\"}"}}}'#10 +
    STEP + '7,"state":"ACTIVE","step_type":"tool","tool_name":' +
      '"call_mcp_tool","tool_info":{"name":"call_mcp_tool","parameters":' +
      '{"Arguments":{"name":"a"},"ServerName":"graphs","ToolName":' +
      '"run_graph"}}}}'#10 +
    STEP + '7,"state":"ERROR","step_type":"tool","tool_name":' +
      '"call_mcp_tool","tool_info":{"name":"call_mcp_tool","parameters":' +
      '{"Arguments":{"name":"a"},"ServerName":"graphs","ToolName":' +
      '"run_graph"},"error":{"type":"TOOL_ERROR","message":"not enabled"}}}}'#10 +
    STEP + '9,"state":"ACTIVE","step_type":"agent_response",' +
      '"text_delta":"do"}}'#10 +
    STEP + '9,"state":"ACTIVE","step_type":"agent_response",' +
      '"text_delta":"ne"}}'#10 +
    STEP + '9,"state":"DONE","step_type":"agent_response","text_delta":"",' +
      '"usage":{"input_tokens":90,"output_tokens":5}}}'#10 +
    '{"event":"result","result":{' + ID + ',"status":"SUCCESS","response":' +
      '"done","num_turns":1,"usage":{"input_tokens":90,"output_tokens":5,' +
      '"thinking_tokens":2,"cache_read_tokens":10,"total_tokens":107}}}';
var
  r: TCliTalkReader;
  t: TPlayedTalk;
  turn: TCliTurn;
  states: TPlayedStates;
  o: TCliTalkOptions;
  why: RawUtf8;
begin
  fEvents := '';
  r := TCliTalkReader.Create(ckAgy, OnEvent);
  try
    r.OnText('warning: some notice'#13#10 + AGY_TURN + #10);
    // what it reads of its own notes on the tools is not told
    CheckEqual(fEvents,
      'call get_graph<{"name":"a"}>'#10'result get_graph<{"name":"a"}>'#10 +
      'call run_graph<{"name":"a"}>'#10'result run_graph<not enabled>!'#10 +
      'text <do>'#10'text <ne>'#10'answer <done>'#10);
    CheckEqual(r.Session, 'f181-7e15');
    Check(r.Ended);
    CheckEqual(r.Turn.PromptTokens, 100);
    CheckEqual(r.Turn.CompletionTokens, 7);
    CheckEqual(r.Turn.Error, '');
    // what it does by itself is not hidden, nor the server of someone else
    fEvents := '';
    r.OnLine(STEP + '11,"state":"ERROR","step_type":"tool","tool_name":' +
      '"run_command","tool_info":{"parameters":{"CommandLine":"dir"},' +
      '"error":{"message":"Permission denied for command(dir)"}}}}');
    CheckEqual(fEvents, 'call agy.run_command<{"CommandLine":"dir"}>'#10 +
      'result agy.run_command<Permission denied for command(dir)>!'#10);
    fEvents := '';
    r.OnLine(STEP + '13,"state":"ACTIVE","step_type":"tool","tool_name":' +
      '"call_mcp_tool","tool_info":{"parameters":{"Arguments":{},' +
      '"ServerName":"other","ToolName":"search"}}}}');
    CheckEqual(fEvents, 'call other.search<{}>'#10);
    r.OnLine('{"event":"result","result":{"status":"ERROR","error":"no quota"}}');
    CheckEqual(r.Turn.Error, 'no quota');
  finally
    r.Free;
  end;
  // a turn: the token is in a file for its time only, in a home of its own
  t := TPlayedTalk.Create(CliTalkOptions(ckAgy, ['get_graph']));
  try
    t.TurnOutput := AGY_TURN;
    fEvents := '';
    turn := t.Turn('what is "a"?', URL, 'the-token', OnEvent);
    Check(turn.State = ctReady, turn.Error);
    // told once that it can not read what it wrote of the tools
    Check(StartWithExact(t.Input,
      '{"event":"user","message":{"content":"(No file can be read here'), t.Input);
    Check(EndWithExact(t.Input, '\n\nwhat is \"a\"?"}}'#10), t.Input);
    Check(PosEx('"Authorization":"Bearer the-token"', t.ServerFile) > 0);
    Check(PosEx('"enabledTools":["get_graph"]', t.ServerFile) > 0);
    CheckEqual(t.SettingsFile, CliTalkAgySettings);
    Check(not FileExists(t.ServerFileName), 'the token does not stay');
    Check(PosEx('the-token', t.Command) = 0);
    CheckEqual(t.Session, 'f181-7e15');
    turn := t.Turn('and then?', URL, 'the-token', OnEvent);
    Check(PosEx(' --conversation f181-7e15 ', t.Command) > 0, t.Command);
    CheckEqual(t.Input, '{"event":"user","message":{"content":"and then?"}}'#10);
    // whether it has a login is only told by how it ends
    t.CheckOutput := 'Signed in as ada@example.org';
    Check(t.Check(why) = ctReady);
    t.CheckExit := 1;
    Check(t.Check(why) = ctSignedOut);
    Check(PosEx('run "agy login" in a terminal', why) > 0, why);
    Check(PosEx('ada', why) = 0, 'the account is not repeated');
    t.CheckExit := 2;
    Check(t.Check(why) = ctFailed);
    Check(PosEx('exit code 2', why) > 0, why);
  finally
    t.Free;
  end;
  // whether a program can be used is asked once, then kept for a while
  states := TPlayedStates.Create;
  try
    CheckEqual(states.State('agy'), 'ready');
    CheckEqual(states.State('agy'), 'ready');
    CheckEqual(states.Asked, 1);
    CheckEqual(states.State('codex'), 'not signed in');
    CheckEqual(states.State('codex'), 'not signed in');
    CheckEqual(states.Asked, 2);
    CheckEqual(states.State('bash'), 'unknown program');
    CheckEqual(states.Asked, 2);
  finally
    states.Free;
  end;
  // it has no folder of an account
  o := CliTalkOptions(ckAgy, ['get_graph']);
  o.ConfigDir := Executable.ProgramFilePath;
  try
    TPlayedTalk.Create(o).Free;
    Check(false, 'refused');
  except
    on E: Exception do
      Check(PosEx('no configuration folder', StringToUtf8(E.Message)) > 0);
  end;
end;

procedure TTestCliTalk.Turns;
var
  t: TPlayedTalk;
  r: TCliTurn;
begin
  t := TPlayedTalk.Create(CliTalkOptions(ckCodex, ['get_graph']));
  try
    t.CheckOutput := 'Logged in using ChatGPT';
    t.FeaturesOutput := FEATURES;
    t.TurnOutput := CODEX_TURN;
    fEvents := '';
    r := t.Turn('hello', URL, 'the-token', OnEvent);
    Check(r.State = ctReady, r.Error);
    CheckEqual(r.Error, '');
    CheckEqual(t.Input, 'hello');
    Check(PosEx('the-token', t.Command) = 0, 'not on the command line');
    CheckEqual(t.Variables, CLI_TALK_TOKEN + '=the-token');
    Check(PosEx('--disable shell_tool', t.Command) > 0);
    Check(PosEx('resume', t.Command) = 0);
    Check(PosEx('--no-subagents', t.Command) = 0, 'an older version');
    CheckEqual(t.Session, '0197-ab');
    r := t.Turn('again', URL, 'the-token', OnEvent);
    Check(r.State = ctReady);
    Check(PosEx('exec resume 0197-ab ', t.Command) > 0, t.Command);
    // stopped by the user
    t.TurnState := psCancelled;
    r := t.Turn('again', URL, 'the-token', OnEvent);
    Check(r.State = ctCancelled);
    CheckEqual(t.Session, '0197-ab');
  finally
    t.Free;
  end;
  t := TPlayedTalk.Create(CliTalkOptions(ckCodex, ['get_graph']));
  try
    t.CheckOutput := 'Logged in using ChatGPT';
    t.FeaturesOutput := FEATURES;
    t.HelpOutput := '      --no-subagents'#10;
    t.TurnOutput := CODEX_TURN;
    r := t.Turn('hello', URL, 'the-token', OnEvent);
    Check(r.State = ctReady, r.Error);
    Check(PosEx(' --no-subagents ', t.Command) > 0, t.Command);
    r := t.Turn('again', URL, 'the-token', OnEvent);
    Check(PosEx('--no-subagents', t.Command) = 0, t.Command);
  finally
    t.Free;
  end;
  // without its features, it could still run commands
  t := TPlayedTalk.Create(CliTalkOptions(ckCodex, ['get_graph']));
  try
    t.CheckOutput := 'Logged in';
    r := t.Turn('hello', URL, 'the-token', OnEvent);
    Check(r.State = ctFailed);
    CheckEqual(t.Turns, 0);
    Check(PosEx('could not be turned off', r.Error) > 0, r.Error);
  finally
    t.Free;
  end;
end;

procedure TTestCliTalk.Unfinished;
const
  // what a command which was cut had the time to write
  CUT: RawUtf8 = 'shell_tool                stable             true'#10;
var
  t: TPlayedTalk;
  r: TCliTurn;
  why: RawUtf8;

  procedure NoStart(aExpected: TCliTalkState; const aWhy: RawUtf8);
  begin
    Check(t.Check(why) = aExpected, why);
    Check(PosEx(aWhy, why) > 0, why);
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = aExpected, r.Error);
    CheckEqual(t.Turns, 0, 'never started');
  end;

begin
  t := TPlayedTalk.Create(CliTalkOptions(ckCodex, ['get_graph']));
  try
    t.CheckOutput := 'Logged in';
    t.FeaturesOutput := CUT;
    t.TurnOutput := CODEX_TURN;
    t.FeaturesState := psTimeout;
    NoStart(ctFailed, 'no answer within');
    t.FeaturesState := psNotStarted;
    NoStart(ctFailed, 'did not start');
    t.FeaturesState := psCancelled;
    NoStart(ctCancelled, 'Stopped');
    t.FeaturesOutput := '';
    NoStart(ctCancelled, 'Stopped');
    t.FeaturesState := psExited;
    t.FeaturesOutput := CUT;
    t.FeaturesExit := 1;
    NoStart(ctFailed, 'could not be turned off (exit code 1)');
    // the last question counts too
    t.FeaturesExit := 0;
    t.FeaturesOutput := FEATURES;
    t.HelpState := psTimeout;
    NoStart(ctFailed, 'no answer within');
    t.HelpState := psCancelled;
    NoStart(ctCancelled, 'Stopped');
    t.HelpState := psExited;
    // cancelled when the command had just ended
    t.CancelFeatures := TCancelToken.Create;
    r := t.Turn('hello', URL, 'x', OnEvent, t.CancelFeatures);
    Check(r.State = ctCancelled, r.Error);
    CheckEqual(t.Turns, 0);
    t.CancelFeatures := nil;
    // then all is well, and features which were known are forgotten
    Check(t.Check(why) = ctReady, why);
    t.FeaturesState := psTimeout;
    Check(t.Check(why) = ctFailed);
    NoStart(ctFailed, 'no answer within');
    t.FeaturesState := psExited;
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctReady, r.Error);
    CheckEqual(t.Turns, 1);
    Check(PosEx('--disable shell_tool --disable multi_agent', t.Command) > 0,
      t.Command);
  finally
    t.Free;
  end;
  // already stopped: nothing is started, whatever the program
  t := TPlayedTalk.Create(CliTalkOptions(ckClaude, ['get_graph']));
  try
    t.CancelFeatures := TCancelToken.Create;
    t.CancelFeatures.Cancel;
    r := t.Turn('hello', URL, 'x', OnEvent, t.CancelFeatures);
    Check(r.State = ctCancelled);
    CheckEqual(t.Turns, 0);
    Check(t.Check(why, t.CancelFeatures) = ctCancelled);
  finally
    t.Free;
  end;
end;

procedure TTestCliTalk.SignedIn;
const
  YES: array[ckClaude .. ckCodex] of RawUtf8 = (
    '{"loggedIn": true,"email":"ada@example.org"}', 'Logged in using ChatGPT');
var
  t: TPlayedTalk;
  kind: TCliKind;
  why: RawUtf8;

  procedure NotReady(const aOutput: RawUtf8; aState: TProcessState;
    aExit: integer; const aWhy: RawUtf8);
  begin
    t.CheckOutput := aOutput;
    t.CheckState := aState;
    t.CheckExit := aExit;
    Check(t.Check(why) = ctFailed);
    Check(PosEx('its sign-in could not be checked: ' + aWhy, why) > 0, why);
    Check(PosEx('ada', why) = 0, 'the account is not repeated');
  end;

begin
  for kind := ckClaude to ckCodex do
  begin
    t := TPlayedTalk.Create(CliTalkOptions(kind, ['get_graph']));
    try
      t.FeaturesOutput := FEATURES;
      t.CheckOutput := YES[kind];
      Check(t.Check(why) = ctReady);
      CheckEqual(why, '');
      NotReady('', psTimeout, -1, 'no answer within 30 seconds');
      NotReady(YES[kind], psTimeout, -1, 'no answer within 30 seconds');
      NotReady('', psNotStarted, -1, 'it did not start');
      NotReady('ada: a reason which is not known', psExited, 3, 'exit code 3');
      NotReady(YES[kind], psExited, 2, 'exit code 2');
      t.CheckState := psCancelled;
      Check(t.Check(why) = ctCancelled);
    finally
      t.Free;
    end;
  end;
  // claude answers in JSON, or it is not an answer
  t := TPlayedTalk.Create(CliTalkOptions(ckClaude, ['get_graph']));
  try
    NotReady('unknown command ada', psExited, 0, 'its answer is not known');
    NotReady('{"other":1}', psExited, 0, 'its answer is not known');
  finally
    t.Free;
  end;
  t := TPlayedTalk.Create(CliTalkOptions(ckCodex, ['get_graph']));
  try
    t.CheckOutput := 'Not logged in';
    t.CheckExit := 1;
    Check(t.Check(why) = ctSignedOut);
  finally
    t.Free;
  end;
end;

procedure TTestCliTalk.Reasons;
var
  t: TPlayedTalk;
  r: TCliTurn;
  why: RawUtf8;
begin
  t := TPlayedTalk.Create(CliTalkOptions(ckClaude, ['get_graph']));
  try
    t.CheckOutput := '{"loggedIn": true}';
    Check(t.Check(why) = ctReady);
    CheckEqual(why, '');
    t.CheckOutput := '{"loggedIn": false,"authMethod":"none"}';
    t.CheckExit := 1;
    Check(t.Check(why) = ctSignedOut);
    Check(PosEx('not signed in', why) > 0, why);
    t.Missing := true;
    Check(t.Check(why) = ctMissing);
    Check(PosEx('not installed', why) > 0, why);
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctMissing);
    t.Missing := false;
    // told by the turn itself
    fEvents := '';
    t.TurnExit := 1;
    t.TurnOutput := '{"type":"system","subtype":"init","session_id":"9",' +
      '"mcp_servers":[]}'#10'{"type":"assistant","error":' +
      '"authentication_failed","message":{"content":[{"type":"text",' +
      '"text":"Not logged in"}]}}'#10 +
      '{"type":"result","subtype":"success","is_error":true,' +
      '"result":"Not logged in \u00b7 Please run /login","session_id":"9"}';
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctSignedOut);
    Check(PosEx('not signed in', r.Error) > 0, r.Error);
    CheckEqual(fEvents, '');
    CheckEqual(t.Session, '', 'nothing to resume');
    // another failure is told as the program says it
    t.TurnOutput := '{"type":"result","subtype":"error_during_execution",' +
      '"is_error":true}'#10;
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctFailed);
    Check(PosEx('error_during_execution', r.Error) > 0, r.Error);
    t.TurnOutput := '';
    t.TurnErrors := 'some reason';
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctFailed);
    CheckEqual(r.Error, 'Claude Code failed: some reason');
    t.TurnState := psTimeout;
    r := t.Turn('hello', URL, 'x', OnEvent);
    Check(r.State = ctTimeout);
  finally
    t.Free;
  end;
end;

procedure TTestCliTalk.RealProcess;
var
  t: TShellTalk;
  r: TCliTurn;
  start: Int64;
begin
  t := TShellTalk.Create(CliTalkOptions(ckClaude, ['get_graph']));
  try
    // the file of the server is in its folder, and the token around it
    {$ifdef OSWINDOWS}
    t.Shell := 'type ' + CLI_TALK_FILE + ' >nul && echo {"type":"assistant",' +
      '"message":{"content":[{"type":"text","text":"%' + CLI_TALK_TOKEN +
      '%"}]}}& echo {"type":"result","subtype":"success"}';
    {$else}
    t.Shell := 'cat ' + CLI_TALK_FILE + ' >/dev/null && echo "{\"type\":' +
      '\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",' +
      '\"text\":\"$' + CLI_TALK_TOKEN + '\"}]}}"; echo ' +
      '''{"type":"result","subtype":"success"}''';
    {$endif OSWINDOWS}
    fEvents := '';
    r := t.Turn('hello', URL, 'visible', OnEvent);
    Check(r.State = ctReady, r.Error);
    CheckEqual(fEvents, 'answer <visible>'#10);
    // what it says is known at once, and it can be stopped
    fCancel := TCancelToken.Create;
    {$ifdef OSWINDOWS}
    t.Shell := 'echo {"type":"stream_event","event":{"type":' +
      '"content_block_delta","delta":{"type":"text_delta","text":"a"}}}& ' +
      'ping -n 30 127.0.0.1 >nul';
    {$else}
    t.Shell := 'echo ''{"type":"stream_event","event":{"type":' +
      '"content_block_delta","delta":{"type":"text_delta","text":"a"}}}''; ' +
      'sleep 30';
    {$endif OSWINDOWS}
    fEvents := '';
    start := GetTickCount64;
    r := t.Turn('hello', URL, 'visible', OnCancel, fCancel);
    Check(r.State = ctCancelled, r.Error);
    CheckEqual(fEvents, 'text <a>'#10);
    Check(GetTickCount64 - start < 15000, 'stopped before its end');
  finally
    t.Free;
    fCancel := nil;
  end;
end;

end.
