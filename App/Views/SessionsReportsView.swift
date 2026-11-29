import SwiftUI
import StelvioDiagCore

struct SessionsReportsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        List {
            Section("Registrazioni (\(viewModel.savedSessions.count))") {
                if viewModel.savedSessions.isEmpty {
                    Text("Le letture salvate da Misure appariranno qui.")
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
                                Label("Esporta report e CSV", systemImage: "square.and.arrow.up")
                            }
                            .font(.caption.bold())

                            ShareLink(items: viewModel.exportAIURLs(for: session)) {
                                Label("Esporta testo e JSON", systemImage: "brain.head.profile")
                            }
                            .font(.caption.bold())

                            Button {
                                viewModel.copySessionLLMsToClipboard(session)
                            } label: {
                                Label("Copia testo", systemImage: "doc.on.doc")
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("Esportazione") {
                Toggle("Oscura identificativi personali (VIN / ID adattatore)", isOn: $viewModel.redactExports)

                Button {
                    viewModel.copyCurrentSessionLLMsToClipboard()
                } label: {
                    Label("Copia dati come testo", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.sampleHistory.isEmpty && viewModel.dtcs.isEmpty)

                if let confirm = viewModel.aiClipboardConfirmationIt {
                    Text(confirm)
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                }
            }
        }
        .navigationTitle("Sessioni")
    }
}
