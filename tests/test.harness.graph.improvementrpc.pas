/// regression tests of the improvement of an agent, as a server gives it
unit test.harness.graph.improvementrpc;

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
  mormot.core.interfaces,
  harness.dom.graph,
  harness.dom.graph.value,
  harness.serv.remote,
  harness.serv.remote.gate,
  harness.serv.remote.client,
  harness.serv.graph,
  harness.serv.graph.api,
  test.harness.graph.utils;

const
  RPC_ADAM = 0;
  RPC_EDITH = 1;
  RPC_ERIC = 2;
  RPC_OMAR = 3;
  RPC_VERA = 4;

type
  /// the cases and the campaigns which improve an agent, through the service,
  // the gate of a server and its client: who may call, and what comes back
  // - what a campaign does with a model is the subject of other tests: no
  // model is asked here
  TTestGraphImprovementRpc = class(TGraphTest)
  protected
    fImpl: TGraphService;
    fOwn: IGraphService;
    fServer: TGraphServer;
    fUsers: TGraphUserDynArray;
    fClients: array[RPC_ADAM .. RPC_VERA] of TGraphClient;
    fSvc: array[RPC_ADAM .. RPC_VERA] of IGraphService;
    // the last refusal
    fSaid: RawUtf8;
    procedure Serve;
    procedure Leave;
    /// a completed run of a graph which its user keeps for itself
    function Ran(const aService: IGraphService; const aName: RawUtf8): Int64;
    /// one of the eleven calls, which was refused: sets fSaid
    // - aCampaign is also the case which is deleted
    function Refused(const aService: IGraphService; aCall: integer;
      aRun: Int64 = 0; aCampaign: Int64 = 0): boolean;
  published
    /// the eleven methods are those of the service, and of an editor
    procedure Contract;
    /// an editor calls them, an operator, a viewer and an agent do not
    procedure Authorization;
    /// a run which its user does not see is unknown, and so are the cases and
    // the campaigns of another user
    procedure Owners;
    /// what the server says comes back as it is, through its client
    procedure Proxy;
  end;


implementation

const
  PW = 'a long enough password';
  PORT = 18968;
  NAMES: array[RPC_ADAM .. RPC_VERA] of RawUtf8 = (
    'adam', 'edith', 'eric', 'omar', 'vera');
  RPC_ROLES: array[RPC_ADAM .. RPC_VERA] of TGraphRole = (
    grAdmin, grEditor, grEditor, grOperator, grViewer);
  // the calls of Refused
  CALL_CAPTURE = 0;
  CALL_CREATE = 1;
  CALL_START = 2;
  CALL_STOP = 3;
  CALL_RESULTS = 4;
  CALL_COMPARE = 5;
  CALL_CANDIDATE = 6;
  CALL_DELETE_CASE = 7;
  CALL_DELETE_CAMPAIGN = 8;
  // the last one which names a run, a case or a campaign: the lists do not
  CALL_NAMED = CALL_DELETE_CAMPAIGN;
  CALL_CASES = 9;
  CALL_CAMPAIGNS = 10;
  CALL_LAST = CALL_CAMPAIGNS;
  METHODS: array[CALL_CAPTURE .. CALL_LAST] of RawUtf8 = (
    'CaptureCase', 'CreateCampaign', 'StartCampaign', 'StopCampaign',
    'CampaignResults', 'CompareCandidate', 'CreateCandidateVersion',
    'DeleteImprovementCase', 'DeleteCampaign', 'ListImprovementCases', 'ListCampaigns');
  // no case nor campaign has this number
  NOWHERE = 987654;
  // what no answer may carry
  PRIVATE_TEXT = 'A private text of Edith';


{ TTestGraphImprovementRpc }

procedure TTestGraphImprovementRpc.Serve;
var
  i: PtrInt;
begin
  Open;
  fImpl := TGraphService.Create(fDb, fRegistry);
  fOwn := fImpl;
  fUsers := nil;
  SetLength(fUsers, length(NAMES));
  for i := 0 to high(NAMES) do
  begin
    fUsers[i].Name := NAMES[i];
    fUsers[i].Password := PW;
    fUsers[i].Role := RPC_ROLES[i];
  end;
  fServer := TGraphServer.CreateFor(fImpl, fUsers, PORT);
  for i := 0 to high(NAMES) do
  begin
    fClients[i] := TGraphClient.Create('127.0.0.1', PORT, NAMES[i], PW);
    fSvc[i] := fClients[i].Service;
  end;
  fSaid := '';
end;

procedure TTestGraphImprovementRpc.Leave;
var
  i: PtrInt;
begin
  for i := 0 to high(NAMES) do
  begin
    fSvc[i] := nil;
    FreeAndNil(fClients[i]);
  end;
  FreeAndNil(fServer);
  // the service frees its campaigns before what they read
  fOwn := nil;
  fImpl := nil;
  Close;
end;

function TTestGraphImprovementRpc.Ran(const aService: IGraphService;
  const aName: RawUtf8): Int64;
var
  g: TGraphDef;
  run: variant;
  i: PtrInt;
begin
  g := TGraphDef.Create;
  try
    g.AddNode('t', 'trigger.manual');
    g.AddNode('a', 'test.echo', FormatUtf8('{"text":"%"}', [PRIVATE_TEXT]));
    g.AddLink('t', 'out', 'a', 'in');
    aService.Save(aName, g.ToVariant);
  finally
    g.Free;
  end;
  result := aService.Start(aName, _ObjFast(['go', 'yes']), 0);
  Check(result > 0);
  for i := 1 to 400 do
  begin
    VarClear(run);
    run := aService.Run(result);
    if _Safe(run)^.U['state'] <> 'running' then
      break;
    SleepHiRes(25);
  end;
  CheckEqual(_Safe(run)^.U['state'], 'completed');
end;

function TTestGraphImprovementRpc.Refused(const aService: IGraphService;
  aCall: integer; aRun, aCampaign: Int64): boolean;
var
  got: variant;
begin
  result := false;
  fSaid := '';
  try
    case aCall of
      CALL_CAPTURE:
        got := aService.CaptureCase(aRun, 'a', 'support', 'Expected.', false);
      CALL_CREATE:
        got := aService.CreateCampaign(_ArrFast([NOWHERE]), 4);
      CALL_START:
        got := aService.StartCampaign(aCampaign);
      CALL_STOP:
        // a campaign which is not stopped is as good as a refusal
        result := not aService.StopCampaign(aCampaign);
      CALL_RESULTS:
        got := aService.CampaignResults(aCampaign);
      CALL_COMPARE:
        got := aService.CompareCandidate(aCampaign);
      CALL_CANDIDATE:
        got := aService.CreateCandidateVersion(aCampaign);
      // what is not deleted is said, never only answered false
      CALL_DELETE_CASE:
        got := aService.DeleteImprovementCase(aCampaign);
      CALL_DELETE_CAMPAIGN:
        got := aService.DeleteCampaign(aCampaign);
      CALL_CASES:
        got := aService.ListImprovementCases;
      CALL_CAMPAIGNS:
        got := aService.ListCampaigns;
    end;
  except
    on E: EGraph do
    begin
      result := true;
      StringToUtf8(E.Message, fSaid);
    end;
  end;
end;

procedure TTestGraphImprovementRpc.Contract;
var
  factory: TInterfaceFactory;
  editor, operator_: TRawUtf8DynArray;
  c: PtrInt;
begin
  // both ends of a connection have them, or refuse each other
  factory := TInterfaceFactory.Get(TypeInfo(IGraphService));
  Check(factory <> nil);
  editor := GraphRoleMethods(grEditor);
  operator_ := GraphRoleMethods(grOperator);
  for c := CALL_CAPTURE to CALL_LAST do
  begin
    Check(factory.FindMethodIndex(METHODS[c]) >= 0, METHODS[c]);
    // an editor and nobody below: a case keeps what a run said, and a
    // candidate is a version of an agent
    Check(FindPropName(editor, METHODS[c]) >= 0, METHODS[c]);
    Check(FindPropName(operator_, METHODS[c]) < 0, METHODS[c]);
  end;
  // what a viewer has did not move
  CheckEqual(length(GraphRoleMethods(grViewer)), 25);
  CheckEqual(length(editor) - length(operator_), 25 + length(METHODS));
end;

procedure TTestGraphImprovementRpc.Authorization;
var
  agent: IGraphService;
  given: TRawUtf8DynArray;
  run: Int64;
  i, c: PtrInt;
begin
  Serve;
  try
    given := nil;
    AddRawUtf8(given, 'hers');
    run := Ran(fSvc[RPC_EDITH], 'hers');
    // a viewer and an operator have none of it: the server refuses the
    // method itself
    for i := RPC_OMAR to RPC_VERA do
      for c := CALL_CAPTURE to CALL_LAST do
      begin
        Check(Refused(fSvc[i], c, run, NOWHERE),
          FormatUtf8('% calls %', [NAMES[i], METHODS[c]]));
        Check(PosEx('does not allow', fSaid) > 0, fSaid);
      end;
    // an editor and an administrator read their own, which are none
    for i := RPC_ADAM to RPC_ERIC do
    begin
      Check(not Refused(fSvc[i], CALL_CASES), NAMES[i]);
      Check(not Refused(fSvc[i], CALL_CAMPAIGNS), NAMES[i]);
      CheckEqual(_Safe(fSvc[i].ListImprovementCases)^.Count, 0, NAMES[i]);
      CheckEqual(_Safe(fSvc[i].ListCampaigns)^.Count, 0, NAMES[i]);
      // and are answered by the service itself for the other calls
      for c := CALL_CAPTURE to CALL_NAMED do
      begin
        Check(Refused(fSvc[i], c, run, NOWHERE),
          FormatUtf8('% calls %', [NAMES[i], METHODS[c]]));
        Check(PosEx('does not allow', fSaid) = 0, fSaid);
        Check(PosEx('not for an agent', fSaid) = 0, fSaid);
      end;
    end;
    // the role counts at each call
    fUsers[RPC_ERIC].Role := grOperator;
    fServer.SetUsers(fUsers);
    for c := CALL_CAPTURE to CALL_LAST do
    begin
      Check(Refused(fSvc[RPC_ERIC], c, run, NOWHERE), METHODS[c]);
      Check(PosEx('does not allow', fSaid) > 0, fSaid);
    end;
    fUsers[RPC_ERIC].Role := grEditor;
    fServer.SetUsers(fUsers);
    Check(not Refused(fSvc[RPC_ERIC], CALL_CASES), 'an editor again');
    // an agent has none of it, whoever its user is and whatever it may do:
    // no tool of the agents reaches a case, a campaign nor a candidate
    agent := TGraphAgentGate.Create(fImpl, 'edith', grAdmin, {everygraph=}true,
      nil);
    for c := CALL_CAPTURE to CALL_LAST do
    begin
      Check(Refused(agent, c, run, NOWHERE),
        FormatUtf8('an agent calls %', [METHODS[c]]));
      Check(PosEx('not for an agent', fSaid) > 0, fSaid);
    end;
    agent := TGraphAgentGate.Create(fImpl, 'edith', grEditor,
      {everygraph=}true, nil);
    for c := CALL_CAPTURE to CALL_LAST do
    begin
      Check(Refused(agent, c, run, NOWHERE),
        FormatUtf8('her agent calls %', [METHODS[c]]));
      Check(PosEx('not for an agent', fSaid) > 0, fSaid);
    end;
    agent := TGraphAgentGate.Create(fImpl, 'edith', grEditor,
      {everygraph=}false, given);
    for c := CALL_CAPTURE to CALL_LAST do
    begin
      Check(Refused(agent, c, run, NOWHERE),
        FormatUtf8('her agent with her graph calls %', [METHODS[c]]));
      Check(PosEx('not for an agent', fSaid) > 0, fSaid);
    end;
    agent := TGraphLocalGate.Create(fImpl);
    for c := CALL_CAPTURE to CALL_LAST do
    begin
      Check(Refused(agent, c, run, NOWHERE),
        FormatUtf8('a local agent calls %', [METHODS[c]]));
      Check(PosEx('not for an agent', fSaid) > 0, fSaid);
    end;
    agent := nil;
    // nothing was written by any of them
    CheckEqual(_Safe(fSvc[RPC_EDITH].ListImprovementCases)^.Count, 0);
    CheckEqual(_Safe(fSvc[RPC_EDITH].ListCampaigns)^.Count, 0);
    CheckEqual(_Safe(fOwn.ListImprovementCases)^.Count, 0);
    CheckEqual(_Safe(fOwn.ListCampaigns)^.Count, 0);
  finally
    agent := nil;
    Leave;
  end;
end;

procedure TTestGraphImprovementRpc.Owners;
var
  hers, his, local: Int64;
  i, c: PtrInt;
begin
  Serve;
  try
    hers := Ran(fSvc[RPC_EDITH], 'hers');
    his := Ran(fSvc[RPC_ERIC], 'his');
    // the run of a graph which another user keeps is unknown, before
    // anything is read of it
    Check(Refused(fSvc[RPC_ERIC], CALL_CAPTURE, hers));
    CheckEqual(fSaid, FormatUtf8('Unknown run %', [hers]));
    Check(Refused(fSvc[RPC_EDITH], CALL_CAPTURE, his));
    CheckEqual(fSaid, FormatUtf8('Unknown run %', [his]));
    Check(Refused(fSvc[RPC_EDITH], CALL_CAPTURE, NOWHERE));
    CheckEqual(fSaid, FormatUtf8('Unknown run %', [NOWHERE]));
    // its own is read, and is not the run of an agent: nothing is kept of
    // what is not one local agent which only answers
    Check(Refused(fSvc[RPC_EDITH], CALL_CAPTURE, hers), 'not an agent');
    Check(PosEx('Unknown run', fSaid) = 0, fSaid);
    Check(PosEx(PRIVATE_TEXT, fSaid) = 0, 'a refusal has nothing of the run');
    // an administrator sees the run, and is answered the same
    Check(Refused(fSvc[RPC_ADAM], CALL_CAPTURE, hers), 'not an agent');
    Check(PosEx('Unknown run', fSaid) = 0, fSaid);
    // shared, the other editor reads it too
    fSvc[RPC_EDITH].Share('hers', true);
    Check(Refused(fSvc[RPC_ERIC], CALL_CAPTURE, hers), 'not an agent');
    Check(PosEx('Unknown run', fSaid) = 0, fSaid);
    fSvc[RPC_EDITH].Share('hers', false);
    Check(Refused(fSvc[RPC_ERIC], CALL_CAPTURE, hers));
    CheckEqual(fSaid, FormatUtf8('Unknown run %', [hers]));
    // the program itself has no user, and every run
    local := Ran(fOwn, 'local');
    Check(Refused(fOwn, CALL_CAPTURE, local), 'not an agent, with no user');
    Check(Refused(fOwn, CALL_CAPTURE, hers), 'not an agent, with no user');
    // a case and a campaign are those of their user: a number which is not
    // one of them is unknown, for everyone and for each call
    for i := RPC_ADAM to RPC_ERIC do
      for c := CALL_CREATE to CALL_NAMED do
        Check(Refused(fSvc[i], c, 0, NOWHERE),
          FormatUtf8('% calls %', [NAMES[i], METHODS[c]]));
    for c := CALL_CREATE to CALL_NAMED do
      Check(Refused(fOwn, c, 0, NOWHERE),
        FormatUtf8('no user calls %', [METHODS[c]]));
    // nothing is deleted by a number which is not one: it is refused with
    // words, for a user and for the program itself, never answered false
    for c := CALL_DELETE_CASE to CALL_DELETE_CAMPAIGN do
    begin
      for i := RPC_ADAM to RPC_ERIC do
      begin
        Check(Refused(fSvc[i], c, 0, 0), METHODS[c]);
        Check(fSaid <> '', METHODS[c]);
        Check(Refused(fSvc[i], c, 0, -1), METHODS[c]);
        Check(fSaid <> '', METHODS[c]);
        Check(PosEx('does not allow', fSaid) = 0, fSaid);
      end;
      Check(Refused(fOwn, c, 0, 0), METHODS[c]);
      Check(fSaid <> '', METHODS[c]);
    end;
    // a campaign needs cases, which are numbers
    try
      fSvc[RPC_EDITH].CreateCampaign(_ArrFast([]), 4);
      Check(false, 'no case');
    except
      on EGraph do
        ;
    end;
    try
      fSvc[RPC_EDITH].CreateCampaign(_ObjFast(['id', 1]), 4);
      Check(false, 'not an array');
    except
      on EGraph do
        ;
    end;
    // nothing was kept
    for i := RPC_ADAM to RPC_ERIC do
    begin
      CheckEqual(_Safe(fSvc[i].ListImprovementCases)^.Count, 0, NAMES[i]);
      CheckEqual(_Safe(fSvc[i].ListCampaigns)^.Count, 0, NAMES[i]);
    end;
    CheckEqual(_Safe(fOwn.ListImprovementCases)^.Count, 0);
    CheckEqual(_Safe(fOwn.ListCampaigns)^.Count, 0);
  finally
    Leave;
  end;
end;

procedure TTestGraphImprovementRpc.Proxy;
var
  edith: IGraphService;
  cases, campaigns: variant;
  said: RawUtf8;
  run: Int64;
  c: PtrInt;
begin
  Serve;
  try
    edith := fSvc[RPC_EDITH];
    run := Ran(edith, 'hers');
    // a list is an array at the other end, also when it has nothing
    cases := edith.ListImprovementCases;
    Check(_Safe(cases)^.IsArray, 'an array of cases');
    CheckEqual(_Safe(cases)^.Count, 0);
    campaigns := edith.ListCampaigns;
    Check(_Safe(campaigns)^.IsArray, 'an array of campaigns');
    CheckEqual(_Safe(campaigns)^.Count, 0);
    Check(_Safe(fOwn.ListImprovementCases)^.IsArray);
    Check(_Safe(fOwn.ListCampaigns)^.IsArray);
    // what the service refuses is said with its own words through the
    // client, as to who calls it in its process with the same user: none
    for c := CALL_CAPTURE to CALL_NAMED do
    begin
      Check(Refused(fOwn, c, run, NOWHERE), METHODS[c]);
      said := fSaid;
      // but a campaign which is not there, which may only be not stopped
      Check((said <> '') or (c = CALL_STOP), METHODS[c]);
      Check(Refused(edith, c, run, NOWHERE), METHODS[c]);
      CheckEqual(fSaid, said, METHODS[c]);
      Check(PosEx('did not answer as expected', fSaid) = 0, fSaid);
      // and a refusal has nothing of what the run said
      Check(PosEx(PRIVATE_TEXT, fSaid) = 0, fSaid);
    end;
    // the cases are numbers, whatever the array is made of at this end
    try
      edith.CreateCampaign(_JsonFast('[987654,987655]'), 0);
      Check(false, 'unknown cases');
    except
      on E: EGraph do
        Check(PosEx('did not answer as expected', StringToUtf8(E.Message)) = 0);
    end;
    // the client is still there after each refusal
    CheckEqual(RawUtf8ArrayToCsv(edith.Names), 'hers');
    CheckEqual(_Safe(edith.ListCampaigns)^.Count, 0);
  finally
    edith := nil;
    Leave;
  end;
end;

end.
