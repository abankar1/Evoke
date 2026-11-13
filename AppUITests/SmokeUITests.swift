import XCTest

final class SmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // An empty, in-memory store, so runs don't affect each other.
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    @MainActor
    func testAppLaunches() {
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testTheLabOpensFromSettings() {
        tab("Settings").tap()
        app.swipeUp()
        app.buttons["AlarmKit Lab"].tap()
        XCTAssertTrue(app.staticTexts["Ignored alarm"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testQuickAdd() {
        let field = app.textFields["Quick reminder"]
        field.tap()
        field.typeText("Buy milk")
        // Straight after typing, on purpose: a scroll view around the chips used to drop this tap.
        app.buttons["10 min"].tap()
        XCTAssertTrue(app.staticTexts["Buy milk"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Today"].exists || app.staticTexts["Upcoming"].exists)
        XCTAssertFalse(app.keyboards.element.exists)
    }

    /// With tips on and reminders in the list, as on a real first run. The other tests have neither, which is how a
    /// panel the list showed through got past them.
    @MainActor
    func testTheQuickAddPanelMakesRoomWhileTyping() {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-showTips"]
        app.launch()

        let field = app.textFields["Quick reminder"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Add a Reminder in Two Taps"].waitForExistence(timeout: 5))
        for title in ["First", "Second", "Third", "Fourth", "Fifth", "Sixth"] {
            field.tap()
            field.typeText(title)
            app.buttons["10 min"].tap()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
            // The field moves back down with the keyboard, so a tap before that lands where it used to be.
            sleep(1)
        }

        field.tap()
        XCTAssertTrue(app.buttons["10 min"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Add a Reminder in Two Taps"].exists)
        XCTAssertFalse(app.staticTexts["Finish or Share"].exists)
    }

    @MainActor
    func testTheEditorSavesAReminderAndDoneMovesIt() {
        app.buttons["New Reminder"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Call the dentist")
        app.buttons["Save"].tap()
        let row = app.staticTexts["Call the dentist"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        // The circle at the start of the row. A swipe wouldn't do here: it only reveals a button also called Done,
        // whose label would pass for the section header.
        app.buttons["Done"].tap()
        // All is the default, so it stays, under Done.
        XCTAssertTrue(app.staticTexts["Done"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.exists)

        let filter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter'")).firstMatch
        filter.tap()
        app.buttons["Upcoming"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
        wait(for: [gone], timeout: 5)
        XCTAssertTrue(filter.label.contains("Upcoming"))

        // The choice stays until it's reset.
        filter.tap()
        app.buttons["Reset"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.buttons["Reopen"].tap()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 2) || app.staticTexts["Upcoming"].exists)
    }

    @MainActor
    func testRepeatAndSoundReachTheReminder() {
        app.buttons["New Reminder"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Stand up\n")
        XCTAssertEqual(title.value as? String, "Stand up")

        XCTAssertTrue(app.buttons["Time"].isSelected)
        navigationRow("Repeat").tap()
        app.buttons["Weekdays"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(navigationRow("Repeat").waitForExistence(timeout: 5))
        XCTAssertTrue(navigationRow("Repeat").label.contains("Every weekday"))

        navigationRow("Sound").tap()
        app.buttons["Classic Bell"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(navigationRow("Sound").waitForExistence(timeout: 5))
        XCTAssertTrue(navigationRow("Sound").label.contains("Classic Bell"))

        app.buttons["More Options"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Stand up"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNotesBecomeAChecklist() {
        app.buttons["New Reminder"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Shopping")
        let notes = app.textFields["Notes"]
        notes.tap()
        notes.typeText("Milk\nEggs")
        app.buttons["Make Checklist"].tap()
        XCTAssertTrue(app.buttons["Make Plain Notes"].waitForExistence(timeout: 5))
        app.buttons["Not checked"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Checked"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Shopping"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["1 of 2 items done"].exists)
    }

    @MainActor
    func testACategoryCanBeMade() {
        tab("Settings").tap()
        app.buttons["Categories"].tap()
        app.buttons["New Category"].tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Work")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Work"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAQuickTimerRunsAndStops() {
        tab("Timers").tap()
        // A preset starts straight away, from a chip below the wheels.
        app.buttons["Tea 3:00"].tap()
        XCTAssertTrue(app.staticTexts["Running"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].exists)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Paused"].exists)
        app.buttons["Stop"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts["Running"])
        wait(for: [gone], timeout: 5)
    }

    @MainActor
    func testQuickTimersCanBeChangedAddedAndDeleted() {
        tab("Timers").tap()
        app.buttons["Edit Quick Timers"].tap()
        XCTAssertTrue(app.navigationBars["Quick Timers"].waitForExistence(timeout: 5))

        navigationRow("Tea,").tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "Green tea")
        app.buttons["Save"].tap()

        // The seventh fills the list, so there's no room for an eighth.
        app.buttons["New Quick Timer"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Bread")
        app.buttons["Save"].tap()
        XCTAssertTrue(navigationRow("Bread,").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["New Quick Timer"].isEnabled)

        navigationRow("Eggs,").tap()
        app.buttons["Delete Quick Timer"].tap()
        XCTAssertTrue(app.buttons["New Quick Timer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New Quick Timer"].isEnabled)
        app.buttons["Done"].tap()

        XCTAssertTrue(app.buttons["Green tea 3:00"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Bread 5:00"].exists)
        XCTAssertFalse(app.buttons["Tea 3:00"].exists)
        XCTAssertFalse(app.buttons["Eggs 6:00"].exists)
    }

    @MainActor
    func testATimerCanBeSavedAndStarted() {
        tab("Timers").tap()
        app.buttons["New Timer"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Stretch")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stretch"].exists)
        app.buttons["Start"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Running"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stretch"].exists)
        // These run on the real system, so a timer left going would stay on the Lock Screen.
        app.buttons["Stop"].firstMatch.tap()
    }

    @MainActor
    func testHelpOpensAndSearches() {
        tab("Settings").tap()
        app.swipeUp()
        app.buttons["Help"].tap()
        XCTAssertTrue(app.staticTexts["Adding Reminders"].waitForExistence(timeout: 5))
        app.staticTexts["Timers"].tap()
        XCTAssertTrue(app.staticTexts["Super size"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testABackupCanBeMade() {
        tab("Settings").tap()
        app.buttons["Backups"].tap()
        app.buttons["Back Up Now"].tap()
        XCTAssertTrue(app.buttons["Send Latest Backup"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testMainScreensPassTheAccessibilityAudit() throws {
        try app.performAccessibilityAudit(for: auditTypes, ignoreKnownIssue)
        tab("Timers").tap()
        try app.performAccessibilityAudit(for: auditTypes, ignoreKnownIssue)
        tab("Settings").tap()
        try app.performAccessibilityAudit(for: auditTypes, ignoreKnownIssue)
        tab("Reminders").tap()
        app.buttons["New Reminder"].tap()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: auditTypes, ignoreKnownIssue)
    }

    /// Contrast, Dynamic Type and clipping are left out because they flag system views the app doesn't draw, such as
    /// section footers and toolbar buttons. Text size was checked by running at the largest setting instead.
    private var auditTypes: XCUIAccessibilityAuditType {
        [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]
    }

    /// Issues in the system's own tab bar and navigation bar aren't the app's to fix.
    @MainActor
    private func ignoreKnownIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        let element = issue.element
        return element == nil || element?.elementType == .tabBar || element?.elementType == .navigationBar
    }

    /// A tab. On iPad the tab bar and the sidebar both have one, so this takes the first.
    @MainActor
    private func tab(_ name: String) -> XCUIElement {
        app.buttons[name].firstMatch
    }

    /// A row that shows a value, whose label reads "Repeat, Never".
    @MainActor
    private func navigationRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }
}
