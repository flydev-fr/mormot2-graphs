/// command line program improving the harness of some agents
// - part of the harness2-pascal project
program harness2;

{$I mormot.defines.inc}

{$ifdef OSWINDOWS}
  {$apptype console}
{$endif OSWINDOWS}

uses
  {$I mormot.uses.inc}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.db.raw.sqlite3.static,
  harness.dom.bench,
  harness.app.improve,
  harness.app.improve.result,
  harness.app.report,
  harness.infra.store.orm,
  harness.serv.demo,
  harness.serv.host;

type
  TProgram = class
  public
    procedure OnLog(const aText: RawUtf8);
    function Finish(var aResults: TTaskResultObjArray; aK: integer;
      const aExport: TFileName): integer;
    function Demo(aK: integer; const aExport: TFileName): integer;
    function Run(const aConfig, aExport: TFileName): integer;
  end;

procedure TProgram.OnLog(const aText: RawUtf8);
begin
  ConsoleWrite(aText, ccLightGray);
end;

function TProgram.Finish(var aResults: TTaskResultObjArray; aK: integer;
  const aExport: TFileName): integer;
var
  i: PtrInt;
begin
  result := 0;
  ConsoleWrite(#10'%', [RenderReport(aResults, aK)]);
  for i := 0 to high(aResults) do
    if not aResults[i].Succeeded then
      result := 1;
  if aExport <> '' then
  begin
    ExportResults(aResults, aExport);
    ConsoleWrite('Written to %', [aExport]);
  end;
end;

function TProgram.Demo(aK: integer; const aExport: TFileName): integer;
var
  db: THarnessDatabase;
  imp: TImprover;
  all: TTaskResultObjArray;
  i: PtrInt;
begin
  all := nil;
  imp := nil;
  db := THarnessDatabase.Create('');
  try
    imp := TImprover.Create(db.Flows, db.Trees, TDemoWorkbench.Create,
      TDemoProposer.Create);
    imp.K := aK;
    imp.OnLog := OnLog;
    all := imp.RunAll(imp.Streams);
    for i := 0 to high(all) do
      imp.Judge(all[i]);
    result := Finish(all, aK, aExport);
  finally
    ObjArrayClear(all);
    imp.Free;
    db.Free;
  end;
end;

function TProgram.Run(const aConfig, aExport: TFileName): integer;
var
  config: THarnessConfig;
  host: THarnessHost;
  all: TTaskResultObjArray;
begin
  all := nil;
  host := nil;
  config := THarnessConfig.Create;
  try
    config.FromJson(StringFromFile(aConfig));
    host := THarnessHost.Create(config, ExtractFilePath(ExpandFileName(NormalizeFileName(aConfig))));
    host.Improver.OnLog := OnLog;
    all := host.Run;
    result := Finish(all, config.K, aExport);
  finally
    ObjArrayClear(all);
    host.Free;
    config.Free;
  end;
end;

var
  prog: TProgram;
  command: RawUtf8;
  config, dest: TFileName;
  k: integer;
begin
  prog := TProgram.Create;
  try
    try
      with Executable.Command do
      begin
        command := ArgU(0, '"demo", or "run" followed by a JSON configuration file', false);
        if command = 'run' then
          config := ArgFile(1, 'JSON #configuration of the run command', false);
        k := Param('candidates', 1, '#number of candidates of the demo');
        dest := ParamS('export', 'write the results into this void #folder');
        if ConsoleHelpFailed('Improve the harness of some agents') then
          ExitCode := 2
        else if dest <> '' then
          CheckVoidFolder(dest); // before any execution
        if ExitCode <> 0 then
          exit;
        if command = 'demo' then
          ExitCode := prog.Demo(k, dest)
        else if command = 'run' then
          ExitCode := prog.Run(config, dest)
        else
        begin
          ConsoleWrite('Unknown command "%"', [command], ccLightRed);
          ExitCode := 2;
        end;
      end;
    except
      on E: Exception do
      begin
        ConsoleWrite('%: %', [E, E.Message], ccLightRed);
        ExitCode := 3;
      end;
    end;
  finally
    prog.Free;
  end;
end.
