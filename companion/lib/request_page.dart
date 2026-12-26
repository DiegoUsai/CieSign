import 'dart:async';

import 'package:ciesign_ades/ciesign_ades.dart' show ContainedFile, Unwrapper;
import 'package:ciesign_link/ciesign_link.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'cie_bridge.dart';
import 'link_service.dart';
import 'pin_unlock.dart';
import 'requested_document_page.dart';

/// Richiesta arrivata dal PC: firma di un documento (UC3) oppure lettura del
/// certificato, quando il telefono non lo conosce ancora.
///
/// L'utente vede il nome del documento e l'impronta dichiarata, può chiedere
/// il documento al PC per leggerlo qui (UC10), inserisce il
/// PIN e avvicina la CIE; il telefono fa firmare alla carta l'impronta degli
/// attributi firmati ricevuti dal PC e risponde sul canale cifrato.
class RequestPage extends StatefulWidget {
  const RequestPage({super.key, required this.link, required this.bridge, required this.request, this.cancels});

  final PhoneLink link;
  final CieBridge bridge;

  /// [SignRequest] oppure [CertificateRequest].
  final LinkMessage request;

  /// Annullamenti inviati dal PC.
  final Stream<Cancel>? cancels;

  @override
  State<RequestPage> createState() => _RequestPageState();
}

class _RequestPageState extends State<RequestPage> with PinUnlockMixin {
  @override
  CieBridge get pinBridge => widget.bridge;

  bool _busy = false;
  bool _answered = false;
  String? _error;
  String? _status;
  Timer? _ticker;
  StreamSubscription<Cancel>? _cancelSub;

  SignRequest? get _sign => widget.request is SignRequest ? widget.request as SignRequest : null;

  DocumentDownload? _download;
  StreamSubscription<DocumentChunk>? _chunkSub;
  Timer? _stall;
  ContainedFile? _document;
  String? _documentError;

  /// Il documento ricevuto non è quello degli attributi da firmare: il PC, o
  /// chi lo controlla, mostra una cosa e ne fa firmare un'altra.
  bool _mismatch = false;

  /// Chiede il documento al PC, lo ricompone e controlla che sia quello che la
  /// carta firmerebbe.
  Future<void> _viewDocument() async {
    final s = _sign!;
    if (_document != null) {
      await _openDocument();
      return;
    }
    final d = DocumentDownload(s);
    setState(() {
      _download = d;
      _documentError = null;
    });
    void fail(String text) {
      _stall?.cancel();
      _chunkSub?.cancel();
      if (mounted) {
        setState(() {
          _download = null;
          _documentError = text;
        });
      }
    }

    void watch() {
      _stall?.cancel();
      _stall = Timer(const Duration(seconds: 20), () => fail('Il PC non ha inviato il documento: riprova.'));
    }

    watch();
    _chunkSub?.cancel();
    _chunkSub = widget.link.documentChunks.listen((c) async {
      if (c.id != s.id) return;
      final Uint8List? bytes;
      try {
        if (d.received == 0) s.extendForReading();
        bytes = d.add(c);
      } on LinkException catch (e) {
        return fail(e.message);
      }
      watch();
      if (mounted) setState(() {});
      if (bytes == null) return;
      _stall?.cancel();
      await _chunkSub?.cancel();
      await _received(s, bytes);
    });
    try {
      await widget.link.send(DocumentRequest(s.id));
    } on Object catch (e) {
      fail(linkErrorText(e));
    }
  }

  Future<void> _received(SignRequest s, Uint8List bytes) async {
    var same = false;
    try {
      same = await DocumentDownload.matchesAsync(s, bytes);
    } on Object {
      same = false;
    }
    if (!mounted || _answered) return;
    if (!same) {
      setState(() {
        _download = null;
        _mismatch = true;
        _error =
            'Il documento inviato dal PC non corrisponde a quello da firmare. La firma è bloccata: controlla il PC '
            'prima di riprovare.';
      });
      await _reply(
        SignError(s.id, 'DOCUMENT_MISMATCH', 'Il documento non corrisponde a quello da firmare'),
        close: false,
      );
      return;
    }
    final tree = await Unwrapper.openAsync(s.documentName, bytes);
    if (!mounted) return;
    setState(() {
      _download = null;
      _document = tree;
    });
    await _openDocument();
  }

  Future<void> _openDocument() =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RequestedDocumentPage(tree: _document!)));

  /// Pulsante, avanzamento o esito del confronto.
  Widget _documentRow(SignRequest s, ThemeData theme) {
    final d = _download;
    if (d != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Ricezione del documento dal PC…'),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: d.received == 0 ? null : d.progress,
              semanticsLabel: 'Ricezione del documento',
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        if (_document != null)
          Row(
            children: [
              Icon(Icons.check_circle, color: Colors.green.shade700),
              const SizedBox(width: 8),
              const Expanded(child: Text('Documento controllato: è proprio quello che firmerai.')),
            ],
          ),
        OutlinedButton.icon(
          key: const ValueKey('vedi-documento'),
          onPressed: _busy ? null : _viewDocument,
          icon: const Icon(Icons.visibility_outlined),
          label: Text(_document == null ? 'Vedi il documento prima di firmare' : 'Rivedi il documento'),
        ),
        if (_documentError != null) Text(_documentError!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    widget.bridge.onStatus = (s) {
      if (mounted) setState(() => _status = s);
    };
    final s = _sign;
    if (s != null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (s.isExpired() && !_busy && !_answered) {
          _reply(SignRejected(s.id, 'expired'), close: false);
          setState(() => _error = 'La richiesta è scaduta: riprova dal PC.');
        } else {
          setState(() {});
        }
      });
    }
    _cancelSub = widget.cancels?.listen((c) async {
      if (s == null || c.id != s.id) return;
      _answered = true;
      if (_busy) await widget.bridge.cancel();
      // Chiude anche il documento, se lo si sta leggendo.
      if (mounted) Navigator.of(context).popUntil((r) => r == _route || r.isFirst);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Route<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _cancelSub?.cancel();
    _chunkSub?.cancel();
    _stall?.cancel();
    widget.bridge.onStatus = null;
    // Chiudendo la pagina senza rispondere, il PC riceve un rifiuto.
    final s = _sign;
    if (!_answered && s != null) widget.link.send(SignRejected(s.id)).ignore();
    super.dispose();
  }

  Future<void> _reply(LinkMessage m, {bool close = true}) async {
    _answered = true;
    try {
      await widget.link.send(m);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Risposta non inviata al PC. ${linkErrorText(e)}.');
      return;
    }
    if (close && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _start() async {
    if (_mismatch) return;
    final s = _sign;
    if (s != null && s.isExpired()) {
      await _reply(SignRejected(s.id, 'expired'), close: false);
      setState(() => _error = 'La richiesta è scaduta: riprova dal PC.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Avvicina la CIE al retro del telefono';
    });
    try {
      final r = await widget.bridge.start(pin: takePin(), digest: s?.digestToSign);
      final known = widget.link.certificate;
      widget.link.rememberCertificate(r.certificate);
      final success = s == null || ((known == null || listEquals(known, r.certificate)) && r.signatureValid == true);
      // Si risponde subito al PC; il salvataggio del PIN, se voluto, viene dopo.
      if (s == null) {
        await _reply(CertificateResponse(r.certificate), close: false);
      } else if (known != null && !listEquals(known, r.certificate)) {
        // Il PC ha preparato gli attributi firmati con il certificato di un'altra carta.
        await _reply(
          SignError(s.id, 'CERT_CHANGED', 'La CIE avvicinata non è quella registrata sul telefono: riprova dal PC'),
          close: false,
        );
        setState(
          () =>
              _error = 'Hai avvicinato una CIE diversa da quella registrata. Ora è registrata questa: riprova dal PC.',
        );
      } else if (r.signatureValid != true) {
        await _reply(SignError(s.id, 'CIE_ERROR', 'La firma della carta non corrisponde al certificato'), close: false);
        setState(() => _error = 'La firma della carta non corrisponde al certificato.');
      } else {
        await _reply(SignResponse(s.id, r.signature!, r.certificate), close: false);
      }
      if (success) {
        final note = await rememberPinIfWanted();
        if (note != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
        if (mounted && _error == null) Navigator.of(context).pop(true);
      }
    } on CieError catch (e) {
      final vaultText = vaultErrorText(e);
      if (e.code == 'CANCELLED' && _answered) return;
      final retry =
          e.code == 'WRONG_PIN' || e.code == 'TAG_LOST' || e.code == 'CANCELLED' || e.code.startsWith('VAULT_');
      if (s != null && !retry) await _reply(SignError(s.id, e.code, e.message, e.remainingAttempts), close: false);
      if (mounted) setState(() => _error = vaultText ?? _errorText(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  String _errorText(CieError e) => switch (e.code) {
    'WRONG_PIN' =>
      e.remainingAttempts == 1
          ? 'PIN errato. Resta un solo tentativo: un altro errore blocca la carta.'
          : 'PIN errato. Tentativi rimasti: ${e.remainingAttempts ?? '?'}.',
    'PIN_BLOCKED' => 'Il PIN è bloccato. Si sblocca con il PUK tramite l\'app CieID o il Software CIE.',
    'TAG_LOST' => 'La carta si è allontanata: tienila ferma e riprova.',
    'CANCELLED' => 'Operazione annullata.',
    _ => e.message,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _sign;
    final pcName = widget.link.pc?.device.name ?? 'PC';
    final left = s?.expiresAt.difference(DateTime.now()).inSeconds;
    return Scaffold(
      appBar: AppBar(title: Text(s != null ? 'Richiesta di firma' : 'Richiesta del certificato')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (s != null) ...[
              Text('$pcName chiede di firmare:', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 8),
              Text(s.documentName, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              _row('Formato', s.format == SignFormat.pades ? 'PAdES (PDF firmato)' : 'CAdES (file .p7m)'),
              _row('Dimensione', _size(s.documentSize)),
              if (s.visiblePage != null) _row('Firma visibile', 'pagina ${s.visiblePage}'),
              _row('Impronta del documento', _digest(s)),
              if (s.documentAvailable && !_answered) _documentRow(s, theme),
              if (left != null && !_answered)
                _row(
                  'Scade tra',
                  left > 90
                      ? '${(left / 60).ceil()} minuti'
                      : left > 0
                      ? '$left secondi'
                      : 'scaduta',
                ),
            ] else
              Text(
                '$pcName chiede il certificato della tua CIE, che serve a preparare la firma. '
                'Inserisci il PIN e avvicina la carta: il telefono ricorderà il certificato per le prossime firme.',
                style: theme.textTheme.bodyMedium,
              ),
            const SizedBox(height: 16),
            if (!_answered) ...[
              pinInput(context, busy: _busy),
              const SizedBox(height: 8),
              if (!_busy) ...[
                FilledButton.icon(
                  onPressed: pinReady ? _start : null,
                  icon: const Icon(Icons.nfc),
                  label: Text(s != null ? 'Firma con la CIE' : 'Leggi il certificato'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => s != null ? _reply(SignRejected(s.id)) : Navigator.of(context).pop(false),
                  child: Text(s != null ? 'Rifiuta' : 'Annulla'),
                ),
              ] else ...[
                OutlinedButton(onPressed: widget.bridge.cancel, child: const Text('Annulla')),
                const SizedBox(height: 24),
                const Center(child: CircularProgressIndicator()),
                const SizedBox(height: 12),
                Text(_status ?? '', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Card(
                color: theme.colorScheme.errorContainer,
                child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
              ),
              if (_answered) ...[
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Chiudi')),
              ],
            ],
          ],
        ),
      ),
    );
  }

  static String _size(int b) =>
      b < 1024 * 1024 ? '${(b / 1024).toStringAsFixed(0)} KB' : '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';

  static String _digest(SignRequest s) {
    try {
      final h = hex(s.documentDigest);
      // Gruppi di quattro caratteri, per confrontarla a occhio con quella mostrata dal PC.
      return [for (var i = 0; i < h.length; i += 4) h.substring(i, i + 4)].join(' ');
    } on Object {
      return 'non leggibile';
    }
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        SelectableText(value),
      ],
    ),
  );
}
