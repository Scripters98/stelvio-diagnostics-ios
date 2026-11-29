# Studio Architetturale e Catalogo Open-Source Piattaforma Giorgio (Alfa Romeo Stelvio 949 · 2.2 JTDm EDC17C69)

Documento di sintesi ingegneristica basato sull'analisi incrociata dei repository open-source dedicati alla piattaforma **Alfa Romeo Giorgio (Stelvio Tipo 949 / Giulia Tipo 952)**, della lista moduli ufficiale **MultiECUScan 5.5** e della calibrazione reale **Bosch EDC17C69 (`10SW043727` / `10SW021276`)**.

---

## 1. Fonti Open-Source Scaricate e Analizzate

1. **`gaucho1978/BACCAble`** — Firmware STM32 multi-bus (`C1`, `C2`, `BH`), tabelle UDS diesel/benzina (`uds_parameters.c`), decodifica pacchetti broadcast 11-bit (`processingStandardMessage.c`), gestione UDS multi-frame `$19 02` e `NRC 0x78` (`processingExtendedMessage.c`), emulazione ELM327 (`elm327.c`) e manuale tecnico completo.
2. **`dixtone/GiuliaAndStelvioDPFMonitor`** — Monitor dedicato DPF, olio, tagliandi IPC (`18DA60F1`), chiavi RFHUB (`18DAC7F1`) e TPMS single-frame (`2231D0..2231D3`) su ESP32 + ELM327 BLE / CAN diretto.
3. **`danardi78/Alfaromeo-Giulia-Stelvio-PIDs`** — Database `custompids.csv` / `custompids.csp` verificato su 2.2 JTDm (iniezione 5 stadi, DPF, VGT, EGR, Start&Stop, Cruise, IBS, luci, luminosità IPC).
4. **`ClaudeMarais/AlfaRomeoGiulia_DashboardInfo_ESP32-S3`** & **`anegrin/GiuliaTFT`** — Decodifica stati chiave BCM (`220131`), DNA (`0x384` / `220518`), marce e temperature su architettura Giorgio.
5. **`OBDb/Alfa-Romeo-Giulia` & `OBDb/Alfa-Romeo-Tonale`** — Struttura `signalsets/v3` (CC BY-SA 4.0) e convenzioni UDS 29-bit Stellantis.
6. **MultiECUScan 5.5 (`SupportedVehiclesList.aspx`) & Guide Tecniche `GiuliaTech`** — Topologia completa a 29 centraline per Stelvio 2.2 MultiJet 16V e mappatura byte configurazione PROXI.

---

## 2. Architettura a 3 Reti CAN su Stelvio (949) e Implicazioni per KONNWEI BLE 5.0

| Rete CAN | Pin Presa OBD-II | Velocità | Cavo Richiesto | Nodi Principali su Stelvio 949 | Accessibilità con KONNWEI BLE 5.0 |
| :--- | :---: | :---: | :--- | :--- | :--- |
| **C1-CAN** *(Powertrain High-Speed)* | **Pin 6 (H) / 14 (L)** | **500 kbps** | **Diretto (nessun cavo)** | `ECM` (`18DA10F1`), `TCM` ZF 8HP (`18DA18F1`), `BCM` (`18DA40F1`), `IPC` (`18DA60F1`), `AWD` Magna Q4 (`18DA1AF1`), `RFHUB` (`18DAC7F1`), `ESM` Leva ZF (`18DA1EF1`), `DASM` Radar (`18DA06F1`), `DCU` AdBlue E6d (`18DA01F1`) | **Completa in sola lettura** (`ATSP7` per UDS 29-bit; `ATSP6` per broadcast 11-bit). |
| **C2-CAN** *(Chassis & Safety High-Speed)* | **Pin 12 (H) / 13 (L)** | **500 kbps** | **Cavo A6 Grigio** | `ABS` Continental MK C1 (`18DA28F1`), `CDCM` Chassis Domain, `EPS` Sterzo ZF (`18DA2AF1`), `ORC` Airbag Bosch, `HALF` Telecamera corsia, `PAM` Parcheggio Bosch, `TVM`, `AFLS` | Non connessa elettricamente ai pin 6/14 senza adattatore fisico **A6 Grigio**. |
| **BH-CAN** *(Body / Comfort Low-Speed)* | **Pin 3 (H) / 11 (L)** | **125 kbps** | **Cavo A5 Blu** | `ETM` AlfaConnect (`18DA80F1`), `HVAC` Clima TRW, `PLGM` Portellone Brose, `BSM` Blind Spot Autoliv SX/DX, `CSWM`/`CRSM` Sedili Bitron, `TBM`, `ESEM` | Non connessa ai pin 6/14 e richiede **125 kbps** + adattatore **A5 Blu** (obbligatorio per propagare un PROXI completo). |

> **Regola critica multi-velocità (da `BACCAble/elm327.c`):** riconfigurare un transceiver a `125 kbps` mentre è collegato ai pin 6/14 (`C1-CAN` a `500 kbps`) genera *error frames* e manda il nodo in *bus-off*. Su pin 6/14 l'adattatore deve operare esclusivamente a **500 kbps** (`ATSP7` o `ATSP6`).

---

## 3. Scoperte Tecniche Implementate nel Programma

### 3.1 Pressione e Temperatura Olio sul 2.2 JTDm (`0x4B2`) e Stato Nativo DPF/NSC (`0x5AE`)
Il 2.2 JTDm ha un sensore di pressione e temperatura dopo lo scambiatore acqua/olio. Sul binario `10SW043727` il record del frame `0x4B2` è a offset `0x219244`. La tabella dei segnali include la sorgente pressione RAM `0xB0001522` nella voce `0x21AF74`. La catena da `0x3AD7AC` elabora l’ingresso del sensore e la routine da `0x3ADA94` può selezionare valori sostitutivi. `22194D` e `22194F` espongono lo stato pressione e il comando pompa. Le letture UDS benzina `22130A` e `221302` sono assenti dal catalogo DID del G142. [Stellantis, gestione lubrificazione, pp. 80–89](https://elearnediting.stellantis.com/eLearnSections/ContentPdf.aspx?Pdfid=952000120#page=88)

La centralina trasmette frame CAN standard a 11 bit sulla rete **C1-CAN (500 kbps)**. L’app li acquisisce dalla presa OBD quando l’adattatore vede il broadcast.
- **`0x4B2` (Lubrificazione motore):**
  - `Pressione olio (bar) = (((Byte0 & 0x01) << 7) | ((Byte1 >> 1) & 0x7F)) * 0.1`
  - `Temperatura olio (°C) = (((Byte2 & 0x3F) << 2) | ((Byte3 >> 6) & 0x03)) - 40`
  - `Livello minimo olio = (Byte0 & 0x02) != 0`, `Livello troppo alto = (Byte0 & 0x04) != 0`
  - Esempio con byte iniziali `06 32`. Il codice pressione è 25, quindi il valore trasmesso è 2,5 bar. I bit di livello restano separati. [dixtone, decodifica pressione](https://github.com/dixtone/GiuliaAndStelvioDPFMonitor/blob/2214237a03719d8721851451f9f43841db5aebea/src/myApplication.cpp#L514-L521) · [BACCAble, mappa del frame](https://github.com/gaucho1978/BACCAble/blob/495d72a6e00bc57eb1a6eeebb835b53f158a4cf6/firmware/ledsStripController/Core/Src/processingStandardMessage.c#L543-L558)
- **`0x5AE` (Stato rigenerazione ECM verso IPC, 1 Hz)**
  - `DPF sporco = (Byte4 & 0x04) != 0`
  - `Modalità rigenerazione = (Byte5 >> 2) & 0x07`
    - `0`: Nessuna rigenerazione attiva
    - `1`: `DPF LO` (rigenerazione DPF bassa intensità)
    - `2`: `DPF HI` (rigenerazione DPF ordinaria alta temperatura)
    - `3`: `NSC De-NOx` (spurgo ossidi d'azoto catalizzatore **NSC Euro 6b**)
    - `4`: `NSC De-SOx` (desolfatazione termica catalizzatore **NSC Euro 6b**)
    - `5`: `SCR HeatUp` (riscaldamento SCR su Euro 6d)
- **DID `2218E5`**. Nel firmware 10SW043727 il valore è `RAM[0xB0003989] & 0x7F`. La corrispondenza con gli stati CAN `0x5AE` richiede una cattura simultanea.

In **Misure → Leggi pressione olio** l’app apre finestre passive da circa un secondo, ripristina UDS e legge `010C` per presentare i giri vicini nel tempo. Il timestamp indica la fine della finestra di ascolto. La registrazione conserva pressione, grezzo e contesto motore. Un frame mancante ha valore assente. Uno zero ricevuto a motore acceso va verificato al manometro. La community ha riportato sul MY2023 un caso di zero sul monitor con pressione visualizzata dal quadro. La causa resta aperta. [BACCAble, issue 41](https://github.com/gaucho1978/BACCAble/issues/41)

### 3.2 Filtro Stato DTC `$19 02` su Body Computer (`18DA40F1`) e Gestione `NRC 0x78`
- **Prevenzione flood 539 byte sul BCM:** interrogando `18DA40F1` con `19 02 FF` o `19 02 AF`, il Body Computer Marelli 949 restituisce fino a **134 record (539 byte)** di cui oltre 130 con solo bit `0x40`/`0x50` (`testNotCompleted`), saturando il buffer seriale degli adattatori ELM327 BLE. Il driver ora interroga con maschera **`19 02 0D`** (`testFailed | pendingDTC | confirmedDTC`) e `DTCDecoder` scarta qualunque record privo di bit di guasto reali (`(status & 0x2F) == 0`), conservando inoltre il **Failure Type Byte** ISO 14229 (es. `P244B-00`, `B10AA-4A`).
- **Gestione `7F <SID> 78` (`ResponsePending`):** se una centralina risponde temporaneamente `7F 19 78` o `7F 22 78` seguito dalla risposta positiva `59 …` o `62 …`, `ISOTPReassembler` scarta il frame transitorio `0x78` e consegna il payload definitivo.

### 3.3 Coesistenza RFHUB (`18DAC7F1`) con Immobilizer CAN Aftermarket
Se sulla vettura è installato un modulo immobilizer CAN (es. BACCAble con funzione antifurto attiva), l'invio a motore spento di sessioni diagnostiche (`$10`, `$27`, `$3E`, `$2E`) verso `18DAC7F1` fa scattare il reset dell'RFHUB e il *panic alarm*. Il nostro tool usa esclusivamente letture `$22` in sola lettura e include un controllo opzionale per saltare l'audit chiavi RFHUB (`220102` / `2240A4`) a motore spento in presenza di antifurto CAN.

### 3.4 Mappa Byte Configurazione PROXI Giorgio (949/952 — Analisi in Sola Lettura)

| Byte MES (1-based) | Bit / Valori Esadecimali | Funzione Veicolo | Avvertenze Tecniche e Post-Intervento |
| :---: | :--- | :--- | :--- |
| **Byte 58** | `bit 1` (`0`=Off, `1`=On) | Apertura/chiusura comfort cristalli da telecomando | Richiede allineamento PROXI completo (A5 + A6). |
| **Byte 63** | `bit 0..3` (`0x03`=80Ah Diesel, `0x0B`=H8 AGM) | Tipo batteria sensore IBS | Appreso anche automaticamente dopo reset IBS. |
| **Byte 88** | `0xAC`/`0xA8` OEM · `0xCC` Race · `0xEC` Sport | Selettore DNA / Race Mode | Richiede CDCM ≥ SW 501, calibrazione ABS MK C1 (angolo sterzo, accelerometri, pressione con cavo A6) e imposta mappa pedale ECM fissa su `N`. |
| **Byte 115** | `0x14` Singolo USB · `0x15` Doppio USB / CarPlay | Configurazione Media Hub / CarPlay & Android Auto | Da abbinare ai byte ETM dedicati sulle pre-MY18. |
| **Byte 126** | `bit 5` (`0`=Attivo, `1`=Disattivo) | Colpo tergi extra (*After-Wipe*) dopo lavavetro | Logica invertita (`0` abilita). |
| **Byte 156** | `bit 4` (`0`=Logica EU, `1`=Logica NAFTA) | Logica Palette Cambio ZF 8HP (`[+]` → D, `[+]+[-]` → N) | Modificare **solo il bit 4** (es. `0x50 → 0x40`, `0x55 → 0x45`) senza sovrascrivere il nibble basso! |
| **Byte 166** | `bit 2` (`1`=Abilitato) | Highway Assist System (`HAS` / `TJA`, MY20+) | Richiede radar DASM, telecamera HALF, volante capacitivo e navigatore attivo. |
