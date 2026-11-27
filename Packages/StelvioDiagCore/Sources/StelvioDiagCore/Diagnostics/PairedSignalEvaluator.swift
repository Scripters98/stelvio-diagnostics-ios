import Foundation

public enum PairedSignalStatus: String, Codable, Sendable, Equatable {
    case aligned = "Coppia sincrona valida"
    case excessiveSkew = "Scarto temporale eccessivo"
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
        summaryIt: String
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
        PairSpec(id: "egr_pos", titleIt: "Valvola EGR (Obiettivo vs Misurato)", unit: "%", targetId: "ecm_egr_target", measuredId: "ecm_egr_measured")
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
        maxAllowedSkewSec: Double = 1.2
    ) -> PairedSignalComparison {
        let tSample = samplesByParamId[spec.targetId]
        let mSample = samplesByParamId[spec.measuredId]
        let tVal = tSample?.value
        let mVal = mSample?.value

        guard tVal != nil || mVal != nil else {
            return PairedSignalComparison(
                id: spec.id,
                titleIt: spec.titleIt,
                unit: spec.unit,
                targetParameterId: spec.targetId,
                measuredParameterId: spec.measuredId,
                targetValue: nil,
                measuredValue: nil,
                skewMs: nil,
                maxAllowedSkewSec: maxAllowedSkewSec,
                deviationMeasuredMinusTarget: nil,
                status: .missingBoth,
                summaryIt: "Obiettivo e misurato assenti"
            )
        }
        guard let targetVal = tVal, let tPoint = tSample else {
            return PairedSignalComparison(
                id: spec.id,
                titleIt: spec.titleIt,
                unit: spec.unit,
                targetParameterId: spec.targetId,
                measuredParameterId: spec.measuredId,
                targetValue: nil,
                measuredValue: mVal,
                skewMs: nil,
                maxAllowedSkewSec: maxAllowedSkewSec,
                deviationMeasuredMinusTarget: nil,
                status: .missingTarget,
                summaryIt: "Scostamento non calcolabile: obiettivo assente"
            )
        }
        guard let measVal = mVal, let mPoint = mSample else {
            return PairedSignalComparison(
                id: spec.id,
                titleIt: spec.titleIt,
                unit: spec.unit,
                targetParameterId: spec.targetId,
                measuredParameterId: spec.measuredId,
                targetValue: targetVal,
                measuredValue: nil,
                skewMs: nil,
                maxAllowedSkewSec: maxAllowedSkewSec,
                deviationMeasuredMinusTarget: nil,
                status: .missingMeasured,
                summaryIt: "Scostamento non calcolabile: valore misurato assente"
            )
        }

        let skewSec = abs(mPoint.timestamp.timeIntervalSince(tPoint.timestamp))
        let skewMs = skewSec * 1000.0
        if skewSec > maxAllowedSkewSec {
            return PairedSignalComparison(
                id: spec.id,
                titleIt: spec.titleIt,
                unit: spec.unit,
                targetParameterId: spec.targetId,
                measuredParameterId: spec.measuredId,
                targetValue: targetVal,
                measuredValue: measVal,
                skewMs: skewMs,
                maxAllowedSkewSec: maxAllowedSkewSec,
                deviationMeasuredMinusTarget: nil,
                status: .excessiveSkew,
                summaryIt: String(format: "Campioni troppo distanti nel tempo (Δt %.2f s > %.1f s): scostamento omesso", skewSec, maxAllowedSkewSec)
            )
        }

        let dev = measVal - targetVal
        return PairedSignalComparison(
            id: spec.id,
            titleIt: spec.titleIt,
            unit: spec.unit,
            targetParameterId: spec.targetId,
            measuredParameterId: spec.measuredId,
            targetValue: targetVal,
            measuredValue: measVal,
            skewMs: skewMs,
            maxAllowedSkewSec: maxAllowedSkewSec,
            deviationMeasuredMinusTarget: dev,
            status: .aligned,
            summaryIt: String(format: "Obiet %.1f vs Mis %.1f %@ → Scarto %+.1f %@ (Δt %.0f ms)", targetVal, measVal, spec.unit, dev, spec.unit, skewMs)
        )
    }

    public static func evaluateAll(
        samplesByParamId: [String: SamplePoint],
        maxAllowedSkewSec: Double = 1.2
    ) -> [PairedSignalComparison] {
        standardPairs.compactMap { spec in
            if samplesByParamId[spec.targetId] == nil && samplesByParamId[spec.measuredId] == nil {
                return nil
            }
            return evaluatePair(spec: spec, samplesByParamId: samplesByParamId, maxAllowedSkewSec: maxAllowedSkewSec)
        }
    }
}
