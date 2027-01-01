/// durable execution of workflows, as regular pascal code
// - part of the mormot2-graphs project
unit harness.app.flow;

{
  *****************************************************************************

    A workflow is a method calling TFlow.Step and TFlow.Parallel. Each step is
    journaled with a key and the fingerprint of its inputs. When the same code
    is executed again, e.g. after a crash, finished steps are not executed:
    their stored output is returned.

    A step should therefore get all what it needs from its fingerprinted
    inputs, and return all what is needed after it as its Output.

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
  mormot.core.threads,
  mormot.orm.core,
  harness.dom.agent,
  harness.dom.graph.value,
  harness.dom.flow;

const
  /// TFlow.LeftUsd of a flow with no budget
  NO_FLOW_LIMIT = 1e300;

type
  TFlow = class;

  /// what a step callback receives, and should fill
  // - a step fails if its callback raises an exception
  TFlowContext = class
  protected
    fFlow: TFlow;
    fKey, fPreviousError, fPreviousErrorKind: RawUtf8;
    fIndex, fAttempt, fPreviousErrorStatus: integer;
    fCancel: ICancelToken;
    fHeld: double;
    fStep: TID;
    fFingerprint: RawUtf8;
  public
    /// Optional limit of this attempt, shared by a model and its tools.
    MaxUsd: double;
    /// the JSON result to be stored
    Output: variant;
    /// cost of this execution - kept even if the step failed
    Usd: double;
    /// to be set to false if Usd is not the whole cost
    Priced: boolean;
    /// optional TOrmAgentSession identifier
    Session: TID;
    /// of which sort the failure is, to be set before the exception is raised
    // - only kept if the step fails; an EGraphFailure says it by itself
    ErrorKind: RawUtf8;
    /// the number which comes with ErrorKind, e.g. what a server answered
    ErrorStatus: integer;
    function LeftUsd: double;
    property Flow: TFlow
      read fFlow;
    property Key: RawUtf8
      read fKey;
    /// position in the TFlow.Parallel array, or 0
    property Index: integer
      read fIndex;
    /// 1 for the first try
    property Attempt: integer
      read fAttempt;
    /// why the previous attempt failed, e.g. to be given to the model
    property PreviousError: RawUtf8
      read fPreviousError;
    /// of which sort the failure of the previous attempt was, if it said so
    property PreviousErrorKind: RawUtf8
      read fPreviousErrorKind;
    /// the number which came with PreviousErrorKind, or 0
    property PreviousErrorStatus: integer
      read fPreviousErrorStatus;
    /// may be nil
    property Cancel: ICancelToken
      read fCancel;
    /// when this step first started, if the process left while it ran and
    // it is now executed again - 0 otherwise, as UnixMSTimeUtc
    // - so that a step which only waits does not wait from its beginning
    function InterruptedSince: Int64;
    /// tell what was spent so far, while the step is still running
    // - it is counted against the budget of the flow at once, for the steps
    // which run in parallel; Usd is still to be set, and replaces it at the end
    procedure Spending(aUsd: double);
  end;

  /// the code of a step
  // - executed from a background thread by TFlow.Parallel
  TOnFlowStep = procedure(aContext: TFlowContext) of object;

  /// definition of a step
  TFlowStep = record
    Key: RawUtf8;
    Fingerprint: RawUtf8;
    OnExecute: TOnFlowStep;
    /// how many times the step may be executed until it succeeds
    Attempts: integer;
  end;
  TFlowStepDynArray = array of TFlowStep;

  /// outcome of a step
  TFlowResult = record
    State: TFlowState;
    Output: variant;
    Error: RawUtf8;
    /// of which sort the failure of the last attempt is, if it said so - ''
    // for a step which completed or was not executed
    ErrorKind: RawUtf8;
    /// the number which comes with ErrorKind, or 0
    ErrorStatus: integer;
    /// true if the step was not executed, thanks to the journal
    Resumed: boolean;
    /// cost of the attempts of this call, or of the resumed one
    Usd: double;
    /// false if Usd is not the whole cost
    Priced: boolean;
    /// how many times the step was executed by this call
    Attempts: integer;
  end;
  TFlowResultDynArray = array of TFlowResult;

  /// TFlow.OnJournal callback
  // - aStep is fsRunning when an attempt starts, then has its final state
  // - called from the thread of the step, and should not raise any exception
  TOnFlowJournal = procedure(aFlow: TFlow; aStep: TOrmFlowStep) of object;

  /// a workflow in execution
  // - Step and Parallel are thread-safe, and can be nested
  // - a given flow should not be executed by several processes at once
  TFlow = class(TSynPersistent)
  protected
    fRepository: IFlowRepository;
    fCancel: ICancelToken;
    fSafe: TOSLightLock;
    fID: TID;
    fName: RawUtf8;
    fSpent, fHeld, fMaxUsd: double;
    fUnpriced: boolean;
    fExecuted: integer;
    fActive: TRawUtf8DynArray;
    fOnJournal: TOnFlowJournal;
    fOuter: TFlowContext;
    procedure Enter(const aKey: RawUtf8);
    procedure Leave(const aKey: RawUtf8);
    function CanStart(out aReason: RawUtf8): boolean;
    procedure Spend(aUsd, aHeld: double; aPriced: boolean);
    function GetSpentUsd: double;
    function DoStep(const aStep: TFlowStep; aIndex: integer): TFlowResult;
  public
    /// create a new flow, or resume an existing one
    constructor Create(const aRepository: IFlowRepository;
      const aName: RawUtf8; const aCancel: ICancelToken = nil); reintroduce;
    destructor Destroy; override;
    /// execute one step - never raise an exception from the callback
    function TryStep(const aKey, aFingerprint: RawUtf8;
      const aOnExecute: TOnFlowStep; aAttempts: integer = 1): TFlowResult;
    /// execute one step, and return its output
    // - raise EFlow if it did not complete
    function Step(const aKey, aFingerprint: RawUtf8;
      const aOnExecute: TOnFlowStep; aAttempts: integer = 1): variant;
    /// execute several steps, at most aConcurrency at the same time
    // - results are in the same order as the steps: a failure is reported in
    // its own result, with no impact on the others
    function Parallel(const aSteps: TFlowStepDynArray;
      aConcurrency: integer): TFlowResultDynArray;
    /// stable name of this flow
    property Name: RawUtf8
      read fName;
    /// what asks this flow to stop, if any
    property Cancel: ICancelToken
      read fCancel;
    /// identifier in the journal
    property ID: TID
      read fID;
    /// no new step will start once this amount is reached - 0 for no limit
    // - previous executions of the same flow are included
    property MaxUsd: double
      read fMaxUsd write fMaxUsd;
    /// what the steps which are running say they have spent so far
    // - so that steps in parallel share one budget: see TFlowContext.Spending
    procedure Hold(aUsd: double; aStep: TFlowContext = nil);
    /// what may still be spent, the running steps included - NO_FLOW_LIMIT
    // if MaxUsd is 0
    function LeftUsd: double;
    /// total cost, previous executions and failed attempts included
    property SpentUsd: double
      read GetSpentUsd;
    /// true if some costs are unknown during this execution
    property Unpriced: boolean
      read fUnpriced;
    /// how many attempts have been executed by this instance
    // - stays 0 if the whole flow has been resumed from its journal
    property Executed: integer
      read fExecuted;
    /// the step of another flow which executes this one, if any
    // - what is spent here is told to it as it comes, and its budget is also
    // the budget of this flow
    property Outer: TFlowContext
      read fOuter write fOuter;
    /// called each time an attempt is written to the journal
    // - a step read from the journal is not executed, so is not notified
    property OnJournal: TOnFlowJournal
      read fOnJournal write fOnJournal;
  end;

type
  /// ParallelRun() callback
  TOnParallelRun = procedure(aIndex: integer) of object;

/// call aOnRun(0..aCount-1), at most aConcurrency at the same time
// - returns one error message per item, '' on success
function ParallelRun(aCount, aConcurrency: integer;
  const aOnRun: TOnParallelRun): TRawUtf8DynArray;

/// create a step definition
function FlowStep(const aKey, aFingerprint: RawUtf8;
  const aOnExecute: TOnFlowStep; aAttempts: integer = 1): TFlowStep;

/// compute a step fingerprint from its inputs
// - values are delimited, so ['ab','c'] differs from ['a','bc']
function Fingerprint(const aInputs: array of RawUtf8): RawUtf8;


implementation

uses
  mormot.crypt.core;

function FlowStep(const aKey, aFingerprint: RawUtf8;
  const aOnExecute: TOnFlowStep; aAttempts: integer): TFlowStep;
begin
  result.Key := aKey;
  result.Fingerprint := aFingerprint;
  result.OnExecute := aOnExecute;
  result.Attempts := aAttempts;
end;

function Fingerprint(const aInputs: array of RawUtf8): RawUtf8;
var
  sha: TSha256;
  dig: TSha256Digest;
  i: PtrInt;
begin
  sha.Init;
  for i := 0 to high(aInputs) do
  begin
    sha.Update(FormatUtf8('%:', [length(aInputs[i])]));
    sha.Update(aInputs[i]);
  end;
  sha.Final(dig);
  result := Sha256DigestToString(dig);
end;


type
  /// executes the items of ParallelRun() from TSynParallelProcess threads
  TFlowPool = class
  public
    OnRun: TOnParallelRun;
    Errors: TRawUtf8DynArray;
    Next: integer;
    procedure Work(IndexStart, IndexStop: integer);
  end;

procedure TFlowPool.Work(IndexStart, IndexStop: integer);
var
  i: integer;
begin
  // one call per thread: items are shared dynamically, not split ahead
  repeat
    i := InterlockedIncrement(Next) - 1;
    if i >= length(Errors) then
      exit;
    try
      OnRun(i);
    except
      on E: Exception do
        FormatUtf8('%: %', [E, E.Message], Errors[i]);
    end;
  until false;
end;

function ParallelRun(aCount, aConcurrency: integer;
  const aOnRun: TOnParallelRun): TRawUtf8DynArray;
var
  pool: TFlowPool;
  process: TSynParallelProcess;
begin
  result := nil;
  if aCount <= 0 then
    exit;
  if aConcurrency > aCount then
    aConcurrency := aCount;
  if aConcurrency < 1 then
    aConcurrency := 1;
  pool := TFlowPool.Create;
  try
    pool.OnRun := aOnRun;
    SetLength(pool.Errors, aCount);
    // the current thread is one of the workers
    process := TSynParallelProcess.Create(aConcurrency - 1, 'flow', nil, nil,
      aConcurrency);
    try
      process.ParallelRunAndWait(pool.Work, aConcurrency);
    finally
      process.Free;
    end;
    result := pool.Errors;
  finally
    pool.Free;
  end;
end;


type
  /// executes the steps of a TFlow.Parallel call
  TFlowSteps = class
  public
    Flow: TFlow;
    Steps: TFlowStepDynArray;
    Results: TFlowResultDynArray;
    procedure Run(aIndex: integer);
  end;

procedure TFlowSteps.Run(aIndex: integer);
begin
  Results[aIndex] := Flow.DoStep(Steps[aIndex], aIndex);
end;


{ TFlowContext }

function TFlowContext.InterruptedSince: Int64;
begin
  result := fFlow.fRepository.InterruptedSince(fFlow.fID, fKey, fFingerprint,
    fStep);
end;

function TFlowContext.LeftUsd: double;
var
  left: double;
begin
  result := fFlow.LeftUsd;
  if MaxUsd <= 0 then
    exit;
  fFlow.fSafe.Lock;
  try
    left := MaxUsd - fHeld;
  finally
    fFlow.fSafe.UnLock;
  end;
  if left <= MaxUsd * 1e-15 then
    left := 0;
  if left < result then
    result := left;
end;

procedure TFlowContext.Spending(aUsd: double);
begin
  fFlow.Hold(aUsd, self);
end;


{ TFlow }

constructor TFlow.Create(const aRepository: IFlowRepository;
  const aName: RawUtf8; const aCancel: ICancelToken);
begin
  inherited Create;
  fSafe.Init;
  if aName = '' then
    EFlow.RaiseUtf8('%.Create: a name is required', [self]);
  fRepository := aRepository;
  fName := aName;
  fCancel := aCancel;
  fID := fRepository.Open(aName);
  fSpent := fRepository.Spent(fID);
end;

destructor TFlow.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

procedure TFlow.Enter(const aKey: RawUtf8);
begin
  fSafe.Lock;
  try
    if FindRawUtf8(fActive, aKey) >= 0 then
      EFlow.RaiseUtf8('Step [%] is already running', [aKey]);
    AddRawUtf8(fActive, aKey);
  finally
    fSafe.UnLock;
  end;
end;

procedure TFlow.Leave(const aKey: RawUtf8);
begin
  fSafe.Lock;
  try
    DeleteRawUtf8(fActive, FindRawUtf8(fActive, aKey));
  finally
    fSafe.UnLock;
  end;
end;

procedure TFlow.Hold(aUsd: double; aStep: TFlowContext);
begin
  fSafe.Lock;
  try
    fHeld := fHeld + aUsd;
    // a step may be told from several threads
    if aStep <> nil then
      aStep.fHeld := aStep.fHeld + aUsd;
  finally
    fSafe.UnLock;
  end;
  if fOuter <> nil then
    fOuter.Spending(aUsd);
end;

function TFlow.LeftUsd: double;
var
  outer: double;
begin
  if fMaxUsd <= 0 then
  begin
    if fOuter <> nil then
      result := fOuter.Flow.LeftUsd
    else
      result := NO_FLOW_LIMIT;
    exit;
  end;
  fSafe.Lock;
  try
    result := fMaxUsd - fSpent - fHeld;
    // A rounding remainder must not authorize one more request.
    if (result > 0) and (result <= fMaxUsd * 1e-15) then
      result := 0;
  finally
    fSafe.UnLock;
  end;
  if fOuter <> nil then
  begin
    outer := fOuter.Flow.LeftUsd;
    if outer < result then
      result := outer;
  end;
end;

procedure TFlow.Spend(aUsd, aHeld: double; aPriced: boolean);
begin
  fSafe.Lock;
  try
    // what the step held is now what it spent
    fHeld := fHeld - aHeld;
    fSpent := fSpent + aUsd;
    if not aPriced then
      fUnpriced := true;
    inc(fExecuted);
  finally
    fSafe.UnLock;
  end;
  // what was not told yet
  if (fOuter <> nil) and
     (aUsd <> aHeld) then
    fOuter.Spending(aUsd - aHeld);
end;

function TFlow.GetSpentUsd: double;
begin
  fSafe.Lock;
  try
    result := fSpent;
  finally
    fSafe.UnLock;
  end;
end;

function TFlow.CanStart(out aReason: RawUtf8): boolean;
begin
  result := false;
  if (fCancel <> nil) and
     fCancel.Cancelled then
    aReason := 'cancelled'
  else if LeftUsd <= 0 then
    aReason := 'budget exhausted'
  else if (fMaxUsd > 0) and
          fUnpriced then
    aReason := 'unknown cost: the budget can not be enforced'
  else
    result := true;
end;

function TFlow.DoStep(const aStep: TFlowStep; aIndex: integer): TFlowResult;
var
  rec: TOrmFlowStep;
  ctx: TFlowContext;
  reason, previous, previousKind: RawUtf8;
  attempt, previousStatus: integer;
  start: Int64;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  if (aStep.Key = '') or
     not Assigned(aStep.OnExecute) then
    EFlow.RaiseUtf8('%: invalid step [%]', [self, aStep.Key]);
  Enter(aStep.Key);
  try
    rec := TOrmFlowStep.Create;
    try
      if fRepository.FindCompleted(fID, aStep.Key, aStep.Fingerprint, rec) then
      begin
        result.State := fsCompleted;
        result.Output := rec.Output;
        result.Resumed := true;
        result.Usd := rec.Usd;
        result.Priced := rec.Priced;
        exit;
      end;
    finally
      rec.Free;
    end;
    result.State := fsSkipped;
    result.Priced := true;
    previous := '';
    previousKind := '';
    previousStatus := 0;
    attempt := 0;
    repeat
      inc(attempt);
      if not CanStart(reason) then
      begin
        // a previous attempt may have failed
        if result.State = fsSkipped then
          result.Error := reason;
        exit;
      end;
      rec := TOrmFlowStep.Create;
      ctx := TFlowContext.Create;
      try
        ctx.fFlow := self;
        ctx.fKey := aStep.Key;
        ctx.fIndex := aIndex;
        ctx.fAttempt := attempt;
        ctx.fPreviousError := previous;
        ctx.fPreviousErrorKind := previousKind;
        ctx.fPreviousErrorStatus := previousStatus;
        ctx.fCancel := fCancel;
        ctx.Priced := true;
        rec.Flow := fID;
        rec.Key := aStep.Key;
        rec.Fingerprint := aStep.Fingerprint;
        rec.Attempt := attempt;
        rec.State := fsRunning;
        rec.StartedAt := UnixMSTimeUtc;
        fRepository.Save(rec);
        ctx.fStep := rec.IDValue;
        ctx.fFingerprint := aStep.Fingerprint;
        if Assigned(fOnJournal) then
          fOnJournal(self, rec);
        start := GetTickCount64;
        try
          aStep.OnExecute(ctx);
          rec.State := fsCompleted;
          rec.Output := ctx.Output;
        except
          on E: Exception do
          begin
            rec.State := fsFailed;
            rec.Error := StringToUtf8(E.Message);
            if rec.Error = '' then
              rec.Error := ClassNameShort(E)^;
            // what the step said of its failure, or what the failure says
            if ctx.ErrorKind <> '' then
            begin
              rec.ErrorKind := ctx.ErrorKind;
              rec.ErrorStatus := ctx.ErrorStatus;
            end
            else if E is EGraphFailure then
            begin
              rec.ErrorKind := EGraphFailure(E).Kind;
              rec.ErrorStatus := EGraphFailure(E).Status;
            end;
          end;
        end;
        rec.ElapsedMs := GetTickCount64 - start;
        rec.Usd := ctx.Usd;
        rec.Priced := ctx.Priced;
        rec.Session := ctx.Session;
        Spend(ctx.Usd, ctx.fHeld, ctx.Priced);
        fRepository.Save(rec);
        if Assigned(fOnJournal) then
          fOnJournal(self, rec);
        result.Attempts := attempt;
        result.Usd := result.Usd + ctx.Usd;
        result.Priced := result.Priced and
                         ctx.Priced;
        result.State := rec.State;
        result.Error := rec.Error;
        result.ErrorKind := rec.ErrorKind;
        result.ErrorStatus := rec.ErrorStatus;
        result.Output := rec.Output;
        previous := rec.Error;
        previousKind := rec.ErrorKind;
        previousStatus := rec.ErrorStatus;
      finally
        ctx.Free;
        rec.Free;
      end;
    until (result.State = fsCompleted) or
          (attempt >= aStep.Attempts);
  finally
    Leave(aStep.Key);
  end;
end;

function TFlow.TryStep(const aKey, aFingerprint: RawUtf8;
  const aOnExecute: TOnFlowStep; aAttempts: integer): TFlowResult;
begin
  result := DoStep(FlowStep(aKey, aFingerprint, aOnExecute, aAttempts), 0);
end;

function TFlow.Step(const aKey, aFingerprint: RawUtf8;
  const aOnExecute: TOnFlowStep; aAttempts: integer): variant;
var
  r: TFlowResult;
begin
  r := TryStep(aKey, aFingerprint, aOnExecute, aAttempts);
  if r.State <> fsCompleted then
    EFlow.RaiseUtf8('Step [%] %: %', [aKey, ToText(r.State), r.Error]);
  result := r.Output;
end;

function TFlow.Parallel(const aSteps: TFlowStepDynArray;
  aConcurrency: integer): TFlowResultDynArray;
var
  run: TFlowSteps;
  errors: TRawUtf8DynArray;
  i, j: PtrInt;
begin
  for i := 0 to high(aSteps) do
    for j := 0 to i - 1 do
      if aSteps[i].Key = aSteps[j].Key then
        EFlow.RaiseUtf8('Duplicated step [%]', [aSteps[i].Key]);
  run := TFlowSteps.Create;
  try
    run.Flow := self;
    run.Steps := aSteps;
    SetLength(run.Results, length(aSteps));
    errors := ParallelRun(length(aSteps), aConcurrency, run.Run);
    result := run.Results;
    for i := 0 to high(errors) do
      if errors[i] <> '' then // e.g. the journal is not available
      begin
        result[i].State := fsFailed;
        result[i].Error := errors[i];
      end;
  finally
    run.Free;
  end;
end;

end.
