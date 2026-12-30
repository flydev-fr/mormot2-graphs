/// the sign-in of the users of a server in the page where they connect an agent
// - part of the mormot2-graphs project
unit harness.serv.oauth.login;

{
  *****************************************************************************

    TGraphLogin checks a name and a password against what the server keeps of
    its users. The editors do not come here: they log in by a challenge, and
    never send their password.

    Who tries is slowed down for its address, for the name it tries and for
    everyone, then a name is locked for a while after several failures in a
    row. What is answered never says which one it was, nor if there is such a
    user.

    Whoever knows a name can lock it here. So a user is let through from the
    address it already got in from, by this page or by an editor: there, only
    the failures of this address count - see IGraphGuard.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.log,
  mormot.crypt.core,
  mormot.crypt.secure,
  mormot.crypt.other, // the BCrypt of the passwords is there
  mormot.ext.oauth2,
  mormot.ext.oauth2.clients,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.guard;

const
  /// how many tries a minute from one address, for one name, and in all
  LOGIN_PER_ADDRESS = 10;
  LOGIN_PER_NAME = 10;
  LOGIN_PER_SERVER = 60;
  /// how many failures in a row lock a name, and for how long
  LOGIN_FAILURES = 10;
  LOGIN_LOCK_MS = 15 * 60 * 1000;
  /// what is longer is not a password: it would only cost its hash
  LOGIN_PASSWORD_MAX = 1000;

type
  /// what became of a name and a password
  // - glRefused is a wrong name, a wrong password or a locked name
  // - glTooMany is for who tries too often: nothing was checked
  TGraphLoginResult = (
    glAccepted,
    glRefused,
    glTooMany);

  /// one of the users of a TGraphLogin
  TGraphLoginUser = record
    Name, Hash: RawUtf8;
    Role: TGraphRole;
    /// how many failures in a row, and until when it is then locked
    Failures: integer;
    LockedUntil: Int64;
  end;
  TGraphLoginUserDynArray = array of TGraphLoginUser;

  /// who may sign in
  // - thread-safe
  TGraphLogin = class
  protected
    // one password at a time: each one costs a good part of a core
    fChecking: TOSLock;
    fSafe: TLightLock;
    fUsers: TGraphLoginUserDynArray;
    fNobody: RawUtf8;
    fLimit: TOAuth2RateLimiter;
    fGuard: IGraphGuard;
    function Find(const aName: RawUtf8): PtrInt;
    /// note what a check gave, and return false if this name is locked
    function Judged(const aName: RawUtf8; aGood: boolean): boolean;
  public
    /// aGuard is shared with the editors: one of its own by default
    constructor Create(const aUsers: TGraphUserDynArray;
      const aGuard: IGraphGuard = nil); reintroduce;
    destructor Destroy; override;
    /// who may sign in from now on - raise EGraphRemote as CheckGraphUsers,
    // and nothing is then changed
    procedure SetUsers(const aUsers: TGraphUserDynArray);
    /// aUser is then its name as the configuration writes it
    // - aAddress is the one of who tries, as far as it is known
    // - aMark is then the GraphPasswordMark of its password
    function Check(const aName: RawUtf8; const aPassword: SpiUtf8;
      const aAddress: RawUtf8; out aUser: RawUtf8;
      aMark: PRawUtf8 = nil): TGraphLoginResult;
    /// false if there is no such user now
    function RoleOf(const aUser: RawUtf8; out aRole: TGraphRole): boolean;
    /// the GraphPasswordMark of the password it has now - '' if there is no
    // such user
    function MarkOf(const aUser: RawUtf8): RawUtf8;
  end;

/// true if this is the password GraphPasswordHash(aUser) made aHash of
function GraphPasswordIs(const aHash, aUser: RawUtf8;
  const aPassword: SpiUtf8): boolean;

/// what recognises a password later, from what GraphPasswordHash gave of it
// - its salt and a digest: neither the password nor what checks a login
function GraphPasswordMark(const aHash: RawUtf8): RawUtf8;

/// true if the password of this user is still the one of this mark
// - always false for a Hash which was not the one of the mark, even if it was
// made of the same password: nobody can tell
function GraphPasswordMarkIs(const aMark: RawUtf8;
  const aUser: TGraphUser): boolean;


implementation

const
  /// the two keys at the end of what is kept of a password, in Base64-uri
  KEYS_LEN = 86;
  /// the digest at the end of a mark
  DIGEST_LEN = SizeOf(TSha256Digest) * 2;

function GraphPasswordIs(const aHash, aUser: RawUtf8;
  const aPassword: SpiUtf8): boolean;
var
  format, computed: RawUtf8;
begin
  result := false;
  if (length(aHash) <= KEYS_LEN) or
     (aHash[1] <> '#') then
    exit;
  // the algorithm, its cost and its salt are before the keys
  format := copy(aHash, 1, length(aHash) - KEYS_LEN);
  format[1] := '$';
  computed := ScramPersistedKey(format, aPassword, aUser);
  result := (computed <> '') and
            OAuth2SameText(computed, aHash);
end;

function GraphPasswordMark(const aHash: RawUtf8): RawUtf8;
begin
  result := '';
  if length(aHash) > KEYS_LEN then
    result := copy(aHash, 1, length(aHash) - KEYS_LEN) + Sha256(aHash);
end;

function GraphPasswordMarkIs(const aMark: RawUtf8;
  const aUser: TGraphUser): boolean;
var
  hash: RawUtf8;
begin
  result := false;
  if length(aMark) <= DIGEST_LEN then
    exit;
  hash := aUser.Hash;
  if hash = '' then
  begin
    hash := copy(aMark, 1, length(aMark) - DIGEST_LEN);
    hash[1] := '$';
    hash := ScramPersistedKey(hash, aUser.Password, aUser.Name);
  end;
  result := OAuth2SameText(GraphPasswordMark(hash), aMark);
end;


{ TGraphLogin }

constructor TGraphLogin.Create(const aUsers: TGraphUserDynArray;
  const aGuard: IGraphGuard);
begin
  inherited Create;
  fGuard := aGuard;
  if fGuard = nil then
    fGuard := TGraphGuard.Create;
  fChecking.Init;
  fLimit := TOAuth2RateLimiter.Create;
  // what a name which is not known is checked against: it costs the same time
  fNobody := GraphPasswordHash('nobody', TAesPrng.Main.FillRandomHex(16));
  SetUsers(aUsers);
end;

destructor TGraphLogin.Destroy;
begin
  fLimit.Free;
  fChecking.Done;
  inherited Destroy;
end;

procedure TGraphLogin.SetUsers(const aUsers: TGraphUserDynArray);
var
  before, i: PtrInt;
  kept: RawUtf8;
  fresh: TGraphLoginUserDynArray;
begin
  CheckGraphUsers(aUsers);
  fresh := nil;
  SetLength(fresh, length(aUsers));
  for i := 0 to high(aUsers) do
  begin
    fresh[i].Name := aUsers[i].Name;
    fresh[i].Role := aUsers[i].Role;
    fresh[i].Hash := aUsers[i].Hash;
    if fresh[i].Hash <> '' then
      continue;
    // what is slow is done out of the lock
    kept := '';
    fSafe.Lock;
    before := Find(fresh[i].Name);
    if before >= 0 then
      kept := fUsers[before].Hash;
    fSafe.UnLock;
    if not GraphPasswordIs(kept, aUsers[i].Name, aUsers[i].Password) then
      kept := GraphPasswordHash(aUsers[i].Name, aUsers[i].Password);
    // the same password keeps its salt, and its mark
    fresh[i].Hash := kept;
  end;
  fSafe.Lock;
  for i := 0 to high(fresh) do
  begin
    // a configuration which is written again unlocks nobody
    before := Find(fresh[i].Name);
    if before >= 0 then
    begin
      fresh[i].Failures := fUsers[before].Failures;
      fresh[i].LockedUntil := fUsers[before].LockedUntil;
    end;
  end;
  fUsers := fresh;
  fSafe.UnLock;
end;

function TGraphLogin.Find(const aName: RawUtf8): PtrInt;
begin
  // called within fSafe
  if aName <> '' then
    for result := 0 to high(fUsers) do
      if IdemPropNameU(fUsers[result].Name, aName) then
        exit;
  result := -1;
end;

function TGraphLogin.RoleOf(const aUser: RawUtf8;
  out aRole: TGraphRole): boolean;
var
  i: PtrInt;
begin
  aRole := low(aRole);
  fSafe.Lock;
  i := Find(aUser);
  result := i >= 0;
  if result then
    aRole := fUsers[i].Role;
  fSafe.UnLock;
end;

function TGraphLogin.MarkOf(const aUser: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  fSafe.Lock;
  i := Find(aUser);
  if i >= 0 then
    result := fUsers[i].Hash;
  fSafe.UnLock;
  result := GraphPasswordMark(result);
end;

function TGraphLogin.Judged(const aName: RawUtf8; aGood: boolean): boolean;
var
  i: PtrInt;
  now: Int64;
  locked: boolean;
begin
  now := GetTickCount64;
  locked := false;
  result := false;
  fSafe.Lock;
  i := Find(aName);
  if i >= 0 then
    with fUsers[i] do
      if now >= LockedUntil then
      begin
        result := true;
        if aGood then
          Failures := 0
        else
        begin
          inc(Failures);
          locked := Failures >= LOGIN_FAILURES;
          if locked then
          begin
            Failures := 0;
            LockedUntil := now + LOGIN_LOCK_MS;
          end;
        end;
      end;
  fSafe.UnLock;
  if locked then
    TSynLog.Add.Log(sllWarning, 'sign-in of the agents: the user [%] is ' +
      'locked after % failures', [aName, LOGIN_FAILURES], self);
end;

function TGraphLogin.Check(const aName: RawUtf8; const aPassword: SpiUtf8;
  const aAddress: RawUtf8; out aUser: RawUtf8;
  aMark: PRawUtf8): TGraphLoginResult;
var
  name, hash: RawUtf8;
  now: Int64;
  i: PtrInt;
  known, good, own: boolean;
begin
  aUser := '';
  result := glTooMany;
  now := GetTickCount64;
  // what others do with this name does not count where its user is known
  own := fGuard.Knows(aName, aAddress);
  if not fLimit.Accept('a' + aAddress, LOGIN_PER_ADDRESS, now) or
     (not own and
      (not fLimit.Accept('n' + LowerCaseU(aName), LOGIN_PER_NAME, now) or
       not fLimit.Accept('s', LOGIN_PER_SERVER, now))) then
    exit;
  result := glRefused;
  if (aPassword = '') or
     (length(aPassword) > LOGIN_PASSWORD_MAX) then
    exit;
  fSafe.Lock;
  i := Find(aName);
  known := i >= 0;
  if known then
  begin
    name := fUsers[i].Name;
    hash := fUsers[i].Hash;
  end
  else
  begin
    name := 'nobody';
    hash := fNobody;
  end;
  fSafe.UnLock;
  fChecking.Lock;
  try
    good := GraphPasswordIs(hash, name, aPassword) and
            known;
  finally
    fChecking.UnLock;
  end;
  // a locked name is refused with its password too, and after the same time
  if known and
     (own or
      Judged(aName, good)) and
     fGuard.Judged(gdPage, name, aAddress, good) then
  begin
    aUser := name;
    if aMark <> nil then
      aMark^ := GraphPasswordMark(hash);
    result := glAccepted;
  end;
end;

end.
