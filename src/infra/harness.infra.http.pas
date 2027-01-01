/// outgoing HTTP requests over mormot.net.client
// - part of the mormot2-graphs project
unit harness.infra.http;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.net.sock,
  mormot.net.http,
  mormot.net.client,
  {$ifdef OSPOSIX}
  // without it no https address is reached out of Windows
  mormot.lib.openssl11,
  mormot.crypt.openssl,
  {$endif OSPOSIX}
  harness.dom.graph.value,
  harness.dom.graph.ports;

type
  /// exception raised when a server gave no answer
  EHttpPort = class(ESynException);

  /// which servers may be called
  // - hrPublic: only addresses of the Internet - the default
  // - hrLocal: only this machine and its private networks
  // - hrAll: any address
  // - hrSelection: only the THttpPort.Allowed servers
  THttpReach = (
    hrPublic,
    hrLocal,
    hrAll,
    hrSelection);

  /// IHttpPort over the sockets or the system HTTP client
  // - a new connection is made for each call, so it is thread-safe once its
  // properties are set
  // - redirections are not followed, since they could leave what is allowed
  THttpPort = class(TInterfacedObject, IHttpPort)
  protected
    fTimeoutMs: integer;
    fReach: THttpReach;
    fAllowed: TRawUtf8DynArray;
    fMaxBody: integer;
    fSafe: TLightLock;
    procedure Verify(const aUrl: RawUtf8; aPublic: boolean);
    procedure Exec(const aCall: THttpCall; aPublic: boolean;
      out aReply: THttpReply);
  public
    constructor Create(aTimeoutMs: integer = 30000); reintroduce;
    /// raise EHttpPort if this URL may not be called
    procedure Check(const aUrl: RawUtf8);
    /// raise EHttpPort as well if it does not lead to a public address, even
    // if its server is one of the Allowed ones
    procedure CheckPublic(const aUrl: RawUtf8);
    /// change Reach and Allowed while calls are made by other threads
    procedure Limit(aReach: THttpReach; const aAllowed: TRawUtf8DynArray);
    // IHttpPort methods
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    /// both Reach and Allowed have to accept the server, and it has to be at a
    // public address
    // - the name of the server is checked once more when it is connected: it
    // may lead to another address since
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
    /// which servers may be called, besides the Allowed ones
    property Reach: THttpReach
      read fReach write fReach;
    /// servers which may always be called, whatever Reach is
    // - 'host', 'host:port', or '*.domain' for any of its sub-domains
    property Allowed: TRawUtf8DynArray
      read fAllowed write fAllowed;
    /// a larger answer is an error - 8 MB by default, 0 for no limit
    // - it is still read: this keeps it out of the journal, not of the memory
    property MaxBody: integer
      read fMaxBody write fMaxBody;
  end;

  /// sends nothing to a server which is not at a public address
  // - over our own sockets for https too: the client of the system does not
  // tell where it is connected before the request is sent
  TPublicHttpClient = class(TSimpleHttpClient)
  public
    /// it was connected to an address which is not public
    Refused: boolean;
    constructor Create; reintroduce;
    procedure RawConnect(const Server: TUri); override;
  end;

/// true for this machine, private networks, link-local and reserved addresses
// - aIP is an IPv4 or IPv6 address as text, never a name
// - what is not recognized is seen as local, to be refused by hrPublic
function IsLocalAddress(const aIP: RawUtf8): boolean;

/// an URL without what follows its question mark, which may be a key
function UrlWithoutQuery(const aUrl: RawUtf8): RawUtf8;

function ToText(aReach: THttpReach): RawUtf8; overload;

/// returns false if the text is not public, local, all or selection
function HttpReachFromText(const aText: RawUtf8; out aReach: THttpReach): boolean;


implementation

const
  REACH_TXT: array[THttpReach] of RawUtf8 = (
    'public', 'local', 'all', 'selection');

function ToText(aReach: THttpReach): RawUtf8;
begin
  result := REACH_TXT[aReach];
end;

function HttpReachFromText(const aText: RawUtf8; out aReach: THttpReach): boolean;
var
  r: THttpReach;
begin
  result := true;
  for r := low(r) to high(r) do
    if IdemPropNameU(aText, REACH_TXT[r]) then
    begin
      aReach := r;
      exit;
    end;
  result := false;
end;

function UrlWithoutQuery(const aUrl: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  i := PosExChar('?', aUrl);
  if i = 0 then
    result := aUrl
  else
    result := copy(aUrl, 1, i - 1) + '?...';
end;

function IsLocalAddress(const aIP: RawUtf8): boolean;
var
  ip: RawUtf8;
  b: array[0..3] of byte;
begin
  result := true;
  ip := LowerCaseU(TrimU(aIP));
  if (ip <> '') and
     (ip[1] = '[') then
    ip := copy(ip, 2, length(ip) - 2);
  if ip = '' then
    exit;
  if NetIsIP4(pointer(ip), @b) then
  begin
    case b[0] of
      0, 10, 127:
        exit;
      100:
        if b[1] in [64..127] then // shared address space
          exit;
      169:
        if b[1] = 254 then // link-local, e.g. cloud metadata
          exit;
      172:
        if b[1] in [16..31] then
          exit;
      192:
        if (b[1] = 168) or
           ((b[1] = 0) and
            (b[2] = 0)) then
          exit;
      198:
        if b[1] in [18, 19] then
          exit;
      224..255:
        exit;
    end;
    result := false;
    exit;
  end;
  if PosExChar(':', ip) = 0 then
    exit; // not an address
  if (PosEx('::', ip) = 1) or // unspecified, loopback, IPv4 seen as IPv6
     (ip[1] = 'f') or // fc00::/7 private, fe80::/10 link-local, ff00::/8
     // an IPv4 address carried by IPv6 may be a local one: none is trusted
     (PosEx('64:ff9b:', ip) = 1) or // NAT64
     (PosEx('2002:', ip) = 1) or // 6to4
     (PosEx('2001:0:', ip) = 1) or // Teredo
     (PosEx('2001::', ip) = 1) then
    exit;
  result := false;
end;

constructor THttpPort.Create(aTimeoutMs: integer);
begin
  inherited Create;
  fTimeoutMs := aTimeoutMs;
  fMaxBody := 8 shl 20;
end;

procedure THttpPort.Check(const aUrl: RawUtf8);
begin
  Verify(aUrl, {public=}false);
end;

procedure THttpPort.CheckPublic(const aUrl: RawUtf8);
begin
  Verify(aUrl, {public=}true);
end;

procedure THttpPort.Verify(const aUrl: RawUtf8; aPublic: boolean);
var
  uri: TUri;
  addr: TNetAddr;
  ip: RawUtf8;
  local: boolean;
  reach: THttpReach;
  allowed: TRawUtf8DynArray;
begin
  // as they are now: Limit() may change them at any time
  fSafe.Lock;
  reach := fReach;
  allowed := fAllowed;
  fSafe.UnLock;
  if (not IdemPChar(pointer(aUrl), 'HTTP://') and
      not IdemPChar(pointer(aUrl), 'HTTPS://')) or
     not uri.From(aUrl) or
     (uri.Server = '') then
    EHttpPort.RaiseUtf8('[%] is not a valid URL', [aUrl]);
  if HostAllowed(uri.Server, uri.Port, allowed) then
    reach := hrAll;
  if (reach = hrAll) and
     not aPublic then
    exit;
  if reach = hrSelection then
    EHttpPort.RaiseUtf8('% is not one of the allowed servers', [uri.Server]);
  // a name is checked from the address it leads to
  if addr.SetFrom(uri.Server, uri.Port, nlTcp) <> nrOk then
    EHttpPort.RaiseUtf8('% is unknown', [uri.Server]);
  ip := addr.IP;
  local := IsLocalAddress(ip);
  if aPublic and
     local then
    EHttpPort.RaiseUtf8('% is a local address (%), which a graph written by ' +
      'an agent does not reach before a user approves it', [uri.Server, ip]);
  if (reach = hrPublic) and
     local then
    EHttpPort.RaiseUtf8('% is a local address (%), which is not allowed',
      [uri.Server, ip])
  else if (reach = hrLocal) and
          not local then
    EHttpPort.RaiseUtf8('% is not a local address (%): only those are allowed',
      [uri.Server, ip]);
end;

procedure THttpPort.Limit(aReach: THttpReach;
  const aAllowed: TRawUtf8DynArray);
begin
  fSafe.Lock;
  fReach := aReach;
  fAllowed := aAllowed;
  fSafe.UnLock;
end;

constructor TPublicHttpClient.Create;
begin
  inherited Create({onlyclientsocket=}true);
  // it would connect again by itself, maybe elsewhere, and send at once
  include(Options^.RequestOptions, hcoNoRetry);
end;

procedure TPublicHttpClient.RawConnect(const Server: TUri);
var
  addr: TNetAddr;
begin
  inherited RawConnect(Server);
  // where it is connected, not what its name says now
  Refused := (fHttp = nil) or
             (fHttp.Sock.GetPeer(addr) <> nrOk) or
             IsLocalAddress(addr.IP);
  if Refused then
    EHttpPort.RaiseUtf8('% is not at a public address', [Server.Server]);
end;

procedure THttpPort.Call(const aCall: THttpCall; out aReply: THttpReply);
begin
  Exec(aCall, {public=}false, aReply);
end;

procedure THttpPort.CallPublic(const aCall: THttpCall;
  out aReply: THttpReply);
begin
  Exec(aCall, {public=}true, aReply);
end;

procedure THttpPort.Exec(const aCall: THttpCall; aPublic: boolean;
  out aReply: THttpReply);
var
  client: TSimpleHttpClient;
  headers, mime, line, name: RawUtf8;
  p: PUtf8Char;
begin
  // the content type is not a regular header for the client
  headers := '';
  mime := '';
  p := pointer(aCall.Headers);
  while p <> nil do
  begin
    line := TrimU(GetNextLine(p, p));
    if line = '' then
      continue;
    name := TrimU(copy(line, 1, PosExChar(':', line) - 1));
    if IdemPropNameU(name, 'Content-Type') then
      mime := TrimU(copy(line, PosExChar(':', line) + 1, maxInt))
    else if headers = '' then
      headers := line
    else
      headers := headers + #13#10 + line;
  end;
  if (mime = '') and
     (aCall.Body <> '') then
    mime := 'application/json';
  Verify(aCall.Url, aPublic);
  if aPublic then
    client := TPublicHttpClient.Create
  else
    client := TSimpleHttpClient.Create;
  try
    // A lost response can follow a successful tool call or token rotation.
    // Only the caller knows whether the operation can safely be repeated.
    include(client.Options^.RequestOptions, hcoNoRetryNonIdempotent);
    client.Options^.CreateTimeoutMS := fTimeoutMs;
    client.Options^.RedirectMax := 0;
    try
      aReply.Status := client.Request(aCall.Url, aCall.Method, headers,
        aCall.Body, mime, {keepalive=}0);
    except
      on E: Exception do
        // its message may have the whole URL
        EHttpPort.RaiseUtf8('% % failed: %', [aCall.Method,
          UrlWithoutQuery(aCall.Url), E.ClassType]);
    end;
    if aPublic and
       TPublicHttpClient(client).Refused then
      EHttpPort.RaiseUtf8('% % was not sent: this server is not at a public ' +
        'address', [aCall.Method, UrlWithoutQuery(aCall.Url)]);
    if aReply.Status = 0 then
      EHttpPort.RaiseUtf8('% % failed', [aCall.Method,
        UrlWithoutQuery(aCall.Url)]);
    if (fMaxBody > 0) and
       (length(client.Body) > fMaxBody) then
      EHttpPort.RaiseUtf8('% % answered % bytes, which is too large', [
        aCall.Method, UrlWithoutQuery(aCall.Url), length(client.Body)]);
    // a cookie is a credential: it is not for a journal
    aReply.Headers := '';
    p := pointer(client.Headers);
    while p <> nil do
    begin
      line := GetNextLine(p, p);
      if (line <> '') and
         not IdemPChar(pointer(line), 'SET-COOKIE:') then
        if aReply.Headers = '' then
          aReply.Headers := line
        else
          aReply.Headers := aReply.Headers + #13#10 + line;
    end;
    aReply.Body := client.Body;
  finally
    client.Free;
  end;
end;

end.
