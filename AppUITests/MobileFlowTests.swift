import XCTest

@MainActor
final class MobileFlowTests: XCTestCase {
    func testNavigationAndBulkSelection() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Cerca adattatore"].waitForExistence(timeout: 8))
        attach("Veicolo", app)
        app.tabBars.buttons["Misure"].tap()
        app.buttons["chooseParameters"].tap()
        let clear = app.buttons["Deseleziona tutti"]
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        if clear.isEnabled { clear.tap() }
        XCTAssertTrue(app.staticTexts["0 selezionati"].exists)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Seleziona tutti")).firstMatch
        all.tap()
        XCTAssertFalse(all.isEnabled)
        XCTAssertTrue(clear.isEnabled)
        attach("Parametri", app)
        app.buttons["Fine"].tap()
        app.tabBars.buttons["Diagnosi"].tap()
        app.buttons["Centraline e guasti"].tap()
        XCTAssertTrue(app.navigationBars["Centraline e DTC"].exists)
        app.tabBars.buttons["Sessioni"].tap()
        XCTAssertTrue(app.navigationBars["Sessioni"].exists)
    }

    func testReplayOpensMeasurements() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Replay offline"].tap()
        let replay = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Esempio 2")).firstMatch
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        replay.tap()
        XCTAssertTrue(app.buttons["Avvia lettura"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.navigationBars["Misure"].exists)
        attach("Misure", app)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
