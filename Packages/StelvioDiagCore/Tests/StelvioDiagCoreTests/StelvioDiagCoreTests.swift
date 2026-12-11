import XCTest
@testable import StelvioDiagCore

final class StelvioDiagCoreTests: XCTestCase {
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

        // DPF Diff Pressure EDC17C69 UInt16 con offset -32768 (0x7FFD = -3 mbar, 0x8000 = 0 mbar, 0x8004 = +4 mbar)
        let dpfNeg = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0x7F, 0xFD], definition: byId["ecm_dpf_diff_pressure"]!)
        guard case .valid(let negVal, let negRaw, _) = dpfNeg else { return XCTFail("DPF neg fallita") }
        XCTAssertEqual(negVal, -3.0, accuracy: 0.01)
        XCTAssertEqual(negRaw, 0x7FFD)

        let dpfRealLog = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0x80, 0x04], definition: byId["ecm_dpf_diff_pressure"]!)
        guard case .valid(let posVal, let posRaw, _) = dpfRealLog else { return XCTFail("DPF 80 04 fallita") }
        XCTAssertEqual(posVal, 4.0, accuracy: 0.01)
        XCTAssertEqual(posRaw, 0x8004)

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
        let template = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-dpf-active-regen-slowbus" })

        // 1. Transizioni DPFRegenMonitor multi-campione (nessuna notifica duplicata) + Cooldown
        var monitor = DPFRegenMonitor()
        let t0 = Date()
        let s0 = monitor.update(values: ["ecm_rpm": 1700, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 310], at: t0)
        XCTAssertFalse(s0.snapshot.isRegenerating)
        XCTAssertNil(s0.event)

        // Campione 1 coerente -> possibleStart (in attesa di conferma sul 2° campione)
        let s1a = monitor.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 45, "ecm_dpf_temp_up": 615, "ecm_fuel_after": 9.8], at: t0.addingTimeInterval(2))
        XCTAssertEqual(s1a.snapshot.phase, .possibleStart)
        XCTAssertNil(s1a.event)

        // Campione 2 coerente -> active confermato con segnali esportati!
        let s1b = monitor.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 60, "ecm_dpf_temp_up": 618, "ecm_fuel_after": 9.2], at: t0.addingTimeInterval(4))
        XCTAssertTrue(s1b.snapshot.isRegenerating)
        XCTAssertEqual(s1b.event?.kind, .active)
        XCTAssertFalse(s1b.event?.triggeringSignals.isEmpty ?? true)

        let s2 = monitor.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 90, "ecm_dpf_temp_up": 620, "ecm_fuel_after": 8.0], at: t0.addingTimeInterval(6))
        XCTAssertTrue(s2.snapshot.isRegenerating)
        XCTAssertNil(s2.event)

        _ = monitor.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 390, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18], at: t0.addingTimeInterval(8))
        let s4 = monitor.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 360, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18], at: t0.addingTimeInterval(10))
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

    func test12_AcceptanceCriteria_LogReplay_DIDAttribution_ZeroVsStale_Disconnect_And_PartialCoverage() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        // CRITERIO 1: Sessione con 0,52% avanzamento, T.DPF a monte <= 122,46 °C e post-iniezione a zero -> "Rigenerazione non confermata", avviso interruzione inattivo
        let unconfTemplate = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-unconfirmed-052-regen" })
        let unconfTransport = ReplayTransport(template: unconfTemplate)
        _ = try await unconfTransport.connect(adapterId: "UNCONF-052")
        let unconfDriver = ELM327SessionDriver(transport: unconfTransport)
        _ = try await unconfDriver.initializeELM()
        let dpfDefs = ["ecm_rpm", "ecm_dpf_diff_pressure", "ecm_dpf_regen_progress", "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_fuel_after", "ecm_dpf_soot_grams", "ecm_dpf_clogging_pct"].compactMap { byId[$0] }
        var unconfMon = DPFRegenMonitor()
        var emittedEvents: [DPFRegenNotificationEvent] = []
        var latestVals: [String: Double] = [:]
        let baseT = Date()
        for idx in 0..<unconfTemplate.frames.count {
            await unconfTransport.setFrameIndex(idx)
            let batch = await unconfDriver.pollParameters(dpfDefs, sessionStart: baseT, allCatalogParameters: bundle.parameters)
            for s in batch { if let v = s.value { latestVals[s.parameterId] = v } }
            let stepRes = unconfMon.update(values: latestVals, at: baseT.addingTimeInterval(unconfTemplate.frames[idx].timestampOffsetSec))
            if let ev = stepRes.event { emittedEvents.append(ev) }
            if idx == 0 {
                XCTAssertEqual(stepRes.snapshot.statusHeadlineIt, "Rigenerazione non confermata")
                XCTAssertFalse(stepRes.snapshot.interruptedAlertActive)
            }
        }
        let finalUnconf = unconfMon.update(values: latestVals, at: baseT.addingTimeInterval(6.0)).snapshot
        XCTAssertEqual(finalUnconf.statusHeadlineIt, "Rigenerazione non confermata")
        XCTAssertFalse(finalUnconf.interruptedAlertActive)
        XCTAssertTrue(emittedEvents.isEmpty, "Nessun avviso di avvio o interruzione deve scattare su 0,52% a 122,46 °C")

        // Verifica anche replay log grezzo reale (con 62 18 E2 80 04, 62 18 AA su 22380B, 62 18 A5 su 223835 e frame F1 10 troncato)
        let rawLogEntries: [CSVLogReplayer.RawLogEntry] = [
            .init(elapsedSec: 19.7, parameterId: "ecm_dpf_diff_pressure", rawHex: "62 18 E2 80 04", latencyMs: 89.9),
            .init(elapsedSec: 19.8, parameterId: "ecm_dpf_km_replacement", rawHex: "F1 10 05 62 38 0A 01 56", latencyMs: 29.7),
            .init(elapsedSec: 23.9, parameterId: "ecm_dpf_clogging_pct", rawHex: "62 18 E4 17 FA", latencyMs: 89.7),
            .init(elapsedSec: 26.2, parameterId: "ecm_dpf_regen_progress", rawHex: "62 18 AA 01 52 00 00 01 0E 32 00 09 05 00 11", latencyMs: 443.5),
            .init(elapsedSec: 26.6, parameterId: "ecm_dpf_flow_res_regens", rawHex: "62 18 A5 00", latencyMs: 60.1),
            .init(elapsedSec: 29.3, parameterId: "ecm_fuel_after", rawHex: "62 18 CC 00 00", latencyMs: 149.3),
            .init(elapsedSec: 127.1, parameterId: "ecm_dpf_temp_up", rawHex: "62 18 DE 1F BB", latencyMs: 179.7)
        ]
        let logReport = CSVLogReplayer.replayEntries(rawLogEntries, catalog: bundle)
        XCTAssertEqual(logReport.lastValidSamplesByParam["ecm_dpf_diff_pressure"]?.value ?? -999, 4.0, accuracy: 0.01)
        XCTAssertEqual(logReport.lastValidSamplesByParam["ecm_dpf_soot_grams"]?.value ?? -999, 33.8, accuracy: 0.05)
        XCTAssertNil(logReport.lastValidSamplesByParam["ecm_dpf_regen_progress"])
        XCTAssertNil(logReport.lastValidSamplesByParam["ecm_dpf_flow_res_regens"])
        XCTAssertEqual(logReport.lastValidSamplesByParam["ecm_dpf_interrupted_regens"]?.value ?? -999, 0.0, accuracy: 0.01)
        XCTAssertNil(logReport.lastValidSamplesByParam["ecm_dpf_km_replacement"])

        // CRITERIO 2: Risposta con DID inatteso lascia invariato il parametro richiesto e produce esito diagnostico leggibile
        let dpfTemplate = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-dpf-50km-3min" })
        let didMismatchTransport = ReplayTransport(template: dpfTemplate)
        _ = try await didMismatchTransport.connect(adapterId: "DID-MISMATCH")
        let didDriver = ELM327SessionDriver(transport: didMismatchTransport)
        _ = try await didDriver.initializeELM()
        let flowDef = byId["ecm_dpf_flow_res_regens"]!
        let firstRead = await didDriver.pollParameters([flowDef], sessionStart: baseT, allCatalogParameters: bundle.parameters)
        XCTAssertEqual(firstRead.first?.value, 4.0)

        await didMismatchTransport.setFaultRules([.rawOverride(prefix: "223835", rawText: "18DAF110 62 18 A5 02>")])
        let secondRead = await didDriver.pollParameters([flowDef], sessionStart: baseT, allCatalogParameters: bundle.parameters)
        let flowAttempt = try XCTUnwrap(secondRead.first { $0.parameterId == "ecm_dpf_flow_res_regens" })
        XCTAssertNil(flowAttempt.value)
        let preservedValid = await didDriver.lastValidSamples["ecm_dpf_flow_res_regens"]
        XCTAssertEqual(preservedValid?.value, 4.0, "Il parametro richiesto 223835 deve restare invariato a 4.0")
        let routedInt = await didDriver.lastValidSamples["ecm_dpf_interrupted_regens"]
        XCTAssertEqual(routedInt?.value, 2.0, "La risposta 62 18 A5 02 aggiorna 2218A5")
        let flowHealthMap = await didDriver.channelHealth
        let flowHealth = try XCTUnwrap(flowHealthMap["ecm_dpf_flow_res_regens"])
        XCTAssertTrue(flowHealth.lastAttemptStatus?.explanationIt.contains("DID inatteso") == true)

        // CRITERIO 3: ΔP valido 0 mbar, timeout e lettura precedente ormai vecchia distinguibili su dashboard ed export
        let dpDef = byId["ecm_dpf_diff_pressure"]!
        var hZero = ChannelHealth(parameterId: dpDef.id)
        let tZero = Date()
        hZero.totalRequests = 1
        hZero.recordValidSample(value: 0.0, rawHex: "62 18 E2 80 00", rawInt: 32768, at: tZero, latencyMs: 88)
        let dispZero = hZero.displayState(at: tZero.addingTimeInterval(0.3), staleThresholdSec: 3.0)
        if case .validFresh(let zVal, _, _, let zInt) = dispZero {
            XCTAssertEqual(zVal, 0.0)
            XCTAssertEqual(zInt, 32768)
        } else { XCTFail("0 mbar valido deve risultare validFresh") }

        var hTimeout = ChannelHealth(parameterId: dpDef.id)
        hTimeout.totalRequests = 1
        hTimeout.recordFailedAttempt(status: .timeout(timeoutSec: 2.8), rawHex: "", at: tZero)
        let dispTimeout = hTimeout.displayState(at: tZero.addingTimeInterval(0.3), staleThresholdSec: 3.0)
        if case .absent(let reason, _) = dispTimeout {
            XCTAssertTrue(reason.contains("Timeout"))
        } else { XCTFail("Timeout senza campione precedente deve risultare absent") }

        let dispStale = hZero.displayState(at: tZero.addingTimeInterval(12.0), staleThresholdSec: 3.0)
        if case .staleLastValid(let sVal, let sAge, _, _, _) = dispStale {
            XCTAssertEqual(sVal, 0.0)
            XCTAssertGreaterThan(sAge, 10.0)
        } else { XCTFail("Lettura precedente oltre soglia deve risultare staleLastValid") }

        let exportSess = RecordedSession(
            titleIt: "Distinzione 0mbar Timeout Scaduto",
            isExampleReplay: true,
            vehicleModel: "Stelvio",
            variantId: "stelvio-949-22jtdm-210-e6b-g142",
            vin: "ZARFAHBN0J7000000",
            adapterName: "KONNWEI",
            ecuIdentities: [],
            dtcs: [],
            samples: [
                SamplePoint(parameterId: dpDef.id, timestamp: tZero, elapsedSec: 1.0, value: 0.0, rawHex: "62 18 E2 80 00", rawInteger: 32768, requestedCommandHex: "2218E2", latencyMs: 88, freshness: .fresh, attemptStatus: .valid),
                SamplePoint(parameterId: dpDef.id, timestamp: tZero.addingTimeInterval(4.0), elapsedSec: 5.0, value: nil, rawHex: "", requestedCommandHex: "2218E2", latencyMs: 2800, freshness: .missing(reasonIt: "Timeout"), attemptStatus: .timeout(timeoutSec: 2.8)),
                SamplePoint(parameterId: dpDef.id, timestamp: tZero.addingTimeInterval(12.0), elapsedSec: 13.0, value: 0.0, rawHex: "62 18 E2 80 00", rawInteger: 32768, requestedCommandHex: "2218E2", latencyMs: 88, freshness: .stale(ageSeconds: 12.0))
            ],
            channelHealthSnapshot: [hZero]
        )
        let csvOut = ReportExporter.exportCSV(session: exportSess, parametersById: byId)
        XCTAssertTrue(csvOut.contains("MISURATO_SENSORE,0.0000,mbar,62 18 E2 80 00,32768"))
        XCTAssertTrue(csvOut.contains("DATO_ASSENTE,,mbar,,,2800.0,,MANCANTE,Timeout"))
        XCTAssertTrue(csvOut.contains("PRECEDENTE_SCADUTO,0.0000,mbar,62 18 E2 80 00,32768"))

        // CRITERIO 4: Replay con rigenerazione attiva + interruzione connessione -> "Esito indeterminato"
        var discMon = DPFRegenMonitor()
        _ = discMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 40, "ecm_dpf_temp_up": 610, "ecm_fuel_after": 9.5], at: tZero)
        let activeConfirm = discMon.update(values: ["ecm_rpm": 2050, "ecm_dpf_regen_progress": 52, "ecm_dpf_temp_up": 622, "ecm_fuel_after": 9.2], at: tZero.addingTimeInterval(2))
        XCTAssertEqual(activeConfirm.snapshot.phase, .active)
        let afterDisc = discMon.handleConnectionInterruption(reasonIt: "Caduta connessione BLE simulata", at: tZero.addingTimeInterval(4))
        XCTAssertEqual(afterDisc.snapshot.phase, .indeterminate)
        XCTAssertEqual(afterDisc.snapshot.statusHeadlineIt, "Esito indeterminato")
        XCTAssertEqual(afterDisc.event?.kind, .indeterminate)

        // CRITERIO 5 / REQ 5: Pagella con fuliggine e intasamento disponibili ma ΔP assente -> "DPF — dati parziali. Pressione differenziale assente"
        let partialHealth = VehicleHealthEvaluator.evaluate(
            latestValues: ["ecm_dpf_soot_grams": 33.8, "ecm_dpf_clogging_pct": 93.7],
            koeoValues: [:],
            dtcs: [],
            ecuStates: []
        )
        let dpfSub = try XCTUnwrap(partialHealth.subsystems.first { $0.id == "health_dpf" })
        XCTAssertEqual(dpfSub.status, .partialData)
        XCTAssertEqual(dpfSub.summaryIt, "DPF — dati parziali. Pressione differenziale assente")

        // REQ 4: Coppie sincrone (vicine vs distanti nel tempo) e Zero KOEO guidato
        let pAligned = PairedSignalEvaluator.evaluateAll(samplesByParamId: [
            "ecm_boost_target": SamplePoint(parameterId: "ecm_boost_target", timestamp: tZero, elapsedSec: 1.0, value: 1300, rawHex: "62 19 59 85 14", latencyMs: 90, freshness: .fresh),
            "ecm_boost_measured": SamplePoint(parameterId: "ecm_boost_measured", timestamp: tZero.addingTimeInterval(0.15), elapsedSec: 1.15, value: 1280, rawHex: "62 19 5A 85 00", latencyMs: 90, freshness: .fresh)
        ])
        XCTAssertEqual(pAligned.first?.status, .aligned)
        XCTAssertEqual(pAligned.first?.deviationMeasuredMinusTarget ?? 0, -20.0, accuracy: 0.01)

        let pSkewed = PairedSignalEvaluator.evaluateAll(samplesByParamId: [
            "ecm_boost_target": SamplePoint(parameterId: "ecm_boost_target", timestamp: tZero, elapsedSec: 1.0, value: 1300, rawHex: "62 19 59 85 14", latencyMs: 90, freshness: .fresh),
            "ecm_boost_measured": SamplePoint(parameterId: "ecm_boost_measured", timestamp: tZero.addingTimeInterval(3.5), elapsedSec: 4.5, value: 1280, rawHex: "62 19 5A 85 00", latencyMs: 90, freshness: .fresh)
        ])
        XCTAssertEqual(pSkewed.first?.status, .excessiveSkew)
        XCTAssertNil(pSkewed.first?.deviationMeasuredMinusTarget)
    }

    func test13_OpenSourceGiorgioUpgrades_Catalog133_Broadcast04B2And05AE_BCM1902Filter_NRC78_IPCService_RFHUBKeys_And_ProxiInspector() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        // 1. Catalogo esteso: 18 moduli Giorgio (C1-CAN / C2-CAN A6 / BH-CAN A5) e 133 parametri (inclusi Continental DCU 18DA01F1 e open-source PIDs)
        XCTAssertEqual(bundle.modules.count, 18)
        XCTAssertGreaterThanOrEqual(bundle.parameters.count, 133)
        XCTAssertEqual(byId["cand_scr_adblue_level"]?.canRequestHeader, "18DA01F1")
        XCTAssertEqual(byId["cand_scr_adblue_level"]?.didOrPidHex, "D97C")
        XCTAssertEqual(byId["cand_scr_adblue_liters"]?.canRequestHeader, "18DA01F1")
        XCTAssertNotNil(byId["ecm_ibs_charge_pct"])
        XCTAssertNotNil(byId["ecm_fuel_tank_liters"])
        XCTAssertNotNil(byId["ipc_service_km_remaining"])
        XCTAssertNotNil(byId["rfhub_tpms_sf_fl"])
        XCTAssertNotNil(byId["calc_km_since_oil_change"])

        // Verifica calcolo km dall'ultimo cambio olio
        let kmSinceOil = AppCalculatedEvaluator.evaluate(
            definitionId: "calc_km_since_oil_change",
            valuesByParamId: ["ecm_odometer": 118_420.5, "ecm_oil_last_change_km": 108_400.0]
        )
        XCTAssertEqual(kmSinceOil ?? -1, 10_020.5, accuracy: 0.01)

        // 2. ISO-TP: filtraggio NRC 0x78 (ResponsePending) prima della risposta finale e pass-through frame broadcast 11-bit (4B2, 5AE)
        let pendingThenValid = ISOTPReassembler.parseRawELMResponse(
            "18DAF140 03 7F 22 78\r18DAF140 04 62 01 31 02>",
            defaultHeader: "18DAF140"
        )
        XCTAssertEqual(pendingThenValid.count, 1)
        XCTAssertEqual(pendingThenValid.first?.payload, [0x62, 0x01, 0x31, 0x02])

        let broadcast4B2 = ISOTPReassembler.parseRawELMResponse("4B2 00 4C 81 C0 00 00 00 00>", defaultHeader: "4B2")
        XCTAssertEqual(broadcast4B2.count, 1)
        XCTAssertEqual(broadcast4B2.first?.canSourceHeader, "4B2")
        XCTAssertEqual(broadcast4B2.first?.payload.count, 8)

        // 3. BCM $19 02: scarto record non-guasto con solo 0x40 (testNotCompletedSinceLastClear) e conservazione FTB (es. P244B-00)
        let mixed1902Payload: [UInt8] = [
            0x59, 0x02, 0xAF,
            0x90, 0x11, 0x15, 0x40, // B1011-15 con solo 0x40 -> NON è un guasto, va ignorato
            0x90, 0x12, 0x00, 0x10, // B1012-00 con solo 0x10 -> NON è un guasto, va ignorato
            0x24, 0x4B, 0x00, 0x2F  // P244B-00 con 0x2F -> guasto reale confermato/attivo
        ]
        let decodedDTCs = DTCDecoder.decodeUDS1902(payload: mixed1902Payload, ecu: "BCM", catalog: bundle.dtcs)
        XCTAssertEqual(decodedDTCs.count, 1)
        XCTAssertEqual(decodedDTCs.first?.displayCodeWithFTB, "P244B-00")

        // 4. Decodifica broadcast C1-CAN 0x4B2 (Pressione/Temperatura Olio) e 0x5AE (DPF & NSC Euro 6b) + sessione passiva ELM
        let dec4B2 = try XCTUnwrap(C1CANBroadcastDecoder.decode04B2([0x00, 0x4C, 0x21, 0xC0, 0x00, 0x00, 0x00, 0x00]))
        XCTAssertEqual(dec4B2.oilPressureBar, 3.8, accuracy: 0.01)
        XCTAssertEqual(dec4B2.oilTempC, 95.0, accuracy: 0.01)
        XCTAssertFalse(dec4B2.minWarning)

        let dec5AENSC = try XCTUnwrap(C1CANBroadcastDecoder.decode05AE([0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00]))
        XCTAssertEqual(dec5AENSC.modeRaw, 3)
        XCTAssertTrue(dec5AENSC.modeDescriptionIt.contains("NSC De-NOx"))

        let template = try XCTUnwrap(bundle.replaySessions.first)
        let replay = ReplayTransport(template: template)
        _ = try await replay.connect(adapterId: "OS-TEST")
        let driver = ELM327SessionDriver(transport: replay)
        _ = try await driver.initializeELM()

        let c1Snap = await driver.readPassiveC1CANBroadcastSnapshot()
        XCTAssertEqual(c1Snap.oilPressureBar ?? -1, 2.8, accuracy: 0.01)
        XCTAssertEqual(c1Snap.oilTemperatureC ?? -999, 82.0, accuracy: 0.01)
        XCTAssertEqual(c1Snap.dpfRegenModeRaw, 0)
        let historyAfterBroadcast = await replay.sentCommandsHistory
        XCTAssertTrue(historyAfterBroadcast.suffix(4).contains("ATSP7"), "Il driver deve sempre ripristinare ATSP7 UDS 29-bit dopo ATMA 11-bit")

        // 5. Storico Service IPC (data BCD 222801) & Audit Sicurezza Chiavi RFHUB (220102, incluso alert >2 chiavi e modalità skip immobilizer)
        let frFull = await ECUDeepInspectionService.readFlightRecorder(driver: driver, includeRFHUBKeyAudit: true)
        XCTAssertEqual(frFull.ipcServiceHistory?.lastServiceDateFormatted, "15/03/2026")
        XCTAssertEqual(frFull.ipcServiceHistory?.totalServicesCount, 7)
        XCTAssertEqual(frFull.ipcServiceHistory?.kmRemainingToNextService ?? -1, 20_000.0, accuracy: 0.1)
        XCTAssertEqual(frFull.ipcServiceHistory?.daysRemainingToNextService, 330)
        XCTAssertEqual(frFull.rfhubSecurityAudit?.programmedKeysCount, 2)
        XCTAssertNil(frFull.rfhubSecurityAudit?.securityWarningIt)

        let extraKeyAudit = RFHUBSecurityAuditSnapshot(programmedKeysCount: 3, lastUsedKeySlot: 3, programmedRemotesCount: 3, lastUsedRemoteSlot: 3)
        XCTAssertNotNil(extraKeyAudit.securityWarningIt)

        let frSkippedRF = await ECUDeepInspectionService.readFlightRecorder(driver: driver, includeRFHUBKeyAudit: false)
        XCTAssertNil(frSkippedRF.rfhubSecurityAudit)

        // 6. Ispettore Backup PROXI in Sola Lettura (157 byte pre-MY20, Byte 88 CC warning, Byte 156 bit 4 Euro paddle safe bitmask)
        var proxiBytes = [UInt8](repeating: 0x00, count: 157)
        proxiBytes[57] = 0x02 // Byte 58: comfort windows ON
        proxiBytes[62] = 0x03 // Byte 63: 80Ah 680A Diesel
        proxiBytes[87] = 0xCC // Byte 88: DNA + Race Tipo 2
        proxiBytes[114] = 0x15 // Byte 115: Dual USB CarPlay
        proxiBytes[125] = 0x00 // Byte 126: After-wipe ON (bit 5 = 0)
        proxiBytes[155] = 0x14 // Byte 156: NAFTA paddle (bit 4 = 1) + nibble 0x04 preservato
        let proxiHex = proxiBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let proxiReport = try XCTUnwrap(ProxiConfigurationInspector.inspectHexBackup(proxiHex))
        XCTAssertEqual(proxiReport.byteCount, 157)
        XCTAssertGreaterThanOrEqual(proxiReport.decodedFindings.count, 6)
        XCTAssertTrue(proxiReport.warningsIt.contains { $0.contains("Byte 88 = CC") })
        XCTAssertEqual(ProxiConfigurationInspector.computeSingleBitChange(originalByte: 0x14, bitIndex: 4, setHigh: false), 0x04)

        // 7. Export AI llms.txt & JSON includono Broadcast C1-CAN, Storico IPC, Audit RFHUB e FTB DTC
        let exportSession = RecordedSession(
            titleIt: "OpenSource Upgrade Export",
            isExampleReplay: true,
            vehicleModel: "Alfa Romeo Stelvio 2.2 JTDm (949)",
            variantId: "stelvio-949-22jtdm-210-e6b-g142",
            vin: "ZARFAHBN0J7000000",
            adapterName: "KONNWEI",
            ecuIdentities: [],
            dtcs: decodedDTCs,
            flightRecorder: frFull,
            c1BroadcastSnapshot: c1Snap
        )
        let aiMd = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: exportSession, parametersById: byId)
        let aiJson = LLMDiagnosticExporter.exportStructuredAIJSON(session: exportSession, parametersById: byId)
        XCTAssertTrue(aiMd.contains("0x4B2") && aiMd.contains("2.8 bar") && aiMd.contains("15/03/2026") && aiMd.contains("P244B-00"))
        XCTAssertTrue(aiJson.contains("oilPressureBar") && (aiJson.contains("15\\/03\\/2026") || aiJson.contains("15/03/2026")))
    }

    func test14_PIDAuditFixes_Spaceless11Bit_FuelFull100_LiveCAN11Polling_And_CalcAutoDeps() async throws {
        let bundle = try CatalogLoader.loadBundledCatalog()
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        // 1. Catalogo completo (153 parametri, 147 verificati/SAE)
        XCTAssertGreaterThanOrEqual(bundle.parameters.count, 153)
        XCTAssertEqual(byId["cand_eps_steering_angle"]?.verificationLevel, .candidateUnverified)
        XCTAssertEqual(byId["cand_ecm_dpf_flow_resistance"]?.verificationLevel, .candidateUnverified)

        // 2. Parsing frame CAN 11-bit senza spazi (ATH1 + ATS0) + BUFFER FULL / STOPPED
        let spaceless4B2 = ISOTPReassembler.parseRawELMResponse("4B228381E8000000000\rSTOPPED>", defaultHeader: "4B2")
        let valid4B2 = try XCTUnwrap(spaceless4B2.first { $0.canSourceHeader == "4B2" && $0.payload.count == 8 })
        let dec4B2 = try XCTUnwrap(C1CANBroadcastDecoder.decode04B2(valid4B2.payload))
        XCTAssertEqual(dec4B2.oilPressureBar, 2.8, accuracy: 0.01)
        XCTAssertEqual(dec4B2.oilTempC, 82.0, accuracy: 0.01)

        let spaceless5AE = ISOTPReassembler.parseRawELMResponse("5AE00000000000C0000\rBUFFER FULL>", defaultHeader: "5AE")
        let valid5AE = try XCTUnwrap(spaceless5AE.first { $0.canSourceHeader == "5AE" && $0.payload.count == 8 })
        let dec5AE = try XCTUnwrap(C1CANBroadcastDecoder.decode05AE(valid5AE.payload))
        XCTAssertEqual(dec5AE.modeRaw, 3)

        // 3. Fix sentinella 0xFF (255) su serbatoio gasolio pieno al 100% (58 L) e range 222006 (655.34 s)
        let fuelPct100 = ParameterDecoder.decode(payload: [0x62, 0x10, 0x01, 0xFF], definition: byId["ecm_fuel_tank_pct"]!)
        guard case .valid(let pctVal, _, _) = fuelPct100 else { return XCTFail("Serbatoio 100% (0xFF) non deve essere scartato come sentinella") }
        XCTAssertEqual(pctVal, 100.0, accuracy: 0.05)

        let fuelLit58 = ParameterDecoder.decode(payload: [0x62, 0x10, 0x01, 0xFF], definition: byId["ecm_fuel_tank_liters"]!)
        guard case .valid(let litVal, _, _) = fuelLit58 else { return XCTFail("Serbatoio 58 L (0xFF) non deve essere scartato") }
        XCTAssertEqual(litVal, 58.0, accuracy: 0.05)

        let obdFuel100 = ParameterDecoder.decode(payload: [0x41, 0x2F, 0xFF], definition: byId["obd_fuel_level_012f"]!)
        guard case .valid(let obdPct, _, _) = obdFuel100 else { return XCTFail("OBD 012F 100% (0xFF) non deve essere scartato") }
        XCTAssertEqual(obdPct, 100.0, accuracy: 0.05)

        let overrevMax = ParameterDecoder.decode(payload: [0x62, 0x20, 0x06, 0xFF, 0xFE], definition: byId["ecm_overrev_time_s"]!)
        guard case .valid(let overrevSec, _, _) = overrevMax else { return XCTFail("222006 raw=65534 (655.34s) deve rientrare in maxValid") }
        XCTAssertEqual(overrevSec, 655.34, accuracy: 0.01)

        // 4. Nuovi PID danardi78: 0175 (multi-frame), 22193A (signed), 221B0C (UInt32), 221B0D (byte H), 22083C (EPS signed/16)
        let turbo0175Def = try XCTUnwrap(byId["obd_turbo_temp_0175"])
        XCTAssertFalse(turbo0175Def.isSingleFrameISOTP)
        let turbo0175 = ParameterDecoder.decode(payload: [0x41, 0x75, 0x03, 0x00, 0x00, 0x00, 0x00, 0x10, 0x04], definition: turbo0175Def)
        guard case .valid(let turboTempC, _, _) = turbo0175 else { return XCTFail("0175 byte F,G decode fallita") }
        XCTAssertEqual(turboTempC, 370.0, accuracy: 0.05)

        let overboost = ParameterDecoder.decode(payload: [0x62, 0x19, 0x3A, 0xFB, 0x50], definition: byId["ecm_overboost_valve"]!)
        guard case .valid(let obVal, _, _) = overboost else { return XCTFail("22193A signed decode fallita") }
        XCTAssertEqual(obVal, -12.0, accuracy: 0.01)

        let ssPerm = ParameterDecoder.decode(payload: [0x62, 0x1B, 0x0C, 0x00, 0x01, 0x02, 0x03], definition: byId["ecm_start_stop_perm_off"]!)
        guard case .valid(let ssPermVal, _, _) = ssPerm else { return XCTFail("221B0C UInt32 decode fallita") }
        XCTAssertEqual(ssPermVal, 66051.0, accuracy: 0.01)

        let ssTempDef = try XCTUnwrap(byId["ecm_start_stop_temp_off"])
        XCTAssertFalse(ssTempDef.isSingleFrameISOTP)
        let ssTemp = ParameterDecoder.decode(payload: [0x62, 0x1B, 0x0D, 0, 0, 0, 0, 0, 0, 0, 0x05], definition: ssTempDef)
        guard case .valid(let ssTempVal, _, _) = ssTemp else { return XCTFail("221B0D byte H decode fallita") }
        XCTAssertEqual(ssTempVal, 5.0, accuracy: 0.01)

        let steer = ParameterDecoder.decode(payload: [0x62, 0x08, 0x3C, 0xFF, 0xE0], definition: byId["cand_eps_steering_angle"]!)
        guard case .valid(let steerDeg, _, _) = steer else { return XCTFail("22083C EPS signed/16 decode fallita") }
        XCTAssertEqual(steerDeg, -2.0, accuracy: 0.01)

        // 5. Polling live canali CAN11 (0x4B2 deduplicato + 0x5AE) + auto-dipendenze CALC (solo calc_power_cv selezionato)
        let template = try XCTUnwrap(bundle.replaySessions.first)
        let replay = ReplayTransport(template: template)
        _ = try await replay.connect(adapterId: "LIVE-CAN11-TEST")
        await replay.setFrameIndex(1)
        let driver = ELM327SessionDriver(transport: replay)
        _ = try await driver.initializeELM()

        let can11Samples = await driver.pollParameters(
            [byId["can_oil_pressure_bar"]!, byId["can_oil_temp_c"]!, byId["can_dpf_regen_mode"]!],
            sessionStart: Date(),
            cycleIndex: 0,
            allCatalogParameters: bundle.parameters
        )
        XCTAssertEqual(can11Samples.count, 3)
        XCTAssertEqual(can11Samples.first(where: { $0.parameterId == "can_oil_pressure_bar" })?.value ?? -1, 2.8, accuracy: 0.01)
        XCTAssertEqual(can11Samples.first(where: { $0.parameterId == "can_oil_temp_c" })?.value ?? -999, 82.0, accuracy: 0.01)
        XCTAssertEqual(can11Samples.first(where: { $0.parameterId == "can_dpf_regen_mode" })?.value ?? -1, 0.0, accuracy: 0.01)
        let liveBroadcast = await driver.lastBroadcastSnapshot
        XCTAssertEqual(liveBroadcast?.oilPressureBar ?? -1, 2.8, accuracy: 0.01)

        // Selezione del solo canale CALC `calc_power_cv` -> deve auto-interrogare TCM 221018 + ECM 221000 e restituire valore valido
        let calcOnlyTransport = ReplayTransport(template: template)
        _ = try await calcOnlyTransport.connect(adapterId: "CALC-DEP-TEST")
        await calcOnlyTransport.setFrameIndex(1)
        let calcDriver = ELM327SessionDriver(transport: calcOnlyTransport)
        _ = try await calcDriver.initializeELM()
        let calcSamples = await calcDriver.pollParameters(
            [byId["calc_power_cv"]!],
            sessionStart: Date(),
            cycleIndex: 0,
            allCatalogParameters: bundle.parameters
        )
        XCTAssertEqual(calcSamples.count, 1)
        XCTAssertNotNil(calcSamples.first?.value, "calc_power_cv deve calcolarsi risolvendo automaticamente tcm_torque_nm ed ecm_rpm")

        // 6. Pagella salute: pressione olio 0x4B2 bassa a motore acceso -> stato critico
        let lowOilHealth = VehicleHealthEvaluator.evaluate(
            latestValues: ["ecm_rpm": 1500.0, "ecm_coolant_temp": 88.0, "ecm_oil_degradation": 75.0, "can_oil_pressure_bar": 0.8, "can_oil_temp_c": 95.0],
            koeoValues: [:],
            dtcs: [],
            ecuStates: []
        )
        let oilSub = try XCTUnwrap(lowOilHealth.subsystems.first { $0.id == "health_oil_therm" })
        XCTAssertEqual(oilSub.status, .critical)
        XCTAssertTrue(oilSub.measuredSignalsIt.contains("P.Olio 0.8 bar"))
    }
}
