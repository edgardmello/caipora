import Foundation

extension Database {
    /// Whether a text condition compares case-insensitively. Off by default,
    /// so every rule saved before this column existed keeps matching exactly
    /// as it did.
    func migrateV13AddConditionCaseOption() throws {
        if try tableHasColumn("conditions", "case_insensitive") { return }
        try exec("ALTER TABLE conditions ADD COLUMN case_insensitive INTEGER NOT NULL DEFAULT 0;")
    }
}
