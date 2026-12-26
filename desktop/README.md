# Firmami per PC

App **Flutter** per Windows (prima piattaforma), macOS e Linux. Firma documenti con la **CIE** usando lo smartphone abbinato come lettore **NFC**: il PC prepara il documento e manda allo smartphone solo gli attributi da firmare; il PIN si digita sul telefono.

> **Stato: prototipo.** Le firme servono a collaudare il programma.

## Funzioni

- Fascicolo di più documenti, anche da cartelle, con marcature che restano tra una sessione e l'altra.
- Anteprima di PDF, immagini, testo e XML, con il riquadro della firma visibile da spostare e ridimensionare.
- Verifica delle firme, anche a una data passata, con controllo di revoca e rapporto PDF. Se un PDF è cambiato dopo la firma, **Vedi la versione firmata** mostra il documento originale.
- Contenuto dei `.p7m`, degli zip e degli allegati. I programmi e gli script non vengono aperti, si possono solo salvare.
- Firma con la CIE tramite il telefono abbinato. Se non si salva subito, il documento firmato resta disponibile con **Salva il documento firmato**, senza ripetere la firma.
- Firma di prova, solo nella modalità sviluppatore, con una chiave inclusa nell'app e nessun valore legale.

## Come provarla

- Scaricare l'artifact `firmami-windows` dall'ultima esecuzione del workflow *App desktop* (scheda Actions), estrarre l'archivio e avviare `cie_sign_desktop.exe`; oppure
- con Flutter installato: `cd desktop && flutter run -d windows`.

Si può anche aprire un documento dalla riga di comando: `cie_sign_desktop.exe contratto.pdf`.

Al primo avvio Windows chiede di consentire all'app l'accesso alla rete privata: serve perché lo smartphone si colleghi al PC sulla Wi-Fi di casa.

Per macOS l'artifact è `firmami-macos` e le istruzioni sono in [macos/LEGGIMI.md](macos/LEGGIMI.md).

## Struttura

| Percorso | Contenuto |
|---|---|
| `lib/main.dart` | Finestra principale, apertura e trascinamento dei file |
| `lib/src/workspace.dart` | Fascicolo, apertura dei file, documenti firmati ancora da salvare |
| `lib/src/document_page.dart` | Anteprima, riquadro della firma visibile, pannello di firma |
| `lib/src/verification_panel.dart` | Esito e dettaglio delle firme |
| `lib/src/sign_workflow.dart` | Flusso di firma indipendente dall'interfaccia |
| `lib/src/signers.dart` | Firma tramite smartphone e firma di prova |
| `lib/src/link_service.dart` | Identità del PC, smartphone abbinati, server sulla rete locale |
| `lib/src/pairing_dialog.dart` | Abbinamento con QR code e codice di sei cifre |

Il motore di firma, il fascicolo e il protocollo sono pacchetti Dart in `../packages`, condivisi con l'app per telefono.

## Test

```
flutter test
```
