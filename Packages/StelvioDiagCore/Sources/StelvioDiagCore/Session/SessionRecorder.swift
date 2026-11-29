import Foundation

public struct RecordedSession: Codable, Sendable, Equatable, Identifiable {
    private static let currentDiagnosticsVersion = 2
    private let diagnosticsVersion: Int
    public let id: String
    public var titleIt: String
    public let createdAt: Date
    public let isExampleReplay: Bool
    public let vehicleModel: String
    public let variantId: String
    public let vin: String
    public let adapterName: String
    public let ecuIdentities: [ECUIdentity]
    public let dtcs: [DTCRecord]
    public var markers: [ReplayMarker]
    public var samples: [SamplePoint]
    public var channelHealthSnapshot: [ChannelHealth]
    public var analysisResults: [SymptomAnalysisResult]
    public var imaRecords: [InjectorIMARecord]
    public var flightRecorder: ECUFlightRecorderSnapshot?
    public var regenEventsLog: [String]
    public var regenEvents: [DPFRegenNotificationEvent]
    public var healthReport: VehicleHealthReport?
    public var calibrationVerification: CalibrationVerificationReport?
    public var koeoDPFZero: KOEODPFZeroCalibration?
    public var postRegenCapture: DPFPostRegenCapture?
    public var pairedComparisons: [PairedSignalComparison]
    public var c1BroadcastSnapshot: C1CANBroadcastSnapshot?

    var latestDPF18AASample: SamplePoint? {
        samples.lazy.filter {
            $0.parameterId == DPFDiagnosticSignals.payload18AA && $0.value != nil &&
                !$0.freshness.isMissingOrStale && $0.attemptStatus?.isValid != false
        }
            .max(by: { $0.timestamp < $1.timestamp })
    }

    var latestOilPressureAttempt: SamplePoint? {
        samples.lazy.filter { $0.parameterId == OilPressureCAN.parameterId }.max(by: { $0.timestamp < $1.timestamp })
    }

    public init(
        id: String = UUID().uuidString,
        titleIt: String,
        createdAt: Date = Date(),
        isExampleReplay: Bool,
        vehicleModel: String,
        variantId: String,
        vin: String,
        adapterName: String,
        ecuIdentities: [ECUIdentity],
        dtcs: [DTCRecord],
        markers: [ReplayMarker] = [],
        samples: [SamplePoint] = [],
        channelHealthSnapshot: [ChannelHealth] = [],
        analysisResults: [SymptomAnalysisResult] = [],
        imaRecords: [InjectorIMARecord] = [],
        flightRecorder: ECUFlightRecorderSnapshot? = nil,
        regenEventsLog: [String] = [],
        regenEvents: [DPFRegenNotificationEvent] = [],
        healthReport: VehicleHealthReport? = nil,
        calibrationVerification: CalibrationVerificationReport? = nil,
        koeoDPFZero: KOEODPFZeroCalibration? = nil,
        pairedComparisons: [PairedSignalComparison] = [],
        postRegenCapture: DPFPostRegenCapture? = nil,
        c1BroadcastSnapshot: C1CANBroadcastSnapshot? = nil
    ) {
        self.diagnosticsVersion = Self.currentDiagnosticsVersion
        self.id = id
        self.titleIt = titleIt
        self.createdAt = createdAt
        self.isExampleReplay = isExampleReplay
        self.vehicleModel = vehicleModel
        self.variantId = variantId
        self.vin = vin
        self.adapterName = adapterName
        self.ecuIdentities = ecuIdentities
        self.dtcs = dtcs
        self.markers = markers
        self.samples = samples
        self.channelHealthSnapshot = channelHealthSnapshot
        self.analysisResults = analysisResults
        self.imaRecords = imaRecords
        self.flightRecorder = flightRecorder
        self.regenEventsLog = regenEventsLog
        self.regenEvents = regenEvents
        self.healthReport = healthReport
        self.calibrationVerification = calibrationVerification
        self.koeoDPFZero = koeoDPFZero
        self.pairedComparisons = pairedComparisons
        self.postRegenCapture = postRegenCapture
        self.c1BroadcastSnapshot = c1BroadcastSnapshot
    }

    enum CodingKeys: String, CodingKey {
        case diagnosticsVersion, id, titleIt, createdAt, isExampleReplay, vehicleModel, variantId, vin, adapterName
        case ecuIdentities, dtcs, markers, samples, channelHealthSnapshot, analysisResults
        case imaRecords, flightRecorder, regenEventsLog, regenEvents, healthReport
        case calibrationVerification, koeoDPFZero, pairedComparisons, c1BroadcastSnapshot, postRegenCapture
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try c.decodeIfPresent(Int.self, forKey: .diagnosticsVersion) ?? 1
        diagnosticsVersion = Self.currentDiagnosticsVersion
        id = try c.decode(String.self, forKey: .id)
        titleIt = try c.decode(String.self, forKey: .titleIt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        isExampleReplay = try c.decode(Bool.self, forKey: .isExampleReplay)
        vehicleModel = try c.decode(String.self, forKey: .vehicleModel)
        variantId = try c.decode(String.self, forKey: .variantId)
        vin = try c.decode(String.self, forKey: .vin)
        adapterName = try c.decode(String.self, forKey: .adapterName)
        ecuIdentities = try c.decode([ECUIdentity].self, forKey: .ecuIdentities)
        dtcs = try c.decode([DTCRecord].self, forKey: .dtcs)
        markers = try c.decodeIfPresent([ReplayMarker].self, forKey: .markers) ?? []
        samples = try c.decodeIfPresent([SamplePoint].self, forKey: .samples) ?? []
        channelHealthSnapshot = try c.decodeIfPresent([ChannelHealth].self, forKey: .channelHealthSnapshot) ?? []
        analysisResults = try c.decodeIfPresent([SymptomAnalysisResult].self, forKey: .analysisResults) ?? []
        imaRecords = try c.decodeIfPresent([InjectorIMARecord].self, forKey: .imaRecords) ?? []
        flightRecorder = try c.decodeIfPresent(ECUFlightRecorderSnapshot.self, forKey: .flightRecorder)
        regenEventsLog = try c.decodeIfPresent([String].self, forKey: .regenEventsLog) ?? []
        regenEvents = try c.decodeIfPresent([DPFRegenNotificationEvent].self, forKey: .regenEvents) ?? []
        healthReport = try c.decodeIfPresent(VehicleHealthReport.self, forKey: .healthReport)
        calibrationVerification = try c.decodeIfPresent(CalibrationVerificationReport.self, forKey: .calibrationVerification)
        koeoDPFZero = try c.decodeIfPresent(KOEODPFZeroCalibration.self, forKey: .koeoDPFZero)
        pairedComparisons = try c.decodeIfPresent([PairedSignalComparison].self, forKey: .pairedComparisons) ?? []
        postRegenCapture = try c.decodeIfPresent(DPFPostRegenCapture.self, forKey: .postRegenCapture)
        c1BroadcastSnapshot = try c.decodeIfPresent(C1CANBroadcastSnapshot.self, forKey: .c1BroadcastSnapshot)
        if storedVersion < Self.currentDiagnosticsVersion {
            channelHealthSnapshot.removeAll { DPFDiagnosticSignals.currentParameterID($0.parameterId) != $0.parameterId }
            analysisResults.removeAll { $0.symptomTitleIt.hasPrefix("DPF:") }
            if healthReport != nil {
                let values = Dictionary(samples.compactMap { sample in
                    sample.usableDiagnosticValue.map { (sample.parameterId, $0) }
                }, uniquingKeysWith: { _, newer in newer })
                healthReport = VehicleHealthEvaluator.evaluate(
                    latestValues: values, dtcs: dtcs, ecuStates: [],
                    pairedComparisons: pairedComparisons, koeoZero: koeoDPFZero
                )
            }
            if !regenEvents.isEmpty {
                regenEvents = regenEvents.map { event in
                    var signals = event.triggeringSignals
                    signals.removeValue(forKey: "2218AA_fuliggine")
                    let completedByCounter = signals["riscontro_completamento"] == "incremento_contatore_2218A4"
                    let interruptedByCounter = signals["riscontro_interruzione"] == "incremento_contatore_2218A5"
                    let kind: DPFRegenerationPhase
                    let body: String
                    switch event.kind {
                    case .completed where completedByCounter:
                        kind = .completed
                        body = "Il contatore ECU delle rigenerazioni è aumentato."
                    case .interrupted where interruptedByCounter:
                        kind = .interrupted
                        body = "Il contatore ECU delle interruzioni è aumentato."
                    case .completed, .interrupted:
                        kind = .indeterminate
                        body = "Esito storico da rivalutare sui campioni e sui contatori ECU."
                        signals.removeValue(forKey: "riscontro_completamento")
                        signals.removeValue(forKey: "riscontro_interruzione")
                    case .indeterminate:
                        kind = .indeterminate
                        body = signals["esito"] == "manca_riscontro_indipendente_contatori_o_residuo"
                            ? "Ciclo terminato senza riscontro indipendente nei contatori ECU." : event.bodyIt
                        signals.removeValue(forKey: "esito")
                    default:
                        kind = event.kind
                        body = event.bodyIt
                    }
                    return DPFRegenNotificationEvent(
                        id: event.id, kind: kind, stateOrigin: event.stateOrigin, timestamp: event.timestamp,
                        titleIt: kind == event.kind ? event.titleIt : kind.labelIt, bodyIt: body,
                        voicePromptIt: "", progressPct: event.progressPct, dpfTempUpC: event.dpfTempUpC,
                        triggeringSignals: signals
                    )
                }
                regenEventsLog = regenEvents.map(\.formattedExportSummaryIt)
            } else {
                regenEventsLog.removeAll { $0.contains("2218AA_fuliggine") || $0.contains("residuo_fisiologico_post_picco") }
            }
        }
    }
}

public actor LocalSessionStore {
    private let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
            self.directoryURL = docs.appendingPathComponent("StelvioDiagSessions", isDirectory: true)
        }
    }

    public func save(_ session: RecordedSession) throws -> URL {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        let data = try encoder.encode(session)
        let fileURL = directoryURL.appendingPathComponent("session_\(session.id).json")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    public func loadAll() throws -> [RecordedSession] {
        guard FileManager.default.fileExists(atPath: directoryURL.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(text, strategy: .iso8601)) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Timestamp ISO 8601 non valido")
        }
        var sessions: [RecordedSession] = []
        for url in files {
            if let data = try? Data(contentsOf: url), let s = try? decoder.decode(RecordedSession.self, from: data) {
                sessions.append(s)
            }
        }
        return sessions.sorted { $0.createdAt > $1.createdAt }
    }

    public func delete(id: String) throws {
        let fileURL = directoryURL.appendingPathComponent("session_\(id).json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }
}

public enum ReportExporter {
    public static func redactVIN(_ vin: String) -> String {
        let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 6 else { return "***********" }
        return String(trimmed.prefix(6)) + String(repeating: "*", count: trimmed.count - 6)
    }

    static func latestDPF18AALine(sample: SamplePoint, readECUSoftwareNumber: String?) -> String {
        let details = DPF18AAHistogram.decode(rawHex: sample.rawHex, readECUSoftwareNumber: readECUSoftwareNumber)
            .map { " · " + $0.summaryIt } ?? ""
        return "- **Ultima risposta 2218AA** · \(sample.timestamp.ISO8601Format()) · `\(sample.rawHex)`\(details)"
    }

    static func oilPressureLine(sample: SamplePoint) -> String {
        let pressure = sample.value.map { String(format: "%.1f bar", $0) } ?? "Frame assente"
        let context = sample.comparisonContext.map { " · " + $0.engine.summaryIt } ?? ""
        let raw = sample.rawHex.isEmpty ? "" : " · `\(sample.rawHex)`"
        return "- **Ultima lettura pressione olio CAN 0x4B2** · \(sample.timestamp.ISO8601Format()) · \(pressure)\(raw)\(context)"
    }

    private static func valueStateCode(for sample: SamplePoint, definition: ParameterDefinition?) -> String {
        guard sample.value != nil else { return "DATO_ASSENTE" }
        if case .stale = sample.freshness { return "PRECEDENTE_SCADUTO" }
        if sample.parameterId == OilPressureCAN.parameterId { return "TRASMESSO_ECU_CAN" }
        if sample.parameterId == DPFDiagnosticSignals.payload18AA { return "PAYLOAD_GREZZO" }
        switch definition?.signalKind {
        case .sensorMeasured: return "MISURATO_SENSORE"
        case .ecuEstimate: return "STIMA_ECU"
        case .commandedTarget: return "OBIETTIVO_ECU"
        case .statusCounter: return "STATO_CONTATORE"
        case .rawDiagnostic: return "PAYLOAD_GREZZO"
        case .appCalculated: return "CALCOLATO_APP"
        case .none: return "VALIDO"
        }
    }

    public static func exportCSV(session: RecordedSession, parametersById: [String: ParameterDefinition], redactPersonalData: Bool = true) -> String {
        var lines: [String] = []
        let cal = session.calibrationVerification ?? CalibrationIdentityResolver.resolve(
            selectedVariantId: session.variantId,
            ecuIdentities: session.ecuIdentities,
            flightRecorder: session.flightRecorder
        )
        let vinStr = redactPersonalData ? redactVIN(session.vin) : session.vin
        let readSw = cal.readECUSoftwareNumber ?? "NON_LETTA"
        lines.append("# Stelvio Diagnostica CSV;Sessione=\(session.titleIt);EsempioReplay=\(session.isExampleReplay);VIN=\(vinStr);ProfiloSelezionato=\(cal.selectedProfileVariantId);IdentitaSWLetta=\(readSw)")
        lines.append("elapsed_sec,parameter_id,parameter_name_it,ecu,requested_did,signal_kind,value_state,value,unit,raw_hex,raw_int,latency_ms,interval_sec,freshness,diagnostic_outcome,timestamp_utc,source_can_id")

        var prevValidElapsedByParam: [String: Double] = [:]

        for s in session.samples.sorted(by: {
            $0.timestamp == $1.timestamp ? $0.elapsedSec < $1.elapsedSec : $0.timestamp < $1.timestamp
        }) {
            let p = parametersById[s.parameterId]
            let isOilPressure = s.parameterId == OilPressureCAN.parameterId
            let name = (isOilPressure ? OilPressureCAN.nameIt : p?.nameIt ?? s.parameterId).replacingOccurrences(of: ",", with: " ")
            let ecu = p?.ecu ?? "ECM"
            let reqDid = isOilPressure ? "CAN 0x4B2" : s.requestedCommandHex ?? p?.requestHexCommand ?? "-"
            let kind = isOilPressure ? "Broadcast ECU" : p?.signalKind.labelIt.replacingOccurrences(of: ",", with: " ") ?? "-"
            let stateCode = valueStateCode(for: s, definition: p)
            let unit = isOilPressure ? OilPressureCAN.unit : p?.unit ?? ""
            let valStr = s.parameterId == DPFDiagnosticSignals.payload18AA
                ? "" : (s.value.map { String(format: "%.4f", $0) } ?? "")
            let rawIntStr = s.rawInteger.map(String.init) ?? ""
            var intervalStr = ""
            if s.value != nil, case .fresh = s.freshness {
                if let prev = prevValidElapsedByParam[s.parameterId], s.elapsedSec > prev {
                    intervalStr = String(format: "%.3f", s.elapsedSec - prev)
                }
                prevValidElapsedByParam[s.parameterId] = s.elapsedSec
            }
            let fresh = s.freshness.badgeTextIt
            let diag: String = {
                if isOilPressure {
                    return s.comparisonContext?.engine.summaryIt.replacingOccurrences(of: ",", with: " ")
                        ?? (s.value == nil ? "Frame 0x4B2 assente" : "Frame 0x4B2 ricevuto")
                }
                if let st = s.attemptStatus {
                    if st.isValid {
                        return s.attributedViaEchoedDID ? "Valido (attribuito da DID eco)" : "Valido"
                    }
                    return st.explanationIt.replacingOccurrences(of: ",", with: ";")
                }
                if case .stale(let age) = s.freshness {
                    return String(format: "Lettura precedente vecchia (età %.1fs)", age).replacingOccurrences(of: ",", with: ";")
                }
                if case .missing(let reason) = s.freshness {
                    return reason.replacingOccurrences(of: ",", with: ";")
                }
                return s.value != nil ? "Valido" : "Dato assente"
            }()

            lines.append(String(
                format: "%.3f,%@,%@,%@,%@,%@,%@,%@,%@,%@,%@,%.1f,%@,%@,%@,%@,%@",
                s.elapsedSec, s.parameterId, name, ecu, reqDid, kind, stateCode, valStr, unit, s.rawHex, rawIntStr, s.latencyMs, intervalStr, fresh, diag,
                s.timestamp.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
                s.sourceHeader ?? ""
            ))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportMarkdownReport(
        session: RecordedSession,
        parametersById: [String: ParameterDefinition],
        referenceNow: Date? = nil,
        staleThresholdSec: Double = 3.5,
        redactPersonalData: Bool = true
    ) -> String {
        let vinOut = redactPersonalData ? redactVIN(session.vin) : session.vin
        let adapterOut = redactPersonalData ? "Adattatore BLE (ID oscurato)" : session.adapterName
        let cal = session.calibrationVerification ?? CalibrationIdentityResolver.resolve(
            selectedVariantId: session.variantId,
            ecuIdentities: session.ecuIdentities,
            flightRecorder: session.flightRecorder
        )

        var md = """
        # Report Diagnostico Alfa Romeo Stelvio

        - **Sessione**: \(session.titleIt)
        - **Tipo acquisizione**: \(session.isExampleReplay ? "REGISTRAZIONE DI ESEMPIO (REPLAY)" : "Acquisizione Live su Vettura")
        - **Veicolo**: \(session.vehicleModel)
        - **Profilo veicolo selezionato**: `\(cal.selectedProfileVariantId)`
        - **Identità software ECU effettivamente letta**: `\(cal.readECUSoftwareNumber ?? "Non letta / Non verificata")` (\(cal.isIdentityVerified ? "Calibrazione verificata" : "Regole specifiche calibrazione in attesa di verifica SW"))
        - **VIN**: `\(vinOut)`
        - **Interfaccia**: \(adapterOut)
        """

        if let zero = session.koeoDPFZero, zero.hasVerifiedEngineOff {
            md += String(format: "\n- **Zero ΔP DPF registrato a KOEO (motore spento %.0f rpm)**: `%+.1f mbar` (%d campioni, grezzo `%@`)", zero.verifiedEngineOffRPM, zero.offsetMbar, zero.sampleCount, zero.rawHexSamples.joined(separator: " / "))
            for observation in zero.observations ?? [] {
                md += "\n  - \(observation.summaryIt)"
            }
        }
        if let bc = session.c1BroadcastSnapshot {
            let pStr = bc.oilPressureBar.map { String(format: "%.1f bar", $0) } ?? "n/d"
            let tStr = bc.oilTemperatureC.map { String(format: "%.0f °C", $0) } ?? "n/d"
            let mStr = bc.dpfRegenModeDescriptionIt ?? "n/d"
            md += "\n- **Istantanea C1-CAN (`0x4B2` / `0x5AE`)** · Pressione olio trasmessa `\(pStr)` · Temp. olio `\(tStr)` · Stato DPF/NSC `\(mStr)`"
        }
        if let sample = session.latestOilPressureAttempt {
            md += "\n" + oilPressureLine(sample: sample)
        }

        md += "\n\n## 1. Centraline Identificate\n"
        if session.ecuIdentities.isEmpty {
            md += "- Identità centralina non acquisita in questa sessione.\n"
        } else {
            for id in session.ecuIdentities {
                md += "- **\(id.ecu)** (\(id.protocolDescription)): HW `\(id.boschHw ?? "-")` / FCA `\(id.fcaHw ?? "-")` · SW `\(id.swNumber ?? "-")` · CAL `\(id.calNumber ?? "-")`\n"
            }
        }
        if let ipc = session.flightRecorder?.ipcServiceHistory {
            md += "- **Storico Service IPC (`18DA60F1`)**: Ultimo service `\(ipc.lastServiceDateFormatted ?? "-")` · Totale service `\(ipc.totalServicesCount.map(String.init) ?? "-")` · Residui `\(ipc.kmRemainingToNextService.map { String(format: "%.0f km", $0) } ?? "-")` / `\(ipc.daysRemainingToNextService.map { "\($0) gg" } ?? "-")`\n"
        }
        if let rf = session.flightRecorder?.rfhubSecurityAudit {
            md += "- **Audit Chiavi RFHUB (`18DAC7F1`)**: Chiavi memorizzate `\(rf.programmedKeysCount.map(String.init) ?? "-")` · Radiocomandi `\(rf.programmedRemotesCount.map(String.init) ?? "-")`" + (rf.securityWarningIt.map { " — **\($0)**" } ?? "") + "\n"
        }

        md += "\n## 2. Codici Guasto (DTC)\n"
        if session.dtcs.isEmpty {
            md += "- Nessun codice guasto rilevato.\n"
        } else {
            for d in session.dtcs {
                md += "- **\(d.displayCodeWithFTB)** [\(d.ecu) · \(d.serviceOrigin) · Stato `0x\(d.statusByteHex)`]: \(d.titleIt) (\(d.flags.summaryIt))\n"
            }
        }

        if let hr = session.healthReport {
            md += "\n## 3. Pagella Copertura Reale & Sottosistemi (`\(hr.overallScore)/100`)\n"
            md += "- **Riepilogo DTC**: \(hr.dtcSummaryIt)\n"
            md += "- **Sintesi**: \(hr.headlineIt)\n"
            for sub in hr.subsystems {
                let dtcPart = sub.detectedDTCs.isEmpty ? "DTC: nessuno" : "DTC: \(sub.detectedDTCs.joined(separator: ", "))"
                md += "- **\(sub.nameIt)** [\(sub.status.rawValue) · \(dtcPart)]: \(sub.summaryIt)\n"
                md += "  - \(sub.dataAvailabilityIt) | \(sub.measuredSignalsIt) | \(sub.ecuEstimatedSignalsIt)\n"
            }
        }

        if !session.pairedComparisons.isEmpty {
            md += "\n## 4. Confronto Coppie Sincrone (Obiettivo vs Misurato)\n"
            for pair in session.pairedComparisons {
                md += "- **\(pair.titleIt)** [\(pair.status.rawValue)]: \(pair.summaryWithContextIt)\n"
            }
        }

        if let power = session.samples.last(where: { $0.parameterId == "calc_power_cv" })?.comparisonContext {
            md += "\n- **Ultimo calcolo potenza** · \(power.summaryIt)\n"
        }
        if let capture = session.postRegenCapture {
            md += "\n- \(capture.summaryIt)\n"
        }
        if let sample = session.latestDPF18AASample {
            md += "\n" + latestDPF18AALine(sample: sample, readECUSoftwareNumber: cal.readECUSoftwareNumber) + "\n"
        }

        md += "\n## 5. Eventi Rigenerazione DPF & Marcatori Operatore\n"
        if session.regenEvents.isEmpty && session.regenEventsLog.isEmpty && session.markers.isEmpty {
            md += "- Nessun evento di rigenerazione o marcatore registrato.\n"
        } else {
            for ev in session.regenEvents {
                md += "- \(ev.formattedExportSummaryIt)\n"
            }
            if session.regenEvents.isEmpty {
                for line in session.regenEventsLog {
                    md += "- \(line)\n"
                }
            }
            for m in session.markers {
                md += String(format: "- `t=%.1fs` — %@\n", m.timestampOffsetSec, m.label)
            }
        }

        md += "\n## 6. Analisi Diagnostica & Prossime Verifiche\n"
        for a in session.analysisResults {
            md += "### \(a.symptomTitleIt)\n- **Esito**: `\(a.verdict.rawValue)` — \(a.summaryIt)\n"
            for h in a.hypotheses {
                md += "- Ipotesi **\(h.titleIt)** (Compatibilità: \(h.compatibilityScore)) → Prossima verifica: \(h.discriminatingNextCheckIt)\n"
            }
        }

        md += "\n## 7. Stato Canali, Intervallo Reale & Valori Grezzi (Confronto Launch)\n"
        let evalNow = referenceNow ?? session.samples.map(\.timestamp).max() ?? session.createdAt
        for h in session.channelHealthSnapshot.sorted(by: { $0.parameterId < $1.parameterId }) {
            let p = parametersById[h.parameterId]
            let pName = p?.nameIt ?? h.parameterId
            let kind = p?.signalKind.labelIt ?? "-"
            let unit = p?.unit ?? ""
            let dtStr = h.averageSampleIntervalSec.map { String(format: "Δt medio %.2fs", $0) } ?? "Δt n/d"
            let disp = h.displayState(at: evalNow, staleThresholdSec: staleThresholdSec)
            let stateDetail: String
            switch disp {
            case .validFresh(let v, let age, let rHex, let rInt):
                stateDetail = h.parameterId == DPFDiagnosticSignals.payload18AA
                    ? String(format: "PAYLOAD GREZZO: `%@` (età %.1fs)", rHex, age)
                    : String(format: "VALIDO LIVE: %.2f %@ (età %.1fs · grezzo `%@`%@)", v, unit, age, rHex, rInt.map { " / raw=\($0)" } ?? "")
            case .staleLastValid(let v, let age, let rHex, let rInt, let fail):
                let failureNote = fail.map { " · ultimo tentativo: \($0)" } ?? ""
                stateDetail = h.parameterId == DPFDiagnosticSignals.payload18AA
                    ? String(format: "PAYLOAD GREZZO PRECEDENTE: `%@` (età %.1fs)%@", rHex, age, failureNote)
                    : String(format: "LETTURA PRECEDENTE VECCHIA: %.2f %@ (età %.1fs · grezzo `%@`%@%@)", v, unit, age, rHex, rInt.map { " / raw=\($0)" } ?? "", failureNote)
            case .absent(let reason, let lastHex):
                stateDetail = "DATO ASSENTE: \(reason)" + (lastHex.map { " (grezzo `\($0)`)" } ?? "")
            }
            md += String(format: "- **%@** [%@]: %@ · %.2f Hz (%@) · latenza %.1f ms · persi %d/%d\n", pName, kind, stateDetail, h.effectiveHz, dtStr, h.averageLatencyMs, h.droppedSamples, h.totalRequests)
        }
        return md
    }
}
