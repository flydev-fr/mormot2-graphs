/// plays a sound file of the graphs on the computer of the process
// - part of the mormot2-graphs project
// - for a program which a user sits at: a server has nobody to hear it
unit harness.infra.sound;

{$I mormot.defines.inc}

interface

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.app.nodes.files;

const
  /// sound.play refuses a larger file
  SOUND_FILE_MAX = 64 shl 20;
  /// and a longer sound
  SOUND_SECONDS_MAX = 600;

type
  /// sound.play
  // - plays a WAV file of the folder of the graphs, one at a time
  // - gives {"path":"..","seconds":2.6}
  TSoundPlayNode = class(TNodeKind)
  protected
    fRoot: TFileName;
    fSafe: TOSLock;
  public
    constructor Create(const aRoot: TFileName); reintroduce;
    destructor Destroy; override;
    procedure Execute(aRun: TNodeRun); override;
  end;

/// how long a WAV content lasts, in seconds - 0 if it is not a PCM WAV
function WavSeconds(const aContent: RawByteString): double;

/// register sound.play - aFilesRoot may be '': the kind is then not available
procedure RegisterSoundNodes(aRegistry: TNodeRegistry;
  const aFilesRoot: TFileName);


implementation

{$ifdef OSWINDOWS}
const
  SND_ASYNC = $0001;
  SND_NODEFAULT = $0002;
  SND_FILENAME = $00020000;

function PlaySoundW(pszSound: PWideChar; hmod: THandle;
  fdwSound: cardinal): LongBool; stdcall; external 'winmm.dll';
{$endif OSWINDOWS}

function WavSeconds(const aContent: RawByteString): double;
var
  p: PByteArray;
  pos, len, size, rate: cardinal;
begin
  result := 0;
  len := length(aContent);
  p := pointer(aContent);
  if (len < 44) or
     (PCardinal(@p[0])^ <> $46464952) or // RIFF
     (PCardinal(@p[8])^ <> $45564157) then // WAVE
    exit;
  rate := 0;
  pos := 12;
  while pos + 8 <= len do
  begin
    size := PCardinal(@p[pos + 4])^;
    if PCardinal(@p[pos])^ = $20746D66 then // fmt
    begin
      if (size < 16) or
         (pos + 8 + 16 > len) then
        exit;
      rate := PCardinal(@p[pos + 16])^; // bytes each second
    end
    else if PCardinal(@p[pos])^ = $61746164 then // data
    begin
      if rate = 0 then
        exit;
      if size > len - pos - 8 then
        size := len - pos - 8;
      result := size / rate;
      exit;
    end;
    if size > len then
      exit;
    inc(pos, 8 + size + (size and 1));
  end;
end;

procedure RegisterSoundNodes(aRegistry: TNodeRegistry;
  const aFilesRoot: TFileName);
begin
  if aFilesRoot <> '' then
    aRegistry.Register(TSoundPlayNode.Create(aFilesRoot));
end;


{ TSoundPlayNode }

constructor TSoundPlayNode.Create(const aRoot: TFileName);
begin
  inherited Create('sound.play', 'Play a sound',
    'Plays a WAV file of the graphs on this computer', 'Files',
    'audio-volume-high-symbolic', 'slate');
  Help([
    'Plays a WAV file of the folder of the graphs on the computer of the program, one at a time. Gives path and seconds. Its path is the one a Speech node gives. A server has no such node.']);
  Gives(['path', 'seconds']);
  fRoot := aRoot;
  fSafe.Init;
  AddInput('in', 'File');
  AddOutput('out', 'Played');
  AddField('path', 'Path of the file', nfText, '{{in.path}}');
  AddField('wait', 'Wait for its end', nfBoolean, 'true');
  Required(['path']);
end;

destructor TSoundPlayNode.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

procedure TSoundPlayNode.Execute(aRun: TNodeRun);
var
  name: TFileName;
  given: RawUtf8;
  content: RawByteString;
  seconds: double;
  stop: Int64;
  {$ifdef OSWINDOWS}
  wide: SynUnicode;
  {$else}
  output: RawByteString;
  code: integer;
  {$endif OSWINDOWS}
begin
  // a value of another node given whole is not a path: said shortly
  given := TrimU(aRun.Param('path'));
  if (given = '') or
     (length(given) > 400) or
     (given[1] in ['{', '[']) then
  begin
    Utf8TruncateToLength(given, 60);
    EGraph.RaiseUtf8('The path of the file is not one: it starts with %. ' +
      'Give the path of a WAV file of the graphs, as the path which a ' +
      'speech node gives', [given]);
  end;
  name := GraphFileName(fRoot, aRun.Param('path'));
  if not FileExists(name) then
    EGraph.RaiseUtf8('There is no file [%]', [aRun.Param('path')]);
  if FileSize(name) > SOUND_FILE_MAX then
    EGraph.RaiseUtf8('[%] is larger than % MB', [aRun.Param('path'),
      SOUND_FILE_MAX shr 20]);
  content := StringFromFile(name);
  seconds := WavSeconds(content);
  content := '';
  if seconds <= 0 then
    EGraph.RaiseUtf8('[%] is not a WAV sound', [aRun.Param('path')]);
  if seconds > SOUND_SECONDS_MAX then
    EGraph.RaiseUtf8('[%] lasts more than % seconds', [aRun.Param('path'),
      SOUND_SECONDS_MAX]);
  // one sound at a time: the next one waits for its turn
  fSafe.Lock;
  try
    if (aRun.Cancel <> nil) and
       aRun.Cancel.Cancelled then
      EGraphFailure.RaiseCancelled;
    {$ifdef OSWINDOWS}
    wide := Utf8ToSynUnicode(StringToUtf8(name));
    if not PlaySoundW(pointer(wide), 0,
         SND_FILENAME or SND_ASYNC or SND_NODEFAULT) then
      EGraph.RaiseUtf8('[%] could not be played: is there a sound output?',
        [aRun.Param('path')]);
    // the sound goes on by itself: this only waits, and can cut it
    stop := GetTickCount64 + Round(seconds * 1000) + 150;
    if not aRun.ParamBool('wait') then
      stop := 0;
    while GetTickCount64 < stop do
    begin
      if (aRun.Cancel <> nil) and
         aRun.Cancel.Cancelled then
      begin
        PlaySoundW(nil, 0, 0);
        EGraphFailure.RaiseCancelled;
      end;
      SleepHiRes(20);
    end;
    {$else}
    stop := 0;
    // nothing of a name reaches a command line but plain characters
    for code := 1 to length(name) do
      if not (name[code] in ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '/', '.',
           '_', '-']) then
        EGraph.RaiseUtf8('[%] has a character which can not be given to a ' +
          'player', [aRun.Param('path')]);
    // whichever player this computer has: it is waited for
    code := -1;
    output := RunRedirect('paplay ' + name, @code, nil,
      Round(seconds * 1000) + 5000);
    if code <> 0 then
      output := RunRedirect('aplay -q ' + name, @code, nil,
        Round(seconds * 1000) + 5000);
    if code <> 0 then
      EGraph.RaiseUtf8('[%] could not be played: neither paplay nor aplay ' +
        'did it', [aRun.Param('path')]);
    {$endif OSWINDOWS}
  finally
    fSafe.UnLock;
  end;
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'seconds', seconds]);
end;

end.
