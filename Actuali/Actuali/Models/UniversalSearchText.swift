import Foundation

/// Notes used by Universal Search exclude private purchase-detail payloads.
enum UniversalSearchText {
    static func visibleNotes(_ notes: String?) -> String? {
        notes.map { PurchaseNote($0).visibleText }
    }
}
