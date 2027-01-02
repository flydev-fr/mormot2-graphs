/// a case to improve an agent, captured from a stored run
unit test.harness.graph.capture;

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.core.test,
  harness.dom.agent,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.dom.graph.store,
  harness.app.agent.version,
  harness.app.graph.capture,
  harness.infra.store.orm;

type
  /// no model and no service here: a run is stored as a service leaves it,
  // then captured
  TTestGraphCapture = class(TSynTestCase)
  protected
    fDb: THarnessDatabase;
    fWriter: TAgentWriter;
    fGraph: TGraphDef;
    fPrompt: RawUtf8;
    fTurns: integer;
    fRec: TOrmGraphRun;
    procedure Open;
    procedure Close;
    /// approve and publish a new version of an agent
    procedure Publish(const aUser, aName: RawUtf8; const aDefinition: variant;
      aBase: integer);
    /// the run and its graph as they are when everything is accepted
    procedure Base;
    /// the parameters of the agent node
    procedure Node(const aParams: RawUtf8);
    procedure Bound(const aVersions: RawUtf8);
    procedure Done(const aNodes: RawUtf8);
    function Capture(const aUser: RawUtf8 = ''; const aNode: RawUtf8 = 'w';
      const aExpected: RawUtf8 = 'Cats purr softly.';
      const aDomain: RawUtf8 = 'letters'; aHoldout: boolean = false): variant;
    procedure Refused(const aWhy: RawUtf8; const aUser: RawUtf8 = '';
      const aNode: RawUtf8 = 'w'; const aExpected: RawUtf8 = 'Cats purr softly.';
      const aDomain: RawUtf8 = 'letters');
  published
    /// the prompt the model received, the version it ran as, its settings
    procedure Captured;
    /// what the node received: several links, a branch which was not taken
    procedure Inputs;
    /// the run of another user is as one which is not there
    procedure Ownership;
    /// a run or a node whose answer is not surely the one of this prompt
    procedure Sources;
    /// tools, files, a structured answer, another provider, a draft
    procedure Unsupported;
  end;

implementation

const
  LOCAL_MODEL = 'small.gguf';
  LOCAL = 'this computer';
  PROMPT = 'Write about {{in.topic}} for {{$run.reader}}, as {{$t.tone}}.';
  RENDERED = 'Write about cats for Ann, as calm.';
  PARAMS = '{"agentRef":"helper","version":1,"prompt":"' + PROMPT + '"}';
  BOUND_ONE = '[{"execution":1,"node":"w","name":"helper","version":1}]';
  TRIGGER = '"t":{"id":"t","state":"completed","output":{"topic":"cats",' +
    '"tone":"calm"},"route":"","attempt":1}';
  ANSWER = '"w":{"id":"w","state":"completed","output":{"answer":"Cats purr.",' +
    '"tree":"","session":3},"route":"","attempt":1}';

procedure TTestGraphCapture.Open;
begin
  fDb := THarnessDatabase.Create('');
  fWriter := TAgentWriter.Create(fDb.AgentVersions, fDb.Trees);
  fRec := TOrmGraphRun.Create;
  // version 1 is the one the run is bound to, version 2 the published one,
  // version 3 a draft
  Publish('', 'helper', _ObjFast(['model', LOCAL_MODEL, 'provider', LOCAL,
    'systemPrompt', 'Be brief.']), 0);
  Publish('', 'helper', _ObjFast(['model', LOCAL_MODEL, 'provider', LOCAL,
    'systemPrompt', 'Be long.']), 1);
  fWriter.SaveAgentVersion('', 'helper', _ObjFast(['model', LOCAL_MODEL,
    'provider', LOCAL, 'systemPrompt', 'Be a draft.']), 2);
  Publish('', 'remote', _ObjFast(['model', 'some-model',
    'systemPrompt', 'Be brief.']), 0);
  Publish('', 'scribe', _ObjFast(['model', LOCAL_MODEL, 'provider', LOCAL,
    'systemPrompt', 'Be brief.', 'write', true]), 0);
  Publish('alice', 'helper', _ObjFast(['model', LOCAL_MODEL, 'provider', LOCAL,
    'systemPrompt', 'Be Alice''s.']), 0);
  Base;
end;

procedure TTestGraphCapture.Close;
begin
  FreeAndNil(fGraph);
  FreeAndNil(fRec);
  FreeAndNil(fWriter);
  FreeAndNil(fDb);
end;

procedure TTestGraphCapture.Publish(const aUser, aName: RawUtf8;
  const aDefinition: variant; aBase: integer);
var
  version: integer;
begin
  version := fWriter.SaveAgentVersion(aUser, aName, aDefinition, aBase);
  fWriter.ApproveAgentVersion(aUser, aName, version);
  fWriter.PublishAgent(aUser, aName, version);
end;

procedure TTestGraphCapture.Base;
begin
  FreeAndNil(fGraph);
  fGraph := TGraphDef.Create;
  fGraph.AddNode('t', 'trigger.manual');
  fGraph.AddNode('w', 'agent', PARAMS);
  fGraph.AddLink('t', 'out', 'w', 'in');
  fRec.Target := '';
  fPrompt := RENDERED;
  fTurns := 1;
  fRec.Graph := 'letters';
  fRec.State := grCompleted;
  fRec.Execution := 1;
  fRec.AgentScope := '@';
  fRec.Origin := '';
  fRec.Author := '';
  fRec.Caller := gcUser;
  fRec.Input := _JsonFast('{"reader":"Ann"}');
  Bound(BOUND_ONE);
  Done('{' + TRIGGER + ',' + ANSWER + '}');
end;

procedure TTestGraphCapture.Node(const aParams: RawUtf8);
begin
  fGraph.Nodes[fGraph.IndexOf('w')].Params := _JsonFast(aParams);
end;

procedure TTestGraphCapture.Bound(const aVersions: RawUtf8);
begin
  fRec.AgentVersions := _JsonFast(aVersions);
end;

procedure TTestGraphCapture.Done(const aNodes: RawUtf8);
begin
  fRec.Nodes := _JsonFast(aNodes);
end;

function TTestGraphCapture.Capture(const aUser, aNode, aExpected,
  aDomain: RawUtf8; aHoldout: boolean): variant;
var
  original: TOrmAgentSession;
  nodes: variant;
begin
  original := TOrmAgentSession.Create;
  try
    original.Model := LOCAL_MODEL;
    original.Stop := asCompleted;
    original.Turns := fTurns;
    original.Prompt := fPrompt;
    original.Answer := 'Cats purr.';
    nodes := fRec.Nodes;
    if _Safe(nodes)^.GetValueIndex('w') >= 0 then
      _Safe(nodes)^.O['w']^.I['session'] := fDb.Sessions.Save(original);
    fRec.Nodes := nodes;
  finally
    original.Free;
  end;
  fRec.Definition := fGraph.ToJson;
  fDb.Graphs.SaveRun(fRec);
  result := CaptureAgentCase(fDb.Graphs, fWriter, aUser, fRec.IDValue, aNode,
    aDomain, aExpected, aHoldout, fDb.Sessions);
end;

procedure TTestGraphCapture.Refused(const aWhy, aUser, aNode, aExpected,
  aDomain: RawUtf8);
begin
  try
    Capture(aUser, aNode, aExpected, aDomain);
    Check(false, Utf8ToString(aWhy));
  except
    on E: EGraph do
      Check(true);
  end;
  // each refusal starts from what is accepted
  Base;
end;

procedure TTestGraphCapture.Captured;
var
  c: variant;
  d, def: PDocVariantData;
begin
  Open;
  try
    c := Capture;
    d := _Safe(c);
    Check(d^.IsObject);
    // it is not stored yet: who stores it numbers it
    Check(d^.GetValueIndex('id') < 0);
    CheckEqual(d^.I['run'], fRec.IDValue);
    CheckEqual(d^.U['node'], 'w');
    CheckEqual(d^.U['domain'], 'letters');
    Check(not d^.B['holdout']);
    CheckEqual(d^.U['agent'], 'helper');
    // the version it ran as, and not the one which is published now
    CheckEqual(d^.I['version'], 1);
    CheckEqual(d^.U['prompt'], RENDERED);
    CheckEqual(d^.U['expected'], 'Cats purr softly.');
    def := d^.O['definition'];
    CheckEqual(def^.U['systemPrompt'], 'Be brief.');
    CheckEqual(def^.U['model'], LOCAL_MODEL);
    CheckEqual(def^.U['provider'], LOCAL);
    Check(not def^.B['write']);
    CheckEqual(def^.U['harness'], '');
    CheckEqual(def^.I['maxTurns'], 20, 'every setting, as it is stored');
    // nothing else: no answer of the run, no output of another node
    CheckEqual(d^.Count, 9);
    // with no expected answer, the one the run gave is
    c := Capture('', 'w', '');
    CheckEqual(_Safe(c)^.U['expected'], 'Cats purr.');
    c := Capture('', 'w', 'x', 'mail.support-2', true);
    Check(_Safe(c)^.B['holdout']);
    CheckEqual(_Safe(c)^.U['domain'], 'mail.support-2');
    // a node which pins nothing ran as the version which was published then
    Node('{"agentRef":"helper","prompt":"' + PROMPT + '"}');
    Bound('[{"execution":1,"node":"w","name":"helper","version":2}]');
    c := Capture;
    CheckEqual(_Safe(c)^.I['version'], 2);
    CheckEqual(_Safe(c)^.O['definition']^.U['systemPrompt'], 'Be long.');
    // only the last execution says what the stored answer is the one of
    Base;
    fRec.Execution := 2;
    Bound('[{"execution":1,"node":"w","name":"helper","version":2},' +
      '{"execution":2,"node":"w","name":"helper","version":1}]');
    c := Capture;
    CheckEqual(_Safe(c)^.I['version'], 1);
    // a run which went on by itself bound the same version twice
    Base;
    Bound('[{"execution":1,"node":"w","name":"helper","version":1},' +
      '{"execution":1,"node":"w","name":"helper","version":1}]');
    CheckEqual(_Safe(Capture)^.I['version'], 1);
    // the prompt of a node which says none is what it received
    Base;
    Node('{"agentRef":"helper","version":1}');
    fPrompt := '{"topic":"cats","tone":"calm"}';
    CheckEqual(_Safe(Capture)^.U['prompt'], '{"topic":"cats","tone":"calm"}');
  finally
    Close;
  end;
end;

procedure TTestGraphCapture.Inputs;
begin
  Open;
  try
    // several links to a port are a list, in the order of their sources
    fGraph.AddNode('a', 'trigger.manual');
    fGraph.AddLink('a', 'out', 'w', 'in');
    Node('{"agentRef":"helper","prompt":"{{in.0}} and {{in.1.topic}}"}');
    Done('{' + TRIGGER + ',' + ANSWER + ',' +
      '"a":{"id":"a","state":"completed","output":"first","route":""}}');
    fPrompt := 'first and cats';
    CheckEqual(_Safe(Capture)^.U['prompt'], 'first and cats');
    // a branch which was not taken gives nothing
    Base;
    fGraph.AddNode('c', 'condition');
    fGraph.AddLink('c', 'true', 'w', 'in');
    Done('{' + TRIGGER + ',' + ANSWER + ',' +
      '"c":{"id":"c","state":"completed","output":"no","route":"false"}}');
    CheckEqual(_Safe(Capture)^.U['prompt'], RENDERED);
    // nor does a node which was skipped
    Base;
    fGraph.AddNode('c', 'condition');
    fGraph.AddLink('c', 'true', 'w', 'in');
    Done('{' + TRIGGER + ',' + ANSWER + ',' +
      '"c":{"id":"c","state":"skipped","error":"no input","route":""}}');
    CheckEqual(_Safe(Capture)^.U['prompt'], RENDERED);
    // a node before it is read by its identifier, through another one
    Base;
    fGraph.AddNode('o', 'trigger.manual');
    fGraph.AddLink('o', 'out', 't', 'in');
    Node('{"agentRef":"helper","prompt":"{{$o.word}} {{in.topic}}"}');
    Done('{' + TRIGGER + ',' + ANSWER + ',' +
      '"o":{"id":"o","state":"completed","output":{"word":"old"},"route":""}}');
    fPrompt := 'old cats';
    CheckEqual(_Safe(Capture)^.U['prompt'], 'old cats');
    // what ran beside it was there or not when it started: nobody knows
    Base;
    fGraph.AddNode('o', 'trigger.manual');
    Node('{"agentRef":"helper","prompt":"{{$o.word}} {{in.topic}}"}');
    Done('{' + TRIGGER + ',' + ANSWER + ',' +
      '"o":{"id":"o","state":"completed","output":{"word":"old"},"route":""}}');
    Refused('a node which is not before it');
    Node('{"agentRef":"helper","prompt":"{{in.none}}"}');
    Refused('a value which is not there');
    Node('{"agentRef":"helper","prompt":"  "}');
    Refused('no prompt');
    // the failure of a node before it would be kept with the case
    fGraph.Nodes[0].Settings := _ObjFast(['onError', 'continue']);
    Done('{"t":{"id":"t","state":"completed","output":{"message":"raw",' +
      '"topic":"cats","tone":"calm"},"route":"error"},' + ANSWER + '}');
    Refused('the error output of a node before it');
  finally
    Close;
  end;
end;

procedure TTestGraphCapture.Ownership;
var
  c: variant;
begin
  Open;
  try
    fRec.AgentScope := '@alice';
    // as where it logs in, the name of a user has no case
    c := Capture('Alice');
    CheckEqual(_Safe(c)^.O['definition']^.U['systemPrompt'], 'Be Alice''s.');
    CheckEqual(_Safe(c)^.U['prompt'], RENDERED);
    fRec.AgentScope := '@alice';
    Refused('the run of another user', 'bob');
    fRec.AgentScope := '@alice';
    Refused('the run of a user, for who is none', '');
    Refused('the local run, for a user', 'alice');
    // a run with no agent of a catalogue belongs to no catalogue
    fRec.AgentScope := '';
    Refused('no catalogue');
    fRec.AgentScope := '';
    Refused('no catalogue, for a user', 'alice');
    // a run which is not there
    Capture;
    try
      CaptureAgentCase(fDb.Graphs, fWriter, '', fRec.IDValue + 1000, 'w',
        'letters', 'x', false, fDb.Sessions);
      Check(false, 'unknown run');
    except
      on E: EGraph do
        Check(true);
    end;
    try
      CaptureAgentCase(fDb.Graphs, fWriter, '', 0, 'w', 'letters', 'x', false, fDb.Sessions);
      Check(false, 'no run');
    except
      on E: EGraph do
        Check(true);
    end;
    try
      CaptureAgentCase(nil, fWriter, '', fRec.IDValue, 'w', 'letters', 'x',
        false, fDb.Sessions);
      Check(false, 'no store');
    except
      on E: EGraph do
        Check(true);
    end;
    try
      CaptureAgentCase(fDb.Graphs, nil, '', fRec.IDValue, 'w', 'letters', 'x',
        false, fDb.Sessions);
      Check(false, 'no catalogue');
    except
      on E: EGraph do
        Check(true);
    end;
  finally
    Close;
  end;
end;

procedure TTestGraphCapture.Sources;
var
  s: TGraphRunState;
  bad: RawUtf8;
begin
  Open;
  try
    for s := low(TGraphRunState) to high(TGraphRunState) do
      if s <> grCompleted then
      begin
        fRec.State := s;
        Refused('a run which did not complete');
      end;
    fRec.Target := 't';
    Refused('part of a graph');
    fPrompt := 'different';
    Refused('another prompt was asked');
    fTurns := 2;
    Refused('the agent used a tool');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"completed","output":' +
      '{"answer":"Cats purr."},"route":"","attempt":0,"resumed":true}}');
    Refused('a resumed answer');
    fRec.Origin := 'mcp:claude';
    fRec.Author := 'alice';
    Refused('a run which an agent started');
    fRec.Caller := gcToApprove;
    Refused('the failure of a graph which nobody approved');
    // the node
    Refused('no such node', '', 'x');
    Refused('no node', '', '');
    Refused('not an agent', '', 't');
    fGraph.AddNode('w', 'agent', PARAMS);
    Refused('two nodes of this name');
    Refused('no domain', '', 'w', 'x', '');
    Refused('a domain which is not a name', '', 'w', 'x', 'two words');
    Refused('a domain which is not a name', '', 'w', 'x', '../up');
    FastSetString(bad, 2);
    bad[1] := AnsiChar($ff);
    bad[2] := AnsiChar($fe);
    Refused('an expected answer which is no text', '', 'w', bad);
    // what it became
    Done('{' + TRIGGER + '}');
    Refused('it never ran');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"failed","error":"no"}}');
    Refused('it failed');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"completed","output":' +
      '{"message":"no","node":"w"},"route":"error"}}');
    Refused('its error output was followed');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"completed","output":' +
      '{"answer":"Cats purr."},"route":"","attempt":2}}');
    Refused('its prompt had the failure of its first attempt');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"completed","output":' +
      '"Cats purr.","route":""}}');
    Refused('no answer');
    Done('{' + TRIGGER + ',"w":{"id":"w","state":"completed","output":' +
      '{"answer":""},"route":""}}');
    Refused('no answer and none expected', '', 'w', '');
    fGraph.Nodes[1].Settings := _ObjFast(['pin', _ObjFast(['answer', 'Pinned.'])]);
    Refused('its output is a pinned value');
    fGraph.Nodes[1].Settings := _ObjFast(['disabled', true]);
    Refused('it was not executed');
    // which version it ran as
    Bound('[]');
    Refused('no version was kept');
    fRec.AgentVersions := null;
    Refused('no version was kept');
    Bound('[{"execution":2,"node":"w","name":"helper","version":1}]');
    Refused('the version of another execution');
    Bound('[{"execution":1,"node":"t","name":"helper","version":1}]');
    Refused('the version of another node');
    Bound('[{"execution":1,"node":"w","name":"helper","version":1},' +
      '{"execution":1,"node":"w","name":"helper","version":2}]');
    Refused('two versions');
    Bound('[{"execution":1,"node":"w","name":"scribe","version":1}]');
    Refused('another agent than the one of the node');
    Bound('[{"execution":1,"node":"w","name":"helper","version":2}]');
    Refused('another version than the one the node pins');
    Bound('[{"execution":1,"node":"w","name":"helper","version":0}]');
    Refused('no version');
    Bound('[{"execution":1,"node":"w","name":"helper","version":1,' +
      '"kind":"swarm","entryPoint":"helper","members":[]}]');
    Refused('a swarm');
    // and nothing was lost of what is accepted
    CheckEqual(_Safe(Capture)^.U['prompt'], RENDERED);
  finally
    Close;
  end;
end;

procedure TTestGraphCapture.Unsupported;
begin
  Open;
  try
    Node('{"prompt":"' + PROMPT + '","provider":"this computer",' +
      '"localModel":"small.gguf"}');
    Refused('a node which says everything itself');
    Node('{"agentRef":"{{in.topic}}","prompt":"x"}');
    Refused('a name made from a template');
    Node('{"agentRef":"helper","version":1,"prompt":"x","outputSchema":' +
      '"{\"type\":\"object\"}"}');
    Refused('a structured answer');
    Node('{"agentRef":"helper","version":1,"prompt":"x","outputRules":' +
      '"[{\"path\":\"total\",\"op\":\"gte\",\"value\":0}]"}');
    Refused('rules of a structured answer');
    Node('{"agentRef":"helper","version":1,"prompt":"x","graphTools":' +
      '"[{\"graph\":\"lookup\",\"version\":1}]"}');
    Refused('graph tools');
    Bound('[{"execution":1,"node":"w","name":"helper","version":1},' +
      '{"execution":1,"node":"w","kind":"graphTools","tools":[],"stamp":"x"}]');
    Refused('graph tools which were bound');
    fGraph.AddNode('f', 'files.read');
    fGraph.AddLink('f', 'out', 'w', 'files');
    Refused('files to work on');
    // the draft, and a version which never was
    Node('{"agentRef":"helper","version":3,"prompt":"x"}');
    Bound('[{"execution":1,"node":"w","name":"helper","version":3}]');
    Refused('a version nobody approved');
    Node('{"agentRef":"helper","version":9,"prompt":"x"}');
    Bound('[{"execution":1,"node":"w","name":"helper","version":9}]');
    Refused('a version which is not there');
    Node('{"agentRef":"nobody","prompt":"x"}');
    Bound('[{"execution":1,"node":"w","name":"nobody","version":1}]');
    Refused('an agent which is not there');
    // what the agent is
    Node('{"agentRef":"remote","prompt":"x"}');
    Bound('[{"execution":1,"node":"w","name":"remote","version":1}]');
    Refused('a provider which is not this computer');
    Node('{"agentRef":"scribe","prompt":"x"}');
    Bound('[{"execution":1,"node":"w","name":"scribe","version":1}]');
    Refused('an agent which may write files');
    CheckEqual(_Safe(Capture)^.U['prompt'], RENDERED);
  finally
    Close;
  end;
end;

end.
