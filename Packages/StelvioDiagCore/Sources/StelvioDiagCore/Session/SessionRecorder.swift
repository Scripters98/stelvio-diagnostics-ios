import Foundation

public struct RecordedSession: Codable, Sendable, Equatable, Identifiable {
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
    public var healthReport: VehicleHealthReport?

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
        healthReport: VehicleHealthReport? = nil
    ) {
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
        self.healthReport = healthReport
    }

    // Retrocompatibilità Codable con sessioni salvate prima della v1.2
    enum CodingKeys: String, CodingKey {
        case id, titleIt, createdAt, isExampleReplay, vehicleModel, variantId, vin, adapterName
        case ecuIdentities, dtcs, markers, samples, channelHealthSnapshot, analysisResults
        case imaRecords, flightRecorder, regenEventsLog, healthReport
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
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
        healthReport = try c.decodeIfPresent(VehicleHealthReport.self, forKey: .healthReport)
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
        encoder.dateEncodingStrategy = .iso8601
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
        decoder.dateDecodingStrategy = .iso8601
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

    static func samplesForExport(
        session: RecordedSession, parametersById: [String: ParameterDefinition]
    ) -> [SamplePoint] {
        guard !session.isExampleReplay else { return session.samples }
        return session.samples.map { sample in
            guard let definition = parametersById[sample.parameterId],
                  let prefix = definition.positiveResponsePrefix,
                  !sample.rawHex.isEmpty else { return sample }

            let payload = ISOTPReassembler.parseHexBytes(sample.rawHex)
            let value: Double?
            let freshness: SampleFreshness
            if sample.value != nil {
                if !payload.starts(with: prefix) {
                    freshness = .missing(reasonIt: "Risposta salvata per un identificativo diverso da \(definition.requestHexCommand)")
                } else if sample.parameterId == "ecm_gear",
                          case .outOfRange = ParameterDecoder.decode(payload: payload, definition: definition) {
                    freshness = .missing(reasonIt: "Codice cambio fuori dall’intervallo delle marce decodificate")
                } else {
                    return sample
                }
                value = nil
            } else {
                // Le vecchie build hanno conservato i due byte di 18E2 anche dopo lo scarto per intervallo.
                guard session.variantId == "stelvio-949-22jtdm-210-e6b-g142",
                      sample.parameterId == "ecm_dpf_diff_pressure",
                      case .missing(let reason) = sample.freshness, reason.hasPrefix("Fuori intervallo"),
                      payload.count == prefix.count + definition.expectedByteCount,
                      case .valid(let pressure, _, _) = ParameterDecoder.decode(payload: payload, definition: definition) else {
                    return sample
                }
                value = pressure
                freshness = .fresh
            }
            return SamplePoint(
                id: sample.id, parameterId: sample.parameterId, timestamp: sample.timestamp, elapsedSec: sample.elapsedSec,
                value: value, rawHex: sample.rawHex, latencyMs: sample.latencyMs, freshness: freshness
            )
        }
    }

    public static func exportCSV(session: RecordedSession, parametersById: [String: ParameterDefinition], redactPersonalData: Bool = true) -> String {
        var lines: [String] = []
        let vinStr = redactPersonalData ? redactVIN(session.vin) : session.vin
        lines.append("# Stelvio Diagnostica CSV;Sessione=\(session.titleIt);EsempioReplay=\(session.isExampleReplay);VIN=\(vinStr)")
        lines.append("elapsed_sec,parameter_id,parameter_name_it,ecu,signal_kind,value,unit,raw_hex,latency_ms,freshness,note")

        let reviewed = samplesForExport(session: session, parametersById: parametersById)
        let revisedRecording = reviewed != session.samples
        for (s, original) in zip(reviewed, session.samples).sorted(by: { $0.0.elapsedSec < $1.0.elapsedSec }) {
            let p = parametersById[s.parameterId]
            let note: String
            if case .missing(let reason) = s.freshness {
                note = reason
            } else if original.value == nil && s.value != nil {
                note = "Ricalcolato dai byte salvati"
            } else if revisedRecording && p?.signalKind == .appCalculated {
                note = "Stima della build di acquisizione"
            } else {
                note = ""
            }
            let fields = [
                String(format: "%.3f", s.elapsedSec), s.parameterId, p?.nameIt ?? s.parameterId,
                p?.ecu ?? "ECM", p?.signalKind.labelIt ?? "-", s.value.map { String(format: "%.4f", $0) } ?? "",
                p?.unit ?? "", s.rawHex, String(format: "%.1f", s.latencyMs), s.freshness.badgeTextIt, note
            ]
            lines.append(fields.map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func csvField(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func exportMarkdownReport(session: RecordedSession, parametersById: [String: ParameterDefinition], redactPersonalData: Bool = true) -> String {
        let vinOut = redactPersonalData ? redactVIN(session.vin) : session.vin
        let adapterOut = redactPersonalData ? "Adattatore BLE (ID oscurato)" : session.adapterName
        var md = """
        # Report Diagnostico Alfa Romeo Stelvio

        - **Sessione**: \(session.titleIt)
        - **Tipo acquisizione**: \(session.isExampleReplay ? "REGISTRAZIONE DI ESEMPIO (REPLAY)" : "Acquisizione Live su Vettura")
        - **Veicolo**: \(session.vehicleModel) (`\(session.variantId)`)
        - **VIN**: `\(vinOut)`
        - **Interfaccia**: \(adapterOut)

        ## 1. Centraline Identificate
        """
        for id in session.ecuIdentities {
            md += "\n- **\(id.ecu)** (\(id.protocolDescription)): HW `\(id.boschHw ?? "-")` / FCA `\(id.fcaHw ?? "-")` · SW `\(id.swNumber ?? "-")` · CAL `\(id.calNumber ?? "-")`"
        }
        md += "\n\n## 2. Codici Guasto (DTC)\n"
        if session.dtcs.isEmpty {
            md += "- Nessun codice guasto rilevato.\n"
        } else {
            for d in session.dtcs {
                md += "- **\(d.code)** [\(d.ecu) · \(d.serviceOrigin) · Stato `0x\(d.statusByteHex)`]: \(d.titleIt) (\(d.flags.summaryIt))\n"
            }
        }
        md += "\n## 3. Marcatori Operatore\n"
        for m in session.markers {
            md += String(format: "- `t=%.1fs` — %@\n", m.timestampOffsetSec, m.label)
        }
        md += "\n## 4. Analisi Diagnostica & Prossime Verifiche\n"
        for a in session.analysisResults {
            md += "### \(a.symptomTitleIt)\n- **Esito**: `\(a.verdict.rawValue)` — \(a.summaryIt)\n"
            for h in a.hypotheses {
                md += "- Ipotesi **\(h.titleIt)** (Compatibilità: \(h.compatibilityScore)) → Prossima verifica: \(h.discriminatingNextCheckIt)\n"
            }
        }
        md += "\n## 5. Metriche Canale\n"
        for h in session.channelHealthSnapshot.sorted(by: { $0.parameterId < $1.parameterId }) {
            let pName = parametersById[h.parameterId]?.nameIt ?? h.parameterId
            md += String(format: "- **%@**: %.2f Hz · latenza media %.1f ms · persi %d/%d\n", pName, h.effectiveHz, h.averageLatencyMs, h.droppedSamples, h.totalRequests)
        }
        return md
    }
}
