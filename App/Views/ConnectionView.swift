import SwiftUI
import StelvioDiagCore

struct ConnectionView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("Stato a 4 livelli (iPhone · BLE · ELM · Centraline)") {
                    LabeledContent("1. Bluetooth iPhone") {
                        Text(viewModel.stack.phoneBluetooth.labelIt)
                            .foregroundStyle(viewModel.stack.phoneBluetooth.isReady ? .green : .orange)
                    }
                    LabeledContent("2. Collegamento BLE") {
                        Text(viewModel.stack.bleConnection.labelIt)
                            .foregroundStyle(viewModel.stack.bleConnection.isConnected ? .green : .secondary)
                    }
                    LabeledContent("3. Interprete ELM327") {
                        Text(viewModel.stack.elmInterpreter.labelIt)
                            .foregroundStyle(viewModel.stack.elmInterpreter.isUsable ? .green : .secondary)
                    }
                    LabeledContent("4. Centralina Motore ECM") {
                        let ecm = viewModel.stack.ecuStates.first { $0.moduleId == "ecm" }
                        Text(ecm?.status.labelIt ?? "Non interrogata")
                            .foregroundStyle(ecm?.status == .reachable ? .green : .secondary)
                    }
                }

                if let gatt = viewModel.gattReport {
                    Section("Verifica GATT & Caratteristiche Adattatore") {
                        LabeledContent("Profilo", value: gatt.profileName)
                        LabeledContent("Servizio UUID", value: gatt.serviceUUID)
                        LabeledContent("Notifiche RX", value: "\(gatt.notifyCharacteristicUUID) (Notify: \(gatt.notifySupportsNotify ? "Sì" : "No"))")
                        LabeledContent("Scrittura TX", value: "\(gatt.writeCharacteristicUUID) (\(gatt.writeTypeDescription))")
                        LabeledContent("Lunghezza max pacchetto", value: "\(gatt.maxWriteLength) byte")
                    }
                }

                Section("Adattatore Reale (KONNWEI ELM327 BLE 5.0)") {
                    HStack {
                        Button("Cerca adattatori BLE") {
                            viewModel.startBLEScan()
                        }
                        .buttonStyle(.borderedProminent)

                        if viewModel.stack.bleConnection.isConnected || viewModel.stack.isReplayMode {
                            Button("Disconnetti", role: .destructive) {
                                viewModel.disconnect()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if viewModel.discoveredAdapters.isEmpty {
                        Text("Premi 'Cerca adattatori BLE' con l'adattatore KONNWEI inserito nella presa OBD e il quadro su MAR.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.discoveredAdapters) { adapter in
                            Button {
                                viewModel.connectRealAdapter(adapter)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(adapter.name).font(.headline)
                                        Text("RSSI: \(adapter.rssi) dBm · Servizi: \(adapter.advertisedServiceUUIDs.isEmpty ? "N/D" : adapter.advertisedServiceUUIDs.joined(separator: ", "))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Connetti").font(.subheadline.bold())
                                }
                            }
                        }
                    }
                }

                Section("Registrazioni di Esempio (Modalità Replay Offline)") {
                    if let disclaimer = viewModel.catalog?.replayDisclaimerIt {
                        Text(disclaimer)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    ForEach(viewModel.catalog?.replaySessions ?? []) { replay in
                        Button {
                            viewModel.activateReplaySession(replay)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("ESEMPIO").font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.2))
                                        .foregroundStyle(.orange)
                                        .clipShape(Capsule())
                                    Text(replay.titleIt).font(.subheadline.bold())
                                }
                                Text(replay.subtitleIt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Dati Locali Esemplare Stelvio") {
                    Stepper("Anno modello: \(viewModel.vehicleModelYear)", value: $viewModel.vehicleModelYear, in: 2016...2025)
                        .onChange(of: viewModel.vehicleModelYear) { _, _ in viewModel.evaluateGovernance() }
                    Picker("Mercato d'origine", selection: $viewModel.marketOrigin) {
                        ForEach(MarketRegion.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .onChange(of: viewModel.marketOrigin) { _, _ in viewModel.evaluateGovernance() }
                    TextField("Paese d'impiego", text: $viewModel.countryOfUse)
                    TextField("VIN locale (oscurato negli export)", text: $viewModel.localVIN)
                        .textInputAutocapitalization(.characters)
                }

                Section("Ottimizzazione Bus Lento (> 200 ms) & Avvisi Guida") {
                    Picker("Profilo timing OBD/CAN", selection: $viewModel.busTimingProfile) {
                        ForEach(OBDBusTimingProfile.allCases, id: \.self) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .onChange(of: viewModel.busTimingProfile) { _, newProfile in
                        viewModel.updateBusTimingProfile(newProfile)
                    }

                    if let timing = viewModel.busTimingSnapshot {
                        Text(timing.statusNoteIt)
                            .font(.caption)
                            .foregroundStyle(timing.isSlowBusDetected ? .orange : .green)
                        LabeledContent("Timeout ELM ATST / Host", value: "\(timing.currentATSTHex) (\(timing.currentATSTMs) ms) · Host \(String(format: "%.1fs", timing.hostTimeoutSec))")
                            .font(.caption2)
                        LabeledContent("Soglia campione 'Scaduto'", value: String(format: "%.1f s (escalation: %d)", timing.dynamicStaleThresholdSec, timing.slowBusEscalations))
                            .font(.caption2)
                    }

                    Toggle("Notifiche Push avvio/fine rigenerazione DPF", isOn: $viewModel.enableRegenNotifications)
                    Toggle("Avviso vocale italiano via Bluetooth auto", isOn: $viewModel.enableVoiceRegenAlerts)
                    Toggle("Mantieni schermo attivo durante la guida", isOn: $viewModel.keepScreenAwake)
                        .onChange(of: viewModel.keepScreenAwake) { _, val in
                            IOSRegenNotificationManager.shared.setKeepScreenAwake(val)
                        }

                    Button("Prova Notifica Rigenerazione DPF") {
                        viewModel.simulateRegenNotificationTest()
                    }
                    .font(.caption)
                }
            }
            .navigationTitle("Connessione OBD")
        }
    }
}
