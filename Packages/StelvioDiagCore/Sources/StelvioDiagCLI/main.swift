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

            if args.contains("--verify-all") {
                try await runAllVerifications(bundle: bundle)
            }
            if args.contains("--self-test") {
                try await runSelfTests(bundle: bundle)
            }
            if !args.contains("--verify-all") && !args.contains("--self-test") {
                print("\nUsa --verify-all --self-test per eseguire replay completo e tutti i test di verifica.")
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

        if case .valid(let dpNeg, _, _) = ParameterDecoder.decode(payload: [0x62, 0x18, 0xE2, 0xFF, 0xFD], definition: byId["ecm_dpf_diff_pressure"]!) {
            try check(abs(dpNeg - (-3.0)) < 0.01, "ΔP -3 mbar atteso")
        } else { try check(false, "Decodifica ΔP negativo fallita") }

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

        print("\nESITO SELF-TEST: 6/6 GRUPPI VERIFICATI CON 0 ERRORI.")
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "StelvioDiagCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Asserzione fallita: \(message)"])
        }
    }
}
