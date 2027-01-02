/// writes the stored swarms, and keeps each change as a version
// - part of the mormot2-graphs project
unit harness.app.swarm;

{
  *****************************************************************************

    TSwarmWriter is the only one which changes what a stored swarm is: each
    change is a version, whose content never changes.

    A swarm belongs to the user who wrote it, and every method is given this
    user first: the swarm of another user is as one which is not there, for
    an administrator too. '' is a program with no user.

    A swarm names agents of the same user, each at a version which is, or
    once was, published: TAgentWriter.Resolve says so when a swarm is
    written, when it is published and when it is used. What is stored and
    given back only has these names and versions; Resolve alone adds what
    each agent is, for who executes the swarm.

    A change says which version its writer had read, as for an agent. The
    last version is a draft until its user publishes it: nobody approves it
    first, since every agent it names already was.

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
  harness.dom.store,
  harness.dom.graph.value,
  harness.dom.graph.version,
  harness.dom.agent.definition,
  harness.dom.swarm,
  harness.dom.swarm.version,
  harness.app.graph.mask,
  harness.app.agent.version;

const
  /// what is said of a swarm which is not there, or is the one of another
  // user
  SWARM_UNKNOWN = 'Unknown swarm [%]';

type
  PVariantDynArray = ^TVariantDynArray;

  /// changes the stored swarms
  // - every method is thread-safe, and raises EGraph for what is refused
  // - several of them may write the same database: they enter the same
  // ISwarmVersions before they read what they check
  // - aUser is the user of a server who asks, as it was authenticated, and
  // never what a caller says of itself - '' in a program with no user
  TSwarmWriter = class
  protected
    fVersions: ISwarmVersions;
    fAgents: TAgentWriter;
    procedure Unknown(const aName: RawUtf8);
    /// SwarmDefinitionFrom, then the agents it names: aAgents is then the
    // definition of each one
    function Checked(const aUser: RawUtf8; const aDefinition: variant;
      out aDef: TSwarmDefinition;
      aAgents: PVariantDynArray = nil): TRawUtf8DynArray;
    function Get(const aUser, aName: RawUtf8; aVersion: integer;
      aPublished: boolean): variant;
    /// An unchanged Builder draft can only reuse its own pending version.
    function Put(const aUser, aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8; aBuilder: boolean): integer;
  public
    /// aAgents is where the agents of a swarm are read, and is not owned
    constructor Create(const aVersions: ISwarmVersions;
      aAgents: TAgentWriter); reintroduce;
    /// the swarms of a user, by name, as an array of
    // {"name","version","published"}
    // - "version" is its last one, and "published" the version which is used
    // by who names none, 0 if none was published
    function ListSwarms(const aUser: RawUtf8): variant;
    /// a swarm at a version, as ListSwarms gives it with its "origin" and
    // its "definition" - null if it is not there
    // - aVersion is 0 for the last one, which may be a draft
    // - "origin" is what wrote this version: "editor", or "mcp.." for the
    // draft of an agent
    function LoadSwarm(const aUser, aName: RawUtf8; aVersion: integer): variant;
    /// store a new version of a swarm, which is a draft
    // - aBase is the version which was read: 0 for a swarm which is not
    // stored yet
    // - returns its version: the one it had if nothing changed
    function SaveSwarmVersion(const aUser, aName: RawUtf8;
      const aDefinition: variant; aBase: integer): integer;
    /// save an attributed proposal without inheriting approval or publication
    // - only an identical pending draft from this caller can be reused
    function SaveSwarmDraft(const aUser, aName: RawUtf8;
      const aDefinition: variant; aBase: integer;
      const aOrigin: RawUtf8): integer;
    /// what is refused of a definition for this user, one sentence each - nil
    // if it is valid
    function ValidateSwarm(const aUser: RawUtf8;
      const aDefinition: variant): TRawUtf8DynArray;
    /// the last version of a swarm becomes the one which is used by who
    // names none
    // - aVersion is the version which was read: any other one is refused
    procedure PublishSwarm(const aUser, aName: RawUtf8; aVersion: integer);
    /// the swarm which is to be executed, as LoadSwarm gives it - null if it
    // is not there, or was not published
    // - aVersion is 0 for the version which is published now; any other one
    // is only given if it is, or once was, the published one
    // - each of its "members" also has the "definition" of its agent at its
    // version: no other method gives it, and none takes it
    // - raise EGraph if one of its agents may not be used any more
    function Resolve(const aUser, aName: RawUtf8; aVersion: integer): variant;
  end;


implementation

const
  DEFINITION = 'definition';

/// a member of what a writer gave - null if it has none
function ValueOf(const aRow: variant; const aName: RawUtf8): variant;
var
  row: PDocVariantData;
  i: PtrInt;
begin
  SetVariantNull(result);
  row := _Safe(aRow);
  i := row^.GetValueIndex(aName);
  if i >= 0 then
    result := row^.Values[i];
end;

/// a name which could be one, and is not what looks like a key
function SafeSwarmName(const aName: RawUtf8): boolean;
begin
  result := IsAgentName(aName) and
            (MaskText(aName) = aName);
end;


{ TSwarmWriter }

constructor TSwarmWriter.Create(const aVersions: ISwarmVersions;
  aAgents: TAgentWriter);
begin
  inherited Create;
  fVersions := aVersions;
  fAgents := aAgents;
end;

procedure TSwarmWriter.Unknown(const aName: RawUtf8);
begin
  // only a name which could be one is repeated
  if SafeSwarmName(aName) then
    EGraph.RaiseUtf8(SWARM_UNKNOWN, [aName]);
  EGraph.RaiseU('Unknown swarm');
end;

function TSwarmWriter.Checked(const aUser: RawUtf8;
  const aDefinition: variant; out aDef: TSwarmDefinition;
  aAgents: PVariantDynArray): TRawUtf8DynArray;
var
  problems: TRawUtf8DynArray;
  agents: TVariantDynArray;
  row: variant;
  why: RawUtf8;
  i: PtrInt;
begin
  agents := nil;
  problems := SwarmDefinitionFrom(aDefinition, aDef);
  if problems = nil then
  begin
    SetLength(agents, length(aDef.Members));
    for i := 0 to high(aDef.Members) do
      with aDef.Members[i] do
        // a version is never removed: what looks like a key is not a name
        if MaskText(Agent) <> Agent then
          AddRawUtf8(problems, FormatUtf8('members[%].% looks like a ' +
            'secret, and not like the name of an agent', [i, SWARM_AGENT]))
        else
        begin
          // the agent of this user, as it is executed: one which is not
          // there, a draft and the agent of somebody else are the same
          SetVariantNull(row);
          why := '';
          if fAgents <> nil then
            try
              row := fAgents.Resolve(aUser, Agent, Version);
            except
              on E: EGraph do
                StringToUtf8(E.Message, why);
            end;
          if why <> '' then
            AddRawUtf8(problems, FormatUtf8('members[%]: %', [i, why]))
          else if VarIsEmptyOrNull(row) then
            AddRawUtf8(problems, FormatUtf8('members[%].% is not a ' +
              'published version of an agent [%]', [i, SWARM_VERSION, Agent]))
          else
            agents[i] := ValueOf(row, DEFINITION);
        end;
  end;
  if aAgents <> nil then
    if problems = nil then
      aAgents^ := agents
    else
      aAgents^ := nil;
  result := problems;
end;

function TSwarmWriter.ValidateSwarm(const aUser: RawUtf8;
  const aDefinition: variant): TRawUtf8DynArray;
var
  def: TSwarmDefinition;
begin
  result := Checked(aUser, aDefinition, def);
end;

function TSwarmWriter.ListSwarms(const aUser: RawUtf8): variant;
var
  list: TOrmSwarmObjArray;
  i: PtrInt;
begin
  VarClear(result);
  TDocVariantData(result).InitFast(dvArray);
  list := fVersions.Swarms(aUser);
  try
    // nothing of who owns them: who asks is the one
    for i := 0 to high(list) do
      TDocVariantData(result).AddItem(_ObjFast([
        'name', list[i].Name,
        'version', list[i].Version,
        'published', list[i].PublishedVersion]));
  finally
    ObjArrayClear(list);
  end;
end;

function TSwarmWriter.Get(const aUser, aName: RawUtf8; aVersion: integer;
  aPublished: boolean): variant;
var
  swarm: TOrmSwarm;
  version: TOrmSwarmVersion;
begin
  SetVariantNull(result);
  if (aVersion < 0) or
     not SafeSwarmName(aName) then
    exit;
  swarm := TOrmSwarm.Create;
  version := TOrmSwarmVersion.Create;
  // the swarm and its version at one moment
  fVersions.Enter;
  try
    if not fVersions.Current(aUser, aName, swarm) then
      exit;
    if aVersion = 0 then
      if aPublished then
        aVersion := swarm.PublishedVersion
      else
        aVersion := swarm.Version;
    if (aVersion <= 0) or
       not fVersions.Load(aUser, aName, aVersion, version) then
      exit;
    // a draft is not what anything executes
    if aPublished and
       not version.WasPublished then
      exit;
    result := _ObjFast([
      'name', swarm.Name,
      'version', version.Number,
      'published', swarm.PublishedVersion,
      // a number is still a number once it is read again
      DEFINITION, _Json(version.Definition, JSON_FAST_FLOAT),
      'origin', VersionOrigin(version.Origin)]);
  finally
    fVersions.Leave;
    version.Free;
    swarm.Free;
  end;
end;

function TSwarmWriter.LoadSwarm(const aUser, aName: RawUtf8;
  aVersion: integer): variant;
begin
  result := Get(aUser, aName, aVersion, {published=}false);
end;

function TSwarmWriter.Resolve(const aUser, aName: RawUtf8;
  aVersion: integer): variant;
var
  row: variant;
  def: TSwarmDefinition;
  agents: TVariantDynArray;
  problems: TRawUtf8DynArray;
begin
  row := Get(aUser, aName, aVersion, {published=}true);
  result := row;
  if VarIsEmptyOrNull(row) then
    exit;
  // checked again where it is used: what was stored is not trusted more than
  // what is written, and its agents are read now
  problems := Checked(aUser, ValueOf(row, DEFINITION), def, @agents);
  if problems <> nil then
    EGraph.RaiseUtf8('Version % of the swarm [%] can not be used: %',
      [_Safe(row)^.I['version'], _Safe(row)^.U['name'],
       RawUtf8ArrayToCsv(problems, '; ')]);
  // written again from what was read: nothing of the stored text is executed
  // which a definition does not have
  result := _ObjFast([
    'name', _Safe(row)^.U['name'],
    'version', _Safe(row)^.I['version'],
    'published', _Safe(row)^.I['published'],
    DEFINITION, SwarmDefinitionToVariant(def, agents)]);
end;

function TSwarmWriter.SaveSwarmVersion(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := Put(aUser, aName, aDefinition, aBase, GRAPH_EDITOR,
    {builder=}false);
end;

function TSwarmWriter.SaveSwarmDraft(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer;
  const aOrigin: RawUtf8): integer;
begin
  // who writes it first: nothing else is said to who is not the server of
  // the agents
  result := Put(aUser, aName, aDefinition, aBase, DraftOrigin(aOrigin),
    {builder=}true);
end;

function TSwarmWriter.Put(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8;
  aBuilder: boolean): integer;
var
  def: TSwarmDefinition;
  problems: TRawUtf8DynArray;
  swarm: TOrmSwarm;
  last, version: TOrmSwarmVersion;
  json: RawUtf8;
begin
  if not SafeSwarmName(aName) then
    EGraph.RaiseUtf8('The name of a swarm has letters, digits, and _ . - ' +
      'only, from a letter or a digit, up to % characters', [AGENT_NAME_MAX]);
  if aBase < 0 then
    EGraph.RaiseUtf8('The change of [%] should say the version which was ' +
      'read', [aName]);
  // before anything is locked: a published version of an agent stays one
  problems := Checked(aUser, aDefinition, def);
  if problems <> nil then
    EGraph.RaiseUtf8('Invalid swarm: %', [RawUtf8ArrayToCsv(problems, '; ')]);
  json := SwarmDefinitionToJson(def);
  swarm := TOrmSwarm.Create;
  last := TOrmSwarmVersion.Create;
  version := TOrmSwarmVersion.Create;
  // read, checked and written with nobody else in between
  fVersions.Enter;
  try
    if not fVersions.Current(aUser, aName, swarm) then
    begin
      // who read a version of it read the swarm of nobody
      if aBase <> 0 then
        Unknown(aName);
      // stored with its first version: nobody else ever sees it
      swarm.Owner := aUser;
      swarm.Name := aName;
    end
    else
    begin
      if aBase <> swarm.Version then
        EGraph.RaiseUtf8('[%] changed: it is at version %, and version % ' +
          'was read. Load it again before writing it', [swarm.Name,
          swarm.Version, aBase]);
      // an editor saves what it loaded: what did not change is no new version
      if fVersions.Load(aUser, aName, swarm.Version, last) and
         (last.Definition = json) and
         (not aBuilder or
          ((last.Origin = aOrigin) and
           not last.WasPublished)) then
      begin
        result := swarm.Version;
        exit;
      end;
    end;
    version.Origin := aOrigin;
    version.Definition := json;
    fVersions.Store(swarm, version);
    result := swarm.Version;
  finally
    fVersions.Leave;
    version.Free;
    last.Free;
    swarm.Free;
  end;
end;

procedure TSwarmWriter.PublishSwarm(const aUser, aName: RawUtf8;
  aVersion: integer);
var
  swarm: TOrmSwarm;
  last: TOrmSwarmVersion;
  def: TSwarmDefinition;
  problems: TRawUtf8DynArray;
begin
  swarm := TOrmSwarm.Create;
  last := TOrmSwarmVersion.Create;
  fVersions.Enter;
  try
    if not SafeSwarmName(aName) or
       not fVersions.Current(aUser, aName, swarm) then
      Unknown(aName);
    // what nobody read is not published
    if aVersion <> swarm.Version then
      EGraph.RaiseUtf8('Only the last version of [%] is published: it is at ' +
        'version %, and not at version %', [swarm.Name, swarm.Version,
        aVersion]);
    if not fVersions.Load(aUser, aName, aVersion, last) then
      EHarnessStore.RaiseUtf8('%: version % of [%] is not stored', [self,
        aVersion, swarm.Name]);
    // no writer of the agents waits for a swarm: theirs is entered last
    problems := Checked(aUser, _Json(last.Definition, JSON_FAST_FLOAT), def);
    if problems <> nil then
      EGraph.RaiseUtf8('Version % of [%] can not be published: %', [aVersion,
        swarm.Name, RawUtf8ArrayToCsv(problems, '; ')]);
    if last.WasPublished and
       (swarm.PublishedVersion = aVersion) then
      exit;
    swarm.PublishedVersion := aVersion;
    last.WasPublished := true;
    if last.PublishedAt = 0 then
      last.PublishedAt := UnixMSTimeUtc;
    fVersions.Publish(swarm, last);
  finally
    fVersions.Leave;
    last.Free;
    swarm.Free;
  end;
end;

end.
