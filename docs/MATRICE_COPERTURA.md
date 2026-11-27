# Matrice di Copertura — Variante, Modulo e Funzione

Legenda rigorosa degli stati reali alla data corrente (`2026-11-27`):
- **Sì**: completato e verificato con evidenza registrata.
- **No / In attesa**: non ancora eseguito (es. prova fisica su vettura o documento ODX riservato mancante).
- **Bloccato**: bloccato intenzionalmente da regole di sicurezza/SGW/interfaccia.

| Variante / Modulo / Funzione | Documentato | Implementato | Verificato in Replay | Verificato su Banco (`swift` CLI) | Verificato su Vettura con KONNWEI | Note / Elemento Mancante per Sblocco |
|---|:---:|:---:|:---:|:---:|:---:|---|
| **Stelvio 2.2 JTDm 210 CV Euro 6b (NSC) `10SW021276` / `10SW043727`** | Sì | Sì | Sì | Sì | In attesa | Richiede collegamento iPhone + KONNWEI in presa OBD |
| **Stelvio 2.2 JTDm Euro 6d (AdBlue SCR Continental)** | Sì (MES 5.5) | Scheletro catalogo (`notApplicableVariant` su E6b) | No | No | No | Non applicabile all'esemplare Euro 6b NSC; per E6d servono DID/ODX DCU Continental |
| **Trasporto BLE CoreBluetooth (profilo GATT `FFF0/FFF1/FFF2` + fallback)** | Sì | Sì | N/A | Compilato SDK macOS/iOS (`0 errori`) | In attesa | Prova GATT su adattatore reale (verifica sigle etichetta + servizio esposto) |
| **ELM327 29-bit CAN (`ATSP7`, `18DA10F1`→`18DAF110`) & ISO-TP Multi-Frame** | Sì | Sì | Sì | Sì (inclusi troncati/frammentati) | In attesa | Prova latenza/Hz reali con 1..15 PID su vettura |
| **ECM (`18DA10F1`) — Lettura Identità (`22F187/F190/F194`) & Diagnostica File `.bin`** | Sì | Sì | Sì | Sì | In attesa | Nota su disallineamento EEPROM (`10SW021276`) vs Flash (`10SW043727`) già gestita |
| **ECM (`18DA10F1`) — Lettura DTC `$19 02` & OBD `$03/$07` + Freeze Frame** | Sì | Sì | Sì | Sì | In attesa | Test con eventuale guasto reale o pendente |
| **ECM (`18DA10F1`) — Dati Live Verificati (Giri, Temp, Turbo, Rail, Iniettori, EGR, DPF)** | Sì | Sì | Sì | Sì | In attesa | Confronto valori live affiancati con Launch X431 (verifica scala `2218AA` g fuliggine) |
| **TCM ZF 8HP (`18DA18F1`) / BCM (`18DA40F1`) / IPC / AWD / RFHUB — Lettura base** | Sì (MES 5.5) | Sì (probe + V. IBS BCM) | Sì | Sì | In attesa | Verifica risposta reale su C1-CAN della vettura |
| **Nodi `BH-CAN` (Pin 3/11, A5 Blu) e `C2-CAN` (Pin 12/13, A6 Grigio)** | Sì (MES 5.5) | Sì (rilevamento + blocco chiaro) | Sì | Sì | N/A | **Blocco fisico KONNWEI**: richiede cavi adattatori A5/A6 o interfaccia multiplexer |
| **Motore Sintomi (DPF 50km/3min, P0299, Olio, U05AA, Caso Non Conclusivo)** | Sì | Sì | Sì (tutti e 3 i replay) | Sì | In attesa | Conferma soglie su tracciato reale della vettura |
| **Registrazione Locale, Replay, Marcatori & Export CSV/Markdown Oscurato** | Sì | Sì | Sì | Sì | In attesa | Già usabile oggi in modalità Replay |
| **Secure Gateway (SGW) — EMEA RMI vs SDK AutoAuth Nord America** | Sì | Sì (`AutoAuthSDKClient` + UI `GovernanceView` + `--verify-autoauth`; letture sempre protette) | Sì (OAuth2 + UDS `27 01`/`27 02` + `401`/offline mock) | Sì (`HTTP 200` endpoint pubblici + 7/7 test CLI) | Bloccato (EMEA / Tool non certificato) | Verificato che AutoAuth `Europe` esclude `Stellantis/FCA` e che `KONNWEI` non è tra i 35 Tool Partner NAFTA; sblocco reale NAFTA richiede SDK/credenziali Partner ISS + VCI certificato; sblocco EMEA richiede wiTECH 2.0 |
| **Adattamenti Protetti (`ΔP DPF`, `EGR`, `Sostituzione DPF`, `Reset Olio`)** | Sì (prerequisiti e recupero) | Sì (**esecuzione bloccata per sicurezza**) | Sì (blocco + no retry) | Sì | Bloccato | Sbloccabili solo dopo ottenimento **Stellantis ODX-D EDC17C69_949** (`$31`/`$27`) + sblocco SGW |
| **Allineamento PROXI (`BCM 949`)** | Sì (preflight + topologia 3 bus) | Sì (preflight in lettura; **scrittura bloccata**) | Sì | Sì | Bloccato | Bloccato su KONNWEI nudo (mancano bus A5/A6, SGW e ODX BCM) |
| **CI/CD GitHub Actions (`ci-simulator.yml` + `sign-and-export.yml`)** | Sì | Sì | N/A | Workflow pronti; CLI verificato | N/A | Esecuzione su runner `macos-15` al push su repository GitHub + inserimento GitHub Secrets per firma |
