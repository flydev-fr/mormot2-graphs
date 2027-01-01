/// the kinds of nodes: what each one declares, and executes
// - part of the mormot2-graphs project
unit harness.dom.graph.kinds;

{
  *****************************************************************************

    - TNodeKindInfo: what an editor needs to draw a node and its parameters
    - TNodeRun: what a node receives, and gives
    - INodeKind and TNodeKind: a kind of node - a connector is one
      implementation, registered into a TNodeRegistry
    - IFieldChoices, IPollTrigger: what some kinds can do more

    A node receives one JSON value per input port, and produces one JSON
    value, sent to all its output ports, or only to its Route port.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.agent,
  harness.dom.graph.value,
  harness.dom.graph.ports;

type
  /// one input or output of a kind of node
  TNodePort = record
    Name: RawUtf8;
    Caption: RawUtf8;
    /// free text shown to the user, e.g. 'json' or 'files'
    DataType: RawUtf8;
    /// an input which always receives an array, one item per link
    Many: boolean;
  end;
  TNodePortDynArray = array of TNodePort;

  /// one parameter of a kind of node
  TNodeField = record
    Name: RawUtf8;
    Caption: RawUtf8;
    Kind: TNodeFieldKind;
    /// used when the node does not set this parameter
    Default: RawUtf8;
    /// for nfChoice
    Choices: TRawUtf8DynArray;
    /// a graph is not valid if this parameter is void
    Required: boolean;
    /// when this parameter is of use, from the other ones: empty for always
    // - 'operation=send', 'auth=bearer|basic', 'secret!=' for not empty,
    // several of them joined by ' & '
    // - an editor shows a field only then; the node itself is not changed
    When: RawUtf8;
  end;
  TNodeFieldDynArray = array of TNodeField;

  /// what a kind of node declares, e.g. to fill the palette of an editor
  TNodeKindInfo = record
    /// stable identifier stored in the graphs, e.g. 'http.request'
    Id: RawUtf8;
    Title: RawUtf8;
    Description: RawUtf8;
    Category: RawUtf8;
    /// symbolic icon name, and accent color name
    Icon: RawUtf8;
    Accent: RawUtf8;
    /// to be changed when the same inputs give another result: the nodes
    // of this kind are then executed again
    Version: integer;
    Inputs: TNodePortDynArray;
    Outputs: TNodePortDynArray;
    Fields: TNodeFieldDynArray;
    /// what a user needs to know to use this kind, in a few plain lines
    Help: RawUtf8;
    /// the members of what this kind gives, when they are always the same
    // - an editor offers them before the node ever ran
    Gives: TRawUtf8DynArray;
    /// a node of this kind only computes, waits, or reads public addresses:
    // a graph which an agent wrote may execute it before a user approves it
    // - as long as it names no secret nor credential: see
    // harness.app.graph.guard - false for a kind which does not say so
    Harmless: boolean;
  end;
  TNodeKindInfoDynArray = array of TNodeKindInfo;

  /// what a node receives, and should fill
  // - a node fails if its Execute raises an exception
  TNodeRun = class
  public
    /// identifier of the node in its graph
    NodeId: RawUtf8;
    /// approved catalogue content, separate from the graph's parameters
    AgentDefinition: variant;
    /// Tools admitted at launch. Never read from, or written to, graph JSON.
    GraphToolBinding: variant;
    /// object with one value per parameter, templates being replaced
    Params: variant;
    /// object with one value per input port which received something
    Inputs: variant;
    /// what was given when the graph was started
    RunInput: variant;
    /// may be nil
    Cancel: ICancelToken;
    /// 1 for the first try
    Attempt: integer;
    /// why the previous attempt failed
    PreviousError: RawUtf8;
    /// the execution engine context, for the nodes which need it
    Host: TObject;
    /// the produced value
    Output: variant;
    /// name of the only output port to follow - '' for all of them
    Route: RawUtf8;
    /// cost of this execution - kept even if the node failed
    Usd: double;
    /// to be set to false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession identifier
    Session: TID;
    /// where the secrets are - may be nil
    Secrets: ISecretStore;
    /// where the credentials are - may be nil
    Credentials: ICredentialStore;
    /// an agent wrote this graph and no user approved it since: a harmless
    // kind which calls a server uses IHttpPort.CallPublic
    PublicOnly: boolean;
    /// a parameter as text
    function Param(const aName: RawUtf8): RawUtf8;
    function ParamInt(const aName: RawUtf8; aDefault: Int64 = 0): Int64;
    function ParamBool(const aName: RawUtf8): boolean;
    /// the secret named by a nfSecret parameter - '' if this parameter is void
    // - raise EGraph if this secret is unknown
    // - aUrl is where the node will send it: a secret which is kept for some
    // servers is given for them only, and never without aUrl
    function Secret(const aName: RawUtf8; const aUrl: RawUtf8 = ''): SpiUtf8;
    /// the credential named by a nfCredential parameter, as an object
    // - returns false if this parameter is void
    // - raise EGraph if it is unknown, or kept for other servers than the
    // one of aUrl
    function Credential(const aParam, aUrl: RawUtf8; out aName: RawUtf8;
      out aFields: variant): boolean;
    /// the value of an input port - returns false if it received nothing
    function Input(const aPort: RawUtf8; out aValue: variant): boolean;
  end;

  /// a kind of node: a trigger, an agent, a connector...
  // - Execute may be called from several threads at once
  INodeKind = interface
    ['{7B5C0A11-2F64-4E7B-9C1D-0E5A6B7C8D91}']
    function Info: TNodeKindInfo;
    procedure Execute(aRun: TNodeRun);
    /// what its result depends on, beside its parameters and inputs
    // - a node is executed again when this text changes
    function Stamp(const aParams: variant): RawUtf8;
  end;

  /// a kind of node which knows what is wrong in its parameters before a run
  // - ValidateGraph asks it, so a graph which could not run is not stored
  INodeCheck = interface
    ['{5D1F0C3A-8B27-4E96-A1D4-3C6E9F2B7A58}']
    /// what is wrong, each as the end of a sentence which begins with the
    // node - nil when nothing is
    // - a parameter may still have {{..}} in it: only say what is sure
    function Problems(const aParams: variant): TRawUtf8DynArray;
  end;

  /// base class of the kinds of nodes
  TNodeKind = class(TInterfacedObject, INodeKind)
  protected
    fInfo: TNodeKindInfo;
    fWhenFields, fWhenTexts: TRawUtf8DynArray;
    procedure AddInput(const aName, aCaption: RawUtf8;
      const aDataType: RawUtf8 = 'json'; aMany: boolean = false);
    procedure Required(const aFields: array of RawUtf8);
    /// a parameter as a node has it, or the default of its field, trimmed
    function ParamOf(const aParams: variant; const aName: RawUtf8): RawUtf8;
    procedure Gives(const aNames: array of RawUtf8);
    procedure Help(const aLines: array of RawUtf8);
    /// these fields are of use only when aCondition is true
    // - may be called before or after their AddField
    procedure When(const aCondition: RawUtf8; const aFields: array of RawUtf8);
    procedure AddOutput(const aName, aCaption: RawUtf8;
      const aDataType: RawUtf8 = 'json');
    procedure AddField(const aName, aCaption: RawUtf8;
      aKind: TNodeFieldKind = nfText; const aDefault: RawUtf8 = '';
      const aChoices: RawUtf8 = '');
  public
    constructor Create(const aId, aTitle, aDescription, aCategory, aIcon,
      aAccent: RawUtf8); reintroduce;
    // INodeKind methods
    function Info: TNodeKindInfo;
    procedure Execute(aRun: TNodeRun); virtual; abstract;
    /// '' by default
    function Stamp(const aParams: variant): RawUtf8; virtual;
  end;

  /// a kind of node which can say what a nfLookup field may be
  IFieldChoices = interface
    ['{9A4D1C63-0E27-4B5F-8C1A-3F6B2D7E9051}']
    /// an array of {"value":"..","text":".."}, from the parameters of a node
    // as they are written
    // - raise an exception if it can not be known
    function Choices(const aField: RawUtf8; const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;

  /// a kind of trigger which asks a server what is there
  // - harness.serv.triggers starts one run for each item which was not there
  // the time before
  IPollTrigger = interface
    ['{2C9E4B70-6A13-4F8D-9B25-7D0E1A3C5F46}']
    /// seconds between two questions, from the parameters of a node
    function PollEvery(const aParams: variant): integer;
    /// what is there now, the most recent first: an array of objects, each
    // with an "id"
    // - raise an exception if the server could not be asked
    function Poll(const aParams: variant;
      const aCredentials: ICredentialStore): variant;
  end;

  /// the known kinds of nodes
  // - to be filled before use, then is thread-safe
  TNodeRegistry = class(TSynPersistent)
  protected
    fKinds: array of INodeKind;
    fIds: TRawUtf8DynArray;
  public
    /// raise EGraph if this identifier is already known
    procedure Register(const aKind: INodeKind);
    /// returns nil if unknown
    function Find(const aId: RawUtf8): INodeKind;
    function Catalog: TNodeKindInfoDynArray;
  end;

const
  /// the output which every node has: it receives {"message":..} when the
  // node failed and its "onError" setting is "continue"
  ERROR_PORT = 'error';
  /// the member of the input of a run which names the trigger which started
  // it: the other triggers of the graph then start nothing
  TRIGGER_MEMBER = '_trigger';
  /// the member of the input of a run which is the item a IPollTrigger found
  POLL_ITEM = 'item';

/// These fields describe what the next node needs, even for a published agent.
function AgentOutputField(const aName: RawUtf8): boolean;

/// true if one of these ports has this name
function HasPort(const aPorts: TNodePortDynArray; const aName: RawUtf8): boolean;

function ToVariant(const aInfo: TNodeKindInfo): variant; overload;
function ToVariant(const aCatalog: TNodeKindInfoDynArray): variant; overload;


implementation

function AgentOutputField(const aName: RawUtf8): boolean;
begin
  result := (aName = 'outputSchema') or
            (aName = 'outputRules') or
            (aName = 'maxRepairs');
end;

function HasPort(const aPorts: TNodePortDynArray; const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  for i := 0 to high(aPorts) do
    if aPorts[i].Name = aName then
      exit;
  result := false;
end;


{ TNodeRun }

function TNodeRun.Param(const aName: RawUtf8): RawUtf8;
var
  v: variant;
begin
  if DocGet(Params, aName, v) then
    result := ValueText(v)
  else
    result := '';
end;

function TNodeRun.ParamInt(const aName: RawUtf8; aDefault: Int64): Int64;
var
  txt: RawUtf8;
  err: integer;
begin
  txt := TrimU(Param(aName));
  result := GetInt64(pointer(txt), err);
  if (txt = '') or
     (err <> 0) then
    result := aDefault;
end;

function TNodeRun.Secret(const aName, aUrl: RawUtf8): SpiUtf8;
var
  name, hosts: RawUtf8;
begin
  result := '';
  name := TrimU(Param(aName));
  if name = '' then
    exit;
  if (Secrets = nil) or
     not Secrets.Get(name, result, @hosts) then
    EGraphFailure.RaiseKind('credential', 0,
      'The secret [%] is unknown', [name]);
  try
    KeptFor('secret', name, hosts, aUrl);
  except
    FillZero(result);
    raise;
  end;
end;

function TNodeRun.Credential(const aParam, aUrl: RawUtf8; out aName: RawUtf8;
  out aFields: variant): boolean;
var
  json: SpiUtf8;
  hosts: RawUtf8;
begin
  aName := TrimU(Param(aParam));
  result := aName <> '';
  if not result then
    exit;
  if (Credentials = nil) or
     not Credentials.GetCredential(aName, json, hosts) then
    EGraphFailure.RaiseKind('credential', 0,
      'The credential [%] is unknown', [aName]);
  try
    KeptFor('credential', aName, hosts, aUrl);
    aFields := _Json(json, JSON_FAST);
  finally
    FillZero(json);
  end;
end;
function TNodeRun.ParamBool(const aName: RawUtf8): boolean;
var
  txt: RawUtf8;
begin
  txt := TrimU(Param(aName));
  result := (txt = '1') or
            IdemPropNameU(txt, 'true') or
            IdemPropNameU(txt, 'yes');
end;

function TNodeRun.Input(const aPort: RawUtf8; out aValue: variant): boolean;
begin
  result := DocGet(Inputs, aPort, aValue);
end;


{ TNodeKind }

constructor TNodeKind.Create(const aId, aTitle, aDescription, aCategory, aIcon,
  aAccent: RawUtf8);
begin
  inherited Create;
  fInfo.Id := aId;
  fInfo.Title := aTitle;
  fInfo.Description := aDescription;
  fInfo.Category := aCategory;
  fInfo.Icon := aIcon;
  fInfo.Accent := aAccent;
  fInfo.Version := 1;
end;

procedure TNodeKind.When(const aCondition: RawUtf8;
  const aFields: array of RawUtf8);
var
  i, f: PtrInt;
begin
  for i := 0 to high(aFields) do
  begin
    AddRawUtf8(fWhenFields, aFields[i]);
    AddRawUtf8(fWhenTexts, aCondition);
    for f := 0 to high(fInfo.Fields) do
      if fInfo.Fields[f].Name = aFields[i] then
        fInfo.Fields[f].When := aCondition;
  end;
end;

procedure TNodeKind.Help(const aLines: array of RawUtf8);
var
  i: PtrInt;
begin
  for i := 0 to high(aLines) do
  begin
    if fInfo.Help <> '' then
      fInfo.Help := fInfo.Help + #10;
    fInfo.Help := fInfo.Help + aLines[i];
  end;
end;

procedure TNodeKind.Gives(const aNames: array of RawUtf8);
var
  i: PtrInt;
begin
  for i := 0 to high(aNames) do
    AddRawUtf8(fInfo.Gives, aNames[i]);
end;

procedure TNodeKind.Required(const aFields: array of RawUtf8);
var
  i, f: PtrInt;
begin
  for i := 0 to high(aFields) do
    for f := 0 to high(fInfo.Fields) do
      if fInfo.Fields[f].Name = aFields[i] then
        fInfo.Fields[f].Required := true;
end;

function TNodeKind.ParamOf(const aParams: variant;
  const aName: RawUtf8): RawUtf8;
var
  value: variant;
  f: PtrInt;
begin
  result := '';
  if DocGet(aParams, aName, value) then
    result := ValueText(value)
  else
    for f := 0 to high(fInfo.Fields) do
      if fInfo.Fields[f].Name = aName then
        result := fInfo.Fields[f].Default;
  TrimSelf(result);
end;

procedure TNodeKind.AddInput(const aName, aCaption, aDataType: RawUtf8;
  aMany: boolean);
var
  n: PtrInt;
begin
  n := length(fInfo.Inputs);
  SetLength(fInfo.Inputs, n + 1);
  fInfo.Inputs[n].Name := aName;
  fInfo.Inputs[n].Caption := aCaption;
  fInfo.Inputs[n].DataType := aDataType;
  fInfo.Inputs[n].Many := aMany;
end;

procedure TNodeKind.AddOutput(const aName, aCaption, aDataType: RawUtf8);
var
  n: PtrInt;
begin
  n := length(fInfo.Outputs);
  SetLength(fInfo.Outputs, n + 1);
  fInfo.Outputs[n].Name := aName;
  fInfo.Outputs[n].Caption := aCaption;
  fInfo.Outputs[n].DataType := aDataType;
end;

procedure TNodeKind.AddField(const aName, aCaption: RawUtf8;
  aKind: TNodeFieldKind; const aDefault, aChoices: RawUtf8);
var
  n, i: PtrInt;
begin
  n := length(fInfo.Fields);
  SetLength(fInfo.Fields, n + 1);
  fInfo.Fields[n].Name := aName;
  fInfo.Fields[n].Caption := aCaption;
  fInfo.Fields[n].Kind := aKind;
  fInfo.Fields[n].Default := aDefault;
  CsvToRawUtf8DynArray(pointer(aChoices), fInfo.Fields[n].Choices);
  for i := 0 to high(fWhenFields) do
    if fWhenFields[i] = aName then
      fInfo.Fields[n].When := fWhenTexts[i];
end;

function TNodeKind.Stamp(const aParams: variant): RawUtf8;
begin
  result := '';
end;

function TNodeKind.Info: TNodeKindInfo;
begin
  result := fInfo;
end;


{ TNodeRegistry }

procedure TNodeRegistry.Register(const aKind: INodeKind);
var
  id: RawUtf8;
  n: PtrInt;
begin
  id := aKind.Info.Id;
  if HasPort(aKind.Info.Outputs, ERROR_PORT) then
    EGraph.RaiseUtf8('%.Register: [%] is the output of every node', [self,
      ERROR_PORT]);
  if (id = '') or
     (FindRawUtf8(fIds, id) >= 0) then
    EGraph.RaiseUtf8('%.Register: [%] is empty or already known', [self, id]);
  AddRawUtf8(fIds, id);
  n := length(fKinds);
  SetLength(fKinds, n + 1);
  fKinds[n] := aKind;
end;

function TNodeRegistry.Find(const aId: RawUtf8): INodeKind;
var
  i: PtrInt;
begin
  i := FindRawUtf8(fIds, aId);
  if i < 0 then
    result := nil
  else
    result := fKinds[i];
end;

function TNodeRegistry.Catalog: TNodeKindInfoDynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(fKinds));
  for i := 0 to high(fKinds) do
    result[i] := fKinds[i].Info;
end;

function PortsToVariant(const aPorts: TNodePortDynArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(length(aPorts), dvArray);
  for i := 0 to high(aPorts) do
    TDocVariantData(result).AddItem(_ObjFast([
      'name', aPorts[i].Name,
      'caption', aPorts[i].Caption,
      'type', aPorts[i].DataType,
      'many', aPorts[i].Many]));
end;

function ToVariant(const aInfo: TNodeKindInfo): variant;
var
  fields, choices, gives: variant;
  i, j: PtrInt;
begin
  TDocVariantData(gives).InitFast(dvArray);
  for i := 0 to high(aInfo.Gives) do
    TDocVariantData(gives).AddItemText(aInfo.Gives[i]);
  TDocVariantData(fields).InitFast(length(aInfo.Fields), dvArray);
  for i := 0 to high(aInfo.Fields) do
  begin
    TDocVariantData(choices).InitFast(dvArray);
    for j := 0 to high(aInfo.Fields[i].Choices) do
      TDocVariantData(choices).AddItemText(aInfo.Fields[i].Choices[j]);
    TDocVariantData(fields).AddItem(_ObjFast([
      'name', aInfo.Fields[i].Name,
      'caption', aInfo.Fields[i].Caption,
      'kind', ToText(aInfo.Fields[i].Kind),
      'default', aInfo.Fields[i].Default,
      'choices', choices,
      'required', aInfo.Fields[i].Required,
      'when', aInfo.Fields[i].When]));
    VarClear(choices);
  end;
  result := _ObjFast([
    'id', aInfo.Id,
    'title', aInfo.Title,
    'description', aInfo.Description,
    'category', aInfo.Category,
    'icon', aInfo.Icon,
    'accent', aInfo.Accent,
    'inputs', PortsToVariant(aInfo.Inputs),
    'outputs', PortsToVariant(aInfo.Outputs),
    'gives', gives,
    'help', aInfo.Help,
    'harmless', aInfo.Harmless,
    'fields', fields]);
end;

function ToVariant(const aCatalog: TNodeKindInfoDynArray): variant;
var
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(length(aCatalog), dvArray);
  for i := 0 to high(aCatalog) do
    TDocVariantData(result).AddItem(ToVariant(aCatalog[i]));
end;

end.
