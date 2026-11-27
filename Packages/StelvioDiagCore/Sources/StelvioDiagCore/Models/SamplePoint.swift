import Foundation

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

/// Singolo campione acquisito per un parametro diagnostico.
public struct SamplePoint: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let parameterId: String
    public let timestamp: Date
    public let elapsedSec: Double
    public let value: Double?
    public let rawHex: String
    public let latencyMs: Double
    public let freshness: SampleFreshness

    public init(
        id: UUID = UUID(),
        parameterId: String,
        timestamp: Date = Date(),
        elapsedSec: Double,
        value: Double?,
        rawHex: String,
        latencyMs: Double,
        freshness: SampleFreshness
    ) {
        self.id = id
        self.parameterId = parameterId
        self.timestamp = timestamp
        self.elapsedSec = elapsedSec
        self.value = value
        self.rawHex = rawHex
        self.latencyMs = latencyMs
        self.freshness = freshness
    }
}

/// Accetta solo misure comprese fra due letture valide a zero giri.
public enum EngineOffSampling {
    public static func values(in samples: [SamplePoint]) -> [String: Double] {
        var result: [String: Double] = [:]
        var pending: [String: Double] = [:]
        var start: Double?
        for sample in samples.sorted(by: { $0.elapsedSec < $1.elapsedSec }) {
            if let previous = start, sample.elapsedSec - previous > 15 {
                start = nil
                pending.removeAll()
            }
            if sample.parameterId == "ecm_rpm" || sample.parameterId == "obd_rpm_010c" {
                if sample.freshness == .fresh && sample.value == 0 {
                    if start != nil {
                        result.merge(pending) { first, _ in first }
                        result[sample.parameterId] = 0
                    }
                    start = sample.elapsedSec
                } else {
                    start = nil
                }
                pending.removeAll()
            } else if start != nil, sample.freshness == .fresh, let value = sample.value {
                pending[sample.parameterId] = value
            }
        }
        return result
    }
}

/// Metriche reali di acquisizione per ciascun canale monitorato.
public struct ChannelHealth: Codable, Sendable, Equatable, Identifiable {
    public var id: String { parameterId }
    public let parameterId: String
    public var totalRequests: Int = 0
    public var validResponses: Int = 0
    public var droppedSamples: Int = 0
    public var recentLatenciesMs: [Double] = []
    public var lastSampleDate: Date?
    public var lastErrorIt: String?
    public var activeChannelCount: Int = 1
    public var sessionStartDate: Date?

    public init(parameterId: String) {
        self.parameterId = parameterId
    }

    public var effectiveHz: Double {
        guard let start = sessionStartDate, validResponses > 1 else { return 0 }
        let span = max(0.05, (lastSampleDate ?? Date()).timeIntervalSince(start))
        return Double(validResponses) / span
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

    public func freshness(at now: Date = Date(), staleThresholdSec: Double = 2.5) -> SampleFreshness {
        guard let last = lastSampleDate else {
            return .missing(reasonIt: lastErrorIt ?? "Nessun dato ricevuto")
        }
        let age = now.timeIntervalSince(last)
        if age > staleThresholdSec {
            return .stale(ageSeconds: age)
        }
        return .fresh
    }
}
