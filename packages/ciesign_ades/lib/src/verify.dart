import 'dart:typed_data';

import 'algorithms.dart';
import 'cms.dart';
import 'pdf/pdf_document.dart';
import 'pdf/pdf_objects.dart';
import 'pdf/revisions.dart';
import 'trust.dart';
import 'timestamp.dart';
import 'x509.dart';

/// Esito della verifica di una firma: integrità crittografica e catena fino
/// alle CA della CIE del Ministero dell'Interno ([chain]). Lo stato di revoca
/// si controlla a parte, perché serve la rete: vedi `RevocationChecker`.
class SignatureReport {
  SignatureReport({
    required this.integrity,
    required this.certificate,
    this.signingTime,
    this.hasTimestamp = false,
    this.fieldName,
    this.coversWholeDocument,
    this.subFilter,
    this.chain,
    this.timestamp,
    this.isDocumentTimestamp = false,
    this.laterChanges = LaterChanges.none,
    this.signedLength,
    this.protectsCertificate = true,
  });

  /// Firma presente ma illeggibile: resta nell'elenco, con le altre firme
  /// del documento che si leggono.
  SignatureReport.unreadable({this.fieldName, this.subFilter})
    : integrity = SignatureIntegrity.unreadable,
      certificate = null,
      signingTime = null,
      hasTimestamp = false,
      coversWholeDocument = null,
      chain = null,
      timestamp = null,
      isDocumentTimestamp = false,
      laterChanges = LaterChanges.none,
      signedLength = null,
      protectsCertificate = true;

  /// Solo PAdES: che cosa è cambiato nel PDF dopo questa firma.
  final LaterChanges laterChanges;

  /// Solo PAdES: byte iniziali del file che formano la versione firmata.
  final int? signedLength;

  /// Vero se la firma dichiara in modo protetto il certificato usato.
  final bool protectsCertificate;

  /// Catena del firmatario verso le CA della CIE; nullo senza certificato.
  final ChainReport? chain;

  final SignatureIntegrity integrity;
  final Certificate? certificate;
  final DateTime? signingTime;
  final bool hasTimestamp;

  /// Solo PAdES: nome del campo firma, copertura del file e SubFilter.
  final String? fieldName;
  final bool? coversWholeDocument;
  final String? subFilter;

  /// Marca temporale: della firma, oppure la marca stessa quando
  /// [isDocumentTimestamp] è vero. Nulla se assente o illeggibile.
  final TimestampInfo? timestamp;

  /// Vero per una DocTimeStamp PAdES: non è una firma di una persona ma una
  /// marca temporale sull'intero documento.
  final bool isDocumentTimestamp;

  bool get isIntact => integrity == SignatureIntegrity.valid;

  /// Validità del certificato del firmatario rispetto a oggi, come fanno
  /// i verificatori (EU DSS, Aruba Sign, Dike): la data dichiarata nella firma
  /// la sceglie chi firma e non prova nulla; solo una marca temporale integra
  /// dimostra che la firma esisteva prima della scadenza del certificato.
  CertificateTime get certificateTime => certificateTimeAt(DateTime.now());

  CertificateTime certificateTimeAt(DateTime now) {
    final c = certificate;
    if (c == null) return CertificateTime.unknown;
    final st = signingTime;
    if (now.isBefore(c.notBefore) || (!isDocumentTimestamp && st != null && st.isBefore(c.notBefore))) {
      return CertificateTime.notYetValid;
    }
    if (!now.isAfter(c.notAfter)) return CertificateTime.valid;
    final t = timestamp;
    final poe = !isDocumentTimestamp && t != null && t.isValid ? t.genTime : null;
    if (poe != null && !poe.isBefore(c.notBefore) && !poe.isAfter(c.notAfter)) return CertificateTime.validAtTimestamp;
    return CertificateTime.expired;
  }
}

/// Validità temporale del certificato del firmatario.
enum CertificateTime {
  /// Certificato valido oggi.
  valid,

  /// Certificato scaduto oggi, ma una marca temporale integra prova che la
  /// firma è stata apposta mentre era valido.
  validAtTimestamp,

  /// Certificato scaduto e nessuna prova che la firma sia anteriore alla scadenza.
  expired,

  /// Certificato non ancora valido oggi o alla data dichiarata della firma.
  notYetValid,

  /// Certificato assente nella firma.
  unknown,
}

/// La busta contiene solo la firma: manca il documento a cui si riferisce.
class DetachedSignatureException implements Exception {
  const DetachedSignatureException();
  String get message => 'Firma staccata: per verificarla serve anche il documento originale';
  @override
  String toString() => message;
}

/// Verifica e sbustamento di un file CAdES (.p7m).
class CadesFile {
  CadesFile._(this.cms, this.reports);

  /// [detachedContent] serve solo per le firme staccate.
  factory CadesFile.open(Uint8List p7m, {Uint8List? detachedContent}) {
    final cms = CmsSignedData.parse(p7m);
    final content = cms.content ?? detachedContent;
    if (content == null) throw const DetachedSignatureException();
    final digests = _Digests((a) => a.convert(content));
    final reports = [
      for (final s in cms.signers) _readable(() => _report(cms, s, digests, s.signingTime)),
      for (var i = 0; i < cms.unreadableSigners; i++) SignatureReport.unreadable(),
    ];
    return CadesFile._(cms, reports);
  }

  final CmsSignedData cms;
  final List<SignatureReport> reports;

  /// Documento estratto dalla busta (sbustamento), disponibile anche quando la
  /// firma non è integra: l'esito della verifica va mostrato accanto.
  Uint8List? get content => cms.content;

  /// Nome del file estratto: "contratto.pdf.p7m" diventa "contratto.pdf",
  /// anche con più firme annidate ("x.pdf.p7m.p7m").
  static String unwrappedName(String name) {
    var n = name;
    while (n.toLowerCase().endsWith('.p7m')) {
      n = n.substring(0, n.length - 4);
    }
    return n == name ? '$name.estratto' : n;
  }
}

/// Marca temporale di firma: copre il valore della firma (RFC 3161, CAdES-T).
TimestampInfo? _signatureTimestamp(CmsSignerInfo s) {
  final token = s.signatureTimestampToken;
  if (token == null) return null;
  try {
    return TimestampInfo.parse(token, s.signature);
  } on Object {
    return null;
  }
}

/// Impronte del contenuto, calcolate una volta sola per ciascun algoritmo
/// anche quando le firme sono più di una.
class _Digests {
  _Digests(this._compute);
  final Uint8List Function(DigestAlgorithm) _compute;
  final _done = <DigestAlgorithm, Uint8List>{};

  Uint8List call(DigestAlgorithm a) => _done[a] ??= _compute(a);
}

/// Una firma che fa fallire l'analisi non deve nascondere le altre.
SignatureReport _readable(SignatureReport Function() read, {String? fieldName, String? subFilter}) {
  try {
    return read();
  } on Object {
    return SignatureReport.unreadable(fieldName: fieldName, subFilter: subFilter);
  }
}

SignatureReport _report(
  CmsSignedData cms,
  CmsSignerInfo s,
  _Digests digests,
  DateTime? time, {
  String? fieldName,
  String? subFilter,
  bool? covers,
  int? signedLength,
  bool malformed = false,
  LaterChanges laterChanges = LaterChanges.none,
}) => SignatureReport(
  integrity: malformed ? SignatureIntegrity.malformed : s.checkIntegrity(digests.call),
  certificate: s.certificate,
  signingTime: time,
  hasTimestamp: s.hasSignatureTimestamp,
  timestamp: _signatureTimestamp(s),
  chain: _chain(s.certificate, cms.certificates, time),
  protectsCertificate: s.protectsCertificate,
  fieldName: fieldName,
  subFilter: subFilter,
  coversWholeDocument: covers,
  signedLength: signedLength,
  laterChanges: laterChanges,
);

/// Firme presenti in un PDF.
class PadesVerifier {
  static List<SignatureReport> verify(Uint8List pdf) {
    final doc = PdfDocument.parse(pdf);
    final out = <SignatureReport>[];
    final acro = doc.resolve(doc.catalog['AcroForm']);
    if (acro is! PdfDict) return out;
    final fields = doc.resolve(acro['Fields']);
    if (fields is! PdfArray) return out;
    final revisions = RevisionAnalyzer(doc);
    final permission = docMdpPermission(doc);
    final seen = <int>{};

    void visit(PdfObject f, String prefix) {
      // Un albero di campi che torna su sé stesso non deve bloccare l'app.
      if (f is PdfRef && !seen.add(f.number)) return;
      final d = doc.resolve(f);
      if (d is! PdfDict) return;
      final t = d['T'] is PdfString ? (d['T'] as PdfString).text : '';
      final name = prefix.isEmpty || t.isEmpty ? '$prefix$t' : '$prefix.$t';
      final kids = doc.resolve(d['Kids']);
      final type = doc.resolve(d['FT']);
      if (kids is PdfArray && type is PdfNull) {
        for (final k in kids.items) {
          visit(k, name);
        }
        return;
      }
      if (type is! PdfName || type.value != 'Sig') return;
      final v = doc.resolve(d['V']);
      if (v is! PdfDict) return;
      final sub = doc.resolve(v['SubFilter']);
      final subFilter = sub is PdfName ? sub.value : null;
      out.add(
        _readable(
          () => _verifySignature(doc, v, name, subFilter, revisions, permission),
          fieldName: name,
          subFilter: subFilter,
        ),
      );
    }

    for (final f in fields.items) {
      try {
        visit(f, '');
      } on Object {
        out.add(SignatureReport.unreadable());
      }
    }
    return out;
  }

  /// Intervalli firmati ([inizio, vuoto, ripresa, fine]) dei campi con un
  /// segnaposto di soli zeri al posto della firma.
  static List<List<int>> emptySignatureRanges(Uint8List pdf) {
    final doc = PdfDocument.parse(pdf);
    final out = <List<int>>[];
    final acro = doc.resolve(doc.catalog['AcroForm']);
    final fields = acro is PdfDict ? doc.resolve(acro['Fields']) : null;
    if (fields is! PdfArray) return out;
    for (final f in fields.items) {
      final d = doc.resolve(f);
      final v = d is PdfDict ? doc.resolve(d['V']) : null;
      if (v is! PdfDict || v['ByteRange'] == null) continue;
      final c = doc.resolve(v['Contents']);
      if (c is! PdfString || c.bytes.any((b) => b != 0)) continue;
      final br = _byteRange(doc, v, c.bytes);
      if (br == null) throw const FormatException('ByteRange non regolare');
      out.add(br);
    }
    return out;
  }

  /// Versione del PDF che [report] ha firmato, senza le aggiunte successive.
  static Uint8List? signedVersion(Uint8List pdf, SignatureReport report) {
    final n = report.signedLength;
    return n == null || n > pdf.length ? null : Uint8List.sublistView(pdf, 0, n);
  }

  static SignatureReport _verifySignature(
    PdfDocument doc,
    PdfDict sig,
    String name,
    String? sub,
    RevisionAnalyzer revisions,
    int? permission,
  ) {
    final pdf = doc.bytes;
    final contents = (doc.resolve(sig['Contents']) as PdfString).bytes;
    final br = _byteRange(doc, sig, contents);
    final token = _trimZeros(contents);
    final digests = _Digests((a) => br == null ? Uint8List(0) : a.convertRanges(pdf, [(br[0], br[1]), (br[2], br[3])]));
    var changes = br == null ? LaterChanges.unknown : revisions.changesAfter(br[3]);
    final covers = changes == LaterChanges.none;
    // Un documento certificato "senza modifiche" non ammette altre firme.
    if (permission == 1 && changes == LaterChanges.signaturesOnly) changes = LaterChanges.content;
    if (sub == 'ETSI.RFC3161' || doc.resolve(sig['Type']) == const PdfName('DocTimeStamp')) {
      final t = TimestampInfo.parseWith(token, digests.call);
      return SignatureReport(
        integrity: br == null
            ? SignatureIntegrity.malformed
            : !t.imprintMatches
            ? SignatureIntegrity.contentModified
            : t.integrity,
        certificate: t.tsaCertificate,
        signingTime: t.genTime,
        hasTimestamp: true,
        fieldName: name,
        coversWholeDocument: covers,
        signedLength: br?[3],
        laterChanges: changes,
        subFilter: sub,
        timestamp: t,
        isDocumentTimestamp: true,
      );
    }
    final cms = CmsSignedData.parse(token);
    final s = cms.signers.first;
    return _report(
      cms,
      s,
      digests,
      s.signingTime ?? _parsePdfDate(sig['M']),
      fieldName: name,
      subFilter: sub,
      covers: covers,
      signedLength: br?[3],
      malformed: br == null,
      laterChanges: changes,
    );
  }

  /// Estremi dei due intervalli firmati, oppure nullo se il ByteRange non è
  /// quello di una firma regolare. L'unica parte che la firma può lasciare
  /// scoperta è il proprio valore /Contents: accettare un vuoto più ampio
  /// permetterebbe di spostare il contenuto firmato e di mostrarne un altro
  /// (**signature wrapping**).
  static List<int>? _byteRange(PdfDocument doc, PdfDict sig, Uint8List contents) {
    final a = doc.resolve(sig['ByteRange']);
    if (a is! PdfArray || a.items.length != 4) return null;
    final v = <int>[];
    for (final e in a.items) {
      final n = doc.resolve(e);
      if (n is! PdfNumber || n.value is! int || n.intValue < 0) return null;
      v.add(n.intValue);
    }
    final pdf = doc.bytes;
    final gap = v[1], next = v[2], end = v[2] + v[3];
    if (v[0] != 0 || gap < 1 || next < gap + 2 || end > pdf.length || v[3] < 1) return null;
    if (pdf[gap] != 0x3c || pdf[next - 1] != 0x3e) return null;
    var i = 0, high = -1;
    for (var p = gap + 1; p < next - 1; p++) {
      final d = _hexDigit(pdf[p]);
      if (d < 0) return null;
      if (high < 0) {
        high = d;
        continue;
      }
      if (i >= contents.length || contents[i++] != (high << 4 | d)) return null;
      high = -1;
    }
    if (high >= 0 || i != contents.length) return null;
    return [0, gap, next, end];
  }

  static int _hexDigit(int c) => switch (c) {
    >= 0x30 && <= 0x39 => c - 0x30,
    >= 0x41 && <= 0x46 => c - 0x37,
    >= 0x61 && <= 0x66 => c - 0x57,
    _ => -1,
  };

  /// Il valore /Contents è riempito di zeri fino allo spazio riservato.
  static Uint8List _trimZeros(Uint8List c) {
    final root = _tlvLength(c);
    return Uint8List.sublistView(c, 0, root);
  }

  static int _tlvLength(Uint8List c) {
    final l = c[1];
    if (l < 0x80) return 2 + l;
    final n = l & 0x7f;
    var len = 0;
    for (var i = 0; i < n; i++) {
      len = (len << 8) | c[2 + i];
    }
    return 2 + n + len;
  }

  static DateTime? _parsePdfDate(PdfObject? o) {
    if (o is! PdfString) return null;
    // D:AAAAMMGGhhmmss seguito da Z o dallo scarto da UTC (+01'00').
    final m = RegExp(
      r"^(?:D:)?(\d{4})(\d{2})?(\d{2})?(\d{2})?(\d{2})?(\d{2})?(?:Z|([+-])(\d{2})'?(\d{2})?)?",
    ).firstMatch(o.text.trim());
    if (m == null) return null;
    int g(int i, int d) => m[i] == null ? d : int.parse(m[i]!);
    final t = DateTime.utc(g(1, 0), g(2, 1), g(3, 1), g(4, 0), g(5, 0), g(6, 0));
    final offset = Duration(hours: g(8, 0), minutes: g(9, 0));
    return m[7] == '-' ? t.add(offset) : t.subtract(offset);
  }
}

ChainReport? _chain(Certificate? signer, List<Certificate> extra, DateTime? at) {
  if (signer == null) return null;
  try {
    return CieTrust.verify(signer, extra: extra, at: at);
  } on Object {
    return ChainReport(ChainStatus.brokenChain, [signer]);
  }
}
