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


import SwiftUI
import CaiporaCore

/// "Review with AI" in the rule editor's bottom bar. Hidden until AI
/// features are turned on in Settings → AI.
struct ReviewRuleButton: View {
    @EnvironmentObject var model: AppModel
    let rule: Rule
    /// The edit, how many suggestions it applies, and the remembered review it came from.
    let onEdited: (RuleEdit, Int, String?) -> Void
    @State private var showing = false

    var body: some View {
        if model.aiSettings.enabled {
            Button {
                showing = true
            } label: {
                Label(rule.actions.isEmpty && !model.rules.contains { $0.id == rule.id } ? "Create with AI…" : "Edit with AI…", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .help("Describe a rule or review suggestions before saving")
            .sheet(isPresented: $showing) {
                RuleReviewSheet(
                    rule: rule,
                    folderPath: model.folders.first { $0.id == rule.folderId }?.path,
                    otherRules: model.rules.filter { $0.folderId == rule.folderId && $0.id != rule.id },
                    settings: model.aiSettings,
                    onEdited: { edit, count, reviewId in
                        onEdited(edit, count, reviewId)
                        showing = false
                    },
                    onClose: { showing = false }
                )
            }
        }
    }
}

/// First asks, optionally, what the rule should achieve, so the service can
/// judge it against that goal, then analyzes the rule and lists the
/// suggestions (all chosen by default). The user can answer the
/// service with new directions or ideas, which updates the suggestions, then
/// have it write the rule with the chosen ones. The written rule is shown as
/// JSON and can be discussed the same way before it replaces the editor's
/// draft, which still has to be saved: Cancel in the editor throws it away.
struct RuleReviewSheet: View {
    let rule: Rule
    let folderPath: String?
    let otherRules: [Rule]
    let settings: AISettings
    /// The edit, how many suggestions it applies, and the id of the
    /// remembered review, so the editor can record how it ended.
    let onEdited: (RuleEdit, Int, String?) -> Void
    let onClose: () -> Void
    @EnvironmentObject private var model: AppModel

    private enum Phase { case preparing, analyzing, editing, replying }

    @State private var goal = ""
    @State private var review: RuleReview?
    @State private var reviewConversation: RuleReviewConversation?
    @State private var tested: TestedRuleDraft?
    @State private var files: [RuleSample] = []
    @State private var textChoice: Bool?
    @State private var approved: RuleSamples?
    @State private var confirmingSend = false
    @State private var confirmingForget = false
    @State private var analyzeFirst = false
    @State private var attempt = 1
    @State private var superseded: [RuleReviewRecord] = []
    /// Whether the rule the service wrote is on screen (instead of the
    /// suggestions it was written from).
    @State private var showingEdit = false
    @State private var appliedCount = 0
    @State private var chosen: Set<Int> = []
    @State private var replyText = ""
    @State private var lastReply: String?
    @State private var error: String?
    @State private var phase: Phase?
    @State private var task: Task<Void, Never>?
    /// What this session has done so far, kept when Remember Reviews is on.
    @State private var record: RuleReviewRecord?
    /// How many earlier reviews went along with the analysis.
    @State private var pastReviewCount = 0

    private var creating: Bool { rule.actions.isEmpty && !model.rules.contains { $0.id == rule.id } }
    private var hasGoal: Bool { !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var subtitle: String {
        if showingEdit {
            return String(localized: "\(settings.provider.label) prepared a draft. Review it before saving.")
        }
        if creating {
            return String(localized: "\(settings.provider.label) will draft a new, disabled rule.")
        }
        return String(localized: "\(settings.provider.label) can edit or review “\(rule.name)”.")
    }

    private var chosenSuggestions: [RuleReviewSuggestion] {
        review?.suggestions.filter { chosen.contains($0.id) } ?? []
    }

    private var canReply: Bool { phase == nil && (showingEdit ? tested != nil : reviewConversation != nil) }
    private var nested: Set<String> { RuleEngine.nestedWatchedFolders(under: folderPath ?? "", in: model.folders) }
    private var includeText: Bool {
        if let textChoice { return textChoice }
        let request = goal.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if ["sem ler", "sem leitura", "sem conteudo", "names only", "name only", "so pelo nome", "so por nome", "apenas nome", "apenas pelo nome", "somente pelo nome"].contains(where: request.contains) { return false }
        if RuleSamples.readsContent(rule) { return true }
        return ["conteudo", "contents", "texto", "text layer", "ocr", "iptu", "boleto", "contrato", "inscricao", "invoice"].contains(where: request.contains)
    }

    private var canSend: Bool {
        let positives = files.filter(\.shouldMatch).count
        return (2...5).contains(positives) && files.count - positives <= 2 && folderPath != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewHeader(
                title: showingEdit ? "Suggested Rule" : (creating ? "Create with AI" : "Edit with AI"),
                subtitle: subtitle,
                systemImage: showingEdit ? "curlybraces" : "sparkles"
            )

            if let error {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(CaiporaTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let phase {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progressText(phase))
                        .font(.callout)
                        .foregroundStyle(Color.primary)
                    Text(phase == .preparing ? "Reading examples on this Mac…" : "Each request can take up to three minutes.")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showingEdit, let tested {
                VStack(alignment: .leading, spacing: 10) {
                    if let lastReply { youSaid(lastReply) }
                    TestedRuleView(draft: tested)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else if let review {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label {
                                Text("Goal: \(goal.trimmingCharacters(in: .whitespacesAndNewlines))").textSelection(.enabled)
                            } icon: {
                                Image(systemName: "target")
                            }
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        if pastReviewCount > 0 {
                            Label("Earlier reviews (history only): \(pastReviewCount)", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                        if let lastReply { youSaid(lastReply) }
                        ReviewResultView(review: review, chosen: $chosen)
                    }
                    .padding(.trailing, 6)
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView { goalForm.padding(.trailing, 6) }
                    .frame(maxHeight: .infinity)
            }

            if canReply {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(
                        showingEdit
                            ? "Reply to the AI: ask for changes to this rule, or share an idea…"
                            : "Reply to the AI with new directions or ideas, e.g. “keep the script” or “also handle images”…",
                        text: $replyText,
                        axis: .vertical
                    )
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(sendReply)
                    Button("Send", action: sendReply)
                        .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help(showingEdit
                              ? "The AI adjusts the rule it wrote, or keeps it and answers you"
                              : "The AI reconsiders the rule and updates its suggestions")
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Sends the request, draft, scripts, folder path, tool names, selected examples and Test results. Upload passwords are removed.")
                if !creating && !showingEdit {
                    Text(model.rememberReviews
                         ? "Analyze also sends other rules in this folder and relevant earlier reviews. Reviews are remembered on this Mac."
                         : "Analyze also sends other rules in this folder.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if !superseded.isEmpty {
                DisclosureGroup("Superseded by Test: \(superseded.count)") {
                    ForEach(superseded, id: \.id) { item in
                        Text("\(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(item.ruleName) · \(item.goal)")
                            .lineLimit(1).help(item.goal).textSelection(.enabled)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }

            if let estimate = requestSizeEstimate {
                Label(estimate, systemImage: "arrow.up.forward.circle")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().overlay(CaiporaTheme.divider)

            HStack {
                if phase == nil, showingEdit {
                    Button(review == nil ? "Back to Request" : "Back to Suggestions") {
                        showingEdit = false
                        tested = nil
                        if review == nil { approved = nil; record = nil }
                        lastReply = nil
                        replyText = ""
                        error = nil
                    }
                    .buttonStyle(.bordered)
                } else if phase == nil, review != nil {
                    Button("Back to Request") {
                        review = nil
                        reviewConversation = nil
                        record = nil
                        approved = nil
                        error = nil
                        lastReply = nil
                        replyText = ""
                    }
                } else if phase == nil, model.rememberedReviewCount > 0 {
                    Button("Clear Review History…") { confirmingForget = true }
                }
                Spacer()
                if phase != nil {
                    Button("Stop") {
                        task?.cancel()
                        task = nil
                        phase = nil
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Close", action: onClose)
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                    if showingEdit, let tested {
                        Button {
                            do { try approved?.checkFiles() } catch { report(error); return }
                            remember { $0.finish(.used) }
                            onEdited(tested.edit, appliedCount, model.rememberReviews ? record?.id : nil)
                        } label: {
                            Text("Use This Rule").onAccent()
                        }
                            .buttonStyle(.borderedProminent)
                            .disabled(!tested.test.passed)
                            .help("Load this rule into the editor, where you can check it, test it and save it")
                    } else {
                        if review == nil {
                            if !creating { Button("Analyze") { confirm(analyze: true) }.disabled(!canSend) }
                            Button {
                                confirm(analyze: false)
                            } label: {
                                Text(creating ? "Draft Rule" : "Draft Changes").onAccent()
                            }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!hasGoal || !canSend)
                        } else {
                            Button("Analyze Again", action: analyze)
                                .buttonStyle(.bordered)
                                .help("Analyze the rule again from the start, with the same goal")
                        }
                        if let review, !review.suggestions.isEmpty {
                            Button(action: { writeDraft(applyingSuggestions: true) }) {
                                Text(chosen.count > 1 ? "Apply \(chosen.count) Suggestions" : "Apply Suggestion").onAccent()
                            }
                                .buttonStyle(.borderedProminent)
                                .disabled(chosen.isEmpty)
                                .opacity(chosen.isEmpty ? 0.5 : 1)
                                .help("\(settings.provider.label) rewrites the rule with the chosen suggestions and shows it before it goes into the editor")
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 760, height: 660)
        .background(CaiporaTheme.background)
        .alert("Send examples to \(RuleReviewer.serviceHost(settings))?", isPresented: $confirmingSend) {
            Button("Cancel", role: .cancel) {}
            Button("Send and Test", action: startConfirmed)
        } message: {
            Text(confirmationMessage)
        }
        .alert("Delete all saved AI reviews on this Mac?", isPresented: $confirmingForget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget Reviews", role: .destructive) {
                model.forgetReviews()
                superseded = []
                record = nil
            }
        } message: {
            Text("This permanently removes all remembered goals, replies and review decisions for every folder.")
        }
        .onDisappear { task?.cancel() }
    }

    /// A description is required for drafting, optional for analysis.
    private var goalForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What should this rule achieve?")
                .font(.headline)
                .foregroundStyle(Color.primary)
            Text(creating
                 ? "Describe which files to match and what to do with them. You can refine the draft and test it in the editor."
                 : "Describe a change and choose Draft Changes, or choose Analyze to see suggestions first. Analysis also works without a description.")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("e.g. “file bank statements by year and keep only the PDFs; never delete anything”", text: $goal, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
            Divider().padding(.vertical, 4)
            if let folderPath {
                RuleSamplePicker(root: folderPath, suggest: { loadExamples() }, select: { loadExamples(paths: $0, shouldMatch: $1) },
                                 files: $files, includeText: Binding(get: { includeText }, set: { value in
                    if files.isEmpty { textChoice = value }
                    else if value != includeText { loadExamples(refreshWithText: value) }
                }))
                if !files.isEmpty && !canSend {
                    Text("Choose 2–5 matches and up to 2 non-matches.").foregroundStyle(.secondary)
                }
            } else {
                Text("The watched folder is unavailable.").foregroundStyle(CaiporaTheme.danger)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func progressText(_ phase: Phase) -> String {
        switch phase {
        case .preparing: return String(localized: "Preparing examples…")
        case .analyzing: return String(localized: "Analyzing the rule with \(settings.provider.label)…")
        case .editing: return String(localized: "Drafting and testing · Attempt \(attempt) of 4")
        case .replying: return String(localized: "\(settings.provider.label) is considering your reply…")
        }
    }

    private func youSaid(_ text: String) -> some View {
        Label {
            Text(text).textSelection(.enabled)
        } icon: {
            Image(systemName: "person.crop.circle")
        }
        .font(.subheadline)
        .foregroundStyle(Color.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Where the next request goes and about how big it is, so it's clear
    /// what leaves the Mac and what the service bills before pressing.
    private var requestSizeEstimate: String? {
        if settings.provider.cli != nil {
            return String(localized: "Uses your \(settings.provider.label) login on this Mac. Plan limits apply.")
        }
        let host = RuleReviewer.serviceHost(settings)
        let conversation: RuleReviewConversation?
        if showingEdit { conversation = tested?.conversation }
        else if review == nil && (creating || hasGoal) {
            conversation = try? RuleReviewer.draftConversation(rule: rule, folderPath: folderPath, creating: creating, goal: goal)
        } else {
            conversation = reviewConversation ?? (try? RuleReviewer.reviewConversation(rule: rule, folderPath: folderPath, otherRules: otherRules, goal: goal))
        }
        guard let conversation else { return nil }
        let tokens = conversation.estimatedTokens + (showingEdit || review != nil ? 0 : files.reduce(0) { $0 + ($1.excerpt?.count ?? 0) / 4 })
        return String(localized: "Goes to \(host) (\(settings.model)): about \(tokens.formatted()) tokens per request, billed by your AI service.")
    }

    private func loadExamples(paths: [String]? = nil, shouldMatch: Bool = true, refreshWithText: Bool? = nil) {
        guard let root = folderPath, phase == nil else { return }
        let text = refreshWithText ?? includeText, nested = nested, goal = goal, rule = rule
        let previous = files
        if let paths, Set(previous.map(\.path) + paths).count > 7 {
            error = String(localized: "Choose 2–5 matches and up to 2 non-matches.")
            return
        }
        phase = .preparing
        error = nil
        task = Task {
            defer { if !Task.isCancelled { phase = nil; task = nil } }
            do {
                let work = Task.detached(priority: .userInitiated) {
                    if refreshWithText != nil {
                        return try previous.map {
                            try RuleSamples.read($0.path, root: root, nested: nested, includeText: text, shouldMatch: $0.shouldMatch)
                        }
                    }
                    if let paths {
                        let additions = try paths.map {
                            try RuleSamples.read($0, root: root, nested: nested, includeText: text, shouldMatch: shouldMatch)
                        }
                        return previous.filter { !paths.contains($0.path) } + additions
                    }
                    return try RuleSamples.suggest(for: rule, goal: goal, root: root, nested: nested, includeText: text)
                }
                let selected = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                textChoice = text
                files = selected
            } catch { report(error) }
        }
    }

    private var confirmationMessage: String {
        let mode = includeText
            ? String(localized: "Names and up to 3,000 characters per file, including PDF/OCR text.")
            : String(localized: "Names only. Document text is off.")
        let names = files.map { ($0.shouldMatch ? "✓ " : "× ") + $0.relativeName }.joined(separator: "\n")
        let loop = String(localized: "Includes local Test results, captures and planned paths. Each draft can trigger up to three automatic corrections.")
        return [mode, names, loop].joined(separator: "\n\n")
    }

    private func confirm(analyze: Bool) {
        guard phase == nil, canSend else { return }
        analyzeFirst = analyze
        confirmingSend = true
    }

    private func startConfirmed() {
        guard let root = folderPath else { return }
        do {
            approved = try RuleSamples(root: root, nested: nested, includeText: includeText, files: files)
            if analyzeFirst { analyze() } else { writeDraft() }
        } catch { report(error) }
    }

    private func history(for samples: RuleSamples) async throws -> [RuleReviewRecord] {
        let records = model.relevantPastReviews(for: rule, folderPath: folderPath, goal: goal, excluding: record?.id)
        let original = rule
        let work = Task.detached(priority: .userInitiated) { try samples.checkedHistory(records, for: original) }
        let checked = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        for (before, after) in zip(records, checked) where before != after { model.rememberReview(after) }
        superseded = checked.filter { $0.supersededByTest == true }
        return checked
    }

    private func analyze() {
        guard phase == nil, let approved else { return }
        error = nil
        lastReply = nil
        phase = .analyzing
        let apiKey = AIKeychain.key(for: settings.provider)
        let rule = rule, folderPath = folderPath, otherRules = otherRules, goal = goal, settings = settings
        task = Task {
            do {
                let pastReviews = try await history(for: approved)
                let (result, conversation) = try await RuleReviewer.review(
                    rule: rule, folderPath: folderPath, otherRules: otherRules, goal: goal, pastReviews: pastReviews,
                    samples: approved, settings: settings, apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                show(result, conversation: conversation)
                pastReviewCount = pastReviews.count
                // Analyze Again starts the session over, under the same record.
                record = RuleReviewRecord(id: record?.id ?? UUID().uuidString, rule: rule, folderPath: folderPath, goal: goal, review: result)
                remember { _ in }
            } catch {
                report(error)
            }
            if !Task.isCancelled { phase = nil; task = nil }
        }
    }

    private func show(_ result: RuleReview, conversation: RuleReviewConversation) {
        review = result
        reviewConversation = conversation
        chosen = Set(result.suggestions.map(\.id))
    }

    private func writeDraft(applyingSuggestions: Bool = false, feedback: String? = nil) {
        let suggestions = applyingSuggestions ? chosenSuggestions : []
        guard phase == nil, let approved, feedback != nil || !suggestions.isEmpty || hasGoal else { return }
        error = nil
        phase = .editing
        attempt = 1
        let apiKey = AIKeychain.key(for: settings.provider)
        let isNew = creating
        task = Task {
            defer { if !Task.isCancelled { phase = nil; task = nil } }
            do {
                let conversation: RuleReviewConversation
                if let feedback, let tested {
                    conversation = try tested.replying(feedback)
                } else if applyingSuggestions {
                    conversation = try RuleReviewer.editConversation(rule: rule, folderPath: folderPath, suggestions: suggestions, goal: goal)
                } else {
                    if !isNew { _ = try await history(for: approved) }
                    conversation = try RuleReviewer.draftConversation(rule: rule, folderPath: folderPath, creating: isNew, goal: goal)
                }
                let result = try await RuleReviewer.testedDraft(rule: rule, conversation: conversation, samples: approved,
                                                                settings: settings, apiKey: apiKey) { number in
                    await MainActor.run { if !Task.isCancelled { attempt = number } }
                }
                try Task.checkCancellation()
                tested = result
                if feedback == nil { appliedCount = suggestions.count }
                if record == nil {
                    record = RuleReviewRecord(rule: rule, folderPath: folderPath, goal: goal, review: RuleReview(summary: "", suggestions: []))
                }
                remember {
                    if let feedback { $0.addReply(feedback) }
                    $0.propose(result.edit, chosen: feedback == nil ? suggestions : nil)
                    $0.supersededByTest = result.test.passed ? nil : true
                }
                lastReply = feedback
                replyText = ""
                showingEdit = true
            } catch { report(error) }
        }
    }

    private func sendReply() {
        let feedback = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canReply, !feedback.isEmpty else { return }
        if showingEdit {
            writeDraft(feedback: feedback)
            return
        }
        guard let conversation = reviewConversation else { return }
        error = nil
        phase = .replying
        let apiKey = AIKeychain.key(for: settings.provider)
        task = Task {
            defer { if !Task.isCancelled { phase = nil; task = nil } }
            do {
                try approved?.checkFiles()
                let (reply, next) = try await RuleReviewer.reply(
                    feedback, to: conversation, rule: rule, settings: settings, apiKey: apiKey
                )
                try Task.checkCancellation()
                guard case .review(let result) = reply else { return }
                show(result, conversation: next)
                remember { $0.addReply(feedback); $0.update(with: result) }
                lastReply = feedback
                replyText = ""
            } catch { report(error) }
        }
    }

    /// Applies `change` to this session's record and keeps it.
    private func remember(_ change: (inout RuleReviewRecord) -> Void) {
        guard var current = record else { return }
        change(&current)
        record = current
        model.rememberReview(current)
    }

    private func report(_ failure: Error) {
        guard !Task.isCancelled, !(failure is CancellationError) else { return }
        switch failure {
        case let failure as ScriptGenerationError: error = failure.message
        case let failure as RuleEditError: error = failure.description
        default: error = failure.localizedDescription
        }
    }
}

private struct ReviewResultView: View {
    let review: RuleReview
    @Binding var chosen: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !review.summary.isEmpty {
                Text(review.summary)
                    .font(.callout)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if review.suggestions.isEmpty {
                Label("Nothing to improve: the rule already looks good.", systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(CaiporaTheme.success)
            } else {
                HStack {
                    SectionLabel(title: "Suggestions")
                    Spacer()
                    Button(chosen.count == review.suggestions.count ? "Choose None" : "Choose All") {
                        chosen = chosen.count == review.suggestions.count ? [] : Set(review.suggestions.map(\.id))
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                }
                CaiporaCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(review.suggestions) { suggestion in
                            SuggestionRow(
                                suggestion: suggestion,
                                isChosen: Binding(
                                    get: { chosen.contains(suggestion.id) },
                                    set: { if $0 { chosen.insert(suggestion.id) } else { chosen.remove(suggestion.id) } }
                                )
                            )
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Choose the suggestions to apply, or reply to the AI below to change them. Caipora then asks the AI to write the rule with them and shows it before it goes into the editor, ready for you to check and save.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SuggestionRow: View {
    let suggestion: RuleReviewSuggestion
    @Binding var isChosen: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Toggle("", isOn: $isChosen)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Apply “\(suggestion.title)”")
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 16)
                .help(categoryLabel)
                .accessibilityLabel(categoryLabel)
            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.primary)
                if !suggestion.detail.isEmpty {
                    Text(suggestion.detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
    }

    private var icon: String {
        switch suggestion.category {
        case .problem: return "exclamationmark.circle"
        case .efficiency: return "bolt"
        case .simplification: return "wand.and.stars"
        case .safety: return "shield.lefthalf.filled"
        case .alternative: return "arrow.triangle.branch"
        case .other: return "lightbulb"
        }
    }

    private var color: Color {
        switch suggestion.category {
        case .problem: return CaiporaTheme.danger
        case .safety: return .orange
        default: return CaiporaTheme.accent
        }
    }

    private var categoryLabel: String {
        switch suggestion.category {
        case .problem: return "Problem"
        case .efficiency: return "Efficiency"
        case .simplification: return "Simpler"
        case .safety: return "Safety"
        case .alternative: return "Better approach"
        case .other: return "Idea"
        }
    }
}

/// Shown at the top of the rule editor after the AI edited the draft:
/// what changed, a warning when the new version runs code, deletes or
/// uploads, and a way back to the draft as it was.
struct AIEditNotice: View {
    let count: Int
    let explanation: String?
    let addsRiskyActions: Bool
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(CaiporaTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0
                     ? "AI draft. Review the rule and test it before saving."
                     : "The rule was edited with \(count) AI suggestion\(count == 1 ? "" : "s"). Check it, use Test, then Save — or Undo.")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.primary)
                if let explanation {
                    Text(explanation)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .textSelection(.enabled)
                }
                if addsRiskyActions {
                    Label("The new version runs a script, deletes files or uploads them. Test it before turning the rule on.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Undo", action: onUndo)
                .buttonStyle(.bordered)
                .help("Go back to the rule as it was before the AI edited it")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.bordered)
            .help("Hide this message")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(CaiporaTheme.accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CaiporaTheme.accent.opacity(0.25)))
    }
}
