/// the kind of node which calls a server
// - part of the mormot2-graphs project
unit harness.app.nodes.http;

{
  *****************************************************************************

    - http.request: call a server, with the secret or the credential it needs

    It also asks and keeps the tokens of the oauth2 credentials, for the
    other kinds which use them: harness.app.nodes.mail, harness.app.mcp.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.variants,
  mormot.crypt.core,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds;

type
  /// http.request
  // - its output is {"status":200,"body":...,"headers":"..."}, where body is
  // the parsed JSON, or the text if it is not JSON
  // - with the oauth2 authentication, a token is asked to tokenUrl from a
  // refresh token, or from the client alone, and kept until it expires
  // - with the credential authentication, a stored credential says how: its
  // token is asked in the same way, and a refresh token which its server
  // replaces is stored back
  // - a kept token is the one of what is stored now: other secrets or other
  // servers under the same name have another token
  THttpRequestNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
    fTokenLock: TLightLock;
    fTokens: array of record
      Key: RawUtf8;
      Mark: RawUtf8;
      Token: SpiUtf8;
      Expires: Int64;
    end;
    fRenewLock: TOSLock;
    fMarkKey: RawByteString;
    function Seal(var aText: SpiUtf8): RawUtf8;
    function CredentialMark(const aName, aHosts: RawUtf8;
      aFields: PDocVariantData): RawUtf8;
    function Cached(const aKey, aMark: RawUtf8; out aToken: SpiUtf8): boolean;
    procedure Keep(const aKey, aMark: RawUtf8; const aToken: SpiUtf8;
      aLife: Int64);
    procedure Forget(const aKey: RawUtf8);
    procedure Send(aPublic: boolean; const aCall: THttpCall;
      out aReply: THttpReply);
    function AskToken(aPublic: boolean; const aUrl, aId, aScope: RawUtf8;
      const aSecret, aRefresh: SpiUtf8; out aLife: Int64;
      out aRenewed: SpiUtf8): SpiUtf8;
    function Token(aRun: TNodeRun; aFresh: boolean): SpiUtf8;
  public
    constructor Create(const aHttp: IHttpPort); reintroduce;
    destructor Destroy; override;
    /// the token of an oauth2 credential: kept, or asked to its server
    // - aStale is a token which was refused: another one is asked
    // - aFields is what the caller read of it, which may be old: the token is
    // always the one of the credential as aStore has it now, with its
    // secrets and its servers, and none is given once it was removed
    // - a refresh token which the server replaces is stored back, unless a
    // user stored another one in the meantime: see ICredentialRenewal
    function CredentialToken(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; const aStale: SpiUtf8;
      const aUrl: RawUtf8 = ''; aRestricted: boolean = false): SpiUtf8;
    procedure Execute(aRun: TNodeRun); override;
  end;

/// hide a secret in what a server answered
procedure Mask(var aText: RawUtf8; const aSecret: SpiUtf8);


implementation

{ THttpRequestNode }

constructor THttpRequestNode.Create(const aHttp: IHttpPort);
begin
  inherited Create('http.request', 'HTTP request',
    'Calls a server and returns its answer', 'Network',
    'network-transmit-receive-symbolic', 'orange');
  // since what an agent wrote only reaches public addresses: see Send
  fInfo.Harmless := true;
  When('auth=credential', ['credential']);
  When('auth=bearer|basic|header', ['secret']);
  When('auth=header', ['authHeader']);
  When('auth=oauth2', ['tokenUrl', 'clientId', 'clientSecret', 'refreshToken',
    'scope']);
  Help([
    'Calls an address and gives its answer: status, body (read as JSON when it is JSON, else a text) and headers.',
    '',
    'Body is sent as it is written; a JSON body is sent as JSON. With "Fail on error status", a status of 400 or more fails the node; without it the answer is given whatever its status.',
    '',
    'Authentication: none; a stored credential; a stored secret sent in a header; or OAuth2 with a refresh token. A secret is named, never written in the graph.',
    '',
    'Which servers may be called is set for the whole program or server, not by the graph. What an agent wrote only reaches public addresses of the Internet until a user approves it, whatever this setting.']);
  Gives(['status', 'body', 'headers']);
  fHttp := aHttp;
  fRenewLock.Init;
  // of this process only: a mark says nothing of a secret to another one
  fMarkKey := TAesPrng.Fill(32);
  AddInput('in', 'Call');
  AddOutput('out', 'Answer');
  AddField('method', 'Method', nfChoice, 'GET', 'GET,POST,PUT,PATCH,DELETE');
  AddField('url', 'URL', nfUrl);
  AddField('headers', 'Headers', nfHeaders);
  AddField('body', 'Body', nfJson);
  AddField('failOnError', 'Fail on error status', nfBoolean, 'true');
  AddField('auth', 'Authentication', nfChoice, 'none',
    'none,credential,bearer,basic,header,oauth2');
  AddField('credential', 'Credential', nfCredential);
  AddField('secret', 'Secret name', nfSecret);
  AddField('authHeader', 'Header of the secret', nfText, 'X-Api-Key');
  AddField('tokenUrl', 'Address of the tokens');
  AddField('clientId', 'Client identifier');
  AddField('clientSecret', 'Secret of the client', nfSecret);
  AddField('refreshToken', 'Refresh token', nfSecret);
  AddField('scope', 'Scope');
  Required(['url']);
end;

destructor THttpRequestNode.Destroy;
begin
  fRenewLock.Done;
  FillZero(fMarkKey);
  inherited Destroy;
end;

procedure Mask(var aText: RawUtf8; const aSecret: SpiUtf8);
begin
  // a very short one would hide half of the answer
  if (length(aSecret) >= 4) and
     (PosEx(aSecret, aText) > 0) then
    aText := StringReplaceAll(aText, aSecret, '***');
end;

procedure AddHeader(var aHeaders: RawUtf8; const aLine: RawUtf8);
begin
  if aHeaders <> '' then
    aHeaders := aHeaders + #13#10;
  aHeaders := aHeaders + aLine;
end;

procedure AddPart(var aText: SpiUtf8; const aPart: RawUtf8);
begin
  // with its length: two values are never read as another pair of them
  aText := aText + UInt32ToUtf8(length(aPart)) + ':' + aPart;
end;

type
  PCredentialSnapshot = ^SpiUtf8;

function StoredCredential(const aStore: ICredentialStore;
  const aName, aUrl: RawUtf8; aRestricted: boolean;
  out aFields: variant; out aHosts: RawUtf8;
  aSnapshot: PCredentialSnapshot = nil): boolean;
var
  json: SpiUtf8;
begin
  result := (aStore <> nil) and
            aStore.GetCredential(aName, json, aHosts);
  try
    if not result then
      exit;
    if aUrl <> '' then
      CheckCredentialHost(aName, aHosts, aUrl, aRestricted);
    if aSnapshot <> nil then
      aSnapshot^ := json;
    aFields := _Json(json, JSON_FAST);
  finally
    FillZero(json);
  end;
end;

function THttpRequestNode.Seal(var aText: SpiUtf8): RawUtf8;
var
  digest: THash256;
begin
  // what a token is kept for is compared, never kept: neither a secret nor
  // what would let one be guessed out of this process
  HmacSha256(fMarkKey, aText, digest);
  result := BinToHexLower(@digest, SizeOf(digest));
  FillZero(aText);
end;

function THttpRequestNode.CredentialMark(const aName, aHosts: RawUtf8;
  aFields: PDocVariantData): RawUtf8;
var
  text: SpiUtf8;
  i: PtrInt;
begin
  text := '';
  AddPart(text, aName);
  AddPart(text, aHosts);
  if aFields^.IsObject then
  begin
    // whatever the order its store gives its members in
    aFields^.SortByName;
    for i := 0 to aFields^.Count - 1 do
    begin
      AddPart(text, aFields^.Names[i]);
      AddPart(text, VariantToUtf8(aFields^.Values[i]));
    end;
  end;
  result := Seal(text);
end;

function THttpRequestNode.Cached(const aKey, aMark: RawUtf8;
  out aToken: SpiUtf8): boolean;
var
  i: PtrInt;
  now: Int64;
begin
  result := false;
  now := GetTickCount64;
  fTokenLock.Lock;
  try
    for i := 0 to high(fTokens) do
      if (fTokens[i].Key = aKey) and
         (fTokens[i].Mark = aMark) and
         (fTokens[i].Expires > now) then
      begin
        aToken := fTokens[i].Token;
        result := true;
      end;
  finally
    fTokenLock.UnLock;
  end;
end;

procedure THttpRequestNode.Keep(const aKey, aMark: RawUtf8;
  const aToken: SpiUtf8; aLife: Int64);
var
  i, found: PtrInt;
begin
  if aLife <= 0 then
    aLife := 300;
  // not used in its last minute
  if aLife > 120 then
    dec(aLife, 60);
  fTokenLock.Lock;
  try
    found := -1;
    for i := 0 to high(fTokens) do
      if fTokens[i].Key = aKey then
        found := i;
    if found < 0 then
    begin
      found := length(fTokens);
      SetLength(fTokens, found + 1);
      fTokens[found].Key := aKey;
    end;
    // one token by key: the one of what was there before is forgotten
    fTokens[found].Mark := aMark;
    fTokens[found].Token := aToken;
    fTokens[found].Expires := GetTickCount64 + aLife * 1000;
  finally
    fTokenLock.UnLock;
  end;
end;

procedure THttpRequestNode.Forget(const aKey: RawUtf8);
var
  i: PtrInt;
begin
  fTokenLock.Lock;
  try
    for i := 0 to high(fTokens) do
      if fTokens[i].Key = aKey then
      begin
        fTokens[i].Mark := '';
        fTokens[i].Token := '';
        fTokens[i].Expires := 0;
      end;
  finally
    fTokenLock.UnLock;
  end;
end;

procedure THttpRequestNode.Send(aPublic: boolean; const aCall: THttpCall;
  out aReply: THttpReply);
begin
  if aPublic then
    fHttp.CallPublic(aCall, aReply)
  else
    fHttp.Call(aCall, aReply);
end;

function THttpRequestNode.AskToken(aPublic: boolean;
  const aUrl, aId, aScope: RawUtf8;
  const aSecret, aRefresh: SpiUtf8; out aLife: Int64;
  out aRenewed: SpiUtf8): SpiUtf8;
var
  form, said: RawUtf8;
  call: THttpCall;
  reply: THttpReply;
  doc: PDocVariantData;
  answer: variant;

begin
  if aRefresh <> '' then
    form := 'grant_type=refresh_token&refresh_token=' + UrlEncode(aRefresh)
  else
    form := 'grant_type=client_credentials';
  form := form + '&client_id=' + UrlEncode(aId);
  if aSecret <> '' then
    form := form + '&client_secret=' + UrlEncode(aSecret);
  if aScope <> '' then
    form := form + '&scope=' + UrlEncode(aScope);
  call.Method := 'POST';
  call.Url := aUrl;
  call.Headers := 'Content-Type: application/x-www-form-urlencoded'#13#10 +
    'Accept: application/json';
  call.Body := form;
  Send(aPublic, call, reply);
  answer := _Json(reply.Body, JSON_FAST);
  doc := _Safe(answer);
  result := doc^.U['access_token'];
  if (reply.Status <> 200) or
     (result = '') then
  begin
    said := TokenErrorCode(doc^.U['error']);
    EGraphFailure.RaiseKind('credential', reply.Status,
      'The server of the tokens returned %%',
      [reply.Status, said]);
  end;
  if (PosExChar(#13, result) > 0) or
     (PosExChar(#10, result) > 0) then
    EGraph.RaiseU('The token has a line feed');
  aLife := doc^.I['expires_in'];
  // some servers give a new refresh token each time, and forget the old one
  aRenewed := doc^.U['refresh_token'];
  if (PosExChar(#13, aRenewed) > 0) or
     (PosExChar(#10, aRenewed) > 0) then
    aRenewed := '';
end;

function THttpRequestNode.Token(aRun: TNodeRun; aFresh: boolean): SpiUtf8;
var
  url, api, id, key, mark: RawUtf8;
  secret, refresh, renewed, values: SpiUtf8;
  life: Int64;
begin
  url := TrimU(aRun.Param('tokenUrl'));
  id := TrimU(aRun.Param('clientId'));
  if not IdemPChar(pointer(url), 'HTTPS://') and
     not IdemPChar(pointer(url), 'HTTP://') then
    EGraph.RaiseU('The oauth2 authentication needs the address of the tokens');
  if id = '' then
    EGraph.RaiseU('The oauth2 authentication needs a client identifier');
  // a secret kept for some servers is sent to them only, and so is the
  // token it gives
  api := TrimU(aRun.Param('url'));
  aRun.Secret('clientSecret', api);
  aRun.Secret('refreshToken', api);
  secret := aRun.Secret('clientSecret', url);
  refresh := aRun.Secret('refreshToken', url);
  // the secrets are part of the key by their names only
  key := FormatUtf8('%|%|%|%|%', [url, id, aRun.Param('clientSecret'),
    aRun.Param('refreshToken'), aRun.Param('scope')]);
  // and by what they are now: a secret which was replaced has another token
  values := '';
  AddPart(values, secret);
  AddPart(values, refresh);
  mark := Seal(values);
  if not aFresh and
     Cached(key, mark, result) then
    exit;
  // a refresh token which is replaced can not be stored back in a secret:
  // a credential does it
  result := AskToken(aRun.PublicOnly, url, id, TrimU(aRun.Param('scope')),
    secret, refresh, life, renewed);
  Keep(key, mark, result, life);
end;

function THttpRequestNode.CredentialToken(const aStore: ICredentialStore;
  const aName: RawUtf8; const aFields: variant;
  const aStale: SpiUtf8; const aUrl: RawUtf8; aRestricted: boolean): SpiUtf8;
var
  key, hosts, where, mark: RawUtf8;
  refresh, renewed, snapshot: SpiUtf8;
  fields, after: variant;
  doc: PDocVariantData;
  renewal: ICredentialRenewal;
  life: Int64;
  attempt: integer;
  stored: boolean;

  procedure Unknown;
  begin
    // nothing is kept for a name which may be given to another credential
    Forget(key);
    EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] is unknown', [aName]);
  end;

begin
  result := '';
  key := 'credential|' + aName;
  // a kept token is the one of the credential as it is stored now: not of
  // what had this name before, with other secrets or for other servers
  if not StoredCredential(aStore, aName, aUrl, aRestricted, fields, hosts) then
    Unknown;
  mark := CredentialMark(aName, hosts, _Safe(fields));
  if (aStale = '') and
     Cached(key, mark, result) then
    exit;
  // one at a time: a refresh token which is replaced is used once
  fRenewLock.Lock;
  try
    for attempt := 1 to 2 do
    begin
      // with the refresh token as it is now
      if not StoredCredential(aStore, aName, aUrl, aRestricted, fields, hosts, @snapshot) then
        Unknown;
      doc := _Safe(fields);
      mark := CredentialMark(aName, hosts, doc);
      // another node has just asked it
      if Cached(key, mark, result) and
         (result <> aStale) then
        exit;
      if doc^.U['kind'] <> 'oauth2' then
        EGraph.RaiseUtf8('The credential [%] is not an OAuth2 one', [aName]);
      refresh := doc^.U['refreshToken'];
      result := AskToken({public=}false, doc^.U['tokenUrl'],
        doc^.U['clientId'], doc^.U['scope'], doc^.U['clientSecret'], refresh,
        life, renewed);
      if (renewed <> '') and
         (renewed <> refresh) then
      begin
        // stored back only where the one which was sent still is: a user
        // may have consented again, or removed it, while its server answered
        if aStore.QueryInterface(ICredentialRenewal, renewal) = 0 then
          stored := renewal.RenewCredentialIf(aName, 'refreshToken', hosts, snapshot,
            renewed)
        else
          // A custom store without atomic renewal can still detect an edit
          // made during the request. Only the store can close the final race.
          stored := StoredCredential(aStore, aName, aUrl, aRestricted, after, where) and
                    (CredentialMark(aName, where, _Safe(after)) = mark) and
                    aStore.RenewCredential(aName, 'refreshToken', renewed);
        renewal := nil;
        if not stored then
        begin
          Forget(key);
          result := '';
          continue;
        end;
        doc^.AddOrUpdateValue('refreshToken', RawUtf8(renewed));
        mark := CredentialMark(aName, hosts, doc);
      end;
      // kept and given only if it is the token of what is stored
      if StoredCredential(aStore, aName, aUrl, aRestricted, after, where) and
         (CredentialMark(aName, where, _Safe(after)) = mark) then
      begin
        Keep(key, mark, result, life);
        exit;
      end;
      // it changed while its token was asked: once more with what it is
      result := '';
    end;
    EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] changed while its token was asked', [aName]);
  finally
    fRenewLock.UnLock;
    FillZero(snapshot);
    FillZero(refresh);
    FillZero(renewed);
  end;
end;

procedure THttpRequestNode.Execute(aRun: TNodeRun);
var
  call: THttpCall;
  reply: THttpReply;
  body, fields: variant;
  short, auth, bare, kind, name: RawUtf8;
  secret, line, access: SpiUtf8;
  renewable: boolean;
  i: PtrInt;
begin
  call.Method := UpperCaseU(TrimU(aRun.Param('method')));
  call.Url := TrimU(aRun.Param('url'));
  call.Headers := TrimU(aRun.Param('headers'));
  call.Body := aRun.Param('body');
  if call.Method = '' then
    call.Method := 'GET';
  // the secret is only known here: not in the parameters, nor in the journal
  secret := aRun.Secret('secret', call.Url);
  auth := aRun.Param('auth');
  bare := call.Headers;
  line := '';
  access := '';
  renewable := false;
  kind := auth;
  short := TrimU(aRun.Param('authHeader'));
  if auth = 'credential' then
  begin
    // what the credential is decides how it is sent
    if not aRun.Credential('credential', call.Url, name, fields) then
      EGraph.RaiseU('The credential authentication needs a credential');
    kind := _Safe(fields)^.U['kind'];
    if kind = 'bearer' then
      secret := _Safe(fields)^.U['token']
    else if kind = 'basic' then
    begin
      secret := _Safe(fields)^.U['password'];
      line := 'Authorization: Basic ' + BinToBase64(
        _Safe(fields)^.U['user'] + ':' + secret);
    end
    else if kind = 'header' then
    begin
      secret := _Safe(fields)^.U['value'];
      short := _Safe(fields)^.U['header'];
    end
    else if kind = 'oauth2' then
    begin
      access := CredentialToken(aRun.Credentials, name, fields, '', call.Url);
      renewable := true;
    end
    else
      EGraph.RaiseUtf8('The credential [%] has an unknown kind', [name]);
  end
  else if auth = 'oauth2' then
  begin
    access := Token(aRun, {fresh=}false);
    renewable := true;
  end;
  if kind = 'oauth2' then
    line := 'Authorization: Bearer ' + access
  else if (kind <> '') and
          (kind <> 'none') then
  begin
    if secret = '' then
      EGraph.RaiseUtf8('The % authentication needs a secret', [auth]);
    if (PosExChar(#13, secret) > 0) or
       (PosExChar(#10, secret) > 0) then
      EGraph.RaiseU('The secret has a line feed');
    if kind = 'bearer' then
      line := 'Authorization: Bearer ' + secret
    else if kind = 'basic' then
    begin
      if line = '' then
        line := 'Authorization: Basic ' + BinToBase64(secret);
    end
    else
    begin
      // the name of a header, and nothing more
      if short = '' then
        EGraph.RaiseU('The header of the secret has no name');
      for i := 1 to length(short) do
        if not (short[i] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
          EGraph.RaiseUtf8('[%] is not the name of a header', [short]);
      line := short + ': ' + secret;
    end;
  end;
  if line <> '' then
    AddHeader(call.Headers, line);
  if not IdemPChar(pointer(call.Url), 'HTTP://') and
     not IdemPChar(pointer(call.Url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [call.Url]);
  Send(aRun.PublicOnly, call, reply);
  if renewable and
     (reply.Status = 401) then
  begin
    // the token was revoked before its time: once more with a new one
    if auth = 'credential' then
      access := CredentialToken(aRun.Credentials, name, fields, access, call.Url)
    else
      access := Token(aRun, {fresh=}true);
    call.Headers := bare;
    AddHeader(call.Headers, 'Authorization: Bearer ' + access);
    Send(aRun.PublicOnly, call, reply);
  end;
  // a server which sends back what it received gives no secret to the
  // journal
  Mask(reply.Body, secret);
  Mask(reply.Headers, secret);
  Mask(reply.Body, access);
  Mask(reply.Headers, access);
  if aRun.ParamBool('failOnError') and
     ((reply.Status < 200) or
      (reply.Status >= 400)) then
  begin
    short := reply.Body;
    Utf8TruncateToLength(short, 300);
    // what follows the question mark may be a key
    i := PosExChar('?', call.Url);
    if i > 0 then
      call.Url := copy(call.Url, 1, i - 1) + '?...';
    EGraphFailure.RaiseKind('status', reply.Status,
      '% % returned %: %', [call.Method, call.Url,
      reply.Status, short]);
  end;
  body := _Json(reply.Body, JSON_FAST_FLOAT);
  if not _Safe(body)^.IsObject and
     not _Safe(body)^.IsArray then
    RawUtf8ToVariant(reply.Body, body);
  aRun.Output := _ObjFast([
    'status', reply.Status,
    'body', body,
    'headers', reply.Headers]);
end;

end.
