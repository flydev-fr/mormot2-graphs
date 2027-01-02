/// regression tests for the stored cases and campaigns, and for their budget
unit test.harness.graph.improvementstore;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  classes,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  mormot.orm.core,
  harness.dom.graph.value,
  harness.dom.improvement,
  harness.infra.store.orm;

type
  TTestGraphImprovementStore = class(TSynTestCase)
  protected
    function NewCase(const aNode, aPrompt: RawUtf8): variant;
    function NewCampaign(const aState: RawUtf8; aCalls: integer): variant;
    /// aId is unknown for aUser, as a case and as a campaign
    procedure Unknown(const aStore: IImprovementStore; const aUser: RawUtf8;
      aId: Int64; const aMsg: RawUtf8);
  published
    procedure Restart;
    procedure Isolation;
    procedure Refusals;
    procedure Concurrency;
    procedure Budget;
    procedure BudgetThreads;
  end;

implementation

const
  THREADS = 6;
  PER_THREAD = 25;
  BUDGET_LIMIT = 100;

type
  /// one user which stores its own cases and rewrites its own campaign
  TStoreWriter = class(TThread)
  protected
    fStore: IImprovementStore;
    fUser: RawUtf8;
    fCampaign: Int64;
    fIds: TInt64DynArray;
    fFailed: RawUtf8;
    procedure Execute; override;
  public
    constructor Create(const aStore: IImprovementStore; const aUser: RawUtf8;
      aCampaign: Int64);
    property User: RawUtf8
      read fUser;
    property Campaign: Int64
      read fCampaign;
    property Ids: TInt64DynArray
      read fIds;
    property Failed: RawUtf8
      read fFailed;
  end;

  /// charges a shared budget until it is refused
  TBudgetSpender = class(TThread)
  protected
    fBudget: ICampaignBudget;
    fCharged: integer;
    fRefused: boolean;
    procedure Execute; override;
  public
    constructor Create(const aBudget: ICampaignBudget);
    property Charged: integer
      read fCharged;
    property Refused: boolean
      read fRefused;
  end;


{ TStoreWriter }

constructor TStoreWriter.Create(const aStore: IImprovementStore;
  const aUser: RawUtf8; aCampaign: Int64);
begin
  fStore := aStore;
  fUser := aUser;
  fCampaign := aCampaign;
  FreeOnTerminate := false;
  inherited Create({suspended=}false);
end;

procedure TStoreWriter.Execute;
var
  i: integer;
  id: Int64;
  back: variant;
begin
  try
    for i := 1 to PER_THREAD do
    begin
      id := fStore.AddCase(fUser, _ObjFast(['node', fUser, 'n', i,
        'prompt', FormatUtf8('prompt of % %', [fUser, i])]));
      AddInt64(fIds, id);
      back := fStore.LoadCase(fUser, id);
      if (_Safe(back)^.I['id'] <> id) or
         (_Safe(back)^.U['node'] <> fUser) or
         (_Safe(back)^.I['n'] <> i) then
        fFailed := FormatUtf8('case % of % is %', [id, fUser, back]);
      fStore.UpdateCampaign(fUser, fCampaign, _ObjFast(['state', 'running',
        'agent', fUser, 'calls', i]));
      back := fStore.LoadCampaign(fUser, fCampaign);
      if (_Safe(back)^.U['agent'] <> fUser) or
         (_Safe(back)^.I['calls'] <> i) then
        fFailed := FormatUtf8('campaign % of % is %', [fCampaign, fUser, back]);
    end;
  except
    on E: Exception do
      FormatUtf8('% %', [E, E.Message], fFailed);
  end;
  fStore := nil;
end;


{ TBudgetSpender }

constructor TBudgetSpender.Create(const aBudget: ICampaignBudget);
begin
  fBudget := aBudget;
  FreeOnTerminate := false;
  inherited Create({suspended=}false);
end;

procedure TBudgetSpender.Execute;
var
  i: integer;
begin
  // more than the whole budget: each one ends by a refusal
  for i := 1 to BUDGET_LIMIT + 1 do
    try
      fBudget.Charge;
      inc(fCharged);
    except
      on E: EGraph do
      begin
        fRefused := true;
        exit;
      end;
    end;
end;


{ TTestGraphImprovementStore }

function TTestGraphImprovementStore.NewCase(const aNode,
  aPrompt: RawUtf8): variant;
begin
  result := _ObjFast(['run', 12, 'node', aNode, 'domain', 'letters',
    'holdout', true, 'agent', 'writer', 'version', 3, 'prompt', aPrompt,
    'definition', _ObjFast(['systemPrompt', 'Be short.', 'temperature', 0.5]),
    'expected', 'Dear Sir']);
end;

function TTestGraphImprovementStore.NewCampaign(const aState: RawUtf8;
  aCalls: integer): variant;
begin
  result := _ObjFast(['state', aState, 'agent', 'writer', 'version', 3,
    'domain', 'letters', 'maxCalls', 40, 'calls', aCalls, 'eligible', false,
    'cases', _ArrFast([1, 2])]);
end;

procedure TTestGraphImprovementStore.Unknown(const aStore: IImprovementStore;
  const aUser: RawUtf8; aId: Int64; const aMsg: RawUtf8);
var
  i: integer;
  v: variant;
  msg: string;
begin
  Utf8ToStringVar(aMsg, msg);
  for i := 0 to 4 do
    try
      case i of
        0:
          v := aStore.LoadCase(aUser, aId);
        1:
          v := aStore.LoadCampaign(aUser, aId);
        2:
          aStore.UpdateCampaign(aUser, aId, NewCampaign('stopped', 0));
        3:
          aStore.DeleteCase(aUser, aId);
        4:
          aStore.DeleteCampaign(aUser, aId);
      end;
      Check(false, msg);
    except
      on E: Exception do
      begin
        Check(E.ClassType = EGraph, msg);
        // nothing says whether it is the one of another user
        CheckEqual(PosEx('writer', StringToUtf8(E.Message)), 0, aMsg);
        CheckEqual(PosEx('secret', StringToUtf8(E.Message)), 0, aMsg);
      end;
    end;
end;

procedure TTestGraphImprovementStore.Restart;
var
  db: THarnessDatabase;
  store: IImprovementStore;
  fn: TFileName;
  big: RawUtf8;
  one, two, camp: Int64;
  v: variant;
  doc: PDocVariantData;
begin
  fn := TemporaryFileName;
  big := RawUtf8OfChar('p', 300000) + '"\' + #10 + '{';
  try
    db := THarnessDatabase.Create(fn);
    try
      store := db.Improvements;
      Check(store <> nil);
      CheckEqual(_Safe(store.Cases('alice'))^.Count, 0);
      CheckEqual(_Safe(store.Campaigns('alice'))^.Count, 0);
      Check(_Safe(store.Cases('alice'))^.IsArray, 'an empty list is an array');
      Check(_Safe(store.Campaigns('alice'))^.IsArray);
      one := store.AddCase('alice', NewCase('draft', big));
      two := store.AddCase('alice', NewCase('review', 'short'));
      Check(one > 0);
      Check(two > one, 'ids go up');
      camp := store.AddCampaign('alice', NewCampaign('created', 0));
      Check(camp > 0);
      store.UpdateCampaign('alice', camp, NewCampaign('running', 7));
      store := nil;
    finally
      store := nil;
      db.Free;
    end;
    db := THarnessDatabase.Create(fn);
    try
      store := db.Improvements;
      // the whole private snapshot, with its id
      v := store.LoadCase('alice', one);
      doc := _Safe(v);
      Check(doc^.IsObject);
      CheckEqual(doc^.I['id'], one);
      CheckEqual(doc^.I['run'], 12);
      CheckEqual(doc^.U['node'], 'draft');
      CheckEqual(doc^.U['domain'], 'letters');
      Check(doc^.B['holdout']);
      CheckEqual(doc^.U['agent'], 'writer');
      CheckEqual(doc^.I['version'], 3);
      Check(doc^.U['prompt'] = big, 'a large prompt, as it was');
      CheckEqual(doc^.O['definition']^.U['systemPrompt'], 'Be short.');
      CheckSame(doc^.O['definition']^.D['temperature'], 0.5);
      CheckEqual(doc^.U['expected'], 'Dear Sir');
      v := store.Cases('alice');
      if CheckEqual(_Safe(v)^.Count, 2) then
      begin
        CheckEqual(_Safe(v)^._[0]^.I['id'], one, 'first one first');
        CheckEqual(_Safe(v)^._[1]^.I['id'], two);
        CheckEqual(_Safe(v)^._[1]^.U['node'], 'review');
        CheckEqual(_Safe(v)^._[1]^.U['prompt'], 'short', 'full objects');
      end;
      // what the campaign was when the process stopped
      v := store.LoadCampaign('alice', camp);
      doc := _Safe(v);
      CheckEqual(doc^.I['id'], camp);
      CheckEqual(doc^.U['state'], 'running');
      CheckEqual(doc^.I['calls'], 7);
      CheckEqual(doc^.I['maxCalls'], 40);
      Check(not doc^.B['eligible']);
      CheckEqual(doc^.A['cases']^.Count, 2);
      v := store.Campaigns('alice');
      if CheckEqual(_Safe(v)^.Count, 1) then
        CheckEqual(_Safe(v)^._[0]^.I['id'], camp);
      // and it goes on
      store.UpdateCampaign('alice', camp, _ObjFast(['state', 'completed',
        'calls', 40, 'report', _ObjFast(['candidateWins', 2])]));
      CheckEqual(store.AddCase('alice', NewCase('later', 'x')), two + 1);
      store := nil;
    finally
      store := nil;
      db.Free;
    end;
    db := THarnessDatabase.Create(fn);
    try
      v := db.Improvements.LoadCampaign('alice', camp);
      CheckEqual(_Safe(v)^.I['id'], camp);
      CheckEqual(_Safe(v)^.U['state'], 'completed');
      CheckEqual(_Safe(v)^.O['report']^.I['candidateWins'], 2);
      // an update replaces what was stored: nothing of before is left
      Check(_Safe(v)^.GetValueIndex('maxCalls') < 0, 'replaced, not merged');
      CheckEqual(_Safe(db.Improvements.Cases('alice'))^.Count, 3);
    finally
      db.Free;
    end;
  finally
    DeleteFile(fn);
  end;
end;

procedure TTestGraphImprovementStore.Isolation;
var
  db: THarnessDatabase;
  store: IImprovementStore;
  a, b, local, ca, cb, clocal: Int64;
  v: variant;
  json: RawUtf8;
begin
  db := THarnessDatabase.Create('');
  try
    store := db.Improvements;
    a := store.AddCase('Alice', NewCase('of alice', 'secret of alice'));
    b := store.AddCase('bob', NewCase('of bob', 'secret of bob'));
    local := store.AddCase('', NewCase('of nobody', 'secret of the computer'));
    ca := store.AddCampaign('Alice', NewCampaign('created', 1));
    cb := store.AddCampaign('bob', NewCampaign('created', 2));
    clocal := store.AddCampaign('', NewCampaign('created', 3));
    // a user has what it stored, whatever the case of its name
    CheckEqual(_Safe(store.LoadCase('aLiCe', a))^.U['node'], 'of alice');
    CheckEqual(_Safe(store.LoadCampaign('ALICE', ca))^.I['calls'], 1);
    v := store.Cases('alice');
    if CheckEqual(_Safe(v)^.Count, 1) then
      CheckEqual(_Safe(v)^._[0]^.I['id'], a);
    json := VariantSaveJson(v);
    CheckEqual(PosEx('of bob', json), 0);
    CheckEqual(PosEx('of nobody', json), 0);
    CheckEqual(PosEx('the computer', json), 0);
    v := store.Campaigns('bob');
    if CheckEqual(_Safe(v)^.Count, 1) then
    begin
      CheckEqual(_Safe(v)^._[0]^.I['id'], cb);
      CheckEqual(_Safe(v)^._[0]^.I['calls'], 2);
    end;
    // the program with no user has its own, which no user has
    v := store.Cases('');
    if CheckEqual(_Safe(v)^.Count, 1) then
      CheckEqual(_Safe(v)^._[0]^.I['id'], local);
    v := store.Campaigns('');
    if CheckEqual(_Safe(v)^.Count, 1) then
      CheckEqual(_Safe(v)^._[0]^.I['id'], clocal);
    CheckEqual(_Safe(store.Cases('carol'))^.Count, 0);
    CheckEqual(_Safe(store.Campaigns('carol'))^.Count, 0);
    // the one of another user is as one which is not there
    Unknown(store, 'bob', a, 'the case of alice');
    Unknown(store, 'bob', ca, 'the campaign of alice');
    Unknown(store, '', ca, 'no user is not every user');
    Unknown(store, 'alice', clocal, 'nor a user the program');
    Unknown(store, 'alice', cb, 'the campaign of bob');
    Unknown(store, 'alice2', ca, 'a longer name');
    Unknown(store, 'alic', ca, 'a shorter name');
    Unknown(store, 'alice', 0, 'no id');
    Unknown(store, 'alice', -1, 'a negative id');
    Unknown(store, 'alice', 100000, 'never stored');
    // and what was refused changed nothing, nor removed anything
    CheckEqual(_Safe(store.LoadCase('alice', a))^.U['node'], 'of alice');
    CheckEqual(_Safe(store.LoadCase('bob', b))^.U['node'], 'of bob');
    CheckEqual(_Safe(store.LoadCase('', local))^.U['node'], 'of nobody');
    CheckEqual(_Safe(store.LoadCampaign('alice', ca))^.U['state'], 'created');
    CheckEqual(_Safe(store.LoadCampaign('bob', cb))^.U['state'], 'created');
    CheckEqual(_Safe(store.LoadCampaign('', clocal))^.U['state'], 'created');
    // a case is not a campaign, even with the same number
    store.UpdateCampaign('alice', ca, NewCampaign('stopped', 9));
    CheckEqual(_Safe(store.LoadCase('alice', a))^.U['node'], 'of alice');
    CheckEqual(_Safe(store.LoadCampaign('alice', ca))^.U['state'], 'stopped');
    CheckEqual(_Safe(store.LoadCampaign('bob', cb))^.I['calls'], 2);
    // what its user removes is removed alone: a case is not its campaign
    store.DeleteCase('ALICE', a);
    Unknown(store, 'alice', a + 100000, 'never stored');
    CheckEqual(_Safe(store.Cases('alice'))^.Count, 0);
    CheckEqual(_Safe(store.LoadCampaign('alice', ca))^.U['state'], 'stopped');
    try
      store.DeleteCase('alice', a);
      Check(false, 'removed twice');
    except
      on E: Exception do
        Check(E.ClassType = EGraph);
    end;
    store.DeleteCampaign('alice', ca);
    CheckEqual(_Safe(store.Campaigns('alice'))^.Count, 0);
    try
      store.LoadCampaign('alice', ca);
      Check(false, 'removed');
    except
      on E: Exception do
        Check(E.ClassType = EGraph);
    end;
    // and the ones of the others are all there
    CheckEqual(_Safe(store.Cases('bob'))^.Count, 1);
    CheckEqual(_Safe(store.Campaigns('bob'))^.Count, 1);
    CheckEqual(_Safe(store.Cases(''))^.Count, 1);
    CheckEqual(_Safe(store.Campaigns(''))^.Count, 1);
    store := nil;
  finally
    store := nil;
    db.Free;
  end;
end;

procedure TTestGraphImprovementStore.Refusals;
var
  db: THarnessDatabase;
  store: IImprovementStore;
  id, camp: Int64;
  i: integer;
  v, given: variant;
begin
  db := THarnessDatabase.Create('');
  try
    store := db.Improvements;
    // what is stored is an object, or nothing is
    for i := 0 to 5 do
      try
        case i of
          0:
            store.AddCase('alice', _ArrFast([1, 2]));
          1:
            store.AddCase('alice', 'text');
          2:
            store.AddCase('alice', Null);
          3:
            store.AddCampaign('alice', 12);
          4:
            store.AddCampaign('alice', v); // unassigned
          5:
            store.AddCampaign('alice', _ArrFast([]));
        end;
        Check(false, 'an object is required');
      except
        on E: Exception do
          Check(E.ClassType = EGraph);
      end;
    CheckEqual(_Safe(store.Cases('alice'))^.Count, 0);
    CheckEqual(_Safe(store.Campaigns('alice'))^.Count, 0);
    // the id is the one of the store, never one which was given
    given := _ObjFast(['id', 777, 'node', 'n']);
    id := store.AddCase('alice', given);
    Check(id <> 777);
    CheckEqual(_Safe(given)^.I['id'], 777, 'what was given is not changed');
    v := store.LoadCase('alice', id);
    CheckEqual(_Safe(v)^.I['id'], id);
    CheckEqual(_Safe(v)^.Count, 2, 'one id only');
    CheckEqual(_Safe(v)^.U['node'], 'n');
    camp := store.AddCampaign('alice', NewCampaign('created', 0));
    store.UpdateCampaign('alice', camp, _ObjFast(['id', 555, 'state', 'failed']));
    v := store.LoadCampaign('alice', camp);
    CheckEqual(_Safe(v)^.I['id'], camp);
    CheckEqual(_Safe(v)^.Count, 2);
    CheckEqual(_Safe(v)^.U['state'], 'failed');
    try
      store.UpdateCampaign('alice', camp, _ArrFast([1]));
      Check(false, 'an object is required');
    except
      on E: Exception do
        Check(E.ClassType = EGraph);
    end;
    CheckEqual(_Safe(store.LoadCampaign('alice', camp))^.U['state'], 'failed');
    // what is read is a copy: changing it changes nothing of what is stored
    v := store.LoadCampaign('alice', camp);
    _Safe(v)^.U['state'] := 'completed';
    CheckEqual(_Safe(store.LoadCampaign('alice', camp))^.U['state'], 'failed');
    // an empty object is one
    id := store.AddCase('alice', _JsonFast('{}'));
    v := store.LoadCase('alice', id);
    Check(_Safe(v)^.IsObject);
    CheckEqual(_Safe(v)^.I['id'], id);
    CheckEqual(_Safe(v)^.Count, 1);
    store := nil;
  finally
    store := nil;
    db.Free;
  end;
end;

procedure TTestGraphImprovementStore.Concurrency;
var
  db: THarnessDatabase;
  store: IImprovementStore;
  fn: TFileName;
  writers: array[0..THREADS - 1] of TStoreWriter;
  all: TInt64DynArray;
  user: RawUtf8;
  i, j: PtrInt;
  joined: boolean;
  v: variant;
begin
  fn := TemporaryFileName;
  all := nil;
  joined := false;
  FillCharFast(writers, SizeOf(writers), 0);
  try
    db := THarnessDatabase.Create(fn);
    try
      store := db.Improvements;
      for i := 0 to high(writers) do
      begin
        FormatUtf8('user%', [i], user);
        writers[i] := TStoreWriter.Create(store, user,
          store.AddCampaign(user, NewCampaign('created', 0)));
      end;
      for i := 0 to high(writers) do
        writers[i].WaitFor;
      joined := true;
      for i := 0 to high(writers) do
      begin
        CheckEqual(writers[i].Failed, '');
        CheckEqual(length(writers[i].Ids), PER_THREAD);
        // an id is given once, whoever asks
        for j := 0 to high(writers[i].Ids) do
        begin
          Check(not Int64ScanExists(pointer(all), length(all),
            writers[i].Ids[j]), 'an id is given once');
          AddInt64(all, writers[i].Ids[j]);
        end;
        // each user has all its cases, in their order, and no other one
        v := store.Cases(writers[i].User);
        if CheckEqual(_Safe(v)^.Count, PER_THREAD) then
          for j := 0 to PER_THREAD - 1 do
          begin
            CheckEqual(_Safe(v)^._[j]^.I['id'], writers[i].Ids[j]);
            CheckEqual(_Safe(v)^._[j]^.U['node'], writers[i].User);
            CheckEqual(_Safe(v)^._[j]^.I['n'], j + 1);
          end;
        // its campaign is what it wrote last
        v := store.Campaigns(writers[i].User);
        if CheckEqual(_Safe(v)^.Count, 1) then
        begin
          CheckEqual(_Safe(v)^._[0]^.I['id'], writers[i].Campaign);
          CheckEqual(_Safe(v)^._[0]^.U['agent'], writers[i].User);
          CheckEqual(_Safe(v)^._[0]^.I['calls'], PER_THREAD);
        end;
      end;
      CheckEqual(length(all), THREADS * PER_THREAD);
      store := nil;
    finally
      store := nil;
      // no thread is left with a database which is closed
      if not joined then
        for i := 0 to high(writers) do
          if writers[i] <> nil then
            writers[i].WaitFor;
      db.Free;
    end;
    // and all of it is there for the next process
    db := THarnessDatabase.Create(fn);
    try
      for i := 0 to high(writers) do
      begin
        CheckEqual(_Safe(db.Improvements.Cases(writers[i].User))^.Count,
          PER_THREAD);
        CheckEqual(_Safe(db.Improvements.LoadCampaign(writers[i].User,
          writers[i].Campaign))^.I['calls'], PER_THREAD);
      end;
    finally
      db.Free;
    end;
  finally
    for i := 0 to high(writers) do
      writers[i].Free;
    DeleteFile(fn);
  end;
end;

procedure TTestGraphImprovementStore.Budget;
var
  budget: ICampaignBudget;
  i, limit: integer;
begin
  budget := NewCampaignBudget(3);
  CheckEqual(budget.Limit, 3);
  CheckEqual(budget.Calls, 0);
  for i := 1 to 3 do
  begin
    budget.Charge;
    CheckEqual(budget.Calls, i);
  end;
  // the call which is not paid for is refused before it is made, each time
  for i := 1 to 3 do
  begin
    try
      budget.Charge;
      Check(false, 'over the limit');
    except
      on E: Exception do
        Check(E.InheritsFrom(EGraph));
    end;
    CheckEqual(budget.Calls, 3, 'a refused call is not counted');
  end;
  CheckEqual(budget.Limit, 3);
  // nothing is allowed by a limit which allows nothing
  for limit := -2 to 0 do
  begin
    budget := NewCampaignBudget(limit);
    CheckEqual(budget.Limit, 0);
    try
      budget.Charge;
      Check(false, 'no call at all');
    except
      on E: Exception do
        Check(E.InheritsFrom(EGraph));
    end;
    CheckEqual(budget.Calls, 0);
  end;
  // each campaign has its own
  budget := NewCampaignBudget(1);
  budget.Charge;
  NewCampaignBudget(1).Charge;
  CheckEqual(budget.Calls, 1);
end;

procedure TTestGraphImprovementStore.BudgetThreads;
var
  budget: ICampaignBudget;
  spenders: array[0..THREADS - 1] of TBudgetSpender;
  i: PtrInt;
  total: integer;
begin
  budget := NewCampaignBudget(BUDGET_LIMIT);
  FillCharFast(spenders, SizeOf(spenders), 0);
  try
    for i := 0 to high(spenders) do
      spenders[i] := TBudgetSpender.Create(budget);
    total := 0;
    for i := 0 to high(spenders) do
    begin
      spenders[i].WaitFor;
      inc(total, spenders[i].Charged);
      Check(spenders[i].Refused, 'each one was stopped by the budget');
    end;
    // never one call more than what was allowed, whoever asked
    CheckEqual(total, BUDGET_LIMIT);
    CheckEqual(budget.Calls, BUDGET_LIMIT);
  finally
    for i := 0 to high(spenders) do
      spenders[i].Free;
  end;
end;

end.
