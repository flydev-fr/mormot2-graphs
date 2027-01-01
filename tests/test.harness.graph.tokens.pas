/// regression tests of the OAuth token cache and rotating credentials
unit test.harness.graph.tokens;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.nodes.http,
  harness.app.secrets,
  harness.infra.store.orm,
  test.harness.graph.utils;

type
  TTestGraphTokens = class(TGraphTest)
  published
    procedure CredentialTokens;
  end;

implementation

type
  /// a server of the tokens which answers what is scripted, and during whose
  // answer a stored credential may be replaced or removed
  TTokenServer = class(TInterfacedObject, IHttpPort)
  public
    Calls: array of THttpCall;
    Status: integer;
    /// one per call, the last one for all those which follow
    Answers: TRawUtf8DynArray;
    /// while the call number EditAt is answered, the credential Name of Vault
    // becomes Fields for Hosts - or is removed if Fields is void
    Vault: TStoredSecrets;
    EditAt: integer;
    Name, Fields, Hosts: RawUtf8;
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
  end;

  /// a store of someone else: one credential, and ICredentialStore alone
  TPlainCredentials = class(TInterfacedObject, ICredentialStore)
  public
    Fields: RawUtf8;
    Renewed: integer;
    function GetCredential(const aName: RawUtf8; out aFields: SpiUtf8;
      out aHosts: RawUtf8): boolean;
    function RenewCredential(const aName, aMember: RawUtf8;
      const aValue: SpiUtf8): boolean;
  end;


{ TTokenServer }

procedure TTokenServer.Call(const aCall: THttpCall; out aReply: THttpReply);
var
  n: PtrInt;
begin
  n := length(Calls);
  SetLength(Calls, n + 1);
  Calls[n] := aCall;
  aReply.Status := Status;
  aReply.Headers := 'Content-Type: application/json';
  aReply.Body := '';
  if Answers <> nil then
  begin
    aReply.Body := Answers[0];
    if length(Answers) > 1 then
      DeleteRawUtf8(Answers, 0);
  end;
  if (Vault <> nil) and
     (n + 1 = EditAt) then
    if Fields = '' then
      Vault.RemoveCredential(Name)
    else
      Vault.PutCredential(Name, Fields, Hosts);
end;

procedure TTokenServer.CallPublic(const aCall: THttpCall;
  out aReply: THttpReply);
begin
  Call(aCall, aReply);
end;


{ TPlainCredentials }

function TPlainCredentials.GetCredential(const aName: RawUtf8;
  out aFields: SpiUtf8; out aHosts: RawUtf8): boolean;
begin
  aHosts := '';
  aFields := Fields;
  result := (aName = 'plain') and
            (Fields <> '');
end;

function TPlainCredentials.RenewCredential(const aName, aMember: RawUtf8;
  const aValue: SpiUtf8): boolean;
var
  doc: variant;
begin
  result := (aName = 'plain') and
            (Fields <> '');
  if not result then
    exit;
  doc := _Json(Fields, JSON_FAST);
  _Safe(doc)^.AddOrUpdateValue(aMember, RawUtf8(aValue));
  Fields := VariantSaveJson(doc);
  inc(Renewed);
end;


procedure TTestGraphTokens.CredentialTokens;
const
  GMAIL = '{"kind":"oauth2","tokenUrl":"https://auth.example.org/token",' +
    '"clientId":"me.apps","clientSecret":"%","refreshToken":"%",' +
    '"scope":"mail.send"}';
  GIVES = '{"access_token":"%","expires_in":3600}';
  REPLACES = '{"access_token":"%","expires_in":3600,"refresh_token":"%"}';
var
  vault: TStoredSecrets;
  keep: ISecretStore;
  creds, plain: ICredentialStore;
  renewal: ICredentialRenewal;
  server: TTokenServer;
  port: IHttpPort;
  node: THttpRequestNode;
  kind: INodeKind;
  store: TPlainCredentials;
  read: variant;
  gone: SpiUtf8;
  hosts, said: RawUtf8;

  procedure Answer(const aBodies: array of RawUtf8);
  var
    i: PtrInt;
  begin
    SetLength(server.Answers, length(aBodies));
    for i := 0 to high(aBodies) do
      server.Answers[i] := aBodies[i];
  end;

  procedure Put(const aSecret, aRefresh, aHosts: RawUtf8);
  begin
    vault.PutCredential('gmail', FormatUtf8(GMAIL, [aSecret, aRefresh]), aHosts);
  end;

  function Stored(const aMember: RawUtf8): RawUtf8;
  var
    json: SpiUtf8;
  begin
    result := '';
    if vault.GetCredential('gmail', json, hosts) then
      result := _Safe(_Json(json, JSON_FAST))^.U[aMember];
    FillZero(json);
  end;

  // as a node does: with what it read of the credential, which may be old
  function Ask(const aStale: SpiUtf8 = ''): SpiUtf8;
  var
    json: SpiUtf8;
    where: RawUtf8;
  begin
    if creds.GetCredential('gmail', json, where) then
      read := _Json(json, JSON_FAST);
    FillZero(json);
    result := node.CredentialToken(creds, 'gmail', read, aStale);
  end;

  function Failed(const aStale: SpiUtf8 = ''): RawUtf8;
  begin
    result := '';
    try
      Ask(aStale);
      Check(false, 'a token was given');
    except
      on E: EGraph do
        StringToUtf8(E.Message, result);
    end;
  end;

  function Sent(aCall: PtrInt): RawUtf8;
  begin
    result := '';
    if aCall < length(server.Calls) then
      result := server.Calls[aCall].Body;
  end;

begin
  fDb := THarnessDatabase.Create('');
  server := TTokenServer.Create;
  port := server;
  server.Status := 200;
  node := THttpRequestNode.Create(port);
  kind := node;
  try
    vault := TStoredSecrets.Create(fDb.Graphs, 'a master key long enough', nil);
    keep := vault;
    creds := vault;
    // a token is asked once, then used again
    Answer([FormatUtf8(GIVES, ['at-1'])]);
    Put('cs-1', 'rt-1', 'api.example.org,b.example.org');
    CheckEqual(Ask, 'at-1');
    CheckEqual(length(server.Calls), 1);
    CheckEqual(Sent(0), 'grant_type=refresh_token&refresh_token=rt-1&' +
      'client_id=me.apps&client_secret=cs-1&scope=mail.send');
    CheckEqual(Ask, 'at-1');
    CheckEqual(length(server.Calls), 1, 'the token is kept');
    // another secret of the client under the same name: the kept token was
    // the one of the credential which is not there any more
    Answer([FormatUtf8(GIVES, ['at-2'])]);
    Put('cs-2', 'rt-1', 'api.example.org,b.example.org');
    CheckEqual(Ask, 'at-2');
    CheckEqual(length(server.Calls), 2, 'another secret');
    Check(PosEx('client_secret=cs-2&', Sent(1)) > 0, Sent(1));
    CheckEqual(Ask, 'at-2');
    CheckEqual(length(server.Calls), 2);
    // other servers
    Answer([FormatUtf8(GIVES, ['at-3'])]);
    Put('cs-2', 'rt-1', 'api.example.org');
    CheckEqual(Ask, 'at-3');
    CheckEqual(length(server.Calls), 3, 'other servers');
    CheckEqual(Ask, 'at-3');
    CheckEqual(length(server.Calls), 3);
    // another consent
    Answer([FormatUtf8(GIVES, ['at-4'])]);
    Put('cs-2', 'rt-9', 'api.example.org');
    CheckEqual(Ask, 'at-4');
    CheckEqual(length(server.Calls), 4, 'another refresh token');
    Check(PosEx('refresh_token=rt-9&', Sent(3)) > 0, Sent(3));
    // its server replaces the refresh token: stored, and the token is still
    // the one of this credential
    Answer([FormatUtf8(REPLACES, ['at-5', 'rt-10'])]);
    CheckEqual(Ask('at-4'), 'at-5');
    CheckEqual(length(server.Calls), 5);
    CheckEqual(Stored('refreshToken'), 'rt-10');
    CheckEqual(hosts, 'api.example.org');
    CheckEqual(Ask, 'at-5');
    CheckEqual(Ask('at-4'), 'at-5', 'another node has just asked it');
    CheckEqual(length(server.Calls), 5, 'kept after its refresh token changed');
    // a user consents again while a token is asked: what the user stored is
    // not replaced, and the token is the one of what is stored
    Answer([FormatUtf8(REPLACES, ['at-6', 'rt-11']),
      FormatUtf8(GIVES, ['at-7'])]);
    server.Vault := vault;
    server.Name := 'gmail';
    server.Fields := FormatUtf8(GMAIL, ['cs-2', 'rt-user']);
    server.Hosts := 'api.example.org';
    server.EditAt := 6;
    CheckEqual(Ask('at-5'), 'at-7');
    CheckEqual(length(server.Calls), 7);
    Check(PosEx('refresh_token=rt-10&', Sent(5)) > 0, Sent(5));
    Check(PosEx('refresh_token=rt-user&', Sent(6)) > 0, Sent(6));
    CheckEqual(Stored('refreshToken'), 'rt-user', 'the consent of the user');
    CheckEqual(Ask, 'at-7');
    CheckEqual(length(server.Calls), 7);
    // removed while a token is asked: it does not come back, and no token of
    // it is given
    Answer([FormatUtf8(REPLACES, ['at-8', 'rt-12'])]);
    server.Fields := '';
    server.EditAt := 8;
    said := Failed('at-7');
    Check(PosEx('The credential [gmail] is unknown', said) > 0, said);
    CheckEqual(length(server.Calls), 8);
    Check(not vault.GetCredential('gmail', gone, hosts), 'still removed');
    server.EditAt := 0;
    Answer([FormatUtf8(GIVES, ['at-9'])]);
    Put('cs-2', 'rt-user', 'api.example.org');
    CheckEqual(Ask, 'at-9');
    CheckEqual(length(server.Calls), 9, 'nothing was kept of the removed one');
    // removed: its token is not given any more, with no call
    Check(vault.RemoveCredential('gmail'));
    said := Failed;
    Check(PosEx('The credential [gmail] is unknown', said) > 0, said);
    CheckEqual(length(server.Calls), 9);
    // the same one again is another one
    Answer([FormatUtf8(GIVES, ['at-10'])]);
    Put('cs-2', 'rt-user', 'api.example.org');
    CheckEqual(Ask, 'at-10');
    CheckEqual(length(server.Calls), 10);
    // a member is replaced only if it still has the value which was used
    Check(Supports(creds, ICredentialRenewal, renewal));
    Check(creds.GetCredential('gmail', gone, hosts));
    Check(not renewal.RenewCredentialIf('gmail', 'refreshToken', hosts, '{}', 'rt-13'));
    Check(not renewal.RenewCredentialIf('gmail', 'refreshToken', '', gone, 'rt-13'));
    CheckEqual(Stored('refreshToken'), 'rt-user');
    Check(not renewal.RenewCredentialIf('nothing', 'refreshToken', '', '', 'rt-13'));
    Check(renewal.RenewCredentialIf('gmail', 'refreshToken', hosts, gone, 'rt-13'));
    FillZero(gone);
    CheckEqual(Stored('refreshToken'), 'rt-13');
    CheckEqual(Stored('clientSecret'), 'cs-2');
    CheckEqual(hosts, 'api.example.org');
    renewal := nil;
    // what the server of the tokens refuses: the code of the standard, never
    // what it wrote
    server.Status := 400;
    Answer(['{"error":"invalid_grant","error_description":' +
      '"dEsc-77 for rt-13","echo":"cs-2"}']);
    said := Failed;
    CheckEqual(length(server.Calls), 11);
    Check(PosEx('returned 400 invalid_grant', said) > 0, said);
    Check(PosEx('dEsc-77', said) = 0, said);
    Check(PosEx('rt-13', said) = 0, said);
    Check(PosEx('cs-2', said) = 0, said);
    Answer(['{"error":"c0de-88 <b>of its own</b>",' +
      '"error_description":"dEsc-77"}']);
    said := Failed;
    Check(PosEx('returned 400', said) > 0, said);
    Check(PosEx('c0de-88', said) = 0, said);
    Check(PosEx('dEsc-77', said) = 0, said);
    Answer(['not json at all: c0de-88']);
    said := Failed;
    Check(PosEx('returned 400', said) > 0, said);
    Check(PosEx('c0de-88', said) = 0, said);
    server.Status := 200;
    Answer([FormatUtf8(GIVES, ['at-11'])]);
    CheckEqual(Ask, 'at-11', 'a refusal keeps nothing');
    // without a refresh token, the client asks for itself
    vault.PutCredential('app', '{"kind":"oauth2",' +
      '"tokenUrl":"https://auth.example.org/token","clientId":"app-1",' +
      '"clientSecret":"cs-app"}', '');
    Answer([FormatUtf8(GIVES, ['at-12'])]);
    CheckEqual(node.CredentialToken(creds, 'app', read, ''), 'at-12');
    CheckEqual(Sent(high(server.Calls)), 'grant_type=client_credentials&' +
      'client_id=app-1&client_secret=cs-app');
    CheckEqual(Ask, 'at-11', 'each name has its token');
    // Both clients have an empty refresh token. A response for the old
    // client must not introduce its token into the new credential.
    server.Name := 'app';
    server.Fields := '{"kind":"oauth2","tokenUrl":"https://other.example.org/token",' +
      '"clientId":"replacement","clientSecret":"fixture"}';
    server.Hosts := '';
    server.EditAt := length(server.Calls) + 1;
    Answer([FormatUtf8(REPLACES, ['old-access', 'old-refresh']),
      FormatUtf8(GIVES, ['replacement-access'])]);
    CheckEqual(node.CredentialToken(creds, 'app', read, 'at-12'), 'replacement-access');
    Check(PosEx('old-refresh', Sent(high(server.Calls))) = 0);
    Check(creds.GetCredential('app', gone, hosts));
    Check(PosEx('old-refresh', gone) = 0);
    FillZero(gone);
    server.EditAt := 0;
    // a store which only knows how to replace a member is used as before
    store := TPlainCredentials.Create;
    plain := store;
    Check(not Supports(plain, ICredentialRenewal, renewal));
    store.Fields := FormatUtf8(GMAIL, ['cs-p', 'rt-p']);
    Answer([FormatUtf8(REPLACES, ['at-20', 'rt-q'])]);
    server.Calls := nil;
    CheckEqual(node.CredentialToken(plain, 'plain', read, ''), 'at-20');
    CheckEqual(store.Renewed, 1);
    Check(PosEx('"rt-q"', store.Fields) > 0, 'stored back');
    CheckEqual(node.CredentialToken(plain, 'plain', read, ''), 'at-20');
    CheckEqual(length(server.Calls), 1, 'kept with any store');
    store.Fields := FormatUtf8(GMAIL, ['cs-other', 'rt-q']);
    Answer([FormatUtf8(GIVES, ['at-21'])]);
    CheckEqual(node.CredentialToken(plain, 'plain', read, ''), 'at-21');
    CheckEqual(length(server.Calls), 2, 'replaced in any store');
  finally
    server.Vault := nil;
    plain := nil;
    creds := nil;
    keep := nil;
    kind := nil;
    port := nil;
    FreeAndNil(fDb);
  end;
end;

end.
