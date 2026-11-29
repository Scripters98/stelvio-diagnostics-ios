import SwiftUI
import StelvioDiagCore

struct SymptomAssistantView: View {
    @ObservedObject var viewModel: AppViewModel

    private let scenarios: [(id: String, label: String)] = [
        ("dpf_fast_rise_50km", "DPF: rigenerazioni 3 min / 50 km / 20%"),
        ("p0299_underboost", "P0299: Sovralimentazione insufficiente"),
        ("oil_pressure", "Pressione olio / Pompa portata variabile"),
        ("u05aa_coolant_pump", "U05AA: Pompa ausiliaria circuito BT"),
        ("thermostat_cooling", "Termostato & Riscaldamento (P0128 / DPF)"),
        ("inconclusive_cold_roughness", "Ruvidità a freddo (test caso non conclusivo)")
    ]

    var body: some View {
        List {
            Section("Stato DPF, Identità ECU & Copertura Reale") {
                HStack {
                    Image(systemName: viewModel.dpfRegenSnapshot.isRegenerating ? "flame.fill" : (viewModel.dpfRegenSnapshot.phase == .indeterminate || viewModel.dpfRegenSnapshot.phase == .possibleStart ? "questionmark.diamond" : (viewModel.thermalCooldown.safeToShutdown ? "checkmark.shield" : "thermometer.high")))
                        .foregroundStyle(viewModel.dpfRegenSnapshot.isRegenerating ? .red : (viewModel.dpfRegenSnapshot.interruptedAlertActive ? .red : (viewModel.dpfRegenSnapshot.phase == .indeterminate || viewModel.dpfRegenSnapshot.phase == .possibleStart ? .orange : .green)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.dpfRegenSnapshot.statusHeadlineIt).font(.subheadline.bold())
                        Text(viewModel.dpfRegenSnapshot.triggerReasonIt).font(.caption2).foregroundStyle(.secondary)
                        if let capture = viewModel.postRegenCapture {
                            Text(capture.summaryIt).font(.caption2.monospacedDigit())
                        }
                        Text(viewModel.thermalCooldown.headlineIt).font(.caption2).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Profilo selezionato: \(viewModel.calibrationVerification.selectedProfileVariantId)")
                        .font(.caption2.monospaced())
                    Text("Identità SW letta: \(viewModel.calibrationVerification.readECUSoftwareNumber ?? "Non letta")")
                        .font(.caption2.monospaced())
                        .foregroundStyle(viewModel.calibrationVerification.isIdentityVerified ? .green : .orange)
                }

                if let health = viewModel.healthReport {
                    HStack {
                        Text("Pagella Copertura & Salute").font(.subheadline.bold())
                        Spacer()
                        Text("\(health.overallScore)/100")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(health.overallScore >= 85 ? .green : (health.overallScore >= 60 ? .orange : .red))
                    }
                    Text(health.dtcSummaryIt)
                        .font(.caption2.bold())
                        .foregroundStyle(viewModel.dtcs.isEmpty ? .green : .red)

                    ForEach(health.subsystems) { sub in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(sub.nameIt).font(.caption.bold())
                                Spacer()
                                Text(sub.status.rawValue)
                                    .font(.caption2.bold())
                                    .foregroundStyle(statusColor(sub.status))
                            }
                            Text(sub.summaryIt).font(.caption2.weight(.medium))
                            Text("\(sub.dataAvailabilityIt) · DTC: \(sub.detectedDTCs.isEmpty ? "nessuno" : sub.detectedDTCs.joined(separator: ", "))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("\(sub.measuredSignalsIt) | \(sub.ecuEstimatedSignalsIt)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section("Scenario Sintomatico") {
                Picker("Sintomo da valutare", selection: $viewModel.selectedSymptomFocus) {
                    ForEach(scenarios, id: \.id) { s in
                        Text(s.label).tag(s.id)
                    }
                }
                .onChange(of: viewModel.selectedSymptomFocus) { _, _ in
                    viewModel.runSymptomAnalysis()
                }
                Button("Aggiorna analisi") {
                    viewModel.runSymptomAnalysis()
                }
            }

            if viewModel.activeSymptomAnalyses.isEmpty {
                Text("Collega la centralina o avvia una registrazione di esempio per analizzare il sintomo.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.activeSymptomAnalyses) { analysis in
                    Section(analysis.symptomTitleIt) {
                        HStack {
                            Image(systemName: iconFor(analysis.verdict))
                                .foregroundStyle(colorFor(analysis.verdict))
                            Text(analysis.summaryIt)
                                .font(.subheadline)
                        }

                        if let nonConc = analysis.nonConclusiveReasonIt {
                            Text(nonConc)
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                        }

                        ForEach(analysis.observations) { obs in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(obs.labelIt).font(.caption.bold())
                                Text("Rilevato: \(obs.measuredValue) · Atteso: \(obs.expectedReference)")
                                    .font(.caption.monospaced())
                                Text(obs.interpretationIt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }

                        ForEach(analysis.hypotheses) { hyp in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(hyp.titleIt).font(.subheadline.bold())
                                    Spacer()
                                    Text(hyp.compatibilityScore)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.15))
                                        .clipShape(Capsule())
                                }
                                ForEach(hyp.supportingEvidenceIt, id: \.self) { ev in
                                    Text("• \(ev)").font(.caption)
                                }
                                Text("Prossima verifica discriminante: \(hyp.discriminatingNextCheckIt)")
                                    .font(.caption.bold())
                                    .foregroundStyle(.blue)
                                if let phys = hyp.independentPhysicalTestIt {
                                    Text("Misura fisica indipendente: \(phys)")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle("Analisi dei sintomi")
    }

    private func statusColor(_ status: SubsystemHealthStatus) -> Color {
        switch status {
        case .optimal: return .green
        case .partialData, .unavailable, .warning: return .orange
        case .critical: return .red
        }
    }

    private func iconFor(_ v: DiagnosticVerdictKind) -> String {
        switch v {
        case .likelyRootCauseFound: return "checkmark.seal.fill"
        case .multipleCompatibleHypotheses: return "list.bullet.clipboard"
        case .insufficientData: return "exclamationmark.triangle.fill"
        }
    }

    private func colorFor(_ v: DiagnosticVerdictKind) -> Color {
        switch v {
        case .likelyRootCauseFound: return .green
        case .multipleCompatibleHypotheses: return .blue
        case .insufficientData: return .orange
        }
    }
}
