import Foundation

/// Esportatore ad alta densità informativa in formato standard `llms.txt` / `llms-ctx.md` e JSON strutturato
/// per consentire a qualsiasi AI (ChatGPT, Claude, Gemini, LLM locali) di analizzare l'intera sessione senza allucinazioni fisiche.
public enum LLMDiagnosticExporter {
    public struct AIJSONPayload: Codable, Sendable {
        public struct ParameterSummary: Codable, Sendable {
            public let id: String
            public let nameIt: String
            public let ecu: String
            public let serviceAndDid: String
            public let signalKind: String
            public let unit: String
            public let sampleCount: Int
            public let koeoValue: Double?
            public let minValue: Double?
            public let avgValue: Double?
            public let p95Value: Double?
            public let maxValue: Double?
            public let lastValue: Double?
        }

        public let schema: String
        public let exportedAtISO8601: String
        public let sessionTitle: String
        public let isExampleReplay: Bool
        public let vehicleModel: String
        public let variantId: String
        public let redactedVIN: String
        public let adapterLabel: String
        public let firmwareConstraints: [String]
        public let busTiming: OBDBusTimingSnapshot?
        public let healthReport: VehicleHealthReport?
        public let ecuIdentities: [ECUIdentity]
        public let dtcs: [DTCRecord]
        public let imaRecords: [InjectorIMARecord]
        public let flightRecorder: ECUFlightRecorderSnapshot?
        public let c1BroadcastSnapshot: C1CANBroadcastSnapshot?
        public let regenEvents: [String]
        public let markers: [ReplayMarker]
        public let parameterSummaries: [ParameterSummary]
        public let timeSeriesCSVCompact: String
    }

    /// Genera un documento Markdown auto-contenuto in formato `llms.txt` / `llms-ctx.md` pronto per essere incollato o allegato a un'AI.
    public static func exportLLMsContextMarkdown(
        session: RecordedSession,
        parametersById: [String: ParameterDefinition],
        busTiming: OBDBusTimingSnapshot? = nil,
        healthReport: VehicleHealthReport? = nil,
        redactPersonalData: Bool = true
    ) -> String {
        let vinOut = redactPersonalData ? ReportExporter.redactVIN(session.vin) : session.vin
        let adapterOut = redactPersonalData ? "Adattatore OBD BLE (ID oscurato per privacy)" : session.adapterName
        let isoFmt = ISO8601DateFormatter()
        let effectiveHealth = healthReport ?? session.healthReport
        let cal = session.calibrationVerification ?? CalibrationIdentityResolver.resolve(
            selectedVariantId: session.variantId,
            ecuIdentities: session.ecuIdentities,
            flightRecorder: session.flightRecorder
        )

        var out = """
        # Stelvio Diagnostica — Contesto Diagnostico AI (`llms.txt`)

        > Sessione diagnostica strutturata da **Alfa Romeo Stelvio (949)** (`\(session.variantId)`) con centralina motore **Bosch EDC17C69**. Tutti i segnali distinguono esplicitamente valore misurato da sensore, stima ECU, obiettivo comandato, calcolo app e dato assente.

        ## 1. Identità Sessione, Profilo Selezionato & Identità SW Letta
        - **Titolo**: \(session.titleIt)
        - **Modalità Acquisizione**: \(session.isExampleReplay ? "REPLAY OFFLINE DI ESEMPIO (NON dati live su strada)" : "Acquisizione Live da presa OBD-II")
        - **Data Export**: `\(isoFmt.string(from: Date()))`
        - **Veicolo**: \(session.vehicleModel)
        - **Profilo veicolo selezionato**: `\(cal.selectedProfileVariantId)`
        - **Identità software ECU effettivamente letta**: `\(cal.readECUSoftwareNumber ?? "Non letta")` (`\(cal.isIdentityVerified ? "verificata" : "non verificata")`)
        - **VIN**: `\(vinOut)`
        - **Interfaccia**: \(adapterOut)
        """

        if let timing = busTiming {
            out += "\n- **Bus OBD/CAN**: Profilo `\(timing.profile.rawValue)` · `ATST \(timing.currentATSTHex)` (\(timing.currentATSTMs) ms) · EWMA `\(String(format: "%.0f", timing.ewmaLatencyMs)) ms` · P95 `\(String(format: "%.0f", timing.p95LatencyMs)) ms` · Bus lento rilevato: `\(timing.isSlowBusDetected ? "Sì" : "No")`"
        }

        out += """

        \n## 2. Vincoli Hardware/Firmware Specifici (Anti-Allucinazione AI)
        - **Variante `10SW021276` (`G141_V3`) / `10SW043727` (`G142_V1`)**: motorizzazione **2.2 JTDm 210 CV Q4 Euro 6b con NSC + DPF**, **SENZA AdBlue/SCR**. Non suggerire controlli su iniettore urea o serbatoio AdBlue se la variante è `e6b` (il modulo DCU Continental `18DA01F1` è presente solo sulle Euro 6d).
        - **Pressione e Temperatura Olio**: via UDS `$22` questa variante espone pressostato bistadio (`22194D`) e solenoide pompa variabile (`22194F`, mentre `22130A`/`221302` sono esclusivi del 2.0T Multiair benzina); tuttavia su broadcast C1-CAN 11-bit (`0x4B2` sui pin 6/14 a 500 kbps) la centralina pubblica pressione olio in bar e temperatura olio in °C quando viene eseguita la lettura passiva.
        - **Stati Rigenerazione DPF & Purga NSC Euro 6b**: sul frame C1-CAN `0x5AE` (e DID candidato `2218E5`) i valori `3 = NSC De-NOx` e `4 = NSC De-SOx` indicano purghe termiche del catalizzatore accumulo NOx Euro 6b, da non confondere con rigenerazioni antiparticolato fallite (`1 = DPF LO`, `2 = DPF HI`).
        - **Allineamento Boost**: `221959` (obiettivo) e `22195A` (misurato MAP) sono entrambi in **mbar assoluti**, confrontati con barometrica `221956` (~1000 mbar s.l.m.).
        - **Logica DPF `10SW043727` (`G142_V1`)**: residuo fisiologico a fine rigenerazione pari a `3.5–4.9 g` (~20%, `PFltLd_mSotResi_CUR`); il ramo `PFltLd_swtFlwRstnRgn_C = 1` può innescare rigenerazioni brevi (~3 min) se il `ΔP 2218E2` ha deriva KOEO (`> 2 mbar`) o se è stato eseguito un reset *Sostituzione DPF* (`223806`) su filtro usato.
        - **Sicurezza**: in presenza di dati normali senza DTC né scostamenti, segnalare esplicitamente che la sola diagnosi OBD non basta e indicare prove fisiche indipendenti.

        ## 3. Centraline Identificate & Scatola Nera ECU
        """

        if session.ecuIdentities.isEmpty {
            out += "\n- Identità ECU non letta in questa sessione."
        } else {
            for id in session.ecuIdentities {
                out += "\n- **\(id.ecu)** (`\(id.protocolDescription)`): Bosch HW `\(id.boschHw ?? "-")` · FCA HW `\(id.fcaHw ?? "-")` · SW `\(id.swNumber ?? "-")` · CAL `\(id.calNumber ?? "-")` · Boot `\(id.bootSoftware ?? "-")`"
            }
        }
        if let fr = session.flightRecorder {
            out += "\n- **Scatola Nera EDC17C69**: Odometro ECU `\(fr.ecuOdometerKm.map { String(format: "%.1f km", $0) } ?? "-")` · Ultima Flash `\(fr.lastProgrammingOdometerKm.map { String(format: "%.1f km", $0) } ?? "-")` · N° Programmazioni `\(fr.programmingCounter.map(String.init) ?? "-")` · Fuorigiri `\(fr.overRevCounter.map(String.init) ?? "-")` (max `\(fr.maxRecordedRPM.map { "\($0) rpm" } ?? "-")`) · Tagliandi Olio `\(fr.oilChangesCount.map(String.init) ?? "-")` (ultimo `\(fr.lastOilChangeKm.map { String(format: "%.1f km", $0) } ?? "-")`)"
            if let ipc = fr.ipcServiceHistory {
                out += "\n- **Storico Service IPC (`18DA60F1`)**: Ultimo service `\(ipc.lastServiceDateFormatted ?? "-")` · Totale service `\(ipc.totalServicesCount.map(String.init) ?? "-")` · Km residui `\(ipc.kmRemainingToNextService.map { String(format: "%.0f km", $0) } ?? "-")` · Giorni residui `\(ipc.daysRemainingToNextService.map { "\($0) gg" } ?? "-")`"
            }
            if let rf = fr.rfhubSecurityAudit {
                out += "\n- **Audit Sicurezza RFHUB (`18DAC7F1`)**: Chiavi memorizzate `\(rf.programmedKeysCount.map(String.init) ?? "-")` (slot ultima `\(rf.lastUsedKeySlot.map(String.init) ?? "-")`) · Radiocomandi `\(rf.programmedRemotesCount.map(String.init) ?? "-")`"
                if let warn = rf.securityWarningIt {
                    out += " — **\(warn)**"
                }
            }
        }
        if let bc = session.c1BroadcastSnapshot {
            let pStr = bc.oilPressureBar.map { String(format: "%.1f bar", $0) } ?? "-"
            let tStr = bc.oilTemperatureC.map { String(format: "%.0f °C", $0) } ?? "-"
            let minWarn = bc.oilMinWarningActive.map { $0 ? "ATTIVA" : "spenta" } ?? "-"
            let modeStr = bc.dpfRegenModeDescriptionIt ?? "-"
            out += "\n- **Broadcast C1-CAN 11-bit (`0x4B2` / `0x5AE`)**: Pressione Olio `\(pStr)` · Temp. Olio `\(tStr)` · Spia Min Olio `\(minWarn)` (`\(bc.rawFrame04B2Hex ?? "-")`) · Stato DPF/NSC `\(modeStr)` (`\(bc.rawFrame05AEHex ?? "-")`)"
        }

        if !session.imaRecords.isEmpty {
            out += "\n\n## 4. Codici IMA Iniettori Bosch (`$22 3829..382C`)\n"
            for r in session.imaRecords {
                let corrStr = r.liveCorrectionMm3.map { String(format: " · Corr. live `%+.2f mm³/str`", $0) } ?? ""
                out += "- Cilindro \(r.cylinder) (`22\(r.didHex)`): `\(r.imaCodeASCII)` (\(r.isValidBoschFormat ? "formato valido" : r.validationNoteIt))\(corrStr)\n"
            }
        }

        out += "\n## 5. Codici Guasto (DTC) & Freeze Frame\n"
        if session.dtcs.isEmpty {
            out += "- 0 DTC memorizzati o pendenti.\n"
        } else {
            for d in session.dtcs {
                out += "- **\(d.displayCodeWithFTB)** [\(d.ecu) · \(d.serviceOrigin) · `0x\(d.statusByteHex)`]: \(d.titleIt) — *\(d.flags.summaryIt)*\n"
                for ff in d.freezeFrame {
                    out += "  - Freeze Frame: \(ff.labelIt) = `\(ff.valueFormatted)`\n"
                }
            }
        }

        if let hr = effectiveHealth {
            out += "\n## 6. Pagella Copertura Reale & Sottosistemi (`\(hr.overallScore)/100`)\n"
            out += "- **\(hr.dtcSummaryIt)**\n"
            out += "- \(hr.headlineIt)\n"
            for sub in hr.subsystems {
                let dtcTxt = sub.detectedDTCs.isEmpty ? "DTC: nessuno" : "DTC: \(sub.detectedDTCs.joined(separator: ", "))"
                out += "- **\(sub.nameIt)** [\(sub.status.rawValue) · \(dtcTxt)]: \(sub.summaryIt) (`\(sub.dataAvailabilityIt)` · `\(sub.measuredSignalsIt)` · `\(sub.ecuEstimatedSignalsIt)`)\n"
            }
        }

        out += "\n## 7. Statistiche Parametri Validati (`Natura / Stato / KOEO / Min / Media / P95 / Max / Ultimo`)\n"
        let grouped = Dictionary(grouping: session.samples, by: \.parameterId)
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById)
        out += "| Parametro | ECU | Servizio | Natura | Stato Dato | KOEO | Min | Media | P95 | Max | Ultimo | Unità |\n"
        out += "|---|---|---|---|---|---:|---:|---:|---:|---:|---:|---|\n"
        for s in summaries {
            let stateLabel = s.sampleCount > 0 ? s.signalKind : "Dato assente"
            out += "| \(s.nameIt) | \(s.ecu) | `\(s.serviceAndDid)` | \(s.signalKind) | \(stateLabel) | \(fmtOpt(s.koeoValue)) | \(fmtOpt(s.minValue)) | \(fmtOpt(s.avgValue)) | \(fmtOpt(s.p95Value)) | \(fmtOpt(s.maxValue)) | \(fmtOpt(s.lastValue)) | \(s.unit) |\n"
        }

        if !session.markers.isEmpty || !session.regenEvents.isEmpty || !session.regenEventsLog.isEmpty {
            out += "\n## 8. Eventi Rigenerazione DPF & Marcatori Operatore\n"
            for ev in session.regenEvents {
                out += "- [DPF Event] \(ev.formattedExportSummaryIt)\n"
            }
            if session.regenEvents.isEmpty {
                for ev in session.regenEventsLog {
                    out += "- [DPF Event] \(ev)\n"
                }
            }
            for m in session.markers {
                out += String(format: "- `t=%.1fs` — %@\n", m.timestampOffsetSec, m.label)
            }
        }

        let compactTS = buildCompactTimeSeriesCSV(samples: session.samples, maxRows: 120)
        out += "\n## 9. Serie Temporale Compatta (`CSV`, fino a 120 punti chiave)\n```csv\n\(compactTS)```\n"

        out += """

        ## 10. Richiesta Suggerita per Analisi AI
        > Analizza esclusivamente i dati sopra riportati rispettando i vincoli della centralina `EDC17C69` (`\(session.variantId)`):
        > 1. Correlazioni tra `Turbo Obiettivo vs Misurato`, `Rail Obiettivo vs Misurato`, `MAF Obiettivo vs Misurato`, `EGR`, `ΔP DPF` e stadi iniezione.
        > 2. Ipotesi diagnostiche ordinate dalla più probabile alla meno probabile, citando gli esatti valori numerici e DID letti.
        > 3. Quali **prove fisiche indipendenti** eseguire sull'auto prima di sostituire qualsiasi componente.
        """
        return out
    }

    /// Esporta lo stesso contesto in JSON compatto `application/json` per tool/API AI.
    public static func exportStructuredAIJSON(
        session: RecordedSession,
        parametersById: [String: ParameterDefinition],
        busTiming: OBDBusTimingSnapshot? = nil,
        healthReport: VehicleHealthReport? = nil,
        redactPersonalData: Bool = true
    ) -> String {
        let grouped = Dictionary(grouping: session.samples, by: \.parameterId)
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById)
        let payload = AIJSONPayload(
            schema: "stelvio.diag.llms-context.v1",
            exportedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            sessionTitle: session.titleIt,
            isExampleReplay: session.isExampleReplay,
            vehicleModel: session.vehicleModel,
            variantId: session.variantId,
            redactedVIN: redactPersonalData ? ReportExporter.redactVIN(session.vin) : session.vin,
            adapterLabel: redactPersonalData ? "Adattatore OBD BLE (oscurato)" : session.adapterName,
            firmwareConstraints: [
                "Bosch EDC17C69 Alfa Romeo Stelvio 2.2 JTDm 210CV Q4",
                "Variante Euro 6b NSC priva di sistema AdBlue/SCR (DCU 18DA01F1 solo su Euro 6d)",
                "Via UDS $22 solo switch olio 22194D e stadio pompa 22194F; pressione/temperatura olio reali disponibili da broadcast passivo C1-CAN 0x4B2",
                "Broadcast C1-CAN 0x5AE distingue rigenerazione DPF (1/2) da purga NSC Euro 6b De-NOx (3) e De-SOx (4)",
                "Boost 221959/22195A in mbar assoluti confrontati con barometrica 221956"
            ],
            busTiming: busTiming,
            healthReport: healthReport ?? session.healthReport,
            ecuIdentities: sanitizeIdentities(session.ecuIdentities, redact: redactPersonalData),
            dtcs: session.dtcs,
            imaRecords: session.imaRecords,
            flightRecorder: sanitizeFlightRecorder(session.flightRecorder, redact: redactPersonalData),
            c1BroadcastSnapshot: session.c1BroadcastSnapshot,
            regenEvents: session.regenEventsLog,
            markers: session.markers,
            parameterSummaries: summaries,
            timeSeriesCSVCompact: buildCompactTimeSeriesCSV(samples: session.samples, maxRows: 120)
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(payload), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private static func buildSummaries(
        grouped: [String: [SamplePoint]],
        parametersById: [String: ParameterDefinition]
    ) -> [AIJSONPayload.ParameterSummary] {
        grouped.keys.sorted().map { paramId in
            let pts = (grouped[paramId] ?? []).sorted { $0.elapsedSec < $1.elapsedSec }
            let vals = pts.compactMap(\.value)
            let p = parametersById[paramId]
            let sortedVals = vals.sorted()
            let p95 = sortedVals.isEmpty ? nil : sortedVals[min(sortedVals.count - 1, Int(Double(sortedVals.count) * 0.95))]
            let avg = vals.isEmpty ? nil : (vals.reduce(0, +) / Double(vals.count))
            let koeo = pts.first(where: { $0.elapsedSec <= 0.5 && $0.value != nil })?.value
            return AIJSONPayload.ParameterSummary(
                id: paramId,
                nameIt: p?.nameIt ?? paramId,
                ecu: p?.ecu ?? "ECM",
                serviceAndDid: p.map { "$\($0.serviceHex) \($0.didOrPidHex)" } ?? "-",
                signalKind: p?.signalKind.labelIt ?? "-",
                unit: p?.unit ?? "",
                sampleCount: vals.count,
                koeoValue: koeo,
                minValue: sortedVals.first,
                avgValue: avg,
                p95Value: p95,
                maxValue: sortedVals.last,
                lastValue: vals.last
            )
        }
    }

    private static func buildCompactTimeSeriesCSV(samples: [SamplePoint], maxRows: Int) -> String {
        let valid = samples.filter { $0.value != nil }.sorted { $0.elapsedSec < $1.elapsedSec }
        let strideStep = max(1, (valid.count + maxRows - 1) / max(1, maxRows))
        var lines = ["t_s,param_id,val,raw_hex"]
        for idx in stride(from: 0, to: valid.count, by: strideStep) {
            let s = valid[idx]
            if let v = s.value {
                lines.append(String(format: "%.2f,%@,%.3f,%@", s.elapsedSec, s.parameterId, v, s.rawHex))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func fmtOpt(_ v: Double?) -> String {
        guard let v else { return "-" }
        return String(format: "%.2f", v)
    }

    private static func sanitizeIdentities(_ ids: [ECUIdentity], redact: Bool) -> [ECUIdentity] {
        guard redact else { return ids }
        return ids.map {
            ECUIdentity(
                ecu: $0.ecu,
                protocolDescription: $0.protocolDescription,
                vin: $0.vin.map { ReportExporter.redactVIN($0) },
                boschHw: $0.boschHw,
                fcaHw: $0.fcaHw,
                swNumber: $0.swNumber,
                calNumber: $0.calNumber,
                bootSoftware: $0.bootSoftware,
                notesIt: $0.notesIt
            )
        }
    }

    private static func sanitizeFlightRecorder(_ fr: ECUFlightRecorderSnapshot?, redact: Bool) -> ECUFlightRecorderSnapshot? {
        guard let fr, redact else { return fr }
        return ECUFlightRecorderSnapshot(
            capturedAt: fr.capturedAt,
            vin: fr.vin.map { ReportExporter.redactVIN($0) },
            fcaHardwareNumber: fr.fcaHardwareNumber,
            boschHardwareNumber: fr.boschHardwareNumber,
            activeSoftwareNumber: fr.activeSoftwareNumber,
            flashSoftwareNumber: fr.flashSoftwareNumber,
            fcaDrawingOrAssembly: fr.fcaDrawingOrAssembly,
            ecuSerialNumber: fr.ecuSerialNumber.map { _ in "***OSCURATO***" },
            ecuOdometerKm: fr.ecuOdometerKm,
            ecuOdometerHighResKm: fr.ecuOdometerHighResKm,
            lastProgrammingOdometerKm: fr.lastProgrammingOdometerKm,
            programmingCounter: fr.programmingCounter,
            overRevCounter: fr.overRevCounter,
            maxRecordedRPM: fr.maxRecordedRPM,
            overRevTimeSec: fr.overRevTimeSec,
            oilChangesCount: fr.oilChangesCount,
            lastOilChangeKm: fr.lastOilChangeKm,
            ignitionTotalHours: fr.ignitionTotalHours,
            ipcServiceHistory: fr.ipcServiceHistory,
            rfhubSecurityAudit: fr.rfhubSecurityAudit
        )
    }
}
