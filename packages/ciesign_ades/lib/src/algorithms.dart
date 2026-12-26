import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/ecc/api.dart' as ec;
import 'package:pointycastle/ecc/curves/secp256r1.dart';
import 'package:pointycastle/ecc/curves/secp384r1.dart';
import 'package:pointycastle/ecc/curves/secp521r1.dart';

import 'der.dart';
import 'oids.dart';

/// Funzioni di hash riconosciute nelle firme.
enum DigestAlgorithm {
  sha1(Oids.sha1),
  sha256(Oids.sha256),
  sha384(Oids.sha384),
  sha512(Oids.sha512);

  const DigestAlgorithm(this.oid);
  final String oid;

  static DigestAlgorithm? fromOid(String oid) {
    for (final d in values) {
      if (d.oid == oid) return d;
    }
    return null;
  }

  Hash get hash => switch (this) {
    DigestAlgorithm.sha1 => _sha1,
    DigestAlgorithm.sha256 => _sha256,
    DigestAlgorithm.sha384 => _sha384,
    DigestAlgorithm.sha512 => _sha512,
  };

  /// SHA-1 non resiste più alle collisioni: una firma nuova con SHA-1 non
  /// prova nulla (ETSI TS 119 312) e il motore non la dichiara mai valida.
  bool get isSecure => this != DigestAlgorithm.sha1;

  Uint8List convert(List<int> data) => Uint8List.fromList(hash.convert(data).bytes);

  /// Impronta di più intervalli di [data], senza copiarli.
  Uint8List convertRanges(Uint8List data, List<(int start, int end)> ranges) {
    final out = _DigestSink();
    final s = hash.startChunkedConversion(out);
    const step = 1 << 20;
    for (final (start, end) in ranges) {
      for (var i = start; i < end; i += step) {
        s.add(Uint8List.sublistView(data, i, i + step < end ? i + step : end));
      }
    }
    s.close();
    return Uint8List.fromList(out.value!.bytes);
  }
}

// Alias: dentro l'enum i nomi sha1, sha256... indicano i valori dell'enum.
const _sha1 = sha1;
const _sha256 = sha256;
const _sha384 = sha384;
const _sha512 = sha512;

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest d) => value = d;
  @override
  void close() {}
}

/// Schemi di firma riconosciuti.
enum SignatureFamily { rsaPkcs1, rsaPss, ecdsa }

/// Algoritmo di firma di un AlgorithmIdentifier: famiglia, hash e, per
/// RSA-PSS, hash della maschera e lunghezza del sale.
class SignatureScheme {
  const SignatureScheme(this.family, this.digest, {this.mgfDigest, this.saltLength});

  final SignatureFamily family;
  final DigestAlgorithm digest;
  final DigestAlgorithm? mgfDigest;
  final int? saltLength;

  /// Nullo se l'algoritmo non è riconosciuto. Alcuni programmi scrivono solo
  /// il tipo di chiave (rsaEncryption, id-ecPublicKey): in quel caso l'hash è
  /// quello dichiarato a parte, [fallback].
  static SignatureScheme? parse(DerNode algorithm, {DigestAlgorithm? fallback}) {
    SignatureScheme? of(SignatureFamily f, DigestAlgorithm? d) => d == null ? null : SignatureScheme(f, d);
    switch (algorithm[0].asOid) {
      case Oids.rsaEncryption:
        return of(SignatureFamily.rsaPkcs1, fallback);
      case Oids.sha1WithRsa:
        return of(SignatureFamily.rsaPkcs1, DigestAlgorithm.sha1);
      case Oids.sha256WithRsa:
        return of(SignatureFamily.rsaPkcs1, DigestAlgorithm.sha256);
      case Oids.sha384WithRsa:
        return of(SignatureFamily.rsaPkcs1, DigestAlgorithm.sha384);
      case Oids.sha512WithRsa:
        return of(SignatureFamily.rsaPkcs1, DigestAlgorithm.sha512);
      case Oids.ecPublicKey:
        return of(SignatureFamily.ecdsa, fallback);
      case Oids.ecdsaSha256:
        return of(SignatureFamily.ecdsa, DigestAlgorithm.sha256);
      case Oids.ecdsaSha384:
        return of(SignatureFamily.ecdsa, DigestAlgorithm.sha384);
      case Oids.ecdsaSha512:
        return of(SignatureFamily.ecdsa, DigestAlgorithm.sha512);
      case Oids.rsaPss:
        // Valori predefiniti di RFC 8017: SHA-1, MGF1 con SHA-1, sale di 20 byte.
        DigestAlgorithm? digest = DigestAlgorithm.sha1, mgf = DigestAlgorithm.sha1;
        var salt = 20;
        if (algorithm.length > 1 && algorithm[1].tag == DerTag.sequence) {
          for (final p in algorithm[1].children) {
            if (p.tag == DerTag.context(0)) digest = DigestAlgorithm.fromOid(p[0][0].asOid);
            if (p.tag == DerTag.context(1)) {
              mgf = p[0][0].asOid == Oids.mgf1 ? DigestAlgorithm.fromOid(p[0][1][0].asOid) : null;
            }
            if (p.tag == DerTag.context(2)) salt = p[0].asInt;
          }
        }
        if (digest == null || mgf == null || salt < 0 || salt > 512) return null;
        return SignatureScheme(SignatureFamily.rsaPss, digest, mgfDigest: mgf, saltLength: salt);
    }
    return null;
  }
}

/// Chiave pubblica a curva ellittica (NIST P-256, P-384 e P-521).
class EcPublicKey {
  EcPublicKey._(this._domain, this._q);

  /// [curveOid] e punto pubblico in forma compressa o no. Lancia
  /// [UnsupportedError] per le curve non gestite e [FormatException] se il
  /// punto non sta sulla curva.
  factory EcPublicKey(String curveOid, Uint8List point) {
    final ec.ECDomainParameters d = switch (curveOid) {
      Oids.secp256r1 => ECCurve_secp256r1(),
      Oids.secp384r1 => ECCurve_secp384r1(),
      Oids.secp521r1 => ECCurve_secp521r1(),
      _ => throw UnsupportedError('Curva ellittica non supportata ($curveOid)'),
    };
    final q = d.curve.decodePoint(point);
    if (q == null || q.isInfinity) throw const FormatException('Chiave pubblica non valida');
    final x = q.x!, y = q.y!;
    if (y * y != (x * x + d.curve.a!) * x + d.curve.b!) {
      throw const FormatException('Chiave pubblica fuori dalla curva');
    }
    return EcPublicKey._(d, q);
  }

  final ec.ECDomainParameters _domain;
  final ec.ECPoint _q;

  /// Verifica **ECDSA** (FIPS 186-5): [signature] è la SEQUENCE DER di r e s.
  bool verifyDigest(List<int> digest, Uint8List signature) {
    final BigInt r, s;
    try {
      final n = DerNode.parse(signature);
      if (n.tag != DerTag.sequence || n.length != 2 || n.raw.length != signature.length) return false;
      r = n[0].asBigInt;
      s = n[1].asBigInt;
    } on Object {
      return false;
    }
    final n = _domain.n;
    if (r <= BigInt.zero || s <= BigInt.zero || r >= n || s >= n) return false;
    var e = BigInt.zero;
    for (final b in digest) {
      e = (e << 8) | BigInt.from(b);
    }
    final extra = digest.length * 8 - n.bitLength;
    if (extra > 0) e >>= extra;
    final w = s.modInverse(n);
    final p = (_domain.G * ((e * w) % n))! + (_q * ((r * w) % n));
    if (p == null || p.isInfinity) return false;
    return p.x!.toBigInteger()! % n == r;
  }
}

/// EMSA-PSS-VERIFY (RFC 8017, 9.1.2) su [em], blocco già riportato in chiaro.
bool emsaPssVerify(Uint8List em, int emBits, List<int> digest, SignatureScheme s) {
  final hash = s.digest, hLen = digest.length, sLen = s.saltLength!;
  if (em.length < hLen + sLen + 2 || em.last != 0xbc) return false;
  final dbLen = em.length - hLen - 1;
  final h = Uint8List.sublistView(em, dbLen, dbLen + hLen);
  final unused = 8 * em.length - emBits;
  if (unused > 0 && em[0] >> (8 - unused) != 0) return false;
  final db = Uint8List.fromList(Uint8List.sublistView(em, 0, dbLen));
  final mask = BytesBuilder();
  for (var c = 0; mask.length < dbLen; c++) {
    mask.add(s.mgfDigest!.convert([...h, c >> 24 & 0xff, c >> 16 & 0xff, c >> 8 & 0xff, c & 0xff]));
  }
  final m = mask.toBytes();
  for (var i = 0; i < dbLen; i++) {
    db[i] ^= m[i];
  }
  if (unused > 0) db[0] &= 0xff >> unused;
  final pad = dbLen - sLen - 1;
  for (var i = 0; i < pad; i++) {
    if (db[i] != 0) return false;
  }
  if (db[pad] != 1) return false;
  final expected = hash.convert([...List.filled(8, 0), ...digest, ...Uint8List.sublistView(db, pad + 1)]);
  var diff = 0;
  for (var i = 0; i < hLen; i++) {
    diff |= expected[i] ^ h[i];
  }
  return diff == 0;
}
