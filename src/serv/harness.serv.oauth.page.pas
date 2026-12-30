/// the pages where a user of a server connects an agent
// - part of the mormot2-graphs project
unit harness.serv.oauth.page;

{
  *****************************************************************************

    The sign-in, the choice, how it ended, and a page which only says something:
    each is one HTML document with its style and its mark, without any script
    nor anything to load. What they say is in harness.serv.oauth.text. What
    comes from outside - the name of the agent, its addresses, the names of the
    graphs - goes through H(), and is cut when it is long.

    The name of an agent is what it says of itself: it is always between quotes,
    in a frame which says who asks, with the host which published it beside.

    EndPage() leads back to the agent by itself. A redirection of the form would
    be checked by the browser against form-action, with the ones the agent does
    after it, on hosts which are not known here.

    PageHeaders() is what a browser is told of each of them: no script, no
    frame, no cache, and forms which only go to this server.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.fmt,
  mormot.core.buffers,
  mormot.crypt.core,
  harness.serv.graph.mcp.tool,
  harness.serv.oauth.text;

const
  /// where the forms are sent
  OAUTH_SIGNIN = '/oauth/signin';
  OAUTH_DECIDE = '/oauth/decide';
  /// the names of what they send
  FIELD_TICKET = 'ticket';
  FIELD_PROOF = 'proof';
  FIELD_USER = 'username';
  FIELD_PASSWORD = 'password';
  FIELD_DECISION = 'decision';
  FIELD_SCOPE = 'scope';
  FIELD_REACH = 'reach';
  FIELD_GRAPH = 'graph';
  /// the values of FIELD_DECISION
  DECISION_ALLOW = 'allow';
  DECISION_DENY = 'deny';
  /// the values of FIELD_REACH
  REACH_ALL = 'all';
  REACH_CHOSEN = 'chosen';
  /// how much of the name of an agent, and of a host, is shown
  NAME_MAX = 60;
  HOST_MAX = 60;

type
  /// what the pages say of an agent and of what it asks
  TConsentPage = record
    /// the name of this server: the host of its public address
    Server: RawUtf8;
    /// what the forms have to give back
    Ticket, Proof: RawUtf8;
    /// the name of the agent, as it gives it: see PlainText
    Name: RawUtf8;
    /// the host which published its metadata - '' if it registered by itself
    Host: RawUtf8;
    /// the host where the browser is sent back to
    Redirect: RawUtf8;
    /// the rights it asks
    Scopes: TGraphMcpScopes;
    /// the user who signed in
    User: RawUtf8;
    /// what its role lets this user do
    RoleScopes: TGraphMcpScopes;
    /// the name of its role
    Role: RawUtf8;
    /// the graphs it sees
    Graphs: TRawUtf8DynArray;
    /// this agent is already connected: what is chosen replaces what was
    Again: boolean;
    /// what was wrong in the last try - '' for the first one
    Problem: RawUtf8;
  end;

/// where a user gives its name and its password
function SignInPage(const aPage: TConsentPage): RawUtf8;

/// where a user chooses what an agent may do
// - nothing which changes a graph is checked beforehand, nor which graphs
function ConsentPage(const aPage: TConsentPage): RawUtf8;

/// how it ended, and the way back to the agent
// - aUrl is where the agent waits for the answer, which is in it
function EndPage(const aPage: TConsentPage; aAllowed: boolean;
  const aUrl: RawUtf8): RawUtf8;

/// a page which only says something
function MessagePage(const aServer, aTitle, aText: RawUtf8): RawUtf8;

/// the headers of these pages
function PageHeaders: RawUtf8;

/// a text of somebody else on one line, without what a browser does not show
// or what changes the order of its letters
function PlainText(const aText: RawUtf8): RawUtf8;


implementation

const
  // colours are variables: the dark ones only replace them
  STYLE = ':root{color-scheme:light dark;--back:#f3f4f7;--card:#fff;' +
    '--text:#1b1f26;--soft:#59616e;--line:#dce0e7;--edge:#7b8493;' +
    '--main:#2453bf;--on:#fff;--bad:#a01c14;--tint:#f3f5f9}' +
    '@media(prefers-color-scheme:dark){:root{--back:#121418;--card:#1c1f25;' +
    '--text:#eceef2;--soft:#a9b0bc;--line:#343a44;--edge:#858e9d;' +
    '--main:#9dbbff;--on:#0e1420;--bad:#ffb3a9;--tint:#252931}}' +
    '*{box-sizing:border-box}' +
    'body{margin:0;min-height:100vh;display:grid;place-items:center;' +
    'padding:1.5rem 1rem;background:var(--back);color:var(--text);' +
    'font:16px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}' +
    'main{width:100%;max-width:29rem;padding:2rem;background:var(--card);' +
    'border:1px solid var(--line);border-radius:1rem;' +
    'box-shadow:0 1px 2px #0001,0 8px 28px #0001}' +
    '.server{display:flex;align-items:center;gap:.6rem;margin:0 0 1.5rem;' +
    'color:var(--soft);font-size:.9rem;overflow-wrap:anywhere}' +
    '.server svg{flex:none;color:var(--main)}' +
    'h1{font-size:1.45rem;line-height:1.25;margin:0 0 1.25rem}' +
    'p{margin:0 0 1rem}.soft,small{color:var(--soft);font-size:.875rem}' +
    'small{display:block}q{quotes:"\201c" "\201d"}' +
    '.who{margin:0 0 1.25rem;padding:.9rem 1rem;background:var(--tint);' +
    'border:1px solid var(--line);border-radius:.7rem;overflow:hidden;' +
    'overflow-wrap:anywhere}.who p{margin:0}' +
    '.who .name{margin:.1rem 0;font-weight:600;font-size:1.05rem}' +
    '.problem{display:flex;gap:.65rem;padding:.75rem .9rem;color:var(--bad);' +
    'border:1px solid;border-radius:.7rem;font-weight:600}' +
    '.problem svg{flex:none;margin-top:.15rem}' +
    '.field{display:block;margin:0 0 1rem;font-weight:600}' +
    '.field input{display:block;width:100%;margin-top:.35rem;' +
    'padding:.65rem .75rem;font:inherit;font-weight:400;color:inherit;' +
    'background:var(--card);border:1px solid var(--edge);border-radius:.55rem}' +
    'fieldset{min-width:0;margin:0 0 1.25rem;padding:0;border:0}' +
    'legend{padding:0;margin:0 0 .35rem;font-weight:600;' +
    'overflow-wrap:anywhere}' +
    '.pick{display:grid;grid-template-columns:auto 1fr;gap:0 .75rem;' +
    'padding:.6rem 0;border-top:1px solid var(--line);cursor:pointer}' +
    '.pick input{width:1.15rem;height:1.15rem;margin:.2rem 0 0;' +
    'accent-color:var(--main)}.pick span{min-width:0;overflow-wrap:anywhere}' +
    '.lacks{color:var(--text);font-weight:600}' +
    '.graphs{max-height:14rem;overflow:auto;margin:0 0 .5rem 1.9rem;' +
    'padding:0 .75rem;border:1px solid var(--line);border-radius:.55rem}' +
    '.graphs .pick:first-child{border:0}.graphs p{margin:.6rem 0}' +
    // a browser which does not know :has() always shows the list
    'fieldset:not(:has([value=chosen]:checked)) .graphs{display:none}' +
    '.buttons{display:grid;grid-template-columns:1fr 1fr;gap:.75rem;' +
    'margin:1.25rem 0 0}' +
    'button,.button{display:block;width:100%;padding:.7rem 1rem;font:inherit;' +
    'font-weight:600;text-align:center;text-decoration:none;cursor:pointer;' +
    'overflow-wrap:anywhere;color:var(--text);background:var(--card);' +
    'border:1px solid var(--edge);border-radius:.55rem}' +
    'button.main{color:var(--on);background:var(--main);' +
    'border-color:var(--main)}' +
    'button:hover,.button:hover{box-shadow:0 0 0 1px currentColor inset}' +
    ':focus-visible{outline:3px solid var(--main);outline-offset:2px}' +
    'form+.soft{margin:1.25rem 0 0}' +
    '@media(max-width:26rem){body{padding:.75rem;place-items:start center}' +
    'main{padding:1.25rem}}';

  /// three nodes and their links
  MARK = '<svg width="24" height="24" viewBox="0 0 24 24" aria-hidden="true" ' +
    'fill="none" stroke="currentColor" stroke-width="2">' +
    '<path d="M8 12h3c3 0 2-6 5-6M11 12c3 0 2 6 5 6"/>' +
    '<circle cx="5" cy="12" r="3"/><circle cx="19" cy="6" r="3"/>' +
    '<circle cx="19" cy="18" r="3"/></svg>';
  /// what stands before a problem
  WARN = '<svg width="20" height="20" viewBox="0 0 20 20" aria-hidden="true" ' +
    'fill="none" stroke="currentColor" stroke-width="2">' +
    '<circle cx="10" cy="10" r="8"/><path d="M10 5.5v5.5M10 13v2"/></svg>';

function H(const aText: RawUtf8): RawUtf8;
begin
  // also what is between quotes
  result := HtmlEscape(aText, hfAnyWhere);
end;

/// a text of the pages, where each % is HTML which is already escaped
function T(const aText: RawUtf8; const aHtml: array of const): RawUtf8;
begin
  FormatUtf8(H(aText), aHtml, result);
end;

function PlainText(const aText: RawUtf8): RawUtf8;
var
  i, n: PtrInt;
  c, d, e: byte;
begin
  result := '';
  i := 1;
  while i <= length(aText) do
  begin
    c := ord(aText[i]);
    d := 0;
    e := 0;
    if i < length(aText) then
      d := ord(aText[i + 1]);
    if i + 1 < length(aText) then
      e := ord(aText[i + 2]);
    n := 1;
    if c >= $f0 then
      n := 4
    else if c >= $e0 then
      n := 3
    else if c >= $c0 then
      n := 2;
    if (c < 32) or
       (c = 127) or
       ((c = $c2) and (d < $a0)) then
      // a control character may have been a separator
      Append(result, ' ')
    else if not (((c = $d8) and (d = $9c)) or
                 // U+200B..U+200F, U+2028..U+202E, U+2060..U+206F, U+FEFF
                 ((c = $e2) and (d = $80) and
                  ((e in [$8b..$8f]) or
                   (e in [$a8..$ae]))) or
                 ((c = $e2) and (d = $81) and (e in [$a0..$af])) or
                 ((c = $ef) and (d = $bb) and (e = $bf))) then
      Append(result, copy(aText, i, n));
    inc(i, n);
  end;
  result := TrimU(result);
end;

function Digest(const aText: RawUtf8): RawUtf8;
var
  hash: THash256;
begin
  hash := Sha256Digest(aText);
  result := BinToBase64(@hash, SizeOf(hash));
end;

function PageHeaders: RawUtf8;
begin
  result := 'Content-Security-Policy: default-src ''none''; style-src ' +
    '''sha256-' + Digest(STYLE) + '''; form-action ''self''; ' +
    'frame-ancestors ''none''; base-uri ''none'''#13#10 +
    'X-Frame-Options: DENY'#13#10 +
    'X-Content-Type-Options: nosniff'#13#10 +
    // a browser would not say where a form comes from with "no-referrer"
    'Referrer-Policy: same-origin'#13#10 +
    'Cache-Control: no-store'#13#10 +
    'Pragma: no-cache';
end;

/// a host as HTML: the end of it is what tells whose it is
function HostHtml(const aHost: RawUtf8): RawUtf8;
begin
  if length(aHost) <= HOST_MAX then
    result := H(aHost)
  else
    result := '&hellip;' + H(copy(aHost, length(aHost) - HOST_MAX + 1, HOST_MAX));
end;

function Page(const aServer, aTitle, aBody: RawUtf8;
  const aHead: RawUtf8 = ''): RawUtf8;
begin
  result := '<!DOCTYPE html><html lang="' + OAUTH_LANG + '"><head>' +
    '<meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<meta name="robots" content="noindex">' + aHead + '<title>' +
    T(TXT_WINDOW, [H(aServer)]) + '</title><style>' + STYLE +
    '</style></head><body><main><p class="server">' + MARK + '<span>' +
    HostHtml(aServer) + '</span></p><h1>' + H(aTitle) + '</h1>' + aBody +
    '</main></body></html>';
end;

function MessagePage(const aServer, aTitle, aText: RawUtf8): RawUtf8;
begin
  result := Page(aServer, aTitle, '<p>' + H(aText) + '</p>');
end;

function Hidden(const aName, aValue: RawUtf8): RawUtf8;
begin
  result := '<input type="hidden" name="' + aName + '" value="' + H(aValue) +
    '">';
end;

function Problem(const aPage: TConsentPage): RawUtf8;
begin
  result := aPage.Problem;
  if result <> '' then
    result := '<p class="problem" role="alert">' + WARN + '<span>' + H(result) +
      '</span></p>';
end;

/// the name an agent gives itself, between quotes
function Named(const aPage: TConsentPage): RawUtf8;
var
  name: RawUtf8;
begin
  name := aPage.Name;
  if name = '' then
  begin
    result := TXT_NO_NAME;
    result := H(result);
    exit;
  end;
  result := '';
  if Utf8TruncateToUnicodeLength(name, NAME_MAX) then
    result := '&hellip;';
  result := '<q>' + H(name) + result + '</q>';
end;

/// who asks: what was checked, and what was not
function About(const aPage: TConsentPage): RawUtf8;
begin
  result := '<div class="who"><p class="soft">' + H(TXT_ASKING) +
    '</p><p class="name">' + Named(aPage) + '</p>';
  if aPage.Host = '' then
    result := result + '<p>' + H(TXT_UNPROVED_WHY) + '</p>'
  else
    result := result + '<p>' +
      T(TXT_FROM, ['<strong>' + HostHtml(aPage.Host) + '</strong>']) + '</p>';
  result := result + '<p class="soft">' +
    T(TXT_BACK, [HostHtml(aPage.Redirect)]) + '</p></div>';
end;

function SignInPage(const aPage: TConsentPage): RawUtf8;
begin
  result := Page(aPage.Server, TXT_SIGNIN, About(aPage) + Problem(aPage) +
    '<form method="post" action="' + OAUTH_SIGNIN + '">' +
    Hidden(FIELD_TICKET, aPage.Ticket) + Hidden(FIELD_PROOF, aPage.Proof) +
    '<label class="field">' + H(TXT_USER) + '<input name="' + FIELD_USER +
    '" type="text" autocomplete="username" autocapitalize="none" ' +
    'spellcheck="false" maxlength="100" required autofocus></label>' +
    '<label class="field">' + H(TXT_PASSWORD) + '<input name="' +
    FIELD_PASSWORD + '" type="password" autocomplete="current-password" ' +
    'required></label><button class="main">' + H(TXT_SIGNIN_DO) +
    '</button></form><p class="soft">' + H(TXT_SIGNIN_NOTE) + '</p>');
end;

/// one thing to check: aMore is HTML
function Pick(const aType, aName, aValue, aText, aMore: RawUtf8;
  const aAttribute: RawUtf8 = ''): RawUtf8;
begin
  result := '<label class="pick"><input type="' + aType + '" name="' + aName +
    '" value="' + H(aValue) + '"' + aAttribute + '><span>' + H(aText) + aMore +
    '</span></label>';
end;

function ConsentPage(const aPage: TConsentPage): RawUtf8;
var
  s: TGraphMcpScope;
  i: PtrInt;
  body, more: RawUtf8;
begin
  body := About(aPage) + Problem(aPage);
  if aPage.Again then
    body := body + '<p>' + H(TXT_AGAIN) + '</p>';
  if aPage.Host = '' then
    more := H(TXT_UNPROVED)
  else
    more := HostHtml(aPage.Host);
  body := body + '<form method="post" action="' + OAUTH_DECIDE + '">' +
    Hidden(FIELD_TICKET, aPage.Ticket) + Hidden(FIELD_PROOF, aPage.Proof) +
    '<fieldset><legend>' + T(TXT_WANTS, [Named(aPage), more]) + '</legend>';
  for s := low(s) to high(s) do
    if s in aPage.Scopes then
    begin
      more := '<small>' + H(TXT_SCOPE_MORE[s]) + '</small>';
      if not (s in aPage.RoleScopes) then
        more := more + '<small class="lacks">' +
          T(TXT_ROLE_LACKS, [H(aPage.Role)]) + '</small>';
      if s = gsRead then
        body := body + Pick('checkbox', FIELD_SCOPE, GRAPH_SCOPE_TXT[s],
          TXT_SCOPE[s], more, ' checked')
      else
        body := body + Pick('checkbox', FIELD_SCOPE, GRAPH_SCOPE_TXT[s],
          TXT_SCOPE[s], more);
    end;
  body := body + '</fieldset><fieldset><legend>' + H(TXT_WHICH) + '</legend>' +
    Pick('radio', FIELD_REACH, REACH_ALL, TXT_ALL,
      '<small>' + H(TXT_ALL_MORE) + '</small>', ' required') +
    Pick('radio', FIELD_REACH, REACH_CHOSEN, TXT_CHOSEN,
      '<small>' + H(TXT_CHOSEN_MORE) + '</small>', ' required') +
    '<div class="graphs">';
  if aPage.Graphs = nil then
    body := body + '<p>' + H(TXT_NO_GRAPH) + '</p>';
  for i := 0 to high(aPage.Graphs) do
    body := body + Pick('checkbox', FIELD_GRAPH, aPage.Graphs[i],
      aPage.Graphs[i], '');
  // the first button is the one of the Enter key
  result := Page(aPage.Server, TXT_CONSENT, body + '</div></fieldset>' +
    '<p class="soft">' + H(TXT_NEVER) + '</p>' +
    '<div class="buttons"><button name="' + FIELD_DECISION + '" value="' +
    DECISION_DENY + '" formnovalidate>' + H(TXT_DENY) +
    '</button><button class="main" name="' + FIELD_DECISION + '" value="' +
    DECISION_ALLOW + '">' + H(TXT_ALLOW) + '</button></div></form>' +
    '<p class="soft">' + T(TXT_SIGNED_IN, ['<strong>' + H(aPage.User) +
    '</strong>', H(aPage.Role)]) + '</p>');
end;

function EndPage(const aPage: TConsentPage; aAllowed: boolean;
  const aUrl: RawUtf8): RawUtf8;
var
  title, text: RawUtf8;
begin
  if aAllowed then
  begin
    title := TXT_DONE;
    text := TXT_DONE_MORE;
  end
  else
  begin
    title := TXT_DENIED;
    text := TXT_DENIED_MORE;
  end;
  result := Page(aPage.Server, title, '<p>' + T(text, [Named(aPage)]) +
    '</p><p>' + H(TXT_CLOSE) + '</p><a class="button" href="' + H(aUrl) + '">' +
    T(TXT_GO_BACK, [HostHtml(aPage.Redirect)]) + '</a>',
    '<meta http-equiv="refresh" content="1;url=' + H(aUrl) + '">');
end;

end.
