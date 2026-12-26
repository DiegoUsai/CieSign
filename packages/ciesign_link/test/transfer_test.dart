import 'dart:io';
import 'dart:typed_data';

import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:ciesign_link/ciesign_link.dart';
import 'package:test/test.dart';

const _res = '../ciesign_ades/test/resources';

void main() {
  final cert = Certificate.fromDer(File('$_res/titolare-test.der').readAsBytesSync());

  SignRequest request(SignFormat f, Uint8List attrs, int size, {Duration life = const Duration(seconds: 60)}) => SignRequest(
    id: 'r1',
    documentName: 'contratto.pdf',
    documentSize: size,
    format: f,
    signedAttributes: attrs,
    expiresAt: DateTime.now().add(life),
    documentAvailable: true,
    readingTime: const Duration(minutes: 10),
  );

  Iterable<DocumentChunk> chunks(Uint8List d, [int size = 1000]) sync* {
    for (var o = 0; o < d.length; o += size) {
      final e = o + size < d.length ? o + size : d.length;
      yield DocumentChunk('r1', o, Uint8List.sublistView(d, o, e), e == d.length);
    }
  }

  test('PAdES: il telefono ricalcola l\'impronta del PDF ricevuto', () {
    final p = PadesPreparation.prepare(File('$_res/semplice.pdf').readAsBytesSync(), cert);
    final r = request(SignFormat.pades, p.signedAttributes, p.preparedPdf.length);
    final dl = DocumentDownload(r);
    Uint8List? got;
    for (final c in chunks(p.preparedPdf)) {
      expect(got, isNull);
      got = dl.add(LinkMessage.decode(c.encode()) as DocumentChunk);
    }
    expect(got, p.preparedPdf);
    expect(DocumentDownload.matches(r, got!), isTrue);
    // Il PC mostra un documento diverso da quello che fa firmare.
    final other = PadesPreparation.prepare(File('$_res/compresso.pdf').readAsBytesSync(), cert);
    expect(DocumentDownload.matches(r, other.preparedPdf), isFalse);
    final extra = Uint8List.fromList([...p.preparedPdf, 0x20]);
    expect(DocumentDownload.matches(r, extra), isFalse, reason: 'byte fuori dalla firma');
  });

  test('PAdES: seconda firma su un PDF già firmato', () {
    final key = RsaPrivateKey.fromPkcs8(File('$_res/titolare-test.pk8').readAsBytesSync());
    final a = PadesPreparation.prepare(File('$_res/semplice.pdf').readAsBytesSync(), cert);
    final b = PadesPreparation.prepare(a.finish(key.signSha256(a.digestToSign)), cert);
    expect(DocumentDownload.matches(request(SignFormat.pades, b.signedAttributes, 1), b.preparedPdf), isTrue);
  });

  test('CAdES: impronta del file intero', () {
    final doc = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final p = CadesPreparation.prepare(doc, cert);
    final r = request(SignFormat.cades, p.signedAttributes, doc.length);
    expect(DocumentDownload.matches(r, doc), isTrue);
    expect(DocumentDownload.matches(r, Uint8List.fromList([...doc]..[10] ^= 1)), isFalse);
  });

  test('blocchi fuori ordine o documento smisurato: rifiutati', () {
    final doc = Uint8List(5000);
    final r = request(SignFormat.cades, CadesPreparation.prepare(doc, cert).signedAttributes, doc.length);
    final all = chunks(doc).toList();
    final dl = DocumentDownload(r)..add(all[0]);
    expect(() => dl.add(all[2]), throwsA(isA<LinkException>()));
    final small = DocumentDownload(r, maxBytes: 1500)..add(all[0]);
    expect(() => small.add(all[1]), throwsA(isA<LinkException>()));
  });

  test('la scadenza non dipende dall\'orologio del PC', () {
    final r = request(SignFormat.cades, Uint8List(0), 1);
    // Il PC è indietro di un'ora: conta la durata, non l'ora scritta.
    final j = r.toJson()..['exp'] = DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String();
    final got = SignRequest.fromJson(j);
    expect(got.isExpired(), isFalse);
    expect(got.expiresAt.difference(DateTime.now()).inSeconds, inInclusiveRange(55, 60));
    // Una durata esagerata si riduce, una richiesta senza durata usa l'ora.
    expect(SignRequest.fromJson({...j, 'ttl': 1 << 40}).expiresAt.difference(DateTime.now()), lessThan(const Duration(minutes: 16)));
    expect(SignRequest.fromJson({...j}..remove('ttl')).isExpired(), isTrue);
    got.extendForReading();
    expect(got.expiresAt.difference(DateTime.now()).inMinutes, inInclusiveRange(9, 10));
  });

  test('connessioni senza stretta di mano: limitate, il PC resta raggiungibile', () async {
    final pc = await DeviceIdentity.create('PC');
    final server = await PcLinkServer.start(pc, lookup: (_) => null, port: 0);
    addTearDown(server.close);
    final socks = [for (var i = 0; i < 8; i++) await Socket.connect('127.0.0.1', server.port)];
    var closed = 0;
    for (final s in socks) {
      s.listen((_) {}, onDone: () => closed++, onError: (_) => closed++);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(closed, 8 - PcLinkServer.maxPendingPerHost);
    for (final s in socks) {
      s.destroy();
    }
  });

  test('identità: il seme passa dal file al portachiavi', () async {
    final old = await DeviceIdentity.create('Telefono');
    final store = MemoryKeyStore();
    final a = await loadIdentity(old.toJson(), store, seedKey: 's', fallbackName: 'x');
    expect(a.identity.publicKey, old.publicKey);
    expect((a.inSystemStore, a.isNew), (true, false));
    final pub = old.toJson()..remove('seed');
    expect((await loadIdentity(pub, store, seedKey: 's', fallbackName: 'x')).identity.publicKey, old.publicKey);
    // File copiato su un altro dispositivo: senza seme l'identità è nuova.
    final copied = await loadIdentity(pub, MemoryKeyStore(), seedKey: 's', fallbackName: 'x');
    expect(copied.isNew, isTrue);
    final broken = await loadIdentity(old.toJson(), MemoryKeyStore(broken: true), seedKey: 's', fallbackName: 'x');
    expect(broken.inSystemStore, isFalse);
    expect(broken.identity.publicKey, old.publicKey);
  });
}
