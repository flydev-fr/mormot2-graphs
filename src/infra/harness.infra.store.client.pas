/// the agents of the users via the mORMot ORM
// - part of the mormot2-graphs project
unit harness.infra.store.client;

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.db.core,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.store,
  harness.dom.client;

type
  /// IGraphClients over any IRestOrm storage
  TGraphClientsOrm = class(TInterfacedObject, IGraphClients)
  protected
    fOrm: IRestOrm;
    // what is read then written is so as one
    fSafe: TOSLightLock;
    function IdOf(const aOwner, aClient: RawUtf8): TID;
  public
    constructor Create(const aOrm: IRestOrm); reintroduce;
    destructor Destroy; override;
    // IGraphClients methods
    function Find(const aOwner, aClient: RawUtf8;
      aRow: TOrmGraphClient): boolean;
    procedure Save(aRow: TOrmGraphClient);
    procedure Touch(const aOwner, aClient: RawUtf8; aAt: TUnixMSTime);
    function SetGraphs(const aOwner, aClient: RawUtf8; aEveryGraph: boolean;
      const aGraphs: RawUtf8): boolean;
    function Remove(const aOwner, aClient: RawUtf8;
      aGrantedAt: TUnixMSTime = 0): boolean;
    function List(const aOwner: RawUtf8): TOrmGraphClientObjArray;
  end;


implementation


{ TGraphClientsOrm }

constructor TGraphClientsOrm.Create(const aOrm: IRestOrm);
begin
  inherited Create;
  fSafe.Init;
  fOrm := aOrm;
end;

destructor TGraphClientsOrm.Destroy;
begin
  fSafe.Done;
  inherited Destroy;
end;

function TGraphClientsOrm.IdOf(const aOwner, aClient: RawUtf8): TID;
begin
  result := GetInt64(pointer(fOrm.OneFieldValue(TOrmGraphClient, 'RowID',
    'Key=?', [], [GraphClientKey(aOwner, aClient)])));
end;

function TGraphClientsOrm.Find(const aOwner, aClient: RawUtf8;
  aRow: TOrmGraphClient): boolean;
begin
  result := fOrm.Retrieve('Key=?', [], [GraphClientKey(aOwner, aClient)],
    aRow);
end;

procedure TGraphClientsOrm.Save(aRow: TOrmGraphClient);
var
  done: boolean;
begin
  aRow.Key := GraphClientKey(aRow.Owner, aRow.Client);
  fSafe.Lock;
  try
    aRow.IDValue := IdOf(aRow.Owner, aRow.Client);
    if aRow.IDValue <> 0 then
      done := fOrm.Update(aRow)
    else
      done := fOrm.Add(aRow, {senddata=}true) <> 0;
  finally
    fSafe.UnLock;
  end;
  if not done then
    EHarnessStore.RaiseUtf8('%.Save failed for an agent of [%]', [self,
      aRow.Owner]);
end;

procedure TGraphClientsOrm.Touch(const aOwner, aClient: RawUtf8;
  aAt: TUnixMSTime);
var
  id: TID;
begin
  fSafe.Lock;
  try
    id := IdOf(aOwner, aClient);
    if id <> 0 then
      fOrm.UpdateField(TOrmGraphClient, id, 'UsedAt', [aAt]);
  finally
    fSafe.UnLock;
  end;
end;

function TGraphClientsOrm.SetGraphs(const aOwner, aClient: RawUtf8;
  aEveryGraph: boolean; const aGraphs: RawUtf8): boolean;
var
  row: TOrmGraphClient;
begin
  row := TOrmGraphClient.Create;
  fSafe.Lock;
  try
    result := Find(aOwner, aClient, row);
    if not result then
      exit;
    row.EveryGraph := aEveryGraph;
    row.Graphs := aGraphs;
    // both at once
    result := fOrm.Update(row, 'EveryGraph,Graphs');
  finally
    fSafe.UnLock;
    row.Free;
  end;
end;

function TGraphClientsOrm.Remove(const aOwner, aClient: RawUtf8;
  aGrantedAt: TUnixMSTime): boolean;
var
  id: TID;
begin
  fSafe.Lock;
  try
    id := IdOf(aOwner, aClient);
    // Save() waits for the same lock: what is compared is what is deleted
    result := (id <> 0) and
              ((aGrantedAt = 0) or
               (GetInt64(pointer(fOrm.OneFieldValue(TOrmGraphClient,
                 'GrantedAt', 'RowID=?', [], [id]))) = aGrantedAt)) and
              fOrm.Delete(TOrmGraphClient, id);
  finally
    fSafe.UnLock;
  end;
end;

function TGraphClientsOrm.List(const aOwner: RawUtf8): TOrmGraphClientObjArray;
begin
  result := nil;
  if aOwner = '' then
    fOrm.RetrieveListObjArray(result, TOrmGraphClient,
      '1=1 order by Owner,Name,RowID', [])
  else
    fOrm.RetrieveListObjArray(result, TOrmGraphClient,
      'Owner=? order by Name,RowID', [aOwner]);
end;

end.
