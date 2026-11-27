import Foundation
import SwiftUI
import StelvioDiagCore

enum TelemetryPreset: String, CaseIterable, Identifiable {
    case defaultStelvio = "Preferiti Stelvio"
    case dpfRegen = "DPF & Rigenerazione"
    case turboAir = "Turbo, MAP & Aria"
    case injection5Stage = "Iniezione 5 Stadi & Rail"
    case oilThermal = "Olio, Termico & Candelette"
    case transmissionIbsTpms = "AT8 · IBS · TPMS"

    var id: String { rawValue }

    var parameterIds: Set<String> {
        switch self {
        case .defaultStelvio:
            return [
                "ecm_rpm", "ecm_coolant_temp", "ecm_voltage_internal",
                "ecm_boost_target", "ecm_boost_measured", "ecm_baro_pressure",
                "ecm_rail_target", "ecm_rail_measured", "ecm_dpf_diff_pressure",
                "ecm_dpf_clogging_pct", "ecm_dpf_soot_grams",
                "ecm_egr_target", "ecm_egr_measured", "calc_boost_rel_bar"
            ]
        case .dpfRegen:
            return [
                "ecm_rpm", "ecm_coolant_temp", "ecm_dpf_diff_pressure",
                "ecm_dpf_clogging_pct", "ecm_dpf_soot_grams", "ecm_dpf_regen_progress",
                "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_egt_turbo_in",
                "ecm_dpf_km_since_regen", "ecm_dpf_km_replacement", "ecm_dpf_flow_res_regens",
                "ecm_fuel_after", "ecm_inj_adv_after", "ecm_dpf_mean_regen_temp"
            ]
        case .turboAir:
            return [
                "ecm_rpm", "ecm_boost_target", "ecm_boost_measured", "ecm_baro_pressure",
                "calc_boost_rel_bar", "ecm_vgt_target", "ecm_vgt_measured",
                "ecm_maf_target", "ecm_maf_measured", "ecm_intake_air_temp",
                "ecm_maf_air_temp", "ecm_throttle_1", "ecm_egr_target", "ecm_egr_measured",
                "ecm_map_voltage"
            ]
        case .injection5Stage:
            return [
                "ecm_rpm", "ecm_rail_target", "ecm_rail_measured",
                "ecm_inj_corr_1", "ecm_inj_corr_2", "ecm_inj_corr_3", "ecm_inj_corr_4",
                "ecm_fuel_total", "ecm_fuel_req_total", "ecm_fuel_pilot", "ecm_fuel_pre",
                "ecm_fuel_main", "ecm_fuel_post", "ecm_fuel_after",
                "ecm_inj_adv_main", "ecm_inj_time_main"
            ]
        case .oilThermal:
            return [
                "ecm_rpm", "ecm_coolant_temp", "ecm_fuel_temp",
                "ecm_oil_degradation", "ecm_oil_pressure_switch", "ecm_oil_pump_stage",
                "ecm_oil_level_mm", "ecm_oil_changes_count", "ecm_oil_last_change_km",
                "ecm_oil_next_change_km", "ecm_glow_plug_cmd", "ecm_fuel_water_sensor"
            ]
        case .transmissionIbsTpms:
            return [
                "ecm_rpm", "ecm_speed", "ecm_gear",
                "tcm_gearbox_oil_temp", "tcm_torque_nm", "tcm_dna_mode", "calc_power_cv",
                "bcm_voltage_module", "bcm_voltage_ibs", "bcm_soc_ibs", "bcm_current_ibs", "bcm_temp_ibs",
                "tpms_press_fl", "tpms_temp_fl", "tpms_press_fr", "tpms_press_rl", "tpms_press_rr"
            ]
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var stack = DiagnosticStackSnapshot()
    @Published var discoveredAdapters: [DiscoveredAdapter] = []
    @Published var gattReport: GATTVerificationReport?

    @Published var catalog: DiagnosticCatalogBundle?
    @Published var catalogLoadError: String?

    @Published var selectedParameterIds: Set<String> = [
        "ecm_rpm",
        "ecm_coolant_temp",
        "ecm_voltage_internal",
        "ecm_boost_target",
        "ecm_boost_measured",
        "ecm_baro_pressure",
        "ecm_rail_target",
        "ecm_rail_measured",
        "ecm_dpf_diff_pressure",
        "ecm_dpf_clogging_pct",
        "ecm_dpf_soot_grams",
        "ecm_egr_target",
        "ecm_egr_measured"
    ]
    @Published var showCandidateVariables: Bool = false
    @Published var selectedTelemetryPreset: TelemetryPreset = .defaultStelvio
    @Published var pollingScheduleMode: PollingScheduleMode = .priorityOptimized
    @Published var useFrameCountOptimization: Bool = true
    @Published var parameterSearchText: String = ""

    @Published var supportedStandardPIDs: Set<String> = []
    @Published var dtcs: [DTCRecord] = []
    @Published var imaRecords: [InjectorIMARecord] = []
    @Published var flightRecorder: ECUFlightRecorderSnapshot?
    @Published var imaDraftInput: String = ""
    @Published var imaValidationOutcomeIt: String?
    @Published var latestSamples: [String: SamplePoint] = [:]
    @Published var sampleHistory: [SamplePoint] = []
    @Published var channelHealth: [String: ChannelHealth] = [:]

    @Published var isPolling: Bool = false
    @Published var isRecording: Bool = false
    @Published var sessionMarkers: [ReplayMarker] = []
    @Published var savedSessions: [RecordedSession] = []
    @Published var activeSymptomAnalyses: [SymptomAnalysisResult] = []
    @Published var selectedSymptomFocus: String = "dpf_fast_rise_50km"

    // Profilo vettura locale (VIN tenuto solo in memoria/sandbox locale)
    @Published var vehicleModelYear: Int = 2018
    @Published var marketOrigin: MarketRegion = .emeaEurope
    @Published var countryOfUse: String = "Italia"
    @Published var localVIN: String = "ZARFAHBN0J7000000"
    @Published var selectedVariantId: String = "stelvio-949-22jtdm-210-e6b-g142"
    @Published var sgwBypassNote: Bool = false
    @Published var hasAutoAuthPartnerSDK: Bool = false
    @Published var operatorConfirmedProtectedWrite: Bool = false

    // AutoAuth Nord America Tool Partner SDK & Verificatore API
    @Published var autoAuthToolManufacturer: String = "KONNWEI"
    @Published var autoAuthToolModel: String = "BLE 5.0"
    @Published var autoAuthToolSerial: String = ""
    @Published var autoAuthPartnerBaseURL: String = ""
    @Published var autoAuthClientId: String = ""
    @Published var autoAuthEligibility: AutoAuthEligibilityReport?
    @Published var autoAuthTraces: [AutoAuthAPICallTrace] = []
    @Published var autoAuthLiveStatusIt: String?
    @Published var isVerifyingAutoAuth: Bool = false

    @Published var sgwState: SGWUnlockState = .lockedReadOnlyPermitted(reasonIt: "Verifica in attesa")
    @Published var proxiPreflight: ProxiPreflightReport?
    @Published var lastProtectedOperationOutcomeIt: String?
    @Published var ecuFileInspection: ECUFileInspectionReport?

    // Stato replay, notifiche DPF, AI llms.txt, bus > 200 ms & esportazione
    @Published var redactExports: Bool = true
    @Published var replayProgressIndex: Int = 0
    @Published var activeReplayTemplate: ReplaySessionTemplate?
    @Published var clockTick: Date = Date()

    @Published var dpfRegenSnapshot: DPFRegenSnapshot = DPFRegenSnapshot()
    @Published var thermalCooldown: ThermalCooldownStatus = ThermalShutdownAdvisor.evaluate(values: [:], isRegenerating: false)
    @Published var healthReport: VehicleHealthReport?
    @Published var busTimingProfile: OBDBusTimingProfile = .autoAdaptive
    @Published var busTimingSnapshot: OBDBusTimingSnapshot?
    @Published var enableRegenNotifications: Bool = true
    @Published var enableVoiceRegenAlerts: Bool = false
    @Published var keepScreenAwake: Bool = true
    @Published var regenEventsLog: [String] = []
    @Published var aiClipboardConfirmationIt: String?

    private let bleTransport = CoreBluetoothELMTransport()
    private var activeTransport: DiagnosticTransportProtocol?
    private var driver: ELM327SessionDriver?
    private let sessionStore = LocalSessionStore()
    private let sgwManager = SGWManager()
    private let autoAuthClient = AutoAuthSDKClient()
    private var cachedAutoAuthRegions: [AutoAuthRegionCompatibility] = (try? AutoAuthSDKClient.loadBundledSnapshot().regions) ?? []
    private let adaptationService = AdaptationService()
    private let proxiService = ProxiAlignmentService()

    private var pollingTask: Task<Void, Never>?
    private var sessionStartDate: Date = Date()
    private var pollCycleIndex: Int = 0
    private var dpfRegenMonitor = DPFRegenMonitor()
    private var streamTasks: [Task<Void, Never>] = []
    private let activeDiagService = ActiveDiagnosticsService()

    init() {
        loadCatalogAndSessions()
        observeBLEStreams(from: bleTransport)
        evaluateGovernance()
        IOSRegenNotificationManager.shared.setKeepScreenAwake(keepScreenAwake)
        Task {
            _ = await IOSRegenNotificationManager.shared.requestAuthorizationIfNeeded()
        }
    }

    func applyPreset(_ preset: TelemetryPreset) {
        selectedTelemetryPreset = preset
        selectedParameterIds = preset.parameterIds
    }

    private func loadCatalogAndSessions() {
        do {
            let bundle = try CatalogLoader.loadBundledCatalog()
            self.catalog = bundle
            self.stack.ecuStates = bundle.modules.map {
                ECUCommunicationState(
                    moduleId: $0.id,
                    shortName: $0.shortName,
                    nameIt: $0.nameIt,
                    canBus: $0.canBus,
                    requestHeader: $0.requestHeader,
                    responseHeader: $0.responseHeader,
                    requiredAdapterCable: $0.requiredAdapterCable
                )
            }
        } catch {
            self.catalogLoadError = error.localizedDescription
        }
        Task {
            if let list = try? await sessionStore.loadAll() {
                self.savedSessions = list
            }
        }
    }

    private func observeBLEStreams(from transport: DiagnosticTransportProtocol) {
        streamTasks.forEach { $0.cancel() }
        streamTasks.removeAll()

        streamTasks.append(Task { [weak self] in
            for await state in transport.phoneBluetoothStream {
                self?.stack.phoneBluetooth = state
            }
        })
        streamTasks.append(Task { [weak self] in
            for await state in transport.bleStateStream {
                self?.stack.bleConnection = state
                if case .connected(let report) = state {
                    self?.gattReport = report
                }
            }
        })
        streamTasks.append(Task { [weak self] in
            for await devices in transport.discoveredAdaptersStream {
                self?.discoveredAdapters = devices
            }
        })
    }

    // MARK: - Connessione BLE Reale
    func startBLEScan() {
        stack.isReplayMode = false
        stack.replayBannerIt = nil
        activeReplayTemplate = nil
        activeTransport = bleTransport
        observeBLEStreams(from: bleTransport)
        Task {
            do {
                try await bleTransport.startScanning()
            } catch {
                stack.bleConnection = .failed(error.localizedDescription)
            }
        }
    }

    func connectRealAdapter(_ adapter: DiscoveredAdapter) {
        stack.isReplayMode = false
        stack.replayBannerIt = nil
        activeTransport = bleTransport
        Task {
            do {
                let report = try await bleTransport.connect(adapterId: adapter.id)
                self.gattReport = report
                dpfRegenMonitor.reset()
                regenEventsLog.removeAll()
                let drv = ELM327SessionDriver(transport: bleTransport, timingProfile: busTimingProfile)
                self.driver = drv
                let elm = try await drv.initializeELM()
                self.stack.elmInterpreter = elm
                self.supportedStandardPIDs = (try? await drv.querySupportedOBDPIDs()) ?? []
                if let modules = catalog?.modules {
                    self.stack.ecuStates = await drv.probeModules(modules)
                }
                if let dtcCat = catalog?.dtcs {
                    self.dtcs = (try? await drv.readDTCs(catalog: dtcCat)) ?? []
                }
                await refreshDeepECUData(driver: drv)
                self.busTimingSnapshot = await drv.currentBusTimingSnapshot(activeChannelCount: selectedParameterIds.count)
                evaluateGovernance()
                runSymptomAnalysis()
            } catch {
                stack.elmInterpreter = .error(error.localizedDescription)
            }
        }
    }

    // MARK: - Modalità Esempio / Replay
    func activateReplaySession(_ template: ReplaySessionTemplate) {
        stopPolling()
        let replay = ReplayTransport(template: template)
        activeTransport = replay
        observeBLEStreams(from: replay)
        activeReplayTemplate = template
        replayProgressIndex = 0
        stack.isReplayMode = true
        stack.replayBannerIt = "MODALITÀ ESEMPIO (REPLAY OFFLINE): \(template.titleIt)"
        vehicleModelYear = template.vehicleProfile.modelYear
        localVIN = template.vehicleProfile.vin
        selectedVariantId = template.vehicleProfile.variantId
        selectedSymptomFocus = template.scenarioTag

        Task {
            do {
                _ = try await replay.startScanning()
                let report = try await replay.connect(adapterId: "REPLAY-\(template.id)")
                self.gattReport = report
                dpfRegenMonitor.reset()
                regenEventsLog.removeAll()
                let drv = ELM327SessionDriver(transport: replay, timingProfile: busTimingProfile)
                self.driver = drv
                self.stack.elmInterpreter = try await drv.initializeELM()
                self.supportedStandardPIDs = (try? await drv.querySupportedOBDPIDs()) ?? []
                if let modules = catalog?.modules {
                    self.stack.ecuStates = await drv.probeModules(modules)
                }
                if let dtcCat = catalog?.dtcs {
                    self.dtcs = try await drv.readDTCs(catalog: dtcCat)
                }
                self.sessionMarkers = template.markers
                self.sampleHistory.removeAll()
                self.latestSamples.removeAll()
                self.sessionStartDate = Date()

                await stepReplayAllFrames(replay: replay, driver: drv, template: template)
                await refreshDeepECUData(driver: drv)
                self.busTimingSnapshot = await drv.currentBusTimingSnapshot(activeChannelCount: selectedParameterIds.count)
                evaluateGovernance()
                runSymptomAnalysis()
            } catch {
                stack.elmInterpreter = .error(error.localizedDescription)
            }
        }
    }

    private func refreshDeepECUData(driver drv: ELM327SessionDriver) async {
        var corrMap: [Int: Double] = [:]
        if let v1 = latestSamples["ecm_inj_corr_1"]?.value { corrMap[1] = v1 }
        if let v2 = latestSamples["ecm_inj_corr_2"]?.value { corrMap[2] = v2 }
        if let v3 = latestSamples["ecm_inj_corr_3"]?.value { corrMap[3] = v3 }
        if let v4 = latestSamples["ecm_inj_corr_4"]?.value { corrMap[4] = v4 }
        self.imaRecords = await ECUDeepInspectionService.readInjectorIMACodes(driver: drv, latestCorrections: corrMap)
        self.flightRecorder = await ECUDeepInspectionService.readFlightRecorder(driver: drv)
    }

    func scanAllECUDTCs() {
        guard let drv = driver, let modules = catalog?.modules, let dtcCat = catalog?.dtcs else { return }
        Task {
            self.dtcs = await drv.scanAllModulesDTCs(modules: modules, catalog: dtcCat)
        }
    }

    func clearAllDTCs() {
        guard let drv = driver, let modules = catalog?.modules else { return }
        Task {
            let rpm = latestSamples["ecm_rpm"]?.value
            let res = await drv.clearDTCs(targetModules: modules, sgwState: sgwState, rpm: rpm, operatorConfirmed: operatorConfirmedProtectedWrite)
            switch res {
            case .blocked(let reasons):
                lastProtectedOperationOutcomeIt = "CANCELLAZIONE DTC BLOCCATA: " + reasons.joined(separator: " | ")
            case .completedVerified(_, let check):
                lastProtectedOperationOutcomeIt = check
                if let dtcCat = catalog?.dtcs {
                    self.dtcs = (try? await drv.readDTCs(catalog: dtcCat)) ?? []
                }
            case .interruptedUncertainOutcome(_, let fail, let recovery):
                lastProtectedOperationOutcomeIt = "ERRORE CANCELLAZIONE DTC: \(fail). \(recovery)"
            }
        }
    }

    func validateDraftIMACode() {
        let res = BoschIMAValidator.validate(imaDraftInput)
        imaValidationOutcomeIt = res.noteIt
    }

    func triggerActuatorTest(_ test: ActuatorTestDefinition) {
        Task {
            let v = latestSamples["ecm_voltage_internal"]?.value
            let rpm = latestSamples["ecm_rpm"]?.value
            let blockers = await activeDiagService.checkEligibility(
                test: test,
                rpm: rpm,
                voltageV: v,
                sgwState: sgwState,
                operatorConfirmed: operatorConfirmedProtectedWrite,
                isConnected: stack.bleConnection.isConnected
            )
            lastProtectedOperationOutcomeIt = blockers.isEmpty
                ? "Pronto per esecuzione test attuatore \(test.titleIt)."
                : "TEST ATTUATORE BLOCCATO: " + blockers.joined(separator: " | ")
        }
    }

    private func stepReplayAllFrames(replay: ReplayTransport, driver: ELM327SessionDriver, template: ReplaySessionTemplate) async {
        guard let catalog else { return }
        let paramsToRead = catalog.verifiedParameters.filter { selectedParameterIds.contains($0.id) || template.frames.contains(where: { $0.responsesHex[$0.id] != nil }) }
        for idx in 0..<template.frames.count {
            replayProgressIndex = idx
            await replay.setFrameIndex(idx)
            let samples = await driver.pollParameters(paramsToRead, sessionStart: sessionStartDate, totalChannelCount: paramsToRead.count)
            for s in samples {
                latestSamples[s.parameterId] = s
                sampleHistory.append(s)
            }
            updateDPFRegenAndThermalState(at: Date().addingTimeInterval(template.frames[idx].timestampOffsetSec), addMarkerOnTransition: false)
        }
        self.channelHealth = await driver.channelHealth
        self.busTimingSnapshot = await driver.currentBusTimingSnapshot(activeChannelCount: paramsToRead.count)
    }

    func disconnect() {
        stopPolling()
        Task {
            await activeTransport?.disconnect()
            stack.bleConnection = .disconnected
            stack.elmInterpreter = .uninitialized
            stack.isReplayMode = false
            stack.replayBannerIt = nil
        }
    }

    // MARK: - Polling Tempo Reale & Registrazione
    func togglePolling() {
        if isPolling {
            stopPolling()
        } else {
            startPolling()
        }
    }

    func startPolling() {
        guard let driver, let catalog else { return }
        isPolling = true
        sessionStartDate = Date()
        pollCycleIndex = 0
        let selected = catalog.parameters.filter { selectedParameterIds.contains($0.id) }
        pollingTask = Task {
            while !Task.isCancelled && isPolling {
                let batch = await driver.pollParameters(
                    selected,
                    sessionStart: sessionStartDate,
                    totalChannelCount: selected.count,
                    cycleIndex: pollCycleIndex,
                    scheduleMode: pollingScheduleMode,
                    useFrameCountOptimization: useFrameCountOptimization
                )
                pollCycleIndex += 1
                for s in batch {
                    latestSamples[s.parameterId] = s
                    if isRecording {
                        sampleHistory.append(s)
                    }
                }
                channelHealth = await driver.channelHealth
                busTimingSnapshot = await driver.currentBusTimingSnapshot(activeChannelCount: selected.count)
                clockTick = Date()
                updateDPFRegenAndThermalState(at: clockTick, addMarkerOnTransition: isRecording)
                runSymptomAnalysis()
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    func stopPolling() {
        isPolling = false
        pollingTask?.cancel()
        pollingTask = nil
    }

    func toggleRecording() {
        isRecording.toggle()
        if isRecording {
            sessionStartDate = Date()
            if !isPolling && !stack.isReplayMode {
                startPolling()
            }
        }
    }

    func addMarker(label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let offset = Date().timeIntervalSince(sessionStartDate)
        sessionMarkers.append(ReplayMarker(timestampOffsetSec: max(0, offset), label: trimmed))
    }

    func buildCurrentRecordedSessionSnapshot() -> RecordedSession {
        let ecmIdentity = stack.ecuStates.compactMap(\.identity)
        let title = stack.isReplayMode
            ? (activeReplayTemplate?.titleIt ?? "Sessione Replay Esempio")
            : "Sessione Stelvio (\(Date().formatted(date: .abbreviated, time: .shortened)))"
        return RecordedSession(
            titleIt: title,
            isExampleReplay: stack.isReplayMode,
            vehicleModel: "Alfa Romeo Stelvio 2.2 JTDm (949)",
            variantId: selectedVariantId,
            vin: localVIN,
            adapterName: gattReport?.peripheralName ?? "KONNWEI BLE 5.0",
            ecuIdentities: ecmIdentity,
            dtcs: dtcs,
            markers: sessionMarkers,
            samples: sampleHistory,
            channelHealthSnapshot: Array(channelHealth.values),
            analysisResults: activeSymptomAnalyses,
            imaRecords: imaRecords,
            flightRecorder: flightRecorder,
            regenEventsLog: regenEventsLog,
            healthReport: healthReport
        )
    }

    func saveCurrentSession() {
        let session = buildCurrentRecordedSessionSnapshot()
        Task {
            _ = try? await sessionStore.save(session)
            savedSessions = (try? await sessionStore.loadAll()) ?? []
        }
    }

    func runSymptomAnalysis() {
        var latestMap: [String: Double] = [:]
        for (id, sample) in latestSamples {
            if let val = sample.value {
                latestMap[id] = val
            }
        }
        var koeoMap: [String: Double] = [:]
        for sample in sampleHistory where sample.elapsedSec <= 0.5 {
            if let val = sample.value, koeoMap[sample.parameterId] == nil {
                koeoMap[sample.parameterId] = val
            }
        }
        activeSymptomAnalyses = SymptomDiagnosticEngine.analyze(
            variantId: selectedVariantId,
            dtcs: dtcs,
            latestValues: latestMap,
            koeoValues: koeoMap,
            symptomFocus: selectedSymptomFocus
        )
        healthReport = VehicleHealthEvaluator.evaluate(
            latestValues: latestMap,
            koeoValues: koeoMap,
            dtcs: dtcs,
            ecuStates: stack.ecuStates
        )
        thermalCooldown = ThermalShutdownAdvisor.evaluate(values: latestMap, isRegenerating: dpfRegenSnapshot.isRegenerating)
    }

    private func updateDPFRegenAndThermalState(at date: Date, addMarkerOnTransition: Bool) {
        var latestMap: [String: Double] = [:]
        for (id, sample) in latestSamples {
            if let val = sample.value { latestMap[id] = val }
        }
        let res = dpfRegenMonitor.update(values: latestMap, at: date)
        self.dpfRegenSnapshot = res.snapshot
        self.thermalCooldown = ThermalShutdownAdvisor.evaluate(values: latestMap, isRegenerating: res.snapshot.isRegenerating)

        if let ev = res.event {
            let logLine = "\(ev.titleIt): \(ev.bodyIt)"
            regenEventsLog.append(logLine)
            if addMarkerOnTransition {
                addMarker(label: ev.titleIt)
            }
            if enableRegenNotifications {
                IOSRegenNotificationManager.shared.postRegenNotification(ev, speakVoice: enableVoiceRegenAlerts)
            }
        }
    }

    func updateBusTimingProfile(_ profile: OBDBusTimingProfile) {
        guard let driver else { return }
        Task {
            await driver.setTimingProfile(profile)
            self.busTimingSnapshot = await driver.currentBusTimingSnapshot(activeChannelCount: selectedParameterIds.count)
        }
    }

    func simulateRegenNotificationTest() {
        let ev = DPFRegenNotificationEvent(
            kind: .active,
            titleIt: "Prova Avviso: Rigenerazione DPF Avviata",
            bodyIt: "Non spegnere il motore se possibile. T.DPF 615 °C · Avanzamento 45% (simulata).",
            voicePromptIt: "Prova avviso vocale: rigenerazione filtro antiparticolato avviata.",
            progressPct: 45,
            dpfTempUpC: 615,
            sootGrams: 11.2
        )
        Task {
            _ = await IOSRegenNotificationManager.shared.requestAuthorizationIfNeeded()
            IOSRegenNotificationManager.shared.postRegenNotification(ev, speakVoice: enableVoiceRegenAlerts)
        }
    }

    func evaluateGovernance(simulatedAutoAuthFailure: String? = nil) {
        let trimmedSerial = autoAuthToolSerial.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = SGWAssessmentContext(
            modelYear: vehicleModelYear,
            marketOrigin: marketOrigin,
            countryOfUse: countryOfUse,
            sgwBypassInstalled: sgwBypassNote,
            hasOfficialPartnerSDK: hasAutoAuthPartnerSDK,
            hasOperatorRegistration: false,
            toolManufacturer: autoAuthToolManufacturer,
            toolSerialNumber: trimmedSerial.isEmpty ? nil : trimmedSerial
        )
        sgwState = sgwManager.evaluate(context: ctx, simulatedServerFailure: simulatedAutoAuthFailure)
        let partnerCfg = AutoAuthPartnerConfiguration(
            partnerBaseURL: URL(string: autoAuthPartnerBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            clientId: autoAuthClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : autoAuthClientId,
            toolManufacturer: autoAuthToolManufacturer,
            toolModel: autoAuthToolModel,
            toolSerialNumber: trimmedSerial.isEmpty ? nil : trimmedSerial
        )
        autoAuthEligibility = autoAuthClient.evaluateEligibility(
            context: ctx,
            config: partnerCfg,
            regions: cachedAutoAuthRegions
        )
        if let modules = catalog?.modules {
            let v = latestSamples["ecm_voltage_internal"]?.value ?? gattReport.flatMap { _ in stack.elmInterpreter.isUsable ? 12.6 : nil }
            let rpm = latestSamples["ecm_rpm"]?.value
            proxiPreflight = proxiService.preflightCheck(
                modules: modules,
                ecuStates: stack.ecuStates,
                sgwState: sgwState,
                voltageV: v,
                rpm: rpm
            )
        }
    }

    /// Verifica live gli endpoint CORS pubblici AutoAuth (`getRegionOemToolCompatibility` e `getUIConfigs`).
    func verifyAutoAuthPublicAPI() {
        isVerifyingAutoAuth = true
        Task {
            let result = await autoAuthClient.verifyPublicEndpointsLive()
            self.cachedAutoAuthRegions = result.regions
            self.autoAuthTraces = result.traces
            self.autoAuthLiveStatusIt = result.usedFallbackSnapshot
                ? "Rete offline/bloccata: usato snapshot verificato 2026-11-27 (\(result.regions.count) regioni)."
                : "API pubbliche AutoAuth verificate live (\(result.regions.count) regioni, \(result.uiConfig?.shopMaxValues?.standardMaxTools ?? 0) tool max standard)."
            self.isVerifyingAutoAuth = false
            self.evaluateGovernance()
        }
    }

    /// Dimostra in modo deterministico l'intero flusso Partner SDK (OAuth2 -> UDS 27 01 -> Cloud Unlock -> UDS 27 02) con Mock URLSession + ReplayTransport.
    func simulatePartnerSGWHandshake(scenario: String) {
        isVerifyingAutoAuth = true
        Task {
            guard let template = catalog?.replaySessions.first else {
                isVerifyingAutoAuth = false
                return
            }
            let mockScenario: MockAutoAuthHTTPTransport.Scenario
            let mfr: String
            let serial: String?
            let baseURL: URL?
            let clientId: String?

            switch scenario {
            case "ok_200":
                mockScenario = .successFullUnlock
                mfr = "Launch"
                serial = "989190001234"
                baseURL = URL(string: "https://partner-sandbox.autoauth.invalid")
                clientId = "demo-partner-client"
            case "denied_401":
                mockScenario = .accessDenied401
                mfr = "Launch"
                serial = "989190001234"
                baseURL = URL(string: "https://partner-sandbox.autoauth.invalid")
                clientId = "demo-partner-client"
            case "expired_401":
                mockScenario = .sessionExpiredOnUnlock401
                mfr = "Launch"
                serial = "989190001234"
                baseURL = URL(string: "https://partner-sandbox.autoauth.invalid")
                clientId = "demo-partner-client"
            case "offline":
                mockScenario = .serviceOffline
                mfr = "Launch"
                serial = "989190001234"
                baseURL = URL(string: "https://partner-sandbox.autoauth.invalid")
                clientId = "demo-partner-client"
            default: // "konnwei_blocked"
                mockScenario = .uncertifiedTool403
                mfr = "KONNWEI"
                serial = nil
                baseURL = nil
                clientId = nil
            }

            let mockHTTP = MockAutoAuthHTTPTransport(scenario: mockScenario)
            let sdkClient = AutoAuthSDKClient(publicHTTP: mockHTTP)
            let replay = ReplayTransport(template: template, faultRules: [
                .rawOverride(prefix: "1003", rawText: "18DAF1DA 50 03 00 32 01 F4>"),
                .rawOverride(prefix: "2701", rawText: "18DAF1DA 67 01 DE AD BE EF>"),
                .rawOverride(prefix: "2702", rawText: "18DAF1DA 67 02>")
            ])
            _ = try? await replay.connect(adapterId: "AA-SIM")
            let drv = ELM327SessionDriver(transport: replay)
            _ = try? await drv.initializeELM()

            let ctx = SGWAssessmentContext(
                modelYear: 2019,
                marketOrigin: .northAmerica,
                countryOfUse: "USA",
                hasOfficialPartnerSDK: baseURL != nil,
                hasOperatorRegistration: true,
                toolManufacturer: mfr,
                toolSerialNumber: serial
            )
            let cfg = AutoAuthPartnerConfiguration(
                partnerBaseURL: baseURL,
                clientId: clientId,
                toolManufacturer: mfr,
                toolModel: mfr == "KONNWEI" ? "BLE 5.0" : "X431",
                toolSerialNumber: serial
            )
            let result = await sdkClient.performSGWUnlock(
                driver: drv,
                context: ctx,
                config: cfg,
                operatorUsername: "tech_demo",
                operatorPasswordSecret: "demo_secret_never_logged",
                vin: localVIN
            )
            self.sgwState = result.state
            self.autoAuthTraces = result.traces
            self.autoAuthEligibility = sdkClient.evaluateEligibility(context: ctx, config: cfg, regions: self.cachedAutoAuthRegions)
            self.autoAuthLiveStatusIt = "Simulazione Partner SDK (\(scenario)): \(result.state.labelIt)"
            self.isVerifyingAutoAuth = false
        }
    }

    func triggerProtectedAdaptation(_ adaptation: AdaptationDefinition) {
        Task {
            let v = latestSamples["ecm_voltage_internal"]?.value
            let rpm = latestSamples["ecm_rpm"]?.value
            let outcome = await adaptationService.executeAuthorizedProcedure(
                adaptation: adaptation,
                initialSnapshot: [:],
                rpm: rpm,
                voltageV: v,
                sgwState: sgwState,
                operatorConfirmed: operatorConfirmedProtectedWrite,
                isConnected: stack.bleConnection.isConnected
            ) {
                return "Verifica OK"
            }
            switch outcome {
            case .blocked(let reasons):
                lastProtectedOperationOutcomeIt = "BLOCCATO: " + reasons.joined(separator: " | ")
            case .completedVerified(_, let check):
                lastProtectedOperationOutcomeIt = "COMPLETATO: \(check)"
            case .interruptedUncertainOutcome(_, let fail, let recovery):
                lastProtectedOperationOutcomeIt = "INTERROTTO (ESITO INCERTO): \(fail). Recupero: \(recovery)"
            }
        }
    }

    func inspectLocalECUFile(_ url: URL) {
        guard let variants = catalog?.variants else { return }
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            ecuFileInspection = try ECUFileInspector.inspect(fileURL: url, catalogVariants: variants)
        } catch {
            lastProtectedOperationOutcomeIt = "Errore ispezione file ECU: \(error.localizedDescription)"
        }
    }

    func exportURLs(for session: RecordedSession) -> [URL] {
        guard let params = catalog?.parameters else { return [] }
        let byId = Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0) })
        let csv = ReportExporter.exportCSV(session: session, parametersById: byId, redactPersonalData: redactExports)
        let md = ReportExporter.exportMarkdownReport(session: session, parametersById: byId, redactPersonalData: redactExports)
        let tmp = FileManager.default.temporaryDirectory
        let csvURL = tmp.appendingPathComponent("stelvio_campioni_\(session.id.prefix(8)).csv")
        let mdURL = tmp.appendingPathComponent("stelvio_report_\(session.id.prefix(8)).md")
        try? csv.write(to: csvURL, atomically: true, encoding: .utf8)
        try? md.write(to: mdURL, atomically: true, encoding: .utf8)
        return [mdURL, csvURL]
    }

    func exportAIURLs(for session: RecordedSession) -> [URL] {
        guard let params = catalog?.parameters else { return [] }
        let byId = Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0) })
        let llmsMd = LLMDiagnosticExporter.exportLLMsContextMarkdown(
            session: session,
            parametersById: byId,
            busTiming: busTimingSnapshot,
            healthReport: session.healthReport ?? healthReport,
            redactPersonalData: redactExports
        )
        let aiJSON = LLMDiagnosticExporter.exportStructuredAIJSON(
            session: session,
            parametersById: byId,
            busTiming: busTimingSnapshot,
            healthReport: session.healthReport ?? healthReport,
            redactPersonalData: redactExports
        )
        let tmp = FileManager.default.temporaryDirectory
        let llmsURL = tmp.appendingPathComponent("stelvio_llms_\(session.id.prefix(8)).txt")
        let jsonURL = tmp.appendingPathComponent("stelvio_ai_context_\(session.id.prefix(8)).json")
        try? llmsMd.write(to: llmsURL, atomically: true, encoding: .utf8)
        try? aiJSON.write(to: jsonURL, atomically: true, encoding: .utf8)
        return [llmsURL, jsonURL]
    }

    func copyCurrentSessionLLMsToClipboard() {
        let session = buildCurrentRecordedSessionSnapshot()
        copySessionLLMsToClipboard(session)
    }

    func copySessionLLMsToClipboard(_ session: RecordedSession) {
        guard let params = catalog?.parameters else { return }
        let byId = Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0) })
        let llmsMd = LLMDiagnosticExporter.exportLLMsContextMarkdown(
            session: session,
            parametersById: byId,
            busTiming: busTimingSnapshot,
            healthReport: session.healthReport ?? healthReport,
            redactPersonalData: redactExports
        )
        IOSRegenNotificationManager.shared.copyToClipboard(llmsMd)
        aiClipboardConfirmationIt = "Contesto AI (`llms.txt`, \(llmsMd.count) caratteri) copiato negli appunti\(redactExports ? " con VIN oscurato" : "")."
    }
}
