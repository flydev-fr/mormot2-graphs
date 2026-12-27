/// persistence entities and port of the file trees
// - part of the harness2-pascal project
unit harness.dom.store;

{
  *****************************************************************************

    - TOrmFileBlob / TOrmTreeManifest: immutable, addressed by their SHA-256
    - ITreeRepository: what the application needs from the persistence

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.text,
  mormot.orm.base,
  mormot.orm.core,
  harness.dom.tree;

type
  /// exception raised on persistence error or corrupted content
  EHarnessStore = class(ESynException);

  /// one file content, stored once whatever the number of trees using it
  TOrmFileBlob = class(TOrm)
  protected
    fHash: RawUtf8;
    fSize: Int64;
    fContent: RawBlob;
  published
    /// lowercase hexadecimal SHA-256 of the content
    property Hash: RawUtf8 index 64
      read fHash write fHash stored AS_UNIQUE;
    /// content length in bytes
    property Size: Int64
      read fSize write fSize;
    /// raw content
    property Content: RawBlob
      read fContent write fContent;
  end;

  /// one file tree, as a sorted list of paths and content hashes
  TOrmTreeManifest = class(TOrm)
  protected
    fHash: RawUtf8;
    fFiles: RawUtf8;
  published
    /// lowercase hexadecimal SHA-256 of Files
    property Hash: RawUtf8 index 64
      read fHash write fHash stored AS_UNIQUE;
    /// one 'hash path' line per file
    property Files: RawUtf8
      read fFiles write fFiles;
  end;

  /// persistence of the file contents and trees
  // - every method is thread-safe
  ITreeRepository = interface(IInvokable)
    ['{6B3B7F0C-4B0C-4D0E-9C43-6F6C0A5B1D21}']
    /// store a content and return its hash
    function SaveBlob(const aContent: RawByteString): RawUtf8;
    /// retrieve a content from its hash - returns false if unknown
    function LoadBlob(const aHash: RawUtf8; out aContent: RawByteString): boolean;
    /// store a whole tree and return its hash
    function SaveTree(aTree: TFileTree): RawUtf8;
    /// replace aTree with a stored tree - returns false if unknown
    function LoadTree(const aHash: RawUtf8; aTree: TFileTree): boolean;
    /// number of distinct contents
    function BlobCount: Int64;
  end;

implementation

end.
