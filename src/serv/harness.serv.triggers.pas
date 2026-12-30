/// start the active graphs from their triggers
// - part of the harness2-pascal project
unit harness.serv.triggers;

{
  *****************************************************************************

    A graph is started by its triggers once it is active.

    A schedule which was missed, because the process was not running or the
    previous run of the same trigger was not finished, is not caught up.

    Webhooks listen on this machine only, unless another address is given:
    anyone who can reach the address can start a graph, so a graph which is
    reached from another machine should have a secret.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.buffers,
  mormot.core.datetime,
  mormot.core.data,
  mormot.core.variants,
  mormot.crypt.core,
  mormot.net.http,
  mormot.net.server,
  harness.dom.graph,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.dom.graph.store,
  harness.app.nodes.trigger,
  harness.serv.graph.api;

const
  /// the address of this machine for itself
  WEBHOOK_LOCAL = '127.0.0.1';
  /// every address of this machine
  WEBHOOK_ALL = '0.0.0.0';
  /// how many keys of requests are remembered, until the process ends
  KEPT_KEYS = 500;
  /// how many identifiers a IPollTrigger node remembers
  POLL_KNOWN = 1000;
  /// the header which says that a request was already sent
  WEBHOOK_KEY_HEADER = 'Idempotency-Key';
  /// the header which carries the secret of a webhook
  WEBHOOK_SECRET_HEADER = 'X-Webhook-Secret';

type
  TTriggerSlot = record
    Key: RawUtf8;
    Last: TDateTime;
    /// what it was asked: counted again from now when this changes
    Params: RawUtf8;
    Run: Int64;
    Seen: boolean;
  end;

  TPollSlot = record
    Key: RawUtf8;
    /// what it was asked: started again from scratch when this changes
    Params: RawUtf8;
    Next: TDateTime;
    Asked: TDateTime;
    /// the identifiers which were already there
    Known: TRawUtf8DynArray;
    Primed: boolean;
    Seen: boolean;
    Error: RawUtf8;
  end;

  /// fires the schedules, the webhooks and the questions of the active graphs
  TGraphTriggers = class
  protected
    fService: IGraphService;
    fGraphs: IGraphRepository;
    fSecrets: ISecretStore;
    fLock: TOSLock;
    fSlots: array of TTriggerSlot;
    fKeys: TRawUtf8DynArray;
    fKeyRuns: TInt64DynArray;
    fNeedSecret: boolean;
    fMaxActive: integer;
    fThread: TThread;
    fServer: THttpServer;
    fFired: integer;
    fMaxBody: integer;
    fKinds: TNodeRegistry;
    fPollLock: TOSLock;
    fPolls: array of TPollSlot;
    fPollThread: TThread;
    function Slot(const aKey: RawUtf8): PtrInt;
    function PollSlot(const aKey: RawUtf8): PtrInt;
    function OnRequest(Ctxt: THttpServerRequestAbstract): cardinal;
    procedure SetMaxBody(aValue: integer);
  public
    /// aSecrets is where the secrets of the webhooks are read
    constructor Create(const aService: IGraphService;
      const aGraphs: IGraphRepository; const aSecrets: ISecretStore); reintroduce;
    destructor Destroy; override;
    /// start what is due at this local time, and return how many runs
    // - called every second once StartSchedules was called
    function Tick(aNow: TDateTime): integer;
    /// ask the IPollTrigger nodes which are due, and start one run for each
    // item which was not there the time before - return how many runs
    // - what is there the first time starts nothing, and neither does what
    // came while the process was not running
    // - called every second once StartSchedules was called, if Kinds is set
    function PollTick(aNow: TDateTime): integer;
    /// what the IPollTrigger nodes of a graph say of themselves: see
    // IGraphService.TriggerStates
    function States(const aGraph: RawUtf8): variant;
    /// why the last question of a node failed - '' if it was answered
    function PollError(const aGraph, aNode: RawUtf8): RawUtf8;
    procedure StartSchedules;
    /// listen for POST or GET on /hook/<graph>/<path of its webhook node>
    // - aAddress is WEBHOOK_LOCAL by default, WEBHOOK_ALL, or one address of
    // this machine
    // - the answer is 202 with {"run":..}, the graph being executed later
    procedure StartWebhooks(aPort: integer;
      const aAddress: RawUtf8 = WEBHOOK_LOCAL);
    /// where the kinds of the nodes are: needed by the IPollTrigger nodes
    // - not owned
    property Kinds: TNodeRegistry
      read fKinds write fKinds;
    /// how many runs were started
    property Fired: integer
      read fFired;
    /// a larger request is refused - one megabyte by default
    /// refuse a webhook which has no secret - set when listening out of
    // this machine
    property NeedSecret: boolean
      read fNeedSecret write fNeedSecret;
    /// answer 429 when this many runs are not finished - 50 by default
    property MaxActive: integer
      read fMaxActive write fMaxActive;
    property MaxBody: integer
      read fMaxBody write SetMaxBody;
  end;


implementation

type
  TTickThread = class(TThread)
  protected
    fOwner: TGraphTriggers;
    procedure Execute; override;
  end;

procedure TTickThread.Execute;
var
  i: integer;
begin
  while not Terminated do
  begin
    try
      fOwner.Tick(Now);
    except
      // a graph which can not be read should not stop the others
    end;
    for i := 1 to 10 do
      if not Terminated then
        SleepHiRes(100);
  end;
end;

type
  TPollThread = class(TThread)
  protected
    fOwner: TGraphTriggers;
    procedure Execute; override;
  end;

procedure TPollThread.Execute;
var
  i: integer;
begin
  while not Terminated do
  begin
    try
      fOwner.PollTick(Now);
    except
      // a graph which can not be read should not stop the others
    end;
    for i := 1 to 10 do
      if not Terminated then
        SleepHiRes(100);
  end;
end;

function SameSecret(const a, b: RawUtf8): boolean;
var
  i: PtrInt;
  diff: integer;
begin
  // the time taken does not tell how many characters are right
  diff := length(a) xor length(b);
  for i := 1 to length(a) do
    if i <= length(b) then
      diff := diff or (ord(a[i]) xor ord(b[i]));
  result := diff = 0;
end;


{ TGraphTriggers }

constructor TGraphTriggers.Create(const aService: IGraphService;
  const aGraphs: IGraphRepository; const aSecrets: ISecretStore);
begin
  inherited Create;
  fLock.Init;
  fPollLock.Init;
  fService := aService;
  fGraphs := aGraphs;
  fSecrets := aSecrets;
  fMaxBody := 1 shl 20;
  fMaxActive := 50;
end;

destructor TGraphTriggers.Destroy;
begin
  if fThread <> nil then
  begin
    fThread.Terminate;
    fThread.WaitFor;
    fThread.Free;
  end;
  if fPollThread <> nil then
  begin
    fPollThread.Terminate;
    fPollThread.WaitFor;
    fPollThread.Free;
  end;
  fServer.Free;
  fPollLock.Done;
  fLock.Done;
  inherited Destroy;
end;

function TGraphTriggers.Slot(const aKey: RawUtf8): PtrInt;
begin
  for result := 0 to high(fSlots) do
    if fSlots[result].Key = aKey then
      exit;
  result := length(fSlots);
  SetLength(fSlots, result + 1);
  fSlots[result].Key := aKey;
end;

function TGraphTriggers.Tick(aNow: TDateTime): integer;
var
  graphs: TOrmGraphObjArray;
  def: TGraphDef;
  key: RawUtf8;
  g, i, s, n: PtrInt;
begin
  result := 0;
  graphs := fGraphs.Graphs({activeonly=}true);
  def := TGraphDef.Create;
  fLock.Lock;
  try
    for s := 0 to high(fSlots) do
      fSlots[s].Seen := false;
    for g := 0 to high(graphs) do
    begin
      try
        def.FromJson(graphs[g].Definition);
      except
        continue;
      end;
      for i := 0 to high(def.Nodes) do
        if (def.Nodes[i].Kind = 'trigger.schedule') and
           not IdemPropNameU(NodeSetting(def.Nodes[i], SETTING_DISABLED),
             'true') then
        begin
          FormatUtf8('%/%', [graphs[g].Name, def.Nodes[i].Id], key);
          s := Slot(key);
          fSlots[s].Seen := true;
          if (fSlots[s].Last = 0) or
             (fSlots[s].Params <> VariantSaveJson(def.Nodes[i].Params)) then
          begin
            fSlots[s].Params := VariantSaveJson(def.Nodes[i].Params);
            // counted from now: what was due before is not caught up
            fSlots[s].Last := aNow;
            continue;
          end;
          if not ScheduleDue(def.Nodes[i].Params, fSlots[s].Last, aNow) then
            continue;
          fSlots[s].Last := aNow;
          try
            // its previous run is not finished: this time is skipped
            if (fSlots[s].Run <> 0) and
               (_Safe(fService.Run(fSlots[s].Run))^.U['state'] = 'running') then
              continue;
            fSlots[s].Run := fService.Start(graphs[g].Name, _ObjFast([
              TRIGGER_MEMBER, def.Nodes[i].Id,
              'firedAt', DateTimeToIso8601Text(aNow)]), 0);
            inc(result);
            inc(fFired);
          except
            // an invalid graph is not started
          end;
        end;
    end;
    // a trigger which is not active any more starts again from scratch
    n := 0;
    for s := 0 to high(fSlots) do
      if fSlots[s].Seen then
      begin
        if n <> s then
          fSlots[n] := fSlots[s];
        inc(n);
      end;
    SetLength(fSlots, n);
  finally
    fLock.UnLock;
    def.Free;
    ObjArrayClear(graphs);
  end;
end;

function TGraphTriggers.PollSlot(const aKey: RawUtf8): PtrInt;
begin
  for result := 0 to high(fPolls) do
    if fPolls[result].Key = aKey then
      exit;
  result := length(fPolls);
  SetLength(fPolls, result + 1);
  fPolls[result].Key := aKey;
end;

function TGraphTriggers.PollError(const aGraph, aNode: RawUtf8): RawUtf8;
var
  s: PtrInt;
begin
  result := '';
  fPollLock.Lock;
  try
    for s := 0 to high(fPolls) do
      if fPolls[s].Key = aGraph + '/' + aNode then
        result := fPolls[s].Error;
  finally
    fPollLock.UnLock;
  end;
end;

function TGraphTriggers.States(const aGraph: RawUtf8): variant;
var
  s: PtrInt;
  prefix: RawUtf8;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  prefix := aGraph + '/';
  fPollLock.Lock;
  try
    for s := 0 to high(fPolls) do
      if (length(fPolls[s].Key) > length(prefix)) and
         (copy(fPolls[s].Key, 1, length(prefix)) = prefix) then
        TDocVariantData(result).AddItem(_ObjFast([
          'node', copy(fPolls[s].Key, length(prefix) + 1, maxInt),
          'askedAt', DateTimeToIso8601Text(fPolls[s].Asked),
          'error', fPolls[s].Error,
          'ready', fPolls[s].Primed]));
  finally
    fPollLock.UnLock;
  end;
end;

function TGraphTriggers.PollTick(aNow: TDateTime): integer;
var
  graphs: TOrmGraphObjArray;
  def: TGraphDef;
  kind: INodeKind;
  poll: IPollTrigger;
  creds: ICredentialStore;
  key, params, id, stored: RawUtf8;
  items, state: variant;
  fresh, changed: boolean;
  list: PDocVariantData;
  g, i, s, n, k: PtrInt;

  procedure Know(const aId: RawUtf8);
  begin
    if (aId = '') or
       (FindRawUtf8(fPolls[s].Known, aId) >= 0) then
      exit;
    if length(fPolls[s].Known) >= POLL_KNOWN then
      DeleteRawUtf8(fPolls[s].Known, 0);
    AddRawUtf8(fPolls[s].Known, aId);
    changed := true;
  end;

  procedure Remember;
  var
    known: variant;
  begin
    // a failure to store only costs what a restart would have caught up
    try
      TDocVariantData(known).InitArrayFrom(fPolls[s].Known, JSON_FAST);
      fGraphs.SaveTriggerState(fPolls[s].Key, VariantSaveJson(_ObjFast([
        'params', fPolls[s].Params,
        'known', known])));
    except
    end;
  end;

begin
  result := 0;
  if fKinds = nil then
    exit;
  creds := nil;
  if fSecrets <> nil then
    Supports(fSecrets, ICredentialStore, creds);
  graphs := fGraphs.Graphs({activeonly=}true);
  def := TGraphDef.Create;
  // not the lock of the schedules: a server may take its time to answer
  fPollLock.Lock;
  try
    for s := 0 to high(fPolls) do
      fPolls[s].Seen := false;
    for g := 0 to high(graphs) do
    begin
      try
        def.FromJson(graphs[g].Definition);
      except
        continue;
      end;
      for i := 0 to high(def.Nodes) do
      begin
        if IdemPropNameU(NodeSetting(def.Nodes[i], SETTING_DISABLED), 'true') then
          continue;
        kind := fKinds.Find(def.Nodes[i].Kind);
        if (kind = nil) or
           not Supports(kind, IPollTrigger, poll) then
          continue;
        FormatUtf8('%/%', [graphs[g].Name, def.Nodes[i].Id], key);
        s := PollSlot(key);
        fPolls[s].Seen := true;
        params := VariantSaveJson(def.Nodes[i].Params);
        if fPolls[s].Params <> params then
        begin
          // another question: what it finds the first time starts nothing
          fresh := fPolls[s].Params = '';
          fPolls[s].Params := params;
          fPolls[s].Primed := false;
          fPolls[s].Known := nil;
          fPolls[s].Next := 0;
          // unless it is the question of a previous process: what came
          // since then is new
          if fresh and
             fGraphs.LoadTriggerState(key, stored) and
             (_Safe(_JsonFast(stored))^.U['params'] = params) then
          begin
            state := _JsonFast(stored);
            _Safe(state)^.A['known']^.ToRawUtf8DynArray(fPolls[s].Known);
            fPolls[s].Primed := true;
          end;
        end;
        // half a second early is not waited for another second
        if aNow + 0.5 / SecsPerDay < fPolls[s].Next then
          continue;
        fPolls[s].Next := aNow + poll.PollEvery(def.Nodes[i].Params) / SecsPerDay;
        fPolls[s].Asked := aNow;
        try
          items := poll.Poll(def.Nodes[i].Params, creds);
          fPolls[s].Error := '';
        except
          on E: Exception do
          begin
            // asked again the next time
            StringToUtf8(E.Message, fPolls[s].Error);
            continue;
          end;
        end;
        list := _Safe(items);
        changed := false;
        if not fPolls[s].Primed then
        begin
          for k := 0 to list^.Count - 1 do
            Know(_Safe(list^.Values[k])^.U['id']);
          fPolls[s].Primed := true;
          Remember;
          continue;
        end;
        // the oldest first
        for k := list^.Count - 1 downto 0 do
        begin
          id := _Safe(list^.Values[k])^.U['id'];
          if (id = '') or
             (FindRawUtf8(fPolls[s].Known, id) >= 0) then
            continue;
          // too many runs are not finished: it is found again the next time
          if (fMaxActive > 0) and
             (length(fService.Active) >= fMaxActive) then
            break;
          Know(id);
          try
            fService.Start(graphs[g].Name, _ObjFast([
              TRIGGER_MEMBER, def.Nodes[i].Id,
              POLL_ITEM, list^.Values[k],
              'firedAt', DateTimeToIso8601Text(aNow)]), 0);
            inc(result);
            LockedInc32(@fFired);
          except
            // an invalid graph is not started
          end;
        end;
        if changed then
          Remember;
      end;
    end;
    n := 0;
    for s := 0 to high(fPolls) do
      if not fPolls[s].Seen then
        // not asked any more: what it finds the next time starts nothing
        try
          fGraphs.SaveTriggerState(fPolls[s].Key, '');
        except
        end
      else
      begin
        if n <> s then
          fPolls[n] := fPolls[s];
        inc(n);
      end;
    SetLength(fPolls, n);
  finally
    fPollLock.UnLock;
    def.Free;
    ObjArrayClear(graphs);
  end;
end;

procedure TGraphTriggers.StartSchedules;
begin
  if fThread <> nil then
    exit;
  fThread := TTickThread.Create({suspended=}true);
  TTickThread(fThread).fOwner := self;
  fThread.Start;
  fPollThread := TPollThread.Create({suspended=}true);
  TPollThread(fPollThread).fOwner := self;
  fPollThread.Start;
end;

procedure TGraphTriggers.SetMaxBody(aValue: integer);
begin
  fMaxBody := aValue;
  if fServer <> nil then
    fServer.MaximumAllowedContentLength := aValue;
end;

procedure TGraphTriggers.StartWebhooks(aPort: integer; const aAddress: RawUtf8);
var
  address: RawUtf8;
begin
  if fServer <> nil then
    exit;
  address := aAddress;
  if address = '' then
    address := WEBHOOK_LOCAL;
  // out of this machine, a webhook without a secret is open to everyone
  if (address <> WEBHOOK_LOCAL) and
     (address <> 'localhost') and
     (address <> '::1') then
    fNeedSecret := true;
  fServer := THttpServer.Create(FormatUtf8('%:%', [address, aPort]), nil, nil,
    'harness', 4);
  try
    // refused while it is received, not once it is in memory
    fServer.MaximumAllowedContentLength := fMaxBody;
    fServer.OnRequest := OnRequest;
    fServer.WaitStarted;
  except
    // another port can then be tried
    FreeAndNil(fServer);
    raise;
  end;
end;

function TGraphTriggers.OnRequest(Ctxt: THttpServerRequestAbstract): cardinal;
var
  url, query, graph, path, json, expected, given: RawUtf8;
  secret: SpiUtf8;
  digest: TSha256Digest;
  def: TGraphDef;
  graphs: TOrmGraphObjArray;
  body, input: variant;
  p: PUtf8Char;
  g, i, node: PtrInt;
  run: Int64;
begin
  result := HTTP_NOTFOUND;
  url := Ctxt.Url;
  i := PosExChar('?', url);
  query := '';
  if i > 0 then
  begin
    query := copy(url, i + 1, maxInt);
    SetLength(url, i - 1);
  end;
  if not IdemPChar(pointer(url), '/HOOK/') then
    exit;
  p := PUtf8Char(pointer(url)) + 6;
  GetNextItem(p, '/', graph);
  path := '';
  if p <> nil then
    path := p;
  graph := UrlDecode(graph);
  path := UrlDecode(path);
  // a link or a form of a web page can not start a graph
  if not IdemPropNameU(Ctxt.Method, 'POST') then
  begin
    result := HTTP_NOTALLOWED;
    exit;
  end;
  given := '';
  FindNameValue(Ctxt.InHeaders, 'ORIGIN:', given);
  if TrimU(given) <> '' then
  begin
    // only a browser says where its page comes from
    result := HTTP_FORBIDDEN;
    exit;
  end;
  while (path <> '') and
        (path[length(path)] = '/') do
    SetLength(path, length(path) - 1);
  if length(Ctxt.InContent) > fMaxBody then
  begin
    result := HTTP_PAYLOADTOOLARGE;
    exit;
  end;
  json := '';
  graphs := fGraphs.Graphs({activeonly=}true);
  try
    for g := 0 to high(graphs) do
      if graphs[g].Name = graph then
        json := graphs[g].Definition;
  finally
    ObjArrayClear(graphs);
  end;
  if json = '' then
    exit;
  def := TGraphDef.Create;
  try
    try
      def.FromJson(json);
      node := -1;
      for i := 0 to high(def.Nodes) do
        if (def.Nodes[i].Kind = 'trigger.webhook') and
           not IdemPropNameU(NodeSetting(def.Nodes[i], SETTING_DISABLED),
             'true') and
           (WebhookPath(def.Nodes[i].Params) = path) then
          node := i;
      if node < 0 then
        exit;
      expected := TrimU(_Safe(def.Nodes[node].Params)^.U['secret']);
      if (expected = '') and
         fNeedSecret then
      begin
        result := HTTP_FORBIDDEN;
        exit;
      end;
      if expected <> '' then
      begin
        // a secret which can not be read, or is void, refuses everyone
        result := HTTP_FORBIDDEN;
        if (fSecrets = nil) or
           not fSecrets.Get(expected, secret) or
           (secret = '') then
          exit;
        // only its line of the headers
        given := '';
        if IdemPropNameU(TrimU(_Safe(def.Nodes[node].Params)^.U['check']),
             WEBHOOK_SIGNATURE) then
        begin
          // of the bytes which were received, before anything reads them
          FindNameValue(Ctxt.InHeaders, 'X-HUB-SIGNATURE-256:', given);
          HmacSha256(secret, Ctxt.InContent, digest);
          if not SameSecret(LowerCaseU(TrimU(given)),
               'sha256=' + Sha256DigestToString(digest)) then
            exit;
        end
        else
        begin
          FindNameValue(Ctxt.InHeaders, 'X-WEBHOOK-SECRET:', given);
          given := TrimU(given);
          if not SameSecret(given, secret) then
            exit;
        end;
      end;
      body := _Json(Ctxt.InContent, JSON_FAST_FLOAT);
      if not _Safe(body)^.IsObject and
         not _Safe(body)^.IsArray then
        RawUtf8ToVariant(Ctxt.InContent, body);
      input := _ObjFast([
        TRIGGER_MEMBER, def.Nodes[node].Id,
        'method', Ctxt.Method,
        'path', path,
        'query', query,
        'body', body]);
      // a caller which sends the same key again gets the same run
      given := '';
      FindNameValue(Ctxt.InHeaders, 'IDEMPOTENCY-KEY:', given);
      given := TrimU(given);
      if given <> '' then
      begin
        given := graph + '/' + given;
        fLock.Lock;
        try
          i := FindRawUtf8(fKeys, given);
          if i >= 0 then
          begin
            if fKeyRuns[i] = 0 then
              // the same request is being started
              result := HTTP_CONFLICT
            else
            begin
              Ctxt.OutContent := FormatUtf8('{"run":%,"duplicate":true}',
                [fKeyRuns[i]]);
              Ctxt.OutContentType := JSON_CONTENT_TYPE;
              result := HTTP_SUCCESS;
            end;
            exit;
          end;
          // kept before the run starts: the same request sent at the same
          // time finds it
          if length(fKeys) >= KEPT_KEYS then
          begin
            DeleteRawUtf8(fKeys, 0);
            DeleteInt64(fKeyRuns, 0);
          end;
          AddRawUtf8(fKeys, given);
          AddInt64(fKeyRuns, 0);
        finally
          fLock.UnLock;
        end;
      end;
      run := 0;
      try
        if (fMaxActive > 0) and
           (length(fService.Active) >= fMaxActive) then
        begin
          result := 429;
          exit;
        end;
        run := fService.Start(graph, input, 0);
        LockedInc32(@fFired);
      finally
        if given <> '' then
        begin
          fLock.Lock;
          try
            i := FindRawUtf8(fKeys, given);
            if i >= 0 then
              if run <> 0 then
                fKeyRuns[i] := run
              else
              begin
                // not started: it may be sent again
                DeleteRawUtf8(fKeys, i);
                DeleteInt64(fKeyRuns, i);
              end;
          finally
            fLock.UnLock;
          end;
        end;
      end;
      Ctxt.OutContent := FormatUtf8('{"run":%}', [run]);
      Ctxt.OutContentType := JSON_CONTENT_TYPE;
      result := HTTP_ACCEPTED;
    except
      // what went wrong is not told to the caller
      result := HTTP_SERVERERROR;
    end;
  finally
    def.Free;
  end;
end;

end.
