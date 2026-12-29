/// models which run on this computer, with the inference engine of mormot2-ai
// - a GGUF file of one folder is loaded once, and kept until the end
// - no server is asked: the model computes in this process, on the CPU or on
// a Vulkan GPU
unit harness.infra.native;

{$I mormot.defines.inc}

interface

uses
  sysutils,
  classes,
  mormot.core.base,
  mormot.core.os,
  mormot.core.unicode,
  mormot.core.text,
  mormot.core.search,
  mormot.ai.llm.types,
  mormot.ai.llm,
  mormot.ai.llm.native,
  mormot.ai.infer.backend,
  mormot.ai.infer.backend.vulkan,
  mormot.ai.infer.model.qwen3.vulkan;

const
  /// the most tokens of a conversation with a model of this computer
  NATIVE_CONTEXT_DEFAULT = 16384;
  /// the files which are offered
  NATIVE_MODEL_EXT = '.gguf';

type
  /// a model file which is not one, or not there
  ENativeModels = class(ESynException);

  /// loads and keeps the models of one folder
  // - thread-safe: a model is loaded once, whoever asks first
  TNativeModels = class
  protected
    fSafe: TOSLock;
    fFolder: TFileName;
    fKeys: TRawUtf8DynArray;
    fClients: array of ILlmClient;
    fGpu: TInferBackend;
    fMaxContext: integer;
    fTimeoutSeconds: integer;
    function FileOf(const aName: RawUtf8): TFileName;
  public
    constructor Create(const aFolder: TFileName);
    destructor Destroy; override;
    /// the GGUF files of the folder, sorted
    function Names: TRawUtf8DynArray;
    /// the client of a model - aName is a file of the folder, with no path
    // - raise ENativeModels for a name which is not such a file
    // - aGpu computes on the first Vulkan GPU, and raises if there is none
    function Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
    property Folder: TFileName
      read fFolder;
    /// NATIVE_CONTEXT_DEFAULT by default - to be set before the first model
    property MaxContext: integer
      read fMaxContext write fMaxContext;
    /// the longest a whole answer may take - 600 by default
    property TimeoutSeconds: integer
      read fTimeoutSeconds write fTimeoutSeconds;
  end;


implementation

{ TNativeModels }

constructor TNativeModels.Create(const aFolder: TFileName);
begin
  inherited Create;
  fSafe.Init;
  fFolder := IncludeTrailingPathDelimiter(ExpandFileName(aFolder));
  fMaxContext := NATIVE_CONTEXT_DEFAULT;
  fTimeoutSeconds := 600;
end;

destructor TNativeModels.Destroy;
begin
  // a client owns its model and its device: the backend outlives them
  fClients := nil;
  FreeAndNil(fGpu);
  fSafe.Done;
  inherited Destroy;
end;

function TNativeModels.FileOf(const aName: RawUtf8): TFileName;
var
  i: PtrInt;
begin
  if (aName = '') or
     (length(aName) > 200) or
     (aName[1] = '.') or
     not EndWith(aName, '.GGUF') then
    ENativeModels.RaiseUtf8('[%] is not the name of a model file', [aName]);
  for i := 1 to length(aName) do
    if aName[i] in [#0 .. #31, '/', '\', ':', '*', '?', '"', '<', '>', '|'] then
      ENativeModels.RaiseUtf8('[%] is not the name of a model file', [aName]);
  result := fFolder + Utf8ToString(aName);
  if not FileExists(result) then
    ENativeModels.RaiseUtf8('The folder of models has no [%]', [aName]);
end;

function TNativeModels.Names: TRawUtf8DynArray;
var
  found: TFileNameDynArray;
  i: PtrInt;
begin
  result := nil;
  found := FileNames(fFolder, '*' + NATIVE_MODEL_EXT, [ffoExcludesDir]);
  SetLength(result, length(found));
  for i := 0 to high(found) do
    result[i] := StringToUtf8(ExtractFileName(found[i]));
  QuickSortRawUtf8(result, length(result), nil, @StrIComp);
end;

function TNativeModels.Client(const aName: RawUtf8; aGpu: boolean): ILlmClient;
var
  name: TFileName;
  key: RawUtf8;
  i: PtrInt;
  native: TNativeLlmClient;
begin
  name := FileOf(aName);
  key := FormatUtf8('%|%', [aName, ord(aGpu)]);
  // a model is some gigabytes: it is loaded under the lock, once
  fSafe.Lock;
  try
    for i := 0 to high(fKeys) do
      if fKeys[i] = key then
      begin
        result := fClients[i];
        exit;
      end;
    if aGpu and
       (fGpu = nil) then
      fGpu := TInferVulkanBackend.Create;
    if aGpu then
      native := TNativeLlmClient.CreateFromGguf(name, '', fGpu)
    else
      native := TNativeLlmClient.CreateFromGguf(name, '', nil);
    result := native;
    if aGpu then
      native.Device := TQwen3Vulkan.Create(native.Model,
        TInferVulkanBackend(fGpu));
    native.MaxContext := fMaxContext;
    native.TotalTimeoutMs := fTimeoutSeconds * 1000;
    i := length(fKeys);
    SetLength(fKeys, i + 1);
    SetLength(fClients, i + 1);
    fKeys[i] := key;
    fClients[i] := result;
  finally
    fSafe.UnLock;
  end;
end;

end.
