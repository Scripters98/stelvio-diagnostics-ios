import Foundation

public struct DiagnosticSampleEvidence: Codable, Sendable, Equatable {
    public let parameterId: String
    public let timestamp: Date
    public let ageSeconds: TimeInterval
    public let value: Double?

    public init(sample: SamplePoint, evaluatedAt: Date) {
        parameterId = sample.parameterId
        timestamp = sample.timestamp
        ageSeconds = evaluatedAt.timeIntervalSince(sample.timestamp)
        value = sample.usableDiagnosticValue
    }

    public var summaryIt: String {
        let formattedValue = value.map { String(format: " = %.2f", $0) } ?? " · lettura non valida"
        return "\(parameterId)\(formattedValue) · \(timestamp.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))"
            + String(format: " (età %.2f s)", ageSeconds)
    }
}

public enum VerifiedEngineState: String, Codable, Sendable, Equatable {
    case stopped = "Motore spento"
    case running = "Motore acceso"
    case unverified = "Stato motore non verificato"
}

public struct EngineStateEvidence: Codable, Sendable, Equatable {
    public let state: VerifiedEngineState
    public let rpmSamples: [DiagnosticSampleEvidence]

    public let rpm: Double?

    public var summaryIt: String {
        let sources = rpmSamples.map {
            let value = $0.value.map { String(format: "%.0f giri/min", $0) } ?? "lettura non valida"
            return "\($0.summaryIt) · \(value)"
        }
        return ([state.rawValue] + sources).joined(separator: " · ")
    }
}

public struct DiagnosticComparisonContext: Codable, Sendable, Equatable {
    public static let maximumSampleAgeSeconds: TimeInterval = 5
    public static let maximumSkewSeconds: TimeInterval = 1.2
    public static let rpmParameterIds = ["ecm_rpm", "obd_rpm_010c"]

    public let evaluatedAt: Date
    public let samples: [DiagnosticSampleEvidence]
    public let engine: EngineStateEvidence

    public init(samples: [SamplePoint], rpmSamples: [SamplePoint], evaluatedAt: Date, maximumSkew: TimeInterval = Self.maximumSkewSeconds) {
        self.evaluatedAt = evaluatedAt
        self.samples = samples.map { DiagnosticSampleEvidence(sample: $0, evaluatedAt: evaluatedAt) }
        let readings = rpmSamples.filter { Self.rpmParameterIds.contains($0.parameterId) }
            .sorted { $0.timestamp < $1.timestamp }
        let nearbyRPM = readings.filter { rpm in
            rpm.usableDiagnosticValue != nil && Self.isRecent(rpm, at: evaluatedAt)
                && (samples.isEmpty || samples.contains { abs(rpm.timestamp.timeIntervalSince($0.timestamp)) <= maximumSkew })
        }
        let rpmValues = nearbyRPM.compactMap(\.usableDiagnosticValue)
        let coveringReadings = nearbyRPM.filter {
            rpm in samples.allSatisfy { abs(rpm.timestamp.timeIntervalSince($0.timestamp)) <= maximumSkew }
        }
        let coveringRPM = coveringReadings.last?.usableDiagnosticValue
        // Una lettura 221000 a zero può persistere anche con il motore in moto.
        let hasCoveringOBDRPM = coveringReadings.contains { $0.parameterId == "obd_rpm_010c" }
        let state: VerifiedEngineState
        if hasCoveringOBDRPM && rpmValues.allSatisfy({ $0 == 0 }) {
            state = .stopped
        } else if coveringRPM != nil && rpmValues.allSatisfy({ $0 > 50 }) {
            state = .running
        } else {
            state = .unverified
        }
        engine = EngineStateEvidence(
            state: state,
            rpmSamples: readings.map { DiagnosticSampleEvidence(sample: $0, evaluatedAt: evaluatedAt) },
            rpm: state == .unverified ? nil : coveringRPM
        )
    }

    public static func synchronous(
        samples: [SamplePoint], rpmSamples: [SamplePoint], evaluatedAt: Date
    ) -> DiagnosticComparisonContext? {
        guard let first = samples.map(\.timestamp).min(), let last = samples.map(\.timestamp).max(),
              last.timeIntervalSince(first) <= maximumSkewSeconds,
              samples.allSatisfy({ $0.usableDiagnosticValue != nil && isRecent($0, at: evaluatedAt) }) else {
            return nil
        }
        let context = DiagnosticComparisonContext(samples: samples, rpmSamples: rpmSamples, evaluatedAt: evaluatedAt)
        return context.engine.state == .unverified ? nil : context
    }

    public static func isRecent(_ sample: SamplePoint, at date: Date, limit: TimeInterval = maximumSampleAgeSeconds) -> Bool {
        (0...limit).contains(date.timeIntervalSince(sample.timestamp))
    }

    public static func rpmSamples(in samples: [String: SamplePoint]) -> [SamplePoint] {
        rpmParameterIds.compactMap { samples[$0] }
    }

    public var summaryIt: String {
        (samples.map(\.summaryIt) + [engine.summaryIt]).joined(separator: " · ")
    }
}

extension SamplePoint {
    var usableDiagnosticValue: Double? {
        guard !freshness.isMissingOrStale, attemptStatus?.isValid != false,
              !attributedViaEchoedDID, let value, value.isFinite else { return nil }
        return value
    }
}
