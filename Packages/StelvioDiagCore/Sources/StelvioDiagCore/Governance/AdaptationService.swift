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
            titleIt: "Azzeramento degrado olio motore (ECM — dopo tagliando)",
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
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RID 0x2000 Oil Service Reset)."
        ),
        AdaptationDefinition(
            id: "ipc_service_interval_reset",
            titleIt: "Reset Service / Tagliando Quadro Strumenti (IPC 18DA60F1)",
            ecu: "IPC",
            oemJustificationIt: "Spegne l'avviso manutenzione sul display TFT e reimposta il contatore tagliandi lato quadro strumenti in complemento al reset ECM.",
            prerequisitesIt: [
                "Azzeramento degrado olio ECM completato se vettura Diesel",
                "Quadro MAR, veicolo fermo, tensione ≥ 12.2 V",
                "Sblocco SGW + specifica ODX IPC_949"
            ],
            finalVerificationIt: "Verificare nel menu info vettura del TFT assenza di scadenza service immediata.",
            recoveryProcedureIt: "Rileggere stato service IPC ed eseguire spegnimento quadro 60 s prima di ritentare manualmente.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D IPC_949 (Service Reset $2E/$31 + SGW)."
        ),
        AdaptationDefinition(
            id: "dpf_forced_static_regen",
            titleIt: "Rigenerazione forzata DPF di servizio (da fermo)",
            ecu: "ECM",
            oemJustificationIt: "Consentita SOLO in aree aperte quando l'accumulo ha bloccato le rigenerazioni su strada (`P2463`) dopo verifica livello olio non diluito.",
            prerequisitesIt: [
                "Veicolo fermo all'aperto, cofano chiuso/monitorato, cambio in P/N, freno di stazionamento inserito, nessun pedale premuto",
                "Livello olio motore verificato sull'astina (NO sovra-livello da gasolio)",
                "Temperatura refrigerante (221003) ≥ 75 °C e carburante > 1/4 serbatoio",
                "Sblocco SGW + specifica ODX EDC17C69_949"
            ],
            finalVerificationIt: "Monitorare avanzamento 22380B fino a 100%, EGT 2218DE ~600 °C e fine ciclo `2218AA` ~3.5–4.9 g; verificare assenza DTC.",
            recoveryProcedureIt: "In caso di interruzione lasciare raffreddare il motore al minimo per 3–5 minuti (mai spegnere subito a 600 °C sul turbo), poi rileggere 2218AA/2218E4 e DTC.",
            requiresEngineOff: false,
            minVoltageV: 12.5,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RID Service Regeneration $31 + $27)."
        ),
        AdaptationDefinition(
            id: "injector_ima_coding",
            titleIt: "Codifica codici IMA iniettori Bosch (Cilindri 1–4)",
            ecu: "ECM",
            oemJustificationIt: "Obbligatoria dopo sostituzione o scambio fisico di uno o più iniettori Bosch per allineare le tolleranze di portata in ECU (`$2E 3829..382C`).",
            prerequisitesIt: [
                "Validazione formale codice IMA a 7 caratteri (esclusi J/O/Q/U) stampato sulla testa iniettore",
                "Motore spento, quadro MAR, tensione ≥ 12.2 V",
                "Sblocco SGW + SecurityAccess $27 Livello 0x1B (confermato in tabella $2E 10SW043727)"
            ],
            finalVerificationIt: "Rileggere DID 223829..22382C dopo ciclo quadro OFF/ON e verificare regolarità correzioni 223800..223803 al minimo.",
            recoveryProcedureIt: "Se interrotto, rileggere immediatamente 223829..22382C per accertare quale cilindro contiene il vecchio vs nuovo codice IMA.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Algoritmo SecurityAccess $27 Livello 0x1B Bosch/Stellantis + SGW."
        ),
        AdaptationDefinition(
            id: "tva_throttle_self_learning",
            titleIt: "Azzeramento autoadattativi corpo farfallato (TVA)",
            ecu: "ECM",
            oemJustificationIt: "Indicato dopo pulizia o sostituzione valvola farfalla aspirazione (`221924`/`221925`) per riallineare gli end-stop meccanici.",
            prerequisitesIt: ["Motore spento, quadro MAR", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            finalVerificationIt: "Spegnere quadro 60 s per self-test meccanico e verificare assenza DTC.",
            recoveryProcedureIt: "Spegnere quadro 60 s, attendere click battuta meccanica, riaccendere e rileggere DTC.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RID TVA Self-Learning)."
        ),
        AdaptationDefinition(
            id: "rail_mprop_learning",
            titleIt: "Apprendimento regolatore portata/pressione Rail (MPROP / DRV)",
            ecu: "ECM",
            oemJustificationIt: "Prescritto dopo sostituzione valvola dosatrice su pompa alta pressione o sensore rail per eliminare pendolamenti `221946 vs 221947`.",
            prerequisitesIt: ["Motore spento, quadro MAR", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            finalVerificationIt: "Al minimo verificare scarto `|221946 - 221947| < 15 bar` e assenza P0087/P0088.",
            recoveryProcedureIt: "Attendere 60 s quadro OFF, verificare assenza perdite/aria nel gasolio e rileggere DTC.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RID MPROP/Rail Adaptation)."
        ),
        AdaptationDefinition(
            id: "fuel_system_bleed",
            titleIt: "Spurgo aria circuito alimentazione gasolio (dopo filtro)",
            ecu: "ECM",
            oemJustificationIt: "Attiva ripetutamente la pompa elettrica di bassa pressione serbatoio dopo sostituzione filtro gasolio per evitare avviamenti a secco della CP4.",
            prerequisitesIt: ["Motore spento, quadro MAR", "Tensione ≥ 12.4 V", "Raccordi filtro serrati"],
            finalVerificationIt: "Assenza bolle / pressione avviamento immediata > 250 bar al primo giro motore.",
            recoveryProcedureIt: "Eseguire ciclo quadro OFF/ON 30 s e ricontrollare tenuta raccordi filtro gasolio.",
            requiresEngineOff: true,
            minVoltageV: 12.4,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (RID Fuel Bleed)."
        ),
        AdaptationDefinition(
            id: "tcm_zf8hp_adaptations_reset",
            titleIt: "Reset parametri autoadattativi cambio automatico ZF 8HP (TCM 18DA18F1)",
            ecu: "TCM",
            oemJustificationIt: "Prescritto SOLO dopo sostituzione olio cambio/coppa ZF 8HP, riparazione meccatronica o sostituzione frizioni interne.",
            prerequisitesIt: [
                "Livello olio cambio AT8 verificato a temperatura 30–50 °C (`2204FE`)",
                "Motore spento, leva in P, tensione ≥ 12.4 V",
                "Sblocco SGW + ODX TCM_ZF8HP_949"
            ],
            finalVerificationIt: "Eseguire ciclo di apprendimento su strada (marce 1→8 con acceleratore costante 25–35% + rilasci graduali in scalata).",
            recoveryProcedureIt: "Se interrotto, leggere DTC su 18DA18F1 e completare con cautela il ciclo di apprendimento frizioni ZF.",
            requiresEngineOff: true,
            minVoltageV: 12.4,
            hasVerifiedPublicODXCommand: false,
            requiredMissingArtifactIt: "Stellantis ODX-D TCM ZF8HP_949 ($31 Adaptations Reset)."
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
