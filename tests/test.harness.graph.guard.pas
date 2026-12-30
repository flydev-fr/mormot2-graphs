/// tests of who tries the passwords of a server too often
// - part of the mormot2-graphs project
unit test.harness.graph.guard;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.soa.core,
  mormot.rest.client,
  mormot.rest.http.client,
  mormot.ext.oauth2,
  mormot.ext.oauth2.client,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.guard,
  harness.serv.remote.client,
  harness.serv.oauth.login,
  harness.serv.oauth.page,
  test.harness.graph.oauth.utils;

type
  /// a password which is tried too often, and who has nothing to do with it
  // - the addresses are the ones of a proxy, which this computer plays
  TTestGraphGuard = class(TGraphOAuthTest)
  protected
    // what an editor at aFrom is told: '' if it got in, and is then left open
    // in aKeep if there is one
    function Told(const aUser: RawUtf8; const aPassword: SpiUtf8;
      const aFrom: RawUtf8; aKeep: PPointer = nil): RawUtf8;
    // what the page of the agents answers there
    function Page(const aUser: RawUtf8; const aPassword: SpiUtf8;
      const aFrom: RawUtf8): integer;
  published
    procedure Counts;
    procedure Logins;
    procedure SharedAddress;
    procedure Pages;
    procedure OpenEditor;
  end;


implementation

const
  // public ones, which are only written in a header: the ones for examples
  // are not public
  HOME = '8.8.4.4';
  AWAY = '9.9.9.9';
  OTHERS = '1.1.1.1';

function TTestGraphGuard.Told(const aUser: RawUtf8; const aPassword: SpiUtf8;
  const aFrom: RawUtf8; aKeep: PPointer): RawUtf8;
var
  client: TRestHttpClientSocket;
begin
  result := '';
  client := TRestHttpClientSocket.CreateWithOwnModel('127.0.0.1',
    UInt32ToUtf8(EDITORS), GRAPH_ROOT);
  try
    if aFrom <> '' then
      client.SessionHttpHeader := 'X-Real-IP: ' + aFrom;
    if not client.SetUser(aUser, aPassword) then
    begin
      result := client.LastErrorMessage;
      if result = '' then
        result := 'refused';
    end
    else if aKeep <> nil then
    begin
      aKeep^ := pointer(client);
      client := nil;
    end;
  finally
    client.Free;
  end;
end;

function TTestGraphGuard.Page(const aUser: RawUtf8; const aPassword: SpiUtf8;
  const aFrom: RawUtf8): integer;
var
  client: TOAuth2Client;
  reader: TPageReader;
begin
  client := NewClient('graph:read');
  reader := TPageReader.Create(AGENTS);
  try
    reader.More := 'X-Real-IP: ' + aFrom + #13#10;
    reader.Get(client.BeginAuthorization.Url);
    reader.Send(OAUTH_SIGNIN, OAuth2Form([FIELD_USER, aUser, FIELD_PASSWORD,
      aPassword]));
    result := reader.Status;
  finally
    reader.Free;
    client.Free;
  end;
end;

procedure TTestGraphGuard.Counts;
var
  clock: TClockGuard;
  guard: IGraphGuard;
  i: integer;

  procedure Fail(const aUser, aAddress: RawUtf8; aTimes: integer;
    aDoor: TGraphDoor = gdEditor);
  var
    n: integer;
  begin
    for n := 1 to aTimes do
      Check(not guard.Judged(aDoor, aUser, aAddress, false));
  end;

begin
  clock := TClockGuard.Create;
  guard := clock;
  // one failure less than too many, and it starts again
  Fail('adam', HOME, GUARD_FAILURES - 1);
  Check(not guard.Knows('adam', HOME));
  Check(guard.Judged(gdEditor, 'adam', HOME, true));
  Check(guard.Knows('ADAM', HOME));
  Fail('adam', HOME, GUARD_FAILURES - 1);
  Check(guard.Judged(gdEditor, 'adam', HOME, true));
  // too many: this user from this address, and by any door
  Fail('adam', HOME, GUARD_FAILURES);
  Check(not guard.Judged(gdEditor, 'adam', HOME, true));
  Check(not guard.Judged(gdPage, 'Adam', HOME, true));
  Check(guard.Judged(gdEditor, 'adam', AWAY, true), 'from elsewhere');
  Check(guard.Judged(gdEditor, 'edith', HOME, true), 'somebody else');
  // what is refused meanwhile does not make it longer
  clock.Ahead := GUARD_PUBLIC_MS - 10000;
  Fail('adam', HOME, 100);
  Check(not guard.Judged(gdEditor, 'adam', HOME, true));
  clock.Ahead := GUARD_PUBLIC_MS + 1000;
  Check(guard.Judged(gdEditor, 'adam', HOME, true));
  // old failures do not count
  Fail('edith', AWAY, GUARD_FAILURES - 1);
  clock.Ahead := GUARD_PUBLIC_MS * 2 + 2000;
  Fail('edith', AWAY, GUARD_FAILURES - 1);
  Check(guard.Judged(gdEditor, 'edith', AWAY, true));
  // an address which may be the one of everyone
  clock.Ahead := 0;
  Fail('adam', '127.0.0.1', GUARD_FAILURES);
  Check(not guard.Judged(gdEditor, 'adam', '127.0.0.1', true));
  Check(guard.Judged(gdPage, 'adam', '127.0.0.1', true), 'the other door');
  clock.Ahead := GUARD_SHARED_MS + 1000;
  Check(guard.Judged(gdEditor, 'adam', '127.0.0.1', true));
  Check(not guard.Knows('adam', '127.0.0.1'));
  // the end of an IPv6 address is chosen by who has it
  clock.Ahead := 0;
  for i := 1 to GUARD_FAILURES do
    Fail('adam', '2a01:4f8:1:2::' + ToUtf8(i), 1);
  Check(not guard.Judged(gdEditor, 'adam', '2a01:4f8:1:2:3:4:5:6', true));
  Check(guard.Judged(gdEditor, 'adam', '2a01:4f8:1:3::1', true));
  // no more than what it may remember, and who got in is forgotten last
  for i := 1 to GUARD_MAX + 10 do
    guard.Judged(gdEditor, 'edith', FormatUtf8('7.7.%.%', [i shr 8, i and 255]),
      false);
  Check(guard.Knows('adam', AWAY));
  // who calls
  CheckEqual(GraphProxyHeader(' X-Real-Ip '), 'X-REAL-IP:');
  CheckEqual(GraphProxyHeader(''), '');
  CheckEqual(GraphCallerAddress('', '', ''), '127.0.0.1');
  CheckEqual(GraphCallerAddress('127.0.0.1', 'X-Real-IP: ' + HOME, ''),
    '127.0.0.1');
  CheckEqual(GraphCallerAddress('127.0.0.1', 'X-Real-IP: ' + AWAY + ', ' + HOME,
    'X-REAL-IP:'), HOME);
  CheckEqual(GraphCallerAddress(AWAY, 'X-Real-IP: ' + HOME, 'X-REAL-IP:'),
    AWAY, 'any header may come from the Internet');
end;

procedure TTestGraphGuard.Logins;
var
  kept: TRestHttpClientSocket;
  service: IGraphService;
  nonce: TPageReader;
  wrong, locked, unknown: RawUtf8;
  i: integer;

  function Proof(const aUser: RawUtf8): RawUtf8;
  begin
    nonce.Ask('GET', '/' + GRAPH_ROOT + '/auth?UserName=' + aUser + '&mcf=1',
      '', '');
    result := _Safe(_JsonFast(nonce.Html))^.U['mcf'];
  end;

begin
  Open;
  kept := nil;
  nonce := TPageReader.Create(EDITORS);
  try
    CheckEqual(Told('adam', Password, HOME, @kept), '');
    Check(kept.ServiceDefine([IGraphService], sicShared));
    Check(kept.Services.Resolve(IGraphService, service));
    // someone else tries passwords, from the same address then from another
    for i := 1 to GUARD_FAILURES do
    begin
      wrong := Told('adam', 'wrong' + ToUtf8(i), HOME);
      Check(wrong <> '');
      Told('adam', 'wrong' + ToUtf8(i), AWAY);
    end;
    locked := Told('adam', Password, HOME);
    CheckEqual(locked, wrong, 'refused with its password, and not told why');
    CheckEqual(Told('adam', Password, AWAY), wrong);
    // nobody keeps the administrator out elsewhere: neither at another
    // address nor on this computer, and its open editor goes on
    CheckEqual(Told('adam', Password, OTHERS), '');
    CheckEqual(Told('adam', Password, ''), '', 'without the proxy');
    CheckEqual(Told('edith', Password, HOME), '', 'nor another user');
    CheckEqual(length(service.Names), 0);
    // who goes on trying does not make it last
    fDaemon.Guard.Ahead := GUARD_PUBLIC_MS - 10000;
    for i := 1 to GUARD_FAILURES do
      Told('adam', 'wrong', HOME);
    Check(Told('adam', Password, HOME) <> '');
    fDaemon.Guard.Ahead := GUARD_PUBLIC_MS + 10000;
    CheckEqual(Told('adam', Password, HOME), '');
    // a name which is not a user is not told
    unknown := Told('zoe', 'wrong', HOME);
    CheckEqual(StringReplaceAll(unknown, 'zoe', 'adam'), wrong);
    CheckEqual(length(Proof('zoe')), length(Proof('adam')));
    CheckEqual(copy(Proof('zoe'), 1, 20), copy(Proof('adam'), 1, 20));
    CheckEqual(Proof('zoe'), Proof('zoe'));
  finally
    nonce.Free;
    service := nil;
    kept.Free;
    Close;
  end;
end;

procedure TTestGraphGuard.SharedAddress;
var
  i: integer;
begin
  Open;
  try
    fConfig.ProxyHeader := '';
    FreeAndNil(fDaemon);
    fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath, fKeep);
    // what a header says is not believed then: everyone is the proxy
    for i := 1 to GUARD_FAILURES do
      Told('adam', 'wrong', '9.9.8.' + ToUtf8(i));
    Check(Told('adam', Password, HOME) <> '');
    CheckEqual(Told('edith', Password, HOME), '');
    // for a minute, and not for the page of the agents
    CheckEqual(Page('adam', Password, HOME), HTTP_SUCCESS);
    fDaemon.Guard.Ahead := GUARD_SHARED_MS + 1000;
    CheckEqual(Told('adam', Password, HOME), '');
  finally
    Close;
  end;
end;

procedure TTestGraphGuard.Pages;
var
  i, status: integer;
begin
  Open;
  try
    CheckEqual(Told('adam', Password, HOME), '');
    for i := 1 to LOGIN_FAILURES do
      CheckEqual(Page('adam', 'wrong', AWAY), HTTP_FORBIDDEN);
    // its name is refused there - as tried too often in this minute, or as
    // locked once another minute began - but not where this user is known
    status := Page('adam', Password, OTHERS);
    Check((status = 429) or
          (status = HTTP_FORBIDDEN), 'refused with the right password');
    CheckEqual(Page('adam', Password, HOME), HTTP_SUCCESS);
    // the failures of an address count for both doors
    Check(Told('adam', Password, AWAY) <> '');
    CheckEqual(Told('adam', Password, HOME), '');
    for i := 1 to GUARD_FAILURES do
      Told('edith', 'wrong', AWAY);
    CheckEqual(Page('edith', Password, HOME), HTTP_SUCCESS);
    CheckEqual(Told('edith', Password, OTHERS), '');
  finally
    Close;
  end;
end;

procedure TTestGraphGuard.OpenEditor;
var
  client: TGraphClient;
  i, failed: integer;
begin
  Open;
  client := TGraphClient.Create('127.0.0.1', EDITORS, 'adam', Password);
  try
    CheckEqual(length(client.Service.Names), 0);
    fSecrets.Password := fSecrets.Password + 'x';
    fDaemon.SetUsers(fConfig);
    // it is left open, and asks for the runs with the password of before
    failed := 0;
    for i := 1 to GUARD_FAILURES * 3 do
      try
        client.Service.Names;
      except
        inc(failed);
      end;
    CheckEqual(failed, GUARD_FAILURES * 3);
    CheckEqual(Told('adam', Password, ''), '', 'its address is not refused');
  finally
    client.Free;
    Close;
  end;
end;

end.
