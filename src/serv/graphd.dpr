/// server which stores, executes and publishes the graphs of nodes
// - part of the harness2-pascal project
program graphd;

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
  mormot.db.raw.sqlite3.static,
  harness.serv.daemon;

var
  config: TGraphDaemonConfig;
  daemon: TGraphDaemon;
  name: TFileName;
  rekey: string;
begin
  daemon := nil;
  config := TGraphDaemonConfig.Create;
  try
    try
      with Executable.Command do
      begin
        name := ArgFile(0, 'JSON #configuration of the server', false);
        rekey := ParamS('rekey', 'seal the stored secrets with the key of this ' +
          '#environment variable, then stop');
        if ConsoleHelpFailed('Store, execute and publish graphs of nodes') then
        begin
          ExitCode := 2;
          exit;
        end;
      end;
      name := ExpandFileName(NormalizeFileName(name));
      LoadDaemonConfig(config, name);
      if rekey <> '' then
      begin
        ConsoleWrite('% stored secrets and credentials now need the key of %',
          [RekeyDaemonSecrets(config, ExtractFilePath(name),
            StringToUtf8(rekey)), rekey]);
        ConsoleWrite('Let SecretsKeyEnv name it, or give its value to %',
          [config.SecretsKeyEnv]);
        exit;
      end;
      daemon := TGraphDaemon.Create(config, ExtractFilePath(name));
      ConsoleWrite(daemon.Describe);
      if config.Port <> 0 then
        ConsoleWrite('Editors: %:% as %', [config.Listen, config.Port,
          config.User]);
      if config.WebhookPort <> 0 then
        ConsoleWrite('Webhooks: %:%', [config.WebhookListen,
          config.WebhookPort]);
      {$ifdef OSWINDOWS}
      ConsoleWrite('Enter to stop');
      while not ConsoleKeyPressed(13) do
      {$else}
      ConsoleWrite('Ctrl+C to stop');
      SynDaemonIntercept;
      while SynDaemonTerminated = 0 do
      {$endif OSWINDOWS}
      begin
        SleepHiRes(200);
        daemon.Idle;
      end;
      ConsoleWrite('Stopping: the runs which are executed end first');
    except
      on E: Exception do
      begin
        ConsoleWrite('%: %', [E, E.Message], ccLightRed);
        ExitCode := 3;
      end;
    end;
  finally
    daemon.Free;
    config.Free;
  end;
end.
