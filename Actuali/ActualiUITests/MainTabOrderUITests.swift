import XCTest

/// Locks in the visual order of the bottom tab bar: Budget before Accounts.
/// Other tests select tabs by label, so they pass regardless of position —
/// this is the only coverage that would catch the order being swapped back.
final class MainTabOrderUITests: XCTestCase {
    @MainActor
    private func universalSearchTab(in app: XCUIApplication) -> XCUIElement {
        let searchTab = app.tabBars.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Search")
        ).firstMatch
        if searchTab.exists {
            return searchTab
        }
        let identifiedTab = app.buttons["universalSearch.tab"]
        if identifiedTab.exists {
            return identifiedTab
        }
        return app.buttons["Search"]
    }

    @MainActor
    private func dismissUniversalSearch(in app: XCUIApplication) {
        let closeButton = app.buttons["Close"]
        if closeButton.waitForExistence(timeout: 2) {
            closeButton.tap()
            return
        }
        let doneButton = app.buttons["Done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "Search close control not found")
        doneButton.tap()
    }

    @MainActor
    func testBudgetTabPrecedesAccountsTab() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()

        let budgetTab = app.tabBars.buttons["Budget"]
        let accountsTab = app.tabBars.buttons["Accounts"]
        XCTAssertTrue(budgetTab.waitForExistence(timeout: 10), "Budget tab not found")
        XCTAssertTrue(accountsTab.waitForExistence(timeout: 10), "Accounts tab not found")

        XCTAssertLessThan(budgetTab.frame.minX, accountsTab.frame.minX,
                          "Budget tab should appear before Accounts in the tab bar")
    }

    @MainActor
    func testSearchTabIsPinnedAfterMoreAndOpensUniversalSearch() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData", "-initialTab", "4"]
        app.launch()

        let moreTab = app.tabBars.buttons["More"]
        let searchTab = universalSearchTab(in: app)
        XCTAssertTrue(moreTab.waitForExistence(timeout: 10), "More tab not found")
        XCTAssertTrue(searchTab.waitForExistence(timeout: 10), "Search tab not found")
        XCTAssertGreaterThan(searchTab.frame.minX, moreTab.frame.minX)
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            XCTAssertGreaterThan(
                searchTab.frame.minX,
                moreTab.frame.maxX,
                "On iOS 26 and later, Search should sit in its own circular control beside More"
            )
        }

        searchTab.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5),
                      "Selecting the Search tab should activate the native search field")
        let results = app.descendants(matching: .any).matching(
            identifier: "universalSearch.results"
        ).firstMatch
        XCTAssertTrue(results.waitForExistence(timeout: 5), "Universal Search did not open")

        dismissUniversalSearch(in: app)
        XCTAssertTrue(app.buttons["Connection & Data"].waitForExistence(timeout: 5))
    }
    @MainActor
    func testSearchFieldDoesNotAppearWhenScrollingBudget() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()

        let budgetTab = app.tabBars.buttons["Budget"]
        XCTAssertTrue(budgetTab.waitForExistence(timeout: 10))
        budgetTab.tap()

        let searchField = app.searchFields.firstMatch
        XCTAssertFalse(searchField.exists, "Universal Search must not appear on the Budget tab")
        app.swipeUp()
        XCTAssertFalse(
            searchField.exists,
            "Scrolling Budget must not surface the universal search field"
        )

        let searchTab = universalSearchTab(in: app)
        XCTAssertTrue(searchTab.waitForExistence(timeout: 10))
        searchTab.tap()
        XCTAssertTrue(
            searchField.waitForExistence(timeout: 5),
            "The search field should still appear after selecting the dedicated Search tab"
        )
    }

}
