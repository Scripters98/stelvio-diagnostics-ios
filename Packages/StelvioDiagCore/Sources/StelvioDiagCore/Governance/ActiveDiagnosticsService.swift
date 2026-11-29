import Foundation

public struct ActuatorTestDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let titleIt: String
    public let ecu: String
    public let canRequestHeader: String
    public let binaryRoutineOrDIDHex: String
    public let controlTypeIt: String
    public let durationSec: Int
    public let safetyPrerequisitesIt: [String]
    public let expectedPhysicalObservationIt: String
    public let requiresEngineOff: Bool
    public let minVoltageV: Double
    public let hasVerifiedPublicPayload: Bool
    public let requiredMissingArtifactIt: String?
}

/// Catalogo Diagnosi Attiva (Test Attuatori equivalenti AlfaOBD) su EDC17C69 `10SW043727` e IPC, governati da prerequisiti reali e zero retry.
public actor ActiveDiagnosticsService {
    public static let catalog: [ActuatorTestDefinition] = [
        ActuatorTestDefinition(
            id: "act_aux_coolant_pump_80",
            titleIt: "Pompa elettrica refrigerante ausiliaria (circuito BT 80%)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F / RID $038x (tabella 10SW043727)",
            controlTypeIt: "Duty cycle 80% / spurgo LIN circuito BT turbina-intercooler",
            durationSec: 30,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo (0 giri/min)", "Tensione ≥ 12.2 V", "Sblocco SGW (post-2018)", "Specifiche ODX payload $2F"],
            expectedPhysicalObservationIt: "Ronzio uniforme girante pompa BT e assenza bolle nella vaschetta ausiliaria (verifica U05AA).",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 (controlStateMask $2F / RID spurgo BT)."
        ),
        ActuatorTestDefinition(
            id: "act_radiator_fan_1_2",
            titleIt: "Elettroventola raffreddamento motore (Velocità 1 / 2 PWM)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F (tabella 0x21FDA0..0x21FF7C)",
            controlTypeIt: "Impulso / modulazione ventola radiatore",
            durationSec: 10,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.4 V", "Mani lontane dalle pale", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Avvio graduale ventola radiatore ai due stadi e rientro allo stop.",
            requiresEngineOff: true,
            minVoltageV: 12.4,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F IOControl Fan)."
        ),
        ActuatorTestDefinition(
            id: "act_oil_pump_solenoid",
            titleIt: "Elettrovalvola pompa olio a portata variabile (OilPPSSwt)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F (stadio 194F)",
            controlTypeIt: "Commutazione bistadio Alta/Bassa portata",
            durationSec: 10,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Clic netto del solenoide in zona coppa olio; al banco/diagnostica verifica variazione stadio `22194F` e assenza `P06DA`.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F Oil Pump Solenoid)."
        ),
        ActuatorTestDefinition(
            id: "act_egr_valve_sweep",
            titleIt: "Attuazione ciclica valvola EGR alta pressione",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "RID 0x0260 / 0x0262 (tabella $31 10SW043727)",
            controlTypeIt: "Ciclo apertura/chiusura 0% → 100%",
            durationSec: 15,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Movimento fluido feedback posizione EGR (`22189C`) senza impuntamenti.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($31 EGR Actuator)."
        ),
        ActuatorTestDefinition(
            id: "act_vgt_vane_sweep",
            titleIt: "Attuatore geometria variabile turbocompressore (VGT)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "RID / $2F VGT (`22189F`/`2218A0`)",
            controlTypeIt: "Escursione completa fine-corsa palette VGT",
            durationSec: 15,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Corsa libera e silenziosa dell'asta attuatore con feedback `2218A0` lineare 0–100%.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F/$31 VGT)."
        ),
        ActuatorTestDefinition(
            id: "act_throttle_tva_sweep",
            titleIt: "Corpo farfallato motorizzato / anti-scuotimento (TVA)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F (`221924`/`221925`)",
            controlTypeIt: "Chiusura/apertura farfalla aspirazione",
            durationSec: 10,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Oscillazione farfalla senza attriti o errori `P0121/P2100`.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F TVA)."
        ),
        ActuatorTestDefinition(
            id: "act_fuel_lift_pump",
            titleIt: "Pompa elettrica bassa pressione serbatoio carburante",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F Fuel Pump Relay",
            controlTypeIt: "Attivazione pompa mandata gasolio",
            durationSec: 20,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.2 V", "Nessuna perdita sul circuito carburante"],
            expectedPhysicalObservationIt: "Flusso regolare senza cavitazione o bolle d'aria.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F Fuel Pump)."
        ),
        ActuatorTestDefinition(
            id: "act_glow_plugs_relay",
            titleIt: "Centralina preriscaldo candelette (`22190B`)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "UDS $2F Glow Relay",
            controlTypeIt: "Eccitazione controllo candelette 5 s",
            durationSec: 5,
            safetyPrerequisitesIt: ["Quadro MAR, motore fermo", "Tensione ≥ 12.4 V", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Assorbimento corrente su pinza amperometrica / calata tensione su `221005` e comando `22190B` attivo.",
            requiresEngineOff: true,
            minVoltageV: 12.4,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($2F Glow Module)."
        ),
        ActuatorTestDefinition(
            id: "act_cylinder_cutoff",
            titleIt: "Test esclusione singolo iniettore (Cilindri 1–4 al minimo)",
            ecu: "ECM",
            canRequestHeader: "18DA10F1",
            binaryRoutineOrDIDHex: "RID 0x0208 / 0x038x (tabella $31)",
            controlTypeIt: "Esclusione temporanea singolo cilindro (diagnosi bilanciamento)",
            durationSec: 10,
            safetyPrerequisitesIt: ["Motore al minimo a caldo (≥ 75 °C)", "Cambio in P/N, freno stazionamento inserito", "Sblocco SGW + ODX"],
            expectedPhysicalObservationIt: "Caduta uniforme di regime/compensazione al taglio di ciascun cilindro; un cilindro che non fa calare il regime indica mancata combustione/compressione.",
            requiresEngineOff: false,
            minVoltageV: 12.5,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D EDC17C69_949 ($31 Cylinder Balance Cutoff)."
        ),
        ActuatorTestDefinition(
            id: "act_ipc_gauge_sweep_leds",
            titleIt: "Test lancette, display TFT e spie Quadro Strumenti (IPC)",
            ecu: "IPC",
            canRequestHeader: "18DA60F1",
            binaryRoutineOrDIDHex: "UDS $2F su 18DA60F1",
            controlTypeIt: "Sweep contagiri/tachimetro + accensione spie",
            durationSec: 10,
            safetyPrerequisitesIt: ["Quadro MAR, veicolo fermo", "Tensione ≥ 12.2 V", "Sblocco SGW + ODX IPC"],
            expectedPhysicalObservationIt: "Fondo scala simultaneo lancette e accensione regolare di tutte le spie.",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicPayload: false,
            requiredMissingArtifactIt: "Stellantis ODX-D IPC_949 ($2F Actuator)."
        )
    ]

    public init() {}

    public func checkEligibility(
        test: ActuatorTestDefinition,
        rpm: Double?,
        voltageV: Double?,
        sgwState: SGWUnlockState,
        operatorConfirmed: Bool,
        isConnected: Bool
    ) -> [String] {
        var blockers: [String] = []
        if !isConnected { blockers.append("Adattatore BLE/ELM non connesso.") }
        if test.requiresEngineOff, let rpm, rpm > 50 {
            blockers.append(String(format: "Motore acceso (%.0f giri/min): test consentito solo a motore spento.", rpm))
        }
        if !test.requiresEngineOff, (rpm ?? 0) < 500 {
            blockers.append("Questo test richiede motore al minimo a caldo.")
        }
        if (voltageV ?? 0) < test.minVoltageV {
            blockers.append(String(format: "Tensione insufficiente (< %.1f V).", test.minVoltageV))
        }
        if !sgwState.allowsProtectedWrites {
            blockers.append("SGW bloccato: \(sgwState.labelIt)")
        }
        if !test.hasVerifiedPublicPayload {
            blockers.append("Comando bloccato: manca \(test.requiredMissingArtifactIt ?? "ODX ufficiale").")
        }
        if !operatorConfirmed {
            blockers.append("Manca la conferma manuale dell'operatore.")
        }
        return blockers
    }
}
