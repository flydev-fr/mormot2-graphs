/// in-memory tree of files, as edited by the agents
// - part of the harness2-pascal project
unit harness.dom.tree;

{
  *****************************************************************************

    - portable relative path rules: a tree can never address anything outside
    - TFileTree: sorted relative path -> content storage
    - tree and inputs fingerprints, matching the Harness2 reference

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
  mormot.crypt.core;

type
  /// exception raised by TFileTree on invalid path or colliding names
  EFileTree = class(ESynException);

  /// one file of a TFileTree
  TFileTreeItem = record
    /// normalized relative path, with / as separator
    Path: RawUtf8;
    /// upper case path, to detect collisions on case-insensitive file systems
    Key: RawUtf8;
    /// raw file content
    Content: RawByteString;
  end;
  PFileTreeItem = ^TFileTreeItem;
  TFileTreeItemDynArray = array of TFileTreeItem;

  /// an in-memory tree of files
  // - paths are relative, / separated, and valid on all supported systems
  // - not thread-safe: each session should own its instance
  TFileTree = class(TSynPersistent)
  protected
    fItem: TFileTreeItemDynArray;
    fCount: integer;
    function Find(const aPath: RawUtf8; out aIndex: PtrInt): boolean;
    procedure CheckCollision(const aPath, aKey: RawUtf8);
    function GetItem(aIndex: integer): PFileTreeItem;
  public
    /// remove all files
    procedure Clear;
    /// replace the whole content with the files of another tree
    procedure Assign(aSource: TFileTree); reintroduce;
    /// create an independent copy of this tree
    function Clone: TFileTree;
    /// check that both trees have the same paths and contents
    function Equals(aOther: TFileTree): boolean; reintroduce;
    /// retrieve a file content - returns false on invalid or unknown path
    function Read(const aPath: RawUtf8; out aContent: RawByteString): boolean;
    /// check if a file exists
    function Exists(const aPath: RawUtf8): boolean;
    /// create or replace a file
    // - raise EFileTree on invalid path, or if this path can not coexist
    // with the current ones on a case-insensitive file system
    procedure Write(const aPath: RawUtf8; const aContent: RawByteString);
    /// remove a file - returns false if there was no such file
    function Delete(const aPath: RawUtf8): boolean;
    /// sorted list of the file paths, optionally within a given folder
    function Paths(const aFolder: RawUtf8 = ''): TRawUtf8DynArray;
    /// sum of all files length, in bytes
    function TotalSize: Int64;
    /// number of files
    property Count: integer
      read fCount;
    /// direct access to the files, sorted by path
    property Item[aIndex: integer]: PFileTreeItem
      read GetItem; default;
  end;

const
  /// marker of a finished trial, never part of a tree identity
  COMPLETE_MARK = '.adapt_complete';

/// validate and normalize a relative path
// - backslashes are converted into /, and any leading ./ is removed
// - rejects absolute paths, parent folders, NTFS streams, reserved device
// names, and anything not portable between Windows and POSIX
function TryNormalizeTreePath(const aPath: RawUtf8; out aNormalized: RawUtf8): boolean;

/// validate and normalize a relative path, raising EFileTree if invalid
function NormalizeTreePath(const aPath: RawUtf8): RawUtf8;

/// compare two normalized paths, one folder component after the other
function CompareTreePath(const A, B: RawUtf8): integer;

/// identity of a harness tree, as 16 hexadecimal chars
// - returns 'base' for nil, i.e. for the inherited harness
function TreeFingerprint(aTree: TFileTree): RawUtf8;

/// identity of a task: its visible prompt and its source files (may be nil)
function InputsFingerprint(const aPrompt: RawUtf8; aFiles: TFileTree): RawUtf8;


implementation


{ ************ Path rules }

function IsReservedName(const aName: RawUtf8): boolean;
var
  n: RawUtf8;
begin
  // Windows reserves those names whatever their extension is
  n := UpperCaseU(TrimU(Split(aName, '.')));
  result := (n = 'CON') or
            (n = 'PRN') or
            (n = 'AUX') or
            (n = 'NUL') or
            ((length(n) = 4) and
             (n[4] in ['0'..'9']) and
             (StartWithExact(n, 'COM') or
              StartWithExact(n, 'LPT')));
end;

function TryNormalizeTreePath(const aPath: RawUtf8; out aNormalized: RawUtf8): boolean;
var
  p, name: RawUtf8;
  i, start: PtrInt;
begin
  result := false;
  aNormalized := '';
  if (aPath = '') or
     (length(aPath) > 1024) or
     not IsValidUtf8(aPath) then
    exit;
  p := StringReplaceAll(aPath, '\', '/');
  while StartWithExact(p, './') do
    system.delete(p, 1, 2);
  start := 1;
  for i := 1 to length(p) + 1 do
    if (i > length(p)) or
       (p[i] = '/') then
    begin
      name := copy(p, start, i - start);
      start := i + 1;
      if (name = '') or
         (name[length(name)] in ['.', ' ']) or // includes . and ..
         IsReservedName(name) then
        exit;
    end
    else if p[i] in [#0..#31, #127, ':', '*', '?', '"', '<', '>', '|'] then
      exit;
  aNormalized := p;
  result := true;
end;

function NormalizeTreePath(const aPath: RawUtf8): RawUtf8;
begin
  if not TryNormalizeTreePath(aPath, result) then
    EFileTree.RaiseUtf8('Invalid relative path: [%]', [aPath]);
end;

function CompareTreePath(const A, B: RawUtf8): integer;
var
  i: PtrInt;
  ca, cb: byte;
begin
  i := 1;
  repeat
    ca := 0;
    cb := 0;
    if i <= length(A) then
      ca := ord(A[i]);
    if i <= length(B) then
      cb := ord(B[i]);
    if ca = ord('/') then
      ca := 1; // below any allowed char, to compare folder by folder
    if cb = ord('/') then
      cb := 1;
    result := integer(ca) - integer(cb);
    inc(i);
  until (result <> 0) or
        (ca = 0);
end;


{ ************ TFileTree }

function TFileTree.Find(const aPath: RawUtf8; out aIndex: PtrInt): boolean;
var
  l, r, m: PtrInt;
  c: integer;
begin
  result := true;
  l := 0;
  r := fCount - 1;
  while l <= r do
  begin
    m := (l + r) shr 1;
    c := CompareTreePath(fItem[m].Path, aPath);
    if c = 0 then
    begin
      aIndex := m;
      exit;
    end;
    if c < 0 then
      l := m + 1
    else
      r := m - 1;
  end;
  aIndex := l;
  result := false;
end;

function FirstFolders(const aPath: RawUtf8; aCount: integer): RawUtf8;
var
  i: PtrInt;
begin
  result := aPath;
  for i := 1 to length(aPath) do
    if aPath[i] = '/' then
    begin
      dec(aCount);
      if aCount = 0 then
      begin
        result := copy(aPath, 1, i);
        exit;
      end;
    end;
end;

procedure TFileTree.CheckCollision(const aPath, aKey: RawUtf8);
var
  i, j, max: PtrInt;
  p, k: RawUtf8;
begin
  for i := 0 to fCount - 1 do
  begin
    k := fItem[i].Key;
    p := fItem[i].Path;
    if (k = aKey) or
       StartWithExact(k, aKey + '/') or
       StartWithExact(aKey, k + '/') then
      EFileTree.RaiseUtf8('[%] conflicts with existing [%]', [aPath, p]);
    // common parent folders should have the very same casing
    max := 0;
    for j := 1 to length(k) do
      if (j > length(aKey)) or
         (k[j] <> aKey[j]) then
        break
      else if k[j] = '/' then
        inc(max);
    if (max > 0) and
       (FirstFolders(p, max) <> FirstFolders(aPath, max)) then
      EFileTree.RaiseUtf8('[%] conflicts with the folder of [%]', [aPath, p]);
  end;
end;

function TFileTree.GetItem(aIndex: integer): PFileTreeItem;
begin
  if cardinal(aIndex) >= cardinal(fCount) then
    EFileTree.RaiseUtf8('Out of range index %', [aIndex]);
  result := @fItem[aIndex];
end;

procedure TFileTree.Clear;
begin
  fItem := nil;
  fCount := 0;
end;

procedure TFileTree.Assign(aSource: TFileTree);
begin
  if aSource = self then
    exit;
  Clear;
  if aSource = nil then
    exit;
  fItem := copy(aSource.fItem, 0, aSource.fCount);
  fCount := aSource.fCount;
end;

function TFileTree.Clone: TFileTree;
begin
  result := TFileTree.Create;
  result.Assign(self);
end;

function TFileTree.Equals(aOther: TFileTree): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aOther = nil) or
     (aOther.fCount <> fCount) then
    exit;
  for i := 0 to fCount - 1 do
    if (fItem[i].Path <> aOther.fItem[i].Path) or
       (fItem[i].Content <> aOther.fItem[i].Content) then
      exit;
  result := true;
end;

function TFileTree.Read(const aPath: RawUtf8; out aContent: RawByteString): boolean;
var
  p: RawUtf8;
  i: PtrInt;
begin
  result := TryNormalizeTreePath(aPath, p) and
            Find(p, i);
  if result then
    aContent := fItem[i].Content;
end;

function TFileTree.Exists(const aPath: RawUtf8): boolean;
var
  p: RawUtf8;
  i: PtrInt;
begin
  result := TryNormalizeTreePath(aPath, p) and
            Find(p, i);
end;

procedure TFileTree.Write(const aPath: RawUtf8; const aContent: RawByteString);
var
  p, k: RawUtf8;
  i, j: PtrInt;
begin
  p := NormalizeTreePath(aPath);
  if not Find(p, i) then
  begin
    k := UpperCaseUnicode(p);
    CheckCollision(p, k);
    if fCount = length(fItem) then
      SetLength(fItem, NextGrow(fCount));
    for j := fCount downto i + 1 do
      fItem[j] := fItem[j - 1];
    inc(fCount);
    fItem[i].Path := p;
    fItem[i].Key := k;
  end;
  fItem[i].Content := aContent;
end;

function TFileTree.Delete(const aPath: RawUtf8): boolean;
var
  p: RawUtf8;
  i, j: PtrInt;
begin
  result := TryNormalizeTreePath(aPath, p) and
            Find(p, i);
  if not result then
    exit;
  for j := i to fCount - 2 do
    fItem[j] := fItem[j + 1];
  dec(fCount);
  Finalize(fItem[fCount]);
end;

function TFileTree.Paths(const aFolder: RawUtf8): TRawUtf8DynArray;
var
  i, n: PtrInt;
  f: RawUtf8;
begin
  result := nil;
  f := StringReplaceAll(aFolder, '\', '/');
  if (f <> '') and
     (f[length(f)] <> '/') then
    f := f + '/';
  SetLength(result, fCount);
  n := 0;
  for i := 0 to fCount - 1 do
    if (f = '') or
       StartWithExact(fItem[i].Path, f) then
    begin
      result[n] := fItem[i].Path;
      inc(n);
    end;
  SetLength(result, n);
end;

function TFileTree.TotalSize: Int64;
var
  i: PtrInt;
begin
  result := 0;
  for i := 0 to fCount - 1 do
    inc(result, length(fItem[i].Content));
end;


{ ************ Fingerprints }

function IsByproduct(const aPath: RawUtf8): boolean;
begin
  result := EndWithExact(aPath, '.pyc') or
            (PosEx('/__pycache__/', '/' + aPath) > 0) or
            EndWithExact('/' + aPath, '/.DS_Store');
end;

procedure HashTree(var aSha: TSha1; aTree: TFileTree; aIgnoreMark: boolean);
var
  i: PtrInt;
  it: PFileTreeItem;
begin
  if aTree <> nil then
    for i := 0 to aTree.Count - 1 do
    begin
      it := aTree[i];
      if IsByproduct(it^.Path) or
         (aIgnoreMark and
          EndWithExact('/' + it^.Path, '/' + COMPLETE_MARK)) then
        continue;
      aSha.Update(it^.Path);
      aSha.Update(#0);
      aSha.Update(it^.Content);
      aSha.Update(#0);
    end;
end;

function ShortDigest(var aSha: TSha1): RawUtf8;
var
  dig: TSha1Digest;
begin
  aSha.Final(dig);
  result := copy(Sha1DigestToString(dig), 1, 16);
end;

function TreeFingerprint(aTree: TFileTree): RawUtf8;
var
  sha: TSha1;
begin
  if aTree = nil then
  begin
    result := 'base';
    exit;
  end;
  sha.Init;
  HashTree(sha, aTree, {ignoremark=}true);
  result := ShortDigest(sha);
end;

function InputsFingerprint(const aPrompt: RawUtf8; aFiles: TFileTree): RawUtf8;
var
  sha: TSha1;
begin
  sha.Init;
  sha.Update('prompt'#0);
  sha.Update(aPrompt);
  sha.Update(#0);
  HashTree(sha, aFiles, {ignoremark=}false);
  result := ShortDigest(sha);
end;

end.
