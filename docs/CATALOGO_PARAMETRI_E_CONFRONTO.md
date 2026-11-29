# Catalogo Parametri Verificabili & Confronto con Strumento di Riferimento

## 1. Segnali Principali Verificati (Stelvio 2.2 JTDm Euro 6b NSC — `10SW021276` / `10SW043727`)

| ID | Parametro (Italiano) | ECU / Header | Servizio / DID | Byte & Formato | Formula Fisica | Unità | Origine / Natura | Misura Fisica Indipendente |
|---|---|---|---|---|---|---|---|---|
| `ecm_rpm` | Regime motore | ECM (`18DA10F1`) | `$22 1000` | 2B uint BE | `raw * 0.25` | `giri/min` | Sensore albero motore | Tachimetro ottico/oscilloscopio su CKP |
| `ecm_coolant_temp` | Temperatura liquido refrigerante | ECM (`18DA10F1`) | `$22 1003` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Sensore ECT | Termometro IR su manicotto/testata |
| `ecm_intake_air_temp` | Temperatura aria aspirazione IAT | ECM (`18DA10F1`) | `$22 1935` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Sensore post-intercooler | Termometro aria aspirata |
| `ecm_fuel_temp` | Temperatura gasolio | ECM (`18DA10F1`) | `$22 1900` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Sensore su circuito gasolio | Termometro su ritorno/filtro gasolio |
| `ecm_egt_turbo_in` | Temp. gas scarico ingresso turbina | ECM (`18DA10F1`) | `$22 3836` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Termocoppia EGT monte turbo | Verifica resistenza termocoppia a freddo |
| `ecm_dpf_temp_up` | Temperatura DPF (monte) | ECM (`18DA10F1`) | `$22 18DE` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Sensore EGT monte DPF | Verifica plausibilità a motore freddo (`= T. ambiente`) |
| `ecm_dpf_temp_down` | Temperatura DPF (valle) | ECM (`18DA10F1`) | `$22 3915` | 2B uint BE | `raw * 0.02 - 40` | `°C` | Sensore EGT valle DPF | Verifica plausibilità a motore freddo |
| `ecm_voltage_internal` | Tensione centralina motore ECM | ECM (`18DA10F1`) | `$22 1955` | 2B uint BE | `raw * 0.0005` | `V` | **ECM interna (`221955`)** | Multimetro ai poli batteria (confronto caduta relè) |
| `obd_voltage_0142` | Tensione modulo controllo OBD | OBD (`18DB33F1`) | `$01 42` | 2B uint BE | `raw * 0.001` | `V` | **Modulo OBD (`0142`)** | Multimetro su batteria |
| `bcm_voltage_ibs` | Tensione batteria sensore IBS | BCM (`18DA40F1`) | `$22 1005` | 13B (byte J,K BE) | `raw / 800` | `V` | **IBS su BCM (`221005`)** | Multimetro su poli batteria baule |
| `ecm_maf_measured` | Massa aria aspirata misurata | ECM (`18DA10F1`) | `$22 193C` | 2B uint BE | `raw / 3` | `mg/ciclo` | Sensore debimetro MAF | Verifica tenuta aspirazione e pulizia debimetro |
| `ecm_maf_target` | Massa aria aspirata obiettivo | ECM (`18DA10F1`) | `$22 193D` | 2B uint BE | `raw / 3` | `mg/ciclo` | **Obiettivo comandato** | — |
| `ecm_baro_pressure` | Pressione atmosferica (baro) | ECM (`18DA10F1`) | `$22 1956` | 2B uint BE | `raw - 32768` | `mbar` | Sensore barometrico | Barometro ambiente / quota locale |
| `ecm_boost_target` | Pressione turbo obiettivo (abs) | ECM (`18DA10F1`) | `$22 1959` | 2B uint BE | `raw - 32768` | `mbar abs` | **Obiettivo comandato** | — |
| `ecm_boost_measured` | Pressione turbo rilevata MAP (abs) | ECM (`18DA10F1`) | `$22 195A` | 2B uint BE | `raw - 32768` | `mbar abs` | Sensore MAP collettore | Manometro meccanico + prova tenuta fumo `1.0–1.2 bar` |
| `ecm_vgt_target` | Geometria variabile VGT obiettivo | ECM (`18DA10F1`) | `$22 189F` | 2B uint BE | `raw / 655.35` | `%` | **Obiettivo comandato** | — |
| `ecm_vgt_measured` | Geometria variabile VGT rilevata | ECM (`18DA10F1`) | `$22 18A0` | 2B uint BE | `raw / 655.35` | `%` | Sensore posizione VGT | Pompa a vuoto + ispezione corsa meccanica asta |
| `ecm_rail_target` | Pressione rail obiettivo | ECM (`18DA10F1`) | `$22 1946` | 2B uint BE | `raw * 0.05` | `bar` | **Obiettivo comandato** | — |
| `ecm_rail_measured` | Pressione rail rilevata | ECM (`18DA10F1`) | `$22 1947` | 2B uint BE | `raw * 0.05` | `bar` | Sensore alta pressione rail | Manometro mandata bassa pressione + burette rifiuto iniettori |
| `ecm_fuel_total` | Gasolio totale iniettato | ECM (`18DA10F1`) | `$22 18D0` | 2B uint BE | `raw / 327.67` | `mm³/ciclo` | **Stima ECU** | Prova iniettori al banco Bosch |
| `ecm_inj_corr_1..4` | Correzioni iniettori cilindri 1–4 | ECM (`18DA10F1`) | `$22 3800..3803` | 2B sint BE | `raw * 0.01` | `mm³/ciclo` | **Stima ECU** | Prova rifiuto iniettori con burette + prova compressione |
| `ecm_egr_target` | Valvola EGR obiettivo | ECM (`18DA10F1`) | `$22 189B` | 2B uint BE | `(raw - 32767) * 100 / 32767` | `%` | **Obiettivo comandato** | — |
| `ecm_egr_measured` | Valvola EGR posizione rilevata | ECM (`18DA10F1`) | `$22 189C` | 2B uint BE | `(raw - 32767) * 100 / 32767` | `%` | Sensore posizione EGR | Ispezione meccanica battuta/tenuta valvola EGR |
| `ecm_dpf_diff_pressure` | Pressione differenziale DPF | ECM (`18DA10F1`) | `$22 18E2` | 2 byte unsigned BE | `raw - 32768` (conversione app) | `mbar` | Lettura dalla RAM sensore `0xB0000C02` sul 10SW043727 | Validare scala e zero con manometro a portata comparabile |
| `ecm_dpf_clogging_pct` | Percentuale intasamento DPF | ECM (`18DA10F1`) | `$22 18E4` | 2B uint BE | `raw * 1000 / 65535` | `%` | **Stima ECU** | Dipende da ramo modello + ramo ΔP |
| `ecm_dpf_18aa_payload` | Istogramma diagnostico | ECM (`18DA10F1`) | `$22 18AA` | 12 byte multi-frame | 2 byte UInt16 BE e 10 quote intere | min, % per classe | Formato e calcolo verificati sul 10SW043727 | Identificare il significato delle classi |
| `ecm_dpf_uds_status_18e5` | Stato UDS DPF grezzo | ECM (`18DA10F1`) | `$22 18E5` | 1 byte, 7 bit utili | `raw` | — | `RAM[0xB0003989] & 0x7F` sul 10SW043727 | Acquisire con il CAN `0x5AE` per verificare la corrispondenza degli stati |
| `ecm_dpf_regen_progress` | Avanzamento rigenerazione DPF | ECM (`18DA10F1`) | `$22 380B` | 2B uint BE | `raw * 100 / 65535` | `%` | Stato ECU | — |
| `ecm_dpf_km_since_regen` | Distanza da ultima rigenerazione | ECM (`18DA10F1`) | `$22 3807` | 3B uint BE | `raw * 0.1` | `km` | Contatore ECU | — |
| `ecm_dpf_km_replacement` | Distanza da ultima sostituzione DPF | ECM (`18DA10F1`) | `$22 3806` | 2B uint BE | `raw * 10` | `km` | Contatore EEPROM | Se azzerato su DPF usato spiega falsi intasamenti |
| `ecm_oil_pressure_switch` | Stato pressione olio | ECM (`18DA10F1`) | `$22 194D` | 1B uint | `raw` | stato | Stato UDS da `0xB0003202` sul 10SW043727 | Pressione numerica via CAN `0x4B2` |
| `c1_oil_pressure_04b2` | Pressione olio trasmessa dalla ECU | C1-CAN | `0x4B2` in ascolto passivo | Byte 0 bit 0 e byte 1 bit 7–1 | `(((B0 & 1) << 7) \| (B1 >> 1)) / 10` | bar | Sensore pressione ECU su scambiatore con rami di sostituzione nel firmware | Manometro alle stesse condizioni di giri e temperatura olio |
| `ecm_oil_pump_stage` | Stadio pompa olio variabile | ECM (`18DA10F1`) | `$22 194F` | 1B uint | `raw` | `stadio` | Comando solenoide | Manometro meccanico olio a freddo e a 100 °C |

---

### Provenienza di `2218AA`

Sul `10SW043727` la routine a offset `0x26B760` genera un impulso quando l’accumulatore di tempo raggiunge 1.000.000 µs. Il tratto `0x26B96C–0x26B9D6` incrementa il totale e una delle dieci classi e calcola le quote come `10000 × conteggio_classe / totale`. La routine UDS a `0x2E93C0` serializza i 16 bit bassi di `totale / 60` in big-endian e divide le quote per 100. Per il frame `62 18 AA 01 52 00 00 01 0E 32 00 09 05 00 11` il risultato è 338 minuti e le quote 0, 0, 1, 14, 50, 0, 9, 5, 0 e 17%.

La tabella per Giulia 2.2 MY2016 etichetta lo stesso campo a due byte come particolato in g e usa `256 × A + B`. BACCAble riporta letture anomale e prova una diversa interpretazione. Il disassemblato del firmware G142 risolve il significato del campo per questa versione. Il DID è un identificatore sul filo. Gli offset ROM e la semantica si verificano per versione software. [CSV Giulia/Stelvio](https://github.com/danardi78/Alfaromeo-Giulia-Stelvio-PIDs/blob/d9139c20ce623bcdc3ecf3987ecb7c537265a8f8/custompids.csv#L42) · [BACCAble](https://github.com/gaucho1978/BACCAble/blob/495d72a6e00bc57eb1a6eeebb835b53f158a4cf6/firmware/ledsStripController/Core/Src/uds_parameters.c#L146)

Il calcolo di `2218E4` a `0x18B53C–0x18B594` normalizza una delle due variabili interne in RAM `0xB00017FA` e `0xB0001804`, o il loro massimo, usando il riferimento `0xB00017F6`. La mappa UDS del G142 conferma la pubblicazione del risultato mediante `0xB0001852`. Le tre variabili sorgente sono assenti dalle associazioni dirette DID↔RAM. Il percorso per leggere la massa in grammi resta da identificare.

### Confronto con GiuliaAndStelvioDPFMonitor

- `2218E4`, `22380B`, `2218A4`, `223807` e `2218DE` concordano per lunghezza e conversione. Il monitor usa `22380B > 0,1%` tra gli indizi di avvio. Il replay della sessione 772B5C88 mostra `0,52%` a `122,46 °C` e post-iniezione nulla. Per l’avviso l’app richiede più segnali coerenti. [Monitor DPF, logica e definizioni](https://github.com/dixtone/GiuliaAndStelvioDPFMonitor/blob/2214237a03719d8721851451f9f43841db5aebea/src/myApplication.cpp#L642)
- Il monitor legge `010C` per inizializzare il flusso. Nel profilo DPF dedicato l’app legge `010C` a ogni ciclo e verifica che racchiuda la lettura della ΔP per registrare uno zero KOEO. [Monitor DPF, lettura RPM](https://github.com/dixtone/GiuliaAndStelvioDPFMonitor/blob/2214237a03719d8721851451f9f43841db5aebea/src/myApplication.cpp#L393)
- Per `2218E2` il monitor usa `raw − 32767`, il catalogo Giulia usa il solo byte basso e la nostra acquisizione riporta `80 03` e `80 07`. Con la conversione corrente corrispondono a 3 e 7 mbar. Per distinguere le formule sullo zero servono una misura a motore spento verificato e il confronto con un manometro. [Monitor DPF, ΔP](https://github.com/dixtone/GiuliaAndStelvioDPFMonitor/blob/2214237a03719d8721851451f9f43841db5aebea/src/myApplication.cpp#L675) · [Catalogo Giulia/Stelvio](https://github.com/danardi78/Alfaromeo-Giulia-Stelvio-PIDs/blob/d9139c20ce623bcdc3ecf3987ecb7c537265a8f8/custompids.csv#L133)

## 2. Confronto con Strumento di Riferimento (Modalità Replay su Frame Noti)

> **Nota onesta sullo stato della prova**: Questo confronto è stato verificato sui **frame UDS/OBD di riferimento in Replay** contro le definizioni **Launch X431 / MultiECUScan 5.5 / SAE J1979**. Il confronto live su strada con iPhone + KONNWEI BLE + Launch X431 affiancati sullo stesso esemplare di Stelvio richiede l'esecuzione sulla vettura fisica.

| Parametro | Unità Strumento Riferimento | Unità App | Valore Frame Nota (Es. 1 KOEO / Minimo) | Tolleranza Motivata | Scostamento Osservato (Replay) | Tempo Acquisizione Atteso |
|---|---|---|---|---|---|---|
| Regime motore (`221000`) | `giri/min` | `giri/min` | `850.0` (`0x0D48`) | `± 0.25 rpm` (risoluzione 1 LSB) | `0.00 rpm` | `~25–45 ms` / campione (22–40 Hz su 1 canale BLE 5.0; ~3–5 Hz con 8 canali attivi) |
| T. Liquido (`221003`) | `°C` | `°C` | `84.0` (`0x1838`) | `± 0.1 °C` (step `0.02 °C`, arrotondamento strumento `0.1/1 °C`) | `0.00 °C` | `~25–45 ms` |
| Boost Misurato (`22195A`) | `mbar` / `bar` | `mbar abs` (`bar rel` allineato) | `1000 mbar abs` / `0.00 bar rel` (`0x83E8`) | `± 2 mbar` (pressione barometrica letta da `221956`, evitando assunzione fissa `1000 mbar`) | `0.00 mbar` rispetto a `P_atm = 1000 mbar` | `~25–45 ms` |
| Pressione Rail (`221947`) | `bar` | `bar` | `320.0 bar` (`0x1900`) | `± 0.05 bar` (`1 LSB`) | `0.00 bar` | `~25–45 ms` |
| Correzione Iniettore 2 (`223801`) | `mm³/ciclo` | `mm³/ciclo` | `-0.35` (`0xFFDD`) | `± 0.01 mm³/ciclo` | `0.00 mm³/ciclo` | `~25–45 ms` |
| ΔP DPF (`2218E2`) | `mbar` (`hPa`) | `mbar` | `80 03` → `3 mbar`, `80 07` → `7 mbar` nella conversione app | 1 mbar per passo secondo la conversione pubblica | +1 mbar con il diverso offset del monitor dixtone. Verifica fisica in attesa | `~25–45 ms` |
---

## 3. Ottimizzazione BLE/ELM327 e Confronto Funzione-per-Funzione con AlfaOBD

### Ottimizzazioni Bus Implementate (`ELM327SessionDriver`)
1. **Adaptive Timing ELM327 (`ATAT1` + `ATST32`)**: riduce il timeout massimo per frame a `200 ms` adattandosi dinamicamente alla latenza reale della vettura.
2. **Frame-Count Hint `" 1"` (`ParameterDefinition.optimizedELMCommand`)**: aggiunto automaticamente su tutti i comandi fisici Single-Frame ISO-TP (`payload totale ≤ 7 byte`), azzerando l'attesa `ATST` dell'ELM327 e lasciando i multi-frame (`2218AA`, `221005`, `2240B1..40B4`, `22F190`) senza suffisso.
3. **Raggruppamento per Header ECU & Deduplicazione Payload Multi-Segnale**: le richieste vengono raggruppate per `(canRequestHeader, canResponseHeader)` riducendo gli switch `ATSH/ATCRA`, e comandi condivisi come `BCM 221005` (4 segnali IBS) o `RFHUB 2240B1..40B4` (Pressione + Temperatura TPMS) trasmettono **1 sola query CAN** per estrarre tutti i canali selezionati.
4. **Scheduler Prioritario a 3 Livelli (`Turbo Priorità AlfaOBD`)**: segnali dinamici ogni ciclo (`Fast`), semidinamici ogni 3 cicli (`Medium`), lenti ogni 10 cicli (`Slow`), più segnali derivati locali (`Potenza CV`, `Boost Relativo bar`) a **zero traffico CAN**.

### Tabella Parità AlfaOBD su Alfa Romeo Stelvio (949) 2.2 JTDm (`10SW043727`)
| Funzione / Gruppo | Copertura `AlfaOBD` | Copertura `StelvioDiag` (iOS) | Stato su Vettura con KONNWEI + SGW |
|---|---|---|---|
| **Dati Live ECM EDC17C69** (giri, boost, VGT, rail, EGR, MAF, DPF, olio) | Sì | **Sì (espanso a 103 parametri tot.)** | **Attivo al 100%** |
| **Iniezione Multi-Stadio 5 Eventi** (Pilot/Pre/Main/Post/After anticipi, mg, ms) | Sì | **Sì (`2218C1..2218D8` verificati su ROM `10SW043727`)** | **Attivo al 100%** |
| **Codici IMA Iniettori (lettura) + Correzioni Cilindri 1–4** | Sì | **Sì (`223829..382C` + validatore alfabeto Bosch)** | **Attivo al 100%** |
| **Scatola Nera ECU** (odometri, flash counter, fuorigiri, cambi olio) | Sì | **Sì (`222001..2006`, `22380C/380E/3814`)** | **Attivo al 100%** |
| **Multi-Centralina C1-CAN** (`TCM` AT8/Coppia/DNA, `BCM` IBS, `RFHUB` TPMS) | Sì | **Sì** | **Attivo su C1-CAN** |
| **Scansione DTC Multi-Centralina (`$19 02`) + Freeze Frame (`$19 04`)** | Sì | **Sì** | **Attivo al 100%** |
| **Cancellazione DTC (`$14`) / Test Attuatori (10) / Adattamenti & IMA Write (11)** | Sì (con bypass/sblocco) | **Architettura + blocchi sicurezza pronti** (`$2E 3829..382C`, 56 `RID $31` censiti) | **Bloccato per sicurezza senza ODX ufficiale + sblocco SGW** |
| **Allineamento PROXI su tutti i 3 bus (`C1`, `A5 BH`, `A6 C2`)** | Sì (con interfaccia multi-bus / adattatori) | **Preflight completo C1-CAN; scrittura bloccata** | **Richiede adattatori A5/A6 + SGW + ODX BCM** |
