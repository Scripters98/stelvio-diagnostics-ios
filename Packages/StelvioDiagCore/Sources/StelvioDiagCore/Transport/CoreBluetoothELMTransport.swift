@preconcurrency import CoreBluetooth
import Foundation

/// Trasporto Bluetooth Low Energy reale basato su Apple Core Bluetooth per adattatori KONNWEI ELM327 BLE 5.0.
/// Include coda seriale anti-sovrapposizione, pacing UART per bus lenti (> 200 ms) e riconnessione automatica reale.
public final class CoreBluetoothELMTransport: NSObject, DiagnosticTransportProtocol, @unchecked Sendable {
    private struct QueuedCommand: Sendable {
        let command: String
        let timeoutSec: Double
        let isMonitorCapture: Bool
        let stopAfterValidLines: Int
        let continuation: CheckedContinuation<String, Error>
    }

    private let queue = DispatchQueue(label: "it.alfaromeo.stelviodiag.ble")

    private let phoneCont: AsyncStream<PhoneBluetoothState>.Continuation
    private let bleCont: AsyncStream<BLEConnectionState>.Continuation
    private let discCont: AsyncStream<[DiscoveredAdapter]>.Continuation

    public let phoneBluetoothStream: AsyncStream<PhoneBluetoothState>
    public let bleStateStream: AsyncStream<BLEConnectionState>
    public let discoveredAdaptersStream: AsyncStream<[DiscoveredAdapter]>

    private var centralManager: CBCentralManager!
    private var peripheralsById: [String: CBPeripheral] = [:]
    private var discoveredById: [String: DiscoveredAdapter] = [:]
    private var activePeripheral: CBPeripheral?
    private var lastTargetAdapterId: String?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?

    private var connectContinuation: CheckedContinuation<GATTVerificationReport, Error>?
    private var activeCommandContinuation: CheckedContinuation<String, Error>?
    private var commandTimeoutWorkItem: DispatchWorkItem?
    private var monitorDrainWorkItem: DispatchWorkItem?
    private var activeCommandIsMonitor: Bool = false
    private var activeMonitorStopAfterLines: Int = 1
    private var activeMonitorAbortSent: Bool = false
    private var pendingCommandQueue: [QueuedCommand] = []
    private var isCommandInFlight: Bool = false

    private var responseBuffer: String = ""
    private var activeWriteType: CBCharacteristicWriteType = .withoutResponse
    private var maxWriteLength: Int = 20

    // Pacing e riconnessione per adattatori BLE o linee CAN lente (> 200 ms)
    private var interCommandGuardMs: Double = 10.0
    private var lastCommandCompletionTime: Date = .distantPast
    private var userInitiatedDisconnect: Bool = false
    private var scanDeadline: DispatchWorkItem?
    private var connectionDeadline: DispatchWorkItem?
    private var searchedAllServices = false
    private var gattReady = false
    private var reconnectAttempt: Int = 0
    private var reconnectWorkItem: DispatchWorkItem?

    public override init() {
        var pCont: AsyncStream<PhoneBluetoothState>.Continuation!
        self.phoneBluetoothStream = AsyncStream { pCont = $0 }
        self.phoneCont = pCont

        var bCont: AsyncStream<BLEConnectionState>.Continuation!
        self.bleStateStream = AsyncStream { bCont = $0 }
        self.bleCont = bCont

        var dCont: AsyncStream<[DiscoveredAdapter]>.Continuation!
        self.discoveredAdaptersStream = AsyncStream { dCont = $0 }
        self.discCont = dCont

        super.init()
        self.centralManager = CBCentralManager(delegate: self, queue: queue)
    }

    /// Imposta l'intervallo minimo tra la chiusura di un comando e il successivo (utile con bus/adattatori > 200 ms).
    public func setPacing(interCommandGuardMs: Double) {
        queue.async {
            self.interCommandGuardMs = max(0, min(150, interCommandGuardMs))
        }
    }

    public func startScanning() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                let phoneState = Self.mapState(self.centralManager.state)
                self.phoneCont.yield(phoneState)
                guard phoneState == .poweredOn else {
                    cont.resume(throwing: TransportError.bluetoothUnavailable(phoneState))
                    return
                }
                self.discoveredById.removeAll()
                self.discCont.yield([])
                self.scanDeadline?.cancel()
                let endScan = DispatchWorkItem { [weak self] in
                    guard let self, centralManager.isScanning else { return }
                    centralManager.stopScan()
                    bleCont.yield(.scanFinished)
                }
                self.scanDeadline = endScan
                self.queue.asyncAfter(deadline: .now() + 12, execute: endScan)
                self.bleCont.yield(.scanning)
                self.centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
                cont.resume()
            }
        }
    }

    public func stopScanning() async {
        queue.async {
            if self.centralManager.state == .poweredOn {
                self.centralManager.stopScan()
            }
        }
    }

    public func connect(adapterId: String) async throws -> GATTVerificationReport {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let peripheral = self.peripheralsById[adapterId] else {
                    cont.resume(throwing: TransportError.gattVerificationFailed("Periferica \(adapterId) non trovata nella scansione corrente."))
                    return
                }
                self.reconnectWorkItem?.cancel()
                self.reconnectWorkItem = nil
                self.userInitiatedDisconnect = false
                self.reconnectAttempt = 0
                self.lastTargetAdapterId = adapterId

                self.scanDeadline?.cancel()
                self.centralManager.stopScan()
                self.connectContinuation = cont
                self.activePeripheral = peripheral
                peripheral.delegate = self
                let displayName = peripheral.name ?? "KONNWEI BLE"
                self.bleCont.yield(.connecting(deviceName: displayName))
                self.beginConnection(peripheral)
            }
        }
    }

    public func disconnect() async {
        await withCheckedContinuation { done in
            queue.async {
                self.scanDeadline?.cancel()
                self.userInitiatedDisconnect = true
                self.reconnectWorkItem?.cancel()
                self.reconnectWorkItem = nil
                self.reconnectAttempt = 0
                if self.centralManager.isScanning { self.centralManager.stopScan() }
                if let peripheral = self.activePeripheral {
                    self.centralManager.cancelPeripheralConnection(peripheral)
                }
                self.cleanupConnection(notifyDisconnected: true)
                done.resume()
            }
        }
    }

    private func beginConnection(_ peripheral: CBPeripheral) {
        searchedAllServices = false
        connectionDeadline?.cancel()
        let deadline = DispatchWorkItem { [weak self] in
            self?.failConnection("L’adattatore non ha completato il collegamento Bluetooth entro 15 secondi.")
        }
        connectionDeadline = deadline
        queue.asyncAfter(deadline: .now() + 15, execute: deadline)
        centralManager.connect(peripheral, options: nil)
    }

    private func failConnection(_ reason: String) {
        if let pending = connectContinuation {
            connectContinuation = nil
            pending.resume(throwing: TransportError.gattVerificationFailed(reason))
        }
        if let peripheral = activePeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        cleanupConnection(notifyDisconnected: false)
        bleCont.yield(.failed(reason))
    }

    public func sendCommand(_ command: String, timeoutSec: Double) async throws -> String {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
                let item = QueuedCommand(
                    command: trimmed,
                    timeoutSec: timeoutSec,
                    isMonitorCapture: false,
                    stopAfterValidLines: 0,
                    continuation: cont
                )
                self.pendingCommandQueue.append(item)
                self.pumpNextCommandIfIdle()
            }
        }
    }

    /// Avvia un comando di monitoraggio continuo ELM327 (es. `ATMA`) che non emette prompt `>` spontaneamente:
    /// interrompe lo stream inviando `\r` appena cattura `stopAfterValidLines` frame validi o alla scadenza `durationSec`,
    /// attendendo il prompt `STOPPED>` e restituendo sempre tutti i frame già ricevuti nel buffer.
    public func captureMonitorStream(_ command: String, durationSec: Double, stopAfterValidLines: Int = 1) async throws -> String {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
                let item = QueuedCommand(
                    command: trimmed,
                    timeoutSec: max(0.3, durationSec),
                    isMonitorCapture: true,
                    stopAfterValidLines: max(1, stopAfterValidLines),
                    continuation: cont
                )
                self.pendingCommandQueue.append(item)
                self.pumpNextCommandIfIdle()
            }
        }
    }

    private func pumpNextCommandIfIdle() {
        guard !isCommandInFlight, !pendingCommandQueue.isEmpty else { return }

        guard let peripheral = activePeripheral,
              writeCharacteristic != nil,
              peripheral.state == .connected else {
            let queued = pendingCommandQueue
            pendingCommandQueue.removeAll()
            for item in queued {
                item.continuation.resume(throwing: TransportError.adapterNotConnected)
            }
            return
        }

        let next = pendingCommandQueue.removeFirst()
        let wire = next.command + "\r"
        guard let payload = wire.data(using: .ascii) else {
            next.continuation.resume(throwing: TransportError.writeRejected("Comando non codificabile ASCII: \(next.command)"))
            pumpNextCommandIfIdle()
            return
        }

        isCommandInFlight = true
        let elapsedSinceLastMs = Date().timeIntervalSince(lastCommandCompletionTime) * 1000.0
        let guardDelaySec = max(0.0, (interCommandGuardMs - elapsedSinceLastMs) / 1000.0)

        let dispatchWrite: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            guard let curPeripheral = self.activePeripheral,
                  let curTx = self.writeCharacteristic,
                  curPeripheral.state == .connected else {
                self.isCommandInFlight = false
                next.continuation.resume(throwing: TransportError.adapterNotConnected)
                self.pumpNextCommandIfIdle()
                return
            }

            self.responseBuffer = ""
            self.activeCommandContinuation = next.continuation
            self.activeCommandIsMonitor = next.isMonitorCapture
            self.activeMonitorStopAfterLines = next.stopAfterValidLines
            self.activeMonitorAbortSent = false
            self.monitorDrainWorkItem?.cancel()
            self.monitorDrainWorkItem = nil

            let timeoutItem = DispatchWorkItem { [weak self] in
                guard let self, self.activeCommandContinuation != nil else { return }
                if self.activeCommandIsMonitor {
                    // Su ATMA la scadenza finestra NON è un errore fatale: interrompe lo stream con `\r` e consegna i frame raccolti
                    self.requestMonitorAbortAndDrain()
                    return
                }
                guard let pending = self.activeCommandContinuation else { return }
                self.activeCommandContinuation = nil
                self.activeCommandIsMonitor = false
                self.responseBuffer = ""
                self.isCommandInFlight = false
                // Margine extra post-timeout per scartare eventuali frame ritardati prima del comando successivo
                self.lastCommandCompletionTime = Date().addingTimeInterval(0.045)
                pending.resume(throwing: TransportError.timeout(command: next.command, timeoutSec: next.timeoutSec))
                self.pumpNextCommandIfIdle()
            }
            self.commandTimeoutWorkItem = timeoutItem
            self.queue.asyncAfter(deadline: .now() + next.timeoutSec, execute: timeoutItem)

            let chunkSize = max(20, self.maxWriteLength)
            var offset = 0
            var chunkIndex = 0
            while offset < payload.count {
                let end = min(payload.count, offset + chunkSize)
                let chunk = payload.subdata(in: offset..<end)
                if chunkIndex > 0 {
                    // Pausa 8 ms tra chunk consecutivi per non saturare buffer UART dei cloni ELM/KONNWEI
                    Thread.sleep(forTimeInterval: 0.008)
                }
                curPeripheral.writeValue(chunk, for: curTx, type: self.activeWriteType)
                offset = end
                chunkIndex += 1
            }
        }

        if guardDelaySec > 0.001 {
            queue.asyncAfter(deadline: .now() + guardDelaySec, execute: dispatchWrite)
        } else {
            dispatchWrite()
        }
    }

    private func requestMonitorAbortAndDrain() {
        guard activeCommandIsMonitor, activeCommandContinuation != nil, !activeMonitorAbortSent else { return }
        activeMonitorAbortSent = true
        commandTimeoutWorkItem?.cancel()
        commandTimeoutWorkItem = nil

        if let curPeripheral = activePeripheral,
           let curTx = writeCharacteristic,
           curPeripheral.state == .connected,
           let crData = "\r".data(using: .ascii) {
            curPeripheral.writeValue(crData, for: curTx, type: activeWriteType)
        }

        let drain = DispatchWorkItem { [weak self] in
            guard let self, let pending = self.activeCommandContinuation else { return }
            let captured = self.responseBuffer
            self.responseBuffer = ""
            self.activeCommandContinuation = nil
            self.activeCommandIsMonitor = false
            self.activeMonitorAbortSent = false
            self.monitorDrainWorkItem = nil
            self.isCommandInFlight = false
            self.lastCommandCompletionTime = Date().addingTimeInterval(0.05)
            pending.resume(returning: captured)
            self.pumpNextCommandIfIdle()
        }
        monitorDrainWorkItem = drain
        queue.asyncAfter(deadline: .now() + 0.45, execute: drain)
    }

    private static func countCompleteCANFrameLines(in buffer: String) -> Int {
        let normalized = buffer.replacingOccurrences(of: "\r", with: "\n")
        guard normalized.contains("\n") else { return 0 }
        let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        // Considera solo le righe già terminate da newline (esclude l'ultima parziale se non terminata)
        let completedLines: ArraySlice<Substring> = normalized.hasSuffix("\n") ? parts[...] : parts.dropLast()
        var validCount = 0
        for rawLine in completedLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !trimmed.isEmpty else { continue }
            let hexOnly = trimmed.filter { ("0"..."9").contains($0) || ("A"..."F").contains($0) }
            let nonHexNonSpace = trimmed.filter { !(("0"..."9").contains($0) || ("A"..."F").contains($0) || $0 == " ") }
            if nonHexNonSpace.isEmpty && hexOnly.count >= 7 {
                validCount += 1
            }
        }
        return validCount
    }

    private func cleanupConnection(notifyDisconnected: Bool) {
        connectionDeadline?.cancel()
        gattReady = false
        writeCharacteristic = nil
        notifyCharacteristic = nil
        if userInitiatedDisconnect {
            activePeripheral = nil
        }
        commandTimeoutWorkItem?.cancel()
        commandTimeoutWorkItem = nil
        monitorDrainWorkItem?.cancel()
        monitorDrainWorkItem = nil
        activeCommandIsMonitor = false
        activeMonitorAbortSent = false
        isCommandInFlight = false

        if let pendingCmd = activeCommandContinuation {
            activeCommandContinuation = nil
            pendingCmd.resume(throwing: TransportError.disconnectedDuringTransfer("Collegamento BLE chiuso"))
        }
        let queued = pendingCommandQueue
        pendingCommandQueue.removeAll()
        for item in queued {
            item.continuation.resume(throwing: TransportError.disconnectedDuringTransfer("Collegamento BLE chiuso"))
        }
        if let pendingConn = connectContinuation {
            connectContinuation = nil
            pendingConn.resume(throwing: TransportError.disconnectedDuringTransfer("Connessione interrotta prima della verifica GATT"))
        }
        if notifyDisconnected {
            bleCont.yield(.disconnected)
        }
    }

    private func scheduleAutomaticReconnect(reason: String) {
        guard !userInitiatedDisconnect,
              centralManager.state == .poweredOn,
              let adapterId = lastTargetAdapterId,
              let peripheral = peripheralsById[adapterId] ?? activePeripheral else {
            bleCont.yield(.disconnected)
            return
        }

        let delays: [TimeInterval] = [1.0, 2.5, 5.0]
        guard reconnectAttempt < delays.count else {
            bleCont.yield(.failed("Riconnessione automatica fallita dopo 3 tentativi (\(reason))"))
            return
        }

        reconnectAttempt += 1
        let attempt = reconnectAttempt
        let delay = delays[attempt - 1]
        bleCont.yield(.reconnecting(attempt: attempt, reason: reason))

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.userInitiatedDisconnect else { return }
            self.activePeripheral = peripheral
            peripheral.delegate = self
            self.beginConnection(peripheral)
        }
        reconnectWorkItem = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func mapState(_ state: CBManagerState) -> PhoneBluetoothState {
        switch state {
        case .unknown: return .unknown
        case .resetting: return .resetting
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        case .poweredOn: return .poweredOn
        @unknown default: return .unknown
        }
    }
}

extension CoreBluetoothELMTransport: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let mapped = Self.mapState(central.state)
        phoneCont.yield(mapped)
        if mapped != .poweredOn {
            cleanupConnection(notifyDisconnected: true)
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let advUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        let upper = name.uppercased()
        let isRelevant = upper.contains("KONNWEI") || upper.contains("KW") || upper.contains("OBD") || upper.contains("ELM") || upper.contains("VLINK") || advUUIDs.contains("FFF0") || advUUIDs.contains("18F0")
        guard isRelevant || !name.isEmpty else { return }

        let id = peripheral.identifier.uuidString
        peripheralsById[id] = peripheral
        discoveredById[id] = DiscoveredAdapter(
            id: id,
            name: name.isEmpty ? "Dispositivo BLE (\(id.prefix(6)))" : name,
            rssi: RSSI.intValue,
            advertisedServiceUUIDs: advUUIDs
        )
        let sorted = discoveredById.values.sorted { lhs, rhs in
            let lPref = lhs.name.uppercased().contains("KONNWEI")
            let rPref = rhs.name.uppercased().contains("KONNWEI")
            if lPref != rPref { return lPref }
            return lhs.rssi > rhs.rssi
        }
        discCont.yield(sorted)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === activePeripheral else { return }
        bleCont.yield(.discoveringServices)
        let uuids = GATTProfileRegistry.scanServiceUUIDStrings.map { CBUUID(string: $0) }
        peripheral.discoverServices(uuids)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === activePeripheral else { return }
        let reason = error?.localizedDescription ?? "Connessione rifiutata dalla periferica"
        if connectContinuation != nil {
            failConnection(reason)
        } else {
            connectionDeadline?.cancel()
            scheduleAutomaticReconnect(reason: reason)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === activePeripheral else { return }
        let reason = error?.localizedDescription ?? "Collegamento BLE interrotto"
        cleanupConnection(notifyDisconnected: false)
        if userInitiatedDisconnect {
            bleCont.yield(.disconnected)
        } else {
            connectionDeadline?.cancel()
            scheduleAutomaticReconnect(reason: reason)
        }
    }
}

extension CoreBluetoothELMTransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === activePeripheral else { return }
        if let error {
            failConnection(error.localizedDescription)
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            if searchedAllServices {
                failConnection("Nessun servizio Bluetooth compatibile rilevato.")
            } else {
                searchedAllServices = true
                peripheral.discoverServices(nil)
            }
            return
        }
        bleCont.yield(.verifyingGATT)
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === activePeripheral, !gattReady, notifyCharacteristic == nil,
              error == nil, let chars = service.characteristics else { return }
        let profile = GATTProfileRegistry.knownProfiles.first { service.uuid.uuidString.uppercased().contains($0.serviceUUID.uppercased()) }
        guard let rx = chars.first(where: { char in
            (char.properties.contains(.notify) || char.properties.contains(.indicate)) &&
                (profile.map { char.uuid.uuidString.uppercased().contains($0.notifyCharacteristicUUID.uppercased()) } ?? true)
        }), let tx = chars.first(where: { char in
            (char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse)) &&
                (profile.map { char.uuid.uuidString.uppercased().contains($0.writeCharacteristicUUID.uppercased()) } ?? true)
        }) else { return }
        notifyCharacteristic = rx
        writeCharacteristic = tx
        peripheral.setNotifyValue(true, for: rx)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor rx: CBCharacteristic, error: Error?) {
        guard peripheral === activePeripheral, rx === notifyCharacteristic, !gattReady,
              let tx = writeCharacteristic, let service = rx.service else { return }
        guard error == nil, rx.isNotifying else {
            failConnection(error?.localizedDescription ?? "L’adattatore non ha attivato le notifiche Bluetooth.")
            return
        }
        let profile = GATTProfileRegistry.knownProfiles.first { service.uuid.uuidString.uppercased().contains($0.serviceUUID.uppercased()) }
        gattReady = true
        reconnectAttempt = 0
        connectionDeadline?.cancel()
        activeWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        maxWriteLength = peripheral.maximumWriteValueLength(for: activeWriteType)
        let report = GATTVerificationReport(
            peripheralName: peripheral.name ?? "KONNWEI BLE",
            peripheralIdentifier: peripheral.identifier.uuidString,
            profileName: profile?.name ?? "Profilo UART BLE generico",
            serviceUUID: service.uuid.uuidString,
            notifyCharacteristicUUID: rx.uuid.uuidString,
            notifySupportsNotify: true,
            writeCharacteristicUUID: tx.uuid.uuidString,
            writeTypeDescription: activeWriteType == .withoutResponse ? ".withoutResponse" : ".withResponse",
            maxWriteLength: maxWriteLength
        )
        bleCont.yield(.connected(report))
        if let pending = connectContinuation {
            connectContinuation = nil
            pending.resume(returning: report)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === activePeripheral, characteristic === notifyCharacteristic, error == nil, let data = characteristic.value else { return }
        // Scarta eventuali byte in ritardo arrivati dopo la scadenza di un comando precedente quando non c'è richiesta attiva
        guard isCommandInFlight, activeCommandContinuation != nil else {
            responseBuffer = ""
            return
        }
        let chunk = String(decoding: data, as: UTF8.self)
        responseBuffer.append(chunk)
        if responseBuffer.contains(">") {
            let full = responseBuffer
            responseBuffer = ""
            commandTimeoutWorkItem?.cancel()
            commandTimeoutWorkItem = nil
            monitorDrainWorkItem?.cancel()
            monitorDrainWorkItem = nil
            activeCommandIsMonitor = false
            activeMonitorAbortSent = false
            isCommandInFlight = false
            lastCommandCompletionTime = Date()
            if let pending = activeCommandContinuation {
                activeCommandContinuation = nil
                pending.resume(returning: full)
            }
            pumpNextCommandIfIdle()
            return
        }

        if activeCommandIsMonitor && !activeMonitorAbortSent {
            let validLines = Self.countCompleteCANFrameLines(in: responseBuffer)
            if validLines >= activeMonitorStopAfterLines {
                requestMonitorAbortAndDrain()
            }
        }
    }
}
