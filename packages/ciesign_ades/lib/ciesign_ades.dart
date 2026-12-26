/// Motore di firma di Firmami: prepara le firme PAdES e CAdES di livello
/// B-B, le completa con la firma prodotta dalla CIE, le verifica ed estrae il
/// documento dai file .p7m.
///
/// Il flusso è sempre in due tempi, perché la chiave privata resta nella
/// carta: il PC prepara gli attributi firmati e ne calcola l'impronta, lo
/// smartphone la fa firmare alla CIE e il PC inserisce la firma ricevuta.
library;

export 'src/algorithms.dart' show DigestAlgorithm;
export 'src/cms.dart'
    show CadesPreparation, CmsBuilder, CmsSignedData, CmsSignerInfo, SignatureIntegrity, SignatureMismatchException;
export 'src/container.dart';
export 'src/der.dart' show Der, DerNode, DerTag;
export 'src/evaluation.dart';
export 'src/limits.dart' show Limits, SizeLimitException, runHeavy;
export 'src/oids.dart';
export 'src/pdf/pades.dart' show CertifiedPdfException, PadesPreparation, SignatureAppearanceText, SignatureLayout, VisibleSignature;
export 'src/pdf/pdf_document.dart' show PdfDocument, PdfFormatException, PdfRect;
export 'src/pdf/pdf_objects.dart' show PdfDict, PdfName, PdfRef, PdfStream;
export 'src/pdf/revisions.dart' show LaterChanges, docMdpPermission;
export 'src/revocation.dart';
export 'src/revocation_http.dart';
export 'src/trust.dart';
export 'src/timestamp.dart';
export 'src/verify.dart';
export 'src/x509.dart';
