import Foundation

/// Riproduce in modo deterministico un log CSV (o una sequenza di righe grezze registrate su vettura)
/// attraverso l'intera catena: risposta grezza -> ISOTPReassembler -> verifica DID/ECU -> ChannelHealth -> DPFRegenMonitor -> Pagella.
public enum CSVLogReplayer {
    public struct RawLogEntry: Sendable, Equatable {
        public let elapsedSec: Double
        public let parameterId: String
        public let rawHex: String
        public let latencyMs: Double

        public init(elapsedSec: Double, parameterId: String, rawHex: String, latencyMs: Double) {
            self.elapsedSec = elapsedSec
            self.parameterId = parameterId
            self.rawHex = rawHex
            self.latencyMs = latencyMs
        }
    }

    public struct ReplayValidationReport: Sendable {
        public let validatedSamples: [SamplePoint]
        public let lastValidSamplesByParam: [String: SamplePoint]
        public let channelHealthByParam: [String: ChannelHealth]
        public let traces: [OBDRequestTrace]
        public let finalDPFSnapshot: DPFRegenSnapshot
        public let regenEvents: [DPFRegenNotificationEvent]
        public let healthReport: VehicleHealthReport
        public let pairedComparisons: [PairedSignalComparison]
    }

    /// Effettua il parsing delle righe di un CSV esportato da Stelvio Diagnostica (sia formato v1 sia formato esteso v1.2).
    public static func parseCSVEntries(_ csvText: String) -> [RawLogEntry] {
        var entries: [RawLogEntry] = []
        let lines = csvText.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        var headerCols: [String] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if headerCols.isEmpty {
                headerCols = cols.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard let tIdx = headerCols.firstIndex(of: "elapsed_sec"),
                  let pIdx = headerCols.firstIndex(of: "parameter_id"),
                  let rIdx = headerCols.firstIndex(of: "raw_hex"),
                  let lIdx = headerCols.firstIndex(of: "latency_ms"),
                  cols.count > max(max(tIdx, pIdx), max(rIdx, lIdx)) else {
                continue
            }
            let elapsed = Double(cols[tIdx]) ?? 0
            let pid = cols[pIdx]
            let rawHex = cols[rIdx]
            let lat = Double(cols[lIdx]) ?? 0
            entries.append(RawLogEntry(elapsedSec: elapsed, parameterId: pid, rawHex: rawHex, latencyMs: lat))
        }
        return entries
    }

    /// Riproduce i valori numerici già presenti nella colonna `value` di un CSV (utile per verificare il comportamento della macchina a stati DPF su valori registrati come `0.5158%` a `122.46 °C`).
    public static func replayRecordedValuesFromCSV(
        _ csvText: String,
        baseDate: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> (finalSnapshot: DPFRegenSnapshot, events: [DPFRegenNotificationEvent]) {
        let lines = csvText.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        var headerCols: [String] = []
        var latestValues: [String: Double] = [:]
        var monitor = DPFRegenMonitor()
        var events: [DPFRegenNotificationEvent] = []
        var lastElapsed: Double = 0

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if headerCols.isEmpty {
                headerCols = cols.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            guard let tIdx = headerCols.firstIndex(of: "elapsed_sec"),
                  let pIdx = headerCols.firstIndex(of: "parameter_id"),
                  let vIdx = headerCols.firstIndex(of: "value"),
                  cols.count > max(tIdx, max(pIdx, vIdx)) else {
                continue
            }
            guard let val = Double(cols[vIdx]), let elapsed = Double(cols[tIdx]) else { continue }
            lastElapsed = elapsed
            latestValues[cols[pIdx]] = val
            let res = monitor.update(values: latestValues, at: baseDate.addingTimeInterval(elapsed), maxAcquisitionGapSec: 120.0)
            if let ev = res.event {
                events.append(ev)
            }
        }
        let finalSnap = monitor.update(values: latestValues, at: baseDate.addingTimeInterval(lastElapsed), maxAcquisitionGapSec: 120.0).snapshot
        return (finalSnap, events)
    }

    public static func replayEntries(
        _ entries: [RawLogEntry],
        catalog: DiagnosticCatalogBundle,
        baseDate: Date = Date(timeIntervalSince1970: 1_700_000_000),
        dtcs: [DTCRecord] = [],
        ecuStates: [ECUCommunicationState] = []
    ) -> ReplayValidationReport {
        let paramsById = Dictionary(uniqueKeysWithValues: catalog.parameters.map { ($0.id, $0) })
        let paramsByHeaderAndCommand = Dictionary(grouping: catalog.verifiedParameters.filter {
            let svc = $0.serviceHex.uppercased()
            return svc != "CALC" && svc != "CAN11"
        }) {
            "\($0.canResponseHeader.uppercased())|\($0.requestHexCommand)"
        }

        var validatedSamples: [SamplePoint] = []
        var lastValidByParam: [String: SamplePoint] = [:]
        var latestValues: [String: Double] = [:]
        var koeoValues: [String: Double] = [:]
        var healthByParam: [String: ChannelHealth] = [:]
        var traces: [OBDRequestTrace] = []
        var dpfMonitor = DPFRegenMonitor()
        var regenEvents: [DPFRegenNotificationEvent] = []

        for entry in entries {
            guard let param = paramsById[entry.parameterId] else { continue }
            let ts = baseDate.addingTimeInterval(entry.elapsedSec)

            if param.serviceHex.uppercased() == "CALC" {
                var h = healthByParam[param.id] ?? ChannelHealth(parameterId: param.id)
                if h.sessionStartDate == nil { h.sessionStartDate = baseDate }
                h.totalRequests += 1
                if let computed = AppCalculatedEvaluator.evaluate(definitionId: param.id, valuesByParamId: latestValues) {
                    h.recordValidSample(value: computed, rawHex: "CALC", rawInt: nil, at: ts, latencyMs: 0)
                    healthByParam[param.id] = h
                    latestValues[param.id] = computed
                    let sp = SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: computed, rawHex: "CALC", requestedCommandHex: "CALC", latencyMs: 0, freshness: .fresh, attemptStatus: .valid)
                    lastValidByParam[param.id] = sp
                    validatedSamples.append(sp)
                } else {
                    let st = ReadAttemptStatus.decodeFailed(reasonIt: "Canali sorgente non disponibili")
                    h.recordFailedAttempt(status: st, rawHex: "", at: ts)
                    healthByParam[param.id] = h
                }
                continue
            }

            var h = healthByParam[param.id] ?? ChannelHealth(parameterId: param.id)
            if h.sessionStartDate == nil { h.sessionStartDate = baseDate }
            h.totalRequests += 1

            let trimmedRaw = entry.rawHex.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedRaw.isEmpty {
                let st: ReadAttemptStatus = entry.latencyMs >= 580.0 ? .noData : .timeout(timeoutSec: max(0.3, entry.latencyMs / 1000.0))
                h.recordFailedAttempt(status: st, rawHex: "", at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: "", rawPayloadHex: "", status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: "", requestedCommandHex: param.requestHexCommand, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                continue
            }

            let msgs = ISOTPReassembler.parseRawELMResponse(trimmedRaw, defaultHeader: param.canResponseHeader)
            guard let msg = msgs.first else {
                let st = ReadAttemptStatus.decodeFailed(reasonIt: "Impossibile interpretare il payload esadecimale")
                h.recordFailedAttempt(status: st, rawHex: trimmedRaw, at: ts)
                healthByParam[param.id] = h
                continue
            }

            if msg.isTruncated {
                let st = ReadAttemptStatus.decodeFailed(reasonIt: msg.errorReasonIt ?? "Frame CAN troncato")
                h.recordFailedAttempt(status: st, rawHex: msg.payloadHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: msg.payloadHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: msg.payloadHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
                continue
            }

            let srcHdr = param.canResponseHeader.contains("*") ? nil : msg.canSourceHeader
            switch ParameterDecoder.decode(payload: msg.payload, definition: param, sourceHeader: srcHdr) {
            case .valid(let val, let rawInt, let rawHex):
                h.recordValidSample(value: val, rawHex: rawHex, rawInt: rawInt, at: ts, latencyMs: entry.latencyMs)
                healthByParam[param.id] = h
                latestValues[param.id] = val
                if (latestValues["ecm_rpm"] ?? latestValues["obd_rpm_010c"] ?? 800) < 50 {
                    koeoValues[param.id] = val
                }
                let sp = SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: val, rawHex: rawHex, rawInteger: rawInt, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .fresh, attemptStatus: .valid)
                lastValidByParam[param.id] = sp
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, rawInteger: rawInt, decodedValue: val, status: .valid))
                validatedSamples.append(sp)

            case .unexpectedDID(let expPref, let actPref, let rawHex):
                var routedId: String?
                if let echoedCmd = ELM327SessionDriver.inferEchoedRequestCommand(from: msg.payload) {
                    let key = "\(msg.canSourceHeader.uppercased())|\(echoedCmd)"
                    if let targets = paramsByHeaderAndCommand[key] {
                        for targetDef in targets where msg.payload.count >= (targetDef.serviceHex == "22" ? 3 : 2) + targetDef.expectedByteCount {
                            if case .valid(let rVal, let rInt, let rHex) = ParameterDecoder.decode(payload: msg.payload, definition: targetDef, sourceHeader: msg.canSourceHeader) {
                                routedId = routedId ?? targetDef.id
                                var rh = healthByParam[targetDef.id] ?? ChannelHealth(parameterId: targetDef.id)
                                if rh.sessionStartDate == nil { rh.sessionStartDate = baseDate }
                                rh.recordValidSample(value: rVal, rawHex: rHex, rawInt: rInt, at: ts, latencyMs: entry.latencyMs)
                                healthByParam[targetDef.id] = rh
                                latestValues[targetDef.id] = rVal
                                let routedSp = SamplePoint(parameterId: targetDef.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: rVal, rawHex: rHex, rawInteger: rInt, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .fresh, attemptStatus: .valid, attributedViaEchoedDID: true)
                                lastValidByParam[targetDef.id] = routedSp
                                validatedSamples.append(routedSp)
                            }
                        }
                    }
                }
                let st = ReadAttemptStatus.unexpectedDID(expectedPrefix: expPref, actualPrefix: actPref, routedToParameterId: routedId)
                h.recordFailedAttempt(status: st, rawHex: rawHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

            case .unexpectedECU(let expH, let actH, let rawHex):
                let st = ReadAttemptStatus.unexpectedECU(expectedHeader: expH, actualHeader: actH)
                h.recordFailedAttempt(status: st, rawHex: rawHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: actH, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: actH, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

            case .negativeResponse(let sid, let nrcHex, let desc):
                let st = ReadAttemptStatus.negativeResponse(serviceHex: sid, nrcHex: nrcHex, descriptionIt: desc)
                h.recordFailedAttempt(status: st, rawHex: msg.payloadHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: msg.payloadHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: msg.payloadHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

            case .truncated(let exp, let act, let rawHex):
                let st = ReadAttemptStatus.decodeFailed(reasonIt: "Payload troncato (\(act)B/\(exp)B)")
                h.recordFailedAttempt(status: st, rawHex: rawHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

            case .sentinelUnavailable(let rInt, let rawHex):
                let st = ReadAttemptStatus.decodeFailed(reasonIt: "Sentinella (\(rInt))")
                h.recordFailedAttempt(status: st, rawHex: rawHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, rawInteger: rInt, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: rawHex, rawInteger: rInt, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))

            case .outOfRange(let val, let minV, let maxV, let rawHex):
                let st = ReadAttemptStatus.decodeFailed(reasonIt: String(format: "Fuori scala (%.2f oltre %.0f..%.0f)", val, minV, maxV))
                h.recordFailedAttempt(status: st, rawHex: rawHex, at: ts)
                healthByParam[param.id] = h
                traces.append(OBDRequestTrace(parameterId: param.id, ecu: param.ecu, canRequestHeader: param.canRequestHeader, expectedResponseHeader: param.canResponseHeader, actualResponseHeader: msg.canSourceHeader, requestedCommandHex: param.requestHexCommand, timestamp: ts, elapsedSec: entry.elapsedSec, latencyMs: entry.latencyMs, rawResponseText: trimmedRaw, rawPayloadHex: rawHex, status: st))
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: rawHex, requestedCommandHex: param.requestHexCommand, sourceHeader: msg.canSourceHeader, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st))
            }

            let dpfRes = dpfMonitor.update(values: latestValues, at: ts, maxAcquisitionGapSec: 60.0)
            if let ev = dpfRes.event {
                regenEvents.append(ev)
            }
        }

        let endTs = baseDate.addingTimeInterval(entries.last?.elapsedSec ?? 0)
        let finalSnap = dpfMonitor.update(values: latestValues, at: endTs, maxAcquisitionGapSec: 60.0).snapshot
        let pairs = PairedSignalEvaluator.evaluateAll(samplesByParamId: lastValidByParam)
        let health = VehicleHealthEvaluator.evaluate(
            latestValues: latestValues,
            koeoValues: koeoValues,
            dtcs: dtcs,
            ecuStates: ecuStates,
            pairedComparisons: pairs
        )
        return ReplayValidationReport(
            validatedSamples: validatedSamples,
            lastValidSamplesByParam: lastValidByParam,
            channelHealthByParam: healthByParam,
            traces: traces,
            finalDPFSnapshot: finalSnap,
            regenEvents: regenEvents,
            healthReport: health,
            pairedComparisons: pairs
        )
    }
}
