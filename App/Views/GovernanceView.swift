import SwiftUI
import StelvioDiagCore

struct GovernanceView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("1. Secure Gateway (SGW)") {
                    Text(viewModel.sgwState.labelIt)
                        .font(.subheadline.bold())
                        .foregroundStyle(viewModel.sgwState.allowsProtectedWrites ? .green : .orange)
                    Text("Anno: \(viewModel.vehicleModelYear) · Mercato: \(viewModel.marketOrigin.rawValue) · Paese: \(viewModel.countryOfUse)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("SDK Partner AutoAuth disponibile (Nord America)", isOn: $viewModel.hasAutoAuthPartnerSDK)
                        .onChange(of: viewModel.hasAutoAuthPartnerSDK) { _, _ in viewModel.evaluateGovernance() }

                    HStack {
                        Button("Simula Accesso Negato") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "access_denied") }
                        Button("Simula Scaduto") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "session_expired") }
                        Button("Offline") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "offline") }
                    }
                    .font(.caption)
                }

                Section("2. Allineamento PROXI & Verifica Reti (BCM 949)") {
                    if let preflight = viewModel.proxiPreflight {
                        LabeledContent("Body Computer (18DA40F1)", value: preflight.bodyComputerReachable ? "Raggiunto" : "Non verificato")
                        LabeledContent("Nodi raggiungibili", value: "\(preflight.reachableNodesCount)/\(preflight.expectedNodesCount)")
                        LabeledContent("Copertura fisica KONNWEI", value: preflight.adapterCanCompleteFullProxi ? "Completa" : "Solo C1-CAN (mancano A5/A6)")

                        Text(preflight.summaryIt)
                            .font(.caption.bold())
                            .foregroundStyle(preflight.blockingReasonsIt.isEmpty ? .green : .red)

                        ForEach(preflight.blockingReasonsIt, id: \.self) { reason in
                            Text("• \(reason)").font(.caption).foregroundStyle(.orange)
                        }

                        ForEach(preflight.nodeStatuses) { node in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(node.nameIt).font(.caption.bold())
                                    Spacer()
                                    Text(node.reachability.labelIt).font(.caption2)
                                }
                                Text("\(node.canBus) · \(node.reasonIt)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("3. Adattamenti Protetti (EDC17C69)") {
                    Toggle("Confermo manualmente esecuzione operazione protetta", isOn: $viewModel.operatorConfirmedProtectedWrite)

                    if let outcome = viewModel.lastProtectedOperationOutcomeIt {
                        Text(outcome)
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                    }

                    ForEach(AdaptationService.catalog) { adapt in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(adapt.titleIt).font(.subheadline.bold())
                            Text(adapt.oemJustificationIt).font(.caption).foregroundStyle(.secondary)
                            Text("Controllo finale: \(adapt.finalVerificationIt)").font(.caption2)
                            Button("Verifica ed Esegui (se abilitato)") {
                                viewModel.triggerProtectedAdaptation(adapt)
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Adattamenti, PROXI, SGW")
        }
    }
}
