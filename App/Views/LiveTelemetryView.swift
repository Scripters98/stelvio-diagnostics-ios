import SwiftUI
import Charts
import StelvioDiagCore

struct LiveTelemetryView: View {
    @ObservedObject var viewModel: AppViewModel
    let openConnection: () -> Void
    @State private var choosing = false
    @State private var marker = ""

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
            if viewModel.sampleHistory.contains(where: { $0.parameterId == "ecm_boost_target" || $0.parameterId == "ecm_boost_measured" }) {
                DisclosureGroup("Confronto pressione turbo") {
                    Chart(viewModel.sampleHistory.filter { ["ecm_boost_target", "ecm_boost_measured"].contains($0.parameterId) }) { s in
                        if let v = s.value {
                            LineMark(x: .value("Secondi", s.elapsedSec), y: .value("mbar", v))
                                .foregroundStyle(by: .value("Pressione", s.parameterId == "ecm_boost_target" ? "Obiettivo" : "Misurata"))
                        }
                    }.frame(height: 160)
                }
            }
            DisclosureGroup("Campionamento") {
                Picker("Frequenza", selection: $viewModel.pollingScheduleMode) {
                    Text("Per priorità").tag(PollingScheduleMode.priorityOptimized)
                    Text("Uniforme").tag(PollingScheduleMode.uniformEveryCycle)
                }
                Toggle("Ottimizza richieste a frame singolo", isOn: $viewModel.useFrameCountOptimization)
            }
            if !viewModel.latestSamples.isEmpty || viewModel.isPolling {
                Section(viewModel.stack.isReplayMode || viewModel.activeReplayTemplate != nil ? "Valori del replay" : (viewModel.isPolling ? "Lettura in corso" : "Ultima lettura")) {
                    ForEach(viewModel.selectedParameters) { p in
                        NavigationLink {
                            ParameterReadingView(viewModel: viewModel, parameter: p)
                        } label: {
                            MetricRow(parameter: p, sample: viewModel.latestSamples[p.id],
                                      health: viewModel.channelHealth[p.id],
                                      threshold: viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5,
                                      live: viewModel.isPolling && !viewModel.stack.isReplayMode)
                        }
                    }
                }
            } else if viewModel.selectedParameterIds.isEmpty {
                Text("Scegli almeno un parametro per iniziare.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Misure")
        .sheet(isPresented: $choosing) { ParameterPickerView(viewModel: viewModel) }
    }
}

private struct MetricRow: View {
    let parameter: ParameterDefinition
    let sample: SamplePoint?
    let health: ChannelHealth?
    let threshold: Double
    let live: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { Text(parameter.shortNameIt); Spacer(); reading }
            VStack(alignment: .leading, spacing: 5) { Text(parameter.shortNameIt); reading }
        }.padding(.vertical, 5)
    }

    private var reading: some View {
        VStack(alignment: .trailing) {
            if let value = sample?.value {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value, format: .number.precision(.fractionLength(0...2))).font(.headline.monospacedDigit())
                    Text(parameter.unit).font(.caption).foregroundStyle(.secondary)
                }.fixedSize()
                if live, let date = health?.lastSampleDate {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if context.date.timeIntervalSince(date) > threshold { Text("Dato scaduto").font(.caption).foregroundStyle(.orange) }
                    }
                }
            } else {
                Text(sample == nil ? "In attesa" : "Non disponibile").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ParameterReadingView: View {
    @ObservedObject var viewModel: AppViewModel
    let parameter: ParameterDefinition

    var body: some View {
        let samples = viewModel.sampleHistory.filter { $0.parameterId == parameter.id && $0.value != nil }
        List {
            MetricRow(parameter: parameter, sample: viewModel.latestSamples[parameter.id],
                      health: viewModel.channelHealth[parameter.id],
                      threshold: viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5,
                      live: viewModel.isPolling && !viewModel.stack.isReplayMode)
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
            Section("Segnale") {
                LabeledContent("Centralina", value: parameter.ecu)
                LabeledContent("Richiesta", value: "\(parameter.serviceHex) \(parameter.didOrPidHex)")
                Text(parameter.signalKind.labelIt)
                if let origin = parameter.voltageOrigin { Text(origin.labelIt) }
                if let check = parameter.independentPhysicalCheckIt { Text(check) }
                if let sample = viewModel.latestSamples[parameter.id], case .missing(let reason) = sample.freshness { Text(reason) }
            }
            if let h = viewModel.channelHealth[parameter.id] {
                Section("Acquisizione") {
                    LabeledContent("Frequenza", value: String(format: "%.2f Hz", h.effectiveHz))
                    LabeledContent("Latenza media / P95", value: String(format: "%.0f / %.0f ms", h.averageLatencyMs, h.p95LatencyMs))
                    LabeledContent("Campioni persi", value: "\(h.droppedSamples) / \(h.totalRequests)")
                }
            }
        }
        .navigationTitle(parameter.shortNameIt)
        .navigationBarTitleDisplayMode(.inline)
    }
}
