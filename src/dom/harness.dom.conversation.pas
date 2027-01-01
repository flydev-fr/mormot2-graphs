/// the stored conversations with their items, and the port which stores them
// - part of the mormot2-graphs project
unit harness.dom.conversation;

{
  *****************************************************************************

    - TOrmConversation: a conversation of a user, and where it is
    - TOrmConversationItem: one thing which was said or done in it
    - IConversationStore: implemented by harness.infra.store.conversation

    A conversation belongs to the user who opened it, and to nobody else: its
    Owner is an AgentRunScope, which is never empty, and the one of another
    user is as one which is not there.

    Its items are numbered from 1, and none is ever changed nor removed: the
    Revision of a conversation is the number of its last item. Who appends
    says which revision it read, so that nothing is written over what it did
    not read, and an item with its header are stored together or not at all.

    A process which stops leaves its running conversations as they were:
    Interrupt says so in each of them when the next one starts, and nothing is
    run again by itself.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.orm.base,
  mormot.orm.core;

const
  /// the State of a conversation which waits for its user
  CONVERSATION_IDLE = 'idle';
  /// the State of a conversation whose turn is not finished
  CONVERSATION_RUNNING = 'running';
  /// the Kind of the item which says that a turn stopped with its process
  ITEM_RUN_INTERRUPTED = 'run.interrupted';

type
  /// a conversation of a user
  // - only its Revision, its State and its Turn change once it is stored
  TOrmConversation = class(TOrm)
  protected
    fOwner: RawUtf8;
    fKind: RawUtf8;
    fName: RawUtf8;
    fEntry: RawUtf8;
    fVersion: integer;
    fRevision: Int64;
    fTurn: Int64;
    fState: RawUtf8;
  published
    /// AgentRunScope() of the user it belongs to - never empty
    property Owner: RawUtf8
      read fOwner write fOwner;
    /// what it talks to: an agent or a team
    property Kind: RawUtf8
      read fKind write fKind;
    /// the name of what it talks to
    property Name: RawUtf8
      read fName write fName;
    /// who answers first
    property Entry: RawUtf8
      read fEntry write fEntry;
    /// the published version it was opened with
    property Version: integer
      read fVersion write fVersion;
    /// the Seq of its last item - 0 when it has none
    property Revision: Int64
      read fRevision write fRevision;
    /// the number of its last turn - 0 before the first one
    property Turn: Int64
      read fTurn write fTurn;
    /// idle, running or closed
    property State: RawUtf8
      read fState write fState;
  end;
  TOrmConversationObjArray = array of TOrmConversation;

  /// one thing which was said or done in a conversation
  // - never changed once it is stored
  TOrmConversationItem = class(TOrm)
  protected
    fConversation: Int64;
    fSeq: Int64;
    fTurn: Int64;
    fKind: RawUtf8;
    fAgentId: RawUtf8;
    fRunId, fParentRunId: RawUtf8;
    fCallerAgentId: RawUtf8;
    fToolCallId: RawUtf8;
    fRequest: RawUtf8;
    fProtocol: RawUtf8;
    fPayload: variant;
  published
    /// the TOrmConversation.ID
    property Conversation: Int64
      read fConversation write fConversation;
    /// 1 for the first item of its conversation
    property Seq: Int64
      read fSeq write fSeq;
    /// the turn it is a part of
    property Turn: Int64
      read fTurn write fTurn;
    /// what it is, as 'run.interrupted'
    property Kind: RawUtf8
      read fKind write fKind;
    /// a delegation within a turn. An empty value belongs to the root.
    property RunId: RawUtf8
      read fRunId write fRunId;
    property ParentRunId: RawUtf8
      read fParentRunId write fParentRunId;
    /// the agent which said or did it
    property AgentId: RawUtf8
      read fAgentId write fAgentId;
    /// the agent which asked this one - '' when the user did
    property CallerAgentId: RawUtf8
      read fCallerAgentId write fCallerAgentId;
    /// the call of a tool it is a part of
    property ToolCallId: RawUtf8
      read fToolCallId write fToolCallId;
    /// what its sender names it by, so that sending it twice stores it once
    // - compared as it is, and unique in its conversation when not ''
    property Request: RawUtf8
      read fRequest write fRequest;
    /// what only the engine reads back to go on: any text, of any size
    property Protocol: RawUtf8
      read fProtocol write fProtocol;
    /// what it says, as a document
    property Payload: variant
      read fPayload write fPayload;
  end;
  TOrmConversationItemObjArray = array of TOrmConversationItem;

  /// persistence of the conversations with their items
  // - every method is thread-safe
  // - a conversation is only ever asked with its owner, which is compared as
  // it is: the one of another user is as one which is not there
  // - what the caller did wrong is refused as EGraph, and what could not be
  // stored as EHarnessStore
  IConversationStore = interface
    ['{B7D2C0E4-3A51-4C8E-9F26-5E0A7C41D893}']
    /// store a new conversation, which is idle with no item and no turn
    // - aRow has its Owner, and what it talks to: its ID is set here
    procedure CreateConversation(aRow: TOrmConversation);
    /// what is stored of a conversation - returns false, with nothing in
    // aRow, if its owner has no such one
    function Load(const aOwner: RawUtf8; aId: Int64;
      aRow: TOrmConversation): boolean;
    /// the conversations of a user, first one first
    // - to be freed by ObjArrayClear()
    function List(const aOwner: RawUtf8): TOrmConversationObjArray;
    /// the items of a conversation whose Seq is above aAfter, in their order
    // - at most aLimit of them, or all of them when it is 0, which is not for
    // what a user asks
    // - to be freed by ObjArrayClear()
    function Read(const aOwner: RawUtf8; aId, aAfter: Int64;
      aLimit: integer): TOrmConversationItemObjArray;
    /// the item a request stored in a conversation - returns false if none
    // did: who sends a request twice reads what the first one did
    function Request(const aOwner: RawUtf8; aId: Int64;
      const aRequest: RawUtf8; aItem: TOrmConversationItem): boolean;
    /// store one more item, and what its conversation becomes: both or none
    // - aRow comes from Load, with the Turn and the State it has to have once
    // the item is there: nothing else of it is written
    // - refused when the conversation is not the one of aRow.Owner, when its
    // Revision is not the stored one any more, when the Turn goes back, and
    // when the Request of aItem was already stored in it
    // - the Conversation, the Seq and the Turn of aItem are set here, with
    // its ID and the new Revision of aRow
    procedure Append(aRow: TOrmConversation; aItem: TOrmConversationItem);
    /// every running conversation is idle again, after one item which says
    // that its turn was interrupted
    // - for a process which starts, before anything runs: nothing is run
    // again
    procedure Interrupt;
  end;


implementation

end.
