import 'dart:io';
import 'dart:typed_data';

import 'package:cie_sign_desktop/main.dart';
import 'package:cie_sign_desktop/src/workspace.dart';
import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show Size, ValueKey;
import 'package:flutter_test/flutter_test.dart';

const _res = '../packages/ciesign_ades/test/resources';

/// L'esito mostrato nell'app per i documenti che in passato risultavano validi
/// o senza firme pur non essendolo.
void main() {
  late Directory dir;

  Future<Workspace> open(WidgetTester tester, String name, Uint8List bytes) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('esiti')))!;
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => dir.path,
    );
    final ws = (await tester.runAsync(() => Workspace.open(dir: dir, network: false)))!;
    await tester.pumpWidget(CieSignApp(startLink: false, workspace: ws));
    await tester.runAsync(() => ws.addPaths([f.path]));
    await tester.pump();
    return ws;
  }

  testWidgets('PDF modificato dopo la firma: avviso e versione firmata', (tester) async {
    final bytes = File('$_res/firme/modificato-dopo-la-firma.pdf').readAsBytesSync();
    final ws = await open(tester, 'contratto.pdf', bytes);
    expect(find.textContaining(', valida'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('versione-firmata')));
    await tester.pump();
    expect(ws.viewing!.bytes.length, lessThan(bytes.length));
    expect(ws.viewing!.path, contains('versione firmata'));
  });

  testWidgets('firma illeggibile: mai "non contiene firme"', (tester) async {
    final cert = Certificate.fromDer(File('$_res/titolare-test.der').readAsBytesSync());
    final key = RsaPrivateKey.fromPkcs8(File('$_res/titolare-test.pk8').readAsBytesSync());
    final prep = CadesPreparation.prepare(File('$_res/semplice.pdf').readAsBytesSync(), cert);
    final p7m = prep.finish(key.signSha256(prep.digestToSign));
    await open(tester, 'contratto.pdf.p7m', p7m.sublist(0, p7m.length - 700));
    expect(find.textContaining('non contiene firme'), findsNothing);
    expect(find.textContaining('Non è stato possibile leggere le firme'), findsWidgets);
  });

  testWidgets('una firma non salvata resta disponibile', (tester) async {
    final ws = await open(tester, 'contratto.pdf', File('$_res/semplice.pdf').readAsBytesSync());
    ws.unsaved[ws.selected!.source.id] = UnsavedSignature(
      bytes: Uint8List(1),
      name: 'contratto-signed.pdf',
      holder: 'PROVA',
      format: 'PAdES',
    );
    ws.viewing = ws.viewing;
    ws.reference = null;
    await tester.pump();
    expect(find.byKey(const ValueKey('salva-firmato')), findsOneWidget);
  });

  testWidgets('interfaccia in italiano, comandi con etichetta', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, 'contratto.pdf', File('$_res/firme/modificato-dopo-la-firma.pdf').readAsBytesSync());
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });
}
