/// syntax check of the python scripts of a harness
// - part of the harness2-pascal project
unit harness.infra.python;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.text;

type
  /// compile some scripts, without executing them
  // - thread-safe if the runner is
  TPythonCheck = class(TSynPersistent)
  protected
    fProcess: IProcessRunner;
  public
    constructor Create(const aProcess: IProcessRunner); reintroduce;
    /// check if python is available on this computer
    function Available: boolean;
    /// match TOnCheckScript: returns '' or an error message
    function Check(const aPath, aSource: RawUtf8): RawUtf8;
  end;


implementation

const
  PYTHON = {$ifdef OSWINDOWS} 'python' {$else} 'python3' {$endif};
  CHECK_TIMEOUT_MS = 30000;

constructor TPythonCheck.Create(const aProcess: IProcessRunner);
begin
  inherited Create;
  fProcess := aProcess;
end;

function TPythonCheck.Available: boolean;
begin
  result := Check('', 'pass') = '';
end;

function TPythonCheck.Check(const aPath, aSource: RawUtf8): RawUtf8;
var
  tree: TFileTree;
  r: TProcessResult;
  lines: TRawUtf8DynArray;
begin
  result := '';
  tree := TFileTree.Create;
  try
    // -I does not import anything from the current folder
    tree.Write('source.txt', aSource);
    r := fProcess.Run(PYTHON + ' -I -X utf8 -c "compile(open(''source.txt'',' +
      '''rb'').read(), ''script'', ''exec'')"', tree, CHECK_TIMEOUT_MS, nil);
    if (r.State = psExited) and
       (r.ExitCode = 0) then
      exit;
    result := 'python could not check this script';
    lines := SplitLines(TrimU(r.Output), {keepends=}false);
    if (r.State = psExited) and
       (lines <> nil) then
      result := lines[high(lines)];
  finally
    tree.Free;
  end;
end;

end.
