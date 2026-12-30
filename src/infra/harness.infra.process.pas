/// execution of real programs over an in-memory tree of files
// - part of the mormot2-graphs project
unit harness.infra.process;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  harness.dom.tree,
  harness.dom.agent,
  harness.infra.folder;

type
  /// what a program writes on its standard output, as it comes
  // - called from a background thread, with any number of bytes
  TOnProcessText = procedure(const aText: RawByteString) of object;

  /// IProcessRunner within a temporary folder
  // - the command has its own home and temporary folders, and only sees a few
  // system environment variables, so no API key would leak this way
  // - warning: it still has the rights of the current user on the whole
  // computer and network - run it in a container if you can not trust it
  // - properties should be set before the first execution, then is thread-safe
  TProcessRunner = class(TInterfacedObject, IProcessRunner)
  protected
    fMaxOutput: integer;
    fMaxTreeSize: Int64;
    fUserProfile, fSplitErrors: boolean;
    fVariables: TRawUtf8DynArray;
    function Execute(const aCommand: RawUtf8; const aRoot: TFileName;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString; const aOnText: TOnProcessText): TProcessResult;
  public
    constructor Create; reintroduce;
    // IProcessRunner method
    function Run(const aCommand: RawUtf8; aTree: TFileTree;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString = ''): TProcessResult;
    /// run a shell command from the sub-folder 'work' of a folder which the
    // caller keeps, e.g. for a program which is started several times there
    // - aOnText is told the standard output as it comes, before Output has all
    function RunIn(const aCommand: RawUtf8; const aFolder: TFileName;
      aTimeoutMs: cardinal; const aCancel: ICancelToken;
      const aInput: RawByteString;
      const aOnText: TOnProcessText = nil): TProcessResult;
    /// maximum bytes kept from the console output - 1MB by default
    property MaxOutput: integer
      read fMaxOutput write fMaxOutput;
    /// maximum bytes of files left by the command - 256MB by default
    property MaxTreeSize: Int64
      read fMaxTreeSize write fMaxTreeSize;
    /// give access to the actual home folders of the current user
    // - needed by the programs which have their own login
    // - other environment variables, e.g. the API keys, are still hidden
    property UserProfile: boolean
      read fUserProfile write fUserProfile;
    /// additional 'name=value' environment variables
    property Variables: TRawUtf8DynArray
      read fVariables write fVariables;
    /// fill TProcessResult.Errors instead of appending errors to Output
    property SplitErrors: boolean
      read fSplitErrors write fSplitErrors;
  end;


implementation

type
  TOutputCollector = class
  public
    Text: RawByteString;
    Max: integer;
    Truncated: boolean;
    OnText: TOnProcessText;
    function OnOutput(const aText: RawByteString; aPid: cardinal): boolean;
    function AsUtf8: RawUtf8;
  end;

function TOutputCollector.AsUtf8: RawUtf8;
begin
  if IsValidUtf8(Text) or
     (Truncated and
      IsValidUtf8(copy(Text, 1,
        Utf8TruncatedLength(Text, length(Text) - 1)))) then
    result := Text
  else
    result := AnsiToUtf8(Text, CP_OEM);
end;

function TOutputCollector.OnOutput(const aText: RawByteString;
  aPid: cardinal): boolean;
var
  room: PtrInt;
begin
  result := false; // continue
  if Assigned(OnText) then
    OnText(aText);
  room := Max - length(Text);
  if length(aText) > room then
    Truncated := true;
  if room > 0 then
    Append(Text, copy(aText, 1, room));
end;


{ TProcessRunner }

constructor TProcessRunner.Create;
begin
  inherited Create;
  fMaxOutput := 1 shl 20;
  fMaxTreeSize := 256 shl 20;
end;

function MinimalEnvironment(const aHome, aTemp: TFileName;
  aUserProfile: boolean; const aVariables: TRawUtf8DynArray): TRunArg;

  procedure Add(const aName, aValue: TFileName);
  begin
    if aValue <> '' then
      result := result + TRunArg(aName + '=' + aValue) + #0;
  end;

const
  KEPT: array[0..{$ifdef OSWINDOWS} 7 {$else} 2 {$endif}] of TFileName = (
    {$ifdef OSWINDOWS}
    'ComSpec', 'NUMBER_OF_PROCESSORS', 'OS', 'PATH', 'PATHEXT',
    'PROCESSOR_ARCHITECTURE', 'SystemDrive', 'SystemRoot'
    {$else}
    'PATH', 'LANG', 'LC_ALL'
    {$endif OSWINDOWS});
  PROFILE: array[0..{$ifdef OSWINDOWS} 9 {$else} 5 {$endif}] of TFileName = (
    {$ifdef OSWINDOWS}
    'APPDATA', 'HOMEDRIVE', 'HOMEPATH', 'LOCALAPPDATA', 'ProgramData',
    'ProgramFiles', 'PUBLIC', 'USERDOMAIN', 'USERNAME', 'USERPROFILE'
    {$else}
    'HOME', 'USER', 'LOGNAME', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME',
    'XDG_RUNTIME_DIR'
    {$endif OSWINDOWS});
var
  i: PtrInt;
begin
  result := '';
  for i := 0 to high(KEPT) do
    Add(KEPT[i], GetEnvironmentVariable(KEPT[i]));
  if aUserProfile then
    for i := 0 to high(PROFILE) do
      Add(PROFILE[i], GetEnvironmentVariable(PROFILE[i]))
  else
  begin
    Add('HOME', aHome);
    {$ifdef OSWINDOWS}
    Add('USERPROFILE', aHome);
    {$endif OSWINDOWS}
  end;
  {$ifdef OSWINDOWS}
  Add('TEMP', aTemp);
  Add('TMP', aTemp);
  {$else}
  Add('TMPDIR', aTemp);
  {$endif OSWINDOWS}
  for i := 0 to high(aVariables) do
    result := result + TRunArg(Utf8ToString(aVariables[i])) + #0;
end;

function TProcessRunner.Execute(const aCommand: RawUtf8;
  const aRoot: TFileName; aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString; const aOnText: TOnProcessText): TProcessResult;
var
  env: TRunArg;
  options: TRunOptions;
  work, home, temp: TFileName;
  p: TExternalProcess;
  output, errors: TOutputCollector;
  deadline: Int64;
  started: boolean;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.ExitCode := -1;
  output := TOutputCollector.Create;
  errors := TOutputCollector.Create;
  try
    work := EnsureDirectoryExists(aRoot + 'work');
    home := EnsureDirectoryExists(aRoot + 'home');
    temp := EnsureDirectoryExists(aRoot + 'temp');
    output.OnText := aOnText;
    output.Max := fMaxOutput;
    errors.Max := fMaxOutput;
    env := MinimalEnvironment(home, temp, fUserProfile, fVariables);
    options := RUN_PROCESS + [roCloseChildren];
    if aInput <> '' then
      options := options - [roStdinNull] + [roStdinPipe];
    if fSplitErrors then
      options := options - [roStderrMerge] + [roStderrPipe];
    p := TExternalProcess.Create;
    try
      p.OnOutput := output.OnOutput;
      if fSplitErrors then
        p.OnError := errors.OnOutput;
      if aInput <> '' then
        p.StdinContent := aInput;
      deadline := GetTickCount64 + aTimeoutMs;
      {$ifdef OSWINDOWS}
      // cmd.exe has its own quoting rules: /s only removes the outer quotes
      started := p.Start(TRunArg('cmd.exe /d /s /c "' +
        Utf8ToString(aCommand) + '"'), env, work, options);
      {$else}
      started := p.Start(['/bin/sh', '-c', aCommand], env, work, options);
      {$endif OSWINDOWS}
      if not started then
        result.State := psNotStarted
      else
      begin
        result.State := psExited;
        while p.Running do
          if (aCancel <> nil) and
             aCancel.Cancelled then
          begin
            result.State := psCancelled;
            p.Kill;
            break;
          end
          else if GetTickCount64 >= deadline then
          begin
            result.State := psTimeout;
            p.Kill;
            break;
          end
          else
            SleepHiRes(5);
        p.WaitFor(1000); // read any pending output
        if result.State = psExited then
          result.ExitCode := p.ExitCode;
      end;
    finally
      p.Free; // also kills any remaining child, and its background thread
    end;
    result.Truncated := output.Truncated;
    result.Output := output.AsUtf8;
    result.Errors := errors.AsUtf8;
  finally
    errors.Free;
    output.Free;
  end;
end;

function TProcessRunner.Run(const aCommand: RawUtf8; aTree: TFileTree;
  aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString): TProcessResult;
var
  root: TFileName;
begin
  root := NewTemporaryFolder;
  try
    TreeToFolder(aTree, EnsureDirectoryExists(root + 'work'));
    result := Execute(aCommand, root, aTimeoutMs, aCancel, aInput, nil);
    if result.State <> psNotStarted then
      FolderToTree(root + 'work', aTree, fMaxTreeSize);
  finally
    DeleteFolder(root);
  end;
end;

function TProcessRunner.RunIn(const aCommand: RawUtf8;
  const aFolder: TFileName; aTimeoutMs: cardinal; const aCancel: ICancelToken;
  const aInput: RawByteString; const aOnText: TOnProcessText): TProcessResult;
begin
  result := Execute(aCommand, IncludeTrailingPathDelimiter(aFolder),
    aTimeoutMs, aCancel, aInput, aOnText);
end;

end.
