/// regression tests of the versions of the stored graphs
unit test.harness.graph.version;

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
  mormot.core.json,
  mormot.core.variants,
  mormot.db.raw.sqlite3,
  harness.dom.store,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.kinds,
  harness.dom.graph.version,
  harness.app.nodes,
  harness.app.subgraph,
  harness.infra.store.orm,
  harness.serv.graph,
  harness.serv.graph.api,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.daemon,
  test.harness.graph.utils;

type
  /// the versions of the stored graphs
  TTestGraphVersions = class(TGraphTest)
  protected
    fImpl: TGraphService;
    fSvc: IGraphService;
    procedure OpenService;
    procedure CloseService;
    /// a graph whose only text is this one
    function Said(const aText: RawUtf8; const aKind: RawUtf8 = 'test.echo';
      const aParam: RawUtf8 = 'text'): variant;
    /// the text of a graph made by Said - '' if there is no graph
    function TextOf(const aGraph: variant): RawUtf8;
    /// the present number of a graph, as List says it
    function Listed(const aName: RawUtf8): integer;
    /// what EGraph said when a graph was saved over a version - '' if it was
    function Refusal(const aSvc: IGraphService; const aName: RawUtf8;
      aBase: integer): RawUtf8;
  published
    procedure Growing;
    procedure StaleBase;
    procedure DraftsAndPublished;
    procedure Restoring;
    procedure RemovedAndPruned;
    procedure BothOrNone;
    procedure ManyWriters;
    procedure OldDatabase;
    procedure ThroughTheServer;
    procedure KeptByTheDaemon;
  end;


implementation

{ TTestGraphVersions }

procedure TTestGraphVersions.OpenService;
begin
  Open;
  fImpl := TGraphService.Create(fDb, fRegistry);
  fSvc := fImpl;
end;

procedure TTestGraphVersions.CloseService;
begin
  fImpl := nil;
  fSvc := nil;
  Close;
end;

function TTestGraphVersions.Said(const aText, aKind, aParam: RawUtf8): variant;
var
  g: TGraphDef;
begin
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', aKind, JsonEncode([aParam, aText]));
    g.AddLink('t', 'out', 'e', 'in');
    result := g.ToVariant;
  finally
    g.Free;
  end;
end;

function TTestGraphVersions.TextOf(const aGraph: variant): RawUtf8;
var
  nodes: PDocVariantData;
begin
  nodes := _Safe(aGraph)^.A['nodes'];
  if nodes^.Count = 2 then
    result := _Safe(nodes^.Values[1])^.O['params']^.U['text']
  else
    result := '';
end;

function TTestGraphVersions.Listed(const aName: RawUtf8): integer;
var
  all: variant;
  i: PtrInt;
begin
  result := -1;
  all := fSvc.List;
  for i := 0 to _Safe(all)^.Count - 1 do
    with _Safe(_Safe(all)^.Values[i])^ do
      if U['name'] = aName then
        result := I['version'];
end;

function TTestGraphVersions.Refusal(const aSvc: IGraphService;
  const aName: RawUtf8; aBase: integer): RawUtf8;
begin
  result := '';
  try
    aSvc.SaveVersion(aName, Said('refused'), aBase, 'test');
  except
    on E: EGraph do
      StringToUtf8(E.Message, result);
  end;
end;

procedure TTestGraphVersions.Growing;
var
  all, before: variant;
  one: PDocVariantData;
  g: TGraphDef;
  long: RawUtf8;
  start: TUnixMSTime;
  i: PtrInt;
begin
  OpenService;
  try
    start := UnixMSTimeUtc;
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 0, 'no such graph');
    Check(VarIsNull(fSvc.LoadVersion('g', 1)));
    // the editor of before knows no version, and each change is kept
    fSvc.Save('g', Said('one'));
    CheckEqual(_Safe(fSvc.Load('g'))^.I['version'], 1);
    CheckEqual(Listed('g'), 1);
    fSvc.Save('g', Said('two'));
    CheckEqual(fSvc.SaveVersion('g', Said('three'), 2, ' mcp:claude '), 3);
    CheckEqual(Listed('g'), 3);
    CheckEqual(TextOf(fSvc.Load('g')), 'three');
    all := fSvc.Versions('g', 0);
    CheckEqual(_Safe(all)^.Count, 3);
    for i := 0 to 2 do
    begin
      one := _Safe(_Safe(all)^.Values[i]);
      CheckEqual(one^.I['number'], 3 - i, 'last one first');
      CheckEqual(one^.U['author'], '', 'no user here');
      Check(one^.I['savedAt'] >= start);
      Check(one^.I['savedAt'] <= UnixMSTimeUtc);
      Check(not one^.B['draft']);
      CheckEqual(one^.I['restored'], 0);
      Check(one^.GetValueIndex('definition') < 0, 'without what it was');
    end;
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.U['origin'], 'mcp:claude');
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.U['origin'], 'editor');
    CheckEqual(_Safe(_Safe(all)^.Values[2])^.U['origin'], 'editor');
    all := fSvc.Versions('g', 2);
    CheckEqual(_Safe(all)^.Count, 2);
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.I['number'], 2);
    // each one is what the graph was then, as Load gave it
    CheckEqual(TextOf(fSvc.LoadVersion('g', 1)), 'one');
    CheckEqual(TextOf(fSvc.LoadVersion('g', 2)), 'two');
    CheckEqual(VariantSaveJson(fSvc.LoadVersion('g', 3)),
      VariantSaveJson(fSvc.Load('g')));
    CheckEqual(_Safe(fSvc.LoadVersion('g', 2))^.I['version'], 2);
    Check(VarIsNull(fSvc.LoadVersion('g', 4)));
    Check(VarIsNull(fSvc.LoadVersion('other', 1)));
    // the editor saves before each run: the same graph is no new version
    before := fSvc.Load('g');
    fSvc.Save('g', before);
    CheckEqual(fSvc.SaveVersion('g', before, 3, 'again'), 3);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 3);
    // an origin is a short text
    long := RawUtf8OfChar('x', 500);
    CheckEqual(fSvc.SaveVersion('g', Said('four'), 3, long), 4);
    CheckEqual(length(_Safe(_Safe(fSvc.Versions('g', 1))^.Values[0])^.
      U['origin']), GRAPH_ORIGIN_MAX);
    // each graph has its own numbers, whatever the case of its name
    CheckEqual(fSvc.SaveVersion('h', Said('one'), 0, ''), 1);
    CheckEqual(fSvc.SaveVersion('H', Said('two'), 1, ''), 2);
    CheckEqual(_Safe(fSvc.Versions('h', 0))^.Count, 2);
    CheckEqual(length(fSvc.Names), 2);
    // a number and a text of any language are the same once kept
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.Nodes[0].Title := 'd'#$C3#$A9'part "ici" {'#$E6#$97#$A5'}'#10'\';
      g.Nodes[0].Layout := _Json('{"x":48.8566137,"y":-3}', JSON_FAST_FLOAT);
      fSvc.Save('precise', g.ToVariant);
      before := fSvc.LoadVersion('precise', 1);
      Check(_Safe(before)^.Delete('version'));
      CheckEqual(VariantSaveJson(before), g.ToJson);
      before := fSvc.Load('precise');
      Check(_Safe(before)^.Delete('version'));
      CheckEqual(VariantSaveJson(before), g.ToJson);
    finally
      g.Free;
    end;
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.StaleBase;
var
  said1: RawUtf8;
begin
  OpenService;
  try
    // a graph which should not be there yet
    CheckEqual(fSvc.SaveVersion('g', Said('one'), 0, 'mcp:a'), 1);
    said1 := Refusal(fSvc, 'g', 0);
    CheckEqual(said1, '[g] changed: it is at version 1, and version 0 was ' +
      'read. Load it again before writing it');
    // two writers which read the same version: the second one is refused
    CheckEqual(fSvc.SaveVersion('g', Said('two'), 1, 'mcp:a'), 2);
    Check(PosEx('at version 2, and version 1 was read',
      Refusal(fSvc, 'g', 1)) > 0);
    Check(PosEx('at version 2, and version 3 was read',
      Refusal(fSvc, 'g', 3)) > 0);
    CheckEqual(TextOf(fSvc.Load('g')), 'two', 'nothing was written');
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 2);
    CheckEqual(Listed('g'), 2);
    // who says nothing writes over anything, as before
    CheckEqual(fSvc.SaveVersion('g', Said('three'), GRAPH_ANY_VERSION, ''), 3);
    fSvc.Save('g', Said('four'));
    CheckEqual(Listed('g'), 4);
    // the same graph saved again, but from an old version
    try
      fSvc.SaveVersion('g', Said('four'), 2, '');
      Check(false, 'stale');
    except
      on EGraph do
        ;
    end;
    // a restore too says what it read
    try
      fSvc.RestoreVersion('g', 1, 3, '');
      Check(false, 'stale restore');
    except
      on EGraph do
        ;
    end;
    CheckEqual(Listed('g'), 4);
    // a graph which was removed in between
    Check(fSvc.Remove('g'));
    CheckEqual(Refusal(fSvc, 'g', 4),
      '[g] was removed since its version 4 was read');
    CheckEqual(length(fSvc.Names), 0);
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.DraftsAndPublished;
var
  all: variant;
  json: RawUtf8;

  function Last: PDocVariantData;
  begin
    all := fSvc.Versions('g', 1);
    result := _Safe(_Safe(all)^.Values[0]);
  end;

begin
  OpenService;
  try
    fSvc.Save('g', Said('one'));
    fSvc.Activate('g', true);
    CheckEqual(Listed('g'), 1, 'what it is did not change');
    // what is written of an active graph is a version which is not executed
    CheckEqual(fSvc.SaveVersion('g', Said('two'), 1, 'mcp:a'), 2);
    Check(Last^.B['draft']);
    Check(fDb.Graphs.LoadGraph('g', json));
    Check(PosEx('"one"', json) > 0, 'its triggers execute this one');
    // published only as it was read
    fSvc.Save('g', Said('three'));
    try
      fSvc.PublishVersion('g', 2, 'mcp:a');
      Check(false, 'stale');
    except
      on E: EGraph do
        Check(PosEx('at version 3, and version 2', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(fSvc.PublishVersion('g', 3, 'mcp:a'), 4);
    Check(not Last^.B['draft']);
    CheckEqual(Last^.U['origin'], 'mcp:a');
    CheckEqual(TextOf(fSvc.LoadVersion('g', 4)), 'three');
    Check(fDb.Graphs.LoadGraph('g', json));
    Check(PosEx('"three"', json) > 0);
    // as the editor does it
    fSvc.Save('g', Said('four'));
    fSvc.Publish('g');
    CheckEqual(Listed('g'), 6);
    CheckEqual(Last^.U['origin'], 'editor');
    // a draft which is forgotten: what is read changes, and so its number
    fSvc.Save('g', Said('five'));
    fSvc.Discard('g');
    CheckEqual(Listed('g'), 8);
    CheckEqual(TextOf(fSvc.Load('g')), 'four');
    CheckEqual(TextOf(fSvc.LoadVersion('g', 8)), 'four');
    Check(Refusal(fSvc, 'g', 7) <> '');
    fSvc.Discard('g');
    CheckEqual(Listed('g'), 8, 'there was none');
    // not active any more: its draft is what it is
    fSvc.Save('g', Said('six'));
    Check(Last^.B['draft']);
    fSvc.Activate('g', false);
    CheckEqual(Listed('g'), 10);
    Check(not Last^.B['draft']);
    CheckEqual(TextOf(fSvc.LoadVersion('g', 10)), 'six');
    fSvc.Activate('g', true);
    fSvc.Activate('g', false);
    CheckEqual(Listed('g'), 10);
    // a draft which is not valid is not published, and is no version
    fSvc.Activate('g', true);
    fSvc.Save('g', Said('x', 'not.a.kind'));
    CheckEqual(Listed('g'), 11);
    try
      fSvc.PublishVersion('g', 11, '');
      Check(false, 'not valid');
    except
      on E: EGraph do
        Check(PosEx('Invalid graph', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(Listed('g'), 11);
    // the name in another case is the same active graph
    fSvc.Save('G', Said('seven'));
    Check(Last^.B['draft']);
    CheckEqual(length(fSvc.Names), 1);
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.Restoring;
var
  all: variant;
  one: PDocVariantData;
  json: RawUtf8;
begin
  OpenService;
  try
    fSvc.Save('g', Said('one'));
    fSvc.Save('g', Said('two'));
    fSvc.Save('g', Said('three'));
    CheckEqual(fSvc.RestoreVersion('g', 1, 3, 'mcp:a'), 4);
    CheckEqual(TextOf(fSvc.Load('g')), 'one');
    CheckEqual(Listed('g'), 4);
    all := fSvc.Versions('g', 0);
    CheckEqual(_Safe(all)^.Count, 4, 'nothing is lost');
    one := _Safe(_Safe(all)^.Values[0]);
    CheckEqual(one^.I['restored'], 1);
    CheckEqual(one^.U['origin'], 'mcp:a');
    CheckEqual(TextOf(fSvc.LoadVersion('g', 3)), 'three');
    // the present one too: who asked for it is known
    CheckEqual(fSvc.RestoreVersion('g', 4, GRAPH_ANY_VERSION, ''), 5);
    CheckEqual(fSvc.RestoreVersion('g', 3, 5, ''), 6);
    CheckEqual(TextOf(fSvc.Load('g')), 'three');
    try
      fSvc.RestoreVersion('g', 99, GRAPH_ANY_VERSION, '');
      Check(false, 'no such version');
    except
      on E: EGraph do
        CheckEqual(StringToUtf8(E.Message), '[g] has no version 99');
    end;
    // an active graph goes on with what was published
    fSvc.Activate('g', true);
    CheckEqual(fSvc.RestoreVersion('g', 2, 6, ''), 7);
    CheckEqual(TextOf(fSvc.Load('g')), 'two');
    Check(fDb.Graphs.LoadGraph('g', json));
    Check(PosEx('"three"', json) > 0);
    CheckEqual(fSvc.PublishVersion('g', 7, ''), 8);
    Check(fDb.Graphs.LoadGraph('g', json));
    Check(PosEx('"two"', json) > 0);
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.RemovedAndPruned;
var
  i: PtrInt;
begin
  OpenService;
  try
    for i := 1 to 5 do
    begin
      fSvc.Save('g', Said(UInt32ToUtf8(i)));
      if i <= 2 then
        fSvc.Save('h', Said(UInt32ToUtf8(i)));
    end;
    // removed with the graph, and only with this one
    Check(fSvc.Remove('g'));
    Check(not fSvc.Remove('g'));
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 0);
    Check(VarIsNull(fSvc.LoadVersion('g', 5)));
    CheckEqual(_Safe(fSvc.Versions('h', 0))^.Count, 2);
    // another graph of this name is another history, with other numbers
    for i := 1 to 5 do
      fSvc.Save('g', Said(UInt32ToUtf8(i * 10)));
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 5);
    CheckEqual(Listed('g'), 10);
    Check(VarIsNull(fSvc.LoadVersion('g', 1)));
    Check(VarIsNull(fSvc.LoadVersion('g', 5)));
    CheckEqual(TextOf(fSvc.LoadVersion('g', 6)), '10');
    // the old ones are forgotten graph by graph
    CheckEqual(fSvc.PruneVersions(3), 2);
    CheckEqual(fSvc.PruneVersions(3), 0);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 3);
    CheckEqual(_Safe(fSvc.Versions('h', 0))^.Count, 2);
    Check(VarIsNull(fSvc.LoadVersion('g', 7)));
    CheckEqual(TextOf(fSvc.LoadVersion('g', 8)), '30');
    // never the present one, and the numbers go on
    CheckEqual(fSvc.PruneVersions(0), 3);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 1);
    CheckEqual(TextOf(fSvc.LoadVersion('g', 10)), '50');
    CheckEqual(fSvc.SaveVersion('g', Said('60'), 10, ''), 11);
    // the runs are another matter
    CheckEqual(fSvc.Prune(0), 0);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 2);
    // removed again and again, once all but one were forgotten
    CheckEqual(fSvc.PruneVersions(1), 1);
    for i := 12 to 14 do
    begin
      Check(fSvc.Remove('g'));
      CheckEqual(fSvc.PruneVersions(1), 0, 'its last number is kept');
      CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 0);
      Check(VarIsNull(fSvc.LoadVersion('g', i - 1)));
      // who read the one which was removed does not write on this one
      CheckEqual(fSvc.SaveVersion('g', Said('new'), 0, ''), i);
      Check(Refusal(fSvc, 'g', i - 1) <> '');
      Check(Refusal(fSvc, 'g', 1) <> '');
      CheckEqual(TextOf(fSvc.Load('g')), 'new');
    end;
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.BothOrNone;
var
  json: RawUtf8;
  i: PtrInt;

  procedure NotRemoved(aVersions: integer);
  begin
    try
      fSvc.Remove('g');
      Check(false, 'not removed');
    except
      on EHarnessStore do
        ;
    end;
    CheckEqual(length(fSvc.Names), 1);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, aVersions);
  end;

  procedure Fails(const aName: RawUtf8);
  begin
    try
      fSvc.Save(aName, Said('lost'));
      Check(false, 'not stored');
    except
      on EHarnessStore do
        ;
    end;
  end;

begin
  OpenService;
  try
    fSvc.Save('g', Said('one'));
    // no version can be stored any more: the graph is not changed without it
    Check(fDb.Orm.Execute('create trigger NoVersion before insert on ' +
      'GraphVersion begin select raise(abort,''no version''); end'));
    Fails('g');
    Fails('new');
    CheckEqual(TextOf(fSvc.Load('g')), 'one');
    CheckEqual(Listed('g'), 1);
    Check(not fDb.Graphs.LoadGraph('new', json));
    Check(fDb.Orm.Execute('drop trigger NoVersion'));
    // nor is there a version of what the graph did not become
    Check(fDb.Orm.Execute('create trigger NoGraph before update on Graph ' +
      'begin select raise(abort,''no graph''); end'));
    Fails('g');
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 1);
    Check(fDb.Orm.Execute('drop trigger NoGraph'));
    // and the next change is as if nothing happened
    CheckEqual(fSvc.SaveVersion('g', Said('two'), 1, ''), 2);
    // nor does a graph stop being active when its draft can not become what
    // it is
    fSvc.Activate('g', true);
    fDb.Graphs.SaveTriggerState('g/t', 'seen');
    fSvc.Save('g', Said('drafted'));
    Check(fDb.Orm.Execute('create trigger NoVersion before insert on ' +
      'GraphVersion begin select raise(abort,''no version''); end'));
    try
      fSvc.Activate('g', false);
      Check(false, 'not stored');
    except
      on EHarnessStore do
        ;
    end;
    Check(_Safe(_Safe(fSvc.List)^.Values[0])^.B['active'], 'still active');
    Check(_Safe(_Safe(fSvc.List)^.Values[0])^.B['draft']);
    Check(fDb.Graphs.LoadGraph('g', json));
    Check(PosEx('"two"', json) > 0, 'and it executes the same graph');
    Check(fDb.Graphs.LoadTriggerState('g/t', json));
    CheckEqual(Listed('g'), 3);
    Check(fDb.Orm.Execute('drop trigger NoVersion'));
    fSvc.Activate('g', false);
    CheckEqual(Listed('g'), 4);
    Check(not _Safe(_Safe(fSvc.List)^.Values[0])^.B['active']);
    Check(not fDb.Graphs.LoadTriggerState('g/t', json));
    // a graph is not removed without its versions, nor they without it
    Check(fDb.Orm.Execute('create trigger NoRemoval before delete on Graph ' +
      'begin select raise(abort,''no removal''); end'));
    NotRemoved(4);
    for i := 5 to 1100 do
      fSvc.Save('g', Said(UInt32ToUtf8(i)));
    NotRemoved(1100);
    Check(fDb.Orm.Execute('drop trigger NoRemoval'));
    Check(fSvc.Remove('g'));
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, 0);
    fSvc.Save('g', Said('again'));
    // versions left by a program which knew none and removed their graph
    Check(fDb.Orm.Execute('delete from Graph where Name=''g'''));
    CheckEqual(fSvc.SaveVersion('g', Said('three'), 0, ''), 1102);
    CheckEqual(TextOf(fSvc.Load('g')), 'three');
  finally
    CloseService;
  end;
end;

type
  TWriterThread = class(TThread)
  protected
    procedure Execute; override;
  public
    Test: TTestGraphVersions;
    Mine: RawUtf8;
    Won, Lost, Failed: integer;
  end;

procedure TWriterThread.Execute;
var
  i, base: integer;
begin
  for i := 1 to 25 do
    try
      base := _Safe(Test.fSvc.Load('g'))^.I['version'];
      Test.fSvc.SaveVersion('g', Test.Said(Mine + UInt32ToUtf8(i)), base, Mine);
      inc(Won);
    except
      on EGraph do
        inc(Lost);
      on Exception do
        inc(Failed);
    end;
end;

procedure TTestGraphVersions.ManyWriters;
var
  t: array[0 .. 3] of TWriterThread;
  i, won: PtrInt;
begin
  OpenService;
  try
    fSvc.Save('g', Said('start'));
    for i := 0 to high(t) do
    begin
      t[i] := TWriterThread.Create({suspended=}true);
      t[i].Test := self;
      t[i].Mine := FormatUtf8('w%-', [i]);
    end;
    for i := 0 to high(t) do
      t[i].Start;
    won := 0;
    for i := 0 to high(t) do
    begin
      t[i].WaitFor;
      CheckEqual(t[i].Won + t[i].Lost, 25);
      CheckEqual(t[i].Failed, 0);
      inc(won, t[i].Won);
      t[i].Free;
    end;
    // each save which was accepted is one version, and no number is missing
    Check(won >= 25);
    CheckEqual(Listed('g'), won + 1);
    CheckEqual(_Safe(fSvc.Versions('g', 0))^.Count, won + 1);
  finally
    CloseService;
  end;
end;

procedure TTestGraphVersions.OldDatabase;
const
  // as a database was before there were versions
  OLD_TABLE = 'CREATE TABLE Graph(ID INTEGER PRIMARY KEY AUTOINCREMENT, ' +
    'Name TEXT COLLATE SYSTEMNOCASE UNIQUE, Definition TEXT COLLATE ' +
    'SYSTEMNOCASE, Draft TEXT COLLATE SYSTEMNOCASE, UpdatedAt INTEGER, ' +
    'Active INTEGER, Owner TEXT COLLATE SYSTEMNOCASE, Shared INTEGER);';
var
  fn: TFileName;
  old: TSqlDatabase;
  one, two: RawUtf8;
begin
  one := VariantSaveJson(Said('one'));
  two := VariantSaveJson(Said('two'));
  fn := TemporaryFileName;
  try
    old := TSqlDatabase.Create(fn);
    try
      old.Execute(OLD_TABLE);
      old.Execute(FormatUtf8('insert into Graph(Name,Definition,Draft,' +
        'UpdatedAt,Active,Owner,Shared) values (%,%,'''',1,0,'''',0)',
        [QuotedStr('before'), QuotedStr(one)]));
      old.Execute(FormatUtf8('insert into Graph(Name,Definition,Draft,' +
        'UpdatedAt,Active,Owner,Shared) values (%,%,%,1,1,''edith'',1)',
        [QuotedStr('drafted'), QuotedStr(one), QuotedStr(two)]));
    finally
      old.Free;
    end;
    // opened twice: what was added to it is found again
    fRegistry := TNodeRegistry.Create;
    RegisterBaseNodes(fRegistry, nil, nil);
    fRegistry.Register(TEchoNode.Create);
    fDb := THarnessDatabase.Create(fn);
    try
      fSvc := TGraphService.Create(fDb, fRegistry);
      CheckEqual(RawUtf8ArrayToCsv(fSvc.Names), 'before,drafted');
      CheckEqual(TextOf(fSvc.Load('before')), 'one');
      CheckEqual(TextOf(fSvc.Load('drafted')), 'two');
      // no version of what was there, and this is what its writer read
      CheckEqual(Listed('before'), 0);
      CheckEqual(_Safe(fSvc.Load('before'))^.I['version'], 0);
      CheckEqual(_Safe(fSvc.Versions('before', 0))^.Count, 0);
      CheckEqual(fSvc.PruneVersions(1), 0);
      Check(Refusal(fSvc, 'before', 1) <> '');
      CheckEqual(fSvc.SaveVersion('before', Said('three'), 0, 'mcp:a'), 1);
      Check(Refusal(fSvc, 'before', 0) <> '');
      CheckEqual(fSvc.PublishVersion('drafted', 0, ''), 1);
      CheckEqual(TextOf(fSvc.LoadVersion('drafted', 1)), 'two');
      CheckEqual(_Safe(_Safe(fSvc.List)^.Values[1])^.U['owner'], 'edith');
      // no agent starts what was there, until a user says so
      Check(not _Safe(_Safe(fSvc.List)^.Values[1])^.B['runByAgents']);
      Check(not fDb.Graphs.GraphRunByAgents('drafted'));
      fSvc.LetAgentsRun('drafted', true);
      Check(_Safe(_Safe(fSvc.List)^.Values[1])^.B['runByAgents']);
    finally
      fSvc := nil;
      FreeAndNil(fDb);
    end;
    fDb := THarnessDatabase.Create(fn);
    try
      fSvc := TGraphService.Create(fDb, fRegistry);
      CheckEqual(Listed('before'), 1);
      CheckEqual(TextOf(fSvc.LoadVersion('before', 1)), 'three');
      Check(fSvc.Remove('before'));
      CheckEqual(_Safe(fSvc.Versions('before', 0))^.Count, 0);
    finally
      fSvc := nil;
      FreeAndNil(fDb);
    end;
  finally
    FreeAndNil(fRegistry);
    DeleteFile(fn);
  end;
end;

procedure TTestGraphVersions.ThroughTheServer;
const
  PW = 'a long enough password';
  NAMES: array[TGraphRole] of RawUtf8 = ('vera', 'omar', 'edith', 'adam');
var
  server: TGraphServer;
  users: TGraphUserDynArray;
  clients: array[TGraphRole] of TGraphClient;
  svc: array[TGraphRole] of IGraphService;
  role: TGraphRole;
  all: variant;

  function Refused(aRole: TGraphRole; aCall: integer): boolean;
  begin
    result := false;
    try
      case aCall of
        0:
          svc[aRole].SaveVersion('g', Said('x'), GRAPH_ANY_VERSION, '');
        1:
          svc[aRole].PublishVersion('g', GRAPH_ANY_VERSION, '');
        2:
          svc[aRole].RestoreVersion('g', 1, GRAPH_ANY_VERSION, '');
        3:
          svc[aRole].PruneVersions(1);
        4:
          svc[aRole].ApproveVersion('g', Listed('g'));
      end;
    except
      on E: Exception do
        result := StringToUtf8(E.Message) <> '';
    end;
  end;

  function LastAuthor(aRole: TGraphRole): RawUtf8;
  begin
    all := svc[aRole].Versions('g', 1);
    result := _Safe(_Safe(all)^.Values[0])^.U['author'];
  end;

begin
  OpenService;
  fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
  server := nil;
  FillCharFast(clients, SizeOf(clients), 0);
  try
    users := nil;
    SetLength(users, length(NAMES));
    for role := low(role) to high(role) do
    begin
      users[ord(role)].Name := NAMES[role];
      users[ord(role)].Password := PW;
      users[ord(role)].Role := role;
    end;
    server := TGraphServer.CreateFor(fImpl, users, 18930);
    for role := low(role) to high(role) do
    begin
      clients[role] := TGraphClient.Create('127.0.0.1', 18930, NAMES[role], PW);
      svc[role] := clients[role].Service;
    end;
    // the server says who wrote, whatever the origin which is given
    svc[grEditor].Save('g', Said('one'));
    CheckEqual(LastAuthor(grEditor), 'edith');
    CheckEqual(svc[grEditor].SaveVersion('g', Said('two'), 1, 'mcp:adam'), 2);
    all := svc[grEditor].Versions('g', 0);
    CheckEqual(_Safe(all)^.Count, 2);
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.U['author'], 'edith');
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.U['origin'], 'mcp:adam');
    CheckEqual(_Safe(_Safe(all)^.Values[1])^.U['origin'], 'editor');
    CheckEqual(_Safe(svc[grEditor].Load('g'))^.I['version'], 2);
    CheckEqual(TextOf(svc[grEditor].LoadVersion('g', 1)), 'one');
    // who does not see a graph sees none of its versions
    for role := grViewer to grOperator do
    begin
      CheckEqual(_Safe(svc[role].Versions('g', 0))^.Count, 0);
      Check(VarIsEmptyOrNull(svc[role].LoadVersion('g', 1)));
    end;
    CheckEqual(_Safe(svc[grAdmin].Versions('g', 0))^.Count, 2);
    // once shared, who reads the graph reads what it was
    svc[grEditor].Share('g', true);
    CheckEqual(Listed('g'), 2, 'its owner is not what it is');
    for role := low(role) to high(role) do
    begin
      CheckEqual(_Safe(svc[role].Versions('g', 0))^.Count, 2);
      CheckEqual(TextOf(svc[role].LoadVersion('g', 1)), 'one');
    end;
    // but only who may write it writes it
    for role := grViewer to grOperator do
    begin
      Check(Refused(role, 0), NAMES[role]);
      Check(Refused(role, 1), NAMES[role]);
      Check(Refused(role, 2), NAMES[role]);
      Check(Refused(role, 3), NAMES[role]);
      Check(Refused(role, 4), NAMES[role]);
    end;
    Check(Refused(grEditor, 3), 'forgetting is for the administrators');
    CheckEqual(Listed('g'), 2);
    // somebody else changed it: the reason comes to the client
    CheckEqual(svc[grAdmin].SaveVersion('g', Said('three'), 2, ''), 3);
    CheckEqual(LastAuthor(grViewer), 'adam');
    CheckEqual(Refusal(svc[grEditor], 'g', 2), '[g] changed: it is at version ' +
      '3, and version 2 was read. Load it again before writing it');
    CheckEqual(svc[grEditor].RestoreVersion('g', 2, 3, 'mcp:x'), 4);
    CheckEqual(TextOf(svc[grEditor].Load('g')), 'two');
    all := svc[grEditor].Versions('g', 1);
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.I['restored'], 2);
    // what an agent of edith wrote is approved by who may write it
    Check(not _Safe(_Safe(all)^.Values[0])^.B['approved']);
    CheckEqual(RawUtf8ArrayToCsv(svc[grViewer].ApprovalReasons('g')),
      '[e] is of the kind [test.echo], which does more than compute');
    svc[grAdmin].ApproveVersion('g', 4);
    all := svc[grEditor].Versions('g', 1);
    Check(_Safe(_Safe(all)^.Values[0])^.B['approved']);
    CheckEqual(_Safe(_Safe(all)^.Values[0])^.U['approvedBy'], 'adam');
    CheckEqual(LastAuthor(grEditor), 'edith');
    // what changes a graph in another way has its author too
    svc[grAdmin].Activate('g', true);
    svc[grEditor].Save('g', Said('four'));
    CheckEqual(svc[grAdmin].PublishVersion('g', 5, ''), 6);
    CheckEqual(LastAuthor(grEditor), 'adam');
    svc[grEditor].Save('g', Said('five'));
    svc[grAdmin].Publish('g');
    CheckEqual(LastAuthor(grEditor), 'adam');
    svc[grAdmin].Save('g', Said('six'));
    svc[grEditor].Discard('g');
    CheckEqual(LastAuthor(grEditor), 'edith');
    svc[grEditor].Save('g', Said('seven'));
    svc[grAdmin].Activate('g', false);
    CheckEqual(LastAuthor(grEditor), 'adam');
    CheckEqual(Listed('g'), 12);
    // an old version is not a way to call what its writer does not see
    svc[grAdmin].Save('hidden', Said('x'));
    svc[grAdmin].Share('hidden', false);
    try
      svc[grEditor].ApprovalReasons('hidden');
      Check(false, 'hidden');
    except
      on E: EGraph do
        CheckEqual(StringToUtf8(E.Message), 'Unknown graph [hidden]');
    end;
    svc[grAdmin].Save('g', Said('hidden', 'graph.run', 'graph'));
    svc[grAdmin].Save('g', Said('eight'));
    try
      svc[grEditor].RestoreVersion('g', 13, 14, '');
      Check(false, 'hidden');
    except
      on E: EGraph do
        Check(PosEx('calls an unknown graph', StringToUtf8(E.Message)) > 0);
    end;
    CheckEqual(svc[grAdmin].RestoreVersion('g', 13, 14, ''), 15);
    CheckEqual(svc[grAdmin].PruneVersions(4), 11);
    CheckEqual(_Safe(svc[grViewer].Versions('g', 0))^.Count, 4);
    // removed, and the name is somebody else's
    Check(svc[grAdmin].Remove('g'));
    CheckEqual(_Safe(svc[grAdmin].Versions('g', 0))^.Count, 0);
    CheckEqual(svc[grAdmin].SaveVersion('g', Said('new'), 0, ''), 16);
  finally
    for role := low(role) to high(role) do
    begin
      svc[role] := nil;
      clients[role].Free;
    end;
    server.Free;
    CloseService;
  end;
end;

procedure TTestGraphVersions.KeptByTheDaemon;
var
  config: TGraphDaemonConfig;
  d: TGraphDaemon;
  i: PtrInt;
begin
  config := TGraphDaemonConfig.Create;
  d := nil;
  try
    CheckEqual(config.KeepVersions, 0, 'all of them by default');
    config.Database := '';
    config.KeepVersions := 2;
    d := TGraphDaemon.Create(config, Executable.ProgramFilePath,
      TFakeSecrets.Create);
    for i := 1 to 4 do
      d.Service.Save('g', Said(UInt32ToUtf8(i)));
    CheckEqual(_Safe(d.Service.Versions('g', 0))^.Count, 4);
    d.Idle;
    CheckEqual(_Safe(d.Service.Versions('g', 0))^.Count, 2);
    CheckEqual(TextOf(d.Service.LoadVersion('g', 3)), '3');
    CheckEqual(TextOf(d.Service.Load('g')), '4');
  finally
    d.Free;
    config.Free;
  end;
end;

end.