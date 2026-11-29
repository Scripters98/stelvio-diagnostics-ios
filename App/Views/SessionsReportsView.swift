import SwiftUI
import StelvioDiagCore
import UIKit

struct SessionsReportsView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var exportInProgress = false
    @State private var exportError: String?
    @State private var shareFiles: SessionShareFiles?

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

                            Button { prepareExport(session, ai: false) } label: {
                                Label("Esporta report e CSV", systemImage: "square.and.arrow.up")
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderless)
                            .disabled(exportInProgress)

                            Button { prepareExport(session, ai: true) } label: {
                                Label("Esporta testo e JSON", systemImage: "brain.head.profile")
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderless)
                            .disabled(exportInProgress)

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
                if exportInProgress { ProgressView("Preparazione file…") }
                if let exportError { Text(exportError).font(.caption).foregroundStyle(.red) }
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
        .sheet(item: $shareFiles) { files in
            SessionActivitySheet(urls: files.urls)
        }
    }

    private func prepareExport(_ session: RecordedSession, ai: Bool) {
        exportInProgress = true
        exportError = nil
        Task {
            defer { exportInProgress = false }
            do {
                shareFiles = SessionShareFiles(urls: try await viewModel.exportURLs(for: session, ai: ai))
            } catch {
                exportError = "Esportazione non riuscita. " + error.localizedDescription
            }
        }
    }
}

private struct SessionShareFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

private struct SessionActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
