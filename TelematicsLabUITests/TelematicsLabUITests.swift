import XCTest

final class TelematicsLabUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func dragPager(_ app: XCUIApplication, left: Bool) {
        let pager = app.otherElements["main_pager"]
        if pager.exists {
            if left { pager.swipeLeft() } else { pager.swipeRight() }
        } else {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.85 : 0.15, dy: 0.50))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.15 : 0.85, dy: 0.50))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.05)
        }
    }

    private func launchAppAcceptingAlerts() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()

        addUIInterruptionMonitor(withDescription: "System Dialog") { alert in
            let allowBtn = alert.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Allow' OR label CONTAINS[c] 'OK'")).firstMatch
            if allowBtn.exists {
                allowBtn.tap()
                return true
            }
            return false
        }

        let allowOnce = app.alerts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Allow'")).firstMatch
        if allowOnce.waitForExistence(timeout: 2) {
            allowOnce.tap()
        }
        return app
    }

    @MainActor
    func testSwipePagerAcrossAllFourTabsAndVerifyNonSquishedLayout() throws {
        let app = launchAppAcceptingAlerts()

        // Verify Drive tab & equal-height non-overlapping primary buttons
        let startBtn = app.buttons["drive_start_btn"]
        let demoBtn = app.buttons["drive_demo_btn"]
        XCTAssertTrue(startBtn.waitForExistence(timeout: 8), "Start Trip button must be visible on Drive tab")
        XCTAssertTrue(demoBtn.exists, "34s Demo button must be visible on Drive tab")
        XCTAssertEqual(startBtn.frame.height, demoBtn.frame.height, accuracy: 2.0, "Start Trip and 34s Demo button heights must match")
        XCTAssertLessThanOrEqual(startBtn.frame.maxX, demoBtn.frame.minX + 1.0, "Drive buttons must not overlap")

        // Swipe Left: Drive -> Sensors
        dragPager(app, left: true)
        let sensorsTitle = app.staticTexts["Live IMU Oscilloscope & Filter Engine Bridge"]
        XCTAssertTrue(sensorsTitle.waitForExistence(timeout: 6), "Swiping left from Drive must land on Sensors Lab")

        // Swipe Left: Sensors -> Trips
        dragPager(app, left: true)
        let tripsNav = app.navigationBars["Trips & Setup"]
        XCTAssertTrue(tripsNav.waitForExistence(timeout: 6), "Swiping left from Sensors must land on Trips")

        let startPreset = app.buttons["preset_start_p1"]
        XCTAssertTrue(startPreset.waitForExistence(timeout: 5), "Preset Start button should exist")
        XCTAssertLessThan(startPreset.frame.height, 48.0, "Start button should stay compact single-line")

        // Swipe Left: Trips -> Guide
        dragPager(app, left: true)
        let guideNav = app.navigationBars["Architecture Guide"]
        XCTAssertTrue(guideNav.waitForExistence(timeout: 6), "Swiping left from Trips must land on Guide")

        // Swipe Right: Guide -> Trips -> Sensors -> Drive
        dragPager(app, left: false)
        XCTAssertTrue(tripsNav.waitForExistence(timeout: 6), "Swiping right from Guide returns to Trips")

        dragPager(app, left: false)
        XCTAssertTrue(sensorsTitle.waitForExistence(timeout: 6), "Swiping right from Trips returns to Sensors")

        // Verify docked tab buttons jump cleanly across all 4 tabs
        app.buttons["tab_guide"].tap()
        XCTAssertTrue(guideNav.waitForExistence(timeout: 5), "Tapping Guide tab should navigate to Guide")

        app.buttons["tab_sensors"].tap()
        XCTAssertTrue(sensorsTitle.waitForExistence(timeout: 5), "Tapping Sensors tab should navigate to Sensors")

        app.buttons["tab_drive"].tap()
        XCTAssertTrue(startBtn.waitForExistence(timeout: 5), "Tapping Drive tab should return to Drive")
    }

    @MainActor
    func testAllFiveScreensInteractiveFlowAndSmoothTripDetail() throws {
        let app = launchAppAcceptingAlerts()
        XCTAssertTrue(app.buttons["drive_start_btn"].waitForExistence(timeout: 8))

        // 1. Sensors Lab interactive controls (oscilloscope modes + Phone Drop / Crash Δv)
        app.buttons["tab_sensors"].tap()
        let sensorsTitle = app.staticTexts["Live IMU Oscilloscope & Filter Engine Bridge"]
        XCTAssertTrue(sensorsTitle.waitForExistence(timeout: 6))

        let phoneBtn = app.buttons["Phone"]
        if phoneBtn.waitForExistence(timeout: 3) { phoneBtn.tap() }
        let gyroBtn = app.buttons["Gyro"]
        if gyroBtn.exists { gyroBtn.tap() }
        let filterBtn = app.buttons["Filter"]
        if filterBtn.exists { filterBtn.tap() }
        let vehicleBtn = app.buttons["Vehicle"]
        if vehicleBtn.exists { vehicleBtn.tap() }

        let dropBtn = app.buttons["sensors_drop_btn"]
        if !dropBtn.isHittable { app.swipeUp() }
        XCTAssertTrue(dropBtn.waitForExistence(timeout: 4))
        dropBtn.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Rejected'")).firstMatch.waitForExistence(timeout: 4))

        let crashBtn = app.buttons["sensors_crash_btn"]
        crashBtn.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Potential Vehicle Impact'")).firstMatch.waitForExistence(timeout: 4))

        // 2. Trips tab & cloud-synced TripDetailView responsiveness test
        app.buttons["tab_trips"].tap()
        XCTAssertTrue(app.navigationBars["Trips & Setup"].waitForExistence(timeout: 6))

        let syncBtn = app.buttons["trips_sync_btn"]
        if syncBtn.waitForExistence(timeout: 4) {
            syncBtn.tap()
        }

        // Scroll to recorded trips section and open first trip (e.g. largest real drive)
        let firstTrip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'trip_row_'")).firstMatch
        var tries = 0
        while !firstTrip.exists && tries < 6 {
            app.swipeUp()
            tries += 1
        }
        if !firstTrip.waitForExistence(timeout: 8) {
            let genDemo = app.buttons["Generate 34s Demo Trip Now"]
            if genDemo.waitForExistence(timeout: 3) {
                genDemo.tap()
                sleep(36)
            }
        }
        XCTAssertTrue(firstTrip.waitForExistence(timeout: 10), "At least one recorded/cloud trip must appear")
        if !firstTrip.isHittable { app.swipeUp() }
        let tapStart = Date()
        firstTrip.tap()

        // Verify TripDetailView opens swiftly without lag and fits viewport width with zero horizontal overflow
        let scoreHeader = app.staticTexts["Trip Safety Score"]
        XCTAssertTrue(scoreHeader.waitForExistence(timeout: 5), "TripDetailView must open smoothly")
        XCTAssertLessThan(Date().timeIntervalSince(tapStart), 5.0, "TripDetailView should open quickly without lag")
        let detailScroll = app.scrollViews["trip_detail_scroll"]
        if detailScroll.exists {
            XCTAssertLessThanOrEqual(detailScroll.frame.width, app.frame.width + 1.0, "TripDetailView must not overflow horizontally")
        }

        // Verify synced scrubber, zoom pills, native map, and expand sheet
        let scrubber = app.sliders["trip_scrubber_slider"]
        if scrubber.waitForExistence(timeout: 3) {
            let zoom2x = app.buttons["zoom_2x"]
            XCTAssertTrue(zoom2x.exists)
            zoom2x.tap()
        }

        let routeMapTitle = app.staticTexts["1. Route Map (Speed + Event Pins)"]
        if !routeMapTitle.exists { app.swipeUp() }
        XCTAssertTrue(routeMapTitle.waitForExistence(timeout: 4))

        let expandSpeed = app.buttons["expand_speed_btn"]
        if !expandSpeed.exists { app.swipeUp() }
        if expandSpeed.waitForExistence(timeout: 4) {
            expandSpeed.tap()
            let doneBtn = app.buttons["fullscreen_done_btn"]
            XCTAssertTrue(doneBtn.waitForExistence(timeout: 4), "Expanded interactive chart sheet must open")
            doneBtn.tap()
        }

        app.swipeUp()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '4. Trip G-G'")).firstMatch.waitForExistence(timeout: 4))
        app.swipeUp()
        XCTAssertTrue(app.buttons["export_csv_btn"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["export_json_btn"].exists)

        // Back button returns cleanly to Trips & Setup
        let backBtn = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backBtn.exists)
        backBtn.tap()
        XCTAssertTrue(app.navigationBars["Trips & Setup"].waitForExistence(timeout: 5))

        // 3. Guide tab expand/collapse check
        app.buttons["tab_guide"].tap()
        XCTAssertTrue(app.navigationBars["Architecture Guide"].waitForExistence(timeout: 5))
        let topic2 = app.staticTexts["2. Trip Detection FSM & Stop Hysteresis"]
        XCTAssertTrue(topic2.waitForExistence(timeout: 4))
        topic2.tap()
    }
}
