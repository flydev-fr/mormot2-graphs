/// what a stored swarm is, and what is refused of its definition
// - part of the mormot2-graphs project
unit harness.dom.swarm;

{
  *****************************************************************************

    - TSwarmDefinition: some agents, where a run enters, and who may delegate
      to whom
    - SwarmDefinitionFrom: the only reader of what was written of a swarm

    A definition is a JSON object with the members of SWARM_FIELDS, and no
    other one: who owns a swarm, its versions, and whether one is published
    are never said by who writes it.

    A member is a stored agent at one of its versions, and nothing else: what
    an agent is, and what it may do, is only said by its own definition. A
    name has no case, as where the agents are stored.

    A flow lets one member delegate to another one, one at a time. Two
    members may delegate to each other: a loop is refused when it happens,
    by who runs the swarm, and not here.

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
  harness.dom.agent.definition;

type
  /// the members of the definition of a swarm
  TSwarmField = (
    sfMembers,
    sfEntryPoints,
    sfFlows,
    sfMaxDepth,
    sfMaxCalls,
    sfMaxUsd);

const
  /// how each member is named, in the order they are stored
  SWARM_FIELDS: array[TSwarmField] of RawUtf8 = (
    'members', 'entryPoints', 'communicationFlows', 'maxDepth', 'maxCalls',
    'maxUsd');
  /// what a member of "members" has
  SWARM_AGENT = 'agent';
  SWARM_VERSION = 'version';
  /// what a member also has once its swarm is resolved, and only then
  SWARM_DEFINITION = 'definition';
  /// what a member of "communicationFlows" has
  SWARM_FROM = 'from';
  SWARM_TO = 'to';
  SWARM_MODE = 'mode';
  /// the only way an agent talks to another one
  SWARM_MODE_DELEGATE = 'delegate';

  /// how many agents a swarm has at most
  SWARM_MAX_MEMBERS = 32;
  /// how many delegations follow each other, when a definition does not say
  SWARM_DEFAULT_DEPTH = 4;
  SWARM_MAX_DEPTH = 16;
  /// how many delegations a run makes in all, when a definition does not say
  SWARM_DEFAULT_CALLS = 16;
  SWARM_MAX_CALLS = 256;
  /// the most a swarm may be allowed to cost, in USD
  SWARM_MAX_USD = AGENT_MAX_USD;

type
  /// a stored agent, at one of its published versions
  TSwarmMember = record
    Agent: RawUtf8;
    Version: integer;
  end;
  TSwarmMemberDynArray = array of TSwarmMember;

  /// a member which may delegate to another one
  // - both named as their TSwarmMember.Agent
  TSwarmFlow = record
    Source: RawUtf8;
    Target: RawUtf8;
  end;
  TSwarmFlowDynArray = array of TSwarmFlow;

  /// the definition of a swarm, once it was read
  TSwarmDefinition = record
    Members: TSwarmMemberDynArray;
    /// the members a run may enter by, as their TSwarmMember.Agent: at least
    // one
    EntryPoints: TRawUtf8DynArray;
    Flows: TSwarmFlowDynArray;
    /// how many delegations follow each other at most
    MaxDepth: integer;
    /// how many delegations a run makes at most
    MaxCalls: integer;
    /// what a run may cost at most, in USD - 0 for no limit of its own
    MaxUsd: double;
  end;

/// read the definition of a swarm
// - returns what is refused of it, one sentence each, or nil if it is valid
// - aDef then has every member, with its default value if it was not given,
// and each agent named as its member names it
// - a refusal says where, and never repeats a value
// - nothing here knows which agents are stored
function SwarmDefinitionFrom(const aDefinition: variant;
  out aDef: TSwarmDefinition): TRawUtf8DynArray;

/// what is refused of the definition of a swarm - nil if it is valid
function ValidateSwarmDefinition(const aDefinition: variant): TRawUtf8DynArray;

/// the index of a member by the name of its agent, which has no case - -1 if
// it is not one
function SwarmMemberIndex(const aDef: TSwarmDefinition;
  const aAgent: RawUtf8): PtrInt;

/// a definition as the JSON object which is stored and given back: every
// member of SWARM_FIELDS, in this order
// - aAgents, when it has one value for each member, is the definition of
// each agent: what is executed, and never what is stored
function SwarmDefinitionToVariant(const aDef: TSwarmDefinition;
  const aAgents: TVariantDynArray = nil): variant;

/// SwarmDefinitionToVariant as a text: two definitions which are the same
// have the same one
function SwarmDefinitionToJson(const aDef: TSwarmDefinition): RawUtf8;


implementation

const
  /// what the unsigned 64-bit integer of a variant is, for both compilers
  VAR_UINT64 = 21;

/// what a variant really is, when it is one of another variant
function Direct(const aValue: variant): PVarData;
begin
  result := @aValue;
  while result^.VType = (varVariant or varByRef) do
    result := result^.VPointer;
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

function WholeOf(const aValue: variant; out aWhole: Int64): boolean;
begin
  aWhole := 0;
  result := IsWhole(Direct(aValue)^.VType) and
            VariantToInt64(aValue, aWhole);
end;

function TextOf(const aValue: variant; out aText: RawUtf8): boolean;
begin
  aText := '';
  result := VarIsStr(aValue);
  if result then
    VariantToUtf8(aValue, aText);
end;

function SwarmMemberIndex(const aDef: TSwarmDefinition;
  const aAgent: RawUtf8): PtrInt;
var
  i: PtrInt;
begin
  result := -1;
  if aAgent = '' then
    exit;
  // the name of an agent only has letters of ASCII
  for i := 0 to high(aDef.Members) do
    if IdemPropNameU(aDef.Members[i].Agent, aAgent) then
    begin
      result := i;
      exit;
    end;
end;

function SwarmDefinitionFrom(const aDefinition: variant;
  out aDef: TSwarmDefinition): TRawUtf8DynArray;
var
  problems: TRawUtf8DynArray;
  doc: PDocVariantData;
  at: array[TSwarmField] of PtrInt;
  f, found: TSwarmField;
  i: PtrInt;

  procedure Refuse(const aFormat: RawUtf8; const aArgs: array of const);
  begin
    AddRawUtf8(problems, FormatUtf8(aFormat, aArgs));
  end;

  /// the member a text names, as it names its agent - '' once refused
  function MemberNamed(const aValue: variant; const aWhere: RawUtf8): RawUtf8;
  var
    name: RawUtf8;
    m: PtrInt;
  begin
    result := '';
    m := -1;
    if TextOf(aValue, name) then
      m := SwarmMemberIndex(aDef, name);
    if m < 0 then
      Refuse('% is not the agent of a member', [aWhere])
    else
      result := aDef.Members[m].Agent;
  end;

  procedure ReadMembers(const aValue: variant);
  var
    list, item: PDocVariantData;
    i, k, same: PtrInt;
    name: RawUtf8;
    number: Int64;
    hasAgent, hasVersion: boolean;
  begin
    list := _Safe(aValue);
    if not list^.IsArray or
       (list^.Count = 0) then
    begin
      Refuse('% should be a list of at least one {"%","%"}',
        [SWARM_FIELDS[sfMembers], SWARM_AGENT, SWARM_VERSION]);
      exit;
    end;
    if list^.Count > SWARM_MAX_MEMBERS then
    begin
      Refuse('% has more than % agents', [SWARM_FIELDS[sfMembers],
        SWARM_MAX_MEMBERS]);
      exit;
    end;
    SetLength(aDef.Members, list^.Count);
    for i := 0 to list^.Count - 1 do
    begin
      item := _Safe(list^.Values[i]);
      if not item^.IsObject then
      begin
        Refuse('members[%] should be an object with % and %', [i, SWARM_AGENT,
          SWARM_VERSION]);
        continue;
      end;
      name := '';
      number := 0;
      hasAgent := false;
      hasVersion := false;
      for k := 0 to item^.Count - 1 do
        if item^.Names[k] = SWARM_AGENT then
        begin
          if hasAgent then
            Refuse('members[%].% is given twice', [i, SWARM_AGENT])
          else if not TextOf(item^.Values[k], name) or
                  not IsAgentName(name) then
          begin
            name := '';
            Refuse('members[%].% should be the name of an agent', [i,
              SWARM_AGENT]);
          end;
          hasAgent := true;
        end
        else if item^.Names[k] = SWARM_VERSION then
        begin
          if hasVersion then
            Refuse('members[%].% is given twice', [i, SWARM_VERSION])
          else if not WholeOf(item^.Values[k], number) or
                  (number < 1) or
                  (number > maxInt) then
          begin
            number := 0;
            // what is published now would change what the swarm is
            Refuse('members[%].% should be the number, from 1, of a ' +
              'published version of its agent', [i, SWARM_VERSION]);
          end;
          hasVersion := true;
        end
        else
          Refuse('members[%] has a member which is neither % nor %: what ' +
            'an agent is and may do is only said by its own definition',
            [i, SWARM_AGENT, SWARM_VERSION]);
      if not hasAgent then
        Refuse('members[%].% is required', [i, SWARM_AGENT]);
      if not hasVersion then
        Refuse('members[%].% is required: a swarm names each agent at one ' +
          'version', [i, SWARM_VERSION]);
      same := SwarmMemberIndex(aDef, name);
      if same >= 0 then
        Refuse('members[%] is the agent of members[%] again', [i, same])
      else
        aDef.Members[i].Agent := name;
      aDef.Members[i].Version := integer(number);
    end;
  end;

  procedure ReadEntryPoints(const aValue: variant);
  var
    list: PDocVariantData;
    i: PtrInt;
    name: RawUtf8;
  begin
    list := _Safe(aValue);
    if not list^.IsArray or
       (list^.Count = 0) then
    begin
      Refuse('% should be a list of at least one agent of %',
        [SWARM_FIELDS[sfEntryPoints], SWARM_FIELDS[sfMembers]]);
      exit;
    end;
    for i := 0 to list^.Count - 1 do
    begin
      name := MemberNamed(list^.Values[i], FormatUtf8('%[%]',
        [SWARM_FIELDS[sfEntryPoints], i]));
      if name = '' then
        continue;
      if FindRawUtf8(aDef.EntryPoints, name) >= 0 then
        Refuse('%[%] is given twice', [SWARM_FIELDS[sfEntryPoints], i])
      else
        AddRawUtf8(aDef.EntryPoints, name);
    end;
  end;

  procedure ReadFlows(const aValue: variant);
  var
    list, item: PDocVariantData;
    i, k, n: PtrInt;
    source, target, mode, where: RawUtf8;
    seen: array[0 .. 2] of boolean;
    ok: boolean;
  begin
    list := _Safe(aValue);
    if not list^.IsArray then
    begin
      Refuse('% should be a list of {"%","%","%"}', [SWARM_FIELDS[sfFlows],
        SWARM_FROM, SWARM_TO, SWARM_MODE]);
      exit;
    end;
    // each pair of members once, in each direction
    if list^.Count > SWARM_MAX_MEMBERS * (SWARM_MAX_MEMBERS - 1) then
    begin
      Refuse('% has more flows than its agents can have',
        [SWARM_FIELDS[sfFlows]]);
      exit;
    end;
    for i := 0 to list^.Count - 1 do
    begin
      FormatUtf8('%[%]', [SWARM_FIELDS[sfFlows], i], where);
      item := _Safe(list^.Values[i]);
      if not item^.IsObject then
      begin
        Refuse('% should be an object with %, % and %', [where, SWARM_FROM,
          SWARM_TO, SWARM_MODE]);
        continue;
      end;
      source := '';
      target := '';
      seen[0] := false;
      seen[1] := false;
      seen[2] := false;
      ok := true;
      for k := 0 to item^.Count - 1 do
      begin
        if item^.Names[k] = SWARM_FROM then
          n := 0
        else if item^.Names[k] = SWARM_TO then
          n := 1
        else if item^.Names[k] = SWARM_MODE then
          n := 2
        else
        begin
          Refuse('% has a member which is not %, % nor %', [where, SWARM_FROM,
            SWARM_TO, SWARM_MODE]);
          ok := false;
          continue;
        end;
        if seen[n] then
        begin
          Refuse('%.% is given twice', [where, item^.Names[k]]);
          ok := false;
          continue;
        end;
        seen[n] := true;
        case n of
          0:
            source := MemberNamed(item^.Values[k], where + '.' + SWARM_FROM);
          1:
            target := MemberNamed(item^.Values[k], where + '.' + SWARM_TO);
          2:
            if not TextOf(item^.Values[k], mode) or
               (mode <> SWARM_MODE_DELEGATE) then
            begin
              Refuse('%.% should be "%": an agent only delegates to ' +
                'another one', [where, SWARM_MODE, SWARM_MODE_DELEGATE]);
              ok := false;
            end;
        end;
      end;
      if not (seen[0] and seen[1] and seen[2]) then
      begin
        Refuse('% should have %, % and %', [where, SWARM_FROM, SWARM_TO,
          SWARM_MODE]);
        continue;
      end;
      if not ok or
         (source = '') or
         (target = '') then
        continue;
      if source = target then
      begin
        Refuse('% goes from an agent to itself', [where]);
        continue;
      end;
      n := 0;
      while (n < length(aDef.Flows)) and
            not ((aDef.Flows[n].Source = source) and
                 (aDef.Flows[n].Target = target)) do
        inc(n);
      if n < length(aDef.Flows) then
      begin
        Refuse('% is %[%] again', [where, SWARM_FIELDS[sfFlows], n]);
        continue;
      end;
      SetLength(aDef.Flows, n + 1);
      aDef.Flows[n].Source := source;
      aDef.Flows[n].Target := target;
    end;
  end;

  procedure ReadLimit(aField: TSwarmField; aMax: integer; var aLimit: integer);
  var
    n: Int64;
  begin
    if not WholeOf(doc^.Values[at[aField]], n) then
      Refuse('% should be a whole number', [SWARM_FIELDS[aField]])
    // none would be no limit: a swarm always has a last delegation
    else if (n < 1) or
            (n > aMax) then
      Refuse('% should be from 1 to %', [SWARM_FIELDS[aField], aMax])
    else
      aLimit := integer(n);
  end;

  procedure ReadUsd;
  var
    t: cardinal;
    usd: double;
  begin
    usd := 0;
    t := Direct(doc^.Values[at[sfMaxUsd]])^.VType;
    if not (IsWhole(t) or
            (t = varSingle) or
            (t = varDouble) or
            (t = varCurrency)) or
       not VariantToDouble(doc^.Values[at[sfMaxUsd]], usd) then
      Refuse('% should be a number', [SWARM_FIELDS[sfMaxUsd]])
    // what is not a number is neither above nor below anything
    else if not ((usd >= 0) and
                 (usd <= SWARM_MAX_USD)) then
      Refuse('% should be from 0 to %', [SWARM_FIELDS[sfMaxUsd],
        SWARM_MAX_USD])
    else
      aDef.MaxUsd := usd;
  end;

begin
  problems := nil;
  aDef.Members := nil;
  aDef.EntryPoints := nil;
  aDef.Flows := nil;
  aDef.MaxDepth := SWARM_DEFAULT_DEPTH;
  aDef.MaxCalls := SWARM_DEFAULT_CALLS;
  aDef.MaxUsd := 0;
  doc := _Safe(aDefinition);
  if not doc^.IsObject then
  begin
    AddRawUtf8(problems, 'The definition of a swarm is a JSON object');
    result := problems;
    exit;
  end;
  for f := low(TSwarmField) to high(TSwarmField) do
    at[f] := -1;
  for i := 0 to doc^.Count - 1 do
  begin
    found := low(TSwarmField);
    while (found < high(TSwarmField)) and
          (SWARM_FIELDS[found] <> doc^.Names[i]) do
      inc(found);
    if SWARM_FIELDS[found] <> doc^.Names[i] then
      Refuse('Unknown member of a swarm definition. Allowed fields are %',
        ['members, entryPoints, communicationFlows, maxDepth, maxCalls, maxUsd'])
    else if at[found] >= 0 then
      Refuse('% is given twice', [SWARM_FIELDS[found]])
    else
      at[found] := i;
  end;
  // the agents first: the others name them, wherever they were written
  if at[sfMembers] < 0 then
    Refuse('% is required', [SWARM_FIELDS[sfMembers]])
  else
    ReadMembers(doc^.Values[at[sfMembers]]);
  if at[sfEntryPoints] < 0 then
    Refuse('% is required: a run enters by one of its agents',
      [SWARM_FIELDS[sfEntryPoints]])
  else
    ReadEntryPoints(doc^.Values[at[sfEntryPoints]]);
  if at[sfFlows] >= 0 then
    ReadFlows(doc^.Values[at[sfFlows]]);
  if at[sfMaxDepth] >= 0 then
    ReadLimit(sfMaxDepth, SWARM_MAX_DEPTH, aDef.MaxDepth);
  if at[sfMaxCalls] >= 0 then
    ReadLimit(sfMaxCalls, SWARM_MAX_CALLS, aDef.MaxCalls);
  if at[sfMaxUsd] >= 0 then
    ReadUsd;
  result := problems;
end;

function ValidateSwarmDefinition(const aDefinition: variant): TRawUtf8DynArray;
var
  def: TSwarmDefinition;
begin
  result := SwarmDefinitionFrom(aDefinition, def);
end;

function SwarmDefinitionToVariant(const aDef: TSwarmDefinition;
  const aAgents: TVariantDynArray): variant;
var
  members, entries, flows: variant;
  i: PtrInt;
begin
  TDocVariantData(members).InitFast(dvArray);
  for i := 0 to high(aDef.Members) do
    if length(aAgents) = length(aDef.Members) then
      TDocVariantData(members).AddItem(_ObjFast([
        SWARM_AGENT, aDef.Members[i].Agent,
        SWARM_VERSION, aDef.Members[i].Version,
        SWARM_DEFINITION, aAgents[i]]))
    else
      TDocVariantData(members).AddItem(_ObjFast([
        SWARM_AGENT, aDef.Members[i].Agent,
        SWARM_VERSION, aDef.Members[i].Version]));
  TDocVariantData(entries).InitFast(dvArray);
  for i := 0 to high(aDef.EntryPoints) do
    TDocVariantData(entries).AddItem(RawUtf8ToVariant(aDef.EntryPoints[i]));
  TDocVariantData(flows).InitFast(dvArray);
  for i := 0 to high(aDef.Flows) do
    TDocVariantData(flows).AddItem(_ObjFast([
      SWARM_FROM, aDef.Flows[i].Source,
      SWARM_TO, aDef.Flows[i].Target,
      SWARM_MODE, SWARM_MODE_DELEGATE]));
  result := _ObjFast([
    SWARM_FIELDS[sfMembers], members,
    SWARM_FIELDS[sfEntryPoints], entries,
    SWARM_FIELDS[sfFlows], flows,
    SWARM_FIELDS[sfMaxDepth], aDef.MaxDepth,
    SWARM_FIELDS[sfMaxCalls], aDef.MaxCalls,
    SWARM_FIELDS[sfMaxUsd], aDef.MaxUsd]);
end;

function SwarmDefinitionToJson(const aDef: TSwarmDefinition): RawUtf8;
begin
  result := VariantSaveJson(SwarmDefinitionToVariant(aDef));
end;

end.
