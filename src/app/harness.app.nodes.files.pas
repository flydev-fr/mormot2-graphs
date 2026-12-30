/// the kinds of nodes which read and write the folder of the graphs
// - part of the harness2-pascal project
unit harness.app.nodes.files;

{
  *****************************************************************************

    - file.read: the text of a file
    - file.write: write or append a text to a file
    - speech: a text said into a sound file, by a server of voices
    - GraphFileName: no path written in a node goes out of this folder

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
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds;

type
  /// file.read: the text of a file of the folder given to the graphs
  TFileReadNode = class(TNodeKind)
  protected
    fRoot: TFileName;
  public
    constructor Create(const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// file.write: write or append a text to a file of this folder
  TFileWriteNode = class(TNodeKind)
  protected
    fRoot: TFileName;
  public
    constructor Create(const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// speech
  // - asks a server of the OpenAI form (POST /v1/audio/speech) to say a text,
  // and writes the sound into the folder of the graphs
  // - gives {"path":"..","bytes":123,"type":"audio/wav"}
  TSpeechNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
    fRoot: TFileName;
  public
    constructor Create(const aHttp: IHttpPort;
      const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

const
  /// speech refuses a longer text
  SPEECH_TEXT_MAX = 20000;
  /// file.read refuses a larger file
  FILE_NODE_MAX = 4 shl 20;

/// the file of a path written in a node - raise EGraph if it could be out of
// aRoot: no drive, no leading slash, no ".."
// - a link which is already in aRoot is followed: this folder should only
// have what the graphs may read and write
function GraphFileName(const aRoot: TFileName; const aPath: RawUtf8): TFileName;


implementation

function GraphFileName(const aRoot: TFileName; const aPath: RawUtf8): TFileName;
var
  path, part, clean: RawUtf8;
  p: PUtf8Char;
begin
  path := StringReplaceChars(TrimU(aPath), '\', '/');
  if (path = '') or
     (path[1] = '/') or
     (PosExChar(':', path) > 0) or
     (PosExChar(#0, path) > 0) then
    EGraph.RaiseUtf8('[%] is not a path inside the folder of the graphs',
      [aPath]);
  clean := '';
  p := pointer(path);
  while p <> nil do
  begin
    GetNextItem(p, '/', part);
    if (part = '') or
       (part = '.') or
       (part = '..') then
      EGraph.RaiseUtf8('[%] is not a path inside the folder of the graphs',
        [aPath]);
    if clean <> '' then
      clean := clean + PathDelim;
    clean := clean + part;
  end;
  result := IncludeTrailingPathDelimiter(aRoot) + Utf8ToString(clean);
end;


{ TFileReadNode }

constructor TFileReadNode.Create(const aRoot: TFileName);
begin
  inherited Create('file.read', 'Read a file',
    'The text of a file of the folder of the graphs', 'Files',
    'document-open-symbolic', 'slate');
  Help([
    'Reads a text file of the folder of the graphs. Gives path, text and bytes. A path out of this folder is refused.']);
  Gives(['path', 'text', 'bytes']);
  fRoot := aRoot;
  AddInput('in', 'Value');
  AddOutput('out', 'File');
  AddField('path', 'Path');
  Required(['path']);
end;

procedure TFileReadNode.Execute(aRun: TNodeRun);
var
  name: TFileName;
  text: RawByteString;
begin
  name := GraphFileName(fRoot, aRun.Param('path'));
  if not FileExists(name) then
    EGraph.RaiseUtf8('There is no file [%]', [aRun.Param('path')]);
  if FileSize(name) > FILE_NODE_MAX then
    EGraph.RaiseUtf8('[%] is larger than % bytes', [aRun.Param('path'),
      FILE_NODE_MAX]);
  text := StringFromFile(name);
  if not IsValidUtf8(text) then
    EGraph.RaiseUtf8('[%] is not a UTF-8 text', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'text', RawUtf8(text),
    'bytes', length(text)]);
end;


{ TFileWriteNode }

constructor TFileWriteNode.Create(const aRoot: TFileName);
begin
  inherited Create('file.write', 'Write a file',
    'Writes a text into the folder of the graphs', 'Files',
    'document-save-symbolic', 'slate');
  Help([
    'Writes a text into a file of the folder of the graphs, replacing it or adding at its end. Gives path and bytes. A path out of this folder is refused.']);
  Gives(['path', 'bytes']);
  fRoot := aRoot;
  AddInput('in', 'Value');
  AddOutput('out', 'File');
  AddField('path', 'Path');
  AddField('content', 'Text', nfMultiline, '{{in}}');
  AddField('mode', 'Mode', nfChoice, 'replace', 'replace,append');
  Required(['path']);
end;

procedure TFileWriteNode.Execute(aRun: TNodeRun);
var
  name: TFileName;
  text: RawUtf8;
  ok: boolean;
begin
  name := GraphFileName(fRoot, aRun.Param('path'));
  text := aRun.Param('content');
  if not ForceDirectories(ExtractFilePath(name)) then
    EGraph.RaiseUtf8('The folder of [%] could not be made',
      [aRun.Param('path')]);
  if aRun.Param('mode') = 'append' then
    ok := AppendToFile(text, name)
  else
    ok := FileFromString(text, name);
  if not ok then
    EGraph.RaiseUtf8('[%] could not be written', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'bytes', length(text)]);
end;


{ TSpeechNode }

constructor TSpeechNode.Create(const aHttp: IHttpPort; const aRoot: TFileName);
begin
  inherited Create('speech', 'Speech',
    'Says a text into a sound file, with a server of voices', 'Network',
    'audio-speakers-symbolic', 'orange');
  Help([
    'Asks a speech server to say a text, and keeps the sound as a file of the graphs. Gives path, bytes and type.',
    '',
    'The server is one which speaks the OpenAI speech protocol: its address ends with /v1/audio/speech. The file is not played: a Play a sound node plays it on this computer, with its path.']);
  Gives(['path', 'bytes', 'type']);
  fHttp := aHttp;
  fRoot := aRoot;
  AddInput('in', 'Text');
  AddOutput('out', 'File');
  AddField('url', 'Address of the server', nfUrl);
  AddField('key', 'Its key', nfSecret);
  AddField('text', 'Text', nfMultiline, '{{in}}');
  AddField('voice', 'Voice');
  AddField('model', 'Model');
  AddField('language', 'Language');
  AddField('speed', 'Speed', nfNumber, '1');
  AddField('format', 'Format', nfChoice, 'wav', 'wav,mp3,opus,flac');
  AddField('path', 'Path of the file', nfText, 'speech.wav');
  Required(['url', 'path']);
end;

procedure TSpeechNode.Execute(aRun: TNodeRun);
var
  call: THttpCall;
  reply: THttpReply;
  url, text, txt, said, mime: RawUtf8;
  key: SpiUtf8;
  name: TFileName;
  body: variant;
  speed: double;
  err: integer;
  p: PUtf8Char;
begin
  url := TrimU(aRun.Param('url'));
  if not IdemPChar(pointer(url), 'HTTP://') and
     not IdemPChar(pointer(url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [url]);
  text := aRun.Param('text');
  if TrimU(text) = '' then
    EGraph.RaiseU('No text to say');
  if length(text) > SPEECH_TEXT_MAX then
    EGraph.RaiseUtf8('The text is longer than % bytes', [SPEECH_TEXT_MAX]);
  // refused before the server is asked
  name := GraphFileName(fRoot, aRun.Param('path'));
  while (url <> '') and
        (url[length(url)] = '/') do
    SetLength(url, length(url) - 1);
  if PosEx('/audio/speech', url) = 0 then
    if EndWith(url, '/V1') then
      Append(url, '/audio/speech')
    else
      Append(url, '/v1/audio/speech');
  body := _ObjFast([
    'input', text,
    'voice', TrimU(aRun.Param('voice')),
    'response_format', aRun.Param('format')]);
  // a strict server refuses what it does not know
  if TrimU(aRun.Param('model')) <> '' then
    _Safe(body)^.AddValue('model', RawUtf8ToVariant(TrimU(aRun.Param('model'))));
  if TrimU(aRun.Param('language')) <> '' then
    _Safe(body)^.AddValue('language',
      RawUtf8ToVariant(TrimU(aRun.Param('language'))));
  txt := TrimU(aRun.Param('speed'));
  speed := GetExtended(pointer(txt), err);
  if (txt <> '') and
     (err = 0) and
     (speed > 0) and
     (speed <> 1) then
    _Safe(body)^.AddValue('speed', speed);
  call.Method := 'POST';
  call.Url := url;
  call.Body := VariantSaveJson(body);
  call.Headers := 'Content-Type: application/json';
  key := '';
  if TrimU(aRun.Param('key')) <> '' then
    key := aRun.Secret('key', url);
  try
    if key <> '' then
    begin
      if (PosExChar(#13, key) > 0) or
         (PosExChar(#10, key) > 0) then
        EGraph.RaiseU('The key has a line feed');
      call.Headers := call.Headers + #13#10'Authorization: Bearer ' + key;
    end;
    fHttp.Call(call, reply);
  finally
    FillZero(key);
    FillZero(call.Headers);
  end;
  if (reply.Status < 200) or
     (reply.Status > 299) then
  begin
    said := reply.Body;
    if not IsValidUtf8(said) then
      said := '';
    Utf8TruncateToLength(said, 300);
    EGraphFailure.RaiseKind('status', reply.Status,
      'The server of voices returned %: %', [reply.Status, said]);
  end;
  if reply.Body = '' then
    EGraphFailure.RaiseKind('tool', 0, '%', ['The server of voices gave no sound']);
  mime := '';
  p := pointer(reply.Headers);
  while p <> nil do
  begin
    txt := GetNextLine(p, p);
    if IdemPChar(pointer(txt), 'CONTENT-TYPE:') then
      mime := TrimU(copy(txt, 14, maxInt));
  end;
  if not ForceDirectories(ExtractFilePath(name)) then
    EGraph.RaiseUtf8('The folder of [%] could not be made',
      [aRun.Param('path')]);
  if not FileFromString(reply.Body, name) then
    EGraph.RaiseUtf8('[%] could not be written', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'bytes', length(reply.Body),
    'type', mime]);
end;

end.
