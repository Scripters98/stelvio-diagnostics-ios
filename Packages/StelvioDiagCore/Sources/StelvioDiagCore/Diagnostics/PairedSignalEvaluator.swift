import Foundation

public enum PairedSignalStatus: String, Codable, Sendable, Equatable {
    case aligned = "Coppia sincrona valida"
    case excessiveSkew = "Scarto temporale eccessivo"
    case staleSamples = "Campioni scaduti"
    case unverifiedEngine = "Stato motore non verificato"
    case missingTarget = "Obiettivo assente"
    case missingMeasured = "Misurato assente"
    case missingBoth = "Dati coppia assenti"
}

/// Confronto verificato tra segnale Obiettivo comandato e segnale Misurato dal sensore (MAP, Rail, MAF, VGT, EGR).
/// Calcola lo scostamento SOLO quando i due campioni sono entrambi validi e acquisiti entro `maxAllowedSkewSec`.
public struct PairedSignalComparison: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let titleIt: String
    public let unit: String
    public let targetParameterId: String
    public let measuredParameterId: String
    public let targetValue: Double?
    public let measuredValue: Double?
    public let skewMs: Double?
    public let maxAllowedSkewSec: Double
    public let deviationMeasuredMinusTarget: Double?
    public let status: PairedSignalStatus
    public let summaryIt: String
    public let context: DiagnosticComparisonContext?

    public var verifiedDeviation: Double? {
        guard status == .aligned, let context, context.engine.state != .unverified else { return nil }
        return deviationMeasuredMinusTarget
    }

    public var summaryWithContextIt: String {
        context.map { summaryIt + " · " + $0.summaryIt }
            ?? "Confronto storico privo di provenienza temporale verificabile"
    }

    public init(
        id: String,
        titleIt: String,
        unit: String,
        targetParameterId: String,
        measuredParameterId: String,
        targetValue: Double?,
        measuredValue: Double?,
        skewMs: Double?,
        maxAllowedSkewSec: Double,
        deviationMeasuredMinusTarget: Double?,
        status: PairedSignalStatus,
        summaryIt: String,
        context: DiagnosticComparisonContext? = nil
    ) {
        self.id = id
        self.titleIt = titleIt
        self.unit = unit
        self.targetParameterId = targetParameterId
        self.measuredParameterId = measuredParameterId
        self.targetValue = targetValue
        self.measuredValue = measuredValue
        self.skewMs = skewMs
        self.maxAllowedSkewSec = maxAllowedSkewSec
        self.deviationMeasuredMinusTarget = deviationMeasuredMinusTarget
        self.status = status
        self.summaryIt = summaryIt
        self.context = context
    }
}

public enum PairedSignalEvaluator {
    public struct PairSpec: Sendable {
        public let id: String
        public let titleIt: String
        public let unit: String
        public let targetId: String
        public let measuredId: String
    }

    public static let standardPairs: [PairSpec] = [
        PairSpec(id: "map_boost", titleIt: "Pressione MAP Turbo (Obiettivo vs Misurato)", unit: "mbar abs", targetId: "ecm_boost_target", measuredId: "ecm_boost_measured"),
        PairSpec(id: "rail_pressure", titleIt: "Pressione Rail Gasolio (Obiettivo vs Misurato)", unit: "bar", targetId: "ecm_rail_target", measuredId: "ecm_rail_measured"),
        PairSpec(id: "maf_air", titleIt: "Massa Aria MAF (Obiettivo vs Misurato)", unit: "mg/ciclo", targetId: "ecm_maf_target", measuredId: "ecm_maf_measured"),
        PairSpec(id: "vgt_pos", titleIt: "Geometria Variabile VGT (Obiettivo vs Misurato)", unit: "%", targetId: "ecm_vgt_target", measuredId: "ecm_vgt_measured"),
        PairSpec(id: "egr_pos", titleIt: "Valvola EGR (Obiettivo vs Misurato)", unit: "%", targetId: "ecm_egr_target", measuredId: "ecm_egr_measured"),
        PairSpec(id: "ibs_ecm_voltage", titleIt: "Tensione IBS → ECM", unit: "V", targetId: "bcm_voltage_ibs", measuredId: "ecm_voltage_internal")
    ]

    /// Riordina la lista dei parametri da interrogare in modo che ogni coppia (Obiettivo, Misurato) selezionata venga letta immediatamente in successione.
    public static func enforceAdjacentPairOrder(_ params: [ParameterDefinition]) -> [ParameterDefinition] {
        let byId = Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0) })
        var consumed = Set<String>()
        var result: [ParameterDefinition] = []

        for p in params {
            guard !consumed.contains(p.id) else { continue }
            if let pair = standardPairs.first(where: { $0.targetId == p.id || $0.measuredId == p.id }),
               let targetDef = byId[pair.targetId],
               let measDef = byId[pair.measuredId] {
                result.append(targetDef)
                result.append(measDef)
                consumed.insert(pair.targetId)
                consumed.insert(pair.measuredId)
            } else {
                result.append(p)
                consumed.insert(p.id)
            }
        }
        return result
    }

    public static func evaluatePair(
        spec: PairSpec,
        samplesByParamId: [String: SamplePoint],
        maxAllowedSkewSec: Double = DiagnosticComparisonContext.maximumSkewSeconds,
        at date: Date? = nil
    ) -> PairedSignalComparison {
        let target = samplesByParamId[spec.targetId]
        let measured = samplesByParamId[spec.measuredId]
        let inputs = [target, measured].compactMap { $0 }
        let evaluatedAt = date ?? samplesByParamId.values.map(\.timestamp).max() ?? Date()
        let context = DiagnosticComparisonContext(
            samples: inputs, rpmSamples: DiagnosticComparisonContext.rpmSamples(in: samplesByParamId),
            evaluatedAt: evaluatedAt, maximumSkew: maxAllowedSkewSec
        )
        let targetValue = target?.usableDiagnosticValue
        let measuredValue = measured?.usableDiagnosticValue
        let skew = target.flatMap { t in measured.map { abs($0.timestamp.timeIntervalSince(t.timestamp)) } }
        let status: PairedSignalStatus
        let difference: Double?
        if let targetValue, let measuredValue, let skew {
            if skew > maxAllowedSkewSec {
                status = .excessiveSkew
                difference = nil
            } else if inputs.contains(where: { !DiagnosticComparisonContext.isRecent($0, at: evaluatedAt) }) {
                status = .staleSamples
                difference = nil
            } else if context.engine.state == .unverified {
                status = .unverifiedEngine
                difference = nil
            } else {
                status = .aligned
                difference = measuredValue - targetValue
            }
        } else {
            status = targetValue == nil ? (measuredValue == nil ? .missingBoth : .missingTarget) : .missingMeasured
            difference = nil
        }
        let summary = difference.map {
            String(format: "%.2f → %.2f %@ · Scarto %+.2f %@ (Δt %.0f ms)", targetValue ?? 0, measuredValue ?? 0, spec.unit, $0, spec.unit, (skew ?? 0) * 1000)
        } ?? status.rawValue + " · Scostamento omesso"
        return PairedSignalComparison(
            id: spec.id, titleIt: spec.titleIt, unit: spec.unit,
            targetParameterId: spec.targetId, measuredParameterId: spec.measuredId,
            targetValue: targetValue, measuredValue: measuredValue, skewMs: skew.map { $0 * 1000 },
            maxAllowedSkewSec: maxAllowedSkewSec, deviationMeasuredMinusTarget: difference,
            status: status, summaryIt: summary, context: context
        )
    }

    public static func evaluateAll(
        samplesByParamId: [String: SamplePoint],
        maxAllowedSkewSec: Double = DiagnosticComparisonContext.maximumSkewSeconds,
        at date: Date? = nil
    ) -> [PairedSignalComparison] {
        let evaluatedAt = date ?? samplesByParamId.values.map(\.timestamp).max() ?? Date()
        return standardPairs.compactMap { spec in
            guard samplesByParamId[spec.targetId] != nil || samplesByParamId[spec.measuredId] != nil else { return nil }
            return evaluatePair(spec: spec, samplesByParamId: samplesByParamId, maxAllowedSkewSec: maxAllowedSkewSec, at: evaluatedAt)
        }
    }
}
