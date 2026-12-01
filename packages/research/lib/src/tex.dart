/// Undoes the few TeX accents found in arXiv author lists
/// (`Yi\u{g}it \.Ince`), as Unicode combining marks.
library;

const _accents = {
  "'": '\u0301',
  '`': '\u0300',
  '^': '\u0302',
  '"': '\u0308',
  '~': '\u0303',
  '=': '\u0304',
  '.': '\u0307',
  'u': '\u0306',
  'v': '\u030C',
  'H': '\u030B',
  'c': '\u0327',
  'k': '\u0328',
};

const _letters = {
  'i': 'ı',
  'o': 'ø',
  'O': 'Ø',
  'l': 'ł',
  'L': 'Ł',
  'ss': 'ß',
  'aa': 'å',
  'AA': 'Å',
  'ae': 'æ',
  'AE': 'Æ',
  'oe': 'œ',
  'OE': 'Œ',
};

// `\'e`, `\'{e}`, `{\'e}`; letter commands need braces or a space:
// `\u{g}`, `\u g`.
final _symbolAccent = RegExp(
  r"""\\(['`^"~=.])\s*(?:\{\s*([A-Za-z]|\\i)\s*\}|([A-Za-z]|\\i))""",
);
final _letterAccent = RegExp(
  r'\\([uvHck])(?:\s*\{\s*([A-Za-z]|\\i)\s*\}|\s+([A-Za-z]))',
);
final _letterCommand = RegExp(
  r'\\(ss|aa|AA|ae|AE|oe|OE|[ioOlL])(?![A-Za-z])\s?',
);

/// [text] with TeX accents and special letters as Unicode, and grouping
/// braces removed. Text without a backslash is returned as is.
String decodeTex(String text) {
  if (!text.contains(r'\')) return text;
  String base(Match m) {
    final b = m.group(2) ?? m.group(3)!;
    return b == r'\i' ? 'i' : b;
  }

  return text
      .replaceAllMapped(_symbolAccent, (m) => '${base(m)}${_accents[m[1]]}')
      .replaceAllMapped(_letterAccent, (m) => '${base(m)}${_accents[m[1]]}')
      .replaceAllMapped(_letterCommand, (m) => _letters[m[1]]!)
      .replaceAll(RegExp(r'[{}]'), '');
}
