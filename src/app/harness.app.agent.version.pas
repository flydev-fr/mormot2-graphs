/// writes the stored agents, and keeps each change as a version
// - part of the mormot2-graphs project
unit harness.app.agent.version;

{
  *****************************************************************************

    TAgentWriter is the only one which changes what a stored agent is: each
    change is a version, whose content never changes.

    An agent belongs to the user who wrote it, and every method is given this
    user first: the agent of another user is as one which is not there, for
    an administrator too. '' is a program with no user.

    A change says which version its writer had read: it is refused when the
    agent is not at this version any more, so that nobody writes over what it
    did not see.

    The last version is a draft. A user approves it, then publishes it: what
    is published stays so while the agent is written again, and a version
    which was published may still be used by who names it.

    A definition never has a secret, only the name of one, and its harness is
    only the stored files of a harness of our own agents: what a run left, or
    what another user works on, is never told to an agent.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.surface,
  harness.dom.graph.value,
  harness.dom.graph.version,
  harness.dom.agent.definition,
  harness.dom.agent.version,
  harness.app.graph.mask;

const
  /// what is said of an agent which is not there, or is the one of another
  // user
  AGENT_UNKNOWN = 'Unknown agent [%]';
  /// what is said of a harness which is not stored, and of stored files
  // which are not a harness
  AGENT_HARNESS_UNKNOWN = 'harness is not the stored files of a harness of ' +
    'our own agents';

type
  /// changes the stored agents
  // - every method is thread-safe, and raises EGraph for what is refused
  // - several of them may write the same database: they enter the same
  // IAgentVersions before they read what they check
  // - aUser is the user of a server who asks, as it was authenticated, and
  // never what a caller says of itself - '' in a program with no user
  TAgentWriter = class
  protected
    fVersions: IAgentVersions;
    fTrees: ITreeRepository;
    procedure Unknown(const aName: RawUtf8);
    procedure CheckBase(aAgent: TOrmAgent; aBase: integer);
    /// AgentDefinitionFrom, then what only is known here
    function Checked(const aDefinition: variant;
      out aDef: TAgentDefinition): TRawUtf8DynArray;
    /// '' if the harness of a definition is one which may be used
    function HarnessProblem(const aDef: TAgentDefinition): RawUtf8;
    /// An unchanged Builder draft can only reuse its own pending version.
    function Put(const aUser, aName: RawUtf8; const aDef: TAgentDefinition;
      aBase, aRestored: integer; const aOrigin: RawUtf8;
      aBuilder: boolean): integer;
    procedure CheckWritten(const aName: RawUtf8; aBase: integer);
    function Row(aAgent: TOrmAgent; aVersion: TOrmAgentVersion): variant;
    function Get(const aUser, aName: RawUtf8; aVersion: integer;
      aPublished: boolean): variant;
    /// the last version of an agent, which is the only one a user approves
    // or publishes - to be called once entered
    procedure NeedLast(const aUser, aName: RawUtf8; aVersion: integer;
      const aWhat: RawUtf8; aAgent: TOrmAgent; aLast: TOrmAgentVersion);
  public
    /// aTrees is where the files of a harness are read - with none, no
    // agent has a harness
    constructor Create(const aVersions: IAgentVersions;
      const aTrees: ITreeRepository); reintroduce;
    /// the agents of a user, by name, as an array of
    // {"name","version","approved","published","description"}
    // - "version" is its last one, and "approved" says whether a user
    // approved this one
    // - "published" is the version which is used by who names none, 0 if
    // none was published
    function ListAgentDefinitions(const aUser: RawUtf8): variant;
    /// an agent at a version, as ListAgentDefinitions gives it with its
    // "origin" and its "definition" - null if it is not there
    // - aVersion is 0 for the last one
    // - "version", "approved" and "description" are the ones of this version
    // - "origin" is what wrote this version: "editor", or "mcp.." for the
    // draft of an agent
    function LoadAgent(const aUser, aName: RawUtf8; aVersion: integer): variant;
    /// store a new version of an agent, which is a draft
    // - aBase is the version which was read: 0 for an agent which is not
    // stored yet
    // - returns its version: the one it had if nothing changed
    function SaveAgentVersion(const aUser, aName: RawUtf8;
      const aDefinition: variant; aBase: integer): integer;
    /// save an attributed proposal without inheriting approval or publication
    // - only an identical pending draft from this caller can be reused
    function SaveAgentDraft(const aUser, aName: RawUtf8;
      const aDefinition: variant; aBase: integer;
      const aOrigin: RawUtf8): integer;
    /// the versions of an agent without their definition, last one first, as
    // ListAgentDefinitions gives them with their "origin" and "wasPublished"
    // - none if it is not there
    function ListAgentVersions(const aUser, aName: RawUtf8): variant;
    /// write again what an agent was at a version: a new version, and a draft
    function RestoreAgentVersion(const aUser, aName: RawUtf8;
      aVersion, aBase: integer): integer;
    /// a user approves the last version of an agent
    // - aVersion is the version which was read: any other one is refused
    procedure ApproveAgentVersion(const aUser, aName: RawUtf8;
      aVersion: integer);
    /// the last version of an agent, once approved, becomes the one which is
    // used by who names none
    procedure PublishAgent(const aUser, aName: RawUtf8; aVersion: integer);
    /// what is refused of a definition, one sentence each - nil if it is
    // valid
    function ValidateAgent(const aDefinition: variant): TRawUtf8DynArray;
    /// the agent which is to be executed, as LoadAgent gives it - null if it
    // is not there, or was not published
    // - aVersion is 0 for the version which is published now; any other one
    // is only given if it is, or once was, the published one
    // - raise EGraph if its definition may not be used any more, e.g. if the
    // files of its harness are not the ones of a harness
    function Resolve(const aUser, aName: RawUtf8; aVersion: integer): variant;
  end;

/// the origin which is stored with the draft of an agent or of a swarm
// - raise EGraph unless it is 'mcp' or 'mcp:<client>' with nothing which is
// not shown as it is, nor what looks like a secret
// - cut at GRAPH_ORIGIN_MAX bytes, as the one of a graph
function DraftOrigin(const aOrigin: RawUtf8): RawUtf8;

/// what is said of the stored origin of a version: the ones which were
// stored before an origin was kept are the ones of an editor
function VersionOrigin(const aStored: RawUtf8): RawUtf8;


implementation

const
  DEFINITION = 'definition';

/// what is read of the stored definition of an agent
function Stored(const aJson: RawUtf8): variant;
begin
  // a number is still a number once it is read again
  result := _Json(aJson, JSON_FAST_FLOAT);
end;

/// the definition of what TAgentWriter.Get gave - null if it has none
function DefinitionOf(const aRow: variant): variant;
var
  row: PDocVariantData;
  i: PtrInt;
begin
  SetVariantNull(result);
  row := _Safe(aRow);
  i := row^.GetValueIndex(DEFINITION);
  if i >= 0 then
    result := row^.Values[i];
end;

function DraftOrigin(const aOrigin: RawUtf8): RawUtf8;
var
  i: PtrInt;
  ok: boolean;
begin
  result := TrimU(aOrigin);
  // the word of the agents alone, or before the name of its client: another
  // word which begins like it is not one this writer was given
  ok := IsAgentOrigin(result) and
        ((length(result) = length(GRAPH_AGENT)) or
         (result[length(GRAPH_AGENT) + 1] = ':')) and
        IsValidUtf8(result) and
        (MaskText(result) = result);
  if ok then
    for i := 1 to length(result) do
      if (result[i] < ' ') or
         (result[i] = #127) then
        ok := false;
  // it is stored and shown to users, and is never repeated when refused
  if not ok then
    EGraph.RaiseU('A draft is only written by the server of the agents: ' +
      'its origin is not the one of an agent');
  Utf8TruncateToLength(result, GRAPH_ORIGIN_MAX);
  result := TrimU(result);
end;

function VersionOrigin(const aStored: RawUtf8): RawUtf8;
begin
  result := aStored;
  if result = '' then
    result := GRAPH_EDITOR;
end;


{ TAgentWriter }

constructor TAgentWriter.Create(const aVersions: IAgentVersions;
  const aTrees: ITreeRepository);
begin
  inherited Create;
  fVersions := aVersions;
  fTrees := aTrees;
end;

function SafeAgentName(const aName: RawUtf8): boolean;
begin
  result := IsAgentName(aName) and
            (MaskText(aName) = aName);
end;

procedure TAgentWriter.Unknown(const aName: RawUtf8);
begin
  // only a name which could be one is repeated
  if SafeAgentName(aName) then
    EGraph.RaiseUtf8(AGENT_UNKNOWN, [aName]);
  EGraph.RaiseU('Unknown agent');
end;

procedure TAgentWriter.CheckBase(aAgent: TOrmAgent; aBase: integer);
begin
  if aBase <> aAgent.Version then
    EGraph.RaiseUtf8('[%] changed: it is at version %, and version % was ' +
      'read. Load it again before writing it', [aAgent.Name, aAgent.Version,
      aBase]);
end;

function TAgentWriter.HarnessProblem(const aDef: TAgentDefinition): RawUtf8;
var
  tree: TFileTree;
  surface: TSurface;
  census: THarnessCensus;
  i: PtrInt;
begin
  // the same words for files which are not there and for files which are not
  // a harness: a hash then tells nothing of what is stored
  result := AGENT_HARNESS_UNKNOWN;
  if fTrees = nil then
    exit;
  tree := TFileTree.Create;
  try
    if not fTrees.LoadTree(aDef.Harness, tree) or
       (tree.Count = 0) then
      exit;
    surface := HarnessSurface(skNative);
    for i := 0 to tree.Count - 1 do
      if not surface.IsAllowed(tree[i]^.Path) then
        exit;
    // and what they have is what an agent can be made from
    result := surface.Validate(tree, aDef.AllowSubAgents, nil, nil, census);
    if result <> '' then
      result := Join(['harness is refused: ', result]);
  finally
    tree.Free;
  end;
end;

function TAgentWriter.Checked(const aDefinition: variant;
  out aDef: TAgentDefinition): TRawUtf8DynArray;
var
  problems: TRawUtf8DynArray;
  why: RawUtf8;

  procedure NoSecret(aField: TAgentField; const aText: RawUtf8);
  begin
    // a version is never removed: what is secret is not written in one
    if (aText <> '') and
       (MaskText(aText) <> aText) then
      AddRawUtf8(problems, FormatUtf8('% has what looks like a secret: ' +
        'store it as a secret, and only give its name in providerKey',
        [AGENT_FIELDS[aField]]));
  end;

begin
  problems := AgentDefinitionFrom(aDefinition, aDef);
  if problems = nil then
  begin
    NoSecret(afDescription, aDef.Description);
    NoSecret(afModel, aDef.Model);
    NoSecret(afSystemPrompt, aDef.SystemPrompt);
    NoSecret(afProviderUrl, aDef.ProviderUrl);
    NoSecret(afProviderKey, aDef.ProviderKey);
    if aDef.Harness <> '' then
    begin
      why := HarnessProblem(aDef);
      if why <> '' then
        AddRawUtf8(problems, why);
    end;
  end;
  result := problems;
end;

function TAgentWriter.ValidateAgent(
  const aDefinition: variant): TRawUtf8DynArray;
var
  def: TAgentDefinition;
begin
  result := Checked(aDefinition, def);
end;

function TAgentWriter.Row(aAgent: TOrmAgent;
  aVersion: TOrmAgentVersion): variant;
begin
  // nothing of who owns it: who asks is the one
  result := _ObjFast([
    'name', aAgent.Name,
    'version', aVersion.Number,
    'approved', aVersion.Approved,
    'published', aAgent.PublishedVersion,
    'description', aVersion.Description]);
end;

function TAgentWriter.ListAgentDefinitions(const aUser: RawUtf8): variant;
var
  list: TOrmAgentObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  list := fVersions.Agents(aUser);
  try
    for i := 0 to high(list) do
      TDocVariantData(result).AddItem(_ObjFast([
        'name', list[i].Name,
        'version', list[i].Version,
        'approved', list[i].Approved,
        'published', list[i].PublishedVersion,
        'description', list[i].Description]));
  finally
    ObjArrayClear(list);
  end;
end;

function TAgentWriter.ListAgentVersions(const aUser, aName: RawUtf8): variant;
var
  item: variant;
  agent: TOrmAgent;
  list: TOrmAgentVersionObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  if not SafeAgentName(aName) then
    exit;
  list := nil;
  agent := TOrmAgent.Create;
  // the agent and its versions at one moment
  fVersions.Enter;
  try
    if not fVersions.Current(aUser, aName, agent) then
      exit;
    list := fVersions.Versions(aUser, aName);
    for i := 0 to high(list) do
    begin
      item := Row(agent, list[i]);
      TDocVariantData(item).AddValue('wasPublished', list[i].WasPublished);
      TDocVariantData(item).AddValue('origin', VersionOrigin(list[i].Origin));
      TDocVariantData(result).AddItem(item);
    end;
  finally
    fVersions.Leave;
    ObjArrayClear(list);
    agent.Free;
  end;
end;

function TAgentWriter.Get(const aUser, aName: RawUtf8; aVersion: integer;
  aPublished: boolean): variant;
var
  agent: TOrmAgent;
  version: TOrmAgentVersion;
begin
  SetVariantNull(result);
  if (aVersion < 0) or
     not SafeAgentName(aName) then
    exit;
  agent := TOrmAgent.Create;
  version := TOrmAgentVersion.Create;
  // the agent and its version at one moment
  fVersions.Enter;
  try
    if not fVersions.Current(aUser, aName, agent) then
      exit;
    if aVersion = 0 then
      if aPublished then
        aVersion := agent.PublishedVersion
      else
        aVersion := agent.Version;
    if (aVersion <= 0) or
       not fVersions.Load(aUser, aName, aVersion, version) then
      exit;
    // a draft, or a version which was approved and never published, is not
    // what anything executes
    if aPublished and
       not version.WasPublished then
      exit;
    result := Row(agent, version);
    _Safe(result)^.AddValue(DEFINITION, Stored(version.Definition));
    _Safe(result)^.AddValue('origin', VersionOrigin(version.Origin));
  finally
    fVersions.Leave;
    version.Free;
    agent.Free;
  end;
end;

function TAgentWriter.LoadAgent(const aUser, aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := Get(aUser, aName, aVersion, {published=}false);
end;

function TAgentWriter.Resolve(const aUser, aName: RawUtf8;
  aVersion: integer): variant;
var
  def: TAgentDefinition;
  problems: TRawUtf8DynArray;
begin
  result := Get(aUser, aName, aVersion, {published=}true);
  if VarIsEmptyOrNull(result) then
    exit;
  // checked again where it is used: what was stored is not trusted more than
  // what is written, and the files of its harness are read now
  problems := Checked(DefinitionOf(result), def);
  if problems <> nil then
    EGraph.RaiseUtf8('Version % of the agent [%] can not be used: %',
      [_Safe(result)^.I['version'], _Safe(result)^.U['name'],
       RawUtf8ArrayToCsv(problems, '; ')]);
end;

function TAgentWriter.Put(const aUser, aName: RawUtf8;
  const aDef: TAgentDefinition; aBase, aRestored: integer;
  const aOrigin: RawUtf8; aBuilder: boolean): integer;
var
  agent: TOrmAgent;
  last, version: TOrmAgentVersion;
  json: RawUtf8;
begin
  json := AgentDefinitionToJson(aDef);
  agent := TOrmAgent.Create;
  last := TOrmAgentVersion.Create;
  version := TOrmAgentVersion.Create;
  // read, checked and written with nobody else in between
  fVersions.Enter;
  try
    if not fVersions.Current(aUser, aName, agent) then
    begin
      // who read a version of it read the agent of nobody
      if aBase <> 0 then
        Unknown(aName);
      // stored with its first version: nobody else ever sees it
      agent.Owner := aUser;
      agent.Name := aName;
    end
    else
    begin
      CheckBase(agent, aBase);
      // an editor saves what it loaded: what did not change is no new
      // version, and stays approved
      if (aRestored = 0) and
         fVersions.Load(aUser, aName, agent.Version, last) and
         (last.Definition = json) and
         (not aBuilder or
          ((last.Origin = aOrigin) and
           not last.WasPublished and not last.Approved)) then
      begin
        result := agent.Version;
        exit;
      end;
    end;
    version.Restored := aRestored;
    version.Origin := aOrigin;
    version.Description := aDef.Description;
    version.Definition := json;
    fVersions.Store(agent, version);
    result := agent.Version;
  finally
    fVersions.Leave;
    version.Free;
    last.Free;
    agent.Free;
  end;
end;

procedure TAgentWriter.CheckWritten(const aName: RawUtf8; aBase: integer);
begin
  if not SafeAgentName(aName) then
    EGraph.RaiseUtf8('The name of an agent has letters, digits, and _ . - ' +
      'only, from a letter or a digit, up to % characters', [AGENT_NAME_MAX]);
  if aBase < 0 then
    EGraph.RaiseUtf8('The change of [%] should say the version which was ' +
      'read', [aName]);
end;

function TAgentWriter.SaveAgentVersion(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
var
  def: TAgentDefinition;
  problems: TRawUtf8DynArray;
begin
  CheckWritten(aName, aBase);
  // before anything is locked: the files of a harness never change
  problems := Checked(aDefinition, def);
  if problems <> nil then
    EGraph.RaiseUtf8('Invalid agent: %', [RawUtf8ArrayToCsv(problems, '; ')]);
  result := Put(aUser, aName, def, aBase, {restored=}0, GRAPH_EDITOR,
    {builder=}false);
end;

function TAgentWriter.SaveAgentDraft(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer;
  const aOrigin: RawUtf8): integer;
var
  def: TAgentDefinition;
  problems: TRawUtf8DynArray;
  origin: RawUtf8;
begin
  // who writes it first: nothing else is said to who is not the server of
  // the agents
  origin := DraftOrigin(aOrigin);
  CheckWritten(aName, aBase);
  problems := Checked(aDefinition, def);
  if problems <> nil then
    EGraph.RaiseUtf8('Invalid agent: %', [RawUtf8ArrayToCsv(problems, '; ')]);
  // a new version is never approved nor published: see IAgentVersions.Store
  result := Put(aUser, aName, def, aBase, {restored=}0, origin,
    {builder=}true);
end;

function TAgentWriter.RestoreAgentVersion(const aUser, aName: RawUtf8;
  aVersion, aBase: integer): integer;
var
  old: variant;
  def: TAgentDefinition;
  problems: TRawUtf8DynArray;
begin
  if not SafeAgentName(aName) then
    Unknown(aName);
  if aBase < 0 then
    EGraph.RaiseUtf8('The change of [%] should say the version which was ' +
      'read', [aName]);
  // what a version is never changes: it is read before anything is locked
  SetVariantNull(old);
  if aVersion > 0 then
    old := Get(aUser, aName, aVersion, {published=}false);
  if VarIsEmptyOrNull(old) then
  begin
    if VarIsEmptyOrNull(Get(aUser, aName, 0, {published=}false)) then
      Unknown(aName);
    EGraph.RaiseUtf8('[%] has no version %', [aName, aVersion]);
  end;
  // what is written again is checked as what is written
  problems := Checked(DefinitionOf(old), def);
  if problems <> nil then
    EGraph.RaiseUtf8('Version % of [%] can not be restored: %', [aVersion,
      aName, RawUtf8ArrayToCsv(problems, '; ')]);
  // a user restores it, whoever wrote it first: it is still to be approved
  result := Put(aUser, aName, def, aBase, aVersion, GRAPH_EDITOR,
    {builder=}false);
end;

procedure TAgentWriter.NeedLast(const aUser, aName: RawUtf8;
  aVersion: integer; const aWhat: RawUtf8; aAgent: TOrmAgent;
  aLast: TOrmAgentVersion);
begin
  if not SafeAgentName(aName) or
     not fVersions.Current(aUser, aName, aAgent) then
    Unknown(aName);
  // what nobody read is neither approved nor published
  if aVersion <> aAgent.Version then
    EGraph.RaiseUtf8('Only the last version of [%] is %: it is at version ' +
      '%, and not at version %', [aAgent.Name, aWhat, aAgent.Version,
      aVersion]);
  if not fVersions.Load(aUser, aName, aVersion, aLast) then
    EHarnessStore.RaiseUtf8('%: version % of [%] is not stored', [self,
      aVersion, aAgent.Name]);
end;

procedure TAgentWriter.ApproveAgentVersion(const aUser, aName: RawUtf8;
  aVersion: integer);
var
  agent: TOrmAgent;
  last: TOrmAgentVersion;
begin
  agent := TOrmAgent.Create;
  last := TOrmAgentVersion.Create;
  fVersions.Enter;
  try
    NeedLast(aUser, aName, aVersion, 'approved', agent, last);
    if last.Approved and
       agent.Approved then
      exit;
    last.Approved := true;
    if last.ApprovedAt = 0 then
      last.ApprovedAt := UnixMSTimeUtc;
    agent.Approved := true;
    fVersions.Approve(agent, last);
  finally
    fVersions.Leave;
    last.Free;
    agent.Free;
  end;
end;

procedure TAgentWriter.PublishAgent(const aUser, aName: RawUtf8;
  aVersion: integer);
var
  agent: TOrmAgent;
  last: TOrmAgentVersion;
begin
  agent := TOrmAgent.Create;
  last := TOrmAgentVersion.Create;
  fVersions.Enter;
  try
    NeedLast(aUser, aName, aVersion, 'published', agent, last);
    if not last.Approved then
      EGraph.RaiseUtf8('Version % of [%] is a draft: approve it before it ' +
        'is published', [aVersion, agent.Name]);
    if last.WasPublished and
       (agent.PublishedVersion = aVersion) then
      exit;
    agent.PublishedVersion := aVersion;
    last.WasPublished := true;
    if last.PublishedAt = 0 then
      last.PublishedAt := UnixMSTimeUtc;
    fVersions.Publish(agent, last);
  finally
    fVersions.Leave;
    last.Free;
    agent.Free;
  end;
end;

end.
