# ciesign_ades

Motore di firma di Firmami in **Dart** puro, senza dipendenze native.

- **PAdES** di livello B-B (`ETSI.CAdES.detached`) con aggiornamento incrementale del PDF, firma visibile o invisibile, PDF con tabella xref classica o compressa (xref stream e object stream).
- **CAdES** di livello B-B, imbustata (.p7m) o staccata.
- Lettura di .p7m in DER, BER o Base64 ed estrazione del documento (**sbustamento**), anche da buste annidate, zip e allegati dei PDF.
- **Verifica** di firme RSA (PKCS#1 v1.5 e PSS) ed ECDSA con SHA-256, SHA-384 e SHA-512, marche temporali, catena della CIE e revoca (OCSP e CRL).

## Come decide la verifica

`SignatureEvaluation` dà lo stesso esito alle app e al rapporto PDF.

| Esito | Quando |
|---|---|
| Valida | Firma integra, certificato della CIE valido e non revocato, documento non cambiato dopo la firma |
| Da controllare | Firma integra, ma manca una conferma: emittente non riconosciuto, revoca in corso o non verificabile, PDF cambiato dopo la firma, algoritmo superato o non riconosciuto, firma non leggibile |
| Non valida | Documento o firma alterati, struttura non regolare, certificato scaduto o revocato, catena errata |

- In un PDF il `ByteRange` deve coprire tutto il file tranne il solo valore di `/Contents`. Delle aggiunte successive alla firma sono ammesse soltanto altre firme, marche e dati di convalida (`LaterChanges`), mentre `signedVersion` restituisce il documento com'era alla firma.
- Un documento con una firma illeggibile non viene mai presentato come privo di firme.
- Le richieste di revoca vanno solo a indirizzi pubblici, sulle porte 80 e 443, e per gli emittenti non riconosciuti partono solo se l'app lo chiede.

## Limiti di memoria

I contenuti compressi si estraggono a blocchi e ci si ferma a 512 MB, 128 MB sui telefoni (`Limits`). I lavori sopra 512 KB passano a un **isolate** con le versioni asincrone (`prepareAsync`, `openAsync`), così l'interfaccia non si blocca.

## Firma in due tempi

La firma avviene in due tempi, perché la chiave privata resta nella CIE: `prepare` produce gli attributi firmati e l'impronta da far firmare alla carta, `finish` inserisce la firma ricevuta dopo averla verificata con il certificato.

```dart
final prep = PadesPreparation.prepare(pdf, certificato,
    visible: const VisibleSignature(pageIndex: 0, x: 72, y: 60, width: 170, height: 40));
// prep.signedAttributes va allo smartphone, che fa firmare sha256(signedAttributes) alla CIE
final firmato = prep.finish(firmaDellaCarta);
```

## Conformità

I test producono file firmati in `build/test-output`, che il workflow *App desktop* valida con **EU DSS** ([tools/dss-validator](../../tools/dss-validator)): devono risultare PAdES-BASELINE-B e CAdES-BASELINE-B con esito TOTAL_PASSED.

Limiti noti: PDF cifrati non supportati; pagine ruotate non gestite nel posizionamento della firma visibile; nessuna marca temporale apposta (prevista dopo la beta); prestatori qualificati e autorità di marcatura non riconosciuti finché non si integra l'elenco europeo (EUTL). Un PDF certificato che non ammette modifiche non si firma (`CertifiedPdfException`).
