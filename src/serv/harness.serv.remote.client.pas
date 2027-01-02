/// the service of the graphs, called from another process
// - part of the mormot2-graphs project
unit harness.serv.remote.client;

{
  *****************************************************************************

    TGraphClient gives the IGraphService of a server: an editor does not know
    if it talks to its own process or to another one.

    It is not woken up by the events of a run: it asks them. It logs in again
    by itself when the server ended its session.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.variants,
  mormot.crypt.other, // the BCrypt of the passwords is there
  mormot.orm.base,
  mormot.rest.http.client,
  mormot.soa.core,
  harness.dom.graph.value,
  harness.serv.graph.api;

type
  /// IGraphService over the calls to a server
  // - each result is first stored here, and what the server refused is
  // raised as EGraph, with its message
  TGraphProxy = class(TInterfacedObject, IGraphService)
  protected
    fRemote: IGraphService;
    /// always raises: what the caller has is what it set before
    procedure Fail(E: Exception);
  public
    constructor Create(const aRemote: IGraphService); reintroduce;
    // IGraphService methods
    function Catalog: variant;
    function Validate(const aGraph: variant): TRawUtf8DynArray;
    procedure Save(const aName: RawUtf8; const aGraph: variant);
    function Load(const aName: RawUtf8): variant;
    function Names: TRawUtf8DynArray;
    function Remove(const aName: RawUtf8): boolean;
    function List: variant;
    procedure Activate(const aName: RawUtf8; aActive: boolean);
    procedure Share(const aName: RawUtf8; aShared: boolean);
    procedure LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
    procedure Publish(const aName: RawUtf8);
    procedure Discard(const aName: RawUtf8);
    function SaveVersion(const aName: RawUtf8; const aGraph: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function PublishVersion(const aName: RawUtf8; aBase: integer;
      const aOrigin: RawUtf8): integer;
    function Versions(const aName: RawUtf8; aLimit: integer): variant;
    function LoadVersion(const aName: RawUtf8; aVersion: integer): variant;
    function RestoreVersion(const aName: RawUtf8; aVersion, aBase: integer;
      const aOrigin: RawUtf8): integer;
    procedure ApproveVersion(const aName: RawUtf8; aVersion: integer);
    function ApprovalReasons(const aName: RawUtf8): TRawUtf8DynArray;
    function PruneVersions(aKeep: integer): integer;
    function StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function Prune(aKeep: integer): integer;
    function Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
    function StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
    function StartByAgent(const aName: RawUtf8; const aInput: variant;
      aDraft: boolean; const aOrigin: RawUtf8): Int64;
    procedure Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
    procedure Stop(aRun: Int64);
    procedure StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
    function Events(aRun: Int64; aAfter: integer): variant;
    function Run(aRun: Int64): variant;
    function Runs(const aName: RawUtf8; aLimit: integer): variant;
    function Active: TInt64DynArray;
    function SecretNames: TRawUtf8DynArray;
    function CanStoreSecrets: boolean;
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function TriggerStates(const aGraph: RawUtf8): variant;
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function Credentials: variant;
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
    function AgentAddress: RawUtf8;
    function Agents: variant;
    function DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
    function LimitAgent(const aUser, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: TRawUtf8DynArray): boolean;
    function ListAgentDefinitions: variant;
    function LoadAgent(const aName: RawUtf8; aVersion: integer): variant;
    function SaveAgentVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    function SaveAgentDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function ListAgentVersions(const aName: RawUtf8): variant;
    function RestoreAgentVersion(const aName: RawUtf8;
      aVersion, aBase: integer): integer;
    procedure ApproveAgentVersion(const aName: RawUtf8; aVersion: integer);
    procedure PublishAgent(const aName: RawUtf8; aVersion: integer);
    function ValidateAgent(const aDefinition: variant): TRawUtf8DynArray;
    function ListSwarms: variant;
    function LoadSwarm(const aName: RawUtf8; aVersion: integer): variant;
    function SaveSwarmVersion(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer): integer;
    function SaveSwarmDraft(const aName: RawUtf8; const aDefinition: variant;
      aBase: integer; const aOrigin: RawUtf8): integer;
    function ValidateSwarm(const aDefinition: variant): TRawUtf8DynArray;
    procedure PublishSwarm(const aName: RawUtf8; aVersion: integer);
    function ListConversations: variant;
    function CreateConversation(const aKind, aName: RawUtf8; aVersion: integer;
      const aEntry: RawUtf8): variant;
    function SendMessage(aConversation: Int64; aRevision: Int64;
      const aRequest, aText: RawUtf8): variant;
    function ConversationItems(aConversation, aAfter: Int64; aLimit: integer;
      const aFirst, aSecond: RawUtf8): variant;
    function ConversationEvents(aConversation, aAfter: Int64;
      aLimit: integer): variant;
    function CancelTurn(aConversation, aTurn: Int64;
      aAfterTurn: boolean): boolean;
    procedure CloseConversation(aConversation, aRevision: Int64);
    function CaptureCase(aRun: Int64; const aNode, aDomain, aExpected: RawUtf8;
      aHoldout: boolean): variant;
    function CreateCampaign(const aCases: variant; aMaxCalls: integer): variant;
    function StartCampaign(aCampaign: Int64): variant;
    function StopCampaign(aCampaign: Int64): boolean;
    function CampaignResults(aCampaign: Int64): variant;
    function CompareCandidate(aCampaign: Int64): variant;
    function CreateCandidateVersion(aCampaign: Int64): variant;
    function ListImprovementCases: variant;
    function ListCampaigns: variant;
    function DeleteImprovementCase(aCase: Int64): boolean;
    function DeleteCampaign(aCampaign: Int64): boolean;
  end;

  /// the IGraphService of a server
  TGraphClient = class
  protected
    fClient: TRestHttpClientSocket;
    fService: IGraphService;
    fUser: RawUtf8;
    fPassword: SpiUtf8;
    fTries: integer;
    fTriedAt: Int64;
    function Again(Retry: integer; var aUserName, aPassword: string;
      out aPasswordHashed: boolean): boolean;
  public
    /// raise EGraphRemote if the server is not reached, or refuses this user
    constructor Create(const aHost: RawUtf8; aPort: integer;
      const aUser: RawUtf8; const aPassword: SpiUtf8;
      aHttps: boolean = false); reintroduce;
    destructor Destroy; override;
    property Service: IGraphService
      read fService;
  end;


implementation

const
  /// how many times in a row a password which is refused is given again, then
  // how long it waits before each other one
  AGAIN_TRIES = 2;
  AGAIN_MS = 5 * 60 * 1000;


{ TGraphProxy }

constructor TGraphProxy.Create(const aRemote: IGraphService);
begin
  inherited Create;
  fRemote := aRemote;
end;

procedure TGraphProxy.Fail(E: Exception);
var
  text, said: RawUtf8;
  i: PtrInt;
begin
  StringToUtf8(E.Message, text);
  said := '';
  i := PosEx('{', text);
  if i > 0 then
    said := _Safe(_Json(copy(text, i, PosEx('}', text, i) - i + 1),
      JSON_FAST))^.U['errorText'];
  if said = '' then
    said := FormatUtf8('The server did not answer as expected (%)',
      [E.ClassType])
  else if said = 'Unauthorized method' then
    // what the REST server says of a method which its role does not have
    said := 'The role of this user on the server does not allow it';
  EGraph.RaiseU(said);
end;

function TGraphProxy.Catalog: variant;
begin
  VarClear(result);
  try
    result := fRemote.Catalog;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Validate(const aGraph: variant): TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.Validate(aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Save(const aName: RawUtf8; const aGraph: variant);
begin
  try
    fRemote.Save(aName, aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Load(const aName: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.Load(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Names: TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.Names;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Remove(const aName: RawUtf8): boolean;
begin
  result := false;
  try
    result := fRemote.Remove(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.List: variant;
begin
  VarClear(result);
  try
    result := fRemote.List;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Activate(const aName: RawUtf8; aActive: boolean);
begin
  try
    fRemote.Activate(aName, aActive);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Share(const aName: RawUtf8; aShared: boolean);
begin
  try
    fRemote.Share(aName, aShared);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.LetAgentsRun(const aName: RawUtf8; aAllowed: boolean);
begin
  try
    fRemote.LetAgentsRun(aName, aAllowed);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Publish(const aName: RawUtf8);
begin
  try
    fRemote.Publish(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Discard(const aName: RawUtf8);
begin
  try
    fRemote.Discard(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SaveVersion(const aName: RawUtf8; const aGraph: variant;
  aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := 0;
  try
    result := fRemote.SaveVersion(aName, aGraph, aBase, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.PublishVersion(const aName: RawUtf8; aBase: integer;
  const aOrigin: RawUtf8): integer;
begin
  result := 0;
  try
    result := fRemote.PublishVersion(aName, aBase, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Versions(const aName: RawUtf8; aLimit: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.Versions(aName, aLimit);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.LoadVersion(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.LoadVersion(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RestoreVersion(const aName: RawUtf8;
  aVersion, aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := 0;
  try
    result := fRemote.RestoreVersion(aName, aVersion, aBase, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.ApproveVersion(const aName: RawUtf8; aVersion: integer);
begin
  try
    fRemote.ApproveVersion(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ApprovalReasons(const aName: RawUtf8): TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.ApprovalReasons(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.PruneVersions(aKeep: integer): integer;
begin
  result := 0;
  try
    result := fRemote.PruneVersions(aKeep);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartDraft(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
begin
  result := 0;
  try
    result := fRemote.StartDraft(aName, aInput, aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Prune(aKeep: integer): integer;
begin
  result := 0;
  try
    result := fRemote.Prune(aKeep);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Start(const aName: RawUtf8; const aInput: variant; aRun: Int64): Int64;
begin
  result := 0;
  try
    result := fRemote.Start(aName, aInput, aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartUpTo(const aName: RawUtf8; const aInput: variant; aRun: Int64; const aNode: RawUtf8): Int64;
begin
  result := 0;
  try
    result := fRemote.StartUpTo(aName, aInput, aRun, aNode);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartByAgent(const aName: RawUtf8;
  const aInput: variant; aDraft: boolean; const aOrigin: RawUtf8): Int64;
begin
  result := 0;
  try
    result := fRemote.StartByAgent(aName, aInput, aDraft, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Decide(aRun: Int64; const aNode: RawUtf8; aApproved: boolean; const aNote: RawUtf8);
begin
  try
    fRemote.Decide(aRun, aNode, aApproved, aNote);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.Stop(aRun: Int64);
begin
  try
    fRemote.Stop(aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.StopByAgent(aRun: Int64; const aOrigin: RawUtf8);
begin
  try
    fRemote.StopByAgent(aRun, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Events(aRun: Int64; aAfter: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.Events(aRun, aAfter);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Run(aRun: Int64): variant;
begin
  VarClear(result);
  try
    result := fRemote.Run(aRun);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Runs(const aName: RawUtf8; aLimit: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.Runs(aName, aLimit);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Active: TInt64DynArray;
begin
  result := nil;
  try
    result := fRemote.Active;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CanStoreSecrets: boolean;
begin
  result := false;
  try
    result := fRemote.CanStoreSecrets;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SecretNames: TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.SecretNames;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
begin
  try
    fRemote.SetSecret(aName, aValue);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
  const aHosts: RawUtf8);
begin
  try
    fRemote.SetSecretFor(aName, aValue, aHosts);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.TriggerStates(const aGraph: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.TriggerStates(aGraph);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.FieldChoices(const aKind, aField: RawUtf8;
  const aParams: variant): variant;
begin
  VarClear(result);
  try
    result := fRemote.FieldChoices(aKind, aField, aParams);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SecretHosts(const aName: RawUtf8): RawUtf8;
begin
  result := '';
  try
    result := fRemote.SecretHosts(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Credentials: variant;
begin
  VarClear(result);
  try
    result := fRemote.Credentials;
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.SetCredential(const aName: RawUtf8;
  const aFields: SpiUtf8; const aHosts: RawUtf8);
begin
  try
    fRemote.SetCredential(aName, aFields, aHosts);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RemoveCredential(const aName: RawUtf8): boolean;
begin
  result := false;
  try
    result := fRemote.RemoveCredential(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
begin
  result := '';
  try
    result := fRemote.ConsentUrl(aName, aRedirect);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
begin
  result := '';
  try
    result := fRemote.ConsentCode(aState, aCode);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RemoveSecret(const aName: RawUtf8): boolean;
begin
  result := false;
  try
    result := fRemote.RemoveSecret(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.AgentAddress: RawUtf8;
begin
  result := '';
  try
    result := fRemote.AgentAddress;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.Agents: variant;
begin
  VarClear(result);
  try
    result := fRemote.Agents;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.DisconnectAgent(const aUser, aClient: RawUtf8): boolean;
begin
  result := false;
  try
    result := fRemote.DisconnectAgent(aUser, aClient);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.LimitAgent(const aUser, aClient: RawUtf8;
  aEveryGraph: boolean; const aGraphs: TRawUtf8DynArray): boolean;
begin
  result := false;
  try
    result := fRemote.LimitAgent(aUser, aClient, aEveryGraph, aGraphs);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListAgentDefinitions: variant;
begin
  VarClear(result);
  try
    result := fRemote.ListAgentDefinitions;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.LoadAgent(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.LoadAgent(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SaveAgentVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := 0;
  try
    result := fRemote.SaveAgentVersion(aName, aDefinition, aBase);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SaveAgentDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := 0;
  try
    result := fRemote.SaveAgentDraft(aName, aDefinition, aBase, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListAgentVersions(const aName: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.ListAgentVersions(aName);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.RestoreAgentVersion(const aName: RawUtf8;
  aVersion, aBase: integer): integer;
begin
  result := 0;
  try
    result := fRemote.RestoreAgentVersion(aName, aVersion, aBase);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.ApproveAgentVersion(const aName: RawUtf8;
  aVersion: integer);
begin
  try
    fRemote.ApproveAgentVersion(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.PublishAgent(const aName: RawUtf8; aVersion: integer);
begin
  try
    fRemote.PublishAgent(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ValidateAgent(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.ValidateAgent(aDefinition);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListSwarms: variant;
begin
  VarClear(result);
  try
    result := fRemote.ListSwarms;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.LoadSwarm(const aName: RawUtf8;
  aVersion: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.LoadSwarm(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SaveSwarmVersion(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer): integer;
begin
  result := 0;
  try
    result := fRemote.SaveSwarmVersion(aName, aDefinition, aBase);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SaveSwarmDraft(const aName: RawUtf8;
  const aDefinition: variant; aBase: integer; const aOrigin: RawUtf8): integer;
begin
  result := 0;
  try
    result := fRemote.SaveSwarmDraft(aName, aDefinition, aBase, aOrigin);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ValidateSwarm(
  const aDefinition: variant): TRawUtf8DynArray;
begin
  result := nil;
  try
    result := fRemote.ValidateSwarm(aDefinition);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.PublishSwarm(const aName: RawUtf8; aVersion: integer);
begin
  try
    fRemote.PublishSwarm(aName, aVersion);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListConversations: variant;
begin
  VarClear(result);
  try
    result := fRemote.ListConversations;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CreateConversation(const aKind, aName: RawUtf8;
  aVersion: integer; const aEntry: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.CreateConversation(aKind, aName, aVersion, aEntry);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.SendMessage(aConversation: Int64; aRevision: Int64;
  const aRequest, aText: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.SendMessage(aConversation, aRevision, aRequest, aText);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConversationItems(aConversation, aAfter: Int64;
  aLimit: integer; const aFirst, aSecond: RawUtf8): variant;
begin
  VarClear(result);
  try
    result := fRemote.ConversationItems(aConversation, aAfter, aLimit, aFirst,
      aSecond);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ConversationEvents(aConversation, aAfter: Int64;
  aLimit: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.ConversationEvents(aConversation, aAfter, aLimit);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CancelTurn(aConversation, aTurn: Int64;
  aAfterTurn: boolean): boolean;
begin
  result := false;
  try
    result := fRemote.CancelTurn(aConversation, aTurn, aAfterTurn);
  except
    on E: Exception do
      Fail(E);
  end;
end;

procedure TGraphProxy.CloseConversation(aConversation, aRevision: Int64);
begin
  try
    fRemote.CloseConversation(aConversation, aRevision);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CaptureCase(aRun: Int64;
  const aNode, aDomain, aExpected: RawUtf8; aHoldout: boolean): variant;
begin
  VarClear(result);
  try
    result := fRemote.CaptureCase(aRun, aNode, aDomain, aExpected, aHoldout);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CreateCampaign(const aCases: variant;
  aMaxCalls: integer): variant;
begin
  VarClear(result);
  try
    result := fRemote.CreateCampaign(aCases, aMaxCalls);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StartCampaign(aCampaign: Int64): variant;
begin
  VarClear(result);
  try
    result := fRemote.StartCampaign(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.StopCampaign(aCampaign: Int64): boolean;
begin
  result := false;
  try
    result := fRemote.StopCampaign(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CampaignResults(aCampaign: Int64): variant;
begin
  VarClear(result);
  try
    result := fRemote.CampaignResults(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CompareCandidate(aCampaign: Int64): variant;
begin
  VarClear(result);
  try
    result := fRemote.CompareCandidate(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.CreateCandidateVersion(aCampaign: Int64): variant;
begin
  VarClear(result);
  try
    result := fRemote.CreateCandidateVersion(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListImprovementCases: variant;
begin
  VarClear(result);
  try
    result := fRemote.ListImprovementCases;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.ListCampaigns: variant;
begin
  VarClear(result);
  try
    result := fRemote.ListCampaigns;
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.DeleteImprovementCase(aCase: Int64): boolean;
begin
  result := false;
  try
    result := fRemote.DeleteImprovementCase(aCase);
  except
    on E: Exception do
      Fail(E);
  end;
end;

function TGraphProxy.DeleteCampaign(aCampaign: Int64): boolean;
begin
  result := false;
  try
    result := fRemote.DeleteCampaign(aCampaign);
  except
    on E: Exception do
      Fail(E);
  end;
end;


{ TGraphClient }

constructor TGraphClient.Create(const aHost: RawUtf8; aPort: integer;
  const aUser: RawUtf8; const aPassword: SpiUtf8; aHttps: boolean);
var
  remote: IGraphService;
begin
  inherited Create;
  fClient := TRestHttpClientSocket.CreateWithOwnModel(aHost,
    UInt32ToUtf8(aPort), GRAPH_ROOT, aHttps);
  if not fClient.SetUser(aUser, aPassword) then
    EGraphRemote.RaiseUtf8('% refused this user, or is not reached', [aHost]);
  // a server whose users changed asks everyone to log in again
  fUser := aUser;
  fPassword := aPassword;
  fClient.OnAuthentificationFailed := Again;
  fClient.ServiceDefine([IGraphService], sicShared);
  if not fClient.Services.Resolve(IGraphService, remote) then
    EGraphRemote.RaiseUtf8('% does not publish the graphs', [aHost]);
  fService := TGraphProxy.Create(remote);
end;

function TGraphClient.Again(Retry: integer; var aUserName, aPassword: string;
  out aPasswordHashed: boolean): boolean;
begin
  aPasswordHashed := false;
  if fClient.SessionID > CONST_AUTHENTICATION_NOT_USED then
    fTries := 0;
  // a password which was changed on the server is not given at each call: an
  // editor which is left open would have its address refused there
  result := (Retry <= 1) and
            ((fTries < AGAIN_TRIES) or
             (GetTickCount64 - fTriedAt > AGAIN_MS));
  if result then
  begin
    inc(fTries);
    fTriedAt := GetTickCount64;
    Utf8ToStringVar(fUser, aUserName);
    Utf8ToStringVar(fPassword, aPassword);
  end;
end;

destructor TGraphClient.Destroy;
begin
  fService := nil;
  fClient.Free;
  FillZero(fPassword);
  inherited Destroy;
end;

end.
