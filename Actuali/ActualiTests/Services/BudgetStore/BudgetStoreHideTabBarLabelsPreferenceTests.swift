import Foundation
import Testing
@testable import Actuali

/// The icon-name preference is device-local and defaults to showing tab names.
@MainActor
@Suite(.serialized)
struct BudgetStoreHideTabBarLabelsPreferenceTests {
    private let key = "hidesTabBarLabels"

    /// Restores the test host's original preference after each assertion.
    private func withCleanDefaults(_ body: () -> Void) {
        let original = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            if let original {
                UserDefaults.standard.set(original, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        body()
    }

    @Test func defaultsOff() {
        withCleanDefaults {
            #expect(!BudgetStore.previewInstance().hidesTabBarLabels)
            #expect(!BudgetStore.previewInstanceLoadingPersistedPreferencesForTesting().hidesTabBarLabels)
        }
    }

    @Test func persistsBothStatesAndRestoresThem() {
        withCleanDefaults {
            let store = BudgetStore.previewInstance()
            store.hidesTabBarLabels = true
            #expect(UserDefaults.standard.object(forKey: key) as? Bool == true)
            #expect(BudgetStore.previewInstanceLoadingPersistedPreferencesForTesting().hidesTabBarLabels)

            store.hidesTabBarLabels = false
            #expect(UserDefaults.standard.object(forKey: key) as? Bool == false)
            #expect(!BudgetStore.previewInstanceLoadingPersistedPreferencesForTesting().hidesTabBarLabels)
        }
    }
}
