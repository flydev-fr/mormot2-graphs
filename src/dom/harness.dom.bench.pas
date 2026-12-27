/// ports and values of the harness improvement loop
// - part of the harness2-pascal project
unit harness.dom.bench;

{
  *****************************************************************************

    - IWorkbench: the tasks, and how to execute them with a given harness
    - IProposer: a model session editing some files
    - TLedger: check the number of executions of each improvement

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.surface,
  harness.dom.prompts;

type
  /// how the improvement rounds are organized
  // - hmParallel: k independent candidates on each side, then k compositions
  // - hmSequential: k rounds, each one starting from the previous result
  THarnessMode = (
    hmParallel,
    hmSequential);
  THarnessModes = set of THarnessMode;

  /// one execution of a task
  TRollout = class
  protected
    fLabel, fRunID: RawUtf8;
    fFiles: TFileTree;
  public
    /// false if the execution failed: see Error
    Ok: boolean;
    /// true if the task expected files were produced
    Delivered: boolean;
    Error: RawUtf8;
    /// readable story of what the agent did
    Trajectory: RawUtf8;
    Usd: double;
    /// false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession
    Session: TID;
    constructor Create(const aLabel, aRunID: RawUtf8);
    destructor Destroy; override;
    /// everything produced, as a single text
    function DeliverableText: RawUtf8;
    /// e.g. 'base1', 'inv2' or 'agg1'
    property RunLabel: RawUtf8
      read fLabel;
    /// unique name of this execution
    property RunID: RawUtf8
      read fRunID;
    /// what was produced
    property Files: TFileTree
      read fFiles;
  end;
  TRolloutObjArray = array of TRollout;

  /// result of the evaluation of one output
  TGrade = record
    Passed, Criteria: integer;
    Usd: double;
    /// false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession
    Session: TID;
  end;

  /// the work to be improved
  // - methods may be called from several threads
  IWorkbench = interface
    ['{A2F6B0B7-3C39-4F0E-9A3E-3F0B5B4B9B61}']
    /// short name, used in the run names
    function Name: RawUtf8;
    /// identify what executes the tasks, e.g. the model and its settings
    // - tasks are executed again if it changed
    function Identity: RawUtf8;
    function Surface: TSurface;
    /// identifiers of all tasks, in a stable order
    function Tasks: TRawUtf8DynArray;
    /// tasks of the same domain share their experience
    function DomainOf(const aTask: RawUtf8): RawUtf8;
    /// the instructions, as received by the agent
    function TaskPrompt(const aTask: RawUtf8): RawUtf8;
    /// add the source files of a task
    procedure TaskFiles(const aTask: RawUtf8; aFiles: TFileTree);
    /// how this work is described to the models
    function Prompts(const aTask: RawUtf8): TWorkPrompts;
    /// files which should never be read by a model, e.g. 'answers/*'
    function SecretFiles: TRawUtf8DynArray;
    /// add the files of the initial harness
    procedure BaseHarness(aHarness: TFileTree);
    /// specific rules: returns '' if valid, or a message for the model
    function ValidateHarness(aHarness: TFileTree): RawUtf8;
    /// if sub-agents can be part of the harness
    function AllowSubAgents: boolean;
    /// scripts supplied by the execution, so not needed in the harness
    function ReservedScripts: TRawUtf8DynArray;
    /// execute a task: should fill aRollout, or raise an exception
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken);
    /// identify how this task is evaluated - '' if it is not
    // - outputs are evaluated again if it changed
    function ScoreIdentity(const aTask: RawUtf8): RawUtf8;
    /// evaluate an output, once selected
    // - should fill aGrade, or raise an exception with aGrade.Usd set
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade);
  end;

  /// what a model session returned
  TProposerReply = record
    Text: RawUtf8;
    /// should be set even if the session failed
    Usd: double;
    /// false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession
    Session: TID;
  end;

  /// executes the model sessions which improve, select or reflect
  // - methods may be called from several threads
  IProposer = interface
    ['{0C5C0A35-8C4C-4E3B-A8F8-6D0B5D9C1E47}']
    /// identify the model and its settings
    function Identity: RawUtf8;
    /// run one session
    // - aWorkspace contains the evidence in its context/ folder, and could be
    // modified: only context/harness/ is then used
    // - should raise an exception on failure
    procedure Call(const aLabel, aMission: RawUtf8; aWorkspace: TFileTree;
      const aCancel: ICancelToken; var aReply: TProposerReply);
  end;

  /// exception raised if the improvement did not execute what it should
  EBudget = class(ESynException);

  /// one line of the TLedger
  TLedgerEntry = record
    RunLabel: RawUtf8;
    Usd: double;
    Attempts: integer;
  end;
  TLedgerEntryDynArray = array of TLedgerEntry;

  /// all what was executed to improve one task: 4k rollouts and 3k sessions
  TLedger = class
  protected
    fRollouts, fSessions: TLedgerEntryDynArray;
    fName: RawUtf8;
    fK: integer;
  public
    constructor Create(const aName: RawUtf8; aK: integer);
    procedure AddRollout(const aLabel: RawUtf8; aUsd: double);
    procedure AddSession(const aLabel: RawUtf8; aUsd: double; aAttempts: integer);
    /// raise EBudget if there are missing, additional or duplicated entries
    procedure CheckIdentity;
    function ToVariant: variant;
    property Rollouts: TLedgerEntryDynArray
      read fRollouts;
    property Sessions: TLedgerEntryDynArray
      read fSessions;
  end;

/// readable content of a produced file
function FileText(const aContent: RawByteString): RawUtf8;

/// create a JSON array of strings
function TextsToVariant(const aTexts: TRawUtf8DynArray): variant;

/// 'agg' or 'seq'
function ToText(aMode: THarnessMode): RawUtf8; overload;

/// unique prefix of the runs: <bench>-<surface>-<mode><k>[-s<seed>][-<tag>]
// - aSeed < 0 means no seed
function RunNamespace(const aBench: IWorkbench; aMode: THarnessMode;
  aK: integer; aSeed: Int64; const aTag: RawUtf8): RawUtf8;


implementation

function TextsToVariant(const aTexts: TRawUtf8DynArray): variant;
begin
  VarClear(result{%H-});
  TDocVariantData(result).InitArrayFrom(aTexts, JSON_FAST);
end;

function ToText(aMode: THarnessMode): RawUtf8;
const
  TXT: array[THarnessMode] of RawUtf8 = ('agg', 'seq');
begin
  result := TXT[aMode];
end;

procedure CheckTag(const aTag: RawUtf8);
var
  i: PtrInt;
begin
  if aTag = '' then
    exit;
  for i := 1 to length(aTag) do
    if not (aTag[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-']) then
      EHarness.RaiseUtf8('Invalid char in tag [%]', [aTag]);
  if aTag[1] = '-' then
    EHarness.RaiseUtf8('Tag [%] can not start with -', [aTag]);
  // should never be confused with a seed
  if aTag[1] = 's' then
  begin
    i := 2;
    while (i <= length(aTag)) and
          (aTag[i] in ['0'..'9']) do
      inc(i);
    if (i > 2) and
       ((i > length(aTag)) or
        (aTag[i] = '-')) then
      EHarness.RaiseUtf8('Tag [%] looks like a seed', [aTag]);
  end;
end;

function RunNamespace(const aBench: IWorkbench; aMode: THarnessMode;
  aK: integer; aSeed: Int64; const aTag: RawUtf8): RawUtf8;
begin
  CheckTag(aTag);
  FormatUtf8('%-%-%%', [aBench.Name, aBench.Surface.Token, ToText(aMode), aK], result);
  if aSeed >= 0 then
    Append(result, ['-s', aSeed]);
  if aTag <> '' then
    Append(result, '-', aTag);
end;


{ TRollout }

constructor TRollout.Create(const aLabel, aRunID: RawUtf8);
begin
  inherited Create;
  fLabel := aLabel;
  fRunID := aRunID;
  fFiles := TFileTree.Create;
  Priced := true;
end;

destructor TRollout.Destroy;
begin
  fFiles.Free;
  inherited Destroy;
end;

function FileText(const aContent: RawByteString): RawUtf8;
begin
  if IsValidUtf8(aContent) and
     (PosExChar(#0, aContent) = 0) then
    result := aContent
  else
    FormatUtf8('(binary file, % bytes)', [length(aContent)], result);
end;

function TRollout.DeliverableText: RawUtf8;
var
  i: PtrInt;
begin
  result := '';
  if fFiles.Count = 1 then
    result := FileText(fFiles[0]^.Content)
  else
    for i := 0 to fFiles.Count - 1 do
      Append(result, ['## ', fFiles[i]^.Path, #10#10,
        FileText(fFiles[i]^.Content), #10#10]);
end;


{ TLedger }

constructor TLedger.Create(const aName: RawUtf8; aK: integer);
begin
  inherited Create;
  fName := aName;
  fK := aK;
end;

procedure AddEntry(var aEntries: TLedgerEntryDynArray; const aLabel: RawUtf8;
  aUsd: double; aAttempts: integer);
var
  n: PtrInt;
begin
  n := length(aEntries);
  SetLength(aEntries, n + 1);
  aEntries[n].RunLabel := aLabel;
  aEntries[n].Usd := aUsd;
  aEntries[n].Attempts := aAttempts;
end;

procedure TLedger.AddRollout(const aLabel: RawUtf8; aUsd: double);
begin
  AddEntry(fRollouts, aLabel, aUsd, 1);
end;

procedure TLedger.AddSession(const aLabel: RawUtf8; aUsd: double;
  aAttempts: integer);
begin
  AddEntry(fSessions, aLabel, aUsd, aAttempts);
end;

function Labels(const aEntries: TLedgerEntryDynArray): TRawUtf8DynArray;
var
  i: PtrInt;
begin
  result := nil;
  SetLength(result, length(aEntries));
  for i := 0 to high(result) do
    result[i] := aEntries[i].RunLabel;
end;

function Total(const aEntries: TLedgerEntryDynArray): double;
var
  i: PtrInt;
begin
  result := 0;
  for i := 0 to high(aEntries) do
    result := result + aEntries[i].Usd;
end;

function HasDuplicate(const aEntries: TLedgerEntryDynArray): boolean;
var
  l: TRawUtf8DynArray;
begin
  l := Labels(aEntries);
  DeduplicateRawUtf8(l);
  result := length(l) <> length(aEntries);
end;

procedure TLedger.CheckIdentity;
begin
  if HasDuplicate(fRollouts) or
     HasDuplicate(fSessions) or
     (length(fRollouts) <> 4 * fK) or
     (length(fSessions) <> 3 * fK) then
    EBudget.RaiseUtf8('%: expected % distinct rollouts and % sessions, got [%] and [%]',
      [fName, 4 * fK, 3 * fK, RawUtf8ArrayToCsv(Labels(fRollouts)),
       RawUtf8ArrayToCsv(Labels(fSessions))]);
end;

function TLedger.ToVariant: variant;
var
  i, attempts: PtrInt;
begin
  attempts := 0;
  for i := 0 to high(fSessions) do
    inc(attempts, fSessions[i].Attempts);
  result := _ObjFast([
    'rollouts', TextsToVariant(Labels(fRollouts)),
    'sessions', TextsToVariant(Labels(fSessions)),
    'session_attempts', attempts,
    'rollout_usd', Total(fRollouts),
    'session_usd', Total(fSessions)]);
end;

end.
