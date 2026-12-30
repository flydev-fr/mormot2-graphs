/// a conversation with an installed agent program, turn after turn
// - part of the mormot2-graphs project
unit harness.infra.cli.talk;

{
  *****************************************************************************

    TCliTalk starts claude (Claude Code), codex or agy (Antigravity) for each
    message of a user, with their own login, and goes on with the same session.

    The program is only given the tools of one server of the Model Context
    Protocol, on this computer: its own tools are turned off as far as it
    allows (see CliTalkCommand), its working folder is a void one, and its
    personal settings are ignored where they can be. Neither its configuration
    nor its credentials are read or written here: the server is told on its
    command line or in the void folder, and the token of the server is only in
    the environment of this one process.

    agy has no option for that: it is given a void home folder, where none of
    the servers, rules or settings of the user are, and it remains signed in
    since its login is kept by the system. Its server is told by a file of the
    void folder which has the token, for the time of the turn only, and what
    it may do is told by the settings of the session (see CliTalkAgySettings):
    its searches of the web are the one thing which could not be turned off.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  harness.dom.agent,
  harness.app.session,
  harness.infra.cli,
  harness.infra.folder,
  harness.infra.process;

const
  /// the name of the server in the program: its tools are mcp__graphs__*
  CLI_TALK_SERVER = 'graphs';
  /// the file of the void folder which tells the server to claude
  CLI_TALK_FILE = 'graphs-mcp.json';
  /// the environment variable which has the token of the server
  CLI_TALK_TOKEN = 'GRAPHS_ASSISTANT_TOKEN';
  /// the file of the void folder which has the settings of a session of agy
  CLI_TALK_SETTINGS = 'graphs-settings.json';
  /// the folder and the file of the void folder which tell the server to agy
  CLI_TALK_AGY_FOLDER = '.agents';
  CLI_TALK_AGY_FILE = 'mcp_config.json';

type
  /// how a turn ended, or whether one may begin
  // - ctMissing: the program is not installed
  // - ctSignedOut: the program has no login
  TCliTalkState = (
    ctReady,
    ctMissing,
    ctSignedOut,
    ctCancelled,
    ctTimeout,
    ctFailed);

  /// what one turn gave
  TCliTurn = record
    State: TCliTalkState;
    /// why there is no whole answer, as a sentence for the user
    Error: RawUtf8;
    /// cached tokens included
    PromptTokens, CompletionTokens: Int64;
    /// as computed by the program, if HasUsd is true
    Usd: double;
    HasUsd: boolean;
  end;

  /// reads what a program says while it works
  // - each line of its output is one JSON object
  TCliTalkReader = class
  protected
    fKind: TCliKind;
    fOnEvent: TOnAgentEvent;
    fPending: RawUtf8;
    fTools: array of record
      Id, Name: RawUtf8;
    end;
    fTurn: TCliTurn;
    fSession, fServer: RawUtf8;
    fSpoke, fEnded: boolean;
    fStep: Int64;
    fStepText: RawUtf8;
    procedure Notify(aKind: TAgentEventKind; const aText: RawUtf8;
      const aTool: RawUtf8 = ''; const aId: RawUtf8 = '';
      aFailed: boolean = false);
    procedure CallStarts(const aId, aTool, aArgs: RawUtf8);
    procedure CallEnds(const aId, aText: RawUtf8; aFailed: boolean);
    procedure ReadClaude(var aLine: TDocVariantData);
    procedure ReadCodex(var aLine: TDocVariantData);
    procedure ReadCodexItem(aItem: PDocVariantData; aCompleted: boolean);
    procedure ReadAgy(var aLine: TDocVariantData);
    procedure ReadAgyStep(aStep: PDocVariantData);
  public
    constructor Create(aKind: TCliKind; const aOnEvent: TOnAgentEvent);
    /// some more output, cut anywhere
    procedure OnText(const aText: RawByteString);
    /// one line of the output - what is no JSON object is ignored
    procedure OnLine(const aLine: RawUtf8);
    /// what is known of this turn: Error is as the program says it
    property Turn: TCliTurn
      read fTurn;
    /// the session, to be continued by the next turn
    property Session: RawUtf8
      read fSession;
    /// the state of the server of tools as claude says it, e.g. 'connected'
    property Server: RawUtf8
      read fServer;
    /// true once the model said or did something
    property Spoke: boolean
      read fSpoke;
    /// true once the program said that the turn is over
    property Ended: boolean
      read fEnded;
  end;

  /// how to start the program of a conversation
  TCliTalkOptions = record
    /// which program
    Kind: TCliKind;
    /// '' for the default model of the program
    Model: RawUtf8;
    /// optional configuration folder, i.e. which account is used
    // - agy has none
    ConfigDir: TFileName;
    /// the tools of the server which may be called
    Tools: TRawUtf8DynArray;
    /// maximum duration of one turn
    TimeoutMs: cardinal;
  end;

  /// a conversation with an installed program
  // - one turn at a time, from any thread
  TCliTalk = class
  protected
    fOptions: TCliTalkOptions;
    fFolder: TFileName;
    fSession: RawUtf8;
    fFeatures: TRawUtf8DynArray;
    fKnowsAlone: boolean;
    /// overriden by the tests, which play a program
    function Run(const aCommand: RawUtf8; const aInput: RawByteString;
      const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
      const aCancel: ICancelToken;
      const aOnText: TOnProcessText): TProcessResult; virtual;
    function Installed: boolean; virtual;
    procedure Explain(var aTurn: TCliTurn; const aErrors: RawUtf8;
      aChecking: boolean = false);
    /// execute a question which is not a turn
    // - returns false, and sets aTurn, if it was cancelled or did not end by
    // itself: what it wrote until then is no answer
    function Asked(const aCommand, aWhat: RawUtf8;
      const aVariables: TRawUtf8DynArray; const aCancel: ICancelToken;
      var aTurn: TCliTurn; out aResult: TProcessResult): boolean;
    /// read whether the program has a login, or set why in aTurn
    // - what it answered is never repeated: it may name the account
    procedure AskSignedIn(const aVariables: TRawUtf8DynArray;
      const aCancel: ICancelToken; var aTurn: TCliTurn);
    /// know the features of codex to turn off, or set why in aTurn
    procedure AskFeatures(const aVariables: TRawUtf8DynArray;
      const aCancel: ICancelToken; var aTurn: TCliTurn);
  public
    /// raise ECliProposer on unsupported or unsafe options
    constructor Create(const aOptions: TCliTalkOptions); reintroduce;
    /// also deletes the void folder
    destructor Destroy; override;
    /// ask the program whether it can work, which calls no model
    // - returns ctReady, or another state with aWhy for the user
    function Check(out aWhy: RawUtf8;
      const aCancel: ICancelToken = nil): TCliTalkState;
    /// send a message, and wait for the end of the answer
    // - aOnEvent is called from a background thread, with aeText, aeAnswer,
    // aeToolCall and aeToolResult
    // - aUrl is the server of the tools, and aToken what it asks for
    // - never raises: see the State of the result
    function Turn(const aMessage, aUrl: RawUtf8; const aToken: SpiUtf8;
      const aOnEvent: TOnAgentEvent;
      const aCancel: ICancelToken = nil): TCliTurn;
    /// the session which the next turn continues - '' for a new one
    property Session: RawUtf8
      read fSession;
  end;

  /// says whether each program can be used here, as TOnAgentProgramState
  // - what a program answers is kept for some minutes: asking it takes time
  TCliProgramStates = class
  protected
    fSafe: TOSLightLock;
    fStates: array[TCliKind] of RawUtf8;
    fAsked: array[TCliKind] of Int64;
    /// overriden by the tests
    function Ask(aKind: TCliKind): RawUtf8; virtual;
  public
    constructor Create;
    destructor Destroy; override;
    /// 'ready', 'not installed', 'not signed in', or another reason
    // - 'unknown program' for another name than claude, codex or agy
    function State(const aProgram: RawUtf8): RawUtf8;
  end;

const
  /// how long TCliProgramStates keeps an answer
  PROGRAM_STATE_SECONDS = 300;
  /// what codex could do by itself, turned off if this version has it
  // - its read-only sandbox remains for what is not listed there
  CODEX_FEATURES_OFF: array[0..24] of RawUtf8 = (
    'shell_tool', 'unified_exec', 'apps', 'plugins', 'remote_plugin',
    'browser_use', 'browser_use_external', 'browser_use_full_cdp_access',
    'in_app_browser', 'in_app_local_automation', 'computer_use',
    'image_generation', 'view_image', 'hooks', 'goals', 'memories',
    'multi_agent', 'multi_agent_v2', 'skill_mcp_dependency_install',
    'tool_suggest', 'sleep_tool', 'workspace_dependencies', 'shell_snapshot',
    // the server is for this process only, not for one which stays
    'mcp_connection_sharing', 'daemon_auto_start');

/// default options: 15 minutes for a turn
function CliTalkOptions(aKind: TCliKind;
  const aTools: TRawUtf8DynArray): TCliTalkOptions;

/// how a user calls this program, e.g. 'Claude Code'
function CliTalkName(aKind: TCliKind): RawUtf8;

/// the command line of a turn, to be executed by the system shell
// - aSession is '' for the first one, and aFeatures what CodexFeatures gave
// - aKnowsAlone if this version of codex has --no-subagents
// - the token is not there: only the name of its variable
// - raise ECliProposer on unsupported or unsafe options
function CliTalkCommand(const aOptions: TCliTalkOptions; const aSession,
  aUrl: RawUtf8; const aFeatures: TRawUtf8DynArray;
  aKnowsAlone: boolean = false): RawUtf8;

/// the content of CLI_TALK_FILE, which has the name of the variable of the
// token but never the token
function CliTalkServerFile(const aUrl: RawUtf8): RawUtf8;

/// the content of CLI_TALK_AGY_FILE: the server, its token and its tools
// - agy replaces no variable there, so this file is deleted after the turn
function CliTalkAgyServerFile(const aUrl: RawUtf8; const aToken: SpiUtf8;
  const aTools: TRawUtf8DynArray): RawUtf8;

/// the content of CLI_TALK_SETTINGS: only the tools of the server are allowed
// - reading or writing a file, a command and a page are refused
function CliTalkAgySettings: RawUtf8;

/// the CODEX_FEATURES_OFF which are in the output of 'codex features list'
// - this program refuses to start with one it does not know
function CodexFeatures(const aOutput: RawUtf8): TRawUtf8DynArray;


implementation

const
  TALK_NAME: array[TCliKind] of RawUtf8 = (
    'Claude Code', 'Codex', 'Antigravity');
  TALK_PROGRAM: array[TCliKind] of RawUtf8 = ('claude', 'codex', 'agy');
  TALK_CHECK: array[TCliKind] of RawUtf8 = (
    'claude auth status', 'codex login status', 'agy login --status');
  TALK_LOGIN: array[TCliKind] of RawUtf8 = (
    'run "claude" in a terminal, then /login',
    'run "codex login" in a terminal',
    'run "agy login" in a terminal');
  /// told to agy with the first message: it keeps what the tools take in
  // files, which it may not read
  AGY_NOTE: RawUtf8 = '(No file can be read here, the notes on the tools ' +
    'included: do not try. Call a tool of the server directly; when an ' +
    'argument is wrong, its error says what is expected.)'#10#10;
  CHECK_MS = 30000;
  /// the longest reason which is shown
  REASON_MAX = 400;

function CliTalkOptions(aKind: TCliKind;
  const aTools: TRawUtf8DynArray): TCliTalkOptions;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Kind := aKind;
  result.Tools := aTools;
  result.TimeoutMs := 15 * 60 * 1000;
end;

function CliTalkName(aKind: TCliKind): RawUtf8;
begin
  result := TALK_NAME[aKind];
end;

/// what is a part of a shell command has no other character
procedure CheckWord(const aWhat, aWord: RawUtf8; const aOthers: TSynAnsicharSet);
var
  i: PtrInt;
begin
  for i := 1 to length(aWord) do
    if not (aWord[i] in (['A'..'Z', 'a'..'z', '0'..'9', '_', '-'] + aOthers)) then
      ECliProposer.RaiseUtf8('Invalid % [%]', [aWhat, aWord]);
  if (aWord = '') or
     (aWord[1] = '-') then
    ECliProposer.RaiseUtf8('Invalid % [%]', [aWhat, aWord]);
end;

function CliTalkCommand(const aOptions: TCliTalkOptions; const aSession,
  aUrl: RawUtf8; const aFeatures: TRawUtf8DynArray;
  aKnowsAlone: boolean): RawUtf8;
var
  i: PtrInt;
begin
  if aOptions.Tools = nil then
    ECliProposer.RaiseU('Say which tools of the server may be called');
  for i := 0 to high(aOptions.Tools) do
    CheckWord('tool name', aOptions.Tools[i], []);
  if aOptions.Model <> '' then
    CheckWord('model name', aOptions.Model, ['.', ':', '/']);
  if aSession <> '' then
    CheckWord('session', aSession, []);
  CheckWord('address', aUrl, ['.', ':', '/']);
  for i := 0 to high(aFeatures) do
    CheckWord('feature', aFeatures[i], []);
  if aOptions.Kind = ckAgy then
  begin
    // --no-server: no process which stays; the message is its input
    result := 'agy --no-server --disable-slash-commands --settings ' +
      CLI_TALK_SETTINGS + ' --input-format stream-json ' +
      '--output-format stream-json';
    if aSession <> '' then
      Append(result, ' --conversation ', aSession);
  end
  else if aOptions.Kind = ckClaude then
  begin
    // --tools "": none of its own; --restricted: no personal settings
    result := 'claude -p --output-format stream-json --verbose ' +
      '--include-partial-messages --restricted --tools "" ' +
      '--disable-slash-commands --no-chrome --strict-mcp-config ' +
      '--mcp-config ' + CLI_TALK_FILE + ' --permission-mode dontAsk ' +
      '--permission-prompts none --allowedTools ';
    for i := 0 to high(aOptions.Tools) do
    begin
      if i > 0 then
        Append(result, ',');
      Append(result, ['mcp__', CLI_TALK_SERVER, '__', aOptions.Tools[i]]);
    end;
    if aSession <> '' then
      Append(result, ' --resume ', aSession);
  end
  else
  begin
    result := 'codex exec ';
    if aSession <> '' then
      Append(result, ['resume ', aSession, ' '])
    else if aKnowsAlone then
      // refused with resume: the session remembers it
      Append(result, '--no-subagents ');
    // resume has no option for the sandbox: it is told with -c in both
    Append(result, '--json --ignore-user-config --ignore-rules ' +
      '--skip-git-repo-check -c sandbox_mode=read-only ' +
      '-c approval_policy=never -c web_search=disabled ' +
      '-c skills.include_instructions=false');
    for i := 0 to high(aFeatures) do
      Append(result, ' --disable ', aFeatures[i]);
    // what asks a user would be refused, since nobody is there: only the
    // tools of this server are allowed beforehand
    Append(result, [' -c mcp_servers.', CLI_TALK_SERVER, '.url=', aUrl,
      ' -c mcp_servers.', CLI_TALK_SERVER, '.bearer_token_env_var=',
        CLI_TALK_TOKEN,
      ' -c mcp_servers.', CLI_TALK_SERVER, '.required=true',
      ' -c mcp_servers.', CLI_TALK_SERVER,
        '.default_tools_approval_mode=approve',
      // the other tools of the server do not exist for it - quoted for cmd
      // as for sh, with literal strings of TOML inside
      ' -c "mcp_servers.', CLI_TALK_SERVER, '.enabled_tools=[']);
    for i := 0 to high(aOptions.Tools) do
    begin
      if i > 0 then
        Append(result, ',');
      Append(result, ['''', aOptions.Tools[i], '''']);
    end;
    Append(result, ']"');
  end;
  if aOptions.Model <> '' then
    Append(result, ' --model ', aOptions.Model);
  case aOptions.Kind of
    ckCodex:
      Append(result, ' -');
    ckAgy:
      Append(result, ' --print ""');
  end;
end;

function CliTalkAgyServerFile(const aUrl: RawUtf8; const aToken: SpiUtf8;
  const aTools: TRawUtf8DynArray): RawUtf8;
var
  tools: variant;
  i: PtrInt;
begin
  tools := _Arr([]);
  for i := 0 to high(aTools) do
    _Safe(tools)^.AddItem(aTools[i]);
  result := JsonEncode(['mcpServers', '{', CLI_TALK_SERVER, '{',
    'serverUrl', aUrl, 'headers', '{',
    'Authorization', Join(['Bearer ', aToken]), '}',
    'enabledTools', tools, '}', '}']);
end;

function CliTalkAgySettings: RawUtf8;
begin
  // a denial wins over what is allowed, and a file may be read from anywhere
  // if it is not denied
  result := JsonEncode(['permissions', '{',
    'allow', '[', 'mcp(' + CLI_TALK_SERVER + '/*)', ']',
    'deny', '[', 'read_file(*)', 'write_file(*)', 'command(*)',
      'execute_url(*)', 'read_url(*)', ']', '}']);
end;

function CliTalkServerFile(const aUrl: RawUtf8): RawUtf8;
begin
  // claude replaces ${..} by the variable of its environment
  result := JsonEncode(['mcpServers', '{', CLI_TALK_SERVER, '{',
    'type', 'http', 'url', aUrl, 'headers', '{',
    'Authorization', 'Bearer ${' + CLI_TALK_TOKEN + '}', '}', '}', '}']);
end;

function CodexFeatures(const aOutput: RawUtf8): TRawUtf8DynArray;
var
  lines: TRawUtf8DynArray;
  name: RawUtf8;
  i: PtrInt;
begin
  result := nil;
  lines := CsvToRawUtf8DynArray(aOutput, #10);
  for i := 0 to high(lines) do
  begin
    name := TrimU(Split(lines[i], ' '));
    if (PosEx(' removed ', lines[i]) = 0) and
       (FindRawUtf8(CODEX_FEATURES_OFF, name) >= 0) then
      AddRawUtf8(result, name);
  end;
end;


{ TCliTalkReader }

constructor TCliTalkReader.Create(aKind: TCliKind;
  const aOnEvent: TOnAgentEvent);
begin
  inherited Create;
  fKind := aKind;
  fOnEvent := aOnEvent;
end;

procedure TCliTalkReader.Notify(aKind: TAgentEventKind; const aText, aTool,
  aId: RawUtf8; aFailed: boolean);
var
  e: TAgentEvent;
begin
  fSpoke := true;
  if not Assigned(fOnEvent) then
    exit;
  e.Kind := aKind;
  e.Agent := TALK_PROGRAM[fKind];
  e.Tool := aTool;
  e.Text := aText;
  e.Id := aId;
  e.Failed := aFailed;
  fOnEvent(e);
end;

procedure TCliTalkReader.CallStarts(const aId, aTool, aArgs: RawUtf8);
const
  PREFIX: RawUtf8 = 'mcp__' + CLI_TALK_SERVER + '__';
var
  i, n: PtrInt;
  name: RawUtf8;
begin
  for i := 0 to high(fTools) do
    if fTools[i].Id = aId then
      exit; // already told
  name := aTool;
  if StartWithExact(name, PREFIX) then
    delete(name, 1, length(PREFIX));
  n := length(fTools);
  SetLength(fTools, n + 1);
  fTools[n].Id := aId;
  fTools[n].Name := name;
  Notify(aeToolCall, aArgs, name, aId);
end;

procedure TCliTalkReader.CallEnds(const aId, aText: RawUtf8; aFailed: boolean);
var
  i: PtrInt;
begin
  for i := 0 to high(fTools) do
    if fTools[i].Id = aId then
    begin
      Notify(aeToolResult, aText, fTools[i].Name, aId, aFailed);
      exit;
    end;
end;

procedure TCliTalkReader.OnText(const aText: RawByteString);
var
  i, start: PtrInt;
begin
  Append(fPending, aText);
  start := 1;
  repeat
    i := PosEx(#10, fPending, start);
    if i = 0 then
      break;
    OnLine(copy(fPending, start, i - start));
    start := i + 1;
  until false;
  if start > 1 then
    delete(fPending, 1, start - 1);
end;

procedure TCliTalkReader.OnLine(const aLine: RawUtf8);
var
  line: TDocVariantData;
begin
  if (aLine = '') or
     (aLine[1] <> '{') then
    exit;
  {%H-}line.Init; // a local variable is not initialized by Delphi
  if not line.InitJson(TrimU(aLine), JSON_FAST_FLOAT) then
    exit;
  case fKind of
    ckClaude:
      ReadClaude(line);
    ckCodex:
      ReadCodex(line);
    ckAgy:
      ReadAgy(line);
  end;
end;

/// the text of what a tool gave: a string, or blocks of text
function ContentText(aDoc: PDocVariantData; const aName: RawUtf8): RawUtf8;
var
  blocks, block: PDocVariantData;
  i: PtrInt;
begin
  blocks := aDoc^.A[aName];
  if blocks^.Count = 0 then
  begin
    result := aDoc^.U[aName];
    exit;
  end;
  result := '';
  for i := 0 to blocks^.Count - 1 do
  begin
    block := _Safe(blocks^.Values[i]);
    if block^.U['text'] = '' then
      continue;
    if result <> '' then
      Append(result, #10);
    Append(result, block^.U['text']);
  end;
end;

procedure TCliTalkReader.ReadClaude(var aLine: TDocVariantData);
var
  kind: RawUtf8;
  list, item, usage: PDocVariantData;
  i: PtrInt;
begin
  kind := aLine.U['type'];
  if aLine.U['parent_tool_use_id'] <> '' then
    exit; // not of this conversation
  if aLine.U['session_id'] <> '' then
    fSession := aLine.U['session_id'];
  if kind = 'system' then
  begin
    list := aLine.A['mcp_servers'];
    for i := 0 to list^.Count - 1 do
    begin
      item := _Safe(list^.Values[i]);
      if item^.U['name'] = CLI_TALK_SERVER then
        fServer := item^.U['status'];
    end;
  end
  else if kind = 'stream_event' then
  begin
    item := aLine.O['event'];
    if (item^.U['type'] = 'content_block_delta') and
       (item^.O['delta']^.U['type'] = 'text_delta') then
      Notify(aeText, item^.O['delta']^.U['text']);
  end
  else if kind = 'assistant' then
  begin
    if aLine.U['error'] <> '' then
      exit; // its text is the reason, which the result has too
    list := aLine.O['message']^.A['content'];
    for i := 0 to list^.Count - 1 do
    begin
      item := _Safe(list^.Values[i]);
      if item^.U['type'] = 'text' then
        Notify(aeAnswer, item^.U['text'])
      else if item^.U['type'] = 'tool_use' then
        CallStarts(item^.U['id'], item^.U['name'],
          VariantSaveJson(item^.GetValueOrNull('input')));
    end;
  end
  else if kind = 'user' then
  begin
    list := aLine.O['message']^.A['content'];
    for i := 0 to list^.Count - 1 do
    begin
      item := _Safe(list^.Values[i]);
      if item^.U['type'] = 'tool_result' then
        CallEnds(item^.U['tool_use_id'], ContentText(item, 'content'),
          item^.B['is_error']);
    end;
  end
  else if kind = 'result' then
  begin
    fEnded := true;
    usage := aLine.O['usage'];
    fTurn.PromptTokens := usage^.I['input_tokens'] +
      usage^.I['cache_creation_input_tokens'] +
      usage^.I['cache_read_input_tokens'];
    fTurn.CompletionTokens := usage^.I['output_tokens'];
    fTurn.HasUsd := aLine.GetAsDouble('total_cost_usd', fTurn.Usd);
    if aLine.B['is_error'] or
       (aLine.U['subtype'] <> 'success') then
    begin
      fTurn.Error := aLine.U['result'];
      if fTurn.Error = '' then
        fTurn.Error := aLine.U['subtype'];
    end;
  end;
end;

procedure TCliTalkReader.ReadCodexItem(aItem: PDocVariantData;
  aCompleted: boolean);
var
  kind, id, name, text: RawUtf8;
  failed: boolean;
begin
  kind := aItem^.U['type'];
  id := aItem^.U['id'];
  if kind = 'agent_message' then
  begin
    if aCompleted then
      Notify(aeAnswer, aItem^.U['text']);
  end
  else if kind = 'mcp_tool_call' then
  begin
    name := aItem^.U['tool'];
    if aItem^.U['server'] <> CLI_TALK_SERVER then
      name := Join([aItem^.U['server'], '.', name]);
    CallStarts(id, name, VariantSaveJson(aItem^.GetValueOrNull('arguments')));
    if not aCompleted then
      exit;
    failed := aItem^.U['status'] = 'failed';
    text := aItem^.O['error']^.U['message'];
    if text = '' then
    begin
      text := ContentText(aItem^.O['result'], 'content');
      failed := failed or
                aItem^.O['result']^.B['isError'] or
                aItem^.O['result']^.B['is_error'];
    end;
    CallEnds(id, text, failed);
  end
  else if (kind <> 'reasoning') and
          (kind <> 'todo_list') and
          (kind <> 'error') and
          (kind <> '') then
  begin
    // a tool of its own which could not be turned off: the user sees it
    // - codex.exec is a script which calls the tools of the server: these
    // calls are told too, each as its own item
    name := kind;
    if kind = 'tool_call' then
      name := Join(['codex.', aItem^.U['tool']]);
    CallStarts(id, name, VariantSaveJson(variant(aItem^)));
    if aCompleted then
      CallEnds(id, aItem^.U['aggregated_output'],
        aItem^.U['status'] = 'failed');
  end;
end;

procedure TCliTalkReader.ReadCodex(var aLine: TDocVariantData);
var
  kind: RawUtf8;
  usage: PDocVariantData;
begin
  kind := aLine.U['type'];
  if kind = 'thread.started' then
    fSession := aLine.U['thread_id']
  else if kind = 'item.started' then
    ReadCodexItem(aLine.O['item'], {completed=}false)
  else if kind = 'item.completed' then
    ReadCodexItem(aLine.O['item'], {completed=}true)
  else if kind = 'turn.completed' then
  begin
    fEnded := true;
    fTurn.Error := ''; // it went on after what it told
    usage := aLine.O['usage'];
    fTurn.PromptTokens := usage^.I['input_tokens'];
    fTurn.CompletionTokens := usage^.I['output_tokens'];
  end
  else if kind = 'turn.failed' then
  begin
    fEnded := true;
    fTurn.Error := aLine.O['error']^.U['message'];
  end
  else if kind = 'error' then
    // maybe followed by another attempt
    fTurn.Error := aLine.U['message'];
end;

procedure TCliTalkReader.ReadAgyStep(aStep: PDocVariantData);
var
  kind, state, id, name, text: RawUtf8;
  info, params: PDocVariantData;
  index: Int64;
begin
  kind := aStep^.U['step_type'];
  state := aStep^.U['state'];
  index := aStep^.I['step_index'];
  if kind = 'agent_response' then
  begin
    if index <> fStep then
    begin
      fStep := index;
      fStepText := '';
    end;
    text := aStep^.U['text_delta'];
    if text <> '' then
    begin
      Append(fStepText, text);
      Notify(aeText, text);
    end;
    if state = 'DONE' then
    begin
      if TrimU(fStepText) <> '' then
        Notify(aeAnswer, fStepText);
      fStepText := '';
    end;
  end
  else if kind = 'tool' then
  begin
    info := aStep^.O['tool_info'];
    params := info^.O['parameters'];
    name := aStep^.U['tool_name'];
    // it first looks for what it wrote of the tools of the server, in vain
    if (name = 'read_file') and
       (PosEx('antigravity-cli', params^.U['Path']) > 0) then
      exit;
    Int64ToUtf8(index, id);
    if name = 'call_mcp_tool' then
    begin
      name := params^.U['ToolName'];
      if params^.U['ServerName'] <> CLI_TALK_SERVER then
        name := Join([params^.U['ServerName'], '.', name]);
      CallStarts(id, name, VariantSaveJson(params^.GetValueOrNull('Arguments')));
    end
    else
      // a tool of its own: the user sees it, refused or not
      CallStarts(id, Join(['agy.', name]), VariantSaveJson(variant(params^)));
    if state = 'DONE' then
      CallEnds(id, info^.U['output'], false)
    else if state = 'ERROR' then
      CallEnds(id, info^.O['error']^.U['message'], true);
  end;
end;

procedure TCliTalkReader.ReadAgy(var aLine: TDocVariantData);
var
  kind: RawUtf8;
  item, usage: PDocVariantData;
begin
  kind := aLine.U['event'];
  if kind = 'init' then
    fSession := aLine.U['conversation_id']
  else if kind = 'step_update' then
    ReadAgyStep(aLine.O['step_update'])
  else if kind = 'result' then
  begin
    fEnded := true;
    item := aLine.O['result'];
    if item^.U['conversation_id'] <> '' then
      fSession := item^.U['conversation_id'];
    usage := item^.O['usage'];
    fTurn.PromptTokens := usage^.I['input_tokens'] +
      usage^.I['cache_read_tokens'];
    fTurn.CompletionTokens := usage^.I['output_tokens'] +
      usage^.I['thinking_tokens'];
    if item^.U['status'] <> 'SUCCESS' then
    begin
      fTurn.Error := item^.U['error'];
      if fTurn.Error = '' then
        fTurn.Error := item^.U['status'];
    end;
  end;
end;


{ TCliProgramStates }

constructor TCliProgramStates.Create;
begin
  inherited Create;
  fSafe.Init;
end;

destructor TCliProgramStates.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

function TCliProgramStates.Ask(aKind: TCliKind): RawUtf8;
var
  talk: TCliTalk;
  why: RawUtf8;
begin
  talk := TCliTalk.Create(CliTalkOptions(aKind, ['x']));
  try
    case talk.Check(why) of
      ctReady:
        result := 'ready';
      ctMissing:
        result := 'not installed';
      ctSignedOut:
        result := 'not signed in';
    else
      result := why;
    end;
  finally
    talk.Free;
  end;
end;

function TCliProgramStates.State(const aProgram: RawUtf8): RawUtf8;
var
  kind, k: TCliKind;
  known: boolean;
  now: Int64;
begin
  result := 'unknown program';
  known := false;
  kind := ckClaude;
  for k := low(TCliKind) to high(TCliKind) do
    if TALK_PROGRAM[k] = aProgram then
    begin
      kind := k;
      known := true;
    end;
  if not known then
    exit;
  now := GetTickCount64;
  fSafe.Lock;
  try
    result := fStates[kind];
    if (result <> '') and
       (now - fAsked[kind] < PROGRAM_STATE_SECONDS * 1000) then
      exit;
  finally
    fSafe.UnLock;
  end;
  // asked outside of the lock: a program may take seconds to answer
  result := Ask(kind);
  fSafe.Lock;
  try
    fStates[kind] := result;
    fAsked[kind] := now;
  finally
    fSafe.UnLock;
  end;
end;


{ TCliTalk }

constructor TCliTalk.Create(const aOptions: TCliTalkOptions);
var
  o: TCliOptions;
begin
  inherited Create;
  fOptions := aOptions;
  // refused now, and not when the user sends a message
  CliTalkCommand(aOptions, '', 'http://127.0.0.1:1/mcp', nil);
  o := CliOptions(aOptions.Kind);
  o.ConfigDir := aOptions.ConfigDir;
  CliVariable(o);
end;

destructor TCliTalk.Destroy;
begin
  if fFolder <> '' then
    DeleteFolder(fFolder);
  inherited Destroy;
end;

function TCliTalk.Installed: boolean;
var
  folders: TRawUtf8DynArray;
  name: TFileName;
  i: PtrInt;
  {$ifdef OSWINDOWS}
  j: PtrInt;
  exts: TRawUtf8DynArray;
  {$endif OSWINDOWS}
begin
  result := true;
  {$ifdef OSWINDOWS}
  exts := CsvToRawUtf8DynArray(
    StringToUtf8(GetEnvironmentVariable('PATHEXT')), ';');
  {$endif OSWINDOWS}
  folders := CsvToRawUtf8DynArray(
    StringToUtf8(GetEnvironmentVariable('PATH')), PathSep);
  for i := 0 to high(folders) do
  begin
    if folders[i] = '' then
      continue;
    name := IncludeTrailingPathDelimiter(Utf8ToString(folders[i])) +
      Utf8ToString(TALK_PROGRAM[fOptions.Kind]);
    {$ifdef OSWINDOWS}
    for j := 0 to high(exts) do
      if (exts[j] <> '') and
         FileExists(name + Utf8ToString(exts[j])) then
        exit;
    {$else}
    if FileExists(name) then
      exit;
    {$endif OSWINDOWS}
  end;
  result := false;
end;

function TCliTalk.Run(const aCommand: RawUtf8; const aInput: RawByteString;
  const aVariables: TRawUtf8DynArray; aTimeoutMs: cardinal;
  const aCancel: ICancelToken; const aOnText: TOnProcessText): TProcessResult;
var
  runner: TProcessRunner;
begin
  runner := TProcessRunner.Create;
  try
    // it has its own login - which agy keeps without its home folder
    runner.UserProfile := fOptions.Kind <> ckAgy;
    runner.SplitErrors := true;
    runner.MaxOutput := 16 shl 20;
    runner.Variables := aVariables;
    result := runner.RunIn(aCommand, fFolder, aTimeoutMs, aCancel, aInput,
      aOnText);
  finally
    runner.Free;
  end;
end;

function SaysSignedOut(const aText: RawUtf8): boolean;
var
  low: RawUtf8;
begin
  low := LowerCaseU(aText);
  result := (PosEx('not logged in', low) > 0) or
            (PosEx('please run /login', low) > 0) or
            (PosEx('codex login', low) > 0) or
            (PosEx('401 unauthorized', low) > 0) or
            (PosEx('authentication_error', low) > 0) or
            (PosEx('oauth token has expired', low) > 0) or
            (PosEx('invalid api key', low) > 0);
end;

procedure TCliTalk.Explain(var aTurn: TCliTurn; const aErrors: RawUtf8;
  aChecking: boolean);
var
  name: RawUtf8;
begin
  name := CliTalkName(fOptions.Kind);
  if aTurn.State = ctFailed then
    if SaysSignedOut(aTurn.Error) or
       SaysSignedOut(aErrors) then
      aTurn.State := ctSignedOut;
  case aTurn.State of
    ctReady:
      aTurn.Error := '';
    ctMissing:
      FormatUtf8('% is not installed on this computer, or its folder is not ' +
        'in the PATH', [name], aTurn.Error);
    ctSignedOut:
      FormatUtf8('% is not signed in: %', [name, TALK_LOGIN[fOptions.Kind]],
        aTurn.Error);
    ctCancelled:
      aTurn.Error := 'Stopped';
    ctTimeout:
      FormatUtf8('% did not end within % minutes, and was stopped',
        [name, fOptions.TimeoutMs div 60000], aTurn.Error);
    ctFailed:
      begin
        if aTurn.Error = '' then
          aTurn.Error := TrimU(aErrors);
        if aTurn.Error = '' then
          aTurn.Error := 'it gave no reason';
        Utf8TruncateToLength(aTurn.Error, REASON_MAX);
        if aChecking then
          aTurn.Error := FormatUtf8('% can not be used: %', [name, aTurn.Error])
        else
          aTurn.Error := FormatUtf8('% failed: %', [name, aTurn.Error]);
      end;
  end;
end;

function IsCancelled(const aCancel: ICancelToken): boolean;
begin
  result := (aCancel <> nil) and
            aCancel.Cancelled;
end;

function TCliTalk.Asked(const aCommand, aWhat: RawUtf8;
  const aVariables: TRawUtf8DynArray; const aCancel: ICancelToken;
  var aTurn: TCliTurn; out aResult: TProcessResult): boolean;
begin
  result := false;
  if not IsCancelled(aCancel) then
    aResult := Run(aCommand, '', aVariables, CHECK_MS, aCancel, nil);
  if IsCancelled(aCancel) or
     (aResult.State = psCancelled) then
  begin
    aTurn.State := ctCancelled;
    exit;
  end;
  result := aResult.State = psExited;
  if result then
    exit;
  aTurn.State := ctFailed;
  if aResult.State = psTimeout then
    FormatUtf8('% could not be checked: no answer within % seconds',
      [aWhat, CHECK_MS div 1000], aTurn.Error)
  else
    FormatUtf8('% could not be checked: it did not start', [aWhat],
      aTurn.Error);
end;

procedure TCliTalk.AskSignedIn(const aVariables: TRawUtf8DynArray;
  const aCancel: ICancelToken; var aTurn: TCliTurn);
const
  WHAT = 'its sign-in';
var
  r: TProcessResult;
  said: TDocVariantData;
  known: boolean;
begin
  if not Asked(TALK_CHECK[fOptions.Kind], WHAT, aVariables, aCancel, aTurn, r) then
    exit;
  if fOptions.Kind = ckAgy then
  begin
    // it only tells it by how it ends
    known := true;
    if r.ExitCode = 1 then
      aTurn.State := ctSignedOut;
  end
  else if fOptions.Kind = ckClaude then
  begin
    // it ends with 1 when it says that there is no login
    {%H-}said.Init;
    known := said.InitJson(r.Output, JSON_FAST) and
             (said.GetValueIndex('loggedIn') >= 0);
    if known and
       not said.B['loggedIn'] then
      aTurn.State := ctSignedOut;
  end
  else
  begin
    known := true;
    if SaysSignedOut(r.Output) or
       SaysSignedOut(r.Errors) then
      aTurn.State := ctSignedOut;
  end;
  if (aTurn.State = ctSignedOut) or
     (known and
      (r.ExitCode = 0)) then
    exit;
  aTurn.State := ctFailed;
  if r.ExitCode <> 0 then
    FormatUtf8('% could not be checked: exit code %', [WHAT, r.ExitCode],
      aTurn.Error)
  else
    FormatUtf8('% could not be checked: its answer is not known', [WHAT],
      aTurn.Error);
end;

procedure TCliTalk.AskFeatures(const aVariables: TRawUtf8DynArray;
  const aCancel: ICancelToken; var aTurn: TCliTurn);
const
  WHAT = 'what it can do by itself';
var
  r: TProcessResult;
  features: TRawUtf8DynArray;
begin
  if not Asked('codex features list', WHAT, aVariables, aCancel, aTurn, r) then
    exit;
  if r.ExitCode = 0 then
    features := CodexFeatures(r.Output);
  if features = nil then
  begin
    // it could then run commands: it is not started
    aTurn.State := ctFailed;
    aTurn.Error := 'its own tools could not be turned off';
    if r.ExitCode <> 0 then
      Append(aTurn.Error, [' (exit code ', r.ExitCode, ')']);
    exit;
  end;
  if not Asked('codex exec --help', WHAT, aVariables, aCancel, aTurn, r) then
    exit;
  fKnowsAlone := PosEx('--no-subagents', r.Output) > 0;
  fFeatures := features; // only once all is known: Turn needs them to start
end;

function TCliTalk.Check(out aWhy: RawUtf8;
  const aCancel: ICancelToken): TCliTalkState;
var
  o: TCliOptions;
  vars: TRawUtf8DynArray;
  turn: TCliTurn;
begin
  aWhy := '';
  fFeatures := nil;
  Finalize(turn);
  FillCharFast(turn, SizeOf(turn), 0);
  try
    if not Installed then
      turn.State := ctMissing
    else
    begin
      if fFolder = '' then
        fFolder := NewTemporaryFolder;
      o := CliOptions(fOptions.Kind);
      o.ConfigDir := fOptions.ConfigDir;
      vars := nil;
      if o.ConfigDir <> '' then
        AddRawUtf8(vars, CliVariable(o));
      AskSignedIn(vars, aCancel, turn);
      if (turn.State = ctReady) and
         (fOptions.Kind = ckCodex) then
        AskFeatures(vars, aCancel, turn);
    end;
  except
    on E: Exception do
    begin
      turn.State := ctFailed;
      turn.Error := StringToUtf8(E.Message);
    end;
  end;
  Explain(turn, '', {checking=}true);
  result := turn.State;
  aWhy := turn.Error;
end;

function TCliTalk.Turn(const aMessage, aUrl: RawUtf8; const aToken: SpiUtf8;
  const aOnEvent: TOnAgentEvent; const aCancel: ICancelToken): TCliTurn;
var
  reader: TCliTalkReader;
  r: TProcessResult;
  o: TCliOptions;
  vars: TRawUtf8DynArray;
  why, said: RawUtf8;
  work, secret: TFileName;
  i: PtrInt;
begin
  secret := '';
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  if (fOptions.Kind = ckCodex) and
     (fFeatures = nil) then
  begin
    result.State := Check(why, aCancel);
    if result.State <> ctReady then
    begin
      result.Error := why;
      exit;
    end;
  end;
  vars := nil;
  reader := TCliTalkReader.Create(fOptions.Kind, aOnEvent);
  try
    try
      if IsCancelled(aCancel) then
        result.State := ctCancelled
      else if not Installed then
        result.State := ctMissing
      else
      begin
        if fFolder = '' then
          fFolder := NewTemporaryFolder;
        work := EnsureDirectoryExists(fFolder + 'work');
        if fOptions.Kind = ckClaude then
          FileFromString(CliTalkServerFile(aUrl), work + CLI_TALK_FILE)
        else if fOptions.Kind = ckAgy then
        begin
          FileFromString(CliTalkAgySettings, work + CLI_TALK_SETTINGS);
          secret := EnsureDirectoryExists(work + CLI_TALK_AGY_FOLDER) +
            CLI_TALK_AGY_FILE;
          FileFromString(CliTalkAgyServerFile(aUrl, aToken, fOptions.Tools),
            secret);
        end;
        o := CliOptions(fOptions.Kind);
        o.ConfigDir := fOptions.ConfigDir;
        AddRawUtf8(vars, Join([CLI_TALK_TOKEN, '=', aToken]));
        if o.ConfigDir <> '' then
          AddRawUtf8(vars, CliVariable(o));
        said := aMessage;
        if (fOptions.Kind = ckAgy) and
           (fSession = '') then
          said := Join([AGY_NOTE, aMessage]);
        r := Run(CliTalkCommand(fOptions, fSession, aUrl, fFeatures,
          fKnowsAlone), CliInput(fOptions.Kind, said), vars,
          fOptions.TimeoutMs, aCancel, reader.OnText);
        reader.OnText(#10); // the last line may have no end
        result := reader.Turn;
        case r.State of
          psNotStarted:
            result.State := ctMissing;
          psTimeout:
            result.State := ctTimeout;
          psCancelled:
            result.State := ctCancelled;
        else
          if (result.Error <> '') or
             (r.ExitCode <> 0) or
             not reader.Ended then
            result.State := ctFailed;
        end;
        // a session where nothing was said may not exist
        if (reader.Session <> '') and
           (reader.Spoke or
            (result.State = ctReady)) then
          fSession := reader.Session;
      end;
    except
      on E: Exception do
      begin
        result.State := ctFailed;
        result.Error := StringToUtf8(E.Message);
      end;
    end;
    Explain(result, r.Errors);
  finally
    if secret <> '' then
      DeleteFile(secret);
    for i := 0 to high(vars) do
      FillZero(vars[i]);
    reader.Free;
  end;
end;

end.
