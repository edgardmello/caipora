import SwiftUI
import CaiporaCore

struct RuleSamplePicker: View {
    let root: String
    let suggest: () -> Void
    let select: ([String], Bool) -> Void
    @Binding var files: [RuleSample]
    @Binding var includeText: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Test examples").font(.headline)
                Spacer()
                Picker("Share", selection: $includeText) {
                    Text("Names only").tag(false)
                    Text("Names and text").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            Text(root).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Choose 2–5 files the rule should match and up to 2 it should skip. Check the suggested labels before sending.")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack {
                Button("Suggest Examples", action: suggest)
                Button("Add Matches…") { choose(shouldMatch: true) }
                Button("Add Non-Matches…") { choose(shouldMatch: false) }
                Spacer()
                if !files.isEmpty { Button("Clear") { files = [] } }
            }
            .controlSize(.small)
            ForEach($files) { $file in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let excerpt = file.excerpt {
                        DisclosureGroup {
                            Text(excerpt).font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Text(file.relativeName).textSelection(.enabled)
                            Text(localized(file.strategy?.label ?? "")).foregroundStyle(.secondary).font(.caption)
                        }
                    } else {
                        Text(file.relativeName).textSelection(.enabled)
                        if includeText {
                            Label("No readable text", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                        }
                    }
                    Spacer()
                    Picker("Expected result", selection: $file.shouldMatch) {
                        Text("Match").tag(true)
                        Text("Skip").tag(false)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.small)
                    Button {
                        files.removeAll { $0.id == file.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).help("Remove example")
                }
                Divider()
            }
        }
    }

    private func choose(shouldMatch: Bool) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: root)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        if panel.runModal() == .OK { select(panel.urls.map(\.path), shouldMatch) }
    }
}

struct TestedRuleView: View {
    let draft: TestedRuleDraft
    @State private var showJSON = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(draft.test.passed ? "Examples passed" : "Review failed tests",
                      systemImage: draft.test.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(draft.test.passed ? CaiporaTheme.success : CaiporaTheme.danger)
                    .font(.headline)
                Text("Attempt \(draft.attempts) of 4").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Details", selection: $showJSON) {
                    Text("Test results").tag(false)
                    Text("JSON").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if showJSON {
                RuleJSONView(rule: draft.edit.rule)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let explanation = draft.edit.explanation { Text(explanation) }
                        ForEach(draft.changes, id: \.self) { change in
                            Label(change, systemImage: "arrow.triangle.2.circlepath").font(.subheadline.weight(.medium))
                        }
                        ForEach(Array(draft.test.problems.enumerated()), id: \.offset) { _, problem in
                            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(CaiporaTheme.danger)
                        }
                        Text(draft.edit.rule.name).font(.headline)
                        ForEach(Array(draft.edit.rule.conditions.enumerated()), id: \.offset) { index, condition in
                            let notes = draft.edit.conditionNotes
                            let fallback = "\(localized(condition.kind.label)) \(localized(condition.operator.label)) \(condition.value)"
                            Text("\(index + 1). " + (notes.count == draft.edit.rule.conditions.count ? notes[index] : fallback))
                                .font(.subheadline)
                        }
                        ForEach(draft.test.results, id: \.file) { result in
                            Divider()
                            HStack {
                                Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(result.passed ? CaiporaTheme.success : CaiporaTheme.danger)
                                Text(result.file).font(.headline)
                                Spacer()
                                Text(result.shouldMatch ? "Should match" : "Should skip").foregroundStyle(.secondary)
                            }
                            if let reason = result.reason { Text(reason).font(.subheadline) }
                            if let preview = result.preview {
                                RulePreviewBreakdown(rulePreview: preview, showsRuleName: false)
                            }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 6)
                }
            }
        }
    }
}
