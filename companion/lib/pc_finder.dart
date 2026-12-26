import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:ciesign_link/ciesign_link.dart';
import 'package:flutter/foundation.dart';

/// Cerca sulla rete locale gli indirizzi ("ip:porta") del PC [pcId].
typedef PcFinder = Future<List<String>> Function(String pcId, Duration timeout);

/// Ricerca con mDNS del servizio che il PC annuncia (_ciesign._tcp).
///
/// L'annuncio non è autenticato e chiunque in rete può imitarlo: dice solo
/// dove provare. Che sia davvero il PC abbinato lo stabilisce la stretta di
/// mano cifrata, con la chiave salvata all'abbinamento.
Future<List<String>> findPcWithMdns(String pcId, Duration timeout) async {
  if (!Platform.isAndroid && !Platform.isIOS) return const [];
  final found = Completer<List<String>>();
  StreamSubscription<Object?>? sub;
  BonsoirDiscovery? discovery;
  try {
    final d = discovery = BonsoirDiscovery(type: PcLinkServer.mdnsService);
    await d.initialize();
    sub = d.eventStream?.listen((e) {
      if (e is BonsoirDiscoveryServiceFoundEvent) {
        e.service.resolve(d.serviceResolver);
      } else if (e is BonsoirDiscoveryServiceResolvedEvent) {
        final s = e.service;
        if (s.attributes['id'] != pcId || found.isCompleted) return;
        final addresses = [
          for (final h in s.hostAddresses)
            if (InternetAddress.tryParse(h)?.type == InternetAddressType.IPv4) '$h:${s.port}',
        ];
        if (addresses.isNotEmpty) found.complete(addresses.take(4).toList());
      }
    });
    await d.start();
    return await found.future.timeout(timeout, onTimeout: () => const []);
  } on Object catch (e) {
    // Senza mDNS restano gli indirizzi del QR code.
    debugPrint('Ricerca mDNS non disponibile: $e');
    return const [];
  } finally {
    await sub?.cancel();
    try {
      await discovery?.stop();
    } on Object {
      // Già fermata.
    }
  }
}
