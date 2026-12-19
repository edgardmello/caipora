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

import Testing
import Foundation
@testable import CaiporaCore

/// Files a rule can't match by a cheap check must never be opened for their
/// contents — on every execution path (Run Now / watcher share `run`, Dry Run
/// uses `previewFile`). The extraction cache tells whether a file was read.
@Suite struct ContentSkippingTests {
    private func cacheKey(_ path: String) throws -> ContentExtractor.CacheKey {
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        return ContentExtractor.CacheKey(
            path: path,
            size: (attrs[.size] as? UInt64) ?? 0,
            modified: try #require(attrs[.modificationDate] as? Date)
        )
    }

    private func textFile(_ dir: TempDir, _ name: String, _ text: String) throws -> String {
        let path = (dir.path as NSString).appendingPathComponent(name)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    private var pdfOnlyContentsRule: Rule {
        makeRule(name: "IPTU", conditions: [
            makeCondition(.contents, .matchesRegex, "(?i)IPTU"),
            makeCondition(.extension_, .is, "pdf"),
        ], actions: [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["IPTU"])]))])
    }

    @Test func runDoesNotReadContentsWhenExtensionRulesTheFileOut() throws {
        let dir = TempDir()
        let file = try textFile(dir, "notes.txt", "IPTU 2026")
        let result = RuleEngine.run(path: file, depth: 0, rules: [pdfOnlyContentsRule], batchId: "b")
        #expect(result.matched.isEmpty)
        let key = try cacheKey(file)
        #expect(ContentExtractor.ExtractionCache.lookup(key) == nil)
    }

    @Test func captureInDestinationDoesNotForceReadingAnUnrelatedDocument() throws {
        let dir = TempDir()
        let file = try textFile(dir, "notes.txt", "IPTU 2026")
        let rule = makeRule(name: "IPTU", conditions: [
            makeCondition(.contents, .matchesRegex, #"IPTU (?<ano>\d+)"#),
            makeCondition(.extension_, .is, "pdf")
        ], actions: [makeAction(.sortIntoSubfolder, .object(["subfolder": .string("{ano}")]))])
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [rule], root: dir.path) == nil)
        #expect(RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "b", root: dir.path).matched.isEmpty)
        #expect(try ContentExtractor.ExtractionCache.lookup(cacheKey(file)) == nil)
    }

    @Test func dryRunDoesNotReadContentsWhenExtensionRulesTheFileOut() throws {
        let dir = TempDir()
        let file = try textFile(dir, "notes.txt", "IPTU 2026")
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [pdfOnlyContentsRule]) == nil)
        let key = try cacheKey(file)
        #expect(ContentExtractor.ExtractionCache.lookup(key) == nil)
    }

    @Test func dryRunStillReportsEveryConditionForMatchingRules() throws {
        let dir = TempDir()
        let file = try textFile(dir, "iptu.txt", "Carnê de IPTU 2026")
        let rule = makeRule(name: "IPTU", conditions: [
            makeCondition(.contents, .matchesRegex, "(?i)IPTU"),
            makeCondition(.extension_, .is, "txt"),
        ], actions: [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["IPTU"])]))])
        let preview = try #require(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]))
        let conditions = try #require(preview.rules.first?.conditions)
        #expect(conditions.count == 2)
        #expect(conditions.allSatisfy { $0.matched })
        #expect(RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "b").matched == ["IPTU"])
    }

    @Test func testPanelStillExplainsWhyEachConditionFailed() throws {
        let dir = TempDir()
        let file = try textFile(dir, "notes.txt", "IPTU 2026")
        let preview = try #require(RuleEngine.previewFile(path: file, depth: 0, rules: [pdfOnlyContentsRule], includeNonMatches: true))
        let conditions = try #require(preview.rules.first?.conditions)
        #expect(conditions.count == 2)
        #expect(conditions.first { $0.kind == .contents }?.matched == true)
        #expect(conditions.first { $0.kind == .extension_ }?.matched == false)
    }

    @Test func typeGroupIsCheckedBeforeAContentsGroup() throws {
        let dir = TempDir()
        let file = try textFile(dir, "notes.txt", "IPTU 2026")
        let rule = makeRule(name: "Groups", conditionMatch: .all, conditionGroups: [
            ConditionGroup(match: .any, conditions: [makeCondition(.contents, .contains, "IPTU")]),
            ConditionGroup(match: .any, conditions: [
                makeCondition(.extension_, .is, "pdf"),
                makeCondition(.extension_, .is, "docx"),
            ]),
        ], actions: [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["x"])]))])
        #expect(RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "b").matched.isEmpty)
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]) == nil)
        let key = try cacheKey(file)
        #expect(ContentExtractor.ExtractionCache.lookup(key) == nil)
    }

    @Test func contentsRuleWithoutTypeFilterStillMatchesTextFiles() throws {
        // No type condition: a text file is a legitimate match and must be read.
        let dir = TempDir()
        let file = try textFile(dir, "iptu.txt", "IPTU 2026")
        let rule = makeRule(name: "IPTU", conditions: [makeCondition(.contents, .matchesRegex, "(?i)IPTU")],
                            actions: [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["IPTU"])]))])
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]) != nil)
        #expect(RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "b").matched == ["IPTU"])
    }

    @Test func changedFileIsReadAgain() throws {
        let dir = TempDir()
        let file = try textFile(dir, "doc.txt", "first version")
        #expect(ContentExtractor.extract(path: file).text == "first version")
        try "second, longer version".write(toFile: file, atomically: true, encoding: .utf8)
        #expect(ContentExtractor.extract(path: file).text == "second, longer version")
    }

    @Test func binaryHeadIsRejectedWithoutReadingTheWholeFile() throws {
        let dir = TempDir()
        let video = (dir.path as NSString).appendingPathComponent("clip.mov")
        var data = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])
        data.append(Data(repeating: 0x41, count: 64_000))
        try data.write(to: URL(fileURLWithPath: video))
        #expect(ContentExtractor.startsWithBinaryData(path: video))
        let result = ContentExtractor.extract(path: video)
        #expect(result.text == nil)
        #expect(result.strategy == .none)

        let config = (dir.path as NSString).appendingPathComponent("settings.conf")
        try "key = value".write(toFile: config, atomically: true, encoding: .utf8)
        #expect(!ContentExtractor.startsWithBinaryData(path: config))
        #expect(ContentExtractor.extract(path: config).text == "key = value")
    }
}
