/// regression tests for harness.dom.tree
unit test.harness.tree;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.test,
  mormot.core.buffers,
  test.harness.utils,
  harness.dom.tree;

type
  TTestTree = class(TSynTestCase)
  published
    procedure PathRules;
    procedure ReadWriteDelete;
    procedure Collisions;
    procedure Ordering;
    procedure Fingerprints;
  end;

implementation

procedure TTestTree.PathRules;

  procedure Good(const path, expected: RawUtf8);
  var
    norm: RawUtf8;
  begin
    Check(TryNormalizeTreePath(path, norm), string(path));
    CheckEqual(norm, expected);
  end;

  procedure Bad(const path: RawUtf8);
  var
    norm: RawUtf8;
  begin
    Check(not TryNormalizeTreePath(path, norm), string(path));
    CheckEqual(norm, '');
  end;

begin
  Good('a.txt', 'a.txt');
  Good('a\b\c.txt', 'a/b/c.txt');
  Good('./a/b', 'a/b');
  Good('.opencode/skills/x/SKILL.md', '.opencode/skills/x/SKILL.md');
  Good(ACCENT_MD, ACCENT_MD);
  Bad('');
  Bad('.');
  Bad('/etc/passwd');
  Bad('\\server\share');
  Bad('C:\windows');
  Bad('a/../b');
  Bad('../b');
  Bad('..\b');
  Bad('a//b');
  Bad('a/');
  Bad('a/./b');
  Bad('a:stream');
  Bad('a'#0'b');
  Bad('a'#10'b');
  Bad('a/b.');
  Bad('a /b');
  Bad('NUL');
  Bad('x/com1.txt');
  Bad('a*b');
  Bad(RawUtf8(HexToBin('61FF')));
end;

procedure TTestTree.ReadWriteDelete;
var
  t, c: TFileTree;
  s: RawByteString;
begin
  t := TFileTree.Create;
  try
    CheckEqual(t.Count, 0);
    Check(not t.Read('a.txt', s));
    t.Write('b/c.txt', 'one');
    t.Write('a.txt', '');
    t.Write('b\c.txt', 'two');
    CheckEqual(t.Count, 2);
    Check(t.Read('b/c.txt', s));
    CheckEqual(s, 'two');
    Check(t.Read('a.txt', s), 'empty file');
    CheckEqual(s, '');
    CheckEqual(t.TotalSize, 3);
    c := t.Clone;
    try
      Check(c.Equals(t));
      Check(c.Delete('a.txt'));
      Check(not c.Delete('a.txt'));
      Check(not c.Equals(t));
      CheckEqual(t.Count, 2, 'clone is independent');
      c.Assign(t);
      Check(c.Equals(t));
    finally
      c.Free;
    end;
    Check(not t.Read('../a.txt', s));
    try
      t.Write('../a.txt', 'x');
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EFileTree);
    end;
    t.Clear;
    CheckEqual(t.Count, 0);
  finally
    t.Free;
  end;
end;

procedure TTestTree.Collisions;
var
  t: TFileTree;

  procedure Refused(const path: RawUtf8);
  begin
    try
      t.Write(path, 'x');
      Check(false, string(path));
    except
      on E: Exception do
        Check(E.ClassType = EFileTree);
    end;
  end;

begin
  t := TFileTree.Create;
  try
    t.Write('Dir/File.txt', 'x');
    Refused('dir/file.TXT');     // same file on Windows and macOS
    Refused('Dir');              // file over folder
    Refused('Dir/File.txt/sub'); // folder over file
    Refused('dir/other.txt');    // same folder with another casing
    t.Write('Dir/other.txt', 'x');
    CheckEqual(t.Count, 2);
  finally
    t.Free;
  end;
end;

procedure TTestTree.Ordering;
var
  t: TFileTree;
begin
  t := TFileTree.Create;
  try
    t.Write('b', '');
    t.Write('a.txt', '');
    t.Write('a/z', '');
    t.Write('Z', '');
    // folder components are compared one by one, as Python pathlib does
    CheckEqual(RawUtf8ArrayToCsv(t.Paths), 'Z,a/z,a.txt,b');
    CheckEqual(RawUtf8ArrayToCsv(t.Paths('a')), 'a/z');
    CheckEqual(RawUtf8ArrayToCsv(t.Paths('a/')), 'a/z');
    CheckEqual(length(t.Paths('nope')), 0);
  finally
    t.Free;
  end;
end;

procedure TTestTree.Fingerprints;
var
  t: TFileTree;
begin
  t := TFileTree.Create;
  try
    // reference values computed by tests/fixtures/fingerprint.py
    CheckEqual(TreeFingerprint(nil), 'base');
    CheckEqual(TreeFingerprint(t), 'da39a3ee5e6b4b0d');
    t.Write('a.txt', 'hello');
    t.Write('a/b.txt', #0#1#$FF);
    t.Write(ACCENT_MD, '');
    CheckEqual(TreeFingerprint(t), 'bdd48a33eb3f11d7');
    t.Write('a/__pycache__/x.pyc', 'ignored');
    t.Write('y.pyc', 'ignored');
    t.Write('.DS_Store', 'ignored');
    t.Write('.adapt_complete', 'ignored');
    CheckEqual(TreeFingerprint(t), 'bdd48a33eb3f11d7');
    CheckEqual(InputsFingerprint('do it', nil), '3f2962346a453c94');
    t.Delete('.adapt_complete');
    CheckEqual(InputsFingerprint('do it', t), 'd92934cade278bf1');
  finally
    t.Free;
  end;
end;

end.
