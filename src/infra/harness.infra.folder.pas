/// exchange of the in-memory trees with real folders, on demand
// - part of the harness2-pascal project
unit harness.infra.folder;

{
  *****************************************************************************

    Real folders are only needed to run a program over some files, or to
    export them. Links and junctions are never followed, since they could have
    been created by the program which was run in this folder.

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
  harness.dom.tree;

/// write all files of a tree into a folder, created if needed
procedure TreeToFolder(aTree: TFileTree; const aFolder: TFileName);

/// replace the content of a tree with the files of a folder
// - links are ignored
// - raise EFileTree, with aTree untouched, above aMaxSize total bytes
procedure FolderToTree(const aFolder: TFileName; aTree: TFileTree;
  aMaxSize: Int64 = 256 shl 20);

/// create a new void folder in the system temporary folder
function NewTemporaryFolder: TFileName;

/// remove a folder and all its content, without following any link
// - returns true if the folder does not exist any more
function DeleteFolder(const aFolder: TFileName): boolean;


implementation

{$ifdef OSPOSIX}
uses
  baseunix;
{$endif OSPOSIX}

/// true for anything but a plain file or folder: links, junctions, pipes...
function IsSpecial(const aName: TFileName; const F: TSearchRec): boolean;
{$ifdef OSWINDOWS}
begin
  result := F.Attr and $400 <> 0; // FILE_ATTRIBUTE_REPARSE_POINT
end;
{$else}
var
  st: TStat;
begin
  // FileIsSymLink() can not be used here, since it follows the link
  result := (fpLstat(pointer(aName), @st) <> 0) or
            not (fpS_ISREG(st.st_mode) or
                 fpS_ISDIR(st.st_mode));
end;
{$endif OSWINDOWS}

procedure TreeToFolder(aTree: TFileTree; const aFolder: TFileName);
var
  root, fn: TFileName;
  i: PtrInt;
begin
  root := EnsureDirectoryExists(aFolder, EFileTree);
  for i := 0 to aTree.Count - 1 do
  begin
    fn := root + NormalizeFileName(Utf8ToString(aTree[i]^.Path));
    EnsureDirectoryExists(ExtractFilePath(fn), EFileTree);
    if not FileFromString(aTree[i]^.Content, fn) then
      EFileTree.RaiseUtf8('Unable to write [%]', [fn]);
  end;
end;

procedure ReadFolder(const aFolder: TFileName; const aPrefix: RawUtf8;
  aTree: TFileTree; var aRemaining: Int64);
var
  f: TSearchRec;
  fn: TFileName;
  name: RawUtf8;
  content: RawByteString;
begin
  if FindFirst(aFolder + FILES_ALL, faAnyFile, f) <> 0 then
    exit;
  try
    repeat
      if (f.Name = '.') or
         (f.Name = '..') then
        continue;
      fn := aFolder + f.Name;
      if IsSpecial(fn, f) then
        continue;
      name := aPrefix + StringToUtf8(f.Name);
      if f.Attr and faDirectory <> 0 then
        ReadFolder(fn + PathDelim, name + '/', aTree, aRemaining)
      else
      begin
        dec(aRemaining, f.Size);
        if aRemaining < 0 then
          EFileTree.RaiseUtf8('Too much content in [%]', [aFolder]);
        content := StringFromFile(fn);
        if length(content) <> f.Size then
          EFileTree.RaiseUtf8('Unable to read [%]', [fn]);
        aTree.Write(name, content);
      end;
    until FindNext(f) <> 0;
  finally
    FindClose(f);
  end;
end;

procedure FolderToTree(const aFolder: TFileName; aTree: TFileTree; aMaxSize: Int64);
var
  loaded: TFileTree;
begin
  if not DirectoryExists(aFolder) then
    EFileTree.RaiseUtf8('No such folder [%]', [aFolder]);
  loaded := TFileTree.Create;
  try
    ReadFolder(IncludeTrailingPathDelimiter(aFolder), '', loaded, aMaxSize);
    aTree.Assign(loaded);
  finally
    loaded.Free;
  end;
end;

function NewTemporaryFolder: TFileName;
var
  g: TGuid;
begin
  CreateGuid(g);
  result := EnsureDirectoryExists(IncludeTrailingPathDelimiter(
    GetSystemPath(spTemp)) + 'harness-' + string(GuidToRawUtf8(g)), EFileTree);
end;

function DeleteFolder(const aFolder: TFileName): boolean;
var
  f: TSearchRec;
  root, fn: TFileName;
begin
  if not DirectoryExists(aFolder) then
  begin
    result := true;
    exit;
  end;
  root := IncludeTrailingPathDelimiter(aFolder);
  if FindFirst(root + FILES_ALL, faAnyFile, f) = 0 then
  try
    repeat
      if (f.Name = '.') or
         (f.Name = '..') then
        continue;
      fn := root + f.Name;
      if IsSpecial(fn, f) then
      begin
        // remove the link itself, never its target
        if not RemoveDir(fn) then
          DeleteFile(fn);
      end
      else if f.Attr and faDirectory <> 0 then
        DeleteFolder(fn)
      else
      begin
        {$ifdef OSWINDOWS}
        if f.Attr and faReadOnly <> 0 then
          FileSetAttr(fn, f.Attr and not faReadOnly);
        {$endif OSWINDOWS}
        DeleteFile(fn);
      end;
    until FindNext(f) <> 0;
  finally
    FindClose(f);
  end;
  result := RemoveDir(ExcludeTrailingPathDelimiter(root));
end;

end.
