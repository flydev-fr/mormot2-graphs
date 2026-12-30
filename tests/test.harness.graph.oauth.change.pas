/// tests of what changes while the agents which sign in are connected
// - part of the mormot2-graphs project
unit test.harness.graph.oauth.change;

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
  mormot.crypt.core,
  mormot.ai.mcp,
  mormot.ext.oauth2,
  mormot.ext.oauth2.client,
  harness.dom.client,
  harness.dom.graph.value,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.oauth.login,
  harness.serv.oauth.page,
  test.harness.graph.oauth.utils;

type
  /// a user who chooses again, leaves or changes its password
  // - what comes between two steps of the server is made by its clock, which
  // it reads there
  TTestGraphOAuthChange = class(TGraphOAuthTest)
  protected
    fTicks: integer;
    // the request of an agent ends once its form was accepted
    function ExpiresMeanwhile: TUnixTime;
    // an agent connects again once it was found without any token
    function ConnectsMeanwhile: TUnixTime;
    procedure SetGrantedAt(aAt: TUnixMSTime);
    function GrantedAt: TUnixMSTime;
  published
    procedure Starts;
    procedure ChooseAgain;
    procedure Forgotten;
    procedure Marks;
    procedure NewPassword;
    procedure NewPasswordWhileStopped;
    procedure NewRole;
  end;


implementation

const
  READ_WRITE_ALL = 'scope=graph%3Aread&scope=graph%3Awrite&reach=all';
  NEW_GRAPH = '{"name":"n","graph":{"nodes":[],"links":[]},"base":0}';

function TTestGraphOAuthChange.ExpiresMeanwhile: TUnixTime;
begin
  result := UnixTimeUtc;
  inc(fTicks);
  if fTicks > 1 then
    inc(result, 3600);
end;

function TTestGraphOAuthChange.GrantedAt: TUnixMSTime;
var
  row: TOrmGraphClient;
begin
  result := 0;
  row := TOrmGraphClient.Create;
  try
    if fDaemon.Database.Clients.Find('edith', AGENT, row) then
      result := row.GrantedAt;
  finally
    row.Free;
  end;
end;

procedure TTestGraphOAuthChange.SetGrantedAt(aAt: TUnixMSTime);
var
  row: TOrmGraphClient;
begin
  row := TOrmGraphClient.Create;
  try
    Check(fDaemon.Database.Clients.Find('edith', AGENT, row));
    row.GrantedAt := aAt;
    fDaemon.Database.Clients.Save(row);
  finally
    row.Free;
  end;
end;

function TTestGraphOAuthChange.ConnectsMeanwhile: TUnixTime;
begin
  result := UnixTimeUtc;
  inc(fTicks);
  if fTicks = 1 then
    SetGrantedAt(UnixMSTimeUtc);
end;

procedure TTestGraphOAuthChange.Starts;
begin
  Open;
  try
    // or it would be told that no agent is connected
    Check(not fDaemon.TooEarly);
  finally
    Close;
  end;
end;

procedure TTestGraphOAuthChange.Forgotten;
const
  DAYS = 40 * 24 * 3600 * Int64(1000);
var
  client: TOAuth2Client;
  old: TUnixMSTime;
  meanwhile: boolean;
begin
  for meanwhile := false to true do
  begin
    Open;
    client := NewClient('graph:read');
    try
      client.Revoke(Connect(client, 'edith', READ_ALL).RefreshToken);
      old := UnixMSTimeUtc - DAYS;
      SetGrantedAt(old);
      fTicks := 0;
      if meanwhile then
        fDaemon.OAuth.Server.Clock := ConnectsMeanwhile;
      fDaemon.OAuth.Idle;
      fDaemon.OAuth.Server.Clock := nil;
      if meanwhile then
      begin
        // what was examined is not there any more
        CheckEqual(fTicks, 1);
        Check(GrantedAt > old, 'kept');
        Check(not fDaemon.Database.Clients.Remove('edith', AGENT, old));
        Check(GrantedAt > old);
        Check(fDaemon.Database.Clients.Remove('edith', AGENT, GrantedAt));
      end;
      CheckEqual(GrantedAt, 0, 'forgotten');
      Check(not fDaemon.Database.Clients.Remove('edith', AGENT));
    finally
      client.Free;
      Close;
    end;
  end;
end;

procedure TTestGraphOAuthChange.ChooseAgain;
var
  client: TOAuth2Client;
  page: TPageReader;
  token: TOAuth2TokenResponse;
  before: RawUtf8;
  context: TMcpAuthContext;
  source: IGraphCallerSource;
  service: IGraphService;
  keep: IInterface;
begin
  Open;
  client := NewClient('graph:read graph:write');
  page := TPageReader.Create(AGENTS);
  try
    fDaemon.Service.Save('mine', _JsonFast('{"nodes":[],"links":[]}'));
    fDaemon.Service.Save('kept', _JsonFast('{"nodes":[],"links":[]}'));
    token := Connect(client, 'edith',
      'scope=graph%3Aread&scope=graph%3Awrite&reach=chosen&graph=mine');
    // its user takes writing away, then its request ends while it is answered
    Connect(client, 'edith', 'scope=graph%3Aread&reach=chosen&graph=mine');
    CheckEqual(Call(token.AccessToken, 'get_graph', '{"name":"mine"}'), '');
    before := VariantSaveJson(fDaemon.Service.Agents);
    SignIn(page, client.BeginAuthorization.Url, 'edith');
    fTicks := 0;
    fDaemon.OAuth.Server.Clock := ExpiresMeanwhile;
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_WRITE_ALL);
    fDaemon.OAuth.Server.Clock := nil;
    Check(fTicks > 1, 'after its form was accepted');
    CheckEqual(page.Status, HTTP_BADREQUEST);
    CheckEqual(page.Query, '');
    // the token of before has what it had: neither the graphs nor the rights
    Check(Call(token.AccessToken, 'get_graph', '{"name":"kept"}') <> '');
    Check(Call(token.AccessToken, 'save_graph', NEW_GRAPH) <> '');
    CheckEqual(Call(token.AccessToken, 'get_graph', '{"name":"mine"}'), '');
    CheckEqual(_Safe(_Safe(fDaemon.Service.Agents)^.Values[0])^.U['graphs'],
      _Safe(_Safe(_JsonFast(before))^.Values[0])^.U['graphs']);
    // the rights of a choice do not open the graphs of the next one
    Connect(client, 'edith',
      'scope=graph%3Aread&scope=graph%3Awrite&reach=chosen&graph=mine');
    Check(fDaemon.OAuth.Verifier.VerifyToken(token.AccessToken, RESOURCE,
      context) = mtrValid);
    source := fDaemon.OAuth.Source as IGraphCallerSource;
    source.OpenFor(context, service, keep);
    CheckEqual(RawUtf8ArrayToCsv(service.Names), 'mine');
    service := nil;
    Connect(client, 'edith', READ_ALL);
    try
      source.OpenFor(context, service, keep);
      Check(false, 'the rights of before with the graphs of now');
    except
      on EGraph do
        ;
    end;
    // the next call has both of now
    CheckEqual(Call(token.AccessToken, 'get_graph', '{"name":"kept"}'), '');
    Check(Call(token.AccessToken, 'save_graph', NEW_GRAPH) <> '');
  finally
    service := nil;
    source := nil;
    page.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuthChange.Marks;
var
  user: TGraphUser;
  secret: SpiUtf8;
  hash, mark: RawUtf8;
begin
  secret := TAesPrng.Main.FillRandomHex(10);
  hash := GraphPasswordHash('edith', secret);
  mark := GraphPasswordMark(hash);
  // what checks a login is not in it
  Check(mark <> '');
  Check(PosEx(copy(hash, length(hash) - 85, 40), mark) = 0);
  CheckEqual(GraphPasswordMark(''), '');
  user.Name := 'edith';
  user.Password := secret;
  user.Hash := '';
  Check(GraphPasswordMarkIs(mark, user), 'the same password');
  Check(not GraphPasswordMarkIs('', user));
  Check(not GraphPasswordMarkIs('x' + mark, user));
  user.Password := secret + 'x';
  Check(not GraphPasswordMarkIs(mark, user), 'another password');
  user.Hash := hash;
  Check(GraphPasswordMarkIs(mark, user), 'the same hash');
  user.Hash := GraphPasswordHash('edith', secret);
  Check(not GraphPasswordMarkIs(mark, user), 'nobody can tell');
end;

procedure TTestGraphOAuthChange.NewPassword;
var
  client, second: TOAuth2Client;
  page, late: TPageReader;
  edith, vera, stolen: TOAuth2TokenResponse;
  asked: TOAuth2Authorization;
  code: RawUtf8;
begin
  Open;
  client := NewClient('graph:read');
  second := NewClient('graph:read', OTHER);
  page := TPageReader.Create(AGENTS);
  late := TPageReader.Create(AGENTS);
  try
    fConfig.Users := _JsonFast('[{"Name":"edith","PasswordEnv":"USER_PW",' +
      '"Role":"editor"},{"Name":"vera","PasswordHash":"' +
      GraphPasswordHash('vera', Password) + '","Role":"viewer"}]');
    CheckEqual(fDaemon.SetUsers(fConfig), 3);
    edith := Connect(client, 'edith', READ_ALL);
    Connect(second, 'edith', READ_ALL);
    vera := Connect(client, 'vera', READ_ALL);
    // a configuration which is written again with the same passwords
    CheckEqual(fDaemon.SetUsers(fConfig), 3);
    CheckEqual(Call(edith.AccessToken, 'list_graphs', '{}'), '');
    CheckEqual(Call(vera.AccessToken, 'list_graphs', '{}'), '');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 3);
    // someone who knows the password of edith is connecting two agents
    asked := client.BeginAuthorization;
    SignIn(page, asked.Url, 'edith');
    page.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    code := page.Query;
    Check(code <> '');
    SignIn(late, second.BeginAuthorization.Url, 'edith');
    CheckEqual(late.Status, HTTP_SUCCESS);
    // another password for who uses the variable
    fSecrets.Password := TAesPrng.Main.FillRandomHex(16);
    CheckEqual(fDaemon.SetUsers(fConfig), 3);
    Check(Call(edith.AccessToken, 'list_graphs', '{}') <> '', 'over');
    CheckEqual(Call(vera.AccessToken, 'list_graphs', '{}'), '', 'not hers');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 1);
    try
      client.Refresh(edith.RefreshToken);
      Check(false, 'no other token');
    except
      on E: EOAuth2 do
        Check(E.Error = oeInvalidGrant);
    end;
    // the page where the password of before was given gives nothing
    late.Send(OAUTH_DECIDE, 'decision=allow&' + READ_ALL);
    CheckEqual(late.Status, HTTP_FORBIDDEN);
    CheckEqual(late.Query, '');
    // and the code of before does not come back with the agent of edith
    stolen := client.CompleteAuthorization(asked, code);
    edith := Connect(client, 'edith', READ_ALL);
    CheckEqual(Call(edith.AccessToken, 'list_graphs', '{}'), '');
    Check(Call(stolen.AccessToken, 'list_graphs', '{}') <> '', 'stolen');
    try
      client.Refresh(stolen.RefreshToken);
      Check(false, 'nor its refresh token');
    except
      on E: EOAuth2 do
        Check(E.Error = oeInvalidGrant);
    end;
    // the same with what is kept of a password
    fConfig.Users := _JsonFast('[{"Name":"edith","PasswordEnv":"USER_PW",' +
      '"Role":"editor"},{"Name":"vera","PasswordHash":"' +
      GraphPasswordHash('vera', Password) + '","Role":"viewer"}]');
    CheckEqual(fDaemon.SetUsers(fConfig), 3);
    Check(Call(vera.AccessToken, 'list_graphs', '{}') <> '', 'over');
    CheckEqual(Call(edith.AccessToken, 'list_graphs', '{}'), '');
  finally
    late.Free;
    page.Free;
    second.Free;
    client.Free;
    Close;
  end;
end;

procedure TTestGraphOAuthChange.NewPasswordWhileStopped;
var
  client: TOAuth2Client;
  token: TOAuth2TokenResponse;

  procedure Again;
  begin
    FreeAndNil(fDaemon);
    fDaemon := TOAuthDaemon.Create(fConfig, Executable.ProgramFilePath, fKeep);
  end;

  procedure Clean;
  begin
    DeleteFile(Executable.ProgramFilePath + 'oauth.change.db');
    DeleteFile(Executable.ProgramFilePath + 'oauth.change.oauth.db');
  end;

begin
  Clean;
  Open('oauth.change.db');
  client := NewClient('graph:read');
  try
    token := Connect(client, 'edith', READ_ALL);
    Again;
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    fSecrets.Password := TAesPrng.Main.FillRandomHex(16);
    Again;
    Check(Call(token.AccessToken, 'list_graphs', '{}') <> '', 'over');
    CheckEqual(_Safe(fDaemon.Service.Agents)^.Count, 0);
    CheckEqual(GrantedAt, 0);
  finally
    client.Free;
    Close;
    Clean;
  end;
end;

procedure TTestGraphOAuthChange.NewRole;
var
  client: TOAuth2Client;
  token: TOAuth2TokenResponse;

  procedure Role(const aRole: RawUtf8);
  begin
    fConfig.Users := _JsonFast('[{"Name":"edith","PasswordEnv":"USER_PW",' +
      '"Role":"' + aRole + '"}]');
    CheckEqual(fDaemon.SetUsers(fConfig), 2);
  end;

  function Writes(const aName: RawUtf8): boolean;
  begin
    result := Call(token.AccessToken, 'save_graph', '{"name":"' + aName +
      '","graph":{"nodes":[{"id":"t","kind":"trigger.manual"}],"links":[]},' +
      '"base":0}') = '';
  end;

begin
  Open;
  client := NewClient('graph:read graph:write');
  try
    token := Connect(client, 'edith', READ_WRITE_ALL);
    Check(Writes('one'));
    // the agent stays, and does no more than its user from its next call
    Role('viewer');
    Check(not Writes('two'));
    CheckEqual(Call(token.AccessToken, 'list_graphs', '{}'), '');
    Role('editor');
    Check(Writes('three'));
  finally
    client.Free;
    Close;
  end;
end;

end.
