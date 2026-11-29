import SwiftUI
import UniformTypeIdentifiers
import StelvioDiagCore

struct ModulesDTCView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showFileImporter = false

    var body: some View {
        List {
            Section("Codici guasto") {
                HStack {
                    Button(viewModel.scanningDTCs ? "Lettura in corso…" : "Leggi guasti") {
                        viewModel.scanAllECUDTCs()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.sessionReady || viewModel.scanningDTCs || viewModel.isPolling)
                    Spacer()
                    if viewModel.stack.isReplayMode {
                        Button("Simula cancellazione DTC", role: .destructive) {
                            viewModel.clearAllDTCs()
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.dtcs.isEmpty)
                    }
                }
                .font(.caption)

                if viewModel.dtcs.isEmpty {
                    Text("Nessun codice guasto letto o memorizzato.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.dtcs) { dtc in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(dtc.displayCodeWithFTB).font(.headline.monospaced())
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
                            if !dtc.freezeFrame.isEmpty {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Freeze Frame al guasto:").font(.caption2.bold()).foregroundStyle(.blue)
                                    ForEach(dtc.freezeFrame, id: \.labelIt) { ff in
                                        Text("  • \(ff.labelIt): \(ff.valueFormatted)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            DisclosureGroup("Centraline") {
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

            DisclosureGroup("Codici iniettori") {
                if viewModel.imaRecords.isEmpty {
                    Text("Connetti la ECU o attiva un Replay per leggere i codici IMA e le correzioni per cilindro.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.imaRecords) { rec in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Cilindro \(rec.cylinder) (DID 22\(rec.didHex))").font(.caption.bold())
                                Text(rec.validationNoteIt).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(rec.imaCodeASCII)
                                    .font(.subheadline.monospaced().bold())
                                    .foregroundStyle(rec.isValidBoschFormat ? .green : .red)
                                if let corr = rec.liveCorrectionMm3 {
                                    Text(String(format: "%+.2f mm³/str", corr))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                HStack {
                    TextField("Verifica codice IMA a 7 caratteri (es. 8IHR5AG)", text: $viewModel.imaDraftInput)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.characters)
                    Button("Valida") {
                        viewModel.validateDraftIMACode()
                    }
                    .font(.caption)
                }
                if let imaNote = viewModel.imaValidationOutcomeIt {
                    Text(imaNote).font(.caption2).foregroundStyle(.blue)
                }
            }

            DisclosureGroup("Broadcast C1-CAN 11-bit (Olio 0x4B2 · DPF/NSC 0x5AE)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ascolto passivo in sola lettura sui pin 6/14 (500 kbps) per leggere pressione/temperatura olio motore (`0x4B2`) e modalità rigenerazione DPF o purga NSC Euro 6b (`0x5AE`).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Button(viewModel.isReadingC1Broadcast ? "Ascolto C1-CAN in corso…" : "Leggi Broadcast C1-CAN (Sola Lettura)") {
                        viewModel.readC1BroadcastSnapshot()
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                    .disabled(!viewModel.canStartOilPressureMonitoring || viewModel.isMonitoringOilPressure)

                    if let status = viewModel.c1BroadcastStatusIt {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.blue)
                    }

                    if let bc = viewModel.c1BroadcastSnapshot {
                        LabeledContent("Pressione olio trasmessa (0x4B2)", value: bc.oilPressureBar.map { String(format: "%.1f bar", $0) } ?? "N/D")
                        LabeledContent("Temperatura Olio (0x4B2)", value: bc.oilTemperatureC.map { String(format: "%.0f °C", $0) } ?? "N/D")
                        LabeledContent("Livello minimo olio", value: bc.oilLowLevelActive.map { $0 ? "ATTIVO" : "Spento" } ?? "N/D")
                        LabeledContent("Spia Livello Olio Eccessivo", value: bc.oilOverfillWarningActive.map { $0 ? "ATTIVA" : "Spenta" } ?? "N/D")
                        LabeledContent("Stato Nativo DPF/NSC (0x5AE)", value: bc.dpfRegenModeDescriptionIt ?? "N/D")
                        if let raw4B2 = bc.rawFrame04B2Hex {
                            Text("Frame 0x4B2 · \((bc.oilCapturedAt ?? bc.capturedAt).formatted(date: .abbreviated, time: .standard)) · \(raw4B2)")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        if let raw5AE = bc.rawFrame05AEHex {
                            Text("Frame 0x5AE: \(raw5AE)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption)
            }

            if let fr = viewModel.flightRecorder {
                DisclosureGroup("Storico motore") {
                    LabeledContent("Odometro ECU (222001)", value: fr.ecuOdometerKm.map { String(format: "%.1f km", $0) } ?? "N/D")
                    if let odoHi = fr.ecuOdometerHighResKm {
                        LabeledContent("Odometro ECU Alta Ris. (223814)", value: String(format: "%.3f km", odoHi))
                    }
                    LabeledContent("Ultima Programmazione (222002)", value: fr.lastProgrammingOdometerKm.map { String(format: "%.1f km", $0) } ?? "N/D")
                    LabeledContent("Contatore Flash (222003)", value: fr.programmingCounter.map(String.init) ?? "N/D")
                    LabeledContent("Eventi Fuorigiri (222004 / 2006)", value: "\(fr.overRevCounter.map(String.init) ?? "-") · \(fr.overRevTimeSec.map { String(format: "%.2fs", $0) } ?? "-")")
                    LabeledContent("Regime Max Storico (222005)", value: fr.maxRecordedRPM.map { "\($0) rpm" } ?? "N/D")
                    LabeledContent("Tagliandi Olio (22380C / 380E)", value: "\(fr.oilChangesCount.map(String.init) ?? "-") · \(fr.lastOilChangeKm.map { String(format: "%.1f km", $0) } ?? "-")")

                    if let ipc = fr.ipcServiceHistory {
                        Divider()
                        Text("Storico Service Quadro IPC (18DA60F1)").font(.caption.bold())
                        LabeledContent("Data Ultimo Service (222801)", value: ipc.lastServiceDateFormatted ?? "N/D")
                        LabeledContent("Totale Service Eseguiti (222800)", value: ipc.totalServicesCount.map(String.init) ?? "N/D")
                        LabeledContent("Km Residui Service (220101)", value: ipc.kmRemainingToNextService.map { String(format: "%.0f km", $0) } ?? "N/D")
                        LabeledContent("Giorni Residui Service (222807)", value: ipc.daysRemainingToNextService.map { "\($0) gg" } ?? "N/D")
                    }

                    Divider()
                    Toggle("Includi audit chiavi RFHUB ($22 sola lettura)", isOn: $viewModel.includeRFHUBKeyAudit)
                    if let rf = fr.rfhubSecurityAudit {
                        Text("Audit Sicurezza RFHUB (18DAC7F1)").font(.caption.bold())
                        LabeledContent("Chiavi Programmate (220102)", value: rf.programmedKeysCount.map(String.init) ?? "N/D")
                        LabeledContent("Radiocomandi (2240A4)", value: rf.programmedRemotesCount.map(String.init) ?? "N/D")
                        if let warn = rf.securityWarningIt {
                            Text(warn).font(.caption2.bold()).foregroundStyle(.red)
                        }
                    }
                }
                .font(.caption)
            }

            DisclosureGroup("PID supportati") {
                if viewModel.supportedStandardPIDs.isEmpty {
                    Text("Esegui la connessione o un Replay per interrogare i bitmask SAE J1979.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(viewModel.supportedStandardPIDs.sorted().joined(separator: ", "))
                        .font(.caption.monospaced())
                }
            }

            DisclosureGroup("File centralina") {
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

    private func colorFor(_ status: ECUReachabilityStatus) -> Color {
        switch status {
        case .reachable: return .green
        case .physicalBusUnavailable, .blockedBySGW: return .orange
        case .negativeResponse, .timeout: return .red
        case .notProbed: return .secondary
        }
    }
}
