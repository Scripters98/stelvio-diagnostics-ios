import SwiftUI
import StelvioDiagCore

struct SessionsReportsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("Opzioni Esportazione AI & Privacy") {
                    Toggle("Oscura identificativi personali (VIN / ID adattatore)", isOn: $viewModel.redactExports)

                    Button {
                        viewModel.copyCurrentSessionLLMsToClipboard()
                    } label: {
                        Label("Copia Sessione Corrente in formato llms.txt per AI", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.sampleHistory.isEmpty && viewModel.dtcs.isEmpty)

                    if let confirm = viewModel.aiClipboardConfirmationIt {
                        Text(confirm)
                            .font(.caption.bold())
                            .foregroundStyle(.green)
                    }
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

                                ShareLink(items: viewModel.exportAIURLs(for: session)) {
                                    Label("Condividi con AI (llms.txt + JSON)", systemImage: "brain.head.profile")
                                }
                                .font(.caption.bold())

                                Button {
                                    viewModel.copySessionLLMsToClipboard(session)
                                } label: {
                                    Label("Copia llms.txt negli Appunti", systemImage: "doc.on.doc")
                                }
                                .font(.caption)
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
