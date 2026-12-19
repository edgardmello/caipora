import Foundation

public struct TestedRuleDraft: Sendable {
    public let edit: RuleEdit
    public let test: RuleSampleTest
    public let attempts: Int
    public let conversation: RuleReviewConversation
    public let changes: [String]

    public func replying(_ feedback: String) throws -> RuleReviewConversation {
        try RuleReviewer.appending(feedback + "\n\n" + test.feedback, to: conversation)
    }

    /// Show these even if the service omitted them in its explanation.
    static func changes(from original: Rule, to draft: Rule) -> [String] {
        var changes: [String] = []
        func modes(_ rule: Rule) -> String {
            func label(_ mode: ConditionMatch) -> String {
                NSLocalizedString(mode.rawValue.capitalized, comment: "Match mode")
            }
            return label(rule.conditionMatch) + " (" + rule.conditionGroups.map { label($0.match) }.joined(separator: ", ") + ")"
        }
        func destinations(_ rule: Rule) -> String {
            rule.actions.compactMap { action in
                let key: String
                switch action.kind {
                case .sortIntoSubfolder: key = ActionParam.subfolder
                case .moveToFolder, .copyToFolder, .syncToFolder, .syncFolders: key = ActionParam.destination
                case .makeAlias: key = ActionParam.aliasDestination
                case .upload: key = ActionParam.uploadURL
                default: return nil
                }
                guard let path = RuleReviewer.redacted(action.params, kind: action.kind)[key]?.stringValue else { return nil }
                return "\(NSLocalizedString(action.kind.label, comment: "Action")) (\(path))"
            }.joined(separator: ", ")
        }
        if modes(original) != modes(draft) {
            changes.append(String(localized: "Match mode: \(modes(original)) → \(modes(draft))"))
        }
        if original.recursionDepth != draft.recursionDepth {
            let all = String(localized: "All subfolders")
            changes.append(String(localized: "Depth: \(original.recursionDepth.map(String.init) ?? all) → \(draft.recursionDepth.map(String.init) ?? all)"))
        }
        let before = destinations(original), after = destinations(draft)
        if before != after {
            changes.append(String(localized: "Destination: \(before.isEmpty ? "—" : before) → \(after.isEmpty ? "—" : after)"))
        }
        return changes
    }
}

extension RuleSamples {
    /// Only compare a historical candidate to files from its own rule.
    /// Re-evaluation is a dry run. Its contents are never added to memory.
    public func checkedHistory(_ records: [RuleReviewRecord], for rule: Rule) throws -> [RuleReviewRecord] {
        try records.map { record in
            guard record.ruleId == rule.id, record.supersededByTest != true,
                  let json = record.savedRule ?? record.proposedRule ?? (record.outcome == .reviewed ? record.originalRule : nil),
                  let blueprint = try? JSONDecoder().decode(RuleBlueprint.self, from: Data(json.utf8)),
                  let previous = blueprint.applied(to: rule).rule else { return record }
            let report = try test(previous)
            guard !report.results.isEmpty, !report.passed else { return record }
            var stale = record
            stale.supersededByTest = true
            stale.updatedAt = Date()
            return stale
        }
    }

    func addingContext(to thread: RuleReviewConversation, rule: Rule) throws -> RuleReviewConversation {
        try checkFiles()
        var context = message
        context += "\nLocal OCR: \(IndraOCR.isAvailable ? "Indra and Vision" : "Vision"). Apple Intelligence: \(LocalAI.unavailableReason ?? "available")."
        context += "\nInstalled command-line tools for explicitly requested scripts: " + ScriptGenerator.availableTools().joined(separator: ", ")
        if thread.mode != .create {
            context += "\nBefore editing:\n" + (try test(rule)).feedback
        }
        var conversation = thread
        let request = conversation.messages.removeLast()
        conversation.messages.append(.init(role: "user", content: request.content + "\n\n" + context))
        return conversation
    }
}

extension RuleReviewer {
    /// Handles all rule-writing entry points, including replies and accepted
    /// suggestions. A transport failure is not a bad draft: don't retry it.
    public static func testedDraft(
        rule: Rule, conversation: RuleReviewConversation, samples: RuleSamples,
        settings: AISettings, apiKey: String, session: URLSession = .shared,
        progress: @Sendable (Int) async -> Void = { _ in }
    ) async throws -> TestedRuleDraft {
        try await correctDraft(rule: rule, conversation: conversation, samples: samples, progress: progress) { thread in
            try await send(thread, settings: settings, apiKey: apiKey, session: session)
        }
    }

    static func correctDraft(
        rule: Rule, conversation: RuleReviewConversation, samples: RuleSamples,
        progress: @Sendable (Int) async -> Void = { _ in },
        request: (RuleReviewConversation) async throws -> String
    ) async throws -> TestedRuleDraft {
        let replying = conversation.messages.contains { $0.role == "assistant" }
        var thread = replying ? conversation : try samples.addingContext(to: conversation, rule: rule)
        let maxAttempts = 4
        for attempt in 1...maxAttempts {
            try samples.checkFiles()
            await progress(attempt)
            try Task.checkCancellation()
            let content = try await request(thread)
            try Task.checkCancellation()
            thread.messages.append(.init(role: "assistant", content: content))
            let edit: RuleEdit
            do {
                edit = try self.edit(fromContent: content, rule: rule, requireChange: !replying, creating: thread.mode == .create)
            } catch {
                guard attempt < maxAttempts else { throw error }
                thread.messages.append(.init(role: "user", content: """
                Caipora rejected the draft before Test: \(error)
                Correct these errors and return the full JSON rule, explanation and conditionNotes. Keep the original goal and all examples.
                """))
                continue
            }
            let test = try samples.test(edit.rule)
            if test.passed || attempt == maxAttempts {
                return TestedRuleDraft(edit: edit, test: test, attempts: attempt, conversation: thread,
                                       changes: TestedRuleDraft.changes(from: rule, to: edit.rule))
            }
            thread.messages.append(.init(role: "user", content: """
            \(test.feedback)
            Correct the failed cases, including unexpected matches, missing captures and action problems. Preserve successful cases.
            Return the complete corrected JSON rule, explanation and conditionNotes. Respect the original request and all confirmed labels.
            """))
        }
        throw ScriptGenerationError("No draft was returned.")
    }
}
