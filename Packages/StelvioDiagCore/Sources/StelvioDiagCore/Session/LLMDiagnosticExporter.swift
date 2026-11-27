import Foundation

/// Esportatore ad alta densità informativa in formato standard `llms.txt` / `llms-ctx.md` e JSON strutturato
/// per consentire a qualsiasi AI (ChatGPT, Claude, Gemini, LLM locali) di analizzare l'intera sessione senza allucinazioni fisiche.
public enum LLMDiagnosticExporter {
    private static let reviewedSamplesNote = "Campioni verificati sui byte salvati. Eventi e stime locali provengono dalla build di acquisizione."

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
        public let sampleReviewNote: String?
        public let busTiming: OBDBusTimingSnapshot?
        public let healthReport: VehicleHealthReport?
        public let ecuIdentities: [ECUIdentity]
        public let dtcs: [DTCRecord]
        public let imaRecords: [InjectorIMARecord]
        public let flightRecorder: ECUFlightRecorderSnapshot?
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
        let samples = ReportExporter.samplesForExport(session: session, parametersById: parametersById)
        let recoveredSession = samples != session.samples
        let effectiveHealth = recoveredSession ? nil : healthReport ?? session.healthReport

        var out = """
        # Stelvio Diagnostica — Contesto Diagnostico AI (`llms.txt`)

        > Sessione diagnostica strutturata da **Alfa Romeo Stelvio (949)** (`\(session.variantId)`) con centralina motore **Bosch EDC17C69**. Tutti i segnali sono già convertiti in unità fisiche con origine dichiarata (sensore, obiettivo comandato, stima ECU o calcolo locale).

        ## 1. Identità Sessione & Veicolo
        - **Titolo**: \(session.titleIt)
        - **Modalità Acquisizione**: \(session.isExampleReplay ? "REPLAY OFFLINE DI ESEMPIO (NON dati live su strada)" : "Acquisizione Live da presa OBD-II")
        - **Data Export**: `\(isoFmt.string(from: Date()))`
        - **Veicolo**: \(session.vehicleModel) (`\(session.variantId)`)
        - **VIN**: `\(vinOut)`
        - **Interfaccia**: \(adapterOut)
        """

        if let timing = busTiming {
            out += "\n- **Bus OBD/CAN**: Profilo `\(timing.profile.rawValue)` · `ATST \(timing.currentATSTHex)` (\(timing.currentATSTMs) ms) · EWMA `\(String(format: "%.0f", timing.ewmaLatencyMs)) ms` · P95 `\(String(format: "%.0f", timing.p95LatencyMs)) ms` · Bus lento rilevato: `\(timing.isSlowBusDetected ? "Sì" : "No")`"
        }

        out += """

        \n## 2. Vincoli Hardware/Firmware Specifici (Anti-Allucinazione AI)
        - **Variante `10SW021276` (`G141_V3`) / `10SW043727` (`G142_V1`)**: motorizzazione **2.2 JTDm 210 CV Q4 Euro 6b con NSC + DPF**, **SENZA AdBlue/SCR**. Non suggerire controlli su iniettore urea o serbatoio AdBlue se la variante è `e6b`.
        - **Pressione Olio**: questa variante Euro 6b usa pressostato bistadio (`22194D`) + solenoide pompa variabile (`22194F`), **non** dispone di trasduttore analogico in bar: eventuale verifica in bar richiede manometro meccanico.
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
                out += "- **\(d.code)** [\(d.ecu) · \(d.serviceOrigin) · `0x\(d.statusByteHex)`]: \(d.titleIt) — *\(d.flags.summaryIt)*\n"
                for ff in d.freezeFrame {
                    out += "  - Freeze Frame: \(ff.labelIt) = `\(ff.valueFormatted)`\n"
                }
            }
        }

        if let hr = effectiveHealth {
            out += "\n## 6. Pagella Salute Sottosistemi (`\(hr.overallScore)/100`)\n"
            out += "- \(hr.headlineIt)\n"
            for sub in hr.subsystems {
                out += "- **\(sub.nameIt)** [\(sub.status.rawValue)]: \(sub.summaryIt) (`\(sub.measuredDetailIt)`)\n"
            }
        }

        out += "\n## 7. Statistiche Parametri Campionati (`KOEO / Min / Media / P95 / Max / Ultimo`)\n"
        if recoveredSession {
            out += "- \(reviewedSamplesNote)\n\n"
        }
        let grouped = Dictionary(grouping: samples, by: \.parameterId)
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById, engineOff: EngineOffSampling.values(in: samples))
        out += "| Parametro | ECU | Servizio | Natura | KOEO | Min | Media | P95 | Max | Ultimo | Unità |\n"
        out += "|---|---|---|---|---:|---:|---:|---:|---:|---:|---|\n"
        for s in summaries {
            out += "| \(s.nameIt) | \(s.ecu) | `\(s.serviceAndDid)` | \(s.signalKind) | \(fmtOpt(s.koeoValue)) | \(fmtOpt(s.minValue)) | \(fmtOpt(s.avgValue)) | \(fmtOpt(s.p95Value)) | \(fmtOpt(s.maxValue)) | \(fmtOpt(s.lastValue)) | \(s.unit) |\n"
        }

        for summary in summaries where summary.sampleCount == 0 {
            guard let sample = grouped[summary.id]?.last, case .missing(let reason) = sample.freshness else { continue }
            let frame = sample.rawHex.isEmpty ? "nessun payload registrato" : sample.rawHex
            out += "\n- \(summary.nameIt) (\(summary.serviceAndDid)), ultimo tentativo: \(reason) [\(frame)]\n"
        }

        if !session.markers.isEmpty || !session.regenEventsLog.isEmpty {
            out += "\n## 8. Eventi Rigenerazione DPF & Marcatori Operatore\n"
            for ev in session.regenEventsLog {
                out += "- [DPF Event] \(ev)\n"
            }
            for m in session.markers {
                out += String(format: "- `t=%.1fs` — %@\n", m.timestampOffsetSec, m.label)
            }
        }

        let compactTS = buildCompactTimeSeriesCSV(samples: samples, maxRows: 120)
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
        let samples = ReportExporter.samplesForExport(session: session, parametersById: parametersById)
        let recoveredSession = samples != session.samples
        let grouped = Dictionary(grouping: samples, by: \.parameterId)
        let summaries = buildSummaries(grouped: grouped, parametersById: parametersById, engineOff: EngineOffSampling.values(in: samples))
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
                "Variante Euro 6b NSC priva di sistema AdBlue/SCR",
                "Nessun sensore pressione olio analogico in bar: solo switch 22194D e stadio solenoide 22194F",
                "Boost 221959/22195A in mbar assoluti confrontati con barometrica 221956"
            ],
            sampleReviewNote: recoveredSession ? reviewedSamplesNote : nil,
            busTiming: busTiming,
            healthReport: recoveredSession ? nil : healthReport ?? session.healthReport,
            ecuIdentities: sanitizeIdentities(session.ecuIdentities, redact: redactPersonalData),
            dtcs: session.dtcs,
            imaRecords: session.imaRecords,
            flightRecorder: sanitizeFlightRecorder(session.flightRecorder, redact: redactPersonalData),
            regenEvents: session.regenEventsLog,
            markers: session.markers,
            parameterSummaries: summaries,
            timeSeriesCSVCompact: buildCompactTimeSeriesCSV(samples: samples, maxRows: 120)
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
        engineOff: [String: Double]
    ) -> [AIJSONPayload.ParameterSummary] {
        grouped.keys.sorted().map { paramId in
            let pts = (grouped[paramId] ?? []).sorted { $0.elapsedSec < $1.elapsedSec }
            let vals = pts.compactMap(\.value)
            let p = parametersById[paramId]
            let sortedVals = vals.sorted()
            let p95 = sortedVals.isEmpty ? nil : sortedVals[min(sortedVals.count - 1, Int(Double(sortedVals.count) * 0.95))]
            let avg = vals.isEmpty ? nil : (vals.reduce(0, +) / Double(vals.count))
            let koeo = engineOff[paramId]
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
            ignitionTotalHours: fr.ignitionTotalHours
        )
    }
}
