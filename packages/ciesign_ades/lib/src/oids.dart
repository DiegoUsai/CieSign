/// Identificatori di oggetto (**OID**) usati da CMS, CAdES, PAdES e X.509.
class Oids {
  static const data = '1.2.840.113549.1.7.1';
  static const signedData = '1.2.840.113549.1.7.2';

  static const sha256 = '2.16.840.1.101.3.4.2.1';
  static const sha384 = '2.16.840.1.101.3.4.2.2';
  static const sha512 = '2.16.840.1.101.3.4.2.3';
  static const sha1 = '1.3.14.3.2.26';
  static const rsaEncryption = '1.2.840.113549.1.1.1';
  static const sha256WithRsa = '1.2.840.113549.1.1.11';
  static const sha1WithRsa = '1.2.840.113549.1.1.5';
  static const sha384WithRsa = '1.2.840.113549.1.1.12';
  static const sha512WithRsa = '1.2.840.113549.1.1.13';

  static const rsaPss = '1.2.840.113549.1.1.10';
  static const mgf1 = '1.2.840.113549.1.1.8';
  static const ecPublicKey = '1.2.840.10045.2.1';
  static const ecdsaSha256 = '1.2.840.10045.4.3.2';
  static const ecdsaSha384 = '1.2.840.10045.4.3.3';
  static const ecdsaSha512 = '1.2.840.10045.4.3.4';
  static const secp256r1 = '1.2.840.10045.3.1.7';
  static const secp384r1 = '1.3.132.0.34';
  static const secp521r1 = '1.3.132.0.35';

  static const contentType = '1.2.840.113549.1.9.3';
  static const messageDigest = '1.2.840.113549.1.9.4';
  static const signingTime = '1.2.840.113549.1.9.5';
  static const signingCertificateV2 = '1.2.840.113549.1.9.16.2.47';
  static const signingCertificate = '1.2.840.113549.1.9.16.2.12';
  static const signatureTimeStampToken = '1.2.840.113549.1.9.16.2.14';
  static const tstInfo = '1.2.840.113549.1.9.16.1.4';

  static const commonName = '2.5.4.3';
  static const surname = '2.5.4.4';
  static const serialNumber = '2.5.4.5';
  static const country = '2.5.4.6';
  static const organization = '2.5.4.10';
  static const givenName = '2.5.4.42';

  static const keyUsage = '2.5.29.15';
  static const basicConstraints = '2.5.29.19';
  static const extKeyUsage = '2.5.29.37';
  static const crlDistributionPoints = '2.5.29.31';
  static const crlReason = '2.5.29.21';
  static const issuingDistributionPoint = '2.5.29.28';
  static const deltaCrlIndicator = '2.5.29.27';
  static const authorityInfoAccess = '1.3.6.1.5.5.7.1.1';
  static const adOcsp = '1.3.6.1.5.5.7.48.1';
  static const adCaIssuers = '1.3.6.1.5.5.7.48.2';
  static const kpOcspSigning = '1.3.6.1.5.5.7.3.9';
  static const ocspBasic = '1.3.6.1.5.5.7.48.1.1';
  static const ocspNonce = '1.3.6.1.5.5.7.48.1.2';
}
