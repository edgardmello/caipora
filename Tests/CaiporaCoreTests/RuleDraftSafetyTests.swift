import Foundation
import Testing
@testable import CaiporaCore

struct RuleDraftSafetyTests {
    @Test func missingCaptureNeverBecomesAFileName() throws {
        let root = TempDir()
        let path = root.file("guide.txt")
        let rule = makeRule(name: "Guide", conditions: [
            makeCondition(.name, .matchesRegex, #"^guide(?<number>\d+)?$"#)
        ], actions: [
            makeAction(.rename, .object(["pattern": .string("guide-{number}.txt")])),
            makeAction(.sortIntoSubfolder, .object(["subfolder": .string("Filed")]), position: 1)
        ])
        let preview = try #require(RuleEngine.previewFile(path: path, depth: 0, rules: [rule]))
        #expect(preview.rules.flatMap(\.actions).allSatisfy { $0.status != .wouldRun })
        let result = RuleEngine.run(path: path, depth: 0, rules: [rule], batchId: "manual")
        #expect(result.history.map(\.status) == [.failed])
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func matchAllUsesEveryRowEvenWithRepeatedIDs() throws {
        let root = TempDir()
        let path = root.file("guide.txt")
        var first = makeCondition(.name, .is, "invoice")
        let last = makeCondition(.extension_, .is, "txt")
        first.id = last.id
        let rule = makeRule(name: "Invoices", conditions: [first, last], actions: [
            makeAction(.rename, .object(["pattern": .string("changed.txt")]))
        ])
        let test = try #require(RuleEngine.previewFile(path: path, depth: 0, rules: [rule], includeNonMatches: true)?.rules.first)
        #expect(test.conditions.map(\.matched) == [false, true])
        #expect(!test.matched)
        #expect(test.actions.isEmpty)
        #expect(RuleEngine.previewFile(path: path, depth: 0, rules: [rule]) == nil)
        #expect(RuleEngine.run(path: path, depth: 0, rules: [rule], batchId: "manual").matched.isEmpty)
    }

    @Test func destinationAndDescendantsAreExcludedPerRule() throws {
        let root = TempDir()
        let dest = root.dir("Filed")
        let path = root.file("Filed/guide.txt")
        let folder = WatchedFolder(path: root.path)
        var rule = makeRule(folderId: folder.id, name: "File", recursionDepth: nil)
        rule.actions = [
            makeAction(.rename, .object(["pattern": .string("processed-{name}")]), ruleId: rule.id),
            makeAction(.moveToFolder, .object(["destination": .string(dest)]), position: 1, ruleId: rule.id)
        ]
        for (entry, depth) in [(dest, 0), (path, 1)] {
            #expect(RuleEngine.previewFile(path: entry, depth: depth, rules: [rule], root: root.path) == nil)
            #expect(RuleEngine.previewFile(path: entry, depth: depth, rules: [rule], root: root.path, includeNonMatches: true)?.rules.first?.matched != true)
        }
        let db = try Database(path: ":memory:")
        try db.insertFolder(folder)
        try db.insertRule(rule)
        WatcherCoordinator(db: db).handle(path: path)
        #expect(try db.listHistory().isEmpty)
        #expect(FileManager.default.fileExists(atPath: path))
        let manual = root.file("Filed/manual.txt")
        #expect(RuleEngine.run(path: manual, depth: 1, rules: [rule], batchId: "manual", root: root.path).history.isEmpty)
        #expect(FileManager.default.fileExists(atPath: manual))
    }

    @Test func dynamicDestinationsDoNotNestOrHideInputsFromOtherRules() throws {
        let root = TempDir()
        let incoming = root.dir("Entrada")
        let file = root.file("Entrada/one.txt", contents: "Client 172")
        let folder = WatchedFolder(path: root.path)
        var rule = makeRule(folderId: folder.id, name: "Clients", recursionDepth: nil)
        rule.conditions = [makeCondition(.contents, .matchesRegex, #"Client (?<client>\d+)"#, ruleId: rule.id)]
        rule.actions = [makeAction(.sortIntoSubfolder, .object(["subfolder": .string("{client}")]), ruleId: rule.id)]
        let final = incoming + "/172/one.txt"
        let preview = RuleEngine.previewFile(path: file, depth: 1, rules: [rule], root: root.path)
        #expect(preview?.rules.first?.actions.first?.targetPath == final)
        _ = RuleEngine.run(path: file, depth: 1, rules: [rule], batchId: "manual", root: root.path)
        #expect(FileManager.default.fileExists(atPath: final))
        #expect(RuleEngine.previewFile(path: final, depth: 2, rules: [rule], root: root.path) == nil)
        #expect(RuleEngine.run(path: final, depth: 2, rules: [rule], batchId: "again", root: root.path).history.isEmpty)
        let db = try Database(path: ":memory:")
        try db.insertFolder(folder)
        try db.insertRule(rule)
        WatcherCoordinator(db: db).handle(path: final)
        #expect(try db.listHistory().isEmpty)
        #expect(FileManager.default.fileExists(atPath: final))
        let other = makeRule(name: "Other", actions: [makeAction(.rename, .object(["pattern": .string("new-{name}")]))], recursionDepth: nil)
        #expect(RuleEngine.previewFile(path: final, depth: 2, rules: [rule, other], root: root.path)?.rules.map(\.ruleId) == [other.id])

        rule.conditions = []
        rule.actions = [makeAction(.copyToFolder, .object(["destination": .string(root.path + "/Archive/{year}")]))]
        let old = root.dir("Archive/2020")
        let another = root.dir("Archive2")
        #expect(RuleEngine.previewFile(path: old, depth: 1, rules: [rule], root: root.path) == nil)
        #expect(RuleEngine.previewFile(path: another, depth: 0, rules: [rule], root: root.path) != nil)
    }
}
