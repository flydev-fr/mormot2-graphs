/// what the graphs ask to the outside, with no word on how it is done
// - part of the mormot2-graphs project
unit harness.dom.graph.ports;

{
  *****************************************************************************

    - IHttpPort and IMailPort: outgoing requests and mails
    - ISecretStore and ICredentialStore: what is secret, asked by its name
    - ICredentialRenewal: a member of a credential replaced if it did not change
    - UrlServer, HostAllowed, KeptFor: where a secret may be sent

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  harness.dom.graph.value;

type
  /// where the secrets are read, e.g. the environment variables
  // - a graph, its journal and its events only know the name of a secret
  ISecretStore = interface
    ['{2D7A4C90-11B3-4E6F-8A52-7C9E0F1B3D64}']
    /// aHosts^ receives the servers this secret is kept for, as CSV - '' for any
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
  end;

  /// where the credentials are: what a node needs to be known by a server
  // - a credential is a JSON object with its "kind" and what this kind needs
  ICredentialStore = interface
    ['{6E1B9C42-3F7A-4D15-B8E0-5A2C7D94F3B1}']
    /// aHosts receives the servers it is kept for, as CSV - '' for any
    function GetCredential(const aName: RawUtf8; out aFields: SpiUtf8;
      out aHosts: RawUtf8): boolean;
    /// replace one member of a stored credential, e.g. a refresh token which
    // its server has just replaced
    function RenewCredential(const aName, aMember: RawUtf8;
      const aValue: SpiUtf8): boolean;
  end;

  /// what a store of credentials may also know: replace a member only if the credential
  // and its allowed hosts still match the snapshot used for the request
  // - a store has it or not: one which only is an ICredentialStore is asked
  // RenewCredential, as before
  ICredentialRenewal = interface
    ['{B3F2A6D1-94C7-4E58-A1D3-7F60C2E985AB}']
    /// as RenewCredential, but nothing is written and false is returned if
    // the stored JSON differs from aExpected or its hosts differ from aHosts
    // - for a refresh token which its server replaced while a user was
    // storing another one, or removing the credential
    function RenewCredentialIf(const aName, aMember, aHosts: RawUtf8;
      const aExpected, aValue: SpiUtf8): boolean;
  end;

  /// an outgoing HTTP request
  THttpCall = record
    Method: RawUtf8;
    Url: RawUtf8;
    /// one 'Name: value' per line
    Headers: RawUtf8;
    Body: RawUtf8;
  end;

  THttpReply = record
    Status: integer;
    Headers: RawUtf8;
    Body: RawUtf8;
  end;

  /// a mail to be sent
  TMailMessage = record
    /// one or several addresses, separated by commas
    Recipients: RawUtf8;
    Subject: RawUtf8;
    Text: RawUtf8;
    /// the text is HTML
    Html: boolean;
  end;

  /// port to a mail server
  // - raise an exception if the mail was not accepted
  IMailPort = interface
    ['{5F0B8E32-7D41-4A96-B3C8-1E6D2A9F4B70}']
    procedure Send(const aMail: TMailMessage);
  end;

  /// port to the network
  // - raise an exception if the server could not be reached
  IHttpPort = interface
    ['{E41B6D2A-5C77-4F09-8B3E-6A0D9C1F2E58}']
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
    /// as Call, but only to a public address of the Internet, whatever else
    // the settings of this port allow
    // - for what an agent wrote and no user approved: see TNodeRun.PublicOnly
    procedure CallPublic(const aCall: THttpCall; out aReply: THttpReply);
  end;

/// the server and the port of an http or https URL, in lower case
// - returns false for what two programs could read as two servers: a user
// name, a backslash, anything which is not a letter, a digit, a dot or a dash
// - an IPv6 address is therefore not accepted
function UrlServer(const aUrl: RawUtf8; out aHost, aPort: RawUtf8): boolean;

/// raise EGraph if a secret or a credential kept for aHosts may not be sent
// to the server of aUrl
procedure KeptFor(const aWhat, aName, aHosts, aUrl: RawUtf8);

/// check a server against 'host', 'host:port' or '*.domain' patterns
function HostAllowed(const aHost, aPort: RawUtf8;
  const aAllowed: TRawUtf8DynArray): boolean;


/// a public tool lookup may only use credentials bound to specific hosts
procedure CheckCredentialHost(const aName, aHosts, aUrl: RawUtf8; aRestricted: boolean);

/// only known OAuth error codes are safe to include in a failure
function TokenErrorCode(const aCode: RawUtf8): RawUtf8;

implementation

const
  /// what a server of tokens may say of a refusal: the codes of RFC 6749,
  // which are the only words of its answer an error repeats
  TOKEN_ERRORS: array[0..8] of RawUtf8 = (
    'invalid_request', 'invalid_client', 'invalid_grant',
    'unauthorized_client', 'unsupported_grant_type', 'invalid_scope',
    'access_denied', 'server_error', 'temporarily_unavailable');

function TokenErrorCode(const aCode: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  for i := 0 to high(TOKEN_ERRORS) do
    if TOKEN_ERRORS[i] = aCode then
    begin
      result := ' ' + TOKEN_ERRORS[i];
      exit;
    end;
end;

procedure CheckCredentialHost(const aName, aHosts, aUrl: RawUtf8; aRestricted: boolean);
begin
  if aRestricted and (aHosts = '') then
    EGraph.RaiseUtf8('The credential [%] is kept for any server: only ' +
      'a user sends it to an address. Ask the user for the names of ' +
      'the tools', [aName]);
  KeptFor('credential', aName, aHosts, aUrl);
end;

function UrlServer(const aUrl: RawUtf8; out aHost, aPort: RawUtf8): boolean;
var
  url, server, port: RawUtf8;
  i: PtrInt;
begin
  result := false;
  aHost := '';
  aPort := '';
  url := TrimU(aUrl);
  if IdemPChar(pointer(url), 'HTTPS://') then
  begin
    port := '443';
    server := copy(url, 9, maxInt);
  end
  else if IdemPChar(pointer(url), 'HTTP://') then
  begin
    port := '80';
    server := copy(url, 8, maxInt);
  end
  else
    exit;
  i := PosExChar('/', server);
  if i > 0 then
    SetLength(server, i - 1);
  for i := 1 to length(server) do
    if not (server[i] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '-', ':']) then
      exit;
  i := PosExChar(':', server);
  if i > 0 then
  begin
    port := copy(server, i + 1, maxInt);
    SetLength(server, i - 1);
    if (port = '') or
       (length(port) > 5) then
      exit;
    for i := 1 to length(port) do
      if not (port[i] in ['0'..'9']) then
        exit;
  end;
  if server = '' then
    exit;
  aHost := LowerCaseU(server);
  aPort := port;
  result := true;
end;

function HostAllowed(const aHost, aPort: RawUtf8;
  const aAllowed: TRawUtf8DynArray): boolean;
var
  i: PtrInt;
  host, pattern, full: RawUtf8;
begin
  result := true;
  host := LowerCaseU(aHost);
  full := host + ':' + aPort;
  for i := 0 to high(aAllowed) do
  begin
    pattern := LowerCaseU(TrimU(aAllowed[i]));
    if pattern = '' then
      continue;
    if (pattern = host) or
       (pattern = full) then
      exit;
    if (length(pattern) > 2) and
       (pattern[1] = '*') and
       (pattern[2] = '.') and
       (length(host) >= length(pattern)) and
       (copy(host, length(host) - length(pattern) + 2, maxInt) =
          copy(pattern, 2, maxInt)) then
      exit;
  end;
  result := false;
end;

procedure KeptFor(const aWhat, aName, aHosts, aUrl: RawUtf8);
var
  host, port: RawUtf8;
  allowed: TRawUtf8DynArray;
begin
  if aHosts = '' then
    exit;
  // kept for some servers: the graph does not choose where it goes
  CsvToRawUtf8DynArray(pointer(aHosts), allowed);
  if UrlServer(aUrl, host, port) and
     HostAllowed(host, port, allowed) then
    exit;
  if aUrl = '' then
    EGraphFailure.RaiseKind('credential', 0,
      'The % [%] is kept for % and may not be sent to ' +
      'what this node calls', [aWhat, aName, aHosts]);
  if host = '' then
    host := 'this address';
  // never the whole address, which may have a key
  EGraphFailure.RaiseKind('credential', 0,
      'The % [%] may not be sent to %: it is kept for %',
    [aWhat, aName, host, aHosts]);
end;

end.
