/// outgoing HTTP requests over mormot.net.client
// - part of the harness2-pascal project
unit harness.infra.http;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.net.sock,
  mormot.net.http,
  mormot.net.client,
  harness.dom.graph;

type
  /// exception raised when a server gave no answer
  EHttpPort = class(ESynException);

  /// IHttpPort over the sockets or the system HTTP client
  // - a new connection is made for each call, so it is thread-safe
  THttpPort = class(TInterfacedObject, IHttpPort)
  protected
    fTimeoutMs: integer;
  public
    constructor Create(aTimeoutMs: integer = 30000); reintroduce;
    // IHttpPort methods
    procedure Call(const aCall: THttpCall; out aReply: THttpReply);
  end;


implementation

constructor THttpPort.Create(aTimeoutMs: integer);
begin
  inherited Create;
  fTimeoutMs := aTimeoutMs;
end;

procedure THttpPort.Call(const aCall: THttpCall; out aReply: THttpReply);
var
  client: TSimpleHttpClient;
  headers, mime, line, name: RawUtf8;
  p: PUtf8Char;
begin
  // the content type is not a regular header for the client
  headers := '';
  mime := '';
  p := pointer(aCall.Headers);
  while p <> nil do
  begin
    line := TrimU(GetNextLine(p, p));
    if line = '' then
      continue;
    name := TrimU(copy(line, 1, PosExChar(':', line) - 1));
    if IdemPropNameU(name, 'Content-Type') then
      mime := TrimU(copy(line, PosExChar(':', line) + 1, maxInt))
    else if headers = '' then
      headers := line
    else
      headers := headers + #13#10 + line;
  end;
  if (mime = '') and
     (aCall.Body <> '') then
    mime := 'application/json';
  client := TSimpleHttpClient.Create;
  try
    client.Options^.CreateTimeoutMS := fTimeoutMs;
    aReply.Status := client.Request(aCall.Url, aCall.Method, headers,
      aCall.Body, mime, {keepalive=}0);
    aReply.Headers := client.Headers;
    aReply.Body := client.Body;
    if aReply.Status = 0 then
      EHttpPort.RaiseUtf8('% % failed', [aCall.Method, aCall.Url]);
  finally
    client.Free;
  end;
end;

end.