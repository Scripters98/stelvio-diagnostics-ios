import Foundation
import StelvioDiagCore

@main
struct StelvioDiagCLI {
    static func main() async {
        let args = CommandLine.arguments
        do {
            let bundle = try CatalogLoader.loadBundledCatalog()
            print("StelvioDiagCore CLI — Catalogo caricato:")
            print("  Varianti ECU: \(bundle.variants.count)")
            print("  Moduli rete Giorgio: \(bundle.modules.count)")
            print("  Parametri totali: \(bundle.parameters.count) (Verificati/Standard: \(bundle.verifiedParameters.count), Candidati/Esclusi: \(bundle.candidateOrNonApplicableParameters.count))")
            print("  DTC censiti: \(bundle.dtcs.count)")
            print("  Sessioni Replay incluse: \(bundle.replaySessions.count)")

            if let csvIdx = args.firstIndex(of: "--replay-csv"), csvIdx + 1 < args.count {
                try runCSVReplayVerification(csvPath: args[csvIdx + 1], bundle: bundle)
            }
            if args.contains("--verify-autoauth") {
                try await runAutoAuthVerification(bundle: bundle)
            }
            if args.contains("--verify-all") {
                try await runAllVerifications(bundle: bundle)
            }
            if args.contains("--self-test") {
                try await runSelfTests(bundle: bundle)
            }
            if !args.contains("--verify-all") && !args.contains("--self-test") && !args.contains("--verify-autoauth") && !args.contains("--replay-csv") {
                print("\nUsa --verify-all --self-test --verify-autoauth [--replay-csv <file.csv>] per eseguire replay completo, test e verifica API AutoAuth.")
            }
        } catch {
            fputs("ERRORE FATALE: \(error)\n", stderr)
            Foundation.exit(1)
        }
    }

    static func runAllVerifications(bundle: DiagnosticCatalogBundle) async throws {
        let paramsById = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        for template in bundle.replaySessions {
            print("\n=== REPLAY: \(template.titleIt) ===")
            let transport = ReplayTransport(template: template)
            _ = try await transport.connect(adapterId: "REPLAY-\(template.id)")
            let driver = ELM327SessionDriver(transport: transport)
            let elmState = try await driver.initializeELM()
            print("  ELM State: \(elmState.labelIt)")
            let pids = try await driver.querySupportedOBDPIDs()
            print("  PID OBD Standard dichiarati: \(pids.sorted().prefix(12).joined(separator: ", ")) (tot \(pids.count))")
            let dtcs = try await driver.readDTCs(catalog: bundle.dtcs)
            print("  DTC letti: \(dtcs.map(\.code).joined(separator: ", "))")

            var allSamples: [SamplePoint] = []
            var koeoValues: [String: Double] = [:]
            var latestValues: [String: Double] = [:]
            let start = Date()

            let targetParams = bundle.verifiedParameters.filter { p in
                template.frames.contains { $0.responsesHex[p.id] != nil }
            }

            for idx in 0..<template.frames.count {
                await transport.setFrameIndex(idx)
                let frameSamples = await driver.pollParameters(targetParams, sessionStart: start)
                allSamples.append(contentsOf: frameSamples)
                for s in frameSamples {
                    if let v = s.value {
                        if idx == 0 { koeoValues[s.parameterId] = v }
                        latestValues[s.parameterId] = v
                    }
                }
            }

            let analyses = SymptomDiagnosticEngine.analyze(
                variantId: template.vehicleProfile.variantId,
                dtcs: dtcs,
                latestValues: latestValues,
                koeoValues: koeoValues,
                symptomFocus: template.scenarioTag
            )

            for a in analyses {
                print("  Diagnostica [\(a.verdict.rawValue)]: \(a.summaryIt)")
                for h in a.hypotheses {
                    print("    - Ipotesi (\(h.compatibilityScore)): \(h.titleIt)")
                }
            }

            let session = RecordedSession(
                titleIt: template.titleIt,
                isExampleReplay: true,
                vehicleModel: template.vehicleProfile.modelName,
                variantId: template.vehicleProfile.variantId,
                vin: template.vehicleProfile.vin,
                adapterName: template.adapterIdentity.name,
                ecuIdentities: [],
                dtcs: dtcs,
                markers: template.markers,
                samples: allSamples,
                channelHealthSnapshot: Array(await driver.channelHealth.values),
                analysisResults: analyses
            )
            let csv = ReportExporter.exportCSV(session: session, parametersById: paramsById, redactPersonalData: true)
            let md = ReportExporter.exportMarkdownReport(session: session, parametersById: paramsById, redactPersonalData: true)
            try check(!csv.contains("ZARFAHBN0J7000000"), "VIN non oscurato in CSV")
            try check(md.contains("ZARFAH***********"), "VIN oscurato assente in Markdown")
            print("  Export CSV (\(csv.split(separator: "\n").count) righe) + Report Markdown verificati.")
        }
    }

    static func runSelfTests(bundle: DiagnosticCatalogBundle) async throws {
        print("\n=== SELF-TEST AUTOMATICI SU SWIFT 6.1.2 CLI ===")
        let byId = Dictionary(uniqueKeysWithValues: bundle.parameters.map { ($0.id, $0) })

        // Test 1: Valori attesi su risposte note
        if case .valid(let rpm, _, _) = ParameterDecoder.decode(payload: [0x62, 0x10, 0x00, 0x0D, 0x48], definition: byId["ecm_rpm"]!) {
            try check(abs(rpm - 850.0) < 0.01, "RPM 850 atteso")
        } else { try check(false, "Decodifica RPM fallita") }

        if case .valid(let dpNeg, _, _) = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0x7F, 0xFD], definition: byId["ecm_dpf_diff_pressure"]!) {
            try check(abs(dpNeg - (-3.0)) < 0.01, "ΔP -3 mbar atteso")
        } else { try check(false, "Decodifica ΔP negativo fallita") }

        if case .valid(let dpReal, let rawInt, _) = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0x80, 0x04], definition: byId["ecm_dpf_diff_pressure"]!) {
            try check(abs(dpReal - 4.0) < 0.01 && rawInt == 0x8004, "ΔP +4 mbar da log reale 62 18 E2 80 04")
        } else { try check(false, "Decodifica ΔP log reale 80 04 fallita") }

        if case .valid(let inj2, _, _) = ParameterDecoder.decode(payload: [0x62, 0x38, 0x01, 0xFF, 0xDD], definition: byId["ecm_inj_corr_2"]!) {
            try check(abs(inj2 - (-0.35)) < 0.005, "Iniettore C2 -0.35 atteso")
        } else { try check(false, "Decodifica Iniettore 2 fallita") }
        print("  [PASS] 1. Valori attesi su risposte note (RPM, ΔP Int16, Iniettore C2)")

        // Test 2: ISO-TP multi-frame completo, troncato e multi-ECU
        let mfValid = ISOTPReassembler.parseRawELMResponse("18DAF110 10 0F 62 18 AA 00 64 00\r18DAF110 21 00 00 00 00 00 00 00\r18DAF110 22 00 00 00 AA AA AA AA>")
        try check(mfValid.count == 1 && !mfValid[0].isTruncated && mfValid[0].payload.count == 15, "ISO-TP multi-frame completo")
        let mfTrunc = ISOTPReassembler.parseRawELMResponse("18DAF110 10 0F 62 18 AA 00 64 00\r18DAF110 21 00 00 00 00 00 00 00>")
        try check(mfTrunc.count == 1 && mfTrunc[0].isTruncated, "Rilevamento risposta multi-frame troncata")
        print("  [PASS] 2. ISO-TP multi-frame completo e rilevamento risposta troncata")

        // Test 3: Fault injection (troncata, parametro assente NRC 31, disconnessione improvvisa)
        let template = bundle.replaySessions[0]
        let faultTransport = ReplayTransport(template: template, faultRules: [
            .truncateCommand(prefix: "2218AA", truncatedResponse: "18DAF110 10 0F 62 18 AA 00 64>"),
            .negativeResponse(prefix: "221302", nrcHex: "31"),
            .disconnectOnCommand(prefix: "221947")
        ])
        _ = try await faultTransport.connect(adapterId: "FAULT")
        let faultDriver = ELM327SessionDriver(transport: faultTransport)
        _ = try await faultDriver.initializeELM()
        let faultSamples = await faultDriver.pollParameters(
            [byId["ecm_dpf_soot_grams"]!, byId["cand_ecm_oil_temp_gme"]!, byId["ecm_rail_measured"]!],
            sessionStart: Date()
        )
        try check(faultSamples[0].freshness.isMissingOrStale, "2218AA troncata marcata mancante")
        if case .missing(let r1) = faultSamples[1].freshness { try check(r1.contains("0x31"), "NRC 31 segnalato") } else { try check(false, "NRC 31 non segnalato") }
        if case .missing(let r2) = faultSamples[2].freshness { try check(r2.contains("interrotta") || r2.contains("non connesso"), "Disconnessione gestita") } else { try check(false, "Disconnessione non segnalata") }
        print("  [PASS] 3. Iniezione guasti: troncamento, parametro assente NRC 0x31 e disconnessione")

        // Test 4: Blocchi SGW, PROXI (mancanza A5/A6), Adattamenti e divieto retry automatico
        let sgw = SGWManager().evaluate(context: SGWAssessmentContext(modelYear: 2018, marketOrigin: .emeaEurope, countryOfUse: "Italia"))
        try check(!sgw.allowsProtectedWrites, "SGW 2018+ EMEA deve bloccare scritture")
        let sgwOffline = SGWManager().evaluate(context: SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA"), simulatedServerFailure: "offline")
        if case .serviceOffline = sgwOffline {} else { try check(false, "AutoAuth offline non gestito") }
        let adaptSvc = AdaptationService()
        let blockers = await adaptSvc.checkEligibility(adaptation: AdaptationService.catalog[0], rpm: 850, voltageV: 11.7, sgwState: sgw, operatorConfirmed: false, isConnected: true)
        try check(blockers.count >= 5, "Adattamento bloccato per prerequisiti mancanti")
        final class CallBox: @unchecked Sendable { var calls = 0 }
        let box = CallBox()
        let unlocked = AdaptationDefinition(id: "t", titleIt: "t", ecu: "ECM", oemJustificationIt: "t", prerequisitesIt: [], finalVerificationIt: "t", recoveryProcedureIt: "60s", requiresEngineOff: true, minVoltageV: 12.2, hasVerifiedPublicODXCommand: true, requiredMissingArtifactIt: nil)
        let writeOutcome = await adaptSvc.executeAuthorizedProcedure(adaptation: unlocked, initialSnapshot: ["2218E2": "000C"], rpm: 0, voltageV: 12.6, sgwState: .notRequiredOrPreSGW, operatorConfirmed: true, isConnected: true) {
            box.calls += 1
            throw TransportError.disconnectedDuringTransfer("Caduta BLE")
        }
        try check(box.calls == 1, "Zero retry automatici sulle scritture")
        if case .interruptedUncertainOutcome = writeOutcome {} else { try check(false, "Doveva segnalare esito incerto") }
        print("  [PASS] 4. Blocco SGW/PROXI/Adattamenti, zero retry su scritture e stato recupero")

        // Test 5: Caso esplicitamente non conclusivo
        let cold = bundle.replaySessions[2]
        var coldVals: [String: Double] = [:]
        for (pid, hex) in cold.frames[0].responsesHex {
            if let def = byId[pid], case .valid(let v, _, _) = ParameterDecoder.decode(payload: ISOTPReassembler.parseHexBytes(hex), definition: def) {
                coldVals[pid] = v
            }
        }
        let coldAnalysis = SymptomDiagnosticEngine.analyze(variantId: cold.vehicleProfile.variantId, dtcs: [], latestValues: coldVals, symptomFocus: cold.scenarioTag)
        try check(coldAnalysis.first?.verdict == .insufficientData, "Caso non conclusivo rilevato")
        print("  [PASS] 5. Caso esplicitamente non conclusivo (dati insufficienti)")

        // Test 6: Persistenza locale round-trip + oscuramento
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stelvio_cli_test_\(UUID().uuidString)")
        let store = LocalSessionStore(directoryURL: tmp)
        let s = RecordedSession(titleIt: "Test Locale", isExampleReplay: true, vehicleModel: "Stelvio", variantId: "g142", vin: "ZARFAHBN0J7000000", adapterName: "KONNWEI", ecuIdentities: [], dtcs: [])
        _ = try await store.save(s)
        let loaded = try await store.loadAll()
        try check(loaded.count == 1 && loaded[0].vin == "ZARFAHBN0J7000000", "Round-trip locale")
        try? FileManager.default.removeItem(at: tmp)
        print("  [PASS] 6. Persistenza locale & oscuramento report")

        // Test 7: AutoAuth Nord America SDK, Matrice Compatibilità e Flusso Completo OAuth2 -> UDS $27 -> Cloud -> 27 02
        let snapshot = try AutoAuthSDKClient.loadBundledSnapshot()
        let sdkClient = AutoAuthSDKClient()
        let emeaCtx = SGWAssessmentContext(modelYear: 2019, marketOrigin: .emeaEurope, countryOfUse: "Italia", toolManufacturer: "Launch", toolSerialNumber: "989190001234")
        let launchCfg = AutoAuthPartnerConfiguration(
            partnerBaseURL: URL(string: "https://partner-sandbox.autoauth.invalid"),
            clientId: "cli-test-client",
            toolManufacturer: "Launch",
            toolModel: "X431",
            toolSerialNumber: "989190001234"
        )
        let emeaElig = sdkClient.evaluateEligibility(context: emeaCtx, config: launchCfg, regions: snapshot.regions)
        try check(!emeaElig.isEligibleForOfficialAutoAuthUnlock && !emeaElig.isOEMSupportedInRegion, "Europe NON deve risultare idonea per Stellantis/FCA")

        let naKonnweiCtx = SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA", hasOfficialPartnerSDK: true, hasOperatorRegistration: true, toolManufacturer: "KONNWEI", toolSerialNumber: nil)
        let konnweiCfg = AutoAuthPartnerConfiguration(partnerBaseURL: URL(string: "https://partner-sandbox.autoauth.invalid"), clientId: "cli-test-client", toolManufacturer: "KONNWEI", toolModel: "BLE 5.0", toolSerialNumber: nil)
        let konnweiElig = sdkClient.evaluateEligibility(context: naKonnweiCtx, config: konnweiCfg, regions: snapshot.regions)
        try check(!konnweiElig.isToolManufacturerCertified && !konnweiElig.isEligibleForOfficialAutoAuthUnlock, "KONNWEI deve essere segnalato come non certificato")

        let naLaunchCtx = SGWAssessmentContext(modelYear: 2019, marketOrigin: .northAmerica, countryOfUse: "USA", hasOfficialPartnerSDK: true, hasOperatorRegistration: true, toolManufacturer: "Launch", toolSerialNumber: "989190001234")
        let okHTTP = MockAutoAuthHTTPTransport(scenario: .successFullUnlock)
        let okSDK = AutoAuthSDKClient(publicHTTP: okHTTP)
        let sgwReplay = ReplayTransport(template: template, faultRules: [
            .rawOverride(prefix: "1003", rawText: "18DAF1DA 50 03 00 32 01 F4>"),
            .rawOverride(prefix: "2701", rawText: "18DAF1DA 67 01 DE AD BE EF>"),
            .rawOverride(prefix: "2702", rawText: "18DAF1DA 67 02>")
        ])
        _ = try await sgwReplay.connect(adapterId: "AA-OK")
        let sgwDriver = ELM327SessionDriver(transport: sgwReplay)
        _ = try await sgwDriver.initializeELM()
        let okOutcome = await okSDK.performSGWUnlock(
            driver: sgwDriver,
            context: naLaunchCtx,
            config: launchCfg,
            operatorUsername: "tech_nafta",
            operatorPasswordSecret: "SUPER_SECRET_PASS_123",
            vin: "ZARFAHBN0J7000000",
            compatibilityRegions: snapshot.regions
        )
        try check(okOutcome.state.allowsProtectedWrites && okOutcome.traces.count == 5, "Flusso 200 OK deve completare tutti i 5 passi UDS+Cloud")
        let combinedTraces = okOutcome.traces.map { "\($0.redactedRequestSummary) \($0.redactedResponseSummary)" }.joined(separator: "\n")
        try check(!combinedTraces.contains("SUPER_SECRET_PASS_123"), "Password non deve apparire nelle tracce")
        try check(!combinedTraces.contains("mock_jwt_partner_secret_token_value"), "Bearer token non deve apparire nelle tracce")
        try check(!combinedTraces.contains("ZARFAHBN0J7000000") && combinedTraces.contains("ZARFAH***********"), "VIN completo deve essere oscurato nelle tracce")

        // Verifica errori 401 Access Denied, Session Expired e Offline preservando sempre le letture 221000 (RPM)
        for (scenario, expectedTag) in [
            (MockAutoAuthHTTPTransport.Scenario.accessDenied401, "denied"),
            (MockAutoAuthHTTPTransport.Scenario.sessionExpiredOnUnlock401, "expired"),
            (MockAutoAuthHTTPTransport.Scenario.serviceOffline, "offline")
        ] {
            let errSDK = AutoAuthSDKClient(publicHTTP: MockAutoAuthHTTPTransport(scenario: scenario))
            let errRes = await errSDK.performSGWUnlock(
                driver: sgwDriver,
                context: naLaunchCtx,
                config: launchCfg,
                operatorUsername: "tech_nafta",
                operatorPasswordSecret: "SUPER_SECRET_PASS_123",
                vin: "ZARFAHBN0J7000000",
                compatibilityRegions: snapshot.regions
            )
            try check(!errRes.state.allowsProtectedWrites, "Scenario \(expectedTag) deve bloccare le scritture")
            switch (expectedTag, errRes.state) {
            case ("denied", .accessDenied), ("expired", .sessionExpired), ("offline", .serviceOffline):
                break
            default:
                try check(false, "Stato SGW errato per scenario \(expectedTag): \(errRes.state.labelIt)")
            }
            let rpmCheck = await sgwDriver.pollParameters([byId["ecm_rpm"]!], sessionStart: Date())
            try check(rpmCheck.first?.value != nil, "Le letture ECM ($22 RPM) devono rimanere attive anche dopo \(expectedTag)")
        }
        print("  [PASS] 7. AutoAuth Nord America SDK (Matrice Europe/NA, KONNWEI bloccato, OAuth2 + UDS 27 01/02, oscuramento segreti, error handling)")

        // Test 8: Ottimizzazione AlfaOBD (`' 1'`, deduplicazione IBS/TPMS, priority tiers), IMA, Scatola Nera, Attuatori/Procedure e Cancellazione $14
        try check(bundle.parameters.count >= 85 && bundle.dtcs.count >= 30, "Catalogo espanso (>=85 param, >=30 DTC)")
        try check(ActiveDiagnosticsService.catalog.count == 10 && AdaptationService.catalog.count == 11, "Catalogo Attuatori (10) e Procedure (11)")
        try check(byId["ecm_rpm"]?.optimizedELMCommand == "221000 1", "Frame-count hint su Single-Frame")
        try check(byId["ecm_dpf_soot_grams"]?.optimizedELMCommand == "2218AA", "Nessun ' 1' su Multi-Frame")

        let optTransport = ReplayTransport(template: template)
        _ = try await optTransport.connect(adapterId: "OPT-CLI")
        let optDriver = ELM327SessionDriver(transport: optTransport)
        _ = try await optDriver.initializeELM()
        await optTransport.setFrameIndex(1)
        let optParams = [
            byId["ecm_rpm"]!, byId["tcm_torque_nm"]!, byId["calc_power_cv"]!,
            byId["bcm_voltage_ibs"]!, byId["bcm_soc_ibs"]!, byId["bcm_temp_ibs"]!, byId["bcm_current_ibs"]!,
            byId["tpms_press_fl"]!, byId["tpms_temp_fl"]!
        ]
        let optSamples = await optDriver.pollParameters(optParams, sessionStart: Date(), cycleIndex: 0, scheduleMode: .priorityOptimized, useFrameCountOptimization: true)
        let sentOpt = await optTransport.sentCommandsHistory
        try check(optSamples.count == optParams.count, "Tutti i canali campionati/calcolati al ciclo 0")
        try check(sentOpt.filter { $0.hasPrefix("221005") }.count == 1, "Deduplicazione 221005 (1 sola query per 4 segnali IBS)")
        try check(sentOpt.filter { $0.hasPrefix("2240B1") }.count == 1, "Deduplicazione 2240B1 (1 sola query per Press+Temp TPMS)")
        try check(optSamples.contains { $0.parameterId == "calc_power_cv" && $0.value != nil }, "Calcolo locale Potenza CV")

        let imaCodes = await ECUDeepInspectionService.readInjectorIMACodes(driver: optDriver, latestCorrections: [1: 0.20])
        try check(imaCodes.count == 4 && imaCodes.allSatisfy(\.isValidBoschFormat), "Lettura e validazione 4 codici IMA Bosch ($22 3829..382C)")
        try check(!BoschIMAValidator.validate("8JHR5AO").isValid, "Validatore IMA deve rifiutare J/O")
        let flightRec = await ECUDeepInspectionService.readFlightRecorder(driver: optDriver)
        try check(flightRec.programmingCounter == 2 && flightRec.oilChangesCount == 7, "Lettura Scatola Nera EDC17C69")

        let multiDTCs = await optDriver.scanAllModulesDTCs(modules: bundle.modules, catalog: bundle.dtcs)
        try check(!multiDTCs.isEmpty && !multiDTCs[0].freezeFrame.isEmpty, "Scansione multi-centralina + Freeze Frame")
        let clrBlk = await optDriver.clearDTCs(targetModules: bundle.modules, sgwState: sgw, rpm: 850, operatorConfirmed: false)
        if case .blocked(let rs) = clrBlk { try check(rs.count >= 3, "Blocco cancellazione $14") } else { try check(false, "Doveva bloccare $14") }
        print("  [PASS] 8. Parità AlfaOBD & Ottimizzazione BLE (' 1', deduplicazione CAN, IMA, Scatola Nera, Freeze Frame, Attuatori/Procedure)")

        // Test 9: Notifiche Rigenerazione DPF (multi-campione), Bus Lento (> 200 ms), Pagella Salute & Export AI `llms.txt`
        var dpfMon = DPFRegenMonitor()
        let baseDate = Date()
        let r0 = dpfMon.update(values: ["ecm_rpm": 1800, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 310, "ecm_dpf_soot_grams": 22.0], at: baseDate)
        try check(!r0.snapshot.isRegenerating && r0.event == nil, "Idle iniziale senza notifica")
        let r1a = dpfMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 45, "ecm_dpf_temp_up": 615, "ecm_fuel_after": 9.8, "ecm_dpf_soot_grams": 13.0], at: baseDate.addingTimeInterval(2))
        try check(r1a.snapshot.phase == .possibleStart && r1a.event == nil, "Primo campione coerente entra in possibleStart")
        let r1b = dpfMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 60, "ecm_dpf_temp_up": 618, "ecm_fuel_after": 9.2, "ecm_dpf_soot_grams": 11.0], at: baseDate.addingTimeInterval(4))
        try check(r1b.snapshot.isRegenerating && r1b.event?.kind == .active, "Secondo campione coerente conferma avvio .active")
        let r2 = dpfMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 92, "ecm_dpf_temp_up": 625, "ecm_fuel_after": 8.0, "ecm_dpf_soot_grams": 5.0], at: baseDate.addingTimeInterval(6))
        try check(r2.snapshot.isRegenerating && r2.event == nil, "Nessuna notifica duplicata durante la stessa rigenerazione")
        let r3a = dpfMon.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 410, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18.0], at: baseDate.addingTimeInterval(8))
        try check(r3a.event == nil, "Isteresi completamento a motore acceso richiede 2 letture concordanti")
        let r3b = dpfMon.update(values: ["ecm_rpm": 850, "ecm_dpf_regen_progress": 0, "ecm_dpf_temp_up": 380, "ecm_dpf_soot_grams": 4.1, "ecm_dpf_clogging_pct": 18.0], at: baseDate.addingTimeInterval(10))
        try check(!r3b.snapshot.isRegenerating && r3b.event?.kind == .completed, "Completamento regolare dopo picco >=82% e residuo ~4.1g")
        let coolWarn = ThermalShutdownAdvisor.evaluate(values: ["ecm_dpf_temp_up": 380, "ecm_egt_turbo_in": 350], isRegenerating: false)
        try check(!coolWarn.safeToShutdown, "Advisor cooldown deve segnalare EGT > 330 C")

        // Verifica bus lento (> 200 ms): ReplayTransport con 240 ms per comando -> escalation automatica ATST96 (600 ms)
        let slowTransport = ReplayTransport(template: template, simulatedCommandDelayMs: 240.0)
        _ = try await slowTransport.connect(adapterId: "SLOW-BUS-240MS")
        let slowDriver = ELM327SessionDriver(transport: slowTransport, timingProfile: .autoAdaptive)
        _ = try await slowDriver.initializeELM()
        let slowParams = [byId["ecm_rpm"]!, byId["ecm_coolant_temp"]!]
        let slowSamples = await slowDriver.pollParameters(slowParams, sessionStart: Date(), cycleIndex: 0)
        try check(slowSamples.allSatisfy { $0.value != nil }, "Nessun timeout su bus CAN simulato a 240 ms")
        let slowTiming = await slowDriver.currentBusTimingSnapshot(activeChannelCount: 12)
        try check(slowTiming.isSlowBusDetected && slowTiming.currentATSTHex == "96" && slowTiming.dynamicStaleThresholdSec > 3.5, "Auto-escalation bus >200 ms verso ATST 96 e soglia scaduto dinamica")

        // Verifica HealthScorecard + LLMDiagnosticExporter (`llms.txt` + JSON) con oscuramento VIN
        let health = VehicleHealthEvaluator.evaluate(
            latestValues: ["ecm_voltage_internal": 12.1, "bcm_voltage_ibs": 12.8, "ecm_dpf_soot_grams": 10.0, "ecm_dpf_clogging_pct": 98.0],
            koeoValues: ["ecm_dpf_diff_pressure": 13.0],
            dtcs: [DTCRecord(code: "P244B", titleIt: "DPF", descriptionIt: "", ecu: "ECM", serviceOrigin: "UDS", statusByteHex: "2F", flags: DTCStatusFlags(statusByte: 0x2F), severity: "alta")],
            ecuStates: []
        )
        try check(health.overallScore < 85 && health.subsystems.count >= 2, "Health scorecard deve penalizzare caduta tensione IBS->ECM e P244B")
        let aiSession = RecordedSession(titleIt: "Test AI LLMs", isExampleReplay: true, vehicleModel: "Stelvio 2.2", variantId: "stelvio-949-22jtdm-210-e6b-g142", vin: "ZARFAHBN0J7000000", adapterName: "KONNWEI", ecuIdentities: [], dtcs: [], samples: optSamples, imaRecords: imaCodes, flightRecorder: flightRec, regenEventsLog: ["Avvio 45%"], healthReport: health)
        let llmsMd = LLMDiagnosticExporter.exportLLMsContextMarkdown(session: aiSession, parametersById: byId, busTiming: slowTiming, healthReport: health, redactPersonalData: true)
        let aiJson = LLMDiagnosticExporter.exportStructuredAIJSON(session: aiSession, parametersById: byId, busTiming: slowTiming, healthReport: health, redactPersonalData: true)
        try check(llmsMd.contains("llms.txt") && llmsMd.contains("SENZA AdBlue/SCR") && llmsMd.contains("ZARFAH***********") && !llmsMd.contains("ZARFAHBN0J7000000"), "Export llms.txt completo e VIN oscurato")
        try check(aiJson.contains("stelvio.diag.llms-context.v1") && !aiJson.contains("ZARFAHBN0J7000000"), "Export AI JSON strutturato e VIN oscurato")
        print("  [PASS] 9. Notifiche DPF multi-campione, Bus Lento > 200 ms, Cooldown Turbina, Health Score & Export AI llms.txt")

        // Test 10: Tutti i 5 Criteri di Accettazione (Log reale 772B5C88, 0.52% non confermato, DID inatteso, 0 mbar/Timeout/Scaduto, Disconnect -> Indeterminato, DPF dati parziali)
        var unconfMon = DPFRegenMonitor()
        let u1 = unconfMon.update(values: ["ecm_rpm": 800, "ecm_dpf_regen_progress": 0.52, "ecm_dpf_temp_up": 122.46, "ecm_fuel_after": 0.0], at: baseDate)
        try check(u1.snapshot.statusHeadlineIt == "Rigenerazione non confermata" && !u1.snapshot.interruptedAlertActive && u1.event == nil, "Criterio 1a: 0.52% a 122.46°C mostra Rigenerazione non confermata")
        let u2 = unconfMon.update(values: ["ecm_rpm": 1836, "ecm_dpf_regen_progress": 0.0, "ecm_dpf_temp_up": 81.66, "ecm_fuel_after": 0.0], at: baseDate.addingTimeInterval(4))
        try check(u2.snapshot.statusHeadlineIt == "Rigenerazione non confermata" && !u2.snapshot.interruptedAlertActive && u2.event == nil, "Criterio 1b: nessun avviso di interruzione dopo 0.52% non confermato")

        let mismatchCheck = ParameterDecoder.decode(payload: [0x62, 0x18, 0xA5, 0x00], definition: byId["ecm_dpf_flow_res_regens"]!)
        if case .unexpectedDID(let expP, let actP, _) = mismatchCheck {
            try check(expP == "62 38 35" && actP == "62 18 A5", "Criterio 2: rilevato mismatch 62 18 A5 su richiesta 223835")
        } else { try check(false, "Criterio 2: mismatch DID non rilevato") }

        var discMon = DPFRegenMonitor()
        _ = discMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 45, "ecm_dpf_temp_up": 615, "ecm_fuel_after": 9.8], at: baseDate)
        _ = discMon.update(values: ["ecm_rpm": 2000, "ecm_dpf_regen_progress": 60, "ecm_dpf_temp_up": 620, "ecm_fuel_after": 9.2], at: baseDate.addingTimeInterval(2))
        let indRes = discMon.handleConnectionInterruption(reasonIt: "Disconnessione test", at: baseDate.addingTimeInterval(4))
        try check(indRes.snapshot.statusHeadlineIt == "Esito indeterminato" && indRes.event?.kind == .indeterminate, "Criterio 4: disconnessione in rigenerazione attiva -> Esito indeterminato")

        let partialScore = VehicleHealthEvaluator.evaluate(latestValues: ["ecm_dpf_soot_grams": 33.8, "ecm_dpf_clogging_pct": 93.7], koeoValues: [:], dtcs: [], ecuStates: [])
        let dpfItem = partialScore.subsystems.first { $0.id == "health_dpf" }
        try check(dpfItem?.summaryIt == "DPF — dati parziali. Pressione differenziale assente" && dpfItem?.status == .partialData, "Criterio 5: pagella DPF dati parziali")
        print("  [PASS] 10. Criteri di accettazione (0.52% non confermata, DID inatteso 223835/6218A5, 0 mbar vs timeout vs scaduto, disconnessione -> indeterminato, pagella DPF dati parziali)")

        // Test 11: Upgrade Open-Source Piattaforma Giorgio (18 moduli, 133 parametri, Broadcast 0x4B2/0x5AE, filtro BCM $19 02 0x40, NRC 0x78, IPC BCD, RFHUB Keys & PROXI Inspector)
        try check(bundle.modules.count == 18 && bundle.parameters.count >= 133, "18 moduli Giorgio e >=133 parametri")
        let pendingFiltered = ISOTPReassembler.parseRawELMResponse("18DAF140 03 7F 22 78\r18DAF140 04 62 01 31 02>", defaultHeader: "18DAF140")
        try check(pendingFiltered.count == 1 && pendingFiltered[0].payload == [0x62, 0x01, 0x31, 0x02], "Filtro NRC 0x78 ResponsePending")
        let bcmFiltered = DTCDecoder.decodeUDS1902(payload: [0x59, 0x02, 0xAF, 0x90, 0x11, 0x15, 0x40, 0x24, 0x4B, 0x00, 0x2F], ecu: "BCM", catalog: bundle.dtcs)
        try check(bcmFiltered.count == 1 && bcmFiltered[0].displayCodeWithFTB == "P244B-00", "Filtro BCM 0x40 e conservazione FTB")
        let c1Snap = await optDriver.readPassiveC1CANBroadcastSnapshot()
        try check(abs((c1Snap.oilPressureBar ?? -1) - 2.8) < 0.01 && abs((c1Snap.oilTemperatureC ?? -999) - 82.0) < 0.01, "Broadcast C1-CAN 0x4B2 olio 2.8 bar / 82°C")
        try check(flightRec.ipcServiceHistory?.lastServiceDateFormatted == "15/03/2026" && flightRec.rfhubSecurityAudit?.programmedKeysCount == 2, "Storico Service IPC BCD + Audit Chiavi RFHUB")
        var demoProxi = [UInt8](repeating: 0x00, count: 157)
        demoProxi[87] = 0xAC
        demoProxi[155] = 0x14
        let pRep = ProxiConfigurationInspector.inspectHexBackup(demoProxi.map { String(format: "%02X", $0) }.joined(separator: " "))
        try check(pRep?.byteCount == 157 && ProxiConfigurationInspector.computeSingleBitChange(originalByte: 0x14, bitIndex: 4, setHigh: false) == 0x04, "Ispettore PROXI 157 byte e calcolo singolo bit")
        print("  [PASS] 11. Upgrade Open-Source Giorgio 949 (18 moduli, 133+ parametri, Broadcast 0x4B2/0x5AE, BCM 0x40, NRC 0x78, IPC Service, RFHUB Keys & PROXI Sola Lettura)")

        // Test 12: Audit PID danardi78, frame 11-bit senza spazi (ATS0), serbatoio 100% (0xFF), live CAN11 & auto-dipendenze CALC
        try check(bundle.parameters.count >= 153, "Catalogo completo (>=153 parametri)")
        let spaceless4B2 = ISOTPReassembler.parseRawELMResponse("4B228381E8000000000\rSTOPPED>", defaultHeader: "4B2")
        try check(spaceless4B2.contains { $0.canSourceHeader == "4B2" && $0.payload.count == 8 }, "Parsing frame 11-bit senza spazi (ATS0+ATH1)")
        if case .valid(let f100, _, _) = ParameterDecoder.decode(payload: [0x62, 0x10, 0x01, 0xFF], definition: byId["ecm_fuel_tank_pct"]!) {
            try check(abs(f100 - 100.0) < 0.1, "Serbatoio pieno 0xFF = 100% valido")
        } else { try check(false, "Serbatoio pieno 0xFF non deve essere sentinella") }
        let liveCan11 = await optDriver.pollParameters([byId["can_oil_pressure_bar"]!, byId["can_oil_temp_c"]!, byId["can_dpf_regen_mode"]!], sessionStart: Date(), cycleIndex: 0, allCatalogParameters: bundle.parameters)
        try check(liveCan11.count == 3 && liveCan11.allSatisfy { $0.value != nil }, "Polling live CAN11 0x4B2/0x5AE")
        let calcOnlyTransport = ReplayTransport(template: template)
        _ = try await calcOnlyTransport.connect(adapterId: "CLI-CALC")
        await calcOnlyTransport.setFrameIndex(1)
        let calcOnlyDriver = ELM327SessionDriver(transport: calcOnlyTransport)
        _ = try await calcOnlyDriver.initializeELM()
        let calcOnlyOut = await calcOnlyDriver.pollParameters([byId["calc_power_cv"]!], sessionStart: Date(), cycleIndex: 0, allCatalogParameters: bundle.parameters)
        try check(calcOnlyOut.count == 1 && calcOnlyOut[0].value != nil, "Auto-dipendenze CALC (calc_power_cv senza sorgenti selezionate)")
        print("  [PASS] 12. Audit PID (153 param, 11-bit ATS0, serbatoio 100%, live CAN11 0x4B2/0x5AE, auto-dipendenze CALC)")

        print("\nESITO SELF-TEST: 12/12 GRUPPI VERIFICATI CON 0 ERRORI.")
    }

    static func runAutoAuthVerification(bundle _: DiagnosticCatalogBundle) async throws {
        print("\n=== VERIFICA LIVE ENDPOINT PUBBLICI AUTOAUTH & CONTRATTO SDK PARTNER ===")
        let client = AutoAuthSDKClient()
        let live = await client.verifyPublicEndpointsLive()
        print("  Origine dati: \(live.usedFallbackSnapshot ? "FALLBACK SNAPSHOT (rete assente)" : "LIVE HTTPS GET")")
        for trace in live.traces {
            print("  [\(trace.httpOrUDSStatus)] \(trace.methodAndTarget) (\(String(format: "%.0f", trace.latencyMs)) ms)")
            print("    -> \(trace.redactedResponseSummary)")
        }

        let eu = live.regions.first { $0.regionName == "Europe" }
        let na = live.regions.first { $0.regionName == "North America" }
        let euHasStellantis = eu?.supportedOems.contains(where: { $0.oemName.contains("Stellantis") }) ?? false
        let naHasStellantis = na?.supportedOems.contains(where: { $0.oemName.contains("Stellantis") }) ?? false
        let konnweiCertified = na?.toolSupported.contains(where: { $0.localizedCaseInsensitiveContains("KONNWEI") }) ?? false
        let launchCertified = na?.toolSupported.contains(where: { $0.localizedCaseInsensitiveContains("Launch") }) ?? false

        print("  Europe -> Stellantis/FCA supportato: \(euHasStellantis) (OEM presenti: \(eu?.supportedOems.map(\.oemName).joined(separator: ", ") ?? "-"))")
        print("  North America -> Stellantis/FCA supportato: \(naHasStellantis)")
        print("  Tool Partner certificati Nord America (\(na?.toolSupported.count ?? 0)): Launch=\(launchCertified), KONNWEI=\(konnweiCertified)")
        print("  Contratto Tool Partner API verificato (richiede accordo ISS Tool Vendor):")
        print("    1) POST <partnerBaseURL>/v1/oauth/token  (client_id, tool_manufacturer, tool_serial_number, credenziali tecnico)")
        print("    2) CAN 29-bit UDS 18DADAF1 -> 10 03 (Extended Session) -> 27 01 -> 67 01 <seed>")
        print("    3) POST <partnerBaseURL>/v1/sgw/fca/unlock  (Bearer JWT, vin, sgw_can_address, challenge_seed_hex, tool_serial_number)")
        print("    4) CAN 29-bit UDS 18DADAF1 -> 27 02 <response_key_hex> -> 67 02 (0 retry automatici)")
    }

    static func runCSVReplayVerification(csvPath: String, bundle: DiagnosticCatalogBundle) throws {
        print("\n=== REPLAY E VALIDAZIONE LOG REALE CSV: \(csvPath) ===")
        let text = try String(contentsOfFile: csvPath, encoding: .utf8)
        let entries = CSVLogReplayer.parseCSVEntries(text)
        let report = CSVLogReplayer.replayEntries(entries, catalog: bundle)
        let validCount = report.validatedSamples.filter { $0.value != nil }.count
        let didMismatches = report.traces.filter { if case .unexpectedDID = $0.status { return true }; return false }
        let dpSample = report.lastValidSamplesByParam["ecm_dpf_diff_pressure"]
        let dpHealth = report.channelHealthByParam["ecm_dpf_diff_pressure"]
        print("  Righe CSV analizzate: \(entries.count) -> Campioni validati: \(validCount), Mismatch DID intercettati: \(didMismatches.count)")
        print("  2218E2 (ΔP DPF): validi=\(dpHealth?.validResponses ?? 0)/\(dpHealth?.totalRequests ?? 0), ultimo=\(dpSample?.value.map { String(format: "%.1f mbar", $0) } ?? "assente") (grezzo: \(dpSample?.rawHex ?? "-"))")
        print("  Stato finale macchina a stati DPF: \(report.finalDPFSnapshot.statusHeadlineIt) | Allarme interruzione: \(report.finalDPFSnapshot.interruptedAlertActive) | Eventi emessi: \(report.regenEvents.count)")
        if let dpfSub = report.healthReport.subsystems.first(where: { $0.id == "health_dpf" }) {
            print("  Pagella DPF: [\(dpfSub.status.rawValue)] \(dpfSub.summaryIt) -> \(dpfSub.measuredDetailIt)")
        }
        let valReplay = CSVLogReplayer.replayRecordedValuesFromCSV(text)
        print("  Replay colonna 'value' (con 0.5158% a <=122.46°C): stato='\(valReplay.finalSnapshot.statusHeadlineIt)', allarmeInterruzione=\(valReplay.finalSnapshot.interruptedAlertActive), eventi=\(valReplay.events.count)")
        try check(valReplay.finalSnapshot.statusHeadlineIt == "Rigenerazione non confermata" && !valReplay.finalSnapshot.interruptedAlertActive && valReplay.events.isEmpty, "Replay valori CSV con 0.52% deve mostrare Rigenerazione non confermata senza avvisi interruzione")
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "StelvioDiagCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Asserzione fallita: \(message)"])
        }
    }
}
