import SwiftUI
import UniformTypeIdentifiers
import StelvioDiagCore

struct ModulesDTCView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showFileImporter = false

    var body: some View {
        NavigationStack {
            List {
                Section("Moduli Raggiungibili (Piattaforma Giorgio 949)") {
                    ForEach(viewModel.stack.ecuStates) { ecu in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(ecu.shortName).font(.headline)
                                Text("· \(ecu.nameIt)").font(.subheadline)
                                Spacer()
                                Text(ecu.status.labelIt)
                                    .font(.caption.bold())
                                    .foregroundStyle(colorFor(ecu.status))
                            }
                            Text("Bus: \(ecu.canBus) · Req \(ecu.requestHeader) → Resp \(ecu.responseHeader)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let lat = ecu.averageLatencyMs {
                                Text(String(format: "Latenza media: %.1f ms", lat))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let reason = ecu.failureReasonIt {
                                Text(reason)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                            if let id = ecu.identity {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Bosch HW: \(id.boschHw ?? "-") · FCA HW: \(id.fcaHw ?? "-")")
                                    Text("SW: \(id.swNumber ?? "-") · CAL: \(id.calNumber ?? "-") · Boot: \(id.bootSoftware ?? "-")")
                                    if let note = id.notesIt {
                                        Text(note).foregroundStyle(.orange)
                                    }
                                }
                                .font(.caption)
                                .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Codici Guasto (DTC)") {
                    if viewModel.dtcs.isEmpty {
                        Text("Nessun codice guasto letto o memorizzato.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.dtcs) { dtc in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(dtc.code).font(.headline.monospaced())
                                    Text(dtc.ecu).font(.caption.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.15))
                                        .clipShape(Capsule())
                                    Spacer()
                                    Text("\(dtc.serviceOrigin) · 0x\(dtc.statusByteHex)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Text(dtc.titleIt).font(.subheadline.bold())
                                Text(dtc.flags.summaryIt).font(.caption).foregroundStyle(.orange)
                                Text(dtc.descriptionIt).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("PID OBD Standard Dichiarati dalla ECU ($01 00/20/40)") {
                    if viewModel.supportedStandardPIDs.isEmpty {
                        Text("Esegui la connessione o un Replay per interrogare i bitmask SAE J1979.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(viewModel.supportedStandardPIDs.sorted().joined(separator: ", "))
                            .font(.caption.monospaced())
                    }
                }

                Section("Ispezione File ECU Locale (.bin / .xdf / .a2l / .odx)") {
                    Button("Scegli file ECU locale (sola lettura)") {
                        showFileImporter = true
                    }
                    if let report = viewModel.ecuFileInspection {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(report.fileName) (\(report.fileSizeBytes) B)").font(.subheadline.bold())
                            Text(report.formatLabel).font(.caption).foregroundStyle(.secondary)
                            if !report.detectedSoftwareIds.isEmpty {
                                Text("SW rilevati: \(report.detectedSoftwareIds.joined(separator: ", "))").font(.caption.monospaced())
                            }
                            if !report.detectedBoschHw.isEmpty {
                                Text("HW Bosch: \(report.detectedBoschHw.joined(separator: ", "))").font(.caption.monospaced())
                            }
                            ForEach(report.notesIt, id: \.self) { n in
                                Text("• \(n)").font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Centraline e DTC")
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.data, .xml, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    viewModel.inspectLocalECUFile(first)
                }
            }
        }
    }

    private func colorFor(_ status: ECUReachabilityStatus) -> Color {
        switch status {
        case .reachable: return .green
        case .physicalBusUnavailable, .blockedBySGW: return .orange
        case .negativeResponse, .timeout: return .red
        case .notProbed: return .secondary
        }
    }
}
