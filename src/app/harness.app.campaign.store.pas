/// what a campaign keeps while it runs, and nowhere else
// - part of the mormot2-graphs project
unit harness.app.campaign.store;

{
  *****************************************************************************

    The improvement loop writes its steps in a journal and its files in a
    store. A campaign has its own ones, in memory: nothing of it is resumed,
    nothing of another campaign is read, and nothing is left once it ended.

    - TCampaignTrees: the ITreeRepository of one campaign
    - TCampaignFlows: the IFlowRepository of one campaign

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
  mormot.crypt.core,
  mormot.orm.core,
  harness.dom.tree,
  harness.dom.store,
  harness.dom.flow;

type
  /// the files of one campaign, addressed by their SHA-256
  TCampaignTrees = class(TInterfacedObject, ITreeRepository)
  protected
    fSafe: TOSLightLock;
    fBlobHash, fTreeHash, fTreeFiles: TRawUtf8DynArray;
    fBlob: TRawByteStringDynArray;
  public
    constructor Create;
    destructor Destroy; override;
    // ITreeRepository methods
    function SaveBlob(const aContent: RawByteString): RawUtf8;
    function LoadBlob(const aHash: RawUtf8; out aContent: RawByteString): boolean;
    function SaveTree(aTree: TFileTree): RawUtf8;
    function LoadTree(const aHash: RawUtf8; aTree: TFileTree): boolean;
    function BlobCount: Int64;
  end;

  /// one attempt of a step, as TCampaignFlows keeps it
  TCampaignStep = record
    Flow: TID;
    Key, Fingerprint, Error, ErrorKind: RawUtf8;
    State: TFlowState;
    Attempt, ErrorStatus: integer;
    Output: variant;
    Usd: double;
    Priced: boolean;
    Session: TID;
    StartedAt: TUnixMSTime;
    ElapsedMs: Int64;
  end;

  /// the journal of one campaign
  TCampaignFlows = class(TInterfacedObject, IFlowRepository)
  protected
    fSafe: TOSLightLock;
    fNames: TRawUtf8DynArray;
    fSteps: array of TCampaignStep;
  public
    constructor Create;
    destructor Destroy; override;
    // IFlowRepository methods
    function Open(const aName: RawUtf8): TID;
    procedure Save(aStep: TOrmFlowStep);
    function FindCompleted(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aStep: TOrmFlowStep): boolean;
    function InterruptedSince(aFlow: TID; const aKey, aFingerprint: RawUtf8;
      aBefore: TID): Int64;
    function Steps(aFlow: TID): TOrmFlowStepObjArray;
    function Spent(aFlow: TID): double;
  end;


implementation

const
  /// length of a SHA-256 as text
  HASH_CHARS = 64;

{ TCampaignTrees }

constructor TCampaignTrees.Create;
begin
  inherited Create;
  fSafe.Init;
end;

destructor TCampaignTrees.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

function TCampaignTrees.SaveBlob(const aContent: RawByteString): RawUtf8;
var
  n: PtrInt;
begin
  result := Sha256(aContent);
  fSafe.Lock;
  try
    if FindRawUtf8(fBlobHash, result) >= 0 then
      exit;
    n := length(fBlob);
    SetLength(fBlob, n + 1);
    fBlob[n] := aContent;
    AddRawUtf8(fBlobHash, result);
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignTrees.LoadBlob(const aHash: RawUtf8;
  out aContent: RawByteString): boolean;
var
  i: PtrInt;
begin
  fSafe.Lock;
  try
    i := FindRawUtf8(fBlobHash, aHash);
    result := i >= 0;
    if result then
      aContent := fBlob[i];
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignTrees.SaveTree(aTree: TFileTree): RawUtf8;
var
  files: RawUtf8;
  i: PtrInt;
begin
  // one 'hash path' line per file, in the order of the tree
  files := '';
  for i := 0 to aTree.Count - 1 do
    Append(files, [SaveBlob(aTree[i]^.Content), ' ', aTree[i]^.Path, #10]);
  result := Sha256(files);
  fSafe.Lock;
  try
    if FindRawUtf8(fTreeHash, result) >= 0 then
      exit;
    AddRawUtf8(fTreeHash, result);
    AddRawUtf8(fTreeFiles, files);
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignTrees.LoadTree(const aHash: RawUtf8; aTree: TFileTree): boolean;
var
  files: RawUtf8;
  lines: TRawUtf8DynArray;
  content: RawByteString;
  i: PtrInt;
begin
  fSafe.Lock;
  try
    i := FindRawUtf8(fTreeHash, aHash);
    result := i >= 0;
    if result then
      files := fTreeFiles[i];
  finally
    fSafe.UnLock;
  end;
  if not result then
    exit;
  aTree.Clear;
  lines := nil;
  CsvToRawUtf8DynArray(pointer(files), lines, #10);
  for i := 0 to high(lines) do
  begin
    if length(lines[i]) < HASH_CHARS + 2 then
      continue;
    if not LoadBlob(copy(lines[i], 1, HASH_CHARS), content) then
      EHarnessStore.RaiseUtf8('%: a file of tree % is missing', [self, aHash]);
    aTree.Write(copy(lines[i], HASH_CHARS + 2, maxInt), content);
  end;
end;

function TCampaignTrees.BlobCount: Int64;
begin
  fSafe.Lock;
  try
    result := length(fBlob);
  finally
    fSafe.UnLock;
  end;
end;


{ TCampaignFlows }

constructor TCampaignFlows.Create;
begin
  inherited Create;
  fSafe.Init;
end;

destructor TCampaignFlows.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

procedure ToRow(aStep: TOrmFlowStep; var aRow: TCampaignStep);
begin
  aRow.Flow := aStep.Flow;
  aRow.Key := aStep.Key;
  aRow.Fingerprint := aStep.Fingerprint;
  aRow.Error := aStep.Error;
  aRow.ErrorKind := aStep.ErrorKind;
  aRow.State := aStep.State;
  aRow.Attempt := aStep.Attempt;
  aRow.ErrorStatus := aStep.ErrorStatus;
  aRow.Output := aStep.Output;
  aRow.Usd := aStep.Usd;
  aRow.Priced := aStep.Priced;
  aRow.Session := aStep.Session;
  aRow.StartedAt := aStep.StartedAt;
  aRow.ElapsedMs := aStep.ElapsedMs;
end;

procedure FromRow(const aRow: TCampaignStep; aID: TID; aStep: TOrmFlowStep);
begin
  aStep.IDValue := aID;
  aStep.Flow := aRow.Flow;
  aStep.Key := aRow.Key;
  aStep.Fingerprint := aRow.Fingerprint;
  aStep.Error := aRow.Error;
  aStep.ErrorKind := aRow.ErrorKind;
  aStep.State := aRow.State;
  aStep.Attempt := aRow.Attempt;
  aStep.ErrorStatus := aRow.ErrorStatus;
  aStep.Output := aRow.Output;
  aStep.Usd := aRow.Usd;
  aStep.Priced := aRow.Priced;
  aStep.Session := aRow.Session;
  aStep.StartedAt := aRow.StartedAt;
  aStep.ElapsedMs := aRow.ElapsedMs;
end;

function TCampaignFlows.Open(const aName: RawUtf8): TID;
var
  i: PtrInt;
begin
  fSafe.Lock;
  try
    i := FindRawUtf8(fNames, aName);
    if i < 0 then
      i := AddRawUtf8(fNames, aName);
    result := i + 1;
    // what ran when this flow was left will never end
    for i := 0 to high(fSteps) do
      if (fSteps[i].Flow = result) and
         (fSteps[i].State = fsRunning) then
        fSteps[i].State := fsInterrupted;
  finally
    fSafe.UnLock;
  end;
end;

procedure TCampaignFlows.Save(aStep: TOrmFlowStep);
var
  n: PtrInt;
begin
  fSafe.Lock;
  try
    n := PtrInt(aStep.IDValue) - 1;
    if n < 0 then
    begin
      n := length(fSteps);
      SetLength(fSteps, n + 1);
      aStep.IDValue := n + 1;
    end
    else if n > high(fSteps) then
      EHarnessStore.RaiseUtf8('%: unknown step %', [self, aStep.IDValue]);
    ToRow(aStep, fSteps[n]);
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignFlows.FindCompleted(aFlow: TID;
  const aKey, aFingerprint: RawUtf8; aStep: TOrmFlowStep): boolean;
var
  i: PtrInt;
begin
  result := false;
  fSafe.Lock;
  try
    for i := high(fSteps) downto 0 do
      with fSteps[i] do
        if (Flow = aFlow) and
           (State = fsCompleted) and
           (Key = aKey) and
           (Fingerprint = aFingerprint) then
        begin
          FromRow(fSteps[i], i + 1, aStep);
          result := true;
          exit;
        end;
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignFlows.InterruptedSince(aFlow: TID;
  const aKey, aFingerprint: RawUtf8; aBefore: TID): Int64;
begin
  // the process which left a step left this journal too
  result := 0;
end;

function TCampaignFlows.Steps(aFlow: TID): TOrmFlowStepObjArray;
var
  i: PtrInt;
  step: TOrmFlowStep;
begin
  result := nil;
  fSafe.Lock;
  try
    for i := 0 to high(fSteps) do
      if fSteps[i].Flow = aFlow then
      begin
        step := TOrmFlowStep.Create;
        FromRow(fSteps[i], i + 1, step);
        ObjArrayAdd(result, step);
      end;
  finally
    fSafe.UnLock;
  end;
end;

function TCampaignFlows.Spent(aFlow: TID): double;
var
  i: PtrInt;
begin
  result := 0;
  fSafe.Lock;
  try
    for i := 0 to high(fSteps) do
      if fSteps[i].Flow = aFlow then
        result := result + fSteps[i].Usd;
  finally
    fSafe.UnLock;
  end;
end;

end.
