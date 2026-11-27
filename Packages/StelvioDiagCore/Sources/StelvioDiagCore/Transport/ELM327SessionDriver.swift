import Foundation

/// Profilo temporizzazioni OBD/ELM327 selezionabile o auto-adattivo per gestire sia CAN ad alta velocità sia bus/cloni lenti (> 200 ms).
public enum OBDBusTimingProfile: String, Codable, Sendable, CaseIterable {
    case autoAdaptive = "Auto-Adattivo (> 200 ms tollerato)"
    case highSpeedFastCAN = "Veloce (ATST32 · 200 ms)"
    case slowBusResilient = "Bus Lento (ATST96 · 600 ms)"
    case ultraSlowConservative = "Ultra-Conservativo (ATSTFF · 1020 ms)"

    public var initialATSTHex: String {
        switch self {
        case .autoAdaptive: return "64" // 408 ms: non tronca risposte tra 200 e 400 ms!
        case .highSpeedFastCAN: return "32" // 200 ms
        case .slowBusResilient: return "96" // 600 ms
        case .ultraSlowConservative: return "FF" // 1020 ms
        }
    }

    public var initialATSTMs: Int {
        switch self {
        case .autoAdaptive: return 408
        case .highSpeedFastCAN: return 200
        case .slowBusResilient: return 600
        case .ultraSlowConservative: return 1020
        }
    }

    public var hostTimeoutSec: Double {
        switch self {
        case .autoAdaptive: return 2.8
        case .highSpeedFastCAN: return 1.8
        case .slowBusResilient: return 4.5
        case .ultraSlowConservative: return 6.0
        }
    }
}

/// Telemetria live delle prestazioni del bus CAN / interprete ELM327.
public struct OBDBusTimingSnapshot: Codable, Sendable, Equatable {
    public let profile: OBDBusTimingProfile
    public let currentATSTHex: String
    public let currentATSTMs: Int
    public let hostTimeoutSec: Double
    public let interCommandGuardMs: Double
    public let ewmaLatencyMs: Double
    public let p95LatencyMs: Double
    public let isSlowBusDetected: Bool
    public let frameCountHintEnabled: Bool
    public let slowBusEscalations: Int
    public let dynamicStaleThresholdSec: Double
    public let statusNoteIt: String
}

/// Driver diagnostico sopra `DiagnosticTransportProtocol`: gestisce init ELM327, adattamento live bus > 200 ms, headers CAN 29-bit FCA, probing ECU, DTC e polling ottimizzato.
public actor ELM327SessionDriver {
    private let transport: DiagnosticTransportProtocol
    private var currentHeader: String = ""
    private var currentCRA: String = ""

    public private(set) var interpreterState: ELMInterpreterState = .uninitialized
    public private(set) var supportedStandardPIDs: Set<String> = []
    public private(set) var channelHealth: [String: ChannelHealth] = [:]
    private var latestValuesCache: [String: Double] = [:]

    // Controllore adattivo bus lento (> 200 ms) + staggering round-robin
    private var requestedTimingProfile: OBDBusTimingProfile = .autoAdaptive
    private var currentATSTHex: String = "64"
    private var currentATSTMs: Int = 408
    private var currentHostTimeoutSec: Double = 2.8
    private var interCommandGuardMs: Double = 10.0
    private var ewmaLatencyMs: Double = 0
    private var recentBusLatenciesMs: [Double] = []
    private var isSlowBusDetected: Bool = false
    private var slowBusEscalations: Int = 0
    private var consecutiveSlowOrTimeoutCount: Int = 0
    private var frameCountHintSupported: Bool = true
    private var mediumRoundRobinCursor: Int = 0
    private var slowRoundRobinCursor: Int = 0

    public init(transport: DiagnosticTransportProtocol, timingProfile: OBDBusTimingProfile = .autoAdaptive) {
        self.transport = transport
        self.requestedTimingProfile = timingProfile
        self.currentATSTHex = timingProfile.initialATSTHex
        self.currentATSTMs = timingProfile.initialATSTMs
        self.currentHostTimeoutSec = timingProfile.hostTimeoutSec
    }

    public func setTimingProfile(_ profile: OBDBusTimingProfile) async {
        requestedTimingProfile = profile
        currentATSTHex = profile.initialATSTHex
        currentATSTMs = profile.initialATSTMs
        currentHostTimeoutSec = profile.hostTimeoutSec
        interCommandGuardMs = (profile == .slowBusResilient || profile == .ultraSlowConservative) ? 25.0 : 10.0
        _ = try? await transport.sendCommand("ATST \(currentATSTHex)", timeoutSec: 2.0)
        if let cb = transport as? CoreBluetoothELMTransport {
            cb.setPacing(interCommandGuardMs: interCommandGuardMs)
        }
    }

    public func currentBusTimingSnapshot(activeChannelCount: Int = 1) -> OBDBusTimingSnapshot {
        let sorted = recentBusLatenciesMs.sorted()
        let p95 = sorted.isEmpty ? ewmaLatencyMs : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let effLatencySec = max(0.05, max(ewmaLatencyMs, p95) / 1000.0)
        // Soglia scaduto dinamica: su bus lenti > 200 ms evita falsi allarmi "Scaduto"
        let staleSec = max(2.5, effLatencySec * Double(max(4, min(14, activeChannelCount))) * 2.2)

        let note: String
        if isSlowBusDetected {
            note = String(format: "Bus > 200 ms rilevato (EWMA %.0f ms): ATST alzato a %@ (%d ms), timeout %.1fs, guard %.0f ms.", ewmaLatencyMs, currentATSTHex, currentATSTMs, currentHostTimeoutSec, interCommandGuardMs)
        } else if recentBusLatenciesMs.isEmpty {
            note = "Profilo \(requestedTimingProfile.rawValue) · ATST \(currentATSTHex) (\(currentATSTMs) ms)"
        } else {
            note = String(format: "Bus regolare (EWMA %.0f ms, P95 %.0f ms) · ATST %@ (%d ms)", ewmaLatencyMs, p95, currentATSTHex, currentATSTMs)
        }

        return OBDBusTimingSnapshot(
            profile: requestedTimingProfile,
            currentATSTHex: currentATSTHex,
            currentATSTMs: currentATSTMs,
            hostTimeoutSec: currentHostTimeoutSec,
            interCommandGuardMs: interCommandGuardMs,
            ewmaLatencyMs: ewmaLatencyMs,
            p95LatencyMs: p95,
            isSlowBusDetected: isSlowBusDetected,
            frameCountHintEnabled: frameCountHintSupported,
            slowBusEscalations: slowBusEscalations,
            dynamicStaleThresholdSec: staleSec,
            statusNoteIt: note
        )
    }

    /// Inizializza ELM327 per Alfa Romeo Stelvio (ATAT1 adaptive timing + ATST64 408 ms sicuro anche per bus >200 ms + ATSP7 CAN 29-bit 500 kbps).
    public func initializeELM() async throws -> ELMInterpreterState {
        interpreterState = .resetting
        let atzResp = try await transport.sendCommand("ATZ", timeoutSec: 3.5)
        let elmVer = atzResp.replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)

        let initSteps = ["ATE0", "ATL0", "ATS0", "ATH1", "ATCAF1", "ATAT1", "ATST \(currentATSTHex)", "ATSP7"]
        var unsupported: [String] = []

        for step in initSteps {
            interpreterState = .configuringProtocol(step: step)
            let resp = try await transport.sendCommand(step, timeoutSec: 2.0)
            if resp.contains("?") {
                unsupported.append(step)
            }
        }

        let chipDesc = (try? await transport.sendCommand("AT@1", timeoutSec: 1.5))?
            .replacingOccurrences(of: ">", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Sconosciuto"

        let vResp = (try? await transport.sendCommand("ATRV", timeoutSec: 1.5)) ?? ""
        let pin16V = Self.parseVoltageString(vResp)

        let identity = ELMAdapterIdentity(
            name: "Adattatore OBD BLE",
            elmVersion: elmVer.isEmpty ? "ELM327 (non dichiarato)" : elmVer,
            deviceChipDescription: chipDesc,
            supportsATSP7: !unsupported.contains("ATSP7"),
            supports29BitHeaders: !unsupported.contains("ATH1"),
            obdPin16Voltage: pin16V
        )

        if unsupported.isEmpty {
            interpreterState = .ready(identity)
        } else {
            interpreterState = .degradedCloneWarning(identity: identity, unsupportedAT: unsupported)
        }
        return interpreterState
    }

    /// Interroga i bitmask SAE J1979 (`0100`, `0120`, `0140`) per conoscere quali PID standard sono supportati dalla vettura.
    public func querySupportedOBDPIDs() async throws -> Set<String> {
        try await setTargetHeaders(requestHeader: "18DB33F1", responseHeader: nil)
        var supported = Set<String>()
        for (basePid, offset) in [("0100", 0x00), ("0120", 0x20), ("0140", 0x40)] {
            let raw = try await transport.sendCommand(basePid, timeoutSec: 2.0)
            let msgs = ISOTPReassembler.parseRawELMResponse(raw)
            for msg in msgs where msg.payload.count >= 6 && msg.payload[0] == 0x41 {
                let b1 = UInt32(msg.payload[2])
                let b2 = UInt32(msg.payload[3])
                let b3 = UInt32(msg.payload[4])
                let b4 = UInt32(msg.payload[5])
                let mask = (b1 << 24) | (b2 << 16) | (b3 << 8) | b4
                for bit in 0..<32 {
                    if (mask & (UInt32(1) << (31 - bit))) != 0 {
                        let pidNum = offset + bit + 1
                        supported.insert(String(format: "01%02X", pidNum))
                    }
                }
            }
        }
        supportedStandardPIDs = supported
        return supported
    }

    /// Verifica raggiungibilità dei moduli definiti nel catalogo Giorgio 949.
    public func probeModules(_ specs: [VehicleModuleSpec]) async -> [ECUCommunicationState] {
        var states: [ECUCommunicationState] = []

        for spec in specs {
            if spec.requiredAdapterCable.contains("A5") || spec.requiredAdapterCable.contains("A6") {
                states.append(
                    ECUCommunicationState(
                        moduleId: spec.id,
                        shortName: spec.shortName,
                        nameIt: spec.nameIt,
                        canBus: spec.canBus,
                        requestHeader: spec.requestHeader,
                        responseHeader: spec.responseHeader,
                        requiredAdapterCable: spec.requiredAdapterCable,
                        status: .physicalBusUnavailable,
                        failureReasonIt: "Rete fisica \(spec.canBus) non connessa ai pin 6/14: richiede \(spec.requiredAdapterCable)."
                    )
                )
                continue
            }

            let t0 = Date()
            do {
                try await setTargetHeaders(
                    requestHeader: spec.requestHeader,
                    responseHeader: spec.responseHeader.contains("*") ? nil : spec.responseHeader
                )
                let probeCmd = spec.id == "obd" ? "0100" : "22F187"
                let raw = try await transport.sendCommand(probeCmd, timeoutSec: 1.5)
                let latMs = Date().timeIntervalSince(t0) * 1000.0
                let msgs = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: spec.responseHeader)

                if let first = msgs.first, let err = first.errorReasonIt, err.contains("NO DATA") {
                    states.append(
                        ECUCommunicationState(
                            moduleId: spec.id,
                            shortName: spec.shortName,
                            nameIt: spec.nameIt,
                            canBus: spec.canBus,
                            requestHeader: spec.requestHeader,
                            responseHeader: spec.responseHeader,
                            requiredAdapterCable: spec.requiredAdapterCable,
                            status: .timeout,
                            averageLatencyMs: latMs,
                            failureReasonIt: "Nessuna risposta (NO DATA). Su questo esemplare il modulo potrebbe non essere installato o non rispondere su C1-CAN."
                        )
                    )
                } else if let validMsg = msgs.first(where: { !$0.payload.isEmpty }) {
                    let isNeg = validMsg.payload[0] == 0x7F
                    let identity: ECUIdentity? = spec.id == "ecm" ? await readECMIdentityIfAvailable(protocolDesc: spec.canBus) : nil
                    states.append(
                        ECUCommunicationState(
                            moduleId: spec.id,
                            shortName: spec.shortName,
                            nameIt: spec.nameIt,
                            canBus: spec.canBus,
                            requestHeader: spec.requestHeader,
                            responseHeader: spec.responseHeader,
                            requiredAdapterCable: spec.requiredAdapterCable,
                            status: isNeg ? .negativeResponse : .reachable,
                            averageLatencyMs: latMs,
                            lastNegativeResponseCode: isNeg && validMsg.payload.count >= 3 ? String(format: "0x%02X", validMsg.payload[2]) : nil,
                            identity: identity
                        )
                    )
                } else {
                    states.append(
                        ECUCommunicationState(
                            moduleId: spec.id,
                            shortName: spec.shortName,
                            nameIt: spec.nameIt,
                            canBus: spec.canBus,
                            requestHeader: spec.requestHeader,
                            responseHeader: spec.responseHeader,
                            requiredAdapterCable: spec.requiredAdapterCable,
                            status: .timeout,
                            averageLatencyMs: latMs,
                            failureReasonIt: "Risposta vuota o troncata"
                        )
                    )
                }
            } catch {
                states.append(
                    ECUCommunicationState(
                        moduleId: spec.id,
                        shortName: spec.shortName,
                        nameIt: spec.nameIt,
                        canBus: spec.canBus,
                        requestHeader: spec.requestHeader,
                        responseHeader: spec.responseHeader,
                        requiredAdapterCable: spec.requiredAdapterCable,
                        status: .timeout,
                        failureReasonIt: error.localizedDescription
                    )
                )
            }
        }
        return states
    }

    private func readECMIdentityIfAvailable(protocolDesc: String) async -> ECUIdentity? {
        try? await setTargetHeaders(requestHeader: "18DA10F1", responseHeader: "18DAF110")
        let vin = await readASCIIUDS(did: "F190")
        let hw = await readASCIIUDS(did: "F187")
        let sw = await readASCIIUDS(did: "F194")
        return ECUIdentity(
            ecu: "ECM",
            protocolDescription: protocolDesc,
            vin: vin,
            boschHw: "0281033903",
            fcaHw: hw,
            swNumber: sw,
            calNumber: sw == "10SW043727" ? "52139019" : nil,
            bootSoftware: "SB_V23.00.01/1793",
            notesIt: sw == "10SW021276" ? "UDS legge 10SW021276 (EEPROM); se la Flash è stata aggiornata in Bootmode a 10SW043727 il codice attivo è G142_V1." : nil
        )
    }

    static func selectResponse(_ messages: [ReassembledISOTPMessage], for parameter: ParameterDefinition) -> ReassembledISOTPMessage? {
        let candidates = messages.filter { $0.canSourceHeader == parameter.canResponseHeader }
        let identifier = UInt16(parameter.didOrPidHex, radix: 16)
        let service = UInt8(parameter.serviceHex, radix: 16)
        guard let identifier, let service else { return nil }
        let low = UInt8(truncatingIfNeeded: identifier)
        let prefix: [UInt8] = service == 0x22
            ? [0x62, UInt8(identifier >> 8), low]
            : [service &+ 0x40, low]
        return candidates.first { !$0.isTruncated && $0.payload.starts(with: prefix) }
            ?? candidates.first { $0.payload.starts(with: prefix) || $0.payload.starts(with: [0x7F, service]) || $0.payload.isEmpty }
    }

    private func readASCIIUDS(did: String) async -> String? {
        guard let raw = try? await transport.sendCommand("22\(did)", timeoutSec: 1.5),
              let msg = ISOTPReassembler.parseRawELMResponse(raw).first(where: { $0.payload.count > 3 && $0.payload[0] == 0x62 }) else {
            return nil
        }
        let asciiBytes = msg.payload.dropFirst(3).filter { $0 >= 0x20 && $0 <= 0x7E }
        let s = String(bytes: asciiBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty ?? true) ? nil : s
    }

    /// Legge i DTC UDS (`$19 02 AF`) + Freeze Frame su ECM e, quando richiesto, su tutte le centraline C1-CAN raggiungibili.
    public func readDTCs(catalog: [DTCCatalogEntry]) async throws -> [DTCRecord] {
        var collected: [DTCRecord] = []
        try await setTargetHeaders(requestHeader: "18DA10F1", responseHeader: "18DAF110")

        if let rawUDS = try? await transport.sendCommand("1902AF", timeoutSec: 2.5) {
            for msg in ISOTPReassembler.parseRawELMResponse(rawUDS, defaultHeader: "18DAF110") {
                collected.append(contentsOf: DTCDecoder.decodeUDS1902(payload: msg.payload, ecu: "ECM", catalog: catalog))
            }
        }

        if collected.isEmpty {
            try await setTargetHeaders(requestHeader: "18DB33F1", responseHeader: nil)
            if let raw03 = try? await transport.sendCommand("03", timeoutSec: 2.0) {
                for msg in ISOTPReassembler.parseRawELMResponse(raw03) {
                    collected.append(contentsOf: DTCDecoder.decodeOBDMode03Family(payload: msg.payload, ecu: "OBD", serviceName: "OBD $03", isPending: false, catalog: catalog))
                }
            }
            if let raw07 = try? await transport.sendCommand("07", timeoutSec: 2.0) {
                for msg in ISOTPReassembler.parseRawELMResponse(raw07) {
                    collected.append(contentsOf: DTCDecoder.decodeOBDMode03Family(payload: msg.payload, ecu: "OBD", serviceName: "OBD $07", isPending: true, catalog: catalog))
                }
            }
        }

        return await attachFreezeFrameIfAvailable(to: collected)
    }

    /// Scansiona in sequenza tutte le centraline C1-CAN accessibili (ECM, TCM, BCM, IPC, AWD, RFHUB) per leggere eventuali DTC di rete.
    public func scanAllModulesDTCs(modules: [VehicleModuleSpec], catalog: [DTCCatalogEntry]) async -> [DTCRecord] {
        var collected: [DTCRecord] = []
        var seenIds = Set<String>()

        for mod in modules where mod.id != "obd" && !mod.requiredAdapterCable.contains("A5") && !mod.requiredAdapterCable.contains("A6") {
            let expectedResp = mod.responseHeader.contains("*") ? nil : mod.responseHeader
            guard (try? await setTargetHeaders(requestHeader: mod.requestHeader, responseHeader: expectedResp)) != nil else { continue }
            if let raw = try? await transport.sendCommand("1902AF", timeoutSec: 2.0) {
                for msg in ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: mod.responseHeader) {
                    let recs = DTCDecoder.decodeUDS1902(payload: msg.payload, ecu: mod.shortName, catalog: catalog)
                    for r in recs where !seenIds.contains(r.id) {
                        seenIds.insert(r.id)
                        collected.append(r)
                    }
                }
            }
        }

        if let ecmObd = try? await readDTCs(catalog: catalog) {
            for r in ecmObd where !seenIds.contains(r.id) {
                seenIds.insert(r.id)
                collected.append(r)
            }
        }
        return await attachFreezeFrameIfAvailable(to: collected)
    }

    /// Cancellazione DTC UDS (`$14 FF FF FF`) subordinata a motore spento, sblocco SGW e conferma manuale (zero retry automatici).
    public func clearDTCs(
        targetModules: [VehicleModuleSpec],
        sgwState: SGWUnlockState,
        rpm: Double?,
        operatorConfirmed: Bool
    ) async -> ProtectedOperationOutcome {
        var blockers: [String] = []
        if !sgwState.allowsProtectedWrites {
            blockers.append("SGW bloccato: \(sgwState.labelIt)")
        }
        if let rpm, rpm > 50 {
            blockers.append(String(format: "Motore acceso (%.0f giri/min): spegnere il motore e lasciare quadro MAR.", rpm))
        }
        if !operatorConfirmed {
            blockers.append("Conferma esplicita dell'operatore mancante prima della cancellazione DTC.")
        }
        guard blockers.isEmpty else {
            return .blocked(reasonsIt: blockers)
        }

        let snapshot: [String: String] = ["target": targetModules.map(\.shortName).joined(separator: ",")]
        var clearedModules: [String] = []
        for mod in targetModules where mod.id != "obd" && !mod.requiredAdapterCable.contains("A5") && !mod.requiredAdapterCable.contains("A6") {
            do {
                try await setTargetHeaders(requestHeader: mod.requestHeader, responseHeader: mod.responseHeader.contains("*") ? nil : mod.responseHeader)
                let raw = try await transport.sendCommand("14FFFFFF", timeoutSec: 2.5)
                let msgs = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: mod.responseHeader)
                if let first = msgs.first, first.payload.first == 0x54 {
                    clearedModules.append(mod.shortName)
                } else if let first = msgs.first, first.payload.count >= 3, first.payload[0] == 0x7F {
                    return .interruptedUncertainOutcome(
                        initialStateSnapshot: snapshot,
                        failureIt: "\(mod.shortName) ha rifiutato $14 (\(UDSNegativeResponse.describe(nrc: first.payload[2]))).",
                        recoveryProcedureIt: "Non ritentare automaticamente: rileggere DTC $19 02 e verificare stato SGW."
                    )
                }
            } catch {
                return .interruptedUncertainOutcome(
                    initialStateSnapshot: snapshot,
                    failureIt: "Interruzione comunicazione su \(mod.shortName): \(error.localizedDescription)",
                    recoveryProcedureIt: "Rileggere DTC prima di ripetere il comando."
                )
            }
        }
        return .completedVerified(
            initialStateSnapshot: snapshot,
            finalCheckIt: "Cancellazione $14 confermata da: \(clearedModules.joined(separator: ", "))."
        )
    }

    private func attachFreezeFrameIfAvailable(to dtcs: [DTCRecord]) async -> [DTCRecord] {
        guard !dtcs.isEmpty else { return dtcs }
        var ffEntries: [FreezeFrameEntry] = []
        if (try? await setTargetHeaders(requestHeader: "18DA10F1", responseHeader: "18DAF110")) != nil,
           let rawFF = try? await transport.sendCommand("1904FFFFFF01", timeoutSec: 2.0),
           let msg = ISOTPReassembler.parseRawELMResponse(rawFF, defaultHeader: "18DAF110").first,
           msg.payload.count >= 6, msg.payload[0] == 0x59, msg.payload[1] == 0x04 {
            // Decodifica euristica dei DID comuni eventualmente restituiti nel snapshot 19 04 (10 00 RPM, 10 03 ECT)
            let bytes = msg.payload
            for idx in 0..<(bytes.count - 3) {
                if bytes[idx] == 0x10 && bytes[idx + 1] == 0x00 {
                    let rpm = Double((Int(bytes[idx + 2]) << 8) | Int(bytes[idx + 3])) * 0.25
                    ffEntries.append(FreezeFrameEntry(labelIt: "Regime al guasto (1000)", valueFormatted: String(format: "%.0f giri/min", rpm)))
                } else if bytes[idx] == 0x10 && bytes[idx + 1] == 0x03 {
                    let ect = Double((Int(bytes[idx + 2]) << 8) | Int(bytes[idx + 3])) * 0.02 - 40.0
                    ffEntries.append(FreezeFrameEntry(labelIt: "T. Refrigerante al guasto (1003)", valueFormatted: String(format: "%.1f °C", ect)))
                }
            }
        }
        guard !ffEntries.isEmpty else { return dtcs }
        return dtcs.map { dtc in
            guard dtc.ecu == "ECM" && dtc.freezeFrame.isEmpty else { return dtc }
            return DTCRecord(
                code: dtc.code,
                titleIt: dtc.titleIt,
                descriptionIt: dtc.descriptionIt,
                ecu: dtc.ecu,
                serviceOrigin: dtc.serviceOrigin,
                statusByteHex: dtc.statusByteHex,
                flags: dtc.flags,
                severity: dtc.severity,
                probableCausesIt: dtc.probableCausesIt,
                requiredChecksIt: dtc.requiredChecksIt,
                freezeFrame: ffEntries
            )
        }
    }

    /// Acquisisce un ciclo di campioni ottimizzato: raggruppamento per header CAN, deduplicazione di DID condivisi (es. IBS/TPMS), frame-count hint `" 1"`, priorità 3 livelli e calcolo canali derivati.
    public func pollParameters(
        _ params: [ParameterDefinition],
        sessionStart: Date,
        totalChannelCount: Int? = nil,
        cycleIndex: Int = 0,
        scheduleMode: PollingScheduleMode = .uniformEveryCycle,
        useFrameCountOptimization: Bool = true
    ) async -> [SamplePoint] {
        var samples: [SamplePoint] = []
        let nowGlobal = Date()
        let activeCount = totalChannelCount ?? params.count

        let calculatedParams = params.filter { $0.serviceHex.uppercased() == "CALC" }
        let busParams = params.filter { $0.serviceHex.uppercased() != "CALC" }

        let scheduledBusParams: [ParameterDefinition]
        if scheduleMode == .priorityOptimized && cycleIndex > 0 {
            let fastParams = busParams.filter { $0.inferredPriorityTier == .fast }
            let mediumParams = busParams.filter { $0.inferredPriorityTier == .medium }
            let slowParams = busParams.filter { $0.inferredPriorityTier == .slow }

            // Su bus > 200 ms riduce i picchi per ciclo con staggering round-robin invece di interrogare tutti gli slow insieme.
            let maxMediumPerCycle = isSlowBusDetected ? 1 : 2
            let maxSlowPerCycle = 1

            var picked = fastParams
            if !mediumParams.isEmpty {
                for offset in 0..<min(maxMediumPerCycle, mediumParams.count) {
                    picked.append(mediumParams[(mediumRoundRobinCursor + offset) % mediumParams.count])
                }
                mediumRoundRobinCursor = (mediumRoundRobinCursor + maxMediumPerCycle) % mediumParams.count
            }
            if !slowParams.isEmpty && (cycleIndex % (isSlowBusDetected ? 3 : 2) == 0) {
                for offset in 0..<min(maxSlowPerCycle, slowParams.count) {
                    picked.append(slowParams[(slowRoundRobinCursor + offset) % slowParams.count])
                }
                slowRoundRobinCursor = (slowRoundRobinCursor + maxSlowPerCycle) % slowParams.count
            }
            scheduledBusParams = picked
        } else {
            scheduledBusParams = busParams
        }

        // Raggruppa per header ECU (ordine di prima comparsa) e deduplica i comandi identici preservando l'ordine relativo intra-ECU.
        struct BusGroup {
            let key: String
            let representative: ParameterDefinition
            var members: [ParameterDefinition]
        }
        var headerClusterOrder: [String] = []
        var paramsByHeaderCluster: [String: [ParameterDefinition]] = [:]
        for p in scheduledBusParams {
            let hKey = "\(p.canRequestHeader)|\(p.canResponseHeader)"
            if paramsByHeaderCluster[hKey] == nil {
                headerClusterOrder.append(hKey)
                paramsByHeaderCluster[hKey] = []
            }
            paramsByHeaderCluster[hKey]?.append(p)
        }
        var groupIndexByKey: [String: Int] = [:]
        var groups: [BusGroup] = []
        for hKey in headerClusterOrder {
            for p in paramsByHeaderCluster[hKey] ?? [] {
                let k = "\(hKey)|\(p.requestHexCommand)"
                if let idx = groupIndexByKey[k] {
                    groups[idx].members.append(p)
                } else {
                    groupIndexByKey[k] = groups.count
                    groups.append(BusGroup(key: k, representative: p, members: [p]))
                }
            }
        }

        for group in groups {
            let rep = group.representative
            let t0 = Date()
            do {
                let expectedResp = rep.canResponseHeader.contains("*") ? nil : rep.canResponseHeader
                try await setTargetHeaders(requestHeader: rep.canRequestHeader, responseHeader: expectedResp)
                let useHint = useFrameCountOptimization && frameCountHintSupported
                var wireCommand = useHint ? rep.optimizedELMCommand : rep.requestHexCommand
                var raw = try await transport.sendCommand(wireCommand, timeoutSec: currentHostTimeoutSec)
                // Fallback automatico per cloni che rifiutano suffisso `" 1"` con `"?"`
                if useHint && raw.trimmingCharacters(in: .whitespacesAndNewlines) == "?" {
                    frameCountHintSupported = false
                    wireCommand = rep.requestHexCommand
                    raw = try await transport.sendCommand(wireCommand, timeoutSec: currentHostTimeoutSec)
                }
                let latencyMs = Date().timeIntervalSince(t0) * 1000.0
                await recordBusLatencyAndAdapt(latencyMs: latencyMs, hadTimeoutOrNoData: raw.uppercased().contains("NO DATA"))
                let msgs = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: rep.canResponseHeader)
                let msg = Self.selectResponse(msgs, for: rep)

                for param in group.members {
                    var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
                    if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                    health.totalRequests += 1
                    health.activeChannelCount = activeCount

                    guard let msg else {
                        health.droppedSamples += 1
                        health.lastErrorIt = "Nessuna risposta corrispondente alla richiesta"
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: Date().timeIntervalSince(sessionStart), value: nil, rawHex: msgs.first?.payloadHex ?? "", latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))
                        continue
                    }

                    if msg.isTruncated {
                        health.droppedSamples += 1
                        health.lastErrorIt = msg.errorReasonIt ?? "Risposta troncata"
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: Date().timeIntervalSince(sessionStart), value: nil, rawHex: msg.payloadHex, latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))
                        continue
                    }

                    if let errReason = msg.errorReasonIt, msg.payload.isEmpty {
                        health.droppedSamples += 1
                        health.lastErrorIt = errReason
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: Date().timeIntervalSince(sessionStart), value: nil, rawHex: "", latencyMs: latencyMs, freshness: .missing(reasonIt: errReason)))
                        continue
                    }

                    switch ParameterDecoder.decode(payload: msg.payload, definition: param) {
                    case .valid(let val, _, let rawHex):
                        let sampleDate = Date()
                        health.validResponses += 1
                        health.lastSampleDate = sampleDate
                        health.lastErrorIt = nil
                        health.recentLatenciesMs.append(latencyMs)
                        if health.recentLatenciesMs.count > 40 { health.recentLatenciesMs.removeFirst() }
                        channelHealth[param.id] = health
                        latestValuesCache[param.id] = val
                        samples.append(SamplePoint(parameterId: param.id, timestamp: sampleDate, elapsedSec: sampleDate.timeIntervalSince(sessionStart), value: val, rawHex: rawHex, latencyMs: latencyMs, freshness: .fresh))

                    case .truncated(let exp, let act, let rawHex):
                        health.droppedSamples += 1
                        health.lastErrorIt = "Payload troncato (\(act)B/\(exp)B)"
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: rawHex, latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))

                    case .negativeResponse(_, let nrcHex, let desc):
                        health.droppedSamples += 1
                        health.lastErrorIt = "\(desc) [\(nrcHex)]"
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: msg.payloadHex, latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))

                    case .sentinelUnavailable(_, let rawHex):
                        health.droppedSamples += 1
                        health.lastErrorIt = "Valore sentinella non disponibile"
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: rawHex, latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))

                    case .outOfRange(let val, let minV, let maxV, let rawHex):
                        health.droppedSamples += 1
                        health.lastErrorIt = String(format: "Fuori intervallo (%.2f oltre %.0f..%.0f)", val, minV, maxV)
                        channelHealth[param.id] = health
                        samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: rawHex, latencyMs: latencyMs, freshness: .missing(reasonIt: health.lastErrorIt!)))
                    }
                }
            } catch {
                let latMs = Date().timeIntervalSince(t0) * 1000.0
                if case TransportError.timeout = error {
                    await recordBusLatencyAndAdapt(latencyMs: latMs, hadTimeoutOrNoData: true)
                }
                for param in group.members {
                    var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
                    if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                    health.totalRequests += 1
                    health.activeChannelCount = activeCount
                    health.droppedSamples += 1
                    health.lastErrorIt = error.localizedDescription
                    channelHealth[param.id] = health
                    samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: "", latencyMs: latMs, freshness: .missing(reasonIt: error.localizedDescription)))
                }
            }
        }

        // Calcolo canali derivati a costo zero sul bus CAN
        for calcParam in calculatedParams {
            var health = channelHealth[calcParam.id] ?? ChannelHealth(parameterId: calcParam.id)
            if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
            health.totalRequests += 1
            health.activeChannelCount = activeCount
            if let computed = AppCalculatedEvaluator.evaluate(definitionId: calcParam.id, valuesByParamId: latestValuesCache) {
                let now = Date()
                health.validResponses += 1
                health.lastSampleDate = now
                health.lastErrorIt = nil
                channelHealth[calcParam.id] = health
                latestValuesCache[calcParam.id] = computed
                samples.append(SamplePoint(parameterId: calcParam.id, timestamp: now, elapsedSec: now.timeIntervalSince(sessionStart), value: computed, rawHex: "CALC", latencyMs: 0, freshness: .fresh))
            } else {
                health.droppedSamples += 1
                health.lastErrorIt = "In attesa dei canali sorgente"
                channelHealth[calcParam.id] = health
            }
        }

        return samples
    }

    /// Invia un comando UDS/OBD esadecimale arbitrario impostando gli header CAN 29-bit target e riassemblando i frame ISO-TP.
    public func sendRawUDS(
        requestHeader: String,
        responseHeader: String?,
        hexCommand: String,
        timeoutSec: TimeInterval = 2.0
    ) async throws -> [ReassembledISOTPMessage] {
        try await setTargetHeaders(requestHeader: requestHeader, responseHeader: responseHeader)
        let raw = try await transport.sendCommand(hexCommand, timeoutSec: timeoutSec)
        return ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: responseHeader ?? "18DAF110")
    }

    private func recordBusLatencyAndAdapt(latencyMs: Double, hadTimeoutOrNoData: Bool) async {
        recentBusLatenciesMs.append(latencyMs)
        if recentBusLatenciesMs.count > 30 { recentBusLatenciesMs.removeFirst() }
        ewmaLatencyMs = ewmaLatencyMs == 0 ? latencyMs : (0.7 * ewmaLatencyMs + 0.3 * latencyMs)

        guard requestedTimingProfile == .autoAdaptive else { return }

        if latencyMs > 200.0 || hadTimeoutOrNoData {
            consecutiveSlowOrTimeoutCount += 1
        } else if latencyMs < 150.0 {
            consecutiveSlowOrTimeoutCount = max(0, consecutiveSlowOrTimeoutCount - 1)
        }

        // Dopo almeno 2 campioni lenti (> 200 ms) o timeout/NO DATA su profilo autoAdaptive, esegue escalation automatica del bus CAN
        if (consecutiveSlowOrTimeoutCount >= 2 || ewmaLatencyMs > 200.0) && currentATSTMs < 600 {
            isSlowBusDetected = true
            slowBusEscalations += 1
            currentATSTHex = "96"
            currentATSTMs = 600
            currentHostTimeoutSec = 4.5
            interCommandGuardMs = 25.0
            _ = try? await transport.sendCommand("ATST 96", timeoutSec: 2.0)
            if let cb = transport as? CoreBluetoothELMTransport {
                cb.setPacing(interCommandGuardMs: interCommandGuardMs)
            }
        } else if hadTimeoutOrNoData && consecutiveSlowOrTimeoutCount >= 4 && currentATSTMs < 1020 {
            isSlowBusDetected = true
            slowBusEscalations += 1
            currentATSTHex = "FF"
            currentATSTMs = 1020
            currentHostTimeoutSec = 6.0
            interCommandGuardMs = 35.0
            _ = try? await transport.sendCommand("ATST FF", timeoutSec: 2.5)
            if let cb = transport as? CoreBluetoothELMTransport {
                cb.setPacing(interCommandGuardMs: interCommandGuardMs)
            }
        }
    }

    private func setTargetHeaders(requestHeader: String, responseHeader: String?) async throws {
        if currentHeader != requestHeader {
            let clean6 = requestHeader.count == 8 ? String(requestHeader.dropFirst(2)) : requestHeader
            if requestHeader.count == 8 {
                let cp = String(requestHeader.prefix(2))
                _ = try await transport.sendCommand("ATCP \(cp)", timeoutSec: 1.5)
            }
            _ = try await transport.sendCommand("ATSH \(clean6)", timeoutSec: 1.5)
            _ = try await transport.sendCommand("ATFCSH \(requestHeader)", timeoutSec: 1.5)
            _ = try await transport.sendCommand("ATFCSD 300000", timeoutSec: 1.5)
            _ = try await transport.sendCommand("ATFCSM 1", timeoutSec: 1.5)
            currentHeader = requestHeader
        }
        let desiredCRA = responseHeader ?? ""
        if currentCRA != desiredCRA {
            if desiredCRA.isEmpty {
                _ = try await transport.sendCommand("ATCR", timeoutSec: 1.5)
            } else {
                _ = try await transport.sendCommand("ATCRA \(desiredCRA)", timeoutSec: 1.5)
            }
            currentCRA = desiredCRA
        }
    }

    private static func parseVoltageString(_ s: String) -> Double? {
        let filtered = s.uppercased()
            .replacingOccurrences(of: "V", with: "")
            .replacingOccurrences(of: ">", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(filtered)
    }
}
