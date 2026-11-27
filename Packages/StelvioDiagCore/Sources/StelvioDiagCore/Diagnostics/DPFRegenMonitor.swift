import Foundation

/// Fase corrente del ciclo di rigenerazione DPF rilevata da EDC17C69 (`22380B`, `2218CC`, `2218DE`, `2218EC`).
public enum DPFRegenerationPhase: String, Codable, Sendable, Equatable {
    case idle
    case active
    case completed
    case interrupted

    public var labelIt: String {
        switch self {
        case .idle: return "Inattiva (Accumulo normale)"
        case .active: return "RIGENERAZIONE DPF IN CORSO"
        case .completed: return "Rigenerazione completata"
        case .interrupted: return "Rigenerazione interrotta prima del completamento"
        }
    }
}

/// Evento univoco pronto per notifica push iOS / banner UI / avviso vocale (zero notifiche duplicate sullo stesso ciclo).
public struct DPFRegenNotificationEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: DPFRegenerationPhase
    public let timestamp: Date
    public let titleIt: String
    public let bodyIt: String
    public let voicePromptIt: String
    public let progressPct: Double
    public let dpfTempUpC: Double?
    public let sootGrams: Double?

    public init(
        id: String = UUID().uuidString,
        kind: DPFRegenerationPhase,
        timestamp: Date = Date(),
        titleIt: String,
        bodyIt: String,
        voicePromptIt: String,
        progressPct: Double,
        dpfTempUpC: Double?,
        sootGrams: Double?
    ) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.titleIt = titleIt
        self.bodyIt = bodyIt
        self.voicePromptIt = voicePromptIt
        self.progressPct = progressPct
        self.dpfTempUpC = dpfTempUpC
        self.sootGrams = sootGrams
    }
}

/// Stato istantaneo completo della rigenerazione DPF e del rilevatore automatico.
public struct DPFRegenSnapshot: Codable, Sendable, Equatable {
    public let phase: DPFRegenerationPhase
    public let isRegenerating: Bool
    public let progressPct: Double
    public let peakProgressPct: Double
    public let dpfTempUpC: Double?
    public let dpfTempDownC: Double?
    public let afterInjectionMm3: Double?
    public let cloggingPct: Double?
    public let sootGrams: Double?
    public let diffPressureMbar: Double?
    public let elapsedSec: TimeInterval
    public let triggerReasonIt: String

    public init(
        phase: DPFRegenerationPhase = .idle,
        isRegenerating: Bool = false,
        progressPct: Double = 0,
        peakProgressPct: Double = 0,
        dpfTempUpC: Double? = nil,
        dpfTempDownC: Double? = nil,
        afterInjectionMm3: Double? = nil,
        cloggingPct: Double? = nil,
        sootGrams: Double? = nil,
        diffPressureMbar: Double? = nil,
        elapsedSec: TimeInterval = 0,
        triggerReasonIt: String = "Monitoraggio DPF in attesa"
    ) {
        self.phase = phase
        self.isRegenerating = isRegenerating
        self.progressPct = progressPct
        self.peakProgressPct = peakProgressPct
        self.dpfTempUpC = dpfTempUpC
        self.dpfTempDownC = dpfTempDownC
        self.afterInjectionMm3 = afterInjectionMm3
        self.cloggingPct = cloggingPct
        self.sootGrams = sootGrams
        self.diffPressureMbar = diffPressureMbar
        self.elapsedSec = elapsedSec
        self.triggerReasonIt = triggerReasonIt
    }
}

/// Macchina a stati deterministica con isteresi per rilevare avvio, completamento e interruzione della rigenerazione DPF.
public struct DPFRegenMonitor: Sendable {
    public private(set) var currentPhase: DPFRegenerationPhase = .idle
    private var regenStartDate: Date?
    private var peakProgressPct: Double = 0
    private var peakTempUpC: Double = 0
    private var activeConfirmationCount: Int = 0
    private var inactiveConfirmationCount: Int = 0

    public init() {}

    public mutating func reset() {
        currentPhase = .idle
        regenStartDate = nil
        peakProgressPct = 0
        peakTempUpC = 0
        activeConfirmationCount = 0
        inactiveConfirmationCount = 0
    }

    /// Aggiorna lo stato dai parametri correnti e restituisce un `DPFRegenNotificationEvent` SOLO sulle transizioni di stato reali.
    public mutating func update(
        values: [String: Double],
        at date: Date = Date()
    ) -> (snapshot: DPFRegenSnapshot, event: DPFRegenNotificationEvent?) {
        let progress = values["ecm_dpf_regen_progress"] ?? 0
        let forcedState = values["ecm_dpf_forced_regen_state"] ?? 0
        let afterFuel = values["ecm_fuel_after"] ?? 0
        let tempUp = values["ecm_dpf_temp_up"]
        let tempDown = values["ecm_dpf_temp_down"]
        let clog = values["ecm_dpf_clogging_pct"]
        let soot = values["ecm_dpf_soot_grams"]
        let dp = values["ecm_dpf_diff_pressure"]
        let rpm = values["ecm_rpm"] ?? values["obd_rpm_010c"]

        let progressActive = progress > 0.5 && progress < 99.8
        let forcedActive = forcedState > 0.5
        let thermalAfterActive = afterFuel > 1.2 && (tempUp ?? 0) > 420.0
        let highExothermActive = (tempUp ?? 0) >= 540.0
        let rawActive = (rpm.map { $0 > 400 } ?? true) && (forcedActive || thermalAfterActive || highExothermActive)

        var triggerParts: [String] = []
        if rawActive && progressActive { triggerParts.append(String(format: "22380B=%.0f%%", progress)) }
        if forcedActive { triggerParts.append(String(format: "2218EC=%.0f", forcedState)) }
        if thermalAfterActive { triggerParts.append(String(format: "After=%.1f mm³", afterFuel)) }
        if highExothermActive, let t = tempUp { triggerParts.append(String(format: "T.DPF=%.0f°C", t)) }
        let triggerReason = triggerParts.isEmpty
            ? "Nessuna post-iniezione attiva"
            : "Attiva (" + triggerParts.joined(separator: " · ") + ")"

        var emittedEvent: DPFRegenNotificationEvent?

        if rawActive {
            inactiveConfirmationCount = 0
            activeConfirmationCount += 1
            peakProgressPct = max(peakProgressPct, progress)
            if let t = tempUp { peakTempUpC = max(peakTempUpC, t) }

            // Attivazione immediata se 22380B/2218EC > 0 oppure dopo 2 letture concordanti su T/After (zero falsi positivi)
            let strongSignal = progressActive || forcedActive || activeConfirmationCount >= 2
            if currentPhase != .active && strongSignal {
                currentPhase = .active
                regenStartDate = date
                peakProgressPct = max(peakProgressPct, progress)
                let body = String(
                    format: "Non spegnere il motore se possibile. Avanzamento: %.0f%% · T.DPF: %@ · Fuliggine: %@.",
                    progress,
                    tempUp.map { String(format: "%.0f °C", $0) } ?? "N/D",
                    soot.map { String(format: "%.1f g", $0) } ?? "N/D"
                )
                emittedEvent = DPFRegenNotificationEvent(
                    kind: .active,
                    timestamp: date,
                    titleIt: "Rigenerazione DPF avviata su Stelvio",
                    bodyIt: body,
                    voicePromptIt: "Attenzione: rigenerazione filtro antiparticolato avviata. Evitare lo spegnimento del motore.",
                    progressPct: progress,
                    dpfTempUpC: tempUp,
                    sootGrams: soot
                )
            }
        } else {
            activeConfirmationCount = 0
            if currentPhase == .active {
                inactiveConfirmationCount += 1
                // Motore spento subito (`rpm == 0`) oppure 2 letture consecutive inattive -> fine ciclo (completato o interrotto)
                let engineStopped = (rpm ?? 800) < 100
                if engineStopped || inactiveConfirmationCount >= 2 {
                    let durationSec = regenStartDate.map { max(0, date.timeIntervalSince($0)) } ?? 0
                    let isCompleted = (peakProgressPct >= 82.0)
                        || ((soot ?? 99) <= 6.0 && (clog ?? 99) <= 28.0)
                        || (progress >= 99.0)
                    let newPhase: DPFRegenerationPhase = isCompleted ? .completed : .interrupted
                    currentPhase = newPhase
                    let title = isCompleted
                        ? "Rigenerazione DPF completata"
                        : "Rigenerazione DPF interrotta prima della fine"
                    let body = String(
                        format: "%@ (picco %.0f%% in %.1f min · residuo %@ / %@).",
                        isCompleted ? "Puoi spegnere il motore dopo breve cooldown turbina" : "Ciclo interrotto prematuramente",
                        peakProgressPct,
                        durationSec / 60.0,
                        soot.map { String(format: "%.1f g", $0) } ?? "N/D",
                        clog.map { String(format: "%.0f%%", $0) } ?? "N/D"
                    )
                    let voice = isCompleted
                        ? "Rigenerazione DPF completata regolarmente."
                        : "Attenzione: rigenerazione DPF interrotta prima del completamento."
                    emittedEvent = DPFRegenNotificationEvent(
                        kind: newPhase,
                        timestamp: date,
                        titleIt: title,
                        bodyIt: body,
                        voicePromptIt: voice,
                        progressPct: progress,
                        dpfTempUpC: tempUp,
                        sootGrams: soot
                    )
                    regenStartDate = nil
                    inactiveConfirmationCount = 0
                }
            }
        }

        let elapsed = (currentPhase == .active) ? (regenStartDate.map { max(0, date.timeIntervalSince($0)) } ?? 0) : 0
        let snap = DPFRegenSnapshot(
            phase: currentPhase,
            isRegenerating: currentPhase == .active,
            progressPct: progress,
            peakProgressPct: peakProgressPct,
            dpfTempUpC: tempUp,
            dpfTempDownC: tempDown,
            afterInjectionMm3: afterFuel > 0 ? afterFuel : nil,
            cloggingPct: clog,
            sootGrams: soot,
            diffPressureMbar: dp,
            elapsedSec: elapsed,
            triggerReasonIt: triggerReason
        )
        return (snap, emittedEvent)
    }
}

/// Advisor termico turbocompressore / DPF: previene spegnimenti a caldo dopo guida sostenuta o rigenerazione (`EGT > 320 °C`).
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
