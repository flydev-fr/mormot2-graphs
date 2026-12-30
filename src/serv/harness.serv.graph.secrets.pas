/// the secrets, the credentials and the consents of the graphs
// - part of the harness2-pascal project
unit harness.serv.graph.secrets;

{
  *****************************************************************************

    TGraphSecretHost is the part of TGraphService which stores what the nodes
    need to be known by the servers, and never gives it back.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}
uses
  sysutils,
  variants,
  mormot.core.base,
  mormot.core.os,
  mormot.core.variants,
  harness.dom.graph.value,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.graph,
  harness.app.secrets,
  harness.serv.graph.job;

type
  /// what TGraphService stores for its nodes: secrets and credentials
  TGraphSecretHost = class(TGraphJobHost)
  protected
    fRegistry: TNodeRegistry;
    fVault: TStoredSecrets;
    fHttp: IHttpPort;
    fConsents: TConsents;
    fConsentLifeMs: Int64;
    function Consents: TConsents;
    procedure SetHttp(const aValue: IHttpPort);
    procedure SetConsentLifeMs(aValue: Int64);
    function GetSecrets: ISecretStore;
    procedure SetSecrets(const aValue: ISecretStore);
  public
    // IGraphService methods
    function SecretNames: TRawUtf8DynArray;
    /// false when this service has no key to store secrets with
    function CanStoreSecrets: boolean;
    procedure SetSecret(const aName: RawUtf8; const aValue: SpiUtf8);
    procedure SetSecretFor(const aName: RawUtf8; const aValue: SpiUtf8;
      const aHosts: RawUtf8);
    function SecretHosts(const aName: RawUtf8): RawUtf8;
    function RemoveSecret(const aName: RawUtf8): boolean;
    function FieldChoices(const aKind, aField: RawUtf8;
      const aParams: variant): variant;
    function Credentials: variant;
    procedure SetCredential(const aName: RawUtf8; const aFields: SpiUtf8;
      const aHosts: RawUtf8);
    function RemoveCredential(const aName: RawUtf8): boolean;
    function ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
    function ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
    /// let secrets be stored, and found by the nodes
    // - aVault is not owned as an object: it lives as the ISecretStore of
    // the nodes
    procedure UseVault(aVault: TStoredSecrets);
    /// where the nodes find their secrets - the environment by default
    property Secrets: ISecretStore
      read GetSecrets write SetSecrets;
    /// what calls the server of the tokens when a user consents - without
    // it, ConsentUrl and ConsentCode raise EGraph
    property Http: IHttpPort
      read fHttp write SetHttp;
    /// how long a user has to consent - ten minutes by default
    property ConsentLifeMs: Int64
      read fConsentLifeMs write SetConsentLifeMs;
  end;


implementation


{ TGraphSecretHost }

procedure TGraphSecretHost.UseVault(aVault: TStoredSecrets);
begin
  fRunner.Secrets := aVault;
  fVault := aVault;
end;

function TGraphSecretHost.CanStoreSecrets: boolean;
begin
  result := fVault <> nil;
end;

function TGraphSecretHost.SecretNames: TRawUtf8DynArray;
begin
  result := nil;
  if fVault <> nil then
    result := fVault.Names;
end;

procedure TGraphSecretHost.SetSecret(const aName: RawUtf8;
  const aValue: SpiUtf8);
begin
  SetSecretFor(aName, aValue, '');
end;

procedure TGraphSecretHost.SetSecretFor(const aName: RawUtf8;
  const aValue: SpiUtf8; const aHosts: RawUtf8);
begin
  if fVault = nil then
    EGraph.RaiseU('No secret can be stored: this process has no key for them');
  fVault.Put(aName, aValue, aHosts);
end;

function TGraphSecretHost.FieldChoices(const aKind, aField: RawUtf8;
  const aParams: variant): variant;
var
  kind: INodeKind;
  choices: IFieldChoices;
  store: ICredentialStore;
begin
  kind := fRegistry.Find(aKind);
  if (kind = nil) or
     not Supports(kind, IFieldChoices, choices) then
    EGraph.RaiseUtf8('The kind [%] has nothing to offer for [%]',
      [aKind, aField]);
  store := nil;
  if fVault <> nil then
    store := fVault;
  result := choices.Choices(aField, aParams, store);
end;

function TGraphSecretHost.SecretHosts(const aName: RawUtf8): RawUtf8;
begin
  result := '';
  if fVault <> nil then
    result := fVault.Hosts(aName);
end;

function TGraphSecretHost.Credentials: variant;
begin
  VarClear(result);
  if fVault <> nil then
    result := fVault.Credentials
  else
    TDocVariantData(result).InitFast(dvArray);
end;

procedure TGraphSecretHost.SetCredential(const aName: RawUtf8;
  const aFields: SpiUtf8; const aHosts: RawUtf8);
begin
  if fVault = nil then
    EGraph.RaiseU('No credential can be stored: this process has no key ' +
      'for them');
  fVault.PutCredential(aName, aFields, aHosts);
end;

function TGraphSecretHost.RemoveCredential(const aName: RawUtf8): boolean;
begin
  result := (fVault <> nil) and
            fVault.RemoveCredential(aName);
end;

procedure TGraphSecretHost.SetHttp(const aValue: IHttpPort);
begin
  fHttp := aValue;
end;

function TGraphSecretHost.Consents: TConsents;
begin
  // made when first asked: the vault and the port are both set by then
  fLock.Lock;
  try
    if (fConsents = nil) and
       (fVault <> nil) and
       (fHttp <> nil) then
    begin
      fConsents := TConsents.Create(fVault, fHttp);
      if fConsentLifeMs > 0 then
        fConsents.LifeMs := fConsentLifeMs;
    end;
    result := fConsents;
  finally
    fLock.UnLock;
  end;
  if result = nil then
    EGraph.RaiseU('No consent can be asked here: this process stores no ' +
      'credential, or calls no server');
end;

procedure TGraphSecretHost.SetConsentLifeMs(aValue: Int64);
begin
  fConsentLifeMs := aValue;
  if fConsents <> nil then
    fConsents.LifeMs := aValue;
end;

function TGraphSecretHost.ConsentUrl(const aName, aRedirect: RawUtf8): RawUtf8;
begin
  result := Consents.Start(aName, aRedirect);
end;

function TGraphSecretHost.ConsentCode(const aState, aCode: RawUtf8): RawUtf8;
begin
  result := Consents.Finish(aState, aCode);
end;

function TGraphSecretHost.RemoveSecret(const aName: RawUtf8): boolean;
begin
  result := (fVault <> nil) and
            fVault.Remove(aName);
end;

function TGraphSecretHost.GetSecrets: ISecretStore;
begin
  result := fRunner.Secrets;
end;

procedure TGraphSecretHost.SetSecrets(const aValue: ISecretStore);
begin
  fVault := nil;
  fRunner.Secrets := aValue;
end;

end.
