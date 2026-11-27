@preconcurrency import CoreBluetooth
import Foundation

/// Trasporto Bluetooth Low Energy reale basato su Apple Core Bluetooth per adattatori KONNWEI ELM327 BLE 5.0.
public final class CoreBluetoothELMTransport: NSObject, DiagnosticTransportProtocol, @unchecked Sendable {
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
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?

    private var connectContinuation: CheckedContinuation<GATTVerificationReport, Error>?
    private var commandContinuation: CheckedContinuation<String, Error>?
    private var commandTimeoutWorkItem: DispatchWorkItem?
    private var responseBuffer: String = ""
    private var activeWriteType: CBCharacteristicWriteType = .withoutResponse
    private var maxWriteLength: Int = 20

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
                self.bleCont.yield(.scanning)
                // Scansione ampia per catturare anche lotti KONNWEI che non pubblicano FFF0 nell'advertising packet.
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
                self.centralManager.stopScan()
                self.connectContinuation = cont
                self.activePeripheral = peripheral
                peripheral.delegate = self
                let displayName = peripheral.name ?? "KONNWEI BLE"
                self.bleCont.yield(.connecting(deviceName: displayName))
                self.centralManager.connect(peripheral, options: nil)
            }
        }
    }

    public func disconnect() async {
        queue.async {
            if let peripheral = self.activePeripheral {
                self.centralManager.cancelPeripheralConnection(peripheral)
            }
            self.cleanupConnection(notifyDisconnected: true)
        }
    }

    public func sendCommand(_ command: String, timeoutSec: Double) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let peripheral = self.activePeripheral,
                      let txChar = self.writeCharacteristic,
                      peripheral.state == .connected else {
                    cont.resume(throwing: TransportError.adapterNotConnected)
                    return
                }

                let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
                let wire = trimmed + "\r"
                guard let payload = wire.data(using: .ascii) else {
                    cont.resume(throwing: TransportError.writeRejected("Comando non codificabile ASCII: \(trimmed)"))
                    return
                }

                self.responseBuffer = ""
                self.commandContinuation = cont

                let timeoutItem = DispatchWorkItem { [weak self] in
                    guard let self, let pending = self.commandContinuation else { return }
                    self.commandContinuation = nil
                    pending.resume(throwing: TransportError.timeout(command: trimmed, timeoutSec: timeoutSec))
                }
                self.commandTimeoutWorkItem = timeoutItem
                self.queue.asyncAfter(deadline: .now() + timeoutSec, execute: timeoutItem)

                // Rispetta il limite MTU effettivo (20B fallback su BLE standard o 185+ byte su BLE 5.0 negoziato).
                let chunkSize = max(20, self.maxWriteLength)
                var offset = 0
                while offset < payload.count {
                    let end = min(payload.count, offset + chunkSize)
                    let chunk = payload.subdata(in: offset..<end)
                    peripheral.writeValue(chunk, for: txChar, type: self.activeWriteType)
                    offset = end
                }
            }
        }
    }

    private func cleanupConnection(notifyDisconnected: Bool) {
        writeCharacteristic = nil
        notifyCharacteristic = nil
        activePeripheral = nil
        commandTimeoutWorkItem?.cancel()
        commandTimeoutWorkItem = nil
        if let pendingCmd = commandContinuation {
            commandContinuation = nil
            pendingCmd.resume(throwing: TransportError.disconnectedDuringTransfer("Collegamento BLE chiuso"))
        }
        if let pendingConn = connectContinuation {
            connectContinuation = nil
            pendingConn.resume(throwing: TransportError.disconnectedDuringTransfer("Connessione interrotta prima della verifica GATT"))
        }
        if notifyDisconnected {
            bleCont.yield(.disconnected)
        }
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
        bleCont.yield(.discoveringServices)
        let uuids = GATTProfileRegistry.scanServiceUUIDStrings.map { CBUUID(string: $0) }
        peripheral.discoverServices(uuids)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "Connessione rifiutata dalla periferica"
        bleCont.yield(.failed(reason))
        if let pending = connectContinuation {
            connectContinuation = nil
            pending.resume(throwing: TransportError.gattVerificationFailed(reason))
        }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "Disconnesso"
        bleCont.yield(.reconnecting(attempt: 1, reason: reason))
        cleanupConnection(notifyDisconnected: false)
    }
}

extension CoreBluetoothELMTransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            bleCont.yield(.failed(error.localizedDescription))
            connectContinuation?.resume(throwing: TransportError.gattVerificationFailed(error.localizedDescription))
            connectContinuation = nil
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            // Fallback: scopri tutti i servizi se i filtri noti non hanno restituito nulla
            peripheral.discoverServices(nil)
            return
        }
        bleCont.yield(.verifyingGATT)
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        let serviceStr = service.uuid.uuidString.uppercased()
        let profile = GATTProfileRegistry.knownProfiles.first {
            serviceStr.contains($0.serviceUUID.uppercased())
        }

        for char in chars {
            let uuidStr = char.uuid.uuidString.uppercased()
            let supportsNotify = char.properties.contains(.notify) || char.properties.contains(.indicate)
            let supportsWrite = char.properties.contains(.writeWithoutResponse) || char.properties.contains(.write)

            if let profile {
                if uuidStr.contains(profile.notifyCharacteristicUUID.uppercased()) && supportsNotify {
                    notifyCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                }
                if uuidStr.contains(profile.writeCharacteristicUUID.uppercased()) && supportsWrite {
                    writeCharacteristic = char
                }
            } else {
                if notifyCharacteristic == nil && supportsNotify {
                    notifyCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                }
                if writeCharacteristic == nil && supportsWrite {
                    writeCharacteristic = char
                }
            }
        }

        if let rx = notifyCharacteristic, let tx = writeCharacteristic, let pending = connectContinuation {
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
            connectContinuation = nil
            bleCont.yield(.connected(report))
            pending.resume(returning: report)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        let chunk = String(decoding: data, as: UTF8.self)
        responseBuffer.append(chunk)
        if responseBuffer.contains(">") {
            let full = responseBuffer
            responseBuffer = ""
            commandTimeoutWorkItem?.cancel()
            commandTimeoutWorkItem = nil
            if let pending = commandContinuation {
                commandContinuation = nil
                pending.resume(returning: full)
            }
        }
    }
}
