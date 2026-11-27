import Foundation

public struct DiscoveredAdapter: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let rssi: Int
    public let advertisedServiceUUIDs: [String]

    public init(id: String, name: String, rssi: Int, advertisedServiceUUIDs: [String]) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.advertisedServiceUUIDs = advertisedServiceUUIDs
    }
}

public enum TransportError: Error, LocalizedError, Sendable, Equatable {
    case bluetoothUnavailable(PhoneBluetoothState)
    case adapterNotConnected
    case gattVerificationFailed(String)
    case timeout(command: String, timeoutSec: Double)
    case disconnectedDuringTransfer(String)
    case writeRejected(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let st): return st.labelIt
        case .adapterNotConnected: return "Nessun adattatore OBD connesso."
        case .gattVerificationFailed(let msg): return "Verifica GATT fallita: \(msg)"
        case .timeout(let cmd, let sec): return "Timeout (\(String(format: "%.1fs", sec))) su comando \(cmd)"
        case .disconnectedDuringTransfer(let msg): return "Connessione BLE interrotta durante lo scambio dati: \(msg)"
        case .writeRejected(let msg): return "Scrittura BLE rifiutata: \(msg)"
        }
    }
}

/// Protocollo asincrono unificato per trasporto BLE reale su iPhone e trasporto di Replay/Test.
public protocol DiagnosticTransportProtocol: Sendable {
    var phoneBluetoothStream: AsyncStream<PhoneBluetoothState> { get }
    var bleStateStream: AsyncStream<BLEConnectionState> { get }
    var discoveredAdaptersStream: AsyncStream<[DiscoveredAdapter]> { get }

    func startScanning() async throws
    func stopScanning() async
    func connect(adapterId: String) async throws -> GATTVerificationReport
    func disconnect() async
    func sendCommand(_ command: String, timeoutSec: Double) async throws -> String
}

/// Trasporto deterministico di Replay con supporto a iniezione guasti (risposte frammentate, troncate, accorpate, disconnessione, NRC).
public actor ReplayTransport: DiagnosticTransportProtocol {
    public enum FaultInjectionRule: Sendable, Equatable {
        case truncateCommand(prefix: String, truncatedResponse: String)
        case negativeResponse(prefix: String, nrcHex: String)
        case timeoutCommand(prefix: String)
        case disconnectOnCommand(prefix: String)
        case rawOverride(prefix: String, rawText: String)
    }

    private let phoneCont: AsyncStream<PhoneBluetoothState>.Continuation
    private let bleCont: AsyncStream<BLEConnectionState>.Continuation
    private let discCont: AsyncStream<[DiscoveredAdapter]>.Continuation

    public nonisolated let phoneBluetoothStream: AsyncStream<PhoneBluetoothState>
    public nonisolated let bleStateStream: AsyncStream<BLEConnectionState>
    public nonisolated let discoveredAdaptersStream: AsyncStream<[DiscoveredAdapter]>

    private let template: ReplaySessionTemplate
    private var frameIndex: Int = 0
    private var currentHeader: String = "18DA10F1"
    private var connected: Bool = false
    private var faultRules: [FaultInjectionRule]
    public private(set) var sentCommandsHistory: [String] = []

    public init(template: ReplaySessionTemplate, faultRules: [FaultInjectionRule] = []) {
        self.template = template
        self.faultRules = faultRules

        var pCont: AsyncStream<PhoneBluetoothState>.Continuation!
        self.phoneBluetoothStream = AsyncStream { pCont = $0 }
        self.phoneCont = pCont

        var bCont: AsyncStream<BLEConnectionState>.Continuation!
        self.bleStateStream = AsyncStream { bCont = $0 }
        self.bleCont = bCont

        var dCont: AsyncStream<[DiscoveredAdapter]>.Continuation!
        self.discoveredAdaptersStream = AsyncStream { dCont = $0 }
        self.discCont = dCont

        pCont.yield(.poweredOn)
        bCont.yield(.disconnected)
    }

    public func setFrameIndex(_ index: Int) {
        self.frameIndex = max(0, min(template.frames.count - 1, index))
    }

    public func setFaultRules(_ rules: [FaultInjectionRule]) {
        self.faultRules = rules
    }

    public func startScanning() async throws {
        phoneCont.yield(.poweredOn)
        bleCont.yield(.scanning)
        let adapter = DiscoveredAdapter(
            id: "REPLAY-\(template.id)",
            name: template.adapterIdentity.name,
            rssi: -48,
            advertisedServiceUUIDs: ["FFF0"]
        )
        discCont.yield([adapter])
    }

    public func stopScanning() async {}

    public func connect(adapterId: String) async throws -> GATTVerificationReport {
        bleCont.yield(.connecting(deviceName: template.adapterIdentity.name))
        bleCont.yield(.discoveringServices)
        bleCont.yield(.verifyingGATT)
        let report = GATTVerificationReport(
            peripheralName: template.adapterIdentity.name,
            peripheralIdentifier: adapterId,
            profileName: "KONNWEI BLE 5.0 Transparent UART (Simulazione Replay)",
            serviceUUID: "FFF0",
            notifyCharacteristicUUID: "FFF1",
            notifySupportsNotify: true,
            writeCharacteristicUUID: "FFF2",
            writeTypeDescription: ".withoutResponse (simulata)",
            maxWriteLength: 185
        )
        connected = true
        bleCont.yield(.connected(report))
        return report
    }

    public func disconnect() async {
        connected = false
        bleCont.yield(.disconnected)
    }

    public func sendCommand(_ command: String, timeoutSec: Double) async throws -> String {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        sentCommandsHistory.append(cmd)

        guard connected else {
            throw TransportError.adapterNotConnected
        }

        for rule in faultRules {
            switch rule {
            case .disconnectOnCommand(let prefix) where cmd.hasPrefix(prefix.uppercased()):
                connected = false
                bleCont.yield(.reconnecting(attempt: 1, reason: "Caduta collegamento BLE simulata su \(cmd)"))
                throw TransportError.disconnectedDuringTransfer(cmd)
            case .timeoutCommand(let prefix) where cmd.hasPrefix(prefix.uppercased()):
                throw TransportError.timeout(command: cmd, timeoutSec: timeoutSec)
            case .truncateCommand(let prefix, let truncated) where cmd.hasPrefix(prefix.uppercased()):
                return truncated
            case .negativeResponse(let prefix, let nrcHex) where cmd.hasPrefix(prefix.uppercased()):
                let sid = String(cmd.prefix(2))
                return "18DAF110 7F \(sid) \(nrcHex)>"
            case .rawOverride(let prefix, let raw) where cmd.hasPrefix(prefix.uppercased()):
                return raw
            default:
                break
            }
        }

        // Comandi AT ELM327
        if cmd.hasPrefix("AT") {
            return handleATCommand(cmd)
        }

        // Richieste OBD / UDS
        if cmd == "0100" { return "18DAF110 41 00 BE 3E B8 13\r\n18DAF118 41 00 98 18 00 01>" }
        if cmd == "0120" { return "18DAF110 41 20 80 05 B0 11>" }
        if cmd == "0140" { return "18DAF110 41 40 7A DC 00 10>" }
        if cmd == "0900" { return "18DAF110 49 00 54 40 00 00>" }
        if cmd == "0902" {
            let asciiHex = Array(template.vehicleProfile.vin.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "18DAF110 49 02 01 \(asciiHex)>"
        }
        if cmd == "22F190" {
            let asciiHex = Array(template.vehicleProfile.vin.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "18DAF110 62 F1 90 \(asciiHex)>"
        }
        if cmd == "22F187" {
            let hwHex = Array((template.ecuIdentities.first?.fcaHw ?? "50552130").utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "18DAF110 62 F1 87 \(hwHex)>"
        }
        if cmd == "22F194" {
            let swHex = Array((template.ecuIdentities.first?.swNumber ?? "10SW043727").utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "18DAF110 62 F1 94 \(swHex)>"
        }
        if cmd.hasPrefix("1902") {
            if template.dtcs.isEmpty {
                return "18DAF110 59 02 FF>"
            }
            var bytes = "59 02 FF"
            for dtc in template.dtcs {
                bytes += " " + encodeDTCFor1902(code: dtc.code, statusHex: dtc.statusByteHex)
            }
            return "18DAF110 \(bytes)>"
        }
        if cmd == "03" || cmd == "07" || cmd == "0A" {
            let respSid = String(format: "%02X", (UInt8(cmd, radix: 16) ?? 0x03) + 0x40)
            if template.dtcs.isEmpty {
                return "18DAF110 \(respSid) 00>"
            }
            let first = template.dtcs[0]
            return "18DAF110 \(respSid) 01 \(encodeDTCTwoBytes(first.code))>"
        }
        if cmd == "1003" || cmd == "1001" {
            let sub = cmd.suffix(2)
            return "18DAF110 50 \(sub) 00 32 01 F4>"
        }

        // Ricerca frame corrente della registrazione replay
        let currentFrame = template.frames[min(frameIndex, max(0, template.frames.count - 1))]
        // Mappatura DID/PID -> payload nel frame corrente
        for (key, val) in currentFrame.responsesHex {
            if matchesCommand(cmd: cmd, parameterId: key, responseHex: val) {
                let hdr = currentHeader == "18DA40F1" ? "18DAF140" : (currentHeader == "18DA18F1" ? "18DAF118" : "18DAF110")
                return "\(hdr) \(val)>"
            }
        }

        if cmd.hasPrefix("22") {
            return "18DAF110 7F 22 31>"
        }
        return "NO DATA>"
    }

    private func handleATCommand(_ cmd: String) -> String {
        if cmd == "ATZ" { return "\(template.adapterIdentity.elmVersion)>" }
        if cmd == "ATI" { return "\(template.adapterIdentity.elmVersion)>" }
        if cmd == "AT@1" { return "\(template.adapterIdentity.deviceChipDescription)>" }
        if cmd == "ATRV" { return String(format: "%.1fV>", template.adapterIdentity.obdPin16Voltage ?? 12.6) }
        if cmd.hasPrefix("ATSH") {
            let arg = cmd.replacingOccurrences(of: "ATSH", with: "").trimmingCharacters(in: .whitespaces)
            if arg.count == 6 { currentHeader = "18" + arg }
            else { currentHeader = arg }
            return "OK>"
        }
        return "OK>"
    }

    private func matchesCommand(cmd: String, parameterId: String, responseHex: String) -> Bool {
        let cleanResp = responseHex.replacingOccurrences(of: " ", with: "").uppercased()
        if cmd.hasPrefix("22"), cmd.count == 6 {
            let did = String(cmd.dropFirst(2))
            return cleanResp.hasPrefix("62" + did)
        }
        if cmd.hasPrefix("01"), cmd.count == 4 {
            let pid = String(cmd.dropFirst(2))
            return cleanResp.hasPrefix("41" + pid)
        }
        return false
    }

    private func encodeDTCTwoBytes(_ code: String) -> String {
        guard code.count == 5 else { return "00 00" }
        let chars = Array(code.uppercased())
        let prefix: UInt8
        switch chars[0] {
        case "P": prefix = 0
        case "C": prefix = 1
        case "B": prefix = 2
        default: prefix = 3
        }
        let d1 = UInt8(String(chars[1]), radix: 16) ?? 0
        let d2 = UInt8(String(chars[2]), radix: 16) ?? 0
        let d3 = UInt8(String(chars[3]), radix: 16) ?? 0
        let d4 = UInt8(String(chars[4]), radix: 16) ?? 0
        let hi = (prefix << 6) | ((d1 & 0x03) << 4) | d2
        let lo = (d3 << 4) | d4
        return String(format: "%02X %02X", hi, lo)
    }

    private func encodeDTCFor1902(code: String, statusHex: String) -> String {
        return "\(encodeDTCTwoBytes(code)) 00 \(statusHex)"
    }
}
