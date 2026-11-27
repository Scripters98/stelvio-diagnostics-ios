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

                Section("1B. SDK AutoAuth Nord America & Verifica API") {
                    Picker("Mercato di origine", selection: $viewModel.marketOrigin) {
                        ForEach(MarketRegion.allCases, id: \.self) { region in
                            Text(region.rawValue).tag(region)
                        }
                    }
                    .onChange(of: viewModel.marketOrigin) { _, _ in viewModel.evaluateGovernance() }

                    HStack {
                        Text("Produttore Adattatore").font(.caption)
                        Spacer()
                        TextField("KONNWEI / Launch / Autel", text: $viewModel.autoAuthToolManufacturer)
                            .multilineTextAlignment(.trailing)
                            .font(.caption.monospaced())
                            .onChange(of: viewModel.autoAuthToolManufacturer) { _, _ in viewModel.evaluateGovernance() }
                    }

                    HStack {
                        Text("Seriale VCI AutoAuth").font(.caption)
                        Spacer()
                        TextField("Assente su KONNWEI", text: $viewModel.autoAuthToolSerial)
                            .multilineTextAlignment(.trailing)
                            .font(.caption.monospaced())
                            .onChange(of: viewModel.autoAuthToolSerial) { _, _ in viewModel.evaluateGovernance() }
                    }

                    HStack {
                        Text("Partner API URL").font(.caption)
                        Spacer()
                        TextField("https://... (Tool Partner)", text: $viewModel.autoAuthPartnerBaseURL)
                            .multilineTextAlignment(.trailing)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .onChange(of: viewModel.autoAuthPartnerBaseURL) { _, _ in viewModel.evaluateGovernance() }
                    }

                    if let elig = viewModel.autoAuthEligibility {
                        LabeledContent("Regione AutoAuth", value: elig.regionEvaluated)
                            .font(.caption)
                        LabeledContent("Stellantis/FCA supportato nella regione", value: elig.isOEMSupportedInRegion ? "Sì (NAFTA)" : "NO (solo Nissan in Europe)")
                            .font(.caption)
                        LabeledContent("Strumento certificato AutoAuth", value: elig.isToolManufacturerCertified ? "Sì (\(elig.certifiedNorthAmericaTools.count) partner)" : "NO (\(viewModel.autoAuthToolManufacturer) assente)")
                            .font(.caption)

                        ForEach(elig.blockingReasonsIt, id: \.self) { reason in
                            Text("• \(reason)")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }

                    Button {
                        viewModel.verifyAutoAuthPublicAPI()
                    } label: {
                        HStack {
                            Image(systemName: "network")
                            Text(viewModel.isVerifyingAutoAuth ? "Verifica in corso..." : "Verifica Live API Pubbliche AutoAuth")
                        }
                    }
                    .disabled(viewModel.isVerifyingAutoAuth)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Button("Simula SDK OK (200 + 67 02)") { viewModel.simulatePartnerSGWHandshake(scenario: "ok_200") }
                            Button("Simula Negato 401") { viewModel.simulatePartnerSGWHandshake(scenario: "denied_401") }
                            Button("Simula Scaduto") { viewModel.simulatePartnerSGWHandshake(scenario: "expired_401") }
                            Button("Simula Offline") { viewModel.simulatePartnerSGWHandshake(scenario: "offline") }
                            Button("Test KONNWEI") { viewModel.simulatePartnerSGWHandshake(scenario: "konnwei_blocked") }
                        }
                        .font(.caption2)
                    }

                    if let status = viewModel.autoAuthLiveStatusIt {
                        Text(status)
                            .font(.caption.bold())
                            .foregroundStyle(.blue)
                    }

                    ForEach(viewModel.autoAuthTraces) { trace in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(trace.stepNameIt).font(.caption.bold())
                                Spacer()
                                Text(trace.httpOrUDSStatus)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(trace.isSuccess ? .green : .orange)
                            }
                            Text(trace.methodAndTarget)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text("Req: \(trace.redactedRequestSummary)")
                                .font(.caption2)
                            Text("Resp: \(trace.redactedResponseSummary) (\(String(format: "%.0f", trace.latencyMs)) ms)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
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

                Section("3. Diagnosi Attiva (Test Attuatori Livello AlfaOBD)") {
                    ForEach(ActiveDiagnosticsService.catalog) { test in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(test.titleIt).font(.subheadline.bold())
                                Spacer()
                                Text(test.ecu).font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.15))
                                    .clipShape(Capsule())
                            }
                            Text("\(test.controlTypeIt) · \(test.binaryRoutineOrDIDHex)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("Riscontro atteso: \(test.expectedPhysicalObservationIt)")
                                .font(.caption2)
                            Button("Verifica & Avvia Test Attuatore") {
                                viewModel.triggerActuatorTest(test)
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        .padding(.vertical, 3)
                    }
                }

                Section("4. Adattamenti, Reset Service & Codifiche Protette (\(AdaptationService.catalog.count))") {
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
