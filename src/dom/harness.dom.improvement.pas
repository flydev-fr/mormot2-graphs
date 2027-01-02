/// the stored cases and campaigns of an improvement, and what a campaign may
// spend
// - part of the mormot2-graphs project
unit harness.dom.improvement;

{
  *****************************************************************************

    - TOrmImprovementCase: what one agent node was asked in a finished run
    - TOrmImprovementCampaign: one search of a better system prompt, over cases
    - IImprovementStore: implemented by harness.infra.store.orm
    - ICampaignBudget: how many inferences a campaign may still make

    A case and a campaign belong to the user who stored them, and to nobody
    else: the ones of another user are as ones which are not there, and a
    program with no user has the ones of '', which no user has.

    What is stored is a document which only its writer knows: a case holds a
    prompt and what was expected, which are private. Nothing here decides what
    of it a user or an agent may read.

    A budget is charged before each inference, never after: a call which is
    not paid for is not made.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.os,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.graph.value;

type
  /// a campaign asked for one inference more than it may make
  // - an EGraph: what it says is for the user
  ECampaignBudget = class(EGraph);

  /// what a user stored for an improvement: only the document ever changes,
  // until its user removes it
  TOrmImprovement = class(TOrm)
  protected
    fOwnerKey: RawUtf8;
    fData: variant;
  published
    /// AgentOwnerKey() of the user it belongs to: what it is found by
    // - a text compares as its collation says, and two users are never one
    property OwnerKey: RawUtf8 index 64
      read fOwnerKey write fOwnerKey;
    /// the document, with no id: its id is the one of its row
    property Data: variant
      read fData write fData;
  end;
  TOrmImprovementClass = class of TOrmImprovement;
  TOrmImprovementObjArray = array of TOrmImprovement;

  /// the private snapshot of what an agent node was asked in a finished run
  TOrmImprovementCase = class(TOrmImprovement);

  /// one campaign, with where it is and what it found
  TOrmImprovementCampaign = class(TOrmImprovement);

  /// persistence of the cases and of the campaigns of the users
  // - every method is thread-safe
  // - each one is only ever asked with its user, '' for a program with none:
  // the one of another user is unknown, in the same words as one which was
  // never stored
  // - a document is a JSON object: its "id" is the one of the store, and one
  // which was given is not kept
  // - what the caller did wrong is refused as EGraph, and what could not be
  // stored as EHarnessStore
  IImprovementStore = interface
    ['{2F6A9D13-7C40-4E8B-B5A2-83D1C6E9F047}']
    /// store a new case, and return its id
    function AddCase(const aUser: RawUtf8; const aData: variant): Int64;
    /// a stored case as it was given, with its id - raises EGraph if this
    // user has no such one
    function LoadCase(const aUser: RawUtf8; aId: Int64): variant;
    /// the cases of a user as LoadCase gives them, first one first
    function Cases(const aUser: RawUtf8): variant;
    /// store a new campaign, and return its id
    function AddCampaign(const aUser: RawUtf8; const aData: variant): Int64;
    /// a stored campaign as it was last written, with its id - raises EGraph
    // if this user has no such one
    function LoadCampaign(const aUser: RawUtf8; aId: Int64): variant;
    /// the campaigns of a user as LoadCampaign gives them, first one first
    function Campaigns(const aUser: RawUtf8): variant;
    /// replace what is stored of a campaign: nothing of before is kept
    // - raises EGraph if this user has no such one
    procedure UpdateCampaign(const aUser: RawUtf8; aId: Int64;
      const aData: variant);
    /// remove a stored case, and nothing else: who refuses the one a campaign
    // still names is its caller
    // - raises EGraph if this user has no such one
    procedure DeleteCase(const aUser: RawUtf8; aId: Int64);
    /// remove a stored campaign: its cases stay
    // - raises EGraph if this user has no such one
    procedure DeleteCampaign(const aUser: RawUtf8; aId: Int64);
  end;

  /// how many inferences a campaign may make
  // - every method is thread-safe
  ICampaignBudget = interface
    ['{91C4E7B2-5D08-4A36-8F1D-6B2A0E93C574}']
    /// to be called before each inference: raises ECampaignBudget, and counts
    // nothing, once Limit calls were charged
    procedure Charge;
    /// how many calls were charged - never more than Limit
    function Calls: integer;
    /// how many calls may be charged in all
    function Limit: integer;
  end;

/// a budget of aLimit calls, none of which was charged
// - a limit which is not above 0 allows no call at all
function NewCampaignBudget(aLimit: integer): ICampaignBudget;


implementation

type
  TCampaignBudget = class(TInterfacedObject, ICampaignBudget)
  protected
    fSafe: TLightLock;
    fLimit, fCalls: integer;
  public
    constructor Create(aLimit: integer); reintroduce;
    // ICampaignBudget methods
    procedure Charge;
    function Calls: integer;
    function Limit: integer;
  end;


{ TCampaignBudget }

constructor TCampaignBudget.Create(aLimit: integer);
begin
  inherited Create;
  if aLimit > 0 then
    fLimit := aLimit;
end;

procedure TCampaignBudget.Charge;
var
  paid: boolean;
begin
  // compared and counted at once: two threads never share the last call
  fSafe.Lock;
  paid := fCalls < fLimit;
  if paid then
    inc(fCalls);
  fSafe.UnLock;
  if not paid then
    ECampaignBudget.RaiseUtf8('The campaign may make % calls of a model, ' +
      'and made them all', [fLimit]);
end;

function TCampaignBudget.Calls: integer;
begin
  fSafe.Lock;
  result := fCalls;
  fSafe.UnLock;
end;

function TCampaignBudget.Limit: integer;
begin
  result := fLimit;
end;


function NewCampaignBudget(aLimit: integer): ICampaignBudget;
begin
  result := TCampaignBudget.Create(aLimit);
end;

end.
