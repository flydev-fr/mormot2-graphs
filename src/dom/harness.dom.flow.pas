/// durable workflow entities and port
// - part of the mormot2-graphs project
unit harness.dom.flow;

{
  *****************************************************************************

    - TOrmFlow / TOrmFlowStep: the journal of the executed steps
    - IFlowRepository: port to its persistence
    - candidates ranking

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.text,
  mormot.orm.base,
  mormot.orm.core;

type
  /// exception raised on workflow misuse
  EFlow = class(ESynException);

  /// state of one step execution
  // - fsRunning found when a flow is resumed becomes fsInterrupted
  // - fsSkipped is never stored: the step has not been started
  TFlowState = (
    fsRunning,
    fsCompleted,
    fsFailed,
    fsInterrupted,
    fsSkipped);

  /// one named workflow, which can be resumed
  TOrmFlow = class(TOrm)
  protected
    fName: RawUtf8;
    fCreatedAt: TUnixMSTime;
  published
    property Name: RawUtf8 index 250
      read fName write fName stored AS_UNIQUE;
    property CreatedAt: TUnixMSTime
      read fCreatedAt write fCreatedAt;
  end;

  /// one execution attempt of a workflow step
  // - rows are never deleted, so are the audit trail of the flow
  TOrmFlowStep = class(TOrm)
  protected
    fFlow: TID;
    fKey, fFingerprint, fError, fErrorKind: RawUtf8;
    fState: TFlowState;
    fAttempt, fErrorStatus: integer;
    fOutput: variant;
    fUsd: double;
    fPriced: boolean;
    fSession: TID;
    fStartedAt: TUnixMSTime;
    fElapsedMs: Int64;
  published
    /// the owner TOrmFlow
    property Flow: TID
      read fFlow write fFlow;
    /// identify this step within its flow
    property Key: RawUtf8
      read fKey write fKey;
    /// identify the inputs of this step: a result is only used again if the
    // inputs did not change
    property Fingerprint: RawUtf8 index 64
      read fFingerprint write fFingerprint;
    property State: TFlowState
      read fState write fState;
    /// 1 for the first try
    property Attempt: integer
      read fAttempt write fAttempt;
    /// JSON result
    property Output: variant
      read fOutput write fOutput;
    property Error: RawUtf8
      read fError write fError;
    /// of which sort the failure of this attempt is, as its step said it
    // - '' if it did not fail, if its step did not say, and for an attempt
    // which was stored before this was kept
    property ErrorKind: RawUtf8 index 32
      read fErrorKind write fErrorKind;
    /// the number which comes with ErrorKind, e.g. what a server answered - 0
    // if there is none
    property ErrorStatus: integer
      read fErrorStatus write fErrorStatus;
    /// cost of this attempt, even if it failed
    property Usd: double
      read fUsd write fUsd;
    /// false if Usd is not the whole cost
    property Priced: boolean
      read fPriced write fPriced;
    /// the TOrmAgentSession of this attempt, if any
    property Session: TID
      read fSession write fSession;
    property StartedAt: TUnixMSTime
      read fStartedAt write fStartedAt;
    property ElapsedMs: Int64
      read fElapsedMs write fElapsedMs;
  end;
  TOrmFlowStepObjArray = array of TOrmFlowStep;

  /// persistence of the workflows journal
  // - every method is thread-safe
  IFlowRepository = interface
    ['{5E0C3B52-93E5-4B5B-8E0B-4E2F0D7C6A33}']
    /// create a flow, or retrieve it from its name
    // - any fsRunning step is changed into fsInterrupted
    function Open(const aName: RawUtf8): TID;
    /// add a new step, or update an existing one
    procedure Save(aStep: TOrmFlowStep);
    /// last completed step with those inputs - returns false if none
    function FindCompleted(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aStep: TOrmFlowStep): boolean;
    /// when a step first started, if the process left it while it ran
    // - looks at the attempts with those inputs before aBefore, from the last
    // one, as long as they are fsInterrupted: 0 if the last one is not
    // - as UnixMSTimeUtc
    function InterruptedSince(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aBefore: TID): Int64;
    /// all steps in execution order, to be freed by ObjArrayClear()
    function Steps(aFlow: TID): TOrmFlowStepObjArray;
    /// total cost of all attempts
    function Spent(aFlow: TID): double;
  end;

  /// the grade of one candidate
  TCandidateScore = record
    /// false if the evaluation failed: it is unknown, and not zero
    Graded: boolean;
    Score: double;
  end;
  TCandidateScoreDynArray = array of TCandidateScore;

/// index of the best graded candidate, the first one if several are equal
// - returns -1 if there is none
function BestCandidate(const aScores: TCandidateScoreDynArray): PtrInt;

/// average of the graded candidates - returns false if there is none
function AverageScore(const aScores: TCandidateScoreDynArray;
  out aAverage: double): boolean;

function ToText(aState: TFlowState): RawUtf8; overload;


implementation

const
  STATE_TXT: array[TFlowState] of RawUtf8 = (
    'running', 'completed', 'failed', 'interrupted', 'skipped');

function ToText(aState: TFlowState): RawUtf8;
begin
  result := STATE_TXT[aState];
end;

function BestCandidate(const aScores: TCandidateScoreDynArray): PtrInt;
var
  i: PtrInt;
begin
  result := -1;
  for i := 0 to high(aScores) do
    if aScores[i].Graded and
       ((result < 0) or
        (aScores[i].Score > aScores[result].Score)) then
      result := i;
end;

function AverageScore(const aScores: TCandidateScoreDynArray;
  out aAverage: double): boolean;
var
  i, n: PtrInt;
begin
  aAverage := 0;
  n := 0;
  for i := 0 to high(aScores) do
    if aScores[i].Graded then
    begin
      aAverage := aAverage + aScores[i].Score;
      inc(n);
    end;
  result := n > 0;
  if result then
    aAverage := aAverage / n;
end;

end.
