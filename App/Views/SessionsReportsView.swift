import SwiftUI
import StelvioDiagCore

struct SessionsReportsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("Opzioni Esportazione & Privacy") {
                    Toggle("Oscura identificativi personali (VIN / ID adattatore)", isOn: $viewModel.redactExports)
                }

                Section("Sessioni Registrate Localmente (\(viewModel.savedSessions.count))") {
                    if viewModel.savedSessions.isEmpty {
                        Text("Nessuna sessione salvata finora. Apri un esempio di Replay o registra dati live e premi 'Salva'.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.savedSessions) { session in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    if session.isExampleReplay {
                                        Text("ESEMPIO").font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.2))
                                            .foregroundStyle(.orange)
                                            .clipShape(Capsule())
                                    }
                                    Text(session.titleIt).font(.subheadline.bold())
                                }
                                Text("Campioni: \(session.samples.count) · DTC: \(session.dtcs.count) · Marcatori: \(session.markers.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("VIN in export: \(viewModel.redactExports ? ReportExporter.redactVIN(session.vin) : session.vin)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)

                                ShareLink(items: viewModel.exportURLs(for: session)) {
                                    Label("Esporta Report Markdown + CSV", systemImage: "square.and.arrow.up")
                                }
                                .font(.caption.bold())
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Sessioni e Report")
        }
    }
}
