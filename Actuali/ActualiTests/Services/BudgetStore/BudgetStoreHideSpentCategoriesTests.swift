import Foundation
import Testing
@testable import Actuali

/// The "hide spent categories" toggle must default to off, persist like the
/// other display settings, and hide only categories classified as spent.
/// Unassigned categories and overspent ones stay visible.
@MainActor
struct BudgetStoreHideSpentCategoriesTests {
    private func makeCategories(
        _ values: [(budgeted: Int, spent: Int, available: Int, carryover: Int)]
    ) -> [CategoryBudget] {
        values.enumerated().map { index, amounts in
            CategoryBudget(
                month: "2026-08",
                categoryId: "cat\(index)",
                categoryName: "Category \(index)",
                groupId: "g1",
                groupName: "Everyday",
                groupSortOrder: 0,
                categorySortOrder: Double(index),
                budgeted: amounts.budgeted,
                spent: amounts.spent,
                available: amounts.available,
                carryover: amounts.carryover
            )
        }
    }

    private var visibilityCases: [(budgeted: Int, spent: Int, available: Int, carryover: Int)] {
        [
            (budgeted: 10000, spent: -10000, available: 0, carryover: 0), // Fully spent.
            (budgeted: 0, spent: 0, available: 0, carryover: 0), // Unassigned.
            (budgeted: 10000, spent: 0, available: 0, carryover: -10000), // No current spending.
            (budgeted: 10000, spent: -5000, available: 5000, carryover: 0), // Still has money.
            (budgeted: 10000, spent: -12000, available: -2000, carryover: 0), // Overspent.
            (budgeted: 10000, spent: 0, available: 10000, carryover: 0), // Funded, not spent.
        ]
    }

    @Test func defaultsToFalse() {
        UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories")
        defer { UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories") }

        let store = BudgetStore.previewInstance()
        #expect(store.hideZeroBudgetCategories == false)
    }

    @Test func togglePersistsToUserDefaults() {
        defer { UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories") }

        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = true
        #expect(UserDefaults.standard.bool(forKey: "hideZeroBudgetCategories") == true)
        store.hideZeroBudgetCategories = false
        #expect(UserDefaults.standard.bool(forKey: "hideZeroBudgetCategories") == false)
    }

    @Test func hidesOnlySpentCategoriesWhenEnabled() {
        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = true
        defer { UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories") }

        let visible = store.visibleCategoryBudgets(makeCategories(visibilityCases))

        #expect(visible.map(\.categoryId) == ["cat1", "cat2", "cat3", "cat4", "cat5"])
    }

    @Test func hideSpentUsesDisplayedPrecisionWhenDecimalsAreHidden() {
        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = true
        store.hideDecimalPlaces = false
        defer {
            UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories")
            UserDefaults.standard.removeObject(forKey: "hideDecimalPlaces")
        }
        let categories = makeCategories([
            (budgeted: 10000, spent: -9970, available: 30, carryover: 0),
        ])

        #expect(store.visibleCategoryBudgets(categories).map(\.categoryId) == ["cat0"])

        store.hideDecimalPlaces = true
        #expect(store.visibleCategoryBudgets(categories).isEmpty)
    }

    @Test func showsAllCategoriesWhenDisabled() {
        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = false
        defer { UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories") }

        let visible = store.visibleCategoryBudgets(makeCategories(visibilityCases))

        #expect(visible.count == visibilityCases.count)
    }

    @Test(arguments: [false, true])
    func reorderingIncludesSpentRowsWithoutChangingVisibilityPreferences(showHidden: Bool) {
        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = true
        store.showHiddenCategories = showHidden
        defer {
            UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories")
            UserDefaults.standard.removeObject(forKey: "showHiddenCategories")
        }
        var categories = makeCategories(visibilityCases)
        categories[5].hidden = true

        let reorderRows = store.visibleCategoryBudgets(categories, includeSpent: true)
        let expectedReorderIDs = showHidden
            ? ["cat0", "cat1", "cat2", "cat3", "cat4", "cat5"]
            : ["cat0", "cat1", "cat2", "cat3", "cat4"]
        #expect(reorderRows.map(\.categoryId) == expectedReorderIDs)
        #expect(store.hideZeroBudgetCategories)
        let expectedVisibleIDs = showHidden
            ? ["cat1", "cat2", "cat3", "cat4", "cat5"]
            : ["cat1", "cat2", "cat3", "cat4"]
        #expect(store.visibleCategoryBudgets(categories).map(\.categoryId) == expectedVisibleIDs)
    }

    @Test func showHiddenKeepsHiddenSpentRowsReachableWhenSpentRowsAreHidden() {
        let store = BudgetStore.previewInstance()
        store.hideZeroBudgetCategories = true
        store.showHiddenCategories = true
        defer {
            UserDefaults.standard.removeObject(forKey: "hideZeroBudgetCategories")
            UserDefaults.standard.removeObject(forKey: "showHiddenCategories")
        }
        var categories = makeCategories([
            (budgeted: 10000, spent: -10000, available: 0, carryover: 0),
            (budgeted: 10000, spent: -10000, available: 0, carryover: 0),
        ])
        categories[1].hidden = true

        let visible = store.visibleCategoryBudgets(categories)

        #expect(visible.map(\.categoryId) == ["cat1"])
    }
}
