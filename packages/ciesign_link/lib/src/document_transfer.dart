import 'dart:typed_data';

import 'package:ciesign_ades/ciesign_ades.dart';

import 'channel.dart';
import 'messages.dart';

/// Documento chiesto dallo smartphone (UC10), ricomposto dai blocchi del PC.
///
/// Il telefono non si fida del nome né del contenuto dichiarati: ricalcola
/// l'impronta di ciò che ha ricevuto e la confronta con quella dentro gli
/// attributi firmati, cioè con ciò che la CIE firmerà davvero.
class DocumentDownload {
  DocumentDownload(this.request, {this.maxBytes = 100 * 1024 * 1024});

  final SignRequest request;
  final int maxBytes;
  final _data = BytesBuilder(copy: false);
  var _done = false;

  int get received => _data.length;

  /// Avanzamento da 0 a 1. Il PDF preparato è poco più grande del documento.
  double get progress => request.documentSize <= 0 ? 0 : (received / request.documentSize).clamp(0.0, 1.0);

  /// Aggiunge un blocco; restituisce il documento completo con l'ultimo.
  /// Lancia [LinkException] se i blocchi non sono in ordine o sono troppi.
  Uint8List? add(DocumentChunk chunk) {
    if (_done || chunk.id != request.id) return null;
    if (chunk.offset != received) throw const LinkException('Il documento è arrivato incompleto');
    if (received + chunk.data.length > maxBytes) throw const LinkException('Il documento è troppo grande per il telefono');
    _data.add(chunk.data);
    if (!chunk.last) return null;
    _done = true;
    return _data.takeBytes();
  }

  /// Vero se [document] è proprio quello che si sta per firmare.
  static bool matches(SignRequest request, Uint8List document) {
    final digest = switch (request.format) {
      SignFormat.cades => DigestAlgorithm.sha256.convert(document),
      SignFormat.pades => PadesPreparation.preparedDigest(document),
    };
    if (digest == null) return false;
    final expected = request.documentDigest;
    var diff = digest.length ^ expected.length;
    for (var i = 0; i < digest.length && i < expected.length; i++) {
      diff |= digest[i] ^ expected[i];
    }
    return diff == 0;
  }

  /// Come [matches], fuori dall'isolate dell'interfaccia per i documenti grandi.
  static Future<bool> matchesAsync(SignRequest request, Uint8List document) =>
      runHeavy(document.length, () => matches(request, document));
}
