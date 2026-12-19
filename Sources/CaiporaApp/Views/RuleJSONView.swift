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

import AppKit
import SwiftUI
import CaiporaCore

/// A rule's scope, conditions and actions as JSON — the same compact format
/// Review with AI exchanges with the service — selectable and copyable.
struct RuleJSONView: View {
    let rule: Rule
    @State private var copied = false

    private var json: String { RuleJSON.encode(rule) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ScrollView([.vertical, .horizontal]) {
                Text(json)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CaiporaTheme.surfaceBorder))

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(json, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : "Copy JSON", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .controlSize(.small)
        }
    }
}

/// Editable JSON sheet for viewing/editing an open rule draft, editing a
/// saved rule directly, or creating a new rule from JSON.
struct RuleJSONSheet: View {
    enum Mode {
        case editDraft(rule: Rule, onApply: (Rule) -> Void)
        case editRule(rule: Rule, folderName: String?, linkedFolderCount: Int, onSave: (Rule) throws -> Void, onOpenInEditor: (Rule) -> Void)
        case createRule(folderId: String, folderName: String?, onSave: (Rule) throws -> Void, onOpenInEditor: (Rule) -> Void)
    }

    let mode: Mode
    let onClose: () -> Void

    @State private var jsonText: String
    private let initialJSON: String
    @State private var validationErrors: [String] = []
    @State private var copied = false
    @State private var showingReference = false

    init(mode: Mode, onClose: @escaping () -> Void) {
        self.mode = mode
        self.onClose = onClose
        let initial: String
        switch mode {
        case .editDraft(let rule, _):
            initial = RuleJSON.encode(rule)
        case .editRule(let rule, _, _, _, _):
            initial = RuleJSON.encode(rule)
        case .createRule(let folderId, _, _, _):
            initial = RuleJSON.template(folderId: folderId, name: localized("New Rule"))
        }
        self.initialJSON = initial
        _jsonText = State(initialValue: initial)
    }

    private var hasChanges: Bool { jsonText != initialJSON }

    private var headerTitle: String {
        switch mode {
        case .editDraft: return "Rule as JSON"
        case .editRule: return "Edit Rule as JSON"
        case .createRule: return "New Rule from JSON"
        }
    }

    private var headerSubtitle: String {
        switch mode {
        case .editDraft(let rule, _):
            let name = rule.name.isEmpty ? localized("this rule") : rule.name
            return String(localized: "View or edit “\(name)” as JSON. Changes apply to the editor draft.")
        case .editRule(let rule, let folderName, _, _, _):
            if let folderName, !folderName.isEmpty {
                return folderName
            }
            return String(localized: "Edit “\(rule.name)” as JSON.")
        case .createRule(_, let folderName, _, _):
            if let folderName, !folderName.isEmpty {
                return String(localized: "Create a new rule in “\(folderName)” from JSON.")
            }
            return localized("Create a new rule from JSON.")
        }
    }

    private var footerNote: String {
        switch mode {
        case .editDraft:
            return localized("Upload passwords are hidden and kept when their URL is unchanged.")
        case .editRule(_, _, let linkedFolderCount, _, _):
            let base = localized("Upload passwords are hidden and kept when their URL is unchanged.")
            if linkedFolderCount > 0 {
                let sharing = String(localized: "Saving applies Basics and Conditions to \(linkedFolderCount) other \(linkedFolderCount == 1 ? "folder" : "folders").")
                return "\(base)\n\(sharing)"
            }
            return base
        case .createRule:
            return localized("A password typed in an upload URL is saved in your Keychain when the rule is saved.")
        }
    }

    private var primaryButtonTitle: String {
        switch mode {
        case .editDraft: return "Apply"
        case .editRule: return "Save"
        case .createRule: return "Create Rule"
        }
    }

    private var primaryButtonDisabled: Bool {
        switch mode {
        case .editDraft, .editRule:
            return !hasChanges
        case .createRule:
            return jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var cancelButtonTitle: String {
        switch mode {
        case .editDraft:
            return hasChanges ? "Cancel" : "Close"
        case .editRule, .createRule:
            return "Cancel"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewHeader(title: headerTitle, subtitle: headerSubtitle, systemImage: "curlybraces") {
                Button {
                    showingReference = true
                } label: {
                    Label("Reference", systemImage: "book")
                }
                .buttonStyle(.bordered)
                .help("Show available JSON fields, conditions, actions and tokens")
                .popover(isPresented: $showingReference, arrowEdge: .bottom) {
                    RuleJSONReferencePopover()
                }
            }

            JSONCodeTextView(text: $jsonText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CaiporaTheme.surfaceBorder))
                .onChange(of: jsonText) { _, _ in
                    if !validationErrors.isEmpty {
                        validationErrors = []
                    }
                }

            HStack(spacing: 8) {
                Button {
                    formatJSON()
                } label: {
                    Label("Format", systemImage: "text.alignleft")
                }
                .controlSize(.small)
                .help("Pretty-print and sort JSON keys")

                Button {
                    jsonText = initialJSON
                    validationErrors = []
                } label: {
                    Label("Revert", systemImage: "arrow.uturn.backward")
                }
                .controlSize(.small)
                .disabled(!hasChanges)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(jsonText, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy JSON", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small)
            }

            if !validationErrors.isEmpty {
                ScrollView {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(CaiporaTheme.danger)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(validationErrors.enumerated()), id: \.offset) { _, message in
                                Text(message)
                                    .font(.subheadline)
                                    .foregroundStyle(CaiporaTheme.danger)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 110)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CaiporaTheme.danger.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CaiporaTheme.danger.opacity(0.24)))
            }

            HStack(alignment: .center, spacing: 10) {
                Text(footerNote)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                switch mode {
                case .editRule, .createRule:
                    Button("Open in Editor", action: openInEditor)
                        .buttonStyle(.bordered)
                        .help("Load this JSON into the visual rule editor to test or refine before saving")
                case .editDraft:
                    EmptyView()
                }

                Button(localized(cancelButtonTitle), action: onClose)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)

                Button(action: submit) {
                    Text(localized(primaryButtonTitle)).onAccent()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(primaryButtonDisabled)
            }
        }
        .padding(22)
        .frame(minWidth: 640, idealWidth: 720, maxWidth: .infinity, minHeight: 520, idealHeight: 620, maxHeight: .infinity)
        .background(CaiporaTheme.background)
    }

    private func formatJSON() {
        do {
            jsonText = try RuleJSON.format(jsonText)
            validationErrors = []
        } catch let error as RuleJSONError {
            validationErrors = error.messages
        } catch {
            validationErrors = [error.localizedDescription]
        }
    }

    private func submit() {
        do {
            switch mode {
            case .editDraft(let rule, let onApply):
                let parsed = try RuleJSON.decode(jsonText, applyingTo: rule, requireName: false)
                onApply(parsed)
            case .editRule(let rule, _, _, let onSave, _):
                let parsed = try RuleJSON.decode(jsonText, applyingTo: rule, requireName: true)
                try onSave(parsed)
            case .createRule(let folderId, _, let onSave, _):
                let parsed = try RuleJSON.decodeNew(jsonText, folderId: folderId)
                try onSave(parsed)
            }
        } catch let error as RuleJSONError {
            validationErrors = error.messages
        } catch {
            validationErrors = [String(localized: "Couldn’t save this rule. \(error.localizedDescription)")]
        }
    }

    private func openInEditor() {
        do {
            switch mode {
            case .editRule(let rule, _, _, _, let onOpenInEditor):
                let parsed = try RuleJSON.decode(jsonText, applyingTo: rule, requireName: false)
                onOpenInEditor(parsed)
            case .createRule(let folderId, _, _, let onOpenInEditor):
                let base = Rule(folderId: folderId, name: localized("New Rule"))
                let parsed = try RuleJSON.decode(jsonText, applyingTo: base, requireName: false)
                onOpenInEditor(parsed)
            case .editDraft:
                break
            }
        } catch let error as RuleJSONError {
            validationErrors = error.messages
        } catch {
            validationErrors = [error.localizedDescription]
        }
    }
}

/// Native monospaced AppKit text editor with smart quotes and automatic text
/// substitutions turned off so JSON syntax stays intact while typing.
private struct JSONCodeTextView: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.delegate = context.coordinator
        textView.string = text
        textView.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}

private struct RuleJSONReferencePopover: View {
    private enum Tab: String, CaseIterable {
        case fields = "Fields"
        case conditions = "Conditions"
        case actions = "Actions"
        case tokens = "Tokens"
    }

    @State private var tab: Tab = .fields

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Text(localized(item.rawValue)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch tab {
                    case .fields:
                        fieldsContent
                    case .conditions:
                        ForEach(RuleJSON.conditionReference) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.kind)
                                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                                    Text("(\(localized(item.label)))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("Operators: \(item.operators.joined(separator: ", "))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("Value: \(item.valueFormat)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    case .actions:
                        ForEach(RuleJSON.actionReference) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.kind)
                                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                                    Text("(\(localized(item.label)))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(item.paramsHelp)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    case .tokens:
                        ForEach(RuleJSON.tokenReference) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.token)
                                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                                Text(item.meaning)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("{content:REGEX}")
                                .font(.system(.callout, design: .monospaced).weight(.semibold))
                            Text("First match of REGEX in the file's text (or capture group 1).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("{ai:QUESTION}")
                                .font(.system(.callout, design: .monospaced).weight(.semibold))
                            Text("Value extracted from the file's text using Apple Intelligence.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 4)
            }
        }
        .padding(14)
        .frame(width: 480, height: 420)
    }

    @ViewBuilder
    private var fieldsContent: some View {
        fieldRow("name", "Rule name (required when creating a new rule).")
        Divider()
        fieldRow("enabled", "true or false. New rules default to false.")
        Divider()
        fieldRow("conditionMatch", "\"all\", \"any\", or \"none\" — how conditionGroups combine.")
        Divider()
        fieldRow("recursionDepth", "0 for this folder only, N for N subfolder levels, or null for all subfolders.")
        Divider()
        fieldRow("conditionGroups", "Array of {\"match\": \"all\" | \"any\", \"conditions\": [...]}. Each condition has kind, operator, value, and optional caseInsensitive.")
        Divider()
        fieldRow("actions", "Array of {\"kind\": \"...\", \"params\": {...}} run from top to bottom.")
    }

    private func fieldRow(_ key: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key)
                .font(.system(.callout, design: .monospaced).weight(.semibold))
            Text(localized(description))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
