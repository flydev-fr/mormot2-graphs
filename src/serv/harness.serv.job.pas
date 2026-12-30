/// one improvement executed in the background, followed by its events
// - part of the harness2-pascal project
unit harness.serv.job;

{
  *****************************************************************************

    What a user interface needs to execute a configuration without blocking:
    the composition is done by the constructor, which raises any configuration
    error, then Start runs it in a thread. Every step, log line and agent
    action is queued as a TJobEvent, to be read by Poll from any thread.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.variants,
  mormot.ai.llm.types,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.bench,
  harness.app.flow,
  harness.app.session,
  harness.app.improve,
  harness.app.improve.result,
  harness.app.report,
  harness.infra.store.orm,
  harness.serv.demo,
  harness.serv.host,
  harness.serv.monitor;

type
  /// exception raised on THarnessJob misuse
  EHarnessJob = class(ESynException);

  TJobState = (
    jsReady,
    jsRunning,
    jsStopping,
    jsCompleted,
    jsFailed);

  /// jeState is queued when the job starts, is asked to stop, and ends
  TJobEventKind = (
    jeLog,
    jeAgent,
    jeStep,
    jeState);

  TJobEvent = record
    Kind: TJobEventKind;
    /// the log line, or what the agent does
    Text: RawUtf8;
    /// for jeStep
    Step: TStepInfo;
  end;
  TJobEventDynArray = array of TJobEvent;

  /// THarnessJob.OnWake callback
  TOnJobWake = procedure of object;

  /// executes one configuration, or the demo, in a background thread
  THarnessJob = class(TSynPersistent)
  protected
    fConfig: THarnessConfig;
    fHost: THarnessHost;
    fDemoDatabase: THarnessDatabase;
    fDemoImprover: TImprover;
    fImprover: TImprover;
    fDatabase: THarnessDatabase;
    fCancel: ICancelToken;
    fThread: TThread;
    fLock: TLightLock;
    fQueue: TJobEventDynArray;
    fQueued: integer;
    fState: TJobState;
    fError, fReport: RawUtf8;
    fResults: TTaskResultObjArray;
    fSummary: variant;
    fOnWake: TOnJobWake;
    procedure Push(const aEvent: TJobEvent);
    procedure SetState(aState: TJobState);
    procedure DoLog(const aText: RawUtf8);
    procedure DoStep(aFlow: TFlow; aStep: TOrmFlowStep);
    procedure DoAgent(const aEvent: TAgentEvent);
    procedure Prepare;
    procedure Execute;
    procedure Summarize;
  public
    /// compose everything from a JSON configuration file
    // - raise EHarnessConfig if it is not valid
    constructor Create(const aConfigFile: TFileName); reintroduce;
    /// the scripted demo, which needs no model
    // - aDelayMs is the duration of each step, so that it can be followed
    // - aDatabaseFile may be '' to stay in memory
    constructor CreateDemo(const aDatabaseFile: TFileName; aK: integer;
      aDelayMs: integer = 300);
    /// ask to stop, then wait for the end of the thread
    destructor Destroy; override;
    /// execute in a background thread - can be called once
    procedure Start;
    /// ask to stop: no new step is started, running ones are not interrupted
    procedure Stop;
    /// wait for the end - returns false after aTimeoutMs
    function WaitFor(aTimeoutMs: cardinal): boolean;
    /// retrieve and remove the queued events - can be called from any thread
    function Poll: TJobEventDynArray;
    /// the boxes of each task
    function Plan: TPlanNodeDynArray;
    /// the tasks, in their order of execution
    function Streams: TTaskStreamDynArray;
    /// write the selected harnesses and outputs, once completed
    procedure ExportTo(const aFolder: TFileName);
    function State: TJobState;
    /// why the job failed
    property Error: RawUtf8
      read fError;
    /// the storage, which can be read while the job is running
    property Database: THarnessDatabase
      read fDatabase;
    property Improver: TImprover
      read fImprover;
    /// once completed: TTaskResult.ToVariant of each task, where a selected
    // mode also has its "harness" and "output" files and its "trajectory"
    property Summary: variant
      read fSummary;
    /// once completed: the report as plain text
    property Report: RawUtf8
      read fReport;
    /// called from a background thread each time an event is queued
    property OnWake: TOnJobWake
      read fOnWake write fOnWake;
  end;

function ToText(aState: TJobState): RawUtf8; overload;


implementation

function ToText(aState: TJobState): RawUtf8;
const
  TXT: array[TJobState] of RawUtf8 = (
    'ready', 'running', 'stopping', 'completed', 'failed');
begin
  result := TXT[aState];
end;

type
  TJobThread = class(TThread)
  protected
    fJob: THarnessJob;
    procedure Execute; override;
  end;

procedure TJobThread.Execute;
begin
  fJob.Execute;
end;

/// returns false if cancelled
function Wait(aMs: integer; const aCancel: ICancelToken): boolean;
begin
  result := false;
  while aMs > 0 do
  begin
    if (aCancel <> nil) and
       aCancel.Cancelled then
      exit;
    SleepHiRes(20);
    dec(aMs, 20);
  end;
  result := true;
end;

type
  TSlowWorkbench = class(TDemoWorkbench)
  public
    DelayMs: integer;
    procedure Execute(const aTask: RawUtf8; aHarness: TFileTree;
      aRollout: TRollout; const aCancel: ICancelToken); override;
    procedure Score(const aTask: RawUtf8; aRollout: TRollout;
      const aCancel: ICancelToken; var aGrade: TGrade); override;
  end;

  /// also records each scripted answer as a session
  TSlowProposer = class(TDemoProposer)
  public
    DelayMs: integer;
    Sessions: ISessionRepository;
    procedure Call(const aLabel, aMission: RawUtf8; aWorkspace: TFileTree;
      const aCancel: ICancelToken; var aReply: TProposerReply); override;
  end;

procedure TSlowWorkbench.Execute(const aTask: RawUtf8; aHarness: TFileTree;
  aRollout: TRollout; const aCancel: ICancelToken);
begin
  if not Wait(DelayMs, aCancel) then
    EHarnessJob.RaiseU('cancelled');
  inherited Execute(aTask, aHarness, aRollout, aCancel);
end;

procedure TSlowWorkbench.Score(const aTask: RawUtf8; aRollout: TRollout;
  const aCancel: ICancelToken; var aGrade: TGrade);
begin
  if not Wait(DelayMs, aCancel) then
    EHarnessJob.RaiseU('cancelled');
  inherited Score(aTask, aRollout, aCancel, aGrade);
end;

function Message(aRole: TLlmRole; const aContent: RawUtf8): TLlmMessage;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  result.Role := aRole;
  result.Content := aContent;
end;

procedure TSlowProposer.Call(const aLabel, aMission: RawUtf8;
  aWorkspace: TFileTree; const aCancel: ICancelToken;
  var aReply: TProposerReply);
var
  s: TOrmAgentSession;
  m: TLlmMessage;
  script: RawByteString;
  start: Int64;
begin
  start := GetTickCount64;
  if not Wait(DelayMs, aCancel) then
    EHarnessJob.RaiseU('cancelled');
  aWorkspace.Read('context/harness/' + DEMO_SCRIPT, script);
  inherited Call(aLabel, aMission, aWorkspace, aCancel, aReply);
  if Sessions = nil then
    exit;
  s := TOrmAgentSession.Create;
  try
    s.Agent := aLabel;
    s.Model := 'demo';
    s.Prompt := aMission;
    s.Answer := aReply.Text;
    s.Stop := asCompleted;
    s.Turns := 2;
    s.Priced := true;
    s.StartedAt := UnixMSTimeUtc;
    s.ElapsedMs := GetTickCount64 - start;
    s.AddMessage(Message(lrSystem,
      'Scripted session of the demo: no model was called.'));
    s.AddMessage(Message(lrUser, aMission));
    m := Message(lrAssistant, '');
    SetLength(m.ToolCalls, 1);
    m.ToolCalls[0].Id := 'call_1';
    m.ToolCalls[0].Name := 'read_file';
    m.ToolCalls[0].ArgumentsJson :=
      Join(['{"path":"context/harness/', DEMO_SCRIPT, '"}']);
    s.AddMessage(m);
    m := Message(lrTool, script);
    m.ToolCallId := 'call_1';
    s.AddMessage(m);
    s.AddMessage(Message(lrAssistant, aReply.Text));
    s.FillTranscript;
    aReply.Session := Sessions.Save(s);
  finally
    s.Free;
  end;
end;


{ THarnessJob }

constructor THarnessJob.Create(const aConfigFile: TFileName);
var
  name: TFileName;
begin
  inherited Create;
  name := ExpandFileName(NormalizeFileName(aConfigFile));
  fConfig := THarnessConfig.Create;
  fConfig.FromJson(StringFromFile(name));
  fHost := THarnessHost.Create(fConfig, ExtractFilePath(name));
  fDatabase := fHost.Database;
  fImprover := fHost.Improver;
  fHost.Runner.OnEvent := DoAgent;
  Prepare;
end;

constructor THarnessJob.CreateDemo(const aDatabaseFile: TFileName;
  aK, aDelayMs: integer);
var
  bench: TSlowWorkbench;
  proposer: TSlowProposer;
begin
  inherited Create;
  fDemoDatabase := THarnessDatabase.Create(aDatabaseFile);
  fDatabase := fDemoDatabase;
  bench := TSlowWorkbench.Create;
  bench.DelayMs := aDelayMs;
  proposer := TSlowProposer.Create;
  proposer.DelayMs := aDelayMs;
  proposer.Sessions := fDatabase.Sessions;
  fDemoImprover := TImprover.Create(fDatabase.Flows, fDatabase.Trees, bench,
    proposer);
  fDemoImprover.K := aK;
  fImprover := fDemoImprover;
  Prepare;
end;

destructor THarnessJob.Destroy;
begin
  if fThread <> nil then
  begin
    Stop;
    fThread.WaitFor;
    fThread.Free;
  end;
  fOnWake := nil;
  ObjArrayClear(fResults);
  fDemoImprover.Free;
  fDemoDatabase.Free;
  fHost.Free;
  fConfig.Free;
  inherited Destroy;
end;

procedure THarnessJob.Prepare;
begin
  fCancel := TCancelToken.Create;
  fImprover.Cancel := fCancel;
  fImprover.OnLog := DoLog;
  fImprover.OnStep := DoStep;
end;

procedure THarnessJob.Push(const aEvent: TJobEvent);
var
  wake: TOnJobWake;
begin
  fLock.Lock;
  try
    if fQueued = length(fQueue) then
      SetLength(fQueue, NextGrow(fQueued));
    fQueue[fQueued] := aEvent;
    inc(fQueued);
  finally
    fLock.UnLock;
  end;
  wake := fOnWake;
  if Assigned(wake) then
    wake;
end;

function THarnessJob.Poll: TJobEventDynArray;
begin
  result := nil;
  fLock.Lock;
  try
    if fQueued = 0 then
      exit;
    result := fQueue;
    SetLength(result, fQueued);
    fQueue := nil;
    fQueued := 0;
  finally
    fLock.UnLock;
  end;
end;

procedure THarnessJob.SetState(aState: TJobState);
var
  e: TJobEvent;
begin
  fState := aState;
  e.Kind := jeState;
  e.Text := ToText(aState);
  FillCharFast(e.Step, SizeOf(e.Step), 0);
  Push(e);
end;

function THarnessJob.State: TJobState;
begin
  result := fState;
end;

procedure THarnessJob.DoLog(const aText: RawUtf8);
var
  e: TJobEvent;
begin
  e.Kind := jeLog;
  e.Text := aText;
  FillCharFast(e.Step, SizeOf(e.Step), 0);
  Push(e);
end;

procedure THarnessJob.DoStep(aFlow: TFlow; aStep: TOrmFlowStep);
var
  e: TJobEvent;
begin
  e.Kind := jeStep;
  FillCharFast(e.Step, SizeOf(e.Step), 0);
  e.Step := StepInfoOf(aFlow.Name, aStep);
  Push(e);
end;

procedure THarnessJob.DoAgent(const aEvent: TAgentEvent);
var
  e: TJobEvent;
  what: RawUtf8;
begin
  case aEvent.Kind of
    aeStart:
      what := 'starts';
    aeToolCall:
      what := 'calls ' + aEvent.Tool;
    aeRetry:
      what := 'retries: ' + aEvent.Text;
    aeStop:
      what := 'stops: ' + aEvent.Text;
  else
    exit;
  end;
  if length(what) > 200 then
    SetLength(what, 200);
  e.Kind := jeAgent;
  FillCharFast(e.Step, SizeOf(e.Step), 0);
  FormatUtf8('% %', [aEvent.Agent, what], e.Text);
  Push(e);
end;

procedure THarnessJob.Start;
begin
  if fThread <> nil then
    EHarnessJob.RaiseU('This job was already started');
  SetState(jsRunning);
  fThread := TJobThread.Create({suspended=}true);
  TJobThread(fThread).fJob := self;
  fThread.Start;
end;

procedure THarnessJob.Stop;
begin
  fCancel.Cancel;
  if fState = jsRunning then
    SetState(jsStopping);
end;

function THarnessJob.WaitFor(aTimeoutMs: cardinal): boolean;
var
  endtix: Int64;
begin
  endtix := GetTickCount64 + aTimeoutMs;
  while fState in [jsRunning, jsStopping] do
  begin
    if GetTickCount64 > endtix then
    begin
      result := false;
      exit;
    end;
    SleepHiRes(10);
  end;
  result := true;
end;

procedure THarnessJob.Execute;
var
  i: PtrInt;
begin
  try
    fResults := fImprover.RunAll(fImprover.Streams);
    for i := 0 to high(fResults) do
      fImprover.Judge(fResults[i]);
    fReport := RenderReport(fResults, fImprover.K);
    Summarize;
    SetState(jsCompleted);
  except
    on E: Exception do
    begin
      FormatUtf8('%: %', [E, E.Message], fError);
      SetState(jsFailed);
    end;
  end;
end;

procedure THarnessJob.Summarize;
var
  all: TDocVariantData;
  task: variant;
  modes, doc: PDocVariantData;
  res: TModeResult;
  stage: TStage;
  i, j: PtrInt;
begin
  all.InitFast(length(fResults), dvArray);
  for i := 0 to high(fResults) do
  begin
    task := fResults[i].ToVariant;
    modes := _Safe(task)^.A['modes'];
    for j := 0 to high(fResults[i].Modes) do
    begin
      res := fResults[i].Modes[j];
      if not res.Selection.Ok or
         (j >= modes^.Count) then
        continue;
      doc := _Safe(modes^.Values[j]);
      stage := res.Stage(res.Selection.ChosenLabel);
      if stage <> nil then
        doc^.AddValue('harness', TreeToVariant(stage.Harness));
      if res.Selection.Chosen <> nil then
      begin
        doc^.AddValue('output', TreeToVariant(res.Selection.Chosen.Files));
        doc^.AddValue('trajectory',
          RawUtf8ToVariant(res.Selection.Chosen.Trajectory));
      end;
    end;
    all.AddItem(task);
  end;
  fSummary := variant(all);
end;

function THarnessJob.Plan: TPlanNodeDynArray;
begin
  result := TaskPlan(fImprover.K, fImprover.Modes);
end;

function THarnessJob.Streams: TTaskStreamDynArray;
begin
  result := fImprover.Streams;
end;

procedure THarnessJob.ExportTo(const aFolder: TFileName);
begin
  if fState <> jsCompleted then
    EHarnessJob.RaiseU('Nothing to export before the end');
  ExportResults(fResults, aFolder);
end;

end.
