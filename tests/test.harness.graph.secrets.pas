/// regression tests of secrets, credentials and consents
unit test.harness.graph.secrets;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.variants,
  mormot.crypt.core,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.nodes,
  harness.app.secrets,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// secrets, credentials and consents
  TTestGraphSecrets = class(TGraphTest)
  published
    procedure Vault;
    procedure BoundSecrets;
    procedure Credentials;
    procedure Consent;
    procedure CredentialEdit;
  end;


implementation

{ TTestGraphSecrets }

procedure TTestGraphSecrets.Vault;
var
  env: ISecretStore;
  vault, other: TStoredSecrets;
  keep, keepOther: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  value: SpiUtf8;
  one, two: RawByteString;
  run, input: variant;
  id: Int64;
begin
  env := TFakeSecrets.Create;
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    Check(IsSecretName('GMAIL_TOKEN-2.a'));
    Check(not IsSecretName(''));
    Check(not IsSecretName('a b'));
    Check(not IsSecretName(SECRETS_SALT));
    // a short key is refused
    try
      TStoredSecrets.Create(fDb.Graphs, 'short', env).Free;
      Check(false, 'short key');
    except
      on EGraph do
        ;
    end;
    // without a vault nothing is stored
    CheckEqual(length(svc.SecretNames), 0);
    try
      svc.SetSecret('API', 'v');
      Check(false, 'no vault');
    except
      on EGraph do
        ;
    end;
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', env);
    keep := vault;
    impl.UseVault(vault);
    Check(vault.Writable);
    // stored, listed by name, read by the nodes only
    svc.SetSecret('API', 'k-12345');
    svc.SetSecret('OTHER', 'k-12345');
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API,OTHER');
    Check(vault.Get('API', value));
    CheckEqual(value, 'k-12345');
    // what is not stored is asked to the environment
    Check(vault.Get('TOKEN_X', value));
    CheckEqual(value, 's3cr3t');
    Check(not vault.Get('NOTHING', value));
    // the database has no value, and the same value is not stored twice alike
    Check(fDb.Graphs.LoadSecret('API', one));
    Check(fDb.Graphs.LoadSecret('OTHER', two));
    Check(PosEx('k-12345', one) = 0);
    Check(one <> two);
    Check(length(one) > length('k-12345'));
    // a stored value does not work under another name
    fDb.Graphs.SaveSecret('OTHER', one);
    Check(not vault.Get('OTHER', value));
    CheckEqual(value, '');
    // nor with another key
    other := TStoredSecrets.Create(fDb.Graphs, 'another master key, as long', nil);
    keepOther := other;
    Check(not other.Get('API', value));
    CheckEqual(value, '');
    keepOther := nil;
    // refused names and values
    try
      svc.SetSecret('a b', 'v');
      Check(false, 'name');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecret('VOID', '');
      Check(false, 'void');
    except
      on EGraph do
        ;
    end;
    // replaced, then used by a node
    svc.SetSecret('API', 'k-67890');
    Check(vault.Get('API', value));
    CheckEqual(value, 'k-67890');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request',
      '{"url":"https://api.example.org/x","auth":"bearer","secret":"API"}');
    g.AddLink('t', 'out', 'call', 'in');
    svc.Save('call', g.ToVariant);
    id := svc.Start('call', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(length(http.Calls), 1);
    if length(http.Calls) = 1 then
      Check(PosEx('Authorization: Bearer k-67890', http.Calls[0].Headers) > 0,
        'the node has the value');
    Check(PosEx('k-67890', VariantSaveJson(run)) = 0);
    Check(PosEx('k-67890', VariantSaveJson(svc.Events(id, 0))) = 0);
    // a token is asked once from the refresh token, then used again
    svc.SetSecret('G_SECRET', 'client-s3cret');
    svc.SetSecret('G_REFRESH', 'refresh-t0ken');
    http.TokenStatus := 200;
    http.TokenBody := '{"access_token":"at-1","expires_in":3600}';
    g.Nodes[1].Params := _JsonFast('{"url":"https://api.example.org/mail",' +
      '"auth":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me.apps","clientSecret":"G_SECRET",' +
      '"refreshToken":"G_REFRESH","scope":"mail.send"}');
    svc.Save('oauth', g.ToVariant);
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'completed', VariantSaveJson(run));
    CheckEqual(length(http.Calls), 3);
    if length(http.Calls) = 3 then
    begin
      CheckEqual(http.Calls[1].Url, 'https://auth.example.org/token');
      CheckEqual(http.Calls[1].Body, 'grant_type=refresh_token&refresh_token=' +
        'refresh-t0ken&client_id=me.apps&client_secret=client-s3cret&' +
        'scope=mail.send');
      Check(PosEx('Authorization: Bearer at-1', http.Calls[2].Headers) > 0);
    end;
    Check(PosEx('at-1', VariantSaveJson(run)) = 0);
    Check(PosEx('refresh-t0ken', VariantSaveJson(run)) = 0);
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(length(http.Calls), 4, 'the token is kept');
    // a token refused before its time is asked again, once
    http.TokenBody := '{"access_token":"at-2","expires_in":3600}';
    http.Refuse := 1;
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    CheckEqual(_Safe(svc.Run(id))^.U['state'], 'completed');
    CheckEqual(length(http.Calls), 7);
    if length(http.Calls) = 7 then
      Check(PosEx('Authorization: Bearer at-2', http.Calls[6].Headers) > 0);
    // what the server of the tokens refuses is said, without the secrets
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","error_description":' +
      '"dEsc-77 is what a server writes","echo":"refresh-t0ken"}';
    http.Refuse := 1;
    id := svc.Start('oauth', input, 0);
    Check(impl.WaitFor(id, 10000));
    run := svc.Run(id);
    CheckEqual(_Safe(run)^.U['state'], 'failed');
    Check(PosEx('returned 400 invalid_grant', VariantSaveJson(run)) > 0,
      VariantSaveJson(run));
    // its code is one of the standard, and its sentence is never repeated
    Check(PosEx('dEsc-77', VariantSaveJson(run)) = 0);
    Check(PosEx('dEsc-77', VariantSaveJson(svc.Events(id, 0))) = 0);
    Check(PosEx('refresh-t0ken', VariantSaveJson(run)) = 0);
    svc.RemoveSecret('G_SECRET');
    svc.RemoveSecret('G_REFRESH');
    // removed
    Check(svc.RemoveSecret('API'));
    Check(not svc.RemoveSecret('API'));
    Check(not svc.RemoveSecret(SECRETS_SALT));
    Check(not vault.Get('API', value));
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'OTHER');
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSecrets.BoundSecrets;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  value: SpiUtf8;
  hosts, host, hport: RawUtf8;
  stored: RawByteString;
  input: variant;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('bound', g.ToVariant);
    id := svc.Start('bound', input, 0);
    Check(impl.WaitFor(id, 10000));
    res := svc.Run(id);
    result := VariantSaveJson(res);
    Check(PosEx('k-12345', result) = 0, 'no value in a run');
    Check(PosEx('k-12345', VariantSaveJson(svc.Events(id, 0))) = 0);
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed ' + result
    else
      result := 'completed';
  end;

  procedure Refused(const aParams: RawUtf8);
  var
    before: integer;
    said: RawUtf8;
  begin
    before := length(http.Calls);
    said := Call(aParams);
    Check(PosEx('may not be sent to', said) > 0, said);
    CheckEqual(length(http.Calls), before, aParams);
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"at-9","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // the server of an URL, as the one who calls it will see it
    Check(UrlServer('https://Api.Example.org/x?y', host, hport));
    CheckEqual(host, 'api.example.org');
    CheckEqual(hport, '443');
    Check(UrlServer('http://localhost:8080', host, hport));
    CheckEqual(host, 'localhost');
    CheckEqual(hport, '8080');
    Check(not UrlServer('https://api.example.org@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org#@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org?@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org\@evil.test/x', host, hport));
    Check(not UrlServer('https://api.example.org:44x/', host, hport));
    Check(not UrlServer('ftp://api.example.org/', host, hport));
    Check(not UrlServer('https:///x', host, hport));
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetSecretFor('API', 'k-12345',
      ' Api.Example.org , *.trusted.test,local.test:8443');
    CheckEqual(svc.SecretHosts('API'),
      'api.example.org,*.trusted.test,local.test:8443');
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API');
    Check(vault.Get('API', value, @hosts));
    CheckEqual(value, 'k-12345');
    CheckEqual(hosts, 'api.example.org,*.trusted.test,local.test:8443');
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request');
    g.AddLink('t', 'out', 'call', 'in');
    // sent to its servers
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"bearer",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(Call('{"url":"https://a.b.trusted.test/x","auth":"header",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(Call('{"url":"https://local.test:8443/x","auth":"basic",' +
      '"secret":"API"}'), 'completed');
    CheckEqual(length(http.Calls), 3);
    // and to no other
    Refused('{"url":"https://evil.test/x","auth":"bearer","secret":"API"}');
    Refused('{"url":"https://trusted.test.evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://local.test/x","auth":"bearer","secret":"API"}');
    Refused('{"url":"https://api.example.org@evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://api.example.org#@evil.test/x","auth":"bearer",' +
      '"secret":"API"}');
    Refused('{"url":"https://evil.test/x","auth":"header","authHeader":"X-K",' +
      '"secret":"API"}');
    // the token it gives is not sent elsewhere either
    Refused('{"url":"https://evil.test/mail","auth":"oauth2",' +
      '"tokenUrl":"https://api.example.org/token","clientId":"me",' +
      '"clientSecret":"API"}');
    Refused('{"url":"https://api.example.org/mail","auth":"oauth2",' +
      '"tokenUrl":"https://evil.test/token","clientId":"me",' +
      '"refreshToken":"API"}');
    CheckEqual(Call('{"url":"https://x.trusted.test/mail","auth":"oauth2",' +
      '"tokenUrl":"https://api.example.org/token","clientId":"me",' +
      '"clientSecret":"API"}'), 'completed');
    // its servers are not a secret, but they can not be changed in the database
    Check(fDb.Graphs.LoadSecret('API#hosts', stored));
    fDb.Graphs.SaveSecret('API#hosts', 'evil.test');
    Check(not vault.Get('API', value, @hosts));
    CheckEqual(value, '');
    fDb.Graphs.DeleteSecret('API#hosts');
    Check(not vault.Get('API', value));
    fDb.Graphs.SaveSecret('API#hosts', stored);
    Check(vault.Get('API', value));
    // refused servers
    try
      svc.SetSecretFor('BAD', 'v-12345', 'https://api.example.org');
      Check(false, 'an address');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', '*');
      Check(false, 'any');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', '*.');
      Check(false, 'any domain');
    except
      on EGraph do
        ;
    end;
    try
      svc.SetSecretFor('BAD', 'v-12345', 'a b');
      Check(false, 'a space');
    except
      on EGraph do
        ;
    end;
    CheckEqual(RawUtf8ArrayToCsv(svc.SecretNames), 'API');
    // written again without servers, it may go anywhere as before
    svc.SetSecret('API', 'k-12345');
    CheckEqual(svc.SecretHosts('API'), '');
    Check(not fDb.Graphs.LoadSecret('API#hosts', stored));
    CheckEqual(Call('{"url":"https://evil.test/x","auth":"bearer",' +
      '"secret":"API"}'), 'completed');
    // removed with its servers
    svc.SetSecretFor('API', 'k-12345', 'api.example.org');
    Check(svc.RemoveSecret('API'));
    Check(not fDb.Graphs.LoadSecret('API#hosts', stored));
    CheckEqual(svc.SecretHosts('API'), '');
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSecrets.Credentials;
var
  vault, again: TStoredSecrets;
  keep, keepAgain: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  g: TGraphDef;
  json: SpiUtf8;
  hosts, said: RawUtf8;
  stored: RawByteString;
  list, input: variant;
  one: PDocVariantData;
  last: RawUtf8;

  function Call(const aParams: RawUtf8): RawUtf8;
  var
    id: Int64;
    res: variant;
    all: RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    svc.Save('cred', g.ToVariant);
    id := svc.Start('cred', input, 0);
    Check(impl.WaitFor(id, 10000));
    res := svc.Run(id);
    last := VariantSaveJson(res);
    all := last + VariantSaveJson(svc.Events(id, 0));
    Check(PosEx('s3cret', all) = 0, 'no secret of a client');
    Check(PosEx('refresh-', all) = 0, 'no refresh token');
    Check(PosEx('at-', all) = 0, 'no token');
    Check(PosEx('k3y9z', all) = 0, 'no key');
    if _Safe(res)^.U['state'] <> 'completed' then
      result := 'failed ' + last
    else
      result := 'completed';
  end;

  procedure Refused(const aName: RawUtf8; const aFields: SpiUtf8;
    const aHosts: RawUtf8);
  begin
    try
      svc.SetCredential(aName, aFields, aHosts);
      Check(false, aFields);
    except
      on EGraph do
        ;
    end;
  end;

  function Sent(aCall: PtrInt): RawUtf8;
  begin
    result := '';
    if aCall < length(http.Calls) then
      result := http.Calls[aCall].Headers + #13#10 + http.Calls[aCall].Body;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  http.TokenBody := '{"access_token":"at-1","expires_in":3600}';
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  g := TGraphDef.Create;
  try
    // without a vault nothing is stored
    CheckEqual(_Safe(svc.Credentials)^.Count, 0);
    Refused('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('gmail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"clientSecret":"client-s3cret","refreshToken":"refresh-1",' +
      '"scope":"mail.send"}', 'Api.Example.org');
    // listed with what is not a secret
    list := svc.Credentials;
    CheckEqual(_Safe(list)^.Count, 1);
    one := _Safe(_Safe(list)^.Values[0]);
    CheckEqual(one^.U['name'], 'gmail');
    CheckEqual(one^.U['kind'], 'oauth2');
    CheckEqual(one^.U['hosts'], 'api.example.org');
    CheckEqual(one^.U['tokenUrl'], 'https://auth.example.org/token');
    CheckEqual(one^.U['clientId'], 'me.apps');
    CheckEqual(one^.U['scope'], 'mail.send');
    Check(one^.B['renewable'], 'has a refresh token');
    said := VariantSaveJson(list);
    Check(PosEx('s3cret', said) = 0);
    Check(PosEx('refresh-1', said) = 0);
    // it is not a secret which a node could ask by name
    CheckEqual(length(svc.SecretNames), 0);
    Check(not vault.Get('gmail', json));
    Check(fDb.Graphs.LoadSecret('gmail#cred', stored));
    Check(PosEx('refresh-1', stored) = 0);
    Check(PosEx('me.apps', stored) = 0);
    g.AddNode('t', 'trigger.manual');
    g.AddNode('call', 'http.request');
    g.AddLink('t', 'out', 'call', 'in');
    // a token is asked, then used
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 2);
    if length(http.Calls) = 2 then
    begin
      CheckEqual(http.Calls[0].Url, 'https://auth.example.org/token');
      CheckEqual(http.Calls[0].Body, 'grant_type=refresh_token&refresh_token=' +
        'refresh-1&client_id=me.apps&client_secret=client-s3cret&' +
        'scope=mail.send');
      Check(PosEx('Authorization: Bearer at-1', http.Calls[1].Headers) > 0);
    end;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 3, 'the token is kept');
    // the server gives another refresh token: it is the one which is stored
    http.TokenBody := '{"access_token":"at-2","expires_in":3600,' +
      '"refresh_token":"refresh-2"}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 6);
    Check(PosEx('refresh_token=refresh-1&', Sent(4)) > 0, Sent(4));
    Check(PosEx('Authorization: Bearer at-2', Sent(5)) > 0);
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refresh-2"', json) > 0, 'stored back');
    CheckEqual(hosts, 'api.example.org');
    http.TokenBody := '{"access_token":"at-3","expires_in":3600}';
    http.Refuse := 1;
    CheckEqual(Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}'), 'completed');
    CheckEqual(length(http.Calls), 9);
    Check(PosEx('refresh_token=refresh-2&', Sent(7)) > 0, Sent(7));
    Check(PosEx('Authorization: Bearer at-3', Sent(8)) > 0);
    // and it is there for the next process
    again := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keepAgain := again;
    Check(again.GetCredential('gmail', json, hosts));
    Check(PosEx('"refresh-2"', json) > 0);
    keepAgain := nil;
    // only sent to its servers
    CheckEqual(length(http.Calls), 9);
    said := Call('{"url":"https://evil.test/mail","auth":"credential",' +
      '"credential":"gmail"}');
    Check(PosEx('may not be sent to evil.test', said) > 0, said);
    CheckEqual(length(http.Calls), 9);
    // what the server of the tokens refuses is said
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","echo":"refresh-2"}';
    http.Refuse := 1;
    said := Call('{"url":"https://api.example.org/mail","auth":"credential",' +
      '"credential":"gmail"}');
    Check(PosEx('returned 400 invalid_grant', said) > 0, said);
    http.TokenStatus := 200;
    // the other kinds
    svc.SetCredential('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    svc.SetCredential('login', '{"kind":"basic","user":"ada",' +
      '"password":"pw-k3y9z"}', '*.example.org');
    svc.SetCredential('head', '{"kind":"header","header":"X-Api-Key",' +
      '"value":"v-k3y9z"}', '');
    CheckEqual(_Safe(svc.Credentials)^.Count, 4);
    Check(PosEx('k3y9z', VariantSaveJson(svc.Credentials)) = 0);
    Check(PosEx('"user":"ada"', VariantSaveJson(svc.Credentials)) > 0);
    // a server which sends back what it received gives nothing to the journal
    http.Body := '{"seen":"tok-k3y9z"}';
    CheckEqual(Call('{"url":"https://anywhere.test/x","auth":"credential",' +
      '"credential":"key"}'), 'completed');
    Check(PosEx('Authorization: Bearer tok-k3y9z', Sent(high(http.Calls))) > 0);
    Check(PosEx('***', last) > 0, last);
    http.Body := '{"seen":"pw-k3y9z"}';
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"login"}'), 'completed');
    Check(PosEx('***', last) > 0, last);
    http.Body := '{"seen":"v-k3y9z"}';
    Check(PosEx('Authorization: Basic YWRhOnB3LWszeTl6',
      Sent(high(http.Calls))) > 0);
    CheckEqual(Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"head"}'), 'completed');
    Check(PosEx('X-Api-Key: v-k3y9z', Sent(high(http.Calls))) > 0);
    Check(PosEx('***', last) > 0, last);
    http.Body := '{}';
    // unknown, or not named
    said := Call('{"url":"https://api.example.org/x","auth":"credential",' +
      '"credential":"nothing"}');
    Check(PosEx('The credential [nothing] is unknown', said) > 0, said);
    said := Call('{"url":"https://api.example.org/x","auth":"credential"}');
    Check(PosEx('needs a credential', said) > 0, said);
    // refused
    Refused('a b', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    Refused('bad', '{"kind":"nothing","token":"tok-k3y9z"}', '');
    Refused('bad', '{"kind":"bearer"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok-k3y9z","more":"x"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok' + #10 + 'k3y9z"}', '');
    Refused('bad', '{"kind":"basic","user":"a:b","password":"pw-k3y9z"}', '');
    Refused('bad', '{"kind":"header","header":"X Key","value":"v-k3y9z"}', '');
    Refused('bad', '{"kind":"oauth2","clientId":"me"}', '');
    Refused('bad', '{"kind":"oauth2","tokenUrl":"ftp://x/token","clientId":"me"}', '');
    Refused('bad', '{"kind":"oauth2","tokenUrl":"https://auth.example.org/token"}', '');
    Refused('bad', '{"kind":"bearer","token":"tok-k3y9z"}', 'https://x');
    Refused('bad', 'not json', '');
    CheckEqual(_Safe(svc.Credentials)^.Count, 4);
    // replaced, then removed with its servers
    svc.SetCredential('login', '{"kind":"basic","user":"bob",' +
      '"password":"pw-k3y9z"}', '');
    Check(PosEx('"user":"bob"', VariantSaveJson(svc.Credentials)) > 0);
    Check(not fDb.Graphs.LoadSecret('login#cred#hosts', stored));
    Check(svc.RemoveCredential('gmail'));
    Check(not svc.RemoveCredential('gmail'));
    Check(not fDb.Graphs.LoadSecret('gmail#cred', stored));
    Check(not fDb.Graphs.LoadSecret('gmail#cred#hosts', stored));
    CheckEqual(_Safe(svc.Credentials)^.Count, 3);
  finally
    g.Free;
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSecrets.Consent;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  impl: TGraphService;
  svc: IGraphService;
  http: TFakeHttp;
  port: IHttpPort;
  json: SpiUtf8;
  url, state, challenge, verifier, hosts, body: RawUtf8;
  digest: THash256;

  function Param(const aUrl, aName: RawUtf8): RawUtf8;
  var
    i, j: PtrInt;
  begin
    result := '';
    i := PosEx(aName + '=', aUrl);
    if i = 0 then
      exit;
    inc(i, length(aName) + 1);
    j := PosEx('&', aUrl, i);
    if j = 0 then
      j := length(aUrl) + 1;
    result := UrlDecode(copy(aUrl, i, j - i));
  end;

  procedure Refused(const aState, aCode, aWhy: RawUtf8);
  begin
    try
      svc.ConsentCode(aState, aCode);
      Check(false, aWhy);
    except
      on E: EGraph do
        Check(PosEx(aWhy, StringToUtf8(E.Message)) > 0, StringToUtf8(E.Message));
    end;
  end;

  procedure NoUrl(const aName, aRedirect: RawUtf8);
  begin
    try
      svc.ConsentUrl(aName, aRedirect);
      Check(false, aName + ' ' + aRedirect);
    except
      on EGraph do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  fRegistry := TNodeRegistry.Create;
  http := TFakeHttp.Create;
  port := http;
  http.Status := 200;
  http.Body := '{}';
  http.TokenStatus := 200;
  RegisterBaseNodes(fRegistry, port, nil);
  impl := TGraphService.Create(fDb, fRegistry);
  svc := impl;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    impl.UseVault(vault);
    svc.SetCredential('gmail', '{"kind":"oauth2",' +
      '"authUrl":"https://auth.example.org/authorize",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps",' +
      '"clientSecret":"client-s3cret","scope":"mail.send mail.read",' +
      '"authParams":"access_type=offline&prompt=consent"}', 'api.example.org');
    svc.SetCredential('plain', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me.apps"}', '');
    svc.SetCredential('key', '{"kind":"bearer","token":"tok-k3y9z"}', '');
    // without the port which calls the server of the tokens, no consent
    NoUrl('gmail', 'http://127.0.0.1:5000/callback');
    impl.Http := port;
    // only for an oauth2 credential which says where the user consents
    NoUrl('nothing', 'http://127.0.0.1:5000/callback');
    NoUrl('key', 'http://127.0.0.1:5000/callback');
    NoUrl('plain', 'http://127.0.0.1:5000/callback');
    // and back to this machine, or to an https address
    NoUrl('gmail', 'http://evil.test/callback');
    NoUrl('gmail', 'ftp://127.0.0.1/callback');
    NoUrl('gmail', '');
    // the address the user opens
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    Check(PosEx('https://auth.example.org/authorize?response_type=code&', url) = 1,
      url);
    CheckEqual(Param(url, 'client_id'), 'me.apps');
    CheckEqual(Param(url, 'redirect_uri'), 'http://127.0.0.1:5000/callback');
    CheckEqual(Param(url, 'scope'), 'mail.send mail.read');
    CheckEqual(Param(url, 'code_challenge_method'), 'S256');
    CheckEqual(Param(url, 'access_type'), 'offline');
    CheckEqual(Param(url, 'prompt'), 'consent');
    state := Param(url, 'state');
    challenge := Param(url, 'code_challenge');
    Check(length(state) >= 40, 'a state which can not be guessed');
    CheckEqual(length(challenge), 43);
    Check(PosEx('s3cret', url) = 0, 'no secret in what the browser sees');
    Check(state <> Param(svc.ConsentUrl('gmail',
      'http://127.0.0.1:5000/callback'), 'state'), 'never twice the same');
    CheckEqual(length(http.Calls), 0);
    // what the server of the consent gives back is refused if it is not ours
    Refused('not-a-state', 'code-1', 'not expected');
    Refused(state, '', 'no code');
    CheckEqual(length(http.Calls), 0);
    // the state was used: it is asked again
    Refused(state, 'code-1', 'not expected');
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    state := Param(url, 'state');
    challenge := Param(url, 'code_challenge');
    // the code is exchanged for a refresh token, which is stored
    http.TokenBody := '{"access_token":"at-1","expires_in":3600,' +
      '"refresh_token":"refresh-new"}';
    CheckEqual(svc.ConsentCode(state, 'code-2'), 'gmail');
    CheckEqual(length(http.Calls), 1);
    if length(http.Calls) = 1 then
    begin
      CheckEqual(http.Calls[0].Url, 'https://auth.example.org/token');
      body := '&' + http.Calls[0].Body;
      CheckEqual(Param(body, '&grant_type'), 'authorization_code');
      CheckEqual(Param(body, '&code'), 'code-2');
      CheckEqual(Param(body, '&redirect_uri'), 'http://127.0.0.1:5000/callback');
      CheckEqual(Param(body, '&client_id'), 'me.apps');
      CheckEqual(Param(body, '&client_secret'), 'client-s3cret');
      // who exchanges the code is who asked for it
      verifier := Param(body, '&code_verifier');
      Check(length(verifier) >= 43);
      digest := Sha256Digest(verifier);
      CheckEqual(BinToBase64uri(@digest, SizeOf(digest)), challenge);
    end;
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refreshToken":"refresh-new"', json) > 0);
    CheckEqual(hosts, 'api.example.org');
    Check(_Safe(_Safe(svc.Credentials)^.Values[0])^.B['renewable']);
    // once
    Refused(state, 'code-2', 'not expected');
    CheckEqual(length(http.Calls), 1);
    // a server which gives no refresh token is said so, and nothing changes
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    http.TokenBody := '{"access_token":"at-2","expires_in":3600}';
    Refused(Param(url, 'state'), 'code-3', 'no refresh token');
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('"refreshToken":"refresh-new"', json) > 0);
    // what it refuses is said, without what it sends back
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    http.TokenStatus := 400;
    http.TokenBody := '{"error":"invalid_grant","error_description":"client-s3cret"}';
    try
      svc.ConsentCode(Param(url, 'state'), 'code-4');
      Check(false, 'refused by the server');
    except
      on E: EGraph do
      begin
        Check(PosEx('400 invalid_grant', StringToUtf8(E.Message)) > 0,
          StringToUtf8(E.Message));
        Check(PosEx('s3cret', StringToUtf8(E.Message)) = 0);
      end;
    end;
    http.TokenStatus := 200;
    // an answer which comes too late is refused
    impl.ConsentLifeMs := 1;
    url := svc.ConsentUrl('gmail', 'http://127.0.0.1:5000/callback');
    SleepHiRes(30);
    http.TokenBody := '{"access_token":"at-5","refresh_token":"refresh-late"}';
    Refused(Param(url, 'state'), 'code-5', 'too late');
    Check(vault.GetCredential('gmail', json, hosts));
    Check(PosEx('refresh-late', json) = 0);
    // an https address is where a server receives the answer
    impl.ConsentLifeMs := 600000;
    url := svc.ConsentUrl('gmail', 'https://graphs.example.org/consent');
    CheckEqual(Param(url, 'redirect_uri'), 'https://graphs.example.org/consent');
  finally
    svc := nil;
    keep := nil;
    port := nil;
    FreeAndNil(fRegistry);
    FreeAndNil(fDb);
  end;
end;

procedure TTestGraphSecrets.CredentialEdit;
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  json, value: SpiUtf8;
  hosts: RawUtf8;

  function Stored(const aName, aMember: RawUtf8): RawUtf8;
  begin
    result := '';
    if vault.GetCredential(aName, json, hosts) then
      result := _Safe(_Json(json, JSON_FAST))^.U[aMember];
  end;

  procedure Refused(const aFields, aHosts: RawUtf8);
  begin
    try
      vault.PutCredential('mail', aFields, aHosts);
      Check(false, aFields);
    except
      on EGraph do
        ;
    end;
  end;

begin
  fDb := THarnessDatabase.Create('');
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me",' +
      '"clientSecret":"cs-1","refreshToken":"rt-1","scope":"read"}',
      'api.example.org');
    // what is not secret is changed, what is secret is kept
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"scope":"read","authUrl":"https://auth.example.org/ask"}',
      'api.example.org');
    CheckEqual(Stored('mail', 'clientId'), 'me-2');
    CheckEqual(Stored('mail', 'authUrl'), 'https://auth.example.org/ask');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-1');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // an empty secret is one which is not given
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"clientSecret":"","refreshToken":"","scope":"read"}', 'api.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-1');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // a secret which is given replaces the stored one
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"clientSecret":"cs-2","scope":"read"}', 'api.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-2');
    CheckEqual(Stored('mail', 'refreshToken'), 'rt-1');
    // another scope needs another consent: the client is kept, not its token
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"me-2",' +
      '"scope":"read write"}', 'api.example.org');
    CheckEqual(Stored('mail', 'scope'), 'read write');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-2');
    CheckEqual(Stored('mail', 'refreshToken'), '');
    Check(not _Safe(_Safe(vault.Credentials)^.Values[0])^.B['renewable']);
    // a kept secret never follows to other servers
    Refused('{"kind":"oauth2","tokenUrl":"https://evil.example.net/token",' +
      '"clientId":"me-2","scope":"read write"}', 'api.example.org');
    Refused('{"kind":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me-2","scope":"read write"}', 'api.example.org,evil.example.net');
    Refused('{"kind":"oauth2","tokenUrl":"https://auth.example.org/token",' +
      '"clientId":"me-2","scope":"read write"}', '');
    CheckEqual(Stored('mail', 'tokenUrl'), 'https://auth.example.org/token');
    CheckEqual(hosts, 'api.example.org', 'nothing was written');
    // with its secrets given again, anything changes
    vault.PutCredential('mail', '{"kind":"oauth2",' +
      '"tokenUrl":"https://other.example.org/token","clientId":"me-3",' +
      '"clientSecret":"cs-3","refreshToken":"rt-3"}', 'other.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), 'cs-3');
    CheckEqual(hosts, 'other.example.org');
    // another kind keeps nothing
    Refused('{"kind":"bearer"}', 'other.example.org');
    vault.PutCredential('mail', '{"kind":"bearer","token":"tok-1"}',
      'other.example.org');
    CheckEqual(Stored('mail', 'clientSecret'), '');
    // a bearer token is kept when only its note of servers is the same
    vault.PutCredential('mail', '{"kind":"bearer"}', 'other.example.org');
    CheckEqual(Stored('mail', 'token'), 'tok-1');
    Refused('{"kind":"bearer"}', 'elsewhere.example.org');
    // a plain secret may go to fewer servers with the value it had
    vault.Put('KEY', 'v-1', 'a.example.org, b.example.org');
    vault.Put('KEY', '', 'a.example.org');
    Check(vault.Get('KEY', value, @hosts));
    CheckEqual(value, 'v-1');
    CheckEqual(hosts, 'a.example.org');
    try
      vault.Put('KEY', '', 'b.example.org');
      Check(false, 'another server');
    except
      on EGraph do
        ;
    end;
    try
      vault.Put('KEY', '', '');
      Check(false, 'any server');
    except
      on EGraph do
        ;
    end;
    Check(vault.Get('KEY', value, @hosts));
    CheckEqual(hosts, 'a.example.org', 'nothing was written');
    vault.Put('ANYWHERE', 'v-2', '');
    vault.Put('ANYWHERE', '', 'x.example.org');
    Check(vault.Get('ANYWHERE', value, @hosts));
    CheckEqual(value, 'v-2');
    CheckEqual(hosts, 'x.example.org');
    try
      vault.Put('NEVER_STORED', '', '');
      Check(false, 'no value');
    except
      on EGraph do
        ;
    end;
    FillZero(value);
    keep := nil;
  finally
    FillZero(json);
    FreeAndNil(fDb);
  end;
end;

end.
