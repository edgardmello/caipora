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
import Testing
@testable import CaiporaCore

@Suite struct RuleSetTests {
    private func pngGate() -> ConditionGroup {
        ConditionGroup(match: .all, conditions: [makeCondition(.extension_, .is, "png", ruleId: "gate")])
    }

    private func tagAction(_ tag: String, ruleId: String) -> Action {
        makeAction(.addTag, .object([ActionParam.tags: .stringArray([tag])]), ruleId: ruleId)
    }

    // MARK: - Storage

    @Test func folderLayoutKeepsSetsInPlaceWithTheirGate() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-layout")
        try db.insertFolder(folder)
        let first = makeRule(folderId: folder.id, name: "first")
        try db.insertRule(first)
        let set = RuleSet(name: "Images", gate: pngGate())
        try db.insertRuleSet(set, inFolder: folder.id)
        let inner = Rule(folderId: folder.id, name: "inner", enabled: true, ruleSetId: set.id)
        try db.insertRule(inner)
        let last = makeRule(folderId: folder.id, name: "last")
        try db.insertRule(last)

        let layout = try db.listFolderLayout(folderId: folder.id)
        #expect(FolderLayout.refs(layout) == [.rule(first.id), .set(set.id, ruleIds: [inner.id]), .rule(last.id)])

        let rules = try db.listRules(folderId: folder.id)
        #expect(rules.map(\.id) == [first.id, inner.id, last.id])
        #expect(rules[1].ruleSet == RuleSetContext(set))
        #expect(rules[1].ruleSetId == set.id)
        #expect(rules[0].ruleSet == nil)
    }

    @Test func rulesOfASetThatIsOffAreLeftOutOfTheEngineList() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-off")
        try db.insertFolder(folder)
        var set = RuleSet(name: "Images")
        try db.insertRuleSet(set, inFolder: folder.id)
        let inner = Rule(folderId: folder.id, name: "inner", enabled: true, ruleSetId: set.id)
        try db.insertRule(inner)

        try db.toggleRuleSetLink(set.id, folderId: folder.id, enabled: false)
        #expect(try db.listRules(folderId: folder.id).isEmpty)
        #expect(try db.listRules(folderId: folder.id, includingInactiveSets: true).map(\.id) == [inner.id])

        try db.toggleRuleSetLink(set.id, folderId: folder.id, enabled: true)
        set.enabled = false
        try db.updateRuleSet(set)
        #expect(try db.listRules(folderId: folder.id).isEmpty)
    }

    @Test func oneSetRunsInSeveralFoldersAndSurvivesDeletingOne() throws {
        let db = try Database(path: ":memory:")
        let a = WatchedFolder(path: "/tmp/caipora-sets-a")
        let b = WatchedFolder(path: "/tmp/caipora-sets-b")
        try db.insertFolder(a)
        try db.insertFolder(b)
        let set = RuleSet(name: "Real estate")
        try db.insertRuleSet(set, inFolder: a.id)
        let inner = Rule(folderId: a.id, name: "IPTU", enabled: true, ruleSetId: set.id)
        try db.insertRule(inner)
        try db.setRuleSetFolders(set.id, folderIds: [a.id, b.id])

        #expect(try db.listRules(folderId: b.id).map(\.id) == [inner.id])
        #expect(try db.listRuleSetLinks(folderId: b.id).first?.folderIds.sorted() == [a.id, b.id].sorted())

        try db.deleteFolder(a.id)
        #expect(try db.listRules(folderId: b.id).map(\.id) == [inner.id])

        try db.deleteFolder(b.id)
        #expect(try db.ruleSet(id: set.id) == nil)
        #expect(try db.countRules() == 0)
    }

    @Test func aSetKeepsAtLeastOneFolder() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-min")
        try db.insertFolder(folder)
        let set = RuleSet(name: "Images")
        try db.insertRuleSet(set, inFolder: folder.id)
        #expect(throws: (any Error).self) { try db.setRuleSetFolders(set.id, folderIds: []) }
    }

    @Test func newSetTakesTheSelectedRulesWhereTheFirstOneWas() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-group")
        try db.insertFolder(folder)
        let a = makeRule(folderId: folder.id, name: "a")
        let b = makeRule(folderId: folder.id, name: "b")
        let c = makeRule(folderId: folder.id, name: "c")
        for rule in [a, b, c] { try db.insertRule(rule) }
        let set = RuleSet(name: "Group")
        try db.insertRuleSet(set, inFolder: folder.id, moving: [b.id, c.id])
        #expect(FolderLayout.refs(try db.listFolderLayout(folderId: folder.id)) == [.rule(a.id), .set(set.id, ruleIds: [b.id, c.id])])
    }

    @Test func reorderingKeepsRulesInTheirSet() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-order")
        try db.insertFolder(folder)
        let a = makeRule(folderId: folder.id, name: "a")
        let b = makeRule(folderId: folder.id, name: "b")
        let c = makeRule(folderId: folder.id, name: "c")
        for rule in [a, b, c] { try db.insertRule(rule) }
        let set = RuleSet(name: "Group")
        try db.insertRuleSet(set, inFolder: folder.id, moving: [b.id, c.id])

        // A suggested order that puts c first: the set moves with it.
        try db.reorderRules(folderId: folder.id, ruleIds: [c.id, a.id, b.id])
        #expect(FolderLayout.refs(try db.listFolderLayout(folderId: folder.id)) == [.set(set.id, ruleIds: [c.id, b.id]), .rule(a.id)])
    }

    @Test func ungroupingLeavesTheRulesOnTheirOwn() throws {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: "/tmp/caipora-sets-ungroup")
        try db.insertFolder(folder)
        let a = makeRule(folderId: folder.id, name: "a")
        let b = makeRule(folderId: folder.id, name: "b")
        let c = makeRule(folderId: folder.id, name: "c")
        for rule in [a, b, c] { try db.insertRule(rule) }
        let set = RuleSet(name: "Group")
        try db.insertRuleSet(set, inFolder: folder.id, moving: [a.id, b.id])
        try db.ungroupRuleSet(set.id, inFolder: folder.id)
        #expect(FolderLayout.refs(try db.listFolderLayout(folderId: folder.id)) == [.rule(a.id), .rule(b.id), .rule(c.id)])
        #expect(try db.ruleSet(id: set.id) == nil)
        #expect(try db.listRules(folderId: folder.id).allSatisfy { $0.ruleSetId == nil })
    }

    @Test func movingARuleToAnotherFolderTakesItOutOfItsSet() throws {
        let db = try Database(path: ":memory:")
        let a = WatchedFolder(path: "/tmp/caipora-sets-move-a")
        let b = WatchedFolder(path: "/tmp/caipora-sets-move-b")
        try db.insertFolder(a)
        try db.insertFolder(b)
        let set = RuleSet(name: "Group")
        try db.insertRuleSet(set, inFolder: a.id)
        let inner = Rule(folderId: a.id, name: "inner", ruleSetId: set.id)
        try db.insertRule(inner)
        try db.moveRule(inner.id, toFolder: b.id)
        #expect(try db.listRules(folderId: b.id).first?.ruleSetId == nil)
        #expect(try db.listRules(folderId: a.id).isEmpty)
    }

    // MARK: - Arrangement arithmetic

    @Test func droppingRulesInAndOutOfSets() {
        let current: [FolderLayoutRef] = [.rule("a"), .set("S", ruleIds: ["b", "c"]), .rule("d")]
        // Onto a rule inside the set: joins it there.
        #expect(FolderLayout.dropping("a", at: .beforeMember(setId: "S", ruleId: "c"), current: current)
            == [.set("S", ruleIds: ["b", "a", "c"]), .rule("d")])
        // Onto the set's header: on its own, above the set.
        #expect(FolderLayout.dropping("c", at: .beforeEntry("S"), current: current)
            == [.rule("a"), .rule("c"), .set("S", ruleIds: ["b"]), .rule("d")])
        // Below everything.
        #expect(FolderLayout.dropping("b", at: .end, current: current)
            == [.rule("a"), .set("S", ruleIds: ["c"]), .rule("d"), .rule("b")])
        // A set moves as a block and never lands inside another.
        #expect(FolderLayout.dropping("S", at: .end, current: current)
            == [.rule("a"), .rule("d"), .set("S", ruleIds: ["b", "c"])])
        // Where it already is: nothing to do.
        #expect(FolderLayout.dropping("d", at: .end, current: current) == nil)
        #expect(FolderLayout.dropping("a", at: .beforeEntry("S"), current: current) == nil)
    }

    @Test func movingEntriesAndMembersOneStep() {
        let current: [FolderLayoutRef] = [.rule("a"), .set("S", ruleIds: ["b", "c"])]
        #expect(FolderLayout.movingEntry("a", by: 1, current: current) == [.set("S", ruleIds: ["b", "c"]), .rule("a")])
        #expect(FolderLayout.movingEntry("S", by: 1, current: current) == nil)
        #expect(FolderLayout.movingWithinSet("c", by: -1, current: current) == [.rule("a"), .set("S", ruleIds: ["c", "b"])])
        #expect(FolderLayout.movingWithinSet("b", by: -1, current: current) == nil)
    }

    @Test func foldingTheGateIntoARuleForSharing() {
        var rule = makeRule(name: "png to folder", conditions: [makeCondition(.name, .contains, "shot")])
        rule.ruleSet = RuleSetContext(RuleSet(name: "Images", gate: pngGate()))
        rule.ruleSetId = "S"
        let folded = rule.foldingSetGate()
        #expect(folded.ruleSet == nil)
        #expect(folded.ruleSetId == nil)
        #expect(folded.conditionMatch == .all)
        #expect(folded.conditions.map(\.value) == ["png", "shot"])
        #expect(folded.conditions.first?.ruleId == rule.id)
    }

    // MARK: - Engine, on all three paths

    /// A folder with a set gated on "png" whose only rule has no conditions
    /// and moves files out; a txt file must be left alone everywhere.
    @Test func gateDecidesInDryRunRunNowAndTheWatcher() throws {
        let db = try Database(path: ":memory:")
        let dir = TempDir()
        let watched = dir.dir("Downloads")
        let destination = dir.dir("Images")
        let folder = WatchedFolder(path: watched)
        try db.insertFolder(folder)
        let set = RuleSet(name: "Images", gate: pngGate())
        try db.insertRuleSet(set, inFolder: folder.id)
        var inner = Rule(folderId: folder.id, name: "move images", enabled: true, ruleSetId: set.id)
        inner.actions = [makeAction(.moveToFolder, .object(["destination": .string(destination)]), ruleId: inner.id)]
        try db.insertRule(inner)
        let rules = try db.listRules(folderId: folder.id)

        let png = (watched as NSString).appendingPathComponent("a.png")
        let txt = (watched as NSString).appendingPathComponent("b.txt")
        try "x".write(toFile: png, atomically: true, encoding: .utf8)
        try "x".write(toFile: txt, atomically: true, encoding: .utf8)

        // Dry Run
        #expect(RuleEngine.previewFile(path: png, depth: 0, rules: rules, root: watched)?.rules.first?.ruleId == inner.id)
        #expect(RuleEngine.previewFile(path: txt, depth: 0, rules: rules, root: watched) == nil)
        let explained = RuleEngine.previewFile(path: txt, depth: 0, rules: rules, root: watched, includeNonMatches: true)
        #expect(explained?.rules.first?.blockedBySet == "Images")
        #expect(explained?.rules.first?.matched == false)

        // Run Now
        _ = RuleEngine.run(path: txt, depth: 0, rules: rules, batchId: "manual", root: watched)
        #expect(FileManager.default.fileExists(atPath: txt))

        // Watcher
        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: txt)
        coordinator.handle(path: png)
        #expect(FileManager.default.fileExists(atPath: txt))
        #expect(!FileManager.default.fileExists(atPath: png))
        #expect(FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("a.png")))
        #expect(try db.listHistory().map(\.ruleId) == [inner.id])
    }

    @Test func aSetThatStopsAfterItselfHidesFilesFromLaterRules() throws {
        let db = try Database(path: ":memory:")
        let dir = TempDir()
        let watched = dir.dir("Downloads")
        let folder = WatchedFolder(path: watched)
        try db.insertFolder(folder)
        let set = RuleSet(name: "Images", gate: pngGate(), stopsAfter: true)
        try db.insertRuleSet(set, inFolder: folder.id)
        var inner = Rule(folderId: folder.id, name: "tag images", enabled: true, ruleSetId: set.id)
        inner.actions = [tagAction("image", ruleId: inner.id)]
        try db.insertRule(inner)
        var after = makeRule(folderId: folder.id, name: "tag everything")
        after.actions = [tagAction("seen", ruleId: after.id)]
        try db.insertRule(after)
        let rules = try db.listRules(folderId: folder.id)
        #expect(rules.map(\.id) == [inner.id, after.id])

        let png = (watched as NSString).appendingPathComponent("a.png")
        let txt = (watched as NSString).appendingPathComponent("b.txt")
        try "x".write(toFile: png, atomically: true, encoding: .utf8)
        try "x".write(toFile: txt, atomically: true, encoding: .utf8)

        // Dry Run
        #expect(RuleEngine.previewFile(path: png, depth: 0, rules: rules, root: watched)?.rules.map(\.ruleId) == [inner.id])
        #expect(RuleEngine.previewFile(path: txt, depth: 0, rules: rules, root: watched)?.rules.map(\.ruleId) == [after.id])

        // Run Now
        let manual = RuleEngine.run(path: png, depth: 0, rules: rules, batchId: "manual", root: watched)
        #expect(manual.matched == ["tag images"])

        // Watcher
        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: txt)
        let watcherIds = try db.listHistory().filter { $0.batchId != "manual" }.map(\.ruleId)
        #expect(watcherIds == [after.id])
    }

    @Test func withoutStoppingLaterRulesStillSeeTheFile() throws {
        let dir = TempDir()
        let png = dir.file("a.png", contents: "x")
        var inner = makeRule(name: "tag images", actions: [tagAction("image", ruleId: "inner")])
        inner.ruleSet = RuleSetContext(RuleSet(name: "Images", gate: pngGate()))
        let after = makeRule(name: "tag everything", actions: [tagAction("seen", ruleId: "after")])
        let preview = RuleEngine.previewFile(path: png, depth: 0, rules: [inner, after], root: dir.path)
        #expect(preview?.rules.map(\.ruleName) == ["tag images", "tag everything"])
    }

    @Test func checkRulesJudgesASetRuleWithItsGate() {
        let folder = WatchedFolder(path: "/tmp")
        var inner = makeRule(folderId: folder.id, name: "move images", actions: [makeAction(.moveToTrash, .object([:]))])
        inner.ruleSet = RuleSetContext(RuleSet(name: "Images", gate: pngGate()))
        let diagnostics = RuleDiagnostics.analyze(folders: [folder], rulesByFolder: [folder.id: [inner]], folderExists: { _ in true })
        #expect(!diagnostics.contains { $0.ruleIds == [inner.id] && $0.severity == .warning })
        #expect(RuleDiagnostics.specificity(inner) == .byType)
    }
}
