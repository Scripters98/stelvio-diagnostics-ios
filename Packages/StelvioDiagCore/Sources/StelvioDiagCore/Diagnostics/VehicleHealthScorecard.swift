import Foundation

public enum SubsystemHealthStatus: String, Codable, Sendable, Equatable {
    case optimal = "Ottimale"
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

    public init(id: String, nameIt: String, status: SubsystemHealthStatus, scoreImpact: Int, summaryIt: String, measuredDetailIt: String) {
        self.id = id
        self.nameIt = nameIt
        self.status = status
        self.scoreImpact = scoreImpact
        self.summaryIt = summaryIt
        self.measuredDetailIt = measuredDetailIt
    }
}

public struct VehicleHealthReport: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let overallScore: Int
    public let headlineIt: String
    public let subsystems: [SubsystemHealthItem]

    public init(generatedAt: Date = Date(), overallScore: Int, headlineIt: String, subsystems: [SubsystemHealthItem]) {
        self.generatedAt = generatedAt
        self.overallScore = overallScore
        self.headlineIt = headlineIt
        self.subsystems = subsystems
    }
}

/// Pagella rapida in 1 tap dei 5 sottosistemi critici di Alfa Romeo Stelvio 2.2 JTDm (949).
public enum VehicleHealthEvaluator {
    public static func evaluate(
        latestValues: [String: Double],
        koeoValues: [String: Double],
        dtcs: [DTCRecord],
        ecuStates: [ECUCommunicationState]
    ) -> VehicleHealthReport {
        var items: [SubsystemHealthItem] = []

        // 1. DPF & Sensore ΔP
        let dpKoeo = koeoValues["ecm_dpf_diff_pressure"]
        let dpLive = latestValues["ecm_dpf_diff_pressure"]
        let soot = latestValues["ecm_dpf_soot_grams"]
        let clog = latestValues["ecm_dpf_clogging_pct"]
        let meanDist = latestValues["ecm_dpf_mean_distance"]
        let dpfDTCs = dtcs.filter { ["P244A", "P244B", "P2463", "P2002", "P14D1", "P2452", "P2453"].contains($0.code) }
        if dpKoeo != nil || dpLive != nil || soot != nil || clog != nil || !dpfDTCs.isEmpty {
            var penalty = 0
            var note = "Parametri DPF coerenti."
            var st: SubsystemHealthStatus = .optimal
            if (dpKoeo ?? 0) > 3.0 {
                penalty += 20
                st = .warning
                note = String(format: "Offset ΔP KOEO anomalo (%.0f mbar > 3 mbar).", dpKoeo ?? 0)
            }
            if (meanDist ?? 999) < 120 {
                penalty += 15
                st = .warning
                note = String(format: "Rigenerazioni molto ravvicinate (media %.0f km).", meanDist ?? 0)
            }
            if !dpfDTCs.isEmpty {
                penalty += 25
                st = .critical
                note = "DTC DPF attivi: \(dpfDTCs.map(\.code).joined(separator: ", "))."
            }
            items.append(SubsystemHealthItem(
                id: "health_dpf",
                nameIt: "DPF & Sensore ΔP",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "Fuliggine: \(soot.map { String(format: "%.1fg", $0) } ?? "-") · Intas: \(clog.map { String(format: "%.0f%%", $0) } ?? "-") · ΔP live: \(dpLive.map { String(format: "%.0fmbar", $0) } ?? "-") · ΔP KOEO: \(dpKoeo.map { String(format: "%.0fmbar", $0) } ?? "-")"
            ))
        } else {
            items.append(SubsystemHealthItem(id: "health_dpf", nameIt: "DPF & Sensore ΔP", status: .unavailable, scoreImpact: 0, summaryIt: "In attesa lettura DPF.", measuredDetailIt: "-"))
        }

        // 2. Batteria IBS & Caduta Tensione Baule -> Cofano (critica su Giorgio!)
        let vEcm = latestValues["ecm_voltage_internal"]
        let vIbs = latestValues["bcm_voltage_ibs"]
        let soc = latestValues["bcm_soc_ibs"]
        let rpm = latestValues["ecm_rpm"] ?? latestValues["obd_rpm_010c"]
        if vEcm != nil || vIbs != nil || soc != nil {
            var penalty = 0
            var st: SubsystemHealthStatus = .optimal
            var note = "Alimentazione e sensore IBS stabili."
            if let vEcm, let vIbs, (vIbs - vEcm) > 0.55 {
                penalty += 15
                st = .warning
                note = String(format: "Caduta di tensione eccessiva IBS→ECM (%.2f V): verificare relè/masse o polo baule.", vIbs - vEcm)
            }
            if let soc, soc < 70 {
                penalty += 15
                st = .warning
                note = String(format: "SoC batteria basso (%.0f%%): rischio errori CAN/Start&Stop disattivato.", soc)
            }
            if let vCheck = vEcm ?? vIbs, let rpm {
                if rpm < 100 && vCheck < 12.1 {
                    penalty += 20
                    st = .critical
                    note = String(format: "Tensione a quadro acceso bassa (%.2f V < 12.1 V).", vCheck)
                } else if rpm > 600 && vCheck < 13.3 {
                    penalty += 15
                    st = .warning
                    note = String(format: "Alternatore/ricarica IBS bassa a motore acceso (%.2f V).", vCheck)
                }
            }
            items.append(SubsystemHealthItem(
                id: "health_battery",
                nameIt: "Batteria IBS & Alimentazione",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "V.ECM: \(vEcm.map { String(format: "%.2fV", $0) } ?? "-") · V.IBS: \(vIbs.map { String(format: "%.2fV", $0) } ?? "-") · SoC: \(soc.map { String(format: "%.0f%%", $0) } ?? "-")"
            ))
        } else {
            items.append(SubsystemHealthItem(id: "health_battery", nameIt: "Batteria IBS & Alimentazione", status: .unavailable, scoreImpact: 0, summaryIt: "In attesa lettura tensioni.", measuredDetailIt: "-"))
        }

        // 3. Iniezione, Rail & Bilanciamento Cilindri
        let cVals = [1, 2, 3, 4].compactMap { latestValues["ecm_inj_corr_\($0)"] }
        let railReq = latestValues["ecm_rail_target"]
        let railMeas = latestValues["ecm_rail_measured"]
        if !cVals.isEmpty || (railReq != nil && railMeas != nil) {
            let maxCorr = cVals.map { abs($0) }.max() ?? 0
            let railDiff = (railReq != nil && railMeas != nil) ? abs(railReq! - railMeas!) : 0
            var penalty = 0
            var st: SubsystemHealthStatus = .optimal
            var note = "Bilanciamento iniettori e pressione rail nella norma."
            if maxCorr > 1.5 {
                penalty += 20
                st = .critical
                note = String(format: "Correzione iniettore elevata (±%.2f mm³/ciclo > 1.50).", maxCorr)
            } else if maxCorr > 1.0 {
                penalty += 8
                st = .warning
                note = String(format: "Lieve deriva correzione iniettore (±%.2f mm³/ciclo).", maxCorr)
            }
            if railDiff > 60 {
                penalty += 20
                st = .critical
                note = String(format: "Scarto pressione rail elevato (%.0f bar).", railDiff)
            }
            items.append(SubsystemHealthItem(
                id: "health_inj",
                nameIt: "Iniezione & Alta Pressione Rail",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: String(format: "Max corr: ±%.2f mm³ · Scarto Rail: %.0f bar", maxCorr, railDiff)
            ))
        } else {
            items.append(SubsystemHealthItem(id: "health_inj", nameIt: "Iniezione & Alta Pressione Rail", status: .unavailable, scoreImpact: 0, summaryIt: "In attesa dati iniezione.", measuredDetailIt: "-"))
        }

        // 4. Termico, Termostato & Olio Motore
        let ect = latestValues["ecm_coolant_temp"]
        let oilLife = latestValues["ecm_oil_degradation"]
        let oilSw = latestValues["ecm_oil_pressure_switch"]
        let oilDTCs = dtcs.filter { ["P0520", "P0521", "P0524", "P06DA"].contains($0.code) }
        if ect != nil || oilLife != nil || !oilDTCs.isEmpty {
            var penalty = 0
            var st: SubsystemHealthStatus = .optimal
            var note = "Valutazione basata sui dati di temperatura e manutenzione disponibili."
            if let oilLife, oilLife < 15 {
                penalty += 15
                st = .warning
                note = String(format: "Vita residua olio stimata al %.0f%%. Controllare lo scadenzario del tagliando.", oilLife)
            }
            if !oilDTCs.isEmpty {
                penalty += 35
                st = .critical
                note = "Allarme lubrificazione (\(oilDTCs.map(\.code).joined(separator: ", "))): verifica fisica con manometro."
            }
            items.append(SubsystemHealthItem(
                id: "health_oil_therm",
                nameIt: "Termico & Lubrificazione",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "ECT: \(ect.map { String(format: "%.1f°C", $0) } ?? "-") · Vita olio: \(oilLife.map { String(format: "%.0f%%", $0) } ?? "-") · Switch: \(oilSw.map { String(format: "%.0f", $0) } ?? "-")"
            ))
        } else {
            items.append(SubsystemHealthItem(id: "health_oil_therm", nameIt: "Termico & Lubrificazione", status: .unavailable, scoreImpact: 0, summaryIt: "In attesa dati olio/acqua.", measuredDetailIt: "-"))
        }

        // 5. Pneumatici TPMS & Rete CAN
        let tpms = ["tpms_press_fl", "tpms_press_fr", "tpms_press_rl", "tpms_press_rr"].compactMap { latestValues[$0] }
        let reachCount = ecuStates.filter { $0.status == .reachable }.count
        if !tpms.isEmpty || !ecuStates.isEmpty {
            var penalty = 0
            var st: SubsystemHealthStatus = .optimal
            var note = "Pressioni pneumatici e rete C1-CAN regolari."
            if let minP = tpms.min(), let maxP = tpms.max(), (minP < 2.0 || (maxP - minP) > 0.35) {
                penalty += 10
                st = .warning
                note = String(format: "Squilibrio o pressione bassa TPMS (min %.2f / max %.2f bar).", minP, maxP)
            }
            items.append(SubsystemHealthItem(
                id: "health_tpms_can",
                nameIt: "TPMS & Rete Centraline",
                status: st,
                scoreImpact: penalty,
                summaryIt: note,
                measuredDetailIt: "TPMS: \(tpms.map { String(format: "%.2f", $0) }.joined(separator: "/")) bar · Moduli OK: \(reachCount)"
            ))
        }

        let totalPenalty = items.reduce(0) { $0 + $1.scoreImpact }
        let score = max(0, min(100, 100 - totalPenalty))
        let headline: String
        let evaluated = items.filter { $0.status != .unavailable }.count
        if evaluated < 5 {
            headline = "Valutazione parziale: sottosistemi con dati disponibili \(evaluated)/5. Il punteggio riguarda i dati acquisiti."
        } else if score >= 85 {
            headline = "Stato vettura buono (\(score)/100): nessuna criticità immediata."
        } else if score >= 60 {
            headline = "Attenzione consigliata (\(score)/100): verifiche mirate su alcuni sottosistemi."
        } else {
            headline = "Stato critico (\(score)/100): intervenire sulle anomalie segnalate."
        }
        return VehicleHealthReport(overallScore: score, headlineIt: headline, subsystems: items)
    }
}
