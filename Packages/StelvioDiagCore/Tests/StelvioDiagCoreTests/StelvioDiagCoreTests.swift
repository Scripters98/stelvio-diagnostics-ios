import XCTest
@testable import StelvioDiagCore

final class StelvioDiagCoreTests: XCTestCase {
    func testMismatchedDIDAndColdDPFProgress() throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let counter = try XCTUnwrap(catalog.parameters.first { $0.id == "ecm_dpf_flow_res_regens" })
        let wrong = ISOTPReassembler.parseRawELMResponse("62 18 A5 00")
        let correct = ISOTPReassembler.parseRawELMResponse("62 38 35 01")
        XCTAssertNil(ELM327SessionDriver.selectResponse(wrong, for: counter))
        XCTAssertEqual(ELM327SessionDriver.selectResponse(wrong + correct, for: counter)?.payload, [0x62, 0x38, 0x35, 1])
        let progress = try XCTUnwrap(catalog.parameter(id: "ecm_dpf_regen_progress"))
        let wrongProgress = ISOTPReassembler.parseHexBytes("62 18 AA 01 52")
        guard case .unexpectedResponse = ParameterDecoder.decode(payload: wrongProgress, definition: progress) else {
            return XCTFail("La risposta 18AA non deve essere decodificata come progresso 380B.")
        }
        var monitor = DPFRegenMonitor()
        for progress in [0.52, 0.52, 0, 0] {
            XCTAssertNil(monitor.update(values: ["ecm_dpf_regen_progress": progress, "ecm_dpf_temp_up": 69]).event)
        }
    }

    func testOldRecordingRecoversPressureAndExportsFailedReads() throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let definitions = Dictionary(uniqueKeysWithValues: catalog.parameters.map { ($0.id, $0) })
        func sample(_ t: Double, _ id: String, _ hex: String, _ value: Double?, _ freshness: SampleFreshness) -> SamplePoint {
            SamplePoint(parameterId: id, elapsedSec: t, value: value, rawHex: hex, latencyMs: 90, freshness: freshness)
        }
        let session = RecordedSession(
            titleIt: "G142", isExampleReplay: false, vehicleModel: "Stelvio", variantId: "stelvio-949-22jtdm-210-e6b-g142",
            vin: "", adapterName: "", ecuIdentities: [], dtcs: [], samples: [
                sample(19.708, "ecm_dpf_diff_pressure", "62 18 E2 80 04", nil, .missing(reasonIt: "Fuori intervallo")),
                sample(26.233, "ecm_dpf_regen_progress", "62 18 AA 01 52", 0.5158, .fresh),
                sample(189.209, "ecm_dpf_diff_pressure", "62 18 E2 80 16", nil, .missing(reasonIt: "Fuori intervallo")),
                sample(195, "ecm_dpf_diff_pressure", "62 18 E2 80 04", nil, .missing(reasonIt: "Troncata, sequenza incompleta")),
                sample(209.804, "ecm_gear", "62 19 2D 0A", 10, .fresh)
            ]
        )
        let reviewed = ReportExporter.samplesForExport(session: session, parametersById: definitions)
        XCTAssertEqual(reviewed.map(\.value), [4, nil, 22, nil, nil])
        XCTAssertEqual(reviewed.map(\.rawHex), session.samples.map(\.rawHex))
        XCTAssertEqual(reviewed.map(\.id), session.samples.map(\.id))
        let csv = ReportExporter.exportCSV(session: session, parametersById: definitions)
        XCTAssertTrue(csv.contains("4.0000,mbar,62 18 E2 80 04,90.0,LIVE,Ricalcolato dai byte salvati"))
        XCTAssertTrue(csv.contains("\"Troncata, sequenza incompleta\""))
        XCTAssertTrue(csv.contains("MANCANTE,Risposta salvata per un identificativo diverso da 22380B"))
        let json = LLMDiagnosticExporter.exportStructuredAIJSON(session: session, parametersById: definitions)
        let report = try JSONDecoder().decode(LLMDiagnosticExporter.AIJSONPayload.self, from: Data(json.utf8))
        XCTAssertEqual(report.parameterSummaries.first { $0.id == "ecm_dpf_diff_pressure" }?.sampleCount, 2)
        XCTAssertEqual(report.parameterSummaries.first { $0.id == "ecm_dpf_regen_progress" }?.sampleCount, 0)
    }

    func testPollingRetriesWrongDIDWithoutFrameCountHint() async throws {
        let catalog = try CatalogLoader.loadBundledCatalog()
        let dp = try XCTUnwrap(catalog.parameter(id: "ecm_dpf_diff_pressure"))
        let transport = ReplayTransport(template: catalog.replaySessions[0], faultRules: [
            .rawOverride(prefix: "2218E2 1", rawText: "18DAF110 04 62 18 A5 00>"),
            .rawOverride(prefix: "2218E2", rawText: "18 DA F1 10 05 62 18 E2 80 04>")
        ])
        _ = try await transport.connect(adapterId: "REPLAY")
        let driver = ELM327SessionDriver(transport: transport)
        let first = await driver.pollParameters([dp], sessionStart: Date())
        let second = await driver.pollParameters([dp], sessionStart: Date())
        XCTAssertEqual(first.first?.value, 4)
        XCTAssertEqual(second.first?.value, 4)
        let commands = await transport.sentCommandsHistory.filter { $0.hasPrefix("2218E2") }
        XCTAssertEqual(commands, ["2218E2 1", "2218E2", "2218E2"])
    }

    func testCalculatedPowerPairsTorqueWithTheNearestRPM() throws {
        let start = Date()
        func sample(_ id: String, _ time: Double, _ value: Double) -> SamplePoint {
            SamplePoint(parameterId: id, timestamp: start.addingTimeInterval(time), elapsedSec: time,
                        value: value, rawHex: "", latencyMs: 0, freshness: .fresh)
        }
        let torque = sample("tcm_torque_nm", 163.575, 70)
        let olderRPM = sample("ecm_rpm", 126.074, 1836.5)
        let nearbyRPM = sample("obd_rpm_010c", 162.314, 1691)
        let sources = [torque.parameterId: torque, olderRPM.parameterId: olderRPM, nearbyRPM.parameterId: nearbyRPM]
        let estimate = try XCTUnwrap(AppCalculatedEvaluator.evaluate(definitionId: "calc_power_cv", samplesByParamId: sources))
        XCTAssertEqual(estimate.value, 70.0 * 1691.0 / 9549.0 * 1.35962, accuracy: 0.0001)
        XCTAssertNil(AppCalculatedEvaluator.evaluate(definitionId: "calc_power_cv",
                                                       samplesByParamId: [torque.parameterId: torque, olderRPM.parameterId: olderRPM]))
        XCTAssertNil(AppCalculatedEvaluator.evaluate(definitionId: "calc_boost_rel_bar", valuesByParamId: ["ecm_boost_measured": 1100]))
    }

    func test01_CatalogLoadsAndSeparatesCandidates() throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        XCTAssertGreaterThanOrEqual(bundle.variants.count, 3)
        XCTAssertGreaterThanOrEqual(bundle.modules.count, 10)
        XCTAssertGreaterThanOrEqual(bundle.verifiedParameters.count, 25)
        XCTAssertGreaterThanOrEqual(bundle.candidateOrNonApplicableParameters.count, 2)
        XCTAssertFalse(bundle.replaySessions.isEmpty)

        // Ogni segnale verificato deve avere provenienza documentata e unità
        for p in bundle.verifiedParameters {
            XCTAssertFalse(p.sourceReference.sourceName.isEmpty)
            XCTAssertFalse(p.unit.isEmpty)
        }
        // I segnali di tensione devono dichiarare esplicitamente l'origine
        let voltageParams = bundle.verifiedParameters.filter { $0.unit == "V" }
        XCTAssertGreaterThanOrEqual(voltageParams.count, 5)
        XCTAssertTrue(voltageParams.allSatisfy { $0.voltageOrigin != nil })
    }

    func test02_KnownResponsesDecodeAccuratelyIncludingSignedDPFAndInjectors() throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        // RPM 0x0D48 = 3400 * 0.25 = 850.0 rpm
        let rpmOutcome = ParameterDecoder.decode(payload: [0x62, 0x10, 0x00, 0x0D, 0x48], definition: byId["ecm_rpm"]!)
        guard case .valid(let rpm, _, _) = rpmOutcome else { return XCTFail("RPM decode fallita") }
        XCTAssertEqual(rpm, 850.0, accuracy: 0.01)

        // Coolant 0x1838 = 6200 * 0.02 - 40 = 84.0 C
        let ectOutcome = ParameterDecoder.decode(payload: [0x62, 0x10, 0x03, 0x18, 0x38], definition: byId["ecm_coolant_temp"]!)
        guard case .valid(let ect, _, _) = ectOutcome else { return XCTFail("ECT decode fallita") }
        XCTAssertEqual(ect, 84.0, accuracy: 0.05)

        // ΔP DPF: 0x7FFD = 32765 − 32768 = −3 mbar.
        let dpfNeg = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0x7F, 0xFD], definition: byId["ecm_dpf_diff_pressure"]!)
        guard case .valid(let negVal, _, _) = dpfNeg else { return XCTFail("DPF neg fallita") }
        XCTAssertEqual(negVal, -3.0, accuracy: 0.01)

        // Iniettore C2 negativo -0.35 mm3/str (0xFFDD Int16 = -35 * 0.01 = -0.35)
        let inj2 = ParameterDecoder.decode(payload: [0x62, 0x38, 0x01, 0xFF, 0xDD], definition: byId["ecm_inj_corr_2"]!)
        guard case .valid(let injVal, _, _) = inj2 else { return XCTFail("Inj 2 fallita") }
        XCTAssertEqual(injVal, -0.35, accuracy: 0.005)

        // Sentinella non disponibile 0xFFFF -> .sentinelUnavailable
        let sentinel = ParameterDecoder.decode(payload: [0x62, 0x10, 0x00, 0xFF, 0xFF], definition: byId["ecm_rpm"]!)
        if case .sentinelUnavailable = sentinel {
            // OK
        } else {
            XCTFail("Doveva rilevare sentinella 0xFFFF non disponibile")
        }
    }

    func test03_ISOTPReassemblerHandlesFragmentedMultiFrameTruncatedAndMultiECU() {
        // Multi-frame completo UDS 12 byte (DID 18AA) con header 29-bit
        let rawValidMF = "18DAF110 10 0F 62 18 AA 00 64 00\r18DAF110 21 00 00 00 00 00 00 00\r18DAF110 22 00 00 00 AA AA AA AA>"
        let parsedMF = ISOTPReassembler.parseRawELMResponse(rawValidMF)
        XCTAssertEqual(parsedMF.count, 1)
        XCTAssertFalse(parsedMF[0].isTruncated)
        XCTAssertEqual(parsedMF[0].payload.count, 15) // 3 byte (62 18 AA) + 12 byte dati

        // Risposta multi-frame troncata (manca il Consecutive Frame 22!)
        let rawTruncated = "18DAF110 10 0F 62 18 AA 00 64 00\r18DAF110 21 00 00 00 00 00 00 00>"
        let parsedTrunc = ISOTPReassembler.parseRawELMResponse(rawTruncated)
        XCTAssertEqual(parsedTrunc.count, 1)
        XCTAssertTrue(parsedTrunc[0].isTruncated)

        // Risposte accorpate multi-ECU (ECM 18DAF110 + TCM 18DAF118)
        let rawMultiECU = "18DAF110 41 00 BE 3E B8 13\r18DAF118 41 00 98 18 00 01>"
        let parsedMulti = ISOTPReassembler.parseRawELMResponse(rawMultiECU)
        XCTAssertEqual(parsedMulti.count, 2)
        XCTAssertEqual(parsedMulti[0].canSourceHeader, "18DAF110")
        XCTAssertEqual(parsedMulti[1].canSourceHeader, "18DAF118")
    }

    func test04_ReplaySessionEndToEndAndRedactedExport() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let paramsById = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })
        let dpfTemplate = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-dpf-50km-3min" })

        let transport = ReplayTransport(template: dpfTemplate)
        _ = try await transport.connect(adapterId: "REPLAY-TEST")
        let driver = ELM327SessionDriver(transport: transport)
        let elmState = try await driver.initializeELM()
        XCTAssertTrue(elmState.isUsable)

        let dtcs = try await driver.readDTCs(catalog: bundle.dtcs)
        XCTAssertEqual(dtcs.first?.code, "P244B")

        let targetParams = bundle.verifiedParameters.filter { dpfTemplate.frames[0].responsesHex[$0.id] != nil }
        let samples = await driver.pollParameters(targetParams, sessionStart: Date())
        XCTAssertFalse(samples.isEmpty)
        XCTAssertTrue(samples.allSatisfy { !$0.freshness.isMissingOrStale })

        var latest: [String: Double] = [:]
        for s in samples { if let v = s.value { latest[s.parameterId] = v } }
        let analysis = SymptomDiagnosticEngine.analyze(
            variantId: dpfTemplate.vehicleProfile.variantId,
            dtcs: dtcs,
            latestValues: latest,
            koeoValues: latest,
            symptomFocus: "dpf_fast_rise_50km"
        )
        XCTAssertEqual(analysis.first?.verdict, .multipleCompatibleHypotheses)
        XCTAssertTrue(analysis.first?.observations.contains { $0.labelIt.contains("KOEO") } ?? false)

        let session = RecordedSession(
            titleIt: dpfTemplate.titleIt,
            isExampleReplay: true,
            vehicleModel: dpfTemplate.vehicleProfile.modelName,
            variantId: dpfTemplate.vehicleProfile.variantId,
            vin: dpfTemplate.vehicleProfile.vin,
            adapterName: dpfTemplate.adapterIdentity.name,
            ecuIdentities: [],
            dtcs: dtcs,
            markers: dpfTemplate.markers,
            samples: samples,
            channelHealthSnapshot: Array(await driver.channelHealth.values),
            analysisResults: analysis
        )

        // Verifica persistenza locale su directory temporanea
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("stelvio_test_\(UUID().uuidString)")
        let store = LocalSessionStore(directoryURL: tmpDir)
        _ = try await store.save(session)
        let reloaded = try await store.loadAll()
        XCTAssertEqual(reloaded.count, 1)
        try? FileManager.default.removeItem(at: tmpDir)

        // Verifica oscuramento identificativi personali in CSV e Markdown
        let csv = ReportExporter.exportCSV(session: session, parametersById: paramsById, redactPersonalData: true)
        XCTAssertFalse(csv.contains("ZARFAHBN0J7000000"))
        XCTAssertTrue(csv.contains("ZARFAH***********"))
    }

    func test05_FaultInjection_Truncated_NegativeResponse_And_Disconnection() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let template = try XCTUnwrap(bundle.replaySessions.first)
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        let transport = ReplayTransport(template: template, faultRules: [
            .truncateCommand(prefix: "2218AA", truncatedResponse: "18DAF110 10 0F 62 18 AA 00 64>"),
            .negativeResponse(prefix: "221302", nrcHex: "31"),
            .disconnectOnCommand(prefix: "221947")
        ])
        _ = try await transport.connect(adapterId: "FAULT-TEST")
        let driver = ELM327SessionDriver(transport: transport)
        _ = try await driver.initializeELM()

        let params = [byId["ecm_dpf_soot_grams"]!, byId["cand_ecm_oil_temp_gme"]!, byId["ecm_rail_measured"]!]
        let samples = await driver.pollParameters(params, sessionStart: Date())
        XCTAssertEqual(samples.count, 3)

        // 1) Risposta troncata su 2218AA -> missing
        if case .missing(let reason) = samples[0].freshness {
            XCTAssertTrue(reason.contains("incompleta") || reason.contains("troncato"))
        } else {
            XCTFail("2218AA troncata doveva produrre campione mancante")
        }

        // 2) Parametro assente NRC 31 su 221302 -> missing con descrizione NRC 0x31
        if case .missing(let reason) = samples[1].freshness {
            XCTAssertTrue(reason.contains("0x31"))
        } else {
            XCTFail("221302 doveva restituire NRC 0x31")
        }

        // 3) Disconnessione improvvisa su 221947 -> missing senza crash
        if case .missing(let reason) = samples[2].freshness {
            XCTAssertTrue(reason.contains("interrotta") || reason.contains("non connesso"))
        } else {
            XCTFail("221947 doveva segnalare disconnessione")
        }
    }

    func test06_ProtectedOperationsBlockWhenPrerequisitesMissingAndNeverAutoRetryWrites() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let sgwMgr = SGWManager()
        let adaptSvc = AdaptationService()
        let proxiSvc = ProxiAlignmentService()

        // SGW EMEA + North America AutoAuth states
        let sgwEmea = sgwMgr.evaluate(context: SGWAssessmentContext(modelYear: 2018, marketOrigin: .emeaEurope, countryOfUse: "Italia"))
        XCTAssertFalse(sgwEmea.allowsProtectedWrites)

        let sgwOffline = sgwMgr.evaluate(context: SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA"), simulatedServerFailure: "offline")
        if case .serviceOffline = sgwOffline {
            XCTAssertFalse(sgwOffline.allowsProtectedWrites)
        } else {
            XCTFail("Doveva restituire serviceOffline")
        }

        // Blocco adattamento per motore acceso + tensione bassa + SGW + ODX mancante
        let dpfOffsetAdapt = try XCTUnwrap(AdaptationService.catalog.first { $0.id == "dpf_diff_pressure_offset" })
        let blockers = await adaptSvc.checkEligibility(
            adaptation: dpfOffsetAdapt,
            rpm: 850,
            voltageV: 11.7,
            sgwState: sgwEmea,
            operatorConfirmed: false,
            isConnected: true
        )
        XCTAssertGreaterThanOrEqual(blockers.count, 5)

        // Verifica assenza retry automatico su scrittura interrotta (usando una definizione ipotetica abilitata)
        let unlockedDef = AdaptationDefinition(
            id: "test_write",
            titleIt: "Test scrittura",
            ecu: "ECM",
            oemJustificationIt: "Test",
            prerequisitesIt: [],
            finalVerificationIt: "OK",
            recoveryProcedureIt: "Spegnere quadro 60s e rileggere stato",
            requiresEngineOff: true,
            minVoltageV: 12.2,
            hasVerifiedPublicODXCommand: true,
            requiredMissingArtifactIt: nil
        )
        final class CounterBox: @unchecked Sendable { var calls = 0 }
        let box = CounterBox()
        let outcome = await adaptSvc.executeAuthorizedProcedure(
            adaptation: unlockedDef,
            initialSnapshot: ["2218E2": "000C"],
            rpm: 0,
            voltageV: 12.6,
            sgwState: .notRequiredOrPreSGW,
            operatorConfirmed: true,
            isConnected: true
        ) {
            box.calls += 1
            throw TransportError.disconnectedDuringTransfer("Caduta BLE durante scrittura")
        }
        XCTAssertEqual(box.calls, 1, "Le scritture NON devono mai essere ritentate automaticamente!")
        if case .interruptedUncertainOutcome(let snap, _, let rec) = outcome {
            XCTAssertEqual(snap["2218E2"], "000C")
            XCTAssertTrue(rec.contains("60s"))
        } else {
            XCTFail("Doveva produrre interruptedUncertainOutcome")
        }

        // Verifica PROXI bloccato su KONNWEI senza A5/A6
        let bcmOnly = [ECUCommunicationState(moduleId: "bcm", shortName: "BCM", nameIt: "Body Computer", canBus: "C1-CAN", requestHeader: "18DA40F1", responseHeader: "18DAF140", requiredAdapterCable: "Diretto", status: .reachable)]
        let proxiReport = proxiSvc.preflightCheck(modules: bundle.modules, ecuStates: bcmOnly, sgwState: sgwEmea, voltageV: 12.6, rpm: 0)
        XCTAssertFalse(proxiReport.adapterCanCompleteFullProxi)
        XCTAssertFalse(proxiReport.blockingReasonsIt.isEmpty)
    }

    func test07_InconclusiveCaseExplicitlyDetectedWhenOBDDataCannotIsolateFault() throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let coldSession = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-inconclusive-cold-vibration" })
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        var decodedValues: [String: Double] = [:]
        for (pid, hex) in coldSession.frames[0].responsesHex {
            if let def = byId[pid] {
                let bytes = ISOTPReassembler.parseHexBytes(hex)
                if case .valid(let v, _, _) = ParameterDecoder.decode(payload: bytes, definition: def) {
                    decodedValues[pid] = v
                }
            }
        }

        let analyses = SymptomDiagnosticEngine.analyze(
            variantId: coldSession.vehicleProfile.variantId,
            dtcs: [],
            latestValues: decodedValues,
            symptomFocus: coldSession.scenarioTag
        )
        XCTAssertEqual(analyses.count, 1)
        XCTAssertEqual(analyses[0].verdict, .insufficientData)
        XCTAssertNotNil(analyses[0].nonConclusiveReasonIt)
    }

    func test08_P0299UnderboostAlignsRequestedAndMeasuredBoostOnSameAbsoluteBasis() throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let boostSession = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-p0299-boost-leak" })
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        var decodedValues: [String: Double] = [:]
        for (pid, hex) in boostSession.frames[1].responsesHex {
            if let def = byId[pid] {
                let bytes = ISOTPReassembler.parseHexBytes(hex)
                if case .valid(let v, _, _) = ParameterDecoder.decode(payload: bytes, definition: def) {
                    decodedValues[pid] = v
                }
            }
        }

        let analyses = SymptomDiagnosticEngine.analyze(
            variantId: boostSession.vehicleProfile.variantId,
            dtcs: [DTCRecord(code: "P0299", titleIt: "Underboost", descriptionIt: "", ecu: "ECM", serviceOrigin: "UDS", statusByteHex: "2F", flags: DTCStatusFlags(statusByte: 0x2F), severity: "alta")],
            latestValues: decodedValues,
            symptomFocus: "p0299_underboost"
        )
        XCTAssertEqual(analyses.first?.verdict, .multipleCompatibleHypotheses)
        let boostObs = try XCTUnwrap(analyses.first?.observations.first)
        XCTAssertTrue(boostObs.measuredValue.contains("mbar abs"))
        XCTAssertTrue(boostObs.measuredValue.contains("bar rel"))
        XCTAssertTrue(analyses.first?.hypotheses.first?.discriminatingNextCheckIt.contains("NON sostituire il turbocompressore") ?? false)
    }

    func test09_AutoAuthSDKCompatibilityAndFullSGWChallengeResponseFlow() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let template = try XCTUnwrap(bundle.replaySessions.first)
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })
        let snapshot = try AutoAuthSDKClient.loadBundledSnapshot()

        let launchCfg = AutoAuthPartnerConfiguration(
            partnerBaseURL: URL(string: "https://partner-sandbox.autoauth.invalid"),
            clientId: "xctest-client",
            toolManufacturer: "Launch",
            toolModel: "X431",
            toolSerialNumber: "989190001234"
        )
        let sdk = AutoAuthSDKClient(publicHTTP: MockAutoAuthHTTPTransport(scenario: .successFullUnlock))

        // Europe non supporta Stellantis/FCA
        let emeaCtx = SGWAssessmentContext(modelYear: 2019, marketOrigin: .emeaEurope, countryOfUse: "Italia", toolManufacturer: "Launch", toolSerialNumber: "989190001234")
        let emeaReport = sdk.evaluateEligibility(context: emeaCtx, config: launchCfg, regions: snapshot.regions)
        XCTAssertFalse(emeaReport.isEligibleForOfficialAutoAuthUnlock)
        XCTAssertFalse(emeaReport.isOEMSupportedInRegion)

        // KONNWEI assente dai 35 partner certificati Nord America
        let naKonnwei = SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA", hasOfficialPartnerSDK: true, hasOperatorRegistration: true, toolManufacturer: "KONNWEI", toolSerialNumber: nil)
        let konnweiCfg = AutoAuthPartnerConfiguration(partnerBaseURL: launchCfg.partnerBaseURL, clientId: "xctest-client", toolManufacturer: "KONNWEI", toolModel: "BLE 5.0", toolSerialNumber: nil)
        let konnweiReport = sdk.evaluateEligibility(context: naKonnwei, config: konnweiCfg, regions: snapshot.regions)
        XCTAssertFalse(konnweiReport.isToolManufacturerCertified)
        XCTAssertFalse(konnweiReport.isEligibleForOfficialAutoAuthUnlock)

        // Handshake completo 200 OK: POST oauth -> UDS 1003 -> UDS 2701 -> POST sgw unlock -> UDS 2702
        let sgwReplay = ReplayTransport(template: template, faultRules: [
            .rawOverride(prefix: "1003", rawText: "18DAF1DA 50 03 00 32 01 F4>"),
            .rawOverride(prefix: "2701", rawText: "18DAF1DA 67 01 DE AD BE EF>"),
            .rawOverride(prefix: "2702", rawText: "18DAF1DA 67 02>")
        ])
        _ = try await sgwReplay.connect(adapterId: "AA-XCTEST")
        let drv = ELM327SessionDriver(transport: sgwReplay)
        _ = try await drv.initializeELM()

        let naLaunch = SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA", hasOfficialPartnerSDK: true, hasOperatorRegistration: true, toolManufacturer: "Launch", toolSerialNumber: "989190001234")
        let okResult = await sdk.performSGWUnlock(
            driver: drv,
            context: naLaunch,
            config: launchCfg,
            operatorUsername: "tech_xctest",
            operatorPasswordSecret: "SECRET_PASS_DO_NOT_LOG",
            vin: "ZARFAHBN0J7000000",
            compatibilityRegions: snapshot.regions
        )
        XCTAssertTrue(okResult.state.allowsProtectedWrites)
        XCTAssertEqual(okResult.traces.count, 5)
        let joinedTraces = okResult.traces.map { "\($0.redactedRequestSummary) \($0.redactedResponseSummary)" }.joined(separator: " ")
        XCTAssertFalse(joinedTraces.contains("SECRET_PASS_DO_NOT_LOG"))
        XCTAssertFalse(joinedTraces.contains("mock_jwt_partner_secret_token_value"))
        XCTAssertFalse(joinedTraces.contains("ZARFAHBN0J7000000"))

        // Scenari di errore (401 negato, 401 scaduto, offline) preservano sempre le letture
        for scenario in [
            MockAutoAuthHTTPTransport.Scenario.accessDenied401,
            MockAutoAuthHTTPTransport.Scenario.sessionExpiredOnUnlock401,
            MockAutoAuthHTTPTransport.Scenario.serviceOffline
        ] {
            let errSDK = AutoAuthSDKClient(publicHTTP: MockAutoAuthHTTPTransport(scenario: scenario))
            let errRes = await errSDK.performSGWUnlock(
                driver: drv,
                context: naLaunch,
                config: launchCfg,
                operatorUsername: "tech_xctest",
                operatorPasswordSecret: "SECRET_PASS_DO_NOT_LOG",
                vin: "ZARFAHBN0J7000000",
                compatibilityRegions: snapshot.regions
            )
            XCTAssertFalse(errRes.state.allowsProtectedWrites)
            let rpmSamples = await drv.pollParameters([byId["ecm_rpm"]!], sessionStart: Date())
            XCTAssertNotNil(rpmSamples.first?.value)
        }
    }

    func test10_AlfaOBDParityOptimizationIMAFlightRecorderAndMultiECUDTCs() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        XCTAssertGreaterThanOrEqual(bundle.parameters.count, 85)
        XCTAssertGreaterThanOrEqual(bundle.dtcs.count, 30)
        XCTAssertEqual(ActiveDiagnosticsService.catalog.count, 10)
        XCTAssertEqual(AdaptationService.catalog.count, 11)

        // 1. Frame-Count Hint `' 1'` su single-frame vs assente su multi-frame
        XCTAssertTrue(byId["ecm_rpm"]?.isSingleFrameISOTP == true)
        XCTAssertEqual(byId["ecm_rpm"]?.optimizedELMCommand, "221000 1")
        XCTAssertFalse(byId["ecm_dpf_soot_grams"]?.isSingleFrameISOTP ?? true)
        XCTAssertEqual(byId["ecm_dpf_soot_grams"]?.optimizedELMCommand, "2218AA")

        // 2. Deduplicazione CAN (221005 1 sola volta per 4 segnali IBS; 2240B1 1 sola volta per Press+Temp TPMS) + Calcolati
        let template = bundle.replaySessions[0]
        let transport = ReplayTransport(template: template)
        _ = try await transport.connect(adapterId: "OPT-TEST")
        let driver = ELM327SessionDriver(transport: transport)
        _ = try await driver.initializeELM()

        let optParams = [
            byId["ecm_rpm"]!,
            byId["tcm_torque_nm"]!,
            byId["calc_power_cv"]!,
            byId["bcm_voltage_ibs"]!,
            byId["bcm_soc_ibs"]!,
            byId["bcm_temp_ibs"]!,
            byId["bcm_current_ibs"]!,
            byId["tpms_press_fl"]!,
            byId["tpms_temp_fl"]!
        ]
        // Modifica frameIndex 1 per avere torque=50 Nm e RPM=850
        await transport.setFrameIndex(1)
        let samplesCycle0 = await driver.pollParameters(
            optParams,
            sessionStart: Date(),
            cycleIndex: 0,
            scheduleMode: .priorityOptimized,
            useFrameCountOptimization: true
        )
        XCTAssertEqual(samplesCycle0.count, optParams.count)
        let sentHistory = await transport.sentCommandsHistory
        let ibsQueries = sentHistory.filter { $0.hasPrefix("221005") }
        let tpmsFlQueries = sentHistory.filter { $0.hasPrefix("2240B1") }
        XCTAssertEqual(ibsQueries.count, 1, "I 4 parametri IBS su DID 221005 devono generare 1 sola richiesta CAN")
        XCTAssertEqual(tpmsFlQueries.count, 1, "Pressione+Temperatura su 2240B1 devono generare 1 sola richiesta CAN")
        XCTAssertTrue(sentHistory.contains("221000 1"))

        // Ciclo 1 in priorityOptimized non deve ri-interrogare i canali slow (BCM/TPMS), solo i fast!
        let historyBeforeC1 = sentHistory.count
        let samplesCycle1 = await driver.pollParameters(
            optParams,
            sessionStart: Date(),
            cycleIndex: 1,
            scheduleMode: .priorityOptimized,
            useFrameCountOptimization: true
        )
        let historyAfterC1 = await transport.sentCommandsHistory
        let c1NewCmds = Array(historyAfterC1.dropFirst(historyBeforeC1))
        XCTAssertFalse(c1NewCmds.contains { $0.hasPrefix("221005") || $0.hasPrefix("2240B1") })
        XCTAssertTrue(samplesCycle1.contains { $0.parameterId == "calc_power_cv" && $0.value != nil })

        // 3. Lettura 4 codici IMA Bosch ($22 3829..382C) + Validatore + Scatola Nera
        let ima = await ECUDeepInspectionService.readInjectorIMACodes(driver: driver, latestCorrections: [1: 0.22, 2: -0.35])
        XCTAssertEqual(ima.count, 4)
        XCTAssertTrue(ima.allSatisfy { $0.isValidBoschFormat })
        XCTAssertEqual(ima[0].imaCodeASCII, "8IHR5AG")
        XCTAssertFalse(BoschIMAValidator.validate("8JHR5AO").isValid) // J e O vietate

        let recorder = await ECUDeepInspectionService.readFlightRecorder(driver: driver)
        XCTAssertNotNil(recorder.ecuOdometerKm)
        XCTAssertEqual(recorder.programmingCounter, 2)
        XCTAssertEqual(recorder.oilChangesCount, 7)

        // 4. Scansione DTC multi-centralina + Freeze Frame + Blocco cancellazione $14
        let multiDTCs = await driver.scanAllModulesDTCs(modules: bundle.modules, catalog: bundle.dtcs)
        XCTAssertFalse(multiDTCs.isEmpty)
        XCTAssertFalse(multiDTCs[0].freezeFrame.isEmpty)
        let clearBlocked = await driver.clearDTCs(
            targetModules: bundle.modules,
            sgwState: .lockedReadOnlyPermitted(reasonIt: "SGW EMEA attivo"),
            rpm: 850,
            operatorConfirmed: false
        )
        if case .blocked(let reasons) = clearBlocked {
            XCTAssertGreaterThanOrEqual(reasons.count, 3)
        } else {
            XCTFail("La cancellazione $14 doveva essere bloccata senza SGW, a motore acceso e senza conferma")
        }
    }

    func test11_DPFRegenAlerts_SlowBusOver200ms_HealthScore_And_LLMsExport() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })
        let template = try XCTUnwrap(bundle.replaySessions.last)

        // 1. Transizioni DPFRegenMonitor (nessuna notifica duplicata) + Cooldown
        var monitor = DPFRegenMonitor()
        let t0 = Date()
        let s0 = monitor.update(values: ["ecm_rpm": 1700, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 310], at: t0)
        XCTAssertFalse(s0.snapshot.isRegenerating)
        XCTAssertNil(s0.event)

        let s1 = monitor.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 45, "ecm_dpf_temp_up": 615, "ecm_fuel_after": 9.8], at: t0.addingTimeInterval(2))
        XCTAssertTrue(s1.snapshot.isRegenerating)
        XCTAssertEqual(s1.event?.kind, .active)

        let s2 = monitor.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 90, "ecm_dpf_temp_up": 620, "ecm_fuel_after": 8.0], at: t0.addingTimeInterval(4))
        XCTAssertTrue(s2.snapshot.isRegenerating)
        XCTAssertNil(s2.event)

        _ = monitor.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 390, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18], at: t0.addingTimeInterval(6))
        let s4 = monitor.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 360, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18], at: t0.addingTimeInterval(8))
        XCTAssertFalse(s4.snapshot.isRegenerating)
        XCTAssertEqual(s4.event?.kind, .completed)

        // 2. Bus lento (> 200 ms) con delay reale 240 ms -> escalation ATST96 (600 ms) e zero errori
        let slowTransport = ReplayTransport(template: template, simulatedCommandDelayMs: 240.0)
        _ = try await slowTransport.connect(adapterId: "SLOW-TEST")
        let slowDriver = ELM327SessionDriver(transport: slowTransport, timingProfile: .autoAdaptive)
        _ = try await slowDriver.initializeELM()
        let slowSamples = await slowDriver.pollParameters([byId["ecm_rpm"]!, byId["ecm_coolant_temp"]!], sessionStart: Date())
        XCTAssertTrue(slowSamples.allSatisfy { $0.value != nil })
        let timing = await slowDriver.currentBusTimingSnapshot(activeChannelCount: 12)
        XCTAssertTrue(timing.isSlowBusDetected)
        XCTAssertEqual(timing.currentATSTHex, "96")
        XCTAssertGreaterThan(timing.dynamicStaleThresholdSec, 3.5)

        // 3. Export AI llms.txt & JSON oscurati
        let health = VehicleHealthEvaluator.evaluate(latestValues: ["ecm_voltage_internal": 12.1, "bcm_voltage_ibs": 12.8], koeoValues: ["ecm_dpf_diff_pressure": 13.0], dtcs: [], ecuStates: [])
        XCTAssertLessThan(health.overallScore, 85)
        let sess = RecordedSession(titleIt: "XCTest AI", isExampleReplay: true, vehicleModel: "Stelvio", variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "ZARFAHBN0J7000000", adapterName: "KONNWEI", ecuIdentities: [], dtcs: [], samples: slowSamples, healthReport: health)
        let md = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: sess, parametersById: byId, busTiming: timing, healthReport: health, redactPersonalData: true)
        XCTAssertTrue(md.contains("llms.txt") && md.contains("ZARFAH***********"))
        XCTAssertFalse(md.contains("ZARFAHBN0J7000000"))
    }
}
