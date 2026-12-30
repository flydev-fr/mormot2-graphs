/// the pages where a user of a server connects an agent
// - part of the mormot2-graphs project
unit harness.serv.oauth.page;

{
  *****************************************************************************

    Two pages, and one which only says something: plain HTML with its style,
    without any script nor anything to load. What comes from outside - the name
    of the agent, its addresses, the names of the graphs - is always escaped.

    PageHeaders() is what a browser is told of each of them: no script, no
    frame, no cache, and forms which only go to this server, or back to the
    agent.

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
  harness.serv.graph.mcp.tool;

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

type
  /// what the pages say of an agent and of what it asks
  TConsentPage = record
    /// what the forms have to give back
    Ticket, Proof: RawUtf8;
    /// the name of the agent, as it gives it
    Name: RawUtf8;
    /// the host which published its metadata - '' if it registered by itself
    Host: RawUtf8;
    /// where the browser is sent back to: its host, and its origin
    Redirect, RedirectOrigin: RawUtf8;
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

/// a page which only says something
function MessagePage(const aTitle, aText: RawUtf8): RawUtf8;

/// the headers of these pages
// - aRedirectOrigin is where a form may lead once it was answered: a browser
// checks the redirections of a form too
function PageHeaders(const aRedirectOrigin: RawUtf8): RawUtf8;

/// 'https://host:port' of an address - '' if it has no scheme
function OriginOf(const aUrl: RawUtf8): RawUtf8;


implementation

const
  STYLE = ':root{color-scheme:light dark}' +
    'body{font:16px/1.5 system-ui,sans-serif;margin:0;padding:2rem 1rem}' +
    'main{max-width:34rem;margin:0 auto}' +
    'h1{font-size:1.4rem;line-height:1.3;margin:0 0 1rem}' +
    'dl{display:grid;grid-template-columns:max-content 1fr;gap:.25rem 1rem;' +
    'margin:1rem 0}dt{opacity:.7}dd{margin:0;overflow-wrap:anywhere}' +
    'fieldset{border:1px solid GrayText;border-radius:.5rem;margin:1rem 0;' +
    'padding:.5rem 1rem 1rem}legend{padding:0 .5rem;font-weight:600}' +
    'label{display:block;margin:.5rem 0}' +
    'label.field input{display:block;box-sizing:border-box;width:100%;' +
    'font:inherit;padding:.5rem;margin-top:.25rem}' +
    'small{display:block;margin-left:1.7rem;opacity:.8}' +
    '.graphs{max-height:16rem;overflow:auto;margin-left:1.7rem}' +
    '.graphs label{margin:.25rem 0;overflow-wrap:anywhere}' +
    '.problem{border-left:.3rem solid;padding:.25rem .75rem;font-weight:600}' +
    '.buttons{display:flex;gap:1rem;flex-wrap:wrap}' +
    'button{font:inherit;padding:.5rem 1.25rem}' +
    'button.main{font-weight:600}';

  // each right in plain words: what it lets do, then what it does not
  SCOPE_TITLE: array[TGraphMcpScope] of RawUtf8 = (
    'Read the graphs and their runs',
    'Write graphs',
    'Start graphs',
    'Publish graphs');
  SCOPE_MORE: array[TGraphMcpScope] of RawUtf8 = (
    'Their nodes, their versions and what their runs gave. The values of the ' +
      'secrets are hidden.',
    'What it writes is a version which you approve in the editor before it ' +
      'may do more than compute. It publishes nothing.',
    'Only the ones which you let the agents start, and harmless ones it ' +
      'wrote itself.',
    '');

function H(const aText: RawUtf8): RawUtf8;
begin
  // also what is between quotes
  result := HtmlEscape(aText, hfAnyWhere);
end;

function Digest(const aText: RawUtf8): RawUtf8;
var
  hash: THash256;
begin
  hash := Sha256Digest(aText);
  result := BinToBase64(@hash, SizeOf(hash));
end;

function IsOrigin(const aText: RawUtf8): boolean;
var
  i: PtrInt;
begin
  // nothing which would end the rule it is written in
  result := aText <> '';
  for i := 1 to length(aText) do
    if not (aText[i] in ['a'..'z', '0'..'9', '.', ':', '/', '-']) then
      result := false;
end;

function PageHeaders(const aRedirectOrigin: RawUtf8): RawUtf8;
var
  forms: RawUtf8;
begin
  forms := '''self''';
  if IsOrigin(aRedirectOrigin) then
    forms := forms + ' ' + aRedirectOrigin;
  result := 'Content-Security-Policy: default-src ''none''; style-src ' +
    '''sha256-' + Digest(STYLE) + '''; form-action ' + forms +
    '; frame-ancestors ''none''; base-uri ''none'''#13#10 +
    'X-Frame-Options: DENY'#13#10 +
    'X-Content-Type-Options: nosniff'#13#10 +
    // a browser would not say where a form comes from with "no-referrer"
    'Referrer-Policy: same-origin'#13#10 +
    'Cache-Control: no-store'#13#10 +
    'Pragma: no-cache';
end;

function OriginOf(const aUrl: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  i := PosEx('://', aUrl);
  if i = 0 then
    exit;
  i := PosEx('/', aUrl, i + 3);
  if i = 0 then
    result := aUrl
  else
    result := copy(aUrl, 1, i - 1);
end;

function Page(const aTitle, aBody: RawUtf8): RawUtf8;
begin
  result := '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<meta name="robots" content="noindex"><title>' + H(aTitle) +
    '</title><style>' + STYLE + '</style></head><body><main><h1>' + H(aTitle) +
    '</h1>' + aBody + '</main></body></html>';
end;

function MessagePage(const aTitle, aText: RawUtf8): RawUtf8;
begin
  result := Page(aTitle, '<p>' + H(aText) + '</p>');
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
    result := '<p class="problem" role="alert">' + H(result) + '</p>';
end;

function Named(const aPage: TConsentPage): RawUtf8;
begin
  result := aPage.Name;
  if result = '' then
    result := aPage.Host;
  if result = '' then
    result := 'An agent without a name';
end;

/// who asks: what was checked, and what was not
function About(const aPage: TConsentPage): RawUtf8;
begin
  result := '<dl><dt>Name</dt><dd>' + H(Named(aPage)) +
    ' (as it calls itself)</dd><dt>Published by</dt><dd>';
  if aPage.Host = '' then
    result := result + 'nobody: this agent registered by itself, and nothing ' +
      'proves its name'
  else
    result := result + '<strong>' + H(aPage.Host) + '</strong>';
  result := result + '</dd><dt>Sends you back to</dt><dd><strong>' +
    H(aPage.Redirect) + '</strong></dd></dl>';
end;

function SignInPage(const aPage: TConsentPage): RawUtf8;
begin
  result := Page('Connect ' + Named(aPage) + ' to your graphs',
    Problem(aPage) +
    '<p>This agent asks for access to the graphs of this server. Sign in as ' +
    'one of its users to choose what it may do.</p>' + About(aPage) +
    '<form method="post" action="' + OAUTH_SIGNIN + '">' +
    Hidden(FIELD_TICKET, aPage.Ticket) + Hidden(FIELD_PROOF, aPage.Proof) +
    '<label class="field">User<input name="' + FIELD_USER + '" type="text" ' +
    'autocomplete="username" autocapitalize="none" spellcheck="false" ' +
    'maxlength="100" required autofocus></label>' +
    '<label class="field">Password<input name="' + FIELD_PASSWORD +
    '" type="password" autocomplete="current-password" required></label>' +
    '<p>Your password stays on this server: the agent never has it.</p>' +
    '<p class="buttons"><button class="main">Sign in</button></p></form>');
end;

function ConsentPage(const aPage: TConsentPage): RawUtf8;
var
  s: TGraphMcpScope;
  i: PtrInt;
  body: RawUtf8;
begin
  body := Problem(aPage) +
    '<p>You are signed in as <strong>' + H(aPage.User) + '</strong> (' +
    H(aPage.Role) + ').</p>' + About(aPage);
  if aPage.Again then
    body := body + '<p>This agent is already connected: what you choose here ' +
      'replaces what you chose before.</p>';
  body := body + '<form method="post" action="' + OAUTH_DECIDE + '">' +
    Hidden(FIELD_TICKET, aPage.Ticket) + Hidden(FIELD_PROOF, aPage.Proof) +
    '<fieldset><legend>What it may do</legend>';
  for s := low(s) to high(s) do
    if s in aPage.Scopes then
    begin
      body := body + '<label><input type="checkbox" name="' + FIELD_SCOPE +
        '" value="' + GRAPH_SCOPE_TXT[s] + '"';
      if s = gsRead then
        body := body + ' checked';
      body := body + '> ' + SCOPE_TITLE[s] + '<small>' + SCOPE_MORE[s];
      if not (s in aPage.RoleScopes) then
        body := body + ' Your role on this server does not allow it now: ' +
          'nothing will be possible with it.';
      body := body + '</small></label>';
    end;
  body := body + '</fieldset><fieldset><legend>With which graphs</legend>' +
    '<label><input type="radio" name="' + FIELD_REACH + '" value="' +
    REACH_CHOSEN + '" required> Only the ones checked here<small>It does not ' +
    'even know that there are others, and makes no new one.</small></label>' +
    '<div class="graphs">';
  if aPage.Graphs = nil then
    body := body + '<p>There is no graph yet.</p>';
  for i := 0 to high(aPage.Graphs) do
    body := body + '<label><input type="checkbox" name="' + FIELD_GRAPH +
      '" value="' + H(aPage.Graphs[i]) + '"> ' + H(aPage.Graphs[i]) +
      '</label>';
  body := body + '</div><label><input type="radio" name="' + FIELD_REACH +
    '" value="' + REACH_ALL + '" required> All the graphs I see<small>Also ' +
    'the ones made later.</small></label></fieldset>' +
    '<p>Only allow an agent which you are connecting yourself, right now. ' +
    'You can disconnect it at any time in the editor.</p>' +
    '<p class="buttons"><button class="main" name="' + FIELD_DECISION +
    '" value="' + DECISION_ALLOW + '">Allow</button><button name="' +
    FIELD_DECISION + '" value="' + DECISION_DENY +
    '" formnovalidate>Refuse</button></p></form>';
  result := Page('What may ' + Named(aPage) + ' do?', body);
end;

end.
