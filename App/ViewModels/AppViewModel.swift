import Foundation
import SwiftUI
import StelvioDiagCore

enum TelemetryPreset: String, CaseIterable, Identifiable {
    case dpfFocused = "Profilo DPF Dedicato"
    case defaultStelvio = "Preferiti Stelvio"
    case dpfRegen = "DPF & Rigenerazione (Completo)"
    case turboAir = "Turbo, MAP & Aria"
    case injection5Stage = "Iniezione 5 Stadi & Rail"
    case oilThermal = "Olio, Termico & Candelette"
    case transmissionIbsTpms = "AT8 · IBS · TPMS"

    var id: String { rawValue }

    var parameterIds: Set<String> {
        switch self {
        case .dpfFocused:
            return [
                "ecm_dpf_diff_pressure", "ecm_rpm", "obd_rpm_010c", "ecm_dpf_temp_up", "ecm_dpf_temp_down",
                DPFDiagnosticSignals.payload18AA, "ecm_dpf_clogging_pct", "ecm_dpf_regen_progress", DPFDiagnosticSignals.udsStatus18E5,
                "ecm_fuel_after", "ecm_dpf_interrupted_regens", "ecm_dpf_total_regens",
                "ecm_dpf_km_since_regen", "ecm_dpf_flow_res_regens", "ecm_dpf_mean_distance",
                "ecm_dpf_mean_duration", "ecm_dpf_km_replacement", "ecm_coolant_temp"
            ]
        case .defaultStelvio:
            return [
                "ecm_rpm", "ecm_coolant_temp", "ecm_voltage_internal",
                "ecm_boost_target", "ecm_boost_measured", "ecm_baro_pressure",
                "ecm_rail_target", "ecm_rail_measured", "ecm_dpf_diff_pressure",
                "ecm_dpf_clogging_pct", DPFDiagnosticSignals.payload18AA,
                "ecm_egr_target", "ecm_egr_measured", "calc_boost_rel_bar"
            ]
        case .dpfRegen:
            return [
                "ecm_rpm", "obd_rpm_010c", "ecm_coolant_temp", "ecm_dpf_diff_pressure",
                "ecm_dpf_clogging_pct", DPFDiagnosticSignals.payload18AA, "ecm_dpf_regen_progress",
                "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_egt_turbo_in",
                "ecm_dpf_km_since_regen", "ecm_dpf_km_replacement", "ecm_dpf_flow_res_regens",
                "ecm_fuel_after", "ecm_inj_adv_after", "ecm_dpf_mean_regen_temp",
                "ecm_dpf_total_regens", "ecm_dpf_interrupted_regens"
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
                "ecm_oil_level_mm", "ecm_oil_changes_count", "ecm_oil_changes_manual",
                "ecm_oil_last_change_km", "ecm_oil_next_change_km", "calc_km_since_oil_change",
                "ecm_glow_plug_cmd", "ecm_fuel_water_sensor"
            ]
        case .transmissionIbsTpms:
            return [
                "ecm_rpm", "ecm_speed", "ecm_gear",
                "tcm_gearbox_oil_temp", "tcm_torque_nm", "tcm_dna_mode", "calc_power_cv",
                "ecm_ibs_charge_pct", "bcm_voltage_module", "bcm_voltage_ibs", "bcm_soc_ibs", "bcm_current_ibs", "bcm_temp_ibs",
                "ipc_service_km_remaining", "ipc_service_days_remaining",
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

    @Published private(set) var selectedParameterIds = TelemetryPreset.defaultStelvio.parameterIds
    @Published private(set) var preparingSession = false
    @Published private(set) var closingSession = false
    @Published private(set) var scanningDTCs = false
    @Published var pollingScheduleMode: PollingScheduleMode = .priorityOptimized
    @Published var useFrameCountOptimization: Bool = true

    @Published var supportedStandardPIDs: Set<String> = []
    @Published var dtcs: [DTCRecord] = []
    @Published var imaRecords: [InjectorIMARecord] = []
    @Published var flightRecorder: ECUFlightRecorderSnapshot?
    @Published var includeRFHUBKeyAudit: Bool = true
    @Published var c1BroadcastSnapshot: C1CANBroadcastSnapshot?
    @Published var isReadingC1Broadcast: Bool = false
    @Published var c1BroadcastStatusIt: String?
    @Published private(set) var isMonitoringOilPressure = false
    @Published var proxiHexInput: String = ""
    @Published var proxiBackupReport: ProxiBackupInspectionReport?
    @Published var proxiInspectorStatusIt: String?
    @Published var imaDraftInput: String = ""
    @Published var imaValidationOutcomeIt: String?
    /// Campioni per la dashboard: mantiene sempre l'ultimo valore VALIDATO per ciascun parametro (non sovrascritto da timeout o DID errati), oppure l'ultimo tentativo fallito se non c'è mai stata una lettura valida.
    @Published var latestSamples: [String: SamplePoint] = [:]
    @Published var lastValidSamples: [String: SamplePoint] = [:]
    @Published var lastAttemptSamples: [String: SamplePoint] = [:]
    @Published var recentRequestTraces: [OBDRequestTrace] = []
    @Published var sampleHistory: [SamplePoint] = []
    @Published var channelHealth: [String: ChannelHealth] = [:]

    @Published var isPolling: Bool = false
    @Published var isRecording: Bool = false
    @Published private(set) var isRecordingTrip = false
    @Published private(set) var isFinishingTrip = false
    @Published private(set) var tripSampleCount = 0
    @Published private(set) var tripStatusIt: String?
    @Published private(set) var isCapturingRawCAN = false
    @Published private(set) var rawCANExportURL: URL?
    @Published private(set) var rawCANStatusIt: String?
    @Published var sessionMarkers: [ReplayMarker] = []
    @Published var saveStatus: String?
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
    @Published var calibrationVerification: CalibrationVerificationReport = CalibrationIdentityResolver.resolve(selectedVariantId: "stelvio-949-22jtdm-210-e6b-g142", ecuIdentities: [])
    @Published var koeoDPFZero: KOEODPFZeroCalibration?
    @Published var koeoCalibrationStatusIt: String?
    @Published var isRecordingKOEOZero: Bool = false
    @Published var pairedComparisons: [PairedSignalComparison] = []
    @Published var postRegenCapture: DPFPostRegenCapture?
    @Published var structuredRegenEvents: [DPFRegenNotificationEvent] = []
    @Published var busTimingProfile: OBDBusTimingProfile = .autoAdaptive
    @Published var busTimingSnapshot: OBDBusTimingSnapshot?
    @Published var enableRegenNotifications: Bool = true
    @Published var enableVoiceRegenAlerts: Bool = false
    @Published var keepScreenAwake: Bool = true
    @Published var regenEventsLog: [String] = []
    @Published var aiClipboardConfirmationIt: String?

    private let preferences: UserDefaults
    private var awaitingBluetooth = false
    private let makeBLETransport: () -> DiagnosticTransportProtocol
    private lazy var bleTransport = makeBLETransport()
    private var activeTransport: DiagnosticTransportProtocol?
    private var driver: ELM327SessionDriver?
    private let sessionStore = LocalSessionStore()
    private let sgwManager = SGWManager()
    private let autoAuthClient = AutoAuthSDKClient()
    private var cachedAutoAuthRegions: [AutoAuthRegionCompatibility] = (try? AutoAuthSDKClient.loadBundledSnapshot().regions) ?? []
    private let adaptationService = AdaptationService()
    private let proxiService = ProxiAlignmentService()

    private var setupTask: Task<Void, Never>?
    private var dtcTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?
    private var oilPressureTask: Task<Void, Never>?
    private var sessionStartDate: Date = Date()
    private var pollCycleIndex: Int = 0
    private struct TripRecording {
        let id = UUID().uuidString
        let startedAt: Date
        let batches: [[ParameterDefinition]]
        var samples: [SamplePoint] = []
        var markers: [ReplayMarker] = []
        var nextCheckpoint: Date
        var nextOilRead: Date
    }
    private var tripRecording: TripRecording?
    private var tripSaveTask: Task<Void, Never>?
    private var dpfRegenMonitor = DPFRegenMonitor()
    private var streamTasks: [Task<Void, Never>] = []
    private let activeDiagService = ActiveDiagnosticsService()

    init(preferences: UserDefaults = .standard, makeBLETransport: @escaping () -> DiagnosticTransportProtocol = { CoreBluetoothELMTransport() }) {
        self.makeBLETransport = makeBLETransport
        self.preferences = preferences
        if let stored = preferences.stringArray(forKey: "telemetrySelection") { selectedParameterIds = Set(stored.map(DPFDiagnosticSignals.currentParameterID)) }
        if let zeroData = preferences.data(forKey: "koeoDPFZeroCalibration"),
           let decodedZero = try? JSONDecoder().decode(KOEODPFZeroCalibration.self, from: zeroData) {
            koeoDPFZero = decodedZero
        }
        loadCatalogAndSessions()
        refreshCalibrationVerification()
        evaluateGovernance()
        IOSRegenNotificationManager.shared.setKeepScreenAwake(keepScreenAwake)
    }

    func applyPreset(_ preset: TelemetryPreset) {
        setParameterSelection(preset.parameterIds)
        if preset == .dpfFocused {
            pollingScheduleMode = .dpfDedicated
        }
    }

    func refreshCalibrationVerification() {
        let ecmIds = stack.ecuStates.compactMap(\.identity)
        calibrationVerification = CalibrationIdentityResolver.resolve(
            selectedVariantId: activeReplayTemplate?.vehicleProfile.variantId ?? selectedVariantId,
            ecuIdentities: ecmIds,
            flightRecorder: flightRecorder,
            fileInspection: ecuFileInspection
        )
    }

    private func ingestBatchSamples(_ batch: [SamplePoint], recordToHistory: Bool) {
        for s in batch {
            lastAttemptSamples[s.parameterId] = s
            if s.value != nil {
                lastValidSamples[s.parameterId] = s
                latestSamples[s.parameterId] = s
            } else if lastValidSamples[s.parameterId] == nil {
                latestSamples[s.parameterId] = s
            }
            if recordToHistory {
                sampleHistory.append(s)
            }
        }
    }

    var selectedParameters: [ParameterDefinition] {
        (catalog?.verifiedParameters ?? []).filter { selectedParameterIds.contains($0.id) }
    }

    var displayedParameters: [ParameterDefinition] {
        tripRecording?.batches.flatMap { $0 } ?? selectedParameters
    }

    func setParameterSelection(_ ids: Set<String>) {
        let allowed = Set((catalog?.verifiedParameters ?? []).map(\.id))
        selectedParameterIds = ids.intersection(allowed)
        preferences.set(selectedParameterIds.sorted(), forKey: "telemetrySelection")
        if selectedParameterIds.isEmpty && !isRecordingTrip { stopPolling() }
    }

    var sessionReady: Bool {
        stack.bleConnection.isConnected && stack.elmInterpreter.isUsable && !preparingSession && !closingSession
    }

    private func loadCatalogAndSessions() {
        do {
            let bundle = try CatalogLoader.loadBundledCatalog()
            self.catalog = bundle
            setParameterSelection(selectedParameterIds)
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
        streamTasks.append(Task { [weak self] in
            for await state in transport.phoneBluetoothStream {
                guard let self else { return }
                stack.phoneBluetooth = state
                if awaitingBluetooth, state != .unknown, state != .resetting {
                    awaitingBluetooth = false
                    if state.isReady { scanNearby() }
                    else { stack.bleConnection = .failed(state.labelIt) }
                }
            }
        })
        streamTasks.append(Task { [weak self] in
            for await state in transport.bleStateStream {
                guard let self, activeTransport != nil, !stack.isReplayMode, !closingSession else { continue }
                if state == .disconnected && (awaitingBluetooth || (stack.bleConnection == .scanning && stack.phoneBluetooth.isReady)) { continue }
                stack.bleConnection = state
                switch state {
                case .connected(let report):
                    if driver == nil {
                        gattReport = report
                        prepareSession(transport: transport, replay: nil)
                    }
                case .failed(let reason):
                    notifyRegenMonitorOfDisconnect(reason: reason)
                    invalidateDriver()
                case .disconnected:
                    notifyRegenMonitorOfDisconnect(reason: "Collegamento BLE chiuso")
                    invalidateDriver()
                case .reconnecting(_, let reason):
                    notifyRegenMonitorOfDisconnect(reason: "Riconnessione BLE: \(reason)")
                    invalidateDriver()
                default:
                    break
                }
            }
        })
        streamTasks.append(Task { [weak self] in
            for await devices in transport.discoveredAdaptersStream {
                guard let self, activeTransport != nil, !stack.isReplayMode else { continue }
                discoveredAdapters = devices
            }
        })
    }

    private func invalidateDriver() {
        setupTask?.cancel()
        dtcTask?.cancel()
        scanningDTCs = false
        stopPolling()
        stopOilPressureMonitoring()
        isReadingC1Broadcast = false
        driver = nil
        isRecordingKOEOZero = false
        preparingSession = false
        stack.elmInterpreter = .uninitialized
        for index in stack.ecuStates.indices {
            stack.ecuStates[index].status = .notProbed
            stack.ecuStates[index].identity = nil
            stack.ecuStates[index].averageLatencyMs = nil
            stack.ecuStates[index].failureReasonIt = nil
        }
    }

    private func notifyRegenMonitorOfDisconnect(reason: String) {
        let res = dpfRegenMonitor.handleConnectionInterruption(reasonIt: reason, at: Date())
        dpfRegenSnapshot = res.snapshot
        if let ev = res.event {
            structuredRegenEvents.append(ev)
            regenEventsLog.append(ev.formattedExportSummaryIt)
            if isRecording {
                addMarker(label: ev.titleIt)
            }
        }
    }

    private func beginSession() {
        invalidateDriver()
        activeReplayTemplate = nil
        gattReport = nil
        latestSamples = [:]
        lastValidSamples = [:]
        lastAttemptSamples = [:]
        recentRequestTraces = []
        pairedComparisons = []
        saveStatus = nil
        sampleHistory = []
        sessionMarkers = []
        channelHealth = [:]
        supportedStandardPIDs = []
        dtcs = []
        imaRecords = []
        flightRecorder = nil
        c1BroadcastSnapshot = nil
        c1BroadcastStatusIt = nil
        busTimingSnapshot = nil
        activeSymptomAnalyses = []
        healthReport = nil
        koeoCalibrationStatusIt = nil
        postRegenCapture = nil
        dpfRegenMonitor.reset()
        dpfRegenSnapshot = DPFRegenSnapshot()
        thermalCooldown = ThermalShutdownAdvisor.evaluate(values: [:], isRegenerating: false)
        regenEventsLog = []
        structuredRegenEvents = []
        sessionStartDate = Date()
        refreshCalibrationVerification()
        evaluateGovernance()
    }

    func startBLEScan() {
        guard !closingSession, !stack.isReplayMode else { return }
        switch stack.bleConnection {
        case .disconnected, .scanFinished, .failed: break
        default: return
        }
        discoveredAdapters = []
        activeTransport = bleTransport
        stack.bleConnection = .scanning
        if streamTasks.isEmpty { observeBLEStreams(from: bleTransport) }
        if stack.phoneBluetooth == .unknown || stack.phoneBluetooth == .resetting {
            awaitingBluetooth = true
        } else {
            scanNearby()
        }
    }

    private func scanNearby() {
        setupTask = Task {
            do {
                try await bleTransport.startScanning()
            } catch {
                guard !Task.isCancelled else { return }
                stack.bleConnection = .failed(error.localizedDescription)
            }
        }
    }

    func connectRealAdapter(_ adapter: DiscoveredAdapter) {
        guard !closingSession, !stack.isReplayMode, discoveredAdapters.contains(where: { $0.id == adapter.id }) else { return }
        switch stack.bleConnection {
        case .scanning, .scanFinished: break
        default: return
        }
        beginSession()
        stack.bleConnection = .connecting(deviceName: adapter.name)
        setupTask = Task {
            do {
                _ = try await bleTransport.connect(adapterId: adapter.id)
            } catch {
                guard !Task.isCancelled else { return }
                stack.bleConnection = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Modalità Esempio / Replay
    func activateReplaySession(_ template: ReplaySessionTemplate) {
        guard !closingSession else { return }
        switch stack.bleConnection {
        case .disconnected, .failed, .scanFinished: break
        default: return
        }
        beginSession()
        let replay = ReplayTransport(template: template)
        activeTransport = replay
        activeReplayTemplate = template
        replayProgressIndex = 0
        stack.isReplayMode = true
        stack.replayBannerIt = template.titleIt
        stack.bleConnection = .connecting(deviceName: template.titleIt)
        selectedSymptomFocus = template.scenarioTag
        prepareSession(transport: replay, replay: template)
    }

    private func prepareSession(transport: DiagnosticTransportProtocol, replay template: ReplaySessionTemplate?) {
        preparingSession = true
        let drv = ELM327SessionDriver(transport: transport, timingProfile: busTimingProfile)
        driver = drv
        stack.elmInterpreter = .resetting
        setupTask = Task {
            defer { if !Task.isCancelled { preparingSession = false } }
            do {
                if let template {
                    try await transport.startScanning()
                    let report = try await transport.connect(adapterId: "REPLAY-\(template.id)")
                    try Task.checkCancellation()
                    gattReport = report
                    stack.bleConnection = .connected(report)
                }
                let elm = try await drv.initializeELM()
                try Task.checkCancellation()
                stack.elmInterpreter = elm
                let pids = (try? await drv.querySupportedOBDPIDs()) ?? []
                try Task.checkCancellation()
                supportedStandardPIDs = pids
                if let modules = catalog?.modules {
                    let states = await drv.probeModules(modules)
                    try Task.checkCancellation()
                    stack.ecuStates = states
                }
                if let definitions = catalog?.dtcs {
                    let records = (try? await drv.readDTCs(catalog: definitions)) ?? []
                    try Task.checkCancellation()
                    dtcs = records
                }
                if let template, let replay = transport as? ReplayTransport {
                    sessionMarkers = template.markers
                    await stepReplayAllFrames(replay: replay, driver: drv, template: template)
                }
                try Task.checkCancellation()
                await refreshDeepECUData(driver: drv)
                refreshCalibrationVerification()
                let timing = await drv.currentBusTimingSnapshot(activeChannelCount: selectedParameterIds.count)
                try Task.checkCancellation()
                busTimingSnapshot = timing
                evaluateGovernance()
                runSymptomAnalysis()
            } catch {
                guard !Task.isCancelled else { return }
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
        let records = await ECUDeepInspectionService.readInjectorIMACodes(driver: drv, latestCorrections: corrMap)
        guard !Task.isCancelled else { return }
        let recorder = await ECUDeepInspectionService.readFlightRecorder(
            driver: drv,
            includeRFHUBKeyAudit: includeRFHUBKeyAudit
        )
        guard !Task.isCancelled else { return }
        imaRecords = records
        flightRecorder = recorder
        if stack.isReplayMode {
            let bc = await drv.readPassiveC1CANBroadcastSnapshot()
            guard !Task.isCancelled else { return }
            c1BroadcastSnapshot = bc
        }
    }

    func scanAllECUDTCs() {
        guard let drv = driver, let modules = catalog?.modules, let dtcCat = catalog?.dtcs else { return }
        guard sessionReady, !isPolling, !scanningDTCs, !isCapturingRawCAN else { return }
        scanningDTCs = true
        dtcTask = Task {
            let records = await drv.scanAllModulesDTCs(modules: modules, catalog: dtcCat)
            guard !Task.isCancelled else { return }
            dtcs = records
            scanningDTCs = false
        }
    }

    func clearAllDTCs() {
        guard stack.isReplayMode, activeTransport is ReplayTransport else {
            lastProtectedOperationOutcomeIt = "Cancellazione DTC disponibile solo in replay. La cancellazione sul veicolo richiede collaudo."
            return
        }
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
                ? "Prerequisiti preliminari soddisfatti per \(test.titleIt). Esecuzione sul veicolo in attesa di collaudo."
                : "TEST ATTUATORE BLOCCATO: " + blockers.joined(separator: " | ")
        }
    }

    private func stepReplayAllFrames(replay: ReplayTransport, driver: ELM327SessionDriver, template: ReplaySessionTemplate) async {
        guard let catalog else { return }
        let paramsToRead = catalog.verifiedParameters.filter { parameter in
            selectedParameterIds.contains(parameter.id) ||
                template.frames.contains { $0.responsesHex[parameter.id] != nil }
        }
        for idx in 0..<template.frames.count {
            replayProgressIndex = idx
            await replay.setFrameIndex(idx)
            let samples = await driver.pollParameters(
                paramsToRead,
                sessionStart: sessionStartDate,
                totalChannelCount: paramsToRead.count,
                allCatalogParameters: catalog.parameters
            )
            guard !Task.isCancelled else { return }
            ingestBatchSamples(samples, recordToHistory: true)
            updateDPFRegenAndThermalState(at: Date().addingTimeInterval(template.frames[idx].timestampOffsetSec), addMarkerOnTransition: false)
        }
        let health = await driver.channelHealth
        let traces = await driver.recentRequestTraces
        guard !Task.isCancelled else { return }
        channelHealth = health
        recentRequestTraces = traces
    }

    func disconnect() {
        guard !closingSession else { return }
        awaitingBluetooth = false
        closingSession = true
        invalidateDriver()
        let transport = activeTransport
        activeTransport = nil
        discoveredAdapters = []
        stack.bleConnection = .disconnected
        stack.isReplayMode = false
        stack.replayBannerIt = nil
        Task {
            await transport?.stopScanning()
            await transport?.disconnect()
            closingSession = false
        }
    }

    // MARK: - Polling Tempo Reale & Registrazione
    func togglePolling() {
        if isRecordingTrip {
            finishTripRecording()
        } else if isPolling {
            stopPolling()
        } else {
            startPolling()
        }
    }

    func startPolling() {
        guard let driver, sessionReady, isRecordingTrip || !selectedParameterIds.isEmpty,
              !isPolling, !scanningDTCs, !isRecordingKOEOZero, !isCapturingRawCAN else { return }
        isPolling = true
        if !stack.isReplayMode && enableRegenNotifications {
            Task { _ = await IOSRegenNotificationManager.shared.requestAuthorizationIfNeeded() }
        }
        if sampleHistory.isEmpty { sessionStartDate = Date() }
        pollCycleIndex = 0
        pollingTask = Task {
            while !Task.isCancelled && isPolling {
                let tripBatches = tripRecording?.batches
                let selected = tripBatches.map { $0[pollCycleIndex % $0.count] } ?? selectedParameters
                let startedAt = tripRecording?.startedAt ?? sessionStartDate
                let batch = await driver.pollParameters(
                    selected,
                    sessionStart: startedAt,
                    totalChannelCount: selected.count,
                    cycleIndex: pollCycleIndex,
                    scheduleMode: tripBatches == nil ? pollingScheduleMode : .uniformEveryCycle,
                    useFrameCountOptimization: useFrameCountOptimization,
                    allCatalogParameters: catalog?.parameters ?? [],
                    prioritizeDPFCompletionEvidence: dpfRegenSnapshot.isRegenerating || dpfRegenMonitor.isAwaitingPostRegenCapture
                )
                guard !Task.isCancelled else { return }
                pollCycleIndex += 1
                ingestBatchSamples(batch, recordToHistory: isRecording && !isRecordingTrip)
                if isRecordingTrip {
                    tripRecording?.samples.append(contentsOf: batch)
                    tripSampleCount = tripRecording?.samples.count ?? 0
                    if isFinishingTrip {
                        stopPolling()
                        return
                    }
                    if let nextOilRead = tripRecording?.nextOilRead, Date() >= nextOilRead {
                        let rpm = catalog?.parameter(id: "obd_rpm_010c")
                        let oil = await Task {
                            await driver.readOilPressureSample(rpmDefinition: rpm, sessionStart: startedAt)
                        }.value
                        guard !Task.isCancelled else { return }
                        ingestBatchSamples([oil], recordToHistory: false)
                        tripRecording?.samples.append(oil)
                        tripRecording?.nextOilRead = Date().addingTimeInterval(8)
                        tripSampleCount = tripRecording?.samples.count ?? 0
                    }
                }
                channelHealth = await driver.channelHealth
                recentRequestTraces = await driver.recentRequestTraces
                busTimingSnapshot = await driver.currentBusTimingSnapshot(activeChannelCount: selected.count)
                clockTick = Date()
                if batch.contains(where: {
                    if case .adapterError(let msg) = $0.attemptStatus { return msg.localizedCaseInsensitiveContains("interrotta") || msg.localizedCaseInsensitiveContains("non connesso") }
                    return false
                }) {
                    notifyRegenMonitorOfDisconnect(reason: "Trasferimento OBD interrotto durante il polling")
                } else {
                    updateDPFRegenAndThermalState(at: clockTick, addMarkerOnTransition: isRecording)
                }
                runSymptomAnalysis()
                if isFinishingTrip {
                    stopPolling()
                    return
                }
                if let nextCheckpoint = tripRecording?.nextCheckpoint, Date() >= nextCheckpoint {
                    tripRecording?.nextCheckpoint = Date().addingTimeInterval(30)
                    persistTrip(final: false)
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    func stopPolling() {
        if isRecordingTrip {
            persistTrip(final: true)
            tripRecording = nil
            isRecordingTrip = false
            isFinishingTrip = false
        }
        isPolling = false
        isRecording = false
        pollingTask?.cancel()
        pollingTask = nil
    }

    func toggleRecording() {
        guard !isRecordingTrip, !isCapturingRawCAN else { return }
        guard sessionReady, !scanningDTCs, !selectedParameterIds.isEmpty || isMonitoringOilPressure else { return }
        isRecording.toggle()
        if isRecording {
            if sampleHistory.isEmpty && !isMonitoringOilPressure { sessionStartDate = Date() }
            if !isPolling && !isMonitoringOilPressure {
                startPolling()
            }
        }
    }

    func addMarker(label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let start = tripRecording?.startedAt {
            tripRecording?.markers.append(ReplayMarker(timestampOffsetSec: max(0, Date().timeIntervalSince(start)), label: trimmed))
            return
        }
        let offset = Date().timeIntervalSince(sessionStartDate)
        sessionMarkers.append(ReplayMarker(timestampOffsetSec: max(0, offset), label: trimmed))
    }

    var canStartTripRecording: Bool {
        sessionReady && !stack.isReplayMode && !isPolling && !isRecording &&
            !scanningDTCs && !isRecordingKOEOZero && !isReadingC1Broadcast && !isMonitoringOilPressure && !isCapturingRawCAN
    }

    func captureRawCAN() {
        guard let driver, canStartTripRecording else { return }
        isCapturingRawCAN = true
        rawCANStatusIt = "Ascolto C1-CAN in corso…"
        Task {
            defer { isCapturingRawCAN = false }
            do {
                let output = try await driver.captureUnfilteredC1CAN()
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("Stelvio-CAN-\(UUID().uuidString.prefix(8)).txt")
                try output.write(to: file, atomically: true, encoding: .utf8)
                rawCANExportURL = file
                rawCANStatusIt = "Cattura pronta."
            } catch {
                rawCANStatusIt = "Cattura interrotta. " + error.localizedDescription
            }
        }
    }

    func startTripRecording() {
        guard canStartTripRecording else { return }
        refreshCalibrationVerification()
        let variant = calibrationVerification.verifiedVariantId ?? selectedVariantId
        guard let batches = catalog?.tripRecordingBatches(variantID: variant), !batches.isEmpty else { return }
        let now = Date()
        tripRecording = TripRecording(startedAt: now, batches: batches, nextCheckpoint: now, nextOilRead: now)
        tripSampleCount = 0
        tripStatusIt = nil
        isRecordingTrip = true
        isRecording = true
        startPolling()
    }

    func finishTripRecording() {
        guard isRecordingTrip else { return }
        isFinishingTrip = true
    }

    private func persistTrip(final: Bool) {
        guard let trip = tripRecording, !trip.samples.isEmpty else {
            if final { tripStatusIt = "Nessun campione acquisito." }
            return
        }
        let session = buildRecordedSessionSnapshot(trip: trip)
        let pendingSave = tripSaveTask
        if final { tripStatusIt = "Salvataggio tragitto…" }
        tripSaveTask = Task {
            await pendingSave?.value
            do {
                _ = try await sessionStore.save(session)
                if final {
                    savedSessions.removeAll { $0.id == session.id }
                    savedSessions.insert(session, at: 0)
                    if !isRecordingTrip { tripStatusIt = "Tragitto salvato in Sessioni." }
                }
            } catch {
                if final || tripRecording?.id == session.id {
                    if final {
                        savedSessions.removeAll { $0.id == session.id }
                        savedSessions.insert(session, at: 0)
                    }
                    tripStatusIt = (final ? "Esporta il tragitto da Sessioni prima di chiudere l’app. " : "")
                        + "Salvataggio non riuscito. " + error.localizedDescription
                }
            }
        }
    }

    /// Avvia la fase guidata a quadro acceso e motore spento (KOEO) per registrare lo zero del ΔP DPF (`22 18 E2`) e salvare l'offset.
    func recordGuidedKOEODPFZero() {
        guard let driver, sessionReady, !isRecordingKOEOZero, !stack.isReplayMode, !isRecordingTrip, !isCapturingRawCAN,
              let params = catalog?.parameters,
              let dpDef = params.first(where: { $0.id == "ecm_dpf_diff_pressure" }),
              let rpmDef = params.first(where: { $0.id == "ecm_rpm" }) else {
            koeoCalibrationStatusIt = "Connetti prima l'adattatore a quadro acceso (MAR) e motore spento."
            return
        }
        let wasPolling = isPolling
        if wasPolling { stopPolling() }
        isRecordingKOEOZero = true
        koeoCalibrationStatusIt = "Verifica 0 giri/min prima e dopo ciascuna lettura di ΔP…"
        Task {
            let outcome = await driver.recordGuidedKOEODPFZero(
                dpDefinition: dpDef,
                rpmDefinition: rpmDef,
                obdRPMDefinition: params.first(where: { $0.id == "obd_rpm_010c" }),
                sampleCount: 3,
                sessionStart: sessionStartDate
            )
            let health = await driver.channelHealth
            let traces = await driver.recentRequestTraces
            guard self.driver === driver else { return }
            self.channelHealth = health
            self.recentRequestTraces = traces
            switch outcome {
            case .recorded(let cal):
                self.koeoDPFZero = cal
                if let encoded = try? JSONEncoder().encode(cal) {
                    self.preferences.set(encoded, forKey: "koeoDPFZeroCalibration")
                }
                self.koeoCalibrationStatusIt = String(
                    format: "Zero ΔP KOEO registrato: %+.1f mbar (%d letture · grezzo %@)",
                    cal.offsetMbar,
                    cal.sampleCount,
                    cal.rawHexSamples.first ?? "-"
                )
            case .blocked(let reason):
                self.koeoCalibrationStatusIt = reason
            }
            self.isRecordingKOEOZero = false
            self.runSymptomAnalysis()
            if wasPolling { self.startPolling() }
        }
    }

    func buildCurrentRecordedSessionSnapshot() -> RecordedSession {
        buildRecordedSessionSnapshot(trip: nil)
    }

    private func buildRecordedSessionSnapshot(trip: TripRecording?) -> RecordedSession {
        refreshCalibrationVerification()
        let ecmIdentity = stack.ecuStates.compactMap(\.identity)
        let timestamp = trip?.startedAt ?? Date()
        let title = trip != nil ? "Tragitto Stelvio (\(timestamp.formatted(date: .abbreviated, time: .shortened)))" : activeReplayTemplate != nil
            ? (activeReplayTemplate?.titleIt ?? "Sessione Replay Esempio")
            : "Sessione Stelvio (\(Date().formatted(date: .abbreviated, time: .shortened)))"
        return RecordedSession(
            id: trip?.id ?? UUID().uuidString,
            titleIt: title,
            createdAt: timestamp,
            isExampleReplay: activeReplayTemplate != nil,
            vehicleModel: "Alfa Romeo Stelvio 2.2 JTDm (949)",
            variantId: activeReplayTemplate?.vehicleProfile.variantId ?? selectedVariantId,
            vin: activeReplayTemplate?.vehicleProfile.vin ?? localVIN,
            adapterName: gattReport?.peripheralName ?? "KONNWEI BLE 5.0",
            ecuIdentities: ecmIdentity,
            dtcs: dtcs,
            markers: trip?.markers ?? sessionMarkers,
            samples: trip?.samples ?? sampleHistory,
            channelHealthSnapshot: Array(channelHealth.values),
            analysisResults: activeSymptomAnalyses,
            imaRecords: imaRecords,
            flightRecorder: flightRecorder,
            regenEventsLog: regenEventsLog,
            regenEvents: structuredRegenEvents,
            healthReport: healthReport,
            calibrationVerification: calibrationVerification,
            koeoDPFZero: activeReplayTemplate == nil ? koeoDPFZero : nil,
            pairedComparisons: pairedComparisons,
            postRegenCapture: postRegenCapture,
            c1BroadcastSnapshot: c1BroadcastSnapshot
        )
    }

    /// Esegue in sola lettura un ascolto passivo dei frame C1-CAN 11-bit (`0x4B2` pressione/temp. olio e `0x5AE` stato DPF/NSC), ripristinando sempre `ATSP7` UDS 29-bit.
    func readC1BroadcastSnapshot() {
        guard let driver, canStartOilPressureMonitoring, !isMonitoringOilPressure else {
            c1BroadcastStatusIt = "Connetti prima l'adattatore OBD o avvia una sessione Replay."
            return
        }
        isReadingC1Broadcast = true
        c1BroadcastStatusIt = "Ascolto passivo C1-CAN 500 kbps (`0x4B2` / `0x5AE`) in corso…"
        Task {
            let snap = await driver.readPassiveC1CANBroadcastSnapshot()
            guard self.driver === driver else { return }
            self.c1BroadcastSnapshot = snap
            if snap.oilPressureBar != nil || snap.dpfRegenModeRaw != nil {
                self.c1BroadcastStatusIt = "Broadcast C1-CAN letto e sessione UDS 29-bit ripristinata."
            } else {
                self.c1BroadcastStatusIt = "Nessun frame 0x4B2/0x5AE intercettato entro il timeout (verificare quadro MAR / motore avviato)."
            }
            self.isReadingC1Broadcast = false
        }
    }

    var canStartOilPressureMonitoring: Bool {
        sessionReady && !isRecordingTrip && !isCapturingRawCAN && !isReadingC1Broadcast && !scanningDTCs && !isRecordingKOEOZero
    }

    func toggleOilPressureMonitoring() {
        if isMonitoringOilPressure {
            stopOilPressureMonitoring()
            return
        }
        guard let driver, canStartOilPressureMonitoring else { return }
        let rpm = catalog?.parameters.first { $0.id == "obd_rpm_010c" }
        if !isPolling && sampleHistory.isEmpty { sessionStartDate = Date() }
        isMonitoringOilPressure = true
        oilPressureTask = Task {
            while !Task.isCancelled && canStartOilPressureMonitoring {
                let start = sessionStartDate
                // Una lettura già avviata deve terminare e ripristinare il protocollo UDS.
                let sample = await Task {
                    await driver.readOilPressureSample(rpmDefinition: rpm, sessionStart: start)
                }.value
                guard !Task.isCancelled, self.driver === driver else { return }
                ingestBatchSamples([sample], recordToHistory: isRecording)
                if !isPolling && selectedSymptomFocus == "oil_pressure" { runSymptomAnalysis() }
                try? await Task.sleep(for: .milliseconds(300))
            }
            if !Task.isCancelled { stopOilPressureMonitoring() }
        }
    }

    private func stopOilPressureMonitoring() {
        if isMonitoringOilPressure && !isPolling { isRecording = false }
        isMonitoringOilPressure = false
        oilPressureTask?.cancel()
        oilPressureTask = nil
    }

    /// Analizza in sola lettura un backup esadecimale PROXI (157–260 byte) senza alcuna scrittura sul veicolo.
    func inspectProxiHexBackup() {
        if let report = ProxiConfigurationInspector.inspectHexBackup(proxiHexInput) {
            proxiBackupReport = report
            proxiInspectorStatusIt = "Backup PROXI analizzato in sola lettura (\(report.byteCount) byte · \(report.decodedFindings.count) parametri decodificati)."
        } else {
            proxiBackupReport = nil
            proxiInspectorStatusIt = "Inserisci un backup esadecimale PROXI valido (almeno 64 byte, tipicamente 157–260 byte da MultiECUScan/AlfaOBD)."
        }
    }

    /// Carica un backup PROXI dimostrativo da 157 byte (Stelvio 949 2.2 JTDm Q4 Euro 6b OEM) e avvia la decodifica offline.
    func loadSampleProxiHexForDemo() {
        var sample = [UInt8](repeating: 0x00, count: 157)
        sample[0] = 0x33; sample[1] = 0x32; sample[2] = 0x31; sample[3] = 0x39
        sample[57] = 0x02  // Byte 58: Cristalli comfort ON
        sample[62] = 0x03  // Byte 63: Batteria 80Ah 680A Diesel EFB/AGM
        sample[87] = 0xAC  // Byte 88: Selettore Alfa DNA OEM Tipo 1
        sample[114] = 0x15 // Byte 115: Hub Doppio USB CarPlay / Android Auto
        sample[125] = 0x00 // Byte 126: After-wipe attivo (bit 5 = 0)
        sample[155] = 0x04 // Byte 156: Palette ZF 8HP logica Europea (bit 4 = 0)
        proxiHexInput = sample.map { String(format: "%02X", $0) }.joined(separator: " ")
        inspectProxiHexBackup()
    }

    func saveCurrentSession() {
        let session = buildCurrentRecordedSessionSnapshot()
        Task {
            do {
                _ = try await sessionStore.save(session)
                savedSessions = try await sessionStore.loadAll()
                saveStatus = "Salvata in Sessioni."
            } catch {
                saveStatus = "Salvataggio non riuscito. " + error.localizedDescription
            }
        }
    }

    func runSymptomAnalysis() {
        refreshCalibrationVerification()
        var latestMap: [String: Double] = [:]
        for (id, sample) in lastValidSamples {
            if let val = sample.value {
                latestMap[id] = val
            }
        }
        let evaluatedAt = activeReplayTemplate != nil ? lastAttemptSamples.values.map(\.timestamp).max() ?? Date() : Date()
        pairedComparisons = PairedSignalEvaluator.evaluateAll(samplesByParamId: lastAttemptSamples, at: evaluatedAt)
        activeSymptomAnalyses = SymptomDiagnosticEngine.analyze(
            variantId: activeReplayTemplate?.vehicleProfile.variantId ?? selectedVariantId,
            verifiedCalibrationVariantId: calibrationVerification.verifiedVariantId,
            dtcs: dtcs,
            latestValues: latestMap,
            pairedComparisons: pairedComparisons,
            koeoZero: activeReplayTemplate == nil ? koeoDPFZero : nil,
            symptomFocus: selectedSymptomFocus,
            latestSamples: lastAttemptSamples,
            evaluatedAt: evaluatedAt,
            postRegenCapture: postRegenCapture
        )
        healthReport = VehicleHealthEvaluator.evaluate(
            latestValues: latestMap,
            dtcs: dtcs,
            ecuStates: stack.ecuStates,
            pairedComparisons: pairedComparisons,
            koeoZero: activeReplayTemplate == nil ? koeoDPFZero : nil
        )
    }

    private func updateDPFRegenAndThermalState(at date: Date, addMarkerOnTransition: Bool) {
        let sampledAt = activeReplayTemplate != nil ? lastAttemptSamples.values.map(\.timestamp).max() ?? Date() : date
        let res = dpfRegenMonitor.update(samplesByParamId: lastAttemptSamples, at: date, sampledAt: sampledAt)
        self.dpfRegenSnapshot = res.snapshot
        self.postRegenCapture = dpfRegenMonitor.postRegenCapture
        let latestMap = lastAttemptSamples.compactMapValues {
            DiagnosticComparisonContext.isRecent($0, at: sampledAt) ? $0.value : nil
        }
        self.thermalCooldown = ThermalShutdownAdvisor.evaluate(values: latestMap, isRegenerating: res.snapshot.isRegenerating)

        if let ev = res.event {
            structuredRegenEvents.append(ev)
            regenEventsLog.append(ev.formattedExportSummaryIt)
            if addMarkerOnTransition {
                addMarker(label: ev.titleIt)
            }
            if enableRegenNotifications && !stack.isReplayMode && (ev.kind == .active || ev.kind == .completed || ev.kind == .interrupted) {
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
            dpfTempUpC: 615
        )
        Task {
            _ = await IOSRegenNotificationManager.shared.requestAuthorizationIfNeeded()
            IOSRegenNotificationManager.shared.postRegenNotification(ev, speakVoice: enableVoiceRegenAlerts)
        }
    }

    func evaluateGovernance(simulatedAutoAuthFailure: String? = nil) {
        let trimmedSerial = autoAuthToolSerial.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = SGWAssessmentContext(
            modelYear: stack.isReplayMode ? (activeReplayTemplate?.vehicleProfile.modelYear ?? vehicleModelYear) : vehicleModelYear,
            marketOrigin: marketOrigin,
            countryOfUse: countryOfUse,
            sgwBypassInstalled: sgwBypassNote,
            hasOfficialPartnerSDK: hasAutoAuthPartnerSDK,
            hasOperatorRegistration: false,
            toolManufacturer: autoAuthToolManufacturer,
            toolSerialNumber: trimmedSerial.isEmpty ? nil : trimmedSerial
        )
        let assessment = sgwManager.evaluate(context: ctx, simulatedServerFailure: simulatedAutoAuthFailure)
        if simulatedAutoAuthFailure != nil {
            autoAuthLiveStatusIt = "Simulazione: \(assessment.labelIt)"
            return
        }
        sgwState = assessment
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
            let v = latestSamples["ecm_voltage_internal"]?.value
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
                vin: template.vehicleProfile.vin
            )
            self.autoAuthTraces = result.traces
            self.autoAuthLiveStatusIt = "Simulazione Partner SDK (\(scenario)): \(result.state.labelIt)"
            self.isVerifyingAutoAuth = false
        }
    }

    func triggerProtectedAdaptation(_ adaptation: AdaptationDefinition) {
        Task {
            let v = latestSamples["ecm_voltage_internal"]?.value
            let rpm = latestSamples["ecm_rpm"]?.value
            let blockers = await adaptationService.checkEligibility(
                adaptation: adaptation,
                rpm: rpm,
                voltageV: v,
                sgwState: sgwState,
                operatorConfirmed: operatorConfirmedProtectedWrite,
                isConnected: stack.bleConnection.isConnected
            )
            lastProtectedOperationOutcomeIt = blockers.isEmpty
                ? "Prerequisiti preliminari soddisfatti. Esecuzione sul veicolo in attesa di collaudo."
                : "BLOCCATO: " + blockers.joined(separator: " | ")
        }
    }

    func inspectLocalECUFile(_ url: URL) {
        guard let variants = catalog?.variants else { return }
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            ecuFileInspection = try ECUFileInspector.inspect(fileURL: url, catalogVariants: variants)
            refreshCalibrationVerification()
        } catch {
            lastProtectedOperationOutcomeIt = "Errore ispezione file ECU: \(error.localizedDescription)"
        }
    }

    func exportURLs(for session: RecordedSession, ai: Bool = false) async throws -> [URL] {
        guard let params = catalog?.parameters else { throw CocoaError(.fileReadUnknown) }
        let byId = Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0) })
        let redact = redactExports
        let timing = busTimingSnapshot
        let health = session.healthReport ?? healthReport
        return try await Task.detached(priority: .userInitiated) {
            let id = session.id.prefix(8)
            let files: [(name: String, content: String)]
            if ai {
                files = [
                    ("stelvio_llms_\(id).txt", LLMDiagnosticExporter.exportLLMsContextMarkdown(
                        session: session, parametersById: byId, busTiming: timing, healthReport: health, redactPersonalData: redact
                    )),
                    ("stelvio_ai_context_\(id).json", LLMDiagnosticExporter.exportStructuredAIJSON(
                        session: session, parametersById: byId, busTiming: timing, healthReport: health, redactPersonalData: redact
                    ))
                ]
            } else {
                files = [
                    ("stelvio_campioni_\(id).csv", ReportExporter.exportCSV(session: session, parametersById: byId, redactPersonalData: redact)),
                    ("stelvio_report_\(id).md", ReportExporter.exportMarkdownReport(session: session, parametersById: byId, redactPersonalData: redact))
                ]
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try files.map { file in
                let url = directory.appendingPathComponent(file.name)
                try file.content.write(to: url, atomically: true, encoding: .utf8)
                return url
            }
        }.value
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
