import SwiftUI
import StelvioDiagCore

struct GovernanceView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        List {
            Section("Secure Gateway") {
                Text(viewModel.sgwState.labelIt)
                    .font(.subheadline.bold())
                    .foregroundStyle(viewModel.sgwState.allowsProtectedWrites ? .green : .orange)
                Text("Anno: \(viewModel.vehicleModelYear) · Mercato: \(viewModel.marketOrigin.rawValue) · Paese: \(viewModel.countryOfUse)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("SDK Partner AutoAuth disponibile (Nord America)", isOn: $viewModel.hasAutoAuthPartnerSDK)
                    .onChange(of: viewModel.hasAutoAuthPartnerSDK) { _, _ in viewModel.evaluateGovernance() }

                if viewModel.stack.isReplayMode {
                    Menu("Simula risposta gateway") {
                        Button("Accesso negato") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "access_denied") }
                        Button("Sessione scaduta") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "session_expired") }
                        Button("Servizio offline") { viewModel.evaluateGovernance(simulatedAutoAuthFailure: "offline") }
                    }
                }
            }

            DisclosureGroup("AutoAuth Nord America") {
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
                    LabeledContent("Produttore in elenco", value: elig.isToolManufacturerCertified ? "Sì (\(elig.certifiedNorthAmericaTools.count) partner)" : "NO (\(viewModel.autoAuthToolManufacturer) assente)")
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

                if viewModel.stack.isReplayMode {
                    Menu("Simula risposta AutoAuth") {
                        Button("Accesso consentito") { viewModel.simulatePartnerSGWHandshake(scenario: "ok_200") }
                        Button("Accesso negato") { viewModel.simulatePartnerSGWHandshake(scenario: "denied_401") }
                        Button("Sessione scaduta") { viewModel.simulatePartnerSGWHandshake(scenario: "expired_401") }
                        Button("Servizio offline") { viewModel.simulatePartnerSGWHandshake(scenario: "offline") }
                        Button("Interfaccia non abilitata") { viewModel.simulatePartnerSGWHandshake(scenario: "konnwei_blocked") }
                    }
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

            DisclosureGroup("Allineamento PROXI") {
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

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Analizzatore Backup PROXI (Sola Lettura)")
                        .font(.subheadline.bold())
                    Text("Decodifica offline i byte noti Giorgio 949/952 (58, 63, 88, 115, 126, 156, 166) senza trasmettere alcuna scrittura sul bus CAN.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    TextField("Incolla backup esadecimale PROXI (157–260 byte)", text: $viewModel.proxiHexInput, axis: .vertical)
                        .lineLimit(2...5)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.characters)

                    HStack {
                        Button("Analizza Backup PROXI") {
                            viewModel.inspectProxiHexBackup()
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("Carica esempio 157 byte") {
                            viewModel.loadSampleProxiHexForDemo()
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }

                    if let status = viewModel.proxiInspectorStatusIt {
                        Text(status)
                            .font(.caption2.bold())
                            .foregroundStyle(.blue)
                    }

                    if let report = viewModel.proxiBackupReport {
                        Text(report.layoutFamilyIt)
                            .font(.caption.bold())
                        ForEach(report.decodedFindings) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("Byte \(item.mesByteNumber)").font(.caption.bold().monospaced())
                                    Spacer()
                                    Text("0x\(item.rawHex) (\(item.binaryBits))")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Text(item.featureNameIt).font(.caption.bold())
                                Text(item.decodedStateIt).font(.caption).foregroundStyle(.blue)
                                Text(item.engineeringNoteIt).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        ForEach(report.warningsIt, id: \.self) { warn in
                            Text("• \(warn)")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .padding(.top, 4)
            }

            DisclosureGroup("Test attuatori") {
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
                        Button("Verifica prerequisiti") {
                            viewModel.triggerActuatorTest(test)
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                    .padding(.vertical, 3)
                }
            }

            DisclosureGroup("Adattamenti e codifiche (\(AdaptationService.catalog.count))") {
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
                        Button("Verifica prerequisiti") {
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
