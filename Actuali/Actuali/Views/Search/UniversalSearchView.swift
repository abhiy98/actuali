import Combine
import SwiftUI

enum UniversalSearchBudgetTarget: Equatable {
    case category(String)
    case group(String)
}

enum UniversalSearchBudgetDisplayTarget: Equatable {
    case screen
    case option(String)
}

@MainActor
final class UniversalSearchRouter: ObservableObject {
    @Published var pendingTab: Int?
    @Published var pendingBudgetTarget: UniversalSearchBudgetTarget?
    @Published var activeBudgetTarget: UniversalSearchBudgetTarget?
    @Published var pendingBudgetDisplayTarget: UniversalSearchBudgetDisplayTarget?
    @Published var activeBudgetDisplayTarget: UniversalSearchBudgetDisplayTarget?

    func navigateToTab(_ tab: Int) {
        pendingTab = tab
    }

    func navigateToBudgetTarget(_ target: UniversalSearchBudgetTarget) {
        pendingBudgetTarget = target
    }

    func navigateToBudgetDisplayOptions(targetID: String) {
        pendingBudgetDisplayTarget = targetID == "screen" ? .screen : .option(targetID)
    }
}

private enum UniversalSearchCategoryResult: Identifiable {
    case group(UniversalSearchCategoryGroupHit)
    case category(UniversalSearchCategoryHit)

    var id: String {
        switch self {
        case .group(let hit): "group:\(hit.id)"
        case .category(let hit): "category:\(hit.id)"
        }
    }
}

private struct UniversalSearchNavigationHit: Identifiable {
    let title: String
    let context: String
    let systemImage: String
    let aliases: [String]
    let tab: Int?
    let destination: AnyView?
    var url: URL? = nil
    var budgetDisplayOptionsTargetID: String? = nil

    var id: String { "\(context):\(title)" }

    func matches(_ query: String) -> Bool {
        ([title, context] + aliases).contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }
}

struct UniversalSearchView: View {
    let onDismiss: () -> Void

    @EnvironmentObject private var budgetStore: BudgetStore
    @EnvironmentObject private var universalSearchRouter: UniversalSearchRouter
    @Environment(\.locale) private var locale
    @StateObject private var historyStore = HistoryStore.shared
    @State private var recentSearchesRevision = 0
    @Binding private var query: String
    @State private var results = UniversalSearchResults.empty
    @State private var categoryMonth: BudgetMonth?
    @State private var isLoading = false
    @State private var editingTransaction: Transaction?
    @State private var isLoadingRecords = false
    @State private var recordsLoadedID: String?
    @State private var smartInboxItems: [SmartInboxItem] = []

    init(query: Binding<String>, onDismiss: @escaping () -> Void) {
        _query = query
        self.onDismiss = onDismiss
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchRequestID: String {
        "\(budgetStore.currentBudgetId ?? ""):\(budgetStore.dataVersion):\(trimmedQuery)"
    }

    private var categoryMonthRequestID: String {
        "\(budgetStore.currentBudgetId ?? ""):\(budgetStore.dataVersion)"
    }

    private var recordsRequestID: String {
        "\(categoryMonthRequestID):\(!trimmedQuery.isEmpty)"
    }

    private var recentSearchesKey: String {
        "universalSearch.recentSearches.\(budgetStore.currentBudgetId ?? "no-budget")"
    }

    private var recentSearches: [String] {
        _ = recentSearchesRevision
        guard let encoded = UserDefaults.standard.string(forKey: recentSearchesKey),
              let data = Data(base64Encoded: encoded),
              let searches = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return searches
    }

    private var categoryResults: [UniversalSearchCategoryResult] {
        let groups = results.categoryGroups.prefix(2).map(UniversalSearchCategoryResult.group)
        let categories = results.categories.prefix(4).map(UniversalSearchCategoryResult.category)
        return groups + categories
    }

    var body: some View {
        List {
            if trimmedQuery.isEmpty {
                recentSearchesSection
            } else if !hasMatches && (isLoading || isLoadingRecords) {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            } else if !hasMatches {
                ContentUnavailableView.search(text: query)
            } else {
                categoriesSection
                accountsSection
                tagsSection
                schedulesSection
                rulesSection
                smartInboxSection
                historySection
                tabsSection
                settingsSection
                payeesSection
                transactionsSection
            }
        }
        .navigationTitle(String(localized: "Universal Search"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done"), action: onDismiss)
            }
        }
        .task(id: categoryMonthRequestID) {
            let budgetId = budgetStore.currentBudgetId
            let version = budgetStore.dataVersion
            let month = await budgetStore.budgetMonth(BudgetMonthMath.currentMonth())
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            categoryMonth = month
        }
        .task(id: recordsRequestID) {
            guard !trimmedQuery.isEmpty else {
                isLoadingRecords = false
                return
            }
            let recordLoadID = categoryMonthRequestID
            guard recordsLoadedID != recordLoadID else {
                isLoadingRecords = false
                return
            }
            let budgetId = budgetStore.currentBudgetId
            let version = budgetStore.dataVersion
            guard let budgetId else {
                smartInboxItems = []
                historyStore.clearLoadedActions()
                recordsLoadedID = recordLoadID
                isLoadingRecords = false
                return
            }

            isLoadingRecords = true
            defer { isLoadingRecords = false }
            smartInboxItems = []
            historyStore.clearLoadedActions()
            if !budgetStore.schedulesLoaded {
                await budgetStore.loadSchedules()
            }
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            await budgetStore.loadRules()
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }

            historyStore.load(budgetID: budgetId)
            let accountIDs = budgetStore.accounts
                .filter { !$0.offBudget && !$0.closed }
                .map(\.id)
            let recentTransactions = accountIDs.isEmpty ? [] : await budgetStore.fetchTransactions(
                accountIds: accountIDs,
                endDate: Transaction.yyyymmdd(from: Date()),
                limit: 500
            )
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            let dismissed = SmartInboxItem.dismissed(in: budgetId)
            smartInboxItems = SmartInboxItem.suggestions(
                transactions: recentTransactions,
                payees: budgetStore.payees,
                categories: budgetStore.categoryGroups
                    .filter { !$0.hidden }
                    .flatMap(\.categories),
                rules: budgetStore.rulesSupported ? budgetStore.rules : nil
            ).filter { !dismissed.contains($0.id) }
            recordsLoadedID = recordLoadID
        }
        .task(id: searchRequestID) {
            let search = trimmedQuery
            guard !search.isEmpty else {
                results = .empty
                isLoading = false
                return
            }
            let budgetId = budgetStore.currentBudgetId
            let version = budgetStore.dataVersion
            results = .empty
            isLoading = true
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            let fetched = await budgetStore.universalSearch(search, limit: 8)
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            results = fetched
            isLoading = false
        }
        .onSubmit(of: .search) {
            saveRecentSearch()
        }
        .sheet(item: $editingTransaction) { transaction in
            AddTransactionView(editing: transaction)
                .environmentObject(budgetStore)
        }
        .accessibilityIdentifier("universalSearch.results")
    }

    private var hasMatches: Bool {
        results.accountCount + results.categoryCount + results.categoryGroupCount
            + results.payeeCount + results.transactionCount > 0
            || !navigationResults.isEmpty
            || !matchingTags.isEmpty
            || !matchingSchedules.isEmpty
            || !matchingRules.isEmpty
            || !matchingSmartInboxItems.isEmpty
            || !matchingHistoryActions.isEmpty
    }

    private var navigationResults: [UniversalSearchNavigationHit] {
        var hits = [
            UniversalSearchNavigationHit(
                title: String(localized: "Budget"), context: String(localized: "Tabs"),
                systemImage: "wallet.bifold", aliases: ["plan", "envelopes", "budget tab"],
                tab: 1, destination: nil
            ),
            UniversalSearchNavigationHit(
                title: String(localized: "Accounts"), context: String(localized: "Tabs"),
                systemImage: "building.columns", aliases: ["account", "bank account", "accounts tab"],
                tab: 0, destination: nil
            ),
            UniversalSearchNavigationHit(
                title: String(localized: "Reports"), context: String(localized: "Tabs"),
                systemImage: "chart.bar.xaxis", aliases: ["report", "charts", "dashboard"],
                tab: 3, destination: nil
            ),
            UniversalSearchNavigationHit(
                title: String(localized: "More"), context: String(localized: "Tabs"),
                systemImage: "ellipsis", aliases: ["settings", "preferences", "more tab"],
                tab: 4, destination: nil
            )
        ]

        let dataItem = SettingsItem(
            title: String(localized: "Connection & Data"),
            systemImage: "server.rack",
            destination: { AnyView(ConnectionDataSettingsView()) }
        )
        hits.append(UniversalSearchNavigationHit(
            title: dataItem.title, context: String(localized: "Data"),
            systemImage: dataItem.systemImage,
            aliases: ["server", "connection", "sync", "backup", "budget file"],
            tab: nil, destination: dataItem.destination()
        ))

        for item in SettingsView.preferencesItems {
            hits.append(UniversalSearchNavigationHit(
                title: item.title, context: String(localized: "Preferences"),
                systemImage: item.systemImage, aliases: [],
                tab: nil, destination: item.destination()
            ))
        }
        for item in SettingsView.manageItems(budgetId: budgetStore.currentBudgetId) {
            hits.append(UniversalSearchNavigationHit(
                title: item.title, context: String(localized: "Manage"),
                systemImage: item.systemImage, aliases: [],
                tab: nil, destination: item.destination()
            ))
        }
        for item in SettingsView.informationItems {
            hits.append(UniversalSearchNavigationHit(
                title: item.title, context: String(localized: "Information"),
                systemImage: item.systemImage, aliases: [],
                tab: nil, destination: item.destination()
            ))
        }
        for item in SettingsView.shortcutItems {
            hits.append(UniversalSearchNavigationHit(
                title: item.title, context: String(localized: "iOS Shortcuts"),
                systemImage: item.systemImage, aliases: ["wallet", "shortcut"],
                tab: nil, destination: nil, url: item.url
            ))
        }
        for item in SettingsView.informationLinkItems {
            hits.append(UniversalSearchNavigationHit(
                title: item.title, context: String(localized: "Information"),
                systemImage: item.systemImage, aliases: [],
                tab: nil, destination: nil, url: item.url
            ))
        }

        let display = AnyView(DisplaySettingsView())
        let privacy = AnyView(PrivacySettingsView())
        let transactions = AnyView(TransactionAutomationSettingsView())
        let notifications = AnyView(NotificationsSettingsView())
        let assistant = AnyView(AIAssistantSettingsView())
        let connection = AnyView(ConnectionDataSettingsView())
        let bankSync = AnyView(BankSyncSetupView())
        let appleWallet = AnyView(AppleWalletSyncView())
        let simpleFIN = AnyView(SimpleFINSyncView())
        let enableBanking = AnyView(EnableBankingSyncView())
        let customHeaders = AnyView(CustomHeadersEditor(headers: $budgetStore.customHeaders))
        let clientCertificate = AnyView(ClientCertificateSettingsView(budgetStore: budgetStore))
        let backups = AnyView(BackupListView())
        let payeeLocations = AnyView(PayeeLocationsView())
        let payeeCleanup = AnyView(PayeeCleanupView().id(budgetStore.currentBudgetId ?? ""))
        let cardAccountMappings = AnyView(CardAccountMappingsView())
        let creditCardSettings = AnyView(CreditCardsSettingsView())
        let categoryFunding = AnyView(CategoryFundingAutomationView())
        let billsRecurring = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .all))
        let billsCardBills = AnyView(BillsCalendarView(tabMode: .cardBills, activeFilter: .all))
        let billsUpcoming = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .upcoming))
        let billsOverdue = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .overdue))
        let billsPaid = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .paid))
        let billsOnBudget = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .all, accountFilter: .onBudget))
        let billsOffBudget = AnyView(BillsCalendarView(tabMode: .recurring, activeFilter: .all, accountFilter: .offBudget))

        let budgetDisplayOptionHits: [UniversalSearchNavigationHit] = [
            .init(title: String(localized: "Display Options"), context: String(localized: "Budget"),
                  systemImage: "slider.horizontal.3",
                  aliases: ["budget display", "presentation", "category display", "category status colors"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "screen"),
            .init(title: String(localized: "Style"), context: String(localized: "Display Options"),
                  systemImage: "paintbrush", aliases: ["budget style", "layout"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.style"),
            .init(title: String(localized: "Clean"), context: String(localized: "Display Options"),
                  systemImage: "rectangle", aliases: ["clean style", "clean layout"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.style"),
            .init(title: String(localized: "Compact"), context: String(localized: "Display Options"),
                  systemImage: "rectangle.compress.vertical", aliases: ["compact style", "compact layout"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.style"),
            .init(title: String(localized: "Show Overview"), context: String(localized: "Display Options"),
                  systemImage: "rectangle.topthird.inset.filled", aliases: ["budget summary", "top summary"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showOverview"),
            .init(title: String(localized: "Show Budgeted"), context: String(localized: "Display Options"),
                  systemImage: "banknote", aliases: ["budgeted amounts", "budgeted column"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showBudgetedAmounts"),
            .init(title: String(localized: "Show Spent Column"), context: String(localized: "Display Options"),
                  systemImage: "tablecells.badge.ellipsis", aliases: ["show spent", "spent amounts", "spent column"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showCompactSpentColumn"),
            .init(title: String(localized: "Group Totals"), context: String(localized: "Display Options"),
                  systemImage: "sum", aliases: ["group balance", "totals"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showGroupTotals"),
            .init(title: String(localized: "Status Filters"), context: String(localized: "Display Options"),
                  systemImage: "line.3.horizontal.decrease.circle", aliases: ["category filters", "filter strip"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showBudgetCheckInStrip"),
            .init(title: String(localized: "Hide Spent Categories"), context: String(localized: "Display Options"),
                  systemImage: "line.3.horizontal.decrease",
                  aliases: ["hide spent", "hide zero budget categories", "hide fully spent"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.hideZeroBudgetCategories"),
            .init(title: String(localized: "Category Status Dots"), context: String(localized: "Display Options"),
                  systemImage: "circle.fill", aliases: ["status dots", "category dots"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showCategoryStatusDots"),
            .init(title: String(localized: "Budget Progress Bars"), context: String(localized: "Display Options"),
                  systemImage: "chart.bar.fill", aliases: ["progress bars", "budget bars"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showBudgetProgressBars"),
            .init(title: String(localized: "Inverse Progress Bars"), context: String(localized: "Display Options"),
                  systemImage: "arrow.left.arrow.right", aliases: ["reverse progress bars", "inverse bars"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showInverseBudgetProgressBars"),
            .init(title: String(localized: "Overspent Badge"), context: String(localized: "Display Options"),
                  systemImage: "exclamationmark.circle", aliases: ["overspending badge", "overspent count"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showOverspentBadge"),
            .init(title: String(localized: "Balance Pills"), context: String(localized: "Display Options"),
                  systemImage: "capsule", aliases: ["category balances", "balance capsules"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showBalancePills"),
            .init(title: String(localized: "Goal Icons"), context: String(localized: "Display Options"),
                  systemImage: "target", aliases: ["budget goals", "goal indicators"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.showGoalIcons"),
            .init(title: String(localized: "Hide Income Group"), context: String(localized: "Display Options"),
                  systemImage: "eye.slash", aliases: ["hide income", "income categories visibility"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "budgetView.hideIncomeGroup"),
            .init(title: String(localized: "Category Status Colors"), context: String(localized: "Display Options"),
                  systemImage: "paintpalette", aliases: ["status color", "category colors", "progress colors"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "categoryStatusColorPicker.unassigned"),
            .init(title: String(localized: "Reset to Default"), context: String(localized: "Category Status Colors"),
                  systemImage: "arrow.counterclockwise", aliases: ["reset status color", "default color"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "categoryStatusColorReset.unassigned"),
            .init(title: String(localized: "Color picker information"), context: String(localized: "Category Status Colors"),
                  systemImage: "info.circle", aliases: ["status color help", "color explanation"],
                  tab: nil, destination: nil, budgetDisplayOptionsTargetID: "categoryStatusColorPickerInfo")
        ]
        hits.append(contentsOf: budgetDisplayOptionHits)

        for state in CategoryProgressState.allCases {
            let statusName = state.statusText(locale: locale, bundle: .main)
            hits.append(UniversalSearchNavigationHit(
                title: statusName,
                context: String(localized: "Category Status Colors"),
                systemImage: "circle.fill",
                aliases: ["\(statusName) color", "\(statusName) status color"],
                tab: nil,
                destination: nil,
                budgetDisplayOptionsTargetID: "categoryStatusColorPicker.\(state.rawValue)"
            ))
        }

        hits += [
            .init(title: String(localized: "Currency"), context: String(localized: "Display"),
                  systemImage: "dollarsign.circle", aliases: ["money", "currency code", "dollar"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Number Formatting"), context: String(localized: "Display"),
                  systemImage: "textformat.123", aliases: ["number format", "decimal", "separator"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Symbol Only"), context: String(localized: "Display"),
                  systemImage: "dollarsign", aliases: ["currency symbol"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Appearance"), context: String(localized: "Display"),
                  systemImage: "paintbrush", aliases: ["theme", "dark mode", "light mode", "accent color"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Show Account Icons"), context: String(localized: "Display"),
                  systemImage: "building.columns", aliases: ["account icon"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Side Margins"), context: String(localized: "Display"),
                  systemImage: "rectangle.inset.filled", aliases: ["spacing", "screen margins"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Report Month Start"), context: String(localized: "Display"),
                  systemImage: "calendar", aliases: ["fiscal month", "reporting month"],
                  tab: nil, destination: AnyView(MonthStartSettingsView())),
            .init(title: String(localized: "Start Page"), context: String(localized: "Display"),
                  systemImage: "house", aliases: ["default tab", "launch screen"],
                  tab: nil, destination: display),
            .init(title: String(localized: "Default Dashboard"), context: String(localized: "Display"),
                  systemImage: "rectangle.3.group", aliases: ["default report"],
                  tab: nil, destination: display),

            .init(title: String(localized: "Hide Balances"), context: String(localized: "Privacy"),
                  systemImage: "eye.slash", aliases: ["mask amounts", "hide amounts"],
                  tab: nil, destination: privacy),
            .init(title: String(localized: "Shake to Toggle Balances"), context: String(localized: "Privacy"),
                  systemImage: "iphone.gen3", aliases: ["shake", "balance visibility"],
                  tab: nil, destination: privacy),
            .init(title: String(localized: "Hide Decimal Places"), context: String(localized: "Privacy"),
                  systemImage: "number", aliases: ["round amounts", "whole numbers"],
                  tab: nil, destination: privacy),

            .init(title: String(localized: "Default Account"), context: String(localized: "Transactions & Automation"),
                  systemImage: "building.columns", aliases: ["new transaction account"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Conventional Amount Entry"), context: String(localized: "Transactions & Automation"),
                  systemImage: "keyboard", aliases: ["amount input", "cents entry"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Use Calculator Numpad"), context: String(localized: "Transactions & Automation"),
                  systemImage: "calculator", aliases: ["calculator keypad", "numeric keypad"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "View Transactions As"), context: String(localized: "Transactions & Automation"),
                  systemImage: "list.bullet", aliases: ["transaction display", "register view"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Uncategorized Action"), context: String(localized: "Transactions & Automation"),
                  systemImage: "questionmark.circle", aliases: ["uncategorized transactions"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Category from Payee History"), context: String(localized: "Transactions & Automation"),
                  systemImage: "clock.arrow.circlepath", aliases: ["automatic category", "payee history"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Show Balance Impact"), context: String(localized: "Transactions & Automation"),
                  systemImage: "chart.line.uptrend.xyaxis", aliases: ["balance impact"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Record Payee Locations"), context: String(localized: "Transactions & Automation"),
                  systemImage: "location", aliases: ["merchant location"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Payee Locations"), context: String(localized: "Transactions & Automation"),
                  systemImage: "map", aliases: ["home location", "merchant location"],
                  tab: nil, destination: payeeLocations),
            .init(title: String(localized: "Payee Cleanup"), context: String(localized: "Transactions & Automation"),
                  systemImage: "wand.and.stars", aliases: ["clean up payees", "rename payees"],
                  tab: nil, destination: payeeCleanup),
            .init(title: String(localized: "Card & Account Mappings"), context: String(localized: "Transactions & Automation"),
                  systemImage: "creditcard", aliases: ["wallet mapping", "apple wallet"],
                  tab: nil, destination: cardAccountMappings),
            .init(title: String(localized: "Credit Cards & Billing Cycles"), context: String(localized: "Transactions & Automation"),
                  systemImage: "creditcard", aliases: ["credit card settings", "billing cycle"],
                  tab: nil, destination: creditCardSettings),
            .init(title: String(localized: "Category Funding Settings"), context: String(localized: "Transactions & Automation"),
                  systemImage: "arrow.left.arrow.right", aliases: ["category funding", "fund category"],
                  tab: nil, destination: categoryFunding),
            .init(title: String(localized: "Budget Goal Templates"), context: String(localized: "Transactions & Automation"),
                  systemImage: "square.grid.3x3", aliases: ["goal templates", "template goals"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "Automations Editor"), context: String(localized: "Transactions & Automation"),
                  systemImage: "slider.horizontal.3", aliases: ["automation rules"],
                  tab: nil, destination: transactions),
            .init(title: String(localized: "New Transaction Alerts"), context: String(localized: "Notifications"),
                  systemImage: "bell", aliases: ["transaction alert", "new transaction notification"],
                  tab: nil, destination: notifications),
            .init(title: String(localized: "Include Off-Budget Accounts"), context: String(localized: "Notifications"),
                  systemImage: "building.columns", aliases: ["off budget notifications"],
                  tab: nil, destination: notifications),
            .init(title: String(localized: "Credit Card Due Reminders"), context: String(localized: "Notifications"),
                  systemImage: "calendar.badge.clock", aliases: ["credit card payment reminder"],
                  tab: nil, destination: notifications),
            .init(title: String(localized: "Shortcut Transaction Confirmation"), context: String(localized: "Notifications"),
                  systemImage: "checkmark.circle", aliases: ["shortcut notification"],
                  tab: nil, destination: notifications),
            .init(title: String(localized: "App Icon Badge"), context: String(localized: "Notifications"),
                  systemImage: "app.badge", aliases: ["badge count", "uncategorized badge"],
                  tab: nil, destination: notifications),

            .init(title: String(localized: "Provider"), context: String(localized: "AI Assistant"),
                  systemImage: "server.rack", aliases: ["ai provider", "openai", "ollama"],
                  tab: nil, destination: assistant),
            .init(title: String(localized: "API Key"), context: String(localized: "AI Assistant"),
                  systemImage: "key", aliases: ["token", "secret key"],
                  tab: nil, destination: assistant),
            .init(title: String(localized: "Model"), context: String(localized: "AI Assistant"),
                  systemImage: "cpu", aliases: ["ai model", "language model"],
                  tab: nil, destination: assistant),
            .init(title: String(localized: "Server URL"), context: String(localized: "Connection & Data"),
                  systemImage: "link", aliases: ["server address", "endpoint"],
                  tab: nil, destination: connection),
            .init(title: String(localized: "Sync"), context: String(localized: "Connection & Data"),
                  systemImage: "arrow.triangle.2.circlepath", aliases: ["synchronization"],
                  tab: nil, destination: connection),
            .init(title: String(localized: "Budget type"), context: String(localized: "Connection & Data"),
                  systemImage: "square.grid.2x2", aliases: ["envelope budgeting", "tracking budget"],
                  tab: nil, destination: connection),
            .init(title: String(localized: "Custom HTTP headers"), context: String(localized: "Connection & Data"),
                  systemImage: "list.bullet.rectangle", aliases: ["headers", "authentication"],
                  tab: nil, destination: customHeaders),
            .init(title: String(localized: "Client certificate"), context: String(localized: "Connection & Data"),
                  systemImage: "checkmark.seal", aliases: ["certificate", "mtls"],
                  tab: nil, destination: clientCertificate),

            .init(title: String(localized: "Recurring"), context: String(localized: "Bills & Calendar"),
                  systemImage: "repeat", aliases: ["schedules", "recurring bills"],
                  tab: nil, destination: billsRecurring),
            .init(title: String(localized: "Card Bills"), context: String(localized: "Bills & Calendar"),
                  systemImage: "creditcard", aliases: ["credit card bills", "statement due"],
                  tab: nil, destination: billsCardBills),
            .init(title: String(localized: "Upcoming"), context: String(localized: "Bills & Calendar"),
                  systemImage: "calendar", aliases: ["due soon", "upcoming bills"],
                  tab: nil, destination: billsUpcoming),
            .init(title: String(localized: "Overdue"), context: String(localized: "Bills & Calendar"),
                  systemImage: "exclamationmark.circle", aliases: ["late bills", "past due"],
                  tab: nil, destination: billsOverdue),
            .init(title: String(localized: "Paid"), context: String(localized: "Bills & Calendar"),
                  systemImage: "checkmark.circle", aliases: ["cleared bills", "paid bills"],
                  tab: nil, destination: billsPaid),
            .init(title: String(localized: "On Budget"), context: String(localized: "Bills & Calendar"),
                  systemImage: "wallet.bifold", aliases: ["budget accounts"],
                  tab: nil, destination: billsOnBudget),
            .init(title: String(localized: "Off Budget"), context: String(localized: "Bills & Calendar"),
                  systemImage: "building.columns", aliases: ["tracking accounts"],
                  tab: nil, destination: billsOffBudget),

            .init(title: String(localized: "Apple Wallet"), context: String(localized: "Bank Sync"),
                  systemImage: "wallet.pass", aliases: ["financekit", "wallet sync"],
                  tab: nil, destination: appleWallet),
            .init(title: String(localized: "SimpleFIN"), context: String(localized: "Bank Sync"),
                  systemImage: "building.columns", aliases: ["bank connection", "setup token"],
                  tab: nil, destination: simpleFIN),
            .init(title: String(localized: "Enable Banking"), context: String(localized: "Bank Sync"),
                  systemImage: "building.columns.fill", aliases: ["bank connection"],
                  tab: nil, destination: enableBanking),
            .init(title: String(localized: "Approve Before Importing"), context: String(localized: "Bank Sync"),
                  systemImage: "checkmark.shield", aliases: ["review bank imports", "staged imports"],
                  tab: nil, destination: bankSync),
            .init(title: String(localized: "Frequency"), context: String(localized: "Bank Sync"),
                  systemImage: "clock", aliases: ["automatic sync interval", "sync frequency"],
                  tab: nil, destination: bankSync),
            .init(title: String(localized: "Automatic Syncing"), context: String(localized: "Bank Sync"),
                  systemImage: "arrow.triangle.2.circlepath", aliases: ["automatic bank sync"],
                  tab: nil, destination: bankSync),
            .init(title: String(localized: "Import Start Date"), context: String(localized: "Bank Sync"),
                  systemImage: "calendar", aliases: ["import transactions since", "bank history start"],
                  tab: nil, destination: bankSync),

            .init(title: String(localized: "Fallback Server URL"), context: String(localized: "Connection & Data"),
                  systemImage: "link", aliases: ["secondary server", "backup server"],
                  tab: nil, destination: connection),
            .init(title: String(localized: "Backups"), context: String(localized: "Connection & Data"),
                  systemImage: "externaldrive", aliases: ["backup history", "restore", "export backup"],
                  tab: nil, destination: backups),
            .init(title: String(localized: "Features"), context: String(localized: "AI Assistant"),
                  systemImage: "sparkles", aliases: ["ai features", "data access", "consent"],
                  tab: nil, destination: assistant),
            .init(title: String(localized: "Open Settings to Allow Notifications"), context: String(localized: "Notifications"),
                  systemImage: "bell.badge", aliases: ["notification permission", "allow alerts"],
                  tab: nil, destination: notifications)
        ]

        if WalletImportView.isSupported {
            hits.append(UniversalSearchNavigationHit(
                title: String(localized: "Import Wallet Transactions"),
                context: String(localized: "Transactions & Automation"),
                systemImage: "square.and.arrow.down",
                aliases: ["apple card", "apple cash"],
                tab: nil,
                destination: AnyView(WalletImportView().environmentObject(budgetStore))
            ))
        }

        return hits.filter { $0.matches(trimmedQuery) }
    }

    private var tabsResults: [UniversalSearchNavigationHit] {
        navigationResults.filter { $0.tab != nil }
    }

    private var settingsResults: [UniversalSearchNavigationHit] {
        navigationResults.filter { $0.tab == nil }
    }

    private var matchingTags: [Tag] {
        guard !trimmedQuery.isEmpty else { return [] }
        return budgetStore.tags.filter { tag in
            !tag.tombstone &&
                (tag.displayName.localizedCaseInsensitiveContains(trimmedQuery)
                    || (tag.description?.localizedCaseInsensitiveContains(trimmedQuery) ?? false))
        }
    }

    private var matchingSchedules: [ScheduleSummary] {
        guard !trimmedQuery.isEmpty else { return [] }
        let payeeNames = Dictionary(
            budgetStore.payees.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        let accountNames = Dictionary(
            budgetStore.accounts.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        let categoryNames = Dictionary(
            budgetStore.categoryGroups.flatMap(\.categories).map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        return budgetStore.schedules.filter { schedule in
            let payeeName = schedule.payeeId.flatMap { payeeNames[$0] }
            let accountName = schedule.accountId.flatMap { accountNames[$0] }
            let categoryName = schedule.categoryId.flatMap { categoryNames[$0] }
            let searchable = [
                schedule.name, payeeName, accountName, categoryName,
                schedule.completed ? String(localized: "Completed") : nil,
                schedule.isRecurring ? "recurring" : "one-time",
                schedule.postsTransaction ? "auto post" : "manual"
            ].compactMap { $0 }
            return searchable.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
        }
    }

    private var matchingRules: [Rule] {
        guard !trimmedQuery.isEmpty else { return [] }
        let summary = budgetStore.ruleSummary
        return budgetStore.rules.filter {
            summary.searchText($0, locale: locale).localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var matchingSmartInboxItems: [SmartInboxItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        return smartInboxItems.filter { item in
            let transaction = item.transaction
            let accountName = budgetStore.accounts.first { $0.id == transaction.accountId }?.name
            let categoryName = transaction.categoryId.flatMap { id in
                budgetStore.categoryGroups.lazy.flatMap(\.categories).first { $0.id == id }?.name
            }
            var terms = [
                transaction.payeeName, transaction.importedPayee, UniversalSearchText.visibleNotes(transaction.notes),
                categoryName, accountName
            ].compactMap { $0 }
            switch item.suggestion {
            case .category(let category), .rule(let category):
                terms.append(category.name)
            case .payee(let payee):
                terms.append(payee.name)
            case .duplicate(let other), .priceRise(let other):
                terms.append(contentsOf: [
                    other.payeeName, other.importedPayee, UniversalSearchText.visibleNotes(other.notes),
                    other.categoryId.flatMap { id in
                        budgetStore.categoryGroups.lazy.flatMap(\.categories).first { $0.id == id }?.name
                    }
                ].compactMap { $0 })
            }
            return terms.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
        }
    }

    private var matchingHistoryActions: [HistoryAction] {
        guard !trimmedQuery.isEmpty else { return [] }
        return historyStore.actions.filter { action in
            let snapshots = action.before + action.after
            let transactionTerms = snapshots.flatMap { transaction -> [String] in
                [
                    transaction.payeeName, transaction.importedPayee,
                    UniversalSearchText.visibleNotes(transaction.notes), transaction.categoryName,
                    budgetStore.accounts.first { $0.id == transaction.accountId }?.name
                ].compactMap { $0 }
            }
            return ([action.title, action.detail] + transactionTerms).contains {
                $0.localizedCaseInsensitiveContains(trimmedQuery)
            }
        }
    }

    private func smartInboxTitle(_ item: SmartInboxItem) -> String {
        let payee = item.transaction.payeeName ?? item.transaction.importedPayee ?? String(localized: "No payee")
        switch item.suggestion {
        case .category(let category), .rule(let category):
            return "\(payee) · \(category.name)"
        case .payee(let match):
            return "\(item.transaction.importedPayee ?? payee) · \(match.name)"
        case .duplicate:
            return "\(String(localized: "Possible duplicate")) · \(payee)"
        case .priceRise:
            return "\(String(localized: "Scheduled payment increased")) · \(payee)"
        }
    }

    private func smartInboxSubtitle(_ item: SmartInboxItem) -> String {
        let categoryName = item.transaction.categoryName
        let accountName = budgetStore.accounts.first { $0.id == item.transaction.accountId }?.name
        return [categoryName, accountName].compactMap { $0 }.joined(separator: " · ")
    }

    private func scheduleTitle(_ schedule: ScheduleSummary) -> String {
        if let name = schedule.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let payeeId = schedule.payeeId,
           let payee = budgetStore.payees.first(where: { $0.id == payeeId }) {
            return payee.name
        }
        if let accountId = schedule.accountId,
           let account = budgetStore.accounts.first(where: { $0.id == accountId }) {
            return account.name
        }
        return String(localized: "Scheduled Transactions")
    }

    private func scheduleSubtitle(_ schedule: ScheduleSummary) -> String {
        let payee = schedule.payeeId.flatMap { id in budgetStore.payees.first { $0.id == id }?.name }
        let account = schedule.accountId.flatMap { id in budgetStore.accounts.first { $0.id == id }?.name }
        return [payee, account].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var tabsSection: some View {
        if !tabsResults.isEmpty {
            Section(String(localized: "Tabs")) {
                ForEach(tabsResults) { hit in
                    Button {
                        saveRecentSearch()
                        if let tab = hit.tab {
                            universalSearchRouter.navigateToTab(tab)
                        }
                    } label: {
                        Label(hit.title, systemImage: hit.systemImage)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("universalSearch.tab.\(hit.tab ?? -1)")
                }
            }
        }
    }

    @ViewBuilder
    private var settingsSection: some View {
        if !settingsResults.isEmpty {
            Section(String(localized: "Settings")) {
                ForEach(settingsResults) { hit in
                    if let url = hit.url {
                        Link(destination: url) {
                            navigationResultLabel(hit)
                        }
                        .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    } else if let targetID = hit.budgetDisplayOptionsTargetID {
                        Button {
                            saveRecentSearch()
                            universalSearchRouter.navigateToBudgetDisplayOptions(targetID: targetID)
                        } label: {
                            navigationResultLabel(hit)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("universalSearch.budgetDisplayOption.\(targetID)")
                    } else {
                        NavigationLink {
                            if let destination = hit.destination {
                                destination
                            } else {
                                ContentUnavailableView.search(text: trimmedQuery)
                            }
                        } label: {
                            navigationResultLabel(hit)
                        }
                        .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    }
                }
            }
        }
    }

    private func navigationResultLabel(_ hit: UniversalSearchNavigationHit) -> some View {
        HStack {
            Label(hit.title, systemImage: hit.systemImage)
            Spacer()
            Text(hit.context)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var tagsSection: some View {
        if !matchingTags.isEmpty {
            Section(String(localized: "Tags")) {
                ForEach(matchingTags) { tag in
                    NavigationLink {
                        TagTransactionsView(tag: tag)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tag.displayName)
                            if let description = tag.description, !description.isEmpty {
                                Text(description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if tag.hidden {
                                Text(String(localized: "Hidden"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.tag.\(tag.id)")
                }
            }
        }
    }

    @ViewBuilder
    private var schedulesSection: some View {
        if !matchingSchedules.isEmpty {
            Section(String(localized: "Scheduled Transactions")) {
                ForEach(matchingSchedules) { schedule in
                    NavigationLink {
                        ScheduleEditView(editing: schedule, budgetStore: budgetStore)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(scheduleTitle(schedule))
                            if !scheduleSubtitle(schedule).isEmpty {
                                Text(scheduleSubtitle(schedule))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.schedule.\(schedule.id)")
                }
            }
        }
    }

    @ViewBuilder
    private var smartInboxSection: some View {
        if !matchingSmartInboxItems.isEmpty, let budgetId = budgetStore.currentBudgetId {
            Section(String(localized: "Smart Inbox")) {
                ForEach(matchingSmartInboxItems) { item in
                    NavigationLink {
                        SmartInboxView(budgetId: budgetId, selectedItemID: item.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(smartInboxTitle(item))
                            let subtitle = smartInboxSubtitle(item)
                            if !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.smartInbox.\(item.id)")
                }
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !matchingHistoryActions.isEmpty {
            Section(String(localized: "History")) {
                ForEach(matchingHistoryActions) { action in
                    NavigationLink {
                        HistoryView(selectedActionID: action.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(action.title)
                            Text(action.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.history.\(action.id)")
                }
            }
        }
    }

    @ViewBuilder
    private var rulesSection: some View {
        if !matchingRules.isEmpty {
            Section(String(localized: "Rules")) {
                ForEach(matchingRules) { rule in
                    NavigationLink {
                        RuleEditorView(rule: rule)
                    } label: {
                        Text(budgetStore.ruleSummary.searchText(rule, locale: locale))
                            .lineLimit(2)
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.rule.\(rule.id)")
                }
            }
        }
    }


    @ViewBuilder
    private var recentSearchesSection: some View {
        if recentSearches.isEmpty {
            ContentUnavailableView(
                "Search your budget",
                systemImage: "magnifyingglass",
                description: Text("Search everything")
            )
            .listRowSeparator(.hidden)
        } else {
            Section(String(localized: "Recent Searches")) {
                ForEach(recentSearches, id: \.self) { search in
                    Button {
                        query = search
                    } label: {
                        Label(search, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.primary)
                    }
                    .accessibilityIdentifier("universalSearch.recent.\(search)")
                }
            }
        }
    }

    @ViewBuilder
    private var accountsSection: some View {
        if !results.accounts.isEmpty {
            Section(String(localized: "Accounts")) {
                ForEach(results.accounts) { hit in
                    UniversalSearchAccountRow(hit: hit, onSelect: saveRecentSearch)
                }
                if results.accountCount > results.accounts.count {
                    NavigationLink {
                        UniversalSearchAllResultsView(kind: .accounts, query: trimmedQuery, onSelect: saveRecentSearch)
                    } label: {
                        showAllLabel(results.accountCount)
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.showAll.accounts")
                }
            }
        }
    }

    @ViewBuilder
    private var categoriesSection: some View {
        if !categoryResults.isEmpty {
            Section(String(localized: "Categories & Groups")) {
                ForEach(categoryResults) { result in
                    switch result {
                    case .group(let hit):
                        UniversalSearchCategoryGroupRow(
                            hit: hit,
                            balance: UniversalSearchBalance.group(hit.id, name: hit.name, in: categoryMonth),
                            onSelect: selectBudgetSearchResult
                        )
                    case .category(let hit):
                        UniversalSearchCategoryRow(
                            hit: hit,
                            balance: UniversalSearchBalance.category(hit.id, in: categoryMonth),
                            onSelect: selectBudgetSearchResult
                        )
                    }
                }
                let total = results.categoryCount + results.categoryGroupCount
                if total > categoryResults.count {
                    NavigationLink {
                        UniversalSearchAllResultsView(
                            kind: .categories,
                            query: trimmedQuery,
                            onSelect: selectBudgetSearchResult
                        )
                    } label: {
                        showAllLabel(total)
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.showAll.categories")
                }
            }
        }
    }

    @ViewBuilder
    private var payeesSection: some View {
        if !results.payees.isEmpty {
            Section(String(localized: "Payees")) {
                ForEach(results.payees) { hit in
                    UniversalSearchPayeeRow(hit: hit, onSelect: saveRecentSearch)
                }
                if results.payeeCount > results.payees.count {
                    NavigationLink {
                        UniversalSearchAllResultsView(kind: .payees, query: trimmedQuery, onSelect: saveRecentSearch)
                    } label: {
                        showAllLabel(results.payeeCount)
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.showAll.payees")
                }
            }
        }
    }

    @ViewBuilder
    private var transactionsSection: some View {
        if !results.transactions.isEmpty {
            Section(String(localized: "Transactions")) {
                ForEach(results.transactions) { hit in
                    Button {
                        saveRecentSearch()
                        Task {
                            editingTransaction = await budgetStore.transaction(withId: hit.id)
                        }
                    } label: {
                        UniversalSearchTransactionLabel(hit: hit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("universalSearch.transaction.\(hit.id)")
                }
                if results.transactionCount > results.transactions.count {
                    NavigationLink {
                        TransactionsListView(initialSearchText: trimmedQuery)
                    } label: {
                        showAllLabel(results.transactionCount)
                    }
                    .simultaneousGesture(TapGesture().onEnded(saveRecentSearch))
                    .accessibilityIdentifier("universalSearch.showAll.transactions")
                }
            }
        }
    }

    private func showAllLabel(_ count: Int) -> some View {
        Label(
            String.localizedStringWithFormat(String(localized: "Show All (%ld)"), Int64(count)),
            systemImage: "arrow.right"
        )
    }

    private func selectBudgetSearchResult() {
        saveRecentSearch()
        query = ""
    }

    private func saveRecentSearch() {
        let search = trimmedQuery
        guard !search.isEmpty else { return }
        var searches = recentSearches.filter {
            $0.localizedCaseInsensitiveCompare(search) != .orderedSame
        }
        searches.insert(search, at: 0)
        guard let data = try? JSONEncoder().encode(Array(searches.prefix(8))) else { return }
        UserDefaults.standard.set(data.base64EncodedString(), forKey: recentSearchesKey)
        recentSearchesRevision += 1
    }
}

private struct UniversalSearchAccountRow: View {
    @EnvironmentObject private var budgetStore: BudgetStore
    let hit: UniversalSearchAccountHit
    let onSelect: () -> Void

    var body: some View {
        NavigationLink {
            if let account = budgetStore.accounts.first(where: { $0.id == hit.id }) {
                AccountDetailView(account: account)
            } else {
                ContentUnavailableView(
                    "Account Unavailable",
                    systemImage: "building.columns",
                    description: Text("Pick another account from the list.")
                )
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.name)
                    if hit.closed {
                        Text("Closed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(budgetStore.displayBalance(hit.balance))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .simultaneousGesture(TapGesture().onEnded(onSelect))
        .accessibilityIdentifier("universalSearch.account.\(hit.id)")
    }
}

private struct UniversalSearchCategoryRow: View {
    let hit: UniversalSearchCategoryHit
    let balance: Int?
    let onSelect: () -> Void
    @EnvironmentObject private var budgetStore: BudgetStore
    @EnvironmentObject private var router: UniversalSearchRouter

    var body: some View {
        Button {
            onSelect()
            router.navigateToBudgetTarget(.category(hit.id))
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.name)
                    HStack(spacing: 5) {
                        Text(hit.groupName)
                        if hit.hidden || hit.groupHidden {
                            Text("·")
                            Text("Hidden")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if let balance {
                    Text(budgetStore.displayBalance(balance))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("universalSearch.category.\(hit.id)")
    }
}

private struct UniversalSearchCategoryGroupRow: View {
    let hit: UniversalSearchCategoryGroupHit
    let balance: Int?
    let onSelect: () -> Void
    @EnvironmentObject private var budgetStore: BudgetStore
    @EnvironmentObject private var router: UniversalSearchRouter

    var body: some View {
        Button {
            onSelect()
            router.navigateToBudgetTarget(.group(hit.id))
        } label: {
            HStack {
                Label(hit.name, systemImage: "folder")
                if hit.hidden {
                    Text("Hidden")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let balance {
                    Text(budgetStore.displayBalance(balance))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("universalSearch.categoryGroup.\(hit.id)")
    }
}

private struct UniversalSearchPayeeRow: View {
    let hit: UniversalSearchPayeeHit
    let onSelect: () -> Void

    var body: some View {
        NavigationLink {
            TransactionsListView(payeeId: hit.id, payeeName: hit.name)
        } label: {
            Label(hit.name, systemImage: hit.isTransfer ? "arrow.left.arrow.right" : "person")
        }
        .simultaneousGesture(TapGesture().onEnded(onSelect))
        .accessibilityIdentifier("universalSearch.payee.\(hit.id)")
    }
}

private struct UniversalSearchTransactionLabel: View {
    @EnvironmentObject private var budgetStore: BudgetStore
    let hit: UniversalSearchTransactionHit

    private var displayedPayeeName: String {
        let candidates = [hit.payeeName, hit.importedPayee]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return candidates.first(where: { !$0.isEmpty }) ?? String(localized: "No payee")
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(displayedPayeeName)
                    .foregroundStyle(.primary)
                HStack(spacing: 5) {
                    if let categoryName = hit.categoryName {
                        Text(categoryName)
                        Text("·")
                    }
                    Text(Transaction.formattedDate(from: hit.date))
                    if let account = budgetStore.accounts.first(where: { $0.id == hit.accountId }) {
                        Text("·")
                        Text(account.name)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(budgetStore.displayBalance(hit.amount))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
    }
}

private struct UniversalSearchAllResultsView: View {
    @EnvironmentObject private var budgetStore: BudgetStore
    let kind: UniversalSearchResultKind
    let query: String
    let onSelect: () -> Void
    @State private var results = UniversalSearchResults.empty
    @State private var categoryMonth: BudgetMonth?
    @State private var isLoading = true

    private var requestID: String {
        "\(budgetStore.currentBudgetId ?? ""):\(budgetStore.dataVersion):\(query)"
    }

    private var hasMatches: Bool {
        switch kind {
        case .accounts: return results.accountCount > 0
        case .categories: return results.categoryCount + results.categoryGroupCount > 0
        case .payees: return results.payeeCount > 0
        }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
            } else if !hasMatches {
                ContentUnavailableView.search(text: query)
            } else {
                List {
                    switch kind {
                    case .accounts:
                        ForEach(results.accounts) { hit in
                            UniversalSearchAccountRow(hit: hit, onSelect: onSelect)
                        }
                    case .categories:
                        if !results.categoryGroups.isEmpty {
                            Section(String(localized: "Groups")) {
                                ForEach(results.categoryGroups) { hit in
                                    UniversalSearchCategoryGroupRow(
                                        hit: hit,
                                        balance: UniversalSearchBalance.group(
                                            hit.id,
                                            name: hit.name,
                                            in: categoryMonth
                                        ),
                                        onSelect: onSelect
                                    )
                                }
                            }
                        }
                        if !results.categories.isEmpty {
                            Section(String(localized: "Categories")) {
                                ForEach(results.categories) { hit in
                                    UniversalSearchCategoryRow(
                                        hit: hit,
                                        balance: UniversalSearchBalance.category(hit.id, in: categoryMonth),
                                        onSelect: onSelect
                                    )
                                }
                            }
                        }
                    case .payees:
                        ForEach(results.payees) { hit in
                            UniversalSearchPayeeRow(hit: hit, onSelect: onSelect)
                        }
                    }
                }
                .accessibilityIdentifier("universalSearch.allResults")
            }
        }
        .navigationTitle(title)
        .task(id: requestID) {
            let budgetId = budgetStore.currentBudgetId
            let version = budgetStore.dataVersion
            isLoading = true
            let month = await budgetStore.budgetMonth(BudgetMonthMath.currentMonth())
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            categoryMonth = month
            let fetched = await budgetStore.universalSearch(
                query,
                limit: Int.max,
                includeTransactions: false,
                resultKind: kind
            )
            guard !Task.isCancelled,
                  budgetStore.currentBudgetId == budgetId,
                  budgetStore.dataVersion == version else { return }
            results = fetched
            isLoading = false
        }
        .accessibilityIdentifier("universalSearch.allResults")
    }

    private var title: String {
        switch kind {
        case .accounts: String(localized: "Accounts")
        case .categories: String(localized: "Categories")
        case .payees: String(localized: "Payees")
        }
    }
}

