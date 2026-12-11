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
    func captureMonitorStream(_ command: String, durationSec: Double, stopAfterValidLines: Int) async throws -> String
}

public extension DiagnosticTransportProtocol {
    func captureMonitorStream(_ command: String, durationSec: Double, stopAfterValidLines: Int = 1) async throws -> String {
        try await sendCommand(command, timeoutSec: max(1.0, durationSec))
    }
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
    private var currentCRAFilter: String = ""
    private var connected: Bool = false
    private var faultRules: [FaultInjectionRule]
    private var simulatedCommandDelayMs: Double
    public private(set) var sentCommandsHistory: [String] = []

    public init(
        template: ReplaySessionTemplate,
        faultRules: [FaultInjectionRule] = [],
        simulatedCommandDelayMs: Double = 0
    ) {
        self.template = template
        self.faultRules = faultRules
        self.simulatedCommandDelayMs = simulatedCommandDelayMs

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

    public func captureMonitorStream(_ command: String, durationSec: Double, stopAfterValidLines: Int = 1) async throws -> String {
        try await sendCommand(command, timeoutSec: max(1.0, durationSec))
    }

    public func sendCommand(_ command: String, timeoutSec: Double) async throws -> String {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        sentCommandsHistory.append(cmd)
        // Normalizza eventuale suffisso frame-count hint ELM327 (`221000 1` -> `221000`)
        let baseCmd = cmd.split(separator: " ").first.map(String.init) ?? cmd

        guard connected else {
            throw TransportError.adapterNotConnected
        }

        if simulatedCommandDelayMs > 0 && !baseCmd.hasPrefix("AT") {
            try await Task.sleep(nanoseconds: UInt64(simulatedCommandDelayMs * 1_000_000))
        }

        for rule in faultRules {
            switch rule {
            case .disconnectOnCommand(let prefix) where baseCmd.hasPrefix(prefix.uppercased()) || cmd.hasPrefix(prefix.uppercased()):
                connected = false
                bleCont.yield(.reconnecting(attempt: 1, reason: "Caduta collegamento BLE simulata su \(cmd)"))
                throw TransportError.disconnectedDuringTransfer(cmd)
            case .timeoutCommand(let prefix) where baseCmd.hasPrefix(prefix.uppercased()) || cmd.hasPrefix(prefix.uppercased()):
                throw TransportError.timeout(command: cmd, timeoutSec: timeoutSec)
            case .truncateCommand(let prefix, let truncated) where baseCmd.hasPrefix(prefix.uppercased()) || cmd.hasPrefix(prefix.uppercased()):
                return truncated
            case .negativeResponse(let prefix, let nrcHex) where baseCmd.hasPrefix(prefix.uppercased()) || cmd.hasPrefix(prefix.uppercased()):
                let sid = String(baseCmd.prefix(2))
                return "18DAF110 7F \(sid) \(nrcHex)>"
            case .rawOverride(let prefix, let raw) where baseCmd.hasPrefix(prefix.uppercased()) || cmd.hasPrefix(prefix.uppercased()):
                return raw
            default:
                break
            }
        }

        // Comandi AT ELM327 o interruzione monitor (`X`)
        if baseCmd == "X" {
            return "STOPPED>"
        }
        if baseCmd.hasPrefix("AT") {
            return handleATCommand(cmd)
        }

        let respHdr = currentResponseHeader()

        // Richieste OBD / UDS
        if baseCmd == "0100" { return "18DAF110 41 00 BE 3E B8 13\r\n18DAF118 41 00 98 18 00 01>" }
        if baseCmd == "0120" { return "18DAF110 41 20 80 05 B0 11>" }
        if baseCmd == "0140" { return "18DAF110 41 40 7A DC 00 10>" }
        if baseCmd == "0900" { return "18DAF110 49 00 54 40 00 00>" }
        if baseCmd == "0902" {
            let asciiHex = Array(template.vehicleProfile.vin.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "18DAF110 49 02 01 \(asciiHex)>"
        }
        if baseCmd == "22F190" {
            let asciiHex = Array(template.vehicleProfile.vin.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "\(respHdr) 62 F1 90 \(asciiHex)>"
        }
        if baseCmd == "22F187" {
            let hwHex = Array((template.ecuIdentities.first?.fcaHw ?? "50552130").utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "\(respHdr) 62 F1 87 \(hwHex)>"
        }
        if baseCmd == "22F194" {
            let swHex = Array((template.ecuIdentities.first?.swNumber ?? "10SW043727").utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
            return "\(respHdr) 62 F1 94 \(swHex)>"
        }
        if baseCmd == "22F188" { return "\(respHdr) 62 F1 88 31 30 53 57 30 32 31 32 37 36>" }
        if baseCmd == "22F18C" { return "\(respHdr) 62 F1 8C 30 32 38 31 30 33 33 39 30 33 39 34 39 30 31>" }
        if baseCmd == "22F191" { return "\(respHdr) 62 F1 91 30 32 38 31 30 33 33 39 30 33>" }
        if baseCmd == "22F192" { return "\(respHdr) 62 F1 92 4D 4D 42 56 32 33 30 30 30 31>" }
        if baseCmd == "22F195" { return "\(respHdr) 62 F1 95 47 31>" }
        if baseCmd == "223829" { return "\(respHdr) 62 38 29 38 49 48 52 35 41 47>" } // 8IHR5AG
        if baseCmd == "22382A" { return "\(respHdr) 62 38 2A 37 53 48 4B 34 42 46>" } // 7SHK4BF
        if baseCmd == "22382B" { return "\(respHdr) 62 38 2B 39 4B 4C 4D 32 43 44>" } // 9KLM2CD
        if baseCmd == "22382C" { return "\(respHdr) 62 38 2C 36 50 4B 52 38 45 46>" } // 6PKR8EF
        if baseCmd.hasPrefix("1902") {
            if currentHeader != "18DA10F1" || template.dtcs.isEmpty {
                return "\(respHdr) 59 02 FF>"
            }
            var bytes = "59 02 FF"
            for dtc in template.dtcs {
                bytes += " " + encodeDTCFor1902(code: dtc.code, statusHex: dtc.statusByteHex)
            }
            return "\(respHdr) \(bytes)>"
        }
        if baseCmd.hasPrefix("1904") || baseCmd == "020C00" {
            if template.dtcs.isEmpty {
                return "\(respHdr) 59 04>"
            }
            return "\(respHdr) 59 04 24 4B 00 2F 01 02 10 00 0D 48 10 03 19 64>"
        }
        if baseCmd == "14FFFFFF" {
            return "\(respHdr) 54>"
        }
        if baseCmd == "03" || baseCmd == "07" || baseCmd == "0A" {
            let respSid = String(format: "%02X", (UInt8(baseCmd, radix: 16) ?? 0x03) + 0x40)
            if template.dtcs.isEmpty {
                return "18DAF110 \(respSid) 00>"
            }
            let first = template.dtcs[0]
            return "18DAF110 \(respSid) 01 \(encodeDTCTwoBytes(first.code))>"
        }
        if baseCmd == "1003" || baseCmd == "1001" {
            let sub = baseCmd.suffix(2)
            return "\(respHdr) 50 \(sub) 00 32 01 F4>"
        }

        // Ricerca frame corrente della registrazione replay
        let currentFrame = template.frames[min(frameIndex, max(0, template.frames.count - 1))]
        // Mappatura DID/PID -> payload nel frame corrente
        for (_, val) in currentFrame.responsesHex {
            if matchesCommand(cmd: baseCmd, responseHex: val) {
                return "\(respHdr) \(val)>"
            }
        }

        // Fallback realistici per DID scatola nera/identità in modalità Replay quando non nel frame
        switch baseCmd {
        case "222001": return "\(respHdr) 62 20 01 11 94 00>" // 115,200.0 km
        case "222002": return "\(respHdr) 62 20 02 11 8B B8>" // 114,885.6 km
        case "222003": return "\(respHdr) 62 20 03 02>" // 2 programmazioni
        case "222004": return "\(respHdr) 62 20 04 00>" // 0 fuorigiri
        case "222005": return "\(respHdr) 62 20 05 D4>"
        case "222006": return "\(respHdr) 62 20 06 00 00>"
        case "22380C": return "\(respHdr) 62 38 0C 07>" // 7 cambi olio
        case "22380E": return "\(respHdr) 62 38 0E 11 5B F0>" // 113,764.8 km
        case "223814": return "\(respHdr) 62 38 14 06 DE A8 80>"
        case "221009": return "\(respHdr) 62 10 09 00 B4>"
        case "222801": return "\(respHdr) 62 28 01 20 26 03 15>" // 15/03/2026 su IPC
        case "222800": return "\(respHdr) 62 28 00 07>" // 7 tagliandi IPC
        case "220101": return "\(respHdr) 62 01 01 03 0D 40>" // 20,000.0 km al service IPC
        case "222807": return "\(respHdr) 62 28 07 01 4A>" // 330 giorni al service IPC
        case "220102": return "\(respHdr) 62 01 02 00 00 02 01>" // 2 chiavi RFHUB, slot #1
        case "2240A4": return "\(respHdr) 62 40 A4 02 01 00>" // 2 telecomandi RFHUB, slot #1
        case "220131": return "\(respHdr) 62 01 31 04>" // Quadro MAR acceso
        case "2255A0": return "\(respHdr) 62 55 A0 01>" // Cicalino cinture ON
        case "2219BD": return "\(respHdr) 62 19 BD 55>" // 85% IBS in ECM
        case "221001": return "\(respHdr) 62 10 01 B0>" // ~69% serbatoio
        default: break
        }

        if baseCmd.hasPrefix("22") {
            return "\(respHdr) 7F 22 31>"
        }
        return "NO DATA>"
    }

    private func currentResponseHeader() -> String {
        if currentHeader.count == 8 && currentHeader.hasPrefix("18DA") && currentHeader.hasSuffix("F1") {
            let idx = currentHeader.index(currentHeader.startIndex, offsetBy: 4)
            let end = currentHeader.index(idx, offsetBy: 2)
            let ecuByte = String(currentHeader[idx..<end])
            return "18DAF1\(ecuByte)"
        }
        return "18DAF110"
    }

    private func handleATCommand(_ cmd: String) -> String {
        if cmd == "ATZ" { return "\(template.adapterIdentity.elmVersion)>" }
        if cmd == "ATI" { return "\(template.adapterIdentity.elmVersion)>" }
        if cmd == "AT@1" { return "\(template.adapterIdentity.deviceChipDescription)>" }
        if cmd == "ATRV" { return String(format: "%.1fV>", template.adapterIdentity.obdPin16Voltage ?? 12.6) }
        if cmd.hasPrefix("ATCRA") {
            currentCRAFilter = cmd.replacingOccurrences(of: "ATCRA", with: "").trimmingCharacters(in: .whitespaces)
            return "OK>"
        }
        if cmd == "ATAR" {
            currentCRAFilter = ""
            return "OK>"
        }
        if cmd == "ATMA" || cmd == "ATMR 4B2" || cmd == "ATMA 4B2" {
            if currentCRAFilter == "5AE" {
                return "5AE 00 00 00 00 00 00 00 00>"
            }
            // Byte0=0x28, Byte1=0x38 (rawPress=28 -> 2.8 bar), Byte2=0x1E, Byte3=0x80 (rawTemp=122 -> 82 °C)
            return "4B2 28 38 1E 80 00 00 00 00>"
        }
        if cmd == "ATMR 5AE" || cmd == "ATMA 5AE" {
            return "5AE 00 00 00 00 00 00 00 00>"
        }
        if cmd.hasPrefix("ATSH") {
            let arg = cmd.replacingOccurrences(of: "ATSH", with: "").trimmingCharacters(in: .whitespaces)
            if arg.count == 6 { currentHeader = "18" + arg }
            else { currentHeader = arg }
            return "OK>"
        }
        return "OK>"
    }

    private func matchesCommand(cmd: String, responseHex: String) -> Bool {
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
