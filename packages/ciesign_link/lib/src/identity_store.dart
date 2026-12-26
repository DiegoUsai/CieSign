import 'keys.dart';

/// Archivio dei segreti del sistema operativo, separato dalle app per poterlo
/// sostituire nei test.
abstract class KeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Archivio in memoria, per i test.
class MemoryKeyStore implements KeyStore {
  MemoryKeyStore({this.broken = false});

  final bool broken;
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async {
    if (broken) throw StateError('portachiavi non disponibile');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (broken) throw StateError('portachiavi non disponibile');
    values[key] = value;
  }
}

/// Identità recuperata o creata da [loadIdentity].
typedef LoadedIdentity = ({
  DeviceIdentity identity,

  /// Vero se il seme è custodito dal sistema operativo; falso se resta nel
  /// file dell'app perché il portachiavi non funziona.
  bool inSystemStore,

  /// Vero se l'identità è nuova: gli abbinamenti salvati non valgono più.
  bool isNew,
});

/// Recupera o crea l'identità del dispositivo. [json] è la parte pubblica
/// salvata dall'app; il seme della chiave privata sta in [store] sotto
/// [seedKey]. Se il seme è ancora nel file, come nelle versioni precedenti,
/// passa nel portachiavi.
Future<LoadedIdentity> loadIdentity(
  Map<String, Object?>? json,
  KeyStore store, {
  required String seedKey,
  required String fallbackName,
}) async {
  String? stored;
  var works = true;
  try {
    stored = await store.read(seedKey);
  } on Object {
    works = false;
  }
  final legacySeed = json?['seed'] as String?;
  final known = json != null && (stored != null || legacySeed != null);
  final identity = known
      ? await DeviceIdentity.fromJson({...json, 'seed': stored ?? legacySeed})
      : await DeviceIdentity.create(json?['name'] as String? ?? fallbackName);
  final seed = identity.toJson()['seed']! as String;
  if (works && stored != seed) {
    try {
      await store.write(seedKey, seed);
      works = await store.read(seedKey) == seed;
    } on Object {
      works = false;
    }
  }
  return (identity: identity, inSystemStore: works, isNew: !known);
}
