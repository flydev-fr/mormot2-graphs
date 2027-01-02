/// what the assistant which builds agents and teams may write of them
// - part of the mormot2-graphs project
unit harness.app.builder;

{
  *****************************************************************************

    - BuilderProblems: what is refused of a definition which an assistant
      wrote, before it is stored as a draft

    An assistant writes for a user who will read, approve and publish: so it
    only writes what tells a model what to do and what it may consume. What
    gives an agent a power is written by a user, in the editor:
    - the files it works on ("write"), its sub-agents ("allowSubAgents") and
      the files of a harness ("harness")
    - where its requests go and with which stored secret ("providerUrl",
      "providerKey")
    - what starts a program or executes commands, wherever it is written

    A member which is not known here is refused, also one which a later
    version of a definition may have: what is allowed is listed, not what is
    forbidden. Nothing which was hidden (***) nor which looks like a secret is
    written back.

    A problem is one sentence which names a member, and never repeats a value.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.agent.definition,
  harness.dom.swarm,
  harness.app.graph.mask;

/// what is refused of the definition of an agent, or of a swarm with aSwarm,
// which an assistant wrote - nil if it may be stored as a draft
// - also what ValidateAgentDefinition or ValidateSwarmDefinition refuse of
// it: nothing here knows what is stored, nor which agents are published
// - to be called before anything an assistant gave is stored
function BuilderProblems(const aDefinition: variant;
  aSwarm: boolean): TRawUtf8DynArray;


/// Validate the proposal before inheriting settings owned by the user.
/// The writer must still match the same base when it appends the draft.
function BuilderProposal(const aRow, aDefinition: variant; aSwarm: boolean;
  out aEffective: variant): TRawUtf8DynArray;

implementation

const
  /// the members which start a program or let commands be executed, in lower
  // case and without '-' nor '_'
  LAUNCHES: array[0..2] of RawUtf8 = (
    'allowrun', 'program', 'account');
  /// the longest name of a member which a problem repeats
  SHOWN_MAX = 40;
  /// a definition is flat: what is deeper is not one
  DEPTH_MAX = 8;
  ONLY_USER = ': only a user writes it, in the editor';

procedure Refuse(var aProblems: TRawUtf8DynArray; const aFormat: RawUtf8;
  const aArgs: array of const);
begin
  AddRawUtf8(aProblems, FormatUtf8(aFormat, aArgs), {nodup=}true);
end;

/// what a variant really is, when it is one of another variant
function Direct(const aValue: variant): PVarData;
begin
  result := @aValue;
  while result^.VType = (varVariant or varByRef) do
    result := result^.VPointer;
end;

function IsFalse(const aValue: variant): boolean;
var
  v: PVarData;
begin
  v := Direct(aValue);
  result := (v^.VType = varBoolean) and
            not v^.VBoolean;
end;

/// a text with nothing in it: what a definition has for what it does not use
function IsNoText(const aValue: variant): boolean;
begin
  result := VarIsStr(aValue) and
            (TrimU(VariantToUtf8(aValue)) = '');
end;

/// the name of a member as a problem says it: only one which is a plain
// name, since what an assistant gave may be a secret where a name is
function Shown(const aName: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  result := 'a member';
  if (aName = '') or
     (length(aName) > SHOWN_MAX) or
     (MaskText(aName) <> aName) then
    exit;
  for i := 1 to length(aName) do
    if not (aName[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) then
      exit;
  result := aName;
end;

/// what is refused wherever it is written: a hidden value, a secret, and
// what starts a program
procedure Scan(const aValue: variant; const aPath: RawUtf8; aDepth: integer;
  var aProblems: TRawUtf8DynArray);
var
  doc: PDocVariantData;
  name, path, text: RawUtf8;
  i: PtrInt;
begin
  if not _Safe(aValue, doc) then
  begin
    if not VarIsStr(aValue) then
      exit;
    text := VariantToUtf8(aValue);
    if PosEx(MASKED, text) > 0 then
      Refuse(aProblems, '% has %: a value which was hidden to you, or which ' +
        'looks like one. Written back, it would replace the real one',
        [aPath, MASKED])
    else if MaskText(text) <> text then
      Refuse(aProblems, 'A secret seems to be written in %: a definition ' +
        'never has one', [aPath]);
    exit;
  end;
  if aDepth > DEPTH_MAX then
  begin
    Refuse(aProblems, '% is nested deeper than a definition is', [aPath]);
    exit;
  end;
  for i := 0 to doc^.Count - 1 do
  begin
    if doc^.IsArray then
      FormatUtf8('%[%]', [aPath, i], path)
    else
    begin
      name := doc^.Names[i];
      path := Shown(name);
      if aPath <> '' then
        path := aPath + '.' + path;
      if (PosEx(MASKED, name) > 0) or
         (MaskText(name) <> name) then
        Refuse(aProblems, 'The name of % has %, or looks like a secret',
          [path, MASKED])
      else if IsSecretMember(name) then
        Refuse(aProblems, '% is where a secret would be: a definition ' +
          'never has one', [path]);
      if FindPropName(LAUNCHES, StringReplaceAll(LowerCaseU(name),
           ['_', '', '-', ''])) >= 0 then
        Refuse(aProblems, '% is refused: it starts a program of this ' +
          'computer or lets commands be executed, which only a user allows',
          [path]);
    end;
    Scan(doc^.Values[i], path, aDepth + 1, aProblems);
  end;
end;

/// what an assistant may not say of an agent
procedure AgentPolicy(doc: PDocVariantData; var aProblems: TRawUtf8DynArray);
var
  f, found: TAgentField;
  known: boolean;
  provider: RawUtf8;
  i: PtrInt;
begin
  for i := 0 to doc^.Count - 1 do
  begin
    known := false;
    found := low(TAgentField);
    for f := low(TAgentField) to high(TAgentField) do
      if AGENT_FIELDS[f] = doc^.Names[i] then
      begin
        known := true;
        found := f;
      end;
    if not known then
    begin
      Refuse(aProblems, '% is not a member which you may write of an agent',
        [Shown(doc^.Names[i])]);
      continue;
    end;
    case found of
      afDescription,
      afModel,
      afSystemPrompt,
      afMaxTurns,
      afMaxUsd,
      afTimeoutMs:
        ; // what it is told and what it may consume
      afWrite,
      afAllowSubAgents:
        if not IsFalse(doc^.Values[i]) then
          Refuse(aProblems, '% may only be false, or left out' + ONLY_USER,
            [AGENT_FIELDS[found]]);
      afHarness,
      afProviderUrl,
      afProviderKey:
        if not IsNoText(doc^.Values[i]) then
          Refuse(aProblems, '% may only be left out' + ONLY_USER,
            [AGENT_FIELDS[found]]);
      afProvider:
        begin
          // by its name only: with no address and no key of its own
          provider := '';
          if VarIsStr(doc^.Values[i]) then
            provider := TrimU(VariantToUtf8(doc^.Values[i]));
          if not VarIsStr(doc^.Values[i]) or
             ((provider <> '') and
              (provider <> AGENT_PROVIDER_DEFAULT) and
              (provider <> AGENT_PROVIDER_OPENAI) and
              (provider <> AGENT_PROVIDER_ANTHROPIC) and
              (provider <> AGENT_PROVIDER_LOCAL)) then
            Refuse(aProblems, '% is "%", "%", "%", or empty for the one ' +
              'which is set up where the agent runs', [AGENT_FIELDS[found],
              AGENT_PROVIDER_OPENAI, AGENT_PROVIDER_ANTHROPIC,
              AGENT_PROVIDER_LOCAL]);
        end;
    else
      // a member which a definition has, and which is not known here yet
      Refuse(aProblems, '% is not a member which you may write of an agent',
        [AGENT_FIELDS[found]]);
    end;
  end;
end;

/// what an assistant may not say of a swarm
procedure SwarmPolicy(doc: PDocVariantData; var aProblems: TRawUtf8DynArray);
var
  f, found: TSwarmField;
  known: boolean;
  list, item: PDocVariantData;
  i, m, k: PtrInt;
begin
  for i := 0 to doc^.Count - 1 do
  begin
    known := false;
    found := low(TSwarmField);
    for f := low(TSwarmField) to high(TSwarmField) do
      if SWARM_FIELDS[f] = doc^.Names[i] then
      begin
        known := true;
        found := f;
      end;
    if not known then
    begin
      Refuse(aProblems, '% is not a member which you may write of a swarm',
        [Shown(doc^.Names[i])]);
      continue;
    end;
    case found of
      sfEntryPoints,
      sfFlows,
      sfMaxDepth,
      sfMaxCalls,
      sfMaxUsd:
        ; // who delegates to whom, and what a run may consume
      sfMembers:
        begin
          // an agent by its name and its version: what it is and may do is
          // never said here
          list := _Safe(doc^.Values[i]);
          if list^.IsArray then
            for m := 0 to list^.Count - 1 do
            begin
              item := _Safe(list^.Values[m]);
              if not item^.IsObject then
                continue; // refused by who reads a swarm
              for k := 0 to item^.Count - 1 do
                if (item^.Names[k] <> SWARM_AGENT) and
                   (item^.Names[k] <> SWARM_VERSION) then
                  Refuse(aProblems, '%[%] only has % and %, the number of ' +
                    'a published version of this agent', [SWARM_FIELDS[found],
                    m, SWARM_AGENT, SWARM_VERSION]);
              if item^.GetValueIndex(SWARM_VERSION) < 0 then
                Refuse(aProblems, '%[%].% is required: a swarm pins each ' +
                  'agent at a version which was published', [SWARM_FIELDS[
                  found], m, SWARM_VERSION]);
            end;
        end;
    else
      Refuse(aProblems, '% is not a member which you may write of a swarm',
        [SWARM_FIELDS[found]]);
    end;
  end;
end;

function BuilderProblems(const aDefinition: variant;
  aSwarm: boolean): TRawUtf8DynArray;
var
  doc: PDocVariantData;
  said: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := nil;
  doc := _Safe(aDefinition);
  if not doc^.IsObject then
  begin
    if aSwarm then
      AddRawUtf8(result, 'The definition of a swarm is a JSON object')
    else
      AddRawUtf8(result, 'The definition of an agent is a JSON object');
    exit;
  end;
  // what is refused whoever reads it, first: the rest would be about values
  // which should not be there
  Scan(aDefinition, '', 0, result);
  if aSwarm then
    SwarmPolicy(doc, result)
  else
    AgentPolicy(doc, result);
  // then what nobody may store
  if aSwarm then
    said := ValidateSwarmDefinition(aDefinition)
  else
    said := ValidateAgentDefinition(aDefinition);
  for i := 0 to high(said) do
    AddRawUtf8(result, said[i], {nodup=}true);
end;

function BuilderProposal(const aRow, aDefinition: variant; aSwarm: boolean;
  out aEffective: variant): TRawUtf8DynArray;
var
  proposal, current: TAgentDefinition;
  stored: variant;
begin
  aEffective := aDefinition;
  result := BuilderProblems(aDefinition, aSwarm);
  if (result <> nil) or aSwarm or not _Safe(aRow)^.IsObject then
    exit;
  stored := _Safe(aRow)^.GetValueOrNull('definition');
  result := AgentDefinitionFrom(stored, current);
  if result <> nil then
    exit;
  result := AgentDefinitionFrom(aDefinition, proposal);
  if result <> nil then
    exit;
  proposal.MayWrite := current.MayWrite;
  proposal.AllowSubAgents := current.AllowSubAgents;
  proposal.Harness := current.Harness;
  if (current.ProviderUrl <> '') or (current.ProviderKey <> '') then
  begin
    if (_Safe(aDefinition)^.GetValueIndex('provider') >= 0) and
       (proposal.Provider <> current.Provider) then
    begin
      AddRawUtf8(result, 'Only the user may change a configured provider');
      exit;
    end;
    proposal.ProviderUrl := current.ProviderUrl;
    proposal.ProviderKey := current.ProviderKey;
    proposal.Provider := current.Provider;
  end;
  aEffective := AgentDefinitionToVariant(proposal);
  result := ValidateAgentDefinition(aEffective);
end;

end.
