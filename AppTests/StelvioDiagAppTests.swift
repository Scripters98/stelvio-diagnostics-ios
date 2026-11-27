import XCTest
@testable import StelvioDiag
import StelvioDiagCore

@MainActor
final class StelvioDiagAppTests: XCTestCase {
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
}
