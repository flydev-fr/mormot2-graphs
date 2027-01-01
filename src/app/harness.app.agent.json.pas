/// strict JSON for agent policies and results
unit harness.app.agent.json;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  math,
  variants,
  mormot.core.base,
  mormot.core.text,
  mormot.core.unicode,
  mormot.core.variants;

/// Parse one complete value, rejecting ambiguous names and invalid UTF-8.
function StrictJson(const aText: RawUtf8; out aValue: variant): RawUtf8;

implementation

const
  /// how deep the objects and arrays of a text may nest
  MAX_JSON_DEPTH = 32;
  /// how many values a text may hold
  MAX_JSON_VALUES = 100000;
  /// how many properties an object may hold: each name is compared to the
  // previous ones
  MAX_JSON_MEMBERS = 256;
  BAD_JSON = 'it is not valid JSON';

type
  /// reads one JSON value as the standard says, and nothing more
  // - the parser of mORMot accepts more than JSON (names with no quote,
  // comments, a name twice): what a model wrote is read by this one
  TStrictJson = class
  protected
    fText: RawUtf8;
    fPos, fLen: PtrInt;
    fValues: integer;
    fError: RawUtf8;
    function Cur: AnsiChar;
    procedure Blank;
    function Word(const aWord: RawUtf8): boolean;
    function Hex4(aAt, aStop: PtrInt; out aCode: cardinal): boolean;
    function Text(out aText: RawUtf8): boolean;
    function Number(out aValue: variant): boolean;
    function Value(aDepth: integer; out aValue: variant): boolean;
  public
    /// the reason why aText is not one JSON value, or ''
    function Parse(const aText: RawUtf8; out aValue: variant): RawUtf8;
  end;

{ TStrictJson }

function TStrictJson.Cur: AnsiChar;
begin
  if fPos <= fLen then
    result := fText[fPos]
  else
    result := #0;
end;

procedure TStrictJson.Blank;
begin
  while (fPos <= fLen) and (fText[fPos] in [' ', #9, #10, #13]) do
    inc(fPos);
end;

function TStrictJson.Word(const aWord: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if fPos + length(aWord) - 1 > fLen then
    exit;
  for i := 1 to length(aWord) do
    if fText[fPos + i - 1] <> aWord[i] then
      exit;
  inc(fPos, length(aWord));
  result := true;
end;

function TStrictJson.Hex4(aAt, aStop: PtrInt; out aCode: cardinal): boolean;
var
  i: PtrInt;
  c: AnsiChar;
begin
  result := false;
  aCode := 0;
  if aAt + 4 > aStop then
    exit;
  for i := aAt to aAt + 3 do
  begin
    c := fText[i];
    case c of
      '0'..'9':
        aCode := (aCode shl 4) or cardinal(ord(c) - ord('0'));
      'a'..'f':
        aCode := (aCode shl 4) or cardinal(ord(c) - ord('a') + 10);
      'A'..'F':
        aCode := (aCode shl 4) or cardinal(ord(c) - ord('A') + 10);
    else
      exit;
    end;
  end;
  result := true;
end;

function TStrictJson.Text(out aText: RawUtf8): boolean;
var
  start, stop, i, n: PtrInt;
  escaped: boolean;
  c: AnsiChar;
  code, tail: cardinal;
  dest: PByteArray;

  procedure Put(aByte: cardinal);
  begin
    dest^[n] := byte(aByte);
    inc(n);
  end;

begin
  result := false;
  aText := '';
  inc(fPos); // the opening quote
  start := fPos;
  escaped := false;
  repeat
    if fPos > fLen then
      exit;
    c := fText[fPos];
    if c = '"' then
      break;
    if c < ' ' then
      exit;
    if c = '\' then
    begin
      escaped := true;
      inc(fPos);
      if fPos > fLen then
        exit;
    end;
    inc(fPos);
  until false;
  stop := fPos; // the closing quote
  inc(fPos);
  if stop = start then
  begin
    result := true;
    exit;
  end;
  if not escaped then
  begin
    FastSetString(aText, PUtf8Char(pointer(fText)) + start - 1, stop - start);
    result := true;
    exit;
  end;
  // an escape is never shorter than what it stands for
  FastSetString(aText, stop - start);
  dest := pointer(aText);
  n := 0;
  i := start;
  while i < stop do
  begin
    c := fText[i];
    inc(i);
    if c <> '\' then
    begin
      Put(ord(c));
      continue;
    end;
    c := fText[i]; // before the closing quote: the first loop went over it
    inc(i);
    case c of
      '"', '\', '/':
        Put(ord(c));
      'b':
        Put(8);
      'f':
        Put(12);
      'n':
        Put(10);
      'r':
        Put(13);
      't':
        Put(9);
      'u':
        begin
          if not Hex4(i, stop, code) then
            exit;
          inc(i, 4);
          if (code >= $d800) and (code <= $dbff) then
          begin
            // the two halves of one character
            if (i + 6 > stop) or (fText[i] <> '\') or (fText[i + 1] <> 'u') or
               not Hex4(i + 2, stop, tail) or (tail < $dc00) or
               (tail > $dfff) then
              exit;
            inc(i, 6);
            code := $10000 + ((code - $d800) shl 10) + (tail - $dc00);
          end
          else if (code >= $dc00) and (code <= $dfff) then
            exit;
          if code = 0 then
            exit // would end the text for whoever reads it as a C string
          else if code < $80 then
            Put(code)
          else if code < $800 then
          begin
            Put($c0 or (code shr 6));
            Put($80 or (code and $3f));
          end
          else if code < $10000 then
          begin
            Put($e0 or (code shr 12));
            Put($80 or ((code shr 6) and $3f));
            Put($80 or (code and $3f));
          end
          else
          begin
            Put($f0 or (code shr 18));
            Put($80 or ((code shr 12) and $3f));
            Put($80 or ((code shr 6) and $3f));
            Put($80 or (code and $3f));
          end;
        end;
    else
      exit;
    end;
  end;
  if n <> stop - start then
    SetLength(aText, n);
  result := true;
end;

function TStrictJson.Number(out aValue: variant): boolean;
var
  start, i: PtrInt;
  whole, negative: boolean;
  n: Int64;
  float: double;
  parsed: extended;
  code: integer;
  digits: RawUtf8;
begin
  result := false;
  start := fPos;
  negative := Cur = '-';
  if negative then
    inc(fPos);
  if Cur = '0' then
    inc(fPos) // no other digit after a first zero
  else if Cur in ['1'..'9'] then
    while Cur in ['0'..'9'] do
      inc(fPos)
  else
    exit;
  whole := true;
  if Cur = '.' then
  begin
    whole := false;
    inc(fPos);
    if not (Cur in ['0'..'9']) then
      exit;
    while Cur in ['0'..'9'] do
      inc(fPos);
  end;
  if Cur in ['e', 'E'] then
  begin
    whole := false;
    inc(fPos);
    if Cur in ['+', '-'] then
      inc(fPos);
    if not (Cur in ['0'..'9']) then
      exit;
    while Cur in ['0'..'9'] do
      inc(fPos);
  end;
  FastSetString(digits, PUtf8Char(pointer(fText)) + start - 1, fPos - start);
  if whole then
  begin
    // A rounded identifier can pass the wrong equality or range check.
    if (length(digits) > 20) or
       not TryStrToInt64(string(digits), n) or
       ((Int64ToUtf8(n) <> digits) and (digits <> '-0')) then
      exit;
    aValue := n;
  end
  else
  begin
    // On x87 a conversion to double may signal overflow only at the
    // next floating-point operation. Check the range before narrowing.
    try
      Val(string(digits), parsed, code);
      if (code <> 0) or IsNan(parsed) or IsInfinite(parsed) or
         (abs(parsed) > MaxDouble) then
        exit;
      float := parsed;
    except
      on E: EMathError do
        exit;
    end;
    if float = 0 then
      for i := 1 to length(digits) do
        if digits[i] in ['e', 'E'] then
          break
        else if digits[i] in ['1'..'9'] then
          exit;
    aValue := float;
  end;
  result := true;
end;

function TStrictJson.Value(aDepth: integer; out aValue: variant): boolean;
var
  doc: PDocVariantData;
  name: RawUtf8;
  item: variant;
  i: PtrInt;
begin
  result := false;
  inc(fValues);
  if fValues > MAX_JSON_VALUES then
  begin
    fError := 'it holds too many values';
    exit;
  end;
  case Cur of
    '{':
      begin
        if aDepth >= MAX_JSON_DEPTH then
        begin
          fError := 'it is nested too deep';
          exit;
        end;
        TDocVariant.NewFast(aValue, dvObject);
        doc := _Safe(aValue);
        inc(fPos);
        Blank;
        if Cur = '}' then
          inc(fPos)
        else
          repeat
            if (Cur <> '"') or not Text(name) then
              exit;
            if name = '' then
            begin
              fError := 'an object has an empty name';
              exit;
            end;
            // no reader agrees on which of two values counts, and the
            // templates of a graph do not see the case of a name
            for i := 0 to doc^.Count - 1 do
              if IdemPropNameU(doc^.Names[i], name) then
              begin
                fError := 'an object has the same name twice';
                exit;
              end;
            if doc^.Count >= MAX_JSON_MEMBERS then
            begin
              fError := 'an object has too many properties';
              exit;
            end;
            Blank;
            if Cur <> ':' then
              exit;
            inc(fPos);
            Blank;
            if not Value(aDepth + 1, item) then
              exit;
            doc^.AddValue(name, item);
            Blank;
            if Cur = '}' then
            begin
              inc(fPos);
              break;
            end;
            if Cur <> ',' then
              exit;
            inc(fPos);
            Blank;
          until false;
      end;
    '[':
      begin
        if aDepth >= MAX_JSON_DEPTH then
        begin
          fError := 'it is nested too deep';
          exit;
        end;
        TDocVariant.NewFast(aValue, dvArray);
        doc := _Safe(aValue);
        inc(fPos);
        Blank;
        if Cur = ']' then
          inc(fPos)
        else
          repeat
            if not Value(aDepth + 1, item) then
              exit;
            doc^.AddItem(item);
            Blank;
            if Cur = ']' then
            begin
              inc(fPos);
              break;
            end;
            if Cur <> ',' then
              exit;
            inc(fPos);
            Blank;
          until false;
      end;
    '"':
      begin
        if not Text(name) then
          exit;
        RawUtf8ToVariant(name, aValue);
      end;
    't':
      begin
        if not Word('true') then
          exit;
        aValue := true;
      end;
    'f':
      begin
        if not Word('false') then
          exit;
        aValue := false;
      end;
    'n':
      begin
        if not Word('null') then
          exit;
        aValue := Null;
      end;
    '-', '0'..'9':
      if not Number(aValue) then
        exit;
  else
    exit;
  end;
  result := true;
end;

function TStrictJson.Parse(const aText: RawUtf8; out aValue: variant): RawUtf8;
begin
  result := '';
  fText := aText;
  fLen := length(aText);
  fPos := 1;
  fValues := 0;
  fError := '';
  if not IsValidUtf8(aText) then
    result := BAD_JSON
  else
  begin
    Blank;
    if not Value(0, aValue) then
    begin
      result := fError;
      if result = '' then
        result := BAD_JSON;
    end
    else
    begin
      Blank;
      if fPos <= fLen then
        result := 'there is text after its JSON value';
    end;
  end;
  if result <> '' then
    VarClear(aValue);
end;

function StrictJson(const aText: RawUtf8; out aValue: variant): RawUtf8;
var
  reader: TStrictJson;
begin
  reader := TStrictJson.Create;
  try
    result := reader.Parse(aText, aValue);
  finally
    reader.Free;
  end;
end;

end.
