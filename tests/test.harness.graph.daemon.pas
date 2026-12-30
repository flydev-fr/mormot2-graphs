/// regression tests of the daemon, and its configuration
unit test.harness.graph.daemon;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.infra.http,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.app.secrets,
  harness.infra.mail,
  harness.serv.remote.client,
  harness.serv.daemon,
  harness.infra.store.orm,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// the daemon, and its configuration
  TTestGraphDaemon = class(TGraphTest)
  published
    procedure Daemon;
    procedure Rekey;
  end;


implementation

{ TTestGraphDaemon }

procedure TTestGraphDaemon.Daemon;
var
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  client: TGraphClient;
  svc: IGraphService;
  secrets: ISecretStore;
  port: THttpPort;
  http: IHttpPort;
  call: THttpCall;
  reply: THttpReply;
  g: TGraphDef;
  run, catalog: variant;
  kinds: RawUtf8;
  id: Int64;
  i: integer;
  name: TFileName;
begin
  secrets := TFakeSecrets.Create;
  d := nil;
  client := nil;
  config := TGraphDaemonConfig.Create;
  g := TGraphDef.Create;
  try
    // a configuration file, with what it does not say
    name := Executable.ProgramFilePath + 'graphd.test.json';
    FileFromString('{"Database":"","Port":18922,"User":"me",' +
      '"PasswordEnv":"EDITOR_PW","WebhookPort":18923,"MaxRuns":2,' +
      '"SecretsKeyEnv":"EDITOR_PW",' +
      '"Reach":"selection","Allowed":["127.0.0.1:18923"]}', name);
    LoadDaemonConfig(config, name);
    DeleteFile(name);
    CheckEqual(config.Listen, '127.0.0.1');
    CheckEqual(config.WebhookListen, '127.0.0.1');
    CheckEqual(config.Port, 18922);
    CheckEqual(length(config.Allowed), 1);
    // editors without a password are refused before anything starts
    config.PasswordEnv := 'NOT_SET_ANYWHERE';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets).Free;
      Check(false, 'no password');
    except
      on EGraphDaemon do
        ;
    end;
    config.PasswordEnv := 'EDITOR_PW';
    // a folder of models gives agents, with no other provider
    config.Models := 'graphd.nomodels';
    try
      TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets).Free;
      Check(false, 'no such folder');
    except
      on EGraphDaemon do
        ;
    end;
    name := Executable.ProgramFilePath + 'graphd.models';
    ForceDirectories(name);
    FileFromString('x', name + PathDelim + 'tiny.gguf');
    config.Models := 'graphd.models';
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
    try
      Check(PosEx('"id":"agent"', VariantSaveJson(d.Service.Catalog)) > 0);
      CheckEqual(VariantSaveJson(d.Service.FieldChoices('agent', 'localModel',
        _JsonFast('{}'))), '[{"value":"tiny.gguf","text":"tiny.gguf"}]');
    finally
      FreeAndNil(d);
      DirectoryDelete(name, FILES_ALL, false);
    end;
    config.Models := '';
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath, secrets);
    // no model, no folder, no mail server: their kinds are not there
    catalog := d.Service.Catalog;
    kinds := ' ';
    for i := 0 to _Safe(catalog)^.Count - 1 do
      kinds := kinds + _Safe(_Safe(catalog)^.Values[i])^.U['id'] + ' ';
    Check(PosEx(' http.request ', kinds) > 0);
    Check(PosEx(' graph.run ', kinds) > 0);
    Check(PosEx(' approval ', kinds) > 0);
    // with no provider of its own, each agent names its provider and its key
    Check(PosEx(' agent ', kinds) > 0);
    Check(PosEx(' file.write ', kinds) = 0);
    if GetEnvironmentVariable(SMTP_ENV_HOST) = '' then
      Check(PosEx(' email.send ', kinds) = 0);
    Check(PosEx('http.request, ', d.Describe) > 0, d.Describe);
    CheckEqual(d.Recovered, 0);
    // an editor draws a graph which calls its own webhook
    client := TGraphClient.Create('127.0.0.1', 18922, 'me',
      'a long enough password');
    svc := client.Service;
    // a credential is stored and listed from far away, never given back
    svc.SetCredential('far', '{"kind":"bearer","token":"tok-far-1"}', 'example.org');
    CheckEqual(VariantSaveJson(svc.Credentials),
      '[{"name":"far","hosts":"example.org","kind":"bearer"}]');
    Check(svc.RemoveCredential('far'));
    CheckEqual(_Safe(svc.Credentials)^.Count, 0);
    g.AddNode('hook', 'trigger.webhook', '{"path":"in","secret":"TOKEN_X"}');
    g.AddNode('e', 'compose', '{"value":"{\"got\":\"{{in.body.n}}\"}"}');
    g.AddLink('hook', 'out', 'e', 'in');
    svc.Save('target', g.ToVariant);
    svc.Activate('target', true);
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request',
      '{"method":"POST","url":"http://127.0.0.1:18923/hook/target/in",' +
      '"auth":"header","authHeader":"X-Webhook-Secret","secret":"TOKEN_X",' +
      '"body":"{\"n\":7}"}');
    g.AddLink('t', 'out', 'call', 'in');
    CheckEqual(RawUtf8ArrayToCsv(svc.Validate(g.ToVariant)), '');
    svc.Save('caller', g.ToVariant);
    id := svc.Start('caller', run, 0);
    for i := 1 to 200 do
    begin
      run := svc.Run(id);
      if _Safe(run)^.U['state'] <> 'running' then
        break;
      SleepHiRes(25);
    end;
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    // the webhook started the other graph, with what was sent
    id := 0;
    for i := 1 to 200 do
    begin
      run := svc.Runs('target', 10);
      if _Safe(run)^.Count = 1 then
      begin
        id := _Safe(_Safe(run)^.Values[0])^.I['id'];
        run := svc.Run(id);
        if _Safe(run)^.U['state'] <> 'running' then
          break;
      end;
      SleepHiRes(25);
    end;
    Check(id <> 0);
    CheckEqual(_Safe(run)^.U['state'], 'completed');
    Check(PosEx('"got":7', VariantSaveJson(run)) > 0, VariantSaveJson(run));
    // the secret is nowhere in what an editor can read
    Check(PosEx('s3cr3t', VariantSaveJson(svc.Run(id))) = 0);
    Check(PosEx('s3cr3t', VariantSaveJson(svc.Events(id, 0))) = 0);
    // a server which is not allowed is not called
    port := THttpPort.Create(5000);
    http := port;
    port.Reach := hrAll;
    call.Method := 'POST';
    call.Url := 'http://127.0.0.1:18923/hook/target/in';
    call.Headers := 'X-Webhook-Secret: wrong';
    http.Call(call, reply);
    CheckEqual(reply.Status, 403);
    d.Idle;
  finally
    svc := nil;
    client.Free;
    d.Free;
    g.Free;
    config.Free;
  end;
end;

procedure TTestGraphDaemon.Rekey;
const
  OLD_KEY = 'the first master key 0123';
  NEW_KEY = 'another master key 4567';
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  value, json: SpiUtf8;
  hosts: RawUtf8;
  raw: RawByteString;

  procedure Reopen(const aKey: RawUtf8);
  begin
    keep := nil;
    vault := TStoredSecrets.Create(fDb.Graphs, aKey, nil);
    keep := vault;
  end;

begin
  fDb := THarnessDatabase.Create('');
  try
    Reopen(OLD_KEY);
    vault.Put('API_KEY', 'value-one', '');
    vault.Put('BOUND', 'value-two', 'api.example.org');
    vault.PutCredential('mail', '{"kind":"bearer","token":"tok-777"}',
      'mail.example.org');
    // what makes no sense changes nothing
    try
      vault.Rekey('short');
      Check(false, 'short');
    except
      on EGraph do
        ;
    end;
    try
      vault.Rekey(OLD_KEY);
      Check(false, 'the same');
    except
      on EGraph do
        ;
    end;
    CheckEqual(vault.Rekey(NEW_KEY), 3);
    // this process goes on with the new key
    Check(vault.Get('API_KEY', value, nil));
    CheckEqual(value, 'value-one');
    vault.Put('LATER', 'value-three', '');
    // another process needs the new key: the old one reads nothing
    Reopen(OLD_KEY);
    Check(not vault.Get('API_KEY', value, nil));
    Check(not vault.GetCredential('mail', json, hosts));
    Reopen(NEW_KEY);
    Check(vault.Get('API_KEY', value, nil));
    CheckEqual(value, 'value-one');
    Check(vault.Get('BOUND', value, @hosts));
    CheckEqual(value, 'value-two');
    CheckEqual(hosts, 'api.example.org', 'its servers are still sealed with it');
    Check(vault.Get('LATER', value, nil));
    CheckEqual(value, 'value-three');
    Check(vault.GetCredential('mail', json, hosts));
    Check(PosEx('tok-777', json) > 0);
    CheckEqual(hosts, 'mail.example.org');
    // one row which the present key can not read: nothing is changed
    Check(fDb.Graphs.LoadSecret('BOUND', raw));
    raw[length(raw)] := AnsiChar(ord(raw[length(raw)]) xor 1);
    fDb.Graphs.SaveSecret('BOUND', raw);
    try
      vault.Rekey(OLD_KEY);
      Check(false, 'a row which is not read');
    except
      on E: EGraph do
        Check(PosEx('nothing was changed', StringToUtf8(E.Message)) > 0);
    end;
    Reopen(NEW_KEY);
    Check(vault.Get('API_KEY', value, nil), 'still the key which was there');
    CheckEqual(value, 'value-one');
    // without a key there is nothing to change
    Reopen('');
    try
      vault.Rekey(NEW_KEY);
      Check(false, 'no key');
    except
      on EGraph do
        ;
    end;
    keep := nil;
  finally
    FillZero(value);
    FillZero(json);
    FreeAndNil(fDb);
  end;
end;

end.
