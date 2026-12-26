import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'algorithms.dart';
import 'der.dart';
import 'limits.dart';
import 'oids.dart';
import 'trust.dart';
import 'x509.dart';

/// Costruzione delle strutture **CMS** (RFC 5652) per CAdES e PAdES di livello
/// B-B (ETSI EN 319 122-1 e EN 319 142-1).
class CmsBuilder {
  /// Attributi firmati. È questa struttura, codificata come SET, che la CIE
  /// firma: il PC ne calcola l'impronta e la manda allo smartphone.
  ///
  /// Per PAdES lo standard vieta l'attributo signing-time (l'ora va nella voce
  /// /M del dizionario di firma), quindi [signingTime] va lasciato nullo.
  static Uint8List signedAttributes({
    required List<int> contentDigest,
    required Certificate certificate,
    DateTime? signingTime,
  }) {
    Uint8List attr(String oid, List<int> value) => Der.seq([
      Der.oid(oid),
      Der.setOf([value]),
    ]);
    return Der.setOf([
      attr(Oids.contentType, Der.oid(Oids.data)),
      if (signingTime != null) attr(Oids.signingTime, Der.utcTime(signingTime)),
      attr(Oids.messageDigest, Der.octets(contentDigest)),
      attr(Oids.signingCertificateV2, _signingCertificateV2(certificate)),
    ]);
  }

  /// ESS signing-certificate-v2 (RFC 5035): lega la firma al certificato.
  /// L'algoritmo SHA-256 è il valore predefinito e per DER va omesso.
  static Uint8List _signingCertificateV2(Certificate c) {
    final issuerSerial = Der.seq([
      Der.seq([Der.explicit(4, c.issuerDer)]),
      Der.integer(c.serialNumber),
    ]);
    final essCertIdV2 = Der.seq([Der.octets(c.sha256Fingerprint), issuerSerial]);
    return Der.seq([
      Der.seq([essCertIdV2]),
    ]);
  }

  /// ContentInfo di tipo SignedData. Con [content] la firma è "imbustata",
  /// come nei file .p7m; senza, è staccata, come dentro un PDF.
  static Uint8List signedData({
    required Uint8List signedAttributes,
    required Uint8List signature,
    required Certificate certificate,
    Uint8List? content,
    CmsSignedData? cosignOf,
  }) {
    if (signedAttributes.isEmpty || signedAttributes[0] != DerTag.set) {
      throw ArgumentError('Gli attributi firmati devono essere un SET DER');
    }
    // Dentro il SignerInfo il SET diventa [0] IMPLICIT, con lo stesso contenuto.
    final implicitAttrs = Uint8List.fromList(signedAttributes)..[0] = DerTag.context(0);
    final signerInfo = Der.seq([
      Der.smallInt(1),
      Der.seq([certificate.issuerDer, Der.integer(certificate.serialNumber)]),
      Der.algorithm(Oids.sha256),
      implicitAttrs,
      Der.algorithm(Oids.sha256WithRsa, withNull: true),
      Der.octets(signature),
    ]);
    if (cosignOf != null) return _addSigner(cosignOf, signerInfo, certificate);
    final sd = Der.seq([
      Der.smallInt(1),
      Der.setOf([Der.algorithm(Oids.sha256)]),
      Der.seq([Der.oid(Oids.data), if (content != null) Der.explicit(0, Der.octets(content))]),
      _certificates([certificate, ?CieTrust.intermediateFor(certificate)]),
      Der.setOf([signerInfo]),
    ]);
    return Der.seq([Der.oid(Oids.signedData), Der.explicit(0, sd)]);
  }
}

/// Firma parallela: aggiunge un firmatario a una busta esistente lasciando
/// intatti contenuto, firme e certificati già presenti (come "Aggiungi firma"
/// di Aruba Sign e Dike).
Uint8List _addSigner(CmsSignedData existing, Uint8List signerInfo, Certificate certificate) {
  final sd = existing._sd;
  var i = 0;
  final version = sd[i++].raw;
  final algs = <String, List<int>>{};
  for (final a in sd[i++].children) {
    algs[a[0].asOid] = a.raw;
  }
  algs.putIfAbsent(Oids.sha256, () => Der.algorithm(Oids.sha256));
  final encap = sd[i++].raw;
  Uint8List? crls;
  while (sd[i].tag != DerTag.set) {
    if (sd[i].tag == DerTag.context(1)) crls = Uint8List.fromList(sd[i].raw);
    i++;
  }
  final signerInfos = [for (final s in sd[i].children) s.raw, signerInfo];
  final certs = <Certificate>[...existing.certificates];
  for (final c in [certificate, ?CieTrust.intermediateFor(certificate)]) {
    if (!certs.contains(c)) certs.add(c);
  }
  final body = Der.seq([
    version,
    Der.setOf(algs.values.toList()),
    encap,
    _certificates(certs),
    ?crls,
    Der.setOf(signerInfos),
  ]);
  return Der.seq([Der.oid(Oids.signedData), Der.explicit(0, body)]);
}

/// Campo certificates [0] IMPLICIT SET OF: il firmatario e, se è una CIE, la
/// CA intermedia che lo ha emesso, così gli altri verificatori ricostruiscono
/// la catena (RFC 5652, 5.1).
Uint8List _certificates(List<Certificate> certs) =>
    Uint8List.fromList(Der.setOf([for (final c in certs) c.der]))..[0] = DerTag.context(0);

/// Firma CAdES in due tempi: prima si preparano gli attributi firmati, poi,
/// ricevuta la firma dalla carta, si compone il file .p7m.
class CadesPreparation {
  CadesPreparation._(this.content, this.certificate, this.signedAttributes, this.detached, [this.cosignOf]);

  /// Firma parallela di un .p7m esistente: stessa busta, un firmatario in più.
  factory CadesPreparation.cosign(Uint8List p7m, Certificate certificate, {DateTime? signingTime}) {
    final cms = CmsSignedData.parse(p7m);
    final content = cms.content;
    if (content == null) throw const FormatException('Firma staccata: la firma parallela richiede una busta .p7m');
    final attrs = CmsBuilder.signedAttributes(
      contentDigest: sha256.convert(content).bytes,
      certificate: certificate,
      signingTime: signingTime ?? DateTime.now(),
    );
    return CadesPreparation._(content, certificate, attrs, false, cms);
  }

  /// Busta esistente per la firma parallela; nulla per una nuova busta.
  final CmsSignedData? cosignOf;

  factory CadesPreparation.prepare(
    Uint8List content,
    Certificate certificate, {
    DateTime? signingTime,
    bool detached = false,
  }) {
    final attrs = CmsBuilder.signedAttributes(
      contentDigest: sha256.convert(content).bytes,
      certificate: certificate,
      signingTime: signingTime ?? DateTime.now(),
    );
    return CadesPreparation._(content, certificate, attrs, detached);
  }

  /// Come [CadesPreparation.prepare] o [CadesPreparation.cosign], fuori
  /// dall'isolate dell'interfaccia per i documenti grandi.
  static Future<CadesPreparation> prepareAsync(
    Uint8List content,
    Certificate certificate, {
    bool cosign = false,
    DateTime? signingTime,
  }) => runHeavy(
    content.length,
    () => cosign
        ? CadesPreparation.cosign(content, certificate, signingTime: signingTime)
        : CadesPreparation.prepare(content, certificate, signingTime: signingTime),
  );

  final Uint8List content;
  final Certificate certificate;
  final Uint8List signedAttributes;
  final bool detached;

  /// Impronta SHA-256 che la CIE deve firmare.
  Uint8List get digestToSign => Uint8List.fromList(sha256.convert(signedAttributes).bytes);

  Uint8List finish(Uint8List signature) {
    if (!certificate.rsaPublicKey.verifySha256(digestToSign, signature)) {
      throw const SignatureMismatchException();
    }
    return CmsBuilder.signedData(
      signedAttributes: signedAttributes,
      signature: signature,
      certificate: certificate,
      content: detached ? null : content,
      cosignOf: cosignOf,
    );
  }
}

/// La firma restituita non corrisponde all'impronta o al certificato atteso,
/// per esempio perché è stata appoggiata una CIE diversa.
class SignatureMismatchException implements Exception {
  const SignatureMismatchException();

  @override
  String toString() => 'La firma ricevuta non corrisponde al documento o al certificato atteso';
}

/// Lettura di un SignedData esistente, per la verifica e lo sbustamento.
class CmsSignedData {
  CmsSignedData._(this._sd, this.signers, this.certificates, this.content, this.contentType, this.unreadableSigners);

  /// Accetta DER, BER a lunghezza indefinita e .p7m codificati in Base64.
  factory CmsSignedData.parse(Uint8List bytes) {
    final der = _maybeBase64(bytes);
    final ci = DerNode.parse(der);
    if (ci[0].asOid != Oids.signedData) throw const FormatException('Il file non contiene una firma CMS');
    final sd = ci[1][0];
    var i = 2;
    final encap = sd[i++];
    final contentType = encap[0].asOid;
    final content = encap.length > 1 ? encap[1][0].octetValue : null;
    final certs = <Certificate>[];
    final crlsOrCerts = <DerNode>[];
    while (sd[i].tag != DerTag.set) {
      crlsOrCerts.add(sd[i++]);
    }
    for (final n in crlsOrCerts) {
      if (n.tag == DerTag.context(0)) {
        for (final c in n.children) {
          if (c.tag != DerTag.sequence) continue;
          try {
            certs.add(Certificate.fromDer(Uint8List.fromList(c.raw)));
          } on Object {
            // Un certificato illeggibile non deve nascondere le firme che
            // non lo usano né il documento contenuto.
          }
        }
      }
    }
    final signers = <CmsSignerInfo>[];
    var unreadable = 0;
    for (final s in sd[i].children) {
      try {
        signers.add(CmsSignerInfo._(s, certs, contentType));
      } on Object {
        unreadable++;
      }
    }
    return CmsSignedData._(sd, signers, certs, content == null ? null : Uint8List.fromList(content), contentType, unreadable);
  }

  final DerNode _sd;
  final List<CmsSignerInfo> signers;
  final List<Certificate> certificates;

  /// Documento originale, presente solo nelle firme imbustate.
  final Uint8List? content;

  /// Tipo del contenuto firmato (eContentType).
  final String contentType;

  /// Firme presenti nella busta che il motore non riesce a leggere: vanno
  /// mostrate all'utente, non ignorate.
  final int unreadableSigners;

  bool get isDetached => content == null;

  static Uint8List _maybeBase64(Uint8List b) {
    if (b.isNotEmpty && (b[0] == DerTag.sequence)) return b;
    final text = latin1.decode(b).replaceAll(RegExp(r'-----[^-]+-----'), '').replaceAll(RegExp(r'\s'), '');
    try {
      return base64.decode(text);
    } on FormatException {
      throw const FormatException('Il file non è una firma CMS in DER né in Base64');
    }
  }
}

class CmsSignerInfo {
  CmsSignerInfo._(this._node, List<Certificate> certs, this._contentType) {
    var i = 1;
    final sid = _node[i++];
    _digestAlg = _node[i++][0].asOid;
    if (_node[i].tag == DerTag.context(0)) _attrs = _node[i++];
    _signatureAlg = _node[i++];
    signature = Uint8List.fromList(_node[i++].content);
    if (i < _node.length && _node[i].tag == DerTag.context(1)) _unsigned = _node[i];
    certificate = _findCert(sid, certs);
  }

  final DerNode _node;
  final String _contentType;
  late final String _digestAlg;
  late final DerNode _signatureAlg;
  DerNode? _attrs;
  DerNode? _unsigned;
  late final Uint8List signature;
  late final Certificate? certificate;

  String get digestAlgorithm => _digestAlg;

  Uint8List? get signedAttributesDer {
    final a = _attrs;
    if (a == null) return null;
    return Uint8List.fromList(a.raw)..[0] = DerTag.set;
  }

  DerNode? _attr(DerNode? set, String oid) {
    if (set == null) return null;
    for (final a in set.children) {
      if (a[0].asOid == oid) return a[1].length == 0 ? null : a[1][0];
    }
    return null;
  }

  int _count(String oid) => _attrs?.children.where((a) => a[0].asOid == oid).length ?? 0;

  Uint8List? get messageDigest => _attr(_attrs, Oids.messageDigest)?.content;

  DateTime? get signingTime => _attr(_attrs, Oids.signingTime)?.asTime;

  /// Vero se la firma porta una marca temporale (attributo non firmato).
  bool get hasSignatureTimestamp => _attr(_unsigned, Oids.signatureTimeStampToken) != null;

  /// TimeStampToken della marca temporale di firma, se presente.
  Uint8List? get signatureTimestampToken {
    final t = _attr(_unsigned, Oids.signatureTimeStampToken);
    return t == null ? null : Uint8List.fromList(t.raw);
  }

  /// Vero se la firma dichiara, fra gli attributi firmati, il certificato
  /// usato (signing-certificate o signing-certificate-v2), come richiedono
  /// CAdES e PAdES: senza, il certificato si potrebbe sostituire con un altro
  /// che ha la stessa chiave.
  bool get protectsCertificate =>
      _count(Oids.signingCertificateV2) > 0 || _count(Oids.signingCertificate) > 0;

  /// Controlla che l'impronta del contenuto coincida e che la firma sia
  /// stata prodotta dalla chiave del certificato, con gli algoritmi dichiarati
  /// dalla firma: [contentDigest] calcola l'impronta del contenuto con l'hash
  /// richiesto. Non controlla la catena né la revoca del certificato.
  SignatureIntegrity checkIntegrity(Uint8List Function(DigestAlgorithm) contentDigest) {
    final cert = certificate;
    if (cert == null) return SignatureIntegrity.certificateMissing;
    final digest = DigestAlgorithm.fromOid(_digestAlg);
    if (digest == null) return SignatureIntegrity.unsupportedAlgorithm;
    final scheme = SignatureScheme.parse(_signatureAlg, fallback: digest);
    final attrs = signedAttributesDer;
    if (attrs != null) {
      // RFC 5652, 11.1 e 11.2: i due attributi sono obbligatori e unici.
      if (_count(Oids.contentType) != 1 || _count(Oids.messageDigest) != 1) return SignatureIntegrity.malformed;
      if (_attr(_attrs, Oids.contentType)?.asOid != _contentType) return SignatureIntegrity.malformed;
      if (!_eq(messageDigest ?? const [], contentDigest(digest))) return SignatureIntegrity.contentModified;
      if (!_certificateMatches(cert)) return SignatureIntegrity.signatureInvalid;
    }
    if (scheme == null) return SignatureIntegrity.unsupportedAlgorithm;
    final signed = attrs != null ? scheme.digest.convert(attrs) : contentDigest(scheme.digest);
    final ok = cert.verifyDigest(scheme, signed, signature);
    if (ok == null) return SignatureIntegrity.unsupportedAlgorithm;
    if (!ok) return SignatureIntegrity.signatureInvalid;
    return digest.isSecure && scheme.digest.isSecure ? SignatureIntegrity.valid : SignatureIntegrity.weakAlgorithm;
  }

  /// Il certificato dichiarato negli attributi firmati, se c'è, deve essere
  /// quello con cui si verifica la firma (RFC 5035).
  bool _certificateMatches(Certificate cert) {
    final v2 = _attr(_attrs, Oids.signingCertificateV2);
    if (v2 != null) {
      final id = v2[0][0];
      final hasAlg = id[0].tag == DerTag.sequence;
      final alg = hasAlg ? DigestAlgorithm.fromOid(id[0][0].asOid) : DigestAlgorithm.sha256;
      return alg != null && _eq(id[hasAlg ? 1 : 0].content, alg.convert(cert.der));
    }
    final v1 = _attr(_attrs, Oids.signingCertificate);
    return v1 == null || _eq(v1[0][0][0].content, sha1.convert(cert.der).bytes);
  }

  static Certificate? _findCert(DerNode sid, List<Certificate> certs) {
    if (sid.tag != DerTag.sequence) return certs.length == 1 ? certs.first : null;
    final serial = sid[1].asBigInt;
    final issuer = sid[0].raw;
    for (final c in certs) {
      if (c.serialNumber == serial && _eq(c.issuerDer, issuer)) return c;
    }
    return null;
  }
}

enum SignatureIntegrity {
  valid,
  contentModified,
  signatureInvalid,
  certificateMissing,

  /// Struttura contraria allo standard, per esempio un ByteRange che lascia
  /// scoperta una parte del PDF: la firma non è attendibile.
  malformed,

  /// Algoritmo che il motore non conosce: la firma non si può giudicare.
  unsupportedAlgorithm,

  /// Firma che torna, ma fatta con un algoritmo ormai superato (SHA-1).
  weakAlgorithm,

  /// Firma presente che il motore non riesce a leggere.
  unreadable;

  /// Vero quando la verifica ha provato che la firma non regge; falso anche
  /// quando non è stato possibile giudicarla.
  bool get isBroken => switch (this) {
    contentModified || signatureInvalid || certificateMissing || malformed => true,
    valid || unsupportedAlgorithm || weakAlgorithm || unreadable => false,
  };
}

bool _eq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
