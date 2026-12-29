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
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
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

type
  /// ISecretStore over the database, then over another store
  TStoredSecrets = class(TInterfacedObject, ISecretStore)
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
    /// false without a master key
    function Writable: boolean;
  end;

/// letters, digits, and _ . - only, up to 100 characters
function IsSecretName(const aName: RawUtf8): boolean;

/// some servers as 'name', 'name:port' or '*.domain' separated by commas,
// trimmed and in lower case - raise EGraph for anything else
function SecretServers(const aHosts: RawUtf8): RawUtf8;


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

function TStoredSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8;
  aHosts: PRawUtf8): boolean;
var
  stored, hosts: RawByteString;
  found: boolean;
begin
  aValue := '';
  if aHosts <> nil then
    aHosts^ := '';
  result := false;
  if (fMaster <> '') and
     IsSecretName(aName) then
  begin
    // not between the two writes of a Put
    fSafe.Lock;
    try
      found := fRepository.LoadSecret(aName, stored);
      if not found or
         not fRepository.LoadSecret(aName + SECRETS_HOSTS, hosts) then
        hosts := '';
    finally
      fSafe.UnLock;
    end;
    if found then
    begin
      // void with another master key, or if the database was changed: its
      // servers are part of what is authenticated
      aValue := Crypt(Sealed(aName, hosts), stored, {encrypt=}false);
      result := aValue <> '';
      if result and
         (aHosts <> nil) then
        aHosts^ := hosts;
      exit;
    end;
  end;
  if fFallback <> nil then
    result := fFallback.Get(aName, aValue, aHosts);
end;

procedure TStoredSecrets.Put(const aName: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
var
  stored: RawByteString;
  hosts: RawUtf8;
begin
  if fMaster = '' then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a secret has letters, digits, _ . and - only');
  if aValue = '' then
    EGraph.RaiseUtf8('The secret [%] has no value', [aName]);
  hosts := SecretServers(aHosts);
  stored := Crypt(Sealed(aName, hosts), aValue, {encrypt=}true);
  if stored = '' then
    EGraph.RaiseUtf8('The secret [%] could not be encrypted', [aName]);
  fSafe.Lock;
  try
    fRepository.SaveSecret(aName, stored);
    if hosts = '' then
      fRepository.DeleteSecret(aName + SECRETS_HOSTS)
    else
      fRepository.SaveSecret(aName + SECRETS_HOSTS, hosts);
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
  result := false;
  if not IsSecretName(aName) then
    exit;
  fSafe.Lock;
  try
    result := fRepository.DeleteSecret(aName);
    fRepository.DeleteSecret(aName + SECRETS_HOSTS);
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
