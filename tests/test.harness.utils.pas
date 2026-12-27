/// shared values and helpers of the regression tests
unit test.harness.utils;

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  mormot.core.unicode;

var
  /// file name with characters in the Western code page
  ACCENT_MD: RawUtf8;
  /// file name with characters outside of the Western code page
  KANJI_MD: RawUtf8;

implementation

initialization
  ACCENT_MD := UnicodeStringToUtf8('d'#$00E9'j'#$00E0'.md');
  KANJI_MD := UnicodeStringToUtf8(#$65E5#$672C'.md');

end.
