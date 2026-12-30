/// a token of this computer, kept in a file which only its account reads
// - part of the harness2-pascal project
unit harness.infra.tokenfile;

{
  *****************************************************************************

    TokenFromFile gives the token of a file, and makes this file with a random
    one if it is missing.

    The file has its rights from the start: nobody else can open it between
    its creation and the writing of the token. The token is never in a log nor
    in the message of an exception, which only name the file.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  {$ifdef OSWINDOWS}
  windows,
  mormot.core.os.security,
  {$else}
  baseunix,
  {$endif OSWINDOWS}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.crypt.core;

const
  /// the shortest token which is taken from a file, in characters
  TOKEN_MIN = 32;
  /// the longest one
  TOKEN_MAX = 1024;

type
  /// exception raised when a file has no token, or could not be made
  ETokenFile = class(ESynException);

/// the token of a file, which is made with a random one if it is missing
// - only the account of this process may then read it: mode 600 on POSIX, and
// on Windows an access control list with this account alone, which takes
// nothing from the folder - a file system which has no rights keeps none
// - the rights of a file which is already there are not changed
// - raise ETokenFile if what it has can not be a token: from TOKEN_MIN to
// TOKEN_MAX visible characters on one line
function TokenFromFile(const aFile: TFileName): SpiUtf8;


implementation

// a new file for this account alone - 0 if it is there already, or can not be
function CreatePrivate(const aFile: TFileName): THandle;
{$ifdef OSWINDOWS}
var
  rights: TSecurityDescriptor;
  binary: RawSecurityDescriptor;
  security: TSecurityAttributes;
  name: SynUnicode;
begin
  result := 0;
  // "P" is protected: what the folder gives is not inherited
  rights.Clear;
  if rights.FromText(FormatUtf8('D:P(A;;FA;;;%)', [CurrentSid])) <>
       atpSuccess then
    exit;
  binary := rights.ToBinary;
  FillCharFast(security, SizeOf(security), 0);
  security.nLength := SizeOf(security);
  security.lpSecurityDescriptor := pointer(binary);
  name := SynUnicode(aFile);
  result := CreateFileW(pointer(name), GENERIC_WRITE, 0, @security,
    CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
  if not ValidHandle(result) then
    result := 0;
end;
{$else}
begin
  result := FpOpen(aFile, O_CREAT or O_EXCL or O_WRONLY, &600);
  if not ValidHandle(result) then
    result := 0;
end;
{$endif OSWINDOWS}

function TokenFromFile(const aFile: TFileName): SpiUtf8;
var
  f: THandle;
  i: PtrInt;
  written: boolean;
  content: RawByteString;
begin
  result := '';
  if not FileExists(aFile) then
  begin
    f := CreatePrivate(aFile);
    if f <> 0 then
    begin
      result := TAesPrng.Main.FillRandomHex(32);
      written := FileWrite(f, pointer(result)^, length(result)) =
        length(result);
      FileClose(f);
      if written then
        exit;
      FillZero(result);
      result := '';
      DeleteFile(aFile);
    end;
    // else another process may just have made it
    if not FileExists(aFile) then
      ETokenFile.RaiseUtf8('The file % could not be made for the token: %',
        [aFile, GetErrorText(GetLastError)]);
  end;
  content := StringFromFile(aFile);
  result := TrimU(content);
  FillZero(content);
  i := 1;
  while (i <= length(result)) and
        (result[i] in ['!'..'~']) do
    inc(i);
  if (i <= length(result)) or
     (length(result) < TOKEN_MIN) or
     (length(result) > TOKEN_MAX) then
  begin
    FillZero(result);
    result := '';
    ETokenFile.RaiseUtf8('% has no token: it should be one line of % to % ' +
      'visible characters. Remove this file to have a new one', [aFile,
      TOKEN_MIN, TOKEN_MAX]);
  end;
end;

end.