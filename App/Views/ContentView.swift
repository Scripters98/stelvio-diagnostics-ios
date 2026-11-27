import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.stack.replayBannerIt {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                    Text(banner)
                        .font(.caption.bold())
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.2))
                .foregroundStyle(.orange)
            }

            if viewModel.dpfRegenSnapshot.isRegenerating {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "RIGENERAZIONE DPF IN CORSO · %.0f%%", viewModel.dpfRegenSnapshot.progressPct))
                            .font(.caption.bold())
                        Text("T.DPF: \(viewModel.dpfRegenSnapshot.dpfTempUpC.map { String(format: "%.0f°C", $0) } ?? "-") · Fuliggine: \(viewModel.dpfRegenSnapshot.sootGrams.map { String(format: "%.1fg", $0) } ?? "-") · Evitare spegnimento")
                            .font(.caption2)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.85))
                .foregroundStyle(.white)
            } else if !viewModel.thermalCooldown.safeToShutdown {
                HStack(spacing: 8) {
                    Image(systemName: "thermometer.high")
                    Text(viewModel.thermalCooldown.headlineIt)
                        .font(.caption2.bold())
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.yellow.opacity(0.25))
                .foregroundStyle(.orange)
            }

            TabView {
                ConnectionView(viewModel: viewModel)
                    .tabItem {
                        Label("Connessione", systemImage: "antenna.radiowaves.left.and.right")
                    }

                ModulesDTCView(viewModel: viewModel)
                    .tabItem {
                        Label("Centraline", systemImage: "cpu")
                    }

                LiveTelemetryView(viewModel: viewModel)
                    .tabItem {
                        Label("Dati Live", systemImage: "chart.xyaxis.line")
                    }

                SymptomAssistantView(viewModel: viewModel)
                    .tabItem {
                        Label("Diagnosi", systemImage: "stethoscope")
                    }

                GovernanceView(viewModel: viewModel)
                    .tabItem {
                        Label("PROXI/SGW", systemImage: "lock.shield")
                    }

                SessionsReportsView(viewModel: viewModel)
                    .tabItem {
                        Label("Report", systemImage: "doc.text.magnifyingglass")
                    }
            }
        }
    }
}
