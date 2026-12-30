/// who tries the passwords of a server too often
// - part of the mormot2-graphs project
unit harness.serv.remote.guard;

{
  *****************************************************************************

    TGraphGuard counts the failures of each user from each address. After ten
    of them, this user is refused from this address for a while, with its
    password too.

    Never a user alone, nor an address alone: who fails somewhere keeps nobody
    out elsewhere, and an administrator can not be locked out by who only
    knows its name. Nor for good: what is refused meanwhile does not count, a
    session which is open goes on, and nothing is kept once the process ends.

    An address which is not public may be the one of a proxy, and so of
    everyone: it waits for a minute only, and what fails at one door does not
    count at the other. ProxyHeader gives each caller its own address.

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
  mormot.net.sock,
  mormot.ext.oauth2.clients;

const
  /// how many failures of a user are allowed from one address, meanwhile
  GUARD_FAILURES = 10;
  /// for how long they count, and it is then refused: from an address of the
  // Internet, and from one which may be shared
  GUARD_PUBLIC_MS = 15 * 60 * 1000;
  GUARD_SHARED_MS = 60 * 1000;
  /// how many users and addresses are remembered at most
  GUARD_MAX = 2000;

type
  /// where a password is given: the editors, or the page of the agents
  TGraphDoor = (
    gdEditor,
    gdPage);

  /// what the doors of a server share
  IGraphGuard = interface
    ['{5B0C7D1E-94A2-4F63-8E0B-2A7C61D9F384}']
    /// note what a check gave, and return false if it is not to be accepted:
    // aGood is false, or this user is refused from this address
    // - aUser is one of the server: another name never gets in
    function Judged(aDoor: TGraphDoor; const aUser, aAddress: RawUtf8;
      aGood: boolean): boolean;
    /// true if this user already got in from this address of the Internet
    function Knows(const aUser, aAddress: RawUtf8): boolean;
  end;

  /// a user at an address
  TGraphGuarded = record
    Key: RawUtf8;
    Failures: integer;
    /// when its first failure counts no more, or when it may try again
    Ends: Int64;
    /// it got in once
    Known: boolean;
    Seen: Int64;
  end;
  TGraphGuardedDynArray = array of TGraphGuarded;

  /// thread-safe
  TGraphGuard = class(TInterfacedObject, IGraphGuard)
  protected
    fSafe: TLightLock;
    fSeen: TGraphGuardedDynArray;
    fCount: integer;
    function Tick: Int64; virtual;
    function Find(const aKey: RawUtf8): PtrInt;
    /// the place of a new one: of the oldest one once there are too many
    function Add(const aKey: RawUtf8): PtrInt;
  public
    // IGraphGuard methods
    function Judged(aDoor: TGraphDoor; const aUser, aAddress: RawUtf8;
      aGood: boolean): boolean;
    function Knows(const aUser, aAddress: RawUtf8): boolean;
  end;

/// the name of a header as GraphCallerAddress expects it, '' for none
function GraphProxyHeader(const aName: RawUtf8): RawUtf8;

/// the address of who calls, as far as it is known
// - aProxyHeader is where a proxy writes it: only an address which is not
// public is believed, since a caller of the Internet may write any header
function GraphCallerAddress(const aRemote, aHeaders,
  aProxyHeader: RawUtf8): RawUtf8;


implementation

function GraphProxyHeader(const aName: RawUtf8): RawUtf8;
begin
  result := UpperCaseU(TrimU(aName));
  if result <> '' then
    result := result + ':';
end;

function GraphCallerAddress(const aRemote, aHeaders,
  aProxyHeader: RawUtf8): RawUtf8;
var
  said: RawUtf8;
  i: PtrInt;
begin
  result := aRemote;
  if result = '' then
    // what the HTTP server says of a program of this computer
    result := '127.0.0.1';
  if (aProxyHeader = '') or
     OAuth2IsPublicIP(result) then
    exit;
  FindNameValue(aHeaders, pointer(aProxyHeader), said);
  // the last one is what the proxy itself added
  repeat
    i := PosExChar(',', said);
    if i > 0 then
      delete(said, 1, i);
  until i = 0;
  said := TrimU(said);
  if (said <> '') and
     (length(said) <= 45) then
    result := said;
end;

/// a network of the Internet is given to one person: the end of an IPv6
// address is its own choice
function NetworkOf(const aAddress: RawUtf8): RawUtf8;
var
  ip: TNetIP6;
begin
  result := aAddress;
  if (PosExChar(':', aAddress) > 0) and
     ToIP6(aAddress, ip) and
     (ip.L <> 0) then
    result := BinToHexLower(@ip, 8);
end;


{ TGraphGuard }

function TGraphGuard.Tick: Int64;
begin
  result := GetTickCount64;
end;

function KeyOf(aDoor: TGraphDoor; const aUser, aAddress: RawUtf8;
  aPublic: boolean): RawUtf8;
begin
  if aPublic then
    result := NetworkOf(aAddress)
  else
    Join([aAddress, #9, SmallUInt32Utf8[ord(aDoor)]], result);
  Join([LowerCaseU(aUser), #9, result], result);
end;

function TGraphGuard.Find(const aKey: RawUtf8): PtrInt;
begin
  // called within fSafe
  for result := 0 to fCount - 1 do
    if fSeen[result].Key = aKey then
      exit;
  result := -1;
end;

function TGraphGuard.Add(const aKey: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  // called within fSafe
  result := fCount;
  if fCount < GUARD_MAX then
  begin
    if fCount = length(fSeen) then
      SetLength(fSeen, NextGrow(fCount));
    inc(fCount);
  end
  else
  begin
    // who got in is forgotten last
    result := 0;
    for i := 1 to fCount - 1 do
      if (fSeen[i].Known < fSeen[result].Known) or
         ((fSeen[i].Known = fSeen[result].Known) and
          (fSeen[i].Seen < fSeen[result].Seen)) then
        result := i;
  end;
  with fSeen[result] do
  begin
    Key := aKey;
    Failures := 0;
    Ends := 0;
    Known := false;
  end;
end;

function TGraphGuard.Judged(aDoor: TGraphDoor; const aUser, aAddress: RawUtf8;
  aGood: boolean): boolean;
var
  key: RawUtf8;
  now, wait: Int64;
  i: PtrInt;
  internet, locked: boolean;
begin
  internet := OAuth2IsPublicIP(aAddress);
  wait := GUARD_SHARED_MS;
  if internet then
    wait := GUARD_PUBLIC_MS;
  key := KeyOf(aDoor, aUser, aAddress, internet);
  locked := false;
  fSafe.Lock;
  try
    now := Tick;
    i := Find(key);
    if i < 0 then
      i := Add(key);
    with fSeen[i] do
    begin
      if now >= Ends then
        Failures := 0;
      // while it is refused, nothing is noted: it would never end
      result := aGood and
                (Failures < GUARD_FAILURES);
      if result then
      begin
        Failures := 0;
        Known := internet;
      end
      else if Failures < GUARD_FAILURES then
      begin
        inc(Failures);
        locked := Failures = GUARD_FAILURES;
        if locked or
           (Failures = 1) then
          Ends := now + wait;
      end;
      Seen := now;
    end;
  finally
    fSafe.UnLock;
  end;
  if locked then
    TSynLog.Add.Log(sllWarning, 'the user [%] is refused from % for % ' +
      'seconds, after % failures', [aUser, aAddress, wait div 1000,
      GUARD_FAILURES], self);
end;

function TGraphGuard.Knows(const aUser, aAddress: RawUtf8): boolean;
var
  key: RawUtf8;
  i: PtrInt;
begin
  result := OAuth2IsPublicIP(aAddress);
  if not result then
    exit;
  key := KeyOf(gdPage, aUser, aAddress, {public=}true);
  fSafe.Lock;
  i := Find(key);
  result := (i >= 0) and
            fSeen[i].Known;
  fSafe.UnLock;
end;

end.
