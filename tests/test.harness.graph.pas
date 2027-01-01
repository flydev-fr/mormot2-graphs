/// regression tests of the runner of the graphs, their templates and their validation
unit test.harness.graph;

interface

{$I mormot.defines.inc}

uses
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.data,
  mormot.core.variants,
  harness.dom.agent,
  harness.dom.flow,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.app.flow,
  harness.app.graph,
  harness.app.nodes.logic,
  harness.app.subgraph,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

type
  /// the runner of the graphs, their templates and their validation
  TTestGraph = class(TGraphTest)
  protected
    fCancel: ICancelToken;
    /// 1 on failure, 2 at the next attempt, 3 after the trigger
    fCancelAt: integer;
    fSaid: RawUtf8;
    procedure OnNode(const aNode: TGraphNodeResult);
  published
    procedure Templates;
    procedure Conditions;
    procedure Validation;
    procedure Branches;
    procedure Failures;
    procedure Injection;
    procedure NodeSettings;
    procedure SubGraphs;
    procedure FailureKinds;
    procedure FailureJournal;
    procedure Review;
  end;


implementation

{ TTestGraph }

procedure TTestGraph.Templates;
var
  scope, v: variant;
  paths: TRawUtf8DynArray;
begin
  scope := _JsonFast('{"in":{"subject":"Hi","n":3,"tags":["x","y"],' +
    '"from":{"name":"Ann"}},"$a":{"answer":"ok"}}');
  CheckEqual(ExpandTemplate('plain', scope), 'plain');
  CheckEqual(ExpandTemplate('{{in.subject}}', scope), 'Hi');
  CheckEqual(ExpandTemplate('<{{ in.subject }}> {{in.n}}', scope), '<Hi> 3');
  CheckEqual(ExpandTemplate('{{in.tags.1}}/{{in.from.name}}', scope), 'y/Ann');
  CheckEqual(ExpandTemplate('{{in.from}}', scope), '{"name":"Ann"}');
  CheckEqual(ExpandTemplate('{{$a.answer}}!', scope), 'ok!');
  CheckEqual(ExpandTemplate('open {{ never closed', scope),
    'open {{ never closed');
  Check(ValueByPath(scope, 'in.tags.0', v));
  CheckEqual(ValueText(v), 'x');
  Check(not ValueByPath(scope, 'in.tags.2', v));
  Check(not ValueByPath(scope, 'in.subject.x', v));
  Check(not ValueByPath(scope, '', v));
  try
    ExpandTemplate('{{in.missing}}', scope);
    Check(false, 'missing');
  except
    on E: EGraph do
      Check(PosEx('in.missing', StringToUtf8(E.Message)) > 0);
  end;
  paths := TemplatePaths('{{a.b}} and {{ $c }}');
  CheckEqual(RawUtf8ArrayToCsv(paths), 'a.b,$c');
end;

procedure TTestGraph.Conditions;
begin
  Check(ConditionMatch('a', 'equals', 'a'));
  Check(not ConditionMatch('a', 'equals', 'A'));
  Check(ConditionMatch('a', 'differs', 'b'));
  Check(ConditionMatch('urgent: call', 'contains', 'urgent'));
  Check(not ConditionMatch('x', 'contains', ''));
  Check(ConditionMatch('invoice 12', 'starts with', 'invoice'));
  Check(ConditionMatch('a.pdf', 'ends with', '.pdf'));
  Check(not ConditionMatch('pdf', 'ends with', 'a.pdf'));
  Check(ConditionMatch('  ', 'is empty', ''));
  Check(ConditionMatch('x', 'is not empty', ''));
  Check(ConditionMatch('10', 'greater than', '9'), 'numbers');
  Check(ConditionMatch('2.5', 'less than', '10'));
  Check(ConditionMatch('b', 'greater than', 'a'), 'texts');
  try
    ConditionMatch('a', 'looks like', 'b');
    Check(false, 'operator');
  except
    on EGraph do
      ;
  end;
end;

procedure TTestGraph.Validation;
var
  g: TGraphDef;

  procedure Expect(const aError: RawUtf8);
  var
    e: TRawUtf8DynArray;
    all: RawUtf8;
  begin
    e := ValidateGraph(g, fRegistry);
    all := RawUtf8ArrayToCsv(e, '; ');
    if aError = '' then
      CheckEqual(all, '')
    else
      Check(PosEx(aError, all) > 0, all);
  end;

begin
  Open;
  try
    g := TGraphDef.Create;
    try
      Expect('no node');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      Expect('');
      g.FromJson(g.ToJson);
      Expect('');
      CheckEqual(length(g.Nodes), 5);
      CheckEqual(length(g.Links), 5);
      CheckEqual(_Safe(g.Nodes[1].Params)^.U['operator'], 'equals');
      g.AddNode('a', 'test.echo');
      Expect('Several nodes are named [a]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddNode('bad id', 'test.echo');
      Expect('invalid identifier');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddNode('x', 'unknown.kind');
      Expect('unknown kind [unknown.kind]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('a', 'nope', 'b', 'in');
      g.AddLink('a', 'out', 'b', 'nope');
      g.AddLink('a', 'out', 'ghost', 'in');
      Expect('Node [a] has no output [nope]');
      Expect('Node [b] has no input [nope]');
      Expect('unknown node [ghost]');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('m', 'out', 'c', 'in');
      Expect('loop');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.AddLink('a', 'out', 'a', 'in');
      Expect('linked to itself');
    finally
      g.Free;
    end;
    g := Diamond;
    try
      g.Nodes[2].Params := _JsonFast('{"text":"{{$m.text}}"}');
      Expect('Node [a] reads [m], which is not before it');
      g.Nodes[2].Params := _JsonFast('{"text":"{{$t.go}} {{$run.go}}"}');
      Expect('');
      g.Nodes[2].Params := _JsonFast('{"text":"{{other.go}}"}');
      Expect('Node [a] reads its unknown input [other]');
      g.Nodes[2].Params := _JsonFast('{"text":"{{$nobody}}"}');
      Expect('unknown node [nobody]');
    finally
      g.Free;
    end;
    g := TGraphDef.Create;
    try
      try
        g.FromJson('[1,2]');
        Check(false, 'not an object');
      except
        on EGraph do
          ;
      end;
      g.FromJson('{"nodes":[{"id":"t","kind":"trigger.manual",' +
        '"layout":{"x":10,"y":20}}],"links":[]}');
      Expect('');
      CheckEqual(_Safe(g.Nodes[0].Layout)^.I['x'], 10);
      Check(PosEx('"layout":{"x":10,"y":20}', g.ToJson) > 0, 'layout is kept');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Branches;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  j: TGraphNodeResultDynArray;
  f: TID;
begin
  Open;
  try
    g := Diamond;
    try
      // the false branch is dead, and the join does not wait for it
      r := Run(g, 'd', '');
      CheckEqual(length(r), 5);
      Check(GraphSucceeded(r));
      Check(Find(r, 't').State = gnCompleted);
      CheckEqual(Find(r, 'c').Route, 'true');
      CheckEqual(_Safe(Find(r, 'a').Output)^.U['text'], 'A yes');
      Check(Find(r, 'b').State = gnSkipped);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"A yes"}');
      CheckEqual(fEcho.Count, 2);
      Check(not Find(r, 'a').Resumed);
      // nothing changed: nothing is executed
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 2);
      Check(Find(r, 't').Resumed);
      Check(Find(r, 'a').Resumed);
      Check(Find(r, 'm').Resumed);
      Check(Find(r, 'b').State = gnSkipped);
      // a title is not an input
      g.Nodes[2].Title := 'Renamed';
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 2, 'title');
      // an edited node, and what depends on it, are executed again
      g.Nodes[2].Params := _JsonFast('{"text":"edited"}');
      r := Run(g, 'd', '');
      CheckEqual(fEcho.Count, 4);
      Check(Find(r, 't').Resumed);
      Check(Find(r, 'c').Resumed);
      Check(not Find(r, 'a').Resumed);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"edited"}');
      // another input takes the other branch
      r := Run(g, 'd', '{"go":"no"}');
      Check(GraphSucceeded(r));
      CheckEqual(Find(r, 'c').Route, 'false');
      Check(Find(r, 'a').State = gnSkipped);
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'], '{"text":"B"}');
      CheckEqual(fEcho.Count, 6);
      // the journal tells the same story
      f := fDb.Flows.Open('d');
      j := JournalNodes(fDb.Flows, f);
      CheckEqual(length(j), 5, 'every node was started once');
      CheckEqual(Find(j, 'c').Route, 'false');
      CheckEqual(_Safe(Find(j, 'm').Output)^.U['text'], '{"text":"B"}');
      // two alive links to the same input make an array
      g.Nodes[1].Kind := 'test.echo';
      g.Nodes[1].Params := _JsonFast('{"text":"both"}');
      g.Links[1].SourcePort := 'out';
      g.Links[2].SourcePort := 'out';
      r := Run(g, 'both', '');
      Check(GraphSucceeded(r));
      CheckEqual(_Safe(Find(r, 'm').Output)^.U['text'],
        '[{"text":"edited"},{"text":"B"}]');
      // a composed value is a text, or JSON when it is an object or an array
      g.AddNode('words', 'compose', '{"value":"Hello {{$t.go}}"}');
      g.AddNode('json', 'compose', '{"value":"{\"who\":\"{{$t.go}}\",\"n\":[1,2]}"}');
      g.AddNode('read', 'compose', '{"value":"{{in.who}} {{in.n.1}}"}');
      g.AddLink('t', 'out', 'words', 'in');
      g.AddLink('t', 'out', 'json', 'in');
      g.AddLink('json', 'out', 'read', 'in');
      r := Run(g, 'both', '');
      CheckEqual(ValueText(Find(r, 'words').Output), 'Hello yes');
      CheckEqual(_Safe(Find(r, 'json').Output)^.U['who'], 'yes');
      CheckEqual(ValueText(Find(r, 'read').Output), 'yes 2');
      // a node which is not linked is executed
      g.AddNode('alone', 'test.echo', '{"text":"{{$run.who}}"}');
      r := Run(g, 'both', '{"who":"me"}');
      CheckEqual(_Safe(Find(r, 'alone').Output)^.U['text'], 'me');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Failures;
var
  g, j: TGraphDef;
  r: TGraphNodeResultDynArray;
  cancel: ICancelToken;
  n: integer;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('x', 'test.echo', '{"text":"boom"}');
      g.AddNode('y', 'test.echo');
      g.AddNode('z', 'test.echo', '{"text":"side"}');
      g.AddLink('t', 'out', 'x', 'in');
      g.AddLink('x', 'out', 'y', 'in');
      g.AddLink('t', 'out', 'z', 'in');
      fEcho.FailText := 'boom';
      r := Run(g, 'f', '');
      Check(not GraphSucceeded(r));
      Check(Find(r, 'x').State = gnFailed);
      Check(PosEx('boom is not accepted', Find(r, 'x').Error) > 0);
      Check(Find(r, 'y').State = gnBlocked, 'after a failure');
      CheckEqual(Find(r, 'y').Error, 'x was not completed');
      Check(Find(r, 'z').State = gnCompleted, 'other branch');
      CheckEqual(fEcho.Count, 2);
      // once fixed, only what failed and what follows is executed
      fEcho.FailText := '';
      r := Run(g, 'f', '');
      Check(GraphSucceeded(r));
      Check(Find(r, 'z').Resumed);
      Check(not Find(r, 'x').Resumed);
      CheckEqual(_Safe(Find(r, 'y').Output)^.U['text'], '{"text":"boom"}');
      CheckEqual(fEcho.Count, 4);
      // a template without value fails its node, not the graph
      g.Nodes[1].Params := _JsonFast('{"text":"{{in.nothing}}"}');
      r := Run(g, 'f', '');
      Check(Find(r, 'x').State = gnFailed);
      Check(PosEx('in.nothing', Find(r, 'x').Error) > 0);
      Check(Find(r, 'y').State = gnBlocked);
      // a node does not run with a part of its inputs
      j := TGraphDef.Create;
      try
        j.AddNode('t', 'trigger.manual');
        j.AddNode('a', 'test.echo', '{"text":"bad"}');
        j.AddNode('b', 'test.echo', '{"text":"good"}');
        j.AddNode('send', 'test.echo');
        j.AddLink('t', 'out', 'a', 'in');
        j.AddLink('t', 'out', 'b', 'in');
        j.AddLink('a', 'out', 'send', 'in');
        j.AddLink('b', 'out', 'send', 'in');
        fEcho.FailText := 'bad';
        n := fEcho.Count;
        r := Run(j, 'join', '');
        fEcho.FailText := '';
        Check(Find(r, 'a').State = gnFailed);
        Check(Find(r, 'b').State = gnCompleted);
        Check(Find(r, 'send').State = gnBlocked, 'half of its inputs');
        CheckEqual(fEcho.Count, n + 2);
      finally
        j.Free;
      end;
      // a cancelled run starts nothing
      cancel := TCancelToken.Create;
      cancel.Cancel;
      r := Run(g, 'cancelled', '', cancel);
      Check(Find(r, 't').State = gnBlocked);
      CheckEqual(Find(r, 't').Error, 'cancelled');
      Check(Find(r, 'x').State = gnBlocked);
      Check(not GraphSucceeded(r), 'a cancelled run did not succeed');
      // an invalid graph is refused
      g.AddLink('y', 'out', 't', 'nope');
      try
        Run(g, 'invalid', '');
        Check(false, 'invalid');
      except
        on E: EGraph do
          Check(PosEx('has no input [nope]', StringToUtf8(E.Message)) > 0);
      end;
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.Injection;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  o: PDocVariantData;
  input: RawUtf8;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"a\":1}"}');
      g.AddNode('j', 'compose',
        '{"value":"{\"name\":\"{{$run.q}}\",\"at\":\"{{$run.lat}}\"}"}');
      g.AddNode('w', 'compose', '{"value":"{{$run.obj}}"}');
      g.AddNode('h', 'http.request',
        '{"url":"http://example.test/s?q={{$run.city}}","method":"POST",' +
        '"body":"{\"q\":\"{{$run.q}}\"}"}');
      g.AddNode('bad', 'http.request',
        '{"url":"http://example.test/","headers":"X-Name: {{$run.head}}"}');
      g.AddNode('s', 'test.echo', '{"text":"x"}');
      g.AddNode('x', 'test.echo', '{"text":"{{$t.a}}"}');
      g.AddLink('t', 'out', 's', 'in');
      g.AddLink('s', 'out', 'x', 'in');
      fEcho.Spoil := true;
      fHttp.Body := '{"lat":48.8566137}';
      input := '{"q":"a\",\"admin\":true,\"x\":\"","lat":48.8566137,' +
        '"obj":"{\"admin\":true}","city":"a&b=c","head":"me\r\nX-Evil: 1"}';
      r := Run(g, 'inj', input);
      // a value can not change the structure of a JSON field
      o := _Safe(Find(r, 'j').Output);
      CheckEqual(o^.U['name'], 'a","admin":true,"x":"');
      Check(o^.GetValueIndex('admin') < 0, 'no member from a value');
      // a number stays a number
      CheckEqual(VariantSaveJson(o^.Value['at']), '48.8566137');
      CheckEqual(VariantSaveJson(_Safe(_Safe(Find(r, 'h').Output)^.
        Value['body'])^.Value['lat']), '48.8566137');
      // a text stays a text
      Check(VarIsStr(Find(r, 'w').Output), 'not parsed');
      // a value can not add a parameter to an URL, nor a header
      CheckEqual(length(fHttp.Calls), 1);
      if length(fHttp.Calls) = 1 then
      begin
        CheckEqual(fHttp.Calls[0].Url, 'http://example.test/s?q=a%26b%3Dc');
        CheckEqual(fHttp.Calls[0].Body, '{"q":"a\",\"admin\":true,\"x\":\""}');
      end;
      Check(Find(r, 'bad').State = gnFailed, 'line feed in a header');
      // a node can not change what the other nodes read
      CheckEqual(_Safe(Find(r, 'x').Output)^.U['text'], '1');
      // and the journal keeps the numbers
      r := Run(g, 'inj', input);
      Check(Find(r, 'j').Resumed);
      CheckEqual(VariantSaveJson(_Safe(Find(r, 'j').Output)^.Value['at']),
        '48.8566137');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.NodeSettings;
var
  g: TGraphDef;
  r: TGraphNodeResultDynArray;
  errors: TRawUtf8DynArray;
  f: TFlow;
  input: variant;
  n: integer;
begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"n\":1}"}');
      g.AddNode('x', 'test.echo', '{"text":"boom"}');
      g.AddNode('h', 'test.echo', '{"text":"{{in.message}}"}');
      g.AddNode('ok', 'test.echo');
      g.AddLink('t', 'out', 'x', 'in');
      g.AddLink('x', 'error', 'h', 'in');
      g.AddLink('x', 'out', 'ok', 'in');
      // an error link needs a node which continues
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 0);
      // a failure follows the error output, and the run goes on
      fEcho.FailText := 'boom';
      r := Run(g, 'err', '');
      Check(GraphSucceeded(r));
      Check(Find(r, 'x').State = gnCompleted);
      CheckEqual(Find(r, 'x').Route, 'error');
      CheckEqual(_Safe(Find(r, 'h').Output)^.U['text'], 'boom is not accepted');
      Check(Find(r, 'ok').State = gnSkipped);
      // without failure, the error output is not followed
      fEcho.FailText := '';
      r := Run(g, 'err2', '');
      CheckEqual(Find(r, 'x').Route, '');
      Check(Find(r, 'h').State = gnSkipped);
      Check(Find(r, 'ok').State = gnCompleted);
      // retries, with a delay
      g.Nodes[1].Settings := _JsonFast('{"retries":2,"retryDelay":0.05}');
      g.Links[1].SourcePort := 'out';
      fEcho.FailUntil := 3;
      r := Run(g, 'retry', '');
      Check(Find(r, 'x').State = gnCompleted);
      CheckEqual(Find(r, 'x').Attempt, 3);
      g.Nodes[1].Settings := _JsonFast('{"retries":1}');
      r := Run(g, 'retry2', '');
      Check(Find(r, 'x').State = gnFailed);
      CheckEqual(Find(r, 'x').Attempt, 2);
      fEcho.FailUntil := 0;
      // a disabled node is as a link
      g.Nodes[1].Settings := _JsonFast('{"disabled":true}');
      g.Nodes[3].Params := _JsonFast('{"text":"{{in.n}}"}');
      n := fEcho.Count;
      r := Run(g, 'off', '');
      CheckEqual(_Safe(Find(r, 'ok').Output)^.U['text'], '1');
      CheckEqual(fEcho.Count, n + 1, 'x was not executed, h has no message');
      // a pinned node gives its pin
      g.Nodes[1].Settings := _JsonFast('{"pin":{"n":7}}');
      n := fEcho.Count;
      r := Run(g, 'off', '');
      CheckEqual(_Safe(Find(r, 'ok').Output)^.U['text'], '7');
      CheckEqual(fEcho.Count, n + 1, 'x was not executed, h has no message');
      Check(Find(r, 't').Resumed);
      // up to a node
      g.Nodes[1].Settings := _ObjFast([]);
      f := TFlow.Create(fDb.Flows, 'partial');
      try
        r := fRunner.Execute(g, f, input, nil, nil, 'x');
      finally
        f.Free;
      end;
      Check(Find(r, 'x').State = gnCompleted);
      Check(Find(r, 'ok').State = gnPending);
      Check(GraphSucceeded(r, true));
      Check(not GraphSucceeded(r));
      // what a graph may not have
      g.Nodes[1].Settings := _JsonFast('{"onError":"maybe"}');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 1);
      g.Nodes[1].Settings := _ObjFast([]);
      g.Nodes[1].Params := _JsonFast('{"txet":"x"}');
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      Check(PosEx('unknown parameter [txet]', errors[0]) > 0);
      g.Nodes[1].Params := _ObjFast([]);
      g.AddNode('T', 'test.echo');
      CheckEqual(length(ValidateGraph(g, fRegistry)), 1, 'same name');
      g.Nodes[4].Id := 'u';
      g.Nodes[4].Kind := 'http.request';
      errors := ValidateGraph(g, fRegistry);
      CheckEqual(length(errors), 1);
      Check(PosEx('needs a value for [URL]', errors[0]) > 0);
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.SubGraphs;
var
  child, g: TGraphDef;
  r: TGraphNodeResultDynArray;
  n: integer;
begin
  Open;
  try
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    child := TGraphDef.Create;
    g := TGraphDef.Create;
    try
      child.AddNode('start', 'trigger.manual');
      child.AddNode('say', 'test.echo', '{"text":"hello {{in.name}}"}');
      child.AddLink('start', 'out', 'say', 'in');
      fDb.Graphs.SaveGraph('greet', child.ToJson);
      g.AddNode('t', 'trigger.manual',
        '{"payload":"{\"people\":[{\"name\":\"Ada\"},{\"name\":\"Bob\"}]}"}');
      g.AddNode('one', 'graph.run',
        '{"graph":"greet","input":"{\"name\":\"{{in.people.0.name}}\"}"}');
      g.AddNode('all', 'graph.run',
        '{"graph":"greet","input":"{{in.people}}","mode":"for each item"}');
      g.AddLink('t', 'out', 'one', 'in');
      g.AddLink('t', 'out', 'all', 'in');
      CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
      r := Run(g, 'graph/parent/1', '');
      Check(GraphSucceeded(r));
      CheckEqual(_Safe(Find(r, 'one').Output)^.U['text'], 'hello Ada');
      CheckEqual(VariantSaveJson(Find(r, 'all').Output),
        '[{"text":"hello Ada"},{"text":"hello Bob"}]');
      CheckEqual(fEcho.Count, 3);
      // nothing changed: nothing is executed
      r := Run(g, 'graph/parent/1', '');
      Check(Find(r, 'all').Resumed);
      CheckEqual(fEcho.Count, 3);
      // the called graph changed: its callers are executed again
      child.Nodes[1].Params := _JsonFast('{"text":"bye {{in.name}}"}');
      fDb.Graphs.SaveGraph('greet', child.ToJson);
      r := Run(g, 'graph/parent/1', '');
      Check(not Find(r, 'all').Resumed);
      CheckEqual(_Safe(Find(r, 'one').Output)^.U['text'], 'bye Ada');
      CheckEqual(fEcho.Count, 6);
      // a failure in the called graph is a failure of the node
      fEcho.FailText := 'bye Cy';
      g.Nodes[0].Params := _JsonFast(
        '{"payload":"{\"people\":[{\"name\":\"Ada\"},{\"name\":\"Bob\"},{\"name\":\"Cy\"},{\"name\":\"Di\"}]}"}');
      n := fEcho.Count;
      r := Run(g, 'graph/parent/1', '');
      Check(Find(r, 'all').State = gnFailed);
      Check(PosEx('[greet] failed at [say]', Find(r, 'all').Error) > 0);
      CheckEqual(fEcho.Count, n + 1, 'Ada and Bob are kept, Cy fails, Di is not tried');
      fEcho.FailText := '';
      r := Run(g, 'graph/parent/1', '');
      CheckEqual(_Safe(Find(r, 'all').Output)^.Count, 4);
      CheckEqual(fEcho.Count, n + 3, 'Cy and Di');
      // a graph which calls itself ends
      g.Nodes[1].Params := _JsonFast('{"graph":"loop"}');
      fDb.Graphs.SaveGraph('loop', g.ToJson);
      r := Run(g, 'graph/loop/1', '');
      Check(Find(r, 'one').State = gnFailed);
      Check(PosEx('calls itself', Find(r, 'one').Error) > 0, Find(r, 'one').Error);
      // an unknown graph
      g.Nodes[1].Params := _JsonFast('{"graph":"nothing"}');
      r := Run(g, 'graph/parent/2', '');
      Check(PosEx('Unknown graph [nothing]', Find(r, 'one').Error) > 0);
      // a result which is never kept
      g.Nodes[2].Settings := _JsonFast('{"cache":"never"}');
      r := Run(g, 'graph/parent/3', '');
      n := fEcho.Count;
      r := Run(g, 'graph/parent/3', '');
      Check(not Find(r, 'all').Resumed);
      Check(Find(r, 't').Resumed);
      CheckEqual(fEcho.Count, n, 'its own nodes are kept by their journal');
    finally
      g.Free;
      child.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.FailureKinds;
var
  g, g2: TGraphDef;
  r: TGraphNodeResultDynArray;
  before: integer;

  function Said(const aFlow, aParams, aSettings: RawUtf8): RawUtf8;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    g.Nodes[1].Settings := _JsonFast(aSettings);
    r := Run(g, aFlow, '');
    result := _Safe(Find(r, 'k').Output)^.U['text'];
  end;

begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('h', 'http.request', '{"url":"https://example.test/a"}');
      g.AddNode('k', 'test.echo',
        '{"text":"{{in.kind}} {{in.status}} {{in.attempt}} {{in.node}}"}');
      g.AddLink('t', 'out', 'h', 'in');
      g.AddLink('h', 'error', 'k', 'in');
      // a server which answers an error
      fHttp.Status := 404;
      fHttp.Body := 'nothing here';
      CheckEqual(Said('k1', '{"url":"https://example.test/a"}',
        '{"onError":"continue"}'), 'status 404 1 h');
      CheckEqual(Find(r, 'h').ErrorKind, 'status');
      CheckEqual(Find(r, 'h').ErrorStatus, 404);
      Check(PosEx('returned 404', Find(r, 'h').Error) > 0);
      Check(PosEx('"errorKind":"status"',
        VariantSaveJson(ToVariant(Find(r, 'h')))) > 0);
      // the last attempt is the one which is told
      before := length(fHttp.Calls);
      CheckEqual(Said('k2', '{"url":"https://example.test/b"}',
        '{"onError":"continue","retries":2,"retryDelay":0}'), 'status 404 3 h');
      CheckEqual(length(fHttp.Calls), before + 3);
      // what the node was given is not what it needs
      CheckEqual(Said('k3', '{"url":"file:///etc/passwd"}',
        '{"onError":"continue"}'), 'node 0 1 h');
      // a credential which is not stored
      CheckEqual(Said('k4', '{"url":"https://example.test/c",' +
        '"auth":"credential","credential":"nobody"}',
        '{"onError":"continue"}'), 'credential 0 1 h');
      // without an error output to follow, the node says it too
      g2 := TGraphDef.Create;
      try
        g2.AddNode('t', 'trigger.manual');
        g2.AddNode('h', 'http.request', '{"url":"https://example.test/d"}');
        g2.AddLink('t', 'out', 'h', 'in');
        r := Run(g2, 'k5', '');
      finally
        g2.Free;
      end;
      Check(Find(r, 'h').State = gnFailed);
      CheckEqual(Find(r, 'h').ErrorKind, 'status');
      CheckEqual(Find(r, 'h').ErrorStatus, 404);
      // a failure which the graph asked for
      g.Nodes[1].Kind := 'stop';
      CheckEqual(Said('k6', '{"mode":"fail the run","message":"enough"}',
        '{"onError":"continue"}'), 'raised 0 1 h');
      CheckEqual(Find(r, 'h').Error, 'enough');
    finally
      g.Free;
    end;
  finally
    Close;
  end;
end;

procedure TTestGraph.OnNode(const aNode: TGraphNodeResult);
begin
  if (fCancelAt = 3) and (aNode.Id = 't') and (aNode.State = gnCompleted) then
    fCancel.Cancel;
  if aNode.Id <> 'h' then
    exit;
  Append(fSaid, [ToText(aNode.State), ' ', aNode.Attempt, ' ', aNode.ErrorKind,
    ' ', aNode.ErrorStatus, ';']);
  if fCancel = nil then
    exit;
  if ((fCancelAt = 1) and
      (aNode.State = gnFailed)) or
     ((fCancelAt = 2) and
      (aNode.State = gnRunning) and
      (aNode.Attempt = 2)) then
    fCancel.Cancel;
end;

procedure TTestGraph.FailureJournal;
var
  g: TGraphDef;
  r, j: TGraphNodeResultDynArray;
  steps: TOrmFlowStepObjArray;
  rec: TOrmFlowStep;
  before, i, n: integer;

  function Exec(const aFlow, aParams, aSettings: RawUtf8): TGraphNodeResultDynArray;
  var
    f: TFlow;
    input: variant;
  begin
    g.Nodes[1].Params := _JsonFast(aParams);
    g.Nodes[1].Settings := _JsonFast(aSettings);
    fSaid := '';
    f := TFlow.Create(fDb.Flows, aFlow, fCancel);
    try
      result := fRunner.Execute(g, f, input, OnNode);
    finally
      f.Free;
    end;
    // what the journal says once the run is over
    j := JournalNodes(fDb.Flows, fDb.Flows.Open(aFlow));
  end;

begin
  Open;
  try
    g := TGraphDef.Create;
    try
      g.AddNode('t', 'trigger.manual');
      g.AddNode('h', 'http.request', '{"url":"https://example.test/a"}');
      g.AddNode('k', 'test.echo',
        '{"text":"{{in.kind}} {{in.status}} {{in.attempt}} {{in.node}}"}');
      g.AddLink('t', 'out', 'h', 'in');
      g.AddLink('h', 'error', 'k', 'in');
      fHttp.Status := 404;
      fHttp.Body := 'nothing here';
      // each attempt is told with the sort of its failure, as it happens
      r := Exec('j1', '{"url":"https://example.test/a"}',
        '{"onError":"continue","retries":1,"retryDelay":0}');
      CheckEqual(_Safe(Find(r, 'k').Output)^.U['text'], 'status 404 2 h');
      CheckEqual(fSaid, 'running 1  0;failed 1 status 404;running 2  0;' +
        'failed 2 status 404;completed 2 status 404;');
      // and the journal keeps it: a failure which continues stays a failure
      Check(Find(j, 'h').State = gnFailed);
      CheckEqual(Find(j, 'h').ErrorKind, 'status');
      CheckEqual(Find(j, 'h').ErrorStatus, 404);
      CheckEqual(Find(j, 'h').Attempt, 2);
      Check(PosEx('"errorKind":"status","errorStatus":404',
        VariantSaveJson(ToVariant(Find(j, 'h')))) > 0);
      Check(Find(j, 'k').State = gnCompleted);
      CheckEqual(Find(j, 'k').ErrorKind, '');
      steps := fDb.Flows.Steps(fDb.Flows.Open('j1'));
      n := 0;
      for i := 0 to high(steps) do
        if steps[i].Key = 'h' then
        begin
          inc(n);
          CheckEqual(steps[i].ErrorKind, 'status');
          CheckEqual(steps[i].ErrorStatus, 404);
        end
        else
          CheckEqual(steps[i].ErrorKind, '');
      CheckEqual(n, 2, 'every attempt');
      ObjArrayClear(steps);
      // cancelled after a failure: no other attempt, its error output is not
      // followed, and what failed is still what is told
      fCancel := TCancelToken.Create;
      fCancelAt := 1;
      before := length(fHttp.Calls);
      r := Exec('j2', '{"url":"https://example.test/a"}',
        '{"onError":"continue","retries":2,"retryDelay":0}');
      CheckEqual(length(fHttp.Calls), before + 1);
      Check(Find(r, 'h').State = gnFailed);
      Check(PosEx('returned 404', Find(r, 'h').Error) > 0);
      CheckEqual(Find(r, 'h').ErrorKind, 'status');
      CheckEqual(Find(r, 'h').ErrorStatus, 404);
      CheckEqual(Find(r, 'h').Attempt, 1);
      Check(Find(r, 'k').State = gnBlocked);
      CheckEqual(Find(r, 'k').ErrorKind, '');
      CheckEqual(Find(j, 'h').ErrorKind, 'status');
      CheckEqual(Find(j, 'h').ErrorStatus, 404);
      CheckEqual(length(j), 2, 'k was not started');
      // cancelled while it waits for its next attempt: this attempt did not
      // call the server, and does not say what the one before said
      fCancel := TCancelToken.Create;
      fCancelAt := 2;
      before := length(fHttp.Calls);
      r := Exec('j3', '{"url":"https://example.test/a"}',
        '{"onError":"continue","retries":2,"retryDelay":30}');
      CheckEqual(length(fHttp.Calls), before + 1);
      Check(Find(r, 'h').State = gnFailed);
      CheckEqual(Find(r, 'h').Error, 'cancelled');
      CheckEqual(Find(r, 'h').ErrorKind, 'cancelled');
      CheckEqual(Find(r, 'h').ErrorStatus, 0);
      CheckEqual(Find(r, 'h').Attempt, 2);
      Check(Find(r, 'k').State = gnBlocked);
      CheckEqual(fSaid, 'running 1  0;failed 1 status 404;running 2  0;' +
        'failed 2 cancelled 0;');
      Check(Find(j, 'h').State = gnFailed);
      CheckEqual(Find(j, 'h').Error, 'cancelled');
      CheckEqual(Find(j, 'h').ErrorKind, 'cancelled');
      CheckEqual(Find(j, 'h').ErrorStatus, 0);
      // The running event may cancel even a retry without a delay.
      fCancel := TCancelToken.Create;
      before := length(fHttp.Calls);
      r := Exec('immediate', '{"url":"https://example.test/a"}',
        '{"onError":"continue","retries":2,"retryDelay":0}');
      CheckEqual(length(fHttp.Calls), before + 1);
      CheckEqual(Find(r, 'h').ErrorKind, 'cancelled');
      CheckEqual(Find(r, 'h').ErrorStatus, 0);
      // a cancelled run starts nothing: nothing failed, nothing is written
      r := Exec('j4', '{"url":"https://example.test/a"}',
        '{"onError":"continue"}');
      Check(Find(r, 'h').State = gnBlocked);
      CheckEqual(Find(r, 't').Error, 'cancelled');
      CheckEqual(Find(r, 't').ErrorKind, '');
      CheckEqual(Find(r, 'h').ErrorKind, '');
      CheckEqual(length(j), 0);
      fCancel := TCancelToken.Create;
      fCancelAt := 3;
      r := Exec('preparation', '{"url":"https://example.test/{{in.missing}}"}',
        '{"onError":"continue"}');
      Check(Find(r, 'h').Route <> 'error');
      Check(Find(r, 'k').State = gnBlocked);
      fCancel := nil;
      fCancelAt := 0;
      // what could not be prepared is a failure as another
      before := length(fHttp.Calls);
      r := Exec('j5', '{"url":"https://example.test/{{in.missing}}"}',
        '{"onError":"continue"}');
      CheckEqual(length(fHttp.Calls), before);
      CheckEqual(Find(r, 'h').Route, 'error');
      CheckEqual(Find(r, 'h').ErrorKind, 'node');
      CheckEqual(Find(r, 'h').ErrorStatus, 0);
      CheckEqual(_Safe(Find(r, 'k').Output)^.U['text'], 'node 0 0 h');
      g.Links[1].SourcePort := 'out';
      r := Exec('j6', '{"url":"https://example.test/{{in.missing}}"}', '{}');
      Check(Find(r, 'h').State = gnFailed);
      CheckEqual(Find(r, 'h').ErrorKind, 'node');
      CheckEqual(Find(r, 'h').ErrorStatus, 0);
      // a failure which was stored before its sort was kept has none
      rec := TOrmFlowStep.Create;
      try
        rec.Flow := fDb.Flows.Open('j7');
        rec.Key := 'h';
        rec.Attempt := 1;
        rec.State := fsFailed;
        rec.Error := 'before';
        fDb.Flows.Save(rec);
      finally
        rec.Free;
      end;
      j := JournalNodes(fDb.Flows, fDb.Flows.Open('j7'));
      Check(Find(j, 'h').State = gnFailed);
      CheckEqual(Find(j, 'h').Error, 'before');
      CheckEqual(Find(j, 'h').ErrorKind, '');
      CheckEqual(Find(j, 'h').ErrorStatus, 0);
    finally
      g.Free;
    end;
  finally
    fCancel := nil;
    fCancelAt := 0;
    Close;
  end;
end;

procedure TTestGraph.Review;
var
  g, kid: TGraphDef;
  r: TGraphNodeResultDynArray;
  scope, v, input: variant;
  n: integer;
  impl: TGraphService;
  svc: IGraphService;
  id: Int64;

  function Refused(aKind: TNodeFieldKind; const aText: RawUtf8): boolean;
  var
    res, value: variant;
  begin
    result := false;
    RawUtf8ToVariant(aText, value);
    try
      res := ExpandField(aKind, value, scope);
    except
      on EGraph do
        result := true;
    end;
  end;

begin
  Open;
  g := TGraphDef.Create;
  kid := TGraphDef.Create;
  try
    // a pinned node with several outputs follows the one it is told
    g.AddNode('t', 'trigger.manual');
    g.AddNode('c', 'condition', '{"value":"a","operator":"equals","operand":"a"}');
    g.AddNode('yes', 'test.echo', '{"text":"yes"}');
    g.AddNode('no', 'test.echo', '{"text":"no"}');
    g.AddLink('t', 'out', 'c', 'in');
    g.AddLink('c', 'true', 'yes', 'in');
    g.AddLink('c', 'false', 'no', 'in');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1}}');
    Check(ValidateGraph(g, fRegistry) <> nil, 'a pin without its output');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1},"pinRoute":"maybe"}');
    Check(ValidateGraph(g, fRegistry) <> nil, 'a pin to an unknown output');
    g.Nodes[1].Settings := _JsonFast('{"pin":{"x":1},"pinRoute":"false"}');
    CheckEqual(RawUtf8ArrayToCsv(ValidateGraph(g, fRegistry)), '');
    r := Run(g, 'pinned', '');
    Check(Find(r, 'yes').State = gnSkipped, 'not both outputs');
    Check(Find(r, 'no').State = gnCompleted);
    // disabled with several outputs: none is followed
    g.Nodes[1].Settings := _JsonFast('{"disabled":true}');
    r := Run(g, 'off', '');
    Check(Find(r, 'yes').State = gnSkipped);
    Check(Find(r, 'no').State = gnSkipped);
    // a disabled trigger starts nothing
    g.Nodes[1].Settings := _JsonFast('{}');
    g.Nodes[0].Settings := _JsonFast('{"disabled":true}');
    r := Run(g, 'notrigger', '');
    Check(Find(r, 'c').State = gnSkipped, 'a disabled trigger fired');
    Check(Find(r, 'yes').State = gnSkipped);
    // nor does a pinned trigger which is not the one which fired
    g.Nodes[0].Settings := _JsonFast('{"pin":{"a":1}}');
    r := Run(g, 'othertrigger', '{"_trigger":"another"}');
    Check(Find(r, 'c').State = gnSkipped, 'a pinned trigger fired');
    r := Run(g, 'thistrigger', '{"_trigger":"t"}');
    Check(Find(r, 'yes').State = gnCompleted);
    // what started a graph does not stop the graphs it calls
    kid.AddNode('start', 'trigger.manual');
    kid.AddNode('e', 'test.echo', '{"text":"kid {{in.n}}"}');
    kid.AddLink('start', 'out', 'e', 'in');
    fDb.Graphs.SaveGraph('kid', kid.ToJson);
    fRegistry.Register(TSubGraphNode.Create(fDb.Graphs, fDb.Flows, fRegistry));
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('hook', 'trigger.manual');
    g.AddNode('sub', 'graph.run', '{"graph":"kid"}');
    g.AddLink('hook', 'out', 'sub', 'in');
    r := Run(g, 'caller', '{"_trigger":"hook","n":4}');
    Check(Find(r, 'sub').State = gnCompleted);
    CheckEqual(_Safe(Find(r, 'sub').Output)^.U['text'], 'kid 4');
    // a failure which continues is tried again by the next execution
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual');
    g.AddNode('e', 'test.echo', '{"text":"boom"}');
    g.AddNode('h', 'test.echo', '{"text":"handled {{in.message}}"}');
    g.AddNode('after', 'test.echo', '{"text":"after"}');
    g.AddLink('t', 'out', 'e', 'in');
    g.AddLink('e', 'error', 'h', 'in');
    g.AddLink('e', 'out', 'after', 'in');
    g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
    fEcho.FailText := 'boom';
    r := Run(g, 'again', '');
    CheckEqual(Find(r, 'e').Route, 'error');
    Check(Find(r, 'e').Error <> '', 'a failure which continues is shown');
    Check(Find(r, 'h').State = gnCompleted);
    Check(Find(r, 'after').State = gnSkipped);
    fEcho.FailText := '';
    n := fEcho.Count;
    r := Run(g, 'again', '');
    CheckEqual(Find(r, 'e').Route, '', 'tried again');
    CheckEqual(Find(r, 'e').Error, '');
    Check(Find(r, 'after').State = gnCompleted);
    Check(Find(r, 'h').State = gnSkipped);
    CheckEqual(fEcho.Count, n + 2);
    // changing what a failure does runs nothing again
    g.Nodes[1].Settings := _JsonFast('{"onError":"stop"}');
    g.Links[1].SourcePort := 'out';
    n := fEcho.Count;
    r := Run(g, 'again', '');
    Check(Find(r, 'e').Resumed, 'onError is not a reason to run again');
    CheckEqual(fEcho.Count, n, 'nothing again');
    // a parameter without a value is a failure which continues too
    g.Links[1].SourcePort := 'error';
    g.Nodes[1].Settings := _JsonFast('{"onError":"continue"}');
    g.Nodes[1].Params := _JsonFast('{"text":"{{in.missing}}"}');
    r := Run(g, 'novalue', '');
    CheckEqual(Find(r, 'e').Route, 'error');
    Check(Find(r, 'h').State = gnCompleted, 'the error branch is followed');
    Check(PosEx('has no value', _Safe(Find(r, 'h').Output)^.U['text']) > 0);
    // what looks like JSON and is not is refused, not filled as a text
    scope := _JsonFast('{"in":{"n":"1,\"admin\":true","p":"../../admin?x=1",' +
      '"u":"https://other.example.org/a?b=1","a":"q?z","m":"GET\r\nX-A: 1"}}');
    // a value out of quotes is one value, whatever it contains
    RawUtf8ToVariant('{"n":{{in.n}},"t":"a {{in.n}}"}', v);
    v := ExpandField(nfJson, v, scope);
    CheckEqual(_Safe(v)^.Count, 2, 'no member from a value');
    CheckEqual(_Safe(v)^.U['n'], '1,"admin":true');
    CheckEqual(_Safe(v)^.U['t'], 'a 1,"admin":true');
    Check(Refused(nfJson, '{"n":"{{in.n}}",}'));
    Check(not Refused(nfJson, '{"n":"{{in.n}}"}'));
    Check(not Refused(nfJson, 'plain {{in.a}}'));
    // a value does not leave its place in the path of an URL
    RawUtf8ToVariant('https://x.example.org/users/{{in.p}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://x.example.org/users/..%2F..%2Fadmin%3Fx%3D1');
    RawUtf8ToVariant('https://x.example.org/{{in.a}}/y?k={{in.a}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://x.example.org/q%3Fz/y?k=q%3Fz');
    // but a whole URL may come from a value
    RawUtf8ToVariant('{{in.u}}', v);
    CheckEqual(ValueText(ExpandField(nfUrl, v, scope)),
      'https://other.example.org/a?b=1');
    // a choice is one of its choices
    g.Nodes := nil;
    g.Links := nil;
    g.AddNode('t', 'trigger.manual', '{"payload":"{\"m\":\"GET\\r\\nX-A: 1\"}"}');
    g.AddNode('c', 'condition', '{"value":"a","operator":"{{in.m}}","operand":"a"}');
    g.AddLink('t', 'out', 'c', 'in');
    r := Run(g, 'choice', '');
    Check(Find(r, 'c').State = gnFailed, 'a choice out of its list');
    // the budget of the service is not raised by a graph
    impl := TGraphService.Create(fDb, fRegistry);
    svc := impl;
    try
      impl.MaxUsd := 1;
      impl.Concurrency := 1;
      fEcho.Usd := 1;
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual');
      g.AddNode('e1', 'test.echo', '{"text":"1"}');
      g.AddNode('e2', 'test.echo', '{"text":"2 {{in.text}}"}');
      g.AddNode('e3', 'test.echo', '{"text":"3 {{in.text}}"}');
      g.AddLink('t', 'out', 'e1', 'in');
      g.AddLink('e1', 'out', 'e2', 'in');
      g.AddLink('e2', 'out', 'e3', 'in');
      g.Settings := _JsonFast('{"maxUsd":100}');
      svc.Save('greedy', g.ToVariant);
      n := fEcho.Count;
      id := svc.Start('greedy', input, 0);
      Check(impl.WaitFor(id, 10000));
      CheckEqual(fEcho.Count, n + 1, 'the smallest budget');
      Check(_Safe(svc.Run(id))^.U['state'] <> 'completed');
      // and it holds inside the graphs which are called
      impl.MaxUsd := 2;
      g.Settings := _JsonFast('{}');
      g.Nodes := nil;
      g.Links := nil;
      g.AddNode('t', 'trigger.manual', '{"payload":"{\"list\":[{\"n\":1},{\"n\":2},{\"n\":3},{\"n\":4},{\"n\":5}]}"}');
      g.AddNode('each', 'graph.run',
        '{"graph":"kid","input":"{{in.list}}","mode":"for each item"}');
      g.AddLink('t', 'out', 'each', 'in');
      svc.Save('spender', g.ToVariant);
      n := fEcho.Count;
      id := svc.Start('spender', input, 0);
      Check(impl.WaitFor(id, 10000));
      v := svc.Run(id);
      CheckEqual(fEcho.Count, n + 2, _Safe(v)^.U['error']);
      Check(_Safe(v)^.U['state'] <> 'completed', 'out of budget');
    finally
      fEcho.Usd := 0;
      svc := nil;
    end;
  finally
    fEcho.FailText := '';
    kid.Free;
    g.Free;
    Close;
  end;
end;

end.
