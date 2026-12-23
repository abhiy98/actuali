import Foundation

struct UniversalSearchAccountHit: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let balance: Int
    let closed: Bool
}

struct UniversalSearchCategoryHit: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let groupId: String
    let groupName: String
    let hidden: Bool
    let groupHidden: Bool
}

struct UniversalSearchCategoryGroupHit: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let hidden: Bool
}

struct UniversalSearchPayeeHit: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isTransfer: Bool
}

struct UniversalSearchTransactionHit: Identifiable, Hashable, Sendable {
    let id: String
    let accountId: String
    let date: Int
    let amount: Int
    let payeeName: String?
    let importedPayee: String?
    let categoryName: String?
}

enum UniversalSearchResultKind: Equatable, Sendable {
    case accounts
    case categories
    case payees
}

struct UniversalSearchResults: Sendable {
    var accounts: [UniversalSearchAccountHit] = []
    var accountCount = 0
    var categories: [UniversalSearchCategoryHit] = []
    var categoryCount = 0
    var categoryGroups: [UniversalSearchCategoryGroupHit] = []
    var categoryGroupCount = 0
    var payees: [UniversalSearchPayeeHit] = []
    var payeeCount = 0
    var transactions: [UniversalSearchTransactionHit] = []
    var transactionCount = 0

    static let empty = UniversalSearchResults()
}


enum UniversalSearchBalance {
    static func category(_ categoryId: String, in month: BudgetMonth?) -> Int? {
        guard let month else { return nil }
        if let expense = month.allCategoryBudgets.first(where: { $0.categoryId == categoryId }) {
            return expense.available
        }
        return month.allIncomeCategories.first(where: { $0.categoryId == categoryId })?.received ?? 0
    }

    static func group(_ groupId: String, name: String, in month: BudgetMonth?) -> Int? {
        guard let month else { return nil }
        let expenses = month.allCategoryBudgets
            .filter { $0.groupId == groupId && !$0.isEffectivelyHidden }
            .reduce(0) { $0 + $1.available }
        // IncomeCategory carries its group name rather than a group ID.
        let income = month.allIncomeCategories
            .filter { $0.groupName == name && !$0.isEffectivelyHidden }
            .reduce(0) { $0 + $1.received }
        return expenses + income
    }
}
