// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Lab421
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.


import Foundation
import Security
import CaiporaCore

/// API keys for "Generate Code", kept in the login Keychain instead of
/// Caipora's database, one per AI service.
enum AIKeychain {
    private static let service = "Caipora AI API key"
    /// Where earlier builds kept the keys. Read when the current item is
    /// missing, so a key saved under the old name doesn't have to be typed
    /// in again.
    private static let legacyService = "Forel AI API key"

    static func key(for provider: AIProvider) -> String {
        guard provider.cli == nil else { return "" }
        return read(provider.rawValue, service: service) ?? read(provider.rawValue, service: legacyService) ?? ""
    }

    /// Saves `key`, or removes the stored one when `key` is empty.
    @discardableResult
    static func setKey(_ key: String, for selected: AIProvider) -> Bool {
        guard selected.cli == nil else { return false }
        let provider = selected.rawValue
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(baseQuery(provider, service: service) as CFDictionary)
        guard !trimmed.isEmpty else { return true }
        var attributes = baseQuery(provider, service: service)
        attributes[kSecValueData as String] = Data(trimmed.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private static func read(_ provider: String, service: String) -> String? {
        var query = baseQuery(provider, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func baseQuery(_ provider: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider,
        ]
    }
}
