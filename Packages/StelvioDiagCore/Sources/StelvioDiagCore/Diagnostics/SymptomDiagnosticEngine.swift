import Foundation

public enum DiagnosticVerdictKind: String, Codable, Sendable {
    case likelyRootCauseFound
    case multipleCompatibleHypotheses
    case insufficientData
}

public struct DiagnosticObservation: Codable, Sendable, Equatable, Identifiable {
    public var id: String { labelIt }
    public let labelIt: String
    public let measuredValue: String
    public let expectedReference: String
    public let interpretationIt: String
}

public struct DiagnosticHypothesis: Codable, Sendable, Equatable, Identifiable {
    public var id: String { titleIt }
    public let titleIt: String
    public let compatibilityScore: String
    public let supportingEvidenceIt: [String]
    public let discriminatingNextCheckIt: String
    public let independentPhysicalTestIt: String?
}

public struct SymptomAnalysisResult: Codable, Sendable, Equatable, Identifiable {
    public var id: String { symptomTitleIt }
    public let symptomTitleIt: String
    public let verdict: DiagnosticVerdictKind
    public let variantId: String
    public let summaryIt: String
    public let observations: [DiagnosticObservation]
    public let hypotheses: [DiagnosticHypothesis]
    public let nonConclusiveReasonIt: String?
}

/// Motore diagnostico ingegneristico specifico per Alfa Romeo Stelvio 2.2 JTDm Bosch EDC17C69.
public enum SymptomDiagnosticEngine {
    public static func analyze(
        variantId: String,
        verifiedCalibrationVariantId: String? = nil,
        dtcs: [DTCRecord],
        latestValues: [String: Double],
        koeoValues: [String: Double] = [:],
        pairedComparisons: [PairedSignalComparison] = [],
        koeoZero: KOEODPFZeroCalibration? = nil,
        symptomFocus: String? = nil
    ) -> [SymptomAnalysisResult] {
        var results: [SymptomAnalysisResult] = []
        let codes = Set(dtcs.map { $0.code.uppercased() })
        let effectiveVariant = verifiedCalibrationVariantId ?? variantId
        let isCalibrationVerified = (verifiedCalibrationVariantId != nil)

        // 1. DPF: rigenerazioni frequenti (~50 km), durata lampo (~3 min), sosta al 20% con ~10g
        let dpIdleOrLast = latestValues["ecm_dpf_diff_pressure"]
        let dpKoeo = koeoZero?.offsetMbar ?? koeoValues["ecm_dpf_diff_pressure"]
        let sootG = latestValues["ecm_dpf_soot_grams"]
        let clogPct = latestValues["ecm_dpf_clogging_pct"]
        let meanDist = latestValues["ecm_dpf_mean_distance"]
        let meanDurMin = latestValues["ecm_dpf_mean_duration"]
        let kmSinceRepl = latestValues["ecm_dpf_km_replacement"]
        let flowRegens = latestValues["ecm_dpf_flow_res_regens"]

        if symptomFocus == "dpf_fast_rise_50km" || codes.contains("P244B") || codes.contains("P2463") || codes.contains("P14D1") || (meanDist ?? 999) < 100 {
            results.append(analyzeDPFShortCycle(
                variantId: effectiveVariant,
                isCalibrationVerified: isCalibrationVerified,
                dpKoeo: dpKoeo,
                dpCurrent: dpIdleOrLast,
                sootG: sootG,
                clogPct: clogPct,
                meanDist: meanDist,
                meanDurMin: meanDurMin,
                kmSinceRepl: kmSinceRepl,
                flowRegens: flowRegens
            ))
        }

        // 2. Sovralimentazione insufficiente (P0299) con allineamento assoluto/relativo e coppie sincrone
        if symptomFocus == "p0299_underboost" || codes.contains("P0299") {
            results.append(analyzeUnderboost(variantId: effectiveVariant, values: latestValues, pairedComparisons: pairedComparisons))
        }

        // 3. Pressione olio / Solenoide pompa variabile
        if symptomFocus == "oil_pressure" || codes.contains("P0520") || codes.contains("P06DA") {
            results.append(analyzeOilPressure(variantId: variantId, dtcs: dtcs, values: latestValues))
        }

        // 4. U05AA pompa ausiliaria BT
        if symptomFocus == "u05aa_coolant_pump" || codes.contains("U05AA") {
            results.append(analyzeAuxiliaryCoolantPump(variantId: variantId, dtcs: dtcs))
        }

        // 5. Circuito termico / termostato principale (mancato raggiungimento soglia rigenerazione)
        if symptomFocus == "thermostat_cooling" || codes.contains("P0128") {
            results.append(analyzeThermostatCooling(variantId: variantId, values: latestValues))
        }

        // 6. Ruvidità a freddo / caso esplicitamente NON conclusivo se mancano guasti e scostamenti
        if symptomFocus == "inconclusive_cold_roughness" || results.isEmpty {
            results.append(evaluateColdRoughnessOrGeneral(variantId: variantId, dtcs: dtcs, values: latestValues))
        }

        return results
    }

    private static func analyzeDPFShortCycle(
        variantId: String,
        isCalibrationVerified: Bool,
        dpKoeo: Double?,
        dpCurrent: Double?,
        sootG: Double?,
        clogPct: Double?,
        meanDist: Double?,
        meanDurMin: Double?,
        kmSinceRepl: Double?,
        flowRegens: Double?
    ) -> SymptomAnalysisResult {
        var obs: [DiagnosticObservation] = []
        let calRuleNote = (isCalibrationVerified && variantId.contains("g142"))
            ? "Regola verificata su calibrazione letta 10SW043727 (PFltLd_facSotMeasMax_C = 8.192, residuo PFltLd_mSotResi_CUR = 3,5–4,9 g)"
            : "Soglie generiche 2.2 JTDm Euro 6b (identità SW 10SW043727 non ancora verificata via UDS F194)"

        obs.append(DiagnosticObservation(
            labelIt: "Stato verifica calibrazione ECU",
            measuredValue: isCalibrationVerified ? variantId : "Identità SW non verificata",
            expectedReference: "Verifica UDS $22 F194 / F188",
            interpretationIt: calRuleNote
        ))

        if dpKoeo == nil && dpCurrent == nil {
            obs.append(DiagnosticObservation(
                labelIt: "Pressione differenziale DPF (2218E2)",
                measuredValue: "Assente",
                expectedReference: "0 ± 2 mbar KOEO / 3–12 mbar minimo",
                interpretationIt: "DPF — dati parziali. Pressione differenziale assente: registrare lo zero a quadro acceso (MAR) e verificare risposta 62 18 E2."
            ))
        }
        if let dpKoeo {
            obs.append(DiagnosticObservation(
                labelIt: "ΔP DPF a quadro acceso / motore spento (KOEO)",
                measuredValue: String(format: "%.0f mbar", dpKoeo),
                expectedReference: "0 ± 2 mbar",
                interpretationIt: abs(dpKoeo) > 3 ? "Offset anomalo a portata gas nulla: indica zero sensore errato, condensa o tubo piegato." : "Zero sensore ΔP corretto."
            ))
        }
        if let dpCurrent {
            obs.append(DiagnosticObservation(
                labelIt: "ΔP DPF corrente",
                measuredValue: String(format: "%.0f mbar", dpCurrent),
                expectedReference: "3–10 mbar al minimo / 25–50 mbar a 2500 giri (DPF pulito)",
                interpretationIt: dpCurrent > 15 ? "Contropressione elevata rispetto al carico teorico." : "Contropressione compatibile con il carico."
            ))
        }
        if let sootG, let clogPct {
            obs.append(DiagnosticObservation(
                labelIt: "Confronto Fuliggine stimata (g) vs Intasamento %",
                measuredValue: String(format: "%.1f g vs %.1f%%", sootG, clogPct),
                expectedReference: "Soglia rigenerazione normale 22–24 g / 100%; fine ciclo ~3,5–4,9 g (20%)",
                interpretationIt: (clogPct >= 95 && sootG < 14) ? "Divergenza netta: % guidata dal sensore ΔP (PFltLd_swtFlwRstnRgn_C = 1), non dall'accumulo matematico." : "Coerenza tra stima in grammi e percentuale."
            ))
        }
        if let kmSinceRepl {
            obs.append(DiagnosticObservation(
                labelIt: "Km percorsi dall'ultimo reset 'Sostituzione DPF' (223806)",
                measuredValue: String(format: "%.0f km", kmSinceRepl),
                expectedReference: "Azzerare SOLO se il DPF è nuovo o lavato a banco",
                interpretationIt: kmSinceRepl < 2000 ? "Reset ceneri recente: se il filtro non è nuovo/lavato, la cenere residua falsa la resistenza flusso!" : "Storico ceneri coerente con la percorrenza."
            ))
        }

        var hyps: [DiagnosticHypothesis] = []
        if (dpKoeo ?? 0) > 3 {
            hyps.append(DiagnosticHypothesis(
                titleIt: "Offset sensore ΔP errato o condensa/tubicino pizzicato dopo smontaggio turbina",
                compatibilityScore: "Alta",
                supportingEvidenceIt: [
                    String(format: "ΔP KOEO letto %.0f mbar (> 3 mbar a motore spento).", dpKoeo ?? 0),
                    "Spiega la risalita rapida in 50 km tramite il ramo PFltLd_swtFlwRstnRgn_C (sensibilità 8.192 su 10SW043727)."
                ],
                discriminatingNextCheckIt: "Scollegare i due tubi sul sensore ΔP a quadro acceso: se resta > 2 mbar sostituire o riapprendere il sensore ΔP; se scende a 0 mbar ispezionare il tubo a valle.",
                independentPhysicalTestIt: "Manometro differenziale esterno collegato ai raccordi del sensore."
            ))
        }
        if (kmSinceRepl ?? 99999) < 2000 {
            hyps.append(DiagnosticHypothesis(
                titleIt: "Azzeramento 'Sostituzione DPF' eseguito su filtro usato (ceneri non bruciabili residue)",
                compatibilityScore: "Alta",
                supportingEvidenceIt: [
                    String(format: "DID 223806 indica solo %.0f km dall'ultima sostituzione.", kmSinceRepl ?? 0),
                    "Con soli ~10 g di fuliggine la rigenerazione si chiude in ~3 min al ~20% fisiologico (PFltLd_mSotResi_CUR = 3,5–4,9 g), ma la cenere mantiene alto il ΔP."
                ],
                discriminatingNextCheckIt: "Verificare se il filtro è stato lavato a banco. In caso contrario la centralina scambia la contropressione delle ceneri per fuliggine.",
                independentPhysicalTestIt: "Contropressione con manometro o verifica fisica/endoscopica intasamento da ceneri."
            ))
        }
        hyps.append(DiagnosticHypothesis(
            titleIt: "Micro-sfiato su manicotto intercooler/turbina o EGR parzialmente aperta post-rimontaggio",
            compatibilityScore: "Media",
            supportingEvidenceIt: [
                String(format: "Media rigenerazioni %.0f km / durata %.1f min (rigenerazioni da resistenza flusso: %.0f).", meanDist ?? 0, meanDurMin ?? 0, flowRegens ?? 0)
            ],
            discriminatingNextCheckIt: "Controllare in carico marcia 4a/5a Turbo Obiettivo vs Rilevato e posizione EGR rilevata (deve chiudersi a 0% sotto carico).",
            independentPhysicalTestIt: "Prova tenuta fumo/pressione su circuito aspirazione."
        ))

        return SymptomAnalysisResult(
            symptomTitleIt: "DPF: rigenerazioni frequenti (~50 km), durata ~3 min, ritorno al 20%",
            verdict: .multipleCompatibleHypotheses,
            variantId: variantId,
            summaryIt: "La centralina interrompe rapidamente la rigenerazione perché trova poca fuliggine reale (~10 g → 3 min → 20%), ma il ramo basato sulla resistenza al flusso (ΔP) raggiunge il 100% in ~50 km.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func analyzeUnderboost(
        variantId: String,
        values: [String: Double],
        pairedComparisons: [PairedSignalComparison] = []
    ) -> SymptomAnalysisResult {
        let rpm = values["ecm_rpm"] ?? values["obd_rpm_010c"] ?? 0
        let fuel = values["ecm_fuel_total"] ?? 0
        let baro = values["ecm_baro_pressure"] ?? 1000
        let reqAbs = values["ecm_boost_target"] ?? 0
        let measAbs = values["ecm_boost_measured"] ?? 0
        let reqRelBar = (reqAbs - baro) / 1000.0
        let measRelBar = (measAbs - baro) / 1000.0
        let mapPair = pairedComparisons.first { $0.id == "map_boost" }
        // Se sono presenti campioni con timestamp ma lo scarto temporale supera la finestra sincrona, non usa una differenza fuorviante
        let deltaMbar: Double = {
            if let mapPair {
                if let alignedDev = mapPair.deviationMeasuredMinusTarget {
                    return -alignedDev // deficit = target - measured
                }
                return 0
            }
            return reqAbs - measAbs
        }()
        let vgtReq = values["ecm_vgt_target"]
        let vgtMeas = values["ecm_vgt_measured"]
        let mafReq = values["ecm_maf_target"]
        let mafMeas = values["ecm_maf_measured"]
        let dp = values["ecm_dpf_diff_pressure"]

        let pairNote: String = {
            if let mapPair, mapPair.status != .aligned {
                return mapPair.summaryIt
            }
            return String(format: "Deficit di sovralimentazione pari a %.0f mbar sulla medesima base assoluta (P_atm=%.0f mbar).", deltaMbar, baro)
        }()

        var obs: [DiagnosticObservation] = [
            DiagnosticObservation(
                labelIt: "Allineamento Boost a giri \(Int(rpm)) rpm / carico \(String(format: "%.1f", fuel)) mm³/ciclo",
                measuredValue: String(format: "Mis: %.0f mbar abs (%.2f bar rel) vs Obiet: %.0f mbar abs (%.2f bar rel)", measAbs, measRelBar, reqAbs, reqRelBar),
                expectedReference: "Scostamento sincrono a regime stabilizzato < 120 mbar",
                interpretationIt: pairNote
            )
        ]

        if let vgtReq, let vgtMeas {
            obs.append(DiagnosticObservation(
                labelIt: "Posizione geometria variabile turbo (VGT)",
                measuredValue: String(format: "Mis %.1f%% vs Obiet %.1f%%", vgtMeas, vgtReq),
                expectedReference: "Differenza < 5%",
                interpretationIt: abs(vgtReq - vgtMeas) < 5 ? "La VGT sta seguendo correttamente il comando ECU, escludendo in prima battuta un grippaggio netto dell'attuatore." : "Scostamento sensibile tra comando e feedback VGT."
            ))
        }
        if let mafReq, let mafMeas {
            obs.append(DiagnosticObservation(
                labelIt: "Portata aria debimetro (MAF)",
                measuredValue: String(format: "Mis %.0f vs Obiet %.0f mg/ciclo", mafMeas, mafReq),
                expectedReference: "Coerente con boost",
                interpretationIt: (mafMeas > mafReq && deltaMbar > 150) ? "Debimetro alto ma pressione collettore bassa: firma classica di perdita/manicotto fessurato DOPO il compressore!" : "Confrontare andamento con tenuta circuito."
            ))
        }

        let hyps = [
            DiagnosticHypothesis(
                titleIt: "Perdita aria in pressione dopo il turbocompressore (manicotto/intercooler/O-ring)",
                compatibilityScore: (mafMeas ?? 0) > (mafReq ?? 0) && deltaMbar > 150 ? "Molto Alta" : "Alta",
                supportingEvidenceIt: [
                    String(format: "Scostamento boost %.0f mbar con VGT al %.0f%%.", deltaMbar, vgtMeas ?? 0),
                    (mafMeas ?? 0) > (mafReq ?? 0) ? "Il compressore aspira più aria del target ma la pressione non sale nel collettore." : "Verificare tenuta circuito sovralimentazione."
                ],
                discriminatingNextCheckIt: "NON sostituire il turbocompressore prima di aver eseguito una prova di tenuta con tappo e manometro/macchina del fumo da 1 bar sull'intero circuito compressore-intercooler-collettore.",
                independentPhysicalTestIt: "Prova tenuta in pressione a 1.0–1.2 bar con fumo + ispezione manicotto uscita turbo e guarnizione scambiatore."
            ),
            DiagnosticHypothesis(
                titleIt: "Eccessiva contropressione DPF che frena la turbina",
                compatibilityScore: (dp ?? 0) > 120 ? "Alta" : "Bassa",
                supportingEvidenceIt: [
                    String(format: "ΔP DPF letto %.0f mbar.", dp ?? 0)
                ],
                discriminatingNextCheckIt: "Verificare ΔP DPF sotto carico rispetto ai giri motore; se supera 250–300 mbar la turbina non riesce a prendere giri.",
                independentPhysicalTestIt: "Manometro contropressione a monte del DPF."
            ),
            DiagnosticHypothesis(
                titleIt: "Attuatore VGT / polmoncino o elettrovalvola Pierburg",
                compatibilityScore: abs((vgtReq ?? 0) - (vgtMeas ?? 0)) > 8 ? "Alta" : "Media",
                supportingEvidenceIt: ["Controllo diretto su escursione asta VGT."],
                discriminatingNextCheckIt: "Verificare corsa meccanica asta VGT con pompa a vuoto manuale e tenuta membrana.",
                independentPhysicalTestIt: "Vacuometro su linea comando depressione e pompa a depressione manuale sull'attuatore VGT."
            )
        ]

        return SymptomAnalysisResult(
            symptomTitleIt: "Sovralimentazione insufficiente (P0299) — Confronto su base assoluta e relativa",
            verdict: .multipleCompatibleHypotheses,
            variantId: variantId,
            summaryIt: "Prima di ipotizzare la sostituzione della turbina è indispensabile distinguere tra perdita sui manicotti, contropressione scarico e mancato comando VGT tramite riscontri fisici.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func analyzeOilPressure(variantId: String, dtcs: [DTCRecord], values: [String: Double]) -> SymptomAnalysisResult {
        let sw = values["ecm_oil_pressure_switch"]
        let stage = values["ecm_oil_pump_stage"]
        let obs = [
            DiagnosticObservation(
                labelIt: "Switch pressione olio (22194D) & Stadio pompa (22194F)",
                measuredValue: "Switch=\(sw.map { String(format: "%.0f", $0) } ?? "N/D"), Stadio=\(stage.map { String(format: "%.0f", $0) } ?? "N/D")",
                expectedReference: "Su Euro 6b NSC la ECU non dispone di trasduttore lineare in bar",
                interpretationIt: "L'app non inventa un valore in bar non presente in centralina: serve manometro meccanico."
            )
        ]
        let hyps = [
            DiagnosticHypothesis(
                titleIt: "Cavitazione / aspirazione aria dal gommino pescante olio o difetto solenoide pompa",
                compatibilityScore: "Alta",
                supportingEvidenceIt: dtcs.map { "\($0.code): \($0.titleIt)" },
                discriminatingNextCheckIt: "Evitare avviamenti prolungati finché non si misura la pressione reale con manometro meccanico.",
                independentPhysicalTestIt: "Manometro olio meccanico calibrato su raccordo testata (verifica sia a freddo che con olio > 95 °C)."
            )
        ]
        return SymptomAnalysisResult(
            symptomTitleIt: "Anomalia pressione olio motore",
            verdict: .multipleCompatibleHypotheses,
            variantId: variantId,
            summaryIt: "Senza trasduttore analogico in centralina Euro 6b è obbligatoria la misura fisica diretta della pressione olio.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func analyzeAuxiliaryCoolantPump(variantId: String, dtcs: [DTCRecord]) -> SymptomAnalysisResult {
        let obs = [
            DiagnosticObservation(
                labelIt: "Codice LIN pompa ausiliaria circuito BT",
                measuredValue: dtcs.map(\.code).joined(separator: ", "),
                expectedReference: "Nessun errore LIN dopo riempimento refrigerante",
                interpretationIt: "Circuito secondario aria sovralimentazione / turbina separato dal termostato principale."
            )
        ]
        let hyps = [
            DiagnosticHypothesis(
                titleIt: "Sacca d'aria nel circuito ausiliario BT dopo svuotamento liquido refrigerante",
                compatibilityScore: "Molto Alta",
                supportingEvidenceIt: ["U05AA comparso subito dopo smontaggio e svuotamento circuito."],
                discriminatingNextCheckIt: "Attivare la pompa ausiliaria all'80% tramite diagnosi abilitata allo spurgo (con SGW sbloccato se presente) per spurgare l'aria prima di sostituire la pompa.",
                independentPhysicalTestIt: "Verifica alimentazione 12V, massa e forma d'onda LIN al connettore pompa + controllo livello vaschetta dedicata BT."
            )
        ]
        return SymptomAnalysisResult(
            symptomTitleIt: "U05AA — Nodo LIN pompa refrigerante ausiliaria",
            verdict: .likelyRootCauseFound,
            variantId: variantId,
            summaryIt: "Dopo lavori sul circuito refrigerante la causa più probabile è aria residua che manda in protezione la girante elettrica.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func analyzeThermostatCooling(variantId: String, values: [String: Double]) -> SymptomAnalysisResult {
        let ect = values["ecm_coolant_temp"]
        let at8 = values["tcm_gearbox_oil_temp"]
        let obs = [
            DiagnosticObservation(
                labelIt: "Temperatura liquido refrigerante (221003) & Olio AT8 (2204FE)",
                measuredValue: "ECT=\(ect.map { String(format: "%.1f °C", $0) } ?? "N/D"), AT8=\(at8.map { String(format: "%.1f °C", $0) } ?? "N/D")",
                expectedReference: "Regime termico 86–92 °C; soglia consenso rigenerazione DPF ≥ 70 °C",
                interpretationIt: (ect ?? 90) < 75 ? "Temperatura inferiore a 75 °C: può inibire o interrompere le rigenerazioni DPF in uso extraurbano." : "Temperatura nella finestra nominale."
            )
        ]
        let hyps = [
            DiagnosticHypothesis(
                titleIt: "Valvola termostatica principale bloccata parzialmente aperta",
                compatibilityScore: (ect ?? 90) < 75 ? "Alta" : "Media",
                supportingEvidenceIt: [
                    "Su 2.2 JTDm un termostato lento raffredda il motore in rilascio/autostrada sotto 72–75 °C.",
                    "Ricordare che la pompa elettrica BT (U05AA) lavora sul circuito aria/turbina separato e NON controlla la chiusura del termostato principale."
                ],
                discriminatingNextCheckIt: "Monitorare `221003` a 110 km/h costanti o in discesa: se scende sotto 75 °C e il manicotto inferiore radiatore scalda già a 55 °C, il termostato trafila.",
                independentPhysicalTestIt: "Termometro IR su manicotto mandata/ritorno radiatore principale durante riscaldamento da freddo."
            )
        ]
        return SymptomAnalysisResult(
            symptomTitleIt: "Gestione termica motore & consenso rigenerazione (P0128 / Termostato)",
            verdict: .multipleCompatibleHypotheses,
            variantId: variantId,
            summaryIt: "Verifica separata tra termostato circuito principale motore e circuito ausiliario BT dell'intercooler.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func evaluateColdRoughnessOrGeneral(variantId: String, dtcs: [DTCRecord], values: [String: Double]) -> SymptomAnalysisResult {
        let c1 = values["ecm_inj_corr_1"] ?? 0
        let c2 = values["ecm_inj_corr_2"] ?? 0
        let c3 = values["ecm_inj_corr_3"] ?? 0
        let c4 = values["ecm_inj_corr_4"] ?? 0
        let railReq = values["ecm_rail_target"] ?? 0
        let railMeas = values["ecm_rail_measured"] ?? 0
        let maxAbsCorr = [abs(c1), abs(c2), abs(c3), abs(c4)].max() ?? 0
        let railDiff = abs(railReq - railMeas)

        let obs = [
            DiagnosticObservation(
                labelIt: "Correzioni bilanciamento iniettori (223800..223803)",
                measuredValue: String(format: "C1: %+.2f · C2: %+.2f · C3: %+.2f · C4: %+.2f mm³/ciclo", c1, c2, c3, c4),
                expectedReference: "Entro ±1.50 mm³/ciclo (valore ottimo < ±0.85)",
                interpretationIt: maxAbsCorr <= 0.85 ? "Correzioni tutte nei limiti nominali: non isolano un cilindro guasto." : "Scostamento rilevante su almeno un cilindro."
            ),
            DiagnosticObservation(
                labelIt: "Stabilità Rail obiettivo vs misurato",
                measuredValue: String(format: "%.1f vs %.1f bar (scarto %.1f bar)", railReq, railMeas, railDiff),
                expectedReference: "Scarto al minimo < 20 bar",
                interpretationIt: railDiff <= 20 ? "Pressione rail coerente col target ECU." : "Oscillazione pressione rail oltre tolleranza."
            ),
            DiagnosticObservation(
                labelIt: "Codici guasto (DTC) presenti",
                measuredValue: dtcs.isEmpty ? "0 DTC memorizzati" : dtcs.map(\.code).joined(separator: ", "),
                expectedReference: "Assenza DTC",
                interpretationIt: dtcs.isEmpty ? "Nessun codice guasto registrato in centralina." : "Presenti DTC attivi da approfondire."
            )
        ]

        if dtcs.isEmpty && maxAbsCorr <= 0.85 && railDiff <= 20 {
            let reason = "I dati disponibili via OBD/UDS (0 DTC, correzioni iniettori ≤ ±0,85 mm³/ciclo, rail stabile) NON consentono di identificare con certezza la causa di una vibrazione o ruvidità meccanica a freddo."
            return SymptomAnalysisResult(
                symptomTitleIt: "Esito Non Conclusivo — Dati OBD insufficienti a isolare il guasto",
                verdict: .insufficientData,
                variantId: variantId,
                summaryIt: reason,
                observations: obs,
                hypotheses: [
                    DiagnosticHypothesis(
                        titleIt: "Possibile supporto motore usurato, gioco meccanico volano o lieve calo compressione/spruzzo non rilevato da ECU",
                        compatibilityScore: "Indeterminata da sola diagnosi OBD",
                        supportingEvidenceIt: ["Tutti i parametri elettronici letti rientrano nelle tolleranze di progetto Bosch EDC17C69."],
                        discriminatingNextCheckIt: "Non sostituire iniettori o sensori basandosi solo sui dati OBD. Eseguire controlli meccanici e prove al banco.",
                        independentPhysicalTestIt: "1) Prova compressione relativa/meccanica cilindri; 2) Test rifiuto gasolio iniettori con burette o prova al banco; 3) Ispezione supporti motore e collettori aspirazione."
                    )
                ],
                nonConclusiveReasonIt: reason
            )
        }

        return SymptomAnalysisResult(
            symptomTitleIt: "Valutazione generale parametri iniettori e rail",
            verdict: .multipleCompatibleHypotheses,
            variantId: variantId,
            summaryIt: "Rilevato scostamento sui parametri di iniezione o presenza di codici guasto.",
            observations: obs,
            hypotheses: [],
            nonConclusiveReasonIt: nil
        )
    }
}
