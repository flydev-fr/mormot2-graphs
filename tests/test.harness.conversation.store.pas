/// regression tests for the stored conversations
unit test.harness.conversation.store;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.data,
  mormot.core.test,
  mormot.orm.core,
  harness.dom.store,
  harness.dom.graph.value,
  harness.dom.agent.version,
  harness.dom.conversation,
  harness.infra.store.orm;

type
  TTestConversationStore = class(TSynTestCase)
  protected
    function Open(const aStore: IConversationStore;
      const aUser, aName: RawUtf8): TOrmConversation;
    /// append one item, aRow becoming what the conversation then is
    procedure Say(const aStore: IConversationStore; aRow: TOrmConversation;
      const aKind, aRequest, aState: RawUtf8; aTurn: Int64;
      const aText: RawUtf8 = '');
    /// the same, which has to be refused as what the caller did wrong
    procedure Refused(const aStore: IConversationStore; aRow: TOrmConversation;
      const aKind, aRequest: RawUtf8; const aMsg: string);
    function Count(const aStore: IConversationStore; const aOwner: RawUtf8;
      aId: Int64): integer;
  published
    procedure Restart;
    procedure Isolation;
    procedure Duplicates;
    procedure Interruption;
    procedure Rollback;
  end;

implementation

{ TTestConversationStore }

function TTestConversationStore.Open(const aStore: IConversationStore;
  const aUser, aName: RawUtf8): TOrmConversation;
begin
  result := TOrmConversation.Create;
  result.Owner := AgentRunScope(aUser);
  result.Kind := 'agent';
  result.Name := aName;
  result.Entry := 'helper';
  result.Version := 3;
  // what a caller sets of these is not kept
  result.Revision := 7;
  result.Turn := 7;
  result.State := CONVERSATION_RUNNING;
  aStore.CreateConversation(result);
end;

procedure TTestConversationStore.Say(const aStore: IConversationStore;
  aRow: TOrmConversation; const aKind, aRequest, aState: RawUtf8;
  aTurn: Int64; const aText: RawUtf8);
var
  item: TOrmConversationItem;
begin
  item := TOrmConversationItem.Create;
  try
    item.Kind := aKind;
    item.Request := aRequest;
    item.AgentId := 'helper';
    item.Payload := _ObjFast(['text', aText]);
    aRow.State := aState;
    aRow.Turn := aTurn;
    aStore.Append(aRow, item);
  finally
    item.Free;
  end;
end;

procedure TTestConversationStore.Refused(const aStore: IConversationStore;
  aRow: TOrmConversation; const aKind, aRequest: RawUtf8; const aMsg: string);
var
  revision: Int64;
begin
  revision := aRow.Revision;
  try
    Say(aStore, aRow, aKind, aRequest, aRow.State, aRow.Turn);
    Check(false, aMsg);
  except
    on E: Exception do
      Check(E.ClassType = EGraph, aMsg);
  end;
  CheckEqual(aRow.Revision, revision, aMsg);
end;

function TTestConversationStore.Count(const aStore: IConversationStore;
  const aOwner: RawUtf8; aId: Int64): integer;
var
  items: TOrmConversationItemObjArray;
begin
  items := aStore.Read(aOwner, aId, 0, 0);
  result := length(items);
  ObjArrayClear(items);
end;

procedure TTestConversationStore.Restart;
var
  db: THarnessDatabase;
  store: IConversationStore;
  row, back: TOrmConversation;
  item: TOrmConversationItem;
  items: TOrmConversationItemObjArray;
  list: TOrmConversationObjArray;
  fn: TFileName;
  owner, big: RawUtf8;
  id: Int64;
  i: PtrInt;
begin
  fn := TemporaryFileName;
  owner := AgentRunScope('Alice');
  big := RawUtf8OfChar('p', 300000) + '"\' + #10 + '{';
  back := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  row := nil;
  items := nil;
  list := nil;
  try
    db := THarnessDatabase.Create(fn);
    try
      store := db.Conversations;
      row := Open(store, 'Alice', 'first');
      id := row.IDValue;
      Check(id > 0, 'an id is assigned');
      CheckEqual(row.Revision, 0);
      CheckEqual(row.Turn, 0);
      CheckEqual(row.State, CONVERSATION_IDLE);
      Say(store, row, 'user.message', 'r1', CONVERSATION_RUNNING, 1, 'hello');
      CheckEqual(row.Revision, 1);
      // what only the engine reads back may be large, and is any text
      item.Kind := 'model.turn';
      item.AgentId := 'helper';
      item.CallerAgentId := 'lead';
      item.ToolCallId := 'call_1';
      item.Protocol := big;
      item.Payload := _ObjFast(['text', 'hi', 'n', 1.5]);
      // what a caller sets of these is not kept
      item.Seq := 40;
      item.Turn := 40;
      item.Conversation := 40;
      store.Append(row, item);
      CheckEqual(row.Revision, 2);
      CheckEqual(item.Seq, 2);
      CheckEqual(item.Turn, 1);
      CheckEqual(item.Conversation, id);
      Check(item.IDValue > 0);
      Say(store, row, 'agent.message', '', CONVERSATION_IDLE, 1, 'done');
      store := nil;
    finally
      store := nil;
      db.Free;
    end;
    db := THarnessDatabase.Create(fn);
    try
      store := db.Conversations;
      Check(store.Load(owner, id, back));
      CheckEqual(back.IDValue, id);
      CheckEqual(back.Owner, owner);
      CheckEqual(back.Kind, 'agent');
      CheckEqual(back.Name, 'first');
      CheckEqual(back.Entry, 'helper');
      CheckEqual(back.Version, 3);
      CheckEqual(back.Revision, 3);
      CheckEqual(back.Turn, 1);
      CheckEqual(back.State, CONVERSATION_IDLE);
      Check(not store.Load(owner, id + 1, back), 'unknown');
      CheckEqual(back.IDValue, 0);
      Check(store.Load(owner, id, back));
      list := store.List(owner);
      if CheckEqual(length(list), 1) then
        CheckEqual(list[0].IDValue, id);
      items := store.Read(owner, id, 0, 0);
      if CheckEqual(length(items), 3) then
      begin
        for i := 0 to 2 do
        begin
          CheckEqual(items[i].Seq, i + 1, 'ascending');
          CheckEqual(items[i].Conversation, id);
          CheckEqual(items[i].Turn, 1);
        end;
        CheckEqual(items[0].Kind, 'user.message');
        CheckEqual(items[0].Request, 'r1');
        CheckEqual(_Safe(items[0].Payload)^.U['text'], 'hello');
        CheckEqual(items[1].Kind, 'model.turn');
        CheckEqual(items[1].AgentId, 'helper');
        CheckEqual(items[1].CallerAgentId, 'lead');
        CheckEqual(items[1].ToolCallId, 'call_1');
        Check(items[1].Protocol = big, 'a large opaque text');
        CheckEqual(_Safe(items[1].Payload)^.U['text'], 'hi');
        CheckSame(_Safe(items[1].Payload)^.D['n'], 1.5);
        CheckEqual(items[2].Kind, 'agent.message');
      end;
      ObjArrayClear(items);
      items := store.Read(owner, id, 1, 1);
      if CheckEqual(length(items), 1) then
        CheckEqual(items[0].Seq, 2, 'after a sequence, with a limit');
      ObjArrayClear(items);
      items := store.Read(owner, id, 3, 10);
      CheckEqual(length(items), 0, 'nothing after the last one');
      // the conversation goes on where it was
      Say(store, back, 'user.message', 'r2', CONVERSATION_RUNNING, 2, 'again');
      CheckEqual(back.Revision, 4);
      Check(store.Request(owner, id, 'r2', item));
      CheckEqual(item.Seq, 4);
      CheckEqual(item.Turn, 2);
      Check(store.Request(owner, id, 'r1', item), 'from before the restart');
      CheckEqual(item.Seq, 1);
      store := nil;
    finally
      store := nil;
      db.Free;
    end;
  finally
    ObjArrayClear(items);
    ObjArrayClear(list);
    item.Free;
    back.Free;
    row.Free;
    DeleteFile(fn);
  end;
end;

procedure TTestConversationStore.Isolation;
var
  db: THarnessDatabase;
  store: IConversationStore;
  a, a2, b, none, other: TOrmConversation;
  item: TOrmConversationItem;
  items: TOrmConversationItemObjArray;
  list: TOrmConversationObjArray;
  alice, bob: RawUtf8;
begin
  alice := AgentRunScope('Alice');
  bob := AgentRunScope('bob');
  db := THarnessDatabase.Create('');
  none := TOrmConversation.Create;
  other := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  a := nil;
  a2 := nil;
  b := nil;
  try
    store := db.Conversations;
    a := Open(store, 'Alice', 'one');
    a2 := Open(store, 'ALICE', 'two');
    b := Open(store, 'bob', 'one');
    Say(store, a, 'user.message', 'r1', CONVERSATION_IDLE, 1, 'of alice');
    Say(store, b, 'user.message', 'r1', CONVERSATION_IDLE, 1, 'of bob');
    // a user has its conversations, whatever the case of its name
    list := store.List(AgentRunScope('aLiCe'));
    if CheckEqual(length(list), 2) then
    begin
      CheckEqual(list[0].IDValue, a.IDValue);
      CheckEqual(list[1].IDValue, a2.IDValue);
    end;
    ObjArrayClear(list);
    list := store.List(bob);
    if CheckEqual(length(list), 1) then
      CheckEqual(list[0].IDValue, b.IDValue);
    ObjArrayClear(list);
    list := store.List(AgentRunScope('carol'));
    CheckEqual(length(list), 0);
    list := store.List('');
    CheckEqual(length(list), 0, 'no owner has nothing');
    // the one of another user is as one which is not there
    Check(not store.Load(bob, a.IDValue, other));
    CheckEqual(other.IDValue, 0, 'nothing of it is given');
    CheckEqual(other.Name, '');
    Check(not store.Load('', a.IDValue, other));
    Check(not store.Load(UpperCase(alice), a.IDValue, other),
      'a scope is compared as it is');
    Check(store.Load(alice, a.IDValue, other));
    items := store.Read(bob, a.IDValue, 0, 0);
    CheckEqual(length(items), 0);
    ObjArrayClear(items);
    Check(not store.Request(bob, a.IDValue, 'r1', item));
    Check(store.Request(bob, b.IDValue, 'r1', item));
    CheckEqual(_Safe(item.Payload)^.U['text'], 'of bob');
    // nor written by who says it is theirs
    other.Owner := bob;
    Refused(store, other, 'user.message', '', 'the conversation of another');
    CheckEqual(Count(store, alice, a.IDValue), 1);
    Check(store.Load(alice, a.IDValue, other));
    CheckEqual(other.Revision, 1);
    // nobody has what has no owner
    none.Kind := 'agent';
    try
      store.CreateConversation(none);
      Check(false, 'an owner is required');
    except
      on E: Exception do
        Check(E.ClassType = EGraph);
    end;
    CheckEqual(none.IDValue, 0);
    Refused(store, none, 'user.message', '', 'no conversation');
    CheckEqual(db.Orm.TableRowCount(TOrmConversation), 3);
    CheckEqual(db.Orm.TableRowCount(TOrmConversationItem), 2);
  finally
    store := nil;
    ObjArrayClear(items);
    ObjArrayClear(list);
    item.Free;
    other.Free;
    none.Free;
    b.Free;
    a2.Free;
    a.Free;
    db.Free;
  end;
end;

procedure TTestConversationStore.Duplicates;
var
  db: THarnessDatabase;
  store: IConversationStore;
  a, b, stale: TOrmConversation;
  item: TOrmConversationItem;
  alice: RawUtf8;
begin
  alice := AgentRunScope('alice');
  db := THarnessDatabase.Create('');
  stale := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  a := nil;
  b := nil;
  try
    store := db.Conversations;
    a := Open(store, 'alice', 'one');
    b := Open(store, 'alice', 'two');
    Check(not store.Request(alice, a.IDValue, 'r1', item), 'not yet');
    Say(store, a, 'user.message', 'r1', CONVERSATION_RUNNING, 1, 'once');
    Check(store.Request(alice, a.IDValue, 'r1', item));
    CheckEqual(item.Seq, 1);
    CheckEqual(_Safe(item.Payload)^.U['text'], 'once');
    // the same request again adds nothing: who sent it reads what it did
    Refused(store, a, 'user.message', 'r1', 'a request is stored once');
    CheckEqual(Count(store, alice, a.IDValue), 1);
    Check(store.Load(alice, a.IDValue, stale));
    CheckEqual(stale.Revision, 1);
    CheckEqual(stale.State, CONVERSATION_RUNNING);
    Check(store.Request(alice, a.IDValue, 'r1', item));
    CheckEqual(item.Seq, 1, 'still the first one');
    // a request is its exact text
    Check(not store.Request(alice, a.IDValue, 'R1', item));
    Say(store, a, 'user.message', 'R1', CONVERSATION_RUNNING, 1, 'upper');
    Check(store.Request(alice, a.IDValue, 'R1', item));
    CheckEqual(item.Seq, 2);
    Check(store.Request(alice, a.IDValue, 'r1', item));
    CheckEqual(item.Seq, 1);
    // and is the one of its conversation
    Check(not store.Request(alice, b.IDValue, 'r1', item));
    Say(store, b, 'user.message', 'r1', CONVERSATION_IDLE, 1, 'elsewhere');
    Check(store.Request(alice, b.IDValue, 'r1', item));
    CheckEqual(item.Conversation, b.IDValue);
    // what has no request is not one
    Say(store, a, 'agent.message', '', CONVERSATION_RUNNING, 1);
    Say(store, a, 'agent.message', '', CONVERSATION_IDLE, 1);
    Check(not store.Request(alice, a.IDValue, '', item));
    CheckEqual(a.Revision, 4);
    // who did not read the last item writes nothing over it
    CheckEqual(stale.Revision, 1);
    Refused(store, stale, 'user.message', 'r9', 'changed since it was read');
    Check(not store.Request(alice, a.IDValue, 'r9', item));
    CheckEqual(Count(store, alice, a.IDValue), 4);
    // nor does an item with no kind, nor a turn which goes back
    Refused(store, a, '', '', 'a kind is required');
    a.Turn := 0;
    Refused(store, a, 'user.message', '', 'a turn never goes back');
    CheckEqual(Count(store, alice, a.IDValue), 4);
    // the store itself keeps a request once, whoever writes
    item.IDValue := 0;
    item.Conversation := a.IDValue;
    item.Seq := 50;
    item.Kind := 'user.message';
    item.Request := 'r1';
    CheckEqual(db.Orm.Add(item, {senddata=}true), 0, 'unique by index');
    item.Request := '';
    item.Seq := 1;
    CheckEqual(db.Orm.Add(item, {senddata=}true), 0, 'a sequence is given once');
  finally
    store := nil;
    item.Free;
    stale.Free;
    b.Free;
    a.Free;
    db.Free;
  end;
end;

procedure TTestConversationStore.Interruption;
var
  db: THarnessDatabase;
  store: IConversationStore;
  running, idle, other, back: TOrmConversation;
  items: TOrmConversationItemObjArray;
  fn: TFileName;
  alice, bob: RawUtf8;
begin
  fn := TemporaryFileName;
  alice := AgentRunScope('alice');
  bob := AgentRunScope('bob');
  back := TOrmConversation.Create;
  running := nil;
  idle := nil;
  other := nil;
  items := nil;
  try
    db := THarnessDatabase.Create(fn);
    try
      store := db.Conversations;
      running := Open(store, 'alice', 'running');
      idle := Open(store, 'alice', 'idle');
      other := Open(store, 'bob', 'running');
      Say(store, running, 'user.message', 'r1', CONVERSATION_RUNNING, 1, 'go');
      Say(store, running, 'tool.call', '', CONVERSATION_RUNNING, 1);
      Say(store, idle, 'user.message', 'r1', CONVERSATION_RUNNING, 1, 'go');
      Say(store, idle, 'agent.message', '', CONVERSATION_IDLE, 1, 'done');
      Say(store, other, 'user.message', 'r1', CONVERSATION_RUNNING, 4, 'go');
      store := nil;
    finally
      store := nil;
      db.Free; // the process stops while two of them run
    end;
    db := THarnessDatabase.Create(fn);
    try
      store := db.Conversations;
      Check(store.Load(alice, running.IDValue, back));
      CheckEqual(back.State, CONVERSATION_RUNNING, 'opening changes nothing');
      store.Interrupt;
      Check(store.Load(alice, running.IDValue, back));
      CheckEqual(back.State, CONVERSATION_IDLE);
      CheckEqual(back.Revision, 3);
      CheckEqual(back.Turn, 1, 'the turn which stopped');
      items := store.Read(alice, running.IDValue, 0, 0);
      if CheckEqual(length(items), 3) then
      begin
        CheckEqual(items[1].Kind, 'tool.call', 'what was done is kept');
        CheckEqual(items[2].Kind, ITEM_RUN_INTERRUPTED);
        CheckEqual(items[2].Seq, 3);
        CheckEqual(items[2].Turn, 1);
        CheckEqual(items[2].Request, '');
      end;
      ObjArrayClear(items);
      Check(store.Load(bob, other.IDValue, back));
      CheckEqual(back.State, CONVERSATION_IDLE, 'of every user');
      CheckEqual(back.Revision, 2);
      CheckEqual(back.Turn, 4);
      Check(store.Load(alice, idle.IDValue, back));
      CheckEqual(back.State, CONVERSATION_IDLE);
      CheckEqual(back.Revision, 2, 'an idle one has nothing more');
      // once: nothing is interrupted twice
      store.Interrupt;
      CheckEqual(db.Orm.TableRowCount(TOrmConversationItem), 7);
      // the request which was interrupted is still known, and the user goes on
      Check(store.Load(alice, running.IDValue, back));
      Refused(store, back, 'user.message', 'r1', 'not run again');
      Say(store, back, 'user.message', 'r2', CONVERSATION_RUNNING, 2, 'again');
      CheckEqual(back.Revision, 4);
      store := nil;
    finally
      store := nil;
      db.Free;
    end;
    // and what the other process wrote is stored
    db := THarnessDatabase.Create(fn);
    try
      Check(db.Conversations.Load(alice, running.IDValue, back));
      CheckEqual(back.Revision, 4);
      CheckEqual(back.State, CONVERSATION_RUNNING);
      CheckEqual(back.Turn, 2);
    finally
      db.Free;
    end;
  finally
    ObjArrayClear(items);
    back.Free;
    other.Free;
    idle.Free;
    running.Free;
    DeleteFile(fn);
  end;
end;

procedure TTestConversationStore.Rollback;
var
  db: THarnessDatabase;
  store: IConversationStore;
  row, back: TOrmConversation;
  item, stray: TOrmConversationItem;
  alice: RawUtf8;
begin
  alice := AgentRunScope('alice');
  db := THarnessDatabase.Create('');
  back := TOrmConversation.Create;
  item := TOrmConversationItem.Create;
  stray := TOrmConversationItem.Create;
  row := nil;
  try
    store := db.Conversations;
    row := Open(store, 'alice', 'one');
    Say(store, row, 'user.message', 'r1', CONVERSATION_IDLE, 1, 'kept');
    // another writer took the next sequence, with no word to the header
    stray.Conversation := row.IDValue;
    stray.Seq := 2;
    stray.Turn := 1;
    stray.Kind := 'stray';
    Check(db.Orm.Add(stray, {senddata=}true) <> 0);
    // the item can not be stored: the header is not changed either
    item.Kind := 'user.message';
    item.Request := 'r2';
    row.State := CONVERSATION_RUNNING;
    row.Turn := 5;
    try
      store.Append(row, item);
      Check(false, 'should raise');
    except
      on E: Exception do
        Check(E.ClassType = EHarnessStore, 'a failure of the store');
    end;
    CheckEqual(row.Revision, 1, 'as it was read');
    CheckEqual(item.IDValue, 0);
    Check(store.Load(alice, row.IDValue, back));
    CheckEqual(back.Revision, 1);
    CheckEqual(back.State, CONVERSATION_IDLE);
    CheckEqual(back.Turn, 1);
    Check(not store.Request(alice, row.IDValue, 'r2', item), 'no item of it');
    CheckEqual(db.Orm.TableRowCount(TOrmConversationItem), 2);
    // once what was in the way is gone, the same append is stored whole
    Check(db.Orm.Delete(TOrmConversationItem, stray.IDValue));
    item.Kind := 'user.message';
    item.Request := 'r2';
    store.Append(row, item);
    CheckEqual(row.Revision, 2);
    Check(store.Load(alice, row.IDValue, back));
    CheckEqual(back.Revision, 2);
    CheckEqual(back.State, CONVERSATION_RUNNING);
    CheckEqual(back.Turn, 5);
    Check(store.Request(alice, row.IDValue, 'r2', item));
    CheckEqual(item.Seq, 2);
    // an append only writes the revision, the state and the turn of a header
    back.Name := 'renamed';
    back.Entry := 'other';
    back.Version := 9;
    Say(store, back, 'agent.message', '', CONVERSATION_IDLE, 5);
    Check(store.Load(alice, row.IDValue, back));
    CheckEqual(back.Name, 'one');
    CheckEqual(back.Entry, 'helper');
    CheckEqual(back.Version, 3);
    CheckEqual(back.Revision, 3);
  finally
    store := nil;
    stray.Free;
    item.Free;
    back.Free;
    row.Free;
    db.Free;
  end;
end;

end.
