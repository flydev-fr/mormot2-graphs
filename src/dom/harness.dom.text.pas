/// text helpers matching the behavior of the Harness2 reference
// - part of the harness2-pascal project
unit harness.dom.text;

{
  *****************************************************************************

    Only what mORMot does not provide: seeded shuffle and unified diff should
    give the very same results as their Python counterparts.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.search,
  mormot.crypt.core;

var
  /// the UTF-8 em dash, since the sources are plain ASCII
  EM_DASH: RawUtf8;

/// number of Unicode code points of a valid UTF-8 text
function CodePointCount(const aText: RawUtf8): PtrInt;

/// the first code points of a valid UTF-8 text
function CodePointLeft(const aText: RawUtf8; aCount: PtrInt): RawUtf8;

/// UTF-8 encoding of one Unicode code point
function UnicodeCharToUtf8(aCodePoint: Ucs4CodePoint): RawUtf8;

/// quoted text for the error messages, as Python repr()
function PyRepr(const aText: RawUtf8): RawUtf8; overload;
/// quoted list for the error messages, as Python repr()
function PyRepr(const aList: TRawUtf8DynArray): RawUtf8; overload;

/// split some text into lines, with or without their line endings
function SplitLines(const aText: RawUtf8;
  aKeepEnds: boolean = true): TRawUtf8DynArray;

/// extract and trim the content of the first <aTag>...</aTag>
function TagContent(const aText, aTag: RawUtf8; out aContent: RawUtf8): boolean;

/// check a path against some patterns, from its root or from any folder
function MatchAnyPath(const aPath: RawUtf8;
  const aPatterns: TRawUtf8DynArray): boolean;

/// unified diff of two texts, with 3 lines of context
// - returns '' if they are equal
function UnifiedDiff(const aFrom, aTo, aFromFile, aToFile: RawUtf8): RawUtf8;

/// deterministic shuffle, as Python random.Random(aSeed).shuffle()
procedure SeededShuffle(var aList: TRawUtf8DynArray; const aSeed: RawUtf8); overload;
/// deterministic shuffle, as Python random.Random(aSeed).shuffle()
procedure SeededShuffle(var aList: TRawUtf8DynArray; aSeed: QWord); overload;


implementation


{ ************ Text }

function UnicodeCharToUtf8(aCodePoint: Ucs4CodePoint): RawUtf8;
var
  tmp: array[0..7] of AnsiChar;
begin
  FastSetString(result, @tmp, Ucs4ToUtf8(aCodePoint, @tmp));
end;

function CodePointCount(const aText: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  result := 0;
  for i := 1 to length(aText) do
    if ord(aText[i]) and $c0 <> $80 then
      inc(result);
end;

function CodePointLeft(const aText: RawUtf8; aCount: PtrInt): RawUtf8;
var
  i: PtrInt;
begin
  for i := 1 to length(aText) do
    if ord(aText[i]) and $c0 <> $80 then
    begin
      dec(aCount);
      if aCount < 0 then
      begin
        result := copy(aText, 1, i - 1);
        exit;
      end;
    end;
  result := aText;
end;

function PyRepr(const aText: RawUtf8): RawUtf8;
var
  q: AnsiChar;
  i: PtrInt;
begin
  q := '''';
  if (PosExChar('''', aText) > 0) and
     (PosExChar('"', aText) = 0) then
    q := '"';
  result := q;
  for i := 1 to length(aText) do
    case aText[i] of
      #9:
        Append(result, '\t');
      #10:
        Append(result, '\n');
      #13:
        Append(result, '\r');
      #0..#8, #11, #12, #14..#31, #127:
        Append(result, ['\x', BinToHexLower(@aText[i], 1)]);
      '\':
        Append(result, '\\');
    else
      begin
        if aText[i] = q then
          Append(result, '\');
        Append(result, aText[i]);
      end;
    end;
  Append(result, q);
end;

function PyRepr(const aList: TRawUtf8DynArray): RawUtf8;
var
  i: PtrInt;
begin
  result := '[';
  for i := 0 to high(aList) do
  begin
    if i > 0 then
      Append(result, ', ');
    Append(result, PyRepr(aList[i]));
  end;
  Append(result, ']');
end;

function SplitLines(const aText: RawUtf8; aKeepEnds: boolean): TRawUtf8DynArray;
var
  i, start, eol: PtrInt;
  n: integer;
begin
  result := nil;
  n := 0;
  start := 1;
  i := 1;
  while i <= length(aText) do
  begin
    eol := 0;
    case ord(aText[i]) of
      10, 11, 12, $1c..$1e:
        eol := 1;
      13:
        if (i < length(aText)) and
           (aText[i + 1] = #10) then
          eol := 2
        else
          eol := 1;
      $c2: // U+0085
        if (i < length(aText)) and
           (ord(aText[i + 1]) = $85) then
          eol := 2;
      $e2: // U+2028 and U+2029
        if (i + 1 < length(aText)) and
           (ord(aText[i + 1]) = $80) and
           (ord(aText[i + 2]) in [$a8, $a9]) then
          eol := 3;
    end;
    if eol = 0 then
      inc(i)
    else
    begin
      inc(i, eol);
      if aKeepEnds then
        eol := 0;
      AddRawUtf8(result, n, copy(aText, start, i - start - eol));
      start := i;
    end;
  end;
  if start <= length(aText) then
    AddRawUtf8(result, n, copy(aText, start, maxInt));
  SetLength(result, n);
end;

function TagContent(const aText, aTag: RawUtf8; out aContent: RawUtf8): boolean;
var
  i, j: PtrInt;
begin
  result := false;
  i := PosEx('<' + aTag + '>', aText);
  if i = 0 then
    exit;
  inc(i, length(aTag) + 2);
  j := PosEx('</' + aTag + '>', aText, i);
  if j = 0 then
    exit;
  aContent := TrimU(copy(aText, i, j - i));
  result := true;
end;

function MatchAnyPath(const aPath: RawUtf8;
  const aPatterns: TRawUtf8DynArray): boolean;
var
  i: PtrInt;
  p: RawUtf8;
begin
  result := true;
  for i := 0 to high(aPatterns) do
  begin
    p := StringReplaceAll(aPatterns[i], '\', '/');
    while (p <> '') and
          (p[1] in ['.', '/']) do
      system.delete(p, 1, 1);
    if IsMatch(p, aPath, {caseinsensitive=}false) or
       IsMatch('*/' + p, aPath, false) then
      exit;
  end;
  result := false;
end;


{ ************ Unified Diff }

type
  TDiffBlock = record
    A, B, Size: PtrInt;
  end;

  TDiffOp = record
    Equal: boolean;
    A1, A2, B1, B2: PtrInt;
  end;
  TDiffOpDynArray = array of TDiffOp;

  /// port of the Python difflib.SequenceMatcher algorithm
  TDiff = class
  protected
    fA, fB: TIntegerDynArray;
    fWhere: array of TIntegerDynArray; // positions in fB of each line
    fBlock: array of TDiffBlock;
    fBlocks: integer;
    function Longest(alo, ahi, blo, bhi: PtrInt): TDiffBlock;
    procedure Match(alo, ahi, blo, bhi: PtrInt);
  public
    LinesA, LinesB: TRawUtf8DynArray;
    constructor Create(const aFrom, aTo: RawUtf8);
    function Ops: TDiffOpDynArray;
  end;

constructor TDiff.Create(const aFrom, aTo: RawUtf8);
var
  names: TRawUtf8List;
  i, n: PtrInt;
begin
  LinesA := SplitLines(aFrom);
  LinesB := SplitLines(aTo);
  names := TRawUtf8List.CreateEx([fCaseSensitive, fNoDuplicate]);
  try
    SetLength(fA, length(LinesA));
    SetLength(fB, length(LinesB));
    for i := 0 to high(LinesB) do
      names.Add(LinesB[i]);
    SetLength(fWhere, names.Count);
    for i := 0 to high(LinesB) do
    begin
      fB[i] := names.IndexOf(LinesB[i]);
      AddInteger(fWhere[fB[i]], i);
    end;
    for i := 0 to high(LinesA) do
      fA[i] := names.IndexOf(LinesA[i]); // -1 if not in LinesB
  finally
    names.Free;
  end;
  // too common lines are not used as synchronization points
  n := length(LinesB);
  if n >= 200 then
    for i := 0 to high(fWhere) do
      if length(fWhere[i]) > n div 100 + 1 then
        fWhere[i] := nil;
end;

function TDiff.Longest(alo, ahi, blo, bhi: PtrInt): TDiffBlock;
var
  i, j, k, w: PtrInt;
  prev, next, swap: TIntegerDynArray; // [j+1] = match length ending at j
  where: TIntegerDynArray;
begin
  result.A := alo;
  result.B := blo;
  result.Size := 0;
  SetLength(prev, length(fB) + 1);
  for i := alo to ahi - 1 do
  begin
    next := nil;
    SetLength(next, length(fB) + 1);
    if fA[i] >= 0 then
    begin
      where := fWhere[fA[i]];
      for w := 0 to high(where) do
      begin
        j := where[w];
        if j < blo then
          continue;
        if j >= bhi then
          break;
        k := prev[j] + 1;
        next[j + 1] := k;
        if k > result.Size then
        begin
          result.A := i - k + 1;
          result.B := j - k + 1;
          result.Size := k;
        end;
      end;
    end;
    swap := prev;
    prev := next;
    next := swap;
  end;
  // extend with the too common lines
  while (result.A > alo) and
        (result.B > blo) and
        (fA[result.A - 1] = fB[result.B - 1]) do
  begin
    dec(result.A);
    dec(result.B);
    inc(result.Size);
  end;
  while (result.A + result.Size < ahi) and
        (result.B + result.Size < bhi) and
        (fA[result.A + result.Size] = fB[result.B + result.Size]) do
    inc(result.Size);
end;

procedure TDiff.Match(alo, ahi, blo, bhi: PtrInt);
var
  m: TDiffBlock;
begin
  if (alo >= ahi) or
     (blo >= bhi) then
    exit;
  m := Longest(alo, ahi, blo, bhi);
  if m.Size = 0 then
    exit;
  Match(alo, m.A, blo, m.B);
  if fBlocks = length(fBlock) then
    SetLength(fBlock, NextGrow(fBlocks));
  fBlock[fBlocks] := m;
  inc(fBlocks);
  Match(m.A + m.Size, ahi, m.B + m.Size, bhi);
end;

function TDiff.Ops: TDiffOpDynArray;
var
  n: PtrInt;

  procedure Add(aEqual: boolean; a1, a2, b1, b2: PtrInt);
  begin
    if (a1 = a2) and
       (b1 = b2) then
      exit;
    if aEqual and
       (n > 0) and
       result[n - 1].Equal then
    begin
      result[n - 1].A2 := a2; // adjacent blocks
      result[n - 1].B2 := b2;
      exit;
    end;
    if n = length(result) then
      SetLength(result, NextGrow(n));
    result[n].Equal := aEqual;
    result[n].A1 := a1;
    result[n].A2 := a2;
    result[n].B1 := b1;
    result[n].B2 := b2;
    inc(n);
  end;

var
  i, posa, posb: PtrInt;
  m: TDiffBlock;
begin
  result := nil;
  n := 0;
  Match(0, length(fA), 0, length(fB));
  posa := 0;
  posb := 0;
  for i := 0 to fBlocks - 1 do
  begin
    m := fBlock[i];
    Add(false, posa, m.A, posb, m.B);
    Add(true, m.A, m.A + m.Size, m.B, m.B + m.Size);
    posa := m.A + m.Size;
    posb := m.B + m.Size;
  end;
  Add(false, posa, length(fA), posb, length(fB));
  SetLength(result, n);
end;

function DiffRange(aStart, aStop: PtrInt): RawUtf8;
begin
  if aStop - aStart = 1 then
    result := UInt32ToUtf8(aStart + 1)
  else if aStop = aStart then
    FormatUtf8('%,0', [aStart], result)
  else
    FormatUtf8('%,%', [aStart + 1, aStop - aStart], result);
end;

function UnifiedDiff(const aFrom, aTo, aFromFile, aToFile: RawUtf8): RawUtf8;
const
  CONTEXT = 3;
var
  diff: TDiff;
  op: TDiffOpDynArray;
  first, last, i, j: PtrInt;
begin
  result := '';
  if aFrom = aTo then
    exit;
  diff := TDiff.Create(aFrom, aTo);
  try
    op := diff.Ops;
    if (op = nil) or
       ((length(op) = 1) and
        op[0].Equal) then
      exit;
    // only keep some lines of context
    if op[0].Equal then
    begin
      op[0].A1 := MaxPtrInt(op[0].A1, op[0].A2 - CONTEXT);
      op[0].B1 := MaxPtrInt(op[0].B1, op[0].B2 - CONTEXT);
    end;
    i := high(op);
    if op[i].Equal then
    begin
      op[i].A2 := MinPtrInt(op[i].A2, op[i].A1 + CONTEXT);
      op[i].B2 := MinPtrInt(op[i].B2, op[i].B1 + CONTEXT);
    end;
    FormatUtf8('--- %'#10'+++ %'#10, [aFromFile, aToFile], result);
    first := 0;
    while first < length(op) do
    begin
      // a group ends within a long enough range of equal lines
      last := first;
      while (last < high(op)) and
            not (op[last].Equal and
                 (last > first) and
                 (op[last].A2 - op[last].A1 > CONTEXT * 2)) do
        inc(last);
      if op[first].Equal and
         (first > 0) then
      begin
        op[first].A1 := op[first].A2 - CONTEXT;
        op[first].B1 := op[first].B2 - CONTEXT;
      end;
      i := op[last].A2;
      j := op[last].B2;
      if op[last].Equal and
         (last < high(op)) then
      begin
        i := op[last].A1 + CONTEXT;
        j := op[last].B1 + CONTEXT;
      end;
      Append(result, ['@@ -', DiffRange(op[first].A1, i),
        ' +', DiffRange(op[first].B1, j), ' @@'#10]);
      for i := first to last do
        with op[i] do
          if Equal then
          begin
            j := A2;
            if (i = last) and
               (last < high(op)) then
              j := A1 + CONTEXT;
            for j := A1 to j - 1 do
              Append(result, ' ', diff.LinesA[j]);
          end
          else
          begin
            for j := A1 to A2 - 1 do
              Append(result, '-', diff.LinesA[j]);
            for j := B1 to B2 - 1 do
              Append(result, '+', diff.LinesB[j]);
          end;
      if last = high(op) then
        break;
      first := last;
    end;
  finally
    diff.Free;
  end;
end;


{ ************ Seeded Shuffle }

type
  /// the MT19937 generator, as seeded by Python
  TMersenneTwister = object
    State: array[0..623] of cardinal;
    Index: integer;
    procedure Init(const aKey: TCardinalDynArray);
    function Next: cardinal;
    function Below(aLimit: cardinal): cardinal;
  end;

{$Q-}{$R-}

procedure TMersenneTwister.Init(const aKey: TCardinalDynArray);
var
  i, j, k: PtrInt;
begin
  State[0] := 19650218;
  for i := 1 to 623 do
    State[i] := cardinal(1812433253 *
      QWord(State[i - 1] xor (State[i - 1] shr 30))) + cardinal(i);
  i := 1;
  j := 0;
  for k := 1 to MaxPtrInt(624, length(aKey)) do
  begin
    State[i] := (State[i] xor
      cardinal(QWord(State[i - 1] xor (State[i - 1] shr 30)) * 1664525)) +
      aKey[j] + cardinal(j);
    inc(i);
    inc(j);
    if i >= 624 then
    begin
      State[0] := State[623];
      i := 1;
    end;
    if j >= length(aKey) then
      j := 0;
  end;
  for k := 1 to 623 do
  begin
    State[i] := (State[i] xor
      cardinal(QWord(State[i - 1] xor (State[i - 1] shr 30)) * 1566083941)) -
      cardinal(i);
    inc(i);
    if i >= 624 then
    begin
      State[0] := State[623];
      i := 1;
    end;
  end;
  State[0] := $80000000;
  Index := 624;
end;

function TMersenneTwister.Next: cardinal;
var
  i: PtrInt;
  y: cardinal;
begin
  if Index >= 624 then
  begin
    for i := 0 to 623 do
    begin
      y := (State[i] and $80000000) or
           (State[(i + 1) mod 624] and $7fffffff);
      State[i] := State[(i + 397) mod 624] xor (y shr 1);
      if y and 1 <> 0 then
        State[i] := State[i] xor $9908b0df;
    end;
    Index := 0;
  end;
  y := State[Index];
  inc(Index);
  y := y xor (y shr 11);
  y := y xor ((y shl 7) and $9d2c5680);
  y := y xor ((y shl 15) and $efc60000);
  result := y xor (y shr 18);
end;

function TMersenneTwister.Below(aLimit: cardinal): cardinal;
var
  bits: integer;
begin
  bits := 0;
  while (bits < 32) and
        (aLimit shr bits <> 0) do
    inc(bits);
  repeat
    result := Next shr (32 - bits);
  until result < aLimit;
end;

procedure Shuffle(var aList: TRawUtf8DynArray; const aKey: TCardinalDynArray);
var
  mt: TMersenneTwister;
  i: PtrInt;
begin
  mt.Init(aKey);
  for i := high(aList) downto 1 do
    ExchgPointer(@aList[i], @aList[mt.Below(i + 1)]);
end;

procedure SeededShuffle(var aList: TRawUtf8DynArray; aSeed: QWord);
var
  key: TCardinalDynArray;
begin
  SetLength(key, 1 + ord(aSeed shr 32 <> 0));
  key[0] := cardinal(aSeed);
  if length(key) > 1 then
    key[1] := aSeed shr 32;
  Shuffle(aList, key);
end;

procedure SeededShuffle(var aList: TRawUtf8DynArray; const aSeed: RawUtf8);
var
  sha: TSha512;
  dig: TSha512Digest;
  key: TCardinalDynArray;
  bin: RawByteString;
  i, n: PtrInt;
begin
  // the text and its hash are a big-endian integer, used as 32-bit chunks
  sha.Full(pointer(aSeed), length(aSeed), dig);
  FastSetRawByteString(bin, pointer(aSeed), length(aSeed));
  Append(bin, @dig, SizeOf(dig));
  n := length(bin);
  while (n > 0) and
        (bin[length(bin) - n + 1] = #0) do
    dec(n);
  SetLength(key, (n + 3) shr 2);
  for i := 0 to n - 1 do
    key[i shr 2] := key[i shr 2] or
      (cardinal(ord(bin[length(bin) - i])) shl ((i and 3) shl 3));
  Shuffle(aList, key);
end;

initialization
  EM_DASH := UnicodeCharToUtf8($2014);

end.
