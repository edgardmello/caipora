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

@Suite struct RuleJSONTests {
    private func sampleRule(folderId: String = "folder-1") -> Rule {
        let ruleId = "rule-1"
        let group1 = ConditionGroup(match: .all, conditions: [
            Condition(ruleId: ruleId, kind: .name, operator: .contains, value: "Invoice", caseInsensitive: true),
            Condition(ruleId: ruleId, kind: .extension_, operator: .is, value: "pdf"),
        ])
        let group2 = ConditionGroup(match: .any, conditions: [
            Condition(ruleId: ruleId, kind: .sizeBytes, operator: .greaterThan, value: "10 KB"),
        ])
        return Rule(
            id: ruleId,
            folderId: folderId,
            name: "Invoices",
            enabled: true,
            conditionMatch: .any,
            recursionDepth: 2,
            conditionGroups: [group1, group2],
            actions: [
                Action(ruleId: ruleId, kind: .setColorLabel, params: .object([ActionParam.color: .string("Red")]), position: 0),
                Action(ruleId: ruleId, kind: .moveToFolder, params: .object([
                    ActionParam.destination: .string("/Users/me/Invoices"),
                    ActionParam.onConflict: .string("rename"),
                ]), position: 1),
            ],
            priority: 7,
            createdAt: "2026-01-01T00:00:00Z"
        )
    }

    @Test func roundTripEncodeAndDecodePreservesBehaviorAndNormalizesColor() throws {
        var rule = sampleRule()
        let json = RuleJSON.encode(rule)
        let decoded = try RuleJSON.decode(json, applyingTo: rule)

        #expect(decoded.id == rule.id)
        #expect(decoded.folderId == rule.folderId)
        #expect(decoded.name == "Invoices")
        #expect(decoded.enabled == true)
        #expect(decoded.conditionMatch == .any)
        #expect(decoded.recursionDepth == 2)
        #expect(decoded.conditionGroups.count == 2)
        #expect(decoded.conditionGroups[0].conditions[0].caseInsensitive == true)
        #expect(decoded.actions[0].params[ActionParam.color]?.stringValue == "red")
        #expect(decoded.actions[1].params[ActionParam.destination]?.stringValue == "/Users/me/Invoices")

        // Also verify nil (all subfolders) and 0 (this folder only) recursionDepth round-trip.
        rule.recursionDepth = nil
        let nilDepthDecoded = try RuleJSON.decode(RuleJSON.encode(rule), applyingTo: rule)
        #expect(nilDepthDecoded.recursionDepth == nil)

        rule.recursionDepth = 0
        let zeroDepthDecoded = try RuleJSON.decode(RuleJSON.encode(rule), applyingTo: rule)
        #expect(zeroDepthDecoded.recursionDepth == 0)
    }

    @Test func decodeNewCreatesFreshRuleAndRequiresName() throws {
        let validJSON = """
        {
          "name": "  Sort PDFs  ",
          "conditionMatch": "all",
          "recursionDepth": 0,
          "conditionGroups": [
            {
              "match": "all",
              "conditions": [
                { "kind": "extension", "operator": "is", "value": "pdf" }
              ]
            }
          ],
          "actions": [
            { "kind": "sort_into_subfolder", "params": { "subfolder": "PDFs" } }
          ]
        }
        """
        let created = try RuleJSON.decodeNew(validJSON, folderId: "watched-1")
        #expect(!created.id.isEmpty)
        #expect(created.folderId == "watched-1")
        #expect(created.name == "Sort PDFs")
        #expect(created.enabled == false)
        #expect(created.recursionDepth == 0)
        #expect(created.conditions.count == 1)
        #expect(created.actions.count == 1)
        #expect(created.actions[0].ruleId == created.id)

        let enabledJSON = """
        {
          "name": "Enabled Rule",
          "enabled": true,
          "conditionGroups": [],
          "actions": []
        }
        """
        let createdEnabled = try RuleJSON.decodeNew(enabledJSON, folderId: "watched-1")
        #expect(createdEnabled.enabled == true)

        let missingName = #"{"conditionGroups": [], "actions": []}"#
        let errMissing = #expect(throws: RuleJSONError.self) {
            try RuleJSON.decodeNew(missingName, folderId: "watched-1")
        }
        #expect(errMissing?.messages.contains("Rule name cannot be empty.") == true)

        let blankName = #"{"name": "   ", "conditionGroups": [], "actions": []}"#
        let errBlank = #expect(throws: RuleJSONError.self) {
            try RuleJSON.decodeNew(blankName, folderId: "watched-1")
        }
        #expect(errBlank?.messages.contains("Rule name cannot be empty.") == true)
    }

    @Test func templateDecodesCleanlyWithDecodeNew() throws {
        let template = RuleJSON.template(folderId: "f1", name: "Starter")
        let rule = try RuleJSON.decodeNew(template, folderId: "f1")
        #expect(rule.name == "Starter")
        #expect(rule.enabled == false)
        #expect(rule.conditions.first?.kind == .extension_)
        #expect(rule.actions.first?.kind == .sortIntoSubfolder)
    }

    @Test func editingUpdatesEditableFieldsWhilePreservingMetadata() throws {
        let base = sampleRule(folderId: "folder-abc")
        let editedJSON = """
        {
          "name": "Renamed Rule",
          "enabled": false,
          "conditionMatch": "none",
          "recursionDepth": null,
          "conditionGroups": [
            {
              "match": "any",
              "conditions": [
                { "kind": "name", "operator": "starts_with", "value": "Receipt" }
              ]
            }
          ],
          "actions": [
            { "kind": "add_tag", "params": { "tags": ["finance"] } }
          ]
        }
        """
        let updated = try RuleJSON.decode(editedJSON, applyingTo: base)
        #expect(updated.id == base.id)
        #expect(updated.folderId == "folder-abc")
        #expect(updated.priority == 7)
        #expect(updated.createdAt == "2026-01-01T00:00:00Z")
        #expect(updated.name == "Renamed Rule")
        #expect(updated.enabled == false)
        #expect(updated.conditionMatch == .none)
        #expect(updated.recursionDepth == nil)
        #expect(updated.conditionGroups.count == 1)
        #expect(updated.conditionGroups[0].conditions.first?.value == "Receipt")
        #expect(updated.actions.map(\.kind) == [.addTag])
    }

    @Test func omittingCaseInsensitiveResetsItToFalse() throws {
        let base = sampleRule()
        #expect(base.conditionGroups[0].conditions[0].caseInsensitive == true)

        let jsonWithoutCaseFlag = """
        {
          "name": "Invoices",
          "conditionMatch": "all",
          "recursionDepth": 0,
          "conditionGroups": [
            {
              "match": "all",
              "conditions": [
                { "kind": "name", "operator": "contains", "value": "Invoice" }
              ]
            }
          ],
          "actions": []
        }
        """
        let updated = try RuleJSON.decode(jsonWithoutCaseFlag, applyingTo: base)
        #expect(updated.conditionGroups[0].conditions[0].caseInsensitive == false)
    }

    @Test func uploadPasswordsAreRedactedOnEncodeAndRestoredWhenURLIsUnchanged() throws {
        var base = sampleRule()
        base.actions = [
            Action(ruleId: base.id, kind: .upload, params: .object([ActionParam.uploadURL: .string("sftp://me:secret@host.test/in/")]), position: 0),
        ]

        let encoded = RuleJSON.encode(base)
        #expect(!encoded.contains("secret"))
        #expect(encoded.contains("sftp://host.test/in/"))

        let unchanged = try RuleJSON.decode(encoded, applyingTo: base)
        #expect(unchanged.actions[0].params[ActionParam.uploadURL]?.stringValue == "sftp://me:secret@host.test/in/")

        let replacedJSON = encoded.replacingOccurrences(of: "sftp://host.test/in/", with: "https://other.test/upload")
        let replaced = try RuleJSON.decode(replacedJSON, applyingTo: base)
        #expect(replaced.actions[0].params[ActionParam.uploadURL]?.stringValue == "https://other.test/upload")
    }

    @Test func toleratesCodeFencesAndLegacyFlatConditions() throws {
        let fencedLegacy = """
        ```json
        {
          "name": "Legacy",
          "conditionMatch": "any",
          "conditions": [
            { "kind": "extension", "operator": "is", "value": "txt" }
          ],
          "actions": []
        }
        ```
        """
        let rule = try RuleJSON.decodeNew(fencedLegacy, folderId: "f1")
        #expect(rule.name == "Legacy")
        #expect(rule.conditionGroups.count == 1)
        #expect(rule.conditionGroups[0].match == .any)
        #expect(rule.conditions.map(\.value) == ["txt"])

        let bothKeys = """
        {
          "name": "Both",
          "conditionGroups": [],
          "conditions": [],
          "actions": []
        }
        """
        let error = #expect(throws: RuleJSONError.self) {
            try RuleJSON.decodeNew(bothKeys, folderId: "f1")
        }
        #expect(error?.messages.contains("Use either “conditionGroups” or “conditions”, not both.") == true)
    }

    @Test func validationRejectsInvalidJSONAndSchemaViolations() throws {
        let base = sampleRule()

        #expect(throws: RuleJSONError.self) { try RuleJSON.decode("   ", applyingTo: base) }
        #expect(throws: RuleJSONError.self) { try RuleJSON.decode("{not json", applyingTo: base) }
        #expect(throws: RuleJSONError.self) { try RuleJSON.decode("[]", applyingTo: base) }
        #expect(throws: RuleJSONError.self) {
            try RuleJSON.decode(#"{"format": "caipora-rules", "version": 2, "rules": []}"#, applyingTo: base)
        }

        // Empty actions is valid
        let emptyActions = try RuleJSON.decode(#"{"name": "No-op", "conditionGroups": [], "actions": []}"#, applyingTo: base)
        #expect(emptyActions.actions.isEmpty)

        // Unknown fields & strict types (enabled: 1, recursionDepth: -1, recursionDepth: true)
        let badTypes = """
        {
          "name": "Test",
          "extra": 1,
          "enabled": 1,
          "recursionDepth": -1,
          "conditionGroups": [
            {
              "match": "all",
              "bogus": true,
              "conditions": [
                { "kind": "name", "operator": "matches_regex", "value": "[unclosed", "oops": 1 }
              ]
            },
            {
              "match": "all",
              "conditions": []
            }
          ],
          "actions": [
            {
              "kind": "sort_into_subfolder",
              "params": { "subfolder": "{bogus_token}", "extra_param": "x" },
              "unknownKey": 5
            }
          ]
        }
        """
        let err = try #require(#expect(throws: RuleJSONError.self) {
            try RuleJSON.decode(badTypes, applyingTo: base)
        })
        #expect(err.messages.contains { $0.contains("Unknown field “extra”") })
        #expect(err.messages.contains("“enabled” must be true or false."))
        #expect(err.messages.contains("“recursionDepth” must be a whole number (0 or greater) or null."))
        #expect(err.messages.contains { $0.contains("Unknown field “bogus”") })
        #expect(err.messages.contains { $0.contains("Unknown field “oops”") })
        #expect(err.messages.contains("Regex pattern is invalid"))
        #expect(err.messages.contains("Every condition group needs at least one condition"))
        #expect(err.messages.contains { $0.contains("Unknown field “unknownKey”") })
        #expect(err.messages.contains { $0.contains("bogus_token") })
        #expect(err.messages.contains { $0.contains("extra_param") })

        // recursionDepth: true must also be rejected (not coerced from Bool to 1)
        let boolDepthErr = try #require(#expect(throws: RuleJSONError.self) {
            try RuleJSON.decode(#"{"name": "Test", "recursionDepth": true, "actions": []}"#, applyingTo: base)
        })
        #expect(boolDepthErr.messages.contains("“recursionDepth” must be a whole number (0 or greater) or null."))

        // Invalid condition kind/operator & empty value
        let badCondition = """
        {
          "name": "Bad cond",
          "conditionGroups": [
            {
              "match": "all",
              "conditions": [
                { "kind": "file_color", "operator": "is", "value": "red" },
                { "kind": "extension", "operator": "before", "value": "pdf" },
                { "kind": "name", "operator": "is", "value": "   " }
              ]
            }
          ],
          "actions": []
        }
        """
        let condErr = try #require(#expect(throws: RuleJSONError.self) {
            try RuleJSON.decode(badCondition, applyingTo: base)
        })
        #expect(condErr.messages.contains { $0.contains("file_color") })
        #expect(condErr.messages.contains { $0.contains("before") })
        #expect(condErr.messages.contains("Condition value cannot be empty"))

        // Invalid action kind & param type
        let badAction = """
        {
          "name": "Bad act",
          "conditionGroups": [],
          "actions": [
            { "kind": "fly_to_moon" },
            { "kind": "pause", "params": { "pause_seconds": "abc" } }
          ]
        }
        """
        let actErr = try #require(#expect(throws: RuleJSONError.self) {
            try RuleJSON.decode(badAction, applyingTo: base)
        })
        #expect(actErr.messages.contains { $0.contains("fly_to_moon") })
        #expect(actErr.messages.contains { $0.contains("pause_seconds") })
    }

    @Test func formatPrettyPrintsValidJSONAndRejectsInvalidJSON() throws {
        let compact = #"{"name":"Test","recursionDepth":0,"enabled":false,"actions":[]}"#
        let formatted = try RuleJSON.format(compact)
        #expect(formatted.contains("\n"))
        #expect(formatted.contains("\"recursionDepth\" : 0"))
        #expect(!formatted.contains("0.0"))

        #expect(throws: RuleJSONError.self) { try RuleJSON.format("{bad") }
        #expect(throws: RuleJSONError.self) { try RuleJSON.format("[1, 2]") }
    }

    @Test func schemaReferenceMatchesRuleSchemaAndTokens() {
        #expect(RuleJSON.conditionReference.count == RuleSchema.conditionKinds.count)
        #expect(RuleJSON.actionReference.count == RuleSchema.actionKinds.count)
        #expect(RuleJSON.tokenReference.count == TokenExpander.builtInTokens.count)
    }

    @Test func createdAndEditedJSONRulesPersistAndRunConsistentlyAcrossPreviewAndRunNow() throws {
        let dir = TempDir()
        let db = try Database(path: dir.path + "/caipora.db")
        let watched = WatchedFolder(path: dir.path)
        try db.insertFolder(watched)

        let pdfFile = dir.file("statement.pdf", contents: "pdf")
        let noteFile = dir.file("notes.txt", contents: "notes")

        let createJSON = """
        {
          "name": "Sort PDFs",
          "enabled": true,
          "conditionMatch": "all",
          "recursionDepth": 0,
          "conditionGroups": [
            {
              "match": "all",
              "conditions": [
                { "kind": "extension", "operator": "is", "value": "pdf" }
              ]
            }
          ],
          "actions": [
            { "kind": "sort_into_subfolder", "params": { "subfolder": "PDFs" } }
          ]
        }
        """
        let created = try RuleJSON.decodeNew(createJSON, folderId: watched.id)
        try db.saveRule(created, sharingWith: [], unlink: false)

        let loaded = try db.listRules(folderId: watched.id)
        #expect(loaded.count == 1)

        // Dry Run (previewFile) & Run Now (run) behave identically for the created rule.
        let pdfPreview = try #require(RuleEngine.previewFile(path: pdfFile, depth: 0, rules: loaded, root: dir.path))
        #expect(pdfPreview.rules.first?.matched == true)
        #expect(pdfPreview.rules.first?.actions.first?.status == .wouldRun)
        #expect(RuleEngine.previewFile(path: noteFile, depth: 0, rules: loaded, root: dir.path) == nil)

        let runCreated = RuleEngine.run(path: pdfFile, depth: 0, rules: loaded, batchId: "b1", root: dir.path)
        #expect(runCreated.matched == ["Sort PDFs"])
        #expect(runCreated.history.first?.ruleId == created.id)
        #expect(runCreated.history.first?.status == .applied)
        #expect(FileManager.default.fileExists(atPath: dir.path + "/PDFs/statement.pdf"))

        // Now edit the persisted rule via JSON to match .txt files and add a tag instead.
        let editJSON = """
        {
          "name": "Tag Notes",
          "enabled": true,
          "conditionMatch": "all",
          "recursionDepth": 0,
          "conditionGroups": [
            {
              "match": "all",
              "conditions": [
                { "kind": "extension", "operator": "is", "value": "txt" }
              ]
            }
          ],
          "actions": [
            { "kind": "add_tag", "params": { "tags": ["note"] } }
          ]
        }
        """
        let edited = try RuleJSON.decode(editJSON, applyingTo: loaded[0])
        try db.saveRule(edited, sharingWith: [], unlink: false)
        let reloaded = try db.listRules(folderId: watched.id)
        #expect(reloaded.count == 1)
        #expect(reloaded[0].name == "Tag Notes")

        let notePreview = try #require(RuleEngine.previewFile(path: noteFile, depth: 0, rules: reloaded, root: dir.path))
        #expect(notePreview.rules.first?.matched == true)
        #expect(notePreview.rules.first?.actions.first?.status == .wouldRun)

        let runEdited = RuleEngine.run(path: noteFile, depth: 0, rules: reloaded, batchId: "b2", root: dir.path)
        #expect(runEdited.matched == ["Tag Notes"])
        #expect(runEdited.history.first?.ruleId == edited.id)
        #expect(runEdited.history.first?.status == .applied)
        #expect(FinderTags.read(noteFile).contains("note"))
    }
}
