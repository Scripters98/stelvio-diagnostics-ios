import SwiftUI
import UIKit
import Charts
import StelvioDiagCore

private enum TelemetryDisplayMode: String, CaseIterable, Identifiable {
    case dashboard = "Cruscotto"
    case list = "Lista"
    var id: String { rawValue }
}

private enum MultiChartPreset: String, CaseIterable, Identifiable {
    case turbo = "Turbo"
    case rail = "Rail"
    case dpf = "DPF"
    case oilThermal = "Olio & Acqua"
    case airEgr = "Aria & VGT"
    case voltage = "Batteria"

    var id: String { rawValue }

    var primaryIds: [String] {
        switch self {
        case .turbo: return ["ecm_boost_target", "ecm_boost_measured"]
        case .rail: return ["ecm_rail_target", "ecm_rail_measured"]
        case .dpf: return ["ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_egt_turbo_in"]
        case .oilThermal: return ["can_oil_temp_c", "ecm_coolant_temp", "tcm_gearbox_oil_temp"]
        case .airEgr: return ["ecm_vgt_target", "ecm_vgt_measured", "ecm_egr_target", "ecm_egr_measured"]
        case .voltage: return ["ecm_voltage_internal", "bcm_voltage_ibs", "obd_voltage_0142"]
        }
    }

    var secondaryIds: [String] {
        switch self {
        case .dpf: return ["ecm_dpf_diff_pressure", "ecm_dpf_soot_grams"]
        case .oilThermal: return ["can_oil_pressure_bar"]
        default: return []
        }
    }

    var primaryUnit: String {
        switch self {
        case .turbo: return "mbar abs"
        case .rail: return "bar"
        case .dpf, .oilThermal: return "°C"
        case .airEgr: return "%"
        case .voltage: return "V"
        }
    }

    var secondaryTitle: String? {
        switch self {
        case .dpf: return "ΔP DPF (mbar) & Fuliggine (g)"
        case .oilThermal: return "Pressione Olio 0x4B2 (bar)"
        default: return nil
        }
    }

    func seriesLabel(for paramId: String) -> String {
        switch paramId {
        case "ecm_boost_target": return "Turbo Obiet."
        case "ecm_boost_measured": return "Turbo Mis."
        case "ecm_rail_target": return "Rail Obiet."
        case "ecm_rail_measured": return "Rail Mis."
        case "ecm_dpf_temp_up": return "T. DPF Monte"
        case "ecm_dpf_temp_down": return "T. DPF Valle"
        case "ecm_egt_turbo_in": return "EGT Turbo"
        case "ecm_dpf_diff_pressure": return "ΔP DPF (mbar)"
        case "ecm_dpf_soot_grams": return "Fuliggine (g)"
        case "can_oil_temp_c": return "T. Olio (0x4B2)"
        case "ecm_coolant_temp": return "T. Acqua"
        case "tcm_gearbox_oil_temp": return "T. Cambio AT8"
        case "can_oil_pressure_bar": return "P. Olio (bar)"
        case "ecm_vgt_target": return "VGT Obiet."
        case "ecm_vgt_measured": return "VGT Mis."
        case "ecm_egr_target": return "EGR Obiet."
        case "ecm_egr_measured": return "EGR Mis."
        case "ecm_voltage_internal": return "V. ECM"
        case "bcm_voltage_ibs": return "V. IBS"
        case "obd_voltage_0142": return "V. OBD"
        default: return paramId
        }
    }
}

struct LiveTelemetryView: View {
    @ObservedObject var viewModel: AppViewModel
    let openConnection: () -> Void
    @State private var choosing = false
    @State private var marker = ""
    @State private var displayMode: TelemetryDisplayMode = .dashboard
    @State private var selectedChart: MultiChartPreset = .turbo

    private var acquisitionEnabled: Bool {
        viewModel.sessionReady && !viewModel.scanningDTCs && !viewModel.selectedParameterIds.isEmpty
    }

    var body: some View {
        List {
            Section {
                Button { choosing = true } label: {
                    HStack {
                        Label("Scegli parametri", systemImage: "checklist")
                        Spacer()
                        Text("\(viewModel.selectedParameterIds.count)").monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }.frame(minHeight: 44)
                }
                .accessibilityIdentifier("chooseParameters")

                if viewModel.preparingSession {
                    HStack { ProgressView(); Text(viewModel.stack.isReplayMode ? "Apertura replay…" : "Preparazione della lettura…") }
                } else if viewModel.sessionReady {
                    Button(action: viewModel.togglePolling) {
                        Label(viewModel.isPolling ? "Ferma lettura" : "Avvia lettura", systemImage: viewModel.isPolling ? "pause.fill" : "play.fill")
                    }.disabled(!acquisitionEnabled)
                } else {
                    Button(action: openConnection) { Label("Vai alla connessione", systemImage: "cable.connector") }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Profilo scelto: \(viewModel.calibrationVerification.selectedProfileVariantId)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Text("SW ECU letto: \(viewModel.calibrationVerification.readECUSoftwareNumber ?? "Non ancora letto")")
                        .font(.caption2.monospaced())
                        .foregroundStyle(viewModel.calibrationVerification.isIdentityVerified ? .green : .orange)
                }
                .padding(.vertical, 2)
            }

            if viewModel.sessionReady || viewModel.koeoDPFZero != nil {
                DisclosureGroup("Zero ΔP DPF a Quadro Acceso (KOEO)") {
                    Text("Con quadro acceso (MAR) e motore spento (0 giri/min), registra lo zero del sensore 2218E2 e il valore grezzo per il confronto diretto con il Launch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if viewModel.sessionReady {
                        Button(action: viewModel.recordGuidedKOEODPFZero) {
                            Label(
                                viewModel.isRecordingKOEOZero ? "Lettura zero ΔP in corso…" : "Registra Zero ΔP (Motore Spento)",
                                systemImage: "gauge.with.dots.needle.0percent"
                            )
                        }
                        .disabled(viewModel.isRecordingKOEOZero || viewModel.scanningDTCs)
                    }

                    if let zero = viewModel.koeoDPFZero {
                        LabeledContent("Offset zero memorizzato", value: String(format: "%+.1f mbar", zero.offsetMbar))
                            .font(.caption.monospacedDigit())
                        LabeledContent("Payload grezzo KOEO", value: zero.rawHexSamples.first ?? "-")
                            .font(.caption2.monospaced())
                        if let curDP = viewModel.lastValidSamples["ecm_dpf_diff_pressure"]?.value {
                            LabeledContent("ΔP netto compensato", value: String(format: "%.1f mbar", zero.compensatedDeltaP(from: curDP)))
                                .font(.caption.bold())
                        }
                    }

                    if let statusMsg = viewModel.koeoCalibrationStatusIt {
                        Text(statusMsg).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if viewModel.sessionReady || !viewModel.sampleHistory.isEmpty {
                DisclosureGroup(viewModel.isRecording ? "Registrazione in corso" : "Registrazione") {
                    if viewModel.sessionReady {
                        Button(action: viewModel.toggleRecording) {
                            Label(viewModel.isRecording ? "Termina registrazione" : "Registra campioni",
                                  systemImage: viewModel.isRecording ? "stop.circle" : "record.circle")
                        }.disabled(!acquisitionEnabled)
                    }
                    if viewModel.isRecording {
                        TextField("Nota di misura", text: $marker)
                        Button("Aggiungi marcatore") { viewModel.addMarker(label: marker); marker = "" }
                            .disabled(marker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !viewModel.sampleHistory.isEmpty {
                        Button("Salva sessione (\(viewModel.sampleHistory.count) campioni)", action: viewModel.saveCurrentSession)
                        if let message = viewModel.saveStatus { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }

            if !viewModel.pairedComparisons.isEmpty {
                DisclosureGroup("Coppie sincrone (MAP · Rail · MAF)") {
                    ForEach(viewModel.pairedComparisons) { pair in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(pair.titleIt).font(.caption.bold())
                                Spacer()
                                Text(pair.status.rawValue)
                                    .font(.caption2.bold())
                                    .foregroundStyle(pair.status == .aligned ? .green : .orange)
                            }
                            Text(pair.summaryIt)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !viewModel.chartSamples.isEmpty {
                DisclosureGroup("Grafici multi-canale") {
                    MultiChannelChartsSection(
                        samples: viewModel.chartSamples,
                        selectedChart: $selectedChart
                    )
                }
            }

            DisclosureGroup("Campionamento & Preset") {
                Picker("Profilo", selection: $viewModel.pollingScheduleMode) {
                    Text("Dedicato DPF").tag(PollingScheduleMode.dpfDedicated)
                    Text("Per priorità").tag(PollingScheduleMode.priorityOptimized)
                    Text("Uniforme").tag(PollingScheduleMode.uniformEveryCycle)
                }
                Button("Attiva Monitoraggio Completo (con Olio 0x4B2 & DPF 0x5AE)") {
                    viewModel.applyPreset(.completeMonitor)
                }
                .font(.caption)
                Button("Attiva selezione DPF prioritaria") {
                    viewModel.applyPreset(.dpfFocused)
                }
                .font(.caption)
                Toggle("Ottimizza richieste a frame singolo", isOn: $viewModel.useFrameCountOptimization)
            }

            if !viewModel.latestSamples.isEmpty || viewModel.isPolling || !viewModel.channelHealth.isEmpty {
                Section {
                    Picker("Modalità visualizzazione", selection: $displayMode) {
                        ForEach(TelemetryDisplayMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

                    if displayMode == .dashboard {
                        let params = viewModel.selectedParameters
                        let rowIndices = Array(stride(from: 0, to: params.count, by: 2))
                        let isLive = viewModel.isPolling && !viewModel.stack.isReplayMode
                        let threshold = viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5
                        let currentRPM = viewModel.lastValidSamples["ecm_rpm"]?.value ?? viewModel.lastValidSamples["obd_rpm_010c"]?.value

                        ForEach(rowIndices, id: \.self) { startIdx in
                            let endIdx = min(startIdx + 2, params.count)
                            let rowParams = Array(params[startIdx..<endIdx])
                            HStack(spacing: 10) {
                                ForEach(rowParams) { p in
                                    NavigationLink {
                                        ParameterReadingView(viewModel: viewModel, parameter: p)
                                    } label: {
                                        DashboardGaugeCard(
                                            parameter: p,
                                            lastValid: viewModel.lastValidSamples[p.id],
                                            lastAttempt: viewModel.lastAttemptSamples[p.id],
                                            health: viewModel.channelHealth[p.id],
                                            currentRPM: currentRPM,
                                            threshold: threshold,
                                            isSelected: viewModel.selectedParameterIds.contains(p.id),
                                            live: isLive
                                        )
                                    }
                                    .buttonStyle(.borderless)
                                    .frame(maxWidth: .infinity)
                                }
                                if rowParams.count == 1 {
                                    Color.clear
                                        .frame(maxWidth: .infinity, minHeight: 1)
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    } else {
                        ForEach(viewModel.selectedParameters) { p in
                            NavigationLink {
                                ParameterReadingView(viewModel: viewModel, parameter: p)
                            } label: {
                                MetricRow(
                                    parameter: p,
                                    lastValid: viewModel.lastValidSamples[p.id],
                                    lastAttempt: viewModel.lastAttemptSamples[p.id],
                                    health: viewModel.channelHealth[p.id],
                                    threshold: viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5,
                                    isSelected: viewModel.selectedParameterIds.contains(p.id),
                                    live: viewModel.isPolling && !viewModel.stack.isReplayMode
                                )
                            }
                        }
                    }
                } header: {
                    Text(viewModel.stack.isReplayMode || viewModel.activeReplayTemplate != nil ? "Valori del replay" : (viewModel.isPolling ? "Lettura in corso" : "Ultima lettura"))
                }
            } else if viewModel.selectedParameterIds.isEmpty {
                Text("Scegli almeno un parametro per iniziare.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Misure")
        .sheet(isPresented: $choosing) { ParameterPickerView(viewModel: viewModel) }
    }
}

private struct MultiChannelChartsSection: View {
    let samples: [SamplePoint]
    @Binding var selectedChart: MultiChartPreset

    private var primaryPoints: [SamplePoint] {
        let allowed = Set(selectedChart.primaryIds)
        return samples.filter { allowed.contains($0.parameterId) && $0.value != nil }
    }

    private var secondaryPoints: [SamplePoint] {
        let allowed = Set(selectedChart.secondaryIds)
        return samples.filter { allowed.contains($0.parameterId) && $0.value != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Gruppo grafico", selection: $selectedChart) {
                ForEach(MultiChartPreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }
            .pickerStyle(.menu)

            if primaryPoints.isEmpty {
                Text("Nessun campione disponibile per il gruppo \(selectedChart.rawValue). Seleziona i relativi parametri e avvia la lettura.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Chart(primaryPoints) { s in
                    if let v = s.value {
                        LineMark(
                            x: .value("Secondi", s.elapsedSec),
                            y: .value(selectedChart.primaryUnit, v)
                        )
                        .foregroundStyle(by: .value("Serie", selectedChart.seriesLabel(for: s.parameterId)))
                    }
                }
                .chartYAxisLabel(selectedChart.primaryUnit)
                .frame(height: 170)
            }

            if let secTitle = selectedChart.secondaryTitle, !secondaryPoints.isEmpty {
                Text(secTitle)
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Chart(secondaryPoints) { s in
                    if let v = s.value {
                        LineMark(
                            x: .value("Secondi", s.elapsedSec),
                            y: .value("Valore", v)
                        )
                        .foregroundStyle(by: .value("Serie", selectedChart.seriesLabel(for: s.parameterId)))
                    }
                }
                .frame(height: 135)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ConditionalLiveClock<Content: View>: View {
    let live: Bool
    let fallbackDate: Date
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if live {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(context.date)
            }
        } else {
            content(fallbackDate)
        }
    }
}

private struct DashboardGaugeCard: View {
    let parameter: ParameterDefinition
    let lastValid: SamplePoint?
    let lastAttempt: SamplePoint?
    let health: ChannelHealth?
    let currentRPM: Double?
    let threshold: Double
    let isSelected: Bool
    let live: Bool

    var body: some View {
        let fallbackDate = lastAttempt?.timestamp ?? lastValid?.timestamp ?? Date.distantPast
        ConditionalLiveClock(live: live, fallbackDate: fallbackDate) { now in
            let state = health?.displayState(at: now, staleThresholdSec: threshold, isSelectedForPolling: isSelected)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(parameter.shortNameIt)
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(parameter.serviceHex == "CAN11" ? "0x\(parameter.canRequestHeader)" : parameter.ecu)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }

                switch state {
                case .validFresh(let val, _, _, _):
                    let tone = statusColor(for: val)
                    valueDisplay(val: val, tone: tone, isStale: false)
                    gaugeProgressBar(val: val, tone: tone)
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("LIVE")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.green)
                        Spacer()
                        if let dt = health?.averageSampleIntervalSec {
                            Text(String(format: "%.1fs", dt))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                case .staleLastValid(let val, let age, _, _, _):
                    valueDisplay(val: val, tone: .secondary, isStale: true)
                    gaugeProgressBar(val: val, tone: .orange)
                    HStack(spacing: 4) {
                        Circle().fill(.orange).frame(width: 6, height: 6)
                        Text(String(format: "Scaduto %.0fs", age))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }

                case .absent(let reason, _):
                    Text("—")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)

                case .none:
                    Text("—")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(isSelected ? "In attesa…" : "Escluso")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 102, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(borderColor(for: state), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private func valueDisplay(val: Double, tone: Color, isStale: Bool) -> some View {
        if parameter.id == "can_dpf_regen_mode" || parameter.id == "cand_ecm_dpf_status_enum" {
            let modeInt = Int(val.rounded())
            Text(shortDPFModeLabel(modeInt))
                .font(.subheadline.bold())
                .foregroundStyle(isStale ? .secondary : tone)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(val, format: .number.precision(.fractionLength(0...2)))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(isStale ? .secondary : tone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(parameter.unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func gaugeProgressBar(val: Double, tone: Color) -> some View {
        let range = gaugeDisplayRange()
        let span = max(0.0001, range.upperBound - range.lowerBound)
        let frac = min(1.0, max(0.0, (val - range.lowerBound) / span))
        return ProgressView(value: frac, total: 1.0)
            .progressViewStyle(.linear)
            .tint(tone)
            .accessibilityHidden(true)
    }

    private func gaugeDisplayRange() -> ClosedRange<Double> {
        switch parameter.id {
        case "ecm_rpm", "obd_rpm_010c": return 0...5000
        case "can_oil_pressure_bar": return 0...6.0
        case "can_oil_temp_c", "tcm_gearbox_oil_temp": return 40...140
        case "ecm_coolant_temp": return 40...120
        case "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_egt_turbo_in": return 100...750
        case "ecm_dpf_clogging_pct", "ecm_dpf_regen_progress", "bcm_soc_ibs", "ecm_oil_degradation": return 0...100
        case "ecm_dpf_diff_pressure": return 0...250
        case "ecm_dpf_soot_grams": return 0...50
        case "ecm_boost_measured", "ecm_boost_target": return 900...2800
        case "calc_boost_rel_bar": return 0...2.0
        case "ecm_rail_measured", "ecm_rail_target": return 0...2000
        case "ecm_voltage_internal", "bcm_voltage_ibs", "obd_voltage_0142": return 11.0...15.0
        default:
            let lo = parameter.minValid.isFinite ? parameter.minValid : 0
            let hi = parameter.maxValid.isFinite && parameter.maxValid > lo ? parameter.maxValid : (lo + 100)
            return lo...hi
        }
    }

    private func statusColor(for val: Double) -> Color {
        switch parameter.id {
        case "can_oil_pressure_bar":
            if let rpm = currentRPM, rpm > 700 {
                if val < 1.1 { return .red }
                if val < 1.6 { return .orange }
            }
            return .green
        case "can_oil_temp_c":
            if val >= 130 { return .red }
            if val >= 115 || val < 60 { return .orange }
            return .green
        case "ecm_coolant_temp":
            if val >= 105 { return .red }
            if val >= 98 { return .orange }
            return .primary
        case "tcm_gearbox_oil_temp":
            if val >= 115 { return .red }
            if val >= 100 { return .orange }
            return .primary
        case "ecm_dpf_temp_up", "ecm_dpf_temp_down", "ecm_egt_turbo_in":
            if val >= 550 { return .red }
            if val >= 350 { return .orange }
            return .primary
        case "ecm_dpf_clogging_pct":
            if val >= 95 { return .red }
            if val >= 80 { return .orange }
            return .primary
        case "can_dpf_regen_mode", "cand_ecm_dpf_status_enum":
            let m = Int(val.rounded())
            if m == 1 || m == 2 { return .red }
            if m == 3 || m == 4 { return .orange }
            return .green
        case "ecm_voltage_internal", "bcm_voltage_ibs", "obd_voltage_0142":
            if val < 11.8 || val > 15.2 { return .red }
            if val < 12.2 { return .orange }
            return .green
        case "bcm_soc_ibs", "ecm_oil_degradation":
            if val < 15 { return .red }
            if val < 65 && parameter.id == "bcm_soc_ibs" { return .orange }
            if val < 25 && parameter.id == "ecm_oil_degradation" { return .orange }
            return .green
        default:
            return .primary
        }
    }

    private func borderColor(for state: ChannelDisplayState?) -> Color {
        guard let state else { return Color.secondary.opacity(0.18) }
        switch state {
        case .validFresh(let val, _, _, _):
            let tone = statusColor(for: val)
            if tone == .red { return Color.red.opacity(0.65) }
            if tone == .orange { return Color.orange.opacity(0.55) }
            return Color.secondary.opacity(0.2)
        case .staleLastValid, .absent:
            return Color.orange.opacity(0.45)
        }
    }

    private func shortDPFModeLabel(_ mode: Int) -> String {
        switch mode {
        case 0: return "Inattiva (0)"
        case 1: return "DPF LO (1)"
        case 2: return "DPF HI (2)"
        case 3: return "NSC De-NOx (3)"
        case 4: return "NSC De-SOx (4)"
        case 5: return "SCR HeatUp (5)"
        case 6: return "Post-ciclo (6)"
        default: return "Stato \(mode)"
        }
    }
}

private struct MetricRow: View {
    let parameter: ParameterDefinition
    let lastValid: SamplePoint?
    let lastAttempt: SamplePoint?
    let health: ChannelHealth?
    let threshold: Double
    let isSelected: Bool
    let live: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { labelBlock; Spacer(); reading }
            VStack(alignment: .leading, spacing: 5) { labelBlock; reading }
        }.padding(.vertical, 5)
    }

    private var labelBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(parameter.shortNameIt)
            HStack(spacing: 6) {
                Text(parameter.signalKind.labelIt)
                if let dt = health?.averageSampleIntervalSec {
                    Text(String(format: "· Δt %.1fs", dt))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var reading: some View {
        let fallbackDate = lastAttempt?.timestamp ?? lastValid?.timestamp ?? Date.distantPast
        ConditionalLiveClock(live: live, fallbackDate: fallbackDate) { now in
            if let h = health {
                let disp = h.displayState(at: now, staleThresholdSec: threshold, isSelectedForPolling: isSelected)
                VStack(alignment: .trailing, spacing: 2) {
                    switch disp {
                    case .validFresh(let val, _, let rawHex, _):
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(val, format: .number.precision(.fractionLength(0...2))).font(.headline.monospacedDigit())
                            Text(parameter.unit).font(.caption).foregroundStyle(.secondary)
                        }.fixedSize()
                        if parameter.id == "can_dpf_regen_mode" || parameter.id == "cand_ecm_dpf_status_enum" {
                            Text(EDC17DPFStatusDecoder.describe(rawMode: Int(val.rounded())))
                                .font(.caption2)
                                .foregroundStyle(.green)
                        } else {
                            Text(rawHex.isEmpty || rawHex == "CALC" ? "LIVE" : "LIVE · \(rawHex)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.green)
                        }

                    case .staleLastValid(let val, let age, _, _, let fail):
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(val, format: .number.precision(.fractionLength(0...2)))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(parameter.unit).font(.caption).foregroundStyle(.secondary)
                        }.fixedSize()
                        Text(String(format: "Scaduto (%.1fs fa)%@", age, fail != nil ? " · tentativo fallito" : ""))
                            .font(.caption2)
                            .foregroundStyle(.orange)

                    case .absent(let reason, _):
                        Text("Dato assente")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                    }
                }
            } else {
                Text(isSelected ? "In attesa" : "Escluso dal polling")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ParameterReadingView: View {
    @ObservedObject var viewModel: AppViewModel
    let parameter: ParameterDefinition

    var body: some View {
        let samples = viewModel.chartSamples.filter { $0.parameterId == parameter.id && $0.value != nil }
        let traces = viewModel.recentRequestTraces.filter { $0.parameterId == parameter.id }.suffix(8).reversed()
        List {
            MetricRow(
                parameter: parameter,
                lastValid: viewModel.lastValidSamples[parameter.id],
                lastAttempt: viewModel.lastAttemptSamples[parameter.id],
                health: viewModel.channelHealth[parameter.id],
                threshold: viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5,
                isSelected: viewModel.selectedParameterIds.contains(parameter.id),
                live: viewModel.isPolling && !viewModel.stack.isReplayMode
            )

            if !samples.isEmpty {
                Chart {
                    ForEach(samples) { s in
                        if let v = s.value { LineMark(x: .value("Secondi", s.elapsedSec), y: .value(parameter.unit, v)) }
                    }
                    ForEach(viewModel.sessionMarkers) { mark in
                        RuleMark(x: .value("Marcatore", mark.timestampOffsetSec)).foregroundStyle(.secondary)
                            .annotation(position: .top) { Text(mark.label).font(.caption2) }
                    }
                }.frame(height: 180)
            }

            Section("Verifica lettura & Valore grezzo (Launch)") {
                LabeledContent("Centralina", value: "\(parameter.ecu) (\(parameter.canRequestHeader) → \(parameter.canResponseHeader))")
                LabeledContent("Servizio / DID", value: "\(parameter.serviceHex) \(parameter.didOrPidHex)")
                LabeledContent("Natura dato", value: parameter.signalKind.labelIt)
                if let valid = viewModel.lastValidSamples[parameter.id], let val = valid.value {
                    LabeledContent("Ultimo valore valido", value: String(format: "%.2f %@", val, parameter.unit))
                    if parameter.id == "can_dpf_regen_mode" || parameter.id == "cand_ecm_dpf_status_enum" {
                        LabeledContent("Stato decodificato", value: EDC17DPFStatusDecoder.describe(rawMode: Int(val.rounded())))
                            .font(.caption)
                    }
                    LabeledContent("Payload grezzo valido", value: valid.rawHex)
                        .font(.caption.monospaced())
                    if let rInt = valid.rawInteger {
                        LabeledContent("Intero grezzo (dec / hex)", value: String(format: "%d (0x%04X)", rInt, rInt))
                            .font(.caption.monospaced())
                    }
                    LabeledContent("Timestamp ultimo valido", value: valid.timestamp.formatted(date: .omitted, time: .standard))
                } else {
                    LabeledContent("Ultimo valore valido", value: "Nessun campione valido")
                }

                if let h = viewModel.channelHealth[parameter.id], let st = h.lastAttemptStatus {
                    LabeledContent("Esito ultimo tentativo", value: st.codeTag)
                    Text(st.explanationIt)
                        .font(.caption)
                        .foregroundStyle(st.isValid ? .green : .orange)
                }

                if let origin = parameter.voltageOrigin { Text(origin.labelIt).font(.caption) }
                if let check = parameter.independentPhysicalCheckIt { Text(check).font(.caption).foregroundStyle(.secondary) }
            }

            if let h = viewModel.channelHealth[parameter.id] {
                Section("Metriche intervallo reale") {
                    LabeledContent("Intervallo reale medio (Δt)", value: h.averageSampleIntervalSec.map { String(format: "%.2f s", $0) } ?? "N/D")
                    LabeledContent("Ultimo intervallo tra campioni", value: h.lastSampleIntervalSec.map { String(format: "%.2f s", $0) } ?? "N/D")
                    LabeledContent("Frequenza effettiva", value: String(format: "%.2f Hz", h.effectiveHz))
                    LabeledContent("Latenza media / P95", value: String(format: "%.0f / %.0f ms", h.averageLatencyMs, h.p95LatencyMs))
                    LabeledContent("Tentativi falliti / totali", value: "\(h.droppedSamples) / \(h.totalRequests)")
                }
            }

            if !traces.isEmpty {
                Section("Ultime richieste OBD registrate") {
                    ForEach(Array(traces)) { tr in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("\(tr.ecu) · \(tr.requestedCommandHex)")
                                    .font(.caption.monospaced().bold())
                                Spacer()
                                Text(String(format: "t=%.1fs · %.0fms", tr.elapsedSec, tr.latencyMs))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(tr.rawPayloadHex.isEmpty ? "(nessun payload)" : tr.rawPayloadHex)
                                .font(.caption2.monospaced())
                            Text(tr.status.explanationIt)
                                .font(.caption2)
                                .foregroundStyle(tr.status.isValid ? .green : .orange)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle(parameter.shortNameIt)
        .navigationBarTitleDisplayMode(.inline)
    }
}
