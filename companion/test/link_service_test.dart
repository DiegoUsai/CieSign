import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cie_sign_companion/link_service.dart';
import 'package:ciesign_link/ciesign_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Giro completo sul loopback contro un PC simulato con lo stesso server
/// dell'app desktop: abbinamento, richiesta del certificato, riconnessione.
Uint8List randomBytes(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

void main() {
  late Directory dir;
  late DeviceIdentity pcId;
  late PcLinkServer server;
  final paired = <String, PairedDevice>{};

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ciesign_link_test');
    pcId = await DeviceIdentity.create('PC-PROVA');
    paired.clear();
    server = await PcLinkServer.start(pcId, lookup: (id) => paired[id], port: 0);
  });

  tearDown(() async {
    await server.close();
    await dir.delete(recursive: true);
  });

  PairingOffer offer() => server.pendingOffer = PairingOffer(
    pcId: pcId.id,
    pcName: pcId.name,
    pcPublicKey: pcId.publicKey,
    token: randomBytes(16),
    addresses: ['127.0.0.1:${server.port}'],
  );

  test('abbina, risponde al PC e si ricollega dopo un riavvio', () async {
    final o = offer();
    // Il QR code passa per il testo, come quando lo inquadra la fotocamera.
    final parsed = PairingOffer.parse(o.toUri().toString());

    final phone = await PhoneLink.open(dir, deviceName: 'Telefono di prova');
    expect(phone.state, LinkState.notPaired);

    final pcSession = server.sessions.first;
    final attempt = await phone.startPairing(parsed);
    final pc = await pcSession;
    expect(pc.sas, attempt.sas);
    expect(pc.peerName, 'Telefono di prova');

    // Il PC conferma e aspetta la conferma del telefono.
    final pcMessages = StreamIterator(pc.messages);
    await pc.send(const PairConfirm(true));
    expect(await attempt.confirm(true), isTrue);
    expect(await pcMessages.moveNext(), isTrue);
    expect((pcMessages.current as PairConfirm).ok, isTrue);
    paired[pc.peerId] = PairedDevice(id: pc.peerId, name: pc.peerName, publicKey: pc.peerPublicKey, pairedAt: DateTime.now());

    expect(phone.state, LinkState.connected);
    expect(phone.pc!.device.name, 'PC-PROVA');

    // Il PC chiede il certificato: la richiesta arriva all'interfaccia.
    final req = phone.requests.first;
    await pc.send(const CertificateRequest());
    expect(await req, isA<CertificateRequest>());
    await phone.send(CertificateResponse(Uint8List.fromList([1, 2, 3])));
    expect(await pcMessages.moveNext(), isTrue);
    expect((pcMessages.current as CertificateResponse).certificate, [1, 2, 3]);

    // Riavvio dell'app: l'abbinamento resta e il telefono si ricollega con hello.
    phone.dispose();
    await pc.close();
    final again = await PhoneLink.open(dir, deviceName: 'Telefono di prova');
    expect(again.state, LinkState.disconnected);
    expect(again.identity.id, phone.identity.id);
    final next = server.sessions.first;
    await again.connect();
    expect(again.state, LinkState.connected);
    final pc2 = await next;
    expect(pc2.sas, isNull);
    expect(pc2.peerId, phone.identity.id);
    again.dispose();
    await pc2.close();
  });

  test('se il PC nega il codice l\'abbinamento non si salva', () async {
    final phone = await PhoneLink.open(dir, deviceName: 'Telefono');
    final pcSession = server.sessions.first;
    final attempt = await phone.startPairing(offer());
    final pc = await pcSession;
    await pc.send(const PairConfirm(false));
    expect(await attempt.confirm(true), isFalse);
    expect(phone.state, LinkState.notPaired);
    phone.dispose();
  });

  test('un QR code senza indirizzi dà un errore chiaro', () async {
    final phone = await PhoneLink.open(dir, deviceName: 'Telefono');
    final o = PairingOffer(pcId: 'x', pcName: 'PC', pcPublicKey: pcId.publicKey, token: randomBytes(16), addresses: const []);
    await expectLater(phone.startPairing(o), throwsA(isA<LinkException>()));
    phone.dispose();
  });

  test('PC non raggiungibile: propone il collegamento via internet e ricorda la scelta', () async {
    final signaling = SignalingConfig(endpoint: Uri.parse('http://127.0.0.1:9'));
    final o = PairingOffer(
      pcId: 'x',
      pcName: 'PC',
      pcPublicKey: pcId.publicKey,
      token: randomBytes(16),
      addresses: const ['127.0.0.1:1'],
      remote: true,
    );
    Future<PeerLink> noPeers(List<IceServer> _) async => throw const LinkException('WebRTC non disponibile nei test');
    final phone = await PhoneLink.open(dir, deviceName: 'Telefono', signaling: signaling, peers: noPeers);
    expect(phone.remoteAvailable, isTrue);
    expect(phone.internetEnabled, isFalse, reason: 'spento in partenza');
    await expectLater(phone.startPairing(o), throwsA(isA<InternetSuggested>()));

    phone.setInternetEnabled(true);
    // Con internet attivo e reti diverse si va subito su internet (qui senza WebRTC).
    await expectLater(
      phone.startPairing(o),
      throwsA(isA<LinkException>().having((e) => e.message, 'message', contains('WebRTC non disponibile'))),
    );
    phone.dispose();
    final again = await PhoneLink.open(dir, deviceName: 'Telefono', signaling: signaling, peers: noPeers);
    expect(again.internetEnabled, isTrue);
    again.dispose();

    // Senza servizio nella build non si propone nulla.
    final plain = await PhoneLink.open(dir, deviceName: 'Telefono');
    await expectLater(plain.startPairing(o), throwsA(isNot(isA<InternetSuggested>())));
    plain.dispose();
  });

  /// Abbina [phone] al PC simulato e chiude la sessione.
  Future<void> pairWith(PhoneLink phone) async {
    final o = offer();
    final pcSession = server.sessions.first;
    final attempt = await phone.startPairing(PairingOffer.parse(o.toUri().toString()));
    final pc = await pcSession;
    await pc.send(const PairConfirm(true));
    expect(await attempt.confirm(true), isTrue);
    paired[pc.peerId] = PairedDevice(id: pc.peerId, name: pc.peerName, publicKey: pc.peerPublicKey, pairedAt: DateTime.now());
    phone.dispose();
    await pc.close();
  }

  test('il seme della chiave sta nell\'archivio del telefono e non nel file', () async {
    final store = MemoryKeyStore();
    final phone = await PhoneLink.open(dir, deviceName: 'Telefono di prova', keyStore: store);
    expect(phone.keyInSystemStore, isTrue);
    expect(store.values, hasLength(1));
    final saved = File('${dir.path}/collegamento.json');
    expect(saved.readAsStringSync(), isNot(contains('seed')));
    await pairWith(phone);

    // File ripristinato da un backup su un altro telefono: senza la chiave non
    // vale più nulla e l'abbinamento va rifatto.
    final other = await PhoneLink.open(dir, deviceName: 'Altro telefono', keyStore: MemoryKeyStore());
    expect(other.state, LinkState.notPaired);
    expect(other.identity.id, isNot(phone.identity.id));
    other.dispose();
  });

  test('un file di collegamento danneggiato non blocca l\'app', () async {
    File('${dir.path}/collegamento.json').writeAsStringSync('{"identity": [');
    final phone = await PhoneLink.open(dir, deviceName: 'Telefono di prova');
    expect(phone.state, LinkState.notPaired);
    phone.dispose();
  });

  test('PC con un indirizzo nuovo: il telefono lo ritrova e lo ricorda', () async {
    await pairWith(await PhoneLink.open(dir, deviceName: 'Telefono di prova'));
    // Il PC riparte su un altro indirizzo.
    await server.close();
    server = await PcLinkServer.start(pcId, lookup: (id) => paired[id], port: 0);
    final now = '127.0.0.1:${server.port}';

    // Un altro dispositivo imita l'annuncio: la stretta di mano non riesce.
    final fake = await PcLinkServer.start(await DeviceIdentity.create('IMPOSTORE'), lookup: (id) => paired[id], port: 0);
    final fooled = await PhoneLink.open(
      dir,
      deviceName: 'Telefono di prova',
      finder: (_, _) async => ['127.0.0.1:${fake.port}'],
    );
    await fooled.connect();
    expect(fooled.state, LinkState.disconnected);
    expect(fooled.pc!.addresses, isNot(contains('127.0.0.1:${fake.port}')), reason: 'indirizzo non autenticato');
    fooled.dispose();
    await fake.close();

    String? asked;
    final phone = await PhoneLink.open(
      dir,
      deviceName: 'Telefono di prova',
      finder: (id, _) async {
        asked = id;
        return [now];
      },
    );
    await phone.connect();
    expect(asked, pcId.id);
    expect(phone.state, LinkState.connected);
    expect(phone.pc!.addresses.first, now);
    expect(File('${dir.path}/collegamento.json').readAsStringSync(), contains(now));
    phone.dispose();
  });
}
