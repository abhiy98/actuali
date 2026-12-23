import Foundation
import GRDB
import Testing
@testable import Actuali

@MainActor
struct BudgetDatabaseUniversalSearchTests {
    private func makeDatabase() async throws -> (BudgetDatabase, URL) {
        try await makeTestDatabase(TestSchema.core)
    }

    private func seedSearchData(_ database: BudgetDatabase) async throws {
        try await database.dbQueueForTesting.write { db in
            try db.execute(sql: """
                INSERT INTO accounts (id, name, type, offbudget, closed, sort_order) VALUES
                    ('acct-checking', 'Checking', 'checking', 0, 0, 1),
                    ('acct-closed', 'Closed Visa', 'credit', 0, 1, 2);

                INSERT INTO payees (id, name, transfer_acct, tombstone) VALUES
                    ('payee-coffee', 'Corner Coffee', NULL, 0),
                    ('payee-rent', 'Rent', NULL, 0);
                INSERT INTO payee_mapping (id, targetId) VALUES
                    ('merged-coffee', 'payee-coffee'),
                    ('payee-coffee', 'payee-coffee'),
                    ('payee-rent', 'payee-rent');

                INSERT INTO category_groups (id, name, is_income, sort_order, hidden, tombstone) VALUES
                    ('group-living', 'Living Expenses', 0, 1, 1, 0);
                INSERT INTO categories (id, name, cat_group, sort_order, hidden, tombstone) VALUES
                    ('category-groceries', 'Groceries', 'group-living', 1, 1, 0),
                    ('category-rent', 'Rent', 'group-living', 2, 0, 0);
                INSERT INTO category_mapping (id, transferId) VALUES
                    ('category-groceries', NULL),
                    ('category-rent', NULL);

                INSERT INTO transactions (
                    id, acct, description, category, amount, date, sort_order,
                    isParent, isChild, parent_id, tombstone
                ) VALUES
                    ('coffee-transaction', 'acct-checking', 'merged-coffee', 'category-groceries',
                     -1999, 20261201, 3, 0, 0, NULL, 0),
                    ('rent-transaction', 'acct-checking', 'payee-rent', 'category-rent',
                     -1905, 20261202, 2, 0, 0, NULL, 0),
                    ('split-parent', 'acct-checking', NULL, NULL,
                     -4000, 20261203, 1, 1, 0, NULL, 0),
                    ('split-child', 'acct-checking', 'payee-coffee', 'category-groceries',
                     -4000, 20261203, 0, 0, 1, 'split-parent', 0),
                    ('imported-only', 'acct-checking', NULL, NULL,
                     -2599, 20261204, 4, 0, 0, NULL, 0);
                UPDATE transactions
                SET imported_description = 'COSTCO WHOLESALE #123'
                WHERE id = 'imported-only';
            """)
        }
    }

    @Test func searchFindsClosedAccountsHiddenCategoriesAndGroups() async throws {
        let (database, url) = try await makeDatabase()
        defer { cleanup(url) }
        try await seedSearchData(database)

        let accountResults = try await database.universalSearch("Closed", includeTransactions: false)
        #expect(accountResults.accountCount == 1)
        #expect(accountResults.accounts.first?.id == "acct-closed")
        #expect(accountResults.accounts.first?.closed == true)

        let categoryResults = try await database.universalSearch("Living", includeTransactions: false)
        #expect(categoryResults.categoryGroupCount == 1)
        #expect(categoryResults.categoryGroups.first?.id == "group-living")
        #expect(categoryResults.categoryGroups.first?.hidden == true)
        #expect(categoryResults.categoryCount == 0)
        #expect(categoryResults.categories.isEmpty)

        let categoryNameResults = try await database.universalSearch("Groceries", includeTransactions: false)
        #expect(categoryNameResults.categoryCount == 1)
        #expect(categoryNameResults.categories.first?.id == "category-groceries")
        #expect(categoryNameResults.categories.first?.hidden == true)
    }

    @Test func searchResolvesMergedPayeesAndCountsAmountMatchesAcrossAllPages() async throws {
        let (database, url) = try await makeDatabase()
        defer { cleanup(url) }
        try await seedSearchData(database)

        let payeeResults = try await database.universalSearch("Corner Coffee", limit: 4)
        #expect(payeeResults.payeeCount == 1)
        #expect(payeeResults.payees.first?.id == "payee-coffee")
        #expect(payeeResults.transactions.map(\.id).contains("coffee-transaction"))
        #expect(payeeResults.transactions.map(\.id).contains("split-parent"))
        #expect(payeeResults.transactionCount == 2)

        let amountResults = try await database.universalSearch("19", limit: 1)
        #expect(amountResults.transactionCount == 2)
        #expect(amountResults.transactions.count == 1)

        let importedMerchantResults = try await database.universalSearch("Costco")
        #expect(importedMerchantResults.transactionCount == 1)
        #expect(importedMerchantResults.transactions.first?.id == "imported-only")
        #expect(importedMerchantResults.transactions.first?.importedPayee == "COSTCO WHOLESALE #123")

        let categoriesOnly = try await database.universalSearch(
            "Corner Coffee",
            includeTransactions: false,
            resultKind: .categories
        )
        #expect(categoriesOnly.payeeCount == 0)
        #expect(categoriesOnly.accountCount == 0)
    }

    @Test func payeeFilterIncludesResolvedPayeeOnSplitParentOnly() async throws {
        let (database, url) = try await makeDatabase()
        defer { cleanup(url) }
        try await seedSearchData(database)

        let matches = try await database.fetchTransactions(payeeId: "payee-coffee")
        #expect(Set(matches.map(\.id)) == ["coffee-transaction", "split-parent"])
    }

}
