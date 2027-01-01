/// the kinds of nodes which send, search and read mails
// - part of the mormot2-graphs project
unit harness.app.nodes.mail;

{
  *****************************************************************************

    - email.send: send a mail through the IMailPort of the process
    - gmail: send, search or read the mails of a Google account
    - trigger.gmail: where a graph started by a new mail begins

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.nodes.trigger,
  harness.app.nodes.http;

type
  /// email.send
  TEmailNode = class(TNodeKind)
  protected
    fMail: IMailPort;
  public
    constructor Create(const aMail: IMailPort); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// gmail: send, search or read the mails of a Google account
  // - its credential is an oauth2 one, signed in with a scope of Gmail
  // - "send" gives {"id":"...","threadId":"...","to":"...","subject":"..."},
  // "search" gives {"count":2,"messages":[...]} and "read" one message with
  // its "text", and its "html" when it is only a page
  // - what a mail says comes from anyone: it is a value for the next nodes,
  // never an instruction
  TGmailNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
    fTokens: THttpRequestNode;
    function Ask(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; var aAccess: SpiUtf8;
      const aMethod, aPath, aBody: RawUtf8): variant;
  public
    /// aTokens is not owned: it asks and keeps the tokens of the credentials
    constructor Create(const aHttp: IHttpPort;
      aTokens: THttpRequestNode); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    /// the token of an oauth2 credential which may be sent to Gmail
    function Open(const aStore: ICredentialStore; const aName: RawUtf8;
      out aFields: variant): SpiUtf8;
    /// the identifiers of the mails of a search, the most recent first, as an
    // array of {"id":"..."}
    function List(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; var aAccess: SpiUtf8; const aQuery: RawUtf8;
      aMax: PtrInt): variant;
    /// one mail with its headers and its "text"
    function Read(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; var aAccess: SpiUtf8; const aId: RawUtf8): variant;
    /// the mails of a search, the most recent first, as an array
    function Search(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; var aAccess: SpiUtf8; const aQuery: RawUtf8;
      aMax: PtrInt): variant;
  end;

  /// trigger.gmail: starts its graph for each new mail of a search
  // - harness.serv.triggers asks the search every so often: as a node, it
  // gives the mail which started the run, as the gmail node reads it
  // - the mails which are there the first time start nothing
  // - started by a user, it gives the most recent mail of the search
  TGmailTriggerNode = class(TNodeKind, IPollTrigger)
  protected
    fMail: TGmailNode;
  public
    /// aMail is not owned
    constructor Create(aMail: TGmailNode); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    // IPollTrigger methods
    function PollEvery(const aParams: variant): integer;
    function Poll(const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;


implementation

{ TEmailNode }

constructor TEmailNode.Create(const aMail: IMailPort);
begin
  inherited Create('email.send', 'Send a mail', 'Sends a mail', 'Network',
    'mail-send-symbolic', 'orange');
  Help([
    'Sends a mail through the mail server of the program. Gives to, subject and sent. Several addresses are separated by commas.']);
  Gives(['to', 'subject', 'sent']);
  fMail := aMail;
  AddInput('in', 'Value');
  AddOutput('out', 'Sent');
  AddField('to', 'To');
  AddField('subject', 'Subject');
  AddField('body', 'Text', nfMultiline, '{{in}}');
  AddField('html', 'The text is HTML', nfBoolean, 'false');
  Required(['to', 'subject']);
end;

/// refuse what could add a recipient or a header to a mail
procedure CheckMailHead(const aRecipients, aSubject: RawUtf8);
var
  one: RawUtf8;
  p: PUtf8Char;
begin
  // a value can not add a recipient, nor a header
  if (PosExChar(#13, aRecipients + aSubject) > 0) or
     (PosExChar(#10, aRecipients + aSubject) > 0) then
    EGraph.RaiseU('A line feed in the recipients or in the subject');
  p := pointer(aRecipients);
  if p = nil then
    EGraph.RaiseU('No recipient');
  while p <> nil do
  begin
    GetNextItemTrimed(p, ',', one);
    if (PosExChar('@', one) < 2) or
       (PosExChar(' ', one) > 0) or
       (PosExChar('<', one) > 0) then
      EGraph.RaiseUtf8('[%] is not a mail address', [one]);
  end;
end;

procedure TEmailNode.Execute(aRun: TNodeRun);
var
  mail: TMailMessage;
begin
  mail.Recipients := TrimU(aRun.Param('to'));
  mail.Subject := TrimU(aRun.Param('subject'));
  mail.Text := aRun.Param('body');
  mail.Html := aRun.ParamBool('html');
  CheckMailHead(mail.Recipients, mail.Subject);
  fMail.Send(mail);
  aRun.Output := _ObjFast([
    'to', mail.Recipients,
    'subject', mail.Subject,
    'sent', true]);
end;


{ TGmailNode }

const
  GMAIL_API = 'https://gmail.googleapis.com/gmail/v1/users/me/';
  /// "search" gives at most so many mails
  GMAIL_SEARCH_MAX = 50;
  /// "read" gives at most so many bytes of the text of a mail
  GMAIL_TEXT_MAX = 200000;
  /// "send" refuses a larger text
  GMAIL_SEND_MAX = 1 shl 20;

constructor TGmailNode.Create(const aHttp: IHttpPort;
  aTokens: THttpRequestNode);
begin
  inherited Create('gmail', 'Gmail',
    'Sends, searches or reads the mails of a Google account', 'Network',
    'mail-unread-symbolic', 'orange');
  When('operation=send', ['to', 'subject', 'body', 'html']);
  When('operation=search', ['query', 'max']);
  When('operation=read', ['id']);
  Help([
    'One operation at a time on the mails of a Google account, through a stored credential which was signed in.',
    '',
    'send: sends a mail to "To" (several addresses separated by commas). Gives id, threadId, to, subject, sent.',
    '',
    'search: finds mails as the search box of Gmail does: from:someone, subject:word, is:unread, has:attachment, newer_than:2d, label:name. An empty search gives the latest mails. Gives count and messages, a list where each mail has id, threadId, from, to, subject, date, snippet, unread and labels. It reads nothing else of a mail and changes nothing.',
    '',
    'read: reads one mail whole. "Identifier of the mail" is the id of a mail: the one a search or the New mail trigger gives, as {{in.id}}. Gives the same members as a search, and text (and html when the mail is only a page).',
    '',
    'A mail which was not read yet has unread true. Reading it here does not mark it as read in Gmail.']);
  fHttp := aHttp;
  fTokens := aTokens;
  AddInput('in', 'Value');
  AddOutput('out', 'Result');
  AddField('operation', 'Operation', nfChoice, 'send', 'send,search,read');
  AddField('credential', 'Credential', nfCredential);
  AddField('to', 'To');
  AddField('subject', 'Subject');
  AddField('body', 'Text', nfMultiline, '{{in}}');
  AddField('html', 'The text is HTML', nfBoolean, 'false');
  AddField('query', 'Search, as in the search box of Gmail');
  AddField('max', 'At most', nfNumber, '10');
  AddField('id', 'Identifier of the mail');
  Required(['credential']);
end;

function GmailId(const aId: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := TrimU(aId);
  if result = '' then
    EGraph.RaiseU('No identifier of a mail');
  // it becomes a part of the address which is called
  for i := 1 to length(result) do
    if (i > 64) or
       not (result[i] in ['0'..'9', 'a'..'z', 'A'..'Z', '-', '_']) then
      EGraph.RaiseUtf8('[%] is not the identifier of a mail', [result]);
end;

function MimeWord(const aText: RawUtf8): RawUtf8;
var
  i, from, cut: PtrInt;
  plain: boolean;
begin
  plain := true;
  for i := 1 to length(aText) do
    if (aText[i] < ' ') or
       (aText[i] > '~') then
      plain := false;
  result := aText;
  if plain then
    exit;
  // encoded words of 75 characters at most, cut between two characters
  result := '';
  from := 1;
  while from <= length(aText) do
  begin
    cut := from + 45;
    if cut > length(aText) then
      cut := length(aText) + 1
    else
      while (cut > from) and
            (ord(aText[cut]) and $c0 = $80) do
        dec(cut);
    if cut = from then
      cut := from + 45;
    if result <> '' then
      result := result + #13#10' ';
    result := result + '=?UTF-8?B?' +
      BinToBase64(copy(aText, from, cut - from)) + '?=';
    from := cut;
  end;
end;

function MimeLines(const aText: RawUtf8): RawUtf8;
var
  from: PtrInt;
begin
  result := '';
  from := 1;
  while from <= length(aText) do
  begin
    result := result + BinToBase64(copy(aText, from, 57)) + #13#10;
    inc(from, 57);
  end;
end;

function MailHeader(aPayload: PDocVariantData; const aName: RawUtf8): RawUtf8;
var
  list, one: PDocVariantData;
  i: PtrInt;
begin
  result := '';
  list := aPayload^.A['headers'];
  for i := 0 to list^.Count - 1 do
  begin
    one := _Safe(list^.Values[i]);
    if PropNameEquals(one^.U['name'], aName) then
    begin
      result := one^.U['value'];
      exit;
    end;
  end;
end;

function MailPart(aPart: PDocVariantData; const aType: RawUtf8;
  aDepth: integer): RawUtf8;
var
  parts: PDocVariantData;
  bin: RawByteString;
  i: PtrInt;
begin
  result := '';
  if aDepth > 8 then
    exit;
  if PropNameEquals(aPart^.U['mimeType'], aType) then
  begin
    bin := Base64uriToBin(aPart^.O['body']^.U['data']);
    if IsValidUtf8(bin) then
      result := RawUtf8(bin)
    else
      result := WinAnsiToUtf8(WinAnsiString(bin));
    if result <> '' then
      exit;
  end;
  parts := aPart^.A['parts'];
  for i := 0 to parts^.Count - 1 do
  begin
    result := MailPart(_Safe(parts^.Values[i]), aType, aDepth + 1);
    if result <> '' then
      exit;
  end;
end;

function MailSummary(const aMail: variant): variant;
var
  doc, payload, labels: PDocVariantData;
  i: PtrInt;
begin
  doc := _Safe(aMail);
  payload := doc^.O['payload'];
  result := _ObjFast([
    'id', doc^.U['id'],
    'threadId', doc^.U['threadId'],
    'from', MailHeader(payload, 'From'),
    'to', MailHeader(payload, 'To'),
    'subject', MailHeader(payload, 'Subject'),
    'date', MailHeader(payload, 'Date'),
    'snippet', doc^.U['snippet'],
    'unread', false,
    'labels', _ArrFast([])]);
  // a mail which was not read yet has the UNREAD label of Gmail
  labels := doc^.A['labelIds'];
  for i := 0 to labels^.Count - 1 do
  begin
    _Safe(result)^.A['labels']^.AddItem(labels^.Values[i]);
    if VariantToUtf8(labels^.Values[i]) = 'UNREAD' then
      _Safe(result)^.B['unread'] := true;
  end;
end;

function TGmailNode.Ask(const aStore: ICredentialStore; const aName: RawUtf8;
  const aFields: variant; var aAccess: SpiUtf8;
  const aMethod, aPath, aBody: RawUtf8): variant;
var
  call: THttpCall;
  reply: THttpReply;
  head, said: RawUtf8;
begin
  call.Method := aMethod;
  call.Url := GMAIL_API + aPath;
  call.Body := aBody;
  head := 'Accept: application/json';
  if aBody <> '' then
    head := head + #13#10'Content-Type: application/json';
  call.Headers := head + #13#10'Authorization: Bearer ' + aAccess;
  fHttp.Call(call, reply);
  if reply.Status = 401 then
  begin
    // the token was revoked before its time: once more with a new one
    aAccess := fTokens.CredentialToken(aStore, aName, aFields, aAccess, GMAIL_API);
    call.Headers := head + #13#10'Authorization: Bearer ' + aAccess;
    fHttp.Call(call, reply);
  end;
  result := _Json(reply.Body, JSON_FAST);
  if (reply.Status < 200) or
     (reply.Status >= 300) then
  begin
    // only what Google says of the error: never the whole answer
    said := _Safe(result)^.O['error']^.U['message'];
    Mask(said, aAccess);
    Utf8TruncateToLength(said, 300);
    EGraphFailure.RaiseKind('status', reply.Status,
      'Gmail returned %: %', [reply.Status, said]);
  end;
end;

procedure TGmailNode.Execute(aRun: TNodeRun);
var
  name, operation, recipients, subject, text, mime, kind: RawUtf8;
  access: SpiUtf8;
  fields, answer, list: variant;
begin
  if not aRun.Credential('credential', GMAIL_API, name, fields) then
    EGraph.RaiseU('The Gmail node needs a credential');
  if _Safe(fields)^.U['kind'] <> 'oauth2' then
    EGraph.RaiseUtf8('The credential [%] is not an OAuth2 one', [name]);
  access := fTokens.CredentialToken(aRun.Credentials, name, fields, '', GMAIL_API);
  operation := aRun.Param('operation');
  if operation = 'send' then
  begin
    recipients := TrimU(aRun.Param('to'));
    subject := TrimU(aRun.Param('subject'));
    text := aRun.Param('body');
    CheckMailHead(recipients, subject);
    if subject = '' then
      EGraph.RaiseU('No subject');
    if length(text) > GMAIL_SEND_MAX then
      EGraph.RaiseUtf8('The text of the mail is larger than % bytes',
        [GMAIL_SEND_MAX]);
    if aRun.ParamBool('html') then
      kind := 'text/html'
    else
      kind := 'text/plain';
    // the sender is the account of the credential: Google writes it
    mime := 'To: ' + recipients + #13#10 +
      'Subject: ' + MimeWord(subject) + #13#10 +
      'MIME-Version: 1.0'#13#10 +
      'Content-Type: ' + kind + '; charset=UTF-8'#13#10 +
      'Content-Transfer-Encoding: base64'#13#10#13#10 +
      MimeLines(text);
    answer := Ask(aRun.Credentials, name, fields, access, 'POST', 'messages/send',
      '{"raw":"' + BinToBase64uri(mime) + '"}');
    aRun.Output := _ObjFast([
      'id', _Safe(answer)^.U['id'],
      'threadId', _Safe(answer)^.U['threadId'],
      'to', recipients,
      'subject', subject,
      'sent', true]);
  end
  else if operation = 'search' then
  begin
    list := Search(aRun.Credentials, name, fields, access,
      aRun.Param('query'), aRun.ParamInt('max', 10));
    aRun.Output := _ObjFast([
      'count', _Safe(list)^.Count,
      'messages', list]);
  end
  else if operation = 'read' then
  begin
    aRun.Output := Read(aRun.Credentials, name, fields, access,
      aRun.Param('id'));
  end
  else
    EGraph.RaiseUtf8('[%] is not an operation of the Gmail node', [operation]);
end;


function TGmailNode.Open(const aStore: ICredentialStore; const aName: RawUtf8;
  out aFields: variant): SpiUtf8;
var
  json: SpiUtf8;
  hosts: RawUtf8;
begin
  if aName = '' then
    EGraph.RaiseU('The Gmail node needs a credential');
  if (aStore = nil) or
     not aStore.GetCredential(aName, json, hosts) then
    EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] is unknown', [aName]);
  try
    KeptFor('credential', aName, hosts, GMAIL_API);
    aFields := _Json(json, JSON_FAST);
  finally
    FillZero(json);
  end;
  if _Safe(aFields)^.U['kind'] <> 'oauth2' then
    EGraph.RaiseUtf8('The credential [%] is not an OAuth2 one', [aName]);
  result := fTokens.CredentialToken(aStore, aName, aFields, '', GMAIL_API);
end;

function HtmlToText(const aHtml: RawUtf8): RawUtf8;
var
  i, n, close: PtrInt;
  tag: RawUtf8;
  c: AnsiChar;
  blank: integer;
begin
  // what a reader would see, roughly: no tag, no style, no script
  result := '';
  SetLength(result, length(aHtml));
  n := 0;
  i := 1;
  blank := 2;
  while i <= length(aHtml) do
  begin
    c := aHtml[i];
    if c = '<' then
    begin
      close := PosEx('>', aHtml, i);
      if close = 0 then
        break;
      tag := LowerCaseU(copy(aHtml, i + 1, 6));
      if IdemPChar(pointer(tag), 'STYLE') or
         IdemPChar(pointer(tag), 'SCRIPT') then
      begin
        close := PosEx('</', aHtml, close);
        if close = 0 then
          break;
        close := PosEx('>', aHtml, close);
        if close = 0 then
          break;
      end
      else if IdemPChar(pointer(tag), 'BR') or
              IdemPChar(pointer(tag), 'P') or
              IdemPChar(pointer(tag), '/P') or
              IdemPChar(pointer(tag), 'DIV') or
              IdemPChar(pointer(tag), '/DIV') or
              IdemPChar(pointer(tag), 'TR') or
              IdemPChar(pointer(tag), 'LI') or
              IdemPChar(pointer(tag), '/H') then
        if blank < 2 then
        begin
          inc(n);
          result[n] := #10;
          inc(blank);
        end;
      i := close + 1;
      continue;
    end;
    if c in [#9, #10, #13, ' '] then
    begin
      if (n > 0) and
         not (result[n] in [' ', #10]) then
      begin
        inc(n);
        result[n] := ' ';
      end;
    end
    else
    begin
      inc(n);
      result[n] := c;
      blank := 0;
    end;
    inc(i);
  end;
  SetLength(result, n);
  result := StringReplaceAll(result, ['&nbsp;', ' ', '&lt;', '<', '&gt;', '>',
    '&quot;', '"', '&#39;', '''', '&amp;', '&']);
  result := TrimU(result);
end;

function TGmailNode.List(const aStore: ICredentialStore; const aName: RawUtf8;
  const aFields: variant; var aAccess: SpiUtf8; const aQuery: RawUtf8;
  aMax: PtrInt): variant;
var
  path: RawUtf8;
  answer: variant;
  ids: PDocVariantData;
  i: PtrInt;
begin
  if aMax < 1 then
    aMax := 1
  else if aMax > GMAIL_SEARCH_MAX then
    aMax := GMAIL_SEARCH_MAX;
  path := FormatUtf8('messages?maxResults=%', [aMax]);
  if TrimU(aQuery) <> '' then
    path := path + '&q=' + UrlEncode(TrimU(aQuery));
  answer := Ask(aStore, aName, aFields, aAccess, 'GET', path, '');
  ids := _Safe(answer)^.A['messages'];
  TDocVariant.NewFast(result, dvArray);
  for i := 0 to ids^.Count - 1 do
    if i < aMax then
      _Safe(result)^.AddItem(_ObjFast([
        'id', GmailId(_Safe(ids^.Values[i])^.U['id'])]));
end;

function TGmailNode.Read(const aStore: ICredentialStore; const aName: RawUtf8;
  const aFields: variant; var aAccess: SpiUtf8; const aId: RawUtf8): variant;
var
  answer: variant;
  text, html: RawUtf8;
begin
  answer := Ask(aStore, aName, aFields, aAccess, 'GET',
    'messages/' + GmailId(aId) + '?format=full', '');
  result := MailSummary(answer);
  text := MailPart(_Safe(answer)^.O['payload'], 'text/plain', 0);
  if text = '' then
  begin
    // a mail which is only a page: the page, and what a reader sees of it
    html := MailPart(_Safe(answer)^.O['payload'], 'text/html', 0);
    Utf8TruncateToLength(html, GMAIL_TEXT_MAX);
    text := HtmlToText(html);
    if html <> '' then
      _Safe(result)^.AddValue('html', RawUtf8ToVariant(html));
  end;
  if text = '' then
    text := _Safe(answer)^.U['snippet'];
  Utf8TruncateToLength(text, GMAIL_TEXT_MAX);
  // always there, so that a template can name it
  _Safe(result)^.AddValue('text', RawUtf8ToVariant(text));
end;

function TGmailNode.Search(const aStore: ICredentialStore;
  const aName: RawUtf8; const aFields: variant; var aAccess: SpiUtf8;
  const aQuery: RawUtf8; aMax: PtrInt): variant;
var
  one: variant;
  ids: PDocVariantData;
  i: PtrInt;
begin
  // the list has identifiers only: the headers of each mail are asked
  one := List(aStore, aName, aFields, aAccess, aQuery, aMax);
  ids := _Safe(one);
  TDocVariant.NewFast(result, dvArray);
  for i := 0 to ids^.Count - 1 do
    _Safe(result)^.AddItem(MailSummary(Ask(aStore, aName, aFields, aAccess,
      'GET', 'messages/' + ids^._[i]^.U['id'] +
      '?format=metadata&metadataHeaders=From&metadataHeaders=To' +
      '&metadataHeaders=Subject&metadataHeaders=Date', '')));
end;


{ TGmailTriggerNode }

constructor TGmailTriggerNode.Create(aMail: TGmailNode);
begin
  inherited Create('trigger.gmail', 'New mail',
    'Starts for each new mail of a Google account', 'Triggers',
    'mail-unread-symbolic', 'green');
  Help([
    'Starts its graph once for each new mail which matches the search, asked every so many minutes, when the graph is active. Gives the mail as a read of the Gmail node does: id, from, to, subject, date, snippet, text, unread, labels.',
    '',
    'The mails which are there the first time start nothing, nor the ones which came while the program or the server was not running.']);
  fMail := aMail;
  AddOutput('out', 'Mail');
  AddField('credential', 'Credential', nfCredential);
  AddField('query', 'Which mails, as in the search box of Gmail', nfText,
    'in:inbox');
  AddField('every', 'Asked every (minutes)', nfNumber, '5');
  AddField('max', 'At most, each time', nfNumber, '10');
  Required(['credential']);
end;

procedure TGmailTriggerNode.Execute(aRun: TNodeRun);
var
  item, fields, found: variant;
  name: RawUtf8;
  access: SpiUtf8;
begin
  if not TriggerFires(aRun) then
    exit;
  name := TrimU(aRun.Param('credential'));
  access := fMail.Open(aRun.Credentials, name, fields);
  if not DocGet(aRun.RunInput, POLL_ITEM, item) then
  begin
    // started by a user: the most recent mail, to try the graph with
    found := fMail.List(aRun.Credentials, name, fields, access,
      aRun.Param('query'), 1);
    if _Safe(found)^.Count = 0 then
      EGraph.RaiseU('No mail matches the search: nothing to try the graph with');
    item := _Safe(found)^.Values[0];
  end;
  // what was found is an identifier: the mail is read now
  aRun.Output := fMail.Read(aRun.Credentials, name, fields, access,
    _Safe(item)^.U['id']);
end;

function PollNumber(const aParams: variant; const aName: RawUtf8;
  aDefault: integer): integer;
var
  v: variant;
begin
  result := aDefault;
  if DocGet(aParams, aName, v) then
    result := GetIntegerDef(pointer(TrimU(VariantToUtf8(v))), aDefault);
end;

function TGmailTriggerNode.PollEvery(const aParams: variant): integer;
begin
  result := PollNumber(aParams, 'every', 5);
  if result < 1 then
    result := 1;
  result := result * 60;
end;

function TGmailTriggerNode.Poll(const aParams: variant;
  const aCredentials: ICredentialStore): variant;
var
  name: RawUtf8;
  access: SpiUtf8;
  fields: variant;
  query: RawUtf8;
begin
  name := TrimU(_Safe(aParams)^.U['credential']);
  access := fMail.Open(aCredentials, name, fields);
  query := 'in:inbox';
  if _Safe(aParams)^.GetValueIndex('query') >= 0 then
    query := _Safe(aParams)^.U['query'];
  result := fMail.List(aCredentials, name, fields, access, query,
    PollNumber(aParams, 'max', 10));
end;

end.
