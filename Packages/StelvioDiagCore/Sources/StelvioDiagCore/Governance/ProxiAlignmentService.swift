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

/// Risultato decodifica in sola lettura di un singolo byte noto della configurazione PROXI Giorgio (949/952).
public struct ProxiDecodedByteFinding: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { mesByteNumber }
    public let mesByteNumber: Int
    public let rawHex: String
    public let binaryBits: String
    public let featureNameIt: String
    public let decodedStateIt: String
    public let engineeringNoteIt: String
}

/// Esito dell'analisi in sola lettura di un backup esadecimale PROXI (formato MultiECUScan / AlfaOBD, numerazione 1-based).
public struct ProxiBackupInspectionReport: Codable, Sendable, Equatable {
    public let byteCount: Int
    public let layoutFamilyIt: String
    public let decodedFindings: [ProxiDecodedByteFinding]
    public let warningsIt: [String]
}

/// Ispettore e calcolatore bitwise in SOLA LETTURA per i backup PROXI della piattaforma Giorgio (Stelvio 949 / Giulia 952).
public enum ProxiConfigurationInspector {
    /// Analizza in sola lettura una stringa esadecimale di backup PROXI (es. 157–260 byte copiati da MultiECUScan `Ctrl+Alt+C`).
    public static func inspectHexBackup(_ rawHexString: String) -> ProxiBackupInspectionReport? {
        let bytes = ISOTPReassembler.parseHexBytes(rawHexString)
        guard bytes.count >= 64 else { return nil }

        let layout: String
        if bytes.count <= 160 {
            layout = "Layout PROXI standard pre-MY20 (\(bytes.count) byte)"
        } else {
            layout = "Layout PROXI esteso MY20+ (\(bytes.count) byte)"
        }

        var findings: [ProxiDecodedByteFinding] = []
        var warnings: [String] = []

        func byteAtMES(_ mesIndex1Based: Int) -> UInt8? {
            let idx = mesIndex1Based - 1
            guard idx >= 0 && idx < bytes.count else { return nil }
            return bytes[idx]
        }

        func bin8(_ b: UInt8) -> String {
            let s = String(b, radix: 2)
            return String(repeating: "0", count: max(0, 8 - s.count)) + s
        }

        // Byte 58 (bit 1): Apertura/chiusura comfort cristalli da telecomando
        if let b58 = byteAtMES(58) {
            let enabled = (b58 & 0x02) != 0
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 58,
                    rawHex: String(format: "%02X", b58),
                    binaryBits: bin8(b58),
                    featureNameIt: "Cristalli Comfort da Telecomando (Byte 58 bit 1)",
                    decodedStateIt: enabled ? "Abilitato (bit 1 = 1)" : "Disabilitato (bit 1 = 0)",
                    engineeringNoteIt: "Controlla apertura/chiusura finestrini tenendo premuto il telecomando."
                )
            )
        }

        // Byte 63 (bit 0..3): Tipo batteria IBS
        if let b63 = byteAtMES(63) {
            let nibble = b63 & 0x0F
            let batDesc: String
            switch nibble {
            case 0x01: batDesc = "80Ah 680A (Default EU Benzina)"
            case 0x02: batDesc = "95Ah 800A (Default NAFTA)"
            case 0x03: batDesc = "80Ah 680A EFB/AGM (Default Stelvio/Giulia 2.2 Diesel)"
            case 0x08: batDesc = "H7 Piombo Acido (Flooded)"
            case 0x09: batDesc = "H7 AGM"
            case 0x0A: batDesc = "H8 Piombo Acido (Flooded)"
            case 0x0B: batDesc = "H8 AGM 95Ah (Default MY20+)"
            default: batDesc = String(format: "Codice batteria 0x%X", nibble)
            }
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 63,
                    rawHex: String(format: "%02X", b63),
                    binaryBits: bin8(b63),
                    featureNameIt: "Configurazione Batteria Sensore IBS (Byte 63 bit 0..3)",
                    decodedStateIt: batDesc,
                    engineeringNoteIt: "Il sensore IBS apprende comunque automaticamente la capacità dopo un reset/scollegamento corretto."
                )
            )
        }

        // Byte 88: Selettore DNA / Race Mode
        if let b88 = byteAtMES(88) {
            let dnaDesc: String
            switch b88 {
            case 0xAC, 0xA8:
                dnaDesc = "Tipo 1 OEM Standard (D · N · A senza Race)"
            case 0xCC, 0xC8:
                dnaDesc = "Tipo 2 DNA + RACE (grafica Race attiva su IPC, ESC/FCW ridotti)"
                warnings.append("Byte 88 = \(String(format: "%02X", b88)) (Race Tipo 2): su 2.2 JTDm / 2.0T la mappa pedale ECM resta fissa in lineare 'N' in tutte le modalità DNA; richiede inoltre CDCM ≥ SW 501 e le 3 calibrazioni ABS MK C1 con cavo A6 Grigio.")
            case 0xEC:
                dnaDesc = "Tipo 3 DNA + SPORT (ESC OFF per CDCM antecedenti a SW 501)"
                warnings.append("Byte 88 = EC (Sport Tipo 3): disattiva FCW/ESC ma imposta la mappa pedale ECM fissa su 'N'.")
            default:
                dnaDesc = String(format: "Configurazione personalizzata (0x%02X)", b88)
            }
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 88,
                    rawHex: String(format: "%02X", b88),
                    binaryBits: bin8(b88),
                    featureNameIt: "Selettore Dinamico Alfa DNA / Race (Byte 88)",
                    decodedStateIt: dnaDesc,
                    engineeringNoteIt: "OEM = AC/A8 · Race = CC · Sport (CDCM < 501) = EC."
                )
            )
        }

        // Byte 115: Hub USB / CarPlay & Android Auto
        if let b115 = byteAtMES(115) {
            let usbDesc: String
            switch b115 {
            case 0x14: usbDesc = "Hub Singolo USB Base (0x14)"
            case 0x15: usbDesc = "Hub Doppio USB / Apple CarPlay & Android Auto (0x15)"
            default: usbDesc = String(format: "Variante Media Hub 0x%02X", b115)
            }
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 115,
                    rawHex: String(format: "%02X", b115),
                    binaryBits: bin8(b115),
                    featureNameIt: "Media Hub USB / CarPlay (Byte 115)",
                    decodedStateIt: usbDesc,
                    engineeringNoteIt: "Usato nei retrofit CarPlay/Android Auto insieme ai byte ETM."
                )
            )
        }

        // Byte 126 (bit 5): Colpo spazzola tergi extra (After-Wipe)
        if let b126 = byteAtMES(126) {
            let afterWipeEnabled = (b126 & 0x20) == 0
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 126,
                    rawHex: String(format: "%02X", b126),
                    binaryBits: bin8(b126),
                    featureNameIt: "Passata Tergi Supplementare After-Wipe (Byte 126 bit 5)",
                    decodedStateIt: afterWipeEnabled ? "Abilitata (bit 5 = 0)" : "Disabilitata (bit 5 = 1)",
                    engineeringNoteIt: "Logica bit invertita: 0 abilita il colpo extra dopo il lavavetro."
                )
            )
        }

        // Byte 156 (bit 4): Logica Palette al Volante Euro vs NAFTA
        if let b156 = byteAtMES(156) {
            let isUSLogic = (b156 & 0x10) != 0
            let euroTarget = b156 & (~UInt8(0x10))
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 156,
                    rawHex: String(format: "%02X", b156),
                    binaryBits: bin8(b156),
                    featureNameIt: "Logica Palette Cambio ZF 8HP (Byte 156 bit 4)",
                    decodedStateIt: isUSLogic
                        ? "Logica NAFTA (bit 4 = 1) → per logica Europea solo bit 4 a 0: \(String(format: "%02X", euroTarget))"
                        : "Logica Europea attiva (bit 4 = 0: [+] inserisce D, [+]+[-] inserisce N)",
                    engineeringNoteIt: "Non sovrascrivere mai l'intero byte con '40': azzerare esclusivamente il bit 4 preservando i bit 0..3."
                )
            )
        }

        // Byte 166 (bit 2): Highway Assist System (HAS / TJA, solo layout esteso MY20+)
        if let b166 = byteAtMES(166) {
            let hasEnabled = (b166 & 0x04) != 0
            findings.append(
                ProxiDecodedByteFinding(
                    mesByteNumber: 166,
                    rawHex: String(format: "%02X", b166),
                    binaryBits: bin8(b166),
                    featureNameIt: "Highway Assist System HAS / TJA (Byte 166 bit 2)",
                    decodedStateIt: hasEnabled ? "Abilitato (bit 2 = 1)" : "Disabilitato (bit 2 = 0)",
                    engineeringNoteIt: "Richiede MY20+, radar DASM, telecamera HALF, volante capacitivo e navigatore attivo."
                )
            )
        }

        warnings.append("Promemoria architetturale: un allineamento PROXI incompleto (senza cavi A5 Blu BH-CAN 125k e A6 Grigio C2-CAN 500k) attiva il bit `SysEOLsts` (`0x356` byte 4 bit 2) causando il lampeggio dell'odometro.")

        return ProxiBackupInspectionReport(
            byteCount: bytes.count,
            layoutFamilyIt: layout,
            decodedFindings: findings,
            warningsIt: warnings
        )
    }

    /// Calcola in modo sicuro la modifica di un singolo bit (0..7) senza alterare gli altri 7 bit del byte PROXI.
    public static func computeSingleBitChange(originalByte: UInt8, bitIndex: Int, setHigh: Bool) -> UInt8 {
        guard (0...7).contains(bitIndex) else { return originalByte }
        let mask = UInt8(1 << bitIndex)
        return setHigh ? (originalByte | mask) : (originalByte & (~mask))
    }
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
            blockers.append("L'adattatore KONNWEI BLE 5.0 copre solo la rete C1-CAN (pin 6/14): non può propagare l'allineamento PROXI ai nodi su BH-CAN (cavo A5 Blu, 125 kbps) e C2-CAN (cavo A6 Grigio, 500 kbps). Serve interfaccia con multiplexer elettronico o cavi adattatori A5/A6 dedicati.")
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
                : "Scrittura PROXI bloccata per sicurezza (\(blockers.count) motivi): esecuzione parziale su un solo bus attiverebbe il bit SysEOLsts (0x356) causando il lampeggio del contachilometri."
        )
    }
}
