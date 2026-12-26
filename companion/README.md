# Firmami per il telefono

App **Flutter** per Android e iOS. Apre, verifica e firma documenti con la **CIE** avvicinata al telefono e risponde alle richieste di firma del PC abbinato.

## Requisiti

- Android 7.0 (API 24) o successivo con **NFC**. È il minimo richiesto da Flutter 3.50.1.
- CIE 3.0 con il PIN di 8 cifre.
- La versione iOS si compila nel workflow *App iOS*, ma per installarla su un iPhone serve un account Apple Developer con l'**entitlement** NFC.

## Funzioni

- **Apri un documento**: anteprima, esito delle firme, verifica a una data, rapporto PDF, contenuto dei `.p7m`, firma con la CIE.
- **Richiesta dal PC**: nome, formato, impronta e scadenza del documento. Con **Vedi il documento prima di firmare** il telefono scarica il file dal PC e ne ricalcola l'impronta. Se non coincide con quella da firmare, la firma si blocca.
- **Abbinamento** con il QR code mostrato dal PC. Se il PC cambia indirizzo il telefono lo ritrova con **mDNS**, senza ripetere l'abbinamento.
- **Sblocco del PIN** con impronta, volto o blocco schermo, facoltativo e spento in partenza.

## Dati sul telefono

La chiave dell'abbinamento sta nell'**Android Keystore** o nel **Portachiavi** di iOS, e non passa a un altro telefono, dove l'abbinamento va rifatto. Su Android tutti i dati dell'app sono esclusi dai backup. Mentre si digita il PIN, Android blocca le catture dello schermo e iOS copre l'app nel selettore delle applicazioni.

## Struttura

| Percorso | Contenuto |
|---|---|
| `lib/main.dart` | Schermata principale |
| `lib/document_page.dart`, `lib/sign_file_page.dart` | Documento, verifica e firma sul telefono |
| `lib/request_page.dart`, `lib/requested_document_page.dart` | Richiesta di firma del PC e documento ricevuto |
| `lib/link_service.dart`, `lib/pc_finder.dart`, `lib/key_store.dart` | Collegamento al PC, ricerca mDNS, chiavi |
| `lib/cie_bridge.dart` | Ponte con il lettore NFC; il dialogo con la carta è in `../packages/ciesign_cie` |
| `android/`, `ios/` | Lettore NFC e custodia del PIN |

## Build e test

```
flutter pub get
flutter test
flutter build apk --debug
```

### APK firmato con la chiave di rilascio

Senza una chiave la build `--release` produce un APK non firmato, che non si installa. La chiave si indica con quattro variabili d'ambiente: `FIRMAMI_KEYSTORE` (percorso del file), `FIRMAMI_KEYSTORE_PASSWORD`, `FIRMAMI_KEY_ALIAS` e `FIRMAMI_KEY_PASSWORD`.

La chiave si crea una volta sola, sul proprio PC:

```
keytool -genkeypair -v -keystore firmami.jks -alias firmami -keyalg RSA -keysize 4096 -validity 10000
```

Il file e le password vanno conservati in un luogo sicuro e mai nel repository. Chi li perde non può più aggiornare l'app già installata, e chi li ottiene può pubblicare un aggiornamento falso.

Per usare la chiave nel workflow *App Android* si creano quattro **secrets** del repository, in *Settings*, *Secrets and variables*, *Actions*:

| Secret | Valore |
|---|---|
| `FIRMAMI_KEYSTORE_BASE64` | Il file `firmami.jks` codificato in Base64 |
| `FIRMAMI_KEYSTORE_PASSWORD` | Password del file |
| `FIRMAMI_KEY_ALIAS` | `firmami` |
| `FIRMAMI_KEY_PASSWORD` | Password della chiave |

Con i secrets il workflow pubblica l'artifact `firmami-android-release`. Senza, pubblica `firmami-android-debug`, firmato con una chiave nuova a ogni esecuzione: per installarlo sopra un altro bisogna prima disinstallare l'app, perdendo documenti e abbinamento salvati. Lo stesso vale una volta sola quando si passa alla chiave di rilascio.

Fonte: [firma delle app Android](https://developer.android.com/studio/publish/app-signing).
