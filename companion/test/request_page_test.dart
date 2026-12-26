import 'dart:io';
import 'dart:math';

import 'package:cie_sign_companion/cie_bridge.dart';
import 'package:cie_sign_companion/link_service.dart';
import 'package:cie_sign_companion/request_page.dart';
import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:ciesign_link/ciesign_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// UC10: il telefono chiede il documento al PC, lo confronta con quello da
/// firmare e blocca la firma se non coincide.
void main() {
  final cert = Certificate.fromDer(File('../packages/ciesign_ades/test/resources/titolare-test.der').readAsBytesSync());
  final document = Uint8List.fromList(List.generate(120 * 1024, (i) => 65 + i % 26));

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ciesign/cie'),
      (call) async => call.method == 'nfcStatus' ? {'available': true, 'enabled': true} : null,
    );
  });

  Future<void> run(WidgetTester tester, Uint8List served, Future<void> Function(List<LinkMessage> received) check) async {
    late Directory dir;
    late PcLinkServer server;
    late PhoneLink phone;
    late SecureChannel pc;
    final received = <LinkMessage>[];
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('richiesta');
      final id = await DeviceIdentity.create('PC-PROVA');
      server = await PcLinkServer.start(id, lookup: (_) => null, port: 0);
      final r = Random.secure();
      final offer = server.pendingOffer = PairingOffer(
        pcId: id.id,
        pcName: id.name,
        pcPublicKey: id.publicKey,
        token: Uint8List.fromList(List.generate(16, (_) => r.nextInt(256))),
        addresses: ['127.0.0.1:${server.port}'],
      );
      phone = await PhoneLink.open(dir, deviceName: 'Telefono di prova');
      final session = server.sessions.first;
      final attempt = await phone.startPairing(offer);
      pc = await session;
      pc.messages.listen((m) async {
        received.add(m);
        if (m is! DocumentRequest) return;
        for (var off = 0; off < served.length; off += DocumentChunk.chunkSize) {
          final end = min(off + DocumentChunk.chunkSize, served.length);
          await pc.send(DocumentChunk(m.id, off, Uint8List.sublistView(served, off, end), end == served.length));
        }
      });
      await pc.send(const PairConfirm(true));
      await attempt.confirm(true);
    });
    final prep = CadesPreparation.prepare(document, cert);
    final request = SignRequest(
      id: 'r1',
      documentName: 'lettera.txt',
      documentSize: document.length,
      format: SignFormat.cades,
      signedAttributes: prep.signedAttributes,
      expiresAt: DateTime.now().add(const Duration(seconds: 60)),
      documentAvailable: true,
      readingTime: const Duration(minutes: 10),
    );
    await tester.pumpWidget(MaterialApp(home: RequestPage(link: phone, bridge: CieBridge(), request: request)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('vedi-documento')));
    for (var i = 0; i < 40 && !tester.any(find.text('Torna alla firma')) && !tester.any(find.textContaining('non corrisponde')); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 1));
    await check(received);
    expect(request.expiresAt.difference(DateTime.now()).inMinutes, greaterThan(5), reason: 'più tempo per leggere');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      phone.dispose();
      await pc.close();
      await server.close();
      await dir.delete(recursive: true);
    });
  }

  testWidgets('mostra il documento e ne conferma l\'identità', (tester) async {
    await run(tester, document, (received) async {
      expect(find.textContaining('ABCDEFGHIJ'), findsOneWidget);
      await tester.tap(find.text('Torna alla firma'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('è proprio quello che firmerai'), findsOneWidget);
      expect(received.whereType<SignError>(), isEmpty);
    });
  });

  testWidgets('documento diverso da quello da firmare: firma bloccata', (tester) async {
    final other = Uint8List.fromList(document)..[5000] = 33;
    await run(tester, other, (received) async {
      expect(find.textContaining('La firma è bloccata'), findsOneWidget);
      expect(find.text('Firma con la CIE'), findsNothing);
      expect(received.whereType<SignError>().single.code, 'DOCUMENT_MISMATCH');
    });
  });
}
