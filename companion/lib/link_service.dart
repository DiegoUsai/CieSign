import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ciesign_link/ciesign_link.dart';
import 'package:ciesign_webrtc/ciesign_webrtc.dart';
import 'package:flutter/foundation.dart';

import 'key_store.dart';
import 'pc_finder.dart';

/// Problema di collegamento in parole semplici; il dettaglio va nel registro.
String linkErrorText(Object e) {
  if (e is LinkException) return e.message;
  debugPrint('Collegamento: $e');
  return switch (e) {
    SocketException() || TimeoutException() => 'Collegamento non riuscito: controlla la rete e riprova',
    _ => 'Il collegamento con il PC si è interrotto',
  };
}

/// PC abbinato, con gli indirizzi letti dal QR code per ricollegarsi.
class PairedPc {
  PairedPc(this.device, this.addresses);

  final PairedDevice device;
  final List<String> addresses;

  Map<String, Object?> toJson() => {...device.toJson(), 'addresses': addresses};

  factory PairedPc.fromJson(Map<String, Object?> j) =>
      PairedPc(PairedDevice.fromJson(j), ((j['addresses'] as List?) ?? const []).cast<String>());
}

enum LinkState { notPaired, disconnected, connecting, connected }

/// Abbinamento in corso: canale già cifrato e codice di sei cifre da
/// confrontare con quello mostrato sul PC.
class PairingAttempt {
  PairingAttempt._(this._link, this.channel, this.addresses);

  final PhoneLink _link;
  final SecureChannel channel;
  final List<String> addresses;
  final _pcAnswer = Completer<bool>();

  String get sas => channel.sas!;
  String get pcName => channel.peerName;

  /// L'utente conferma (o nega) sul telefono che il codice coincide. Il
  /// Future si completa con true quando anche il PC ha confermato e
  /// l'abbinamento è salvato.
  Future<bool> confirm(bool ok) => _link._confirmPairing(this, ok);

  void cancel() => channel.close();
}

/// Collegamento dello smartphone al PC: identità del telefono, PC abbinato,
/// certificato della CIE già letto e sessione cifrata attiva.
///
/// Il seme della chiave privata sta nell'Android Keystore o nel Portachiavi di
/// iOS; nel file dell'app restano il PC abbinato, i suoi indirizzi e il
/// certificato della CIE, che non sono segreti.
///
/// Se l'indirizzo del PC è cambiato, per esempio dopo un riavvio del router,
/// il telefono lo ritrova con mDNS e lo ricorda, senza un nuovo abbinamento.
///
/// Il collegamento usa la rete locale. Se la build ha un servizio di
/// signaling e l'utente lo attiva ("Non sono sulla stessa rete"), passa anche
/// da internet con **WebRTC**, così funziona con il telefono in 4G/5G o su
/// un'altra Wi-Fi. Quando il PC non risponde e l'opzione è spenta, l'app la
/// propone ([InternetSuggested]).
class PhoneLink extends ChangeNotifier {
  PhoneLink._(
    this._file,
    this._internet,
    this.identity,
    this.pc,
    this.certificate,
    this._rendezvous,
    this._finder,
    this.keyInSystemStore,
  );

  static const _seedKey = 'ciesign.telefono.seme';

  static Future<PhoneLink> open(
    Directory dir, {
    required String deviceName,
    SignalingConfig? signaling,
    PeerLinkFactory peers = createWebRtcPeer,
    KeyStore? keyStore,
    PcFinder finder = findPcWithMdns,
  }) async {
    final store = keyStore ?? (Platform.isAndroid || Platform.isIOS ? SystemKeyStore() : MemoryKeyStore(broken: true));
    final file = File('${dir.path}${Platform.pathSeparator}collegamento.json');
    Map<String, Object?> j = {};
    if (file.existsSync()) {
      try {
        j = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      } on Object {
        // File danneggiato: si riparte da un nuovo abbinamento.
        j = {};
      }
    }
    final idJson = j['identity'] as Map<String, Object?>?;
    final loaded = await loadIdentity(idJson, store, seedKey: _seedKey, fallbackName: deviceName);
    // Con un'identità nuova il PC non riconosce più questo telefono.
    final pcJson = loaded.isNew ? null : j['pc'] as Map<String, Object?>?;
    final cert = j['certificate'] as String?;
    final config = signaling ?? SignalingConfig.fromEnvironment();
    final link = PhoneLink._(
      file,
      j['internet'] == true,
      loaded.identity,
      pcJson == null ? null : PairedPc.fromJson(pcJson),
      cert == null ? null : base64.decode(cert),
      config == null ? null : Rendezvous(SignalingClient(config), peers),
      finder,
      loaded.inSystemStore,
    );
    link._save();
    return link;
  }

  final File _file;
  final PcFinder _finder;

  /// Vero se il seme della chiave è protetto dal sistema operativo.
  final bool keyInSystemStore;
  final DeviceIdentity identity;
  final Rendezvous? _rendezvous;
  PairedPc? pc;

  /// Vero se questa build sa collegarsi anche via internet.
  bool get remoteAvailable => _rendezvous != null;

  bool _internet;

  /// Scelta dell'utente "Non sono sulla stessa rete": spenta in partenza.
  bool get internetEnabled => _internet;

  /// Vero se il collegamento via internet è disponibile e attivo.
  bool get remoteEnabled => remoteAvailable && _internet;

  /// Ultimo tentativo fallito perché il PC non risponde sulla rete locale
  /// con il collegamento via internet spento: la schermata principale propone
  /// di attivarlo.
  bool suggestInternet = false;

  void setInternetEnabled(bool on) {
    _internet = on;
    suggestInternet = false;
    _save();
    notifyListeners();
  }

  /// Vero se la sessione attiva passa da internet e non dalla rete locale.
  bool viaInternet = false;

  /// Certificato dell'ultima CIE letta: lo si manda al PC senza chiedere di
  /// nuovo la carta, perché è un dato pubblico.
  Uint8List? certificate;

  SecureChannel? _session;
  bool _connecting = false;
  String? lastError;
  final _requests = StreamController<LinkMessage>.broadcast();

  LinkState get state {
    if (pc == null) return LinkState.notPaired;
    if (_session != null) return LinkState.connected;
    return _connecting ? LinkState.connecting : LinkState.disconnected;
  }

  /// Richieste del PC da mostrare all'utente: [CertificateRequest],
  /// [SignRequest] e [Cancel].
  Stream<LinkMessage> get requests => _requests.stream;

  final _chunks = StreamController<DocumentChunk>.broadcast();

  /// Blocchi del documento chiesto con [DocumentRequest] (UC10).
  Stream<DocumentChunk> get documentChunks => _chunks.stream;

  /// Primo abbinamento: si collega agli indirizzi del QR code e fa la
  /// stretta di mano; poi l'utente confronta il codice di sei cifre.
  Future<PairingAttempt> startPairing(PairingOffer offer) async {
    final remote = offer.remote && remoteEnabled ? _rendezvous : null;
    if (offer.addresses.isEmpty && remote == null && !(offer.remote && remoteAvailable)) {
      throw const LinkException('Il QR code non contiene indirizzi: il PC non è collegato a una rete locale');
    }
    final (ch, internet) = await _open(
      offer.addresses,
      () async => Room.forPairing(offer.token),
      remote,
      canSuggest: remoteAvailable,
    );
    final SecureChannel c;
    try {
      c = await Handshake.pairAsPhone(ch, offer, identity);
    } on Object {
      await ch.close();
      rethrow;
    }
    viaInternet = internet;
    final attempt = PairingAttempt._(this, c, offer.addresses);
    _listen(c, attempt);
    return attempt;
  }

  static const _discoveryTime = Duration(milliseconds: 2500);

  /// Collegamento sulla rete locale: prova insieme gli indirizzi conosciuti e
  /// quelli trovati con mDNS, e tiene il primo che risponde.
  Future<FrameChannel> _openLan(List<String> known, Future<List<String>>? found) {
    final attempts = [
      if (known.isNotEmpty) PhoneLinkClient.connect(known),
      if (found != null)
        found.then((a) => PhoneLinkClient.connect([for (final x in a) if (!known.contains(x)) x])),
    ];
    final first = Completer<FrameChannel>();
    var left = attempts.length;
    if (left == 0) first.completeError(const LinkException('Il PC non risponde sulla rete locale'));
    for (final a in attempts) {
      a.then(
        (ch) => first.isCompleted ? ch.close() : first.complete(ch),
        onError: (Object e) {
          if (--left == 0 && !first.isCompleted) first.completeError(e);
        },
      );
    }
    return first.future;
  }

  /// Rete locale prima, internet poi. Restituisce il canale e se passa da
  /// internet. Con [pcId] cerca il PC anche con mDNS.
  Future<(FrameChannel, bool)> _open(
    List<String> addresses,
    Future<Room> Function() room,
    Rendezvous? remote, {
    required bool canSuggest,
    String? pcId,
  }) async {
    Object? lanError;
    final found = pcId == null ? null : _finder(pcId, _discoveryTime);
    var same = true;
    try {
      same = addresses.isNotEmpty && await onSameNetwork(addresses);
    } on Object {
      same = true; // nel dubbio si prova la rete locale
    }
    // Su reti diverse, con internet attivo, non si aspettano i tempi della
    // rete locale; con internet spento la si prova comunque, perché alcune
    // reti instradano più sottoreti.
    final known = same || remote == null ? addresses : const <String>[];
    if (known.isNotEmpty || found != null) {
      try {
        return (await _openLan(known, found), false);
      } on Object catch (e) {
        lanError = e;
      }
    }
    if (remote == null) {
      if (canSuggest) {
        throw InternetSuggested(
          same ? 'Il PC non risponde sulla rete locale' : 'Il telefono e il PC non sembrano sulla stessa rete',
          sameNetwork: same,
        );
      }
      throw lanError ?? const LinkException('PC non raggiungibile');
    }
    try {
      return (await remote.dial(await room()), true);
    } on Object catch (e) {
      final m = e is LinkException ? e.message : 'servizio di collegamento non raggiungibile';
      if (e is! LinkException) debugPrint('Collegamento via internet: $e');
      throw LinkException(lanError == null ? m : 'PC non raggiungibile sulla rete locale né via internet: $m');
    }
  }

  Future<bool> _confirmPairing(PairingAttempt a, bool ok) async {
    await a.channel.send(PairConfirm(ok));
    if (!ok) {
      await a.channel.close();
      return false;
    }
    final pcOk = await a._pcAnswer.future.timeout(
      const Duration(minutes: 2),
      onTimeout: () => throw const LinkException('Il PC non ha confermato in tempo'),
    );
    if (!pcOk) {
      await a.channel.close();
      return false;
    }
    pc = PairedPc(
      PairedDevice(
        id: a.channel.peerId,
        name: a.channel.peerName,
        publicKey: a.channel.peerPublicKey,
        pairedAt: DateTime.now(),
      ),
      a.addresses,
    );
    _save();
    // La sessione dell'abbinamento diventa quella attiva, come sul PC.
    await _session?.close();
    _session = a.channel;
    lastError = null;
    notifyListeners();
    return true;
  }

  /// Si ricollega al PC abbinato, se non c'è già una sessione attiva.
  Future<void> connect() async {
    final p = pc;
    if (p == null || _session != null || _connecting) return;
    _connecting = true;
    notifyListeners();
    try {
      final (ch, internet) = await _open(
        p.addresses,
        () => Room.forPairedDevices(identity.keyPair, p.device.publicKey),
        remoteEnabled ? _rendezvous : null,
        canSuggest: remoteAvailable,
        pcId: p.device.id,
      );
      try {
        final c = await Handshake.helloAsPhone(ch, p.device, identity);
        // Solo dopo la stretta di mano si sa che è davvero il PC abbinato.
        if (ch is TcpFrameChannel) _rememberAddress(ch.remote);
        _session = c;
        viaInternet = internet;
        suggestInternet = false;
        _listen(c, null);
        lastError = null;
      } on Object {
        await ch.close();
        rethrow;
      }
    } on InternetSuggested catch (e) {
      lastError = e.message;
      suggestInternet = true;
    } on Object catch (e) {
      lastError = linkErrorText(e);
    } finally {
      _connecting = false;
      notifyListeners();
    }
  }

  /// Mette per primo l'indirizzo che ha funzionato.
  void _rememberAddress(String address) {
    final p = pc;
    if (p == null || p.addresses.firstOrNull == address) return;
    pc = PairedPc(p.device, [address, ...p.addresses.where((a) => a != address)].take(6).toList());
    _save();
  }

  void _listen(SecureChannel c, PairingAttempt? attempt) {
    c.messages.listen(
      (m) {
        switch (m) {
          case PairConfirm(:final ok):
            if (attempt != null && !attempt._pcAnswer.isCompleted) attempt._pcAnswer.complete(ok);
          case Ping():
            c.send(const Pong());
          case Pong():
            break;
          case CertificateRequest() || SignRequest() || Cancel():
            if (c == _session) _requests.add(m);
          case DocumentChunk():
            if (c == _session) _chunks.add(m);
          default:
            break;
        }
      },
      onError: (Object e) {
        lastError = linkErrorText(e);
        _drop(c, attempt);
      },
      onDone: () => _drop(c, attempt),
    );
  }

  void _drop(SecureChannel c, PairingAttempt? attempt) {
    if (attempt != null && !attempt._pcAnswer.isCompleted) {
      attempt._pcAnswer.completeError(const LinkException('Il PC ha chiuso il collegamento'));
    }
    if (_session == c) {
      _session = null;
      notifyListeners();
    }
  }

  /// Invia una risposta al PC sulla sessione attiva.
  Future<void> send(LinkMessage m) async {
    final s = _session;
    if (s == null) throw const LinkException('Il PC non è collegato');
    await s.send(m);
  }

  void rememberCertificate(Uint8List cert) {
    certificate = cert;
    _save();
    notifyListeners();
  }

  Future<void> unpair() async {
    await _session?.close();
    _session = null;
    pc = null;
    _save();
    notifyListeners();
  }

  void _save() {
    final id = identity.toJson();
    // Il seme va nel file solo se l'archivio del sistema non funziona.
    if (keyInSystemStore) id.remove('seed');
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      jsonEncode({
        'identity': id,
        if (_internet) 'internet': true,
        if (pc != null) 'pc': pc!.toJson(),
        if (certificate != null) 'certificate': base64.encode(certificate!),
      }),
    );
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    // La sessione può chiudersi dopo dispose(), quando nessuno ascolta più.
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session?.close();
    _rendezvous?.signaling.close();
    _requests.close();
    _chunks.close();
    super.dispose();
  }
}
