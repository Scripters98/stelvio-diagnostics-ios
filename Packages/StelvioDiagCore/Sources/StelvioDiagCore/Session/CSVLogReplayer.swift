import Foundation

/// Riproduce in modo deterministico un log CSV (o una sequenza di righe grezze registrate su vettura)
/// attraverso l'intera catena: risposta grezza -> ISOTPReassembler -> verifica DID/ECU -> ChannelHealth -> DPFRegenMonitor -> Pagella.
public enum CSVLogReplayer {
    public struct RawLogEntry: Sendable, Equatable {
        public let elapsedSec: Double
        public let parameterId: String
        public let rawHex: String
        public let latencyMs: Double
        public let timestamp: Date?
        public let isStale: Bool

        public init(elapsedSec: Double, parameterId: String, rawHex: String, latencyMs: Double, timestamp: Date? = nil, isStale: Bool = false) {
            self.elapsedSec = elapsedSec
            self.parameterId = DPFDiagnosticSignals.currentParameterID(parameterId)
            self.rawHex = rawHex
            self.latencyMs = latencyMs
            self.timestamp = timestamp
            self.isStale = isStale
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
        public let postRegenCapture: DPFPostRegenCapture?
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
            let state = headerCols.firstIndex(of: "value_state").flatMap { cols.indices.contains($0) ? cols[$0] : nil }
            entries.append(RawLogEntry(elapsedSec: elapsed, parameterId: pid, rawHex: rawHex, latencyMs: lat,
                                       timestamp: timestamp(in: cols, header: headerCols), isStale: state == "PRECEDENTE_SCADUTO"))
        }
        return entries
    }

    private static func timestamp(in columns: [String], header: [String]) -> Date? {
        guard let index = header.firstIndex(of: "timestamp_utc"), columns.indices.contains(index) else { return nil }
        let text = columns[index]
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    /// Riproduce i valori numerici già presenti nella colonna `value` di un CSV (utile per verificare il comportamento della macchina a stati DPF su valori registrati come `0.5158%` a `122.46 °C`).
    public static func replayRecordedValuesFromCSV(
        _ csvText: String,
        baseDate: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> (finalSnapshot: DPFRegenSnapshot, events: [DPFRegenNotificationEvent]) {
        let lines = csvText.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true)
        var headerCols: [String] = []
        var samples: [String: SamplePoint] = [:]
        var monitor = DPFRegenMonitor()
        var events: [DPFRegenNotificationEvent] = []
        var lastDate = baseDate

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
            guard let elapsed = Double(cols[tIdx]), elapsed.isFinite else { continue }
            let date = timestamp(in: cols, header: headerCols) ?? baseDate.addingTimeInterval(elapsed)
            lastDate = date
            let id = DPFDiagnosticSignals.currentParameterID(cols[pIdx])
            let raw = headerCols.firstIndex(of: "raw_hex").flatMap { cols.indices.contains($0) ? cols[$0] : nil } ?? ""
            let state = headerCols.firstIndex(of: "value_state").flatMap { cols.indices.contains($0) ? cols[$0] : nil }
            let value: Double?
            if state == "PRECEDENTE_SCADUTO" || state == "DATO_ASSENTE" {
                value = nil
            } else if id == DPFDiagnosticSignals.payload18AA {
                value = DPFDiagnosticSignals.leadingWord18AA(rawHex: raw).map(Double.init)
            } else {
                value = Double(cols[vIdx])
            }
            samples[id] = SamplePoint(
                parameterId: id, timestamp: date, elapsedSec: elapsed, value: value, rawHex: raw,
                latencyMs: 0, freshness: value == nil ? .missing(reasonIt: "Lettura non valida nel CSV") : .fresh
            )
            let res = monitor.update(samplesByParamId: samples, at: date, sampledAt: date, maxAcquisitionGapSec: 120)
            if let ev = res.event {
                events.append(ev)
            }
        }
        let finalSnap = monitor.update(samplesByParamId: samples, at: lastDate, sampledAt: lastDate, maxAcquisitionGapSec: 120).snapshot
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
        let paramsByHeaderAndCommand = Dictionary(grouping: catalog.verifiedParameters.filter { $0.serviceHex.uppercased() != "CALC" }) {
            "\($0.canResponseHeader.uppercased())|\($0.requestHexCommand)"
        }

        var validatedSamples: [SamplePoint] = []
        var lastValidByParam: [String: SamplePoint] = [:]
        var latestValues: [String: Double] = [:]
        var lastAttemptByParam: [String: SamplePoint] = [:]
        var healthByParam: [String: ChannelHealth] = [:]
        var traces: [OBDRequestTrace] = []
        var dpfMonitor = DPFRegenMonitor()
        var regenEvents: [DPFRegenNotificationEvent] = []

        for entry in entries {
            let ts = entry.timestamp ?? baseDate.addingTimeInterval(entry.elapsedSec)
            if entry.parameterId == OilPressureCAN.parameterId {
                let sample = OilPressureCAN.sample(
                    rawHex: entry.rawHex, timestamp: ts, elapsedSec: entry.elapsedSec,
                    latencyMs: entry.latencyMs, isStale: entry.isStale
                )
                validatedSamples.append(sample)
                if sample.value != nil { lastValidByParam[sample.parameterId] = sample }
                continue
            }
            guard let param = paramsById[entry.parameterId] else { continue }
            let firstNewSample = validatedSamples.count
            defer {
                let recorded = validatedSamples[firstNewSample...]
                for sample in recorded { lastAttemptByParam[sample.parameterId] = sample }
                if !recorded.contains(where: { $0.parameterId == param.id }) {
                    lastAttemptByParam.removeValue(forKey: param.id)
                }
                let result = dpfMonitor.update(samplesByParamId: lastAttemptByParam, at: ts, sampledAt: ts, maxAcquisitionGapSec: 60)
                if let event = result.event { regenEvents.append(event) }
            }


            if entry.isStale {
                validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: entry.rawHex, latencyMs: entry.latencyMs, freshness: .missing(reasonIt: "Campione storico scaduto")))
                continue
            }

            if param.serviceHex.uppercased() == "CALC" {
                var h = healthByParam[param.id] ?? ChannelHealth(parameterId: param.id)
                if h.sessionStartDate == nil { h.sessionStartDate = baseDate }
                h.totalRequests += 1
                let power = param.id == "calc_power_cv"
                    ? AppCalculatedEvaluator.estimatePower(samplesByParamId: lastAttemptByParam, at: ts) : nil
                let value = param.id == "calc_power_cv"
                    ? power?.value : AppCalculatedEvaluator.evaluate(definitionId: param.id, valuesByParamId: latestValues)
                if let computed = value {
                    h.recordValidSample(value: computed, rawHex: "CALC", rawInt: nil, at: ts, latencyMs: 0)
                    healthByParam[param.id] = h
                    latestValues[param.id] = computed
                    let sp = SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: computed, rawHex: "CALC", requestedCommandHex: "CALC", latencyMs: 0, freshness: .fresh, attemptStatus: .valid, comparisonContext: power?.context)
                    lastValidByParam[param.id] = sp
                    validatedSamples.append(sp)
                } else {
                    let st = ReadAttemptStatus.decodeFailed(reasonIt: "Canali sorgente non disponibili")
                    h.recordFailedAttempt(status: st, rawHex: "", at: ts)
                    healthByParam[param.id] = h
                    validatedSamples.append(SamplePoint(parameterId: param.id, timestamp: ts, elapsedSec: entry.elapsedSec, value: nil, rawHex: "CALC", requestedCommandHex: "CALC", latencyMs: 0, freshness: .missing(reasonIt: st.explanationIt), attemptStatus: st, comparisonContext: power?.context))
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

        }

        let endTs = entries.last.map { $0.timestamp ?? baseDate.addingTimeInterval($0.elapsedSec) } ?? baseDate
        let finalSnap = dpfMonitor.update(samplesByParamId: lastAttemptByParam, at: endTs, sampledAt: endTs, maxAcquisitionGapSec: 60).snapshot
        let pairs = PairedSignalEvaluator.evaluateAll(samplesByParamId: lastAttemptByParam, at: endTs)
        let health = VehicleHealthEvaluator.evaluate(
            latestValues: latestValues,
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
            postRegenCapture: dpfMonitor.postRegenCapture,
            pairedComparisons: pairs
        )
    }
}
