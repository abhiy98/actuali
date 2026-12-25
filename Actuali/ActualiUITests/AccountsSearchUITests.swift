import XCTest

/// End-to-end coverage for the Accounts search: activation, filtering, clear,
/// no-results handling, and cancellation on both native and fallback search UI.
final class AccountsSearchUITests: XCTestCase {

    @MainActor
    private func universalSearchTab(in app: XCUIApplication) -> XCUIElement {
        // Tab(role: .search) is system-owned tab-bar chrome. Its identifier on
        // the SwiftUI Tab declaration is not consistently exposed to XCTest.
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
        // The native search-tab activation UI can replace the navigation bar,
        // so prefer the system Close control and only fall back to app Done.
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
    private func openUniversalSearch(in app: XCUIApplication) -> XCUIElement {
        let searchTab = universalSearchTab(in: app)
        XCTAssertTrue(searchTab.waitForExistence(timeout: 10), "Search tab not found")
        searchTab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Search field not found")
        field.tap()
        return field
    }

    @MainActor
    func testSearchTemporarilyExpandsCollapsedSection() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()
        app.tabBars.buttons["Accounts"].tap()

        let header = app.buttons["account.group.on-budget.disclosure"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        let transactionsButton = app.buttons["account.group.on-budget.transactions"]
        XCTAssertTrue(transactionsButton.waitForExistence(timeout: 10))
        XCTAssertTrue(transactionsButton.isEnabled)
        let chase = app.staticTexts["Chase Checking"].firstMatch
        if !chase.exists {
            header.tap()
        }
        XCTAssertTrue(chase.waitForExistence(timeout: 10))
        header.tap()
        XCTAssertFalse(chase.exists)

        tapSearch(in: app, customButtonIdentifier: "accounts.search")
        let searchField = activeSearchField(in: app, customFieldIdentifier: "accounts.searchField")
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))
        typeSearchText("chase", in: searchField)
        XCTAssertTrue(chase.waitForExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("expanded"),
                      "visible search results must be announced as expanded")
        XCTAssertFalse(header.isEnabled,
                       "search forces rows open, so collapse must not be offered")
        XCTAssertFalse(
            transactionsButton.isEnabled,
            "search should disable navigation from budget section headers"
        )
        XCTAssertFalse(app.staticTexts["All Accounts"].firstMatch.exists)

        cancelSearch(in: app, customButtonIdentifier: "accounts.search")
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("collapsed"))
        XCTAssertTrue(header.isEnabled)
        XCTAssertTrue(transactionsButton.isEnabled)
        XCTAssertFalse(chase.exists,
                       "cancelling search must restore the saved collapsed state")
        header.tap()
        XCTAssertTrue(chase.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Accounts"].exists,
                       "the Accounts page title must stay hidden")
    }

    @MainActor
    func testSearchFiltersClearsAndCancels() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()

        app.tabBars.buttons["Accounts"].tap()

        let chase = app.staticTexts["Chase Checking"].firstMatch
        if !chase.waitForExistence(timeout: 2) {
            let onBudgetHeader = app.buttons["account.group.on-budget.disclosure"]
            XCTAssertTrue(onBudgetHeader.waitForExistence(timeout: 10))
            onBudgetHeader.tap()
        }
        XCTAssertTrue(chase.waitForExistence(timeout: 10))

        XCTAssertTrue(searchControl(in: app, customButtonIdentifier: "accounts.search").waitForExistence(timeout: 10),
                      "search action should be available when accounts exist")
        XCTAssertFalse(app.textFields["accounts.searchField"].exists,
                       "the fallback field should stay hidden until search is opened")
        XCTAssertFalse(app.searchFields.firstMatch.exists,
                       "the native search field should stay hidden until the icon is tapped")
        XCTAssertFalse(app.navigationBars["Accounts"].exists,
                       "the Accounts page title must stay hidden")

        tapSearch(in: app, customButtonIdentifier: "accounts.search")
        let searchField = activeSearchField(in: app, customFieldIdentifier: "accounts.searchField")
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))
        // The fallback field is ours to place: on top, as on the transaction
        // screens, not wedged under the pinned summary.
        if searchField.elementType == .textField {
            let summary = app.descendants(matching: .any)["accounts.topBox"]
            XCTAssertTrue(summary.waitForExistence(timeout: 5))
            XCTAssertLessThan(searchField.frame.minY, summary.frame.minY,
                              "the fallback search field should sit above the All Accounts summary")
        }
        typeSearchText("vanguard", in: searchField)

        let vanguard = app.staticTexts["Vanguard Brokerage"].firstMatch
        XCTAssertTrue(vanguard.waitForExistence(timeout: 10),
                      "search should find the off-budget account")
        XCTAssertFalse(chase.exists,
                       "search should hide non-matching accounts")
        XCTAssertFalse(app.staticTexts["All Accounts"].firstMatch.exists)

        clearSearch(in: app, customClearIdentifier: "accounts.searchClear")
        XCTAssertTrue(chase.waitForExistence(timeout: 10),
                      "clearing the search should restore all accounts")

        XCTAssertTrue(app.staticTexts["All Accounts"].firstMatch.exists)
        typeSearchText("zzzz", in: searchField)
        let noResults = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS[c] 'No Results'"))
            .firstMatch
        XCTAssertTrue(noResults.waitForExistence(timeout: 10),
                      "a non-matching search should show the no-results state")
        XCTAssertFalse(chase.exists)

        cancelSearch(in: app, customButtonIdentifier: "accounts.search")
        XCTAssertTrue(chase.waitForExistence(timeout: 10),
                      "cancelling search should restore the full account list")
        XCTAssertTrue(searchControl(in: app, customButtonIdentifier: "accounts.search").waitForExistence(timeout: 10),
                      "cancelling search should restore the toolbar search action")
        XCTAssertFalse(app.textFields["accounts.searchField"].exists,
                       "cancelling search must hide the fallback field")
        XCTAssertFalse(app.searchFields.firstMatch.exists,
                       "cancelling search must hide the native search field")

        tapSearch(in: app, customButtonIdentifier: "accounts.search")
        let reopenedField = activeSearchField(in: app, customFieldIdentifier: "accounts.searchField")
        XCTAssertTrue(reopenedField.waitForExistence(timeout: 10))
        typeSearchText("chase", in: reopenedField)
        XCTAssertTrue(chase.waitForExistence(timeout: 10),
                      "reopening search must focus the field again")
        cancelSearch(in: app, customButtonIdentifier: "accounts.search")
    }
    @MainActor
    func testUniversalSearchFindsAccountAndRemembersSelectedQuery() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()
        app.tabBars.buttons["Budget"].tap()
        let searchField = openUniversalSearch(in: app)
        searchField.typeText("Chase Checking")

        let accountResult = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Chase Checking")
        ).firstMatch
        XCTAssertTrue(accountResult.waitForExistence(timeout: 10))
        accountResult.tap()

        let backToSearch = app.navigationBars.buttons["Universal Search"]
        XCTAssertTrue(backToSearch.waitForExistence(timeout: 10))
        backToSearch.tap()
        dismissUniversalSearch(in: app)

        let reopenedSearchField = openUniversalSearch(in: app)
        XCTAssertTrue(reopenedSearchField.exists)
        XCTAssertTrue(app.buttons["universalSearch.recent.Chase Checking"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testUniversalSearchJumpsToBudgetCategoryAndGroup() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()
        app.tabBars.buttons["Budget"].tap()
        let searchField = openUniversalSearch(in: app)
        searchField.typeText("Pharmacy")

        let categoryResult = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'universalSearch.category.' AND label CONTAINS[c] %@",
                "Pharmacy"
            )
        ).firstMatch
        XCTAssertTrue(categoryResult.waitForExistence(timeout: 10))
        categoryResult.tap()
        XCTAssertTrue(
            app.staticTexts["Pharmacy"].waitForExistence(timeout: 10),
            "selecting a category should dismiss search and reveal its row in Budget"
        )

        let groupSearchField = openUniversalSearch(in: app)
        groupSearchField.typeText("Health & Wellness")

        let groupResult = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'universalSearch.categoryGroup.' AND label CONTAINS[c] %@",
                "Health & Wellness"
            )
        ).firstMatch
        XCTAssertTrue(groupResult.waitForExistence(timeout: 10))
        groupResult.tap()
        XCTAssertTrue(
            app.staticTexts["Health & Wellness"].waitForExistence(timeout: 10),
            "selecting a group should reveal its Budget header"
        )
    }

    @MainActor
    func testUniversalSearchFindsSettingsAndTagRecords() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()
        app.tabBars.buttons["Budget"].tap()
        let searchField = openUniversalSearch(in: app)
        searchField.typeText("Use Calculator Numpad")

        let settingResult = app.buttons[
            "universalSearch.setting.Transactions & Automation:Use Calculator Numpad"
        ]
        XCTAssertTrue(settingResult.waitForExistence(timeout: 10))
        settingResult.tap()
        XCTAssertTrue(
            app.switches["transactionAutomation.useCalculatorKeypad"].waitForExistence(timeout: 10),
            "a nested setting result should open its owning settings screen"
        )

        app.navigationBars.buttons["Universal Search"].tap()
        dismissUniversalSearch(in: app)
        let tagSearchField = openUniversalSearch(in: app)
        tagSearchField.typeText("vacation")

        let tagResult = app.buttons["universalSearch.tag.demo-tag-vacation"]
        XCTAssertTrue(tagResult.waitForExistence(timeout: 10))
        tagResult.tap()
        XCTAssertTrue(
            app.navigationBars["#vacation"].waitForExistence(timeout: 10),
            "a matching tag should open its transaction list"
        )
    }

    @MainActor
    func testUniversalSearchFindsBudgetDisplayOptionsAndScrollsToSetting() {
        let app = XCUIApplication()
        app.launchArguments = ["-loadDemoData"]
        app.launch()

        let searchField = openUniversalSearch(in: app)
        searchField.typeText("Hide Spent Categories")

        let result = app.buttons[
            "universalSearch.budgetDisplayOption.budgetView.hideZeroBudgetCategories"
        ]
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Display Options settings should be searchable")
        result.tap()

        XCTAssertTrue(
            app.navigationBars["Display Options"].waitForExistence(timeout: 10),
            "Selecting a Display Options result should open the Budget options sheet"
        )
        let hideSpent = app.descendants(matching: .any)["budgetView.hideZeroBudgetCategories"]
        XCTAssertTrue(hideSpent.waitForExistence(timeout: 5))
        XCTAssertTrue(hideSpent.isHittable, "Search should scroll the selected option into view")
        app.buttons["budgetView.done"].tap()
        XCTAssertTrue(app.tabBars.buttons["Budget"].waitForExistence(timeout: 5))
    }

}
