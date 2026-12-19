import Foundation

public struct RuleSampleTest: Sendable {
    public struct Result: Sendable {
        public let file: String
        public let shouldMatch: Bool
        public let preview: RulePreview?
        public let reason: String?
        public let passed: Bool
    }

    public let results: [Result]
    public let problems: [String]
    public var passed: Bool { problems.isEmpty && !results.isEmpty && results.allSatisfy(\.passed) }

    /// Send the engine verdict, not a second interpretation of the regex.
    /// Never serialize a raw Action or a provider URL containing a password.
    var feedback: String {
        struct Report: Encodable {
            struct Step: Encodable {
                let action: String
                let status: String
                let target: String?
                let warning: String?
            }
            let file: String
            let shouldMatch: Bool
            let matched: Bool
            let passed: Bool
            let reason: String?
            let failedConditions: [String]
            let captures: [String: String]
            let actions: [Step]
        }
        let rows = results.map { result in
            let conditions = result.preview?.conditions ?? []
            let failed = conditions.enumerated().compactMap { index, row -> String? in
                guard !row.matched else { return nil }
                return "#\(index + 1) \(row.kind.rawValue) \(row.operator_.rawValue) \(row.value) \(row.detail ?? "")"
            }
            let steps = (result.preview?.actions ?? []).map { action in
                let showTarget = [.rename, .moveToFolder, .copyToFolder, .sortIntoSubfolder].contains(action.kind)
                return Report.Step(action: action.kind.rawValue, status: action.status.rawValue,
                                   target: showTarget ? action.targetPath : nil, warning: action.warning)
            }
            return Report(file: result.file, shouldMatch: result.shouldMatch, matched: result.preview?.matched == true,
                          passed: result.passed, reason: result.reason, failedConditions: failed,
                          captures: result.preview?.captures.mapValues { String($0.prefix(200)) } ?? [:], actions: steps)
        }
        return "Current local Test (authoritative):\n" + problems.joined(separator: "\n") + "\n" + RuleReviewer.compactJSON(rows)
    }
}

extension RuleSamples {
    public static func readsContent(_ rule: Rule) -> Bool {
        if rule.conditions.contains(where: { [.contents, .aiClassification, .duplicate, .pdfPageCount, .imageWidth, .imageHeight, .photoDateTaken].contains($0.kind) }) {
            return true
        }
        return rule.actions.contains { action in
            RuleReviewer.tokenParams(action.kind).contains { key in
                let template = action.params[key]?.stringValue ?? ""
                return template.contains("{content:") || template.contains("{ai:")
            }
        }
    }

    public func test(_ rule: Rule) throws -> RuleSampleTest {
        try checkFiles()
        if !includeText && Self.readsContent(rule) {
            return RuleSampleTest(results: [], problems: [String(localized: "Names only is selected. Remove conditions and tokens that read the document.")])
        }
        var draft = rule
        draft.enabled = true
        var problems = RuleReviewer.draftProblems(draft)
        var results: [RuleSampleTest.Result] = []
        for file in files {
            try Task.checkCancellation()
            let depth = RuleEngine.pathDepth(root: root, path: file.path) ?? 0
            let preview = RuleEngine.previewFile(path: file.path, depth: depth, rules: [draft], root: root,
                                                 includeNonMatches: true, nestedRoots: nested)?.rules.first
            // A positive lookahead can succeed without consuming text even
            // when testing the pattern against an empty input did not match.
            for (condition, row) in zip(draft.conditions, preview?.conditions ?? [])
                where row.matched && condition.operator == .matchesRegex {
                let pattern = ConditionEvaluator.regexPattern(condition)
                let warning = String(localized: "Regex matches empty text: \(pattern)")
                if !problems.contains(warning), ConditionEvaluator.regexMatch(condition, path: file.path)?.match.range.length == 0 {
                    problems.append(warning)
                }
            }
            var reason: String?
            if !RuleEngine.isInScope(draft, depth: depth) {
                reason = String(localized: "Outside the rule’s scope.")
            } else if preview == nil {
                reason = String(localized: "Skipped by the engine or inside the rule’s destination.")
            } else if file.shouldMatch && preview?.matched != true {
                reason = String(localized: "Expected a match.")
            } else if !file.shouldMatch && preview?.matched == true {
                reason = String(localized: "Unexpected match.")
            } else if file.shouldMatch, let actions = preview?.actions {
                if let blocked = actions.first(where: { $0.warning != nil || $0.status == .blockedByConflict }) {
                    reason = blocked.warning ?? blocked.description
                } else if !actions.contains(where: { $0.status == .wouldRun || $0.status == .needsConfirmation }) {
                    reason = String(localized: "No action would run.")
                }
            }
            let passed = file.shouldMatch ? reason == nil : preview?.matched != true
            results.append(.init(file: file.relativeName, shouldMatch: file.shouldMatch, preview: preview, reason: reason, passed: passed))
        }
        try checkFiles()
        return RuleSampleTest(results: results, problems: problems)
    }
}

extension RuleReviewer {
    static func compactJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Stricter than loading a legacy rule. A missing capture also blocks
    /// expansion at runtime, even on a future file absent from this sample.
    static func draftProblems(_ rule: Rule) -> [String] {
        var problems: [String] = []
        var required = Set<String>()
        let builtIns = Set(TokenExpander.builtInTokens.map(\.token))
        for group in rule.conditionGroups {
            let requiresGroup = rule.conditionMatch == .all || (rule.conditionMatch == .any && rule.conditionGroups.count == 1)
            for condition in group.conditions where condition.operator == .matchesRegex {
                let pattern = ConditionEvaluator.regexPattern(condition)
                if let regex = try? NSRegularExpression(pattern: pattern),
                   regex.firstMatch(in: "", range: NSRange(location: 0, length: 0)) != nil {
                    problems.append(String(localized: "Regex matches empty text: \(pattern)"))
                }
                for name in ConditionEvaluator.captureGroupNames(in: pattern) {
                    if builtIns.contains(name) {
                        problems.append(String(localized: "Capture \(name) conflicts with a built-in token. Use a different name."))
                    }
                    if requiresGroup && (group.match == .all || group.conditions.count == 1)
                        && !optionalCapture(name, in: pattern) {
                        required.insert(name)
                    }
                }
            }
        }
        for action in rule.actions {
            for key in tokenParams(action.kind) {
                guard let template = action.params[key]?.stringValue else { continue }
                for ref in TokenExpander.captureReferences(in: template) where !ref.hasDefault && !required.contains(ref.name) {
                    problems.append(String(localized: "Require a nonempty capture for {\(ref.name)} or supply a default."))
                }
                problems += TokenExpander.contentPatternProblems(in: template)
            }
        }
        return problems
    }

    /// A capture can be bypassed by an optional enclosing group or by an
    /// alternative outside it. Ignore escaped parentheses and character sets.
    private static func optionalCapture(_ name: String, in pattern: String) -> Bool {
        guard let marker = pattern.range(of: "(?<\(name)>") else { return true }
        var groups: [(start: String.Index, alternative: Bool)] = []
        var escaped = false
        var inSet = false
        for index in pattern.indices {
            let ch = pattern[index]
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == "[" { inSet = true }
            if ch == "]" { inSet = false }
            if inSet { continue }
            if ch == "(" { groups.append((index, false)) }
            if ch == "|" {
                if groups.isEmpty { return true }
                groups[groups.count - 1].alternative = true
            }
            guard ch == ")", let group = groups.popLast(), group.start <= marker.lowerBound, index >= marker.upperBound else { continue }
            let suffix = pattern[pattern.index(after: index)...]
            if suffix.hasPrefix("?") || suffix.hasPrefix("*") || suffix.hasPrefix("{0,") || suffix.hasPrefix("{0}") { return true }
            if group.start < marker.lowerBound && group.alternative { return true }
            if group.start == marker.lowerBound,
               let body = try? NSRegularExpression(pattern: String(pattern[marker.upperBound..<index])),
               body.firstMatch(in: "", range: NSRange(location: 0, length: 0)) != nil { return true }
        }
        return false
    }
}
