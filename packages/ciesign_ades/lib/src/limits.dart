import 'dart:io' show Platform, RawZLibFilter;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'trust.dart';

/// Il contenuto decompresso supera il limite ammesso.
class SizeLimitException implements Exception {
  const SizeLimitException();
  @override
  String toString() => 'Contenuto compresso troppo grande';
}

/// Limiti di memoria per i file costruiti per bloccare l'app.
class Limits {
  /// Byte totali estraibili da un documento: meno sul telefono, dove il
  /// sistema chiude le app che occupano troppa memoria.
  static int get extractedBytes =>
      Platform.isAndroid || Platform.isIOS ? 128 * 1024 * 1024 : 512 * 1024 * 1024;

  /// Uno stream decompresso di un PDF.
  static const pdfStreamBytes = 128 * 1024 * 1024;

  /// Sopra questa misura il lavoro va in un altro isolate.
  static const inlineBytes = 512 * 1024;
}

/// Decompressione Deflate che si ferma appena supera [max] byte: la misura
/// dichiarata nel file non conta, perché la scrive chi crea il file.
Uint8List boundedInflate(Uint8List data, {required int max, bool raw = false}) {
  final f = RawZLibFilter.inflateFilter(raw: raw);
  final out = BytesBuilder(copy: false);
  const step = 64 * 1024;
  void drain(bool end) {
    while (true) {
      final c = f.processed(flush: end, end: end);
      if (c == null) return;
      out.add(c);
      if (out.length > max) throw const SizeLimitException();
    }
  }

  for (var i = 0; i < data.length; i += step) {
    f.process(data, i, math.min(i + step, data.length));
    drain(false);
  }
  drain(true);
  return out.takeBytes();
}

/// Esegue [work] fuori dall'isolate dell'interfaccia quando i dati sono
/// grandi ([size] byte), così le app restano fluide; per i documenti piccoli
/// il costo di un isolate non conviene.
Future<T> runHeavy<T>(int size, T Function() work) async {
  if (size < Limits.inlineBytes) return work();
  // Gli isolate non condividono le variabili statiche.
  final roots = [...CieTrust.testRoots];
  return Isolate.run(() {
    CieTrust.testRoots
      ..clear()
      ..addAll(roots);
    return work();
  });
}
