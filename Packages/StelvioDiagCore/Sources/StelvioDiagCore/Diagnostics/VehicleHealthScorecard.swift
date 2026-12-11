import Foundation

public enum SubsystemHealthStatus: String, Codable, Sendable, Equatable {
    case optimal = "Ottimale"
    case partialData = "Dati parziali"
    case warning = "Da controllare"
    case critical = "Anomalia"
    case unavailable = "Dati assenti"
}

public struct SubsystemHealthItem: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let nameIt: String
    public let status: SubsystemHealthStatus
    public let scoreImpact: Int
    public let summaryIt: String
    public let measuredDetailIt: String
    public let detectedDTCs: [String]
    public let dataAvailabilityIt: String
    public let measuredSignalsIt: String
    public let ecuEstimatedSignalsIt: String
    public let missingSignalsIt: [String]

    public init(
        id: String,
        nameIt: String,
        status: SubsystemHealthStatus,
        scoreImpact: Int,
        summaryIt: String,
        measuredDetailIt: String,
        detectedDTCs: [String] = [],
        dataAvailabilityIt: String = "",
        measuredSignalsIt: String = "",
        ecuEstimatedSignalsIt: String = "",
        missingSignalsIt: [String] = []
    ) {
        self.id = id
        self.nameIt = nameIt
        self.status = status
        self.scoreImpact = scoreImpact
        self.summaryIt = summaryIt
        self.measuredDetailIt = measuredDetailIt
        self.detectedDTCs = detectedDTCs
        self.dataAvailabilityIt = dataAvailabilityIt
        self.measuredSignalsIt = measuredSignalsIt
        self.ecuEstimatedSignalsIt = ecuEstimatedSignalsIt
        self.missingSignalsIt = missingSignalsIt
    }

    enum CodingKeys: String, CodingKey {
        case id, nameIt, status, scoreImpact, summaryIt, measuredDetailIt
        case detectedDTCs, dataAvailabilityIt, measuredSignalsIt, ecuEstimatedSignalsIt, missingSignalsIt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        nameIt = try c.decode(String.self, forKey: .nameIt)
        status = try c.decode(SubsystemHealthStatus.self, forKey: .status)
        scoreImpact = try c.decode(Int.self, forKey: .scoreImpact)
        summaryIt = try c.decode(String.self, forKey: .summaryIt)
        measuredDetailIt = try c.decode(String.self, forKey: .measuredDetailIt)
        detectedDTCs = try c.decodeIfPresent([String].self, forKey: .detectedDTCs) ?? []
        dataAvailabilityIt = try c.decodeIfPresent(String.self, forKey: .dataAvailabilityIt) ?? ""
        measuredSignalsIt = try c.decodeIfPresent(String.self, forKey: .measuredSignalsIt) ?? ""
        ecuEstimatedSignalsIt = try c.decodeIfPresent(String.self, forKey: .ecuEstimatedSignalsIt) ?? ""
        missingSignalsIt = try c.decodeIfPresent([String].self, forKey: .missingSignalsIt) ?? []
    }
}

public struct VehicleHealthReport: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let overallScore: Int
    public let headlineIt: String
    public let dtcSummaryIt: String
    public let subsystems: [SubsystemHealthItem]

    public init(
        generatedAt: Date = Date(),
        overallScore: Int,
        headlineIt: String,
        dtcSummaryIt: String = "0 DTC rilevati",
        subsystems: [SubsystemHealthItem]
    ) {
        self.generatedAt = generatedAt
        self.overallScore = overallScore
        self.headlineIt = headlineIt
        self.dtcSummaryIt = dtcSummaryIt
        self.subsystems = subsystems
    }

    enum CodingKeys: String, CodingKey {
        case generatedAt, overallScore, headlineIt, dtcSummaryIt, subsystems
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        overallScore = try c.decode(Int.self, forKey: .overallScore)
        headlineIt = try c.decode(String.self, forKey: .headlineIt)
        dtcSummaryIt = try c.decodeIfPresent(String.self, forKey: .dtcSummaryIt) ?? "DTC non specificati"
        subsystems = try c.decode([SubsystemHealthItem].self, forKey: .subsystems)
    }
}

/// Pagella copertura reale dei 5 sottosistemi critici di Alfa Romeo Stelvio 2.2 JTDm (949):
/// separa rigorosamente DTC rilevati, disponibilità dati, valori misurati da sensore, stime ECU e dati assenti.
public enum VehicleHealthEvaluator {
    public static func evaluate(
        latestValues: [String: Double],
        koeoValues: [String: Double],
        dtcs: [DTCRecord],
        ecuStates: [ECUCommunicationState],
        pairedComparisons: [PairedSignalComparison] = [],
        koeoZero: KOEODPFZeroCalibration? = nil
    ) -> VehicleHealthReport {
        var items: [SubsystemHealthItem] = []

        // 1. DPF & Sensore ΔP
        let dpLive = latestValues["ecm_dpf_diff_pressure"]
        let dpKoeo = koeoZero?.offsetMbar ?? koeoValues["ecm_dpf_diff_pressure"]
        let dpEffective = dpLive ?? dpKoeo
        let tempUp = latestValues["ecm_dpf_temp_up"]
        let soot = latestValues["ecm_dpf_soot_grams"]
        let clog = latestValues["ecm_dpf_clogging_pct"]
        let meanDist = latestValues["ecm_dpf_mean_distance"]
        let dpfDTCs = dtcs.filter { ["P244A", "P244B", "P2463", "P2002", "P14D1", "P2452", "P2453"].contains($0.code) }.map(\.code)

        var dpfMissing: [String] = []
        if dpEffective == nil { dpfMissing.append("Pressione differenziale DPF (2218E2)") }
        if soot == nil { dpfMissing.append("Fuliggine stimata (2218AA)") }
        if clog == nil { dpfMissing.append("Intasamento % (2218E4)") }
        let dpfAvailableCount = 3 - dpfMissing.count

        let dpfMeasuredStr: String = {
            var parts: [String] = []
            if let dpLive { parts.append(String(format: "ΔP %.0f mbar", dpLive)) }
            if let dpKoeo { parts.append(String(format: "ΔP KOEO %.0f mbar", dpKoeo)) }
            if let tempUp { parts.append(String(format: "T.DPF %.1f °C", tempUp)) }
            return parts.isEmpty ? "Misurati sensore: assenti" : "Misurati sensore: " + parts.joined(separator: " · ")
        }()
        let dpfEstStr: String = {
            var parts: [String] = []
            if let soot { parts.append(String(format: "Fuliggine %.1f g", soot)) }
            if let clog { parts.append(String(format: "Intasamento %.1f%%", clog)) }
            if let meanDist { parts.append(String(format: "Media %.0f km", meanDist)) }
            return parts.isEmpty ? "Stime ECU: assenti" : "Stime ECU: " + parts.joined(separator: " · ")
        }()

        if dpEffective != nil || soot != nil || clog != nil || !dpfDTCs.isEmpty {
            var penalty = 0
            var st: SubsystemHealthStatus = .optimal
            var note = "Parametri DPF misurati e stimati coerenti."

            if (soot != nil || clog != nil) && dpEffective == nil {
                st = .partialData
                note = "DPF — dati parziali. Pressione differenziale assente"
            } else if dpEffective != nil && soot == nil && clog == nil {
                st = .partialData
                note = "DPF — dati parziali. Stime fuliggine/intasamento assenti"
            }

            if let dpKoeo, abs(dpKoeo) > 3.0 {
                penalty += 20
                if st != .critical { st = .warning }
                note = String(format: "Offset ΔP KOEO anomalo (%+.0f mbar oltre ±2 mbar).", dpKoeo)
            }
            if let meanDist, meanDist < 120 {
                penalty += 15
                if st == .optimal { st = .warning }
                if dpEffective != nil {
                    note = String(format: "Rigenerazioni ravvicinate (media %.0f km).", meanDist)
                }
            }
            if !dpfDTCs.isEmpty {
                penalty += 25
                st = .critical
                note = "DTC DPF rilevati (\(dpfDTCs.joined(separator: ", ")))." + (dpEffective == nil ? " Pressione differenziale assente." : "")
            }
            items.append(SubsystemHealthItem(
                id: "health_dpf",
                nameIt: "DPF & Sensore ΔP",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "\(dpfMeasuredStr) | \(dpfEstStr)",
                detectedDTCs: dpfDTCs,
                dataAvailabilityIt: "Copertura DPF: \(dpfAvailableCount)/3 segnali chiave" + (dpfMissing.isEmpty ? "" : " (assenti: \(dpfMissing.joined(separator: ", ")))"),
                measuredSignalsIt: dpfMeasuredStr,
                ecuEstimatedSignalsIt: dpfEstStr,
                missingSignalsIt: dpfMissing
            ))
        } else {
            items.append(SubsystemHealthItem(
                id: "health_dpf",
                nameIt: "DPF & Sensore ΔP",
                status: .unavailable,
                scoreImpact: 0,
                summaryIt: "DPF — dati assenti (2218E2, 2218AA, 2218E4 non letti).",
                measuredDetailIt: "Misurati sensore: assenti | Stime ECU: assenti",
                detectedDTCs: [],
                dataAvailabilityIt: "Copertura DPF: 0/3 segnali chiave",
                measuredSignalsIt: "Misurati sensore: assenti",
                ecuEstimatedSignalsIt: "Stime ECU: assenti",
                missingSignalsIt: dpfMissing
            ))
        }

        // 2. Batteria IBS & Caduta Tensione Baule -> Cofano
        let vEcm = latestValues["ecm_voltage_internal"]
        let vIbs = latestValues["bcm_voltage_ibs"]
        let soc = latestValues["bcm_soc_ibs"]
        let rpm = latestValues["ecm_rpm"] ?? latestValues["obd_rpm_010c"] ?? 0
        let batDTCs = dtcs.filter { ["P0562", "P0563", "U0140"].contains($0.code) }.map(\.code)
        var batMissing: [String] = []
        if vEcm == nil { batMissing.append("Tensione ECM (221955)") }
        if vIbs == nil { batMissing.append("Tensione IBS (221005)") }
        if soc == nil { batMissing.append("SoC IBS (221005)") }

        if vEcm != nil || vIbs != nil || soc != nil || !batDTCs.isEmpty {
            var penalty = 0
            var st: SubsystemHealthStatus = (vEcm == nil || vIbs == nil) ? .partialData : .optimal
            var note = st == .partialData
                ? "Alimentazione — dati parziali (\(batMissing.joined(separator: ", ")) assente)."
                : "Alimentazione e sensore IBS stabili."
            if let vEcm, let vIbs, (vIbs - vEcm) > 0.55 {
                penalty += 15
                st = .warning
                note = String(format: "Caduta di tensione IBS→ECM (%.2f V): verificare relè/masse.", vIbs - vEcm)
            }
            if let soc, soc < 70 {
                penalty += 15
                st = .warning
                note = String(format: "SoC batteria basso (%.0f%%).", soc)
            }
            if let vCheck = vEcm ?? vIbs {
                if rpm < 100 && vCheck < 12.1 {
                    penalty += 20
                    st = .critical
                    note = String(format: "Tensione KOEO bassa (%.2f V < 12.1 V).", vCheck)
                } else if rpm > 600 && vCheck < 13.3 {
                    penalty += 15
                    st = .warning
                    note = String(format: "Ricarica alternatore/IBS bassa a motore acceso (%.2f V).", vCheck)
                }
            }
            let measStr = "Misurati sensore: V.ECM \(vEcm.map { String(format: "%.2fV", $0) } ?? "assente") · V.IBS \(vIbs.map { String(format: "%.2fV", $0) } ?? "assente")"
            let estStr = "Stime ECU: SoC \(soc.map { String(format: "%.0f%%", $0) } ?? "assente")"
            items.append(SubsystemHealthItem(
                id: "health_battery",
                nameIt: "Batteria IBS & Alimentazione",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "\(measStr) | \(estStr)",
                detectedDTCs: batDTCs,
                dataAvailabilityIt: "Copertura Alimentazione: \(3 - batMissing.count)/3 segnali",
                measuredSignalsIt: measStr,
                ecuEstimatedSignalsIt: estStr,
                missingSignalsIt: batMissing
            ))
        } else {
            items.append(SubsystemHealthItem(
                id: "health_battery",
                nameIt: "Batteria IBS & Alimentazione",
                status: .unavailable,
                scoreImpact: 0,
                summaryIt: "Alimentazione — dati assenti.",
                measuredDetailIt: "Misurati sensore: assenti | Stime ECU: assenti",
                detectedDTCs: batDTCs,
                dataAvailabilityIt: "Copertura Alimentazione: 0/3 segnali",
                measuredSignalsIt: "Misurati sensore: assenti",
                ecuEstimatedSignalsIt: "Stime ECU: assenti",
                missingSignalsIt: batMissing
            ))
        }

        // 3. Iniezione, Rail & Bilanciamento Cilindri (usa coppia Rail sincrona se disponibile)
        let cVals = [1, 2, 3, 4].compactMap { latestValues["ecm_inj_corr_\($0)"] }
        let railPair = pairedComparisons.first { $0.id == "rail_pressure" }
        let railReq = latestValues["ecm_rail_target"]
        let railMeas = latestValues["ecm_rail_measured"]
        let injDTCs = dtcs.filter { ["P0087", "P0088", "P0201", "P0202", "P0203", "P0204"].contains($0.code) }.map(\.code)
        var injMissing: [String] = []
        if cVals.count < 4 { injMissing.append("Correzioni cilindri (\(cVals.count)/4)") }
        if railMeas == nil { injMissing.append("Rail misurato (221947)") }
        if railReq == nil { injMissing.append("Rail obiettivo (221946)") }

        if !cVals.isEmpty || railMeas != nil || railReq != nil || !injDTCs.isEmpty {
            let maxCorr = cVals.map { abs($0) }.max() ?? 0
            let alignedRailDiff: Double? = {
                if let railPair {
                    return railPair.deviationMeasuredMinusTarget.map { abs($0) }
                }
                if let r = railReq, let m = railMeas { return abs(m - r) }
                return nil
            }()
            var penalty = 0
            var st: SubsystemHealthStatus = injMissing.isEmpty ? .optimal : .partialData
            var note = st == .partialData
                ? "Iniezione — dati parziali (\(injMissing.joined(separator: ", ")) assente)."
                : "Bilanciamento iniettori e pressione rail nella norma."
            if maxCorr > 1.5 {
                penalty += 20
                st = .critical
                note = String(format: "Correzione iniettore elevata (±%.2f mm³/ciclo > 1.50).", maxCorr)
            } else if maxCorr > 1.0 {
                penalty += 8
                if st != .critical { st = .warning }
                note = String(format: "Lieve deriva correzione iniettore (±%.2f mm³/ciclo).", maxCorr)
            }
            if let diff = alignedRailDiff, diff > 60 {
                penalty += 20
                st = .critical
                note = String(format: "Scarto pressione rail sincrono elevato (%.0f bar).", diff)
            }
            let measStr = "Misurati sensore: Rail \(railMeas.map { String(format: "%.1f bar", $0) } ?? "assente")"
            let estStr = "Stime ECU: Corr. max \(cVals.isEmpty ? "assente" : String(format: "±%.2f mm³", maxCorr)) · Scarto Rail \(alignedRailDiff.map { String(format: "%.1f bar", $0) } ?? "non allineato/assente")"
            items.append(SubsystemHealthItem(
                id: "health_inj",
                nameIt: "Iniezione & Alta Pressione Rail",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "\(measStr) | \(estStr)",
                detectedDTCs: injDTCs,
                dataAvailabilityIt: "Copertura Iniezione: \(cVals.count)/4 iniettori, Rail \(railMeas != nil && railReq != nil ? "completo" : "parziale/assente")",
                measuredSignalsIt: measStr,
                ecuEstimatedSignalsIt: estStr,
                missingSignalsIt: injMissing
            ))
        } else {
            items.append(SubsystemHealthItem(
                id: "health_inj",
                nameIt: "Iniezione & Alta Pressione Rail",
                status: .unavailable,
                scoreImpact: 0,
                summaryIt: "Iniezione — dati assenti.",
                measuredDetailIt: "Misurati sensore: assenti | Stime ECU: assenti",
                detectedDTCs: injDTCs,
                dataAvailabilityIt: "Copertura Iniezione: 0 canali",
                measuredSignalsIt: "Misurati sensore: assenti",
                ecuEstimatedSignalsIt: "Stime ECU: assenti",
                missingSignalsIt: injMissing
            ))
        }

        // 4. Termico, Termostato & Olio Motore (223813 = qualità/vita residua olio: 100% olio nuovo, < 15% da sostituire; 0x4B2 = P/T olio live)
        let ect = latestValues["ecm_coolant_temp"]
        let oilLife = latestValues["ecm_oil_degradation"]
        let oilSw = latestValues["ecm_oil_pressure_switch"]
        let oilPressBar = latestValues["can_oil_pressure_bar"]
        let oilTempC = latestValues["can_oil_temp_c"]
        let oilDTCs = dtcs.filter { ["P0520", "P0521", "P0524", "P06DA", "P0128", "U05AA"].contains($0.code) }.map(\.code)
        var oilMissing: [String] = []
        if ect == nil { oilMissing.append("T. refrigerante (221003)") }
        if oilLife == nil { oilMissing.append("Qualità olio (223813)") }
        if oilSw == nil && oilPressBar == nil { oilMissing.append("Switch/Pressione olio (22194D/0x4B2)") }

        if ect != nil || oilLife != nil || oilSw != nil || oilPressBar != nil || oilTempC != nil || !oilDTCs.isEmpty {
            var penalty = 0
            var st: SubsystemHealthStatus = oilMissing.isEmpty ? .optimal : .partialData
            var note = st == .partialData
                ? "Termico & Olio — dati parziali (\(oilMissing.joined(separator: ", ")) assente)."
                : "Gestione termica e qualità olio regolari."
            if let oilLife, oilLife < 15.0 {
                penalty += 15
                if st != .critical { st = .warning }
                note = String(format: "Vita residua olio bassa (%.0f%% < 15%%): programmare tagliando.", oilLife)
            }
            if let oilPressBar, rpm > 700, oilPressBar < 1.1 {
                penalty += 30
                st = .critical
                note = String(format: "Pressione olio bassa a motore acceso (%.1f bar a %.0f rpm): verifica immediata con manometro meccanico.", oilPressBar, rpm)
            }
            if let oilTempC, oilTempC > 130.0 {
                penalty += 15
                if st != .critical { st = .warning }
                note = String(format: "Temperatura olio elevata (%.0f °C > 130 °C).", oilTempC)
            }
            if !oilDTCs.isEmpty {
                penalty += 35
                st = .critical
                note = "DTC Termico/Lubrificazione rilevati (\(oilDTCs.joined(separator: ", "))): verifica fisica richiesta."
            }
            var measParts: [String] = [
                "ECT \(ect.map { String(format: "%.1f°C", $0) } ?? "assente")",
                "Switch olio \(oilSw.map { String(format: "%.0f", $0) } ?? "assente")"
            ]
            if let oilPressBar { measParts.append(String(format: "P.Olio %.1f bar", oilPressBar)) }
            if let oilTempC { measParts.append(String(format: "T.Olio %.0f°C", oilTempC)) }
            let measStr = "Misurati sensore: " + measParts.joined(separator: " · ")
            let estStr = "Stime ECU: Qualità olio \(oilLife.map { String(format: "%.0f%%", $0) } ?? "assente")"
            items.append(SubsystemHealthItem(
                id: "health_oil_therm",
                nameIt: "Termico & Lubrificazione",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "\(measStr) | \(estStr)",
                detectedDTCs: oilDTCs,
                dataAvailabilityIt: "Copertura Termico/Olio: \(3 - oilMissing.count)/3 segnali",
                measuredSignalsIt: measStr,
                ecuEstimatedSignalsIt: estStr,
                missingSignalsIt: oilMissing
            ))
        } else {
            items.append(SubsystemHealthItem(
                id: "health_oil_therm",
                nameIt: "Termico & Lubrificazione",
                status: .unavailable,
                scoreImpact: 0,
                summaryIt: "Termico & Olio — dati assenti.",
                measuredDetailIt: "Misurati sensore: assenti | Stime ECU: assenti",
                detectedDTCs: oilDTCs,
                dataAvailabilityIt: "Copertura Termico/Olio: 0/3 segnali",
                measuredSignalsIt: "Misurati sensore: assenti",
                ecuEstimatedSignalsIt: "Stime ECU: assenti",
                missingSignalsIt: oilMissing
            ))
        }

        // 5. Pneumatici TPMS & Rete CAN
        let tpms = ["tpms_press_fl", "tpms_press_fr", "tpms_press_rl", "tpms_press_rr"].compactMap { latestValues[$0] }
        let reachCount = ecuStates.filter { $0.status == .reachable }.count
        if !tpms.isEmpty || reachCount > 0 {
            var penalty = 0
            var st: SubsystemHealthStatus = tpms.count == 4 ? .optimal : .partialData
            var note = tpms.count == 4
                ? "Pressioni pneumatici e rete C1-CAN regolari."
                : "TPMS & Rete — dati parziali (\(tpms.count)/4 ruote lette)."
            if let minP = tpms.min(), let maxP = tpms.max(), (minP < 2.0 || (maxP - minP) > 0.35) {
                penalty += 10
                st = .warning
                note = String(format: "Squilibrio o pressione bassa TPMS (min %.2f / max %.2f bar).", minP, maxP)
            }
            let measStr = tpms.isEmpty ? "Misurati sensore: TPMS assente" : "Misurati sensore: TPMS \(tpms.map { String(format: "%.2f", $0) }.joined(separator: "/")) bar"
            items.append(SubsystemHealthItem(
                id: "health_tpms_can",
                nameIt: "TPMS & Rete Centraline",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "\(measStr) | Moduli raggiungibili: \(reachCount)",
                detectedDTCs: [],
                dataAvailabilityIt: "Copertura TPMS: \(tpms.count)/4 ruote · Moduli C1-CAN: \(reachCount)",
                measuredSignalsIt: measStr,
                ecuEstimatedSignalsIt: "Stime ECU: n/a",
                missingSignalsIt: tpms.count == 4 ? [] : [" Ruote TPMS mancanti: \(4 - tpms.count)"]
            ))
        }

        let totalPenalty = items.reduce(0) { $0 + $1.scoreImpact }
        let partialCount = items.filter { $0.status == .partialData || $0.status == .unavailable }.count
        let score = max(0, min(100, 100 - totalPenalty))
        let dtcSummary = dtcs.isEmpty
            ? "DTC rilevati: nessuno (0 codici)"
            : "DTC rilevati (\(dtcs.count)): " + dtcs.map { "\($0.code) [\($0.ecu)]" }.joined(separator: ", ")

        let headline: String
        if score >= 85 && partialCount == 0 {
            headline = "Copertura completa (\(score)/100): nessuna criticità rilevata."
        } else if score >= 85 && partialCount > 0 {
            headline = "Nessuna anomalia attiva (\(score)/100), ma \(partialCount) sottosistemi hanno copertura dati parziale o assente."
        } else if score >= 60 {
            headline = "Attenzione consigliata (\(score)/100): verifiche mirate richieste."
        } else {
            headline = "Stato critico (\(score)/100): intervenire sulle anomalie segnalate."
        }
        return VehicleHealthReport(
            overallScore: score,
            headlineIt: headline,
            dtcSummaryIt: dtcSummary,
            subsystems: items
        )
    }
}
