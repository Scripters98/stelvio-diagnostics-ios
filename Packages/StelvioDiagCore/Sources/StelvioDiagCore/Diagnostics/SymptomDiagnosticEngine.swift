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
        koeoValues _: [String: Double] = [:],
        pairedComparisons: [PairedSignalComparison] = [],
        koeoZero: KOEODPFZeroCalibration? = nil,
        symptomFocus: String? = nil,
        latestSamples: [String: SamplePoint] = [:],
        evaluatedAt: Date = Date(),
        postRegenCapture: DPFPostRegenCapture? = nil
    ) -> [SymptomAnalysisResult] {
        var results: [SymptomAnalysisResult] = []
        let codes = Set(dtcs.map { $0.code.uppercased() })
        let effectiveVariant = verifiedCalibrationVariantId ?? variantId
        let isCalibrationVerified = (verifiedCalibrationVariantId != nil)

        // 1. DPF: rigenerazioni frequenti e contropressione
        let verifiedZero = koeoZero.flatMap { $0.hasVerifiedEngineOff ? $0 : nil }
        let rpmSamples = DiagnosticComparisonContext.rpmSamples(in: latestSamples)
        let dpSample = latestSamples["ecm_dpf_diff_pressure"]
        let dpContext = dpSample.map {
            DiagnosticComparisonContext(samples: [$0], rpmSamples: rpmSamples, evaluatedAt: evaluatedAt)
        }
        let dpCurrent = dpSample.flatMap {
            DiagnosticComparisonContext.isRecent($0, at: evaluatedAt) ? $0.usableDiagnosticValue : nil
        }
        let meanDist = latestValues["ecm_dpf_mean_distance"]
        let meanDurMin = latestValues["ecm_dpf_mean_duration"]
        let kmSinceRepl = latestValues["ecm_dpf_km_replacement"]
        let flowRegens = latestValues["ecm_dpf_flow_res_regens"]

        if symptomFocus == "dpf_fast_rise_50km" || codes.contains("P244B") || codes.contains("P2463") || codes.contains("P14D1") || (meanDist ?? 999) < 100 {
            results.append(analyzeDPFShortCycle(
                variantId: effectiveVariant,
                isCalibrationVerified: isCalibrationVerified,
                verifiedZero: verifiedZero,
                dpCurrent: dpCurrent,
                dpContext: dpContext,
                postRegenCapture: postRegenCapture,
                meanDist: meanDist,
                meanDurMin: meanDurMin,
                kmSinceRepl: kmSinceRepl,
                flowRegens: flowRegens
            ))
        }

        // 2. Sovralimentazione insufficiente (P0299) con allineamento assoluto/relativo e coppie sincrone
        if symptomFocus == "p0299_underboost" || codes.contains("P0299") {
            results.append(analyzeUnderboost(
                variantId: effectiveVariant, pairedComparisons: pairedComparisons,
                samples: latestSamples, evaluatedAt: evaluatedAt
            ))
        }

        // 3. Pressione olio / Solenoide pompa variabile
        if symptomFocus == "oil_pressure" || codes.contains("P0520") || codes.contains("P06DA") {
            results.append(analyzeOilPressure(
                variantId: variantId, dtcs: dtcs, values: latestValues,
                pressure: latestSamples[OilPressureCAN.parameterId], evaluatedAt: evaluatedAt
            ))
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
        verifiedZero: KOEODPFZeroCalibration?,
        dpCurrent: Double?,
        dpContext: DiagnosticComparisonContext?,
        postRegenCapture: DPFPostRegenCapture?,
        meanDist: Double?,
        meanDurMin: Double?,
        kmSinceRepl: Double?,
        flowRegens: Double?
    ) -> SymptomAnalysisResult {
        var obs: [DiagnosticObservation] = []
        let calRuleNote = (isCalibrationVerified && variantId.contains("g142"))
            ? "Sul binario 10SW043727, 2218AA espone un contatore temporale e dieci quote percentuali per classe."
            : "Soglie generiche 2.2 JTDm Euro 6b (identità SW 10SW043727 non ancora verificata via UDS F194)"

        obs.append(DiagnosticObservation(
            labelIt: "Stato verifica calibrazione ECU",
            measuredValue: isCalibrationVerified ? variantId : "Identità SW non verificata",
            expectedReference: "Verifica UDS $22 F194 / F188",
            interpretationIt: calRuleNote
        ))

        let dpKoeo = verifiedZero?.offsetMbar
        if dpKoeo == nil && dpCurrent == nil {
            obs.append(DiagnosticObservation(
                labelIt: "Pressione differenziale DPF (2218E2)",
                measuredValue: "Assente",
                expectedReference: "0 ± 2 mbar KOEO / 3–12 mbar minimo",
                interpretationIt: "Registrare lo zero a quadro acceso (MAR) e verificare la risposta 62 18 E2. "
                    + (dpContext?.summaryIt ?? "Campione di pressione recente assente.")
            ))
        }
        if let dpKoeo {
            obs.append(DiagnosticObservation(
                labelIt: "ΔP DPF a quadro acceso / motore spento (KOEO)",
                measuredValue: String(format: "%.0f mbar", dpKoeo),
                expectedReference: "0 ± 2 mbar",
                interpretationIt: (abs(dpKoeo) > 3 ? "Offset anomalo a portata nulla." : "Offset compatibile con la portata nulla.")
                    + " · " + (verifiedZero?.observations?.map(\.summaryIt).joined(separator: " / ") ?? "")
            ))
        }
        if let dpCurrent {
            obs.append(DiagnosticObservation(
                labelIt: "ΔP DPF corrente",
                measuredValue: String(format: "%.0f mbar", dpCurrent),
                expectedReference: "Misura con manometro differenziale a portata di scarico comparabile",
                interpretationIt: "Il confronto richiede misure OBD e manometro a portata comparabile. "
                    + (dpContext?.summaryIt ?? "Provenienza temporale non registrata.")
            ))
        }
        obs.append(DiagnosticObservation(
            labelIt: "Payload 2218AA dopo rigenerazione confermata",
            measuredValue: postRegenCapture?.rawHex ?? "Campione non disponibile",
            expectedReference: "Risposta ISO-TP completa acquisita entro 10 secondi dalla conferma",
            interpretationIt: postRegenCapture?.summaryIt ?? "Per i grammi residui serve un parametro dedicato della massa di fuliggine."
        ))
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
                compatibilityScore: "Da verificare",
                supportingEvidenceIt: [
                    String(format: "ΔP KOEO letto %.0f mbar (> 3 mbar a motore spento).", dpKoeo ?? 0),
                    "Uno scostamento del sensore può influire sulla stima dell’intasamento. Verificare lo zero e la conversione in mbar."
                ],
                discriminatingNextCheckIt: "Scollegare i due tubi sul sensore ΔP a quadro acceso: se resta > 2 mbar sostituire o riapprendere il sensore ΔP; se scende a 0 mbar ispezionare il tubo a valle.",
                independentPhysicalTestIt: "Confrontare la ΔP OBD e il manometro differenziale esterno a portata di scarico comparabile."
            ))
        }
        if (kmSinceRepl ?? 99999) < 2000 {
            hyps.append(DiagnosticHypothesis(
                titleIt: "Azzeramento 'Sostituzione DPF' eseguito su filtro usato (ceneri non bruciabili residue)",
                compatibilityScore: "Alta",
                supportingEvidenceIt: [
                    String(format: "DID 223806 indica solo %.0f km dall'ultima sostituzione.", kmSinceRepl ?? 0)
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
            summaryIt: "Confrontare la ΔP con il manometro a portata comparabile. Leggere la massa di fuliggine residua con un parametro dedicato subito dopo la fine confermata del ciclo.",
            observations: obs,
            hypotheses: hyps,
            nonConclusiveReasonIt: nil
        )
    }

    private static func analyzeUnderboost(
        variantId: String,
        pairedComparisons: [PairedSignalComparison],
        samples: [String: SamplePoint],
        evaluatedAt: Date
    ) -> SymptomAnalysisResult {
        let mapPair = pairedComparisons.first { $0.id == "map_boost" }
        let vgtPair = pairedComparisons.first { $0.id == "vgt_pos" }
        let mafPair = pairedComparisons.first { $0.id == "maf_air" }
        let vgtDeviation = vgtPair?.verifiedDeviation
        let boostSamples = ["ecm_boost_target", "ecm_boost_measured", "ecm_baro_pressure"].compactMap { samples[$0] }
        let relativeContext = boostSamples.count == 3
            ? DiagnosticComparisonContext.synchronous(
                samples: boostSamples, rpmSamples: DiagnosticComparisonContext.rpmSamples(in: samples), evaluatedAt: evaluatedAt
            ) : nil
        var boostValue = mapPair?.context == nil ? "Coppia sincrona non disponibile" : mapPair?.summaryIt ?? ""
        if let relativeContext, let target = relativeContext.samples[0].value,
           let measured = relativeContext.samples[1].value, let barometric = relativeContext.samples[2].value {
            boostValue = String(
                format: "Mis. %.0f mbar abs (%.2f bar rel) · Obiet. %.0f mbar abs (%.2f bar rel)",
                measured, (measured - barometric) / 1000, target, (target - barometric) / 1000
            )
        }
        var obs = [DiagnosticObservation(
            labelIt: "Pressione turbo",
            measuredValue: boostValue,
            expectedReference: "Scostamento sincrono a regime stabilizzato < 120 mbar",
            interpretationIt: relativeContext?.summaryIt ?? mapPair?.context?.summaryIt ?? "Provenienza temporale non registrata"
        )]
        for (pair, label, reference) in [
            (vgtPair, "Posizione geometria variabile turbo (VGT)", "Differenza < 5%"),
            (mafPair, "Portata aria debimetro (MAF)", "Coerente con boost")
        ] {
            obs.append(DiagnosticObservation(
                labelIt: label,
                measuredValue: pair?.context == nil ? "Coppia sincrona non disponibile" : pair?.summaryIt ?? "",
                expectedReference: reference,
                interpretationIt: pair?.context?.summaryIt ?? "Provenienza temporale non registrata"
            ))
        }

        let hyps = [
            DiagnosticHypothesis(
                titleIt: "Perdita aria in pressione dopo il turbocompressore (manicotto/intercooler/O-ring)",
                compatibilityScore: "Da verificare",
                supportingEvidenceIt: [
                    mapPair?.summaryWithContextIt ?? "Scostamento boost non disponibile."
                ],
                discriminatingNextCheckIt: "NON sostituire il turbocompressore prima di aver eseguito una prova di tenuta con tappo e manometro/macchina del fumo da 1 bar sull'intero circuito compressore-intercooler-collettore.",
                independentPhysicalTestIt: "Prova tenuta in pressione a 1.0–1.2 bar con fumo + ispezione manicotto uscita turbo e guarnizione scambiatore."
            ),
            DiagnosticHypothesis(
                titleIt: "Eccessiva contropressione DPF che frena la turbina",
                compatibilityScore: "Da verificare",
                supportingEvidenceIt: ["Serve una misura indipendente della ΔP a portata comparabile."],
                discriminatingNextCheckIt: "Verificare ΔP DPF sotto carico rispetto ai giri motore; se supera 250–300 mbar la turbina non riesce a prendere giri.",
                independentPhysicalTestIt: "Manometro contropressione a monte del DPF."
            ),
            DiagnosticHypothesis(
                titleIt: "Attuatore VGT / polmoncino o elettrovalvola Pierburg",
                compatibilityScore: abs(vgtDeviation ?? 0) > 8 ? "Alta" : "Media",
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

    private static func analyzeOilPressure(
        variantId: String, dtcs: [DTCRecord], values: [String: Double], pressure: SamplePoint?, evaluatedAt: Date
    ) -> SymptomAnalysisResult {
        let sw = values["ecm_oil_pressure_switch"]
        let stage = values["ecm_oil_pump_stage"]
        var obs = [
            DiagnosticObservation(
                labelIt: "Stato pressione (22194D) e comando pompa (22194F)",
                measuredValue: "Stato \(sw.map { String(format: "%.0f", $0) } ?? "N/D") · Comando \(stage.map { String(format: "%.0f", $0) } ?? "N/D")",
                expectedReference: "Pressione pubblicata separatamente sul CAN 0x4B2",
                interpretationIt: "Confrontare la lettura CAN con la pressione al manometro."
            )
        ]
        if let pressure, DiagnosticComparisonContext.isRecent(pressure, at: evaluatedAt),
           let bar = pressure.usableDiagnosticValue {
            obs.append(DiagnosticObservation(
                labelIt: "Pressione olio CAN 0x4B2",
                measuredValue: String(format: "%.1f bar", bar),
                expectedReference: "Manometro alle stesse condizioni di giri e temperatura olio",
                interpretationIt: pressure.comparisonContext?.summaryIt ?? pressure.timestamp.ISO8601Format()
            ))
        }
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
            summaryIt: "Il CAN 0x4B2 riporta la pressione trasmessa dalla ECU. In caso di anomalia verificare la pressione fisica con un manometro.",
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
