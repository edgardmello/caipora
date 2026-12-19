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

/// A named block of rules with an optional gate: only files that pass the
/// gate reach the rules inside, so those rules only need the detail
/// ("is PNG") and not the shared part ("is an image"). One set can sit in
/// several watched folders; editing it once changes it everywhere.
public struct RuleSet: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var enabled: Bool
    /// The gate. No conditions = every file enters.
    public var gate: ConditionGroup
    /// When a file entered the set (passed the gate), the rules after the
    /// set in the folder don't look at it.
    public var stopsAfter: Bool
    public var createdAt: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        enabled: Bool = true,
        gate: ConditionGroup? = nil,
        stopsAfter: Bool = false,
        createdAt: String = ISO8601DateFormatter.caiporaUTC.string(from: Date())
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.gate = gate ?? ConditionGroup(match: .all, conditions: [])
        self.stopsAfter = stopsAfter
        self.createdAt = createdAt
    }

    public var hasGate: Bool { !gate.conditions.isEmpty }
}

/// What the engine needs to know about the set a rule runs in. Filled in
/// when a folder's rules are listed; never saved with the rule.
public struct RuleSetContext: Equatable, Sendable {
    public var id: String
    public var name: String
    public var gate: ConditionGroup
    public var stopsAfter: Bool

    public init(id: String, name: String, gate: ConditionGroup, stopsAfter: Bool) {
        self.id = id
        self.name = name
        self.gate = gate
        self.stopsAfter = stopsAfter
    }

    public init(_ set: RuleSet) {
        self.init(id: set.id, name: set.name, gate: set.gate, stopsAfter: set.stopsAfter)
    }
}

/// A set as it sits in one folder.
public struct RuleSetLink: Equatable, Sendable, Identifiable {
    public var `set`: RuleSet
    public var folderId: String
    public var priority: Int64
    /// Off only here; the set stays on in its other folders.
    public var enabled: Bool
    /// Every folder the set is in, this one included.
    public var folderIds: [String]

    public var id: String { self.set.id }
    /// Whether its rules run in this folder.
    public var isActive: Bool { self.set.enabled && enabled }

    public init(`set`: RuleSet, folderId: String, priority: Int64, enabled: Bool, folderIds: [String]) {
        self.set = set
        self.folderId = folderId
        self.priority = priority
        self.enabled = enabled
        self.folderIds = folderIds
    }
}

/// One entry of a folder's rule list: a rule on its own, or a set with
/// its rules in their order.
public enum FolderLayoutItem: Equatable, Sendable {
    case rule(Rule)
    case set(RuleSetLink, rules: [Rule])
}

/// A folder's arrangement by id: what `Database.arrangeFolder` saves.
public enum FolderLayoutRef: Equatable, Sendable {
    case rule(String)
    case set(String, ruleIds: [String])
}

public enum FolderLayout {
    public static func refs(_ items: [FolderLayoutItem]) -> [FolderLayoutRef] {
        items.map { item in
            switch item {
            case .rule(let rule): return .rule(rule.id)
            case .set(let link, let rules): return .set(link.set.id, ruleIds: rules.map(\.id))
            }
        }
    }

    /// Every rule id, in run order.
    public static func flatIds(_ refs: [FolderLayoutRef]) -> [String] {
        refs.flatMap { ref -> [String] in
            switch ref {
            case .rule(let id): return [id]
            case .set(_, let ids): return ids
            }
        }
    }

    /// The arrangement for a new run order of every rule (`ids`), keeping
    /// each rule in the set it is in. A set takes the place of its first
    /// rule; an empty set keeps its place among the other entries.
    public static func refs(afterReordering ids: [String], current: [FolderLayoutRef]) -> [FolderLayoutRef] {
        var setOf: [String: String] = [:]
        for case .set(let setId, let ruleIds) in current {
            for ruleId in ruleIds { setOf[ruleId] = setId }
        }
        var members: [String: [String]] = [:]
        for id in ids { if let setId = setOf[id] { members[setId, default: []].append(id) } }

        var result: [FolderLayoutRef] = []
        var placed: Set<String> = []
        for id in ids {
            if let setId = setOf[id] {
                guard !placed.contains(setId) else { continue }
                placed.insert(setId)
                result.append(.set(setId, ruleIds: members[setId] ?? []))
            } else {
                result.append(.rule(id))
            }
        }
        // Empty sets: back where they were, counted among entries.
        for (index, ref) in current.enumerated() {
            guard case .set(let setId, let ruleIds) = ref, ruleIds.isEmpty, !placed.contains(setId) else { continue }
            result.insert(ref, at: min(index, result.count))
        }
        return result
    }

    /// Takes `ruleId` from wherever it is and puts it in set `setId` (nil:
    /// on its own) at `index` among that set's rules, or among the entries
    /// when on its own. Nil when the rule or the set isn't there.
    public static func moving(_ ruleId: String, intoSet setId: String?, at index: Int, current: [FolderLayoutRef]) -> [FolderLayoutRef]? {
        guard flatIds(current).contains(ruleId) else { return nil }
        var refs = current.compactMap { ref -> FolderLayoutRef? in
            switch ref {
            case .rule(let id): return id == ruleId ? nil : ref
            case .set(let id, let ids): return .set(id, ruleIds: ids.filter { $0 != ruleId })
            }
        }
        if let setId {
            guard let position = refs.firstIndex(where: { if case .set(setId, _) = $0 { return true }; return false }),
                  case .set(_, var ids) = refs[position] else { return nil }
            ids.insert(ruleId, at: max(0, min(index, ids.count)))
            refs[position] = .set(setId, ruleIds: ids)
        } else {
            refs.insert(.rule(ruleId), at: max(0, min(index, refs.count)))
        }
        return refs
    }

    /// Moves the entry holding `key` (a rule on its own, or a set by its
    /// id) one place up (-1) or down (+1) among the entries. A set moves
    /// as a block. Nil when it can't move that way.
    public static func movingEntry(_ key: String, by delta: Int, current: [FolderLayoutRef]) -> [FolderLayoutRef]? {
        guard let index = current.firstIndex(where: { entryKey($0) == key }) else { return nil }
        let target = index + delta
        guard current.indices.contains(target), target != index else { return nil }
        var refs = current
        refs.swapAt(index, target)
        return refs
    }

    /// Moves a rule one place within its set. Nil at either end.
    public static func movingWithinSet(_ ruleId: String, by delta: Int, current: [FolderLayoutRef]) -> [FolderLayoutRef]? {
        for (position, ref) in current.enumerated() {
            guard case .set(let setId, var ids) = ref, let index = ids.firstIndex(of: ruleId) else { continue }
            let target = index + delta
            guard ids.indices.contains(target) else { return nil }
            ids.swapAt(index, target)
            var refs = current
            refs[position] = .set(setId, ruleIds: ids)
            return refs
        }
        return nil
    }

    /// The set's rules become rules on their own, where the set was.
    public static func ungrouping(_ setId: String, current: [FolderLayoutRef]) -> [FolderLayoutRef] {
        current.flatMap { ref -> [FolderLayoutRef] in
            if case .set(setId, let ids) = ref { return ids.map { .rule($0) } }
            return [ref]
        }
    }

    /// Where a dragged row lands in the rule list.
    public enum DropAnchor: Equatable, Sendable {
        /// Above an entry: a rule on its own or a set's header.
        case beforeEntry(String)
        /// Inside a set, above one of its rules.
        case beforeMember(setId: String, ruleId: String)
        /// Below everything, on its own.
        case end
    }

    /// The arrangement after dropping `key` (a rule id, or a set id for a
    /// dragged set header) at `anchor`. A rule joins the set it lands in,
    /// or leaves its set when it lands outside one; a set moves as a block
    /// and can't land inside another set (it goes above that set instead).
    /// Nil when nothing would change or the drop makes no sense.
    public static func dropping(_ key: String, at anchor: DropAnchor, current: [FolderLayoutRef]) -> [FolderLayoutRef]? {
        let isSet = current.contains { if case .set(key, _) = $0 { return true }; return false }
        var result: [FolderLayoutRef]?
        if isSet {
            guard let from = current.firstIndex(where: { entryKey($0) == key }) else { return nil }
            var refs = current
            let moved = refs.remove(at: from)
            let anchorKey: String?
            switch anchor {
            case .beforeEntry(let entry): anchorKey = entry
            case .beforeMember(let setId, _): anchorKey = setId
            case .end: anchorKey = nil
            }
            guard anchorKey != key else { return nil }
            let target = anchorKey.flatMap { anchor in refs.firstIndex { entryKey($0) == anchor } } ?? refs.count
            refs.insert(moved, at: target)
            result = refs
        } else {
            guard flatIds(current).contains(key) else { return nil }
            switch anchor {
            case .beforeMember(let setId, let ruleId):
                guard ruleId != key, case .set(_, let ids)? = current.first(where: { entryKey($0) == setId }) else { return nil }
                var index = ids.firstIndex(of: ruleId) ?? ids.count
                if let own = ids.firstIndex(of: key), own < index { index -= 1 }
                result = moving(key, intoSet: setId, at: index, current: current)
            case .beforeEntry(let entry):
                guard entry != key else { return nil }
                // Index among entries once the rule is taken out.
                let without = current.compactMap { ref -> FolderLayoutRef? in
                    if case .rule(key) = ref { return nil }
                    return ref
                }
                let index = without.firstIndex { entryKey($0) == entry } ?? without.count
                result = moving(key, intoSet: nil, at: index, current: current)
            case .end:
                result = moving(key, intoSet: nil, at: Int.max, current: current)
            }
        }
        guard let result, result != current else { return nil }
        return result
    }

    public static func entryKey(_ ref: FolderLayoutRef) -> String {
        switch ref {
        case .rule(let id): return id
        case .set(let id, _): return id
        }
    }
}

extension Rule {
    /// The rule as it reads with its set's gate written into its own
    /// conditions: for sharing, exporting and checking rules, which only
    /// look at conditions. Exact when the rule's groups combine with "all"
    /// (or it has one group), which is how nearly every rule is built.
    public func foldingSetGate() -> Rule {
        guard let gate = ruleSet?.gate, !gate.conditions.isEmpty else { return self }
        var folded = self
        let gateCopy = ConditionGroup(
            match: gate.match,
            conditions: gate.conditions.map {
                Condition(ruleId: id, kind: $0.kind, operator: $0.operator, value: $0.value, caseInsensitive: $0.caseInsensitive)
            }
        )
        let own = conditionGroups.filter { !$0.conditions.isEmpty }
        if conditionMatch == .all || own.isEmpty || (own.count == 1 && conditionMatch == .any) {
            folded.conditionGroups = [gateCopy] + own
            folded.conditionMatch = .all
        }
        folded.ruleSet = nil
        folded.ruleSetId = nil
        return folded
    }
}
