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

/// Esito della registrazione guidata dello zero ΔP DPF a quadro acceso e motore spento (KOEO).
public enum KOEOZeroCalibrationOutcome: Sendable, Equatable {
    case recorded(KOEODPFZeroCalibration)
    case blocked(reasonIt: String)
}

/// Driver diagnostico sopra `DiagnosticTransportProtocol`:
/// serializza rigorosamente l'accesso al bus (zero race condition sugli header CAN tra task concorrenti),
/// traccia ogni richiesta/risposta grezza, verifica ECU+servizio+DID e mantiene separato l'ultimo campione valido dall'ultimo tentativo.
public actor ELM327SessionDriver {
    private let transport: DiagnosticTransportProtocol
    private var currentHeader: String = ""
    private var currentCRA: String = ""

    // Mutex asincrono interno per impedire rientranza Swift Actor durante sequenze multi-comando (`ATSH` + `ATCRA` + `22xxxx`)
    private var isBusBusy: Bool = false
    private var busWaiters: [CheckedContinuation<Void, Never>] = []

    public private(set) var interpreterState: ELMInterpreterState = .uninitialized
    public private(set) var supportedStandardPIDs: Set<String> = []
    public private(set) var channelHealth: [String: ChannelHealth] = [:]
    public private(set) var lastValidSamples: [String: SamplePoint] = [:]
    public private(set) var recentRequestTraces: [OBDRequestTrace] = []
    public private(set) var lastBroadcastSnapshot: C1CANBroadcastSnapshot?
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
    private var dpfCounterRoundRobinCursor: Int = 0

    /// Canali prioritari del profilo dedicato DPF (interrogati ogni ciclo in sequenza su ECM).
    public static let dpfDedicatedFastParameterIds: [String] = [
        "ecm_dpf_diff_pressure",
        "ecm_rpm",
        "ecm_dpf_temp_up",
        "ecm_dpf_temp_down",
        "ecm_dpf_soot_grams",
        "ecm_dpf_clogging_pct",
        "ecm_dpf_regen_progress",
        "ecm_fuel_after"
    ]

    /// Contatori storici DPF interrogati a frequenza ridotta nel profilo dedicato DPF.
    public static let dpfDedicatedSlowCounterIds: Set<String> = [
        "ecm_dpf_interrupted_regens",
        "ecm_dpf_total_regens",
        "ecm_dpf_km_since_regen",
        "ecm_dpf_flow_res_regens",
        "ecm_dpf_mean_distance",
        "ecm_dpf_mean_duration",
        "ecm_dpf_km_replacement",
        "ecm_dpf_mean_regen_temp",
        "ecm_dpf_forced_regen_state",
        "ecm_coolant_temp",
        "ecm_egt_turbo_in",
        "ecm_inj_adv_after",
        "can_dpf_regen_mode"
    ]

    public init(transport: DiagnosticTransportProtocol, timingProfile: OBDBusTimingProfile = .autoAdaptive) {
        self.transport = transport
        self.requestedTimingProfile = timingProfile
        self.currentATSTHex = timingProfile.initialATSTHex
        self.currentATSTMs = timingProfile.initialATSTMs
        self.currentHostTimeoutSec = timingProfile.hostTimeoutSec
    }

    private func acquireBusLock() async {
        if !isBusBusy {
            isBusBusy = true
            return
        }
        await withCheckedContinuation { cont in
            busWaiters.append(cont)
        }
    }

    private func releaseBusLock() {
        if !busWaiters.isEmpty {
            let next = busWaiters.removeFirst()
            next.resume()
        } else {
            isBusBusy = false
        }
    }

    private func appendTrace(_ trace: OBDRequestTrace) {
        recentRequestTraces.append(trace)
        if recentRequestTraces.count > 400 {
            recentRequestTraces.removeFirst(recentRequestTraces.count - 400)
        }
    }

    public func setTimingProfile(_ profile: OBDBusTimingProfile) async {
        await acquireBusLock()
        defer { releaseBusLock() }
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

    public func initializeELM() async throws -> ELMInterpreterState {
        await acquireBusLock()
        defer { releaseBusLock() }
        interpreterState = .resetting
        currentHeader = ""
        currentCRA = ""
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

    public func querySupportedOBDPIDs() async throws -> Set<String> {
        await acquireBusLock()
        defer { releaseBusLock() }
        try await setTargetHeadersUnlocked(requestHeader: "18DB33F1", responseHeader: nil)
        var supported = Set<String>()
        for (basePid, offset) in [("0100", 0x00), ("0120", 0x20), ("0140", 0x40)] {
            let raw = try await transport.sendCommand(basePid, timeoutSec: currentHostTimeoutSec)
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

    public func probeModules(_ specs: [VehicleModuleSpec]) async -> [ECUCommunicationState] {
        await acquireBusLock()
        defer { releaseBusLock() }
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
                try await setTargetHeadersUnlocked(
                    requestHeader: spec.requestHeader,
                    responseHeader: spec.responseHeader.contains("*") ? nil : spec.responseHeader
                )
                let probeCmd = spec.id == "obd" ? "0100" : "22F187"
                let raw = try await transport.sendCommand(probeCmd, timeoutSec: max(2.2, currentHostTimeoutSec))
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
                } else if let validMsg = msgs.first(where: { !$0.payload.isEmpty && !$0.isTruncated }) {
                    let isNeg = validMsg.payload[0] == 0x7F
                    let identity: ECUIdentity? = spec.id == "ecm" ? await readECMIdentityUnlocked(protocolDesc: spec.canBus) : nil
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

    private func readECMIdentityUnlocked(protocolDesc: String) async -> ECUIdentity? {
        try? await setTargetHeadersUnlocked(requestHeader: "18DA10F1", responseHeader: "18DAF110")
        let vin = await readASCIIUDSUnlocked(did: "F190")
        let hw = await readASCIIUDSUnlocked(did: "F187")
        let boschHw = await readASCIIUDSUnlocked(did: "F191")
        var sw = await readASCIIUDSUnlocked(did: "F194")
        if sw == nil {
            sw = await readASCIIUDSUnlocked(did: "F188")
        }
        return ECUIdentity(
            ecu: "ECM",
            protocolDescription: protocolDesc,
            vin: vin,
            boschHw: boschHw ?? "0281033903",
            fcaHw: hw,
            swNumber: sw,
            calNumber: (sw?.contains("10SW043727") == true) ? "52139019" : ((sw?.contains("10SW021276") == true) ? "52090264" : nil),
            bootSoftware: "SB_V23.00.01/1793",
            notesIt: sw == "10SW021276" ? "UDS legge 10SW021276 (EEPROM); se la Flash è stata aggiornata in Bootmode a 10SW043727 verificare con file binario." : nil
        )
    }

    private func readASCIIUDSUnlocked(did: String) async -> String? {
        let didHi = UInt8(did.prefix(2), radix: 16)
        let didLo = UInt8(did.suffix(2), radix: 16)
        guard let raw = try? await transport.sendCommand("22\(did)", timeoutSec: max(2.2, currentHostTimeoutSec)),
              let msg = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: "18DAF110").first(where: {
                  !$0.isTruncated && $0.payload.count > 3 && $0.payload[0] == 0x62 &&
                      (didHi == nil || $0.payload[1] == didHi) && (didLo == nil || $0.payload[2] == didLo)
              }) else {
            return nil
        }
        let asciiBytes = msg.payload.dropFirst(3).filter { $0 >= 0x20 && $0 <= 0x7E }
        let s = String(bytes: asciiBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty ?? true) ? nil : s
    }

    public func readDTCs(catalog: [DTCCatalogEntry]) async throws -> [DTCRecord] {
        await acquireBusLock()
        defer { releaseBusLock() }
        return try await readDTCsUnlocked(catalog: catalog)
    }

    private func readDTCsUnlocked(catalog: [DTCCatalogEntry]) async throws -> [DTCRecord] {
        var collected: [DTCRecord] = []
        try await setTargetHeadersUnlocked(requestHeader: "18DA10F1", responseHeader: "18DAF110")

        if let rawUDS = try? await transport.sendCommand("19020D", timeoutSec: max(2.5, currentHostTimeoutSec)) {
            for msg in ISOTPReassembler.parseRawELMResponse(rawUDS, defaultHeader: "18DAF110") where !msg.isTruncated {
                collected.append(contentsOf: DTCDecoder.decodeUDS1902(payload: msg.payload, ecu: "ECM", catalog: catalog))
            }
        }

        if collected.isEmpty {
            try await setTargetHeadersUnlocked(requestHeader: "18DB33F1", responseHeader: nil)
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

        return await attachFreezeFrameUnlocked(to: collected)
    }

    public func scanAllModulesDTCs(modules: [VehicleModuleSpec], catalog: [DTCCatalogEntry]) async -> [DTCRecord] {
        await acquireBusLock()
        defer { releaseBusLock() }
        var collected: [DTCRecord] = []
        var seenIds = Set<String>()

        for mod in modules where mod.id != "obd" && !mod.requiredAdapterCable.contains("A5") && !mod.requiredAdapterCable.contains("A6") {
            let expectedResp = mod.responseHeader.contains("*") ? nil : mod.responseHeader
            guard (try? await setTargetHeadersUnlocked(requestHeader: mod.requestHeader, responseHeader: expectedResp)) != nil else { continue }
            // Maschera 0x0D (testFailed | pendingDTC | confirmedDTC): evita il dump da >500 byte di record 0x40 `testNotCompleted` sul BCM 949
            if let raw = try? await transport.sendCommand("19020D", timeoutSec: 2.5) {
                for msg in ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: mod.responseHeader) where !msg.isTruncated {
                    let recs = DTCDecoder.decodeUDS1902(payload: msg.payload, ecu: mod.shortName, catalog: catalog)
                    for r in recs where !seenIds.contains(r.id) {
                        seenIds.insert(r.id)
                        collected.append(r)
                    }
                }
            }
        }

        if let ecmObd = try? await readDTCsUnlocked(catalog: catalog) {
            for r in ecmObd where !seenIds.contains(r.id) {
                seenIds.insert(r.id)
                collected.append(r)
            }
        }
        return await attachFreezeFrameUnlocked(to: collected)
    }

    public func clearDTCs(
        targetModules: [VehicleModuleSpec],
        sgwState: SGWUnlockState,
        rpm: Double?,
        operatorConfirmed: Bool
    ) async -> ProtectedOperationOutcome {
        await acquireBusLock()
        defer { releaseBusLock() }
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
                try await setTargetHeadersUnlocked(requestHeader: mod.requestHeader, responseHeader: mod.responseHeader.contains("*") ? nil : mod.responseHeader)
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

    private func attachFreezeFrameUnlocked(to dtcs: [DTCRecord]) async -> [DTCRecord] {
        guard !dtcs.isEmpty else { return dtcs }
        var ffEntries: [FreezeFrameEntry] = []
        if (try? await setTargetHeadersUnlocked(requestHeader: "18DA10F1", responseHeader: "18DAF110")) != nil,
           let rawFF = try? await transport.sendCommand("1904FFFFFF01", timeoutSec: 2.0),
           let msg = ISOTPReassembler.parseRawELMResponse(rawFF, defaultHeader: "18DAF110").first,
           msg.payload.count >= 6, msg.payload[0] == 0x59, msg.payload[1] == 0x04 {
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
                failureTypeByteHex: dtc.failureTypeByteHex,
                flags: dtc.flags,
                severity: dtc.severity,
                probableCausesIt: dtc.probableCausesIt,
                requiredChecksIt: dtc.requiredChecksIt,
                freezeFrame: ffEntries
            )
        }
    }

    /// Procedura guidata in sola lettura a quadro acceso e motore spento (KOEO) per registrare lo zero del ΔP DPF (`22 18 E2`).
    public func recordGuidedKOEODPFZero(
        dpDefinition: ParameterDefinition,
        rpmDefinition: ParameterDefinition,
        sampleCount: Int = 3,
        sessionStart: Date = Date()
    ) async -> KOEOZeroCalibrationOutcome {
        let checkBatch = await pollParameters([rpmDefinition], sessionStart: sessionStart, scheduleMode: .uniformEveryCycle)
        guard let rpmSample = checkBatch.first(where: { $0.parameterId == rpmDefinition.id }),
              let rpmValue = rpmSample.value else {
            let reason = checkBatch.first?.attemptStatus?.explanationIt ?? "Impossibile verificare regime motore (221000): controllare quadro acceso MAR."
            return .blocked(reasonIt: reason)
        }
        guard rpmValue <= 50.0 else {
            return .blocked(reasonIt: String(format: "Motore acceso (%.0f giri/min): spegnere il motore e lasciare solo il quadro acceso (MAR) per registrare lo zero del ΔP.", rpmValue))
        }

        var collectedValues: [Double] = []
        var rawHexes: [String] = []
        var rawInts: [Int] = []

        for _ in 0..<max(1, sampleCount) {
            let pts = await pollParameters([dpDefinition], sessionStart: sessionStart, scheduleMode: .uniformEveryCycle)
            if let s = pts.first(where: { $0.parameterId == dpDefinition.id }), let val = s.value {
                collectedValues.append(val)
                rawHexes.append(s.rawHex)
                if let rInt = s.rawInteger { rawInts.append(rInt) }
            } else {
                let failReason = pts.first?.attemptStatus?.explanationIt ?? "Lettura 2218E2 fallita"
                return .blocked(reasonIt: "Zero ΔP non registrabile: \(failReason)")
            }
        }

        let meanOffset = collectedValues.reduce(0, +) / Double(collectedValues.count)
        return .recorded(
            KOEODPFZeroCalibration(
                recordedAt: Date(),
                offsetMbar: meanOffset,
                sampleCount: collectedValues.count,
                rawHexSamples: rawHexes,
                rawIntSamples: rawInts,
                verifiedEngineOffRPM: rpmValue
            )
        )
    }

    /// Acquisisce un ciclo di campioni validati:
    /// - garantisce interrogazione adiacente per coppie MAP/Rail/MAF/VGT/EGR,
    /// - supporta il profilo dedicato DPF (`dpfDedicated`),
    /// - verifica ECU + servizio + DID eco,
    /// - in caso di DID inatteso lascia invariato il parametro richiesto e instrada l'eventuale risposta valida al parametro corrispondente.
    public func pollParameters(
        _ params: [ParameterDefinition],
        sessionStart: Date,
        totalChannelCount: Int? = nil,
        cycleIndex: Int = 0,
        scheduleMode: PollingScheduleMode = .uniformEveryCycle,
        useFrameCountOptimization: Bool = true,
        allCatalogParameters: [ParameterDefinition] = []
    ) async -> [SamplePoint] {
        await acquireBusLock()
        defer { releaseBusLock() }
        var samples: [SamplePoint] = []
            let activeCount = totalChannelCount ?? params.count

            let requestedIds = Set(params.map(\.id))
            let calculatedParams = params.filter { $0.serviceHex.uppercased() == "CALC" }
            let broadcastParams = params.filter { $0.serviceHex.uppercased() == "CAN11" }
            let rawBusParams = params.filter {
                let svc = $0.serviceHex.uppercased()
                return svc != "CALC" && svc != "CAN11"
            }

            // Risoluzione automatica delle dipendenze sorgente per i canali `CALC`:
            // se l'utente seleziona es. solo `calc_power_cv` o `calc_boost_rel_bar`, interroga automaticamente i relativi DID sorgente.
            let candidatePool = allCatalogParameters.isEmpty ? params : allCatalogParameters
            let catalogById = Dictionary(uniqueKeysWithValues: candidatePool.map { ($0.id, $0) })
            var extraDependencyParams: [ParameterDefinition] = []
            var seenBusIds = Set(rawBusParams.map(\.id))
            for calcParam in calculatedParams {
                for depId in AppCalculatedEvaluator.requiredSourceParameterIds(for: calcParam.id) {
                    guard !seenBusIds.contains(depId), let depDef = catalogById[depId] else { continue }
                    let depSvc = depDef.serviceHex.uppercased()
                    guard depSvc != "CALC" && depSvc != "CAN11" else { continue }
                    seenBusIds.insert(depId)
                    extraDependencyParams.append(depDef)
                }
            }

            let orderedBusParams = PairedSignalEvaluator.enforceAdjacentPairOrder(rawBusParams)

            var scheduledBusParams: [ParameterDefinition]
            switch scheduleMode {
            case .uniformEveryCycle:
                scheduledBusParams = orderedBusParams

            case .dpfDedicated:
                let byId = Dictionary(uniqueKeysWithValues: orderedBusParams.map { ($0.id, $0) })
                var fastDPF: [ParameterDefinition] = Self.dpfDedicatedFastParameterIds.compactMap { byId[$0] }
                let fastSet = Set(fastDPF.map(\.id))
                let slowCounters = orderedBusParams.filter { !fastSet.contains($0.id) && Self.dpfDedicatedSlowCounterIds.contains($0.id) }
                let otherSelected = orderedBusParams.filter { !fastSet.contains($0.id) && !Self.dpfDedicatedSlowCounterIds.contains($0.id) }

                if cycleIndex == 0 {
                    scheduledBusParams = fastDPF + slowCounters + otherSelected
                } else {
                    // Contatori storici interrogati a frequenza ridotta (1 ogni 6 cicli) per massimizzare Hz su ΔP, giri e temperature DPF
                    if !slowCounters.isEmpty && cycleIndex % 6 == 0 {
                        fastDPF.append(slowCounters[dpfCounterRoundRobinCursor % slowCounters.count])
                        dpfCounterRoundRobinCursor = (dpfCounterRoundRobinCursor + 1) % slowCounters.count
                    }
                    if !otherSelected.isEmpty && cycleIndex % 4 == 0 {
                        fastDPF.append(otherSelected[mediumRoundRobinCursor % otherSelected.count])
                        mediumRoundRobinCursor = (mediumRoundRobinCursor + 1) % otherSelected.count
                    }
                    scheduledBusParams = PairedSignalEvaluator.enforceAdjacentPairOrder(fastDPF)
                }

            case .priorityOptimized:
                if cycleIndex == 0 {
                    scheduledBusParams = orderedBusParams
                } else {
                    let fastParams = orderedBusParams.filter { $0.inferredPriorityTier == .fast }
                    let mediumParams = orderedBusParams.filter { $0.inferredPriorityTier == .medium }
                    let slowParams = orderedBusParams.filter { $0.inferredPriorityTier == .slow }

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
                    scheduledBusParams = PairedSignalEvaluator.enforceAdjacentPairOrder(picked)
                }
            }

            if !extraDependencyParams.isEmpty {
                let scheduledIds = Set(scheduledBusParams.map(\.id))
                for dep in extraDependencyParams where !scheduledIds.contains(dep.id) {
                    let shouldQueryDep = cycleIndex == 0
                        || latestValuesCache[dep.id] == nil
                        || dep.inferredPriorityTier == .fast
                        || (cycleIndex % 5 == 0)
                    if shouldQueryDep {
                        scheduledBusParams.append(dep)
                    }
                }
            }

            // Indice di routing per attribuire eventuali risposte ritardate con DID eco diverso a un parametro univoco compatibile
            let paramsByHeaderAndCommand = Dictionary(grouping: candidatePool.filter {
                let svc = $0.serviceHex.uppercased()
                return $0.verificationLevel.isSelectableByDefault && svc != "CALC" && svc != "CAN11"
            }) {
                "\($0.canResponseHeader.uppercased())|\($0.requestHexCommand)"
            }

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
                    try await setTargetHeadersUnlocked(requestHeader: rep.canRequestHeader, responseHeader: expectedResp)
                    let useHint = useFrameCountOptimization && frameCountHintSupported
                    var wireCommand = useHint ? rep.optimizedELMCommand : rep.requestHexCommand
                    var raw = try await transport.sendCommand(wireCommand, timeoutSec: currentHostTimeoutSec)
                    if useHint && raw.trimmingCharacters(in: .whitespacesAndNewlines) == "?" {
                        frameCountHintSupported = false
                        wireCommand = rep.requestHexCommand
                        raw = try await transport.sendCommand(wireCommand, timeoutSec: currentHostTimeoutSec)
                    }
                    let attemptDate = Date()
                    let latencyMs = attemptDate.timeIntervalSince(t0) * 1000.0
                    let upperRaw = raw.uppercased()
                    await recordBusLatencyAndAdaptUnlocked(latencyMs: latencyMs, hadTimeoutOrNoData: upperRaw.contains("NO DATA"))

                    let msgs = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: rep.canResponseHeader)
                    let matchingHeaderMsg = msgs.first(where: {
                        rep.canResponseHeader.contains("*") || $0.canSourceHeader.uppercased() == rep.canResponseHeader.uppercased()
                    })
                    let selectedMsg = matchingHeaderMsg ?? msgs.first

                    for param in group.members {
                        let isDirectlyRequested = requestedIds.contains(param.id)
                        var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
                        if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                        health.totalRequests += 1
                        health.activeChannelCount = activeCount
                        let elapsed = max(0, attemptDate.timeIntervalSince(sessionStart))

                        guard let msg = selectedMsg else {
                            let st: ReadAttemptStatus = upperRaw.contains("NO DATA") ? .noData : .adapterError(detailIt: "Risposta vuota dall'adattatore")
                            health.recordFailedAttempt(status: st, rawHex: "", at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: "", status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }
                            continue
                        }

                        if msg.isTruncated {
                            let reason = msg.errorReasonIt ?? "Risposta ISO-TP troncata"
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: reason)
                            health.recordFailedAttempt(status: st, rawHex: msg.payloadHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: msg.payloadHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: msg.payloadHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }
                            continue
                        }

                        if let errReason = msg.errorReasonIt, msg.payload.isEmpty {
                            let st: ReadAttemptStatus = errReason.contains("NO DATA") ? .noData : .adapterError(detailIt: errReason)
                            health.recordFailedAttempt(status: st, rawHex: "", at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: "", status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }
                            continue
                        }

                        let effectiveSourceHeader = param.canResponseHeader.contains("*") ? nil : msg.canSourceHeader
                        switch ParameterDecoder.decode(payload: msg.payload, definition: param, sourceHeader: effectiveSourceHeader) {
                        case .valid(let val, let rawInt, let rawHex):
                            health.recordValidSample(value: val, rawHex: rawHex, rawInt: rawInt, at: attemptDate, latencyMs: latencyMs)
                            channelHealth[param.id] = health
                            latestValuesCache[param.id] = val
                            let sp = SamplePoint(
                                parameterId: param.id,
                                timestamp: attemptDate,
                                elapsedSec: elapsed,
                                value: val,
                                rawHex: rawHex,
                                rawInteger: rawInt,
                                requestedCommandHex: param.requestHexCommand,
                                sourceHeader: msg.canSourceHeader,
                                latencyMs: latencyMs,
                                freshness: .fresh,
                                attemptStatus: .valid
                            )
                            lastValidSamples[param.id] = sp
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, rawInteger: rawInt, decodedValue: val, status: .valid))
                                samples.append(sp)
                            }

                        case .unexpectedECU(let expHdr, let actHdr, let rawHex):
                            let st = ReadAttemptStatus.unexpectedECU(expectedHeader: expHdr, actualHeader: actHdr)
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: actHdr, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: actHdr, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }

                        case .unexpectedDID(let expPref, let actPref, let rawHex):
                            // Verifica se la risposta appartiene in modo univoco a un altro parametro noto della medesima centralina (es. 62 18 A5 -> 2218A5)
                            var routedParamId: String?
                            if let echoedCmd = Self.inferEchoedRequestCommand(from: msg.payload) {
                                let lookupKey = "\(msg.canSourceHeader.uppercased())|\(echoedCmd)"
                                if let targets = paramsByHeaderAndCommand[lookupKey], !targets.isEmpty {
                                    for targetDef in targets where msg.payload.count >= (targetDef.serviceHex == "22" ? 3 : 2) + targetDef.expectedByteCount {
                                        if case .valid(let rVal, let rInt, let rHex) = ParameterDecoder.decode(payload: msg.payload, definition: targetDef, sourceHeader: msg.canSourceHeader) {
                                            routedParamId = routedParamId ?? targetDef.id
                                            var rHealth = channelHealth[targetDef.id] ?? ChannelHealth(parameterId: targetDef.id)
                                            if rHealth.sessionStartDate == nil { rHealth.sessionStartDate = sessionStart }
                                            rHealth.recordValidSample(value: rVal, rawHex: rHex, rawInt: rInt, at: attemptDate, latencyMs: latencyMs)
                                            channelHealth[targetDef.id] = rHealth
                                            latestValuesCache[targetDef.id] = rVal
                                            let routedSample = SamplePoint(
                                                parameterId: targetDef.id,
                                                timestamp: attemptDate,
                                                elapsedSec: elapsed,
                                                value: rVal,
                                                rawHex: rHex,
                                                rawInteger: rInt,
                                                requestedCommandHex: param.requestHexCommand,
                                                sourceHeader: msg.canSourceHeader,
                                                latencyMs: latencyMs,
                                                freshness: .fresh,
                                                attemptStatus: .valid,
                                                attributedViaEchoedDID: true
                                            )
                                            lastValidSamples[targetDef.id] = routedSample
                                            samples.append(routedSample)
                                        }
                                    }
                                }
                            }

                            // Il parametro originariamente richiesto resta RIGOROSAMENTE INVARIATO in lastValidSamples/latestValuesCache
                            let st = ReadAttemptStatus.unexpectedDID(expectedPrefix: expPref, actualPrefix: actPref, routedToParameterId: routedParamId)
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }

                        case .truncated(let exp, let act, let rawHex):
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: "Payload troncato (\(act)B ricevuti su \(exp)B richiesti)")
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }

                        case .negativeResponse(let sid, let nrcHex, let desc):
                            let st = ReadAttemptStatus.negativeResponse(serviceHex: sid, nrcHex: nrcHex, descriptionIt: desc)
                            health.recordFailedAttempt(status: st, rawHex: msg.payloadHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: msg.payloadHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: msg.payloadHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }

                        case .sentinelUnavailable(let rawInt, let rawHex):
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: "Valore sentinella non disponibile (\(rawInt))")
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, rawInteger: rawInt, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, rawInteger: rawInt, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }

                        case .outOfRange(let val, let minV, let maxV, let rawHex):
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: String(format: "Fuori intervallo fisico (%.2f oltre %.0f..%.0f)", val, minV, maxV))
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            if isDirectlyRequested {
                                appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latencyMs, rawResponseText: raw, rawPayloadHex: rawHex, status: st))
                                samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                            }
                        }
                    }
                } catch {
                    let errDate = Date()
                    let latMs = errDate.timeIntervalSince(t0) * 1000.0
                    let elapsed = max(0, errDate.timeIntervalSince(sessionStart))
                    let st: ReadAttemptStatus
                    if case TransportError.timeout(_, let sec) = error {
                        await recordBusLatencyAndAdaptUnlocked(latencyMs: latMs, hadTimeoutOrNoData: true)
                        st = .timeout(timeoutSec: sec)
                    } else {
                        st = .adapterError(detailIt: error.localizedDescription)
                    }
                    for param in group.members {
                        let isDirectlyRequested = requestedIds.contains(param.id)
                        var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
                        if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                        health.totalRequests += 1
                        health.activeChannelCount = activeCount
                        health.recordFailedAttempt(status: st, rawHex: "", at: errDate)
                        channelHealth[param.id] = health
                        if isDirectlyRequested {
                            appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: errDate, elapsedSec: elapsed, latencyMs: latMs, rawResponseText: "", rawPayloadHex: "", status: st))
                            samples.append(SamplePoint(parameterId: param.id, timestamp: errDate, elapsedSec: elapsed, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, latencyMs: latMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                        }
                    }
                }
            }

            // Acquisizione passiva canali broadcast C1-CAN 11-bit (`0x4B2` pressione/temp. olio e `0x5AE` stato DPF/NSC)
            // Eseguita al ciclo 0, a ogni ciclo se sono selezionati solo canali broadcast, oppure ogni 3-4 cicli per non rallentare UDS.
            if !broadcastParams.isEmpty {
                let broadcastStride = scheduleMode == .dpfDedicated ? 4 : 3
                let shouldPollBroadcast = rawBusParams.isEmpty || cycleIndex == 0 || (cycleIndex % broadcastStride == 0)
                if shouldPollBroadcast {
                    let needs4B2 = broadcastParams.contains { $0.didOrPidHex.uppercased() == "04B2" }
                    let needs5AE = broadcastParams.contains { $0.didOrPidHex.uppercased() == "05AE" }
                    let capture = await readPassiveC1CANBroadcastUnlocked(include4B2: needs4B2, include5AE: needs5AE)
                    let attemptDate = Date()
                    let elapsed = max(0, attemptDate.timeIntervalSince(sessionStart))

                    for param in broadcastParams {
                        var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
                        if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                        health.totalRequests += 1
                        health.activeChannelCount = activeCount

                        let is4B2 = param.didOrPidHex.uppercased() == "04B2"
                        let payloadOpt = is4B2 ? capture.payload4B2 : capture.payload5AE
                        let rawText = is4B2 ? capture.raw4B2Text : capture.raw5AEText
                        let latMs = is4B2 ? capture.latency4B2Ms : capture.latency5AEMs

                        guard let payload = payloadOpt else {
                            let st = ReadAttemptStatus.noData
                            health.recordFailedAttempt(status: st, rawHex: "", at: attemptDate)
                            channelHealth[param.id] = health
                            appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latMs, rawResponseText: rawText, rawPayloadHex: "", status: st))
                            samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, sourceHeader: param.canResponseHeader, latencyMs: latMs, freshness: .missing(reasonIt: "Nessun frame broadcast \(param.canResponseHeader) intercettato (verificare quadro MAR / motore avviato)"), attemptStatus: st))
                            continue
                        }

                        switch ParameterDecoder.decode(payload: payload, definition: param, sourceHeader: param.canResponseHeader) {
                        case .valid(let val, let rawInt, let rawHex):
                            health.recordValidSample(value: val, rawHex: rawHex, rawInt: rawInt, at: attemptDate, latencyMs: latMs)
                            channelHealth[param.id] = health
                            latestValuesCache[param.id] = val
                            let sp = SamplePoint(
                                parameterId: param.id,
                                timestamp: attemptDate,
                                elapsedSec: elapsed,
                                value: val,
                                rawHex: rawHex,
                                rawInteger: rawInt,
                                requestedCommandHex: param.requestHexCommand,
                                sourceHeader: param.canResponseHeader,
                                latencyMs: latMs,
                                freshness: .fresh,
                                attemptStatus: .valid
                            )
                            lastValidSamples[param.id] = sp
                            appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latMs, rawResponseText: rawText, rawPayloadHex: rawHex, rawInteger: rawInt, decodedValue: val, status: .valid))
                            samples.append(sp)

                        case .outOfRange(let val, let minV, let maxV, let rawHex):
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: String(format: "Broadcast fuori intervallo (%.2f oltre %.0f..%.0f)", val, minV, maxV))
                            health.recordFailedAttempt(status: st, rawHex: rawHex, at: attemptDate)
                            channelHealth[param.id] = health
                            appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latMs, rawResponseText: rawText, rawPayloadHex: rawHex, status: st))
                            samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: param.canResponseHeader, latencyMs: latMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

                        default:
                            let st = ReadAttemptStatus.decodeFailed(reasonIt: "Frame broadcast \(param.canResponseHeader) incompleto")
                            health.recordFailedAttempt(status: st, rawHex: payload.map { String(format: "%02X", $0) }.joined(separator: " "), at: attemptDate)
                            channelHealth[param.id] = health
                            appendTrace(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: attemptDate, elapsedSec: elapsed, latencyMs: latMs, rawResponseText: rawText, rawPayloadHex: "", status: st))
                            samples.append(SamplePoint(parameterId: param.id, timestamp: attemptDate, elapsedSec: elapsed, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, sourceHeader: param.canResponseHeader, latencyMs: latMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                        }
                    }
                }
            }

            // Calcolo canali derivati a costo zero sul bus CAN
            for calcParam in calculatedParams {
                let now = Date()
                let elapsed = max(0, now.timeIntervalSince(sessionStart))
                var health = channelHealth[calcParam.id] ?? ChannelHealth(parameterId: calcParam.id)
                if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
                health.totalRequests += 1
                health.activeChannelCount = activeCount
                if let computed = AppCalculatedEvaluator.evaluate(definitionId: calcParam.id, valuesByParamId: latestValuesCache) {
                    health.recordValidSample(value: computed, rawHex: "CALC", rawInt: nil, at: now, latencyMs: 0)
                    channelHealth[calcParam.id] = health
                    latestValuesCache[calcParam.id] = computed
                    let sp = SamplePoint(parameterId: calcParam.id, timestamp: now, elapsedSec: elapsed, value: computed, rawHex: "CALC", requestedCommandHex: "CALC", latencyMs: 0, freshness: .fresh, attemptStatus: .valid)
                    lastValidSamples[calcParam.id] = sp
                    samples.append(sp)
                } else {
                    let st = ReadAttemptStatus.decodeFailed(reasonIt: "In attesa dei canali sorgente validi")
                    health.recordFailedAttempt(status: st, rawHex: "", at: now)
                    channelHealth[calcParam.id] = health
                }
            }

        return samples
    }

    public static func inferEchoedRequestCommand(from payload: [UInt8]) -> String? {
        if payload.count >= 3 && payload[0] == 0x62 {
            return String(format: "22%02X%02X", payload[1], payload[2])
        }
        if payload.count >= 2 && payload[0] == 0x41 {
            return String(format: "01%02X", payload[1])
        }
        return nil
    }

    public func sendRawUDS(
        requestHeader: String,
        responseHeader: String?,
        hexCommand: String,
        timeoutSec: TimeInterval = 2.0
    ) async throws -> [ReassembledISOTPMessage] {
        await acquireBusLock()
        defer { releaseBusLock() }
        try await setTargetHeadersUnlocked(requestHeader: requestHeader, responseHeader: responseHeader)
        let raw = try await transport.sendCommand(hexCommand, timeoutSec: timeoutSec)
        return ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: responseHeader ?? "18DAF110")
    }

    /// Ascolto passivo in SOLA LETTURA dei frame broadcast 11-bit su C1-CAN (Pin 6/14, 500 kbps):
    /// legge `0x4B2` (pressione e temperatura olio motore 2.2 JTDm) e `0x5AE` (stato rigenerazione DPF/NSC `0..7`),
    /// interrompendo lo stream `ATMA` tramite `captureMonitorStream` e ripristinando sempre `ATSP7` + `ATCAF1` + `ATS0` + `ATAR`.
    public func readPassiveC1CANBroadcastSnapshot() async -> C1CANBroadcastSnapshot {
        await acquireBusLock()
        defer { releaseBusLock() }
        return await readPassiveC1CANBroadcastUnlocked(include4B2: true, include5AE: true).snapshot
    }

    private struct PassiveBroadcastCaptureResult {
        let snapshot: C1CANBroadcastSnapshot
        let payload4B2: [UInt8]?
        let raw4B2Text: String
        let latency4B2Ms: Double
        let payload5AE: [UInt8]?
        let raw5AEText: String
        let latency5AEMs: Double
    }

    private func readPassiveC1CANBroadcastUnlocked(
        include4B2: Bool,
        include5AE: Bool
    ) async -> PassiveBroadcastCaptureResult {
        var oilPress: Double? = lastBroadcastSnapshot?.oilPressureBar
        var oilTemp: Double? = lastBroadcastSnapshot?.oilTemperatureC
        var oilMin: Bool? = lastBroadcastSnapshot?.oilMinWarningActive
        var oilOver: Bool? = lastBroadcastSnapshot?.oilOverfillWarningActive
        var raw4B2: String? = lastBroadcastSnapshot?.rawFrame04B2Hex
        var dpfDirty: Bool? = lastBroadcastSnapshot?.dpfDirtyLampActive
        var regenRaw: Int? = lastBroadcastSnapshot?.dpfRegenModeRaw
        var regenDesc: String? = lastBroadcastSnapshot?.dpfRegenModeDescriptionIt
        var raw5AE: String? = lastBroadcastSnapshot?.rawFrame05AEHex

        var payload4B2: [UInt8]?
        var raw4B2Text = ""
        var latency4B2Ms = 0.0
        var payload5AE: [UInt8]?
        var raw5AEText = ""
        var latency5AEMs = 0.0

        _ = try? await transport.sendCommand("ATSP6", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATCAF0", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATH1", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATS1", timeoutSec: 1.5)

        if include4B2, (try? await transport.sendCommand("ATCRA 4B2", timeoutSec: 1.5)) != nil {
            let t0 = Date()
            if let r = try? await transport.captureMonitorStream("ATMA", durationSec: 1.1, stopAfterValidLines: 1) {
                latency4B2Ms = Date().timeIntervalSince(t0) * 1000.0
                raw4B2Text = r
                if let msg = ISOTPReassembler.parseRawELMResponse(r, defaultHeader: "4B2").first(where: {
                    $0.canSourceHeader.uppercased() == "4B2" && $0.payload.count >= 4
                }) {
                    payload4B2 = msg.payload
                    raw4B2 = msg.payloadHex
                    if let dec = C1CANBroadcastDecoder.decode04B2(msg.payload) {
                        oilPress = dec.oilPressureBar
                        oilTemp = dec.oilTempC
                        oilMin = dec.minWarning
                        oilOver = dec.overfillWarning
                    }
                }
            }
        }

        if include5AE, (try? await transport.sendCommand("ATCRA 5AE", timeoutSec: 1.5)) != nil {
            let t0 = Date()
            if let r = try? await transport.captureMonitorStream("ATMA", durationSec: 1.4, stopAfterValidLines: 1) {
                latency5AEMs = Date().timeIntervalSince(t0) * 1000.0
                raw5AEText = r
                if let msg = ISOTPReassembler.parseRawELMResponse(r, defaultHeader: "5AE").first(where: {
                    $0.canSourceHeader.uppercased() == "5AE" && $0.payload.count >= 6
                }) {
                    payload5AE = msg.payload
                    raw5AE = msg.payloadHex
                    if let dec = C1CANBroadcastDecoder.decode05AE(msg.payload) {
                        dpfDirty = dec.dpfDirty
                        regenRaw = dec.modeRaw
                        regenDesc = dec.modeDescriptionIt
                    }
                }
            }
        }

        // Ripristina sempre rigorosamente la sessione UDS 29-bit a 500 kbps (esattamente 4 comandi: ATSP7 in suffix(4))
        _ = try? await transport.sendCommand("ATSP7", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATCAF1", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATS0", timeoutSec: 1.5)
        _ = try? await transport.sendCommand("ATAR", timeoutSec: 1.5)
        currentHeader = ""
        currentCRA = ""

        let snap = C1CANBroadcastSnapshot(
            capturedAt: Date(),
            oilPressureBar: oilPress,
            oilTemperatureC: oilTemp,
            oilMinWarningActive: oilMin,
            oilOverfillWarningActive: oilOver,
            rawFrame04B2Hex: raw4B2,
            dpfDirtyLampActive: dpfDirty,
            dpfRegenModeRaw: regenRaw,
            dpfRegenModeDescriptionIt: regenDesc,
            rawFrame05AEHex: raw5AE
        )
        lastBroadcastSnapshot = snap
        return PassiveBroadcastCaptureResult(
            snapshot: snap,
            payload4B2: payload4B2,
            raw4B2Text: raw4B2Text,
            latency4B2Ms: latency4B2Ms,
            payload5AE: payload5AE,
            raw5AEText: raw5AEText,
            latency5AEMs: latency5AEMs
        )
    }

    private func recordBusLatencyAndAdaptUnlocked(latencyMs: Double, hadTimeoutOrNoData: Bool) async {
        recentBusLatenciesMs.append(latencyMs)
        if recentBusLatenciesMs.count > 30 { recentBusLatenciesMs.removeFirst() }
        ewmaLatencyMs = ewmaLatencyMs == 0 ? latencyMs : (0.7 * ewmaLatencyMs + 0.3 * latencyMs)

        guard requestedTimingProfile == .autoAdaptive else { return }

        if latencyMs > 200.0 || hadTimeoutOrNoData {
            consecutiveSlowOrTimeoutCount += 1
        } else if latencyMs < 150.0 {
            consecutiveSlowOrTimeoutCount = max(0, consecutiveSlowOrTimeoutCount - 1)
        }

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

    private func setTargetHeadersUnlocked(requestHeader: String, responseHeader: String?) async throws {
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
                // `ATAR` è il comando standard ELM327 per ripristinare Automatic Receive (e rimuovere un precedente filtro ATCRA)
                _ = try await transport.sendCommand("ATAR", timeoutSec: 1.5)
            } else {
                _ = try await transport.sendCommand("ATCRA \(desiredCRA)", timeoutSec: 1.5)
            }
            currentCRA = desiredCRA
        }
    }

    private static func parseVoltageString(_ s: String) -> Double? {
        let filtered = s.filter { ("0"..."9").contains($0) || $0 == "." || $0 == "," }
            .replacingOccurrences(of: ",", with: ".")
        return Double(filtered)
    }
}
