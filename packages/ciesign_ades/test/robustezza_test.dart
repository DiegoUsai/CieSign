import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:test/test.dart';

/// Regressioni della verifica completa del 26/12/2026: documenti cambiati
/// dopo la firma, firme irregolari, algoritmi diversi dal nostro, file
/// costruiti per bloccare l'app.
void main() {
  Uint8List res(String n) => File('test/resources/$n').readAsBytesSync();
  final cert = Certificate.fromDer(res('titolare-test.der'));
  final key = RsaPrivateKey.fromPkcs8(res('titolare-test.pk8'));
  final out = Directory('build/test-output')..createSync(recursive: true);
  const good = RevocationReport(status: RevocationStatus.good);

  setUpAll(() => CieTrust.testRoots.add(cert));
  tearDownAll(CieTrust.testRoots.clear);

  Uint8List cades(Uint8List content) {
    final p = CadesPreparation.prepare(content, cert);
    return p.finish(key.signSha256(p.digestToSign));
  }

  Uint8List pades(Uint8List pdf, {VisibleSignature? visible, SignatureAppearanceText? text}) {
    final p = PadesPreparation.prepare(pdf, cert, visible: visible, appearance: text);
    return p.finish(key.signSha256(p.digestToSign));
  }

  /// Aggiunge in coda una revisione con gli oggetti [objects] riscritti.
  Uint8List append(Uint8List pdf, Map<int, String> objects) {
    final doc = PdfDocument.parse(pdf);
    final b = BytesBuilder()..add(pdf);
    final offsets = <int, int>{};
    objects.forEach((n, body) {
      offsets[n] = b.length;
      b.add(latin1.encode('$n 0 obj\n$body\nendobj\n'));
    });
    final xref = b.length;
    final sb = StringBuffer('xref\n');
    offsets.forEach((n, o) => sb.write('$n 1\n${o.toString().padLeft(10, '0')} 00000 n\r\n'));
    final size = [doc.size, ...objects.keys.map((n) => n + 1)].reduce((a, b) => a > b ? a : b);
    sb.write('trailer\n<</Size $size/Root ${doc.rootRef}/Prev ${doc.lastXrefOffset}>>\nstartxref\n$xref\n%%EOF\n');
    b.add(latin1.encode(sb.toString()));
    return b.toBytes();
  }

  String text(PdfDocument doc, int n) => latin1.decode(doc.resolve(PdfRef(n, 0)).toBytes());

  group('riconoscimento della busta', () {
    test('un PDF firmato in .p7m binario è una busta, non un PDF', () {
      final p7m = cades(res('semplice.pdf'));
      expect(latin1.decode(p7m.sublist(0, 1024)), contains('%PDF-'), reason: 'il caso che ingannava il riconoscimento');
      final root = Unwrapper.open('contratto.pdf.p7m', p7m);
      expect(root.kind, ContentKind.p7m);
      expect(root.signatures.single.isIntact, isTrue);
      expect(root.innermost.kind, ContentKind.pdf);
      expect(root.innermost.name, 'contratto.pdf');
    });

    test('vale anche per le buste annidate e per un PDF già firmato', () {
      final root = Unwrapper.open('x.pdf.p7m.p7m', cades(cades(pades(res('semplice.pdf')))));
      expect(root.allSignatures, hasLength(3));
      expect(root.allSignatures.every((s) => s.$2.isIntact), isTrue);
    });
  });

  group('modifiche dopo la firma', () {
    test('contenuto sostituito con un aggiornamento incrementale: da controllare', () {
      final r = PadesVerifier.verify(res('firme/modificato-dopo-la-firma.pdf')).single;
      expect(r.isIntact, isTrue, reason: 'la firma è integra: è il documento mostrato a essere un altro');
      expect(r.laterChanges, LaterChanges.content);
      final e = SignatureEvaluation(r, pades: true, revocation: good);
      expect(e.outcome, Outcome.warning);
      expect(e.reason, contains('cambiato dopo la firma'));
    });

    test('si può riaprire la versione firmata', () {
      final pdf = res('firme/modificato-dopo-la-firma.pdf');
      final v = PadesVerifier.signedVersion(pdf, PadesVerifier.verify(pdf).single)!;
      expect(v.length, lessThan(pdf.length));
      expect(PadesVerifier.verify(v).single.laterChanges, LaterChanges.none);
    });

    for (final name in ['semplice', 'compresso']) {
      test('una seconda firma su $name.pdf è un\'aggiunta ammessa', () {
        const box = VisibleSignature(pageIndex: 0, x: 72, y: 60, width: 170, height: 40);
        final rs = PadesVerifier.verify(pades(pades(res('$name.pdf'), visible: box), visible: box));
        expect(rs.map((r) => r.laterChanges), [LaterChanges.signaturesOnly, LaterChanges.none]);
        expect(SignatureEvaluation(rs.first, revocation: good).outcome, Outcome.valid);
      });
    }

    test('la marca temporale del documento è un\'aggiunta ammessa', () {
      final r = PadesVerifier.verify(res('pades-t-doctimestamp.pdf')).firstWhere((r) => !r.isDocumentTimestamp);
      expect(r.laterChanges, LaterChanges.signaturesOnly);
    });

    test('annotazione aggiunta, pagina cambiata, campo di firma finto', () {
      final signed = pades(res('semplice.pdf'));
      final doc = PdfDocument.parse(signed);
      final page = doc.pages.first.number, n = doc.size;
      final p = text(doc, page);
      String withAnnot(String body) => body.contains('/Annots [')
          ? body.replaceFirst('/Annots [', '/Annots [').replaceFirst(']', ' $n 0 R]', body.indexOf('/Annots ['))
          : body.replaceFirst('>>', '/Annots [$n 0 R]>>', body.length - 2);
      final note = append(signed, {page: withAnnot(p), n: '<</Type/Annot/Subtype/FreeText/Rect[0 0 500 500]>>'});
      expect(PadesVerifier.verify(note).single.laterChanges, LaterChanges.content);
      final fake = append(signed, {page: withAnnot(p), n: '<</Type/Annot/Subtype/Widget/FT/Sig/Rect[0 0 500 500]>>'});
      expect(PadesVerifier.verify(fake).single.laterChanges, LaterChanges.content);
      final rotated = append(signed, {page: p.replaceFirst('<<', '<</Rotate 180')});
      expect(PadesVerifier.verify(rotated).single.laterChanges, LaterChanges.content);
    });

    test('un oggetto riscritto uguale non è una modifica', () {
      final signed = pades(res('semplice.pdf'));
      final doc = PdfDocument.parse(signed);
      final page = doc.pages.first.number;
      expect(PadesVerifier.verify(append(signed, {page: text(doc, page)})).single.laterChanges, LaterChanges.signaturesOnly);
    });

    test('byte aggiunti in coda senza una revisione: non analizzabili', () {
      final signed = pades(res('semplice.pdf'));
      final r = PadesVerifier.verify(Uint8List.fromList([...signed, ...latin1.encode('4 0 obj\n<<>>\nendobj\n')])).single;
      expect(r.laterChanges, LaterChanges.unknown);
      expect(SignatureEvaluation(r, revocation: good).outcome, Outcome.warning);
      final spaces = PadesVerifier.verify(Uint8List.fromList([...signed, 0x0d, 0x0a])).single;
      expect(spaces.laterChanges, LaterChanges.none);
    });
  });

  group('ByteRange', () {
    test('un vuoto più ampio della firma: non valida', () {
      final r = PadesVerifier.verify(res('firme/byterange-irregolare.pdf')).single;
      expect(r.integrity, SignatureIntegrity.malformed);
      expect(SignatureEvaluation(r, revocation: good).outcome, Outcome.invalid);
    });

    Uint8List withRange(List<int> Function(List<int>) change) {
      final signed = pades(res('semplice.pdf'));
      final s = latin1.decode(signed);
      final at = s.lastIndexOf('/ByteRange ') + '/ByteRange '.length;
      final end = s.indexOf(']', at) + 1;
      final v = change(RegExp(r'\d+').allMatches(s.substring(at, end)).map((m) => int.parse(m[0]!)).toList());
      final t = '[${v.map((x) => x.toString().padLeft(10, '0')).join(' ')}]';
      return signed..setRange(at, end, latin1.encode(t));
    }

    test('intervalli fuori dal file, in disordine o che non partono da zero', () {
      for (final f in <List<int> Function(List<int>)>[
        (v) => [v[0], v[1], v[2], v[3] + 1000],
        (v) => [1, v[1] - 1, v[2], v[3]],
        (v) => [v[2], v[3], 0, v[1]],
        (v) => [v[0], v[1] - 1, v[2], v[3]],
        (v) => [v[0], v[1], v[2] + 1, v[3] - 1],
      ]) {
        expect(PadesVerifier.verify(withRange(f)).single.integrity, SignatureIntegrity.malformed);
      }
      expect(PadesVerifier.verify(withRange((v) => v)).single.isIntact, isTrue);
    });
  });

  test('una firma illeggibile non nasconde le altre', () {
    final two = pades(pades(res('semplice.pdf')));
    final s = latin1.decode(two);
    // Azzera la prima firma: il CMS non si legge più.
    final at = s.indexOf('/Contents <30') + '/Contents <'.length;
    two.setRange(at, at + 40, latin1.encode('f' * 40));
    final rs = PadesVerifier.verify(two);
    expect(rs.map((r) => r.integrity), [SignatureIntegrity.unreadable, isNot(SignatureIntegrity.unreadable)]);
    final e = SignatureEvaluation(rs.first);
    expect(e.outcome, Outcome.warning);
    expect(e.reason, 'Firma presente ma non leggibile');
  });

  test('firme non leggibili: mai "non contiene firme"', () {
    final bad = cades(Uint8List.fromList([1, 2, 3])).sublist(0, 200);
    final root = Unwrapper.open('x.p7m', Uint8List.fromList(bad));
    expect(root.kind == ContentKind.p7m ? root.hasUnreadableSignatures : root.allSignatures.isEmpty, isTrue);
    expect(overallText(const [], error: true), 'Non è stato possibile leggere le firme');
    expect(worstOutcome(const [], error: true), Outcome.warning);
  });

  group('algoritmi', () {
    for (final f in ['rsa-sha512', 'rsa-pss', 'ecdsa-p256']) {
      test('$f: firma riconosciuta, alterazione rilevata', () {
        final p7m = res('firme/$f.txt.p7m');
        final c = CadesFile.open(p7m);
        expect(c.reports.single.integrity, SignatureIntegrity.valid);
        expect(c.content, isNotEmpty);
        final broken = Uint8List.fromList(p7m)..[p7m.length - 1] ^= 1;
        expect(CadesFile.open(broken).reports.single.integrity, SignatureIntegrity.signatureInvalid);
      });
    }

    test('hash sconosciuto: da controllare e il documento si estrae lo stesso', () {
      final p7m = cades(Uint8List.fromList('testo'.codeUnits));
      final sha256Oid = Der.oid(Oids.sha256);
      var changed = 0;
      for (var i = 0; i + sha256Oid.length <= p7m.length; i++) {
        if (List.generate(sha256Oid.length, (j) => p7m[i + j] == sha256Oid[j]).every((x) => x)) {
          p7m[i + sha256Oid.length - 1] = 0x7f;
          changed++;
        }
      }
      expect(changed, greaterThan(0));
      final f = CadesFile.open(p7m);
      expect(f.reports.single.integrity, SignatureIntegrity.unsupportedAlgorithm);
      expect(utf8.decode(f.content!), 'testo');
      expect(SignatureEvaluation(f.reports.single, revocation: good).outcome, Outcome.warning);
    });
  });

  group('attributi firmati', () {
    Uint8List signWith(List<Uint8List> attrs) {
      final set = Der.setOf(attrs);
      return CmsBuilder.signedData(
        signedAttributes: set,
        signature: key.signSha256(DigestAlgorithm.sha256.convert(set)),
        certificate: cert,
        content: Uint8List.fromList('x'.codeUnits),
      );
    }

    Uint8List attr(String oid, List<int> v) => Der.seq([Der.oid(oid), Der.setOf([v])]);
    final digest = attr(Oids.messageDigest, Der.octets(DigestAlgorithm.sha256.convert('x'.codeUnits)));
    final type = attr(Oids.contentType, Der.oid(Oids.data));

    test('content-type assente o diverso: struttura non regolare', () {
      expect(CadesFile.open(signWith([digest])).reports.single.integrity, SignatureIntegrity.malformed);
      final other = attr(Oids.contentType, Der.oid(Oids.tstInfo));
      expect(CadesFile.open(signWith([digest, other])).reports.single.integrity, SignatureIntegrity.malformed);
    });

    test('senza signing-certificate-v2: da controllare', () {
      final r = CadesFile.open(signWith([digest, type])).reports.single;
      expect(r.isIntact, isTrue);
      expect(r.protectsCertificate, isFalse);
      final e = SignatureEvaluation(r, revocation: good);
      expect(e.outcome, Outcome.warning);
      expect(e.reason, contains('certificato usato'));
    });

    test('signing-certificate-v2 di un altro certificato: non valida', () {
      final id = Der.seq([Der.seq([Der.seq([Der.octets(List.filled(32, 7))])])]);
      final r = CadesFile.open(signWith([digest, type, attr(Oids.signingCertificateV2, id)])).reports.single;
      expect(r.integrity, SignatureIntegrity.signatureInvalid);
    });
  });

  test('revoca non controllata o in corso: mai valida', () {
    final r = CadesFile.open(cades(Uint8List.fromList([1]))).reports.single;
    expect(SignatureEvaluation(r).outcome, Outcome.warning);
    expect(SignatureEvaluation(r).reason, contains('revoca'));
    expect(SignatureEvaluation(r, revocation: const RevocationReport.pending()).outcome, Outcome.warning);
    expect(SignatureEvaluation(r, revocation: good).outcome, Outcome.valid);
  });

  group('file costruiti per bloccare l\'app', () {
    Uint8List zip(Uint8List content, {int? declared}) {
      final data = Uint8List.fromList(ZLibEncoder(raw: true, level: 9).convert(content));
      final b = BytesBuilder();
      Uint8List le(int v, int n) => Uint8List.fromList([for (var i = 0; i < n; i++) (v >> (8 * i)) & 0xff]);
      final name = latin1.encode('a.txt'), size = declared ?? content.length;
      b
        ..add(const [0x50, 0x4b, 3, 4, 20, 0, 0, 0, 8, 0, 0, 0, 0, 0])
        ..add([...le(0, 4), ...le(data.length, 4), ...le(size, 4), ...le(name.length, 2), ...le(0, 2), ...name])
        ..add(data);
      final cd = b.length;
      b
        ..add(const [0x50, 0x4b, 1, 2, 20, 0, 20, 0, 0, 0, 8, 0, 0, 0, 0, 0])
        ..add([...le(0, 4), ...le(data.length, 4), ...le(size, 4), ...le(name.length, 2), ...le(0, 16), ...name]);
      final len = b.length - cd;
      b.add([0x50, 0x4b, 5, 6, 0, 0, 0, 0, 1, 0, 1, 0, ...le(len, 4), ...le(cd, 4), 0, 0]);
      return b.toBytes();
    }

    test('zip che dichiara una misura falsa: l\'estrazione si ferma al limite', () {
      final bomb = zip(Uint8List(8 * 1024 * 1024), declared: 10);
      final root = Unwrapper(maxTotalBytes: 1024 * 1024).openRoot('x.zip', bomb);
      expect(root.children, isEmpty);
      expect(root.note, contains('troppo grande'));
      final ok = Unwrapper.open('x.zip', zip(Uint8List.fromList('ciao'.codeUnits)));
      expect(utf8.decode(ok.children.single.bytes), 'ciao');
    });

    test('stream di un PDF oltre il limite', () {
      final data = Uint8List.fromList(zlib.encode(Uint8List(4 * 1024 * 1024)));
      final s = PdfStream(PdfDict({'Filter': const PdfName('FlateDecode')}), data);
      expect(() => PdfDocument.decodeStream(s, maxBytes: 1024), throwsA(isA<SizeLimitException>()));
    });

    test('strutture annidate senza fine: errore, non blocco', () {
      final ber = Uint8List.fromList([for (var i = 0; i < 100000; i++) ...const [0x30, 0x80]]);
      expect(() => DerNode.parse(ber), throwsFormatException);
      final pdf = Uint8List.fromList(latin1.encode('%PDF-1.4\n1 0 obj\n${'[' * 100000}\nendobj\n'));
      expect(() => PdfDocument.parse(pdf), throwsA(isA<PdfFormatException>()));
    });

    test('esponente RSA smisurato: rifiutato subito', () {
      final k = RsaPublicKey(cert.rsaPublicKey.modulus, (BigInt.one << 2047) + BigInt.one);
      expect(k.verifySha256(List.filled(32, 0), Uint8List(256)), isFalse);
      expect(k.isAcceptable, isFalse);
    });
  });

  group('firma di PDF particolari', () {
    test('PDF certificato senza modifiche ammesse: si spiega e non si firma', () {
      expect(() => pades(res('firme/certificato-senza-modifiche.pdf')), throwsA(isA<CertifiedPdfException>()));
      expect(const CertifiedPdfException().toString(), contains('CAdES'));
    });

    for (final name in ['semplice', 'compresso']) {
      test('$name.pdf con la xref danneggiata: il firmato ha una xref completa', () {
        final pdf = res('$name.pdf');
        final s = latin1.decode(pdf);
        final at = s.lastIndexOf('startxref');
        final broken = Uint8List.fromList([...pdf.sublist(0, at), ...latin1.encode('startxref\n7\n%%EOF\n')]);
        final signed = pades(broken);
        File('${out.path}/$name-xref-ricostruita-signed.pdf').writeAsBytesSync(signed);
        final doc = PdfDocument.parse(signed);
        expect(doc.wasReconstructed, isFalse);
        expect(doc.trailer['Prev'], isNull);
        expect(doc.pages, hasLength(PdfDocument.parse(pdf).pages.length));
        expect(PadesVerifier.verify(signed).single.isIntact, isTrue);
      });
    }

    test('nomi con lettere fuori dal Latin-1', () {
      final t = SignatureAppearanceText.signedBy('Łukasz ȘTEFĂNESCU Šarić', 'oggi');
      expect(t.lines.single, 'Firmato da Lukasz STEFANESCU Šaric il oggi');
      const box = VisibleSignature(pageIndex: 0, x: 72, y: 60, width: 400, height: 40);
      final signed = pades(res('semplice.pdf'), visible: box, text: t);
      File('${out.path}/nome-diacritici-signed.pdf').writeAsBytesSync(signed);
      final s = latin1.decode(signed);
      expect(s, contains('STEFANESCU \x8aaric'));
      expect(SignatureAppearanceText.helveticaWidth('Š'), closeTo(0.667, 1e-9));
    });
  });

  test('data della firma con lo scarto dalla UTC', () {
    final signed = pades(res('semplice.pdf'));
    final s = latin1.decode(signed);
    final m = RegExp(r"D:\d{14}\+00'00'").allMatches(s).last;
    // Cambia solo il testo della data: l'integrità qui non conta.
    signed.setRange(m.start, m.end, latin1.encode("D:20261226101500+01'00'"));
    expect(PadesVerifier.verify(signed).single.signingTime, DateTime.utc(2026, 12, 26, 9, 15));
  });

  test('documenti grandi: il lavoro passa in un altro isolate', () async {
    final big = Uint8List(3 * 1024 * 1024);
    final p = await CadesPreparation.prepareAsync(big, cert);
    final p7m = p.finish(key.signSha256(p.digestToSign));
    final root = await Unwrapper.openAsync('grande.bin.p7m', p7m);
    expect(root.signatures.single.chain!.status, ChainStatus.cie, reason: 'le radici di prova passano nell\'isolate');
    expect(root.innermost.bytes.length, big.length);
  });

  test('una busta troncata o un .p7m illeggibile non passano per documenti senza firme', () {
    final cert = Certificate.fromDer(File('test/resources/titolare-test.der').readAsBytesSync());
    final key = RsaPrivateKey.fromPkcs8(File('test/resources/titolare-test.pk8').readAsBytesSync());
    final prep = CadesPreparation.prepare(File('test/resources/semplice.pdf').readAsBytesSync(), cert);
    final p7m = prep.finish(key.signSha256(prep.digestToSign));
    for (final (name, bytes) in [
      ('contratto.pdf.p7m', p7m.sublist(0, p7m.length - 700)),
      ('contratto', p7m.sublist(0, p7m.length ~/ 2)),
      ('contratto.p7m', Uint8List.fromList('non è una busta'.codeUnits)),
      ('vuoto.p7m', Uint8List(0)),
    ]) {
      final t = Unwrapper().openRoot(name, bytes);
      expect(t.kind, ContentKind.p7m, reason: name);
      expect(t.hasUnreadableSignatures, isTrue, reason: name);
    }
  });
}
