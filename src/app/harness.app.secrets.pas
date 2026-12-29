/// the secrets of the graphs, stored encrypted
// - part of the harness2-pascal project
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
  mormot.core.variants,
  mormot.core.json,
  mormot.crypt.core,
  harness.dom.graph;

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
  /// the kinds of credentials
  CREDENTIAL_KINDS: array[0..3] of RawUtf8 = (
    'bearer', 'basic', 'header', 'oauth2');
  /// what each kind may have
  CREDENTIAL_MEMBERS: array[0..3] of RawUtf8 = (
    'token',
    'user,password',
    'header,value',
    'tokenUrl,authUrl,clientId,clientSecret,refreshToken,scope');
  /// what is shown of a credential: the other members are never given back
  CREDENTIAL_PUBLIC: array[0..6] of RawUtf8 = (
    'kind', 'user', 'header', 'tokenUrl', 'authUrl', 'clientId', 'scope');

type
  /// ISecretStore over the database, then over another store
  TStoredSecrets = class(TInterfacedObject, ISecretStore, ICredentialStore)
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
    /// store or replace a credential - raise EGraph if it can not be
    // - aFields is what CredentialFields() accepts, aHosts as for Put
    procedure PutCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    /// the stored credentials as an array of objects, with their "name",
    // "hosts" and CREDENTIAL_PUBLIC members - never what is secret
    function Credentials: variant;
    /// false without a master key
    function Writable: boolean;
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


{ TStoredSecrets }constructor TStoredSecrets.Create(const aRepository: IGraphRepository;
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
begin
  if fMaster = '' then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a secret has letters, digits, _ . and - only');
  if aValue = '' then
    EGraph.RaiseUtf8('The secret [%] has no value', [aName]);
  Store(aName, aValue, SecretServers(aHosts));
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
  fields: variant;
begin
  if fMaster = '' then
    EGraph.RaiseU('No credential can be stored: this process has no key ' +
      'for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a credential has letters, digits, _ . and - ' +
      'only');
  fields := CredentialFields(aFields);
  Store(aName + SECRETS_CREDENTIAL, VariantSaveJson(fields),
    SecretServers(aHosts));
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
