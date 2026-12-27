/// tools given to the agents over an in-memory tree of files
// - part of the harness2-pascal project
unit harness.app.tools;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.ai.llm.types,
  mormot.ai.agent,
  harness.dom.tree,
  harness.dom.agent;

type
  /// exception raised to report an error to the model
  EAgentTool = class(EAgent);

  /// what an agent may do with its files
  // - wrRun executes real programs, with the rights of the current user: the
  // files are copied to a temporary folder, but this is not a sandbox
  TWorkspaceRight = (
    wrRead,
    wrWrite,
    wrRun);
  TWorkspaceRights = set of TWorkspaceRight;

  /// the files and process tools of an agent
  // - file tools never access the disk, so are confined by design
  // - errors are raised as exceptions, to be reported to the model
  TWorkspaceToolbox = class(TInterfacedObject, ILlmToolbox)
  protected
    fTree: TFileTree;
    fRights: TWorkspaceRights;
    fProcess: IProcessRunner;
    fCancel: ICancelToken;
    fTools: TLlmToolDynArray;
    fMaxTreeSize: Int64;
    fMaxResultSize: integer;
    fMaxCommandMs: cardinal;
    procedure Define(const aName, aDescription: RawUtf8;
      const aProps: array of RawUtf8; const aRequired: RawUtf8);
    function Text(const aPath: RawUtf8): RawUtf8;
    procedure Save(const aPath, aContent: RawUtf8);
    function Truncate(const aText: RawUtf8): RawUtf8;
    function DoList(const aArgs: TDocVariantData): RawUtf8;
    function DoRead(const aArgs: TDocVariantData): RawUtf8;
    function DoSearch(const aArgs: TDocVariantData): RawUtf8;
    function DoWrite(const aArgs: TDocVariantData): RawUtf8;
    function DoEdit(const aArgs: TDocVariantData): RawUtf8;
    function DoDelete(const aArgs: TDocVariantData): RawUtf8;
    function DoRun(const aArgs: TDocVariantData): RawUtf8;
  public
    /// aTree is not owned, and should remain available
    constructor Create(aTree: TFileTree; aRights: TWorkspaceRights;
      const aProcess: IProcessRunner = nil;
      const aCancel: ICancelToken = nil); reintroduce;
    // ILlmToolbox methods
    function List: TLlmToolDynArray;
    function Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
    /// maximum size of all files together - 64MB by default
    property MaxTreeSize: Int64
      read fMaxTreeSize write fMaxTreeSize;
    /// maximum length of the text returned to the model - 48KB by default
    property MaxResultSize: integer
      read fMaxResultSize write fMaxResultSize;
    /// maximum duration of a command - 2 minutes by default
    property MaxCommandMs: cardinal
      read fMaxCommandMs write fMaxCommandMs;
  end;

/// retrieve a mandatory text argument of a tool call
function ToolArg(const aArgs: TDocVariantData; const aName: RawUtf8;
  aAllowVoid: boolean = false): RawUtf8;

/// parse the arguments of a tool call
procedure ParseToolArgs(const aJson: RawUtf8; out aArgs: TDocVariantData);


implementation

const
  P_PATH = '"path":{"type":"string","description":"relative file path"}';
  P_FOLDER = '"folder":{"type":"string","description":"optional relative folder"}';

procedure ParseToolArgs(const aJson: RawUtf8; out aArgs: TDocVariantData);
var
  json: RawUtf8;
begin
  json := TrimU(aJson);
  if json = '' then
    json := '{}'; // some models do not send any argument
  if not aArgs.InitJson(json, JSON_FAST_FLOAT) or
     not aArgs.IsObject then
    EAgentTool.RaiseU('the arguments are not a valid JSON object');
end;

function ToolArg(const aArgs: TDocVariantData; const aName: RawUtf8;
  aAllowVoid: boolean): RawUtf8;
var
  i: PtrInt;
begin
  i := aArgs.GetValueIndex(aName);
  if (i < 0) or
     VarIsEmptyOrNull(aArgs.Values[i]) then
    EAgentTool.RaiseUtf8('missing "%" argument', [aName]);
  VariantToUtf8(aArgs.Values[i], result);
  if (result = '') and
     not aAllowVoid then
    EAgentTool.RaiseUtf8('void "%" argument', [aName]);
end;


{ TWorkspaceToolbox }

constructor TWorkspaceToolbox.Create(aTree: TFileTree; aRights: TWorkspaceRights;
  const aProcess: IProcessRunner; const aCancel: ICancelToken);
begin
  inherited Create;
  fTree := aTree;
  fRights := aRights;
  fProcess := aProcess;
  fCancel := aCancel;
  fMaxTreeSize := 64 shl 20;
  fMaxResultSize := 48 shl 10;
  fMaxCommandMs := 120000;
  if (wrRun in aRights) and
     (aProcess = nil) then
    EAgent.RaiseUtf8('%.Create: wrRun requires an IProcessRunner', [self]);
  if wrRead in aRights then
  begin
    Define('list_files', 'List the files with their size.', [P_FOLDER], '');
    Define('read_file', 'Read a text file, or some of its lines.', [P_PATH,
      '"offset":{"type":"integer","description":"first line, from 1"}',
      '"limit":{"type":"integer","description":"maximum number of lines"}'],
      '"path"');
    Define('search_files', 'Find the lines containing an exact text.',
      ['"text":{"type":"string"}', P_FOLDER], '"text"');
  end;
  if wrWrite in aRights then
  begin
    Define('write_file', 'Create or replace a text file.',
      [P_PATH, '"content":{"type":"string"}'], '"path","content"');
    Define('edit_file', 'Replace an exact text, which should be unique in ' +
      'the file unless replace_all is true.', [P_PATH,
      '"old_text":{"type":"string"}',
      '"new_text":{"type":"string"}',
      '"replace_all":{"type":"boolean"}'], '"path","old_text","new_text"');
    Define('delete_file', 'Delete a file.', [P_PATH], '"path"');
  end;
  if wrRun in aRights then
    Define('run_command', 'Run a shell command from the root folder of the ' +
      'files, and return its exit code and output.',
      ['"command":{"type":"string"}',
       '"timeout_seconds":{"type":"integer"}'], '"command"');
end;

procedure TWorkspaceToolbox.Define(const aName, aDescription: RawUtf8;
  const aProps: array of RawUtf8; const aRequired: RawUtf8);
var
  n, i: PtrInt;
  props: RawUtf8;
begin
  props := '';
  for i := 0 to high(aProps) do
  begin
    if i > 0 then
      Append(props, ',');
    Append(props, aProps[i]);
  end;
  n := length(fTools);
  SetLength(fTools, n + 1);
  fTools[n].Name := aName;
  fTools[n].Description := aDescription;
  fTools[n].ParametersJson := Join(['{"type":"object","properties":{', props,
    '},"required":[', aRequired, ']}']);
end;

function TWorkspaceToolbox.List: TLlmToolDynArray;
begin
  result := fTools;
end;

function TWorkspaceToolbox.Execute(const aName, aArgumentsJson: RawUtf8): RawUtf8;
var
  args: TDocVariantData;
  i: PtrInt;
begin
  result := '';
  i := 0;
  while (i < length(fTools)) and
        (fTools[i].Name <> aName) do
    inc(i);
  if i = length(fTools) then // unknown, or not within fRights
    EAgentTool.RaiseUtf8('unknown tool "%"', [aName]);
  ParseToolArgs(aArgumentsJson, args);
  if aName = 'list_files' then
    result := DoList(args)
  else if aName = 'read_file' then
    result := DoRead(args)
  else if aName = 'search_files' then
    result := DoSearch(args)
  else if aName = 'write_file' then
    result := DoWrite(args)
  else if aName = 'edit_file' then
    result := DoEdit(args)
  else if aName = 'delete_file' then
    result := DoDelete(args)
  else if aName = 'run_command' then
    result := DoRun(args);
  result := Truncate(result);
end;

function TWorkspaceToolbox.Truncate(const aText: RawUtf8): RawUtf8;
var
  n: PtrInt;
begin
  result := aText;
  if length(aText) <= fMaxResultSize then
    exit;
  n := Utf8TruncatedLength(aText, fMaxResultSize);
  result := FormatUtf8('%'#10'[truncated: % more bytes]',
    [copy(aText, 1, n), length(aText) - n]);
end;

function TWorkspaceToolbox.Text(const aPath: RawUtf8): RawUtf8;
var
  content: RawByteString;
begin
  if not fTree.Read(aPath, content) then
    EAgentTool.RaiseUtf8('no such file "%"', [aPath]);
  if (PosExChar(#0, content) > 0) or
     not IsValidUtf8(content) then
    EAgentTool.RaiseUtf8('"%" is a binary file of % bytes',
      [aPath, length(content)]);
  result := content;
end;

procedure TWorkspaceToolbox.Save(const aPath, aContent: RawUtf8);
var
  previous: RawByteString;
begin
  fTree.Read(aPath, previous);
  if fTree.TotalSize - length(previous) + length(aContent) > fMaxTreeSize then
    EAgentTool.RaiseUtf8('the files would exceed % bytes', [fMaxTreeSize]);
  fTree.Write(aPath, aContent);
end;

function TWorkspaceToolbox.DoList(const aArgs: TDocVariantData): RawUtf8;
var
  p: TRawUtf8DynArray;
  content: RawByteString;
  i: PtrInt;
begin
  result := '';
  p := fTree.Paths(aArgs.U['folder']);
  for i := 0 to high(p) do
  begin
    fTree.Read(p[i], content);
    Append(result, [p[i], ' (', length(content), ' bytes)'#10]);
  end;
  if result = '' then
    result := 'no file';
end;

function TWorkspaceToolbox.DoRead(const aArgs: TDocVariantData): RawUtf8;
var
  offset, limit: Int64;
  line, start, stop: PtrInt;
begin
  result := Text(ToolArg(aArgs, 'path'));
  offset := aArgs.I['offset'];
  limit := aArgs.I['limit'];
  if (offset <= 1) and
     (limit <= 0) then
    exit;
  line := 1;
  start := 1;
  while line < offset do
  begin
    start := PosEx(#10, result, start);
    if start = 0 then
      EAgentTool.RaiseUtf8('this file has only % lines', [line]);
    inc(start);
    inc(line);
  end;
  stop := start;
  if limit > 0 then
    repeat
      stop := PosEx(#10, result, stop);
      if stop = 0 then
        break;
      inc(stop);
      dec(limit);
    until limit = 0
  else
    stop := 0;
  if stop = 0 then
    stop := length(result) + 1;
  result := copy(result, start, stop - start);
end;

function TWorkspaceToolbox.DoSearch(const aArgs: TDocVariantData): RawUtf8;
var
  p: TRawUtf8DynArray;
  content: RawByteString;
  what, line: RawUtf8;
  t: PUtf8Char;
  i, n: PtrInt;
begin
  result := '';
  what := ToolArg(aArgs, 'text');
  p := fTree.Paths(aArgs.U['folder']);
  for i := 0 to high(p) do
  begin
    fTree.Read(p[i], content);
    if (PosEx(what, RawUtf8(content)) = 0) or
       (PosExChar(#0, content) > 0) or
       not IsValidUtf8(content) then
      continue;
    n := 0;
    t := pointer(content);
    while t <> nil do
    begin
      line := GetNextLine(t, t);
      inc(n);
      if PosEx(what, line) > 0 then
        Append(result, [p[i], ':', n, ': ', line, #10]);
      if length(result) > fMaxResultSize then
        exit; // will be truncated by Execute
    end;
  end;
  if result = '' then
    result := 'no match';
end;

function TWorkspaceToolbox.DoWrite(const aArgs: TDocVariantData): RawUtf8;
var
  path: RawUtf8;
begin
  path := ToolArg(aArgs, 'path');
  Save(path, ToolArg(aArgs, 'content', {allowvoid=}true));
  result := FormatUtf8('"%" written', [path]);
end;

function TWorkspaceToolbox.DoEdit(const aArgs: TDocVariantData): RawUtf8;
var
  path, content, old, new: RawUtf8;
  i, n: PtrInt;
begin
  path := ToolArg(aArgs, 'path');
  old := ToolArg(aArgs, 'old_text');
  new := ToolArg(aArgs, 'new_text', {allowvoid=}true);
  content := Text(path);
  n := 0;
  i := PosEx(old, content);
  while i > 0 do
  begin
    inc(n);
    i := PosEx(old, content, i + length(old));
  end;
  if n = 0 then
    EAgentTool.RaiseUtf8('old_text not found in "%"', [path]);
  if (n > 1) and
     not aArgs.B['replace_all'] then
    EAgentTool.RaiseUtf8('old_text found % times in "%"', [n, path]);
  Save(path, StringReplaceAll(content, old, new));
  result := FormatUtf8('"%" edited', [path]);
end;

function TWorkspaceToolbox.DoDelete(const aArgs: TDocVariantData): RawUtf8;
var
  path: RawUtf8;
begin
  path := ToolArg(aArgs, 'path');
  if not fTree.Delete(path) then
    EAgentTool.RaiseUtf8('no such file "%"', [path]);
  result := FormatUtf8('"%" deleted', [path]);
end;

function TWorkspaceToolbox.DoRun(const aArgs: TDocVariantData): RawUtf8;
var
  ms: Int64;
  r: TProcessResult;
begin
  ms := aArgs.I['timeout_seconds'] * 1000;
  if (ms <= 0) or
     (ms > fMaxCommandMs) then
    ms := fMaxCommandMs;
  r := fProcess.Run(ToolArg(aArgs, 'command'), fTree, ms, fCancel);
  case r.State of
    psExited:
      result := FormatUtf8('exit code %'#10, [r.ExitCode]);
    psTimeout:
      result := FormatUtf8('killed after % ms'#10, [ms]);
    psCancelled:
      result := 'cancelled'#10;
  else
    EAgentTool.RaiseU('unable to start this command');
  end;
  Append(result, r.Output);
  if r.Truncated then
    Append(result, #10'[output truncated]');
end;

end.
