/// what every tool of the agents is made of
// - part of the mormot2-graphs project
unit harness.serv.graph.mcp.tool;

{
  *****************************************************************************

    - TGraphMcpScope: the rights an agent is given
    - IGraphSource: where the tools find the service, for the time of a call
    - TGraphGrantedSource: one whose user gives and takes back the rights
      while the tools are served
    - IGraphCallerSource: one with a service for each of its callers
    - TGraphMcpTool: parent of each tool
    - McpCaller: the program which calls, as it says itself

    The tools only know IGraphService: they are the same over the service of
    this process and over the one of a server.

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
  mormot.core.datetime,
  mormot.core.json,
  mormot.core.variants,
  mormot.ai.mcp,
  harness.dom.graph.value,
  harness.dom.graph.version,
  harness.serv.graph.api,
  harness.app.graph.mask;

type
  /// what an agent may do with the graphs
  // - gsRead reads the kinds of nodes, the graphs and their runs, and checks
  // a graph which is not stored
  // - gsWrite is to store a graph, and gsRun to start one
  // - gsActivate is to let its triggers start it, or to publish it: no tool
  // needs it, since only a user does it
  TGraphMcpScope = (
    gsRead,
    gsWrite,
    gsRun,
    gsActivate,
    // These are private rights of the editor. They are never granted by
    // the daemon, by OAuth consent or by the command line.
    gsPlan,
    gsBuild);
  TGraphMcpScopes = set of TGraphMcpScope;

  /// where the tools find the graphs
  IGraphSource = interface
    ['{5D0C7E1B-94A2-4F36-8B7D-E2C61A3F9054}']
    /// aKeep is released by the caller once it does not use aService any more
    // - raise EGraph if the graphs can not be read now
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
  end;

  /// a service which is always there
  TGraphSource = class(TInterfacedObject, IGraphSource)
  protected
    fService: IGraphService;
  public
    constructor Create(const aService: IGraphService); reintroduce;
    // IGraphSource methods
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
  end;

  /// what a source may also be: one which says what is allowed right now
  // - asked at each call, after the rights the tools were registered with
  IGraphGrant = interface
    ['{0B9D3F52-6C1E-4A87-9E24-7D5F1C8A3B60}']
    /// false, with the reason for the model, if this right is not given now
    function Granted(aScope: TGraphMcpScope; out aWhy: RawUtf8): boolean;
  end;

  /// what a source may also be: one which has another service for each caller
  // - for a server whose agents sign in: see TMcpServer.IsProtected
  IGraphCallerSource = interface
    ['{7E2C5A91-3D4F-4B08-A6C7-1F9E0D8B5A23}']
    /// as IGraphSource.Open, for who has this token
    // - also says who writes, with SetMcpCaller: what an agent says of itself
    // is not who it is
    procedure OpenFor(const aAuthCtx: TMcpAuthContext;
      out aService: IGraphService; out aKeep: IInterface);
  end;

  /// a service whose user sits at this computer, and gives or takes back the
  // rights of an agent while it works
  // - thread-safe
  TGraphGrantedSource = class(TGraphSource, IGraphSource, IGraphGrant)
  protected
    fSafe: TLightLock;
    fScopes: TGraphMcpScopes;
    fRefusal: RawUtf8;
  public
    /// aRefusal is told to the model for a right which is not in aScopes: it
    // may say where the user gives it
    constructor Create(const aService: IGraphService; aScopes: TGraphMcpScopes;
      const aRefusal: RawUtf8); reintroduce;
    /// what is allowed from now on, also to the agent which is working
    procedure Grant(aScopes: TGraphMcpScopes);
    /// forget the service: each later call is refused
    // - one which is being answered keeps it until its end
    procedure Close;
    // IGraphSource methods
    procedure Open(out aService: IGraphService; out aKeep: IInterface);
    // IGraphGrant methods
    function Granted(aScope: TGraphMcpScope; out aWhy: RawUtf8): boolean;
  end;

  /// one tool over the graphs
  // - a failure is an answer for the model, which may then do better: only a
  // missing right is an error of the protocol
  TGraphMcpTool = class(TInterfacedObject, IMcpTool)
  protected
    fServer: TMcpServer;
    fSource: IGraphSource;
    fBuilder: boolean;
    fScope: TGraphMcpScope;
    fName, fDescription: RawUtf8;
    fSchema: variant;
    /// to be called by Create: aSchema is the "properties" of the arguments
    procedure Define(aScope: TGraphMcpScope; const aName: RawUtf8;
      const aDescription: array of RawUtf8; const aProperties: RawUtf8 = '{}';
      const aRequired: RawUtf8 = '');
    procedure CheckArguments(aArgs: PDocVariantData);
    /// the answer of the tool - raise EGraph for what the caller did wrong
    function Work(const aService: IGraphService;
      aArgs: PDocVariantData): variant; virtual; abstract;
  public
    /// aServer is the one which has this tool: it says if its callers have
    // to be known
    constructor Create(aServer: TMcpServer;
      const aSource: IGraphSource); reintroduce; virtual;
    // IMcpTool methods
    function GetName: RawUtf8;
    function GetDescription: RawUtf8;
    function GetInputSchema: variant;
    function Execute(const aArgs: variant;
      const aAuthCtx: TMcpAuthContext): variant;
    /// the right this tool needs
    procedure SetBuilder; virtual;
    property Scope: TGraphMcpScope
      read fScope;
  end;
  TGraphMcpToolClass = class of TGraphMcpTool;

const
  /// how each right is written in a token
  // - none contains another one: they are compared as they are, and "graph"
  // alone gives nothing
  GRAPH_SCOPE_TXT: array[TGraphMcpScope] of RawUtf8 = (
    'graph:read', 'graph:write', 'graph:run', 'graph:activate',
    'builder:plan', 'builder:build');

  /// the JSON schema of a graph which is given as an argument
  GRAPH_ARGUMENT =
    '{"type":"object","description":"the whole graph",' +
    '"properties":{"nodes":{"type":"array","items":{"type":"object",' +
    '"properties":{"id":{"type":"string"},"kind":{"type":"string"},' +
    '"title":{"type":"string"},"params":{"type":"object"},' +
    '"settings":{"type":"object"},"layout":{"type":"object"}},' +
    '"required":["id","kind"]}},"links":{"type":"array","items":' +
    '{"type":"object","properties":{"from":{"type":"string"},' +
    '"fromPort":{"type":"string"},"to":{"type":"string"},' +
    '"toPort":{"type":"string"}},"required":["from","fromPort","to",' +
    '"toPort"]}},"settings":{"type":"object"}},"required":["nodes"]}';
  /// the longest name of a program which is kept
  MCP_CALLER_MAX = 60;

/// some rights as they are written in a token
function GraphScopes(aScopes: TGraphMcpScopes): TRawUtf8DynArray;

/// a time as text, which a model reads better than a number
function TimeText(aTime: Int64): RawUtf8;

/// a member of an object as a value of its own - null if it is not there
function Member(aDoc: PDocVariantData; const aName: RawUtf8): variant;

/// a value which is not longer than aMax, and than what is left for all
function Shortened(const aValue: variant; aMax: integer;
  var aLeft: integer): variant;

/// say where something was hidden, if anything was
procedure AddMasked(var aAnswer: variant; aMask: TGraphMask);

/// an argument which is a whole number - raise EGraph if it is not
function NumberOf(aArgs: PDocVariantData; const aName: RawUtf8): integer;

/// an argument which is an object or an array, maybe written as a text
function JsonOf(aArgs: PDocVariantData; const aName: RawUtf8): variant;

/// a graph as Load or LoadVersion gave it, without its secrets
// - as {"name":..,"version":..,"approved":..,"graph":..,"masked":..}
function GraphAnswer(const aService: IGraphService; const aName: RawUtf8;
  const aGraph: variant): variant;

/// say what has to be approved in what is written of a graph, and by whom
// - nothing is added if "approved" is true in aAnswer
procedure AddApproval(var aAnswer: variant; const aService: IGraphService;
  const aName: RawUtf8);

/// some texts as an array
function TextsToVariant(const aTexts: TRawUtf8DynArray): variant;

/// say which program calls the tools in this thread, for McpOrigin
// - to be called with '' once the call is answered
procedure SetMcpCaller(const aName: RawUtf8);

/// the origin of what the caller of this thread writes: 'mcp:<its name>', or
// 'mcp' if it gave none
// - always the one of an agent: see IsAgentOrigin
function McpOrigin: RawUtf8;


implementation
function GraphScopes(aScopes: TGraphMcpScopes): TRawUtf8DynArray;
var
  s: TGraphMcpScope;
begin
  result := nil;
  for s := low(s) to high(s) do
    if s in aScopes then
      AddRawUtf8(result, GRAPH_SCOPE_TXT[s]);
end;

threadvar
  /// the name which the program that calls gave
  McpCaller: RawUtf8;

procedure SetMcpCaller(const aName: RawUtf8);
var
  name: RawUtf8;
  i: PtrInt;
begin
  // it is stored, and shown to users: a short name, and nothing else
  name := '';
  for i := 1 to length(aName) do
    if aName[i] in ['A'..'Z', 'a'..'z', '0'..'9', ' ', '.', '_', '-', '/'] then
      Append(name, aName[i]);
  McpCaller := copy(TrimU(name), 1, MCP_CALLER_MAX);
end;

function McpOrigin: RawUtf8;
begin
  result := GRAPH_AGENT;
  if McpCaller <> '' then
    result := result + ':' + McpCaller;
end;

function TextsToVariant(const aTexts: TRawUtf8DynArray): variant;
begin
  VarClear(result);
  TDocVariantData(result).InitArrayFrom(aTexts, JSON_FAST);
end;

/// a time as text, which a model reads better than a number
function TimeText(aTime: Int64): RawUtf8;
begin
  if aTime <= 0 then
    result := ''
  else
    result := UnixMSTimeToString(aTime, {expanded=}true, 'T', 'Z');
end;

/// a member of an object as a value of its own - null if it is not there
function Member(aDoc: PDocVariantData; const aName: RawUtf8): variant;
var
  i: PtrInt;
begin
  SetVariantNull(result);
  i := aDoc^.GetValueIndex(aName);
  if i >= 0 then
    result := aDoc^.Values[i];
end;

/// a value which is not longer than aMax, and than what is left for all
function Shortened(const aValue: variant; aMax: integer;
  var aLeft: integer): variant;
var
  json: RawUtf8;
  size: PtrInt;
begin
  result := aValue;
  if aMax > aLeft then
    aMax := aLeft;
  json := VariantSaveJson(aValue);
  size := length(json);
  if size > aMax then
  begin
    json := ValueText(aValue);
    Utf8TruncateToLength(json, aMax);
    result := _ObjFast([
      'cut', true,
      'bytes', size,
      'begins', json]);
    size := length(json);
  end;
  dec(aLeft, size);
end;

/// say where something was hidden, if anything was
procedure AddMasked(var aAnswer: variant; aMask: TGraphMask);
var
  paths: variant;
begin
  if aMask.Paths = nil then
    exit;
  TDocVariantData(paths).InitArrayFrom(aMask.Paths, JSON_FAST);
  _Safe(aAnswer)^.AddValue('masked', paths);
end;


function NumberOf(aArgs: PDocVariantData; const aName: RawUtf8): integer;
var
  value: Int64;
begin
  if not VariantToInt64(Member(aArgs, aName), value) or
     (value < 0) or
     (value > maxInt) then
    EGraph.RaiseUtf8('[%] should be a whole number', [aName]);
  result := value;
end;

function JsonOf(aArgs: PDocVariantData; const aName: RawUtf8): variant;
begin
  result := Member(aArgs, aName);
  // some models write an object as a text
  if VarIsStr(result) then
    result := _Json(VariantToUtf8(result), JSON_FAST_FLOAT);
end;

function GraphAnswer(const aService: IGraphService; const aName: RawUtf8;
  const aGraph: variant): variant;
var
  graph: variant;
  mask: TGraphMask;
begin
  mask := TGraphMask.Create(aService.Catalog);
  try
    graph := mask.Hide(aGraph, 'graph');
    // what is about the graph is not a part of it
    _Safe(graph)^.Delete('version');
    _Safe(graph)^.Delete('approved');
    _Safe(graph)^.Delete('runByAgents');
    result := _ObjFast([
      'name', aName,
      'version', _Safe(aGraph)^.I['version'],
      'approved', _Safe(aGraph)^.GetValueIndex('approved') < 0,
      'graph', graph]);
    AddMasked(result, mask);
  finally
    mask.Free;
  end;
end;

procedure AddApproval(var aAnswer: variant; const aService: IGraphService;
  const aName: RawUtf8);
var
  why: TRawUtf8DynArray;
begin
  if _Safe(aAnswer)^.B['approved'] then
    exit;
  why := aService.ApprovalReasons(aName);
  if why = nil then
    _Safe(aAnswer)^.AddValue('next', 'It only has harmless nodes: it can be ' +
      'executed now. A user has to approve it before it is published or ' +
      'activated.')
  else
  begin
    _Safe(aAnswer)^.AddValue('toApprove', TextsToVariant(why));
    _Safe(aAnswer)^.AddValue('next', 'It is not executed before a user ' +
      'approves it. No tool does this: ask the user to read it in the ' +
      'editor, then to approve it or to save it there.');
  end;
end;


{ TGraphSource }

constructor TGraphSource.Create(const aService: IGraphService);
begin
  inherited Create;
  fService := aService;
end;

procedure TGraphSource.Open(out aService: IGraphService;
  out aKeep: IInterface);
begin
  aService := fService;
  aKeep := nil;
end;


{ TGraphGrantedSource }

constructor TGraphGrantedSource.Create(const aService: IGraphService;
  aScopes: TGraphMcpScopes; const aRefusal: RawUtf8);
begin
  inherited Create(aService);
  fScopes := aScopes;
  fRefusal := aRefusal;
end;

procedure TGraphGrantedSource.Grant(aScopes: TGraphMcpScopes);
begin
  fSafe.Lock;
  fScopes := aScopes;
  fSafe.UnLock;
end;

procedure TGraphGrantedSource.Close;
var
  service: IGraphService;
begin
  fSafe.Lock;
  service := fService;
  fService := nil;
  fSafe.UnLock;
  // released out of the lock: it may be the last one
  service := nil;
end;

procedure TGraphGrantedSource.Open(out aService: IGraphService;
  out aKeep: IInterface);
begin
  aKeep := nil;
  fSafe.Lock;
  aService := fService;
  fSafe.UnLock;
  if aService = nil then
    EGraph.RaiseU('The graphs were closed by their user');
end;

function TGraphGrantedSource.Granted(aScope: TGraphMcpScope;
  out aWhy: RawUtf8): boolean;
begin
  fSafe.Lock;
  result := aScope in fScopes;
  fSafe.UnLock;
  if not result then
    FormatUtf8('% is not given: %', [GRAPH_SCOPE_TXT[aScope], fRefusal], aWhy);
end;


{ TGraphMcpTool }

constructor TGraphMcpTool.Create(aServer: TMcpServer;
  const aSource: IGraphSource);
begin
  inherited Create;
  fServer := aServer;
  fSource := aSource;
end;

procedure TGraphMcpTool.SetBuilder;
begin
  fBuilder := true;
end;

procedure TGraphMcpTool.Define(aScope: TGraphMcpScope; const aName: RawUtf8;
  const aDescription: array of RawUtf8; const aProperties, aRequired: RawUtf8);
var
  required: TRawUtf8DynArray;
  names: variant;
  i: PtrInt;
begin
  fScope := aScope;
  fName := aName;
  fDescription := '';
  for i := 0 to high(aDescription) do
  begin
    if i > 0 then
      fDescription := fDescription + #10;
    fDescription := fDescription + aDescription[i];
  end;
  required := nil;
  CsvToRawUtf8DynArray(pointer(aRequired), required);
  TDocVariantData(names).InitArrayFrom(required, JSON_FAST);
  fSchema := _ObjFast([
    'type', 'object',
    'properties', _JsonFast(aProperties),
    'required', names,
    'additionalProperties', false]);
end;

function TGraphMcpTool.GetName: RawUtf8;
begin
  result := fName;
end;

function TGraphMcpTool.GetDescription: RawUtf8;
begin
  result := fDescription;
end;

function TGraphMcpTool.GetInputSchema: variant;
begin
  // a copy: some clients need it changed, and the calls are concurrent
  result := DetachedCopy(fSchema);
end;

procedure TGraphMcpTool.CheckArguments(aArgs: PDocVariantData);
var
  known, needed: PDocVariantData;
  value: variant;
  i: PtrInt;
begin
  known := _Safe(fSchema)^.O['properties'];
  for i := 0 to aArgs^.Count - 1 do
    if known^.GetValueIndex(aArgs^.Names[i]) < 0 then
      EGraph.RaiseUtf8('% has no argument [%]: it takes %', [fName,
        aArgs^.Names[i], RawUtf8ArrayToCsv(known^.GetNames, ', ')]);
  needed := _Safe(fSchema)^.A['required'];
  for i := 0 to needed^.Count - 1 do
  begin
    value := Member(aArgs, VariantToUtf8(needed^.Values[i]));
    if VarIsEmptyOrNull(value) or
       (ValueText(value) = '') then
      EGraph.RaiseUtf8('% needs the argument [%]', [fName, needed^.Values[i]]);
  end;
end;

function TGraphMcpTool.Execute(const aArgs: variant;
  const aAuthCtx: TMcpAuthContext): variant;
var
  service: IGraphService;
  grant: IGraphGrant;
  callers: IGraphCallerSource;
  keep: IInterface;
  said: RawUtf8;
  failed: boolean;
begin
  // an agent which is known has the rights of its token, and no other one
  // - the context is not trusted to say by itself that nobody is known
  if fServer.IsProtected and
     not McpScopeSatisfied(aAuthCtx.Scopes, GRAPH_SCOPE_TXT[fScope],
       {hierarchical=}false) then
    raise EMcpInsufficientScope.CreateScope(GRAPH_SCOPE_TXT[fScope]);
  failed := false;
  try
    if Supports(fSource, IGraphGrant, grant) and
       not grant.Granted(fScope, said) then
      EGraph.RaiseU(said);
    CheckArguments(_Safe(aArgs));
    if Supports(fSource, IGraphCallerSource, callers) then
      callers.OpenFor(aAuthCtx, service, keep)
    else
      fSource.Open(service, keep);
    try
      said := VariantSaveJson(Work(service, _Safe(aArgs)));
    finally
      // the service first: it uses what is kept
      service := nil;
      keep := nil;
    end;
  except
    on E: Exception do
    begin
      failed := true;
      if E is EGraph then
        said := MaskText(StringToUtf8(E.Message))
      else
        // it may have the address of a server, or a value: not for an agent
        said := FormatUtf8('% failed (%): the log of the server may have ' +
          'the reason', [fName, E.ClassType]);
    end;
  end;
  result := _ObjFast([
    'content', _ArrFast([
      _ObjFast(['type', 'text', 'text', said])])]);
  if failed then
    _Safe(result)^.AddValue('isError', true);
end;

end.
