/// regression tests for the installed agent programs
// - outputs were captured from claude 2.1.353, codex 0.179.0 and agy 1.6.4
unit test.harness.cli;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.test,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.bench,
  harness.infra.cli,
  harness.infra.folder,
  harness.infra.process,
  harness.infra.store.orm,
  harness.serv.host;

type
  /// IProcessRunner with a fixed output, which modifies one file
  TPlayedProcess = class(TInterfacedObject, IProcessRunner)
  public
    Command, Input: RawUtf8;
    Reply: TProcessResult;
    function Run(const aCommand: RawUtf8; aTree: TFileTree;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString = ''): TProcessResult;
  end;

  TTestCli = class(TSynTestCase)
  protected
    procedure Refused(const aOptions: TCliOptions);
  published
    procedure Commands;
    procedure ConfigurationFolder;
    procedure Outputs;
    procedure Session;
    procedure RealProcess;
    procedure FromConfiguration;
  end;


implementation

const
  CLAUDE_OK: RawUtf8 =
    '{"stop_reason":"end_turn","total_cost_usd":0.00085519,"usage":{' +
    '"input_tokens":6,"cache_creation_input_tokens":2803,' +
    '"cache_read_input_tokens":16649,"output_tokens":255},"is_error":false,' +
    '"num_turns":3,"subtype":"success","result":"<notes>done</notes>",' +
    '"type":"result"}'#10;
  CLAUDE_KO: RawUtf8 =
    '{"total_cost_usd":0,"usage":{"input_tokens":0,"output_tokens":0},' +
    '"is_error":true,"subtype":"success",' +
    '"result":"Not logged in","type":"result"}';
  CODEX_OK: RawUtf8 =
    '{"type":"thread.started","thread_id":"x"}'#10 +
    'not some json'#13#10 +
    '{"type":"item.completed","item":{"id":"0","type":"agent_message",' +
    '"text":"I check"}}'#10 +
    '{"type":"item.completed","item":{"id":"1","type":"command_execution",' +
    '"aggregated_output":"zz","exit_code":0}}'#10 +
    '{"type":"item.completed","item":{"id":"2","type":"agent_message",' +
    '"text":"<notes>done</notes>"}}'#10 +
    '{"type":"turn.completed","usage":{"input_tokens":43770,' +
    '"cached_input_tokens":38638,"output_tokens":160}}'#10;
  AGY_OK: RawUtf8 =
    '{"event":"init","init":{"model":"m"}}'#10 +
    '{"event":"step_update","step_update":{"text_delta":"zz"}}'#10 +
    '{"event":"result","result":{"status":"SUCCESS",' +
    '"response":"\u003cnotes\u003edone\u003c/notes\u003e\n","usage":{' +
    '"input_tokens":25109,"output_tokens":270,"cache_read_tokens":37363}}}'#10;
  AGY_KO: RawUtf8 =
    '{"event":"result","result":{"status":"ERROR","response":"",' +
    '"error":"bad input","usage":{"input_tokens":0}}}';


{ TPlayedProcess }

function TPlayedProcess.Run(const aCommand: RawUtf8; aTree: TFileTree;
  aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString): TProcessResult;
begin
  Command := aCommand;
  Input := aInput;
  aTree.Write('context/harness/a.md', 'blue');
  result := Reply;
end;


{ TTestCli }

procedure TTestCli.Refused(const aOptions: TCliOptions);
begin
  try
    CliCommand(aOptions);
    CliVariable(aOptions);
    Check(false, 'should raise');
  except
    on E: Exception do
      Check(E.ClassType = ECliProposer);
  end;
end;

procedure TTestCli.Commands;
var
  o: TCliOptions;
  cmd: RawUtf8;
  k: TCliKind;
begin
  for k := low(k) to high(k) do
  begin
    cmd := CliCommand(CliOptions(k));
    Check(PosEx('--model', cmd) = 0);
    Check(PosEx('dangerous', cmd) = 0, 'protections are kept');
    o := CliOptions(k);
    o.Model := 'big-1.5';
    Check(PosEx(' --model big-1.5', CliCommand(o)) > 0);
    o.Model := 'x & calc';
    Refused(o);
    o.Model := '--evil';
    Refused(o);
  end;
  o := CliOptions(ckClaude);
  Check(PosEx('--restricted', CliCommand(o)) > 0);
  Check(PosEx('Bash', CliCommand(o)) = 0);
  o.AllowRun := true;
  o.MaxUsd := 0.5;
  Check(PosEx('--allowedTools Bash', CliCommand(o)) > 0);
  Check(PosEx('--max-budget-usd 0.5', CliCommand(o)) > 0);
  o := CliOptions(ckCodex);
  o.MaxUsd := 1;
  Refused(o);
  o := CliOptions(ckAgy);
  o.AllowRun := true;
  Refused(o);
  Check(CliKind('codex') = ckCodex);
  try
    CliKind('gemini');
    Check(false);
  except
    on E: Exception do
      Check(E.ClassType = ECliProposer);
  end;
  CheckEqual(CliInput(ckCodex, 'a"b'), 'a"b');
  CheckEqual(CliInput(ckAgy, 'a"b'#10),
    '{"event":"user","message":{"content":"a\"b\n"}}'#10);
end;

procedure TTestCli.ConfigurationFolder;
var
  o: TCliOptions;
  dir: TFileName;
begin
  dir := NewTemporaryFolder;
  try
    o := CliOptions(ckClaude);
    CheckEqual(CliVariable(o), '');
    o.ConfigDir := dir;
    CheckEqual(CliVariable(o), 'CLAUDE_CONFIG_DIR=' + StringToUtf8(dir));
    o.Kind := ckCodex;
    CheckEqual(CliVariable(o), 'CODEX_HOME=' + StringToUtf8(dir));
    o.Kind := ckAgy;
    Refused(o);
    o.Kind := ckClaude;
    o.ConfigDir := '~';
    Check(PosEx('~', CliVariable(o)) = 0, 'expanded');
    o.ConfigDir := dir + 'missing';
    Refused(o);
  finally
    DeleteFolder(dir);
  end;
end;

procedure TTestCli.Outputs;
var
  r: TCliReply;
begin
  Check(ParseCliOutput(ckClaude, CLAUDE_OK, r));
  CheckEqual(r.Text, '<notes>done</notes>');
  Check(r.HasUsd);
  CheckSame(r.Usd, 0.00085519);
  CheckEqual(r.PromptTokens, 19458);
  Check(not ParseCliOutput(ckClaude, CLAUDE_KO, r));
  Check(PosEx('Not logged in', r.Error) > 0);
  Check(ParseCliOutput(ckCodex, CODEX_OK, r));
  CheckEqual(r.Text, '<notes>done</notes>');
  Check(not r.HasUsd);
  CheckEqual(r.PromptTokens, 43770);
  Check(not ParseCliOutput(ckCodex, CODEX_OK +
    '{"type":"turn.failed","error":{"message":"quota"}}', r));
  Check(PosEx('quota', r.Error) > 0);
  Check(ParseCliOutput(ckAgy, AGY_OK, r));
  CheckEqual(r.Text, '<notes>done</notes>'#10);
  CheckEqual(r.PromptTokens, 62472);
  Check(not ParseCliOutput(ckAgy, AGY_KO, r));
  Check(PosEx('bad input', r.Error) > 0);
  Check(not ParseCliOutput(ckClaude, '', r));
  Check(not ParseCliOutput(ckCodex, '[1] {', r));
end;

procedure TTestCli.Session;
var
  db: THarnessDatabase;
  played: TPlayedProcess;
  prices: TModelPrices;
  p: IProposer;
  o: TCliOptions;
  tree: TFileTree;
  reply: TProposerReply;
  s: TOrmAgentSession;
  identity: RawUtf8;
  body: RawByteString;

  procedure Call;
  begin
    Finalize(reply);
    FillCharFast(reply, SizeOf(reply), 0);
    p.Call('x', 'the mission', tree, nil, reply);
  end;

begin
  db := THarnessDatabase.Create('');
  prices := TModelPrices.Create;
  tree := TFileTree.Create;
  try
    prices.Add('big', 1, 10);
    played := TPlayedProcess.Create;
    played.Reply.Output := CODEX_OK;
    o := CliOptions(ckCodex);
    o.Model := 'big';
    p := TCliProposer.Create(o, prices, db.Trees, db.Sessions, played);
    Call;
    CheckEqual(reply.Text, '<notes>done</notes>');
    Check(reply.Priced);
    CheckSame(reply.Usd, (43770 + 1600) / 1000000);
    Check(EndWithExact(played.Input, 'the mission'));
    tree.Read('context/harness/a.md', body);
    CheckEqual(body, 'blue');
    s := db.Sessions.Load(reply.Session);
    try
      CheckEqual(s.Agent, 'codex');
      Check(s.Stop = asCompleted);
      Check(s.TreeAfter <> s.TreeBefore);
    finally
      s.Free;
    end;
    // failures are reported with their cost
    played.Reply.ExitCode := 1;
    played.Reply.Errors := 'some reason';
    try
      Call;
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(PosEx('some reason', StringToUtf8(E.Message)) > 0);
    end;
    Check(reply.Usd > 0);
    played.Reply.State := psTimeout;
    played.Reply.Output := '';
    try
      Call;
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(PosEx('timeout', StringToUtf8(E.Message)) > 0);
    end;
    Check(not reply.Priced, 'unknown cost');
    played.Reply.State := psExited;
    played.Reply.ExitCode := 0;
    played.Reply.Truncated := true;
    try
      Call;
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(PosEx('too much', StringToUtf8(E.Message)) > 0);
    end;
    Check(not reply.Priced, 'truncated');
    // another account continues the same work, but not another model
    identity := p.Identity;
    o.ConfigDir := '~';
    p := TCliProposer.Create(o, prices, db.Trees, db.Sessions, played);
    CheckEqual(p.Identity, identity);
    o.Model := 'small';
    p := TCliProposer.Create(o, prices, db.Trees, db.Sessions, TPlayedProcess.Create);
    Check(p.Identity <> identity);
  finally
    p := nil;
    tree.Free;
    prices.Free;
    db.Free;
  end;
end;

procedure TTestCli.RealProcess;
var
  runner: TProcessRunner;
  ref: IProcessRunner;
  tree: TFileTree;
  r: TProcessResult;
  big: RawByteString;
begin
  runner := TProcessRunner.Create;
  ref := runner;
  runner.SplitErrors := true;
  runner.Variables := TRawUtf8DynArrayFrom(['HARNESS_TEST=visible']);
  tree := TFileTree.Create;
  try
    {$ifdef OSWINDOWS}
    r := ref.Run('echo %HARNESS_TEST%& echo oops 1>&2', tree, 10000, nil);
    {$else}
    r := ref.Run('echo $HARNESS_TEST; echo oops 1>&2', tree, 10000, nil);
    {$endif OSWINDOWS}
    CheckEqual(TrimU(r.Output), 'visible');
    CheckEqual(TrimU(r.Errors), 'oops');
    // more than any pipe buffer
    big := RawUtf8OfChar('x', 300000);
    r := ref.Run({$ifdef OSWINDOWS} 'findstr /n "^" > copy.txt' {$else}
      'cat > copy.txt' {$endif}, tree, 10000, nil, 'first'#10 + big + #10'last'#10);
    CheckEqual(r.ExitCode, 0);
    Check(tree.Read('copy.txt', big));
    Check(PosEx('first', big) > 0);
    Check(PosEx('last', big) > 0, 'input is complete, then closed');
  finally
    tree.Free;
  end;
end;

procedure TTestCli.FromConfiguration;
const
  JSON: RawUtf8 = '{"Database":"","Work":"write","Worker":{"Model":"m"},' +
    '"Provider":{"BaseUrl":"http://localhost:1/v1"},' +
    '"Tasks":[{"Name":"t","Prompt":"p"}],"Proposer":{%}%}';

  procedure Test(const aProposer, aOthers: RawUtf8; aValid: boolean);
  var
    c: THarnessConfig;
    h: THarnessHost;
    ok: boolean;
  begin
    h := nil;
    c := THarnessConfig.Create;
    try
      try
        c.FromJson(FormatUtf8(JSON, [aProposer, aOthers]));
        h := THarnessHost.Create(c, '');
        ok := true;
      except
        on E: Exception do
          ok := false;
      end;
      Check(ok = aValid, aProposer + aOthers);
    finally
      h.Free;
      c.Free;
    end;
  end;

begin
  Test('"Cli":"claude","ConfigDir":"~","Model":"haiku"', '', true);
  Test('"Cli":"codex"', ',"Selector":{"Cli":"agy"}', true);
  Test('"Cli":"nope"', '', false);
  Test('"ConfigDir":"~"', '', false);
  Test('"Cli":"agy","ConfigDir":"~"', '', false);
  Test('"Cli":"claude","ConfigDir":"~/no-such-folder"', '', false);
  Test('"Cli":"claude","MaxTokens":5', '', false);
  Test('"Cli":"claude"', ',"Judge":{"Cli":"claude"}', false);
end;

end.
