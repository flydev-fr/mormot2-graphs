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
    function Get(const aName: RawUtf8; out aValue: SpiUtf8): boolean;
    /// store or replace a secret - raise EGraph if it can not be
    procedure Put(const aName: RawUtf8; const aValue: SpiUtf8);
    function Remove(const aName: RawUtf8): boolean;
    /// the names of what is stored, never the values
    function Names: TRawUtf8DynArray;
    /// false without a master key
    function Writable: boolean;
  end;

/// letters, digits, and _ . - only, up to 100 characters
function IsSecretName(const aName: RawUtf8): boolean;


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

function TStoredSecrets.Get(const aName: RawUtf8; out aValue: SpiUtf8): boolean;
var
  stored: RawByteString;
begin
  aValue := '';
  result := false;
  if (fMaster <> '') and
     IsSecretName(aName) and
     fRepository.LoadSecret(aName, stored) then
  begin
    // void with another master key, or if the database was changed
    aValue := Crypt(aName, stored, {encrypt=}false);
    result := aValue <> '';
    exit;
  end;
  if fFallback <> nil then
    result := fFallback.Get(aName, aValue);
end;

procedure TStoredSecrets.Put(const aName: RawUtf8; const aValue: SpiUtf8);
var
  stored: RawByteString;
begin
  if fMaster = '' then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  if not IsSecretName(aName) then
    EGraph.RaiseU('The name of a secret has letters, digits, _ . and - only');
  if aValue = '' then
    EGraph.RaiseUtf8('The secret [%] has no value', [aName]);
  stored := Crypt(aName, aValue, {encrypt=}true);
  if stored = '' then
    EGraph.RaiseUtf8('The secret [%] could not be encrypted', [aName]);
  fRepository.SaveSecret(aName, stored);
end;

function TStoredSecrets.Remove(const aName: RawUtf8): boolean;
begin
  result := IsSecretName(aName) and
            fRepository.DeleteSecret(aName);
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
