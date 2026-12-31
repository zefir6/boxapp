import XCTest

/// Photo -> AI suggestion -> review -> server, using the disposable servers from scripts/test.sh.
final class FlowTests: XCTestCase {
    @MainActor
    func testCaptureReviewSave() throws {
        let app = try launch()

        // Open the list first, so that it has to notice the new item by itself later.
        app.tabBars.buttons["Items"].tap()
        XCTAssertTrue(app.buttons["itemOptions"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Capture"].tap()

        // Create a container on the fly and make it current.
        let boxName = "Box \(Int.random(in: 1000...9999))"
        app.buttons["placeButton"].tap()
        XCTAssertTrue(element(app, "Garage").waitForExistence(timeout: 10))
        shot("1-containers")
        app.buttons["New container"].tap()
        let name = app.textFields["newPlaceName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText(boxName)
        let toggle = app.switches["makeLabel"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if toggle.value as? String == "0" { toggle.switches.firstMatch.tap() } // the app remembers the choice
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["Create"].tap()
        XCTAssertTrue(app.images["labelPreview"].waitForExistence(timeout: 10))
        shot("1b-label")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 5))

        app.buttons["shutter"].tap()
        XCTAssertTrue(app.buttons["finishItem"].waitForExistence(timeout: 5))
        shot("2-capture")
        app.buttons["finishItem"].tap()

        app.tabBars.buttons["Inbox"].tap()
        let item = element(app, "2 × Test hammer")
        XCTAssertTrue(item.waitForExistence(timeout: 15))
        shot("3-inbox")
        item.tap()
        XCTAssertTrue(app.textFields["draftName"].waitForExistence(timeout: 5) || app.textViews["draftName"].exists)
        shot("4-editor")
        app.buttons["Close"].tap()
        app.buttons["saveAll"].tap()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 15))

        app.tabBars.buttons["Items"].tap()
        let listed = element(app, "2 × Test hammer")
        XCTAssertTrue(listed.waitForExistence(timeout: 10))
        shot("5-items")
        filter(app, by: "Appliances")
        XCTAssertTrue(app.staticTexts["No items"].waitForExistence(timeout: 10))
        XCTAssertFalse(listed.exists)
        filter(app, by: "General")
        XCTAssertTrue(listed.waitForExistence(timeout: 10))
        shot("6-items-filtered")
        app.buttons["Show all"].tap()

        app.tabBars.buttons["Browse"].tap()
        element(app, boxName).tap()
        XCTAssertTrue(app.navigationBars[boxName].waitForExistence(timeout: 5))
        app.buttons["Rename"].tap()
        let newName = app.alerts.textFields.firstMatch
        XCTAssertTrue(newName.waitForExistence(timeout: 5))
        newName.typeText("7")
        let renamed = try XCTUnwrap(newName.value as? String)
        XCTAssertNotEqual(renamed, boxName)
        shot("6a-rename")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars[renamed].waitForExistence(timeout: 5))
        shot("6a-renamed")
        app.buttons["movePlace"].tap()
        let garage = app.buttons.matching(NSPredicate(format: "label == 'Garage'")).firstMatch
        XCTAssertTrue(garage.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Top level"].exists)
        shot("6a-move")
        garage.tap()
        let inside = app.buttons.matching(NSPredicate(format: "identifier == 'movePlace' AND label CONTAINS 'Garage'")).firstMatch
        XCTAssertTrue(inside.waitForExistence(timeout: 5))
        shot("6a-moved")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element(app, "Garage").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, renamed).exists)
        app.buttons["QR labels"].tap()
        XCTAssertTrue(app.buttons["Select all"].waitForExistence(timeout: 5))
        app.buttons["Select all"].tap()
        app.buttons["Next"].tap()
        XCTAssertTrue(app.images["labelPreview"].waitForExistence(timeout: 5))
        app.buttons["Print"].tap()
        sleep(2)
        shot("6b-print")
        let close = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close', 'close'}")).firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }
        app.terminate()
        app.launch()
        app.tabBars.buttons["Browse"].tap()
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("Test hammer")
        let found = element(app, "2 × Test hammer")
        XCTAssertTrue(found.waitForExistence(timeout: 10))
        shot("7-search")
        found.tap()
        XCTAssertTrue(element(app, "Edit in Homebox").waitForExistence(timeout: 10))
        sleep(1)
        shot("8-detail")
        app.tabBars.buttons["Settings"].tap()
        shot("9-settings")
        startWith(app, "Browse")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Browse"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Browse"].isSelected)
        app.tabBars.buttons["Settings"].tap()
        startWith(app, "Capture") // remembered on the simulator, so put it back
        XCUIDevice.shared.press(.home)
        sleep(2)
        shot("10-home-screen")
    }

    /// The capture and AI options, including no AI at all.
    @MainActor
    func testOptions() throws {
        let app = try launch()
        app.tabBars.buttons["Capture"].tap()
        app.buttons["placeButton"].tap()
        let garage = element(app, "Garage")
        XCTAssertTrue(garage.waitForExistence(timeout: 10))
        garage.tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()

        flip(app, "useAI", on: true) // a failed run may have left it off
        // One photo per item, recognised only when asked.
        flip(app, "onePhotoPerItem", on: true)
        flip(app, "autoRecognize", on: false)
        shot("9b-options")
        app.tabBars.buttons["Capture"].tap()
        app.buttons["shutter"].tap()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.buttons["recognizeAll"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "Needs a name").exists)
        shot("9c-manual")
        app.buttons["recognizeAll"].tap()
        XCTAssertTrue(element(app, "2 × Test hammer").waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["recognizeAll"].exists)
        app.buttons["saveAll"].tap()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Settings"].tap()
        flip(app, "autoRecognize", on: true)
        flip(app, "onePhotoPerItem", on: false)

        // No AI at all: the editor opens by itself, and an item needs no photo.
        flip(app, "useAI", on: false)
        XCTAssertFalse(app.switches["autoRecognize"].exists)
        shot("9d-no-ai")
        app.tabBars.buttons["Capture"].tap()
        XCTAssertFalse(app.buttons["Several items"].exists)
        app.buttons["shutter"].tap()
        XCTAssertTrue(app.buttons["finishItem"].waitForExistence(timeout: 5))
        app.buttons["finishItem"].tap()
        type(app, "Typed lamp")
        shot("9e-typed")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Inbox"].tap()
        app.buttons["Add without photo"].tap()
        type(app, "Typed rope")
        shot("9f-no-photo")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Items"].tap()
        XCTAssertTrue(element(app, "Typed rope").waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "Typed lamp").waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        flip(app, "useAI", on: true)
    }

    /// Without any server, as after installing.
    @MainActor
    func testStandalone() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["BOXAPP_STANDALONE": "1"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(element(app, "No server or account needed").waitForExistence(timeout: 5))
        shot("s1-settings")
        app.tabBars.buttons["Browse"].tap()
        app.buttons["New container"].tap()
        let box = "Shelf \(Int.random(in: 1000...9999))"
        let name = app.textFields["newPlaceName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText(box)
        let label = app.switches["makeLabel"]
        if label.value as? String == "1" { label.switches.firstMatch.tap() }
        app.buttons["Create"].tap()
        let row = element(app, box)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Add items here"].tap()
        app.buttons["shutter"].tap()
        XCTAssertTrue(app.buttons["finishItem"].waitForExistence(timeout: 5))
        app.buttons["finishItem"].tap()
        let item = "Kettle \(Int.random(in: 1000...9999))"
        type(app, item)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["shutter"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Items"].tap()
        XCTAssertTrue(element(app, item).waitForExistence(timeout: 10))
        element(app, item).tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        shot("s2-detail")
        app.buttons["Edit"].tap()
        let field = app.descendants(matching: .any)["draftName"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("9")
        shot("s3-edit")
        let edited = try XCTUnwrap(field.value as? String)
        XCTAssertNotEqual(edited, item)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars[edited].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Delete item"].firstMatch.waitForExistence(timeout: 5))
        shot("s4-delete")
        app.buttons["Delete item"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Items"].waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, edited).exists)
    }

    /// Pictures for the App Store from the contents that scripts/appstore-screenshots.sh puts on the simulator.
    @MainActor
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE_SCREENSHOTS"] != nil, "Run through scripts/appstore-screenshots.sh")
        let app = XCUIApplication()
        app.launchEnvironment = ["BOXAPP_STANDALONE": "1"]
        app.launchArguments = ["-startTab", "items", "-labelFormat", "small"]
        app.launch()
        XCTAssertTrue(element(app, "Cordless drill").waitForExistence(timeout: 10))
        sleep(2)
        shot("1-items")
        element(app, "Cordless drill").tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        sleep(1)
        shot("2-item")
        app.tabBars.buttons["Browse"].tap()
        element(app, "Garage").tap()
        element(app, "Blue shelf").tap()
        XCTAssertTrue(element(app, "Cordless drill").waitForExistence(timeout: 5))
        sleep(1)
        shot("3-container")
        app.buttons["QR label"].tap()
        XCTAssertTrue(app.images["labelPreview"].waitForExistence(timeout: 5))
        sleep(1)
        shot("4-label")
        app.buttons["Done"].tap()
        app.tabBars.buttons["Inbox"].tap()
        sleep(1)
        shot("5-inbox")
    }

    @MainActor
    private func launch() throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["TEST_HOMEBOX_URL"], let key = env["TEST_HOMEBOX_API"], let ai = env["TEST_AI_URL"] else {
            throw XCTSkip("Run through scripts/test.sh")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["HOMEBOX_URL": url, "HOMEBOX_API": key, "ANTHROPIC_API_KEY": "test", "AI_BASE_URL": ai]
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        // Asked once, then remembered on the simulator.
        let consent = app.alerts.buttons["Allow"]
        if consent.waitForExistence(timeout: 3) { shot("0-ai-consent"); consent.tap() }
        return app
    }

    /// The name field already has the keyboard.
    @MainActor
    private func type(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        let field = app.descendants(matching: .any)["draftName"].firstMatch
        XCTAssertTrue(field.exists)
        field.typeText(name)
    }

    @MainActor
    private func flip(_ app: XCUIApplication, _ name: String, on: Bool) {
        let toggle = app.switches[name].firstMatch
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeDown() }
        if toggle.value as? String != (on ? "1" : "0") { toggle.switches.firstMatch.tap() }
        // A busy simulator shows the change a moment after the tap.
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", on ? "1" : "0"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
    }

    @MainActor
    private func startWith(_ app: XCUIApplication, _ name: String) {
        let picker = app.descendants(matching: .any)["startTab"].firstMatch
        for _ in 0..<4 where !(picker.exists && picker.isHittable) { app.swipeUp() }
        picker.tap()
        sleep(1)
        // The tab bar has a button of the same name.
        let choice = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minY < app.tabBars.firstMatch.frame.minY
        }
        XCTAssertNotNil(choice)
        choice?.tap()
        sleep(1)
        shot("9-start-with-\(name)")
    }

    @MainActor
    private func filter(_ app: XCUIApplication, by category: String) {
        app.buttons["itemOptions"].tap()
        let categories = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Category'")).firstMatch
        XCTAssertTrue(categories.waitForExistence(timeout: 5))
        categories.tap()
        let choice = app.buttons[category]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
    }

    /// List rows surface as buttons with a combined label, so match on label rather than type.
    @MainActor
    private func element(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
