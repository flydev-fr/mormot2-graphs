/// regression tests for the harness improvement loop
// - reference values come from fixtures/harness2.py
unit test.harness.improve;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.json,
  mormot.core.variants,
  mormot.core.test,
  mormot.crypt.core,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.text,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench,
  harness.app.evidence,
  harness.app.improve,
  harness.app.improve.result,
  harness.app.report,
  harness.serv.demo,
  harness.infra.store.orm;

type
  /// compare with the values computed by the original code
  TTestReference = class(TSynTestCase)
  protected
    fRef: TDocVariantData;
    function Surface(const aName: RawUtf8): TSurface;
  public
    procedure Setup; override;
  published
    procedure Prompts;
    procedure Shuffles;
    procedure Diffs;
    procedure EditableSurface;
    procedure Validation;
    procedure StreamOrder;
    procedure Workflow;
  end;

  /// TDemoWorkbench with some failures
  TTestWorkbench = class(TDemoWorkbench)
  public
    ID: RawUtf8;
    FailExecute, FailScore: boolean;
    Scored: integer;
    function Identity: RawUtf8; override;
    procedure TaskFiles(const aTask: RawUtf8; aFiles: TFileTree); override;
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken); override;
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade); override;
  end;

  /// TDemoProposer which records its sessions, and may fail
  TTestProposer = class(TDemoProposer)
  protected
    fSafe: TLightLock;
  public
    /// label=mission,evidence,files
    Seen: TDocVariantData;
    /// sessions starting with this text will fail
    FailOn: RawUtf8;
    /// answer without any lesson
    NoEntry: boolean;
    /// path and content added by the first attempt of each stage
    DefectPath, DefectBody: RawUtf8;
    /// harness and mission received by the second attempt
    RetryScript, RetryMission: RawUtf8;
    constructor Create;
    procedure Call(const aLabel, aMission: RawUtf8; aWorkspace: TFileTree;
      const aCancel: ICancelToken; var aReply: TProposerReply); override;
  end;

  TTestImprover = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fBench: TTestWorkbench;
    fBenchRef: IWorkbench;
    fProposer: TTestProposer;
    fProposerRef: IProposer;
    fImprover: TImprover;
    fAll: TTaskResultObjArray;
    procedure MethodSetup; override;
    procedure MethodCleanUp; override;
    procedure Run(aK: integer);
    function CheckScript(const aPath, aSource: RawUtf8): RawUtf8;
  published
    procedure ResumeEverything;
    procedure OnlyChangedInputs;
    procedure RetryKeepsEdits;
    procedure InvalidProposalFallsBack;
    procedure SessionFailure;
    procedure SelectionFailure;
    procedure NothingToLearn;
    procedure BaseFailure;
    procedure Budget;
    procedure Judge;
    procedure SecretsAndVerdicts;
    procedure NamesAndChoices;
  end;


implementation

{ TTestReference }

procedure TTestReference.Setup;
var
  fn: TFileName;
begin
  fn := MakePath([Executable.ProgramFilePath, '..', '..', 'tests', 'fixtures',
    'harness2.json']);
  Check(fRef.InitJson(StringFromFile(fn), JSON_FAST_FLOAT), 'harness2.json');
end;

function TTestReference.Surface(const aName: RawUtf8): TSurface;
begin
  if aName = 'codex' then
    result := HarnessSurface(skCodex)
  else
    result := HarnessSurface(skOpencode);
end;

procedure TTestReference.Prompts;
var
  ref: PDocVariantData;
  work: array[0..1] of TWorkPrompts;
  w, s, d, i, n: PtrInt;
  name: RawUtf8;
  surf: TSurface;

  procedure Compare(const aKey, aText: RawUtf8);
  begin
    inc(n);
    CheckEqual(Sha256(aText), ref^.U[aKey], aKey);
  end;

const
  K: array[0..3] of array[0..2] of integer = (
    (1, 1, 0), (3, 2, 0), (2, 1, 1), (2, 2, 2));
  ROUNDS: array[0..2] of array[0..1] of integer = ((1, 2), (2, 2), (2, 3));
  NAMES: array[0..1] of RawUtf8 = ('min', 'full');
  KINDS: array[0..1] of RawUtf8 = ('opencode', 'codex');
  DIMS: array[THarnessDim] of RawUtf8 = ('INV', 'DOM');
begin
  ref := fRef.O['prompts'];
  n := 0;
  work[0] := WorkPrompts('reconcile');
  with work[1] do
  begin
    Work := Join(['  draft ', UnicodeCharToUtf8($201C), 'good',
      UnicodeCharToUtf8($201D), ' contracts'#10]);
    DomainWord := Join(['Pr', UnicodeCharToUtf8($e9), 'fecture']);
    DeliverableWord := 'memo';
    InvariantLevers := #10'- lever one @@k@@'#10;
    DomainLevers := '- lever two';
    Yardstick := 'read twice'#10#10#10#10'then write';
    DomainGuidance := 'mind the dates';
    SelectionChecks := 'totals match';
    SelectionLead := ' safety first ';
    Conformance := scValueOnly;
  end;
  for w := 0 to 1 do
  begin
    for s := 0 to 1 do
    begin
      surf := Surface(KINDS[s]);
      name := Join([NAMES[w], '.', KINDS[s], '.']);
      for d := 0 to 1 do
        for i := 0 to high(K) do
          Compare(name + FormatUtf8('propose.%.%.%.%',
            [DIMS[THarnessDim(d)], K[i][0], K[i][1], K[i][2]]),
            PromptPropose(work[w], THarnessDim(d), surf, K[i][0], K[i][1], K[i][2]));
      for i := 1 to 5 do
        if i in [1, 2, 5] then
          Compare(FormatUtf8('%aggregate.%', [name, i]),
            PromptAggregate(work[w], surf, i));
      for i := 0 to high(ROUNDS) do
        Compare(FormatUtf8('%round.%.%', [name, ROUNDS[i][0], ROUNDS[i][1]]),
          PromptComposeRound(work[w], surf, ROUNDS[i][0], ROUNDS[i][1]));
    end;
    Compare(NAMES[w] + '.select', PromptSelect(work[w], 4));
    Compare(NAMES[w] + '.select.assets',
      PromptSelect(work[w], 2, '    some/  file'#10));
    Compare(NAMES[w] + '.experience', PromptExperience(work[w]));
  end;
  CheckEqual(n, ref^.Count, 'all prompts');
  name := PromptPropose(work[0], hdInvariant, HarnessSurface(skNative), 1, 1, 0);
  Check(PosEx('plugin/', name) = 0, 'no plugin in our own engine');
  Check(PosEx('@@', name) = 0, 'everything is rendered');
  work[0].Work := 'please the Grader';
  try
    CheckWorkPrompts(work[0]);
    Check(false, 'should raise');
  except
    on E: Exception do
      Check(E.ClassType = EHarness);
  end;
end;

procedure TTestReference.Shuffles;
var
  ref, one: PDocVariantData;
  list: TRawUtf8DynArray;
  i, j: PtrInt;
begin
  ref := fRef.A['shuffles'];
  Check(ref^.Count > 0);
  for i := 0 to ref^.Count - 1 do
  begin
    one := _Safe(ref^.Values[i]);
    list := nil;
    SetLength(list, one^.I['n']);
    for j := 0 to high(list) do
      FormatUtf8('i%', [j], list[j]);
    if VarIsString(one^.Value['seed']) then
      SeededShuffle(list, one^.U['seed'])
    else
      SeededShuffle(list, QWord(one^.I['seed']));
    CheckEqual(Sha256(RawUtf8ArrayToCsv(list)), one^.U['sha'], one^.ToJson);
  end;
end;

procedure TTestReference.Diffs;
var
  ref, one: PDocVariantData;
  i: PtrInt;
begin
  ref := fRef.A['diffs'];
  Check(ref^.Count > 0);
  for i := 0 to ref^.Count - 1 do
  begin
    one := _Safe(ref^.Values[i]);
    CheckEqual(Sha256(UnifiedDiff(one^.U['a'], one^.U['b'], 'current/f', 'x/f')),
      one^.U['sha'], UInt32ToUtf8(i));
  end;
end;

procedure TTestReference.EditableSurface;
var
  ref: PDocVariantData;
  paths, ok: TRawUtf8DynArray;
  s: TSurfaceKind;
  i: PtrInt;
begin
  ref := fRef.O['allowed'];
  ref^.A['paths']^.ToRawUtf8DynArray(paths);
  Check(paths <> nil);
  for s := skOpencode to skCodex do
  begin
    ok := nil;
    for i := 0 to high(paths) do
      if HarnessSurface(s).IsAllowed(paths[i]) then
        AddRawUtf8(ok, paths[i]);
    CheckEqual(RawUtf8ArrayToCsv(ok), ref^.A[HarnessSurface(s).Name]^.ToCsv);
  end;
  Check(not HarnessSurface(skNative).IsAllowed('plugin/a.ts'));
end;

procedure TTestReference.Validation;
var
  ref, one, files, c: PDocVariantData;
  tree: TFileTree;
  surf: TSurface;
  census: THarnessCensus;
  reserved: TRawUtf8DynArray;
  i, j: PtrInt;
  err: RawUtf8;
begin
  reserved := TRawUtf8DynArrayFrom(['read_doc.py', 'pack.py', 'unpack.py']);
  ref := fRef.A['harnesses'];
  Check(ref^.Count > 0);
  tree := TFileTree.Create;
  try
    for i := 0 to ref^.Count - 1 do
    begin
      one := _Safe(ref^.Values[i]);
      surf := Surface(one^.U['surface']);
      files := one^.O['tree'];
      tree.Clear;
      for j := 0 to files^.Count - 1 do
        tree.Write(files^.Names[j], VariantToUtf8(files^.Values[j]));
      CheckEqual(surf.Inventory(tree), one^.U['inventory'], one^.U['name']);
      CheckEqual(surf.Validate(tree, false, reserved, nil, census),
        one^.U['error0'], one^.U['name']);
      err := surf.Validate(tree, true, reserved, nil, census);
      CheckEqual(err, one^.U['error1'], one^.U['name']);
      if err = '' then
      begin
        c := one^.O['census'];
        CheckEqual(census.AlwaysOnChars, c^.I['always_on_chars']);
        CheckEqual(census.Files, c^.I['n_files']);
        CheckEqual(census.Skills, c^.I['skills']);
        CheckEqual(census.SubAgents, c^.I['sub_agents']);
        CheckEqual(census.Scripts, c^.I['scripts']);
        CheckEqual(census.Plugins, c^.I['plugins']);
        CheckEqual(census.Hooks, c^.I['hooks']);
      end;
      CheckEqual(RawUtf8ArrayToCsv(surf.AutoTrigger(tree)),
        one^.A['triggered']^.ToCsv, one^.U['name']);
      CheckEqual(Sha256(surf.AlwaysOnText(tree)), one^.U['after'], one^.U['name']);
    end;
  finally
    tree.Free;
  end;
end;

procedure TTestReference.StreamOrder;
var
  ref, one: PDocVariantData;
  s: TTaskStreamDynArray;
  seed: Int64;
  got: TRawUtf8DynArray;
  i, j, k: PtrInt;
begin
  ref := fRef.A['streams'];
  Check(ref^.Count > 0);
  for i := 0 to ref^.Count - 1 do
  begin
    one := _Safe(ref^.Values[i]);
    s := nil;
    SetLength(s, 3);
    s[0].Domain := 'b';
    s[0].Tasks := TRawUtf8DynArrayFrom(['b2', 'b1', 'b10']);
    s[1].Domain := Join(['Droit ', UnicodeCharToUtf8($e9)]);
    s[1].Tasks := TRawUtf8DynArrayFrom(['d1']);
    s[2].Domain := 'a';
    s[2].Tasks := TRawUtf8DynArrayFrom(['x', 'z', 'y']);
    seed := -1;
    if not VarIsEmptyOrNull(one^.Value['seed']) then
      seed := one^.I['seed'];
    OrderStreams(s, seed);
    got := nil;
    for j := 0 to high(s) do
      for k := 0 to high(s[j].Tasks) do
        AddRawUtf8(got, Join([s[j].Domain, '/', s[j].Tasks[k]]));
    CheckEqual(RawUtf8ArrayToCsv(got), one^.A['stream']^.ToCsv);
  end;
end;

procedure TTestReference.Workflow;
var
  db: THarnessDatabase;
  bench: IWorkbench;
  prop: TTestProposer;
  propref: IProposer;
  imp: TImprover;
  all: TTaskResultObjArray;
  calls, results, one, got: PDocVariantData;
  k, i, j, c, n: PtrInt;
  m: TModeResult;
  ids: RawUtf8;
  v: variant;
begin
  calls := fRef.O['workflow']^.O['calls'];
  results := fRef.O['workflow']^.O['results'];
  n := 0;
  for k := 1 to 2 do
  begin
    db := THarnessDatabase.Create('');
    bench := TTestWorkbench.Create;
    prop := TTestProposer.Create;
    propref := prop;
    imp := TImprover.Create(db.Flows, db.Trees, bench, propref);
    try
      imp.K := k;
      all := imp.RunAll(imp.Streams);
      CheckEqual(length(all), 2);
      for i := 0 to high(all) do
      begin
        CheckEqual(RawUtf8ArrayToCsv(all[i].Errors), '');
        Check(all[i].Status = tsOk);
        for j := 0 to high(all[i].Modes) do
        begin
          m := all[i].Modes[j];
          one := results^.O[FormatUtf8('%/%/%', [k, all[i].Task, ToText(m.Mode)])];
          v := m.Ledger.ToVariant;
          CheckEqual(_Safe(v)^.A['rollouts']^.ToJson, one^.A['rollouts']^.ToJson);
          CheckEqual(_Safe(v)^.A['sessions']^.ToJson, one^.A['sessions']^.ToJson);
          CheckEqual(m.Selection.ChosenLabel, one^.U['chosen']);
          CheckEqual(length(m.Selection.Labels), one^.O['id_map']^.Count);
          for c := 0 to high(m.Selection.Labels) do
            CheckEqual(m.Selection.Labels[c],
              one^.O['id_map']^.U[AnonymousID(c)]);
          if m.Mode = hmParallel then
          begin
            CheckEqual(_Safe(m.Similarity)^.I['n_distinct'],
              one^.O['similarity']^.I['n_distinct']);
            CheckSame(_Safe(m.Similarity)^.D['mean_line_jaccard'],
              one^.O['similarity']^.D['mean_line_jaccard']);
          end;
        end;
      end;
      // every session received the very same mission and evidence
      for i := 0 to prop.Seen.Count - 1 do
      begin
        ids := prop.Seen.Names[i];
        got := _Safe(prop.Seen.Values[i]);
        if CheckFailed(calls^.Exists(ids), ids) then
          continue;
        one := calls^.O[ids];
        CheckEqual(got^.I['files'], one^.I['files'], ids);
        CheckEqual(got^.U['mission'], one^.U['mission'], ids);
        CheckEqual(got^.U['evidence'], one^.U['evidence'], ids);
        inc(n);
      end;
      ObjArrayClear(all);
    finally
      imp.Free;
      propref := nil;
      bench := nil;
      db.Free;
    end;
  end;
  CheckEqual(n, calls^.Count, 'all sessions');
end;


{ TTestWorkbench }

function TTestWorkbench.Identity: RawUtf8;
begin
  result := 'test' + ID;
end;

procedure TTestWorkbench.TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
begin
  inherited TaskFiles(aTask, aFiles);
  if aTask = 'ledger-1' then
    aFiles.Write('reference_answer.txt', 'secret "pass_rate"');
end;

procedure TTestWorkbench.Execute(const aTask: RawUtf8; aHarness: TFileTree;
  aRollout: TRollout; const aCancel: ICancelToken);
begin
  if FailExecute then
    EHarness.RaiseU('executor down');
  inherited Execute(aTask, aHarness, aRollout, aCancel);
  aRollout.Usd := 0.25;
end;

procedure TTestWorkbench.Score(const aTask: RawUtf8; aRollout: TRollout;
  const aCancel: ICancelToken; var aGrade: TGrade);
begin
  InterlockedIncrement(Scored);
  if FailScore then
    EHarness.RaiseU('judge down');
  inherited Score(aTask, aRollout, aCancel, aGrade);
  aGrade.Usd := 0.5;
end;


{ TTestProposer }

constructor TTestProposer.Create;
begin
  inherited Create;
  Seen.InitFast(dvObject);
end;

procedure TTestProposer.Call(const aLabel, aMission: RawUtf8;
  aWorkspace: TFileTree; const aCancel: ICancelToken; var aReply: TProposerReply);
var
  evidence: TFileTree;
  action: RawUtf8;
  script: RawByteString;
begin
  action := SplitRight(aLabel, '/');
  evidence := ExtractFolder(aWorkspace, 'context');
  fSafe.Lock;
  try
    Seen.AddValue(aLabel, _ObjFast([
      'mission', Sha256(aMission),
      'evidence', InputsFingerprint('', evidence),
      'files', evidence.Count]));
  finally
    fSafe.UnLock;
    evidence.Free;
  end;
  aReply.Usd := 1;
  if (FailOn <> '') and
     StartWithExact(action, FailOn) then
  begin
    InterlockedIncrement(fCalls);
    EHarness.RaiseU('model down');
  end;
  if NoEntry and
     StartWithExact(action, 'experience') then
  begin
    InterlockedIncrement(fCalls);
    aReply.Text := 'NO_ENTRY';
    exit;
  end;
  if EndWithExact(action, '.a2') then
  begin
    aWorkspace.Read('context/harness/' + DEMO_SCRIPT, script);
    fSafe.Lock;
    RetryScript := script;
    RetryMission := aMission;
    fSafe.UnLock;
    if DefectBody <> 'keep' then
      aWorkspace.Delete('context/harness/' + DefectPath);
  end;
  inherited Call(aLabel, aMission, aWorkspace, aCancel, aReply);
  if (DefectPath <> '') and
     (EndWithExact(action, '.a1') or
      (DefectBody = 'keep')) and
     not StartWithExact(action, 'experience') and
     not StartWithExact(action, 'select') then
    aWorkspace.Write('context/harness/' + DefectPath, DefectBody);
end;


{ TTestImprover }

procedure TTestImprover.MethodSetup;
begin
  fDb := THarnessDatabase.Create('');
  fBench := TTestWorkbench.Create;
  fBenchRef := fBench;
  fProposer := TTestProposer.Create;
  fProposerRef := fProposer;
  fImprover := TImprover.Create(fDb.Flows, fDb.Trees, fBenchRef, fProposerRef);
end;

procedure TTestImprover.MethodCleanUp;
begin
  ObjArrayClear(fAll);
  FreeAndNil(fImprover);
  fProposerRef := nil;
  fBenchRef := nil;
  FreeAndNil(fDb);
end;

procedure TTestImprover.Run(aK: integer);
begin
  ObjArrayClear(fAll);
  fImprover.K := aK;
  fAll := fImprover.RunAll(fImprover.Streams);
  CheckEqual(length(fAll), 2);
end;

function TTestImprover.CheckScript(const aPath, aSource: RawUtf8): RawUtf8;
begin
  result := '';
  if PosEx('broken(:', aSource) > 0 then
    result := 'SyntaxError: invalid syntax';
end;

procedure TTestImprover.ResumeEverything;
var
  calls, executed: integer;
  i, j: PtrInt;
const
  TOTALS: array[0..1] of RawUtf8 = ('Total: 85.15'#10, 'Total: 20.25'#10);
begin
  Run(2);
  // 4k-k rollouts by mode + k shared ones, 3k sessions + selection + reflection
  CheckEqual(fBench.Executed, 2 * (2 * 6 + 2));
  CheckEqual(fProposer.Calls, 2 * 2 * (6 + 2));
  for i := 0 to 1 do
  begin
    Check(fAll[i].Status = tsOk);
    CheckSame(fAll[i].Usd, 14 * 0.25 + 16);
    for j := 0 to 1 do
      with fAll[i].Modes[j] do
      begin
        Check(Ok);
        CheckEqual(length(Ledger.Rollouts), 8);
        CheckEqual(length(Ledger.Sessions), 6);
        Check(Selection.Ok and not Selection.Trivial);
        CheckEqual(Selection.Chosen.DeliverableText, TOTALS[i]);
      end;
  end;
  calls := fProposer.Calls;
  executed := fBench.Executed;
  Run(2);
  CheckEqual(fProposer.Calls, calls);
  CheckEqual(fBench.Executed, executed);
  for i := 0 to 1 do
  begin
    Check(fAll[i].Status = tsResumed);
    Check(fAll[i].Modes[0].Ok);
    CheckSame(fAll[i].Usd, 19.5, DOUBLE_SAME, 'cost is not counted twice');
  end;
end;

procedure TTestImprover.OnlyChangedInputs;
var
  calls: integer;
begin
  Run(1);
  calls := fProposer.Calls;
  fBench.ID := 'other model';
  Run(1);
  // new executions with the very same outputs: no session is needed
  CheckEqual(fBench.Executed, 2 * 2 * 7);
  CheckEqual(fProposer.Calls, calls);
end;

procedure TTestImprover.RetryKeepsEdits;
var
  i: PtrInt;
  s: TStage;
const
  DEFECTS: array[0..1] of array[0..1] of RawUtf8 = (
    ('scripts/check.py', 'def broken(:'#10),
    ('scripts/summarize.py.bak', 'an editor backup'));
begin
  fImprover.OnCheckScript := CheckScript;
  for i := 0 to 1 do
  begin
    fProposer.DefectPath := DEFECTS[i][0];
    fProposer.DefectBody := DEFECTS[i][1];
    fImprover.Tag := 't' + UInt32ToUtf8(i);
    Run(1);
    s := fAll[0].Modes[0].Stage('inv1');
    Check(not s.FellBack);
    Check(not s.KeptBase);
    CheckEqual(s.Attempts, 2);
    CheckSame(s.Usd, 2, DOUBLE_SAME, 'both attempts have a cost');
    Check(not s.Harness.Exists(DEFECTS[i][0]));
    Check(PosEx('PREVIOUS ATTEMPT WAS REJECTED', fProposer.RetryMission) > 0);
    Check(PosEx(DEFECTS[i][0], fProposer.RetryMission) > 0);
    Check(PosEx(DEMO_DEFECT, fProposer.RetryScript) = 0, 'edits are kept');
    Check(fAll[0].Succeeded);
  end;
end;

procedure TTestImprover.InvalidProposalFallsBack;
var
  s: TStage;
begin
  fProposer.DefectPath := 'outside.md';
  fProposer.DefectBody := 'keep';
  Run(1);
  s := fAll[0].Modes[0].Stage('agg1');
  Check(s.FellBack);
  Check(not s.ExecutionFailed);
  CheckEqual(s.Attempts, 2);
  Check(PosEx('outside.md', s.Error) > 0);
  // the initial harness is used, which is a valid result
  CheckEqual(fAll[0].Modes[0].Selection.Chosen.DeliverableText, 'Total: 105.25'#10);
  Check(fAll[0].Succeeded);
  Check(PosEx('fell back', RenderReport(fAll, 1)) > 0);
end;

procedure TTestImprover.SessionFailure;
var
  s: TStage;
  executed: integer;
begin
  fProposer.FailOn := 'inv1';
  Run(1);
  Check(fAll[0].Status = tsPartial);
  s := fAll[0].Modes[0].Stage('inv1');
  Check(s.FellBack and s.ExecutionFailed);
  CheckEqual(s.Attempts, 2);
  CheckSame(s.Usd, 2);
  Check(PosEx('model down', s.Error) > 0);
  fProposer.FailOn := '';
  executed := fBench.Executed;
  Run(1);
  Check(fAll[0].Status = tsOk, 'repaired');
  Check(fBench.Executed - executed < executed, 'only what was missing');
end;

procedure TTestImprover.SelectionFailure;
var
  i: PtrInt;
const
  FIRST: array[0..1] of RawUtf8 = ('agg1', 'c1');
begin
  fProposer.FailOn := 'select';
  Run(2);
  for i := 0 to 1 do
    with fAll[0].Modes[i].Selection do
    begin
      Check(not Ok);
      Check(Fallback);
      CheckEqual(ChosenLabel, FIRST[i]);
      CheckSame(Usd, 2);
    end;
  Check(fAll[0].Status = tsPartial);
  fImprover.Judge(fAll[0]);
  CheckEqual(fBench.Scored, 0, 'never judged');
  Check(not fAll[0].Modes[0].Graded);
end;

procedure TTestImprover.NothingToLearn;
var
  calls: integer;
begin
  fProposer.NoEntry := true;
  Run(1);
  Check(fAll[1].Status = tsOk);
  Check(not HasExperience(fAll[0].Modes[0].Selection.Experience));
  fProposer.NoEntry := false;
  fProposer.FailOn := 'experience';
  fImprover.Tag := 'x';
  Run(1);
  Check(fAll[0].Status = tsOk, 'not an error');
  CheckSame(fAll[0].Modes[0].Selection.Usd, 2, DOUBLE_SAME, 'two attempts');
  calls := fProposer.Calls;
  Run(1);
  Check(fAll[0].Status = tsResumed);
  CheckEqual(fProposer.Calls, calls);
end;

procedure TTestImprover.BaseFailure;
begin
  fBench.FailExecute := true;
  Run(1);
  Check(fAll[0].Status = tsBaseFailed);
  Check(not fAll[0].Succeeded);
  Check(PosEx('executor down', fAll[0].Errors[0]) > 0);
  CheckEqual(fProposer.Calls, 0);
  fBench.FailExecute := false;
  Run(1);
  Check(fAll[0].Status = tsOk);
end;

procedure TTestImprover.Budget;
begin
  fImprover.MaxTaskUsd := 3;
  Run(1);
  Check(fAll[0].Status = tsPartial);
  Check(fAll[0].Usd < 6);
  Check(PosEx('budget', RawUtf8ArrayToCsv(fAll[0].Errors)) > 0);
  fImprover.MaxTaskUsd := 0;
  Run(1);
  Check(fAll[0].Status = tsOk, 'continue with more budget');
end;

procedure TTestImprover.Judge;
var
  s: TModeSummary;
begin
  Run(1);
  fBench.FailScore := true;
  fImprover.Judge(fAll[0]);
  Check(not fAll[0].Modes[0].Graded);
  s := Summarize(fAll, hmParallel);
  CheckEqual(s.Selected, 2);
  CheckEqual(s.Graded, 0, 'a judge failure is not a zero');
  fBench.FailScore := false;
  fImprover.Judge(fAll[0]);
  Check(fAll[0].Modes[0].Graded);
  s := Summarize(fAll, hmParallel);
  CheckEqual(s.Graded, 1);
  CheckSame(s.Score, 1);
  CheckSame(fAll[0].JudgeUsd, 1);
  Check(PosEx('score 100%', RenderReport(fAll, 1)) > 0);
  fBench.Scored := 0;
  fBench.FailScore := true;
  Run(1);
  fImprover.Judge(fAll[0]);
  Check(fAll[0].Modes[0].Graded, 'same selection keeps its grade');
  CheckEqual(fBench.Scored, 0);
end;

procedure TTestImprover.SecretsAndVerdicts;
var
  tree: TFileTree;
begin
  tree := TFileTree.Create;
  try
    CheckEqual(AddSources(fBenchRef, 'ledger-1', tree), 1);
    Check(not tree.Exists('source/reference_answer.txt'));
    CheckNoSecret(tree, fBenchRef.SecretFiles);
    tree.Write('a/b/reference_answer.txt', '');
    try
      CheckNoSecret(tree, fBenchRef.SecretFiles);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EEvidence);
    end;
    CheckEqual(FindVerdict(tree), '');
    tree.Write('x.md', 'the "pass_rate" was');
    Check(PosEx('x.md', FindVerdict(tree)) > 0);
    fProposer.DefectPath := 'guardrails.md';
    fProposer.DefectBody := 'aim at "pass_rate"';
    Run(1);
    CheckEqual(fAll[0].Modes[0].Stage('inv1').Attempts, 2, 'rejected');
  finally
    tree.Free;
  end;
end;

procedure TTestImprover.NamesAndChoices;

  procedure Refused(const aTag: RawUtf8);
  begin
    try
      RunNamespace(fBenchRef, hmParallel, 1, -1, aTag);
      Check(false, aTag);
    except
      on E: Exception do
        Check(E.ClassType = EHarness);
    end;
  end;

var
  c: RawUtf8;
begin
  CheckEqual(AnonymousID(0), 'A');
  CheckEqual(AnonymousID(25), 'Z');
  CheckEqual(AnonymousID(26), 'AA');
  CheckEqual(AnonymousID(52), 'BA');
  CheckEqual(RunNamespace(fBenchRef, hmSequential, 3, 7, 'x'), 'demo-oc-seq3-s7-x');
  CheckEqual(RunNamespace(fBenchRef, hmParallel, 1, -1, 'sx1'), 'demo-oc-agg1-sx1');
  Refused('s12');
  Refused('s1-a');
  Refused('-a');
  Refused('a/b');
  Check(ParseChoice('x ```choice'#10' B2 '#10'``` y', c));
  CheckEqual(c, 'B2');
  Check(ParseChoice('```choice a b``` ```choice'#10'C```', c));
  CheckEqual(c, 'C');
  Check(not ParseChoice('```choice'#10'A', c));
  Check(not ParseChoice('A', c));
end;

end.
