import SwiftUI
import Charts
import StelvioDiagCore

struct LiveTelemetryView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var markerText: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Controlli Acquisizione e Registrazione") {
                    HStack(spacing: 12) {
                        Button(viewModel.isPolling ? "Ferma Lettura" : "Avvia Lettura Live") {
                            viewModel.togglePolling()
                        }
                        .buttonStyle(.borderedProminent)

                        Button(viewModel.isRecording ? "Stop Reg." : "Registra") {
                            viewModel.toggleRecording()
                        }
                        .buttonStyle(.bordered)
                        .tint(viewModel.isRecording ? .red : .accentColor)

                        Button("Salva") {
                            viewModel.saveCurrentSession()
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.sampleHistory.isEmpty)
                    }

                    HStack {
                        TextField("Marcatore evento (es. sfiato in 4a marcia)", text: $markerText)
                        Button("Segna") {
                            viewModel.addMarker(label: markerText)
                            markerText = ""
                        }
                        .disabled(markerText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    Picker("Modalità campionamento BLE", selection: $viewModel.pollingScheduleMode) {
                        ForEach(PollingScheduleMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }

                    Toggle("Frame-Count Hint ELM327 (' 1' su Single-Frame)", isOn: $viewModel.useFrameCountOptimization)
                    Toggle("Mostra variabili candidate / non applicabili", isOn: $viewModel.showCandidateVariables)
                }

                Section("Preset Cruscotto Rapido (1-Tap)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(TelemetryPreset.allCases) { preset in
                                Button(preset.rawValue) {
                                    viewModel.applyPreset(preset)
                                }
                                .buttonStyle(.bordered)
                                .tint(viewModel.selectedTelemetryPreset == preset ? .blue : .secondary)
                                .font(.caption.bold())
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    TextField("Filtra parametri (es. DPF, rail, IMA, TPMS, IBS, after...)", text: $viewModel.parameterSearchText)
                        .font(.caption)
                }

                if !viewModel.sampleHistory.isEmpty {
                    Section("Grafici Sincronizzati (Turbo Obiettivo vs Rilevata · Giri · ΔP DPF)") {
                        Chart {
                            ForEach(viewModel.sampleHistory.filter { $0.parameterId == "ecm_boost_target" || $0.parameterId == "ecm_boost_measured" }) { s in
                                if let val = s.value {
                                    LineMark(
                                        x: .value("Tempo (s)", s.elapsedSec),
                                        y: .value("mbar abs", val)
                                    )
                                    .foregroundStyle(by: .value("Segnale", s.parameterId == "ecm_boost_target" ? "Turbo Obiettivo" : "Turbo Misurato"))
                                }
                            }
                        }
                        .frame(height: 170)

                        Chart {
                            ForEach(viewModel.sampleHistory.filter { $0.parameterId == "ecm_dpf_diff_pressure" }) { s in
                                if let val = s.value {
                                    LineMark(
                                        x: .value("Tempo (s)", s.elapsedSec),
                                        y: .value("mbar", val)
                                    )
                                    .foregroundStyle(.purple)
                                }
                            }
                            ForEach(viewModel.sessionMarkers) { marker in
                                RuleMark(x: .value("Marcatore", marker.timestampOffsetSec))
                                    .foregroundStyle(.orange)
                                    .annotation(position: .top) {
                                        Text(marker.label).font(.caption2)
                                    }
                            }
                        }
                        .frame(height: 140)
                    }
                }

                Section("Parametri Selezionabili (\(displayedParameters.count))") {
                    ForEach(displayedParameters) { param in
                        let sample = viewModel.latestSamples[param.id]
                        let health = viewModel.channelHealth[param.id]
                        let freshness = effectiveFreshness(sample: sample, health: health)
                        let isSelected = viewModel.selectedParameterIds.contains(param.id)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Button {
                                    if isSelected {
                                        viewModel.selectedParameterIds.remove(param.id)
                                    } else if param.verificationLevel.isSelectableByDefault {
                                        viewModel.selectedParameterIds.insert(param.id)
                                    }
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(param.verificationLevel.isSelectableByDefault ? .blue : .secondary)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(param.nameIt).font(.subheadline.bold())
                                    Text("\(param.ecu) · $\(param.serviceHex) \(param.didOrPidHex) · \(param.signalKind.labelIt)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let origin = param.voltageOrigin {
                                        Text("Origine: \(origin.labelIt)")
                                            .font(.caption2)
                                            .foregroundStyle(.blue)
                                    }
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 2) {
                                    if let v = sample?.value {
                                        Text(String(format: "%.2f %@", v, param.unit))
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(freshness.isMissingOrStale ? .orange : .primary)
                                    } else {
                                        Text("-- \(param.unit)")
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(.red)
                                    }

                                    Text(freshness.badgeTextIt)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(badgeColor(freshness).opacity(0.18))
                                        .foregroundStyle(badgeColor(freshness))
                                        .clipShape(Capsule())
                                }
                            }

                            if let h = health {
                                Text(String(format: "Frequenza: %.2f Hz · Latenza media: %.0f ms (P95 %.0f ms) · Persi: %d/%d",
                                            h.effectiveHz, h.averageLatencyMs, h.p95LatencyMs, h.droppedSamples, h.totalRequests))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }

                            if let check = param.independentPhysicalCheckIt {
                                Text("Verifica fisica indipendente: \(check)")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Dati Live e Grafici")
        }
    }

    private var displayedParameters: [ParameterDefinition] {
        guard let catalog = viewModel.catalog else { return [] }
        return showCandidateFilter(catalog: catalog)
    }

    private func showCandidateFilter(catalog: DiagnosticCatalogBundle) -> [ParameterDefinition] {
        let base = viewModel.showCandidateVariables ? catalog.parameters : catalog.verifiedParameters
        let q = viewModel.parameterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.nameIt.lowercased().contains(q)
                || $0.categoryIt.lowercased().contains(q)
                || $0.didOrPidHex.lowercased().contains(q)
                || $0.ecu.lowercased().contains(q)
        }
    }

    private func effectiveFreshness(sample: SamplePoint?, health: ChannelHealth?) -> SampleFreshness {
        if let sample, case .missing = sample.freshness {
            return sample.freshness
        }
        if let health {
            let threshold = viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5
            return health.freshness(at: viewModel.clockTick, staleThresholdSec: threshold)
        }
        return sample?.freshness ?? .missing(reasonIt: "In attesa")
    }

    private func badgeColor(_ f: SampleFreshness) -> Color {
        switch f {
        case .fresh: return .green
        case .stale: return .orange
        case .missing: return .red
        }
    }
}
