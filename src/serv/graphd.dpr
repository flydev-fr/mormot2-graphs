/// server which stores, executes and publishes the graphs of nodes
// - part of the mormot2-graphs project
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
  mormot.core.log,
  mormot.db.raw.sqlite3.static,
  harness.dom.graph.ports,
  harness.app.graph,
  harness.app.secrets,
  harness.serv.remote,
  harness.serv.daemon;

var
  config: TGraphDaemonConfig;
  daemon: TGraphDaemon;
  name: TFileName;
  rekey, hashOf, passwordEnv: string;
  password: SpiUtf8;
  fresh: TGraphDaemonConfig;
  own: ISecretStore;
  age, now: TUnixTime;
  ticks: integer;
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
        hashOf := ParamS('hash', 'write what to keep of the password of this ' +
          '#user as its PasswordHash, then stop');
        passwordEnv := ParamS('password', 'the #environment variable which has ' +
          'the password for /hash');
        if ConsoleHelpFailed('Store, execute and publish graphs of nodes') then
        begin
          ExitCode := 2;
          exit;
        end;
      end;
      name := ExpandFileName(NormalizeFileName(name));
      if hashOf <> '' then
      begin
        own := TEnvSecrets.Create('');
        if not own.Get(StringToUtf8(passwordEnv), password) then
          raise EGraphDaemon.CreateUtf8('/password should name an ' +
            'environment variable which has the password of %', [hashOf]);
        try
          ConsoleWrite(GraphPasswordHash(StringToUtf8(hashOf), password));
        finally
          FillZero(password);
        end;
        exit;
      end;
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
      if config.Log <> '' then
        with TSynLog.Family do
        begin
          // what failed and why, never what a request carries
          DestinationPath := EnsureDirectoryExists(
            ExtractFilePath(name) + Utf8ToString(config.Log));
          PerThreadLog := ptIdentifiedInOneFile;
          RotateFileCount := 4;
          RotateFileSizeKB := 2048;
          Level := [sllException, sllExceptionOS, sllError, sllWarning,
            sllLastError];
        end;
      daemon := TGraphDaemon.Create(config, ExtractFilePath(name));
      age := FileAgeToUnixTimeUtc(name);
      ticks := 0;
      if config.Log <> '' then
        TSynLog.Add.Log(sllWarning, 'graphd starts: %', [daemon.Describe]);
      ConsoleWrite(daemon.Describe);
      if config.Port <> 0 then
        ConsoleWrite('Editors: %:% as %', [config.Listen, config.Port,
          config.User]);
      if config.WebhookPort <> 0 then
        ConsoleWrite('Webhooks: %:%', [config.WebhookListen,
          config.WebhookPort]);
      if daemon.OAuth <> nil then
        ConsoleWrite('Agents which sign in: % (% tools, %), listened to on %',
          [daemon.OAuth.Address, daemon.Mcp.ToolCount, config.McpScopes,
          daemon.Mcp.Url])
      else if daemon.Mcp <> nil then
        if config.McpTokenFile = '' then
          ConsoleWrite('Agents of this computer: % (% tools, any program may ' +
            'call them, %)', [daemon.Mcp.Url, daemon.Mcp.ToolCount,
            config.McpScopes])
        else
          ConsoleWrite('Agents of this computer: % (% tools, for who has the ' +
            'token of %, %)', [daemon.Mcp.Url, daemon.Mcp.ToolCount,
            config.McpTokenFile, config.McpScopes]);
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
        // the users of a configuration which was written again
        inc(ticks);
        if ((config.Port = 0) and
            (daemon.OAuth = nil)) or
           (ticks mod 10 <> 0) then
          continue;
        now := FileAgeToUnixTimeUtc(name);
        if (now = 0) or
           (now = age) then
          continue;
        age := now;
        fresh := TGraphDaemonConfig.Create;
        try
          try
            LoadDaemonConfig(fresh, name);
            ConsoleWrite('The configuration changed: % users now, who log ' +
              'in again', [daemon.SetUsers(fresh)]);
          except
            on E: Exception do
              ConsoleWrite('The configuration changed, and its users were ' +
                'not taken: %', [E.Message], ccLightRed);
          end;
        finally
          fresh.Free;
        end;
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
