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
| `ecm_dpf_diff_pressure` | Pressione differenziale DPF | ECM (`18DA10F1`) | `$22 18E2` | 2B sint BE | `raw * 1.0` | `mbar` | Sensore ΔP scarico | Manometro differenziale esterno + ispezione condensa/tubi |
| `ecm_dpf_clogging_pct` | Percentuale intasamento DPF | ECM (`18DA10F1`) | `$22 18E4` | 2B uint BE | `raw * 1000 / 65535` | `%` | **Stima ECU** | Dipende da ramo modello + ramo ΔP |
| `ecm_dpf_soot_grams` | Fuliggine stimata DPF | ECM (`18DA10F1`) | `$22 18AA` | 12B multi-frame (`byte 0..1`) | `raw * 0.1` | `g` | **Stima ECU** | Peso/lavaggio fisico DPF a banco per massa ceneri |
| `ecm_dpf_regen_progress` | Avanzamento rigenerazione DPF | ECM (`18DA10F1`) | `$22 380B` | 2B uint BE | `raw * 100 / 65535` | `%` | Stato ECU | — |
| `ecm_dpf_km_since_regen` | Distanza da ultima rigenerazione | ECM (`18DA10F1`) | `$22 3807` | 3B uint BE | `raw * 0.1` | `km` | Contatore ECU | — |
| `ecm_dpf_km_replacement` | Distanza da ultima sostituzione DPF | ECM (`18DA10F1`) | `$22 3806` | 2B uint BE | `raw * 10` | `km` | Contatore EEPROM | Se azzerato su DPF usato spiega falsi intasamenti |
| `ecm_oil_pressure_switch` | Switch pressione olio | ECM (`18DA10F1`) | `$22 194D` | 1B uint | `raw` | `stato` | Switch binario olio | **Manometro meccanico obbligatorio** (no sensore lineare su E6b) |
| `ecm_oil_pump_stage` | Stadio pompa olio variabile | ECM (`18DA10F1`) | `$22 194F` | 1B uint | `raw` | `stadio` | Comando solenoide | Manometro meccanico olio a freddo e a 100 °C |

---

## 2. Confronto con Strumento di Riferimento (Modalità Replay su Frame Noti)

> **Nota onesta sullo stato della prova**: Questo confronto è stato verificato sui **frame UDS/OBD di riferimento in Replay** contro le definizioni **Launch X431 / MultiECUScan 5.5 / SAE J1979**. Il confronto live su strada con iPhone + KONNWEI BLE + Launch X431 affiancati sullo stesso esemplare di Stelvio richiede l'esecuzione sulla vettura fisica.

| Parametro | Unità Strumento Riferimento | Unità App | Valore Frame Nota (Es. 1 KOEO / Minimo) | Tolleranza Motivata | Scostamento Osservato (Replay) | Tempo Acquisizione Atteso |
|---|---|---|---|---|---|---|
| Regime motore (`221000`) | `giri/min` | `giri/min` | `850.0` (`0x0D48`) | `± 0.25 rpm` (risoluzione 1 LSB) | `0.00 rpm` | `~25–45 ms` / campione (22–40 Hz su 1 canale BLE 5.0; ~3–5 Hz con 8 canali attivi) |
| T. Liquido (`221003`) | `°C` | `°C` | `84.0` (`0x1838`) | `± 0.1 °C` (step `0.02 °C`, arrotondamento strumento `0.1/1 °C`) | `0.00 °C` | `~25–45 ms` |
| Boost Misurato (`22195A`) | `mbar` / `bar` | `mbar abs` (`bar rel` allineato) | `1000 mbar abs` / `0.00 bar rel` (`0x83E8`) | `± 2 mbar` (pressione barometrica letta da `221956`, evitando assunzione fissa `1000 mbar`) | `0.00 mbar` rispetto a `P_atm = 1000 mbar` | `~25–45 ms` |
| Pressione Rail (`221947`) | `bar` | `bar` | `320.0 bar` (`0x1900`) | `± 0.05 bar` (`1 LSB`) | `0.00 bar` | `~25–45 ms` |
| Correzione Iniettore 2 (`223801`) | `mm³/ciclo` | `mm³/ciclo` | `-0.35` (`0xFFDD`) | `± 0.01 mm³/ciclo` | `0.00 mm³/ciclo` | `~25–45 ms` |
| ΔP DPF (`2218E2`) | `mbar` (`hPa`) | `mbar` | `13 mbar` KOEO (`0x000D`), `24 mbar` minimo (`0x0018`) | `± 1 mbar` (Int16 per gestire valori negativi `-1..-5 mbar`) | `0.0 mbar` (`custompids.csv` tronco a 1 byte `B` divergente sopra 127 mbar; corretto in app a 2B Int16) | `~25–45 ms` |
| Fuliggine stimata (`2218AA`) | `g` | `g` | `10.0 g` (`0x0064` a `0.1 g/LSB`) | `± 0.1 g` (risposta 12 byte ISO-TP multi-frame: richiede verifica scala su vettura `x0.1` vs `x1` se Launch mostra interi) | Da confermare sul veicolo su 1 letta comparata con Launch X431 | `~60–90 ms` (2–3 frame ISO-TP) |
