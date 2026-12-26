import 'dart:typed_data';

/// Codifica **WinAnsi** (ISO 32000-1, allegato D), quella dei caratteri
/// standard dei PDF: Latin-1 più alcuni segni fra 0x80 e 0x9F. Le lettere che
/// non ha, frequenti nei cognomi di altri Paesi europei, si scrivono senza il
/// segno diacritico, come fa la zona a lettura ottica dei documenti d'identità.
class WinAnsi {
  static const _extra = {
    0x20ac: 0x80, 0x201a: 0x82, 0x0192: 0x83, 0x201e: 0x84, 0x2026: 0x85, 0x2020: 0x86, 0x2021: 0x87, //
    0x02c6: 0x88, 0x2030: 0x89, 0x0160: 0x8a, 0x2039: 0x8b, 0x0152: 0x8c, 0x017d: 0x8e, 0x2018: 0x91, //
    0x2019: 0x92, 0x201c: 0x93, 0x201d: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97, 0x02dc: 0x98, //
    0x2122: 0x99, 0x0161: 0x9a, 0x203a: 0x9b, 0x0153: 0x9c, 0x017e: 0x9e, 0x0178: 0x9f, //
  };

  static final _base = {
    for (final (letters, base) in const [
      ('ĀĂĄ', 'A'), ('āăą', 'a'), ('ĆĈĊČ', 'C'), ('ćĉċč', 'c'), ('ĎĐ', 'D'), ('ďđ', 'd'), //
      ('ĒĔĖĘĚẼ', 'E'), ('ēĕėęěẽ', 'e'), ('ĜĞĠĢ', 'G'), ('ĝğġģ', 'g'), ('ĤĦ', 'H'), ('ĥħ', 'h'), //
      ('ĨĪĬĮİ', 'I'), ('ĩīĭįı', 'i'), ('Ĵ', 'J'), ('ĵ', 'j'), ('Ķ', 'K'), ('ķ', 'k'), //
      ('ĹĻĽĿŁ', 'L'), ('ĺļľŀł', 'l'), ('ŃŅŇŊ', 'N'), ('ńņňŋ', 'n'), ('ŌŎŐ', 'O'), ('ōŏő', 'o'), //
      ('ŔŖŘ', 'R'), ('ŕŗř', 'r'), ('ŚŜŞȘ', 'S'), ('śŝşș', 's'), ('ŢŤŦȚ', 'T'), ('ţťŧț', 't'), //
      ('ŨŪŬŮŰŲ', 'U'), ('ũūŭůűų', 'u'), ('Ŵ', 'W'), ('ŵ', 'w'), ('ŶỲỸ', 'Y'), ('ŷỳỹ', 'y'), //
      ('ŹŻ', 'Z'), ('źż', 'z'), ('ẞ', 'SS'), //
    ])
      for (final c in letters.runes) c: base,
  };

  static bool _has(int c) => (c >= 0x20 && c < 0x7f) || (c >= 0xa0 && c <= 0xff) || _extra.containsKey(c);

  /// [s] con le sole lettere che si possono scrivere; "?" dove non c'è una
  /// lettera corrispondente.
  static String printable(String s) {
    final b = StringBuffer();
    for (final c in s.runes) {
      if (_has(c)) {
        b.writeCharCode(c);
      } else if (c >= 0x300 && c <= 0x36f) {
        continue; // segno diacritico separato dalla sua lettera
      } else {
        b.write(_base[c] ?? '?');
      }
    }
    return b.toString();
  }

  static Uint8List encode(String s) => Uint8List.fromList([for (final c in printable(s).runes) _extra[c] ?? c]);
}
