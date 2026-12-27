/// execution of real programs over an in-memory tree of files
// - part of the harness2-pascal project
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
  /// IProcessRunner within a temporary folder
  // - the command has its own home and temporary folders, and only sees a few
  // system environment variables, so no API key would leak this way
  // - warning: it still has the rights of the current user on the whole
  // computer and network - run it in a container if you can not trust it
  TProcessRunner = class(TInterfacedObject, IProcessRunner)
  protected
    fMaxOutput: integer;
    fMaxTreeSize: Int64;
  public
    constructor Create; reintroduce;
    // IProcessRunner method
    function Run(const aCommand: RawUtf8; aTree: TFileTree;
      aTimeoutMs: cardinal; const aCancel: ICancelToken): TProcessResult;
    /// maximum bytes kept from the console output - 1MB by default
    property MaxOutput: integer
      read fMaxOutput write fMaxOutput;
    /// maximum bytes of files left by the command - 256MB by default
    property MaxTreeSize: Int64
      read fMaxTreeSize write fMaxTreeSize;
  end;


implementation

type
  TOutputCollector = class
  public
    Text: RawByteString;
    Max: integer;
    Truncated: boolean;
    function OnOutput(const aText: RawByteString; aPid: cardinal): boolean;
  end;

function TOutputCollector.OnOutput(const aText: RawByteString;
  aPid: cardinal): boolean;
var
  room: PtrInt;
begin
  result := false; // continue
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

function MinimalEnvironment(const aHome, aTemp: TFileName): TRunArg;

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
var
  i: PtrInt;
begin
  result := '';
  for i := 0 to high(KEPT) do
    Add(KEPT[i], GetEnvironmentVariable(KEPT[i]));
  Add('HOME', aHome);
  {$ifdef OSWINDOWS}
  Add('TEMP', aTemp);
  Add('TMP', aTemp);
  Add('USERPROFILE', aHome);
  {$else}
  Add('TMPDIR', aTemp);
  {$endif OSWINDOWS}
end;

function TProcessRunner.Run(const aCommand: RawUtf8; aTree: TFileTree;
  aTimeoutMs: cardinal; const aCancel: ICancelToken): TProcessResult;
var
  root, work, home, temp: TFileName;
  p: TExternalProcess;
  output: TOutputCollector;
  deadline: Int64;
  started: boolean;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.ExitCode := -1;
  root := NewTemporaryFolder;
  output := TOutputCollector.Create;
  try
    work := EnsureDirectoryExists(root + 'work');
    home := EnsureDirectoryExists(root + 'home');
    temp := EnsureDirectoryExists(root + 'temp');
    TreeToFolder(aTree, work);
    output.Max := fMaxOutput;
    p := TExternalProcess.Create;
    try
      p.OnOutput := output.OnOutput;
      deadline := GetTickCount64 + aTimeoutMs;
      {$ifdef OSWINDOWS}
      // cmd.exe has its own quoting rules: /s only removes the outer quotes
      started := p.Start(TRunArg('cmd.exe /d /s /c "' +
        Utf8ToString(aCommand) + '"'), MinimalEnvironment(home, temp), work,
        RUN_PROCESS + [roCloseChildren]);
      {$else}
      started := p.Start(['/bin/sh', '-c', aCommand],
        MinimalEnvironment(home, temp), work, RUN_PROCESS + [roCloseChildren]);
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
    if IsValidUtf8(output.Text) or
       output.Truncated and
       IsValidUtf8(copy(output.Text, 1,
         Utf8TruncatedLength(output.Text, length(output.Text) - 1))) then
      result.Output := output.Text
    else
      result.Output := AnsiToUtf8(output.Text, CP_OEM);
    if result.State <> psNotStarted then
      FolderToTree(work, aTree, fMaxTreeSize);
  finally
    output.Free;
    DeleteFolder(root);
  end;
end;

end.
