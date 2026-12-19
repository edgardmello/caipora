// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Edgard Mello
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

extension Database {
    // MARK: - Reading

    public func listRuleSetLinks(folderId: String) throws -> [RuleSetLink] {
        let stmt = try statement(
            """
            SELECT s.id, s.name, s.enabled, s.gate, s.stops_after, s.created_at, l.priority, l.enabled
            FROM rule_set_folders l JOIN rule_sets s ON s.id = l.set_id
            WHERE l.folder_id=?1
            ORDER BY l.priority, s.created_at
            """
        )
        stmt.bind(1, folderId)
        var links: [RuleSetLink] = []
        while try stmt.step() {
            let set = RuleSet(
                id: stmt.columnText(0),
                name: stmt.columnText(1),
                enabled: stmt.columnBool(2),
                gate: Self.decodeGate(stmt.columnText(3)),
                stopsAfter: stmt.columnBool(4),
                createdAt: stmt.columnText(5)
            )
            links.append(RuleSetLink(set: set, folderId: folderId, priority: stmt.columnInt64(6), enabled: stmt.columnBool(7), folderIds: []))
        }
        for index in links.indices {
            links[index].folderIds = try ruleSetFolderIds(links[index].set.id)
        }
        return links
    }

    public func ruleSet(id: String) throws -> RuleSet? {
        let stmt = try statement("SELECT id, name, enabled, gate, stops_after, created_at FROM rule_sets WHERE id=?1")
        stmt.bind(1, id)
        guard try stmt.step() else { return nil }
        return RuleSet(
            id: stmt.columnText(0),
            name: stmt.columnText(1),
            enabled: stmt.columnBool(2),
            gate: Self.decodeGate(stmt.columnText(3)),
            stopsAfter: stmt.columnBool(4),
            createdAt: stmt.columnText(5)
        )
    }

    /// The folders the set is in, oldest link first.
    public func ruleSetFolderIds(_ setId: String) throws -> [String] {
        let stmt = try statement("SELECT folder_id FROM rule_set_folders WHERE set_id=?1 ORDER BY rowid")
        stmt.bind(1, setId)
        var ids: [String] = []
        while try stmt.step() { ids.append(stmt.columnText(0)) }
        return ids
    }

    // MARK: - Writing

    /// Saves a new set at the end of `folderId`'s list. `ruleIds` (rules of
    /// that folder, on their own or in another set) move into it, in order.
    public func insertRuleSet(_ set: RuleSet, inFolder folderId: String, moving ruleIds: [String] = []) throws {
        try transaction {
            let stmt = try statement(
                "INSERT INTO rule_sets (id, name, enabled, gate, stops_after, created_at) VALUES (?1,?2,?3,?4,?5,?6)"
            )
            stmt.bind(1, set.id)
            stmt.bind(2, set.name)
            stmt.bind(3, bool: set.enabled)
            stmt.bind(4, try Self.encodeGate(set.gate))
            stmt.bind(5, bool: set.stopsAfter)
            stmt.bind(6, set.createdAt)
            try stmt.runToCompletion()
            try insertLink(setId: set.id, folderId: folderId)

            guard !ruleIds.isEmpty else { return }
            var refs = FolderLayout.refs(try listFolderLayout(folderId: folderId))
            // The set goes where the first moved rule was.
            if let first = refs.firstIndex(where: { ref in
                switch ref {
                case .rule(let id): return ruleIds.contains(id)
                case .set(_, let ids): return ids.contains { ruleIds.contains($0) }
                }
            }), let setIndex = refs.firstIndex(where: { FolderLayout.entryKey($0) == set.id }) {
                let placed = refs.remove(at: setIndex)
                refs.insert(placed, at: min(first, refs.count))
            }
            for (index, ruleId) in ruleIds.enumerated() {
                guard let moved = FolderLayout.moving(ruleId, intoSet: set.id, at: index, current: refs) else { continue }
                refs = moved
            }
            try arrangeFolderRows(folderId: folderId, layout: refs)
        }
    }

    /// Saves the set's name, gate and settings. Membership and placement
    /// don't change here.
    public func updateRuleSet(_ set: RuleSet) throws {
        let stmt = try statement("UPDATE rule_sets SET name=?1, enabled=?2, gate=?3, stops_after=?4 WHERE id=?5")
        stmt.bind(1, set.name)
        stmt.bind(2, bool: set.enabled)
        stmt.bind(3, try Self.encodeGate(set.gate))
        stmt.bind(4, bool: set.stopsAfter)
        stmt.bind(5, set.id)
        try stmt.runToCompletion()
    }

    /// Deletes the set and every rule in it, in all its folders.
    public func deleteRuleSet(_ setId: String) throws {
        try transaction {
            let rules = try statement("DELETE FROM rules WHERE rule_set_id=?1")
            rules.bind(1, setId)
            try rules.runToCompletion()
            let set = try statement("DELETE FROM rule_sets WHERE id=?1")
            set.bind(1, setId)
            try set.runToCompletion()
        }
    }

    /// The set's rules become rules of `folderId` on their own, where the
    /// set was, and the set is gone. Only for a set in that folder alone.
    public func ungroupRuleSet(_ setId: String, inFolder folderId: String) throws {
        guard try ruleSetFolderIds(setId) == [folderId] else {
            throw SQLiteError("This set is in other folders too. Remove it from this folder instead.")
        }
        try transaction {
            let refs = FolderLayout.ungrouping(setId, current: FolderLayout.refs(try listFolderLayout(folderId: folderId)))
            try arrangeFolderRows(folderId: folderId, layout: refs)
            let set = try statement("DELETE FROM rule_sets WHERE id=?1")
            set.bind(1, setId)
            try set.runToCompletion()
        }
    }

    /// Puts the set in exactly `folderIds`: new folders get it at the end
    /// of their list. At least one folder.
    public func setRuleSetFolders(_ setId: String, folderIds: Set<String>) throws {
        guard !folderIds.isEmpty else {
            throw SQLiteError("A set has to be in at least one folder.")
        }
        try transaction {
            let current = Set(try ruleSetFolderIds(setId))
            for folderId in folderIds.subtracting(current) {
                try insertLink(setId: setId, folderId: folderId)
            }
            for folderId in current.subtracting(folderIds) {
                let stmt = try statement("DELETE FROM rule_set_folders WHERE set_id=?1 AND folder_id=?2")
                stmt.bind(1, setId)
                stmt.bind(2, folderId)
                try stmt.runToCompletion()
            }
            try rehomeRules(ofSet: setId)
        }
    }

    /// Turns the set on or off in one folder only.
    public func toggleRuleSetLink(_ setId: String, folderId: String, enabled: Bool) throws {
        let stmt = try statement("UPDATE rule_set_folders SET enabled=?1 WHERE set_id=?2 AND folder_id=?3")
        stmt.bind(1, bool: enabled)
        stmt.bind(2, setId)
        stmt.bind(3, folderId)
        try stmt.runToCompletion()
    }

    /// Saves the folder's arrangement: the order of its entries, and which
    /// rules sit in which set. `layout` must hold every rule and set the
    /// folder has now — rules may change set, nothing may come or go.
    public func arrangeFolder(folderId: String, layout: [FolderLayoutRef]) throws {
        let current = FolderLayout.refs(try listFolderLayout(folderId: folderId))
        let currentRules = FolderLayout.flatIds(current)
        let newRules = FolderLayout.flatIds(layout)
        let currentSets = Set(current.compactMap { ref -> String? in
            if case .set(let id, _) = ref { return id }
            return nil
        })
        let newSetList = layout.compactMap { ref -> String? in
            if case .set(let id, _) = ref { return id }
            return nil
        }
        guard newRules.count == Set(newRules).count, Set(newRules) == Set(currentRules), newRules.count == currentRules.count,
              newSetList.count == Set(newSetList).count, Set(newSetList) == currentSets else {
            throw SQLiteError("The arrangement must hold every rule and set of the folder exactly once.")
        }
        try transaction { try arrangeFolderRows(folderId: folderId, layout: layout) }
    }

    /// `arrangeFolder` without the checks or its own transaction.
    func arrangeFolderRows(folderId: String, layout: [FolderLayoutRef]) throws {
        for (index, ref) in layout.enumerated() {
            switch ref {
            case .rule(let ruleId):
                let stmt = try statement("UPDATE rules SET rule_set_id=NULL, folder_id=?1, priority=?2 WHERE id=?3")
                stmt.bind(1, folderId)
                stmt.bind(2, Int64(index))
                stmt.bind(3, ruleId)
                try stmt.runToCompletion()
            case .set(let setId, let ruleIds):
                let link = try statement("UPDATE rule_set_folders SET priority=?1 WHERE set_id=?2 AND folder_id=?3")
                link.bind(1, Int64(index))
                link.bind(2, setId)
                link.bind(3, folderId)
                try link.runToCompletion()
                for (position, ruleId) in ruleIds.enumerated() {
                    // A rule joining the set keeps its folder unless that
                    // folder doesn't have the set (see `rehomeRules`).
                    let stmt = try statement("UPDATE rules SET rule_set_id=?1, priority=?2 WHERE id=?3")
                    stmt.bind(1, setId)
                    stmt.bind(2, Int64(position))
                    stmt.bind(3, ruleId)
                    try stmt.runToCompletion()
                }
                try rehomeRules(ofSet: setId)
            }
        }
    }

    // MARK: - Keeping set rules attached to a folder

    /// A set's rules need a `folder_id` of a folder the set is in, so they
    /// aren't deleted with an unrelated folder. Moves any that point
    /// elsewhere to the set's oldest folder.
    func rehomeRules(ofSet setId: String) throws {
        guard let home = try ruleSetFolderIds(setId).first else { return }
        let stmt = try statement(
            """
            UPDATE rules SET folder_id=?1
            WHERE rule_set_id=?2 AND folder_id NOT IN (SELECT folder_id FROM rule_set_folders WHERE set_id=?2)
            """
        )
        stmt.bind(1, home)
        stmt.bind(2, setId)
        try stmt.runToCompletion()
    }

    /// Before `folderId` is deleted: rules of sets that are in other
    /// folders too move to one of those.
    func rehomeSetRules(leavingFolder folderId: String) throws {
        let stmt = try statement("SELECT set_id FROM rule_set_folders WHERE folder_id=?1")
        stmt.bind(1, folderId)
        var setIds: [String] = []
        while try stmt.step() { setIds.append(stmt.columnText(0)) }
        for setId in setIds {
            guard let other = try ruleSetFolderIds(setId).first(where: { $0 != folderId }) else { continue }
            let move = try statement("UPDATE rules SET folder_id=?1 WHERE rule_set_id=?2 AND folder_id=?3")
            move.bind(1, other)
            move.bind(2, setId)
            move.bind(3, folderId)
            try move.runToCompletion()
        }
    }

    /// Sets left in no folder (their last folder was deleted) go too.
    func deleteOrphanRuleSets() throws {
        try exec(
            """
            DELETE FROM rules WHERE rule_set_id IS NOT NULL
                AND rule_set_id NOT IN (SELECT set_id FROM rule_set_folders);
            DELETE FROM rule_sets WHERE id NOT IN (SELECT set_id FROM rule_set_folders);
            """
        )
    }

    private func insertLink(setId: String, folderId: String) throws {
        let priority = try nextRulePriority(folderId: folderId)
        let stmt = try statement("INSERT OR IGNORE INTO rule_set_folders (set_id, folder_id, priority, enabled) VALUES (?1,?2,?3,1)")
        stmt.bind(1, setId)
        stmt.bind(2, folderId)
        stmt.bind(3, priority)
        try stmt.runToCompletion()
    }

    // MARK: - Gate storage

    static func encodeGate(_ gate: ConditionGroup) throws -> String {
        String(decoding: try JSONEncoder().encode(gate), as: UTF8.self)
    }

    static func decodeGate(_ text: String) -> ConditionGroup {
        guard !text.isEmpty, let gate = try? JSONDecoder().decode(ConditionGroup.self, from: Data(text.utf8)) else {
            return ConditionGroup(match: .all, conditions: [])
        }
        return gate
    }
}
