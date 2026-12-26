import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'revocation.dart';

/// Accesso a OCSP e CRL via HTTP con dart:io, valido su Windows, macOS,
/// Linux, Android e iOS. Limita tempo e dimensione delle risposte.
///
/// Gli indirizzi stanno nei certificati, quindi li sceglie chi crea il
/// documento: si contattano solo host pubblici sulle porte del web, così un
/// file non può usare l'app per raggiungere il router di casa o i servizi
/// interni di un'azienda (**SSRF**). Lo stesso controllo vale per ogni
/// reindirizzamento.
class HttpRevocationFetcher implements RevocationFetcher {
  HttpRevocationFetcher({
    this.timeout = const Duration(seconds: 15),
    this.maxBytes = 64 * 1024 * 1024,
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final Duration timeout;
  final int maxBytes;
  final Future<List<InternetAddress>> Function(String host) _lookup;
  final _client = HttpClient()..userAgent = 'Firmami';

  static const _maxRedirects = 3;

  @override
  Future<Uint8List> get(Uri url) => _send(url, _client.getUrl);

  @override
  Future<Uint8List> post(Uri url, Uint8List body, String contentType) => _send(url, (u) async {
    final req = await _client.postUrl(u);
    req.headers.contentType = ContentType.parse(contentType);
    req.contentLength = body.length;
    req.add(body);
    return req;
  });

  Future<Uint8List> _send(Uri url, Future<HttpClientRequest> Function(Uri) open) async {
    var target = url;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      await _checkPublic(target);
      final req = await open(target).timeout(timeout);
      req.followRedirects = false;
      final res = await req.close().timeout(timeout);
      final location = res.headers.value(HttpHeaders.locationHeader);
      if (res.isRedirect && location != null) {
        await res.drain<void>();
        target = target.resolve(location);
        continue;
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw HttpException('risposta HTTP ${res.statusCode}');
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        b.add(chunk);
        if (b.length > maxBytes) throw const HttpException('risposta troppo grande');
      }
      return b.takeBytes();
    }
    throw const HttpException('troppi reindirizzamenti');
  }

  Future<void> _checkPublic(Uri url) async {
    final webPort = (url.scheme == 'http' && url.port == 80) || (url.scheme == 'https' && url.port == 443);
    if (!webPort || url.host.isEmpty || url.userInfo.isNotEmpty) {
      throw const HttpException('indirizzo del servizio non ammesso');
    }
    final addresses = await _lookup(url.host).timeout(timeout);
    if (addresses.isEmpty || !addresses.every(isPublicAddress)) {
      throw const HttpException('indirizzo del servizio non pubblico');
    }
  }

  void close() => _client.close(force: true);
}

/// Vero se [a] è un indirizzo pubblico di Internet, non della rete locale,
/// del dispositivo stesso o riservato (RFC 6890).
bool isPublicAddress(InternetAddress a) {
  var b = a.rawAddress;
  if (b.length == 16) {
    // IPv4 dentro IPv6 (::ffff:a.b.c.d e 64:ff9b::a.b.c.d).
    final mapped = b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    final nat64 = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b.skip(4).take(8).every((x) => x == 0);
    if (!mapped && !nat64) return b[0] & 0xe0 == 0x20 && !(b[0] == 0x20 && b[1] == 0x02);
    b = Uint8List.sublistView(b, 12);
  }
  final x = b[0], y = b[1];
  return !(x == 0 ||
      x == 10 ||
      x == 127 ||
      (x == 100 && y >= 64 && y < 128) ||
      (x == 169 && y == 254) ||
      (x == 172 && y >= 16 && y < 32) ||
      (x == 192 && y == 168) ||
      (x == 192 && y == 0) ||
      (x == 198 && (y == 18 || y == 19)) ||
      x >= 224);
}
