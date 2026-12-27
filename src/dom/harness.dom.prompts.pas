/// all the texts sent to the models by the improvement loop
// - part of the harness2-pascal project
unit harness.dom.prompts;

{
  *****************************************************************************

    The texts are the ones of the Harness2 reference, without the variants
    dedicated to its own benchmarks. They never tell a model how its work
    is graded.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  harness.dom.text,
  harness.dom.surface;

type
  /// which side of the work an improvement stage is about
  // - hdInvariant: how the agent works
  // - hdDomain: what a professional of this domain knows
  THarnessDim = (
    hdInvariant,
    hdDomain);

  /// how strictly the shape of a deliverable is checked by the selection
  TSelectionConformance = (
    scFull,
    scValueOnly);

  /// what is specific to a kind of work in the prompts
  TWorkPrompts = record
    /// description of the work, e.g. 'reconcile a transaction ledger'
    Work: RawUtf8;
    /// 'domain' by default
    DomainWord: RawUtf8;
    /// 'deliverable' by default
    DeliverableWord: RawUtf8;
    // optional texts
    InvariantLevers, DomainLevers, Yardstick, DomainGuidance,
      SelectionChecks, SelectionLead: RawUtf8;
    Conformance: TSelectionConformance;
  end;

/// minimal work description
function WorkPrompts(const aWork: RawUtf8): TWorkPrompts;

/// raise EHarness if a text tells how the work is measured
procedure CheckWorkPrompts(const aWork: TWorkPrompts);

/// job of the aIndex-th proposal out of aCount - aRound=0 if not sequential
function PromptPropose(const aWork: TWorkPrompts; aDim: THarnessDim;
  aSurface: TSurface; aCount, aIndex, aRound: integer): RawUtf8;

/// job of the composition of a final harness from all proposals
function PromptAggregate(const aWork: TWorkPrompts; aSurface: TSurface;
  aCount: integer): RawUtf8;

/// job of the composition of the checkpoint of a round
function PromptComposeRound(const aWork: TWorkPrompts; aSurface: TSurface;
  aRound, aCount: integer): RawUtf8;

/// job of the blind selection between several outputs
function PromptSelect(const aWork: TWorkPrompts; aCandidates: integer;
  const aAssets: RawUtf8 = ''): RawUtf8;

/// job of the reflection about a finished improvement
function PromptExperience(const aWork: TWorkPrompts): RawUtf8;

/// complete a job with the location of its evidence
function PromptMission(const aJob, aLayout: RawUtf8): RawUtf8;


implementation

type
  TPromptBlock = record
    Name, Text: RawUtf8;
  end;

{$I harness.dom.prompts.inc}

function Block(const aName: RawUtf8): RawUtf8;
var
  i: PtrInt;
begin
  for i := 0 to high(PROMPT_BLOCK) do
    if PROMPT_BLOCK[i].Name = aName then
    begin
      result := PROMPT_BLOCK[i].Text;
      exit;
    end;
  EHarness.RaiseUtf8('Unknown prompt text [%]', [aName]);
end;

/// replace @@name@@ by a supplied value, or by another text
// - supplied values are never expanded
function Render(const aText: RawUtf8; const aValues: array of RawUtf8): RawUtf8;
var
  i, j, v, start: PtrInt;
  name: RawUtf8;
  found: boolean;
  code: word;
begin
  result := '';
  start := 1;
  repeat
    i := PosEx('@@', aText, start);
    if i = 0 then
      break;
    Append(result, copy(aText, start, i - start));
    j := PosEx('@@', aText, i + 2);
    name := copy(aText, i + 2, j - i - 2);
    start := j + 2;
    found := false;
    for v := 0 to length(aValues) div 2 - 1 do
      if aValues[v * 2] = name then
      begin
        Append(result, aValues[v * 2 + 1]);
        found := true;
        break;
      end;
    if found then
      continue;
    if (length(name) = 5) and
       (name[1] = 'u') and
       HexDisplayToBin(@name[2], @code, SizeOf(code)) then
      Append(result, UnicodeCharToUtf8(code))
    else
      Append(result, Render(Block(name), aValues));
  until false;
  Append(result, copy(aText, start, maxInt));
end;

/// remove the blank lines left by the void optional texts
function Tidy(const aText: RawUtf8): RawUtf8;
var
  i, lf, n: PtrInt;
begin
  SetLength(result, length(aText));
  n := 0;
  lf := 0;
  for i := 1 to length(aText) do
  begin
    if aText[i] = #10 then
      inc(lf)
    else
      lf := 0;
    if lf > 2 then
      continue;
    inc(n);
    result[n] := aText[i];
  end;
  SetLength(result, n);
  result := TrimU(result) + #10;
end;

function Section(const aTitle, aBody: RawUtf8): RawUtf8;
begin
  result := TrimU(aBody);
  if result <> '' then
    result := Join(['# ', aTitle, #10#10, result]);
end;

function Expand(const aName: RawUtf8; const aWork: TWorkPrompts;
  const aValues: array of RawUtf8): RawUtf8;
var
  values: TRawUtf8DynArray;
  i: PtrInt;
begin
  values := TRawUtf8DynArrayFrom([
    'work', Section('THE WORK', aWork.Work),
    'lens', Section('DOMAIN AND TASK LENS', aWork.DomainGuidance),
    'checks', Section('WHAT CORRECTNESS MEANS FOR THIS WORK', aWork.SelectionChecks),
    'yardstick', Section('WHAT GOOD PROCESS LOOKS LIKE HERE', aWork.Yardstick),
    'domain', aWork.DomainWord,
    'DOMAIN', UpperCaseUnicode(aWork.DomainWord),
    'deliverable', aWork.DeliverableWord]);
  for i := 0 to high(aValues) do
    AddRawUtf8(values, aValues[i]);
  result := Tidy(Render(Block(aName), values));
end;

function WorkPrompts(const aWork: RawUtf8): TWorkPrompts;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Work := aWork;
  result.DomainWord := 'domain';
  result.DeliverableWord := 'deliverable';
end;

procedure CheckWorkPrompts(const aWork: TWorkPrompts);
const
  FORBIDDEN: array[0..4] of RawUtf8 = (
    'benchmark', 'evaluation', 'grader', 'rubric', 'score');
var
  texts: RawUtf8;
  i: PtrInt;
begin
  texts := LowerCaseUnicode(Join([aWork.Work, #10, aWork.InvariantLevers, #10,
    aWork.DomainLevers, #10, aWork.Yardstick, #10, aWork.DomainGuidance, #10,
    aWork.SelectionChecks]));
  for i := 0 to high(FORBIDDEN) do
    if PosEx(FORBIDDEN[i], texts) > 0 then
      EHarness.RaiseUtf8('The prompts should describe the work, not its ' +
        'measurement: found [%]', [FORBIDDEN[i]]);
end;

function PromptPropose(const aWork: TWorkPrompts; aDim: THarnessDim;
  aSurface: TSurface; aCount, aIndex, aRound: integer): RawUtf8;
const
  DIM: array[THarnessDim] of RawUtf8 = ('INV', 'DOM');
var
  where, levers: RawUtf8;
begin
  where := '';
  if aCount > 1 then
    where := Block('where.candidate');
  if aRound > 0 then
    where := Join([where, #10#10, Block('where.round')]);
  where := Render(where, ['index', UInt32ToUtf8(aIndex),
    'k', UInt32ToUtf8(aCount), 't', UInt32ToUtf8(aRound)]);
  if aDim = hdInvariant then
    levers := aWork.InvariantLevers
  else
    levers := aWork.DomainLevers;
  result := Expand('propose', aWork, [
    'block', Render(Block(DIM[aDim]), [
      'deliverable', aWork.DeliverableWord,
      'domain', aWork.DomainWord,
      'levers', TrimU(levers),
      'lever', Render(Block('lever.' + aSurface.Name),
        ['deliverable', aWork.DeliverableWord]),
      'trigger', Block('trigger.' + aSurface.Name)]),
    'where', TrimU(where),
    'surface', Block('surface.' + aSurface.Name)]);
end;

function PromptAggregate(const aWork: TWorkPrompts; aSurface: TSurface;
  aCount: integer): RawUtf8;
var
  k, s, are, one: RawUtf8;
begin
  k := UInt32ToUtf8(aCount);
  are := ' is';
  if aCount > 1 then
  begin
    s := 's';
    are := 's are';
    one := Render(Block('one_of'), ['k', k]);
  end;
  result := Expand('aggregate', aWork, [
    'k', k,
    'n', UInt32ToUtf8(aCount * 2),
    's', s,
    'are', are,
    'one_of', one,
    'most', UInt32ToUtf8(MaxPtrInt(aCount - 1, 2)),
    'surface', Block('surface.' + aSurface.Name)]);
end;

function PromptComposeRound(const aWork: TWorkPrompts; aSurface: TSurface;
  aRound, aCount: integer): RawUtf8;
var
  t, first, goal: RawUtf8;
begin
  t := UInt32ToUtf8(aRound);
  if aRound = 1 then
    first := Block('round.first');
  if aRound >= aCount then
    goal := Block('round.final')
  else
    goal := Render(Block('round.next'), ['t', t]);
  result := Expand('compose_round', aWork, [
    't', t,
    'k', UInt32ToUtf8(aCount),
    'first', first,
    'goal', goal,
    'surface', Block('surface.' + aSurface.Name)]);
end;

function PromptSelect(const aWork: TWorkPrompts; aCandidates: integer;
  const aAssets: RawUtf8): RawUtf8;
var
  lead, conformance, tail: RawUtf8;
begin
  lead := TrimU(aWork.SelectionLead);
  if lead <> '' then
    lead := Join(['0. ', lead, #10#10]);
  if aWork.Conformance = scFull then
    conformance := Block('conformance')
  else
    tail := Block('value_tail');
  result := Expand('select', aWork, [
    'n', UInt32ToUtf8(aCandidates),
    'pool', Block('pool.finals'),
    'assets', aAssets,
    'lead', lead,
    'conformance', conformance,
    'value_tail', tail]);
end;

function PromptExperience(const aWork: TWorkPrompts): RawUtf8;
begin
  result := Expand('experience', aWork, []);
end;

function PromptMission(const aJob, aLayout: RawUtf8): RawUtf8;
begin
  result := Render(Block('mission'), ['job', TrimU(aJob), 'layout', aLayout]);
end;

end.
