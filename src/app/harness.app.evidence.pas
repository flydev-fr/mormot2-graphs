/// the files supplied to the models which improve a harness
// - part of the harness2-pascal project
unit harness.app.evidence;

{
  *****************************************************************************

    - evidence: task, sources, executions, candidates, as a TFileTree
    - tripwires: neither answers nor grades should ever reach a model
    - experience library: what was learnt from the previous tasks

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
  mormot.core.datetime,
  harness.dom.tree,
  harness.dom.text,
  harness.dom.surface,
  harness.dom.bench;

type
  /// exception raised if some evidence can not be supplied to a model
  EEvidence = class(ESynException);

  /// a candidate harness and its execution
  TCandidate = record
    RunLabel: RawUtf8;
    /// as returned by TSurface.Materialize - not owned
    Harness: TFileTree;
    /// not owned - may be nil
    Rollout: TRollout;
  end;
  TCandidateDynArray = array of TCandidate;

  /// why something was done in an earlier stage
  TDecision = record
    RunLabel: RawUtf8;
    Notes: RawUtf8;
  end;
  TDecisionDynArray = array of TDecision;

  /// all what a model could read to do its job
  TEvidence = class
  protected
    fFiles: TFileTree;
    fLayout: RawUtf8;
    procedure AddRollout(aRollout: TRollout);
    procedure AddCandidate(aSurface: TSurface; const aCandidate: TCandidate);
  public
    /// gather the evidence, or raise EEvidence
    // - aHarness and aLibrary may be nil
    constructor Create(const aBench: IWorkbench; const aTask: RawUtf8;
      const aRollouts: TRolloutObjArray; aHarness, aLibrary: TFileTree;
      const aPool: TCandidateDynArray; const aDecisions: TDecisionDynArray);
    destructor Destroy; override;
    /// the files, relative to the context/ folder
    property Files: TFileTree
      read fFiles;
    /// description of the files, for the model
    property Layout: RawUtf8
      read fLayout;
  end;

  /// what was learnt from a finished task
  TExperience = record
    Cue, Lesson, Evidence, Confidence: RawUtf8;
    /// what each edit did
    Edits: RawUtf8;
  end;

  /// the experience of the previous tasks of a domain
  TExperienceLibrary = class
  protected
    fSurface: TSurface;
    fDomain: RawUtf8;
    fFiles: TFileTree;
    fCues: array of record
      Folder, Cue, Inventory: RawUtf8;
    end;
    procedure UpdateIndex;
  public
    constructor Create(aSurface: TSurface; const aDomain: RawUtf8);
    destructor Destroy; override;
    /// store an adopted harness - ignored if there is no actual experience
    function Add(const aTask: RawUtf8; aHarness: TFileTree;
      const aWhy, aLabel, aRunID: RawUtf8;
      const aExperience: TExperience): boolean;
    /// number of stored tasks
    function Count: integer;
    /// INDEX.md and harnesses/ - void if there is no experience yet
    property Files: TFileTree
      read fFiles;
  end;

/// check if there is something to learn from this record
function HasExperience(const aExperience: TExperience): boolean;

/// copy all files into a folder of another tree
procedure AddFolder(aDest: TFileTree; const aFolder: RawUtf8; aSource: TFileTree);

/// extract a folder - result is owned by the caller
function ExtractFolder(aSource: TFileTree; const aFolder: RawUtf8): TFileTree;

/// remove a folder
procedure RemoveFolder(aTree: TFileTree; const aFolder: RawUtf8);

/// add the sources of a task into source/, without its secret files
// - returns the number of files
function AddSources(const aBench: IWorkbench; const aTask: RawUtf8;
  aDest: TFileTree): integer;

/// raise EEvidence if a file name matches the supplied patterns
procedure CheckNoSecret(aTree: TFileTree; const aPatterns: TRawUtf8DynArray);

/// returns why a tree contains some evaluation results, or ''
function FindVerdict(aTree: TFileTree): RawUtf8;

/// raise EEvidence if a tree contains some evaluation results
procedure CheckNoVerdict(aTree: TFileTree);


implementation

const
  /// texts found in the evaluation results of the reference benchmarks
  VERDICT_MARKERS: array[0..6] of RawUtf8 = (
    'deterministic_eval_summary',
    'deterministic_eval_result',
    'judge_scope_and_deterministic_status',
    'Judge findings on the rendered result',
    '"passed_count"',
    '"pass_rate"',
    '"test_pass_rate"');

procedure AddFolder(aDest: TFileTree; const aFolder: RawUtf8; aSource: TFileTree);
var
  i: PtrInt;
begin
  for i := 0 to aSource.Count - 1 do
    aDest.Write(Join([aFolder, '/', aSource[i]^.Path]), aSource[i]^.Content);
end;

function ExtractFolder(aSource: TFileTree; const aFolder: RawUtf8): TFileTree;
var
  i: PtrInt;
begin
  result := TFileTree.Create;
  for i := 0 to aSource.Count - 1 do
    with aSource[i]^ do
      if StartWithExact(Path, aFolder + '/') then
        result.Write(copy(Path, length(aFolder) + 2, maxInt), Content);
end;

procedure RemoveFolder(aTree: TFileTree; const aFolder: RawUtf8);
var
  p: TRawUtf8DynArray;
  i: PtrInt;
begin
  p := aTree.Paths(aFolder);
  for i := 0 to high(p) do
    aTree.Delete(p[i]);
end;

function AddSources(const aBench: IWorkbench; const aTask: RawUtf8;
  aDest: TFileTree): integer;
var
  files: TFileTree;
  secret: TRawUtf8DynArray;
  i: PtrInt;
begin
  result := 0;
  secret := aBench.SecretFiles;
  files := TFileTree.Create;
  try
    aBench.TaskFiles(aTask, files);
    for i := 0 to files.Count - 1 do
      if not MatchAnyPath(files[i]^.Path, secret) then
      begin
        aDest.Write('source/' + files[i]^.Path, files[i]^.Content);
        inc(result);
      end;
  finally
    files.Free;
  end;
end;

procedure CheckNoSecret(aTree: TFileTree; const aPatterns: TRawUtf8DynArray);
var
  i: PtrInt;
begin
  if aPatterns <> nil then
    for i := 0 to aTree.Count - 1 do
      if MatchAnyPath(aTree[i]^.Path, aPatterns) then
        EEvidence.RaiseUtf8('answer-key path would enter model context: %',
          [aTree[i]^.Path]);
end;

function FindVerdict(aTree: TFileTree): RawUtf8;
var
  i, m: PtrInt;
begin
  for i := 0 to aTree.Count - 1 do
    for m := 0 to high(VERDICT_MARKERS) do
      with aTree[i]^ do
        if (PosEx(VERDICT_MARKERS[m], Path) > 0) or
           (PosEx(VERDICT_MARKERS[m], Content) > 0) then
        begin
          FormatUtf8('file % contains grader-verdict marker %; remove or rename ' +
            'that string: files carrying it cannot be served as evidence to ' +
            'later tasks', [PyRepr(Path), PyRepr(VERDICT_MARKERS[m])], result);
          exit;
        end;
  result := '';
end;

procedure CheckNoVerdict(aTree: TFileTree);
var
  err: RawUtf8;
begin
  err := FindVerdict(aTree);
  if err <> '' then
    EEvidence.RaiseU(err);
end;

function Lines(const aLines: array of RawUtf8): RawUtf8;
begin
  result := RawUtf8ArrayToCsv(TRawUtf8DynArrayFrom(aLines), #10);
end;

function Thousands(aValue: PtrInt): RawUtf8;
begin
  ShortStringToAnsi7String(IntToThousandString(aValue), result);
end;


{ TEvidence }

constructor TEvidence.Create(const aBench: IWorkbench; const aTask: RawUtf8;
  const aRollouts: TRolloutObjArray; aHarness, aLibrary: TFileTree;
  const aPool: TCandidateDynArray; const aDecisions: TDecisionDynArray);
var
  i, sources: PtrInt;
  names, notes, err: RawUtf8;
  rendered: TRawUtf8DynArray;
begin
  inherited Create;
  fFiles := TFileTree.Create;
  fFiles.Write('task.md', aBench.TaskPrompt(aTask));
  sources := AddSources(aBench, aTask, fFiles);
  for i := 0 to high(aDecisions) do
  begin
    notes := aDecisions[i].Notes;
    if notes = '' then
      notes := 'No decision notes returned.';
    fFiles.Write(Join(['decisions/', aDecisions[i].RunLabel, '.md']), notes);
  end;
  for i := 0 to high(aRollouts) do
  begin
    AddRollout(aRollouts[i]);
    if aRollouts[i].Ok then
      AddRawUtf8(rendered, aRollouts[i].RunLabel)
    else
      Append(err, ['; ', aRollouts[i].RunLabel, ': ', aRollouts[i].Error]);
  end;
  if aHarness <> nil then
    AddFolder(fFiles, 'harness', aHarness);
  for i := 0 to high(aPool) do
    AddCandidate(aBench.Surface, aPool[i]);
  if aLibrary <> nil then
    AddFolder(fFiles, 'library', aLibrary);
  CheckNoSecret(fFiles, aBench.SecretFiles);
  CheckNoVerdict(fFiles);
  if (aRollouts <> nil) and
     (rendered = nil) then
    EEvidence.RaiseUtf8('no trajectory could be rendered for ANY rollout%', [err]);
  // only describe what is actually there
  fLayout := 'context/task.md                  the task as the agent received it';
  if sources > 0 then
    Append(fLayout, #10'context/source/                 task source materials');
  if aDecisions <> nil then
    Append(fLayout, #10'context/decisions/              ' +
      'earlier edits and composition decisions');
  if rendered <> nil then
  begin
    for i := 0 to MinPtrInt(high(rendered), 5) do
    begin
      if i > 0 then
        Append(names, ', ');
      Append(names, rendered[i], '.md');
    end;
    if length(rendered) > 6 then
      Append(names, [' (+', length(rendered) - 6, ' more)']);
    Append(fLayout, #10'context/rollouts/               FULL trajectories: ', names);
  end;
  if aRollouts <> nil then
    Append(fLayout, #10'context/deliverables/<label>/    the files each rollout ' +
      'produced, one per artifact (browse INDEX.md for the set)');
  if (aHarness <> nil) and
     (aHarness.Count > 0) then
    Append(fLayout, [#10'context/harness/                the harness you are ' +
      'editing (', aHarness.Count, ' files)']);
  if aPool <> nil then
    Append(fLayout, [#10'context/pool/                   ', length(aPool),
      ' candidates, each with its harness and its rollout']);
  if (aLibrary <> nil) and
     (aLibrary.Count > 0) then
    Append(fLayout, #10'context/library/                earlier tasks in this ' +
      'area -- browse INDEX.md first, then open what looks relevant');
end;

destructor TEvidence.Destroy;
begin
  fFiles.Free;
  inherited Destroy;
end;

procedure TEvidence.AddRollout(aRollout: TRollout);
var
  i: PtrInt;
  folder, name, body, index: RawUtf8;
begin
  if aRollout.Ok then
    body := aRollout.Trajectory
  else
    FormatUtf8('(trajectory unavailable: %)', [aRollout.Error], body);
  fFiles.Write(Join(['rollouts/', aRollout.RunLabel, '.md']), body);
  folder := 'deliverables/' + aRollout.RunLabel;
  if aRollout.Files.Count = 0 then
  begin
    fFiles.Write(folder + '.md', '(no deliverable produced)');
    exit;
  end;
  for i := 0 to aRollout.Files.Count - 1 do
  begin
    body := FileText(aRollout.Files[i]^.Content);
    name := StringReplaceAll(aRollout.Files[i]^.Path, '/', '__');
    if not EndWithExact(name, '.txt') then
      Append(name, '.txt');
    fFiles.Write(Join([folder, '/', name]), body);
    Append(index, ['- `', aRollout.Files[i]^.Path, '`  (',
      Thousands(CodePointCount(body)), ' chars extracted)'#10]);
  end;
  fFiles.Write(folder + '/INDEX.md', FormatUtf8('# % produced % file(s)'#10#10'%'#10,
      [aRollout.RunLabel, aRollout.Files.Count, index]) + Lines([
    'Each `.txt` is the artifact converted to text by the SAME reader the work',
    'is assessed through, so reason about correctness from these -- an artifact',
    'that does not survive that conversion is treated as unreadable however good',
    'it looks. `images/` holds any images from the same set, which are also part',
    'of how the work is read.',
    '']));
end;

procedure TEvidence.AddCandidate(aSurface: TSurface; const aCandidate: TCandidate);
var
  current, before, after: TFileTree;
  names: TRawUtf8DynArray;
  a, b: RawByteString;
  dir, diff, body: RawUtf8;
  i: PtrInt;
begin
  dir := 'pool/' + aCandidate.RunLabel;
  if aCandidate.Harness <> nil then
  begin
    AddFolder(fFiles, dir + '/harness', aCandidate.Harness);
    before := nil;
    after := nil;
    current := ExtractFolder(fFiles, 'harness');
    try
      before := aSurface.Extract(current);
      after := aSurface.Extract(aCandidate.Harness);
      names := before.Paths;
      for i := 0 to after.Count - 1 do
        AddRawUtf8(names, after[i]^.Path);
      QuickSortRawUtf8(names, length(names));
      DeduplicateRawUtf8(names);
      for i := 0 to high(names) do
      begin
        a := '';
        b := '';
        before.Read(names[i], a);
        after.Read(names[i], b);
        Append(diff, UnifiedDiff(a, b, 'current/' + names[i],
          Join([aCandidate.RunLabel, '/', names[i]])));
      end;
    finally
      after.Free;
      before.Free;
      current.Free;
    end;
    fFiles.Write(dir + '/harness.diff', diff);
  end;
  if aCandidate.Rollout = nil then
    exit;
  if aCandidate.Rollout.Ok then
  begin
    fFiles.Write(dir + '/rollout.md', aCandidate.Rollout.Trajectory);
    body := aCandidate.Rollout.DeliverableText;
    if body = '' then
      body := '(nothing produced)';
    fFiles.Write(dir + '/produced.md', body);
  end
  else
    fFiles.Write(dir + '/rollout.md',
      FormatUtf8('(unavailable: %)', [aCandidate.Rollout.Error]));
end;


{ TExperienceLibrary }

function HasExperience(const aExperience: TExperience): boolean;
begin
  result := (TrimU(aExperience.Cue) <> '') and
            (TrimU(aExperience.Lesson) <> '') and
            (TrimU(aExperience.Evidence) <> '');
end;

constructor TExperienceLibrary.Create(aSurface: TSurface; const aDomain: RawUtf8);
begin
  inherited Create;
  fSurface := aSurface;
  fDomain := aDomain;
  fFiles := TFileTree.Create;
end;

destructor TExperienceLibrary.Destroy;
begin
  fFiles.Free;
  inherited Destroy;
end;

function TExperienceLibrary.Count: integer;
begin
  result := length(fCues);
end;

function TExperienceLibrary.Add(const aTask: RawUtf8; aHarness: TFileTree;
  const aWhy, aLabel, aRunID: RawUtf8; const aExperience: TExperience): boolean;
var
  entry, harness: TFileTree;
  text, folder: RawUtf8;
  i, n: PtrInt;

  procedure AddField(const aName, aValue: RawUtf8);
  begin
    if aValue <> '' then
      Append(text, ['- **', aName, '**: ', TrimU(aValue), #10]);
  end;

begin
  result := false;
  if not HasExperience(aExperience) then
    exit;
  folder := StringReplaceAll(aTask, '/', '__');
  text := FormatUtf8('# %'#10#10'- adopted: `%`', [aTask, aLabel]);
  if aRunID <> '' then
    Append(text, ['  (run `', aRunID, '`)']);
  Append(text, [#10'- components: ', fSurface.Inventory(aHarness), #10#10]);
  if TrimU(aWhy) <> '' then
    Append(text, ['## Why this was chosen'#10, TrimU(aWhy), #10#10]);
  if aExperience.Edits <> '' then
    Append(text, ['## What each edit did'#10, TrimU(aExperience.Edits), #10#10]);
  Append(text, '## Transferable lesson'#10);
  AddField('cue', aExperience.Cue);
  AddField('lesson', aExperience.Lesson);
  AddField('evidence', aExperience.Evidence);
  AddField('confidence', aExperience.Confidence);
  harness := nil;
  entry := TFileTree.Create;
  try
    harness := fSurface.Materialize(aHarness, {stubs=}false);
    AddFolder(entry, 'harness', harness);
    entry.Write('EXPERIENCE.md', text);
    CheckNoVerdict(entry);
    folder := 'harnesses/' + folder;
    RemoveFolder(fFiles, folder);
    AddFolder(fFiles, folder, entry);
    n := -1;
    for i := 0 to high(fCues) do
      if fCues[i].Folder = folder then
        n := i;
    if n < 0 then
    begin
      // keep the entries sorted
      n := length(fCues);
      SetLength(fCues, n + 1);
      while (n > 0) and
            (StrComp(pointer(fCues[n - 1].Folder), pointer(folder)) > 0) do
      begin
        fCues[n] := fCues[n - 1];
        dec(n);
      end;
    end;
    fCues[n].Folder := folder;
    fCues[n].Cue := TrimU(aExperience.Cue);
    fCues[n].Inventory := fSurface.Inventory(harness);
  finally
    harness.Free;
    entry.Free;
  end;
  UpdateIndex;
  result := true;
end;

procedure TExperienceLibrary.UpdateIndex;
var
  text: RawUtf8;
  i: PtrInt;
begin
  text := FormatUtf8('# Library % %'#10#10'Each entry is an earlier task in THIS ' +
    'domain whose harness was chosen, stored with its FULL component tree and why ' +
    'it was picked. Browse this index, then open the entries that look relevant to ' +
    'the matter in front of you.'#10, [EM_DASH, fDomain]);
  for i := 0 to high(fCues) do
    with fCues[i] do
      Append(text, [#10'## `', Folder, '/`'#10'- harness: `', Folder,
        '/harness/` ', EM_DASH, ' ', Inventory, #10'- why:     `', Folder,
        '/EXPERIENCE.md`'#10'- cue:     ', Cue, #10]);
  fFiles.Write('INDEX.md', text);
end;

end.
