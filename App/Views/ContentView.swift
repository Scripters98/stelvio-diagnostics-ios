import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.stack.replayBannerIt {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg.rectangle")
                    Text("Replay · \(banner)")
                        .font(.caption.bold())
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.2))
                .foregroundStyle(.orange)
            }

            if viewModel.sessionReady && viewModel.dpfRegenSnapshot.isRegenerating {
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
            } else if viewModel.sessionReady && !viewModel.latestSamples.isEmpty && !viewModel.thermalCooldown.safeToShutdown {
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

            TabView(selection: $tab) {
                NavigationStack { ConnectionView(viewModel: viewModel) { tab = 1 } }
                    .tabItem { Label("Veicolo", systemImage: "car") }.tag(0)
                NavigationStack { LiveTelemetryView(viewModel: viewModel) { tab = 0 } }
                    .tabItem { Label("Misure", systemImage: "waveform.path.ecg") }.tag(1)
                NavigationStack {
                    List {
                        NavigationLink { ModulesDTCView(viewModel: viewModel) } label: {
                            Label("Centraline e guasti", systemImage: "cpu")
                        }
                        NavigationLink { SymptomAssistantView(viewModel: viewModel) } label: {
                            Label("Analisi dei sintomi", systemImage: "stethoscope")
                        }
                        NavigationLink { GovernanceView(viewModel: viewModel) } label: {
                            Label("Adattamenti e PROXI", systemImage: "wrench.and.screwdriver")
                        }
                    }
                    .navigationTitle("Diagnosi")
                }
                .tabItem { Label("Diagnosi", systemImage: "stethoscope") }.tag(2)
                NavigationStack { SessionsReportsView(viewModel: viewModel) }
                    .tabItem { Label("Sessioni", systemImage: "tray.full") }.tag(3)
            }
            .tint(Color("InstrumentAccent"))
        }
    }
}
