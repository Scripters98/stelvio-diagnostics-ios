import SwiftUI
import UniformTypeIdentifiers
import StelvioDiagCore

struct SessionsReportsView: View {
    @ObservedObject var viewModel: AppViewModel

    @State private var csvDocument: SessionCSVDocument?
    @State private var csvName = ""
    @State private var choosingCSVDestination = false
    @State private var exportMessage: String?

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

                            Button {
                                csvDocument = SessionCSVDocument(text: viewModel.csvText(for: session))
                                csvName = "stelvio_campioni_\(session.id.prefix(8))"
                                choosingCSVDestination = true
                            } label: {
                                Label("Salva CSV in File", systemImage: "folder")
                            }
                            .font(.caption.bold())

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
                        .buttonStyle(.borderless)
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
        .fileExporter(isPresented: $choosingCSVDestination, document: csvDocument,
                      contentType: .commaSeparatedText, defaultFilename: csvName) { result in
            switch result {
            case .success(let url):
                exportMessage = "Salvato " + url.lastPathComponent
            case .failure(let error):
                exportMessage = error.localizedDescription
            }
        }
        .alert("Esportazione CSV", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } }
        )) {
            Button("OK") { exportMessage = nil }
        } message: {
            Text(exportMessage ?? "")
        }
    }
}

private struct SessionCSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data

    init(text: String) {
        data = Data(text.utf8)
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
