/// what a user interface needs to display an improvement
// - part of the harness2-pascal project
unit harness.serv.monitor;

{
  *****************************************************************************

    - TaskPlan: the boxes of the improvement of one task, and their order
    - StepInfoOf / JournalSteps: the journal, as plain values
    - SessionList: the agent sessions, without their transcript

    Nothing here executes anything: see harness.serv.job.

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
  mormot.core.data,
  mormot.core.variants,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.bench,
  harness.infra.store.orm;

type
  /// what a box of the plan does
  // - pkPropose and pkCompose are a model session, then one execution
  TPlanKind = (
    pkBase,
    pkPropose,
    pkCompose,
    pkSelect,
    pkExperience,
    pkJudge);

  /// one box of the improvement of a task
  TPlanNode = record
    /// unique within a task, e.g. 'base', 'agg/inv1' or 'seq/select'
    Name: RawUtf8;
    Kind: TPlanKind;
    /// 'agg', 'seq', or '' for what both modes share
    Mode: RawUtf8;
    /// e.g. 'inv1'
    RunLabel: RawUtf8;
    /// position in a grid: Row may be between two lines
    Column: integer;
    Row: double;
    /// names of the boxes this one starts from
    Inputs: TRawUtf8DynArray;
  end;
  TPlanNodeDynArray = array of TPlanNode;

  /// which part of a box a journal step is
  TStepPart = (
    spSession,
    spRollout);

  /// one attempt of a step, as plain values
  TStepInfo = record
    Flow: TID;
    /// what identifies an execution: see TImprover.Space
    Space: RawUtf8;
    Task: RawUtf8;
    /// the TPlanNode.Name
    Node: RawUtf8;
    Part: TStepPart;
    Key: RawUtf8;
    State: TFlowState;
    Attempt: integer;
    Usd: double;
    Priced: boolean;
    /// the TOrmAgentSession, or 0
    Session: TID;
    StartedAt: TUnixMSTime;
    ElapsedMs: Int64;
    Error: RawUtf8;
    /// short text about the result, e.g. the notes of a proposal
    Note: RawUtf8;
    /// hash of the resulting harness or files, if any
    Tree: RawUtf8;
  end;
  TStepInfoDynArray = array of TStepInfo;

  /// one agent session, without its transcript
  TSessionInfo = record
    ID, Parent: TID;
    Agent, Model, Error: RawUtf8;
    Stop: TAgentStop;
    Turns: integer;
    PromptTokens, CompletionTokens, ElapsedMs: Int64;
    Usd: double;
    Priced: boolean;
    StartedAt: TUnixMSTime;
  end;
  TSessionInfoDynArray = array of TSessionInfo;

/// the boxes of one task, in their order of execution
// - a selection is only a session if aK > 1
function TaskPlan(aK: integer; aModes: THarnessModes): TPlanNodeDynArray;

/// locate a journal step within its task
// - a step unknown to TaskPlan is its own box
procedure ParseStepKey(const aFlowName, aKey: RawUtf8;
  out aTask, aNode: RawUtf8; out aPart: TStepPart);

/// convert one journal row
function StepInfoOf(const aFlowName: RawUtf8; aStep: TOrmFlowStep): TStepInfo;

/// the last attempt of each step of every flow, in execution order
function JournalSteps(aDatabase: THarnessDatabase): TStepInfoDynArray;

/// all agent sessions, the oldest first
function SessionList(aDatabase: THarnessDatabase): TSessionInfoDynArray;

/// the files of a tree as a JSON object of path and readable content
function TreeToVariant(aTree: TFileTree): variant;

function ToText(aKind: TPlanKind): RawUtf8; overload;


implementation

function ToText(aKind: TPlanKind): RawUtf8;
const
  TXT: array[TPlanKind] of RawUtf8 = (
    'base', 'propose', 'compose', 'select', 'experience', 'judge');
begin
  result := TXT[aKind];
end;

type
  TPlanBuilder = record
    Nodes: TPlanNodeDynArray;
    procedure Add(const aMode, aLabel: RawUtf8; aKind: TPlanKind;
      aColumn: integer; aRow: double; const aInputs: TRawUtf8DynArray);
  end;

procedure TPlanBuilder.Add(const aMode, aLabel: RawUtf8; aKind: TPlanKind;
  aColumn: integer; aRow: double; const aInputs: TRawUtf8DynArray);
var
  n: PtrInt;
begin
  n := length(Nodes);
  SetLength(Nodes, n + 1);
  with Nodes[n] do
  begin
    Mode := aMode;
    RunLabel := aLabel;
    if aMode = '' then
      Name := aLabel
    else
      Name := Join([aMode, '/', aLabel]);
    Kind := aKind;
    Column := aColumn;
    Row := aRow;
    Inputs := aInputs;
  end;
end;

function One(const aName: RawUtf8): TRawUtf8DynArray;
begin
  result := nil;
  SetLength(result, 1);
  result[0] := aName;
end;

procedure AddTail(var aPlan: TPlanBuilder; const aMode: RawUtf8;
  aColumn: integer; aRow: double; aK: integer;
  const aFinals: TRawUtf8DynArray);
var
  from: TRawUtf8DynArray;
begin
  from := aFinals;
  if aK > 1 then
  begin
    aPlan.Add(aMode, 'select', pkSelect, aColumn, aRow, from);
    from := One(aMode + '/select');
    inc(aColumn);
  end;
  aPlan.Add(aMode, 'experience', pkExperience, aColumn, aRow, from);
  aPlan.Add(aMode, 'judge', pkJudge, aColumn + 1, aRow, from);
end;

function TaskPlan(aK: integer; aModes: THarnessModes): TPlanNodeDynArray;
var
  plan: TPlanBuilder;
  i, top: integer;
  rows: double;
  pool, finals, prev: TRawUtf8DynArray;
  n: RawUtf8;
begin
  if aK < 1 then
    aK := 1;
  plan.Nodes := nil;
  rows := 0;
  if hmParallel in aModes then
    rows := rows + 2 * aK;
  if hmSequential in aModes then
    rows := rows + 2;
  plan.Add('', 'base', pkBase, 0, (rows - 1) / 2, nil);
  top := 0;
  if hmParallel in aModes then
  begin
    pool := nil;
    finals := nil;
    for i := 1 to aK do
    begin
      n := UInt32ToUtf8(i);
      plan.Add('agg', 'inv' + n, pkPropose, 1, 2 * (i - 1), One('base'));
      plan.Add('agg', 'dom' + n, pkPropose, 1, 2 * (i - 1) + 1, One('base'));
      AddRawUtf8(pool, 'agg/inv' + n);
      AddRawUtf8(pool, 'agg/dom' + n);
    end;
    for i := 1 to aK do
    begin
      n := UInt32ToUtf8(i);
      plan.Add('agg', 'agg' + n, pkCompose, 2, 2 * (i - 1) + 0.5, pool);
      AddRawUtf8(finals, 'agg/agg' + n);
    end;
    AddTail(plan, 'agg', 3, aK - 0.5, aK, finals);
    top := 2 * aK;
  end;
  if hmSequential in aModes then
  begin
    finals := nil;
    prev := One('base');
    for i := 1 to aK do
    begin
      n := UInt32ToUtf8(i);
      plan.Add('seq', 'inv' + n, pkPropose, 2 * i - 1, top, prev);
      plan.Add('seq', 'dom' + n, pkPropose, 2 * i - 1, top + 1, prev);
      pool := One('seq/inv' + n);
      AddRawUtf8(pool, 'seq/dom' + n);
      plan.Add('seq', 'c' + n, pkCompose, 2 * i, top + 0.5, pool);
      prev := One('seq/c' + n);
      AddRawUtf8(finals, 'seq/c' + n);
    end;
    AddTail(plan, 'seq', 2 * aK + 1, top + 0.5, aK, finals);
  end;
  result := plan.Nodes;
end;

procedure ParseStepKey(const aFlowName, aKey: RawUtf8;
  out aTask, aNode: RawUtf8; out aPart: TStepPart);
var
  i: PtrInt;
  mode, rest: RawUtf8;
begin
  aPart := spSession;
  i := PosExChar('/', aFlowName);
  aTask := copy(aFlowName, i + 1, maxInt);
  if EndWith(aTask, '/JUDGE') then
  begin
    SetLength(aTask, length(aTask) - 6);
    aNode := aKey + '/judge';
    exit;
  end;
  i := PosExChar('/', aKey);
  if i = 0 then
  begin
    aNode := aKey;
    if IdemPChar(pointer(aKey), 'BASE') then
    begin
      aNode := 'base';
      aPart := spRollout;
    end;
    exit;
  end;
  mode := copy(aKey, 1, i - 1);
  rest := copy(aKey, i + 1, maxInt);
  if IdemPChar(pointer(rest), 'RUN/') then
  begin
    aPart := spRollout;
    delete(rest, 1, 4);
  end
  else
  begin
    i := PosExChar('.', rest);
    if i > 0 then
      SetLength(rest, i - 1);
  end;
  aNode := Join([mode, '/', rest]);
end;

function Between(const aText, aTag: RawUtf8): RawUtf8;
var
  i, j: PtrInt;
begin
  result := '';
  i := PosEx('<' + aTag + '>', aText);
  if i = 0 then
    exit;
  inc(i, length(aTag) + 2);
  j := PosEx('</' + aTag + '>', aText, i);
  if j = 0 then
    j := length(aText) + 1;
  result := TrimU(copy(aText, i, j - i));
end;

function StepInfoOf(const aFlowName: RawUtf8; aStep: TOrmFlowStep): TStepInfo;
var
  d: PDocVariantData;
  text: RawUtf8;
begin
  Finalize(result);
  FillCharFast(result, SizeOf(result), 0);
  ParseStepKey(aFlowName, aStep.Key, result.Task, result.Node, result.Part);
  result.Space := copy(aFlowName, 1, PosExChar('/', aFlowName) - 1);
  result.Flow := aStep.Flow;
  result.Key := aStep.Key;
  result.State := aStep.State;
  result.Attempt := aStep.Attempt;
  result.Usd := aStep.Usd;
  result.Priced := aStep.Priced;
  result.Session := aStep.Session;
  result.StartedAt := aStep.StartedAt;
  result.ElapsedMs := aStep.ElapsedMs;
  result.Error := aStep.Error;
  if aStep.State <> fsCompleted then
    exit;
  d := _Safe(aStep.Output);
  if d^.GetValueIndex('criteria') >= 0 then
    FormatUtf8('% of % criteria', [d^.I['passed'], d^.I['criteria']], result.Note)
  else if d^.GetValueIndex('delivered') >= 0 then
  begin
    if d^.B['delivered'] then
      result.Note := 'delivered'
    else
      result.Note := 'nothing delivered';
    result.Tree := d^.U['files'];
  end
  else
  begin
    text := d^.U['text'];
    result.Note := Between(text, 'notes');
    if result.Note = '' then
      result.Note := Between(text, 'why');
    if result.Note = '' then
      result.Note := d^.U['error'];
    result.Tree := d^.U['harness'];
  end;
end;

function JournalSteps(aDatabase: THarnessDatabase): TStepInfoDynArray;
var
  flow: TOrmFlow;
  steps: TOrmFlowStepObjArray;
  first, n, i, j: PtrInt;
  info: TStepInfo;
begin
  result := nil;
  n := 0;
  flow := TOrmFlow.CreateAndFillPrepare(aDatabase.Orm, '', []);
  try
    while flow.FillOne do
    begin
      first := n;
      steps := aDatabase.Flows.Steps(flow.IDValue);
      try
        for i := 0 to high(steps) do
        begin
          info := StepInfoOf(flow.Name, steps[i]);
          j := first;
          while (j < n) and
                (result[j].Key <> info.Key) do
            inc(j);
          if j = n then
          begin
            if n = length(result) then
              SetLength(result, NextGrow(n));
            inc(n);
          end;
          result[j] := info;
        end;
      finally
        ObjArrayClear(steps);
      end;
    end;
  finally
    flow.Free;
  end;
  SetLength(result, n);
end;

function SessionList(aDatabase: THarnessDatabase): TSessionInfoDynArray;
var
  s: TOrmAgentSession;
  n: PtrInt;
begin
  result := nil;
  n := 0;
  s := TOrmAgentSession.CreateAndFillPrepare(aDatabase.Orm, '', [],
    'RowID,ParentSession,Agent,Model,Stop,Error,Turns,PromptTokens,' +
    'CompletionTokens,Usd,Priced,StartedAt,ElapsedMs');
  try
    while s.FillOne do
    begin
      if n = length(result) then
        SetLength(result, NextGrow(n));
      with result[n] do
      begin
        ID := s.IDValue;
        Parent := s.ParentSession;
        Agent := s.Agent;
        Model := s.Model;
        Error := s.Error;
        Stop := s.Stop;
        Turns := s.Turns;
        PromptTokens := s.PromptTokens;
        CompletionTokens := s.CompletionTokens;
        ElapsedMs := s.ElapsedMs;
        Usd := s.Usd;
        Priced := s.Priced;
        StartedAt := s.StartedAt;
      end;
      inc(n);
    end;
  finally
    s.Free;
  end;
  SetLength(result, n);
end;

function TreeToVariant(aTree: TFileTree): variant;
var
  doc: TDocVariantData;
  i: PtrInt;
begin
  doc.InitFast(dvObject);
  if aTree <> nil then
    for i := 0 to aTree.Count - 1 do
      doc.AddValue(aTree[i]^.Path, RawUtf8ToVariant(FileText(aTree[i]^.Content)));
  result := variant(doc);
end;

end.
