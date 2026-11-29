import SwiftUI
import StelvioDiagCore

struct ConnectionView: View {
    @ObservedObject var viewModel: AppViewModel
    let openMeasurements: () -> Void
    @Environment(\.openURL) private var openURL

    @State private var showReplays = false

    private var state: BLEConnectionState { viewModel.stack.bleConnection }
    private var ecm: ECUCommunicationState? { viewModel.stack.ecuStates.first { $0.moduleId == "ecm" } }

    private var summary: (String, String, String) {
        if viewModel.closingSession { return ("Chiusura in corso", "", "power") }
        if viewModel.stack.isReplayMode {
            return ("Replay offline", viewModel.activeReplayTemplate?.titleIt ?? "", "play.rectangle")
        }
        switch viewModel.stack.phoneBluetooth {
        case .poweredOff: return ("Bluetooth spento", "Attiva il Bluetooth sull’iPhone per cercare l’adattatore.", "antenna.radiowaves.left.and.right.slash")
        case .unauthorized: return ("Accesso Bluetooth negato", "Consenti l’accesso nelle impostazioni dell’app.", "lock")
        case .unsupported: return ("Bluetooth non disponibile", "Questo dispositivo non supporta la connessione BLE.", "antenna.radiowaves.left.and.right.slash")
        default: break
        }
        switch state {
        case .disconnected: return ("Veicolo scollegato", "Inserisci l’adattatore nella presa OBD e accendi il quadro.", "cable.connector")
        case .scanning: return ("Ricerca in corso", "Gli adattatori nelle vicinanze compaiono qui sotto.", "dot.radiowaves.left.and.right")
        case .scanFinished:
            return viewModel.discoveredAdapters.isEmpty
                ? ("Nessun adattatore trovato", "Controlla che l’adattatore sia alimentato e ripeti la ricerca.", "magnifyingglass")
                : ("Scegli un adattatore", "Tocca il dispositivo collegato alla presa OBD.", "antenna.radiowaves.left.and.right")
        case .connecting(let name): return ("Collegamento in corso", name, "link")
        case .discoveringServices, .verifyingGATT: return ("Verifica Bluetooth", "Controllo dei canali di comunicazione dell’adattatore.", "link")
        case .reconnecting(let attempt, _): return ("Collegamento interrotto", "Tentativo di riconnessione \(attempt) di 3.", "arrow.clockwise")
        case .failed(let reason): return ("Connessione non riuscita", reason, "exclamationmark.triangle")
        case .connected(let report):
            if case .error(let reason) = viewModel.stack.elmInterpreter { return ("Errore ELM327", reason, "exclamationmark.triangle") }
            if !viewModel.stack.elmInterpreter.isUsable { return ("Configurazione ELM327", report.peripheralName, "cable.connector") }
            if ecm?.status == .reachable {
                return ("Motore collegato", viewModel.preparingSession ? "Completamento della diagnosi iniziale…" : report.peripheralName, "checkmark.circle")
            }
            if viewModel.preparingSession { return ("Ricerca centraline", report.peripheralName, "cpu") }
            return ("Adattatore collegato", "Centralina motore · \(ecm?.status.labelIt ?? "Non interrogata")", "cable.connector")
        }
    }

    private var canScan: Bool {
        switch state { case .disconnected, .scanFinished, .failed: return true; default: return false }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: summary.2).font(.title2)
                        Spacer()
                        if !canScan && (!state.isConnected || viewModel.preparingSession) {
                            ProgressView().tint(.secondary).accessibilityHidden(true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(summary.0).font(.title2.weight(.semibold))
                        if !summary.1.isEmpty {
                            Text(summary.1).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if viewModel.stack.phoneBluetooth == .unauthorized && !viewModel.stack.isReplayMode {
                        Button("Apri impostazioni") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.buttonStyle(.borderedProminent)
                    } else if canScan {
                        Button(action: viewModel.startBLEScan) {
                            Label(state == .disconnected ? "Cerca adattatore" : "Ripeti ricerca", systemImage: "magnifyingglass")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled([PhoneBluetoothState.unsupported, .poweredOff].contains(viewModel.stack.phoneBluetooth) || viewModel.closingSession)
                    } else if viewModel.sessionReady {
                        Button("Apri misure", action: openMeasurements).buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 10)
            } header: { Text("Alfa Romeo Stelvio") }

            if state == .scanning || state == .scanFinished {
                if !viewModel.discoveredAdapters.isEmpty {
                    Section("Adattatori trovati") {
                        ForEach(viewModel.discoveredAdapters) { device in
                            Button { viewModel.connectRealAdapter(device) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(device.name).foregroundStyle(.primary)
                                        Text("\(device.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Connetti")
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
            if !canScan && !viewModel.closingSession {
                Section {
                    Button(viewModel.stack.isReplayMode ? "Chiudi replay" : (state.isConnected ? "Disconnetti" : "Annulla"), action: viewModel.disconnect)
                }
            }
            Section {
                DisclosureGroup("Dettagli connessione") {
                    LabeledContent("Bluetooth iPhone", value: viewModel.stack.phoneBluetooth.labelIt)
                    LabeledContent("Adattatore", value: state.labelIt)
                    LabeledContent("ELM327", value: viewModel.stack.elmInterpreter.labelIt)
                    LabeledContent("Motore", value: ecm?.status.labelIt ?? "Non interrogata")
                    if state.isConnected, let g = viewModel.gattReport {
                        LabeledContent("Profilo", value: g.profileName)
                        LabeledContent("Servizio", value: g.serviceUUID)
                        LabeledContent("RX / TX", value: "\(g.notifyCharacteristicUUID) / \(g.writeCharacteristicUUID)")
                        LabeledContent("Scrittura", value: "\(g.writeTypeDescription) · \(g.maxWriteLength) byte")
                    }
                }
                NavigationLink { VehicleSettingsView(viewModel: viewModel) } label: {
                    Label("Impostazioni", systemImage: "slider.horizontal.3")
                }
                if canScan && !viewModel.closingSession {
                    Button { showReplays = true } label: { Label("Replay offline", systemImage: "play.rectangle") }
                }
            }
        }
        .navigationTitle("Veicolo")
        .sheet(isPresented: $showReplays) {
            NavigationStack {
                List(viewModel.catalog?.replaySessions ?? []) { replay in
                    Button {
                        viewModel.activateReplaySession(replay)
                        showReplays = false
                        openMeasurements()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(replay.titleIt).foregroundStyle(.primary)
                            Text(replay.subtitleIt).font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }.navigationTitle("Replay offline")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { showReplays = false } } }
            }
        }
    }
}
