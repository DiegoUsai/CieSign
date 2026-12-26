import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// Versione e licenze, uguali nelle due app.
abstract final class FirmamiInfo {
  /// Versione delle app: un test controlla che coincida con i pubspec.
  static const version = '0.2.0';

  /// Lingua dell'interfaccia. Le finestre di sistema di Flutter (calendario,
  /// menu del testo, licenze) sarebbero altrimenti in inglese.
  static const locale = Locale('it');

  static const _notices = 'packages/firmami_brand/assets/THIRD_PARTY_NOTICES.md';

  static var _registered = false;

  /// Aggiunge alle licenze dei pacchetti Dart, raccolte da Flutter, quelle dei
  /// componenti che Flutter non conosce (SDK CieID, PDFium, WebRTC...).
  static void registerLicenses() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      final text = await rootBundle.loadString(_notices);
      for (final section in text.split(RegExp(r'^## ', multiLine: true)).skip(1)) {
        final nl = section.indexOf('\n');
        yield LicenseEntryWithLineBreaks([section.substring(0, nl).trim()], section.substring(nl).replaceAll('```', '').trim());
      }
    });
  }

  /// Pagina "Informazioni e licenze".
  static void showAbout(BuildContext context, {String? build}) {
    registerLicenses();
    showLicensePage(
      context: context,
      applicationName: FirmamiColors.appName,
      applicationVersion: 'Versione $version${build == null ? '' : ' ($build)'}',
      applicationLegalese:
          'Software libero con licenza MIT, senza garanzie. Firma elettronica avanzata (FEA) con la CIE.\n'
          'Firmami è un progetto indipendente: non è un\'app del Ministero dell\'Interno né del Poligrafico dello Stato.',
    );
  }
}
