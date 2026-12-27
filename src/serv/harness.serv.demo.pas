/// deterministic improvement of a small harness, without any model
// - part of the harness2-pascal project
unit harness.serv.demo;

{
  *****************************************************************************

    Same tasks and answers as the demo of the Harness2 reference: a script
    forgets the negative amounts of a ledger, and the improvement fixes it.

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
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.dom.prompts,
  harness.dom.bench;

type
  /// two ledgers to be summed up
  // - the script of the harness is emulated, so python is not needed
  TDemoWorkbench = class(TInterfacedObject, IWorkbench)
  protected
    fExecuted: integer;
  public
    // IWorkbench methods
    function Name: RawUtf8;
    function Identity: RawUtf8; virtual;
    function Surface: TSurface;
    function Tasks: TRawUtf8DynArray;
    function DomainOf(const aTask: RawUtf8): RawUtf8;
    function TaskPrompt(const aTask: RawUtf8): RawUtf8;
    procedure TaskFiles(const aTask: RawUtf8; aFiles: TFileTree); virtual;
    function Prompts(const aTask: RawUtf8): TWorkPrompts;
    function SecretFiles: TRawUtf8DynArray;
    procedure BaseHarness(aHarness: TFileTree);
    function ValidateHarness(aHarness: TFileTree): RawUtf8;
    function AllowSubAgents: boolean;
    function ReservedScripts: TRawUtf8DynArray;
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken); virtual;
    function ScoreIdentity(const aTask: RawUtf8): RawUtf8;
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade); virtual;
    /// number of actual executions
    property Executed: integer
      read fExecuted;
  end;

  /// scripted answers
  TDemoProposer = class(TInterfacedObject, IProposer)
  protected
    fCalls: integer;
  public
    // IProposer methods
    function Identity: RawUtf8;
    procedure Call(const aLabel, aMission: RawUtf8; aWorkspace: TFileTree;
      const aCancel: ICancelToken; var aReply: TProposerReply); virtual;
    /// number of actual sessions
    property Calls: integer
      read fCalls;
  end;

const
  DEMO_SCRIPT = 'scripts/summarize.py';
  DEMO_DEFECT = ' if amount > 0';


implementation

const
  BASE_SCRIPT =
    'import csv'#10 +
    'import sys'#10 +
    'from decimal import Decimal'#10 +
    #10 +
    'with open(sys.argv[1]) as source:'#10 +
    '    amounts = [Decimal(row[''amount'']) for row in csv.DictReader(source)]'#10 +
    'total = sum((amount for amount in amounts if amount > 0), Decimal(0))'#10 +
    'print(f''Total: {total:.2f}'')'#10;

/// sum the amounts of a ledger, as 'Total: 0.00'
function SumLedger(const aCsv: RawUtf8; aOnlyPositive: boolean): RawUtf8;
var
  p: PUtf8Char;
  total, amount: currency;
begin
  total := 0;
  p := pointer(aCsv);
  GetNextLine(p, p); // ignore header
  while p <> nil do
  begin
    amount := StrToCurrency(pointer(GetNextLine(p, p)));
    if (amount > 0) or
       not aOnlyPositive then
      total := total + amount;
  end;
  result := 'Total: ' + Curr64ToString(PInt64(@total)^);
end;


{ TDemoWorkbench }

function TDemoWorkbench.Name: RawUtf8;
begin
  result := 'demo';
end;

function TDemoWorkbench.Identity: RawUtf8;
begin
  result := 'local';
end;

function TDemoWorkbench.Surface: TSurface;
begin
  result := HarnessSurface(skOpencode);
end;

function TDemoWorkbench.Tasks: TRawUtf8DynArray;
begin
  result := TRawUtf8DynArrayFrom(['ledger-1', 'ledger-2']);
end;

function TDemoWorkbench.DomainOf(const aTask: RawUtf8): RawUtf8;
begin
  result := 'accounting';
end;

function TDemoWorkbench.TaskPrompt(const aTask: RawUtf8): RawUtf8;
begin
  result := 'Sum every signed amount in ledger.csv. ' +
    'Return Total: with two decimal places.';
end;

procedure TDemoWorkbench.TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
begin
  if aTask = 'ledger-1' then
    aFiles.Write('ledger.csv', 'amount'#10'100.25'#10'-20.10'#10'5.00'#10)
  else
    aFiles.Write('ledger.csv', 'amount'#10'35.50'#10'-10.25'#10'-5.00'#10);
end;

function TDemoWorkbench.Prompts(const aTask: RawUtf8): TWorkPrompts;
begin
  result := WorkPrompts('reconcile signed amounts in a transaction ledger');
end;

function TDemoWorkbench.SecretFiles: TRawUtf8DynArray;
begin
  result := TRawUtf8DynArrayFrom(['reference_answer.txt']);
end;

procedure TDemoWorkbench.BaseHarness(aHarness: TFileTree);
begin
  aHarness.Write('systemprompt.md',
    'Reconcile the ledger using python scripts/summarize.py.'#10);
  aHarness.Write('guardrails.md', '');
  aHarness.Write('LongTermMEMORY.md', '');
  aHarness.Write('tool_descriptions/tool_guidance.md', '');
  aHarness.Write(DEMO_SCRIPT, BASE_SCRIPT);
end;

function TDemoWorkbench.ValidateHarness(aHarness: TFileTree): RawUtf8;
begin
  result := '';
  if not aHarness.Exists(DEMO_SCRIPT) then
    result := 'The local executor requires scripts/summarize.py';
end;

function TDemoWorkbench.AllowSubAgents: boolean;
begin
  result := false;
end;

function TDemoWorkbench.ReservedScripts: TRawUtf8DynArray;
begin
  result := TRawUtf8DynArrayFrom(['read_doc.py', 'pack.py', 'unpack.py']);
end;

procedure TDemoWorkbench.Execute(const aTask: RawUtf8; aHarness: TFileTree;
  aRollout: TRollout; const aCancel: ICancelToken);
var
  files: TFileTree;
  csv, script: RawByteString;
  total: RawUtf8;
begin
  InterlockedIncrement(fExecuted);
  files := TFileTree.Create;
  try
    TaskFiles(aTask, files);
    files.Read('ledger.csv', csv);
  finally
    files.Free;
  end;
  if not aHarness.Read(DEMO_SCRIPT, script) then
    EHarness.RaiseU('no script to execute');
  total := SumLedger(csv, PosEx(DEMO_DEFECT, script) > 0) + #10;
  aRollout.Files.Write('answer.txt', total);
  aRollout.Trajectory := '[ACTION] Run scripts/summarize.py on ledger.csv'#10 +
    '[OBSERVATION]'#10 + total;
  aRollout.Delivered := true;
end;

function TDemoWorkbench.ScoreIdentity(const aTask: RawUtf8): RawUtf8;
begin
  result := 'sum';
end;

procedure TDemoWorkbench.Score(const aTask: RawUtf8; aRollout: TRollout;
  const aCancel: ICancelToken; var aGrade: TGrade);
begin
  aGrade.Criteria := 1;
  if ((aTask = 'ledger-1') and
      (aRollout.DeliverableText = 'Total: 85.15'#10)) or
     ((aTask = 'ledger-2') and
      (aRollout.DeliverableText = 'Total: 20.25'#10)) then
    aGrade.Passed := 1;
end;


{ TDemoProposer }

function TDemoProposer.Identity: RawUtf8;
begin
  result := 'scripted';
end;

procedure TDemoProposer.Call(const aLabel, aMission: RawUtf8;
  aWorkspace: TFileTree; const aCancel: ICancelToken;
  var aReply: TProposerReply);
var
  action, expected: RawUtf8;
  csv, script, base: RawByteString;
  names: TRawUtf8DynArray;
  i: PtrInt;
begin
  InterlockedIncrement(fCalls);
  action := SplitRight(aLabel, '/');
  if StartWithExact(action, 'select.') then
  begin
    aWorkspace.Read('context/source/ledger.csv', csv);
    expected := SumLedger(csv, false);
    names := aWorkspace.Paths('context/candidates');
    for i := 0 to high(names) do
      if aWorkspace.Read(names[i], script) and
         (PosEx(expected, script) > 0) then
      begin
        aReply.Text := FormatUtf8('<why>The signed total matches the source ' +
          'ledger.</why>'#10'```choice'#10'%'#10'```',
          [Split(SplitRight(names[i], '/'), '.')]);
        exit;
      end;
    EHarness.RaiseU('no candidate matches the ledger');
  end;
  aWorkspace.Read('context/harness/' + DEMO_SCRIPT, script);
  if StartWithExact(action, 'experience.') then
  begin
    aWorkspace.Read('context/base_harness/' + DEMO_SCRIPT, base);
    aReply.Text := 'NO_ENTRY';
    if script <> base then
      aReply.Text :=
        '<edits>'#10'component: scripts/summarize.py'#10'candidates: inv1'#10 +
        'change: dropped the positive-only filter from the amount sum'#10 +
        'observed: the probe total included the credits the base run omitted'#10 +
        'verdict: helped'#10'</edits>'#10#10 +
        '<experience>'#10'cue: When a ledger includes credits and debits'#10 +
        'lesson: Include both signs when summing in scripts/summarize.py.'#10 +
        'evidence: The scripts/summarize.py row -- removing the positive-only ' +
        'filter changed the probe total to include the credits omitted by the ' +
        'base trajectory.'#10 +
        'confidence: high for this observed arithmetic contrast'#10'</experience>';
    exit;
  end;
  aWorkspace.Write('context/harness/' + DEMO_SCRIPT,
    StringReplaceAll(script, DEMO_DEFECT, ''));
  aReply.Text := '<notes>Keep signed amounts: the base total omitted credits ' +
    'in the source ledger.</notes>';
end;

end.
