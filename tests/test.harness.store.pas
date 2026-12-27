/// regression tests for harness.infra.store.orm and harness.infra.folder
unit test.harness.store;

interface

{$I mormot.defines.inc}

uses
  {$ifdef OSPOSIX}
  baseunix,
  {$endif OSPOSIX}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.test,
  mormot.core.buffers,
  test.harness.utils,
  harness.dom.tree,
  harness.dom.store,
  harness.infra.store.orm,
  harness.infra.folder;

type
  TTestStore = class(TSynTestCase)
  protected
    procedure FillTree(t: TFileTree);
  published
    procedure Blobs;
    procedure Trees;
    procedure Reopen;
    procedure Corruption;
  end;

  TTestFolder = class(TSynTestCase)
  published
    procedure RoundTrip;
    procedure Temporary;
    procedure LinksAreNotFollowed;
    procedure SizeLimit;
  end;

implementation

{ TTestStore }

procedure TTestStore.FillTree(t: TFileTree);
begin
  t.Write('AGENTS.md', 'be careful');
  t.Write('copy.md', 'be careful');
  t.Write('bin/data', #0#1#2#255);
  t.Write('empty', '');
  t.Write(ACCENT_MD, 'accent');
end;

procedure TTestStore.Blobs;
var
  db: THarnessDatabase;
  repo: ITreeRepository;
  h: RawUtf8;
  s: RawByteString;
begin
  db := THarnessDatabase.Create('');
  try
    repo := db.Trees;
    h := repo.SaveBlob('abc');
    CheckEqual(h, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    CheckEqual(repo.SaveBlob('abc'), h);
    CheckEqual(repo.BlobCount, 1, 'deduplicated');
    Check(repo.LoadBlob(h, s));
    CheckEqual(s, 'abc');
    h := repo.SaveBlob('');
    Check(repo.LoadBlob(h, s), 'void content is a valid content');
    CheckEqual(s, '');
    h := repo.SaveBlob(#0#255#0);
    Check(repo.LoadBlob(h, s));
    CheckEqual(s, #0#255#0);
    Check(not repo.LoadBlob('unknown', s));
  finally
    repo := nil;
    db.Free;
  end;
end;

procedure TTestStore.Trees;
var
  db: THarnessDatabase;
  repo: ITreeRepository;
  t, r: TFileTree;
  h, h2: RawUtf8;
begin
  db := THarnessDatabase.Create('');
  t := TFileTree.Create;
  r := TFileTree.Create;
  try
    repo := db.Trees;
    FillTree(t);
    h := repo.SaveTree(t);
    CheckEqual(length(h), 64);
    CheckEqual(repo.SaveTree(t), h);
    CheckEqual(repo.BlobCount, 4, 'two files share the same content');
    r.Write('old', 'should be removed');
    Check(repo.LoadTree(h, r));
    Check(r.Equals(t));
    t.Write('copy.md', 'changed');
    h2 := repo.SaveTree(t);
    Check(h2 <> h);
    Check(repo.LoadTree(h, r));
    Check(not r.Equals(t), 'first version is still there');
    Check(not repo.LoadTree('unknown', r));
    t.Clear;
    h := repo.SaveTree(t);
    Check(repo.LoadTree(h, r), 'void tree');
    CheckEqual(r.Count, 0);
  finally
    repo := nil;
    r.Free;
    t.Free;
    db.Free;
  end;
end;

procedure TTestStore.Reopen;
var
  db: THarnessDatabase;
  t, r: TFileTree;
  h: RawUtf8;
  fn: TFileName;
begin
  fn := TemporaryFileName;
  t := TFileTree.Create;
  r := TFileTree.Create;
  try
    FillTree(t);
    db := THarnessDatabase.Create(fn);
    try
      h := db.Trees.SaveTree(t);
    finally
      db.Free;
    end;
    db := THarnessDatabase.Create(fn);
    try
      Check(db.Trees.LoadTree(h, r));
      Check(r.Equals(t));
    finally
      db.Free;
    end;
  finally
    r.Free;
    t.Free;
    DeleteFile(fn);
  end;
end;

procedure TTestStore.Corruption;
var
  db: THarnessDatabase;
  s: RawByteString;
  h: RawUtf8;
begin
  db := THarnessDatabase.Create('');
  try
    h := db.Trees.SaveBlob('genuine');
    Check(db.Orm.Execute('update FileBlob set Content=x''00'''));
    try
      db.Trees.LoadBlob(h, s);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EHarnessStore);
    end;
  finally
    db.Free;
  end;
end;

{ TTestFolder }

procedure TTestFolder.RoundTrip;
var
  t, r: TFileTree;
  dir: TFileName;
begin
  dir := NewTemporaryFolder;
  t := TFileTree.Create;
  r := TFileTree.Create;
  try
    t.Write('a/b/c.txt', 'deep');
    t.Write('empty', '');
    t.Write('.hidden/x', 'dot');
    t.Write(ACCENT_MD, 'accent');
    t.Write(KANJI_MD, 'outside of the ANSI code page');
    TreeToFolder(t, dir);
    FolderToTree(dir, r);
    CheckEqual(RawUtf8ArrayToCsv(r.Paths), RawUtf8ArrayToCsv(t.Paths));
    Check(r.Equals(t));
  finally
    r.Free;
    t.Free;
    Check(DeleteFolder(dir));
  end;
  Check(not DirectoryExists(dir));
end;

procedure TTestFolder.Temporary;
var
  a, b: TFileName;
begin
  a := NewTemporaryFolder;
  b := NewTemporaryFolder;
  Check(a <> b);
  Check(DirectoryExists(a));
  Check(DirectoryExists(b));
  Check(DeleteFolder(a));
  Check(DeleteFolder(b));
  Check(DeleteFolder(b), 'already deleted');
end;

procedure TTestFolder.LinksAreNotFollowed;
var
  outside, dir: TFileName;
  t: TFileTree;
begin
  outside := NewTemporaryFolder;
  dir := NewTemporaryFolder;
  t := TFileTree.Create;
  try
    FileFromString('secret', outside + 'secret.txt');
    FileFromString('mine', dir + 'mine.txt');
    {$ifdef OSWINDOWS}
    RunCommand('cmd /c mklink /J "' + dir + 'link" "' +
      ExcludeTrailingPathDelimiter(outside) + '" >nul');
    {$else}
    CheckEqual(fpSymlink(pointer(ExcludeTrailingPathDelimiter(outside)),
      pointer(dir + 'link')), 0);
    {$endif OSWINDOWS}
    Check(FileExists(dir + 'link' + PathDelim + 'secret.txt'), 'link created');
    FolderToTree(dir, t);
    CheckEqual(RawUtf8ArrayToCsv(t.Paths), 'mine.txt');
  finally
    t.Free;
    Check(DeleteFolder(dir));
    CheckEqual(StringFromFile(outside + 'secret.txt'), 'secret',
      'deletion did not follow the link');
    Check(DeleteFolder(outside));
  end;
end;

procedure TTestFolder.SizeLimit;
var
  dir: TFileName;
  t: TFileTree;
begin
  dir := NewTemporaryFolder;
  t := TFileTree.Create;
  try
    FileFromString('12345', dir + 'a');
    FileFromString('12345', dir + 'b');
    FolderToTree(dir, t, 10);
    CheckEqual(t.TotalSize, 10);
    t.Clear;
    t.Write('kept', 'x');
    try
      FolderToTree(dir, t, 9);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EFileTree);
    end;
    CheckEqual(RawUtf8ArrayToCsv(t.Paths), 'kept', 'untouched on error');
  finally
    t.Free;
    DeleteFolder(dir);
  end;
end;

end.
