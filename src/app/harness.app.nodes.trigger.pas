/// the kinds of nodes where a graph begins
// - part of the harness2-pascal project
unit harness.app.nodes.trigger;

{
  *****************************************************************************

    - trigger.manual: started by a user
    - trigger.schedule: every so often, or every day at a time
    - trigger.webhook: when its address is called

    They only give what the run received: harness.serv.triggers starts it.
    trigger.gmail is in harness.app.nodes.mail.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.kinds;

type
  /// trigger.manual
  // - its output is its "payload" parameter, a JSON object, where the members
  // of the value given at start are added or replaced
  TManualTriggerNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// trigger.schedule: starts its graph every so often, or every day at a time
  // - harness.serv.triggers starts the runs: as a node, it gives what the
  // run received
  TScheduleTriggerNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// trigger.webhook: starts its graph when its address is called
  // - its output has the "method", "path", "query" and "body" of the request
  TWebhookTriggerNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

/// false, and nothing follows this node, if another trigger started the run
function TriggerFires(aRun: TNodeRun): boolean;

const
  /// how a trigger.webhook node checks its caller: its secret in the
  // X-Webhook-Secret header, or the HMAC-SHA256 of the body under this secret
  // in X-Hub-Signature-256, as sha256= followed by hexadecimal digits
  WEBHOOK_HEADER = 'the secret';
  WEBHOOK_SIGNATURE = 'signature';

  /// a daily time which was missed by more than this is not caught up
  SCHEDULE_LATE = 10 / 1440;

/// true if a trigger.schedule node with these parameters is due
// - aLast is when it was last fired, or first seen
// - aNowUtc is aNow as UTC, or 0 to take it from the clock: the time of a
// day may be given for another offset from UTC than the one of this computer
function ScheduleDue(const aParams: variant; aLast, aNow: TDateTime;
  aNowUtc: TDateTime = 0): boolean;

/// the path of a trigger.webhook node, without its first and last slashes
function WebhookPath(const aParams: variant): RawUtf8;


implementation

{ TManualTriggerNode }

constructor TManualTriggerNode.Create;
begin
  inherited Create('trigger.manual', 'Manual start',
    'Starts when a user runs the graph', 'Triggers',
    'media-playback-start-symbolic', 'green');
  fInfo.Harmless := true;
  Help([
    'Where a run starts when a user presses Run. Gives its Payload, a JSON object, or what the run was started with when it was given something.']);
  AddOutput('out', 'Start');
  AddField('payload', 'Payload', nfJson, '{}');
end;

procedure TManualTriggerNode.Execute(aRun: TNodeRun);
var
  given: PDocVariantData;
  i: PtrInt;
begin
  if not TriggerFires(aRun) then
    exit;
  if not DocGet(aRun.Params, 'payload', aRun.Output) or
     (VarIsStr(aRun.Output) and
      (TrimU(ValueText(aRun.Output)) = '')) then
    aRun.Output := _ObjFast([]);
  if not _Safe(aRun.Output)^.IsObject then
    EGraph.RaiseU('The payload should be a JSON object');
  if _SafeObject(aRun.RunInput, given) then
    for i := 0 to given^.Count - 1 do
      TDocVariantData(aRun.Output).AddOrUpdateValue(given^.Names[i],
        given^.Values[i]);
end;

function TriggerFires(aRun: TNodeRun): boolean;
var
  fired: RawUtf8;
begin
  fired := _Safe(aRun.RunInput)^.U[TRIGGER_MEMBER];
  result := (fired = '') or
            (fired = aRun.NodeId);
  if result then
    exit;
  aRun.Route := 'none';
  SetVariantNull(aRun.Output);
end;

function ScheduleDue(const aParams: variant; aLast, aNow: TDateTime;
  aNowUtc: TDateTime): boolean;
const
  WEEK: array[1..7] of RawUtf8 = (
    'sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat');
var
  at, every, each, zone, only, day: RawUtf8;
  p: PUtf8Char;
  h, m, err: integer;
  seconds, offset: double;
  moment, shift: TDateTime;
  found: boolean;
begin
  result := false;
  at := TrimU(_Safe(aParams)^.U['at']);
  if at <> '' then
  begin
    p := pointer(at);
    h := GetNextItemCardinal(p, ':');
    if p = nil then
      exit;
    m := GetNextItemCardinal(p, ':');
    if (h > 23) or
       (m > 59) then
      exit;
    // the same moment, on the clock of another place
    zone := TrimU(_Safe(aParams)^.U['utcOffset']);
    if zone <> '' then
    begin
      if zone[1] = '+' then
        delete(zone, 1, 1);
      offset := GetExtended(pointer(zone), err);
      if (err <> 0) or
         (offset < -12) or
         (offset > 14) then
        exit;
      if aNowUtc = 0 then
        aNowUtc := aNow - (Now - NowUtc);
      shift := aNowUtc + offset / 24 - aNow;
      aNow := aNow + shift;
      aLast := aLast + shift;
    end;
    only := LowerCase(TrimU(_Safe(aParams)^.U['days']));
    if only <> '' then
    begin
      found := false;
      p := pointer(only);
      while p <> nil do
      begin
        day := TrimU(GetNextItem(p, ','));
        if (copy(day, 1, 3) = WEEK[DayOfWeek(aNow)]) or
           ((day = 'weekdays') and
            (DayOfWeek(aNow) in [2 .. 6])) or
           ((day = 'weekends') and
            (DayOfWeek(aNow) in [1, 7])) then
          found := true;
      end;
      if not found then
        exit;
    end;
    moment := Trunc(aNow) + EncodeTime(h, m, 0, 0);
    // not hours later: after a sleep, or once the time was changed
    result := (aNow >= moment) and
              (aNow - moment <= SCHEDULE_LATE) and
              (aLast < moment);
    exit;
  end;
  every := TrimU(_Safe(aParams)^.U['every']);
  if every = '' then
    every := '15';
  seconds := GetExtended(pointer(every));
  each := _Safe(aParams)^.U['unit'];
  if each = 'seconds' then
    // as written
  else if each = 'hours' then
    seconds := seconds * 3600
  else if each = 'days' then
    seconds := seconds * 86400
  else
    seconds := seconds * 60;
  if seconds < 1 then
    exit;
  // a clock which was set back starts again from now
  result := (aNow < aLast) or
            ((aNow - aLast) * 86400 >= seconds - 0.01);
end;

function WebhookPath(const aParams: variant): RawUtf8;
begin
  result := TrimU(_Safe(aParams)^.U['path']);
  while (result <> '') and
        (result[1] = '/') do
    delete(result, 1, 1);
  while (result <> '') and
        (result[length(result)] = '/') do
    SetLength(result, length(result) - 1);
end;

procedure GiveRunInput(aRun: TNodeRun);
begin
  if not TriggerFires(aRun) then
    exit;
  if _Safe(aRun.RunInput)^.IsObject then
    aRun.Output := aRun.RunInput
  else
    aRun.Output := _ObjFast([]);
end;


{ TScheduleTriggerNode }

constructor TScheduleTriggerNode.Create;
begin
  inherited Create('trigger.schedule', 'Schedule',
    'Starts every so often, or every day at a time', 'Triggers',
    'alarm-symbolic', 'green');
  fInfo.Harmless := true;
  Help([
    'Starts its graph by itself, when the graph is active: every so many seconds, minutes, hours or days, or every day at a time (HH:MM), which then replaces the interval.',
    '',
    '"Only on" keeps a daily time to some days: mon,tue,wed.. or weekdays, weekends. "Hours from UTC" gives the time of another place; it does not follow summer time.',
    '',
    'Nothing starts while the program or the server is not running.']);
  AddOutput('out', 'Start');
  AddField('every', 'Every', nfNumber, '15');
  AddField('unit', 'Unit', nfChoice, 'minutes', 'seconds,minutes,hours,days');
  AddField('at', 'Or every day at (HH:MM)');
  AddField('days', 'Only on (mon,tue.., weekdays)');
  AddField('utcOffset', 'Hours from UTC (empty: here)');
end;

procedure TScheduleTriggerNode.Execute(aRun: TNodeRun);
begin
  GiveRunInput(aRun);
end;


{ TWebhookTriggerNode }

constructor TWebhookTriggerNode.Create;
begin
  inherited Create('trigger.webhook', 'Webhook',
    'Starts when its address is called', 'Triggers',
    'network-receive-symbolic', 'green');
  fInfo.Harmless := true;
  Help([
    'Starts its graph when its address is called, when the graph is active. What the caller sent is given to the graph.',
    '',
    'Path is the end of the address. With a secret, the caller has to prove it knows it, in a header or by a signature of what it sends: a call without it starts nothing. Without a secret, anyone who knows the address starts the graph.']);
  When('secret!=', ['check']);
  AddOutput('out', 'Request');
  AddField('path', 'Path');
  AddField('secret', 'Secret name', nfSecret);
  AddField('check', 'The caller sends', nfChoice, WEBHOOK_HEADER,
    WEBHOOK_HEADER + ',' + WEBHOOK_SIGNATURE);
  Required(['path']);
end;

procedure TWebhookTriggerNode.Execute(aRun: TNodeRun);
begin
  GiveRunInput(aRun);
end;

end.
