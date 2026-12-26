import 'dart:typed_data';

import 'pdf_document.dart';
import 'pdf_objects.dart';

/// Che cosa è cambiato in un PDF dopo una firma.
enum LaterChanges {
  /// La firma copre l'intero file.
  none,

  /// Solo aggiunte ammesse: altre firme, marche temporali e dati per la
  /// verifica nel tempo (DSS). Il documento firmato non cambia.
  signaturesOnly,

  /// Campi di un modulo compilati o cambiati dopo la firma.
  formFields,

  /// Pagine, annotazioni o altri contenuti cambiati dopo la firma.
  content,

  /// Aggiunte che non si riescono ad analizzare.
  unknown,
}

/// Confronto fra la versione firmata di un PDF e il file di oggi.
///
/// Un PDF firmato si può estendere con un **aggiornamento incrementale**
/// (ISO 32000-1, 7.5.6) che lascia la firma matematicamente integra anche se
/// il testo mostrato diventa un altro. Il confronto parte dagli oggetti
/// raggiungibili nella versione firmata e accetta solo le differenze che
/// servono ad aggiungere firme e marche; tutto il resto va segnalato.
class RevisionAnalyzer {
  RevisionAnalyzer(this.current);

  final PdfDocument current;

  /// [signedLength] è la fine dell'intervallo firmato.
  LaterChanges changesAfter(int signedLength) {
    final bytes = current.bytes;
    if (_onlyWhite(bytes, signedLength)) return LaterChanges.none;
    try {
      final signed = PdfDocument.parse(Uint8List.sublistView(bytes, 0, signedLength));
      // Aggiunte senza una propria xref, o con una xref danneggiata: altri
      // lettori potrebbero mostrare qualcosa di diverso da ciò che si vede qui.
      if (signed.wasReconstructed || current.wasReconstructed || current.lastXrefOffset < signedLength) {
        return LaterChanges.unknown;
      }
      return _Comparison(signed, current).run();
    } on Object {
      return LaterChanges.unknown;
    }
  }

  static bool _onlyWhite(Uint8List b, int from) {
    for (var i = from; i < b.length; i++) {
      final c = b[i];
      if (c != 0x0a && c != 0x0d && c != 0x20) return false;
    }
    return true;
  }
}

class _Comparison {
  _Comparison(this.old, this.now);

  final PdfDocument old, now;
  var _result = LaterChanges.signaturesOnly;

  void _raise(LaterChanges c) {
    if (c.index > _result.index) _result = c;
  }

  /// Voci del catalogo che non cambiano ciò che si vede: dati di convalida,
  /// metadati e struttura per l'accessibilità, che altri programmi
  /// aggiornano quando aggiungono una firma.
  static const _catalogInvisible = {'DSS', 'Metadata', 'Extensions', 'Version', 'Perms', 'StructTreeRoot'};

  LaterChanges run() {
    if (old.rootRef != now.rootRef) return LaterChanges.content;
    final roles = <int, _Role>{old.rootRef.number: _Role.catalog};
    final acro = old.catalog['AcroForm'];
    if (acro is PdfRef) roles[acro.number] = _Role.form;
    final form = old.resolve(acro);
    if (form is PdfDict && form['Fields'] is PdfRef) roles[(form['Fields'] as PdfRef).number] = _Role.widgetList;
    for (final p in old.pages) {
      roles[p.number] = _Role.page;
      final d = old.resolve(p);
      if (d is PdfDict && d['Annots'] is PdfRef) roles[(d['Annots'] as PdfRef).number] = _Role.widgetList;
    }

    for (final n in _reachable()) {
      if (_sameLocation(n)) continue;
      final a = _get(old, n), b = _get(now, n);
      if (_same(a, b)) continue;
      switch (roles[n]) {
        case _Role.catalog when a is PdfDict && b is PdfDict:
          _catalog(a, b);
        case _Role.form when a is PdfDict && b is PdfDict:
          _form(a, b);
        case _Role.page when a is PdfDict && b is PdfDict:
          _page(a, b);
        case _Role.widgetList when a is PdfArray && b is PdfArray:
          _widgets(a, b);
        default:
          _raise(_field(a, b));
      }
      if (_result == LaterChanges.content) break;
    }
    return _result;
  }

  /// Oggetti raggiungibili dal catalogo nella versione firmata, esclusi
  /// quelli usati solo dalle voci che non si vedono.
  Set<int> _reachable() {
    final seen = <int>{};
    final todo = <PdfObject>[];
    void push(PdfObject? o) {
      if (o is PdfRef) {
        if (seen.add(o.number)) todo.add(_get(old, o.number));
      } else if (o is PdfDict || o is PdfArray || o is PdfStream) {
        todo.add(o!);
      }
    }

    seen.add(old.rootRef.number);
    old.catalog.entries.forEach((k, v) {
      if (!_catalogInvisible.contains(k)) push(v);
    });
    while (todo.isNotEmpty) {
      switch (todo.removeLast()) {
        case PdfArray a:
          a.items.forEach(push);
        case PdfDict d:
          d.entries.values.forEach(push);
        case PdfStream s:
          s.dict.entries.values.forEach(push);
      }
    }
    return seen;
  }

  static PdfObject _get(PdfDocument d, int number) {
    try {
      return d.resolve(PdfRef(number, 0));
    } on Object {
      return const PdfNull();
    }
  }

  /// Stesso punto del file: l'oggetto non è stato riscritto.
  bool _sameLocation(int n) {
    final a = old.location(n), b = now.location(n);
    if (a == null || b == null) return a == b;
    if (a != b) return false;
    return !a.compressed || old.location(a.offset) == now.location(a.offset);
  }

  static bool _same(PdfObject? a, PdfObject? b) {
    if (identical(a, b)) return true;
    switch (a) {
      case null || PdfNull():
        return b == null || b is PdfNull;
      case PdfNumber(:final value):
        return b is PdfNumber && b.value == value;
      case PdfBool(:final value):
        return b is PdfBool && b.value == value;
      case PdfString(:final bytes):
        return b is PdfString && _sameBytes(bytes, b.bytes);
      case PdfArray(:final items):
        if (b is! PdfArray || b.items.length != items.length) return false;
        for (var i = 0; i < items.length; i++) {
          if (!_same(items[i], b.items[i])) return false;
        }
        return true;
      case PdfDict():
        return b is PdfDict && _changedKeys(a, b).isEmpty;
      case PdfStream():
        return b is PdfStream && _same(a.dict, b.dict) && _sameBytes(a.data, b.data);
      default:
        return a == b;
    }
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Set<String> _changedKeys(PdfDict a, PdfDict b) => {
    for (final k in {...a.entries.keys, ...b.entries.keys})
      if (!_same(a[k], b[k])) k,
  };

  void _catalog(PdfDict a, PdfDict b) {
    for (final k in _changedKeys(a, b)) {
      if (_catalogInvisible.contains(k)) continue;
      if (k != 'AcroForm') {
        _raise(LaterChanges.content);
        return;
      }
      final x = old.resolve(a[k]), y = now.resolve(b[k]);
      if (y is! PdfDict || (x is! PdfDict && x is! PdfNull)) {
        _raise(LaterChanges.content);
        return;
      }
      _form(x is PdfDict ? x : PdfDict(), y);
    }
  }

  void _form(PdfDict a, PdfDict b) {
    for (final k in _changedKeys(a, b)) {
      switch (k) {
        // Impostazioni che i programmi di firma aggiungono al modulo.
        case 'SigFlags' || 'DR' || 'DA' || 'NeedAppearances':
          break;
        case 'Fields':
          final x = old.resolve(a[k]), y = now.resolve(b[k]);
          _widgets(x is PdfArray ? x : PdfArray(), y is PdfArray ? y : PdfArray());
        default:
          _raise(LaterChanges.content);
      }
    }
  }

  void _page(PdfDict a, PdfDict b) {
    for (final k in _changedKeys(a, b)) {
      switch (k) {
        case 'Tabs' || 'StructParents':
          break;
        case 'Annots':
          final x = old.resolve(a[k]), y = now.resolve(b[k]);
          _widgets(x is PdfArray ? x : PdfArray(), y is PdfArray ? y : PdfArray());
        default:
          _raise(LaterChanges.content);
      }
    }
  }

  /// Elenco di annotazioni o di campi: le voci di prima devono restare, nello
  /// stesso ordine, e quelle nuove devono essere firme o marche vere.
  void _widgets(PdfArray a, PdfArray b) {
    if (b.items.length < a.items.length) return _raise(LaterChanges.content);
    for (var i = 0; i < a.items.length; i++) {
      if (!_same(a.items[i], b.items[i])) return _raise(LaterChanges.content);
    }
    for (final o in b.items.skip(a.items.length)) {
      if (!_isSignedField(now.resolve(o))) return _raise(LaterChanges.content);
    }
  }

  bool _isSignedField(PdfObject o) {
    if (o is! PdfDict || o['Kids'] != null) return false;
    final parent = now.resolve(o['Parent']);
    PdfObject? inherited(String k) => now.resolve(o[k] ?? (parent is PdfDict ? parent[k] : null));
    if (inherited('FT') != const PdfName('Sig')) return false;
    final v = inherited('V');
    return v is PdfDict && v['ByteRange'] is PdfArray && v['Contents'] is PdfString;
  }

  /// Un campo già presente: una firma messa in un campo vuoto è ammessa, la
  /// compilazione di un campo si segnala, il resto è una modifica.
  LaterChanges _field(PdfObject a, PdfObject b) {
    if (a is! PdfDict || b is! PdfDict) return LaterChanges.content;
    final type = _inheritedType(a);
    if (type == null) return LaterChanges.content;
    final keys = _changedKeys(a, b);
    if (type == 'Sig') {
      final wasEmpty = old.resolve(a['V']) is PdfNull;
      const allowed = {'V', 'AP', 'AS', 'M', 'MK', 'DA', 'F', 'DR', 'P', 'Lock', 'StructParent'};
      return wasEmpty && _isSignedField(b) && allowed.containsAll(keys) ? LaterChanges.signaturesOnly : LaterChanges.content;
    }
    return const {'V', 'AP', 'AS', 'M', 'I', 'RV', 'DA', 'MK'}.containsAll(keys) ? LaterChanges.formFields : LaterChanges.content;
  }

  String? _inheritedType(PdfDict d) {
    PdfObject node = d;
    for (var i = 0; node is PdfDict && i < 32; i++) {
      final t = old.resolve(node['FT']);
      if (t is PdfName) return t.value;
      node = old.resolve(node['Parent']);
    }
    return null;
  }
}

enum _Role { catalog, form, page, widgetList }

/// Permessi di un documento certificato (**DocMDP**, ISO 32000-1, 12.8.2.2):
/// 1 nessuna modifica, 2 moduli e firme, 3 anche annotazioni. Nullo se il
/// documento non è certificato.
int? docMdpPermission(PdfDocument doc) {
  try {
    final perms = doc.resolve(doc.catalog['Perms']);
    if (perms is! PdfDict) return null;
    final sig = doc.resolve(perms['DocMDP']);
    if (sig is! PdfDict) return null;
    final refs = doc.resolve(sig['Reference']);
    if (refs is PdfArray) {
      for (final r in refs.items) {
        final d = doc.resolve(r);
        if (d is! PdfDict || doc.resolve(d['TransformMethod']) != const PdfName('DocMDP')) continue;
        final params = doc.resolve(d['TransformParams']);
        final p = params is PdfDict ? doc.resolve(params['P']) : null;
        return p is PdfNumber ? p.intValue : 2;
      }
    }
    return 2;
  } on Object {
    return null;
  }
}
