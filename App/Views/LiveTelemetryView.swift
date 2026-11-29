import SwiftUI
import Charts
import StelvioDiagCore

struct LiveTelemetryView: View {
    @ObservedObject var viewModel: AppViewModel
    let openConnection: () -> Void
    @State private var choosing = false
    @State private var marker = ""

    private var acquisitionEnabled: Bool {
        viewModel.sessionReady && !viewModel.scanningDTCs &&
            (viewModel.isRecordingTrip || !viewModel.selectedParameterIds.isEmpty)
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

                    if viewModel.sessionReady && !viewModel.stack.isReplayMode {
                        Button(action: viewModel.recordGuidedKOEODPFZero) {
                            Label(
                                viewModel.isRecordingKOEOZero ? "Lettura zero ΔP in corso…" : "Registra Zero ΔP (Motore Spento)",
                                systemImage: "gauge.with.dots.needle.0percent"
                            )
                        }
                        .disabled(viewModel.isRecordingKOEOZero || viewModel.scanningDTCs)
                    }

                    if let zero = viewModel.koeoDPFZero {
                        if zero.hasVerifiedEngineOff {
                            LabeledContent("Offset zero verificato", value: String(format: "%+.1f mbar", zero.offsetMbar))
                                .font(.caption.monospacedDigit())
                            LabeledContent("Payload grezzo KOEO", value: zero.rawHexSamples.first ?? "-")
                                .font(.caption2.monospaced())
                            if let observations = zero.observations {
                                Text(observations.map(\.summaryIt).joined(separator: "\n"))
                                    .font(.caption2.monospacedDigit())
                            }
                            if !viewModel.stack.isReplayMode, let pressure = viewModel.lastAttemptSamples["ecm_dpf_diff_pressure"] {
                                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                    let comparison = DiagnosticComparisonContext(
                                        samples: [pressure],
                                        rpmSamples: DiagnosticComparisonContext.rpmSamples(in: viewModel.lastAttemptSamples),
                                        evaluatedAt: timeline.date
                                    )
                                    if comparison.engine.state != .unverified,
                                       DiagnosticComparisonContext.isRecent(pressure, at: timeline.date),
                                       let current = comparison.samples.first?.value {
                                        LabeledContent("ΔP netto compensato", value: String(format: "%.1f mbar", zero.compensatedDeltaP(from: current)))
                                            .font(.caption.bold())
                                        Text(comparison.summaryIt).font(.caption2.monospacedDigit())
                                    }
                                }
                            }
                        } else {
                            Text("Offset precedente · Verifica motore da ripetere.")
                                .font(.caption)
                        }
                    }

                    if let statusMsg = viewModel.koeoCalibrationStatusIt {
                        Text(statusMsg).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            OilPressureTelemetry(viewModel: viewModel)

            Section("Registrazione tragitto") {
                if viewModel.isRecordingTrip {
                    Button(action: viewModel.finishTripRecording) {
                        Label(viewModel.isFinishingTrip ? "Conclusione in corso…" : "Termina e salva tragitto",
                              systemImage: "stop.circle")
                    }
                    .disabled(viewModel.isFinishingTrip)
                    LabeledContent("Campioni acquisiti", value: "\(viewModel.tripSampleCount)")
                } else {
                    Button(action: viewModel.startTripRecording) {
                        Label("Registra tutti i parametri", systemImage: "record.circle")
                    }
                    .disabled(!viewModel.canStartTripRecording)
                    Text("Legge a rotazione i parametri compatibili e salva in Sessioni. Il CSV include data e ora UTC, valore, esito e byte ricevuti.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let status = viewModel.tripStatusIt {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Cattura CAN grezza") {
                Button(action: viewModel.captureRawCAN) {
                    Label("Cattura C1-CAN per 20 secondi", systemImage: "waveform.path")
                }
                .disabled(!viewModel.canStartTripRecording)
                if let status = viewModel.rawCANStatusIt {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if let file = viewModel.rawCANExportURL {
                    ShareLink(item: file) {
                        Label("Esporta traccia CAN", systemImage: "square.and.arrow.up")
                    }
                }
            }

            if viewModel.sessionReady || !viewModel.sampleHistory.isEmpty {
                DisclosureGroup(viewModel.isRecording ? "Registrazione in corso" : "Registrazione") {
                    if viewModel.sessionReady && !viewModel.isRecordingTrip {
                        Button(action: viewModel.toggleRecording) {
                            Label(viewModel.isRecording ? "Termina registrazione" : "Registra campioni",
                                  systemImage: viewModel.isRecording ? "stop.circle" : "record.circle")
                        }.disabled(!acquisitionEnabled && !viewModel.isMonitoringOilPressure)
                    }
                    if viewModel.isRecording {
                        TextField("Nota di misura", text: $marker)
                        Button("Aggiungi marcatore") { viewModel.addMarker(label: marker); marker = "" }
                            .disabled(marker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !viewModel.sampleHistory.isEmpty && !viewModel.isRecordingTrip {
                        Button("Salva sessione (\(viewModel.sampleHistory.count) campioni)", action: viewModel.saveCurrentSession)
                        if let message = viewModel.saveStatus { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }

            if !viewModel.pairedComparisons.isEmpty {
                DisclosureGroup("Confronti tra campioni") {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let comparisons = viewModel.isPolling && !viewModel.stack.isReplayMode
                            ? PairedSignalEvaluator.evaluateAll(samplesByParamId: viewModel.lastAttemptSamples, at: timeline.date)
                            : viewModel.pairedComparisons
                        ForEach(comparisons) { pair in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(pair.titleIt).font(.caption.bold())
                                    Spacer()
                                    Text(pair.status.rawValue)
                                        .font(.caption2.bold())
                                        .foregroundStyle(pair.status == .aligned ? .green : .orange)
                                }
                                Text(pair.summaryWithContextIt)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }

            if viewModel.sampleHistory.contains(where: { $0.parameterId == "ecm_boost_target" || $0.parameterId == "ecm_boost_measured" }) {
                DisclosureGroup("Grafico pressione turbo") {
                    Chart(viewModel.sampleHistory.filter { ["ecm_boost_target", "ecm_boost_measured"].contains($0.parameterId) }) { s in
                        if let v = s.value {
                            LineMark(x: .value("Secondi", s.elapsedSec), y: .value("mbar", v))
                                .foregroundStyle(by: .value("Pressione", s.parameterId == "ecm_boost_target" ? "Obiettivo" : "Misurata"))
                        }
                    }.frame(height: 160)
                }
            }

            DisclosureGroup("Campionamento") {
                Picker("Profilo", selection: $viewModel.pollingScheduleMode) {
                    Text("Dedicato DPF").tag(PollingScheduleMode.dpfDedicated)
                    Text("Per priorità").tag(PollingScheduleMode.priorityOptimized)
                    Text("Uniforme").tag(PollingScheduleMode.uniformEveryCycle)
                }
                Button("Attiva selezione DPF prioritaria") {
                    viewModel.applyPreset(.dpfFocused)
                }
                .font(.caption)
                Toggle("Ottimizza richieste a frame singolo", isOn: $viewModel.useFrameCountOptimization)
            }

            if !viewModel.latestSamples.isEmpty || viewModel.isPolling || !viewModel.channelHealth.isEmpty {
                Section(viewModel.stack.isReplayMode || viewModel.activeReplayTemplate != nil ? "Valori del replay" : (viewModel.isPolling ? "Lettura in corso" : "Ultima lettura")) {
                    ForEach(viewModel.displayedParameters) { p in
                        NavigationLink {
                            ParameterReadingView(viewModel: viewModel, parameter: p)
                        } label: {
                            MetricRow(
                                parameter: p,
                                lastValid: viewModel.lastValidSamples[p.id],
                                lastAttempt: viewModel.lastAttemptSamples[p.id],
                                health: viewModel.channelHealth[p.id],
                                threshold: viewModel.busTimingSnapshot?.dynamicStaleThresholdSec ?? 3.5,
                                isSelected: viewModel.isRecordingTrip || viewModel.selectedParameterIds.contains(p.id),
                                live: viewModel.isPolling && !viewModel.stack.isReplayMode
                            )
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

private struct OilPressureTelemetry: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Section("Pressione olio motore") {
            Button(action: viewModel.toggleOilPressureMonitoring) {
                Label(
                    viewModel.isMonitoringOilPressure ? "Ferma lettura pressione olio" : "Leggi pressione olio",
                    systemImage: viewModel.isMonitoringOilPressure ? "pause.circle" : "oilcan"
                )
            }
            .disabled(!viewModel.isMonitoringOilPressure && !viewModel.canStartOilPressureMonitoring)
            .accessibilityIdentifier("monitorOilPressure")

            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let id = OilPressureCAN.parameterId
                let last = viewModel.lastValidSamples[id]
                let attempt = viewModel.lastAttemptSamples[id]
                VStack(alignment: .leading, spacing: 5) {
                    if let last, let bar = last.value {
                        let age = max(0, timeline.date.timeIntervalSince(last.timestamp))
                        let current = (viewModel.isMonitoringOilPressure || viewModel.isRecordingTrip) &&
                            age <= 3 && attempt?.value != nil
                        LabeledContent(current ? "Pressione trasmessa" : "Ultima pressione ricevuta",
                                       value: String(format: "%.1f bar", bar))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(current ? Color.primary : Color.secondary)
                        let state = viewModel.stack.isReplayMode ? "Replay" : (current ? "Recente" : "Precedente")
                        Text(String(format: "%@ · CAN 0x4B2 · %.1f s fa", state, age))
                            .foregroundStyle(.secondary)
                        Text(last.rawHex).font(.caption2.monospaced()).foregroundStyle(.secondary)

                        if let decoded = C1CANBroadcastDecoder.decode04B2(ISOTPReassembler.parseHexBytes(last.rawHex)) {
                            LabeledContent("Temperatura olio", value: String(format: "%.0f °C", decoded.oilTempC))
                        }
                        if let engine = last.comparisonContext?.engine {
                            Text(engine.rpm.map { String(format: "SAE 010C dopo il frame · %.0f giri/min", $0) } ?? engine.state.rawValue)
                                .foregroundStyle(.secondary)
                            if current && !viewModel.stack.isReplayMode && bar == 0 && engine.state == .running {
                                Text("0,0 bar trasmessi con motore acceso. Verifica la pressione con un manometro.")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    if attempt != nil && attempt?.value == nil {
                        Text("Dato assente · frame CAN 0x4B2 non ricevuto.").foregroundStyle(.secondary)
                    } else if last == nil {
                        Text(viewModel.isMonitoringOilPressure ? "In attesa di un frame CAN 0x4B2…" : "Fonte CAN 0x4B2")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            let recorded = viewModel.sampleHistory.filter { $0.parameterId == OilPressureCAN.parameterId && $0.value != nil }
            if recorded.count > 1 {
                Chart(recorded) { sample in
                    if let pressure = sample.value {
                        PointMark(x: .value("Secondi", sample.elapsedSec), y: .value("Pressione olio (bar)", pressure))
                    }
                }
                .frame(height: 140)
                .accessibilityLabel("Pressione olio CAN registrata nel tempo")
            }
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
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = live ? context.date : (lastAttempt?.timestamp ?? lastValid?.timestamp ?? context.date)
            if let h = health {
                let disp = h.displayState(at: now, staleThresholdSec: threshold, isSelectedForPolling: isSelected)
                VStack(alignment: .trailing, spacing: 2) {
                    if parameter.id == "calc_power_cv", let attempt = lastAttempt,
                       let comparison = attempt.comparisonContext, attempt.value == nil {
                        Text("Stima non disponibile").font(.subheadline.weight(.medium)).foregroundStyle(.orange)
                        Text(comparison.summaryIt).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        switch disp {
                        case .validFresh(let val, _, let rawHex, _):
                            if parameter.signalKind != .rawDiagnostic {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text(val, format: .number.precision(.fractionLength(0...2))).font(.headline.monospacedDigit())
                                    Text(parameter.unit).font(.caption).foregroundStyle(.secondary)
                                }.fixedSize()
                            }
                            Text(rawHex.isEmpty || rawHex == "CALC" ? "LIVE" : "LIVE · \(rawHex)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.green)

                        case .staleLastValid(let val, let age, let rawHex, _, let fail):
                            if parameter.signalKind == .rawDiagnostic {
                                Text(rawHex).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text(val, format: .number.precision(.fractionLength(0...2)))
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(parameter.unit).font(.caption).foregroundStyle(.secondary)
                                }.fixedSize()
                            }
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
                        if let comparison = lastAttempt?.comparisonContext {
                            Text(comparison.summaryIt).font(.caption2).foregroundStyle(.secondary)
                        }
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
        let samples = viewModel.sampleHistory.filter { $0.parameterId == parameter.id && $0.value != nil }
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

            if !samples.isEmpty && parameter.signalKind != .rawDiagnostic {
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
                    if parameter.signalKind != .rawDiagnostic {
                        LabeledContent("Ultimo valore valido", value: String(format: "%.2f %@", val, parameter.unit))
                    }
                    LabeledContent("Payload grezzo valido", value: valid.rawHex)
                        .font(.caption.monospaced())
                    if parameter.id == DPFDiagnosticSignals.payload18AA,
                       let histogram = DPF18AAHistogram.decode(
                           rawHex: valid.rawHex,
                           readECUSoftwareNumber: viewModel.calibrationVerification.readECUSoftwareNumber
                       ) {
                        LabeledContent("Minuti conteggiati", value: "\(histogram.countedMinutes) min")
                        LabeledContent("Quote classi 1–10", value: histogram.classSharesPercent.map { "\($0)%" }.joined(separator: " / "))
                    }
                    if parameter.signalKind != .rawDiagnostic, let rInt = valid.rawInteger {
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
