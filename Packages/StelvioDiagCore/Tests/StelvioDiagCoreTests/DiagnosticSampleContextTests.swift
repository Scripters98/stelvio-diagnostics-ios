import XCTest
@testable import StelvioDiagCore

final class DiagnosticSampleContextTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func sample(_ id: String, _ value: Double, at elapsed: Double, rawHex: String = "") -> SamplePoint {
        SamplePoint(
            parameterId: id, timestamp: start.addingTimeInterval(elapsed), elapsedSec: elapsed,
            value: value, rawHex: rawHex, latencyMs: 0, freshness: .fresh, attemptStatus: .valid
        )
    }

    func testVoltageDropRequiresRecentReadingsAndVerifiedEngineState() throws {
        let spec = try XCTUnwrap(PairedSignalEvaluator.standardPairs.first { $0.id == "ibs_ecm_voltage" })
        var samples = [
            spec.targetId: sample(spec.targetId, 14.3, at: 0),
            spec.measuredId: sample(spec.measuredId, 12.2, at: 10),
            "ecm_rpm": sample("ecm_rpm", 1700, at: 10)
        ]
        let now = start.addingTimeInterval(10)
        let skewed = PairedSignalEvaluator.evaluatePair(spec: spec, samplesByParamId: samples, at: now)
        XCTAssertEqual(skewed.status, .excessiveSkew)
        XCTAssertNil(skewed.verifiedDeviation)
        XCTAssertEqual(skewed.context?.samples.first?.timestamp, start)
        XCTAssertEqual(skewed.context?.samples.first?.ageSeconds, 10)

        let report = VehicleHealthEvaluator.evaluate(
            latestValues: [spec.targetId: 14.3, spec.measuredId: 12.2], dtcs: [], ecuStates: [], pairedComparisons: [skewed]
        )
        XCTAssertEqual(report.subsystems.first { $0.id == "health_battery" }?.scoreImpact, 0)

        samples[spec.targetId] = sample(spec.targetId, 14.3, at: 9.8)
        let aligned = PairedSignalEvaluator.evaluatePair(spec: spec, samplesByParamId: samples, at: now)
        XCTAssertEqual(try XCTUnwrap(aligned.verifiedDeviation), -2.10, accuracy: 0.001)
        XCTAssertEqual(aligned.context?.engine.state, .running)
        XCTAssertEqual(
            PairedSignalEvaluator.evaluatePair(spec: spec, samplesByParamId: samples, at: now.addingTimeInterval(6)).status,
            .staleSamples
        )

        samples["obd_rpm_010c"] = sample("obd_rpm_010c", 0, at: 10)
        let contradictory = PairedSignalEvaluator.evaluatePair(spec: spec, samplesByParamId: samples, at: now)
        XCTAssertEqual(contradictory.status, .unverifiedEngine)
        XCTAssertNil(contradictory.verifiedDeviation)
    }

    func testPowerUsesCoherentRPMFromOBDInsteadOfAnOldECMZero() throws {
        let now = start.addingTimeInterval(10)
        var samples = [
            "tcm_torque_nm": sample("tcm_torque_nm", 100, at: 9.8),
            "ecm_rpm": sample("ecm_rpm", 0, at: 0),
            "obd_rpm_010c": sample("obd_rpm_010c", 1750, at: 10)
        ]
        let running = AppCalculatedEvaluator.estimatePower(samplesByParamId: samples, at: now)
        XCTAssertEqual(running.context.engine.rpm, 1750)
        XCTAssertEqual(try XCTUnwrap(running.value), 24.916, accuracy: 0.01)

        samples["ecm_rpm"] = sample("ecm_rpm", 0, at: 9.9)
        let contradictory = AppCalculatedEvaluator.estimatePower(samplesByParamId: samples, at: now)
        XCTAssertNil(contradictory.value)
        XCTAssertEqual(contradictory.context.engine.state, .unverified)

        samples["obd_rpm_010c"] = sample("obd_rpm_010c", 0, at: 10)
        let stopped = AppCalculatedEvaluator.estimatePower(samplesByParamId: samples, at: now)
        XCTAssertEqual(stopped.value, 0)
        XCTAssertEqual(stopped.context.engine.state, .stopped)
    }

    func testGuidedKOEORejectsPressureZeroWhenOBDReportsRunning() async throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let template = try XCTUnwrap(catalog.replaySessions.first)
        let params = Dictionary(uniqueKeysWithValues: catalog.parameters.map { ($0.id, $0) })
        let transport = ReplayTransport(template: template)
        _ = try await transport.connect(adapterId: "KOEO")
        let driver = ELM327SessionDriver(transport: transport)
        _ = try await driver.initializeELM()
        await transport.setFaultRules([
            .rawOverride(prefix: "221000", rawText: "18DAF110 62 10 00 00 00>"),
            .rawOverride(prefix: "010C", rawText: "18DAF110 41 0C 1B 58>"),
            .rawOverride(prefix: "2218E2", rawText: "18DAF110 62 18 E2 80 00>")
        ])
        let dp = try XCTUnwrap(params["ecm_dpf_diff_pressure"])
        let ecm = try XCTUnwrap(params["ecm_rpm"])
        let obd = try XCTUnwrap(params["obd_rpm_010c"])
        let blocked = await driver.recordGuidedKOEODPFZero(dpDefinition: dp, rpmDefinition: ecm, obdRPMDefinition: obd)
        guard case .blocked(let reason) = blocked else { return XCTFail("KOEO certificato con RPM in conflitto") }
        XCTAssertTrue(reason.contains("1750"))

        await transport.setFaultRules([
            .rawOverride(prefix: "221000", rawText: "18DAF110 62 10 00 00 00>"),
            .rawOverride(prefix: "010C", rawText: "NO DATA>"),
            .rawOverride(prefix: "2218E2", rawText: "18DAF110 62 18 E2 80 00>")
        ])
        let missingRPM = await driver.recordGuidedKOEODPFZero(dpDefinition: dp, rpmDefinition: ecm, obdRPMDefinition: obd)
        guard case .blocked = missingRPM else { return XCTFail("KOEO certificato senza 010C") }

        await transport.setFaultRules([
            .rawOverride(prefix: "221000", rawText: "18DAF110 62 10 00 00 00>"),
            .rawOverride(prefix: "010C", rawText: "18DAF110 41 0C 00 00>"),
            .rawOverride(prefix: "2218E2", rawText: "18DAF110 62 18 E2 80 00>")
        ])
        let recorded = await driver.recordGuidedKOEODPFZero(dpDefinition: dp, rpmDefinition: ecm, obdRPMDefinition: obd, sampleCount: 1)
        guard case .recorded(let zero) = recorded else { return XCTFail("Manca lo zero KOEO verificato") }
        XCTAssertTrue(zero.hasVerifiedEngineOff)
        XCTAssertEqual(zero.offsetMbar, 0)
        let context = try XCTUnwrap(zero.observations?.first)
        let pressure = try XCTUnwrap(context.samples.first)
        let obdSamples = context.engine.rpmSamples.filter { $0.parameterId == "obd_rpm_010c" }
        XCTAssertEqual(obdSamples.count, 2)
        XCTAssertLessThanOrEqual(try XCTUnwrap(obdSamples.first).timestamp, pressure.timestamp)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(obdSamples.last).timestamp, pressure.timestamp)
    }

    func testDedicatedDPFPollsSAERPMOnFastCycles() async throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let template = try XCTUnwrap(catalog.replaySessions.first)
        let ids = ["ecm_rpm", "obd_rpm_010c", "ecm_dpf_diff_pressure", DPFDiagnosticSignals.payload18AA]
        let selected = catalog.parameters.filter { ids.contains($0.id) }
        let transport = ReplayTransport(template: template)
        _ = try await transport.connect(adapterId: "DPF")
        let driver = ELM327SessionDriver(transport: transport)
        _ = try await driver.initializeELM()
        let samples = await driver.pollParameters(
            selected, sessionStart: start, cycleIndex: 1, scheduleMode: .dpfDedicated
        )
        XCTAssertTrue(samples.contains { $0.parameterId == "obd_rpm_010c" })
        XCTAssertFalse(samples.contains { $0.parameterId == DPFDiagnosticSignals.payload18AA })
    }

    func testTripBatchesCoverEveryCompatibleChannelAndKeepSharedRequestsTogether() throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let variant = "stelvio-949-22jtdm-210-e6b-g142"
        let batches = catalog.tripRecordingBatches(variantID: variant)
        let expected = catalog.verifiedParameters.filter {
            $0.applicableVariants.isEmpty || $0.applicableVariants.contains(variant)
        }
        XCTAssertGreaterThan(batches.count, 1)
        XCTAssertEqual(batches.flatMap { $0 }.map(\.id).sorted(), expected.map(\.id).sorted())
        XCTAssertEqual(batches.filter { $0.contains { $0.requestHexCommand == "221005" } }.count, 1)
    }

    func testTripArchiveAndCSVPreserveTimestampPrecisionAndSource() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000.125)
        let point = SamplePoint(
            parameterId: "obd_rpm_010c", timestamp: date, elapsedSec: 0.125, value: 800,
            rawHex: "41 0C 0C 80", sourceHeader: "18DAF110", latencyMs: 16, freshness: .fresh
        )
        let session = RecordedSession(
            titleIt: "Tragitto", createdAt: date, isExampleReplay: false, vehicleModel: "Stelvio",
            variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "", adapterName: "",
            ecuIdentities: [], dtcs: [], samples: [point]
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LocalSessionStore(directoryURL: url)
        _ = try await store.save(session)
        let loaded = try await store.loadAll()
        let restored = try XCTUnwrap(loaded.first?.samples.first)
        XCTAssertEqual(restored.timestamp, date)
        let csv = ReportExporter.exportCSV(session: try XCTUnwrap(loaded.first), parametersById: [:])
        XCTAssertTrue(csv.contains("2023-11-14T22:13:20.125Z,18DAF110"))
    }

    func testUnfilteredCANWindowExportsRawTrafficAndRestoresUDS() async throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let transport = ReplayTransport(template: try XCTUnwrap(catalog.replaySessions.first))
        _ = try await transport.connect(adapterId: "CAN")
        let driver = ELM327SessionDriver(transport: transport)
        let raw = "4B2 00 32 1E 80 00 00 00 00\r5AE 00 00 00 00 00 08 00 00\r"
        await transport.setFaultRules([.rawOverride(prefix: "ATMA", rawText: raw)])
        let capture = try await driver.captureUnfilteredC1CAN()
        XCTAssertTrue(capture.contains(raw))
        XCTAssertTrue(capture.contains("Inizio UTC"))
        XCTAssertTrue(capture.contains("Fine UTC"))
        let commands = await transport.sentCommandsHistory
        XCTAssertEqual(commands, ["ATSP6", "ATCAF0", "ATH1", "ATAR", "ATMA", "X", "ATSP7", "ATCAF1", "ATAR"])
    }

    func testOilPressureCaptureKeepsZeroDistinctFromMissingAndExportsCANSource() async throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let template = try XCTUnwrap(catalog.replaySessions.first)
        let rpm = try XCTUnwrap(catalog.parameters.first { $0.id == "obd_rpm_010c" })
        let transport = ReplayTransport(template: template)
        _ = try await transport.connect(adapterId: "OIL")
        let driver = ELM327SessionDriver(transport: transport)
        _ = try await driver.initializeELM()
        let payload = "06 32 1E 80 00 00 00 00"
        await transport.setFaultRules([
            .rawOverride(prefix: "ATMA", rawText: "4B2 8 \(payload)\r"),
            .rawOverride(prefix: "010C", rawText: "18DAF110 41 0C 0C 80>")
        ])
        let value = await driver.readOilPressureSample(rpmDefinition: rpm, sessionStart: start)
        XCTAssertEqual(value.value, 2.5)
        XCTAssertEqual(value.rawHex, payload)
        XCTAssertEqual(value.rawInteger, 25)
        XCTAssertEqual(value.sourceHeader, "4B2")
        XCTAssertEqual(value.comparisonContext?.engine.rpm, 800)
        let commands = await transport.sentCommandsHistory
        let restore = try XCTUnwrap(commands.lastIndex(of: "ATSP7"))
        let readRPM = try XCTUnwrap(commands.lastIndex { $0.hasPrefix("010C") })
        XCTAssertLessThan(restore, readRPM)

        let flagged = try XCTUnwrap(C1CANBroadcastDecoder.decode04B2([0x07, 0x01, 0x1E, 0x80]))
        XCTAssertEqual(flagged.oilPressureBar, 12.8)
        XCTAssertTrue(flagged.minWarning)
        XCTAssertTrue(flagged.overfillWarning)

        await transport.setFaultRules([
            .rawOverride(prefix: "ATMA", rawText: "4B2 00 00 1E 80 00 00 00 00\r"),
            .rawOverride(prefix: "010C", rawText: "18DAF110 41 0C 0C 80>")
        ])
        let zero = await driver.readOilPressureSample(rpmDefinition: rpm, sessionStart: start)
        XCTAssertEqual(zero.value, 0)
        XCTAssertEqual(zero.comparisonContext?.engine.state, .running)
        await transport.setFaultRules([.rawOverride(prefix: "ATMA", rawText: "NO DATA>")])
        let missing = await driver.readOilPressureSample(rpmDefinition: rpm, sessionStart: start)
        XCTAssertNil(missing.value)

        let session = RecordedSession(
            titleIt: "Test pressione olio", isExampleReplay: true, vehicleModel: "Stelvio 2.2",
            variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "", adapterName: "",
            ecuIdentities: [], dtcs: [], samples: [value, zero, missing]
        )
        let csv = ReportExporter.exportCSV(session: session, parametersById: [:])
        XCTAssertTrue(csv.contains("CAN 0x4B2,Broadcast ECU,TRASMESSO_ECU_CAN,2.5000,bar,\(payload)"))
        XCTAssertTrue(csv.contains("CAN 0x4B2,Broadcast ECU,DATO_ASSENTE,,bar"))
        let replay = CSVLogReplayer.replayEntries(CSVLogReplayer.parseCSVEntries(csv), catalog: catalog)
        XCTAssertEqual(replay.validatedSamples.map(\.value), [2.5, 0, nil])
        let report = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: session, parametersById: [:])
        XCTAssertTrue(report.contains("Frame assente"))
        XCTAssertFalse(report.contains("Spia Min Olio"))
    }

    func testOnlyPostCompletionFrameIsRecordedAsRawPayload() throws {
        var monitor = DPFRegenMonitor()
        let frames: [(Double, Double, Double, Double, UInt8)] = [
            (0, 0, 250, 10, 140), (1, 45, 580, 10, 130), (2, 90, 610, 10, 90),
            (3, 100, 300, 11, 50), (4, 0, 280, 11, 45), (5, 0, 275, 11, 41)
        ]
        var completedAt: Date?
        for (elapsed, progress, temp, count, word) in frames {
            let rawHex = String(format: "62 18 AA 00 %02X 00 00 00 00 00 00 00 00 00 00", word)
            let samples = [
                sample("ecm_rpm", 1800, at: elapsed),
                sample("ecm_dpf_regen_progress", progress, at: elapsed),
                sample("ecm_dpf_temp_up", temp, at: elapsed),
                sample("ecm_dpf_total_regens", count, at: elapsed),
                sample(DPFDiagnosticSignals.payload18AA, Double(word), at: elapsed, rawHex: rawHex)
            ]
            let date = start.addingTimeInterval(elapsed)
            let result = monitor.update(
                samplesByParamId: Dictionary(uniqueKeysWithValues: samples.map { ($0.parameterId, $0) }),
                at: date, sampledAt: date
            )
            if result.event?.kind == .completed {
                completedAt = date
                XCTAssertNil(monitor.postRegenCapture)
                XCTAssertTrue(monitor.isAwaitingPostRegenCapture)
            }
        }
        let capture = try XCTUnwrap(monitor.postRegenCapture)
        XCTAssertEqual(capture.completedAt, try XCTUnwrap(completedAt))
        XCTAssertEqual(capture.rawHex, "62 18 AA 00 29 00 00 00 00 00 00 00 00 00 00")
        XCTAssertEqual(capture.context.engine.state, .running)
        XCTAssertEqual(capture.context.samples.first?.timestamp, start.addingTimeInterval(5))
        XCTAssertFalse(monitor.isAwaitingPostRegenCapture)
    }

    func testDPFFormatAndLegacyPayloadUseRawData() throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let parameters = Dictionary(uniqueKeysWithValues: catalog.parameters.map { ($0.id, $0) })
        let state = try XCTUnwrap(parameters[DPFDiagnosticSignals.udsStatus18E5])
        let rawStatus = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE5, 0x42], definition: state)
        guard case .valid(let code, _, _) = rawStatus else { return XCTFail("Stato UDS a 7 bit scartato") }
        XCTAssertEqual(code, 66)
        guard case .outOfRange = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE5, 0x80], definition: state) else {
            return XCTFail("Stato oltre 7 bit accettato")
        }

        let payloadDef = try XCTUnwrap(parameters[DPFDiagnosticSignals.payload18AA])
        let partial = [UInt8(0x62), 0x18, 0xAA, 0x01, 0x52]
        guard case .truncated(let expected, let actual, let partialHex) =
            ParameterDecoder.decode(payload: partial, definition: payloadDef) else {
            return XCTFail("Payload 2218AA incompleto accettato")
        }
        XCTAssertEqual(expected, 12)
        XCTAssertEqual(actual, 2)

        let full = partial + [0x00, 0x00, 0x01, 0x0E, 0x32, 0x00, 0x09, 0x05, 0x00, 0x11]
        guard case .valid(let word, _, let rawHex) = ParameterDecoder.decode(payload: full, definition: payloadDef) else {
            return XCTFail("Payload 2218AA completo scartato")
        }
        XCTAssertEqual(word, 338)
        let histogram = try XCTUnwrap(DPF18AAHistogram.decode(rawHex: rawHex, readECUSoftwareNumber: "10SW043727"))
        XCTAssertEqual(histogram.countedMinutes, 338)
        XCTAssertEqual(histogram.classSharesPercent, [0, 0, 1, 14, 50, 0, 9, 5, 0, 17])
        XCTAssertNil(DPF18AAHistogram.decode(rawHex: rawHex, readECUSoftwareNumber: nil))
        XCTAssertNil(DPF18AAHistogram.decode(rawHex: rawHex, readECUSoftwareNumber: "10SW021276"))
        XCTAssertNil(DPF18AAHistogram.decode(rawHex: partialHex, readECUSoftwareNumber: "10SW043727"))
        XCTAssertNil(DPF18AAHistogram.decode(rawHex: rawHex + " 00", readECUSoftwareNumber: "10SW043727"))
        XCTAssertNil(DPF18AAHistogram.decode(rawHex: rawHex.replacingOccurrences(of: " 32 ", with: " FF "),
                                           readECUSoftwareNumber: "10SW043727"))
        let legacy = sample("ecm_dpf_soot_grams", 33.8, at: 0, rawHex: rawHex)
        let restored = try JSONDecoder().decode(SamplePoint.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(restored.parameterId, DPFDiagnosticSignals.payload18AA)
        XCTAssertEqual(restored.rawHex, rawHex)
        XCTAssertEqual(restored.rawInteger, 338)
        let incomplete = sample("ecm_dpf_soot_grams", 33.8, at: 0, rawHex: partialHex)
        let restoredIncomplete = try JSONDecoder().decode(SamplePoint.self, from: JSONEncoder().encode(incomplete))
        XCTAssertNil(restoredIncomplete.value)
        XCTAssertEqual(restoredIncomplete.rawHex, partialHex)

        let session = RecordedSession(
            titleIt: "Test 2218AA", isExampleReplay: true, vehicleModel: "Stelvio 2.2",
            variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "", adapterName: "",
            ecuIdentities: [], dtcs: [], samples: [restored]
        )
        let csv = ReportExporter.exportCSV(session: session, parametersById: parameters)
        XCTAssertTrue(csv.contains("PAYLOAD_GREZZO,,," + rawHex))
        let unverifiedReport = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: session, parametersById: parameters)
        XCTAssertTrue(unverifiedReport.contains("Ultima risposta 2218AA"))
        XCTAssertTrue(unverifiedReport.contains(rawHex))
        XCTAssertFalse(unverifiedReport.contains("338 min conteggiati"))

        var verified = session
        verified.calibrationVerification = CalibrationVerificationReport(
            selectedProfileVariantId: session.variantId, readECUSoftwareNumber: "10SW043727",
            verifiedVariantId: session.variantId, isIdentityVerified: true, statusSummaryIt: ""
        )
        let verifiedReport = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: verified, parametersById: parameters)
        XCTAssertTrue(verifiedReport.contains("338 min conteggiati"))
        let structured = LLMDiagnosticExporter.exportStructuredAIJSON(session: verified, parametersById: parameters)
        XCTAssertTrue(structured.contains("\"countedMinutes\" : 338"))
    }

    func testRawStatusAndPayloadDoNotDetermineCycleOutcome() {
        var monitor = DPFRegenMonitor()
        let rawChannels: [String: Double] = [
            DPFDiagnosticSignals.udsStatus18E5: 2, DPFDiagnosticSignals.payload18AA: 41
        ]
        let idle = monitor.update(values: rawChannels, at: start)
        XCTAssertEqual(idle.snapshot.phase, .inactive)
        for second in 1...2 {
            let activeValues = ["ecm_rpm": 1800.0, "ecm_dpf_regen_progress": 95.0, "ecm_dpf_temp_up": 610.0]
            _ = monitor.update(values: activeValues, at: start.addingTimeInterval(Double(second)))
        }
        let event = monitor.update(
            values: rawChannels.merging(["ecm_rpm": 0, "ecm_dpf_clogging_pct": 18], uniquingKeysWith: { _, last in last }),
            at: start.addingTimeInterval(3)
        ).event
        XCTAssertEqual(event?.kind, .indeterminate)
        XCTAssertNil(monitor.postRegenCapture)
    }

    func testArchiveKeepsCounterBackedEventsAndReassessesOldSootBasedEvents() throws {
        let events = ["residuo_fisiologico_post_picco", "incremento_contatore_2218A4"].map { proof in
            DPFRegenNotificationEvent(
                kind: .completed, timestamp: start, titleIt: "Rigenerazione DPF completata",
                bodyIt: "Residuo 4.1 g", voicePromptIt: "", progressPct: 95, dpfTempUpC: 600,
                triggeringSignals: ["2218AA_fuliggine": "4.1 g", "riscontro_completamento": proof]
            )
        }
        let session = RecordedSession(
            titleIt: "Archivio", isExampleReplay: false, vehicleModel: "Stelvio 2.2",
            variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "", adapterName: "",
            ecuIdentities: [], dtcs: [], samples: [], regenEvents: events
        )
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session))
        var legacy = try XCTUnwrap(object as? [String: Any])
        legacy.removeValue(forKey: "diagnosticsVersion")
        let restored = try JSONDecoder().decode(RecordedSession.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(restored.regenEvents.map(\.kind), [.indeterminate, .completed])
        XCTAssertEqual(restored.regenEvents.map(\.id), events.map(\.id))
        XCTAssertFalse(restored.regenEventsLog.joined().contains("4.1 g"))
    }
}
