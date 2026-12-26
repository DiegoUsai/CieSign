# Firmami

Applicazione **open source** per firmare e verificare documenti con la **CIE** (Carta d'Identità Elettronica) italiana, usando lo smartphone come lettore **NFC**. Si può firmare dal PC, con il telefono che legge la carta, oppure direttamente dal telefono.

> **Stato: prototipo.** Il codice serve a collaudare firma e verifica e non è ancora pronto per l'uso quotidiano. Firmami non è un'app ufficiale e non è collegata al Ministero dell'Interno o all'IPZS.

La firma con la CIE è una **firma elettronica avanzata** (FEA) e non una firma digitale o qualificata, come spiega il [portale della CIE](https://www.cartaidentita.interno.gov.it/en/operators/electronic-signature-with-cie-ciesign/). Per questo altri programmi di verifica possono segnalare il certificato come non qualificato o non attendibile.

## Che cosa fa

- Firma i PDF in **PAdES**, con o senza riquadro visibile, e qualsiasi file in **CAdES** (`.p7m`), aggiungendo se serve la firma a una busta già firmata.
- Verifica le firme con catena dei certificati della CIE, revoca (**OCSP** e **CRL**), verifica a una data passata e rapporto in PDF.
- Segnala un PDF cambiato dopo la firma e permette di rivedere la versione che era stata firmata.
- Apre le buste `.p7m` annidate, gli archivi zip e gli allegati dei PDF, e tiene traccia dei file già letti.
- Permette di vedere sul telefono il documento inviato dal PC prima di firmarlo, controllando che sia proprio quello che la carta firmerà.

Le firme dei prestatori qualificati, per esempio InfoCert o Aruba, risultano per ora "da controllare", perché l'app non consulta ancora l'elenco europeo dei prestatori (**EUTL**).

## Piattaforme

| App | Sistemi | Stato |
|---|---|---|
| Per PC ([desktop](desktop/README.md)) | Windows 10 e 11, macOS 12 o successivo; Linux per lo sviluppo | Build di prova dal workflow *App desktop* |
| Per telefono ([companion](companion/README.md)) | Android 7.0 o successivo con NFC | APK dal workflow *App Android* |
| Per telefono | iPhone | Si compila nel workflow *App iOS*, ma non è firmata e non è ancora stata provata su un iPhone |

Le build si scaricano dagli **artifact** delle esecuzioni nella scheda *Actions*. Servono una CIE 3.0 e il suo PIN di 8 cifre. Dopo tre PIN sbagliati di seguito la carta si blocca e va sbloccata con il PUK.

## Dati e sicurezza

- Il PIN si digita solo sul telefono e non arriva mai al PC. Chi vuole può salvarlo sul telefono, protetto da impronta, volto o blocco schermo.
- PC e telefono si collegano sulla rete locale con un canale cifrato da un capo all'altro, legato all'abbinamento con il QR code. Il collegamento via internet è facoltativo, spento in partenza e presente solo nelle build che lo configurano.
- Dal PC al telefono passano gli attributi da firmare. Il documento viene inviato, cifrato, solo se chi firma chiede di vederlo sul telefono.
- Il controllo di revoca contatta i servizi indicati nei certificati. Per gli emittenti non riconosciuti l'app lo chiede prima.

Per segnalare una vulnerabilità segui [SECURITY.md](SECURITY.md), senza aprire una issue pubblica.

## Struttura del repository

| Cartella | Contenuto |
|---|---|
| `desktop/` | App **Flutter** per PC |
| `companion/` | App **Flutter** per Android e iOS |
| `packages/ciesign_ades/` | Motore di firma e verifica in **Dart**: PAdES, CAdES, certificati, revoca, sbustamento |
| `packages/ciesign_cie/` | Dialogo con la CIE in Dart, usato da Android e iOS |
| `packages/ciesign_docset/` | Fascicolo di più documenti, marcature, rapporto PDF, apertura sicura dei file esterni |
| `packages/ciesign_link/` | Protocollo tra PC e telefono |
| `packages/ciesign_webrtc/` | Collegamento via internet con **WebRTC** |
| `packages/firmami_brand/` | Logo, splash screen, versione e pagina delle licenze |
| `cie-core/` | Prima versione in **Kotlin** del dialogo con la CIE, tenuta come riferimento |
| `tools/` | Validazione con **EU DSS**, servizi di **signaling**, generazione delle icone |

La logica comune sta in `packages/`, così le app per Windows, macOS, Android e iOS si comportano allo stesso modo.

## Sviluppo

Serve **Flutter** 3.50.1. I test si lanciano nella cartella di ciascun componente:

```
cd packages/ciesign_ades && dart test
cd packages/ciesign_link && dart test
cd desktop && flutter test
cd companion && flutter test
```

I file firmati dai test vengono validati con **EU DSS** ([tools/dss-validator](tools/dss-validator)). Tra le prove permanenti ci sono anche documenti alterati, che la verifica deve riconoscere.

## Licenza

[MIT](LICENSE). Il dialogo con la CIE deriva in parte dall'SDK CieID dell'IPZS, con licenza BSD-3-Clause. L'elenco dei componenti di terze parti è in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
