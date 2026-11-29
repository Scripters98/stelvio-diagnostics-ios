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
        public let latestOilPressureAttempt: SamplePoint?
        public let regenEvents: [String]
        public let pairedComparisons: [PairedSignalComparison]?
        public let verifiedDPFZero: KOEODPFZeroCalibration?
        public let postRegenCapture: DPFPostRegenCapture?
        public let latestDPF18AASample: SamplePoint?
        public let latestDPF18AAHistogram: DPF18AAHistogram?
        public let latestPowerContext: DiagnosticComparisonContext?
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
        - **Pressione e temperatura olio**. Il 2.2 JTDm ha un sensore sullo scambiatore. La ECU trasmette la pressione in bar nel CAN `0x4B2`; può applicare valori sostitutivi. I DID `22194D` e `22194F` espongono rispettivamente uno stato e il comando pompa. Per verificare la pressione fisica serve un manometro.
        - **Stati DPF e NSC**: nel frame CAN `0x5AE` i valori `1/2` indicano DPF LO/HI, mentre `3/4` indicano NSC De-NOx/De-SOx. Il DID `2218E5` restituisce un numero a 7 bit. La sua corrispondenza con il frame CAN resta da verificare.
        - **Allineamento Boost**: `221959` (obiettivo) e `22195A` (misurato MAP) sono entrambi in **mbar assoluti**, confrontati con barometrica `221956` (~1000 mbar s.l.m.).
        - **Istogramma 2218AA**. Sul firmware 10SW043727 i primi due byte riportano i minuti conteggiati e i dieci successivi le quote intere per classe. Il significato delle classi resta da identificare. Per ottenere la massa di fuliggine serve un DID differente.
        - **Pressione differenziale 2218E2**. Il firmware 10SW043727 conferma la sorgente e il formato a 2 byte. Per verificare la conversione in mbar serve il confronto con un manometro differenziale a portata comparabile.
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
            let minWarn = bc.oilLowLevelActive.map { $0 ? "attivo" : "spento" } ?? "-"
            let modeStr = bc.dpfRegenModeDescriptionIt ?? "-"
            out += "\n- **Istantanea C1-CAN (`0x4B2` / `0x5AE`)** · Pressione olio trasmessa `\(pStr)` · Temp. olio `\(tStr)` · Livello minimo olio `\(minWarn)` (`\(bc.rawFrame04B2Hex ?? "-")`) · Stato DPF/NSC `\(modeStr)` (`\(bc.rawFrame05AEHex ?? "-")`)"
        }
        if let sample = session.latestOilPressureAttempt {
            out += "\n" + ReportExporter.oilPressureLine(sample: sample)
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

        if !session.pairedComparisons.isEmpty {
            out += "\n### Provenienza dei confronti\n"
            for pair in session.pairedComparisons {
                out += "- \(pair.titleIt) · \(pair.summaryWithContextIt)\n"
            }
        }
        if let zero = session.koeoDPFZero, zero.hasVerifiedEngineOff {
            for observation in zero.observations ?? [] {
                out += "\n- Zero ΔP KOEO · \(observation.summaryIt)"
            }
        }
        if let context = session.samples.last(where: { $0.parameterId == "calc_power_cv" })?.comparisonContext {
            out += "\n- Ultimo calcolo potenza · \(context.summaryIt)"
        }
        if let capture = session.postRegenCapture {
            out += "\n- \(capture.summaryIt)"
        }
        if let sample = session.latestDPF18AASample {
            out += "\n" + ReportExporter.latestDPF18AALine(sample: sample, readECUSoftwareNumber: cal.readECUSoftwareNumber)
        }

        out += "\n## 7. Statistiche Parametri Validati (`Natura / Stato / KOEO / Min / Media / P95 / Max / Ultimo`)\n"
        let grouped = Dictionary(grouping: session.samples, by: \.parameterId)
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById, koeoZero: session.koeoDPFZero)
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
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById, koeoZero: session.koeoDPFZero)
        let cal = session.calibrationVerification ?? CalibrationIdentityResolver.resolve(
            selectedVariantId: session.variantId,
            ecuIdentities: session.ecuIdentities,
            flightRecorder: session.flightRecorder
        )
        let latestDPF18AA = session.latestDPF18AASample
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
                "Il sensore olio del 2.2 JTDm è sullo scambiatore. CAN 0x4B2 trasporta pressione e temperatura ECU. 22194D è uno stato e 22194F il comando pompa.",
                "Broadcast C1-CAN 0x5AE distingue rigenerazione DPF (1/2) da purga NSC (3/4). 2218E5 è uno stato UDS numerico di 7 bit con mappa da verificare.",
                "Sul 10SW043727 2218AA restituisce minuti conteggiati e dieci quote percentuali per classe. La natura delle classi resta da identificare.",
                "La conversione di 2218E2 in mbar richiede un confronto con manometro differenziale a portata comparabile.",
                "Boost 221959/22195A in mbar assoluti confrontati con barometrica 221956"
            ],
            busTiming: busTiming,
            healthReport: healthReport ?? session.healthReport,
            ecuIdentities: sanitizeIdentities(session.ecuIdentities, redact: redactPersonalData),
            dtcs: session.dtcs,
            imaRecords: session.imaRecords,
            flightRecorder: sanitizeFlightRecorder(session.flightRecorder, redact: redactPersonalData),
            c1BroadcastSnapshot: session.c1BroadcastSnapshot,
            latestOilPressureAttempt: session.latestOilPressureAttempt,
            regenEvents: session.regenEventsLog,
            pairedComparisons: session.pairedComparisons.filter { $0.context != nil },
            verifiedDPFZero: session.koeoDPFZero.flatMap { $0.hasVerifiedEngineOff ? $0 : nil },
            postRegenCapture: session.postRegenCapture,
            latestDPF18AASample: latestDPF18AA,
            latestDPF18AAHistogram: latestDPF18AA.flatMap {
                DPF18AAHistogram.decode(rawHex: $0.rawHex, readECUSoftwareNumber: cal.readECUSoftwareNumber)
            },
            latestPowerContext: session.samples.last(where: { $0.parameterId == "calc_power_cv" })?.comparisonContext,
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
        parametersById: [String: ParameterDefinition],
        koeoZero: KOEODPFZeroCalibration?
    ) -> [AIJSONPayload.ParameterSummary] {
        grouped.keys.sorted().map { paramId in
            let pts = (grouped[paramId] ?? []).sorted { $0.elapsedSec < $1.elapsedSec }
            let rawPayload = paramId == DPFDiagnosticSignals.payload18AA
            let isUDSStatus = paramId == DPFDiagnosticSignals.udsStatus18E5
            let vals = pts.compactMap { sample in
                paramId == "calc_power_cv" && sample.comparisonContext == nil ? nil : sample.value
            }
            let p = parametersById[paramId]
            let isOilPressure = paramId == OilPressureCAN.parameterId
            let sortedVals = rawPayload || isUDSStatus ? [] : vals.sorted()
            let p95 = sortedVals.isEmpty ? nil : sortedVals[min(sortedVals.count - 1, Int(Double(sortedVals.count) * 0.95))]
            let avg = sortedVals.isEmpty ? nil : (sortedVals.reduce(0, +) / Double(sortedVals.count))
            let koeo = paramId == "ecm_dpf_diff_pressure"
                ? koeoZero.flatMap { $0.hasVerifiedEngineOff ? $0.offsetMbar : nil }
                : nil
            return AIJSONPayload.ParameterSummary(
                id: paramId,
                nameIt: isOilPressure ? OilPressureCAN.nameIt : p?.nameIt ?? paramId,
                ecu: p?.ecu ?? "ECM",
                serviceAndDid: isOilPressure ? "CAN 0x4B2" : p.map { "$\($0.serviceHex) \($0.didOrPidHex)" } ?? "-",
                signalKind: isOilPressure ? "Broadcast ECU" : p?.signalKind.labelIt ?? "-",
                unit: isOilPressure ? OilPressureCAN.unit : p?.unit ?? "",
                sampleCount: vals.count,
                koeoValue: koeo,
                minValue: sortedVals.first,
                avgValue: avg,
                p95Value: p95,
                maxValue: sortedVals.last,
                lastValue: rawPayload ? nil : vals.last
            )
        }
    }

    private static func buildCompactTimeSeriesCSV(samples: [SamplePoint], maxRows: Int) -> String {
        let valid = samples.filter { $0.value != nil && ($0.parameterId != "calc_power_cv" || $0.comparisonContext != nil) }.sorted { $0.elapsedSec < $1.elapsedSec }
        let strideStep = max(1, (valid.count + maxRows - 1) / max(1, maxRows))
        var lines = ["t_s,param_id,val,raw_hex"]
        for idx in stride(from: 0, to: valid.count, by: strideStep) {
            let s = valid[idx]
            let value = s.parameterId == DPFDiagnosticSignals.payload18AA
                ? "" : (s.value.map { String(format: "%.3f", $0) } ?? "")
            lines.append(String(format: "%.2f,%@,%@,%@", s.elapsedSec, s.parameterId, value, s.rawHex))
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
