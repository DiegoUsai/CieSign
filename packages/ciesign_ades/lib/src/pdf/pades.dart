import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../algorithms.dart';
import '../cms.dart';
import '../limits.dart';
import '../verify.dart';
import '../x509.dart';
import 'pdf_document.dart';
import 'pdf_objects.dart';
import 'revisions.dart';
import 'win_ansi.dart';

/// Posizione del riquadro della firma visibile, in punti tipografici con
/// origine nell'angolo in basso a sinistra del riquadro visibile della pagina.
class VisibleSignature {
  const VisibleSignature({
    required this.pageIndex,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int pageIndex;
  final double x, y, width, height;
}

/// Testo del riquadro della firma visibile: "Firmato da Nome Cognome il
/// gg/mm/aaaa hh:mm" (D42). Il testo è uno solo, ma può essere disposto su
/// più righe: [layout] sceglie la disposizione con il corpo più grande per la
/// misura del riquadro. PDF firmato e anteprime (PC e telefono) usano lo
/// stesso calcolo, così ciò che si vede prima è ciò che si ottiene.
class SignatureAppearanceText {
  /// Testo libero, sempre sulle righe indicate.
  SignatureAppearanceText(List<String> lines) : this._([lines]);

  /// Il testo si riduce subito ai caratteri che il riquadro sa scrivere, così
  /// anteprima e PDF firmato mostrano la stessa cosa.
  SignatureAppearanceText._(List<List<String>> layouts)
    : layouts = [
        for (final l in layouts) [for (final s in l) WinAnsi.printable(s)],
      ];

  /// Testo della firma con la CIE: titolare come nel certificato, data e ora
  /// locali della firma.
  factory SignatureAppearanceText.cie(String holder, DateTime when) =>
      SignatureAppearanceText.signedBy(holder, formatWhen(when));

  /// Come [SignatureAppearanceText.cie] con data e ora già scritte; serve
  /// anche alle anteprime ("Nome Cognome", "gg/mm/aaaa hh:mm").
  factory SignatureAppearanceText.signedBy(String holder, String when) => SignatureAppearanceText._([
    ['Firmato da $holder il $when'],
    ['Firmato da $holder', 'il $when'],
    ['Firmato da', holder, 'il $when'],
  ]);

  /// Testo d'esempio mostrato nelle anteprime prima della firma.
  static final preview = SignatureAppearanceText.signedBy('Nome Cognome', 'gg/mm/aaaa hh:mm');

  /// Data e ora locali nel formato del riquadro: 10/12/2026 15:11.
  static String formatWhen(DateTime when) {
    String two(int v) => v.toString().padLeft(2, '0');
    final l = when.toLocal();
    return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';
  }

  /// Disposizioni possibili dello stesso testo, dalla più compatta.
  final List<List<String>> layouts;

  /// Righe di testo, nella prima disposizione.
  List<String> get lines => layouts.first;

  /// Margine interno del riquadro, in punti.
  static const padding = 4.0;

  /// Corpo massimo del testo, in punti.
  static const maxFontSize = 11.0;

  /// Interlinea, in multipli del corpo.
  static const lineHeight = 1.25;

  /// Disposizione e corpo del testo per un riquadro di [width] x [height]
  /// punti: vince il corpo più grande, a parità quella con meno righe.
  SignatureLayout layout(double width, double height) {
    SignatureLayout? best;
    for (final lines in layouts) {
      var size = (height - 2 * padding) / (lines.length * lineHeight);
      final widest = lines.fold(0.0, (a, l) => math.max(a, helveticaWidth(l)));
      if (widest > 0) size = math.min(size, (width - 2 * padding) / widest);
      size = math.max(math.min(size, maxFontSize), 1.0);
      if (best == null || size > best.fontSize + 0.01) best = SignatureLayout(lines, size);
    }
    return best!;
  }

  /// Larghezza di [s] in Helvetica, in multipli del corpo (metriche AFM
  /// standard).
  static double helveticaWidth(String s) {
    var w = 0;
    for (final c in WinAnsi.encode(s)) {
      w += c >= 0x20 ? _helvetica[c - 0x20] : 0;
    }
    return w / 1000;
  }

  // Larghezze Helvetica (Adobe Core14 AFM) dei caratteri WinAnsi 0x20-0xFF.
  static const _helvetica = [
    278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, //
    556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556, //
    1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778, //
    667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, //
    333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, //
    556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584, 556, //
    556, 350, 222, 556, 333, 1000, 556, 556, 333, 1000, 667, 333, 1000, 350, 611, 350, //
    350, 222, 222, 333, 333, 350, 556, 1000, 333, 1000, 500, 333, 944, 350, 500, 667, //
    278, 333, 556, 556, 556, 556, 260, 556, 333, 737, 370, 556, 584, 333, 737, 333, //
    400, 584, 333, 333, 333, 556, 537, 278, 333, 333, 365, 556, 834, 834, 834, 611, //
    667, 667, 667, 667, 667, 667, 1000, 722, 667, 667, 667, 667, 278, 278, 278, 278, //
    722, 722, 778, 778, 778, 778, 778, 584, 778, 722, 722, 722, 722, 667, 667, 611, //
    556, 556, 556, 556, 556, 556, 889, 500, 556, 556, 556, 556, 278, 278, 278, 278, //
    556, 556, 556, 556, 556, 556, 556, 584, 611, 556, 556, 556, 556, 500, 556, 500, //
  ];
}

/// Righe e corpo (in punti) del testo dentro il riquadro.
class SignatureLayout {
  const SignatureLayout(this.lines, this.fontSize);
  final List<String> lines;
  final double fontSize;
}

/// Firma **PAdES** di livello B-B in due tempi, come per CAdES: [prepare]
/// compone l'aggiornamento incrementale con lo spazio per la firma e calcola
/// l'impronta da far firmare alla CIE; [finish] inserisce la firma.
class PadesPreparation {
  PadesPreparation._(
    this.preparedPdf,
    this.byteRange,
    this._contentsOffset,
    this._contentsLength,
    this.certificate,
    this.signedAttributes,
    this.contentDigest,
  );

  /// Spazio riservato alla firma CMS, in byte. Basta per certificato, firma e
  /// attributi; quando arriverà la marca temporale andrà aumentato.
  static const defaultReservedBytes = 12288;

  static PadesPreparation prepare(
    Uint8List pdf,
    Certificate certificate, {
    VisibleSignature? visible,
    SignatureAppearanceText? appearance,
    DateTime? signingTime,
    String? reason,
    String? location,
    int reservedBytes = defaultReservedBytes,
  }) {
    final doc = PdfDocument.parse(pdf);
    if (docMdpPermission(doc) == 1) throw const CertifiedPdfException();
    final when = signingTime ?? DateTime.now();
    final w = _IncrementalWriter(doc);

    final sigRef = w.allocate();
    final widgetRef = w.allocate();
    final pageIndex = visible?.pageIndex ?? 0;
    if (pageIndex < 0 || pageIndex >= doc.pages.length) throw ArgumentError('Pagina $pageIndex inesistente');
    final pageRef = doc.pages[pageIndex];

    // Campo firma e annotazione (widget) in un unico oggetto.
    final fieldName = _uniqueFieldName(doc);
    final widget = PdfDict({
      'Type': const PdfName('Annot'),
      'Subtype': const PdfName('Widget'),
      'FT': const PdfName('Sig'),
      'T': PdfString.text(fieldName),
      'V': sigRef,
      'P': pageRef,
      'F': const PdfNumber(132), // Print + Locked
    });
    if (visible != null) {
      final box = doc.pageBox(pageIndex);
      final x0 = box.x + visible.x, y0 = box.y + visible.y;
      widget['Rect'] = PdfArray([
        PdfNumber(x0),
        PdfNumber(y0),
        PdfNumber(x0 + visible.width),
        PdfNumber(y0 + visible.height),
      ]);
      final apRef = w.allocate();
      final text = appearance ?? SignatureAppearanceText.cie(certificate.holderName, when);
      w.put(apRef, _appearanceStream(visible.width, visible.height, text));
      widget['AP'] = PdfDict({'N': apRef});
    } else {
      widget['Rect'] = PdfArray([const PdfNumber(0), const PdfNumber(0), const PdfNumber(0), const PdfNumber(0)]);
    }
    w.put(widgetRef, widget);

    // Annotazione aggiunta alla pagina (o all'array /Annots indiretto).
    final page = (doc.resolve(pageRef) as PdfDict).copy();
    final annots = page['Annots'];
    if (annots is PdfRef) {
      final arr = doc.resolve(annots);
      w.put(annots, PdfArray([if (arr is PdfArray) ...arr.items, widgetRef]));
    } else {
      page['Annots'] = PdfArray([if (annots is PdfArray) ...annots.items, widgetRef]);
      w.put(pageRef, page);
    }

    // Modulo (AcroForm) del documento, nel catalogo o come oggetto a sé.
    final catalog = doc.catalog.copy();
    final acro = catalog['AcroForm'];
    PdfDict form;
    PdfRef? formRef;
    if (acro is PdfRef) {
      formRef = acro;
      form = (doc.resolve(acro) as PdfDict).copy();
    } else {
      form = acro is PdfDict ? acro.copy() : PdfDict();
    }
    final fieldsObj = form['Fields'];
    if (fieldsObj is PdfRef) {
      final arr = doc.resolve(fieldsObj);
      w.put(fieldsObj, PdfArray([if (arr is PdfArray) ...arr.items, widgetRef]));
    } else {
      form['Fields'] = PdfArray([if (fieldsObj is PdfArray) ...fieldsObj.items, widgetRef]);
    }
    form['SigFlags'] = const PdfNumber(3);
    if (formRef != null) {
      w.put(formRef, form);
    } else {
      catalog['AcroForm'] = form;
      w.put(doc.rootRef, catalog);
    }

    // Dizionario di firma con segnaposto di lunghezza fissa per ByteRange e Contents.
    final sig = PdfDict({
      'Type': const PdfName('Sig'),
      'Filter': const PdfName('Adobe.PPKLite'),
      'SubFilter': const PdfName('ETSI.CAdES.detached'),
      'ByteRange': const _Raw(_byteRangePlaceholder),
      'Contents': _Raw('<${'0' * (reservedBytes * 2)}>'),
      'M': PdfString(Uint8List.fromList(latin1.encode(_pdfDate(when)))),
      'Name': PdfString.text(certificate.holderName),
      'Prop_Build': PdfDict({
        'App': PdfDict({'Name': const PdfName('Firmami')}),
      }),
      if (reason != null) 'Reason': PdfString.text(reason),
      if (location != null) 'Location': PdfString.text(location),
    });
    w.put(sigRef, sig);

    final out = w.build();
    // I segnaposto stanno nella parte aggiunta: non serve scorrere il file.
    final brPos = _indexOf(out, _byteRangePlaceholder, pdf.length);
    final cPos = _indexOf(out, '/Contents <', brPos) + '/Contents '.length;
    final cLen = reservedBytes * 2 + 2;
    final range = [0, cPos, cPos + cLen, out.length - (cPos + cLen)];
    final brText = '[${range.map((v) => v.toString().padLeft(10, '0')).join(' ')}]';
    final brBytes = latin1.encode(brText.padRight(_byteRangePlaceholder.length));
    out.setRange(brPos, brPos + brBytes.length, brBytes);

    final digest = DigestAlgorithm.sha256.convertRanges(out, [(0, range[1]), (range[2], out.length)]);
    final attrs = CmsBuilder.signedAttributes(contentDigest: digest, certificate: certificate);
    return PadesPreparation._(out, range, cPos, cLen, certificate, attrs, digest);
  }

  /// Come [prepare], fuori dall'isolate dell'interfaccia per i PDF grandi.
  static Future<PadesPreparation> prepareAsync(
    Uint8List pdf,
    Certificate certificate, {
    VisibleSignature? visible,
    DateTime? signingTime,
  }) => runHeavy(pdf.length, () => prepare(pdf, certificate, visible: visible, signingTime: signingTime));

  /// Impronta di un PDF preparato per la firma, ricalcolata da chi lo riceve
  /// (lo smartphone, UC10); nullo se il file non è un PDF preparato in modo
  /// regolare. L'unico campo di firma ancora vuoto deve coprire tutto il file.
  static Uint8List? preparedDigest(Uint8List pdf) {
    try {
      final empty = PadesVerifier.emptySignatureRanges(pdf);
      if (empty.length != 1 || empty.single.last != pdf.length) return null;
      final [start, gap, next, end] = empty.single;
      return DigestAlgorithm.sha256.convertRanges(pdf, [(start, gap), (next, end)]);
    } on Object {
      return null;
    }
  }

  static int _indexOf(Uint8List data, String pattern, int from) {
    final p = latin1.encode(pattern);
    outer:
    for (var i = from; i <= data.length - p.length; i++) {
      for (var j = 0; j < p.length; j++) {
        if (data[i + j] != p[j]) continue outer;
      }
      return i;
    }
    throw StateError('Segnaposto della firma non trovato');
  }

  static const _byteRangePlaceholder = '[0000000000 0000000000 0000000000 0000000000]';

  /// PDF con lo spazio vuoto per la firma: è anche il documento che lo
  /// smartphone può scaricare per ricontrollare l'impronta.
  final Uint8List preparedPdf;
  final List<int> byteRange;
  final int _contentsOffset;
  final int _contentsLength;
  final Certificate certificate;
  final Uint8List signedAttributes;

  /// Impronta SHA-256 dei byte coperti dal ByteRange.
  final Uint8List contentDigest;

  Uint8List get digestToSign => Uint8List.fromList(sha256.convert(signedAttributes).bytes);

  Uint8List finish(Uint8List signature) {
    if (!certificate.rsaPublicKey.verifySha256(digestToSign, signature)) {
      throw const SignatureMismatchException();
    }
    final cms = CmsBuilder.signedData(
      signedAttributes: signedAttributes,
      signature: signature,
      certificate: certificate,
    );
    final hex = cms.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    if (hex.length > _contentsLength - 2) throw StateError('Spazio riservato alla firma insufficiente');
    final out = Uint8List.fromList(preparedPdf);
    out.setRange(_contentsOffset + 1, _contentsOffset + 1 + hex.length, latin1.encode(hex));
    return out;
  }

  static String _uniqueFieldName(PdfDocument doc) {
    final names = <String>{};
    final acro = doc.resolve(doc.catalog['AcroForm']);
    if (acro is PdfDict) {
      final fields = doc.resolve(acro['Fields']);
      if (fields is PdfArray) {
        for (final f in fields.items) {
          final d = doc.resolve(f);
          if (d is PdfDict && d['T'] is PdfString) names.add((d['T'] as PdfString).text);
        }
      }
    }
    var i = 1;
    while (names.contains('FirmaCIE$i')) {
      i++;
    }
    return 'FirmaCIE$i';
  }

  static String _pdfDate(DateTime t) {
    final u = t.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return "D:${u.year}${two(u.month)}${two(u.day)}${two(u.hour)}${two(u.minute)}${two(u.second)}+00'00'";
  }

  /// Aspetto del riquadro: bordo sottile e testo in Helvetica, uno dei 14
  /// caratteri standard, che non richiede di incorporare font.
  static PdfStream _appearanceStream(double w, double h, SignatureAppearanceText text) {
    final layout = text.layout(w, h);
    final lines = layout.lines, n = lines.length, size = layout.fontSize;
    const pad = SignatureAppearanceText.padding;
    final lead = size * SignatureAppearanceText.lineHeight;
    final sb = StringBuffer()
      ..writeln('q 0.15 0.3 0.6 RG 0.8 w 0.4 0.4 ${PdfNumber.format(w - 0.8)} ${PdfNumber.format(h - 0.8)} re S Q')
      ..writeln('BT /F1 ${PdfNumber.format(size)} Tf 0.1 0.1 0.1 rg');
    var y = h - pad - size;
    for (var i = 0; i < n; i++) {
      final s = PdfString(WinAnsi.encode(lines[i])).toBytes();
      sb.writeln('1 0 0 1 ${PdfNumber.format(pad)} ${PdfNumber.format(y)} Tm ${latin1.decode(s)} Tj');
      y -= lead;
    }
    sb.writeln('ET');
    return PdfStream(
      PdfDict({
        'Type': const PdfName('XObject'),
        'Subtype': const PdfName('Form'),
        'BBox': PdfArray([const PdfNumber(0), const PdfNumber(0), PdfNumber(w), PdfNumber(h)]),
        'Resources': PdfDict({
          'Font': PdfDict({
            'F1': PdfDict({
              'Type': const PdfName('Font'),
              'Subtype': const PdfName('Type1'),
              'BaseFont': const PdfName('Helvetica'),
              'Encoding': const PdfName('WinAnsiEncoding'),
            }),
          }),
        }),
      }),
      Uint8List.fromList(latin1.encode(sb.toString())),
    );
  }
}

/// Il PDF è certificato e chi lo ha certificato non ammette altre firme:
/// aggiungerne una renderebbe non valida la certificazione (DocMDP, P = 1).
class CertifiedPdfException implements Exception {
  const CertifiedPdfException();
  @override
  String toString() =>
      'Questo PDF è certificato e chi lo ha emesso non ammette altre firme al suo interno. '
      'Puoi firmarlo in formato .p7m (CAdES), che lascia il PDF intatto.';
}

/// Valore scritto così com'è, per i segnaposto di lunghezza fissa.
class _Raw extends PdfObject {
  const _Raw(this.text);
  final String text;
  @override
  void writeTo(BytesBuilder out) => out.add(latin1.encode(text));
}

/// Aggiornamento incrementale (ISO 32000-1, 7.5.6): i byte originali restano
/// intatti, così le firme già presenti continuano a valere.
class _IncrementalWriter {
  _IncrementalWriter(this.doc) : _next = doc.size;

  final PdfDocument doc;
  int _next;
  final Map<int, (int gen, PdfObject obj)> _objects = {};
  final Map<int, ({int generation, int offset, bool compressed, int index})> _kept = {};

  PdfRef allocate() => PdfRef(_next++, 0);

  void put(PdfRef ref, PdfObject obj) => _objects[ref.number] = (ref.generation, obj);

  Uint8List build() {
    final out = BytesBuilder(copy: false)..add(doc.bytes);
    final last = doc.bytes.last;
    if (last != 0x0a && last != 0x0d) out.addByte(0x0a);
    final offsets = <int, int>{};
    final numbers = _objects.keys.toList()..sort();
    // Se la xref originale è danneggiata non c'è una sezione precedente a cui
    // rimandare: si scrive l'elenco completo degli oggetti ritrovati.
    if (doc.wasReconstructed) {
      for (final n in doc.objectNumbers) {
        if (!_objects.containsKey(n)) _kept[n] = doc.location(n)!;
      }
    }
    for (final n in numbers) {
      final (gen, obj) = _objects[n]!;
      offsets[n] = out.length;
      out.add(latin1.encode('$n $gen obj\n'));
      obj.writeTo(out);
      out.add(latin1.encode('\nendobj\n'));
    }
    final trailer = PdfDict({
      'Size': PdfNumber(_next),
      'Root': doc.rootRef,
      if (doc.trailer['Info'] != null) 'Info': doc.trailer['Info']!,
      if (doc.trailer['ID'] != null) 'ID': doc.trailer['ID']!,
      if (doc.lastXrefOffset > 0) 'Prev': PdfNumber(doc.lastXrefOffset),
    });
    if (doc.lastXrefIsStream) {
      _writeXrefStream(out, offsets, numbers, trailer);
    } else {
      _writeXrefTable(out, offsets, numbers, trailer);
    }
    return out.toBytes();
  }

  List<(int, int)> _runs(List<int> numbers) {
    final runs = <(int, int)>[];
    for (final n in numbers) {
      if (runs.isNotEmpty && runs.last.$1 + runs.last.$2 == n) {
        runs[runs.length - 1] = (runs.last.$1, runs.last.$2 + 1);
      } else {
        runs.add((n, 1));
      }
    }
    return runs;
  }

  void _writeXrefTable(BytesBuilder out, Map<int, int> offsets, List<int> numbers, PdfDict trailer) {
    final xref = out.length;
    final sb = StringBuffer('xref\n');
    if (_kept.isNotEmpty) sb.write('0 1\n0000000000 65535 f\r\n');
    for (final (start, count) in _runs([...numbers, ..._kept.keys.where((n) => n != 0)]..sort())) {
      sb.write('$start $count\n');
      for (var n = start; n < start + count; n++) {
        final off = offsets[n] ?? _kept[n]!.offset, gen = _objects[n]?.$1 ?? _kept[n]!.generation;
        sb.write('${off.toString().padLeft(10, '0')} ${gen.toString().padLeft(5, '0')} n\r\n');
      }
    }
    sb.write('trailer\n');
    out.add(latin1.encode(sb.toString()));
    trailer.writeTo(out);
    out.add(latin1.encode('\nstartxref\n$xref\n%%EOF\n'));
  }

  static List<int> _be32(int v) => [(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];

  void _writeXrefStream(BytesBuilder out, Map<int, int> offsets, List<int> numbers, PdfDict trailer) {
    final xrefNumber = _next++;
    trailer['Size'] = PdfNumber(_next);
    final xref = out.length;
    offsets[xrefNumber] = xref;
    final all = [...numbers, xrefNumber, ..._kept.keys]..sort();
    final rows = BytesBuilder();
    for (final n in all) {
      final kept = _kept[n];
      if (kept != null) {
        final (type, last) = kept.compressed ? (2, kept.index) : (1, kept.generation);
        rows.add([type, ..._be32(kept.offset), (last >> 8) & 0xff, last & 0xff]);
        continue;
      }
      final off = offsets[n]!;
      final gen = n == xrefNumber ? 0 : _objects[n]!.$1;
      rows
        ..addByte(1)
        ..add(_be32(off))
        ..add([(gen >> 8) & 0xff, gen & 0xff]);
    }
    final index = <PdfObject>[];
    for (final (s, c) in _runs(all)) {
      index
        ..add(PdfNumber(s))
        ..add(PdfNumber(c));
    }
    final dict = trailer.copy()
      ..['Type'] = const PdfName('XRef')
      ..['W'] = PdfArray([const PdfNumber(1), const PdfNumber(4), const PdfNumber(2)])
      ..['Index'] = PdfArray(index);
    out.add(latin1.encode('$xrefNumber 0 obj\n'));
    PdfStream(dict, rows.toBytes()).writeTo(out);
    out.add(latin1.encode('\nendobj\nstartxref\n$xref\n%%EOF\n'));
  }
}
