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

/// Errors raised when parsing or validating a rule edited or created as JSON.
public enum RuleJSONError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON(String)
    case invalidRule([String])

    public var messages: [String] {
        switch self {
        case .invalidJSON(let detail): return [detail]
        case .invalidRule(let problems): return problems
        }
    }

    public var errorDescription: String? {
        messages.joined(separator: "\n")
    }
}

/// Compact JSON representation of a single rule — the same format used by
/// View/Edit as JSON and Review with AI — along with strict parsing,
/// validation, formatting, and schema reference data.
public enum RuleJSON {
    public struct ConditionReference: Identifiable, Sendable {
        public let id: String
        public let kind: String
        public let label: String
        public let operators: [String]
        public let valueFormat: String
    }

    public struct ActionReference: Identifiable, Sendable {
        public let id: String
        public let kind: String
        public let label: String
        public let paramsHelp: String
    }

    public struct TokenReference: Identifiable, Sendable {
        public let id: String
        public let token: String
        public let meaning: String
    }

    public static var conditionReference: [ConditionReference] {
        RuleSchema.conditionKinds.map { kind in
            ConditionReference(
                id: kind.rawValue,
                kind: kind.rawValue,
                label: kind.label,
                operators: kind.validOperators.map(\.rawValue),
                valueFormat: RuleReviewer.valueFormat(kind)
            )
        }
    }

    public static var actionReference: [ActionReference] {
        RuleSchema.actionKinds.map { kind in
            ActionReference(
                id: kind.rawValue,
                kind: kind.rawValue,
                label: kind.label,
                paramsHelp: RuleReviewer.actionParamsHelp(kind)
            )
        }
    }

    public static var tokenReference: [TokenReference] {
        TokenExpander.builtInTokens.map { item in
            TokenReference(id: item.token, token: "{\(item.token)}", meaning: item.meaning)
        }
    }

    public static func encode(_ rule: Rule) -> String {
        (try? RuleReviewer.encodedJSON(RuleBlueprint(rule))) ?? "{}"
    }

    public static func template(folderId: String = "", name: String = "New Rule") -> String {
        let starter = Rule(
            folderId: folderId,
            name: name,
            enabled: false,
            conditionMatch: .all,
            recursionDepth: 0,
            conditions: [
                Condition(ruleId: "", kind: .extension_, operator: .is, value: "pdf"),
            ],
            actions: [
                Action(
                    ruleId: "",
                    kind: .sortIntoSubfolder,
                    params: .object([ActionParam.subfolder: .string("PDFs")]),
                    position: 0
                ),
            ]
        )
        return encode(starter)
    }

    public static func format(_ text: String) throws -> String {
        let data = try cleanedJSONData(from: text)
        let root = try decodeJSONValue(from: data)
        guard case .object = root else {
            throw RuleJSONError.invalidJSON("Rule JSON must be a JSON object ({ … }).")
        }
        let foundationObject = try JSONSerialization.jsonObject(with: data)
        let formattedData = try JSONSerialization.data(
            withJSONObject: foundationObject,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: formattedData, as: UTF8.self)
    }

    public static func decode(_ text: String, applyingTo base: Rule, requireName: Bool = false) throws -> Rule {
        let data = try cleanedJSONData(from: text)
        let root = try decodeJSONValue(from: data)
        guard case .object(let dict) = root else {
            throw RuleJSONError.invalidJSON("Rule JSON must be a JSON object ({ … }).")
        }
        if case .array? = dict["rules"] {
            throw RuleJSONError.invalidJSON("This looks like a Caipora rules export file. Use Import Rules… to import it, or paste a single rule object.")
        }

        var problems: [String] = []
        let allowedRootKeys: Set<String> = [
            "name", "enabled", "conditionMatch", "recursionDepth", "conditionGroups", "actions",
            "conditions", "id", "folderId", "priority", "createdAt",
        ]
        for key in dict.keys.sorted() where !allowedRootKeys.contains(key) {
            problems.append("Unknown field “\(key)”. Allowed fields are name, enabled, conditionMatch, recursionDepth, conditionGroups, actions.")
        }
        if dict["conditionGroups"] != nil && dict["conditions"] != nil {
            problems.append("Use either “conditionGroups” or “conditions”, not both.")
        }

        var resolvedName = base.name
        if let nameValue = dict["name"] {
            if case .string(let s) = nameValue {
                resolvedName = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                problems.append("“name” must be text.")
            }
        }
        if requireName && resolvedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append("Rule name cannot be empty.")
        }

        var resolvedEnabled = base.enabled
        if let enabledValue = dict["enabled"] {
            if case .bool(let b) = enabledValue {
                resolvedEnabled = b
            } else {
                problems.append("“enabled” must be true or false.")
            }
        }

        var ruleMatch = base.conditionMatch
        if let matchValue = dict["conditionMatch"] {
            if case .string(let raw) = matchValue,
               let parsed = ConditionMatch(rawValue: raw.lowercased()) {
                ruleMatch = parsed
            } else {
                problems.append("“conditionMatch” must be all, any, or none.")
            }
        }

        var resolvedDepth = base.recursionDepth
        if let depthValue = dict["recursionDepth"] {
            switch depthValue {
            case .null:
                resolvedDepth = nil
            case .number(let number) where number.isFinite && number.rounded() == number && number >= 0 && number <= Double(Int64.max):
                resolvedDepth = Int64(number)
            default:
                problems.append("“recursionDepth” must be a whole number (0 or greater) or null.")
            }
        }

        var groups: [ConditionGroup] = []
        if let groupsValue = dict["conditionGroups"] {
            if case .array(let rawGroups) = groupsValue {
                for rawGroup in rawGroups {
                    groups.append(parseGroup(rawGroup, ruleId: base.id, defaultMatch: ruleMatch.groupDefault, problems: &problems))
                }
            } else {
                problems.append("“conditionGroups” must be an array.")
            }
        } else if let legacyValue = dict["conditions"] {
            if case .array(let rawConditions) = legacyValue {
                let parsedConditions = rawConditions.compactMap { parseCondition($0, ruleId: base.id, problems: &problems) }
                groups = [ConditionGroup(match: ruleMatch.groupDefault, conditions: parsedConditions)]
            } else {
                problems.append("“conditions” must be an array.")
            }
        }
        if groups.isEmpty {
            groups = [ConditionGroup(match: ruleMatch.groupDefault)]
        }

        var actions: [Action] = []
        if let actionsValue = dict["actions"] {
            if case .array(let rawActions) = actionsValue {
                for (index, rawAction) in rawActions.enumerated() {
                    if let action = parseAction(rawAction, ruleId: base.id, position: Int64(index), problems: &problems) {
                        actions.append(action)
                    }
                }
            } else {
                problems.append("“actions” must be an array.")
            }
        }

        problems += RuleReviewer.unknownTokenProblems(in: actions, conditionGroups: groups, base: base)
        problems += RuleReviewer.paramProblems(in: actions, base: base)

        var rule = base
        rule.name = resolvedName
        rule.enabled = resolvedEnabled
        rule.conditionMatch = ruleMatch
        rule.recursionDepth = resolvedDepth
        rule.conditionGroups = groups
        rule.actions = actions
        rule = RuleReviewer.restoreRedactedUploads(in: rule, from: base)

        let issues = RuleValidator.validate(rule.conditions)
            + RuleValidator.validate(groups: rule.conditionGroups)
            + RuleValidator.validate(rule.actions)
        problems += issues.map(\.message)

        if !problems.isEmpty {
            var seen = Set<String>()
            throw RuleJSONError.invalidRule(problems.filter { seen.insert($0).inserted })
        }
        return rule
    }

    public static func decodeNew(_ text: String, folderId: String) throws -> Rule {
        let base = Rule(folderId: folderId, name: "", enabled: false, conditionMatch: .all, recursionDepth: 0)
        return try decode(text, applyingTo: base, requireName: true)
    }

    // MARK: - Private helpers

    private static func cleanedJSONData(from text: String) throws -> Data {
        let stripped = ScriptGenerator.stripCodeFences(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else {
            throw RuleJSONError.invalidJSON("JSON cannot be empty.")
        }
        return Data(stripped.utf8)
    }

    private static func decodeJSONValue(from data: Data) throws -> JSONValue {
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            do {
                _ = try JSONSerialization.jsonObject(with: data)
            } catch let nsError as NSError {
                if let debug = nsError.userInfo["NSDebugDescription"] as? String, !debug.isEmpty {
                    throw RuleJSONError.invalidJSON("Invalid JSON: \(debug)")
                }
                throw RuleJSONError.invalidJSON("Invalid JSON: \(nsError.localizedDescription)")
            }
            throw RuleJSONError.invalidJSON("Invalid JSON: \(error.localizedDescription)")
        }
    }

    private static func parseGroup(
        _ value: JSONValue,
        ruleId: String,
        defaultMatch: ConditionMatch,
        problems: inout [String]
    ) -> ConditionGroup {
        guard case .object(let dict) = value else {
            problems.append("Each item in “conditionGroups” must be a JSON object.")
            return ConditionGroup(match: defaultMatch)
        }
        let allowedKeys: Set<String> = ["match", "conditions", "id"]
        for key in dict.keys.sorted() where !allowedKeys.contains(key) {
            problems.append("Unknown field “\(key)” in condition group.")
        }

        var groupMatch = defaultMatch
        if let matchValue = dict["match"] {
            if case .string(let raw) = matchValue,
               let parsed = ConditionMatch(rawValue: raw.lowercased()),
               parsed != .none {
                groupMatch = parsed
            } else {
                problems.append("Condition group “match” must be all or any.")
            }
        }

        var conditions: [Condition] = []
        if let conditionsValue = dict["conditions"] {
            if case .array(let rawConditions) = conditionsValue {
                conditions = rawConditions.compactMap { parseCondition($0, ruleId: ruleId, problems: &problems) }
            } else {
                problems.append("Condition group “conditions” must be an array.")
            }
        }
        return ConditionGroup(match: groupMatch, conditions: conditions)
    }

    private static func parseCondition(
        _ value: JSONValue,
        ruleId: String,
        problems: inout [String]
    ) -> Condition? {
        guard case .object(let dict) = value else {
            problems.append("Each condition must be a JSON object.")
            return nil
        }
        let allowedKeys: Set<String> = ["kind", "operator", "value", "caseInsensitive", "id", "ruleId"]
        for key in dict.keys.sorted() where !allowedKeys.contains(key) {
            problems.append("Unknown field “\(key)” in condition.")
        }

        guard let kindValue = dict["kind"] else {
            problems.append("Every condition needs a “kind”.")
            return nil
        }
        guard case .string(let rawKind) = kindValue else {
            problems.append("Condition “kind” must be text.")
            return nil
        }
        guard let kind = ConditionKind(rawValue: rawKind) else {
            problems.append("Caipora has no “\(rawKind)” condition.")
            return nil
        }

        guard let opValue = dict["operator"] else {
            problems.append("Every condition needs an “operator”.")
            return nil
        }
        guard case .string(let rawOp) = opValue else {
            problems.append("Condition “operator” must be text.")
            return nil
        }
        guard let op = Operator(rawValue: rawOp), kind.validOperators.contains(op) else {
            problems.append("The \(kind.label) condition can't use “\(rawOp)”.")
            return nil
        }

        let resolvedValue: String
        if let val = dict["value"] {
            switch val {
            case .string(let text):
                resolvedValue = text
            case .number(let number):
                resolvedValue = number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
            case .bool(let flag):
                resolvedValue = flag ? "true" : "false"
            default:
                problems.append("Condition “value” must be text, a number, or true/false.")
                resolvedValue = ""
            }
        } else {
            resolvedValue = ""
        }

        var caseInsensitive = false
        if let ciValue = dict["caseInsensitive"] {
            if case .bool(let flag) = ciValue {
                caseInsensitive = flag
            } else {
                problems.append("Condition “caseInsensitive” must be true or false.")
            }
        }

        return Condition(ruleId: ruleId, kind: kind, operator: op, value: resolvedValue, caseInsensitive: caseInsensitive)
    }

    private static func parseAction(
        _ value: JSONValue,
        ruleId: String,
        position: Int64,
        problems: inout [String]
    ) -> Action? {
        guard case .object(let dict) = value else {
            problems.append("Each action must be a JSON object.")
            return nil
        }
        let allowedKeys: Set<String> = ["kind", "params", "id", "ruleId", "position"]
        for key in dict.keys.sorted() where !allowedKeys.contains(key) {
            problems.append("Unknown field “\(key)” in action.")
        }

        guard let kindValue = dict["kind"] else {
            problems.append("Every action needs a “kind”.")
            return nil
        }
        guard case .string(let rawKind) = kindValue else {
            problems.append("Action “kind” must be text.")
            return nil
        }
        guard let kind = ActionKind(rawValue: rawKind) else {
            problems.append("Caipora has no “\(rawKind)” action.")
            return nil
        }

        var params: JSONValue = .object([:])
        if let paramsValue = dict["params"], paramsValue != .null {
            if case .object = paramsValue {
                params = RuleReviewer.normalizedParams(paramsValue, kind: kind)
            } else {
                problems.append("Action “params” must be a JSON object.")
            }
        }

        return Action(ruleId: ruleId, kind: kind, params: params, position: position)
    }
}
