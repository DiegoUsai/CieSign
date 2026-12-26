import 'package:ciesign_link/ciesign_link.dart' show KeyStore;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Archivio dei segreti del telefono: Android Keystore e Portachiavi di iOS.
///
/// Su iOS la voce resta su questo dispositivo, quindi non passa a un altro
/// iPhone con un backup, ed è leggibile dopo il primo sblocco.
class SystemKeyStore implements KeyStore {
  final _s = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<String?> read(String key) => _s.read(key: key);

  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
}
