import Foundation

/// Stato Bluetooth dell'iPhone rilevato tramite `CBCentralManager.state`.
public enum PhoneBluetoothState: String, Codable, Sendable, Equatable {
    case unknown
    case resetting
    case unsupported
    case unauthorized
    case poweredOff
    case poweredOn

    public var labelIt: String {
        switch self {
        case .unknown: return "Inizializzazione Bluetooth"
        case .resetting: return "Ripristino stack Bluetooth"
        case .unsupported: return "BLE non supportato sul dispositivo"
        case .unauthorized: return "Permesso Bluetooth negato"
        case .poweredOff: return "Bluetooth spento su iPhone"
        case .poweredOn: return "Bluetooth iPhone attivo"
        }
    }

    public var isReady: Bool { self == .poweredOn }
}

/// Risultato verifica servizi e caratteristiche GATT dell'adattatore BLE.
public struct GATTVerificationReport: Codable, Sendable, Equatable {
    public let peripheralName: String
    public let peripheralIdentifier: String
    public let profileName: String
    public let serviceUUID: String
    public let notifyCharacteristicUUID: String
    public let notifySupportsNotify: Bool
    public let writeCharacteristicUUID: String
    public let writeTypeDescription: String
    public let maxWriteLength: Int
    public let verifiedAt: Date

    public init(
        peripheralName: String,
        peripheralIdentifier: String,
        profileName: String,
        serviceUUID: String,
        notifyCharacteristicUUID: String,
        notifySupportsNotify: Bool,
        writeCharacteristicUUID: String,
        writeTypeDescription: String,
        maxWriteLength: Int,
        verifiedAt: Date = Date()
    ) {
        self.peripheralName = peripheralName
        self.peripheralIdentifier = peripheralIdentifier
        self.profileName = profileName
        self.serviceUUID = serviceUUID
        self.notifyCharacteristicUUID = notifyCharacteristicUUID
        self.notifySupportsNotify = notifySupportsNotify
        self.writeCharacteristicUUID = writeCharacteristicUUID
        self.writeTypeDescription = writeTypeDescription
        self.maxWriteLength = maxWriteLength
        self.verifiedAt = verifiedAt
    }
}

/// Stato del collegamento Bluetooth Low Energy con l'adattatore fisico.
public enum BLEConnectionState: Codable, Sendable, Equatable {
    case disconnected
    case scanning
    case scanFinished
    case connecting(deviceName: String)
    case discoveringServices
    case verifyingGATT
    case connected(GATTVerificationReport)
    case reconnecting(attempt: Int, reason: String)
    case failed(String)

    public var labelIt: String {
        switch self {
        case .disconnected: return "Disconnesso"
        case .scanFinished: return "Ricerca completata"
        case .scanning: return "Ricerca adattatori BLE..."
        case .connecting(let name): return "Connessione a \(name)..."
        case .discoveringServices: return "Ricerca servizi GATT..."
        case .verifyingGATT: return "Verifica caratteristiche TX/RX..."
        case .connected(let report): return "Collegato (\(report.peripheralName) · \(report.serviceUUID))"
        case .reconnecting(let attempt, let reason): return "Riconnessione #\(attempt) (\(reason))"
        case .failed(let msg): return "Errore BLE: \(msg)"
        }
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Identità rilevata dell'interprete ELM327.
public struct ELMAdapterIdentity: Codable, Sendable, Equatable {
    public let name: String
    public let elmVersion: String
    public let deviceChipDescription: String
    public let supportsATSP7: Bool
    public let supports29BitHeaders: Bool
    public let obdPin16Voltage: Double?

    public init(
        name: String,
        elmVersion: String,
        deviceChipDescription: String,
        supportsATSP7: Bool,
        supports29BitHeaders: Bool,
        obdPin16Voltage: Double?
    ) {
        self.name = name
        self.elmVersion = elmVersion
        self.deviceChipDescription = deviceChipDescription
        self.supportsATSP7 = supportsATSP7
        self.supports29BitHeaders = supports29BitHeaders
        self.obdPin16Voltage = obdPin16Voltage
    }
}

/// Stato dell'interprete comandi AT / ELM327.
public enum ELMInterpreterState: Codable, Sendable, Equatable {
    case uninitialized
    case resetting
    case configuringProtocol(step: String)
    case ready(ELMAdapterIdentity)
    case degradedCloneWarning(identity: ELMAdapterIdentity, unsupportedAT: [String])
    case error(String)

    public var labelIt: String {
        switch self {
        case .uninitialized: return "Non inizializzato"
        case .resetting: return "Reset ATZ in corso..."
        case .configuringProtocol(let step): return "Configurazione \(step)..."
        case .ready(let id): return "Pronto (\(id.elmVersion))"
        case .degradedCloneWarning(let id, let cmds):
            return "Compatibilità ridotta (\(id.elmVersion)): non supporta \(cmds.joined(separator: ", "))"
        case .error(let msg): return "Errore interprete: \(msg)"
        }
    }

    public var isUsable: Bool {
        switch self {
        case .ready, .degradedCloneWarning: return true
        default: return false
        }
    }
}

/// Stato della comunicazione con ciascuna centralina (ECU).
public enum ECUReachabilityStatus: String, Codable, Sendable, Equatable {
    case notProbed
    case reachable
    case negativeResponse
    case timeout
    case physicalBusUnavailable
    case blockedBySGW

    public var labelIt: String {
        switch self {
        case .notProbed: return "Non interrogata"
        case .reachable: return "Raggiungibile"
        case .negativeResponse: return "Risposta negativa UDS"
        case .timeout: return "Nessuna risposta (timeout)"
        case .physicalBusUnavailable: return "Rete fisica non accessibile (serve cavo A5/A6)"
        case .blockedBySGW: return "Bloccata da SGW"
        }
    }
}

/// Identità letta via UDS $22 F1xx da una centralina raggiunta.
public struct ECUIdentity: Codable, Sendable, Equatable, Identifiable {
    public var id: String { ecu }
    public let ecu: String
    public let protocolDescription: String
    public let vin: String?
    public let boschHw: String?
    public let fcaHw: String?
    public let swNumber: String?
    public let calNumber: String?
    public let bootSoftware: String?
    public let notesIt: String?

    public init(
        ecu: String,
        protocolDescription: String,
        vin: String? = nil,
        boschHw: String? = nil,
        fcaHw: String? = nil,
        swNumber: String? = nil,
        calNumber: String? = nil,
        bootSoftware: String? = nil,
        notesIt: String? = nil
    ) {
        self.ecu = ecu
        self.protocolDescription = protocolDescription
        self.vin = vin
        self.boschHw = boschHw
        self.fcaHw = fcaHw
        self.swNumber = swNumber
        self.calNumber = calNumber
        self.bootSoftware = bootSoftware
        self.notesIt = notesIt
    }
}

/// Stato dinamico per singola centralina in sessione.
public struct ECUCommunicationState: Codable, Sendable, Equatable, Identifiable {
    public var id: String { moduleId }
    public let moduleId: String
    public let shortName: String
    public let nameIt: String
    public let canBus: String
    public let requestHeader: String
    public let responseHeader: String
    public let requiredAdapterCable: String
    public var status: ECUReachabilityStatus
    public var averageLatencyMs: Double?
    public var lastNegativeResponseCode: String?
    public var identity: ECUIdentity?
    public var failureReasonIt: String?

    public init(
        moduleId: String,
        shortName: String,
        nameIt: String,
        canBus: String,
        requestHeader: String,
        responseHeader: String,
        requiredAdapterCable: String,
        status: ECUReachabilityStatus = .notProbed,
        averageLatencyMs: Double? = nil,
        lastNegativeResponseCode: String? = nil,
        identity: ECUIdentity? = nil,
        failureReasonIt: String? = nil
    ) {
        self.moduleId = moduleId
        self.shortName = shortName
        self.nameIt = nameIt
        self.canBus = canBus
        self.requestHeader = requestHeader
        self.responseHeader = responseHeader
        self.requiredAdapterCable = requiredAdapterCable
        self.status = status
        self.averageLatencyMs = averageLatencyMs
        self.lastNegativeResponseCode = lastNegativeResponseCode
        self.identity = identity
        self.failureReasonIt = failureReasonIt
    }
}

/// Stato combinato a 4 livelli visibile in qualsiasi schermata dell'app.
public struct DiagnosticStackSnapshot: Sendable, Equatable {
    public var phoneBluetooth: PhoneBluetoothState = .unknown
    public var bleConnection: BLEConnectionState = .disconnected
    public var elmInterpreter: ELMInterpreterState = .uninitialized
    public var ecuStates: [ECUCommunicationState] = []
    public var isReplayMode: Bool = false
    public var replayBannerIt: String? = nil

    public init(
        phoneBluetooth: PhoneBluetoothState = .unknown,
        bleConnection: BLEConnectionState = .disconnected,
        elmInterpreter: ELMInterpreterState = .uninitialized,
        ecuStates: [ECUCommunicationState] = [],
        isReplayMode: Bool = false,
        replayBannerIt: String? = nil
    ) {
        self.phoneBluetooth = phoneBluetooth
        self.bleConnection = bleConnection
        self.elmInterpreter = elmInterpreter
        self.ecuStates = ecuStates
        self.isReplayMode = isReplayMode
        self.replayBannerIt = replayBannerIt
    }
}
