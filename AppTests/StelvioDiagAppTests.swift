import XCTest
@testable import StelvioDiag
import StelvioDiagCore

@MainActor
final class StelvioDiagAppTests: XCTestCase {
    func testDiscoveryCanRunAgainAfterDisconnect() async throws {
        let template = try XCTUnwrap(try CatalogLoader.loadBundledCatalog().replaySessions.first)
        let transport = ReplayTransport(template: template)
        let vm = AppViewModel(makeBLETransport: { transport })
        for _ in 0..<2 {
            vm.startBLEScan()
            for _ in 0..<150 where vm.discoveredAdapters.isEmpty {
                try await Task.sleep(for: .milliseconds(20))
            }
            let adapter = try XCTUnwrap(vm.discoveredAdapters.first)
            vm.connectRealAdapter(adapter)
            for _ in 0..<150 where !vm.sessionReady {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(vm.sessionReady)
            vm.disconnect()
            for _ in 0..<150 where vm.closingSession {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertFalse(vm.sessionReady)
            XCTAssertTrue(vm.discoveredAdapters.isEmpty)
        }
    }

    func testSelectAllPersistAndClear() throws {
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let vm = AppViewModel(preferences: preferences)
        let catalog = try XCTUnwrap(vm.catalog)
        vm.setParameterSelection(Set(catalog.parameters.map(\.id)))
        XCTAssertEqual(vm.selectedParameterIds, Set(catalog.verifiedParameters.map(\.id)))
        XCTAssertEqual(vm.selectedParameters.count, catalog.verifiedParameters.count)
        XCTAssertEqual(AppViewModel(preferences: preferences).selectedParameterIds, vm.selectedParameterIds)
        vm.setParameterSelection([])
        XCTAssertTrue(AppViewModel(preferences: preferences).selectedParameterIds.isEmpty)
        vm.togglePolling()
        XCTAssertFalse(vm.isPolling)
    }

    func testAppViewModelInitializesAndRunsReplayReportFlow() async throws {
        let vm = AppViewModel()
        let bundle = try XCTUnwrap(vm.catalog)
        let firstReplay = try XCTUnwrap(bundle.replaySessions.first)

        vm.activateReplaySession(firstReplay)
        try await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertTrue(vm.stack.isReplayMode)
        XCTAssertFalse(vm.dtcs.isEmpty)
        XCTAssertFalse(vm.latestSamples.isEmpty)
        XCTAssertFalse(vm.activeSymptomAnalyses.isEmpty)

        // Verifica che PROXI preflight blocchi su KONNWEI senza A5/A6
        XCTAssertEqual(vm.proxiPreflight?.adapterCanCompleteFullProxi, false)
    }

    func testUnconfirmed052ReplayShowsRigenerazioneNonConfermataWithoutInterruptAlert() async throws {
        let vm = AppViewModel()
        let bundle = try XCTUnwrap(vm.catalog)
        let unconfReplay = try XCTUnwrap(bundle.replaySessions.first { $0.id == "replay-unconfirmed-052-regen" })

        vm.activateReplaySession(unconfReplay)
        for _ in 0..<100 where vm.preparingSession {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(vm.dpfRegenSnapshot.statusHeadlineIt, "Rigenerazione non confermata")
        XCTAssertFalse(vm.dpfRegenSnapshot.interruptedAlertActive)
        XCTAssertEqual(vm.lastValidSamples["ecm_dpf_diff_pressure"]?.value ?? -999, 15.0, accuracy: 0.01)
    }

    func testOpenSourceC1BroadcastAndProxiInspectorReadOnlyFlow() async throws {
        let vm = AppViewModel()
        vm.loadSampleProxiHexForDemo()
        let report = try XCTUnwrap(vm.proxiBackupReport)
        XCTAssertEqual(report.byteCount, 157)
        XCTAssertGreaterThanOrEqual(report.decodedFindings.count, 6)

        let bundle = try XCTUnwrap(vm.catalog)
        let firstReplay = try XCTUnwrap(bundle.replaySessions.first)
        vm.activateReplaySession(firstReplay)
        for _ in 0..<100 where vm.preparingSession {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(vm.c1BroadcastSnapshot?.oilPressureBar ?? -1, 2.8, accuracy: 0.01)
        XCTAssertEqual(vm.lastValidSamples["can_oil_pressure_bar"]?.value ?? -1, 2.8, accuracy: 0.01)
        XCTAssertEqual(vm.lastValidSamples["can_oil_temp_c"]?.value ?? -999, 82.0, accuracy: 0.01)
        XCTAssertFalse(vm.chartSamples.isEmpty)
        XCTAssertEqual(vm.flightRecorder?.ipcServiceHistory?.lastServiceDateFormatted, "15/03/2026")
        XCTAssertEqual(vm.flightRecorder?.rfhubSecurityAudit?.programmedKeysCount, 2)

        vm.applyPreset(.completeMonitor)
        XCTAssertTrue(vm.selectedParameterIds.contains("can_oil_pressure_bar"))
        XCTAssertTrue(vm.selectedParameterIds.contains("can_dpf_regen_mode"))
    }
}
