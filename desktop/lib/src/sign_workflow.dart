import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:ciesign_ades/ciesign_ades.dart';
import 'package:ciesign_link/ciesign_link.dart';

import 'link_service.dart';
import 'signers.dart';


/// Documento aperto nell'app.
class OpenedDocument {
  OpenedDocument(this.path, this.bytes);

  final String path;
  final Uint8List bytes;

  String get name => path.split(RegExp(r'[\\/]')).last;

  /// Tipo secondo il contenuto, con lo stesso criterio della verifica.
  late final ContentKind kind = Unwrapper.detectKind(name, bytes);
}

class SignResult {
  SignResult(this.bytes, this.suggestedName, this.holder);
  final Uint8List bytes;
  final String suggestedName;
  final String holder;
}

/// Flusso completo di una firma: certificato, preparazione, richiesta allo
/// smartphone, inserimento della firma. Indipendente dall'interfaccia.
class SignWorkflow {
  SignWorkflow(this.signer, {this.link, this.requestLifetime = const Duration(seconds: 60), this.readingTime = const Duration(minutes: 10)});

  final CardSigner signer;
  final LinkService? link;
  final Duration requestLifetime;

  /// Tempo per leggere il documento sullo smartphone, da quando lo chiede.
  final Duration readingTime;

  static String signedName(String name, SignFormat f) {
    if (f == SignFormat.cades) return '$name.p7m';
    final dot = name.lastIndexOf('.');
    return dot > 0 ? '${name.substring(0, dot)}-signed${name.substring(dot)}' : '$name-signed.pdf';
  }

  /// Nome proposto per il file firmato: mai quello dell'originale, che
  /// altrimenti una conferma distratta sovrascriverebbe.
  static String suggestedName(OpenedDocument doc, SignFormat f) {
    if (!isCosign(doc, f)) return signedName(doc.name, f);
    final m = RegExp(r'^(.*?)((?:\.[A-Za-z0-9]{1,5})?(?:\.p7m)+)$', caseSensitive: false).firstMatch(doc.name);
    return m == null ? '${doc.name}-firmato' : '${m[1]}-firmato${m[2]}';
  }

  /// Un .p7m con il documento dentro si firma in parallelo, non con una nuova busta.
  static bool isCosign(OpenedDocument doc, SignFormat format) {
    if (format != SignFormat.cades || doc.kind != ContentKind.p7m) return false;
    try {
      return !CmsSignedData.parse(doc.bytes).isDetached;
    } on Object {
      return false;
    }
  }

  Future<SignResult> run(
    OpenedDocument doc,
    SignFormat format, {
    VisibleSignature? visible,
    void Function(String status)? onStatus,
  }) async {
    onStatus?.call('Lettura del certificato della CIE…');
    final cert = await signer.certificate();
    if (DateTime.now().isAfter(cert.notAfter)) throw SignFailure('Il certificato della CIE è scaduto.');

    onStatus?.call('Preparazione del documento…');
    final Uint8List attrs;
    final Uint8List Function(Uint8List) finish;
    final Uint8List servedDocument;
    if (format == SignFormat.pades) {
      final p = await PadesPreparation.prepareAsync(doc.bytes, cert, visible: visible);
      attrs = p.signedAttributes;
      finish = p.finish;
      servedDocument = p.preparedPdf;
    } else if (isCosign(doc, format)) {
      // Firma parallela: la busta resta una, con un firmatario in più.
      final p = await CadesPreparation.prepareAsync(doc.bytes, cert, cosign: true);
      attrs = p.signedAttributes;
      finish = p.finish;
      servedDocument = p.content;
    } else {
      final p = await CadesPreparation.prepareAsync(doc.bytes, cert);
      attrs = p.signedAttributes;
      finish = p.finish;
      servedDocument = doc.bytes;
    }

    final request = SignRequest(
      id: _newId(),
      documentName: doc.name,
      documentSize: servedDocument.length,
      format: format,
      signedAttributes: attrs,
      expiresAt: DateTime.now().add(requestLifetime),
      visiblePage: visible == null ? null : visible.pageIndex + 1,
      documentAvailable: link != null,
      readingTime: link == null ? null : readingTime,
    );

    // Se lo smartphone chiede di vedere il documento (UC10), lo riceve a blocchi.
    StreamSubscription<(SecureChannel, LinkMessage)>? docServer;
    if (link != null) {
      docServer = link!.incoming.listen((e) async {
        final (c, m) = e;
        if (m is! DocumentRequest || m.id != request.id || request.isExpired()) return;
        request.extendForReading();
        onStatus?.call('Il documento è aperto sullo smartphone…');
        final data = servedDocument;
        for (var off = 0; off < data.length; off += DocumentChunk.chunkSize) {
          final end = min(off + DocumentChunk.chunkSize, data.length);
          try {
            await c.send(DocumentChunk(m.id, off, Uint8List.sublistView(data, off, end), end == data.length));
          } on Object {
            return; // lo smartphone si è scollegato
          }
        }
      });
    }

    try {
      onStatus?.call(
        signer.isTest
            ? 'Firma con la chiave di prova…'
            : 'Appoggia la CIE al telefono e inserisci il PIN su ${signer.label.replaceFirst('Smartphone ', '')}…',
      );
      final signature = await signer.sign(request);
      onStatus?.call('Inserimento della firma…');
      final out = finish(signature);
      return SignResult(out, suggestedName(doc, format), cert.holderName);
    } on SignatureMismatchException {
      throw SignFailure('La firma ricevuta non corrisponde: è stata usata una CIE diversa da quella registrata?');
    } finally {
      await docServer?.cancel();
    }
  }

  static String _newId() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
