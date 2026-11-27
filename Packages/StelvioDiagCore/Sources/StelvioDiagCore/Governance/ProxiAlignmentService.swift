import Foundation

public struct ProxiNodeStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: String { moduleId }
    public let moduleId: String
    public let nameIt: String
    public let canBus: String
    public let requiredCable: String
    public let reachability: ECUReachabilityStatus
    public let reasonIt: String
}

public struct ProxiPreflightReport: Sendable, Equatable {
    public let bodyComputerReachable: Bool
    public let expectedNodesCount: Int
    public let reachableNodesCount: Int
    public let adapterCanCompleteFullProxi: Bool
    public let nodeStatuses: [ProxiNodeStatus]
    public let blockingReasonsIt: [String]
    public let summaryIt: String
}

/// Gestione ispezione preliminare e blocco di sicurezza per Allineamento PROXI su Stelvio (949).
public struct ProxiAlignmentService: Sendable {
    public init() {}

    public func preflightCheck(
        modules: [VehicleModuleSpec],
        ecuStates: [ECUCommunicationState],
        sgwState: SGWUnlockState,
        voltageV: Double?,
        rpm: Double?,
        hasVerifiedBCMProxiODX: Bool = false
    ) -> ProxiPreflightReport {
        let stateById = Dictionary(uniqueKeysWithValues: ecuStates.map { ($0.moduleId, $0) })
        let expectedProxiModules = modules.filter { $0.id != "obd" && $0.expectedOnE6b210 }

        var nodeStatuses: [ProxiNodeStatus] = []
        var missingPhysicalBusCount = 0

        for mod in expectedProxiModules {
            let current = stateById[mod.id]
            let status = current?.status ?? .notProbed
            let reason: String
            if mod.requiredAdapterCable.contains("A5") || mod.requiredAdapterCable.contains("A6") {
                missingPhysicalBusCount += 1
                reason = "Rete fisica non accessibile con KONNWEI BLE nudo sui pin 6/14: richiede \(mod.requiredAdapterCable)."
            } else {
                reason = current?.failureReasonIt ?? status.labelIt
            }
            nodeStatuses.append(
                ProxiNodeStatus(
                    moduleId: mod.id,
                    nameIt: mod.nameIt,
                    canBus: mod.canBus,
                    requiredCable: mod.requiredAdapterCable,
                    reachability: status,
                    reasonIt: reason
                )
            )
        }

        let bcmReachable = stateById["bcm"]?.status == .reachable
        var blockers: [String] = []

        if !bcmReachable {
            blockers.append("Body Computer Marelli 949 (18DA40F1) non raggiunto o non verificato.")
        }
        if missingPhysicalBusCount > 0 {
            blockers.append("L'adattatore KONNWEI BLE 5.0 copre solo la rete C1-CAN (pin 6/14): non può propagare l'allineamento PROXI ai nodi su BH-CAN (cavo A5 Blu) e C2-CAN (cavo A6 Grigio). Serve interfaccia con multiplexer elettronico o cavi adattatori A5/A6 dedicati.")
        }
        if !sgwState.allowsProtectedWrites {
            blockers.append("SGW bloccato: \(sgwState.labelIt)")
        }
        if (voltageV ?? 0) < 12.4 {
            blockers.append("Tensione batteria insufficiente o non letta (richiesti ≥ 12.4 V con mantenitore di carica).")
        }
        if let rpm, rpm.isFinite {
            if rpm > 50 {
                blockers.append("Motore non fermo: PROXI consentito solo a motore spento e quadro MAR.")
            }
        } else {
            blockers.append("Regime motore non verificato.")
        }
        if !hasVerifiedBCMProxiODX {
            blockers.append("Mancano le specifiche ODX di scrittura configurazione PROXI su Body Computer Marelli 949 (servizi $2E/$31 + Seed-Key BCM).")
        }

        let reachableCount = nodeStatuses.filter { $0.reachability == .reachable }.count
        let canComplete = blockers.isEmpty

        return ProxiPreflightReport(
            bodyComputerReachable: bcmReachable,
            expectedNodesCount: expectedProxiModules.count,
            reachableNodesCount: reachableCount,
            adapterCanCompleteFullProxi: missingPhysicalBusCount == 0,
            nodeStatuses: nodeStatuses,
            blockingReasonsIt: blockers,
            summaryIt: canComplete
                ? "Tutti i prerequisiti PROXI sono soddisfatti."
                : "Scrittura PROXI bloccata per sicurezza (\(blockers.count) motivi): esecuzione parziale su un solo bus rischierebbe il lampeggio del contachilometri e la perdita configurazione nodi."
        )
    }
}
