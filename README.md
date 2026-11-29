# Stelvio Diagnostica (iOS Nativo — Bosch EDC17C69 & KONNWEI BLE 5.0)

Applicazione iOS nativa in lingua italiana sviluppata in Swift 6 / SwiftUI / Core Bluetooth per la diagnosi dell'**Alfa Romeo Stelvio (949) 2.2 JTDm** con centralina motore **Bosch EDC17C69** tramite adattatore **KONNWEI ELM327 BLE 5.0**, compilabile e firmabile interamente su **GitHub Actions** senza installare Xcode sul Mac locale.

---

## 1. Primo Risultato Usabile Subito (da Checkout Pulito)

1. Apri l'app su iPhone (o verifica la logica core su CLI/CI).
2. Nella scheda **Connessione**:
   - **Modalità Reale**: premi *Cerca adattatori BLE*, seleziona il tuo **KONNWEI**, verifica automaticamente il profilo GATT (`FFF0 / FFF1 / FFF2` o fallback `18F0`), l'interprete ELM327 (`ATZ`, `ATSP7`, `ATRV`) e le centraline raggiunte (`ECM 18DA10F1`, `TCM 18DA18F1`, `BCM 18DA40F1`, `IPC`, `AWD`, `RFHUB`).
   - **Modalità Esempio (Replay Offline)**: scegli una delle **4 sessioni dimostrative** contrassegnate dal banner *MODALITÀ ESEMPIO (REPLAY OFFLINE)* per provare identificazione ECU, lettura DTC, grafici, diagnosi guidata ed esportazione Markdown e CSV con identificativi oscurati.

In **Misure → Registrazione tragitto**, avvia **Registra tutti i parametri** per leggere a rotazione i canali verificati e compatibili con il profilo ECU, compresa la pressione olio se l’adattatore riceve `0x4B2`. La frequenza dipende dalla velocità dell’adattatore e dal numero di canali. La modalità salva una copia locale circa ogni 30 secondi e alla fine del tragitto. In **Sessioni → Esporta report e CSV** trovi una riga per ogni campione con data e ora UTC, valore, unità, esito, byte grezzi e identificatore CAN quando disponibile.

In **Misure → Cattura CAN grezza** puoi effettuare un ascolto passivo della rete C1-CAN visibile dalla presa, senza filtro per ID. Esporta il testo originale dell’ELM327 e l’inizio e la fine della finestra di ascolto. Durante questa finestra l’adattatore è riservato alla cattura CAN.

La versione corrente usa la connessione al veicolo per la lettura diagnostica. La cancellazione DTC si può simulare nel replay. Attuatori, adattamenti e PROXI espongono i controlli preliminari. Lo sblocco tramite AutoAuth richiede un’integrazione ufficiale collaudata. La matrice di copertura riporta le prove su cui si basa ciascuna funzione.

---

## 2. Architettura del Repository

- `Packages/StelvioDiagCore/`: Package Swift 6 multipiattaforma (`iOS 17+`, `macOS 14+`) con catalogo verificato su binario **EDC17C69 `10SW043727`** (103 parametri multi-centralina ECM/TCM/BCM/RFHUB, 32 DTC), ottimizzazione throughput BLE resiliente anche con bus CAN/interfacce **> 200 ms** (`ATST64/96/FF`, coda seriale comandi, auto-reconnect, frame-count `' 1'` con fallback `?`, deduplicazione CAN, staggering round-robin), rilevatore e notifiche rigenerazione DPF (`DPFRegenMonitor`) + advisor cooldown turbina + pagella salute 0–100 (`VehicleHealthEvaluator`), ispezione profonda IMA & Scatola Nera (`ECUDeepInspectionService`), catalogo Diagnosi Attiva (10 attuatori) & Adattamenti/Reset (11 procedure), motore sintomi, governance SGW (`SGWManager`, `AutoAuthSDKClient`), ed esportatori CSV/Markdown + **AI `llms.txt` / JSON** (`LLMDiagnosticExporter`) con oscuramento VIN.
- `App/`: App iOS SwiftUI (`SwiftUI` + `Charts`, interfaccia in italiano a 6 schede) + `App/Info.plist`.
- `AppTests/`: Test unitari iOS su `AppViewModel`.
- `project.yml`: Configurazione **XcodeGen** per generare `StelvioDiag.xcodeproj` in CI.
- `.github/workflows/ci-simulator.yml`: Compilazione e test automatici su `macos-15` (iOS Simulator) a ogni PR/push, **senza credenziali o certificati**.
- `.github/workflows/sign-and-export.yml`: Workflow manuale (`workflow_dispatch`) per archiviazione, firma con portachiavi temporaneo ed esportazione `.ipa` (`ad-hoc`, `development`, `app-store` / TestFlight).

---

## 3. Configurazione Firma Apple su GitHub Actions (Senza Xcode Locale)

Riferimento ufficiale: [Installing an Apple certificate on macOS runners for Xcode development](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications).

### GitHub Repository Secrets Richiesti
| Secret | Descrizione | Comando di codifica (su macOS) |
|---|---|---|
| `BUILD_CERTIFICATE_BASE64` | Certificato Apple Distribution/Development con chiave privata `.p12` | `base64 -i cert.p12 \| pbcopy` |
| `P12_PASSWORD` | Password del file `.p12` | Testo in chiaro nel Secret |
| `BUILD_PROVISION_PROFILE_BASE64` | Profilo `.mobileprovision` (Ad Hoc con UDID iPhone o App Store) | `base64 -i profilo.mobileprovision \| pbcopy` |
| `KEYCHAIN_PASSWORD` | Password casuale per il portachiavi temporaneo del runner | Stringa casuale |
| `APPLE_TEAM_ID` | ID del Team Apple Developer (10 caratteri) | Opzionale se già nel `.mobileprovision` |
| `APP_BUNDLE_ID` | Bundle Identifier corrispondente all'App ID del profilo | Opzionale se già nel `.mobileprovision` |
| `APP_STORE_CONNECT_API_KEY_ID` | *(Solo TestFlight)* Key ID API App Store Connect | Opzionale |
| `APP_STORE_CONNECT_ISSUER_ID` | *(Solo TestFlight)* Issuer ID App Store Connect | Opzionale |
| `APP_STORE_CONNECT_API_KEY_BASE64` | *(Solo TestFlight)* File `.p8` in Base64 | `base64 -i AuthKey.p8 \| pbcopy` |

---

## 4. Istruzioni di Installazione su iPhone

### Canale A — Ad Hoc (iPhone registrato con UDID nel `.mobileprovision`)
1. Esegui **Sign & Export iOS Build** con `distribution_channel = ad-hoc`. Per firmare un commit prima che il workflow arrivi sul branch predefinito, pubblica un tag `ios-ad-hoc-*` sul commit da firmare.
2. Scarica l'artefatto `StelvioDiag-ad-hoc-ipa.zip` dalla pagina dell'esecuzione GitHub Actions ed estrai il file `.ipa`.
3. Installa sull'iPhone via cavo USB dal Mac (senza Xcode):
   - Con **Apple Configurator** (da Mac App Store): trascina il file `.ipa` sull'iPhone collegato e autorizzato; oppure
   - Con **Finder / CLI Apple** (`xcrun devicectl device install app --device <UDID> StelvioDiag.ipa`).

### Canale B — TestFlight (`app-store`)
1. Configura i 3 secret aggiuntivi di App Store Connect (`APP_STORE_CONNECT_API_KEY_*`).
2. Avvia **Sign & Export iOS Build** con `distribution_channel = app-store`.
3. Il workflow carica automaticamente l'`.ipa` su TestFlight; apri l'app **TestFlight** sull'iPhone e installa la build.

---

## 5. Sicurezza Repository
Nessun file binario ECU (`.bin`, `.xdf`, `.a2l`, `.odx`, `.pdx`), certificato (`.p12`, `.mobileprovision`) o VIN personale dell'utente viene committato nel repository o stampato nei log CI (vedi `.gitignore` e audit automatico in `ci-simulator.yml`).
