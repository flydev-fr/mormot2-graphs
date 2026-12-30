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
  mormot.core.variants,
  mormot.ai.mcp,
  mormot.ext.oauth2,
  mormot.ext.oauth2.client,
  harness.dom.client,
  harness.dom.graph.value,
  harness.serv.graph.api,
  harness.serv.graph.mcp.tool,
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
    procedure ChooseAgain;
    procedure Forgotten;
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

end.
