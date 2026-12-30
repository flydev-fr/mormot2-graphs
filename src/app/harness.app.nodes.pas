/// the kinds of nodes which need no connector
// - part of the harness2-pascal project
unit harness.app.nodes;

{
  *****************************************************************************

    - trigger.manual: where a graph started by a user begins
    - http.request: call a server
    - agent: a model working on a prompt, and optionally on some stored files
    - condition: follow its "true" or its "false" output
    - compose: build a text or a JSON value from a template
    - gmail: send, search or read the mails of a Google account
    - trigger.gmail: where a graph started by a new mail begins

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
  mormot.core.buffers,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.orm.core,
  mormot.ai.llm,
  mormot.ai.agent,
  harness.dom.agent,
  harness.dom.bench,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.tools,
  harness.app.flow,
  harness.app.stage;

type
  /// trigger.manual
  // - its output is its "payload" parameter, a JSON object, where the members
  // of the value given at start are added or replaced
  TManualTriggerNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// http.request
  // - its output is {"status":200,"body":...,"headers":"..."}, where body is
  // the parsed JSON, or the text if it is not JSON
  // - with the oauth2 authentication, a token is asked to tokenUrl from a
  // refresh token, or from the client alone, and kept until it expires
  // - with the credential authentication, a stored credential says how: its
  // token is asked in the same way, and a refresh token which its server
  // replaces is stored back
  THttpRequestNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
    fTokenLock: TLightLock;
    fTokens: array of record
      Key: RawUtf8;
      Token: SpiUtf8;
      Expires: Int64;
    end;
    fRenewLock: TOSLock;
    function Cached(const aKey: RawUtf8; out aToken: SpiUtf8): boolean;
    procedure Keep(const aKey: RawUtf8; const aToken: SpiUtf8; aLife: Int64);
    function AskToken(const aUrl, aId, aScope: RawUtf8;
      const aSecret, aRefresh: SpiUtf8; out aLife: Int64;
      out aRenewed: SpiUtf8): SpiUtf8;
    function Token(aRun: TNodeRun; aFresh: boolean): SpiUtf8;
  public
    constructor Create(const aHttp: IHttpPort); reintroduce;
    destructor Destroy; override;
    /// the token of an oauth2 credential: kept, or asked to its server
    // - aStale is a token which was refused: another one is asked
    function CredentialToken(const aStore: ICredentialStore; const aName: RawUtf8;
      const aFields: variant; const aStale: SpiUtf8): SpiUtf8;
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

  /// agent
  // - its output is {"answer":"...","tree":"...","session":123}
  // - its "files" input is the hash of some stored files, or the output of
  // another agent
  /// who opens the tools of a server for an agent
  // - aTools are the only ones the agent may call, separated by commas
  TOnAgentTools = function(const aStore: ICredentialStore;
    const aUrl, aCredential, aTools, aProtocol: RawUtf8): ILlmToolbox of object;
  /// who runs an agent through a program: as TCliPrograms.Proposer
  TOnAgentProgram = function(const aProgram, aModel, aAccount: RawUtf8;
    aMaxUsd: double; const aMcpUrl, aMcpTools: RawUtf8): IProposer of object;
  /// who makes the client of a provider of models: 'openai' for any
  // compatible server, or 'anthropic' - aUrl is '' for the official one
  TOnAgentClient = function(const aKind, aUrl: RawUtf8;
    const aKey: SpiUtf8): ILlmClient of object;
  /// who names the model files of this computer
  TOnAgentModels = function: TRawUtf8DynArray of object;
  /// who says which tools a server has: as IFieldChoices.Choices
  TOnAgentChoices = function(const aField: RawUtf8; const aParams: variant;
    const aCredentials: ICredentialStore): variant of object;

  TAgentNode = class(TNodeKind, IFieldChoices)
  protected
    fStage: TAgentStage;
    fOnTools: TOnAgentTools;
    fOnChoices: TOnAgentChoices;
    fOnProgram: TOnAgentProgram;
    fOnClient: TOnAgentClient;
    fOnModels: TOnAgentModels;
  public
    /// aStage is not owned
    constructor Create(aStage: TAgentStage); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
    // IFieldChoices methods
    /// the tools of the server, for the "mcpTools" field
    function Choices(const aField: RawUtf8; const aParams: variant;
      const aCredentials: ICredentialStore): variant;
    /// set by who knows the Model Context Protocol - without it, an agent
    // which names a server fails
    property OnTools: TOnAgentTools
      read fOnTools write fOnTools;
    property OnChoices: TOnAgentChoices
      read fOnChoices write fOnChoices;
    /// set by who can run programs - without it, an agent which names one
    // fails
    property OnProgram: TOnAgentProgram
      read fOnProgram write fOnProgram;
    /// set by who can reach providers - without it, an agent which names
    // one fails
    property OnClient: TOnAgentClient
      read fOnClient write fOnClient;
    /// e.g. TNativeModels.Names: what the editor offers as models of this
    // computer
    property OnModels: TOnAgentModels
      read fOnModels write fOnModels;
  end;

  /// condition
  // - its output is its input, sent to "true" or to "false"
  TConditionNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// compose
  // - its output is its "value" parameter: the parsed JSON if it is an object
  // or an array, or the text
  TComposeNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// switch: follow the output of the first case equal to its value
  TSwitchNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// wait: give its input after some seconds
  // - the wait starts again if the process is restarted meanwhile
  TWaitNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// merge: one value from the values of all its links
  TMergeNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// map: one value built for each item of an array
  // - {{item}} and {{index}} are known in its "each" parameter
  TMapNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// filter: the items of an array which match a condition
  TFilterNode = class(TNodeKind)
  public
    constructor Create; reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// stop: end its branch quietly, or fail the run with a message
  TStopNode = class(TNodeKind)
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

type
  /// email.send
  TEmailNode = class(TNodeKind)
  protected
    fMail: IMailPort;
  public
    constructor Create(const aMail: IMailPort); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// file.read: the text of a file of the folder given to the graphs
  TFileReadNode = class(TNodeKind)
  protected
    fRoot: TFileName;
  public
    constructor Create(const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// file.write: write or append a text to a file of this folder
  TFileWriteNode = class(TNodeKind)
  protected
    fRoot: TFileName;
  public
    constructor Create(const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

  /// speech
  // - asks a server of the OpenAI form (POST /v1/audio/speech) to say a text,
  // and writes the sound into the folder of the graphs
  // - gives {"path":"..","bytes":123,"type":"audio/wav"}
  TSpeechNode = class(TNodeKind)
  protected
    fHttp: IHttpPort;
    fRoot: TFileName;
  public
    constructor Create(const aHttp: IHttpPort;
      const aRoot: TFileName); reintroduce;
    procedure Execute(aRun: TNodeRun); override;
  end;

const
  /// speech refuses a longer text
  SPEECH_TEXT_MAX = 20000;
  /// file.read refuses a larger file
  FILE_NODE_MAX = 4 shl 20;

/// the file of a path written in a node - raise EGraph if it could be out of
// aRoot: no drive, no leading slash, no ".."
// - a link which is already in aRoot is followed: this folder should only
// have what the graphs may read and write
function GraphFileName(const aRoot: TFileName; const aPath: RawUtf8): TFileName;

/// register the kinds which need a port or a folder
// - aMail may be nil, and aFilesRoot may be '': their kinds are then not
// available
// - with aHttp and a folder, a text can be said into a file
procedure RegisterPortNodes(aRegistry: TNodeRegistry; const aMail: IMailPort;
  const aFilesRoot: TFileName; const aHttp: IHttpPort = nil);

/// compare two texts as the condition node does
// - raise EGraph on unknown operator
function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;

/// register the kinds of this unit
// - aHttp or aStage may be nil: their kind is then not available
// - aPrograms lets the agent kind run through a program
// - aClients lets an agent node name its own provider of models
procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage; const aPrograms: TOnAgentProgram = nil;
  const aClients: TOnAgentClient = nil; const aModels: TOnAgentModels = nil);


implementation

uses
  harness.app.mcp;

const
  OPERATORS: RawUtf8 = 'equals,differs,contains,starts with,ends with,is empty,' +
    'is not empty,greater than,less than';

procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage; const aPrograms: TOnAgentProgram;
  const aClients: TOnAgentClient; const aModels: TOnAgentModels);
var
  http: THttpRequestNode;
  mail: TGmailNode;
  agent: TAgentNode;
  mcp: TMcpNode;
begin
  mail := nil;
  agent := nil;
  aRegistry.Register(TManualTriggerNode.Create);
  if aHttp <> nil then
  begin
    http := THttpRequestNode.Create(aHttp);
    aRegistry.Register(http);
    mail := TGmailNode.Create(aHttp, http);
    aRegistry.Register(mail);
  end;
  if aStage <> nil then
  begin
    agent := TAgentNode.Create(aStage);
    agent.OnProgram := aPrograms;
    agent.OnClient := aClients;
    agent.OnModels := aModels;
    aRegistry.Register(agent);
  end;
  aRegistry.Register(TConditionNode.Create);
  aRegistry.Register(TComposeNode.Create);
  aRegistry.Register(TSwitchNode.Create);
  aRegistry.Register(TMergeNode.Create);
  aRegistry.Register(TMapNode.Create);
  aRegistry.Register(TFilterNode.Create);
  aRegistry.Register(TWaitNode.Create);
  aRegistry.Register(TStopNode.Create);
  aRegistry.Register(TScheduleTriggerNode.Create);
  aRegistry.Register(TWebhookTriggerNode.Create);
  if mail <> nil then
  begin
    aRegistry.Register(TGmailTriggerNode.Create(mail));
    mcp := TMcpNode.Create(aHttp, http);
    aRegistry.Register(mcp);
    if agent <> nil then
    begin
      // both live as long as the registry
      agent.OnTools := mcp.Toolbox;
      agent.OnChoices := mcp.Choices;
    end;
  end;
end;

function ConditionMatch(const aValue, aOperator, aOperand: RawUtf8): boolean;
var
  a, b: double;
  e1, e2: integer;
  cmp: integer;
begin
  case FindCsvIndex(pointer(OPERATORS), aOperator) of
    0:
      result := aValue = aOperand;
    1:
      result := aValue <> aOperand;
    2:
      result := (aOperand <> '') and
                (PosEx(aOperand, aValue) > 0);
    3:
      result := (aOperand <> '') and
                (copy(aValue, 1, length(aOperand)) = aOperand);
    4:
      result := (aOperand <> '') and
                (length(aValue) >= length(aOperand)) and
                (copy(aValue, length(aValue) - length(aOperand) + 1,
                   length(aOperand)) = aOperand);
    5:
      result := TrimU(aValue) = '';
    6:
      result := TrimU(aValue) <> '';
    7, 8:
      begin
        a := GetExtended(pointer(TrimU(aValue)), e1);
        b := GetExtended(pointer(TrimU(aOperand)), e2);
        // a threshold compared with nothing is a mistake, not a result
        if TrimU(aValue) = '' then
          EGraph.RaiseUtf8('Nothing to compare with [%]', [aOperand]);
        if (e1 = 0) and
           (e2 = 0) and
           (TrimU(aValue) <> '') and
           (TrimU(aOperand) <> '') then
          cmp := CompareFloat(a, b)
        else
          cmp := StrComp(pointer(aValue), pointer(aOperand));
        if FindCsvIndex(pointer(OPERATORS), aOperator) = 7 then
          result := cmp > 0
        else
          result := cmp < 0;
      end;
  else
    raise EGraph.CreateUtf8('Unknown operator [%]', [aOperator]);
  end;
end;


{ TManualTriggerNode }

constructor TManualTriggerNode.Create;
begin
  inherited Create('trigger.manual', 'Manual start',
    'Starts when a user runs the graph', 'Triggers',
    'media-playback-start-symbolic', 'green');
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


procedure RegisterPortNodes(aRegistry: TNodeRegistry; const aMail: IMailPort;
  const aFilesRoot: TFileName; const aHttp: IHttpPort);
begin
  if (aHttp <> nil) and
     (aFilesRoot <> '') then
    aRegistry.Register(TSpeechNode.Create(aHttp, aFilesRoot));
  if aMail <> nil then
    aRegistry.Register(TEmailNode.Create(aMail));
  if aFilesRoot <> '' then
  begin
    aRegistry.Register(TFileReadNode.Create(aFilesRoot));
    aRegistry.Register(TFileWriteNode.Create(aFilesRoot));
  end;
end;

function GraphFileName(const aRoot: TFileName; const aPath: RawUtf8): TFileName;
var
  path, part, clean: RawUtf8;
  p: PUtf8Char;
begin
  path := StringReplaceChars(TrimU(aPath), '\', '/');
  if (path = '') or
     (path[1] = '/') or
     (PosExChar(':', path) > 0) or
     (PosExChar(#0, path) > 0) then
    EGraph.RaiseUtf8('[%] is not a path inside the folder of the graphs',
      [aPath]);
  clean := '';
  p := pointer(path);
  while p <> nil do
  begin
    GetNextItem(p, '/', part);
    if (part = '') or
       (part = '.') or
       (part = '..') then
      EGraph.RaiseUtf8('[%] is not a path inside the folder of the graphs',
        [aPath]);
    if clean <> '' then
      clean := clean + PathDelim;
    clean := clean + part;
  end;
  result := IncludeTrailingPathDelimiter(aRoot) + Utf8ToString(clean);
end;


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


{ TFileReadNode }

constructor TFileReadNode.Create(const aRoot: TFileName);
begin
  inherited Create('file.read', 'Read a file',
    'The text of a file of the folder of the graphs', 'Files',
    'document-open-symbolic', 'slate');
  Help([
    'Reads a text file of the folder of the graphs. Gives path, text and bytes. A path out of this folder is refused.']);
  Gives(['path', 'text', 'bytes']);
  fRoot := aRoot;
  AddInput('in', 'Value');
  AddOutput('out', 'File');
  AddField('path', 'Path');
  Required(['path']);
end;

procedure TFileReadNode.Execute(aRun: TNodeRun);
var
  name: TFileName;
  text: RawByteString;
begin
  name := GraphFileName(fRoot, aRun.Param('path'));
  if not FileExists(name) then
    EGraph.RaiseUtf8('There is no file [%]', [aRun.Param('path')]);
  if FileSize(name) > FILE_NODE_MAX then
    EGraph.RaiseUtf8('[%] is larger than % bytes', [aRun.Param('path'),
      FILE_NODE_MAX]);
  text := StringFromFile(name);
  if not IsValidUtf8(text) then
    EGraph.RaiseUtf8('[%] is not a UTF-8 text', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'text', RawUtf8(text),
    'bytes', length(text)]);
end;


{ TFileWriteNode }

constructor TFileWriteNode.Create(const aRoot: TFileName);
begin
  inherited Create('file.write', 'Write a file',
    'Writes a text into the folder of the graphs', 'Files',
    'document-save-symbolic', 'slate');
  Help([
    'Writes a text into a file of the folder of the graphs, replacing it or adding at its end. Gives path and bytes. A path out of this folder is refused.']);
  Gives(['path', 'bytes']);
  fRoot := aRoot;
  AddInput('in', 'Value');
  AddOutput('out', 'File');
  AddField('path', 'Path');
  AddField('content', 'Text', nfMultiline, '{{in}}');
  AddField('mode', 'Mode', nfChoice, 'replace', 'replace,append');
  Required(['path']);
end;

procedure TFileWriteNode.Execute(aRun: TNodeRun);
var
  name: TFileName;
  text: RawUtf8;
  ok: boolean;
begin
  name := GraphFileName(fRoot, aRun.Param('path'));
  text := aRun.Param('content');
  if not ForceDirectories(ExtractFilePath(name)) then
    EGraph.RaiseUtf8('The folder of [%] could not be made',
      [aRun.Param('path')]);
  if aRun.Param('mode') = 'append' then
    ok := AppendToFile(text, name)
  else
    ok := FileFromString(text, name);
  if not ok then
    EGraph.RaiseUtf8('[%] could not be written', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'bytes', length(text)]);
end;


{ TSpeechNode }

constructor TSpeechNode.Create(const aHttp: IHttpPort; const aRoot: TFileName);
begin
  inherited Create('speech', 'Speech',
    'Says a text into a sound file, with a server of voices', 'Network',
    'audio-speakers-symbolic', 'orange');
  Help([
    'Asks a speech server to say a text, and keeps the sound as a file of the graphs. Gives path, bytes and type.',
    '',
    'The server is one which speaks the OpenAI speech protocol: its address ends with /v1/audio/speech. The file is not played: a Play a sound node plays it on this computer, with its path.']);
  Gives(['path', 'bytes', 'type']);
  fHttp := aHttp;
  fRoot := aRoot;
  AddInput('in', 'Text');
  AddOutput('out', 'File');
  AddField('url', 'Address of the server', nfUrl);
  AddField('key', 'Its key', nfSecret);
  AddField('text', 'Text', nfMultiline, '{{in}}');
  AddField('voice', 'Voice');
  AddField('model', 'Model');
  AddField('language', 'Language');
  AddField('speed', 'Speed', nfNumber, '1');
  AddField('format', 'Format', nfChoice, 'wav', 'wav,mp3,opus,flac');
  AddField('path', 'Path of the file', nfText, 'speech.wav');
  Required(['url', 'path']);
end;

procedure TSpeechNode.Execute(aRun: TNodeRun);
var
  call: THttpCall;
  reply: THttpReply;
  url, text, txt, said, mime: RawUtf8;
  key: SpiUtf8;
  name: TFileName;
  body: variant;
  speed: double;
  err: integer;
  p: PUtf8Char;
begin
  url := TrimU(aRun.Param('url'));
  if not IdemPChar(pointer(url), 'HTTP://') and
     not IdemPChar(pointer(url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [url]);
  text := aRun.Param('text');
  if TrimU(text) = '' then
    EGraph.RaiseU('No text to say');
  if length(text) > SPEECH_TEXT_MAX then
    EGraph.RaiseUtf8('The text is longer than % bytes', [SPEECH_TEXT_MAX]);
  // refused before the server is asked
  name := GraphFileName(fRoot, aRun.Param('path'));
  while (url <> '') and
        (url[length(url)] = '/') do
    SetLength(url, length(url) - 1);
  if PosEx('/audio/speech', url) = 0 then
    if EndWith(url, '/V1') then
      Append(url, '/audio/speech')
    else
      Append(url, '/v1/audio/speech');
  body := _ObjFast([
    'input', text,
    'voice', TrimU(aRun.Param('voice')),
    'response_format', aRun.Param('format')]);
  // a strict server refuses what it does not know
  if TrimU(aRun.Param('model')) <> '' then
    _Safe(body)^.AddValue('model', RawUtf8ToVariant(TrimU(aRun.Param('model'))));
  if TrimU(aRun.Param('language')) <> '' then
    _Safe(body)^.AddValue('language',
      RawUtf8ToVariant(TrimU(aRun.Param('language'))));
  txt := TrimU(aRun.Param('speed'));
  speed := GetExtended(pointer(txt), err);
  if (txt <> '') and
     (err = 0) and
     (speed > 0) and
     (speed <> 1) then
    _Safe(body)^.AddValue('speed', speed);
  call.Method := 'POST';
  call.Url := url;
  call.Body := VariantSaveJson(body);
  call.Headers := 'Content-Type: application/json';
  key := '';
  if TrimU(aRun.Param('key')) <> '' then
    key := aRun.Secret('key', url);
  try
    if key <> '' then
    begin
      if (PosExChar(#13, key) > 0) or
         (PosExChar(#10, key) > 0) then
        EGraph.RaiseU('The key has a line feed');
      call.Headers := call.Headers + #13#10'Authorization: Bearer ' + key;
    end;
    fHttp.Call(call, reply);
  finally
    FillZero(key);
    FillZero(call.Headers);
  end;
  if (reply.Status < 200) or
     (reply.Status > 299) then
  begin
    said := reply.Body;
    if not IsValidUtf8(said) then
      said := '';
    Utf8TruncateToLength(said, 300);
    EGraphFailure.RaiseKind('status', reply.Status,
      'The server of voices returned %: %', [reply.Status, said]);
  end;
  if reply.Body = '' then
    EGraphFailure.RaiseKind('tool', 0, '%', ['The server of voices gave no sound']);
  mime := '';
  p := pointer(reply.Headers);
  while p <> nil do
  begin
    txt := GetNextLine(p, p);
    if IdemPChar(pointer(txt), 'CONTENT-TYPE:') then
      mime := TrimU(copy(txt, 14, maxInt));
  end;
  if not ForceDirectories(ExtractFilePath(name)) then
    EGraph.RaiseUtf8('The folder of [%] could not be made',
      [aRun.Param('path')]);
  if not FileFromString(reply.Body, name) then
    EGraph.RaiseUtf8('[%] could not be written', [aRun.Param('path')]);
  aRun.Output := _ObjFast([
    'path', aRun.Param('path'),
    'bytes', length(reply.Body),
    'type', mime]);
end;


{ THttpRequestNode }

constructor THttpRequestNode.Create(const aHttp: IHttpPort);
begin
  inherited Create('http.request', 'HTTP request',
    'Calls a server and returns its answer', 'Network',
    'network-transmit-receive-symbolic', 'orange');
  When('auth=credential', ['credential']);
  When('auth=bearer|basic|header', ['secret']);
  When('auth=header', ['authHeader']);
  When('auth=oauth2', ['tokenUrl', 'clientId', 'clientSecret', 'refreshToken',
    'scope']);
  Help([
    'Calls an address and gives its answer: status, body (read as JSON when it is JSON, else a text) and headers.',
    '',
    'Body is sent as it is written; a JSON body is sent as JSON. With "Fail on error status", a status of 400 or more fails the node; without it the answer is given whatever its status.',
    '',
    'Authentication: none; a stored credential; a stored secret sent in a header; or OAuth2 with a refresh token. A secret is named, never written in the graph.',
    '',
    'Which servers may be called is set for the whole program or server, not by the graph.']);
  Gives(['status', 'body', 'headers']);
  fHttp := aHttp;
  fRenewLock.Init;
  AddInput('in', 'Call');
  AddOutput('out', 'Answer');
  AddField('method', 'Method', nfChoice, 'GET', 'GET,POST,PUT,PATCH,DELETE');
  AddField('url', 'URL', nfUrl);
  AddField('headers', 'Headers', nfHeaders);
  AddField('body', 'Body', nfJson);
  AddField('failOnError', 'Fail on error status', nfBoolean, 'true');
  AddField('auth', 'Authentication', nfChoice, 'none',
    'none,credential,bearer,basic,header,oauth2');
  AddField('credential', 'Credential', nfCredential);
  AddField('secret', 'Secret name', nfSecret);
  AddField('authHeader', 'Header of the secret', nfText, 'X-Api-Key');
  AddField('tokenUrl', 'Address of the tokens');
  AddField('clientId', 'Client identifier');
  AddField('clientSecret', 'Secret of the client', nfSecret);
  AddField('refreshToken', 'Refresh token', nfSecret);
  AddField('scope', 'Scope');
  Required(['url']);
end;

destructor THttpRequestNode.Destroy;
begin
  fRenewLock.Done;
  inherited Destroy;
end;

procedure Mask(var aText: RawUtf8; const aSecret: SpiUtf8);
begin
  // a very short one would hide half of the answer
  if (length(aSecret) >= 4) and
     (PosEx(aSecret, aText) > 0) then
    aText := StringReplaceAll(aText, aSecret, '***');
end;

procedure AddHeader(var aHeaders: RawUtf8; const aLine: RawUtf8);
begin
  if aHeaders <> '' then
    aHeaders := aHeaders + #13#10;
  aHeaders := aHeaders + aLine;
end;

function THttpRequestNode.Cached(const aKey: RawUtf8;
  out aToken: SpiUtf8): boolean;
var
  i: PtrInt;
  now: Int64;
begin
  result := false;
  now := GetTickCount64;
  fTokenLock.Lock;
  try
    for i := 0 to high(fTokens) do
      if (fTokens[i].Key = aKey) and
         (fTokens[i].Expires > now) then
      begin
        aToken := fTokens[i].Token;
        result := true;
      end;
  finally
    fTokenLock.UnLock;
  end;
end;

procedure THttpRequestNode.Keep(const aKey: RawUtf8; const aToken: SpiUtf8;
  aLife: Int64);
var
  i, found: PtrInt;
begin
  if aLife <= 0 then
    aLife := 300;
  // not used in its last minute
  if aLife > 120 then
    dec(aLife, 60);
  fTokenLock.Lock;
  try
    found := -1;
    for i := 0 to high(fTokens) do
      if fTokens[i].Key = aKey then
        found := i;
    if found < 0 then
    begin
      found := length(fTokens);
      SetLength(fTokens, found + 1);
      fTokens[found].Key := aKey;
    end;
    fTokens[found].Token := aToken;
    fTokens[found].Expires := GetTickCount64 + aLife * 1000;
  finally
    fTokenLock.UnLock;
  end;
end;

function THttpRequestNode.AskToken(const aUrl, aId, aScope: RawUtf8;
  const aSecret, aRefresh: SpiUtf8; out aLife: Int64;
  out aRenewed: SpiUtf8): SpiUtf8;
var
  form, said: RawUtf8;
  call: THttpCall;
  reply: THttpReply;
  doc: PDocVariantData;
  answer: variant;
begin
  if aRefresh <> '' then
    form := 'grant_type=refresh_token&refresh_token=' + UrlEncode(aRefresh)
  else
    form := 'grant_type=client_credentials';
  form := form + '&client_id=' + UrlEncode(aId);
  if aSecret <> '' then
    form := form + '&client_secret=' + UrlEncode(aSecret);
  if aScope <> '' then
    form := form + '&scope=' + UrlEncode(aScope);
  call.Method := 'POST';
  call.Url := aUrl;
  call.Headers := 'Content-Type: application/x-www-form-urlencoded'#13#10 +
    'Accept: application/json';
  call.Body := form;
  fHttp.Call(call, reply);
  answer := _Json(reply.Body, JSON_FAST);
  doc := _Safe(answer);
  result := doc^.U['access_token'];
  if (reply.Status <> 200) or
     (result = '') then
  begin
    // only what the standard says an error has: never the whole answer
    said := doc^.U['error'];
    if doc^.U['error_description'] <> '' then
      said := said + ': ' + doc^.U['error_description'];
    Utf8TruncateToLength(said, 200);
    EGraphFailure.RaiseKind('credential', reply.Status,
      'The server of the tokens returned % %',
      [reply.Status, said]);
  end;
  if (PosExChar(#13, result) > 0) or
     (PosExChar(#10, result) > 0) then
    EGraph.RaiseU('The token has a line feed');
  aLife := doc^.I['expires_in'];
  // some servers give a new refresh token each time, and forget the old one
  aRenewed := doc^.U['refresh_token'];
  if (PosExChar(#13, aRenewed) > 0) or
     (PosExChar(#10, aRenewed) > 0) then
    aRenewed := '';
end;

function THttpRequestNode.Token(aRun: TNodeRun; aFresh: boolean): SpiUtf8;
var
  url, api, id, key: RawUtf8;
  secret, refresh, renewed: SpiUtf8;
  life: Int64;
begin
  url := TrimU(aRun.Param('tokenUrl'));
  id := TrimU(aRun.Param('clientId'));
  if not IdemPChar(pointer(url), 'HTTPS://') and
     not IdemPChar(pointer(url), 'HTTP://') then
    EGraph.RaiseU('The oauth2 authentication needs the address of the tokens');
  if id = '' then
    EGraph.RaiseU('The oauth2 authentication needs a client identifier');
  // a secret kept for some servers is sent to them only, and so is the
  // token it gives
  api := TrimU(aRun.Param('url'));
  aRun.Secret('clientSecret', api);
  aRun.Secret('refreshToken', api);
  secret := aRun.Secret('clientSecret', url);
  refresh := aRun.Secret('refreshToken', url);
  // the secrets are part of the key by their names only
  key := FormatUtf8('%|%|%|%|%', [url, id, aRun.Param('clientSecret'),
    aRun.Param('refreshToken'), aRun.Param('scope')]);
  if not aFresh and
     Cached(key, result) then
    exit;
  // a refresh token which is replaced can not be stored back in a secret:
  // a credential does it
  result := AskToken(url, id, TrimU(aRun.Param('scope')), secret, refresh,
    life, renewed);
  Keep(key, result, life);
end;

function THttpRequestNode.CredentialToken(const aStore: ICredentialStore;
  const aName: RawUtf8; const aFields: variant;
  const aStale: SpiUtf8): SpiUtf8;
var
  key, hosts: RawUtf8;
  json, refresh, renewed: SpiUtf8;
  fields: variant;
  doc: PDocVariantData;
  life: Int64;
begin
  doc := _Safe(aFields);
  key := FormatUtf8('credential|%|%|%|%', [aName, doc^.U['tokenUrl'],
    doc^.U['clientId'], doc^.U['scope']]);
  if (aStale = '') and
     Cached(key, result) then
    exit;
  // one at a time: a refresh token which is replaced is used once
  fRenewLock.Lock;
  try
    // another node has just asked it
    if Cached(key, result) and
       (result <> aStale) then
      exit;
    // with the refresh token as it is now
    if (aStore = nil) or
       not aStore.GetCredential(aName, json, hosts) then
      EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] is unknown', [aName]);
    fields := _Json(json, JSON_FAST);
    FillZero(json);
    doc := _Safe(fields);
    refresh := doc^.U['refreshToken'];
    result := AskToken(doc^.U['tokenUrl'], doc^.U['clientId'],
      doc^.U['scope'], doc^.U['clientSecret'], refresh, life, renewed);
    if (renewed <> '') and
       (renewed <> refresh) then
      aStore.RenewCredential(aName, 'refreshToken', renewed);
    Keep(key, result, life);
  finally
    fRenewLock.UnLock;
  end;
end;

procedure THttpRequestNode.Execute(aRun: TNodeRun);
var
  call: THttpCall;
  reply: THttpReply;
  body, fields: variant;
  short, auth, bare, kind, name: RawUtf8;
  secret, line, access: SpiUtf8;
  renewable: boolean;
  i: PtrInt;
begin
  call.Method := UpperCaseU(TrimU(aRun.Param('method')));
  call.Url := TrimU(aRun.Param('url'));
  call.Headers := TrimU(aRun.Param('headers'));
  call.Body := aRun.Param('body');
  if call.Method = '' then
    call.Method := 'GET';
  // the secret is only known here: not in the parameters, nor in the journal
  secret := aRun.Secret('secret', call.Url);
  auth := aRun.Param('auth');
  bare := call.Headers;
  line := '';
  access := '';
  renewable := false;
  kind := auth;
  short := TrimU(aRun.Param('authHeader'));
  if auth = 'credential' then
  begin
    // what the credential is decides how it is sent
    if not aRun.Credential('credential', call.Url, name, fields) then
      EGraph.RaiseU('The credential authentication needs a credential');
    kind := _Safe(fields)^.U['kind'];
    if kind = 'bearer' then
      secret := _Safe(fields)^.U['token']
    else if kind = 'basic' then
    begin
      secret := _Safe(fields)^.U['password'];
      line := 'Authorization: Basic ' + BinToBase64(
        _Safe(fields)^.U['user'] + ':' + secret);
    end
    else if kind = 'header' then
    begin
      secret := _Safe(fields)^.U['value'];
      short := _Safe(fields)^.U['header'];
    end
    else if kind = 'oauth2' then
    begin
      access := CredentialToken(aRun.Credentials, name, fields, '');
      renewable := true;
    end
    else
      EGraph.RaiseUtf8('The credential [%] has an unknown kind', [name]);
  end
  else if auth = 'oauth2' then
  begin
    access := Token(aRun, {fresh=}false);
    renewable := true;
  end;
  if kind = 'oauth2' then
    line := 'Authorization: Bearer ' + access
  else if (kind <> '') and
          (kind <> 'none') then
  begin
    if secret = '' then
      EGraph.RaiseUtf8('The % authentication needs a secret', [auth]);
    if (PosExChar(#13, secret) > 0) or
       (PosExChar(#10, secret) > 0) then
      EGraph.RaiseU('The secret has a line feed');
    if kind = 'bearer' then
      line := 'Authorization: Bearer ' + secret
    else if kind = 'basic' then
    begin
      if line = '' then
        line := 'Authorization: Basic ' + BinToBase64(secret);
    end
    else
    begin
      // the name of a header, and nothing more
      if short = '' then
        EGraph.RaiseU('The header of the secret has no name');
      for i := 1 to length(short) do
        if not (short[i] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) then
          EGraph.RaiseUtf8('[%] is not the name of a header', [short]);
      line := short + ': ' + secret;
    end;
  end;
  if line <> '' then
    AddHeader(call.Headers, line);
  if not IdemPChar(pointer(call.Url), 'HTTP://') and
     not IdemPChar(pointer(call.Url), 'HTTPS://') then
    EGraph.RaiseUtf8('[%] is not an http or https URL', [call.Url]);
  fHttp.Call(call, reply);
  if renewable and
     (reply.Status = 401) then
  begin
    // the token was revoked before its time: once more with a new one
    if auth = 'credential' then
      access := CredentialToken(aRun.Credentials, name, fields, access)
    else
      access := Token(aRun, {fresh=}true);
    call.Headers := bare;
    AddHeader(call.Headers, 'Authorization: Bearer ' + access);
    fHttp.Call(call, reply);
  end;
  // a server which sends back what it received gives no secret to the
  // journal
  Mask(reply.Body, secret);
  Mask(reply.Headers, secret);
  Mask(reply.Body, access);
  Mask(reply.Headers, access);
  if aRun.ParamBool('failOnError') and
     ((reply.Status < 200) or
      (reply.Status >= 400)) then
  begin
    short := reply.Body;
    Utf8TruncateToLength(short, 300);
    // what follows the question mark may be a key
    i := PosExChar('?', call.Url);
    if i > 0 then
      call.Url := copy(call.Url, 1, i - 1) + '?...';
    EGraphFailure.RaiseKind('status', reply.Status,
      '% % returned %: %', [call.Method, call.Url,
      reply.Status, short]);
  end;
  body := _Json(reply.Body, JSON_FAST_FLOAT);
  if not _Safe(body)^.IsObject and
     not _Safe(body)^.IsArray then
    RawUtf8ToVariant(reply.Body, body);
  aRun.Output := _ObjFast([
    'status', reply.Status,
    'body', body,
    'headers', reply.Headers]);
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
    aAccess := fTokens.CredentialToken(aStore, aName, aFields, aAccess);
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
  access := fTokens.CredentialToken(aRun.Credentials, name, fields, '');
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
  result := fTokens.CredentialToken(aStore, aName, aFields, '');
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


{ TAgentNode }

constructor TAgentNode.Create(aStage: TAgentStage);
begin
  inherited Create('agent', 'Agent', 'A model working on a prompt', 'Agents',
    'avatar-default-symbolic', 'blue');
  When('program=the provider', ['provider', 'maxTurns']);
  When('program=claude|codex|agy', ['account']);
  When('program=the provider & provider=openai compatible|anthropic',
    ['providerUrl', 'providerKey']);
  When('program=the provider & provider=this computer',
    ['localModel', 'localDevice']);
  When('mcpUrl!=', ['mcpCredential', 'mcpTools']);
  Help([
    'A model works on the prompt, in turns, until it answers. Gives answer (its last text), tree (the files it wrote, when it may) and session.',
    '',
    'Prompt is what it is asked; {{in}} puts what the node receives in it. System prompt says how it should behave. Max turns and Max cost stop it.',
    '',
    'Where the model runs: "the provider" calls an API with the Provider, its address and the name of the stored secret which has its key; a program of this computer; or a model file of this computer.',
    '',
    'With "May write files" it has the write_file tool, and its files are kept with the run. Tools of a MCP server can be added by its address.']);
  Gives(['answer', 'tree', 'session']);
  fStage := aStage;
  AddInput('in', 'Task');
  AddInput('files', 'Files', 'files');
  AddOutput('out', 'Answer');
  AddField('model', 'Model');
  AddField('system', 'System prompt', nfMultiline);
  AddField('prompt', 'Prompt', nfMultiline, '{{in}}');
  AddField('maxTurns', 'Max turns', nfNumber, '20');
  AddField('maxUsd', 'Max cost, USD', nfNumber, '0');
  AddField('write', 'May write files', nfBoolean, 'true');
  AddField('program', 'Runs through', nfChoice, 'the provider',
    'the provider,claude,codex,agy');
  AddField('account', 'Folder of its account');
  AddField('provider', 'Provider', nfChoice, 'the default one',
    'the default one,openai compatible,anthropic,this computer');
  AddField('providerUrl', 'Address (empty: the official one)');
  AddField('providerKey', 'Secret which has its key', nfSecret);
  AddField('localModel', 'File of the model', nfLookup);
  AddField('localDevice', 'Computes on', nfChoice, 'cpu',
    'cpu,gpu');
  AddField('mcpUrl', 'Tools: address of a MCP server', nfUrl);
  AddField('mcpCredential', 'Credential of this server', nfCredential);
  AddField('mcpTools', 'Tools it may call', nfLookups);
end;

function TAgentNode.Choices(const aField: RawUtf8; const aParams: variant;
  const aCredentials: ICredentialStore): variant;
var
  names: TRawUtf8DynArray;
  list: TDocVariantData;
  i: PtrInt;
begin
  if aField = 'localModel' then
  begin
    if not Assigned(fOnModels) then
      EGraph.RaiseU('No model of this computer can be run here');
    names := fOnModels();
    list.InitFast(length(names), dvArray);
    for i := 0 to high(names) do
      list.AddItem(_ObjFast(['value', names[i], 'text', names[i]]));
    result := variant(list);
    exit;
  end;
  if (aField <> 'mcpTools') or
     not Assigned(fOnChoices) then
    EGraph.RaiseUtf8('The agent node has nothing to offer for [%]', [aField]);
  result := fOnChoices('tool', _ObjFast([
    'url', _Safe(aParams)^.U['mcpUrl'],
    'credential', _Safe(aParams)^.U['mcpCredential']]), aCredentials);
end;

procedure TAgentNode.Execute(aRun: TNodeRun);
var
  def: TAgentStageDef;
  res: TAgentStageResult;
  files: variant;
  tree, prompt, txt, server, tools, prog, kind, address, sent: RawUtf8;
  key: SpiUtf8;
  err: integer;
  cap, left: double;
begin
  if not (aRun.Host is TFlowContext) then
    EGraph.RaiseUtf8('% needs a workflow step', [self]);
  // the node identifier, not its title: renaming should not run it again
  def := AgentStageDef(aRun.NodeId, TrimU(aRun.Param('model')),
    aRun.Param('system'));
  // a program has its own default model
  prog := TrimU(aRun.Param('program'));
  if prog = 'the provider' then
    prog := '';
  if (prog = '') and
     (TrimU(aRun.Param('account')) <> '') then
    EGraph.RaiseUtf8('Node [%] names the account of a program, and no ' +
      'program', [aRun.NodeId]);
  // a model of this computer is its file
  if (def.Model = '') and
     (aRun.Param('provider') = 'this computer') then
    def.Model := TrimU(aRun.Param('localModel'));
  if (def.Model = '') and
     (prog = '') then
    EGraph.RaiseUtf8('Node [%] has no model', [aRun.NodeId]);
  if not aRun.ParamBool('write') then
    def.Rights := [wrRead];
  def.Limits.MaxTurns := aRun.ParamInt('maxTurns', 20);
  txt := TrimU(aRun.Param('maxUsd'));
  def.Limits.MaxUsd := GetExtended(pointer(txt), err);
  if (txt = '') or
     (err <> 0) then
    def.Limits.MaxUsd := 0;
  tree := '';
  if aRun.Input('files', files) then
    if VarIsStr(files) then
      tree := ValueText(files)
    else
      tree := _Safe(files)^.U['tree'];
  prompt := aRun.Param('prompt');
  if TrimU(prompt) = '' then
    EGraph.RaiseUtf8('Node [%] has an empty prompt', [aRun.NodeId]);
  if aRun.PreviousError <> '' then
    prompt := FormatUtf8('%'#10#10'Your previous attempt failed: %',
      [prompt, aRun.PreviousError]);
  // the tools of a server: only the ones which are named
  server := TrimU(aRun.Param('mcpUrl'));
  tools := TrimU(aRun.Param('mcpTools'));
  if (server = '') and
     (tools <> '') then
    EGraph.RaiseUtf8('Node [%] names tools, and no server', [aRun.NodeId]);
  if server <> '' then
  begin
    if tools = '' then
      EGraph.RaiseUtf8('Node [%] names a server: say which of its tools ' +
        'the agent may call', [aRun.NodeId]);
    if not Assigned(fOnTools) then
      EGraph.RaiseUtf8('Node [%]: nobody here calls a server of tools',
        [aRun.NodeId]);
    def.Tools := fOnTools(aRun.Credentials, server,
      TrimU(aRun.Param('mcpCredential')), tools, '');
  end;
  // a provider of its own, e.g. a model on this computer
  kind := aRun.Param('provider');
  if kind = 'openai compatible' then
    kind := 'openai'
  else if kind = 'this computer' then
    if aRun.Param('localDevice') = 'gpu' then
      kind := 'native-gpu'
    else
      kind := 'native'
  else if kind <> 'anthropic' then
    kind := '';
  address := TrimU(aRun.Param('providerUrl'));
  if (kind = 'native') or
     (kind = 'native-gpu') then
  begin
    if (address <> '') or
       (TrimU(aRun.Param('providerKey')) <> '') then
      EGraph.RaiseUtf8('Node [%]: a model of this computer has no address ' +
        'and no key', [aRun.NodeId]);
    if prog <> '' then
      EGraph.RaiseUtf8('Node [%] runs through a program: it has no provider',
        [aRun.NodeId]);
    if not Assigned(fOnClient) then
      EGraph.RaiseUtf8('Node [%]: nobody here reaches a provider',
        [aRun.NodeId]);
    address := TrimU(aRun.Param('localModel'));
    if address = '' then
      EGraph.RaiseUtf8('Node [%] does not say which model of this computer',
        [aRun.NodeId]);
    def.Client := fOnClient(kind, address, '');
    // what the journal and the costs show
    if def.Model = '' then
      def.Model := address;
    kind := '';
    address := '';
  end
  else if TrimU(aRun.Param('localModel')) <> '' then
    if kind <> '' then
      EGraph.RaiseUtf8('Node [%] names a model of this computer, and ' +
        'another provider', [aRun.NodeId]);
  if (kind = '') and
     ((address <> '') or
      (TrimU(aRun.Param('providerKey')) <> '')) then
    EGraph.RaiseUtf8('Node [%] gives the address or the key of a provider, ' +
      'and does not say which', [aRun.NodeId]);
  if kind <> '' then
  begin
    if prog <> '' then
      EGraph.RaiseUtf8('Node [%] runs through a program: it has no provider',
        [aRun.NodeId]);
    if not Assigned(fOnClient) then
      EGraph.RaiseUtf8('Node [%]: nobody here reaches a provider',
        [aRun.NodeId]);
    if (address <> '') and
       not IdemPChar(pointer(address), 'HTTP://') and
       not IdemPChar(pointer(address), 'HTTPS://') then
      EGraph.RaiseUtf8('[%] is not an http or https URL', [address]);
    // the key is only given for the server it is kept for
    sent := address;
    if sent = '' then
      if kind = 'anthropic' then
        sent := 'https://api.anthropic.com'
      else
        sent := 'https://api.openai.com';
    key := '';
    if TrimU(aRun.Param('providerKey')) <> '' then
      key := aRun.Secret('providerKey', sent);
    try
      def.Client := fOnClient(kind, address, key);
    finally
      FillZero(key);
    end;
  end;
  if prog <> '' then
  begin
    if not Assigned(fOnProgram) then
      EGraph.RaiseUtf8('Node [%]: nobody here runs a program', [aRun.NodeId]);
    if TrimU(aRun.Param('mcpCredential')) <> '' then
      EGraph.RaiseUtf8('Node [%]: a program can not be given the credential ' +
        'of a server of tools', [aRun.NodeId]);
    // the server was asked, and has these tools: the program calls it itself
    def.Tools := nil;
    if TrimU(def.SystemPrompt) <> '' then
      prompt := FormatUtf8('%'#10#10'%', [def.SystemPrompt, prompt]);
    // a program tells its cost at its end: what it may spend is kept aside
    // from now, for the nodes which run at the same time
    cap := def.Limits.MaxUsd;
    left := TFlowContext(aRun.Host).Flow.LeftUsd;
    if left < NO_FLOW_LIMIT then
    begin
      if left <= 0 then
        EGraph.RaiseUtf8('Node [%] is not executed: the budget is spent',
          [aRun.NodeId]);
      if (cap <= 0) or
         (cap > left) then
        cap := left;
      TFlowContext(aRun.Host).Spending(cap);
    end;
    res := fStage.ExecuteWith(TFlowContext(aRun.Host),
      fOnProgram(prog, def.Model, TrimU(aRun.Param('account')),
        cap, server, tools),
      aRun.NodeId, prompt, tree, aRun.ParamBool('write'));
    aRun.Output := _ObjFast([
      'answer', res.Answer,
      'tree', res.Tree,
      'session', res.Session]);
    exit;
  end;
  res := fStage.Execute(TFlowContext(aRun.Host), def, prompt, tree);
  aRun.Output := _ObjFast([
    'answer', res.Answer,
    'tree', res.Tree,
    'session', res.Session]);
end;


{ TComposeNode }

constructor TComposeNode.Create;
begin
  inherited Create('compose', 'Compose',
    'Builds a text or a JSON value', 'Logic',
    'document-edit-symbolic', 'teal');
  Help([
    'Builds a text, or a JSON value when what is written is JSON, with {{...}} in it. Use it to shape what the next node receives.']);
  AddInput('in', 'Value');
  AddOutput('out', 'Result');
  AddField('value', 'Value', nfJson, '{{in}}');
end;

procedure TComposeNode.Execute(aRun: TNodeRun);
begin
  if not DocGet(aRun.Params, 'value', aRun.Output) then
    RawUtf8ToVariant('', aRun.Output);
end;


{ TSwitchNode }

constructor TSwitchNode.Create;
begin
  inherited Create('switch', 'Switch', 'Follows the first case which matches',
    'Logic', 'view-list-symbolic', 'purple');
  Help([
    'Compares Value with each case, in order, and follows the output of the first which is equal; Otherwise when none is. It gives what it received.']);
  AddInput('in', 'Value');
  AddOutput('case1', 'Case 1');
  AddOutput('case2', 'Case 2');
  AddOutput('case3', 'Case 3');
  AddOutput('case4', 'Case 4');
  AddOutput('default', 'Otherwise');
  AddField('value', 'Value', nfText, '{{in}}');
  AddField('case1', 'Case 1');
  AddField('case2', 'Case 2');
  AddField('case3', 'Case 3');
  AddField('case4', 'Case 4');
end;

procedure TSwitchNode.Execute(aRun: TNodeRun);
var
  value, name: RawUtf8;
  i: integer;
begin
  value := aRun.Param('value');
  aRun.Route := 'default';
  for i := 1 to 4 do
  begin
    FormatUtf8('case%', [i], name);
    if (aRun.Param(name) <> '') and
       (aRun.Param(name) = value) then
    begin
      aRun.Route := name;
      break;
    end;
  end;
  aRun.Input('in', aRun.Output);
end;


{ TWaitNode }

constructor TWaitNode.Create;
begin
  inherited Create('wait', 'Wait', 'Gives its input after some seconds',
    'Logic', 'document-open-recent-symbolic', 'slate');
  Help([
    'Gives what it received after some seconds.']);
  AddInput('in', 'Value');
  AddOutput('out', 'Later');
  AddField('seconds', 'Seconds', nfNumber, '5');
end;

procedure TWaitNode.Execute(aRun: TNodeRun);
var
  left, since: Int64;
  err: integer;
begin
  left := Round(GetExtended(pointer(TrimU(aRun.Param('seconds'))), err) * 1000);
  if (err <> 0) or
     (left < 0) or
     (left > 24 * 3600 * 1000) then
    EGraph.RaiseUtf8('[%] is not a number of seconds, up to one day',
      [aRun.Param('seconds')]);
  // what was waited before the process left is not waited again
  if aRun.Host is TFlowContext then
  begin
    since := TFlowContext(aRun.Host).InterruptedSince;
    if since > 0 then
    begin
      since := UnixMSTimeUtc - since;
      if since > 0 then
        dec(left, since);
    end;
  end;
  left := GetTickCount64 + left;
  while GetTickCount64 < left do
  begin
    if (aRun.Cancel <> nil) and
       aRun.Cancel.Cancelled then
      EGraph.RaiseU('cancelled');
    SleepHiRes(10);
  end;
  aRun.Input('in', aRun.Output);
end;


{ TMergeNode }

constructor TMergeNode.Create;
begin
  inherited Create('merge', 'Merge', 'One value from several links', 'Logic',
    'view-paged-symbolic', 'teal');
  Help([
    'Makes one value from the several links which arrive on its input.',
    '',
    'list: a list of the values. object: one object with the members of each. concat: one list from several lists. first: the first value which is given.']);
  AddInput('in', 'Values', 'json', {many=}true);
  AddOutput('out', 'Result');
  AddField('mode', 'Mode', nfChoice, 'list', 'list,object,concat,first');
end;

procedure TMergeNode.Execute(aRun: TNodeRun);
var
  mode: RawUtf8;
  given: variant;
  list, item: PDocVariantData;
  i, j: PtrInt;
begin
  mode := aRun.Param('mode');
  if not aRun.Input('in', given) then
    given := _ArrFast([]);
  list := _Safe(given);
  if mode = 'first' then
  begin
    if list^.Count > 0 then
      aRun.Output := list^.Values[0]
    else
      SetVariantNull(aRun.Output);
  end
  else if mode = 'object' then
  begin
    // the members of each object: the last one wins
    aRun.Output := _ObjFast([]);
    for i := 0 to list^.Count - 1 do
    begin
      if not _SafeObject(list^.Values[i], item) then
        EGraph.RaiseUtf8('Value % is not an object', [i + 1]);
      for j := 0 to item^.Count - 1 do
        TDocVariantData(aRun.Output).AddOrUpdateValue(item^.Names[j],
          item^.Values[j]);
    end;
  end
  else if mode = 'concat' then
  begin
    // the items of each array, one after the other
    aRun.Output := _ArrFast([]);
    for i := 0 to list^.Count - 1 do
      if _SafeArray(list^.Values[i], item) then
        for j := 0 to item^.Count - 1 do
          TDocVariantData(aRun.Output).AddItem(item^.Values[j])
      else
        TDocVariantData(aRun.Output).AddItem(list^.Values[i]);
  end
  else
    aRun.Output := given;
end;

/// what the templates of an item may read
procedure ItemScope(aRun: TNodeRun; var aScope: variant; const aItem: variant;
  aIndex: PtrInt);
begin
  // what the node received is copied once, not for each item of its list
  if not _Safe(aScope)^.IsObject then
  begin
    aScope := DetachedCopy(aRun.Inputs);
    if not _Safe(aScope)^.IsObject then
      aScope := _ObjFast([]);
    TDocVariantData(aScope).AddOrUpdateValue('$run', aRun.RunInput);
  end;
  TDocVariantData(aScope).AddOrUpdateValue('item', aItem);
  TDocVariantData(aScope).AddOrUpdateValue('index', aIndex);
end;

function ItemsOf(aRun: TNodeRun): PDocVariantData;
var
  v: variant;
begin
  if not DocGet(aRun.Params, 'items', v) or
     not _SafeArray(v, result) then
    EGraph.RaiseU('The items should be an array');
  // the array lives in the parameters of the run
  result := _Safe(_Safe(aRun.Params)^.Values[
    _Safe(aRun.Params)^.GetValueIndex('items')]);
end;


{ TMapNode }

constructor TMapNode.Create;
begin
  inherited Create('map', 'Map', 'Builds a value for each item of a list',
    'Logic', 'view-continuous-symbolic', 'teal');
  Help([
    'Builds a list from a list: "For each item" is written once, where {{item}} is the item, and filled for each one. Gives the list of the results.']);
  AddInput('in', 'List');
  AddOutput('out', 'Results');
  AddField('items', 'Items', nfJson, '{{in}}');
  AddField('each', 'For each item', nfRaw, '{{item}}');
end;

procedure TMapNode.Execute(aRun: TNodeRun);
var
  items: PDocVariantData;
  each, scope: variant;
  i: PtrInt;
begin
  items := ItemsOf(aRun);
  DocGet(aRun.Params, 'each', each);
  aRun.Output := _ArrFast([]);
  for i := 0 to items^.Count - 1 do
  begin
    ItemScope(aRun, scope, items^.Values[i], i);
    TDocVariantData(aRun.Output).AddItem(ExpandField(nfJson, each, scope));
  end;
end;


{ TFilterNode }

constructor TFilterNode.Create;
begin
  inherited Create('filter', 'Filter', 'Keeps the items which match', 'Logic',
    'edit-find-symbolic', 'teal');
  Help([
    'Keeps the items of a list for which the comparison is true: "Value of an item" is written with {{item}}. Gives the list of the kept items.']);
  When('operator!=is empty|is not empty', ['operand']);
  AddInput('in', 'List');
  AddOutput('out', 'Kept');
  AddField('items', 'Items', nfJson, '{{in}}');
  AddField('value', 'Value of an item', nfRaw, '{{item}}');
  AddField('operator', 'Operator', nfChoice, 'is not empty', OPERATORS);
  AddField('operand', 'Compared to', nfRaw);
end;

procedure TFilterNode.Execute(aRun: TNodeRun);
var
  items: PDocVariantData;
  value, operand, scope: variant;
  op: RawUtf8;
  i: PtrInt;
begin
  items := ItemsOf(aRun);
  DocGet(aRun.Params, 'value', value);
  if not DocGet(aRun.Params, 'operand', operand) then
    RawUtf8ToVariant('', operand);
  op := aRun.Param('operator');
  aRun.Output := _ArrFast([]);
  for i := 0 to items^.Count - 1 do
  begin
    ItemScope(aRun, scope, items^.Values[i], i);
    if ConditionMatch(ValueText(ExpandField(nfText, value, scope)), op,
         ValueText(ExpandField(nfText, operand, scope))) then
      TDocVariantData(aRun.Output).AddItem(items^.Values[i]);
  end;
end;


{ TStopNode }

constructor TStopNode.Create;
begin
  inherited Create('stop', 'Stop', 'Ends its branch, or fails the run',
    'Logic', 'process-stop-symbolic', 'red');
  Help([
    'Ends here: nothing after it is run. "end the branch" lets the other branches of the run go on and the run completes; "fail the run" fails it with the message.']);
  When('mode=fail the run', ['message']);
  AddInput('in', 'Value');
  AddOutput('out', 'Never');
  AddField('mode', 'Mode', nfChoice, 'end the branch',
    'end the branch,fail the run');
  AddField('message', 'Message');
end;

procedure TStopNode.Execute(aRun: TNodeRun);
begin
  if aRun.Param('mode') = 'fail the run' then
    EGraphFailure.RaiseKind('raised', 0, '%', [aRun.Param('message')]);
  // no link starts from this output: what follows is skipped
  aRun.Route := 'none';
  aRun.Input('in', aRun.Output);
end;


{ TConditionNode }

constructor TConditionNode.Create;
begin
  inherited Create('condition', 'Condition',
    'Follows one of its two outputs', 'Logic',
    'media-playlist-shuffle-symbolic', 'purple');
  Help([
    'Compares Value with "Compared to" and follows its True or its False output, giving what it received to the one it follows. The other output is not followed.']);
  When('operator!=is empty|is not empty', ['operand']);
  AddInput('in', 'Value');
  AddOutput('true', 'True');
  AddOutput('false', 'False');
  AddField('value', 'Value', nfText, '{{in}}');
  AddField('operator', 'Operator', nfChoice, 'is not empty', OPERATORS);
  AddField('operand', 'Compared to');
end;

procedure TConditionNode.Execute(aRun: TNodeRun);
begin
  if ConditionMatch(aRun.Param('value'), aRun.Param('operator'),
       aRun.Param('operand')) then
    aRun.Route := 'true'
  else
    aRun.Route := 'false';
  aRun.Input('in', aRun.Output);
end;

end.
