/// the stored conversations via the mORMot ORM
// - part of the mormot2-graphs project
unit harness.infra.store.conversation;

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.json,
  mormot.db.core,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.store,
  harness.dom.graph.value,
  harness.dom.conversation;

const
  /// a request is stored once in its conversation, whoever writes: the store
  // itself refuses the second one
  // - as it is written: the collation of a text column would fold its case
  CONVERSATION_REQUEST_ONCE = 'create unique index if not exists ' +
    'ConversationItemRequest on ConversationItem(Conversation, ' +
    'Request collate binary) where Request<>''''';

type
  /// IConversationStore over any IRestOrm storage
  // - one per database: its lock is the one of every reader and writer
  // - the unique indexes of THarnessDatabase keep a sequence and a request
  // once, also for a writer which would not come through here
  TConversationStoreOrm = class(TInterfacedObject, IConversationStore)
  protected
    fOrm: IRestOrm;
    // one operation at a time: what Append reads before it writes is still
    // there when it is stored
    fLock: TOSLock;
    /// this owner has this conversation - to be called within the lock
    function Owns(const aOwner: RawUtf8; aId: Int64): boolean;
    /// the item a request stored - to be called within the lock
    function Find(aId: Int64; const aRequest: RawUtf8;
      aItem: TOrmConversationItem): boolean;
    /// one more item with what its header becomes, in one transaction
    // - to be called within the lock, once the stored revision is the one of
    // aRow
    procedure Write(aRow: TOrmConversation; aItem: TOrmConversationItem);
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    destructor Destroy; override;
    // IConversationStore methods
    procedure CreateConversation(aRow: TOrmConversation);
    function Load(const aOwner: RawUtf8; aId: Int64;
      aRow: TOrmConversation): boolean;
    function List(const aOwner: RawUtf8): TOrmConversationObjArray;
    function Read(const aOwner: RawUtf8; aId, aAfter: Int64;
      aLimit: integer): TOrmConversationItemObjArray;
    function Request(const aOwner: RawUtf8; aId: Int64;
      const aRequest: RawUtf8; aItem: TOrmConversationItem): boolean;
    procedure Append(aRow: TOrmConversation; aItem: TOrmConversationItem);
    procedure Interrupt;
  end;


implementation

const
  /// all an item ever writes of its conversation
  // - its owner and what it talks to never change
  HEADER_WRITTEN = 'Revision,State,Turn';


{ TConversationStoreOrm }

constructor TConversationStoreOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fLock.Init;
  fOrm := aOrm;
end;

destructor TConversationStoreOrm.Destroy;
begin
  fLock.Done;
  inherited Destroy;
end;

function TConversationStoreOrm.Owns(const aOwner: RawUtf8;
  aId: Int64): boolean;
begin
  // compared here: a text compares in the store as its collation says, and
  // two users are never one
  result := (aOwner <> '') and
            (aId > 0) and
            (fOrm.OneFieldValue(TOrmConversation, 'Owner', 'RowID=?', [],
               [aId]) = aOwner);
end;

function TConversationStoreOrm.Find(aId: Int64; const aRequest: RawUtf8;
  aItem: TOrmConversationItem): boolean;
begin
  result := (aRequest <> '') and
            fOrm.Retrieve('Conversation=? and Request=? collate binary', [],
              [aId, aRequest], aItem) and
            (aItem.Conversation = aId) and
            (aItem.Request = aRequest);
end;

procedure TConversationStoreOrm.Write(aRow: TOrmConversation;
  aItem: TOrmConversationItem);
var
  batch: TRestBatch;
  ids: TIDDynArray;
  before: Int64;
  ok: boolean;
begin
  before := aRow.Revision;
  aItem.IDValue := 0;
  aItem.Conversation := aRow.IDValue;
  aItem.Seq := before + 1;
  aItem.Turn := aRow.Turn;
  aRow.Revision := aItem.Seq;
  ids := nil;
  // a batch is one transaction, which waits for the ones of the other threads
  batch := TRestBatch.Create(fOrm, nil, 1000,
    [boExtendedJson, boRollbackOnError]);
  try
    try
      // first: a sequence or a request which is already there stores nothing
      batch.Add(aItem, {senddata=}true);
      batch.Update(aRow, HEADER_WRITTEN);
      ok := (fOrm.BatchSend(batch, ids) = HTTP_SUCCESS) and
            (length(ids) > 0) and
            (ids[0] > 0);
    except
      ok := false;
    end;
  finally
    batch.Free;
  end;
  if not ok then
  begin
    // aRow is what is stored again, for who tries once more
    aRow.Revision := before;
    EHarnessStore.RaiseUtf8('%: an item of the conversation % could not ' +
      'be stored', [self, aRow.IDValue]);
  end;
  aItem.IDValue := ids[0];
end;

procedure TConversationStoreOrm.CreateConversation(aRow: TOrmConversation);
begin
  if aRow.Owner = '' then
    EGraph.RaiseUtf8('A conversation needs the user it belongs to', []);
  aRow.IDValue := 0;
  aRow.Revision := 0;
  aRow.Turn := 0;
  aRow.State := CONVERSATION_IDLE;
  fLock.Lock;
  try
    if fOrm.Add(aRow, {senddata=}true) = 0 then
      EHarnessStore.RaiseUtf8('%: a conversation could not be stored', [self]);
  finally
    fLock.UnLock;
  end;
end;

function TConversationStoreOrm.Load(const aOwner: RawUtf8; aId: Int64;
  aRow: TOrmConversation): boolean;
begin
  fLock.Lock;
  try
    result := Owns(aOwner, aId) and
              fOrm.Retrieve(aId, aRow) and
              (aRow.Owner = aOwner);
  finally
    fLock.UnLock;
  end;
  if result then
    exit;
  // nothing of the conversation of another user
  aRow.ClearProperties;
  aRow.IDValue := 0;
end;

function TConversationStoreOrm.List(
  const aOwner: RawUtf8): TOrmConversationObjArray;
var
  i, n: PtrInt;
begin
  result := nil;
  if aOwner = '' then
    exit;
  fLock.Lock;
  try
    fOrm.RetrieveListObjArray(result, TOrmConversation,
      'Owner=? order by RowID', [aOwner]);
  finally
    fLock.UnLock;
  end;
  // as Owns: nothing of another user, whatever the store gave
  n := 0;
  for i := 0 to high(result) do
    if result[i].Owner = aOwner then
    begin
      result[n] := result[i];
      inc(n);
    end
    else
      result[i].Free;
  SetLength(result, n);
end;

function TConversationStoreOrm.Read(const aOwner: RawUtf8; aId, aAfter: Int64;
  aLimit: integer): TOrmConversationItemObjArray;
begin
  result := nil;
  if aLimit <= 0 then
    aLimit := -1; // no limit for SQLite3
  fLock.Lock;
  try
    if Owns(aOwner, aId) then
      fOrm.RetrieveListObjArray(result, TOrmConversationItem,
        'Conversation=? and Seq>? order by Seq limit ?',
        [aId, aAfter, aLimit]);
  finally
    fLock.UnLock;
  end;
end;

function TConversationStoreOrm.Request(const aOwner: RawUtf8; aId: Int64;
  const aRequest: RawUtf8; aItem: TOrmConversationItem): boolean;
begin
  fLock.Lock;
  try
    result := (aRequest <> '') and
              Owns(aOwner, aId) and
              Find(aId, aRequest, aItem);
  finally
    fLock.UnLock;
  end;
end;

procedure TConversationStoreOrm.Append(aRow: TOrmConversation;
  aItem: TOrmConversationItem);
var
  stored: TOrmConversation;
  same: TOrmConversationItem;
begin
  if aItem.Kind = '' then
    EGraph.RaiseUtf8('An item of a conversation needs its kind', []);
  if aRow.State = '' then
    EGraph.RaiseUtf8('A conversation needs its state', []);
  same := nil;
  stored := TOrmConversation.Create;
  fLock.Lock;
  try
    // one message for what is not there and for what is the one of another
    if (aRow.Owner = '') or
       (aRow.IDValue <= 0) or
       not fOrm.Retrieve(aRow.IDValue, stored) or
       (stored.Owner <> aRow.Owner) then
      EGraph.RaiseUtf8('The conversation % is unknown', [aRow.IDValue]);
    if stored.Revision <> aRow.Revision then
      EGraph.RaiseUtf8('The conversation % changed since it was read: ' +
        'read it again', [aRow.IDValue]);
    if aRow.Turn < stored.Turn then
      EGraph.RaiseUtf8('The turn of the conversation % never goes back',
        [aRow.IDValue]);
    if aItem.Request <> '' then
    begin
      same := TOrmConversationItem.Create;
      if Find(aRow.IDValue, aItem.Request, same) then
        EGraph.RaiseUtf8('This request was already stored in the ' +
          'conversation %', [aRow.IDValue]);
    end;
    Write(aRow, aItem);
  finally
    fLock.UnLock;
    stored.Free;
    same.Free;
  end;
end;

procedure TConversationStoreOrm.Interrupt;
var
  running: TOrmConversationObjArray;
  item: TOrmConversationItem;
  failed: integer;
  i: PtrInt;
begin
  running := nil;
  failed := 0;
  fLock.Lock;
  try
    // of every user: the whole rows, which are read within the lock and so
    // have their last revision
    fOrm.RetrieveListObjArray(running, TOrmConversation, 'State=?',
      [CONVERSATION_RUNNING]);
    for i := 0 to high(running) do
      if running[i].State = CONVERSATION_RUNNING then
      begin
        item := TOrmConversationItem.Create;
        try
          // in the turn which stopped, and with no request: it answers none
          item.Kind := ITEM_RUN_INTERRUPTED;
          running[i].State := CONVERSATION_IDLE;
          try
            Write(running[i], item);
          except
            // the others are not left running for this one
            inc(failed);
          end;
        finally
          item.Free;
        end;
      end;
  finally
    fLock.UnLock;
    ObjArrayClear(running);
  end;
  if failed <> 0 then
    EHarnessStore.RaiseUtf8('%: % running conversations could not be ' +
      'interrupted', [self, failed]);
end;

end.
