/// send the mails of the graphs through a SMTP server
// - part of the harness2-pascal project
unit harness.infra.mail;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.net.client,
  harness.dom.graph.ports;

const
  /// the environment variables read by SmtpFromEnvironment()
  SMTP_ENV_HOST = 'HARNESS_SMTP_HOST';
  SMTP_ENV_PORT = 'HARNESS_SMTP_PORT';
  SMTP_ENV_USER = 'HARNESS_SMTP_USER';
  SMTP_ENV_FROM = 'HARNESS_SMTP_FROM';
  /// the name of the secret which is the password
  SMTP_SECRET_PASSWORD = 'HARNESS_SMTP_PASSWORD';

type
  /// exception raised when a mail could not be sent
  EMailPort = class(ESynException);

  /// IMailPort over SMTP
  // - port 465 uses TLS from the start, port 587 after STARTTLS
  // - the password is asked to aSecrets each time a mail is sent
  TSmtpPort = class(TInterfacedObject, IMailPort)
  protected
    fHost, fPort, fUser, fFrom, fPassword: RawUtf8;
    fSecrets: ISecretStore;
  public
    constructor Create(const aHost, aPort, aUser, aFrom: RawUtf8;
      const aSecrets: ISecretStore; const aPasswordSecret: RawUtf8); reintroduce;
    // IMailPort methods
    procedure Send(const aMail: TMailMessage);
  end;

/// a TSmtpPort from the SMTP_ENV_ variables - nil if there is no host
function SmtpFromEnvironment(const aSecrets: ISecretStore): IMailPort;


implementation

function Env(const aName: RawUtf8): RawUtf8;
begin
  StringToUtf8(GetEnvironmentVariable(Utf8ToString(aName)), result);
  result := TrimU(result);
end;

function SmtpFromEnvironment(const aSecrets: ISecretStore): IMailPort;
var
  host, port, from: RawUtf8;
begin
  result := nil;
  host := Env(SMTP_ENV_HOST);
  if host = '' then
    exit;
  port := Env(SMTP_ENV_PORT);
  if port = '' then
    port := '587';
  from := Env(SMTP_ENV_FROM);
  if from = '' then
    from := Env(SMTP_ENV_USER);
  result := TSmtpPort.Create(host, port, Env(SMTP_ENV_USER), from, aSecrets,
    SMTP_SECRET_PASSWORD);
end;

constructor TSmtpPort.Create(const aHost, aPort, aUser, aFrom: RawUtf8;
  const aSecrets: ISecretStore; const aPasswordSecret: RawUtf8);
begin
  inherited Create;
  fHost := aHost;
  fPort := aPort;
  fUser := aUser;
  fFrom := aFrom;
  fSecrets := aSecrets;
  fPassword := aPasswordSecret;
end;

procedure TSmtpPort.Send(const aMail: TMailMessage);
var
  password: SpiUtf8;
  headers, charset: RawUtf8;
  ok: boolean;
begin
  if fFrom = '' then
    EMailPort.RaiseUtf8('%: no sender address', [self]);
  password := '';
  if (fUser <> '') and
     ((fSecrets = nil) or
      not fSecrets.Get(fPassword, password)) then
    EMailPort.RaiseUtf8('%: the secret [%] is unknown', [self, fPassword]);
  headers := '';
  charset := 'UTF-8';
  if aMail.Html then
  begin
    headers := 'Content-Type: text/html; charset=UTF-8'#13#10;
    charset := '';
  end;
  try
    ok := SendEmail(fHost, fFrom, aMail.Recipients,
      SendEmailSubject(Utf8ToString(aMail.Subject)), aMail.Text, headers,
      fUser, password, fPort, charset);
  except
    on E: Exception do
      // its message may quote what was exchanged with the server
      EMailPort.RaiseUtf8('% could not send to %: %', [fHost,
        aMail.Recipients, E.ClassType]);
  end;
  if not ok then
    EMailPort.RaiseUtf8('% refused the mail to %', [fHost, aMail.Recipients]);
end;

end.