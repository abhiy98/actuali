import Testing
@testable import Actuali

struct UniversalSearchResultsTests {
    private func expense(
        id: String,
        amount: Int,
        hidden: Bool = false,
        groupHidden: Bool = false
    ) -> CategoryBudget {
        CategoryBudget(
            month: "2026-10",
            categoryId: id,
            categoryName: id,
            groupId: "expenses",
            groupName: "Expenses",
            groupSortOrder: 0,
            categorySortOrder: 0,
            budgeted: 0,
            spent: 0,
            available: amount,
            carryover: 0,
            hidden: hidden,
            groupHidden: groupHidden
        )
    }

    @Test func groupBalanceExcludesHiddenExpenseCategories() {
        var month = BudgetMonth(
            month: "2026-10",
            categoryBudgets: [expense(id: "visible", amount: 12_500)]
        )
        month.hiddenCategoryBudgets = [
            expense(id: "hidden", amount: 8_000, hidden: true),
            expense(id: "hidden-group", amount: 4_000, groupHidden: true),
        ]

        #expect(UniversalSearchBalance.group("expenses", name: "Expenses", in: month) == 12_500)
    }

    @Test func incomeBalancesUseReceivedAmountsAndWaitForMonth() {
        var month = BudgetMonth(
            month: "2026-10",
            categoryBudgets: [],
            incomeCategories: [
                IncomeCategory(
                    month: "2026-10", categoryId: "salary", categoryName: "Salary",
                    groupName: "Income", sortOrder: 0, budgeted: 0, received: 72_500
                ),
            ]
        )
        month.hiddenIncomeCategories = [
            IncomeCategory(
                month: "2026-10", categoryId: "old", categoryName: "Old",
                groupName: "Income", sortOrder: 1, budgeted: 0, received: 9_000, hidden: true
            ),
            IncomeCategory(
                month: "2026-10", categoryId: "hidden-group", categoryName: "Hidden group",
                groupName: "Income", sortOrder: 2, budgeted: 0, received: 5_000, groupHidden: true
            ),
        ]

        #expect(UniversalSearchBalance.category("salary", in: month) == 72_500)
        #expect(UniversalSearchBalance.group("income", name: "Income", in: month) == 72_500)
        #expect(UniversalSearchBalance.category("salary", in: nil) == nil)
        #expect(UniversalSearchBalance.group("income", name: "Income", in: nil) == nil)
    }
}
