import Foundation

/// Driver diagnostico sopra `DiagnosticTransportProtocol`: gestisce init ELM327, headers CAN 29-bit FCA, probing ECU, DTC e polling parametri con metriche reali.
public actor ELM327SessionDriver {
    private let transport: DiagnosticTransportProtocol
    private var currentHeader: String = ""
    private var currentCRA: String = ""

    public private(set) var interpreterState: ELMInterpreterState = .uninitialized
    public private(set) var supportedStandardPIDs: Set<String> = []
    public private(set) var channelHealth: [String: ChannelHealth] = [:]

    public init(transport: DiagnosticTransportProtocol) {
        self.transport = transport
    }

    /// Inizializza ELM327 per Alfa Romeo Stelvio (ATSP7 = ISO 15765-4 CAN 29-bit 500 kbps).
    public func initializeELM() async throws -> ELMInterpreterState {
        interpreterState = .resetting
        let atzResp = try await transport.sendCommand("ATZ", timeoutSec: 3.0)
        let elmVer = atzResp.replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)

        let initSteps = ["ATE0", "ATL0", "ATS0", "ATH1", "ATCAF1", "ATSP7", "ATST64"]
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

    private func readASCIIUDS(did: String) async -> String? {
        guard let raw = try? await transport.sendCommand("22\(did)", timeoutSec: 1.5),
              let msg = ISOTPReassembler.parseRawELMResponse(raw).first(where: { $0.payload.count > 3 && $0.payload[0] == 0x62 }) else {
            return nil
        }
        let asciiBytes = msg.payload.dropFirst(3).filter { $0 >= 0x20 && $0 <= 0x7E }
        let s = String(bytes: asciiBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty ?? true) ? nil : s
    }

    /// Legge i DTC UDS (`$19 02 AF`) e OBD (`$03`, `$07`) con relativo Freeze Frame (`$02`) se presente.
    public func readDTCs(catalog: [DTCCatalogEntry]) async throws -> [DTCRecord] {
        var collected: [DTCRecord] = []
        try await setTargetHeaders(requestHeader: "18DA10F1", responseHeader: "18DAF110")

        if let rawUDS = try? await transport.sendCommand("1902AF", timeoutSec: 2.5) {
            for msg in ISOTPReassembler.parseRawELMResponse(rawUDS) {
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
        return collected
    }

    /// Acquisisce un ciclo di campioni sui parametri selezionati e aggiorna latenza, Hz effettivi e campioni persi.
    public func pollParameters(
        _ params: [ParameterDefinition],
        sessionStart: Date,
        totalChannelCount: Int? = nil
    ) async -> [SamplePoint] {
        var samples: [SamplePoint] = []
        let nowGlobal = Date()

        for param in params {
            var health = channelHealth[param.id] ?? ChannelHealth(parameterId: param.id)
            if health.sessionStartDate == nil { health.sessionStartDate = sessionStart }
            health.totalRequests += 1
            health.activeChannelCount = totalChannelCount ?? params.count

            let t0 = Date()
            do {
                let expectedResp = param.canResponseHeader.contains("*") ? nil : param.canResponseHeader
                try await setTargetHeaders(requestHeader: param.canRequestHeader, responseHeader: expectedResp)
                let raw = try await transport.sendCommand(param.requestHexCommand, timeoutSec: 1.5)
                let latencyMs = Date().timeIntervalSince(t0) * 1000.0
                let msgs = ISOTPReassembler.parseRawELMResponse(raw, defaultHeader: param.canResponseHeader)

                guard let msg = msgs.first(where: { $0.canSourceHeader == param.canResponseHeader || msgs.count == 1 }) ?? msgs.first else {
                    health.droppedSamples += 1
                    health.lastErrorIt = "Nessuna risposta ricevuta"
                    channelHealth[param.id] = health
                    samples.append(SamplePoint(parameterId: param.id, elapsedSec: Date().timeIntervalSince(sessionStart), value: nil, rawHex: "", latencyMs: latencyMs, freshness: .missing(reasonIt: "Nessuna risposta")))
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
                    health.validResponses += 1
                    health.lastSampleDate = Date()
                    health.lastErrorIt = nil
                    health.recentLatenciesMs.append(latencyMs)
                    if health.recentLatenciesMs.count > 40 { health.recentLatenciesMs.removeFirst() }
                    channelHealth[param.id] = health
                    samples.append(SamplePoint(parameterId: param.id, timestamp: health.lastSampleDate!, elapsedSec: health.lastSampleDate!.timeIntervalSince(sessionStart), value: val, rawHex: rawHex, latencyMs: latencyMs, freshness: .fresh))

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
            } catch {
                let latMs = Date().timeIntervalSince(t0) * 1000.0
                health.droppedSamples += 1
                health.lastErrorIt = error.localizedDescription
                channelHealth[param.id] = health
                samples.append(SamplePoint(parameterId: param.id, elapsedSec: nowGlobal.timeIntervalSince(sessionStart), value: nil, rawHex: "", latencyMs: latMs, freshness: .missing(reasonIt: error.localizedDescription)))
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
