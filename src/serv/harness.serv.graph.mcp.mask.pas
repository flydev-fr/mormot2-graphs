/// hide what looks like a secret in what an agent reads of the graphs
// - part of the harness2-pascal project
unit harness.serv.graph.mcp.mask;

{
  *****************************************************************************

    The engine never writes a secret in a graph nor in its runs: a node has
    its name. But a user may have typed a key in a header, and what a server
    answered may have a token or a cookie, which a run keeps.

    So what goes out to an agent is read once more here, by the names of its
    members (password, token, Set-Cookie...) and by the form of the keys which
    are known. This is a second barrier, not a proof: a key with no known form
    in the middle of a text is not seen.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.app.secrets;

const
  /// what replaces a secret
  MASKED = '***';

type
  /// hides the secrets of some values, and says where they were
  // - not thread-safe: one per answer
  TGraphMask = class
  protected
    fKinds, fNamed, fPaths: TRawUtf8DynArray;
    function NamedBy(const aKind: RawUtf8): RawUtf8;
    procedure Found(const aPath: RawUtf8);
    procedure HideText(var aValue: variant; const aPath: RawUtf8; aSecret: boolean);
    procedure Walk(var aValue: variant; const aPath, aNamed: RawUtf8;
      aSecret: boolean);
  public
    /// aCatalog is IGraphService.Catalog: it says which parameters of a node
    // are the name of a secret or of a credential, which is not hidden
    constructor Create(const aCatalog: variant); reintroduce;
    /// a copy without its secrets
    // - aPath is where this value is, for Paths
    function Hide(const aValue: variant; const aPath: RawUtf8 = ''): variant;
    /// where something was hidden, e.g. 'graph.nodes[1].params.headers'
    property Paths: TRawUtf8DynArray
      read fPaths;
  end;

/// true for the name of a member, a header or a parameter which usually has
// a secret: password, access_token, X-Api-Key, Set-Cookie...
function IsSecretMember(const aName: RawUtf8): boolean;

/// a text without its secrets
function MaskText(const aText: RawUtf8): RawUtf8;


implementation

const
  /// how the names of what is secret end, without their case, '-' nor '_'
  SECRET_ENDS: array[0..14] of RawUtf8 = (
    'password', 'passwd', 'passphrase', 'pwd', 'secret', 'token', 'apikey',
    'accesskey', 'secretkey', 'privatekey', 'authkey', 'subscriptionkey',
    'authorization', 'cookie', 'sessionid');
  /// what is a secret in an address only
  SECRET_QUERY: array[0..5] of RawUtf8 = (
    'key', 'sig', 'signature', 'code', 'auth', 'pass');
  /// how the keys of the usual services begin
  SECRET_FORMS: array[0..13] of RawUtf8 = (
    'sk-', 'sk_', 'rk_', 'ghp_', 'gho_', 'ghs_', 'ghu_', 'github_pat_',
    'glpat-', 'xox', 'AIza', 'ya29.', 'AKIA', 'eyJ');
  /// a shorter text with such a beginning is a word
  SECRET_FORM_MIN = 20;
  NAME_CHARS = ['A'..'Z', 'a'..'z', '0'..'9', '_', '-'];
  KEY_CHARS = NAME_CHARS + ['.'];
  LINE_ENDS = [#13, #10];

function Bare(const aName: RawUtf8): RawUtf8;
var
  i, n: PtrInt;
begin
  result := LowerCaseU(aName);
  n := 0;
  for i := 1 to length(result) do
    if not (result[i] in ['-', '_', ' ']) then
    begin
      inc(n);
      result[n] := result[i];
    end;
  SetLength(result, n);
end;

function IsSecretMember(const aName: RawUtf8): boolean;
var
  name: RawUtf8;
  i, n: PtrInt;
begin
  result := true;
  name := Bare(aName);
  for i := 0 to high(SECRET_ENDS) do
  begin
    n := length(SECRET_ENDS[i]);
    if (length(name) >= n) and
       (copy(name, length(name) - n + 1, n) = SECRET_ENDS[i]) then
      exit;
  end;
  result := false;
end;

function HasDigit(const aText: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 1 to length(aText) do
    if aText[i] in ['0'..'9'] then
      exit;
  result := false;
end;

/// true if a text begins with one of the known forms of a key
function IsKnownForm(const aText: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  // a sentence joined by dashes has no digit
  if (length(aText) < SECRET_FORM_MIN) or
     not HasDigit(aText) then
    exit;
  for i := 0 to high(SECRET_FORMS) do
    if copy(aText, 1, length(SECRET_FORMS[i])) = SECRET_FORMS[i] then
      result := true;
end;

/// the first word of what is sent to be known: 'Bearer ', 'Basic '...
function SchemeOf(const aText: RawUtf8): RawUtf8;
begin
  result := '';
  if IdemPChar(pointer(aText), 'BEARER ') or
     IdemPChar(pointer(aText), 'DIGEST ') then
    result := copy(aText, 1, 7)
  else if IdemPChar(pointer(aText), 'BASIC ') or
          IdemPChar(pointer(aText), 'TOKEN ') then
    result := copy(aText, 1, 6);
end;

/// true if a value has more than templates, which only name another value
function HasLiteral(const aText: RawUtf8): boolean;
var
  text: RawUtf8;
  i, j: PtrInt;
begin
  text := TrimU(aText);
  delete(text, 1, length(SchemeOf(text)));
  repeat
    i := PosEx('{{', text);
    if i = 0 then
      break;
    j := PosEx('}}', text, i);
    if j = 0 then
      break;
    delete(text, i, j - i + 2);
  until false;
  text := TrimU(text);
  result := (text <> '') and
            (text <> MASKED) and
            (text <> 'null') and
            (text <> 'true') and
            (text <> 'false');
end;

/// the keys which are known by their form, or by where they are
function MaskForms(const aText: RawUtf8): RawUtf8;
var
  one: RawUtf8;
  i, j, k, len: PtrInt;

  /// what is before is given as it is, and up to j is hidden
  procedure Skip(aFrom: PtrInt);
  begin
    result := result + copy(aText, k, aFrom - k) + MASKED;
    k := j;
  end;

begin
  result := '';
  len := length(aText);
  i := 1;
  k := 1; // from there, nothing was given yet
  while i <= len do
  begin
    j := i;
    while (j <= len) and
          (aText[j] in KEY_CHARS) do
      inc(j);
    if j = i then
    begin
      // https://user:password@server
      if (aText[i] = ':') and
         (copy(aText, i, 3) = '://') then
      begin
        j := i + 3;
        while (j <= len) and
              not (aText[j] in ['/', '?', '#', '@', ' ', '"', #13, #10]) do
          inc(j);
        if (j <= len) and
           (aText[j] = '@') and
           (PosExChar(':', copy(aText, i + 3, j - i - 3)) > 0) then
          Skip(i + 3);
        i := i + 3;
        if k > i then
          i := k;
      end
      else
        inc(i);
      continue;
    end;
    one := copy(aText, i, j - i);
    if copy(one, 1, 10) = '-----BEGIN' then
    begin
      // a whole key, up to its last line
      j := PosEx('PRIVATE KEY-----', aText, i);
      if (j > 0) and
         (j - i < 40) then
      begin
        j := PosEx('-----END', aText, i);
        if j = 0 then
          j := len + 1
        else
          while (j <= len) and
                not (aText[j] in LINE_ENDS) do
            inc(j);
        Skip(i);
      end
      else
        j := i + length(one);
    end
    else if IsKnownForm(one) then
      Skip(i)
    else if IdemPropNameU(one, 'bearer') and
            (j < len) and
            (aText[j] = ' ') then
    begin
      i := j + 1;
      j := i;
      while (j <= len) and
            (aText[j] in KEY_CHARS + ['+', '/', '=', '~']) do
        inc(j);
      one := copy(aText, i, j - i);
      // a word of a sentence is not a token
      if (length(one) >= SECRET_FORM_MIN) or
         ((length(one) >= 8) and
          HasDigit(one)) then
        Skip(i);
    end;
    i := j;
  end;
  if k = 1 then
    result := aText
  else
    result := result + copy(aText, k, maxInt);
end;

/// the values which follow the name of a secret: a header, a parameter of an
// address or of a form, or a member of a JSON which is itself a text
function MaskNamed(const aText: RawUtf8): RawUtf8;
var
  name, value: RawUtf8;
  i, j, k, v, e, len: PtrInt;
  sep, quote: AnsiChar;
  quoted, query, whole: boolean;
begin
  result := '';
  len := length(aText);
  i := 1;
  k := 1; // from there, nothing was given yet
  while i <= len do
  begin
    if not (aText[i] in NAME_CHARS) then
    begin
      inc(i);
      continue;
    end;
    j := i;
    while (j <= len) and
          (aText[j] in NAME_CHARS) do
      inc(j);
    name := copy(aText, i, j - i);
    query := (i = 1) or
             (aText[i - 1] in ['?', '&']);
    i := j;
    // "name": of a JSON, maybe escaped in another one
    if (j < len) and
       (aText[j] = '\') then
      inc(j);
    quoted := (j <= len) and
              (aText[j] in ['"', '''']);
    if quoted then
      inc(j);
    while (j <= len) and
          (aText[j] = ' ') do
      inc(j);
    if (j >= len) or
       not (aText[j] in [':', '=']) then
      continue;
    sep := aText[j];
    if not IsSecretMember(name) and
       not (query and
            (sep = '=') and
            (FindPropName(SECRET_QUERY, name) >= 0)) then
      continue;
    v := j + 1;
    while (v <= len) and
          (aText[v] = ' ') do
      inc(v);
    if (v < len) and
       (aText[v] = '\') then
      inc(v);
    if v > len then
      break;
    quote := aText[v];
    if quote in ['"', ''''] then
    begin
      inc(v);
      e := v;
      while (e <= len) and
            (aText[e] <> quote) do
        if aText[e] = '\' then
          if (e < len) and
             (aText[e + 1] = quote) and
             (aText[v - 2] = '\') then
            break // the end of a text which is itself escaped
          else
            inc(e, 2)
        else
          inc(e);
      if e > len then
        e := len + 1;
    end
    else if quoted then
    begin
      e := v;
      while (e <= len) and
            not (aText[e] in [',', '}', ']', '[', '{', ' ', #9, #13, #10]) do
        inc(e);
    end
    else if sep = '=' then
    begin
      e := v;
      while (e <= len) and
            not (aText[e] in ['&', ' ', '#', ';', ',', '<', '>', '"', '''',
                              #9, #13, #10]) do
        inc(e);
    end
    else
    begin
      // a header takes its line, but "Token: how to get one" is a sentence
      e := v;
      while (e <= len) and
            not (aText[e] in LINE_ENDS) do
        inc(e);
      name := Bare(name);
      whole := (copy(name, length(name) - 5, 6) = 'cookie') or
               (copy(name, length(name) - 12, 13) = 'authorization');
      value := TrimU(copy(aText, v, e - v));
      delete(value, 1, length(SchemeOf(value)));
      if not whole and
         (PosExChar(' ', value) > 0) and
         (PosEx('{{', value) = 0) then
        continue;
    end;
    value := copy(aText, v, e - v);
    if HasLiteral(value) then
    begin
      result := result + copy(aText, k, v - k) + MASKED;
      k := e;
    end;
    if e > i then
      i := e;
  end;
  if k = 1 then
    result := aText
  else
    result := result + copy(aText, k, maxInt);
end;

function MaskText(const aText: RawUtf8): RawUtf8;
begin
  // by name first: a header then keeps its name only
  result := MaskForms(MaskNamed(aText));
end;


{ TGraphMask }

constructor TGraphMask.Create(const aCatalog: variant);
var
  kinds, kind, fields, field: PDocVariantData;
  names, what: RawUtf8;
  i, j: PtrInt;
begin
  inherited Create;
  kinds := _Safe(aCatalog);
  for i := 0 to kinds^.Count - 1 do
  begin
    kind := _Safe(kinds^.Values[i]);
    names := '';
    fields := kind^.A['fields'];
    for j := 0 to fields^.Count - 1 do
    begin
      field := _Safe(fields^.Values[j]);
      what := field^.U['kind'];
      if (what = ToText(nfSecret)) or
         (what = ToText(nfCredential)) then
        names := names + field^.U['name'] + ',';
    end;
    AddRawUtf8(fKinds, kind^.U['id']);
    AddRawUtf8(fNamed, names);
  end;
end;

function TGraphMask.NamedBy(const aKind: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  i := FindRawUtf8(fKinds, aKind);
  if i >= 0 then
    result := fNamed[i];
end;

procedure TGraphMask.Found(const aPath: RawUtf8);
begin
  AddRawUtf8(fPaths, aPath, {nodup=}true);
end;

procedure TGraphMask.HideText(var aValue: variant; const aPath: RawUtf8;
  aSecret: boolean);
var
  before, after: RawUtf8;
begin
  before := ValueText(aValue);
  if aSecret and
     HasLiteral(before) then
    after := MASKED
  else
    after := MaskText(before);
  if after = before then
    exit;
  RawUtf8ToVariant(after, aValue);
  Found(aPath);
end;

procedure TGraphMask.Walk(var aValue: variant; const aPath, aNamed: RawUtf8;
  aSecret: boolean);
var
  doc: PDocVariantData;
  path, named, text: RawUtf8;
  i: PtrInt;
begin
  if not _Safe(aValue, doc) then
  begin
    // a number may be a password too
    if aSecret or
       VarIsStr(aValue) then
      HideText(aValue, aPath, aSecret);
    exit;
  end;
  if doc^.IsArray then
  begin
    for i := 0 to doc^.Count - 1 do
      Walk(doc^.Values[i], FormatUtf8('%[%]', [aPath, i]), '', aSecret);
    exit;
  end;
  for i := 0 to doc^.Count - 1 do
  begin
    path := doc^.Names[i];
    if aPath <> '' then
      path := aPath + '.' + path;
    named := '';
    // the parameters of a node: some of them are the name of a secret
    if (doc^.Names[i] = 'params') and
       (doc^.GetValueIndex('kind') >= 0) then
      named := NamedBy(doc^.U['kind']);
    if (aNamed <> '') and
       (FindCsvIndex(pointer(aNamed), doc^.Names[i]) >= 0) then
    begin
      text := ValueText(doc^.Values[i]);
      if (text <> '') and
         ((not IsSecretName(text) and
           HasLiteral(text)) or
          IsKnownForm(text)) then
      begin
        // the secret itself, written where its name is expected
        RawUtf8ToVariant(MASKED, doc^.Values[i]);
        Found(path);
      end;
    end
    else
      Walk(doc^.Values[i], path, named, IsSecretMember(doc^.Names[i]));
  end;
end;

function TGraphMask.Hide(const aValue: variant; const aPath: RawUtf8): variant;
begin
  result := DetachedCopy(aValue);
  Walk(result, aPath, '', false);
end;

end.
