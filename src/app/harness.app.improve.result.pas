/// what the improvement of a harness gives
// - part of the harness2-pascal project
unit harness.app.improve.result;

{
  *****************************************************************************

    - TStage: one improvement of the harness, and why it was modified
    - TSelection: the output chosen between the final candidates, which are
      shuffled and seen by the selector under anonymous identifiers
    - TModeResult: all of it for one improvement mode
    - TTaskResult: the result of both modes for one task

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.crypt.core,
  harness.dom.tree,
  harness.dom.text,
  harness.dom.bench,
  harness.app.evidence;

type
  /// one improvement stage: a session, and its retry if it was not valid
  TStage = class
  protected
    fHarness, fMaterialized: TFileTree;
  public
    RunLabel: RawUtf8;
    /// the proposal left the harness as it was
    KeptBase: boolean;
    /// no valid proposal, so the current harness is used
    FellBack: boolean;
    /// the model session itself failed
    ExecutionFailed: boolean;
    Error: RawUtf8;
    /// why the harness was modified, according to the model
    Notes: RawUtf8;
    Usd: double;
    Attempts: integer;
    destructor Destroy; override;
    /// text given to the next stages
    function Decision: TDecision;
    /// the resulting harness - owned by this instance
    property Harness: TFileTree
      read fHarness write fHarness;
    /// the resulting harness, as executed - owned by this instance
    property Materialized: TFileTree
      read fMaterialized write fMaterialized;
  end;
  TStageObjArray = array of TStage;

  /// the output chosen between the final candidates
  TSelection = record
    Ok: boolean;
    /// the selector failed: Chosen is only the first candidate
    Fallback: boolean;
    /// there was a single candidate, so no session was needed
    Trivial: boolean;
    /// anonymous identifier, as seen by the selector
    ChosenID: RawUtf8;
    ChosenLabel: RawUtf8;
    /// owned by the TTaskResult
    Chosen: TRollout;
    Why: RawUtf8;
    /// labels in the order of their anonymous identifiers
    Labels: TRawUtf8DynArray;
    /// candidates without any usable output
    Dropped: TRawUtf8DynArray;
    Error: RawUtf8;
    /// cost of the selection and the reflection
    Usd: double;
    Experience: TExperience;
  end;

  /// result of one improvement mode for one task
  TModeResult = class
  public
    Mode: THarnessMode;
    Stages: TStageObjArray;
    /// all executions, the shared initial ones included
    Rollouts: TRolloutObjArray;
    Ledger: TLedger;
    /// how similar the final harnesses are, in parallel mode
    Similarity: variant;
    Selection: TSelection;
    Errors: TRawUtf8DynArray;
    /// optional evaluation, after TImprover.Judge
    Graded: boolean;
    Grade: TGrade;
    constructor Create(aMode: THarnessMode);
    destructor Destroy; override;
    function Stage(const aLabel: RawUtf8): TStage;
    function Rollout(const aLabel: RawUtf8): TRollout;
    /// true if everything was executed, and an output was selected
    function Ok: boolean;
    function ToVariant: variant;
  end;
  TModeResultObjArray = array of TModeResult;

  /// how an improvement ended
  // - tsResumed is a success where nothing had to be executed
  TTaskStatus = (
    tsOk,
    tsResumed,
    tsPartial,
    tsBaseFailed,
    tsException);

  /// result of the improvement of one task
  TTaskResult = class
  protected
    fOwned: TRolloutObjArray;
    fLock: TLightLock;
  public
    Task, Domain: RawUtf8;
    Status: TTaskStatus;
    Errors: TRawUtf8DynArray;
    Modes: TModeResultObjArray;
    /// total cost, previous executions and failures included
    Usd: double;
    /// cost of TImprover.Judge
    JudgeUsd: double;
    /// false if some costs are unknown
    Priced: boolean;
    destructor Destroy; override;
    /// free this execution with the result, whichever mode uses it
    // - is thread-safe
    procedure Own(aRollout: TRollout);
    function Succeeded: boolean;
    function ToVariant: variant;
  end;
  TTaskResultObjArray = array of TTaskResult;

function ToText(aStatus: TTaskStatus): RawUtf8; overload;

/// 'A'..'Z', 'AA'..'AZ', 'BA'...
function AnonymousID(aIndex: PtrInt): RawUtf8;

/// deterministic order of some candidates, independent of their origin
procedure ShuffleCandidates(var aLabels: TRawUtf8DynArray;
  const aTask: RawUtf8; aMode: THarnessMode; aK: integer);

/// retrieve the identifier of a ```choice block
function ParseChoice(const aText: RawUtf8; out aChoice: RawUtf8): boolean;


implementation

function ToText(aStatus: TTaskStatus): RawUtf8;
const
  TXT: array[TTaskStatus] of RawUtf8 = (
    'ok', 'resumed', 'partial', 'base-failed', 'exception');
begin
  result := TXT[aStatus];
end;

function AnonymousID(aIndex: PtrInt): RawUtf8;
begin
  result := '';
  inc(aIndex);
  while aIndex > 0 do
  begin
    result := AnsiChar(ord('A') + (aIndex - 1) mod 26) + result;
    aIndex := (aIndex - 1) div 26;
  end;
end;

procedure ShuffleCandidates(var aLabels: TRawUtf8DynArray;
  const aTask: RawUtf8; aMode: THarnessMode; aK: integer);
var
  dig: TByteDynArray;
  hash: RawUtf8;
  seed: QWord;
  i: PtrInt;
begin
  hash := Sha1(FormatUtf8('%|%|%', [aTask, aK, ToText(aMode)]));
  SetLength(dig, 6);
  mormot.core.text.HexToBin(pointer(hash), pointer(dig), 6);
  seed := 0;
  for i := 0 to 5 do
    seed := (seed shl 8) or dig[i];
  QuickSortRawUtf8(aLabels, length(aLabels));
  SeededShuffle(aLabels, seed);
end;

function ParseChoice(const aText: RawUtf8; out aChoice: RawUtf8): boolean;
const
  MARK = '```choice';
var
  i, j, e: PtrInt;
begin
  result := true;
  i := 1;
  repeat
    i := PosEx(MARK, aText, i);
    if i = 0 then
      break;
    inc(i, length(MARK));
    j := i;
    while (j <= length(aText)) and
          (aText[j] <= ' ') do
      inc(j);
    e := j;
    while (e <= length(aText)) and
          (aText[e] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) do
      inc(e);
    aChoice := copy(aText, j, e - j);
    while (e <= length(aText)) and
          (aText[e] <= ' ') do
      inc(e);
    if (aChoice <> '') and
       (copy(aText, e, 3) = '```') then
      exit;
  until false;
  aChoice := '';
  result := false;
end;


{ TStage }

destructor TStage.Destroy;
begin
  fHarness.Free;
  fMaterialized.Free;
  inherited Destroy;
end;

function TStage.Decision: TDecision;
begin
  result.RunLabel := RunLabel;
  result.Notes := Notes;
  if result.Notes = '' then
    result.Notes := Error;
end;


{ TModeResult }

constructor TModeResult.Create(aMode: THarnessMode);
begin
  inherited Create;
  Mode := aMode;
end;

destructor TModeResult.Destroy;
begin
  ObjArrayClear(Stages);
  Ledger.Free;
  inherited Destroy;
end;

function TModeResult.Stage(const aLabel: RawUtf8): TStage;
var
  i: PtrInt;
begin
  for i := 0 to high(Stages) do
  begin
    result := Stages[i];
    if result.RunLabel = aLabel then
      exit;
  end;
  result := nil;
end;

function TModeResult.Rollout(const aLabel: RawUtf8): TRollout;
var
  i: PtrInt;
begin
  for i := 0 to high(Rollouts) do
  begin
    result := Rollouts[i];
    if result.RunLabel = aLabel then
      exit;
  end;
  result := nil;
end;

function TModeResult.Ok: boolean;
var
  i: PtrInt;
begin
  result := false;
  if (Errors <> nil) or
     not Selection.Ok then
    exit;
  for i := 0 to high(Stages) do
    if Stages[i].ExecutionFailed then
      exit;
  result := true;
end;

function TModeResult.ToVariant: variant;
var
  s, ids: variant;
  i: PtrInt;
  arr: TDocVariantData;
begin
  arr.InitFast(length(Stages), dvArray);
  for i := 0 to high(Stages) do
    with Stages[i] do
      arr.AddItem(_ObjFast([
        'label', RunLabel,
        'kept_base', KeptBase,
        'fell_back', FellBack,
        'execution_failed', ExecutionFailed,
        'attempts', Attempts,
        'usd', Usd,
        'notes', Notes,
        'error', Error]));
  ids := _ObjFast([]);
  for i := 0 to high(Selection.Labels) do
    _Safe(ids)^.AddValue(AnonymousID(i), RawUtf8ToVariant(Selection.Labels[i]));
  with Selection do
    s := _ObjFast([
      'ok', Ok,
      'chosen', ChosenLabel,
      'why', Why,
      'candidates', ids,
      'dropped', TextsToVariant(Dropped),
      'fallback', Fallback,
      'trivial', Trivial,
      'usd', Usd,
      'error', Error]);
  if Selection.Chosen <> nil then
    _Safe(s)^.AddValue('run', RawUtf8ToVariant(Selection.Chosen.RunID));
  if HasExperience(Selection.Experience) then
    with Selection.Experience do
      _Safe(s)^.AddValue('experience', _ObjFast([
        'cue', Cue,
        'lesson', Lesson,
        'evidence', Evidence,
        'confidence', Confidence,
        'edits', Edits]));
  result := _ObjFast([
    'mode', ToText(Mode),
    'ok', Ok,
    'stages', variant(arr),
    'selection', s,
    'errors', TextsToVariant(Errors)]);
  if Ledger <> nil then
    _Safe(result)^.AddValue('ledger', Ledger.ToVariant);
  if not VarIsEmptyOrNull(Similarity) then
    _Safe(result)^.AddValue('similarity', Similarity);
  if Graded then
    _Safe(result)^.AddValue('grade', _ObjFast([
      'passed', Grade.Passed,
      'criteria', Grade.Criteria]));
end;


{ TTaskResult }

destructor TTaskResult.Destroy;
begin
  ObjArrayClear(Modes);
  ObjArrayClear(fOwned);
  inherited Destroy;
end;

procedure TTaskResult.Own(aRollout: TRollout);
begin
  fLock.Lock;
  try
    ObjArrayAdd(fOwned, aRollout);
  finally
    fLock.UnLock;
  end;
end;

function TTaskResult.Succeeded: boolean;
begin
  result := Status in [tsOk, tsResumed];
end;

function TTaskResult.ToVariant: variant;
var
  arr: TDocVariantData;
  i: PtrInt;
begin
  arr.InitFast(length(Modes), dvArray);
  for i := 0 to high(Modes) do
    arr.AddItem(Modes[i].ToVariant);
  result := _ObjFast([
    'task', Task,
    'domain', Domain,
    'status', ToText(Status),
    'usd', Usd,
    'judge_usd', JudgeUsd,
    'priced', Priced,
    'modes', variant(arr),
    'errors', TextsToVariant(Errors)]);
end;

end.
