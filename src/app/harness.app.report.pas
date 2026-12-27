/// readable summary of some improvements
// - part of the harness2-pascal project
unit harness.app.report;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  harness.dom.flow,
  harness.dom.bench,
  harness.app.improve;

type
  /// figures of all tasks for one improvement mode
  TModeSummary = record
    Mode: THarnessMode;
    /// tasks of this mode, with a successful selection, and graded
    Tasks, Selected, Graded: integer;
    /// stages which had to use the inherited harness
    FellBack: integer;
    /// average of the graded tasks, between 0 and 1
    Score: double;
    /// part of the graded tasks which pass all their criteria
    AllPass: double;
  end;

/// compute the figures of one mode
// - tasks which are not graded are counted, but never as a zero score
function Summarize(const aResults: TTaskResultObjArray;
  aMode: THarnessMode): TModeSummary;

/// report as plain text
function RenderReport(const aResults: TTaskResultObjArray;
  aK: integer): RawUtf8;


implementation

function Summarize(const aResults: TTaskResultObjArray;
  aMode: THarnessMode): TModeSummary;
var
  i, j, s, n: PtrInt;
  scores: TCandidateScoreDynArray;
begin
  FillCharFast(result, SizeOf(result), 0);
  result.Mode := aMode;
  scores := nil;
  n := 0;
  for i := 0 to high(aResults) do
    for j := 0 to high(aResults[i].Modes) do
      with aResults[i].Modes[j] do
      begin
        if Mode <> aMode then
          continue;
        inc(result.Tasks);
        inc(result.Selected, ord(Selection.Ok));
        for s := 0 to high(Stages) do
          inc(result.FellBack, ord(Stages[s].FellBack));
        SetLength(scores, n + 1);
        scores[n].Graded := Graded;
        if Graded then
        begin
          inc(result.Graded);
          scores[n].Score := Grade.Passed / Grade.Criteria;
          if Grade.Passed = Grade.Criteria then
            result.AllPass := result.AllPass + 1;
        end;
        inc(n);
      end;
  AverageScore(scores, result.Score);
  if result.Graded > 0 then
    result.AllPass := result.AllPass / result.Graded;
end;

function Percent(aValue: double): RawUtf8;
begin
  result := Join([DoubleToStr(round(aValue * 1000) / 10), '%']);
end;

function RenderReport(const aResults: TTaskResultObjArray;
  aK: integer): RawUtf8;
const
  NAMES: array[THarnessMode] of RawUtf8 = ('parallel', 'sequential');
var
  m: THarnessMode;
  s: TModeSummary;
  i, j: PtrInt;
  usd: double;
  priced: boolean;
  both: integer;
begin
  result := '';
  usd := 0;
  priced := true;
  for i := 0 to high(aResults) do
    with aResults[i] do
    begin
      Append(result, ['  ', Domain, ' / ', Task, ': ', ToText(Status), #10]);
      for j := 0 to high(Modes) do
        if Modes[j].Selection.Ok then
          Append(result, ['    ', NAMES[Modes[j].Mode], ': ',
            Modes[j].Selection.ChosenLabel, ' selected'#10]);
      for j := 0 to high(Errors) do
        Append(result, ['    ', Errors[j], #10]);
      usd := usd + aResults[i].Usd;
      priced := priced and
                aResults[i].Priced;
    end;
  Append(result, #10);
  both := 0;
  for m := low(m) to high(m) do
  begin
    s := Summarize(aResults, m);
    if s.Tasks = 0 then
      continue;
    Append(result, ['  ', NAMES[m], ' k=', aK, ': ', s.Selected, '/', s.Tasks,
      ' selected']);
    if s.Graded > 0 then
    begin
      inc(both);
      Append(result, [', score ', Percent(s.Score), ', all criteria ',
        Percent(s.AllPass), ' over ', s.Graded, ' graded']);
    end
    else
      Append(result, ', not graded');
    if s.FellBack > 0 then
      Append(result, [', ', s.FellBack, ' stages fell back to their inherited harness']);
    Append(result, #10);
  end;
  if (aK = 1) and
     (both = 2) then
    Append(result, '  With k=1 both modes are the same procedure: any ' +
      'difference is noise.'#10);
  Append(result, ['  cost: ', DoubleToStr(round(usd * 10000) / 10000), ' USD']);
  if not priced then
    Append(result, ', some prices being unknown');
  Append(result, #10);
end;

end.
