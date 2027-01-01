/// the secrets of the graphs, stored encrypted
// - part of the mormot2-graphs project
unit harness.app.secrets;

{
  *****************************************************************************

    TStoredSecrets keeps the secrets in the database, each one encrypted with
    AES-256-GCM. Their key comes from a master key which is never stored: the
    database alone gives no secret.

    A secret can be written, replaced and removed, but never read back by a
    user: only a node which runs receives its value.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.variants,
  mormot.core.json,
  mormot.crypt.core,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.store;

const
  /// how many times the master key is hashed into the key of the secrets
  SECRETS_ROUNDS = 200000;
  /// the stored value which is not a secret: what is hashed with the master key
  SECRETS_SALT = '#salt';
  /// a master key is refused if shorter
  SECRETS_MIN_KEY = 16;
  /// what follows the name of a secret to store the servers it is kept for
  // - as text: they are not a secret, but the secret is void if they change
  SECRETS_HOSTS = '#hosts';
  /// what follows the name of a credential where it is stored
  SECRETS_CREDENTIAL = '#cred';
  /// what precedes the name of a key of the process itself
  SECRETS_OWN = '#own.';
  /// the kinds of credentials
  CREDENTIAL_KINDS: array[0..3] of RawUtf8 = (
    'bearer', 'basic', 'header', 'oauth2');
  /// what each kind may have
  CREDENTIAL_MEMBERS: array[0..3] of RawUtf8 = (
    'token',
    'user,password',
    'header,value',
    'tokenUrl,authUrl,authParams,clientId,clientSecret,refreshToken,scope');
  /// what is shown of a credential: the other members are never given back
  CREDENTIAL_PUBLIC: array[0..7] of RawUtf8 = (
    'kind', 'user', 'header', 'tokenUrl', 'authUrl', 'authParams', 'clientId',
    'scope');

type
  /// ISecretStore over the database, then over another store
  TStoredSecrets = class(TInterfacedObject, ISecretStore, ICredentialStore,
    ICredentialRenewal)
  protected
    fRepository: IGraphRepository;
    fFallback: ISecretStore;
    fMaster: SpiUtf8;
    fKey: THash256;
    fKeyKnown: boolean;
    fSafe: TOSLock;
    procedure NeedKey;
    function Crypt(const aName: RawUtf8; const aData: RawByteString;
      aEncrypt: boolean): RawByteString;
    function Load(const aRow: RawUtf8; out aValue: SpiUtf8;
      out aHosts: RawUtf8): boolean;
    procedure Store(const aRow: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function Drop(const aRow: RawUtf8): boolean;
  public
    /// seal every stored secret and credential with another key - returns
    // how many, and raise EGraph with nothing changed if one of them can not
    // be read with the present key
    // - the process which starts next needs the new key: the old one reads
    // nothing any more
    function Rekey(const aNewMaster: SpiUtf8): integer;
    /// aFallback is asked for what is not stored - e.g. a TEnvSecrets
    // - without aMasterKey nothing can be stored, and only aFallback answers
    // - raise EGraph if aMasterKey is shorter than SECRETS_MIN_KEY
    constructor Create(const aRepository: IGraphRepository;
      const aMasterKey: SpiUtf8; const aFallback: ISecretStore); reintroduce;
    destructor Destroy; override;
    // ISecretStore methods
    function Get(const aName: RawUtf8; out aValue: SpiUtf8;
      aHosts: PRawUtf8 = nil): boolean;
    /// store or replace a secret - raise EGraph if it can not be
    // - aHosts is where it may be sent, as SecretServers() reads it: a node
    // receives it for these servers only - '' for any server
    procedure Put(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8 = '');
    /// the servers a stored secret is kept for, as CSV - '' for any
    function Hosts(const aName: RawUtf8): RawUtf8;
    function Remove(const aName: RawUtf8): boolean;
    /// the names of what is stored, never the values
    function Names: TRawUtf8DynArray;
    // ICredentialStore methods
    function GetCredential(const aName: RawUtf8; out aFields: SpiUtf8;
      out aHosts: RawUtf8): boolean;
    function RenewCredential(const aName, aMember: RawUtf8;
      const aValue: SpiUtf8): boolean;
    // ICredentialRenewal method
    /// compare the stored JSON and allowed hosts before a rotation
    // - false with nothing written if the credential was removed, or if a
    // user edited it while the server was answering
    function RenewCredentialIf(const aName, aMember, aHosts: RawUtf8;
      const aExpected, aValue: SpiUtf8): boolean;
    /// store or replace a credential - raise EGraph if it can not be
    // - aFields is what CredentialFields() accepts, aHosts as for Put
    procedure PutCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    /// the stored credentials as an array of objects, with their "name",
    // "hosts" and CREDENTIAL_PUBLIC members - never what is secret
    function Credentials: variant;
    /// a random key of 32 bytes which this process needs for itself, in hexa
    // - the same one each time, kept sealed beside the secrets, and sealed
    // again by Rekey: no graph can name it, and neither Names nor Credentials
    // gives it
    // - a new one replaces what can not be read any more, or if aRenew is set
    // - raise EGraph without a master key
    function OwnKey(const aName: RawUtf8; aRenew: boolean = false): SpiUtf8;
    /// false without a master key
    function Writable: boolean;
  end;

  /// lets a user consent to an oauth2 credential, which gives its refresh token
  // - the user opens the address of Start in a browser; the server of the
  // consent then sends the browser to the given address with a code, which
  // Finish exchanges
  // - thread-safe
  TConsents = class
  protected
    fVault: TStoredSecrets;
    fHttp: IHttpPort;
    fLock: TLightLock;
    fLifeMs: Int64;
    fPending: array of record
      State, Name, Verifier, Redirect: RawUtf8;
      Expires: Int64;
    end;
  public
    /// aVault is not owned
    constructor Create(aVault: TStoredSecrets; const aHttp: IHttpPort);
      reintroduce;
    /// the address the user opens to consent to the credential aName
    // - aRedirect is where the answer comes back: on this machine, as
    // http://127.0.0.1:port/path, or an https address
    // - raise EGraph if the credential is not an oauth2 one with an "authUrl"
    function Start(const aName, aRedirect: RawUtf8): RawUtf8;
    /// exchange what came back for a refresh token, and store it
    // - returns the name of the credential
    // - raise EGraph if aState was not given by Start, was used, or is too
    // old, or if the server gives no refresh token
    function Finish(const aState, aCode: RawUtf8): RawUtf8;
    /// how long the user has to consent - ten minutes by default
    property LifeMs: Int64
      read fLifeMs write fLifeMs;
  end;

/// letters, digits, and _ . - only, up to 100 characters
function IsSecretName(const aName: RawUtf8): boolean;

/// some servers as 'name', 'name:port' or '*.domain' separated by commas,
// trimmed and in lower case - raise EGraph for anything else
function SecretServers(const aHosts: RawUtf8): RawUtf8;

/// check the JSON object of a credential, and returns it without its void
// members - raise EGraph if its kind is unknown, if it has a member which
// its kind does not have, or lacks one it needs
function CredentialFields(const aFields: SpiUtf8): variant;


implementation

function IsSecretName(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or
     (length(aName) > 100) then
    exit;
  for i := 1 to length(aName) do
    if not (aName[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-']) then
      exit;
  result := true;
end;


function Sealed(const aName, aHosts: RawUtf8): RawUtf8;
begin
  // what was stored before a secret had servers is still read
  if aHosts = '' then
    result := aName
  else
    result := aName + #10 + aHosts;
end;

function ServersWithin(const aNew, aOld: RawUtf8): boolean;
var
  new, old: TRawUtf8DynArray;
  i: PtrInt;
begin
  // both as SecretServers() gives them - '' is any server
  result := true;
  if aOld = '' then
    exit;
  result := false;
  if aNew = '' then
    exit;
  new := nil;
  old := nil;
  CsvToRawUtf8DynArray(pointer(aNew), new);
  CsvToRawUtf8DynArray(pointer(aOld), old);
  for i := 0 to high(new) do
    if FindPropName(old, TrimU(new[i])) < 0 then
      exit;
  result := true;
end;

function SecretServers(const aHosts: RawUtf8): RawUtf8;
var
  all: TRawUtf8DynArray;
  one, host: RawUtf8;
  i, j, colon: PtrInt;
  ok: boolean;
begin
  result := '';
  if length(aHosts) > 2000 then
    EGraph.RaiseU('Too many servers for one secret');
  CsvToRawUtf8DynArray(pointer(aHosts), all);
  for i := 0 to high(all) do
  begin
    one := LowerCaseU(TrimU(all[i]));
    if one = '' then
      continue;
    host := one;
    colon := PosExChar(':', host);
    ok := true;
    if IdemPChar(pointer(host), '*.') then
    begin
      // any server of a domain, on any port
      delete(host, 1, 2);
      ok := colon = 0;
    end
    else if colon > 0 then
    begin
      ok := (colon < length(host)) and
            (length(host) - colon <= 5);
      for j := colon + 1 to length(host) do
        if not (host[j] in ['0'..'9']) then
          ok := false;
      SetLength(host, colon - 1);
    end;
    if (host = '') or
       (host[1] in ['.', '-']) then
      ok := false;
    for j := 1 to length(host) do
      if not (host[j] in ['a'..'z', '0'..'9', '.', '-']) then
        ok := false;
    if not ok then
      EGraph.RaiseUtf8('[%] is not a server: write its name, name:port, ' +
        'or *.domain', [all[i]]);
    if result <> '' then
      result := result + ',';
    result := result + one;
  end;
end;


function CredentialFields(const aFields: SpiUtf8): variant;
var
  doc: PDocVariantData;
  kind, name, host, port: RawUtf8;
  text: RawUtf8;
  i, j: PtrInt;

  procedure Need(const aMember: RawUtf8);
  begin
    if doc^.U[aMember] = '' then
      EGraph.RaiseUtf8('A % credential needs [%]', [kind, aMember]);
  end;

begin
  result := _Json(aFields, JSON_FAST);
  doc := _Safe(result);
  if not doc^.IsObject then
    EGraph.RaiseU('A credential is a JSON object');
  kind := doc^.U['kind'];
  i := FindPropName(CREDENTIAL_KINDS, kind);
  if i < 0 then
    EGraph.RaiseUtf8('[%] is not a kind of credential: bearer, basic, ' +
      'header or oauth2', [kind]);
  for j := doc^.Count - 1 downto 0 do
  begin
    name := doc^.Names[j];
    if (name <> 'kind') and
       (FindCsvIndex(pointer(CREDENTIAL_MEMBERS[i]), name) < 0) then
      EGraph.RaiseUtf8('A % credential has no [%]', [kind, name]);
    if not VarIsStr(doc^.Values[j]) then
      EGraph.RaiseUtf8('[%] of a credential is a text', [name]);
    text := doc^.U[name];
    if (length(text) > 8000) or
       (PosExChar(#13, text) > 0) or
       (PosExChar(#10, text) > 0) then
      EGraph.RaiseUtf8('[%] of a credential is too long or has a line feed',
        [name]);
    // what is void is not stored
    if text = '' then
      doc^.Delete(j);
  end;
  case i of
    0:
      Need('token');
    1:
      begin
        Need('user');
        Need('password');
        if PosExChar(':', doc^.U['user']) > 0 then
          EGraph.RaiseU('The user of a basic credential has no colon');
      end;
    2:
      begin
        Need('header');
        Need('value');
        text := doc^.U['header'];
        for j := 1 to length(text) do
          if not (text[j] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
            EGraph.RaiseUtf8('[%] is not the name of a header', [text]);
      end;
    3:
      begin
        Need('tokenUrl');
        Need('clientId');
        if not UrlServer(doc^.U['tokenUrl'], host, port) then
          EGraph.RaiseU('The address of the tokens is not an http or https ' +
            'address of a server');
        if (doc^.U['authUrl'] <> '') and
           not UrlServer(doc^.U['authUrl'], host, port) then
          EGraph.RaiseU('The address of the consent is not an http or https ' +
            'address of a server');
      end;
  end;
end;


{ TConsents }

constructor TConsents.Create(aVault: TStoredSecrets; const aHttp: IHttpPort);
begin
  inherited Create;
  fVault := aVault;
  fHttp := aHttp;
  fLifeMs := 600000;
end;

function TConsents.Start(const aName, aRedirect: RawUtf8): RawUtf8;
var
  json: SpiUtf8;
  hosts, state, verifier, auth: RawUtf8;
  fields: variant;
  doc: PDocVariantData;
  digest: THash256;
  i, n: PtrInt;
  now: Int64;
begin
  if not fVault.GetCredential(aName, json, hosts) then
    EGraph.RaiseUtf8('The credential [%] is unknown', [aName]);
  fields := _Json(json, JSON_FAST);
  FillZero(json);
  doc := _Safe(fields);
  auth := doc^.U['authUrl'];
  if (doc^.U['kind'] <> 'oauth2') or
     (auth = '') then
    EGraph.RaiseUtf8('The credential [%] does not say where a user consents: ' +
      'it needs to be an oauth2 one with the address of the consent', [aName]);
  // the code only comes back to this machine, or encrypted
  if (PosExChar(' ', aRedirect) > 0) or
     (PosExChar(#13, aRedirect) > 0) or
     (PosExChar(#10, aRedirect) > 0) or
     not (IdemPChar(pointer(aRedirect), 'HTTPS://') or
          IdemPChar(pointer(aRedirect), 'HTTP://127.0.0.1:') or
          IdemPChar(pointer(aRedirect), 'HTTP://127.0.0.1/') or
          IdemPChar(pointer(aRedirect), 'HTTP://LOCALHOST:') or
          IdemPChar(pointer(aRedirect), 'HTTP://LOCALHOST/')) then
    EGraph.RaiseU('The answer of a consent comes back to this machine, as ' +
      'http://127.0.0.1:port/path, or to an https address');
  state := BinToBase64uri(TAesPrng.Fill(32));
  // only who has it can exchange the code: the browser never sees it
  verifier := BinToBase64uri(TAesPrng.Fill(32));
  digest := Sha256Digest(verifier);
  now := GetTickCount64;
  fLock.Lock;
  try
    // those which nobody answered are forgotten
    n := 0;
    for i := 0 to high(fPending) do
      if fPending[i].Expires > now then
      begin
        if n <> i then
          fPending[n] := fPending[i];
        inc(n);
      end;
    SetLength(fPending, n + 1);
    fPending[n].State := state;
    fPending[n].Name := aName;
    fPending[n].Verifier := verifier;
    fPending[n].Redirect := aRedirect;
    fPending[n].Expires := now + fLifeMs;
  finally
    fLock.UnLock;
  end;
  if PosExChar('?', auth) > 0 then
    result := auth + '&'
  else
    result := auth + '?';
  result := FormatUtf8('%response_type=code&client_id=%&redirect_uri=%&' +
    'state=%&code_challenge=%&code_challenge_method=S256', [result,
    UrlEncode(doc^.U['clientId']), UrlEncode(aRedirect), state,
    BinToBase64uri(@digest, SizeOf(digest))]);
  if doc^.U['scope'] <> '' then
    result := result + '&scope=' + UrlEncode(doc^.U['scope']);
  if doc^.U['authParams'] <> '' then
    result := result + '&' + doc^.U['authParams'];
end;

function TConsents.Finish(const aState, aCode: RawUtf8): RawUtf8;
var
  json, refresh: SpiUtf8;
  hosts, verifier, redirect, form, said: RawUtf8;
  fields, answer: variant;
  doc: PDocVariantData;
  call: THttpCall;
  reply: THttpReply;
  i, found: PtrInt;
  expires: Int64;
begin
  result := '';
  expires := 0;
  fLock.Lock;
  try
    found := -1;
    for i := 0 to high(fPending) do
      if (aState <> '') and
         (fPending[i].State = aState) then
        found := i;
    if found >= 0 then
    begin
      result := fPending[found].Name;
      verifier := fPending[found].Verifier;
      redirect := fPending[found].Redirect;
      expires := fPending[found].Expires;
      // an answer is given once
      for i := found to high(fPending) - 1 do
        fPending[i] := fPending[i + 1];
      SetLength(fPending, length(fPending) - 1);
    end;
  finally
    fLock.UnLock;
  end;
  if found < 0 then
    EGraph.RaiseU('This answer of a consent is not expected: ask for the ' +
      'consent again');
  if GetTickCount64 > expires then
    EGraph.RaiseU('This answer of a consent comes too late: ask for the ' +
      'consent again');
  if aCode = '' then
    EGraph.RaiseU('The answer of the consent has no code');
  if not fVault.GetCredential(result, json, hosts) then
    EGraph.RaiseUtf8('The credential [%] is unknown', [result]);
  try
    fields := _Json(json, JSON_FAST);
    doc := _Safe(fields);
    form := FormatUtf8('grant_type=authorization_code&code=%&redirect_uri=%&' +
      'client_id=%&code_verifier=%', [UrlEncode(aCode), UrlEncode(redirect),
      UrlEncode(doc^.U['clientId']), verifier]);
    if doc^.U['clientSecret'] <> '' then
      form := form + '&client_secret=' + UrlEncode(doc^.U['clientSecret']);
    call.Method := 'POST';
    call.Url := doc^.U['tokenUrl'];
    call.Headers := 'Content-Type: application/x-www-form-urlencoded'#13#10 +
      'Accept: application/json';
    call.Body := form;
    fHttp.Call(call, reply);
    answer := _Json(reply.Body, JSON_FAST);
    doc := _Safe(answer);
    if reply.Status <> 200 then
    begin
      said := TokenErrorCode(doc^.U['error']);
      EGraph.RaiseUtf8('The server of the tokens returned %%',
        [reply.Status, said]);
    end;
    refresh := doc^.U['refresh_token'];
    if (refresh = '') or
       (PosExChar(#13, refresh) > 0) or
       (PosExChar(#10, refresh) > 0) then
      EGraph.RaiseUtf8('The server gave no refresh token for [%]: some ask for ' +
        'more in the address of the consent, as access_type=offline&' +
        'prompt=consent', [result]);
    if not fVault.RenewCredentialIf(result, 'refreshToken', hosts, json, refresh) then
      EGraph.RaiseUtf8('The credential [%] changed during consent', [result]);
  finally
    FillZero(json);
    FillZero(refresh);
  end;
end;


{ TStoredSecrets }

constructor TStoredSecrets.Create(const aRepository: IGraphRepository;
  const aMasterKey: SpiUtf8; const aFallback: ISecretStore);
begin
  inherited Create;
  if (aMasterKey <> '') and
     (length(aMasterKey) < SECRETS_MIN_KEY) then
    EGraph.RaiseUtf8('The key of the secrets needs at least % characters',
      [SECRETS_MIN_KEY]);
  fSafe.Init;
  fRepository := aRepository;
  fFallback := aFallback;
  fMaster := aMasterKey;
end;

destructor TStoredSecrets.Destroy;
begin
  FillZero(fKey);
  FillZero(fMaster);
  fSafe.Done;
  inherited Destroy;
end;

function TStoredSecrets.Writable: boolean;
begin
  result := fMaster <> '';
end;

procedure TStoredSecrets.NeedKey;
var
  salt: RawByteString;
begin
  // slow on purpose, so only once
  fSafe.Lock;
  try
    if fKeyKnown then
      exit;
    if not fRepository.LoadSecret(SECRETS_SALT, salt) or
       (length(salt) < 16) then
    begin
      salt := TAesPrng.Fill(32);
      fRepository.SaveSecret(SECRETS_SALT, salt);
    end;
    Pbkdf2HmacSha256(fMaster, salt, SECRETS_ROUNDS, fKey);
    fKeyKnown := true;
  finally
    fSafe.UnLock;
  end;
end;

function TStoredSecrets.Crypt(const aName: RawUtf8; const aData: RawByteString;
  aEncrypt: boolean): RawByteString;
var
  aes: TAesGcm;
begin
  NeedKey;
  aes := TAesGcm.Create(fKey, 256);
  try
    // its name is authenticated: a stored value can not be given to another
    result := aes.MacAndCrypt(aData, aEncrypt, {ivatbeginning=}true, aName);
  finally
    aes.Free;
  end;
end;

function TStoredSecrets.Load(const aRow: RawUtf8; out aValue: SpiUtf8;
  out aHosts: RawUtf8): boolean;
var
  stored, hosts: RawByteString;
begin
  aValue := '';
  aHosts := '';
  // not between the two writes of a Store
  fSafe.Lock;
  try
    result := fRepository.LoadSecret(aRow, stored);
    if not result or
       not fRepository.LoadSecret(aRow + SECRETS_HOSTS, hosts) then
      hosts := '';
  finally
    fSafe.UnLock;
  end;
  if not result then
    exit;
  // void with another master key, or if the database was changed: its
  // servers are part of what is authenticated
  aValue := Crypt(Sealed(aRow, hosts), stored, {encrypt=}false);
  result := aValue <> '';
  if result then
    aHosts := hosts;
end;

procedure TStoredSecrets.Store(const aRow: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
var
  stored: RawByteString;
begin
  stored := Crypt(Sealed(aRow, aHosts), aValue, {encrypt=}true);
  if stored = '' then
    EGraph.RaiseUtf8('[%] could not be encrypted', [aRow]);
  fSafe.Lock;
  try
    fRepository.SaveSecret(aRow, stored);
    if aHosts = '' then
      fRepository.DeleteSecret(aRow + SECRETS_HOSTS)
    else
      fRepository.SaveSecret(aRow + SECRETS_HOSTS, aHosts);
  finally
    fSafe.UnLock;
  end;
end;

function TStoredSecrets.Drop(const aRow: RawUtf8): boolean;
begin
  fSafe.Lock;
  try
    result := fRepository.DeleteSecret(aRow);
    fRepository.DeleteSecret(aRow + SECRETS_HOSTS);
  finally
    fSafe.UnLock;
  end;
end;

function TStoredSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
var
  hosts: RawUtf8;
  there: RawByteString;
begin
  aValue := '';
  if aHosts <> nil then
    aHosts^ := '';
  if (fMaster <> '') and
     IsSecretName(aName) and
     fRepository.LoadSecret(aName, there) then
  begin
    // stored: the environment is not asked, even if it can not be read
    result := Load(aName, aValue, hosts);
    if result and
       (aHosts <> nil) then
      aHosts^ := hosts;
    exit;
  end;
  result := (fFallback <> nil) and
            fFallback.Get(aName, aValue, aHosts);
end;

procedure TStoredSecrets.Put(const aName: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
var
  kept: SpiUtf8;
  hosts: RawUtf8;
begin
  if fMaster = '' then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a secret has letters, digits, _ . and - only');
  if aValue = '' then
  begin
    // its servers are changed, and its value is the one which was stored:
    // only to fewer servers, or whoever may write a secret could have it
    // sent to a server of its own
    fSafe.Lock;
    try
      if not Load(aName, kept, hosts) then
        EGraph.RaiseUtf8('The secret [%] has no value', [aName]);
      try
        if not ServersWithin(SecretServers(aHosts), hosts) then
          EGraph.RaiseUtf8('The secret [%] would go to other servers: give ' +
            'its value again', [aName]);
        Store(aName, kept, SecretServers(aHosts));
      finally
        FillZero(kept);
      end;
    finally
      fSafe.UnLock;
    end;
    exit;
  end;
  Store(aName, aValue, SecretServers(aHosts));
end;

function TStoredSecrets.OwnKey(const aName: RawUtf8;
  aRenew: boolean): SpiUtf8;
var
  hosts: RawUtf8;
begin
  if fMaster = '' then
    EGraph.RaiseU('No key can be kept: this process has no key for the secrets');
  fSafe.Lock;
  try
    if not aRenew and
       Load(SECRETS_OWN + aName, result, hosts) then
      exit;
    result := TAesPrng.Main.FillRandomHex(32);
    Store(SECRETS_OWN + aName, result, '');
  finally
    fSafe.UnLock;
  end;
end;

function TStoredSecrets.Hosts(const aName: RawUtf8): RawUtf8;
var
  hosts: RawByteString;
begin
  result := '';
  if IsSecretName(aName) and
     fRepository.LoadSecret(aName + SECRETS_HOSTS, hosts) then
    result := hosts;
end;

function TStoredSecrets.Remove(const aName: RawUtf8): boolean;
begin
  result := IsSecretName(aName) and
            Drop(aName);
end;

function TStoredSecrets.GetCredential(const aName: RawUtf8;
  out aFields: SpiUtf8; out aHosts: RawUtf8): boolean;
begin
  aFields := '';
  aHosts := '';
  result := (fMaster <> '') and
            IsSecretName(aName) and
            Load(aName + SECRETS_CREDENTIAL, aFields, aHosts);
end;

procedure TStoredSecrets.PutCredential(const aName: RawUtf8;
  const aFields: SpiUtf8; const aHosts: RawUtf8);
var
  fields, given, before: variant;
  new, old: PDocVariantData;
  json, merged: SpiUtf8;
  hosts: RawUtf8;
  i, kept: PtrInt;
begin
  if fMaster = '' then
    EGraph.RaiseU('No credential can be stored: this process has no key ' +
      'for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a credential has letters, digits, _ . and - ' +
      'only');
  // read and written as one, as a renewal is
  fSafe.Lock;
  try
    given := _Json(aFields, JSON_FAST);
    new := _Safe(given);
    kept := 0;
    if new^.IsObject and
       GetCredential(aName, json, hosts) then
    begin
      before := _Json(json, JSON_FAST);
      old := _Safe(before);
      if old^.U['kind'] = new^.U['kind'] then
        for i := 0 to old^.Count - 1 do
          if (FindPropName(CREDENTIAL_PUBLIC, old^.Names[i]) < 0) and
             (new^.U[old^.Names[i]] = '') and
             (VariantToUtf8(old^.Values[i]) <> '') then
          begin
            // a secret which is not given again is the one which was stored,
            // as long as it goes where it went: or whoever may write a
            // credential could have it sent to a server of its own
            if not ServersWithin(SecretServers(aHosts), hosts) or
               (new^.U['tokenUrl'] <> old^.U['tokenUrl']) then
              EGraph.RaiseUtf8('The servers of [%] change: give its secrets ' +
                'again', [aName]);
            // a consent was given for a scope: another one asks for it again
            if (old^.Names[i] = 'refreshToken') and
               (new^.U['scope'] <> old^.U['scope']) then
              continue;
            new^.AddOrUpdateValue(old^.Names[i], old^.Values[i]);
            inc(kept);
          end;
    end;
    if kept = 0 then
      fields := CredentialFields(aFields)
    else
    begin
      merged := VariantSaveJson(given);
      try
        fields := CredentialFields(merged);
      finally
        FillZero(merged);
      end;
    end;
    Store(aName + SECRETS_CREDENTIAL, VariantSaveJson(fields),
      SecretServers(aHosts));
  finally
    fSafe.UnLock;
    FillZero(json);
  end;
end;

function TStoredSecrets.RenewCredential(const aName, aMember: RawUtf8;
  const aValue: SpiUtf8): boolean;
var
  json: SpiUtf8;
  hosts: RawUtf8;
  fields: variant;
begin
  // read and written as one: two renewals do not undo each other
  fSafe.Lock;
  try
    result := GetCredential(aName, json, hosts);
    if not result then
      exit;
    fields := _Json(json, JSON_FAST);
    _Safe(fields)^.AddOrUpdateValue(aMember, RawUtf8(aValue));
    Store(aName + SECRETS_CREDENTIAL, VariantSaveJson(fields), hosts);
  finally
    fSafe.UnLock;
    FillZero(json);
  end;
end;

function TStoredSecrets.RenewCredentialIf(const aName, aMember, aHosts: RawUtf8;
  const aExpected, aValue: SpiUtf8): boolean;
var
  json: SpiUtf8;
  hosts: RawUtf8;
  fields: variant;
begin
  // compared and written as one: what a user stored in the meantime, or
  // removed, is not undone by who read it before
  fSafe.Lock;
  try
    result := GetCredential(aName, json, hosts) and
              (hosts = aHosts) and
              (json = aExpected);
    if result then
    begin
      fields := _Json(json, JSON_FAST);
      _Safe(fields)^.AddOrUpdateValue(aMember, RawUtf8(aValue));
      Store(aName + SECRETS_CREDENTIAL, VariantSaveJson(fields), hosts);
    end;
  finally
    fSafe.UnLock;
    FillZero(json);
  end;
end;

function TStoredSecrets.RemoveCredential(const aName: RawUtf8): boolean;
begin
  result := IsSecretName(aName) and
            Drop(aName + SECRETS_CREDENTIAL);
end;

function TStoredSecrets.Credentials: variant;
var
  all: TRawUtf8DynArray;
  name, hosts: RawUtf8;
  json: SpiUtf8;
  fields, info: variant;
  doc: PDocVariantData;
  i, j, n: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  if fMaster = '' then
    exit;
  all := fRepository.SecretNames;
  n := length(SECRETS_CREDENTIAL);
  for i := 0 to high(all) do
  begin
    name := copy(all[i], 1, length(all[i]) - n);
    if (all[i] <> name + SECRETS_CREDENTIAL) or
       not IsSecretName(name) or
       not GetCredential(name, json, hosts) then
      continue;
    fields := _Json(json, JSON_FAST);
    FillZero(json);
    doc := _Safe(fields);
    info := _ObjFast(['name', name, 'hosts', hosts]);
    // what is not a secret, and nothing else
    for j := 0 to doc^.Count - 1 do
      if FindPropName(CREDENTIAL_PUBLIC, doc^.Names[j]) >= 0 then
        TDocVariantData(info).AddValue(doc^.Names[j], doc^.Values[j]);
    if doc^.U['kind'] = 'oauth2' then
      TDocVariantData(info).AddValue('renewable',
        doc^.U['refreshToken'] <> '');
    TDocVariantData(result).AddItem(info);
  end;
end;

function TStoredSecrets.Rekey(const aNewMaster: SpiUtf8): integer;
var
  all, names: TRawUtf8DynArray;
  values: TRawByteStringDynArray;
  plain: array of SpiUtf8;
  hosts: TRawUtf8DynArray;
  salt: RawByteString;
  one: SpiUtf8;
  where: RawUtf8;
  old: THash256;
  i, n: PtrInt;
begin
  result := 0;
  if fMaster = '' then
    EGraph.RaiseU('This process has no key for the secrets: there is nothing ' +
      'to change');
  if length(aNewMaster) < SECRETS_MIN_KEY then
    EGraph.RaiseUtf8('The key of the secrets needs at least % characters',
      [SECRETS_MIN_KEY]);
  if aNewMaster = fMaster then
    EGraph.RaiseU('The new key of the secrets is the present one');
  NeedKey;
  fSafe.Lock;
  try
    // everything is read with the present key before anything is written
    all := fRepository.SecretNames;
    names := nil;
    plain := nil;
    hosts := nil;
    n := 0;
    try
      for i := 0 to high(all) do
      begin
        if (all[i] = SECRETS_SALT) or
           EndWith(all[i], UpperCase(SECRETS_HOSTS)) then
          continue;
        if not Load(all[i], one, where) then
          EGraph.RaiseUtf8('[%] can not be read with the present key: ' +
            'nothing was changed', [all[i]]);
        SetLength(names, n + 1);
        SetLength(plain, n + 1);
        SetLength(hosts, n + 1);
        names[n] := all[i];
        plain[n] := one;
        hosts[n] := where;
        inc(n);
        FillZero(one);
      end;
      // then sealed with the new one, and written as one
      old := fKey;
      salt := TAesPrng.Fill(32);
      Pbkdf2HmacSha256(aNewMaster, salt, SECRETS_ROUNDS, fKey);
      try
        values := nil;
        SetLength(values, n + 1);
        SetLength(names, n + 1);
        for i := 0 to n - 1 do
        begin
          values[i] := Crypt(Sealed(names[i], hosts[i]), plain[i],
            {encrypt=}true);
          if values[i] = '' then
            EGraph.RaiseUtf8('[%] could not be encrypted: nothing was ' +
              'changed', [names[i]]);
        end;
        names[n] := SECRETS_SALT;
        values[n] := salt;
        fRepository.SaveSecrets(names, values);
      except
        fKey := old;
        FillZero(old);
        raise;
      end;
      FillZero(old);
      FillZero(fMaster);
      fMaster := aNewMaster;
      // the ones of the process itself are not what its user stored
      for i := 0 to n - 1 do
        if not StartWithExact(names[i], SECRETS_OWN) then
          inc(result);
    finally
      for i := 0 to high(plain) do
        FillZero(plain[i]);
    end;
  finally
    fSafe.UnLock;
  end;
end;
function TStoredSecrets.Names: TRawUtf8DynArray;
var
  all: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := nil;
  all := fRepository.SecretNames;
  for i := 0 to high(all) do
    if IsSecretName(all[i]) then
      AddRawUtf8(result, all[i]);
end;

end.
