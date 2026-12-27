/// which files of an agent harness can be edited, and their rules
// - part of the harness2-pascal project
unit harness.dom.surface;

{
  *****************************************************************************

    A harness is a TFileTree of components: always-on texts, skills, scripts,
    sub-agents... TSurface knows their paths, limits and mandatory content
    for a given agent framework.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.datetime,
  harness.dom.tree,
  harness.dom.text;

type
  /// exception raised on invalid harness definition
  EHarness = class(ESynException);

  /// the supported agent frameworks
  // - skNative is our own agent engine
  TSurfaceKind = (
    skNative,
    skOpencode,
    skCodex);

  /// check the syntax of a script: returns '' or an error message
  TOnCheckScript = function(const aPath, aSource: RawUtf8): RawUtf8 of object;

  /// what changed between two harnesses
  THarnessDiff = record
    Added, Removed, Modified: TRawUtf8DynArray;
    /// difference of the always-on text length, in characters
    AlwaysOnDelta: PtrInt;
  end;

  /// content of a validated harness
  THarnessCensus = record
    AlwaysOnChars, Files, Skills, SubAgents, Scripts, Plugins, Hooks: PtrInt;
  end;

  /// the editable surface of an agent framework
  // - instances are immutable, hence thread-safe - see HarnessSurface()
  TSurface = class
  protected
    fKind: TSurfaceKind;
    fName, fToken: RawUtf8;
    fAlwaysOn: TRawUtf8DynArray;
    fAlwaysOnMax: PtrInt;
    fAlwaysOnReason, fSkillDir, fTriggerHint, fTriggerFile, fTriggerLine,
      fPluginDir, fHooksFile: RawUtf8;
    fHookEvents: TRawUtf8DynArray;
    fSkillNameOptional, fSubAgentMode, fCheckSkillScripts,
      fRejectEmpty: boolean;
    fStubs: TRawUtf8DynArray; // path, content pairs
    procedure CheckHooks(const aSource: RawUtf8; var aErrors: TRawUtf8DynArray);
    procedure CheckSkills(aTree: TFileTree; const aNames: TRawUtf8DynArray;
      const aBody: RawUtf8; var aErrors: TRawUtf8DynArray);
    procedure CheckReferences(aTree: TFileTree; const aPath, aSource: RawUtf8;
      const aReserved: TRawUtf8DynArray; var aErrors: TRawUtf8DynArray);
    function IsStub(const aPath: RawUtf8): boolean;
    function NamesIn(aTree: TFileTree; const aFolder, aFile: RawUtf8): TRawUtf8DynArray;
  public
    constructor Create(aKind: TSurfaceKind);
    /// check if a normalized path is an editable component
    function IsAllowed(const aPath: RawUtf8): boolean;
    /// check if a normalized path is a scripts/*.py helper
    function IsScript(const aPath: RawUtf8): boolean;
    /// extract the editable components, documentation stubs excluded
    // - the ignored paths are added to aRejected
    // - result is owned by the caller
    function Extract(aSource: TFileTree;
      aRejected: PRawUtf8DynArray = nil): TFileTree;
    /// add the missing always-on files and the documentation stubs
    // - result is owned by the caller
    function Materialize(aHarness: TFileTree; aStubs: boolean = true): TFileTree;
    /// concatenate all the always-on files
    function AlwaysOnText(aHarness: TFileTree): RawUtf8;
    /// names of the skills, sorted
    function SkillNames(aHarness: TFileTree): TRawUtf8DynArray;
    /// names of the sub-agents, sorted
    function SubAgentNames(aHarness: TFileTree): TRawUtf8DynArray;
    /// add the missing trigger line of each skill, returning their names
    function AutoTrigger(aHarness: TFileTree): TRawUtf8DynArray;
    /// returns all problems separated by ' | ', or '' if the harness is valid
    // - aReserved are the scripts already supplied by the execution context
    // - without aOnCheckScript, the syntax of the scripts is not verified
    function Validate(aHarness: TFileTree; aAllowSubAgents: boolean;
      const aReserved: TRawUtf8DynArray; const aOnCheckScript: TOnCheckScript;
      out aCensus: THarnessCensus): RawUtf8;
    /// compare two harnesses
    function Compare(aBefore, aAfter: TFileTree): THarnessDiff;
    /// one-line description of the components
    function Inventory(aHarness: TFileTree): RawUtf8;
    property Kind: TSurfaceKind
      read fKind;
    /// 'native', 'opencode' or 'codex'
    property Name: RawUtf8
      read fName;
    /// two-letters identifier, used in the run names
    property Token: RawUtf8
      read fToken;
    property AlwaysOn: TRawUtf8DynArray
      read fAlwaysOn;
    property AlwaysOnMax: PtrInt
      read fAlwaysOnMax;
    property SkillDir: RawUtf8
      read fSkillDir;
    property PluginDir: RawUtf8
      read fPluginDir;
  end;

/// retrieve the shared definition of an agent framework
function HarnessSurface(aKind: TSurfaceKind): TSurface;

/// average similarity of several harnesses, as pairwise line Jaccard index
// - returned as an object with n, n_distinct and mean_line_jaccard properties
function Diversity(const aTrees: array of TFileTree): variant;

/// value of a front matter field: first word (aWord=true) or whole line
// - search is limited to the beginning of the file
function FrontMatter(const aSource, aField: RawUtf8; aWord: boolean;
  out aValue: RawUtf8): boolean;


implementation

const
  STUB_SCRIPTS = '<!-- c7: deterministic helpers, run as `python3 scripts/<name>.py`. ' +
    'Add one by emitting scripts/<name>.py. -->'#10;
  STUB_AGENTS = '<!-- c5: delegated subagents, invoked with the `task` tool in their OWN context. ' +
    'Add one as sub_agents/<name>/AGENT.md with frontmatter `mode: subagent` and ' +
    '`description:`. -->'#10;
  STUB_PLUGIN = '<!-- c8: OpenCode plugins. Acts INSIDE the tool loop -- the only lever that can ' +
    'enforce something the model cannot skip. Add one as plugin/<name>.ts. -->'#10;
  STUB_SKILLS = '<!-- c6: reusable workflows loaded on demand via the `skill` tool. Add one as ' +
    'skills/<name>/SKILL.md with frontmatter `name:` matching the directory and a ' +
    '`description:`. -->'#10;
  STUB_CODEX_AGENTS = '<!-- c5: delegated codex agent roles, each spawned in its OWN context. Add one as ' +
    'sub_agents/<name>/AGENT.md with frontmatter `description:`; the runner installs it ' +
    'as a [agents.<name>] role. -->'#10;
  STUB_CODEX_HOOKS = '<!-- c8: codex lifecycle hooks -- the only lever that acts INSIDE the tool loop, ' +
    'so the model cannot skip it. Add ONE file, .codex/hooks.json, Claude-Code hook ' +
    'schema: {"hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [{"type": ' +
    '"command", "command": "..."}]}]}}. A PostToolUse command that prints ' +
    '{"decision":"block","reason":"..."} feeds the reason back to the model. -->'#10;
  STUB_CODEX_SKILLS = '<!-- c6: reusable workflows. Add one as .agents/skills/<name>/SKILL.md with YAML ' +
    'frontmatter: `description:` is REQUIRED (no frontmatter = skill silently dropped); ' +
    '`name:` is optional and must match the directory. Only name+description are ' +
    'advertised to the agent; the body is read on demand. -->'#10;

  FRONT_MATTER_SIZE = 600;

  NAME_CHARS = ['a'..'z', '0'..'9', '_', '-'];
  WORD_CHARS = ['a'..'z', 'A'..'Z', '0'..'9', '_', #128..#255];

type
  TCharSet = set of AnsiChar;

function OnlyChars(const aText: RawUtf8; const aChars: TCharSet): boolean;
var
  i: PtrInt;
begin
  result := false;
  if aText = '' then
    exit;
  for i := 1 to length(aText) do
    if not (aText[i] in aChars) then
      exit;
  result := true;
end;

function IsComponentName(const aName: RawUtf8): boolean;
begin
  result := OnlyChars(aName, NAME_CHARS) and
            not (aName[1] in ['_', '-']);
end;

/// recognize aFolder/<name>/aTail
function ComponentName(const aPath, aFolder, aTail: RawUtf8;
  out aName: RawUtf8): boolean;
var
  n: PtrInt;
begin
  n := length(aPath) - length(aFolder) - length(aTail) - 2;
  result := false;
  if (n <= 0) or
     not StartWithExact(aPath, aFolder + '/') or
     not EndWithExact(aPath, '/' + aTail) then
    exit;
  aName := copy(aPath, length(aFolder) + 2, n);
  result := IsComponentName(aName);
end;

function IsSpace(c: AnsiChar): boolean;
begin
  result := c in [#9..#13, ' '];
end;

function FrontMatter(const aSource, aField: RawUtf8; aWord: boolean;
  out aValue: RawUtf8): boolean;
var
  s: RawUtf8;
  i, j, e: PtrInt;
begin
  result := true;
  s := CodePointLeft(aSource, FRONT_MATTER_SIZE);
  i := 1;
  while i <= length(s) do
  begin
    // here i is always at the beginning of a line
    if IdemPropNameU(copy(s, i, length(aField)), aField) and
       (copy(s, i, length(aField) + 1) = aField + ':') then
    begin
      j := i + length(aField) + 1;
      while (j <= length(s)) and
            IsSpace(s[j]) do // the value may be on the next line
        inc(j);
      e := j;
      if aWord then
      begin
        while (e <= length(s)) and
              not IsSpace(s[e]) do
          inc(e);
        aValue := copy(s, j, e - j);
        while (e <= length(s)) and
              IsSpace(s[e]) and
              (s[e] <> #10) do
          inc(e);
        if (aValue <> '') and
           ((e > length(s)) or
            (s[e] = #10)) then
          exit;
      end
      else
      begin
        while (e <= length(s)) and
              (s[e] <> #10) do
          inc(e);
        aValue := TrimU(copy(s, j, e - j));
        if aValue <> '' then
          exit;
      end;
    end;
    while (i <= length(s)) and
          (s[i] <> #10) do
      inc(i);
    inc(i);
  end;
  aValue := '';
  result := false;
end;

function Diversity(const aTrees: array of TFileTree): variant;
var
  sets: array of TRawUtf8DynArray;
  distinct, i, j, a, b, l, common, pairs: PtrInt;
  lines: TRawUtf8DynArray;
  sum: double;
  c: integer;
begin
  if length(aTrees) < 2 then
  begin
    result := _ObjFast(['n', length(aTrees), 'n_distinct', length(aTrees),
      'mean_line_jaccard', 1.0]);
    exit;
  end;
  SetLength(sets, length(aTrees));
  distinct := 0;
  for i := 0 to high(aTrees) do
  begin
    for j := 0 to aTrees[i].Count - 1 do
    begin
      lines := SplitLines(aTrees[i][j]^.Content, {keepends=}false);
      for l := 0 to high(lines) do
        if TrimU(lines[l]) <> '' then
          AddRawUtf8(sets[i], Join([aTrees[i][j]^.Path, ':', lines[l]]));
    end;
    QuickSortRawUtf8(sets[i], length(sets[i]));
    DeduplicateRawUtf8(sets[i]);
    c := 1;
    for j := 0 to i - 1 do
      if aTrees[i].Equals(aTrees[j]) then
        c := 0;
    inc(distinct, c);
  end;
  sum := 0;
  pairs := 0;
  for i := 0 to high(sets) do
    for j := i + 1 to high(sets) do
    begin
      // both lists are sorted
      a := 0;
      b := 0;
      common := 0;
      while (a < length(sets[i])) and
            (b < length(sets[j])) do
      begin
        c := StrComp(pointer(sets[i][a]), pointer(sets[j][b]));
        if c = 0 then
          inc(common);
        if c <= 0 then
          inc(a);
        if c >= 0 then
          inc(b);
      end;
      l := length(sets[i]) + length(sets[j]) - common;
      if l = 0 then
        sum := sum + 1
      else
        sum := sum + common / l;
      inc(pairs);
    end;
  result := _ObjFast(['n', length(aTrees), 'n_distinct', distinct,
    'mean_line_jaccard', round(sum / pairs * 10000) / 10000]);
end;


{ TSurface }

constructor TSurface.Create(aKind: TSurfaceKind);
begin
  inherited Create;
  fKind := aKind;
  if aKind = skCodex then
  begin
    fName := 'codex';
    fToken := 'cx';
    AddRawUtf8(fAlwaysOn, 'AGENTS.md');
    fAlwaysOnMax := 8000;
    fAlwaysOnReason := 'AGENTS.md is injected whole into EVERY turn, and ' +
      'codex additionally truncates it silently at 32,768 bytes';
    fSkillDir := '.agents/skills';
    fSkillNameOptional := true;
    fTriggerHint := 'Fix it by adding a trigger line naming `%` to AGENTS.md, ' +
      'e.g. "When <the situation this skill handles>, read ' +
      '.agents/skills/%/SKILL.md and follow it."';
    fTriggerFile := 'AGENTS.md';
    fTriggerLine := '- When %, read .agents/skills/%/SKILL.md and follow it.'#10;
    fHooksFile := '.codex/hooks.json';
    // alphabetical order
    fHookEvents := CsvToRawUtf8DynArray('PermissionRequest,PostCompact,' +
      'PostToolUse,PreCompact,PreToolUse,SessionStart,Stop,SubagentStart,' +
      'SubagentStop,UserPromptSubmit');
    fCheckSkillScripts := true;
    fRejectEmpty := true;
    fStubs := TRawUtf8DynArrayFrom([
      'scripts/README.md', STUB_SCRIPTS,
      'sub_agents/README.md', STUB_CODEX_AGENTS,
      '.codex/README.md', STUB_CODEX_HOOKS,
      '.agents/skills/README.md', STUB_CODEX_SKILLS]);
    exit;
  end;
  fAlwaysOn := CsvToRawUtf8DynArray('systemprompt.md,guardrails.md,' +
    'LongTermMEMORY.md,tool_descriptions/tool_guidance.md');
  fAlwaysOnMax := 24000;
  fAlwaysOnReason := 'every token here competes with the agent''s own output budget';
  fSkillDir := 'skills';
  fTriggerHint := 'Fix it by adding a trigger line naming `%` to ' +
    'systemprompt.md or guardrails.md, e.g. "When <the situation this skill ' +
    'handles>, load the `%` skill."';
  fTriggerFile := 'guardrails.md';
  fTriggerLine := '- When %, load the `%` skill.'#10;
  fSubAgentMode := true;
  if aKind = skOpencode then
  begin
    fName := 'opencode';
    fToken := 'oc';
    fPluginDir := 'plugin';
    fStubs := TRawUtf8DynArrayFrom([
      'scripts/README.md', STUB_SCRIPTS,
      'sub_agents/README.md', STUB_AGENTS,
      'plugin/README.md', STUB_PLUGIN,
      'skills/README.md', STUB_SKILLS]);
  end
  else
  begin
    fName := 'native';
    fToken := 'na';
    fCheckSkillScripts := true;
  end;
end;

function TSurface.IsScript(const aPath: RawUtf8): boolean;
begin
  result := StartWithExact(aPath, 'scripts/') and
            EndWithExact(aPath, '.py') and
            OnlyChars(copy(aPath, 9, length(aPath) - 11),
              ['a'..'z', '0'..'9', '_']);
end;

function IsSkillScript(const aSkillDir, aPath: RawUtf8): boolean;
var
  i: PtrInt;
  tail: RawUtf8;
begin
  result := false;
  if not StartWithExact(aPath, aSkillDir + '/') then
    exit;
  tail := copy(aPath, length(aSkillDir) + 2, maxInt);
  i := PosEx('/scripts/', tail);
  result := (i > 1) and
            IsComponentName(copy(tail, 1, i - 1)) and
            OnlyChars(copy(tail, i + 9, maxInt),
              ['a'..'z', 'A'..'Z', '0'..'9', '_', '.', '-']);
end;

function TSurface.IsAllowed(const aPath: RawUtf8): boolean;
var
  name: RawUtf8;
begin
  result := (FindRawUtf8(fAlwaysOn, aPath) >= 0) or
            ((fHooksFile <> '') and
             (aPath = fHooksFile)) or
            ComponentName(aPath, fSkillDir, 'SKILL.md', name) or
            IsSkillScript(fSkillDir, aPath) or
            ComponentName(aPath, 'sub_agents', 'AGENT.md', name) or
            IsScript(aPath) or
            ((fPluginDir <> '') and
             StartWithExact(aPath, fPluginDir + '/') and
             EndWithExact(aPath, '.ts') and
             IsComponentName(copy(aPath, length(fPluginDir) + 2,
               length(aPath) - length(fPluginDir) - 4)));
end;

function TSurface.IsStub(const aPath: RawUtf8): boolean;
var
  i: PtrInt;
begin
  result := true;
  i := 0;
  while i < length(fStubs) do
    if fStubs[i] = aPath then
      exit
    else
      inc(i, 2);
  result := false;
end;

function TSurface.Extract(aSource: TFileTree;
  aRejected: PRawUtf8DynArray): TFileTree;
var
  i: PtrInt;
begin
  result := TFileTree.Create;
  for i := 0 to aSource.Count - 1 do
    with aSource[i]^ do
      if IsAllowed(Path) then
        result.Write(Path, Content)
      else if (aRejected <> nil) and
              not IsStub(Path) and
              (PosEx('__pycache__/', Path) = 0) then
        AddRawUtf8(aRejected^, Path);
end;

function TSurface.Materialize(aHarness: TFileTree; aStubs: boolean): TFileTree;
var
  i: PtrInt;
begin
  result := aHarness.Clone;
  for i := 0 to high(fAlwaysOn) do
    if not result.Exists(fAlwaysOn[i]) then
      result.Write(fAlwaysOn[i], '');
  if aStubs then
    for i := 0 to length(fStubs) div 2 - 1 do
      if not result.Exists(fStubs[i * 2]) then
        result.Write(fStubs[i * 2], fStubs[i * 2 + 1]);
end;

function TSurface.AlwaysOnText(aHarness: TFileTree): RawUtf8;
var
  i: PtrInt;
  body: RawByteString;
begin
  result := '';
  for i := 0 to high(fAlwaysOn) do
  begin
    if i > 0 then
      Append(result, #10#10);
    if aHarness.Read(fAlwaysOn[i], body) then
      Append(result, body);
  end;
end;

function TSurface.NamesIn(aTree: TFileTree;
  const aFolder, aFile: RawUtf8): TRawUtf8DynArray;
var
  i: PtrInt;
  name: RawUtf8;
begin
  result := nil;
  for i := 0 to aTree.Count - 1 do
    if ComponentName(aTree[i]^.Path, aFolder, aFile, name) then
      AddRawUtf8(result, name);
  QuickSortRawUtf8(result, length(result));
end;

function TSurface.SkillNames(aHarness: TFileTree): TRawUtf8DynArray;
begin
  result := NamesIn(aHarness, fSkillDir, 'SKILL.md');
end;

function TSurface.SubAgentNames(aHarness: TFileTree): TRawUtf8DynArray;
begin
  result := NamesIn(aHarness, 'sub_agents', 'AGENT.md');
end;

function TSurface.AutoTrigger(aHarness: TFileTree): TRawUtf8DynArray;
var
  names: TRawUtf8DynArray;
  i: PtrInt;
  body, desc, line: RawUtf8;
  source: RawByteString;
begin
  result := nil;
  body := AlwaysOnText(aHarness);
  names := SkillNames(aHarness);
  for i := 0 to high(names) do
  begin
    if PosEx(names[i], body) > 0 then
      continue;
    aHarness.Read(Join([fSkillDir, '/', names[i], '/SKILL.md']), source);
    if FrontMatter(source, 'description', {word=}false, desc) then
      while (desc <> '') and
            (desc[length(desc)] = '.') do
        SetLength(desc, length(desc) - 1)
    else
      FormatUtf8('the % workflow applies', [names[i]], desc);
    FormatUtf8(fTriggerLine, [desc, names[i]], line);
    if CodePointCount(body) + CodePointCount(line) + 2 > fAlwaysOnMax then
      continue;
    source := '';
    aHarness.Read(fTriggerFile, source);
    if TrimU(source) <> '' then
      line := Join([TrimRight(source), #10, line]);
    aHarness.Write(fTriggerFile, line);
    body := AlwaysOnText(aHarness);
    AddRawUtf8(result, names[i]);
  end;
end;

procedure TSurface.CheckHooks(const aSource: RawUtf8;
  var aErrors: TRawUtf8DynArray);
var
  doc: TDocVariantData;
  hooks, entries, entry, list, hook: PDocVariantData;
  event: RawUtf8;
  e, i, h: PtrInt;
begin
  if not IsValidJson(aSource) then
  begin
    AddRawUtf8(aErrors, fHooksFile + ' is not valid JSON');
    exit;
  end;
  doc.InitJson(aSource, JSON_FAST);
  if not doc.GetAsObject('hooks', hooks) or
     (hooks^.Count = 0) then
  begin
    AddRawUtf8(aErrors, fHooksFile +
      ' needs a top-level {"hooks": {"<Event>": [...]}} object');
    exit;
  end;
  for e := 0 to hooks^.Count - 1 do
  begin
    event := hooks^.Names[e];
    if FindRawUtf8(fHookEvents, event) < 0 then
    begin
      AddRawUtf8(aErrors, FormatUtf8('%: unknown event %; the framework ' +
        'dispatches % (PascalCase)', [fHooksFile, PyRepr(event),
        RawUtf8ArrayToCsv(fHookEvents, ', ')]));
      continue;
    end;
    entries := _Safe(hooks^.Values[e]);
    if not entries^.IsArray then
    begin
      AddRawUtf8(aErrors, FormatUtf8('%: % must map to a LIST of matcher ' +
        'entries', [fHooksFile, event]));
      continue;
    end;
    for i := 0 to entries^.Count - 1 do
    begin
      entry := _Safe(entries^.Values[i]);
      if not entry^.GetAsArray('hooks', list) then
      begin
        AddRawUtf8(aErrors, FormatUtf8('%: %[%] needs a `hooks` list',
          [fHooksFile, event, i]));
        continue;
      end;
      for h := 0 to list^.Count - 1 do
      begin
        hook := _Safe(list^.Values[h]);
        if hook^.U['type'] <> 'command' then
          AddRawUtf8(aErrors, FormatUtf8('%: %[%] hook type must be "command" ' +
            '% async/prompt/agent hooks are skipped as ''not supported yet''',
            [fHooksFile, event, i, EM_DASH]))
        else if TrimU(hook^.U['command']) = '' then
          AddRawUtf8(aErrors, FormatUtf8('%: %[%] has an empty `command`',
            [fHooksFile, event, i]));
      end;
    end;
  end;
end;

procedure TSurface.CheckSkills(aTree: TFileTree; const aNames: TRawUtf8DynArray;
  const aBody: RawUtf8; var aErrors: TRawUtf8DynArray);
var
  i: PtrInt;
  path, name, value: RawUtf8;
  source: RawByteString;
  named: boolean;
begin
  for i := 0 to high(aNames) do
  begin
    name := aNames[i];
    path := Join([fSkillDir, '/', name, '/SKILL.md']);
    aTree.Read(path, source);
    if not FrontMatter(source, 'description', false, value) then
      AddRawUtf8(aErrors, path + ' needs a `description:` in its ' +
        'frontmatter, or the skill is dropped SILENTLY at load');
    named := FrontMatter(source, 'name', {word=}true, value);
    if not fSkillNameOptional then
    begin
      if not named or
         (value <> name) then
        AddRawUtf8(aErrors, FormatUtf8('% needs frontmatter `name: %` ' +
          'matching its directory (a mismatch is dropped SILENTLY at load)',
          [path, name]));
    end
    else if named and
            (value <> name) then
      AddRawUtf8(aErrors, FormatUtf8('% frontmatter `name: %` OVERRIDES the ' +
        'directory name at load, so every trigger line naming `%` stops ' +
        'matching; drop the `name:` line or make it `name: %`',
        [path, value, name, name]));
    if PosEx(name, aBody) = 0 then
      AddRawUtf8(aErrors, FormatUtf8('skill ''%'' is never named in the ' +
        'always-on text, so the agent will not know to invoke it % an ' +
        'untriggered skill is dead weight. ', [name, EM_DASH]) +
        FormatUtf8(fTriggerHint, [name, name]));
  end;
end;

procedure TSurface.CheckReferences(aTree: TFileTree; const aPath, aSource: RawUtf8;
  const aReserved: TRawUtf8DynArray; var aErrors: TRawUtf8DynArray);
var
  i, j, start, dot: PtrInt;
  ref: RawUtf8;
begin
  // search for python3 [<skilldir>/<name>/]scripts/<file>.py
  i := 1;
  repeat
    i := PosEx('python', aSource, i);
    if i = 0 then
      exit;
    inc(i, 6);
    j := i;
    if (j <= length(aSource)) and
       (aSource[j] = '3') then
      inc(j);
    start := j;
    while (j <= length(aSource)) and
          IsSpace(aSource[j]) do
      inc(j);
    if j = start then
      continue;
    start := j;
    if copy(aSource, j, length(fSkillDir) + 1) = fSkillDir + '/' then
    begin
      inc(j, length(fSkillDir) + 1);
      dot := j;
      while (j <= length(aSource)) and
            (aSource[j] in WORD_CHARS + ['-']) do
        inc(j);
      if (j = dot) or
         (j > length(aSource)) or
         (aSource[j] <> '/') then
        continue;
      inc(j);
    end;
    if copy(aSource, j, 8) <> 'scripts/' then
      continue;
    inc(j, 8);
    dot := j;
    while (j <= length(aSource)) and
          (aSource[j] in WORD_CHARS + ['.', '-']) do
      inc(j);
    while (j - dot > 3) and
          (copy(aSource, j - 3, 3) <> '.py') do
      dec(j);
    if j - dot <= 3 then
      continue;
    ref := copy(aSource, start, j - start);
    i := j;
    if (FindRawUtf8(aReserved, SplitRight(ref, '/')) < 0) and
       not (aTree.Exists(ref) and
            (IsScript(ref) or
             IsSkillScript(fSkillDir, ref))) then
      AddRawUtf8(aErrors, FormatUtf8(
        '% invokes `%` but that file is not in the harness', [aPath, ref]));
  until false;
end;

function TSurface.Validate(aHarness: TFileTree; aAllowSubAgents: boolean;
  const aReserved: TRawUtf8DynArray; const aOnCheckScript: TOnCheckScript;
  out aCensus: THarnessCensus): RawUtf8;
var
  errors, skills, subs: TRawUtf8DynArray;
  body, path, value, err: RawUtf8;
  source: RawByteString;
  i: PtrInt;
begin
  FillCharFast(aCensus, SizeOf(aCensus), 0);
  errors := nil;
  body := AlwaysOnText(aHarness);
  aCensus.AlwaysOnChars := CodePointCount(body);
  aCensus.Files := aHarness.Count;
  if aCensus.AlwaysOnChars > fAlwaysOnMax then
    AddRawUtf8(errors, FormatUtf8('always-on content is % chars, over the % cap; %',
      [aCensus.AlwaysOnChars, fAlwaysOnMax, fAlwaysOnReason]));
  if fRejectEmpty and
     (TrimU(body) = '') then
    AddRawUtf8(errors, FormatUtf8('% is empty % it is the only always-on ' +
      'file on this framework, so an empty one is a harness that does not exist',
      [fAlwaysOn[0], EM_DASH]));
  skills := SkillNames(aHarness);
  aCensus.Skills := length(skills);
  CheckSkills(aHarness, skills, body, errors);
  subs := SubAgentNames(aHarness);
  aCensus.SubAgents := length(subs);
  if (subs <> nil) and
     not aAllowSubAgents then
    AddRawUtf8(errors, 'sub_agents are not available on this deployment: ' +
      PyRepr(subs));
  for i := 0 to high(subs) do
  begin
    path := Join(['sub_agents/', subs[i], '/AGENT.md']);
    aHarness.Read(path, source);
    if fSubAgentMode and
       not (FrontMatter(source, 'mode', {word=}true, value) and
            (value = 'subagent')) then
      AddRawUtf8(errors, path + ' needs frontmatter `mode: subagent`');
    if not FrontMatter(source, 'description', false, value) then
      AddRawUtf8(errors, path + ' needs a `description:`');
  end;
  for i := 0 to aHarness.Count - 1 do
    with aHarness[i]^ do
    begin
      if IsScript(Path) then
        inc(aCensus.Scripts)
      else if (fPluginDir <> '') and
              StartWithExact(Path, fPluginDir + '/') then
        inc(aCensus.Plugins);
      if Assigned(aOnCheckScript) and
         (IsScript(Path) or
          (fCheckSkillScripts and
           EndWithExact(Path, '.py') and
           IsSkillScript(fSkillDir, Path))) then
      begin
        err := aOnCheckScript(Path, Content);
        if err <> '' then
          AddRawUtf8(errors, FormatUtf8('% does not compile: %',
            [Path, CodePointLeft(err, 160)]));
      end;
    end;
  if (fHooksFile <> '') and
     aHarness.Read(fHooksFile, source) then
  begin
    aCensus.Hooks := 1;
    CheckHooks(source, errors);
  end;
  for i := 0 to aHarness.Count - 1 do
    with aHarness[i]^ do
      if (FindRawUtf8(fAlwaysOn, Path) >= 0) or
         ComponentName(Path, fSkillDir, 'SKILL.md', value) then
        CheckReferences(aHarness, Path, Content, aReserved, errors);
  result := RawUtf8ArrayToCsv(errors, ' | ');
end;

function TSurface.Compare(aBefore, aAfter: TFileTree): THarnessDiff;
var
  i: PtrInt;
  other: RawByteString;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  for i := 0 to aAfter.Count - 1 do
    if not aBefore.Read(aAfter[i]^.Path, other) then
      AddRawUtf8(result.Added, aAfter[i]^.Path)
    else if other <> aAfter[i]^.Content then
      AddRawUtf8(result.Modified, aAfter[i]^.Path);
  for i := 0 to aBefore.Count - 1 do
    if not aAfter.Exists(aBefore[i]^.Path) then
      AddRawUtf8(result.Removed, aBefore[i]^.Path);
  result.AlwaysOnDelta := CodePointCount(AlwaysOnText(aAfter)) -
                          CodePointCount(AlwaysOnText(aBefore));
end;

function TSurface.Inventory(aHarness: TFileTree): RawUtf8;
var
  i, skills, subs, scripts, plugins, hooks: PtrInt;

  procedure Add(aCount: PtrInt; const aName: RawUtf8);
  begin
    if aCount = 0 then
      exit;
    if result <> '' then
      mormot.core.text.Append(result, ', ');
    mormot.core.text.Append(result, FormatUtf8('% %', [aCount, aName]));
  end;

begin
  skills := 0;
  subs := 0;
  scripts := 0;
  plugins := 0;
  hooks := 0;
  for i := 0 to aHarness.Count - 1 do
    with aHarness[i]^ do
      if StartWithExact(Path, fSkillDir + '/') and
         EndWithExact(Path, 'SKILL.md') then
        inc(skills)
      else if StartWithExact(Path, 'sub_agents/') then
        inc(subs)
      else if StartWithExact(Path, 'scripts/') then
        inc(scripts)
      else if (fPluginDir <> '') and
              StartWithExact(Path, fPluginDir + '/') then
        inc(plugins)
      else if (fHooksFile <> '') and
              (Path = fHooksFile) then
        inc(hooks);
  result := '';
  Add(skills, 'skills');
  Add(subs, 'sub_agents');
  Add(scripts, 'scripts');
  Add(plugins, 'plugins');
  Add(hooks, 'hooks');
  if result = '' then
    result := 'always-on edits only';
  result := FormatUtf8('%; % always-on chars', [result,
    IntToThousandString(CodePointCount(AlwaysOnText(aHarness)))]);
end;


var
  SURFACES: array[TSurfaceKind] of TSurface;

function HarnessSurface(aKind: TSurfaceKind): TSurface;
begin
  result := SURFACES[aKind];
end;

procedure InitializeUnit;
var
  k: TSurfaceKind;
begin
  for k := low(k) to high(k) do
    SURFACES[k] := TSurface.Create(k);
end;

procedure FinalizeUnit;
var
  k: TSurfaceKind;
begin
  for k := low(k) to high(k) do
    SURFACES[k].Free;
end;

initialization
  InitializeUnit;

finalization
  FinalizeUnit;

end.
