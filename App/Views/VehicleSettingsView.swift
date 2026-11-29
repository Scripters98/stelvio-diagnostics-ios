import SwiftUI
import StelvioDiagCore

struct VehicleSettingsView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        Form {
            Section("Vettura e Calibrazione") {
                if let variants = viewModel.catalog?.variants {
                    Picker("Profilo veicolo selezionato", selection: $viewModel.selectedVariantId) {
                        ForEach(variants) { v in
                            Text(v.displayName).tag(v.id)
                        }
                    }
                    .onChange(of: viewModel.selectedVariantId) { _, _ in
                        viewModel.refreshCalibrationVerification()
                        viewModel.runSymptomAnalysis()
                    }
                }
                LabeledContent("Identità SW letta da ECU", value: viewModel.calibrationVerification.readECUSoftwareNumber ?? "Non letta")
                    .font(.caption)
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

            Section("Acquisizione e avvisi") {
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

                Toggle("Notifiche rigenerazione DPF", isOn: $viewModel.enableRegenNotifications)
                Toggle("Avviso vocale italiano via Bluetooth auto", isOn: $viewModel.enableVoiceRegenAlerts)
                Toggle("Mantieni schermo attivo durante la guida", isOn: $viewModel.keepScreenAwake)
                    .onChange(of: viewModel.keepScreenAwake) { _, val in
                        IOSRegenNotificationManager.shared.setKeepScreenAwake(val)
                    }

                Button("Prova notifica DPF") {
                    viewModel.simulateRegenNotificationTest()
                }
                .font(.caption)
            }
        }
        .navigationTitle("Impostazioni")
    }
}
