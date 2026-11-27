import Foundation

public struct AdaptationDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let titleIt: String
    public let ecu: String
    public let oemJustificationIt: String
    public let prerequisitesIt: [String]
    public let finalVerificationIt: String
    public let recoveryProcedureIt: String
    public let requiresEngineOff: Bool
    public let minVoltageV: Double
    public let hasVerifiedPublicODXCommand: Bool
    public let requiredMissingArtifactIt: String?

    public init(
        id: String,
        titleIt: String,
        ecu: String,
        oemJustificationIt: String,
        prerequisitesIt: [String],
        finalVerificationIt: String,
        recoveryProcedureIt: String,
        requiresEngineOff: Bool,
        minVoltageV: Double,
        hasVerifiedPublicODXCommand: Bool,
        requiredMissingArtifactIt: String?
    ) {
        self.id = id
        self.titleIt = titleIt
        self.ecu = ecu
        self.oemJustificationIt = oemJustificationIt
        self.prerequisitesIt = prerequisitesIt
        self.finalVerificationIt = finalVerificationIt
        self.recoveryProcedureIt = recoveryProcedureIt
        self.requiresEngineOff = requiresEngineOff
        self.minVoltageV = minVoltageV
        self.hasVerifiedPublicODXCommand = hasVerifiedPublicODXCommand
        self.requiredMissingArtifactIt = requiredMissingArtifactIt
    }
}

public enum ProtectedOperationOutcome: Sendable, Equatable {
    case blocked(reasonsIt: [String])
    case completedVerified(initialStateSnapshot: [String: String], finalCheckIt: String)
    case interruptedUncertainOutcome(initialStateSnapshot: [String: String], failureIt: String, recoveryProcedureIt: String)
}

/// Gestione sicura degli adattamenti: prerequisiti, conferma esplicita, snapshot iniziale, NO retry automatico su scritture, procedura di recupero.
public actor AdaptationService {
    public static let catalog: [AdaptationDefinition] = [
        AdaptationDefinition(
            id: "dpf_diff_pressure_offset",
            titleIt: "Apprendimento sensore pressione differenziale DPF",
            ecu: "ECM",
            oemJustificationIt: "Prescritto dal costruttore dopo sostituzione sensore ΔP, sostituzione/lavaggio tubazioni ΔP o smontaggio corpo DPF/turbina.",
            prerequisitesIt: [
                "Quadro acceso (MAR) con motore spento (0 giri/min)",
                "Tensione batteria ≥ 12.2 V",
                "Collegamento BLE e interprete ELM stabili",
                "Sblocco SGW (se vettura post-SGW)",
                "Contenitore ODX / Routine $31 + Seed-Key $27 verificato"
            ],
            finalVerificationIt: "Verificare a quadro acceso e motore spento che DID 2218E2 legga 0 ± 2 mbar e nessun DTC P14D1.",
            recoveryProcedureIt: "Se interrotto: NON ripetere automaticamente. Spegnere quadro per 60 s, attendere sleep rete CAN, rileggere 2218E2 e DTC $19 02; ripetere solo con alimentazione stabilizzata.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RoutineIdentifier $31 e algoritmo SecurityAccess $27 Livello 01/03)."
        ),
        AdaptationDefinition(
            id: "egr_self_learning",
            titleIt: "Azzeramento parametri autoadattativi valvola EGR",
            ecu: "ECM",
            oemJustificationIt: "Prescritto esclusivamente dopo pulizia/sostituzione valvola EGR o corpo farfallato.",
            prerequisitesIt: [
                "Quadro acceso (MAR) con motore spento (0 giri/min)",
                "Tensione batteria ≥ 12.2 V",
                "Temperatura refrigerante nei limiti procedura",
                "Sblocco SGW + specifica ODX Routine $31"
            ],
            finalVerificationIt: "Verificare comando vs posizione EGR (22189B vs 22189C) al minimo e chiusura a 0% in accelerazione.",
            recoveryProcedureIt: "Spegnere il quadro 90 secondi per consentire il ciclo di self-test meccanico alla riaccensione; controllare assenza DTC P0401/P0402.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RoutineIdentifier $31 EGR + SecurityAccess $27)."
        ),
        AdaptationDefinition(
            id: "dpf_replacement_reset",
            titleIt: "Sostituzione DPF (azzeramento ceneri e resistenza flusso)",
            ecu: "ECM",
            oemJustificationIt: "DA ESEGUIRE SOLO A FRONTE DI DPF NUOVO O LAVATO A BANCO. L'esecuzione su filtro usato azzera la massa ceneri e causa rigenerazioni ogni ~50 km.",
            prerequisitesIt: [
                "Conferma fisica sostituzione o lavaggio professionale DPF",
                "Motore spento (0 giri/min), quadro MAR, tensione ≥ 12.2 V",
                "Sblocco SGW + specifica ODX Routine $31"
            ],
            finalVerificationIt: "Leggere DID 223806 (km sostituzione DPF = 0 km) e 2218E4 (stato iniziale); verificare dopo prova su strada ΔP coerente.",
            recoveryProcedureIt: "In caso di esito incerto, leggere immediatamente DID 223806 e 2218AA per verificare se il contatore ceneri è stato azzerato prima di qualsiasi altro comando.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RoutineIdentifier $31 DPF Replacement + SecurityAccess $27)."
        ),
        AdaptationDefinition(
            id: "oil_degradation_reset",
            titleIt: "Azzeramento degrado olio motore (dopo tagliando)",
            ecu: "ECM",
            oemJustificationIt: "Prescritto al cambio olio/filtro per aggiornare il modello diluizione gasolio e prevenire errori/spie cambio olio.",
            prerequisitesIt: [
                "Olio e filtro fisicamente sostituiti (livello verificato su astina)",
                "Motore spento, quadro MAR, tensione ≥ 12.2 V",
                "Sblocco SGW + specifica ODX"
            ],
            finalVerificationIt: "Verificare DID 223813 (degrado olio ripristinato) e 223810 (distanza al prossimo cambio olio).",
            recoveryProcedureIt: "Se interrotto, rileggere 223813 e 22380C (contatore cambi olio) senza inviare retry automatici.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RoutineIdentifier Oil Service Reset)."
        )
    ]

    public private(set) var lastUncertainOperationIt: String?
    public private(set) var writeRetryCount: Int = 0

    public init() {}

    /// Valuta se l'adattamento può essere eseguito sull'auto in sicurezza.
    public func checkEligibility(
        adaptation: AdaptationDefinition,
        rpm: Double?,
        voltageV: Double?,
        sgwState: SGWUnlockState,
        operatorConfirmed: Bool,
        isConnected: Bool
    ) -> [String] {
        var blockers: [String] = []
        if !isConnected {
            blockers.append("Collegamento BLE/ELM alla centralina non attivo.")
        }
        if adaptation.requiresEngineOff, let rpm, rpm > 50 {
            blockers.append(String(format: "Motore acceso (%.0f giri/min): spegnere il motore e lasciare solo il quadro acceso.", rpm))
        } else if adaptation.requiresEngineOff && rpm == nil {
            blockers.append("Regime motore non rilevato: impossibile confermare motore fermo.")
        }
        if let voltageV {
            if voltageV < adaptation.minVoltageV {
                blockers.append(String(format: "Tensione batteria troppo bassa (%.2f V < %.1f V richiesti).", voltageV, adaptation.minVoltageV))
            }
        } else {
            blockers.append("Tensione batteria non verificata.")
        }
        if !sgwState.allowsProtectedWrites {
            blockers.append("SGW attivo o non autorizzato: \(sgwState.labelIt)")
        }
        if !adaptation.hasVerifiedPublicODXCommand {
            blockers.append("Funzione di scrittura bloccata: manca \(adaptation.requiredMissingArtifactIt ?? "specifica ODX ufficiale").")
        }
        if !operatorConfirmed {
            blockers.append("Manca la conferma esplicita dell'operatore.")
        }
        return blockers
    }

    /// Esegue la scrittura SOLO per combinazioni completamente autorizzate e collaudate. Mai retry automatici.
    public func executeAuthorizedProcedure(
        adaptation: AdaptationDefinition,
        initialSnapshot: [String: String],
        rpm: Double?,
        voltageV: Double?,
        sgwState: SGWUnlockState,
        operatorConfirmed: Bool,
        isConnected: Bool,
        performSingleWrite: () async throws -> String
    ) async -> ProtectedOperationOutcome {
        let blockers = checkEligibility(
            adaptation: adaptation,
            rpm: rpm,
            voltageV: voltageV,
            sgwState: sgwState,
            operatorConfirmed: operatorConfirmed,
            isConnected: isConnected
        )
        guard blockers.isEmpty else {
            return .blocked(reasonsIt: blockers)
        }

        // Regola tassativa: UNA sola esecuzione, ZERO retry automatici in caso di errore/interruzione.
        writeRetryCount = 0
        do {
            let finalCheck = try await performSingleWrite()
            lastUncertainOperationIt = nil
            return .completedVerified(initialStateSnapshot: initialSnapshot, finalCheckIt: finalCheck)
        } catch {
            lastUncertainOperationIt = "\(adaptation.titleIt): esito incerto dopo interruzione (\(error.localizedDescription))."
            return .interruptedUncertainOutcome(
                initialStateSnapshot: initialSnapshot,
                failureIt: error.localizedDescription,
                recoveryProcedureIt: adaptation.recoveryProcedureIt
            )
        }
    }
}
