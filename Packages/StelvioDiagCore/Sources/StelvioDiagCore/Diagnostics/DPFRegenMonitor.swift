import Foundation

/// Macchina a 6 stati per la rigenerazione DPF su Bosch EDC17C69:
/// distingue inattiva, possibile avvio (rigenerazione non confermata), attiva, completata, interrotta ed esito indeterminato.
public enum DPFRegenerationPhase: String, Codable, Sendable, Equatable {
    case inactive
    case possibleStart
    case active
    case completed
    case interrupted
    case indeterminate

    /// Compatibilità con eventuali chiamanti legacy che leggevano `.idle`.
    public static var idle: DPFRegenerationPhase { .inactive }

    public var labelIt: String {
        switch self {
        case .inactive: return "Inattiva"
        case .possibleStart: return "Rigenerazione non confermata (possibile avvio)"
        case .active: return "RIGENERAZIONE DPF ATTIVA"
        case .completed: return "Rigenerazione completata"
        case .interrupted: return "Rigenerazione interrotta"
        case .indeterminate: return "Esito indeterminato"
        }
    }
}

/// Origine della determinazione dello stato rigenerazione: stato ECU verificato vs inferenza multi-segnale.
public enum DPFRegenStateOrigin: String, Codable, Sendable, Equatable {
    case ecuVerifiedOrdinaryStatus = "Stato ECU rigenerazione ordinaria verificato"
    case ecuForcedServiceStatus = "Stato ECU rigenerazione forzata (2218EC)"
    case inferredMultiSignal = "Stato inferito da più campioni coerenti (T.DPF, post-iniezione, avanzamento)"
}

/// Evento univoco generato su transizione di stato, completo dei segnali che hanno determinato il passaggio.
public struct DPFRegenNotificationEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: DPFRegenerationPhase
    public let stateOrigin: DPFRegenStateOrigin
    public let timestamp: Date
    public let titleIt: String
    public let bodyIt: String
    public let voicePromptIt: String
    public let progressPct: Double
    public let dpfTempUpC: Double?
    public let triggeringSignals: [String: String]

    public init(
        id: String = UUID().uuidString,
        kind: DPFRegenerationPhase,
        stateOrigin: DPFRegenStateOrigin = .inferredMultiSignal,
        timestamp: Date = Date(),
        titleIt: String,
        bodyIt: String,
        voicePromptIt: String,
        progressPct: Double,
        dpfTempUpC: Double?,
        triggeringSignals: [String: String] = [:]
    ) {
        self.id = id
        self.kind = kind
        self.stateOrigin = stateOrigin
        self.timestamp = timestamp
        self.titleIt = titleIt
        self.bodyIt = bodyIt
        self.voicePromptIt = voicePromptIt
        self.progressPct = progressPct
        self.dpfTempUpC = dpfTempUpC
        self.triggeringSignals = triggeringSignals
    }

    public var formattedExportSummaryIt: String {
        let sigs = triggeringSignals
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")
        return "[\(kind.labelIt) · \(stateOrigin.rawValue)] \(titleIt) — \(bodyIt)" + (sigs.isEmpty ? "" : " | Segnali: {\(sigs)}")
    }
}

/// Stato istantaneo completo della rigenerazione DPF e del rilevatore a stati.
public struct DPFRegenSnapshot: Codable, Sendable, Equatable {
    public let phase: DPFRegenerationPhase
    public let stateOrigin: DPFRegenStateOrigin
    public let isRegenerating: Bool
    public let interruptedAlertActive: Bool
    public let statusHeadlineIt: String
    public let progressPct: Double
    public let peakProgressPct: Double
    public let dpfTempUpC: Double?
    public let dpfTempDownC: Double?
    public let afterInjectionMm3: Double?
    public let cloggingPct: Double?
    public let diffPressureMbar: Double?
    public let elapsedSec: TimeInterval
    public let triggerReasonIt: String
    public let triggeringSignals: [String: String]

    public init(
        phase: DPFRegenerationPhase = .inactive,
        stateOrigin: DPFRegenStateOrigin = .inferredMultiSignal,
        isRegenerating: Bool = false,
        interruptedAlertActive: Bool = false,
        statusHeadlineIt: String? = nil,
        progressPct: Double = 0,
        peakProgressPct: Double = 0,
        dpfTempUpC: Double? = nil,
        dpfTempDownC: Double? = nil,
        afterInjectionMm3: Double? = nil,
        cloggingPct: Double? = nil,
        diffPressureMbar: Double? = nil,
        elapsedSec: TimeInterval = 0,
        triggerReasonIt: String = "Monitoraggio DPF in attesa",
        triggeringSignals: [String: String] = [:]
    ) {
        self.phase = phase
        self.stateOrigin = stateOrigin
        self.isRegenerating = isRegenerating
        self.interruptedAlertActive = interruptedAlertActive
        self.statusHeadlineIt = statusHeadlineIt ?? phase.labelIt
        self.progressPct = progressPct
        self.peakProgressPct = peakProgressPct
        self.dpfTempUpC = dpfTempUpC
        self.dpfTempDownC = dpfTempDownC
        self.afterInjectionMm3 = afterInjectionMm3
        self.cloggingPct = cloggingPct
        self.diffPressureMbar = diffPressureMbar
        self.elapsedSec = elapsedSec
        self.triggerReasonIt = triggerReasonIt
        self.triggeringSignals = triggeringSignals
    }
}

public struct DPFPostRegenCapture: Codable, Sendable, Equatable {
    public let completedAt: Date
    public let rawHex: String
    public let context: DiagnosticComparisonContext
    public let completionProof: DiagnosticComparisonContext
    public let completionBaseline: DiagnosticSampleEvidence

    public var summaryIt: String {
        "Risposta grezza 2218AA dopo la rigenerazione confermata · " + rawHex
            + " · Fine ciclo " + completedAt.ISO8601Format()
            + " · Riscontro fine ciclo " + completionBaseline.summaryIt + " → " + completionProof.summaryIt
            + " · Lettura 2218AA " + context.summaryIt
    }
}

/// Macchina a stati deterministica per rilevare rigenerazione DPF senza falsi allarmi su singoli frame spuri o temperature basse.
public struct DPFRegenMonitor: Sendable {
    public private(set) var currentPhase: DPFRegenerationPhase = .inactive
    private var regenStartDate: Date?
    private var lastUpdateDate: Date?
    private var peakProgressPct: Double = 0
    private var peakTempUpC: Double = 0
    private var coherentActiveCount: Int = 0
    private var coherentInactiveCount: Int = 0
    private var baselineInterruptedCounter: Double?
    private var baselineTotalRegensCounter: Double?
    private var baselineKmSinceRegen: Double?
    private var sawUnconfirmedClueWithoutActiveRegen: Bool = false
    public private(set) var postRegenCapture: DPFPostRegenCapture?
    public var isAwaitingPostRegenCapture: Bool { confirmedCompletion != nil }
    private static let postRegenWindowSeconds: TimeInterval = 10
    private var confirmedCompletion: (
        eventTime: Date, sampleTime: Date, proof: DiagnosticComparisonContext, baseline: DiagnosticSampleEvidence
    )?
    private var completionBaselineSamples: [String: SamplePoint] = [:]
    private var lastEvidenceSampleTime: Date?
    private var lastKnownSnapshot: DPFRegenSnapshot = DPFRegenSnapshot()

    public init() {}

    public mutating func reset() {
        currentPhase = .inactive
        postRegenCapture = nil
        confirmedCompletion = nil
        completionBaselineSamples = [:]
        lastEvidenceSampleTime = nil
        regenStartDate = nil
        lastUpdateDate = nil
        peakProgressPct = 0
        peakTempUpC = 0
        coherentActiveCount = 0
        coherentInactiveCount = 0
        baselineInterruptedCounter = nil
        baselineTotalRegensCounter = nil
        baselineKmSinceRegen = nil
        sawUnconfirmedClueWithoutActiveRegen = false
        lastKnownSnapshot = DPFRegenSnapshot()
    }

    public mutating func update(
        samplesByParamId samples: [String: SamplePoint],
        at date: Date,
        sampledAt sampleReference: Date,
        maxAcquisitionGapSec: TimeInterval = 25
    ) -> (snapshot: DPFRegenSnapshot, event: DPFRegenNotificationEvent?) {
        let rpmSamples = DiagnosticComparisonContext.rpmSamples(in: samples)
        let recent = samples.filter { DiagnosticComparisonContext.isRecent($0.value, at: sampleReference) }
        if let completion = confirmedCompletion, date.timeIntervalSince(completion.eventTime) > Self.postRegenWindowSeconds {
            confirmedCompletion = nil
        }
        if let completion = confirmedCompletion,
           let sample = recent[DPFDiagnosticSignals.payload18AA], sample.usableDiagnosticValue != nil,
           DPFDiagnosticSignals.leadingWord18AA(rawHex: sample.rawHex) != nil,
           sample.timestamp > completion.sampleTime,
           sample.timestamp.timeIntervalSince(completion.sampleTime) <= Self.postRegenWindowSeconds {
            let context = DiagnosticComparisonContext(samples: [sample], rpmSamples: rpmSamples, evaluatedAt: sampleReference)
            if context.engine.state != .unverified {
                postRegenCapture = DPFPostRegenCapture(
                    completedAt: completion.sampleTime, rawHex: sample.rawHex, context: context,
                    completionProof: completion.proof, completionBaseline: completion.baseline
                )
                confirmedCompletion = nil
            }
        }

        let transitionIds = ["ecm_dpf_regen_progress", "ecm_dpf_forced_regen_state", "ecm_fuel_after",
                             "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_dpf_interrupted_regens",
                             "ecm_dpf_total_regens", "ecm_dpf_km_since_regen"]
        let previousEvidenceTime = lastEvidenceSampleTime ?? .distantPast
        let newEvidence = transitionIds.compactMap { recent[$0] }.filter {
            $0.usableDiagnosticValue != nil && $0.timestamp > previousEvidenceTime
        }
        guard let evidence = newEvidence.max(by: { $0.timestamp < $1.timestamp }) else {
            if currentPhase == .active, let lastUpdateDate, date.timeIntervalSince(lastUpdateDate) > maxAcquisitionGapSec {
                return handleConnectionInterruption(reasonIt: "Campioni DPF recenti assenti", at: date)
            }
            return (lastKnownSnapshot, nil)
        }
        let engine = DiagnosticComparisonContext(samples: [evidence], rpmSamples: rpmSamples, evaluatedAt: sampleReference).engine
        guard let rpm = engine.rpm else {
            if currentPhase == .active, let lastUpdateDate, date.timeIntervalSince(lastUpdateDate) > maxAcquisitionGapSec {
                return handleConnectionInterruption(reasonIt: "Stato motore non verificato", at: date)
            }
            return (lastKnownSnapshot, nil)
        }
        lastEvidenceSampleTime = evidence.timestamp
        var values = recent.compactMapValues(\.usableDiagnosticValue)
        values["ecm_rpm"] = rpm
        // I contatori storici variano lentamente. La prova è il loro incremento rispetto al valore di base.
        for id in ["ecm_dpf_interrupted_regens", "ecm_dpf_total_regens", "ecm_dpf_km_since_regen"] {
            if currentPhase != .active, let baseline = samples[id], baseline.usableDiagnosticValue != nil {
                values[id] = baseline.usableDiagnosticValue
                completionBaselineSamples[id] = baseline
            } else if let current = recent[id],
                      DiagnosticComparisonContext.synchronous(
                          samples: [current], rpmSamples: rpmSamples, evaluatedAt: sampleReference
                      ) == nil {
                values[id] = nil
            }
        }
        let result = update(values: values, at: date, maxAcquisitionGapSec: maxAcquisitionGapSec)
        if result.event?.kind == .completed {
            postRegenCapture = nil
            confirmedCompletion = nil
            let proof = result.event?.triggeringSignals["riscontro_completamento"]
            let proofParameterId = proof == "incremento_contatore_2218A4" ? "ecm_dpf_total_regens"
                : (proof == "azzeramento_km_223807" ? "ecm_dpf_km_since_regen" : nil)
            if let proofParameterId, let current = recent[proofParameterId],
               let baseline = completionBaselineSamples[proofParameterId], baseline.timestamp < current.timestamp,
               let context = DiagnosticComparisonContext.synchronous(samples: [current], rpmSamples: rpmSamples, evaluatedAt: sampleReference) {
                confirmedCompletion = (date, sampleReference, context, DiagnosticSampleEvidence(sample: baseline, evaluatedAt: sampleReference))
            }
        } else if result.event?.kind == .active {
            confirmedCompletion = nil
        }
        return result
    }

    /// Gestisce un'interruzione della connessione BLE/OBD o la chiusura anomala durante una rigenerazione attiva -> `Esito indeterminato`.
    public mutating func handleConnectionInterruption(
        reasonIt: String = "Connessione OBD/BLE interrotta",
        at date: Date = Date()
    ) -> (snapshot: DPFRegenSnapshot, event: DPFRegenNotificationEvent?) {
        confirmedCompletion = nil
        guard currentPhase == .active else {
            let snap = DPFRegenSnapshot(
                phase: currentPhase,
                stateOrigin: lastKnownSnapshot.stateOrigin,
                isRegenerating: false,
                interruptedAlertActive: currentPhase == .interrupted,
                statusHeadlineIt: lastKnownSnapshot.statusHeadlineIt,
                progressPct: lastKnownSnapshot.progressPct,
                peakProgressPct: peakProgressPct,
                dpfTempUpC: lastKnownSnapshot.dpfTempUpC,
                dpfTempDownC: lastKnownSnapshot.dpfTempDownC,
                afterInjectionMm3: lastKnownSnapshot.afterInjectionMm3,
                cloggingPct: lastKnownSnapshot.cloggingPct,
                diffPressureMbar: lastKnownSnapshot.diffPressureMbar,
                elapsedSec: 0,
                triggerReasonIt: reasonIt,
                triggeringSignals: ["connessione": reasonIt]
            )
            lastKnownSnapshot = snap
            return (snap, nil)
        }

        currentPhase = .indeterminate
        coherentActiveCount = 0
        coherentInactiveCount = 0
        let signals: [String: String] = [
            "causa": reasonIt,
            "picco_avanzamento_pct": String(format: "%.1f%%", peakProgressPct),
            "picco_temp_dpf_c": String(format: "%.1f °C", peakTempUpC)
        ]
        let ev = DPFRegenNotificationEvent(
            kind: .indeterminate,
            stateOrigin: lastKnownSnapshot.stateOrigin,
            timestamp: date,
            titleIt: "Esito indeterminato — Connessione persa durante rigenerazione DPF",
            bodyIt: "\(reasonIt). Impossibile verificare se il ciclo si sia completato o interrotto senza rileggere i contatori ECU.",
            voicePromptIt: "Connessione diagnostica persa durante la rigenerazione. Esito indeterminato.",
            progressPct: lastKnownSnapshot.progressPct,
            dpfTempUpC: lastKnownSnapshot.dpfTempUpC,
            triggeringSignals: signals
        )
        regenStartDate = nil
        let snap = DPFRegenSnapshot(
            phase: .indeterminate,
            stateOrigin: lastKnownSnapshot.stateOrigin,
            isRegenerating: false,
            interruptedAlertActive: false,
            statusHeadlineIt: "Esito indeterminato",
            progressPct: lastKnownSnapshot.progressPct,
            peakProgressPct: peakProgressPct,
            dpfTempUpC: lastKnownSnapshot.dpfTempUpC,
            dpfTempDownC: lastKnownSnapshot.dpfTempDownC,
            afterInjectionMm3: lastKnownSnapshot.afterInjectionMm3,
            cloggingPct: lastKnownSnapshot.cloggingPct,
            diffPressureMbar: lastKnownSnapshot.diffPressureMbar,
            elapsedSec: 0,
            triggerReasonIt: "Esito indeterminato (\(reasonIt))",
            triggeringSignals: signals
        )
        lastKnownSnapshot = snap
        return (snap, ev)
    }

    /// Aggiorna la macchina a stati con precedenza a uno stato ECU verificato della rigenerazione ordinaria; altrimenti usa inferenza multi-campione.
    public mutating func update(
        values: [String: Double],
        verifiedOrdinaryECUActive: Bool? = nil,
        at date: Date = Date(),
        maxAcquisitionGapSec: TimeInterval = 25.0
    ) -> (snapshot: DPFRegenSnapshot, event: DPFRegenNotificationEvent?) {
        let progress = values["ecm_dpf_regen_progress"] ?? 0
        let forcedState = values["ecm_dpf_forced_regen_state"] ?? 0
        let afterFuel = values["ecm_fuel_after"] ?? 0
        let tempUp = values["ecm_dpf_temp_up"]
        let tempDown = values["ecm_dpf_temp_down"]
        let clog = values["ecm_dpf_clogging_pct"]
        let dp = values["ecm_dpf_diff_pressure"]
        let rpm = values["ecm_rpm"] ?? values["obd_rpm_010c"]
        let interruptedCount = values["ecm_dpf_interrupted_regens"]
        let totalRegensCount = values["ecm_dpf_total_regens"]
        let kmSinceRegen = values["ecm_dpf_km_since_regen"]

        // Rileva buco di acquisizione durante rigenerazione attiva -> Esito indeterminato
        if currentPhase == .active, let prevDate = lastUpdateDate {
            let gap = date.timeIntervalSince(prevDate)
            if gap > maxAcquisitionGapSec {
                lastUpdateDate = date
                return handleConnectionInterruption(
                    reasonIt: String(format: "Buco di acquisizione di %.1f s (> %.0f s)", gap, maxAcquisitionGapSec),
                    at: date
                )
            }
        }
        lastUpdateDate = date

        if currentPhase != .active {
            if let interruptedCount { baselineInterruptedCounter = interruptedCount }
            if let totalRegensCount { baselineTotalRegensCounter = totalRegensCount }
            if let kmSinceRegen { baselineKmSinceRegen = kmSinceRegen }
        }

        // Costruzione mappa segnali diagnostici correnti
        var signals: [String: String] = [:]
        if values["ecm_dpf_regen_progress"] != nil { signals["22380B_avanzamento"] = String(format: "%.2f%%", progress) }
        if let tempUp { signals["2218DE_temp_monte"] = String(format: "%.2f °C", tempUp) }
        if let tempDown { signals["223915_temp_valle"] = String(format: "%.2f °C", tempDown) }
        if values["ecm_fuel_after"] != nil { signals["2218CC_post_inj_after"] = String(format: "%.2f mm³", afterFuel) }
        if let clog { signals["2218E4_intasamento"] = String(format: "%.1f%%", clog) }
        if let interruptedCount { signals["2218A5_interrotte"] = String(format: "%.0f", interruptedCount) }
        if let rpm { signals["giri_motore"] = String(format: "%.0f rpm", rpm) }

        let origin: DPFRegenStateOrigin
        let isCoherentlyActive: Bool
        let isWeakUnconfirmedClue: Bool

        if let ecuOrdinary = verifiedOrdinaryECUActive {
            origin = .ecuVerifiedOrdinaryStatus
            isCoherentlyActive = ecuOrdinary && (rpm ?? 800) > 350
            isWeakUnconfirmedClue = false
            signals["origine_stato"] = "stato_ecu_ordinario_verificato"
        } else if forcedState > 0.5 && (tempUp ?? 400.0) >= 300.0 && (rpm ?? 800) > 350 {
            origin = .ecuForcedServiceStatus
            isCoherentlyActive = true
            isWeakUnconfirmedClue = false
            signals["2218EC_forzata"] = String(format: "%.0f", forcedState)
            signals["origine_stato"] = "stato_ecu_forzata"
        } else {
            origin = .inferredMultiSignal
            signals["origine_stato"] = "inferito_multi_segnale"
            let engineRunning = (rpm ?? 800) > 400
            let maxExotherm = max(tempUp ?? -999, tempDown ?? -999)
            let highExotherm = maxExotherm >= 490.0
            let moderateHeat = maxExotherm >= 370.0
            let postInjActive = afterFuel >= 1.2

            // Per confermare l'inferenza servono indicatori termici/iniezione coerenti:
            // un 0.52% di avanzamento con T.DPF <= 122.46 °C e post-iniezione 0 NON può MAI confermare rigenerazione attiva!
            let multiIndicatorMatch = (postInjActive && (moderateHeat || tempUp == nil && progress >= 5.0))
                || (highExotherm && (progress >= 2.0 || postInjActive))
                || (maxExotherm >= 560.0)
            isCoherentlyActive = engineRunning && multiIndicatorMatch
            isWeakUnconfirmedClue = !isCoherentlyActive && (
                (progress > 0.05 && progress < 99.8) ||
                (afterFuel >= 0.8) ||
                (maxExotherm >= 450.0)
            )
        }

        var emittedEvent: DPFRegenNotificationEvent?

        if isCoherentlyActive {
            coherentInactiveCount = 0
            coherentActiveCount += 1
            peakProgressPct = max(peakProgressPct, progress)
            if let tempUp { peakTempUpC = max(peakTempUpC, tempUp) }

            let requiredSamples = (origin == .ecuVerifiedOrdinaryStatus || origin == .ecuForcedServiceStatus) ? 1 : 2
            if currentPhase != .active {
                if coherentActiveCount >= requiredSamples {
                    currentPhase = .active
                    sawUnconfirmedClueWithoutActiveRegen = false
                    regenStartDate = regenStartDate ?? date
                    let body = String(
                        format: "%@ · Avanzamento: %.0f%% · T.DPF: %@ · After: %.1f mm³.",
                        origin.rawValue,
                        progress,
                        tempUp.map { String(format: "%.0f °C", $0) } ?? "N/D",
                        afterFuel
                    )
                    emittedEvent = DPFRegenNotificationEvent(
                        kind: .active,
                        stateOrigin: origin,
                        timestamp: date,
                        titleIt: "Rigenerazione DPF avviata su Stelvio",
                        bodyIt: body,
                        voicePromptIt: "Attenzione: rigenerazione filtro antiparticolato confermata. Evitare lo spegnimento del motore.",
                        progressPct: progress,
                        dpfTempUpC: tempUp,
                        triggeringSignals: signals
                    )
                } else {
                    currentPhase = .possibleStart
                    sawUnconfirmedClueWithoutActiveRegen = true
                    regenStartDate = regenStartDate ?? date
                }
            }
        } else if isWeakUnconfirmedClue && currentPhase != .active {
            // Segnale isolato/non coerente (es. avanzamento 0.52% con T.DPF <= 122.46 °C e post-iniezione 0):
            // mostra "Rigenerazione non confermata" senza MAI attivare allarmi di avvio o interruzione!
            coherentActiveCount = 0
            sawUnconfirmedClueWithoutActiveRegen = true
            currentPhase = .possibleStart
        } else {
            coherentActiveCount = 0
            if currentPhase == .possibleStart {
                // Rientro da un semplice indizio non confermato -> torna inattiva senza alcun evento di interruzione!
                currentPhase = .inactive
            } else if currentPhase == .active {
                coherentInactiveCount += 1
                let engineConfirmedStopped = rpm == 0
                if engineConfirmedStopped || coherentInactiveCount >= 2 {
                    let durationSec = regenStartDate.map { max(0, date.timeIntervalSince($0)) } ?? 0

                    // Verifica riscontri indipendenti per distinguere Completata, Interrotta ed Esito indeterminato
                    let interruptedCounterIncremented: Bool = {
                        guard let base = baselineInterruptedCounter, let cur = interruptedCount else { return false }
                        return cur > base + 0.5
                    }()
                    let totalRegensIncremented: Bool = {
                        guard let base = baselineTotalRegensCounter, let cur = totalRegensCount else { return false }
                        return cur > base + 0.5
                    }()
                    let kmResetConfirmed: Bool = {
                        guard let curKm = kmSinceRegen else { return false }
                        guard let baseKm = baselineKmSinceRegen else { return false }
                        return baseKm > 5.0 && curKm <= 2.0
                    }()
                    let completionConfirmed = !interruptedCounterIncremented &&
                        (totalRegensIncremented || kmResetConfirmed)
                    let nextPhase: DPFRegenerationPhase
                    let title: String
                    let body: String
                    let voice: String

                    if interruptedCounterIncremented {
                        nextPhase = .interrupted
                        signals["riscontro_interruzione"] = "incremento_contatore_2218A5"
                        title = "Rigenerazione DPF interrotta prima della fine"
                        body = String(
                            format: "Picco %.0f%% in %.1f min. Il contatore ECU delle interruzioni è aumentato.",
                            peakProgressPct, durationSec / 60.0
                        )
                        voice = "Attenzione: rigenerazione DPF interrotta prima del completamento."
                    } else if completionConfirmed {
                        nextPhase = .completed
                        signals["riscontro_completamento"] = totalRegensIncremented
                            ? "incremento_contatore_2218A4"
                            : "azzeramento_km_223807"
                        title = "Rigenerazione DPF completata"
                        body = String(
                            format: "Picco %.0f%% in %.1f min. Registrare il payload 2218AA dopo il completamento.",
                            peakProgressPct,
                            durationSec / 60.0
                        )
                        voice = "Rigenerazione DPF completata regolarmente."
                    } else {
                        nextPhase = .indeterminate
                        signals["esito"] = "manca_riscontro_indipendente_contatori"
                        title = "Esito indeterminato — Fine post-iniezione senza riscontro contatori"
                        body = String(
                            format: "Segnali rigenerazione cessati (picco %.0f%%), ma i contatori non confermano completamento o interruzione.",
                            peakProgressPct
                        )
                        voice = "Rigenerazione terminata con esito indeterminato."
                    }

                    currentPhase = nextPhase
                    emittedEvent = DPFRegenNotificationEvent(
                        kind: nextPhase,
                        stateOrigin: origin,
                        timestamp: date,
                        titleIt: title,
                        bodyIt: body,
                        voicePromptIt: voice,
                        progressPct: progress,
                        dpfTempUpC: tempUp,
                        triggeringSignals: signals
                    )
                    regenStartDate = nil
                    coherentInactiveCount = 0
                }
            }
        }

        let headline: String
        switch currentPhase {
        case .possibleStart:
            headline = "Rigenerazione non confermata"
        case .inactive where sawUnconfirmedClueWithoutActiveRegen:
            headline = "Rigenerazione non confermata"
        case .indeterminate:
            headline = "Esito indeterminato"
        default:
            headline = currentPhase.labelIt
        }

        let triggerDesc: String
        switch currentPhase {
        case .active:
            triggerDesc = "\(origin.rawValue) · T.DPF \(tempUp.map { String(format: "%.0f°C", $0) } ?? "N/D") · After \(String(format: "%.1f mm³", afterFuel))"
        case .possibleStart:
            triggerDesc = "Rigenerazione non confermata: segnali insufficienti o discordanti (T.DPF \(tempUp.map { String(format: "%.1f°C", $0) } ?? "N/D"), After \(String(format: "%.1f mm³", afterFuel)), Avanz. \(String(format: "%.2f%%", progress)))"
        case .inactive where sawUnconfirmedClueWithoutActiveRegen:
            triggerDesc = "Rigenerazione non confermata nella sessione (nessun esotermo/post-iniezione coerente rilevato)"
        case .indeterminate:
            triggerDesc = "Esito indeterminato: verificare contatori 2218A5 / 223807 a quadro acceso"
        default:
            triggerDesc = "Nessuna post-iniezione attiva (\(origin.rawValue))"
        }

        let elapsed = (currentPhase == .active) ? (regenStartDate.map { max(0, date.timeIntervalSince($0)) } ?? 0) : 0
        let snap = DPFRegenSnapshot(
            phase: currentPhase,
            stateOrigin: origin,
            isRegenerating: currentPhase == .active,
            interruptedAlertActive: currentPhase == .interrupted,
            statusHeadlineIt: headline,
            progressPct: progress,
            peakProgressPct: peakProgressPct,
            dpfTempUpC: tempUp,
            dpfTempDownC: tempDown,
            afterInjectionMm3: afterFuel > 0 ? afterFuel : nil,
            cloggingPct: clog,
            diffPressureMbar: dp,
            elapsedSec: elapsed,
            triggerReasonIt: triggerDesc,
            triggeringSignals: signals
        )
        lastKnownSnapshot = snap
        return (snap, emittedEvent)
    }
}

/// Advisor termico turbocompressore / DPF: previene spegnimenti a caldo dopo guida sostenuta o rigenerazione (`EGT > 330 °C`).
public struct ThermalCooldownStatus: Codable, Sendable, Equatable {
    public let safeToShutdown: Bool
    public let egtTurboInC: Double?
    public let dpfTempUpC: Double?
    public let headlineIt: String
    public let detailIt: String

    public init(safeToShutdown: Bool, egtTurboInC: Double?, dpfTempUpC: Double?, headlineIt: String, detailIt: String) {
        self.safeToShutdown = safeToShutdown
        self.egtTurboInC = egtTurboInC
        self.dpfTempUpC = dpfTempUpC
        self.headlineIt = headlineIt
        self.detailIt = detailIt
    }
}

public enum ThermalShutdownAdvisor {
    public static func evaluate(values: [String: Double], isRegenerating: Bool) -> ThermalCooldownStatus {
        let egt = values["ecm_egt_turbo_in"]
        let dpf = values["ecm_dpf_temp_up"]
        let maxTemp = [egt, dpf].compactMap { $0 }.max()

        if isRegenerating {
            return ThermalCooldownStatus(
                safeToShutdown: false,
                egtTurboInC: egt,
                dpfTempUpC: dpf,
                headlineIt: "Non spegnere: rigenerazione DPF in corso",
                detailIt: "Post-iniezioni attive e scarico oltre 500–600 °C. Attendere il completamento e poi 60–90 s al minimo."
            )
        }
        guard let maxTemp else {
            return ThermalCooldownStatus(
                safeToShutdown: true,
                egtTurboInC: egt,
                dpfTempUpC: dpf,
                headlineIt: "Termico scarico in attesa lettura",
                detailIt: "Seleziona `223836` (EGT Turbo) o `2218DE` (T. DPF) per monitorare il cooldown prima dello spegnimento."
            )
        }
        if maxTemp >= 330.0 {
            return ThermalCooldownStatus(
                safeToShutdown: false,
                egtTurboInC: egt,
                dpfTempUpC: dpf,
                headlineIt: String(format: "Cooldown turbina consigliato (%.0f °C)", maxTemp),
                detailIt: "Attendere 45–90 secondi al minimo finché EGT ingresso turbina / DPF scendono sotto ~280–300 °C per proteggere i cuscinetti turbo ed evitare coking olio."
            )
        }
        return ThermalCooldownStatus(
            safeToShutdown: true,
            egtTurboInC: egt,
            dpfTempUpC: dpf,
            headlineIt: String(format: "Temperatura sicura per spegnimento (%.0f °C)", maxTemp),
            detailIt: "Turbina e DPF sotto soglia critica di cooldown termico."
        )
    }
}
