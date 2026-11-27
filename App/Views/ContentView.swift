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
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.2))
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
