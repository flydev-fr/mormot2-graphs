/// what a stored agent is, and what is refused of its definition
// - part of the mormot2-graphs project
unit harness.dom.agent.definition;

{
  *****************************************************************************

    - TAgentDefinition: a model, what it is told, and what it may consume
    - AgentDefinitionFrom: the only reader of what was written of an agent

    A definition is a JSON object with the members of AGENT_FIELDS, and no
    other one: who owns an agent, its versions, and whether one is approved or
    published are never said by who writes it.

    Only its model is required. It is told its system prompt, or the files of
    a harness of our own agents, never both. It has the tools of its files and
    no other one: no program, no server of tools, no command.

    The key of its provider is the name of a stored secret, as for the agent
    node: a definition never has a value which is secret.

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
  harness.dom.graph.ports;

type
  /// the members of the definition of an agent
  TAgentField = (
    afDescription,
    afModel,
    afSystemPrompt,
    afHarness,
    afAllowSubAgents,
    afWrite,
    afMaxTurns,
    afMaxUsd,
    afTimeoutMs,
    afProvider,
    afProviderUrl,
    afProviderKey);

const
  /// how each member is named, in the order they are stored
  AGENT_FIELDS: array[TAgentField] of RawUtf8 = (
    'description', 'model', 'systemPrompt', 'harness', 'allowSubAgents',
    'write', 'maxTurns', 'maxUsd', 'timeoutMs', 'provider', 'providerUrl',
    'providerKey');

  /// the provider of an agent which names none, as the agent node says it
  // - stored as ''
  AGENT_PROVIDER_DEFAULT = 'the default one';
  /// any server which speaks as OpenAI does
  AGENT_PROVIDER_OPENAI = 'openai compatible';
  AGENT_PROVIDER_ANTHROPIC = 'anthropic';
  /// model is the base name of a GGUF file on the execution host
  AGENT_PROVIDER_LOCAL = 'this computer';

  /// how many requests an agent makes when its definition does not say it
  AGENT_DEFAULT_TURNS = 20;
  /// an agent always has a last request
  AGENT_MAX_TURNS = 1000;
  /// the most an agent may be allowed to cost by itself, in USD
  AGENT_MAX_USD = 10000;
  /// the longest an agent may be allowed to work: a day
  AGENT_MAX_TIMEOUT_MS = 86400000;

  /// the longest name of an agent, in characters
  AGENT_NAME_MAX = 100;
  /// the longest texts of a definition, in bytes
  AGENT_DESCRIPTION_MAX = 500;
  AGENT_MODEL_MAX = 200;
  AGENT_PROMPT_MAX = 200000;
  AGENT_URL_MAX = 500;
  /// as the name of a stored secret
  AGENT_SECRET_MAX = 100;

type
  /// the definition of an agent, once it was read
  TAgentDefinition = record
    /// one line for who chooses an agent
    Description: RawUtf8;
    /// the name its provider gives to the model: the only required member
    Model: RawUtf8;
    /// all it is told, when it has no harness
    SystemPrompt: RawUtf8;
    /// the hash of the stored files of a harness of our own agents, or ''
    Harness: RawUtf8;
    /// let its harness have sub-agents
    AllowSubAgents: boolean;
    /// it may write the files it works on - false by default
    MayWrite: boolean;
    /// how many requests it makes at most - AGENT_DEFAULT_TURNS by default
    MaxTurns: integer;
    /// what it may cost at most by itself, in USD - 0 for no limit of its own
    MaxUsd: double;
    /// how long it may work, in milliseconds - 0 for no limit of its own
    TimeoutMs: integer;
    /// '' for the provider which is set up where it runs, or
    // AGENT_PROVIDER_OPENAI, or AGENT_PROVIDER_ANTHROPIC
    Provider: RawUtf8;
    /// the address of its provider - '' for the official one
    ProviderUrl: RawUtf8;
    /// the name of the stored secret which has the key of its provider
    ProviderKey: RawUtf8;
  end;

/// letters, digits, and _ . - only, from a letter or a digit, up to
// AGENT_NAME_MAX characters
function IsAgentName(const aName: RawUtf8): boolean;

/// the 64 hexadecimal characters, in lower case, of the hash of stored files
function IsStoredTreeHash(const aHash: RawUtf8): boolean;

/// a local model is a file name, never a path
function IsAgentModelFile(const aName: RawUtf8): boolean;

/// read the definition of an agent
// - returns what is refused of it, one sentence each, or nil if it is valid:
// a member it does not have, a value of another type, a text which names
// another value, a limit which has no end, a provider it can not have
// - aDef then has every member, with its default value if it was not given
// - a refusal names a member, and never repeats a value
function AgentDefinitionFrom(const aDefinition: variant;
  out aDef: TAgentDefinition): TRawUtf8DynArray;

/// what is refused of the definition of an agent - nil if it is valid
// - only what the definition says by itself: nothing here knows which files
// are stored
function ValidateAgentDefinition(const aDefinition: variant): TRawUtf8DynArray;

/// a definition as the JSON object which is stored and given back: every
// member of AGENT_FIELDS, in this order
function AgentDefinitionToVariant(const aDef: TAgentDefinition): variant;

/// AgentDefinitionToVariant as a text: two definitions which are the same
// have the same one
function AgentDefinitionToJson(const aDef: TAgentDefinition): RawUtf8;


implementation

const
  /// what the unsigned 64-bit integer of a variant is, for both compilers
  VAR_UINT64 = 21;
  NAME_FIRST = ['A'..'Z', 'a'..'z', '0'..'9'];
  NAME_CHARS = NAME_FIRST + ['_', '.', '-'];

procedure Refuse(var aProblems: TRawUtf8DynArray; const aFormat: RawUtf8;
  const aArgs: array of const);
begin
  AddRawUtf8(aProblems, FormatUtf8(aFormat, aArgs));
end;

function IsAgentName(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or
     (length(aName) > AGENT_NAME_MAX) or
     not (aName[1] in NAME_FIRST) then
    exit;
  for i := 2 to length(aName) do
    if not (aName[i] in NAME_CHARS) then
      exit;
  result := true;
end;

function IsStoredTreeHash(const aHash: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if length(aHash) <> 64 then
    exit;
  for i := 1 to 64 do
    if not (aHash[i] in ['0'..'9', 'a'..'f']) then
      exit;
  result := true;
end;

/// as IsSecretName of harness.app.secrets, which this layer does not know
function IsSecretNamed(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or
     (length(aName) > AGENT_SECRET_MAX) then
    exit;
  for i := 1 to length(aName) do
    if not (aName[i] in NAME_CHARS) then
      exit;
  result := true;
end;

function IsAgentModelFile(const aName: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := false;
  if (aName = '') or (length(aName) > AGENT_MODEL_MAX) or
     (aName[1] = '.') or not EndWith(aName, '.GGUF') then
    exit;
  for i := 1 to length(aName) do
    if aName[i] in [#0 .. #31, '/', '\', ':', '*', '?', '"', '<', '>', '|'] then
      exit;
  result := true;
end;

function FieldOf(const aName: RawUtf8; out aField: TAgentField): boolean;
var
  f: TAgentField;
begin
  result := true;
  for f := low(TAgentField) to high(TAgentField) do
    if AGENT_FIELDS[f] = aName then
    begin
      aField := f;
      exit;
    end;
  aField := afDescription;
  result := false;
end;

function FieldNames: RawUtf8;
var
  f: TAgentField;
begin
  result := '';
  for f := low(TAgentField) to high(TAgentField) do
  begin
    if result <> '' then
      Append(result, ', ');
    Append(result, AGENT_FIELDS[f]);
  end;
end;

/// the name of a member which is not one, if it can be repeated
/// what a variant really is, when it is one of another variant
function Direct(const aValue: variant): PVarData;
begin
  result := @aValue;
  while result^.VType = (varVariant or varByRef) do
    result := result^.VPointer;
end;

procedure TextOf(const aValue: variant; aField: TAgentField; aMax: integer;
  aLines: boolean; var aText: RawUtf8; var aProblems: TRawUtf8DynArray);
var
  i: PtrInt;
begin
  aText := '';
  if not VarIsStr(aValue) then
  begin
    Refuse(aProblems, '% should be a text', [AGENT_FIELDS[aField]]);
    exit;
  end;
  VariantToUtf8(aValue, aText);
  if not aLines then
    aText := TrimU(aText);
  if not IsValidUtf8(aText) then
  begin
    aText := '';
    Refuse(aProblems, '% is not a text in UTF-8', [AGENT_FIELDS[aField]]);
    exit;
  end;
  if length(aText) > aMax then
    Refuse(aProblems, '% is longer than % bytes', [AGENT_FIELDS[aField], aMax]);
  // an agent is the same wherever it is used: nothing of where it runs is
  // put in what it is
  if PosEx('{{', aText) > 0 then
    Refuse(aProblems, '% names another value with {{ }}, which an agent ' +
      'does not have', [AGENT_FIELDS[aField]]);
  for i := 1 to length(aText) do
    if (aText[i] < ' ') and
       not (aLines and
            (aText[i] in [#9, #10, #13])) then
    begin
      if aLines then
        Refuse(aProblems, '% has a character which is not of a text',
          [AGENT_FIELDS[aField]])
      else
        Refuse(aProblems, '% should be one line', [AGENT_FIELDS[aField]]);
      break;
    end;
end;

procedure FlagOf(const aValue: variant; aField: TAgentField;
  var aFlag: boolean; var aProblems: TRawUtf8DynArray);
var
  v: PVarData;
begin
  v := Direct(aValue);
  if v^.VType = varBoolean then
    aFlag := v^.VBoolean
  else
    Refuse(aProblems, '% should be true or false', [AGENT_FIELDS[aField]]);
end;

function IsWhole(aType: cardinal): boolean;
begin
  case aType of
    varSmallint, varInteger, varShortInt, varByte, varWord, varLongWord,
    varInt64, VAR_UINT64:
      result := true;
  else
    result := false;
  end;
end;

procedure WholeOf(const aValue: variant; aField: TAgentField;
  aMin, aMax: Int64; var aWhole: integer; var aProblems: TRawUtf8DynArray);
var
  n: Int64;
begin
  n := 0;
  if not IsWhole(Direct(aValue)^.VType) or
     not VariantToInt64(aValue, n) then
    Refuse(aProblems, '% should be a whole number', [AGENT_FIELDS[aField]])
  else if (n < aMin) or
          (n > aMax) then
    Refuse(aProblems, '% should be from % to %', [AGENT_FIELDS[aField], aMin,
      aMax])
  else
    aWhole := integer(n);
end;

procedure UsdOf(const aValue: variant; aField: TAgentField; var aUsd: double;
  var aProblems: TRawUtf8DynArray);
var
  t: cardinal;
  usd: double;
begin
  usd := 0;
  t := Direct(aValue)^.VType;
  if not (IsWhole(t) or
          (t = varSingle) or
          (t = varDouble) or
          (t = varCurrency)) or
     not VariantToDouble(aValue, usd) then
    Refuse(aProblems, '% should be a number', [AGENT_FIELDS[aField]])
  // what is not a number is neither above nor below anything
  else if not ((usd >= 0) and
               (usd <= AGENT_MAX_USD)) then
    Refuse(aProblems, '% should be from 0 to %', [AGENT_FIELDS[aField],
      AGENT_MAX_USD])
  else
    aUsd := usd;
end;

function AgentDefinitionFrom(const aDefinition: variant;
  out aDef: TAgentDefinition): TRawUtf8DynArray;
var
  doc: PDocVariantData;
  seen: array[TAgentField] of boolean;
  f: TAgentField;
  problems: TRawUtf8DynArray;
  host, port: RawUtf8;
  i: PtrInt;
begin
  problems := nil;
  aDef.Description := '';
  aDef.Model := '';
  aDef.SystemPrompt := '';
  aDef.Harness := '';
  aDef.AllowSubAgents := false;
  aDef.MayWrite := false;
  aDef.MaxTurns := AGENT_DEFAULT_TURNS;
  aDef.MaxUsd := 0;
  aDef.TimeoutMs := 0;
  aDef.Provider := '';
  aDef.ProviderUrl := '';
  aDef.ProviderKey := '';
  doc := _Safe(aDefinition);
  if not doc^.IsObject then
  begin
    AddRawUtf8(problems, 'The definition of an agent is a JSON object');
    result := problems;
    exit;
  end;
  for f := low(TAgentField) to high(TAgentField) do
    seen[f] := false;
  for i := 0 to doc^.Count - 1 do
  begin
    if not FieldOf(doc^.Names[i], f) then
    begin
      Refuse(problems, 'Unknown member of an agent definition. Allowed fields are %',
        [FieldNames]);
      continue;
    end;
    if seen[f] then
    begin
      Refuse(problems, '% is given twice', [AGENT_FIELDS[f]]);
      continue;
    end;
    seen[f] := true;
    case f of
      afDescription:
        TextOf(doc^.Values[i], f, AGENT_DESCRIPTION_MAX, {lines=}false,
          aDef.Description, problems);
      afModel:
        TextOf(doc^.Values[i], f, AGENT_MODEL_MAX, false, aDef.Model,
          problems);
      afSystemPrompt:
        TextOf(doc^.Values[i], f, AGENT_PROMPT_MAX, {lines=}true,
          aDef.SystemPrompt, problems);
      afHarness:
        TextOf(doc^.Values[i], f, 64, false, aDef.Harness, problems);
      afAllowSubAgents:
        FlagOf(doc^.Values[i], f, aDef.AllowSubAgents, problems);
      afWrite:
        FlagOf(doc^.Values[i], f, aDef.MayWrite, problems);
      afMaxTurns:
        // none would be no limit: an agent always has a last request
        WholeOf(doc^.Values[i], f, 1, AGENT_MAX_TURNS, aDef.MaxTurns,
          problems);
      afMaxUsd:
        UsdOf(doc^.Values[i], f, aDef.MaxUsd, problems);
      afTimeoutMs:
        WholeOf(doc^.Values[i], f, 0, AGENT_MAX_TIMEOUT_MS, aDef.TimeoutMs,
          problems);
      afProvider:
        TextOf(doc^.Values[i], f, AGENT_MODEL_MAX, false, aDef.Provider,
          problems);
      afProviderUrl:
        TextOf(doc^.Values[i], f, AGENT_URL_MAX, false, aDef.ProviderUrl,
          problems);
      afProviderKey:
        TextOf(doc^.Values[i], f, AGENT_URL_MAX, false, aDef.ProviderKey,
          problems);
    end;
  end;
  if aDef.Model = '' then
    AddRawUtf8(problems, 'model is required: a provider has no default one');
  // what it is told: its text, or the files of its harness
  if aDef.Harness <> '' then
  begin
    if not IsStoredTreeHash(aDef.Harness) then
      AddRawUtf8(problems, 'harness is not the hash of stored files');
    if TrimU(aDef.SystemPrompt) <> '' then
      AddRawUtf8(problems, 'harness is all an agent is told: it has no ' +
        'systemPrompt as well')
    else
      aDef.SystemPrompt := '';
  end;
  // where its model is, as the agent node says it
  if aDef.Provider = AGENT_PROVIDER_DEFAULT then
    aDef.Provider := '';
  if aDef.Provider = AGENT_PROVIDER_LOCAL then
  begin
    if not IsAgentModelFile(aDef.Model) then
      AddRawUtf8(problems, 'A local model needs a GGUF file name without a path');
    if (aDef.ProviderUrl <> '') or (aDef.ProviderKey <> '') then
      AddRawUtf8(problems, 'A local model has no address or key');
  end
  else if (aDef.Provider <> '') and
          (aDef.Provider <> AGENT_PROVIDER_OPENAI) and
          (aDef.Provider <> AGENT_PROVIDER_ANTHROPIC) then
    Refuse(problems, 'provider is "%", "%", or empty for the one which is ' +
      'set up where the agent runs', [AGENT_PROVIDER_OPENAI,
      AGENT_PROVIDER_ANTHROPIC]);
  if (aDef.Provider = '') and
     ((aDef.ProviderUrl <> '') or
      (aDef.ProviderKey <> '')) then
    AddRawUtf8(problems, 'providerUrl or providerKey is given, and provider ' +
      'does not say of which one');
  // the server alone, as who keeps a secret for some servers reads it
  if (aDef.ProviderUrl <> '') and
     not ((IdemPChar(pointer(aDef.ProviderUrl), 'HTTP://') or
           IdemPChar(pointer(aDef.ProviderUrl), 'HTTPS://')) and
          (PosExChar('?', aDef.ProviderUrl) = 0) and
          (PosExChar('#', aDef.ProviderUrl) = 0) and
          UrlServer(aDef.ProviderUrl, host, port)) then
    AddRawUtf8(problems, 'providerUrl is not the http or https address of ' +
      'a server');
  if (aDef.ProviderKey <> '') and
     not IsSecretNamed(aDef.ProviderKey) then
    AddRawUtf8(problems, 'providerKey is the name of a stored secret, with ' +
      'letters, digits, and _ . - only: never the key itself');
  result := problems;
end;

function ValidateAgentDefinition(const aDefinition: variant): TRawUtf8DynArray;
var
  def: TAgentDefinition;
begin
  result := AgentDefinitionFrom(aDefinition, def);
end;

function AgentDefinitionToVariant(const aDef: TAgentDefinition): variant;
begin
  result := _ObjFast([
    AGENT_FIELDS[afDescription], aDef.Description,
    AGENT_FIELDS[afModel], aDef.Model,
    AGENT_FIELDS[afSystemPrompt], aDef.SystemPrompt,
    AGENT_FIELDS[afHarness], aDef.Harness,
    AGENT_FIELDS[afAllowSubAgents], aDef.AllowSubAgents,
    AGENT_FIELDS[afWrite], aDef.MayWrite,
    AGENT_FIELDS[afMaxTurns], aDef.MaxTurns,
    AGENT_FIELDS[afMaxUsd], aDef.MaxUsd,
    AGENT_FIELDS[afTimeoutMs], aDef.TimeoutMs,
    AGENT_FIELDS[afProvider], aDef.Provider,
    AGENT_FIELDS[afProviderUrl], aDef.ProviderUrl,
    AGENT_FIELDS[afProviderKey], aDef.ProviderKey]);
end;

function AgentDefinitionToJson(const aDef: TAgentDefinition): RawUtf8;
begin
  result := VariantSaveJson(AgentDefinitionToVariant(aDef));
end;

end.
