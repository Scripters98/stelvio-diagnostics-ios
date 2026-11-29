import Foundation

/// Esito diagnostico granulare di ogni singolo tentativo di lettura OBD/UDS.
public enum ReadAttemptStatus: Codable, Sendable, Equatable {
    case valid
    case excludedFromPolling(reasonIt: String)
    case timeout(timeoutSec: Double)
    case noData
    case adapterError(detailIt: String)
    case negativeResponse(serviceHex: String, nrcHex: String, descriptionIt: String)
    case unexpectedECU(expectedHeader: String, actualHeader: String)
    case unexpectedDID(expectedPrefix: String, actualPrefix: String, routedToParameterId: String?)
    case decodeFailed(reasonIt: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var codeTag: String {
        switch self {
        case .valid: return "OK"
        case .excludedFromPolling: return "ESCLUSO_POLLING"
        case .timeout: return "TIMEOUT"
        case .noData: return "NO_DATA"
        case .adapterError: return "ERRORE_ADATTATORE"
        case .negativeResponse(_, let nrc, _): return "NRC_0x\(nrc)"
        case .unexpectedECU: return "ECU_INATTESA"
        case .unexpectedDID: return "DID_INATTESO"
        case .decodeFailed: return "DECODIFICA_FALLITA"
        }
    }

    public var explanationIt: String {
        switch self {
        case .valid:
            return "Risposta valida dalla centralina attesa"
        case .excludedFromPolling(let reason):
            return "Escluso dal polling: \(reason)"
        case .timeout(let sec):
            return String(format: "Timeout adattatore (nessuna risposta entro %.1f s)", sec)
        case .noData:
            return "Adattatore ha restituito NO DATA (nessun frame CAN ricevuto entro ATST)"
        case .adapterError(let detail):
            return "Errore adattatore/trasporto: \(detail)"
        case .negativeResponse(_, let nrc, let desc):
            return "Risposta negativa ECU [0x\(nrc)]: \(desc)"
        case .unexpectedECU(let exp, let act):
            return "Risposta da centralina inattesa (\(act) invece di \(exp))"
        case .unexpectedDID(let exp, let act, let routed):
            if let routed {
                return "Risposta con DID inatteso: atteso \(exp), ricevuto \(act) (parametro richiesto invariato; risposta attribuita a \(routed))"
            }
            return "Risposta con DID inatteso: atteso \(exp), ricevuto \(act) (parametro richiesto lasciato invariato)"
        case .decodeFailed(let reason):
            return "Decodifica fallita: \(reason)"
        }
    }
}

/// Traccia verificabile di una singola richiesta OBD -> risposta grezza -> esito decodifica.
public struct OBDRequestTrace: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let parameterId: String
    public let ecu: String
    public let canRequestHeader: String
    public let expectedResponseHeader: String
    public let actualResponseHeader: String?
    public let requestedCommandHex: String
    public let timestamp: Date
    public let elapsedSec: Double
    public let latencyMs: Double
    public let rawResponseText: String
    public let rawPayloadHex: String
    public let rawInteger: Int?
    public let decodedValue: Double?
    public let status: ReadAttemptStatus

    public init(
        id: UUID = UUID(),
        parameterId: String,
        ecu: String,
        canRequestHeader: String,
        expectedResponseHeader: String,
        actualResponseHeader: String? = nil,
        requestedCommandHex: String,
        timestamp: Date = Date(),
        elapsedSec: Double,
        latencyMs: Double,
        rawResponseText: String,
        rawPayloadHex: String,
        rawInteger: Int? = nil,
        decodedValue: Double? = nil,
        status: ReadAttemptStatus
    ) {
        self.id = id
        self.parameterId = parameterId
        self.ecu = ecu
        self.canRequestHeader = canRequestHeader
        self.expectedResponseHeader = expectedResponseHeader
        self.actualResponseHeader = actualResponseHeader
        self.requestedCommandHex = requestedCommandHex
        self.timestamp = timestamp
        self.elapsedSec = elapsedSec
        self.latencyMs = latencyMs
        self.rawResponseText = rawResponseText
        self.rawPayloadHex = rawPayloadHex
        self.rawInteger = rawInteger
        self.decodedValue = decodedValue
        self.status = status
    }
}

/// Registrazione guidata dello zero della pressione differenziale DPF a quadro acceso e motore spento (KOEO).
public struct KOEODPFZeroCalibration: Codable, Sendable, Equatable {
    public let recordedAt: Date
    public let offsetMbar: Double
    public let sampleCount: Int
    public let rawHexSamples: [String]
    public let rawIntSamples: [Int]
    public let verifiedEngineOffRPM: Double
    public let observations: [DiagnosticComparisonContext]?

    public var hasVerifiedEngineOff: Bool {
        guard let observations, !observations.isEmpty else { return false }
        return observations.allSatisfy { observation in
            guard observation.engine.state == .stopped,
                  let pressure = observation.samples.first(where: { $0.parameterId == "ecm_dpf_diff_pressure" }) else { return false }
            let obdZeros = observation.engine.rpmSamples.filter {
                $0.parameterId == "obd_rpm_010c" && $0.value == 0 &&
                    (0...DiagnosticComparisonContext.maximumSampleAgeSeconds).contains($0.ageSeconds) &&
                    abs($0.timestamp.timeIntervalSince(pressure.timestamp)) <= DiagnosticComparisonContext.maximumSkewSeconds
            }
            return obdZeros.contains { $0.timestamp <= pressure.timestamp } &&
                obdZeros.contains { $0.timestamp >= pressure.timestamp }
        }
    }

    public init(
        recordedAt: Date = Date(),
        offsetMbar: Double,
        sampleCount: Int,
        rawHexSamples: [String],
        rawIntSamples: [Int],
        verifiedEngineOffRPM: Double,
        observations: [DiagnosticComparisonContext]? = nil
    ) {
        self.recordedAt = recordedAt
        self.offsetMbar = offsetMbar
        self.sampleCount = sampleCount
        self.rawHexSamples = rawHexSamples
        self.rawIntSamples = rawIntSamples
        self.verifiedEngineOffRPM = verifiedEngineOffRPM
        self.observations = observations
    }

    public func compensatedDeltaP(from measuredMbar: Double) -> Double {
        measuredMbar - offsetMbar
    }
}

/// Stato di validità temporale di un campione live o in replay.
public enum SampleFreshness: Codable, Sendable, Equatable {
    case fresh
    case stale(ageSeconds: Double)
    case missing(reasonIt: String)

    public var badgeTextIt: String {
        switch self {
        case .fresh: return "LIVE"
        case .stale(let age): return String(format: "SCADUTO (%.1fs)", age)
        case .missing: return "MANCANTE"
        }
    }

    public var isMissingOrStale: Bool {
        if case .fresh = self { return false }
        return true
    }
}

/// Singolo campione (o esito tentativo) per un parametro diagnostico.
public struct SamplePoint: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let parameterId: String
    public let timestamp: Date
    public let elapsedSec: Double
    public let value: Double?
    public let rawHex: String
    public let rawInteger: Int?
    public let requestedCommandHex: String?
    public let sourceHeader: String?
    public let latencyMs: Double
    public let freshness: SampleFreshness
    public let attemptStatus: ReadAttemptStatus?
    public let attributedViaEchoedDID: Bool
    public let comparisonContext: DiagnosticComparisonContext?

    public init(
        id: UUID = UUID(),
        parameterId: String,
        timestamp: Date = Date(),
        elapsedSec: Double,
        value: Double?,
        rawHex: String,
        rawInteger: Int? = nil,
        requestedCommandHex: String? = nil,
        sourceHeader: String? = nil,
        latencyMs: Double,
        freshness: SampleFreshness,
        attemptStatus: ReadAttemptStatus? = nil,
        attributedViaEchoedDID: Bool = false,
        comparisonContext: DiagnosticComparisonContext? = nil
    ) {
        self.id = id
        self.parameterId = parameterId
        self.timestamp = timestamp
        self.elapsedSec = elapsedSec
        self.value = value
        self.rawHex = rawHex
        self.rawInteger = rawInteger
        self.requestedCommandHex = requestedCommandHex
        self.sourceHeader = sourceHeader
        self.latencyMs = latencyMs
        self.freshness = freshness
        self.attemptStatus = attemptStatus
        self.attributedViaEchoedDID = attributedViaEchoedDID
        self.comparisonContext = comparisonContext
    }

    enum CodingKeys: String, CodingKey {
        case id, parameterId, timestamp, elapsedSec, value, rawHex, rawInteger
        case requestedCommandHex, sourceHeader, latencyMs, freshness, attemptStatus, attributedViaEchoedDID, comparisonContext
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let storedParameterID = try c.decode(String.self, forKey: .parameterId)
        parameterId = DPFDiagnosticSignals.currentParameterID(storedParameterID)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        elapsedSec = try c.decode(Double.self, forKey: .elapsedSec)
        let storedValue = try c.decodeIfPresent(Double.self, forKey: .value)
        rawHex = try c.decode(String.self, forKey: .rawHex)
        let storedInteger = try c.decodeIfPresent(Int.self, forKey: .rawInteger)
        let legacy18AA = storedParameterID == DPFDiagnosticSignals.legacySootGrams
        let recoveredWord = legacy18AA && storedValue != nil ? DPFDiagnosticSignals.leadingWord18AA(rawHex: rawHex) : nil
        value = legacy18AA ? recoveredWord.map(Double.init) : storedValue
        rawInteger = legacy18AA ? recoveredWord : storedInteger
        requestedCommandHex = try c.decodeIfPresent(String.self, forKey: .requestedCommandHex)
        sourceHeader = try c.decodeIfPresent(String.self, forKey: .sourceHeader)
        latencyMs = try c.decode(Double.self, forKey: .latencyMs)
        let storedFreshness = try c.decode(SampleFreshness.self, forKey: .freshness)
        let storedStatus = try c.decodeIfPresent(ReadAttemptStatus.self, forKey: .attemptStatus)
        if legacy18AA && storedValue != nil && recoveredWord == nil {
            let reason = "Payload 2218AA storico incompleto"
            freshness = .missing(reasonIt: reason)
            attemptStatus = .decodeFailed(reasonIt: reason)
        } else {
            freshness = storedFreshness
            attemptStatus = storedStatus
        }
        attributedViaEchoedDID = try c.decodeIfPresent(Bool.self, forKey: .attributedViaEchoedDID) ?? false
        comparisonContext = try c.decodeIfPresent(DiagnosticComparisonContext.self, forKey: .comparisonContext)
    }
}

/// Stato sintetico leggibile per distinguere su dashboard ed export: valore valido (anche 0 mbar), lettura vecchia con età, e dato assente con causa precisa.
public enum ChannelDisplayState: Sendable, Equatable {
    case validFresh(value: Double, ageSeconds: Double, rawHex: String, rawInt: Int?)
    case staleLastValid(value: Double, ageSeconds: Double, rawHex: String, rawInt: Int?, latestFailureReasonIt: String?)
    case absent(reasonIt: String, lastRawHex: String?)

    public var summaryBadgeIt: String {
        switch self {
        case .validFresh(_, let age, _, _):
            return age < 0.2 ? "LIVE" : String(format: "LIVE (%.1fs)", age)
        case .staleLastValid(_, let age, _, _, let fail):
            if let fail {
                return String(format: "SCADUTO (%.1fs fa) · %@", age, fail)
            }
            return String(format: "SCADUTO (%.1fs fa)", age)
        case .absent(let reason, _):
            return "ASSENTE · \(reason)"
        }
    }
}

/// Metriche reali di acquisizione per ciascun canale monitorato, con separazione netta tra ultimo campione valido e ultimo tentativo.
public struct ChannelHealth: Codable, Sendable, Equatable, Identifiable {
    public var id: String { parameterId }
    public let parameterId: String
    public var totalRequests: Int = 0
    public var validResponses: Int = 0
    public var droppedSamples: Int = 0
    public var recentLatenciesMs: [Double] = []
    public var recentSampleIntervalsSec: [Double] = []
    public var lastSampleIntervalSec: Double?
    public var lastSampleDate: Date?
    public var lastValidValue: Double?
    public var lastValidRawHex: String?
    public var lastValidRawInteger: Int?
    public var lastAttemptDate: Date?
    public var lastAttemptRawHex: String?
    public var lastAttemptStatus: ReadAttemptStatus?
    public var lastErrorIt: String?
    public var activeChannelCount: Int = 1
    public var sessionStartDate: Date?

    public init(parameterId: String) {
        self.parameterId = parameterId
    }

    public mutating func recordValidSample(value: Double, rawHex: String, rawInt: Int?, at date: Date, latencyMs: Double) {
        if let prevDate = lastSampleDate {
            let dt = max(0, date.timeIntervalSince(prevDate))
            if dt > 0.001 {
                lastSampleIntervalSec = dt
                recentSampleIntervalsSec.append(dt)
                if recentSampleIntervalsSec.count > 40 { recentSampleIntervalsSec.removeFirst() }
            }
        }
        validResponses += 1
        lastSampleDate = date
        lastValidValue = value
        lastValidRawHex = rawHex
        lastValidRawInteger = rawInt
        lastAttemptDate = date
        lastAttemptRawHex = rawHex
        lastAttemptStatus = .valid
        lastErrorIt = nil
        recentLatenciesMs.append(latencyMs)
        if recentLatenciesMs.count > 40 { recentLatenciesMs.removeFirst() }
    }

    public mutating func recordFailedAttempt(status: ReadAttemptStatus, rawHex: String, at date: Date) {
        droppedSamples += 1
        lastAttemptDate = date
        lastAttemptRawHex = rawHex.isEmpty ? nil : rawHex
        lastAttemptStatus = status
        lastErrorIt = status.explanationIt
    }

    public var effectiveHz: Double {
        if let avgDt = averageSampleIntervalSec, avgDt > 0.005 {
            return 1.0 / avgDt
        }
        guard let start = sessionStartDate, validResponses > 1 else { return 0 }
        let span = max(0.05, (lastSampleDate ?? Date()).timeIntervalSince(start))
        return Double(validResponses) / span
    }

    /// Intervallo medio reale (in secondi) tra due campioni validi consecutivi dello stesso parametro.
    public var averageSampleIntervalSec: Double? {
        guard !recentSampleIntervalsSec.isEmpty else { return nil }
        return recentSampleIntervalsSec.reduce(0, +) / Double(recentSampleIntervalsSec.count)
    }

    public var averageLatencyMs: Double {
        guard !recentLatenciesMs.isEmpty else { return 0 }
        return recentLatenciesMs.reduce(0, +) / Double(recentLatenciesMs.count)
    }

    public var p95LatencyMs: Double {
        guard !recentLatenciesMs.isEmpty else { return 0 }
        let sorted = recentLatenciesMs.sorted()
        let idx = min(sorted.count - 1, Int(Double(sorted.count) * 0.95))
        return sorted[idx]
    }

    public func lastValidAgeSeconds(at now: Date = Date()) -> Double? {
        guard let last = lastSampleDate else { return nil }
        return max(0, now.timeIntervalSince(last))
    }

    public func freshness(at now: Date = Date(), staleThresholdSec: Double = 2.5) -> SampleFreshness {
        guard let last = lastSampleDate else {
            return .missing(reasonIt: lastAttemptStatus?.explanationIt ?? lastErrorIt ?? "Nessun dato ricevuto")
        }
        let age = max(0, now.timeIntervalSince(last))
        if age > staleThresholdSec {
            return .stale(ageSeconds: age)
        }
        return .fresh
    }

    public func displayState(
        at now: Date = Date(),
        staleThresholdSec: Double = 2.5,
        isSelectedForPolling: Bool = true
    ) -> ChannelDisplayState {
        if let validVal = lastValidValue, let validDate = lastSampleDate {
            let age = max(0, now.timeIntervalSince(validDate))
            let rawH = lastValidRawHex ?? ""
            let failNote: String? = (lastAttemptStatus != nil && lastAttemptStatus?.isValid == false)
                ? lastAttemptStatus?.explanationIt
                : nil
            if age > staleThresholdSec || failNote != nil && age > 0.8 {
                return .staleLastValid(
                    value: validVal,
                    ageSeconds: age,
                    rawHex: rawH,
                    rawInt: lastValidRawInteger,
                    latestFailureReasonIt: failNote
                )
            }
            return .validFresh(value: validVal, ageSeconds: age, rawHex: rawH, rawInt: lastValidRawInteger)
        }
        if !isSelectedForPolling {
            return .absent(reasonIt: "Escluso dal polling corrente", lastRawHex: nil)
        }
        let reason = lastAttemptStatus?.explanationIt ?? lastErrorIt ?? "In attesa della prima lettura"
        return .absent(reasonIt: reason, lastRawHex: lastAttemptRawHex)
    }
}
