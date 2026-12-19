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
import AppKit
import UniformTypeIdentifiers
import CaiporaCore

/// Settings → AI: "Generate Code" in script actions and "Review with AI" in
/// the rule editor. Off by default; nothing is sent anywhere until the user
/// presses one of them.
struct AISettingsPane: View {
    @EnvironmentObject var model: AppModel
    @State private var apiKey = ""
    @State private var keySaved = false
    @State private var showingModels = false
    @State private var confirmingForget = false
    /// What the last export or import did, or why it failed.
    @State private var transferStatus: (text: String, failed: Bool)?

    var body: some View {
        Group {
            SectionLabel(title: "AI Features")
            CaiporaCard {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Create and edit rules with AI")
                            .font(.headline)
                            .foregroundStyle(Color.primary)
                        Text("Describe a new rule, request changes, review suggestions or generate a script. AI only runs when you ask.")
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("AI features", isOn: enabledBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
            }

            if model.aiSettings.enabled {
                SectionLabel(title: "Service")
                CaiporaCard {
                    VStack(alignment: .leading, spacing: 10) {
                        row("Service") {
                            Picker("Service", selection: providerBinding) {
                                ForEach(AIProvider.allCases, id: \.self) { provider in
                                    Text(provider.label).tag(provider)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                        if let cli = model.aiSettings.provider.cli {
                            row("Model") {
                                CaiporaTextField(placeholder: localized("CLI default"), text: modelBinding)
                            }
                            CLILoginView(cli: cli).id(cli)
                        } else {
                            row("Address") {
                                CaiporaTextField(placeholder: "https://…/v1", text: baseURLBinding)
                            }
                            row("Model") {
                                HStack(spacing: 6) {
                                    CaiporaTextField(placeholder: "Model ID", text: modelBinding)
                                    Button {
                                        showingModels = true
                                    } label: {
                                        Image(systemName: "chevron.up.chevron.down")
                                    }
                                    .help("Choose from the models this service offers")
                                    .accessibilityLabel("Choose a model")
                                    .popover(isPresented: $showingModels, arrowEdge: .bottom) {
                                        AIModelListPopover(
                                            settings: model.aiSettings,
                                            apiKey: apiKey,
                                            selected: model.aiSettings.model
                                        ) { id in
                                            model.updateAISettings { $0.model = id }
                                            showingModels = false
                                        }
                                    }
                                }
                            }
                            row("API key") {
                                HStack {
                                    SecureField("Paste your API key", text: $apiKey)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit(saveKey)
                                    Button(keySaved ? "Saved" : "Save", action: saveKey)
                                        .disabled(keySaved)
                                }
                            }
                            if let url = model.aiSettings.provider.keyPageURL {
                                Link("Get an API key…", destination: url)
                                    .font(.subheadline)
                            }
                        }
                    }
                    .padding(14)
                }

                SectionLabel(title: "Review Memory")
                CaiporaCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Remember reviews")
                                    .font(.headline)
                                    .foregroundStyle(Color.primary)
                                Text("Caipora keeps review goals, suggestions, decisions, replies and rules on this Mac. Earlier reviews are history only. The current Test takes priority.")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("Remember reviews", isOn: Binding(get: { model.rememberReviews }, set: { model.setRememberReviews($0) }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                        HStack {
                            Text(model.rememberedReviewCount == 0
                                 ? "No reviews remembered."
                                 : "\(model.rememberedReviewCount) review\(model.rememberedReviewCount == 1 ? "" : "s") remembered (up to \(RuleReviewMemory.maximumStoredRecords); the oldest are forgotten first).")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                            Spacer()
                            Button("Import…", action: importReviews)
                                .help("Add the reviews exported from another Mac; ones this Mac already has keep their newest version")
                            Button("Export…", action: exportReviews)
                                .disabled(model.rememberedReviewCount == 0)
                                .help("Save the remembered reviews to a file, to import them on another Mac")
                            Button("Forget Reviews…") { confirmingForget = true }
                                .disabled(model.rememberedReviewCount == 0)
                        }
                        if let transferStatus {
                            Text(transferStatus.text)
                                .font(.subheadline)
                                .foregroundStyle(transferStatus.failed ? CaiporaTheme.danger : Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(14)
                }
                .alert(
                    "Forget \(model.rememberedReviewCount) remembered review\(model.rememberedReviewCount == 1 ? "" : "s")?",
                    isPresented: $confirmingForget
                ) {
                    Button("Forget Reviews", role: .destructive) { model.forgetReviews() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Review with AI will no longer know the goals, replies and decisions of your earlier reviews, and can't be given them back. Your rules aren't changed.")
                }

                SectionLabel(title: "Privacy")
                CaiporaCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Generate Code sends your description, script language, macOS version and installed tool names.")
                        Text("AI rule requests include the draft, scripts, folder path, system and tool information, your request and replies. Upload passwords are removed.")
                        Text("You confirm example names and optional text excerpts before sending. Test results can include captures beyond the excerpts and planned paths. Each draft can trigger up to three corrections.")
                        Text("Analyze also shares other rules in this folder and, if enabled, up to four earlier reviews, which may include paths from other folders.")
                        Text("API keys stay in Keychain. Command-line tools manage sign-in. Check rules and scripts before saving. They run with your permissions.")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(14)
                }
            }
        }
        .onAppear(perform: loadKey)
        .onChange(of: model.aiSettings.provider) { loadKey() }
        .onChange(of: apiKey) { keySaved = !apiKey.isEmpty && apiKey == AIKeychain.key(for: model.aiSettings.provider) }
    }

    private func exportReviews() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: RuleReviewMemoryTransfer.fileExtension) ?? .json]
        panel.nameFieldStringValue = "Caipora Review Memory.\(RuleReviewMemoryTransfer.fileExtension)"
        panel.prompt = "Export"
        panel.message = "The file holds your review goals, replies and rules (without upload passwords). Keep it private."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try model.exportReviews(to: url)
            transferStatus = ("Exported \(count) review\(count == 1 ? "" : "s") to “\(url.lastPathComponent)”. On your other Mac, choose Import… here.", false)
        } catch {
            transferStatus = ("Couldn't export the reviews: \(error.localizedDescription)", true)
        }
    }

    private func importReviews() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // Files exported by earlier builds (.forelmemory) import too.
        panel.allowedContentTypes = [RuleReviewMemoryTransfer.fileExtension, RuleReviewMemoryTransfer.legacyFileExtension]
            .map { UTType(filenameExtension: $0) ?? .json } + [.json]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try model.importReviews(from: url)
            transferStatus = (count == 0
                ? "Nothing new: this Mac already remembers every review in “\(url.lastPathComponent)”."
                : "Imported \(count) review\(count == 1 ? "" : "s") from “\(url.lastPathComponent)”.", false)
        } catch let error as RuleReviewMemoryTransfer.ImportError {
            transferStatus = (error.description, true)
        } catch {
            transferStatus = ("Couldn't import the reviews: \(error.localizedDescription)", true)
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(localized(title))
                .font(.callout)
                .foregroundStyle(Color.primary)
                .frame(width: 70, alignment: .leading)
            content()
        }
    }

    private func loadKey() {
        apiKey = AIKeychain.key(for: model.aiSettings.provider)
        keySaved = !apiKey.isEmpty
    }

    private func saveKey() {
        if AIKeychain.setKey(apiKey, for: model.aiSettings.provider) {
            keySaved = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            model.alertTitle = "Couldn't save the API key"
            model.errorMessage = "macOS didn't let Caipora store the key in your Keychain. Check Keychain Access, then try again."
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.aiSettings.enabled }, set: { value in model.updateAISettings { $0.enabled = value } })
    }

    private var providerBinding: Binding<AIProvider> {
        Binding(
            get: { model.aiSettings.provider },
            set: { provider in
                model.updateAISettings { settings in
                    settings.provider = provider
                    settings.baseURL = provider.defaultBaseURL
                    settings.model = provider.defaultModel
                }
            }
        )
    }

    private var baseURLBinding: Binding<String> {
        Binding(get: { model.aiSettings.baseURL }, set: { value in model.updateAISettings { $0.baseURL = value } })
    }

    private var modelBinding: Binding<String> {
        Binding(get: { model.aiSettings.model }, set: { value in model.updateAISettings { $0.model = value } })
    }
}

private struct CLILoginView: View {
    let cli: AICommandLine
    @State private var attempt = 0
    @State private var checking = true
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if checking {
                    ProgressView().controlSize(.small)
                    Text("Checking login…")
                } else if problem == nil {
                    Label(cli == .codex ? "ChatGPT connected" : "Claude connected", systemImage: "checkmark.circle")
                        .foregroundStyle(CaiporaTheme.success)
                } else {
                    Label("Check CLI setup", systemImage: "exclamationmark.triangle")
                }
                Spacer()
                Button("Check Again") { attempt += 1 }
                    .disabled(checking)
            }
            if let path = cli.executable {
                Text(path).font(.caption.monospaced()).textSelection(.enabled)
            }
            if let problem {
                Text(problem).foregroundStyle(CaiporaTheme.danger).textSelection(.enabled)
            }
            Text("Uses the CLI signed in on this Mac. Requests go to its provider and count toward your plan limits. No API key is needed here.")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: attempt) {
            checking = true
            problem = nil
            do {
                try await cli.checkLogin()
            } catch let error as ScriptGenerationError {
                problem = error.message
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            checking = false
        }
    }
}

/// The models the service offers, fetched when the popover opens. Typing a
/// model ID in the field keeps working for services that don't list them.
private struct AIModelListPopover: View {
    let settings: AISettings
    let apiKey: String
    let selected: String
    let choose: (String) -> Void

    @State private var models: [String]?
    @State private var errorMessage: String?
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Button("Try Again") { Task { await load() } }
            } else if let models {
                TextField("Filter", text: $filter)
                    .textFieldStyle(.roundedBorder)
                let shown = filtered(models)
                if shown.isEmpty {
                    Text("No models match “\(filter)”.")
                        .font(.callout)
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shown, id: \.self) { id in
                                Button { choose(id) } label: {
                                    HStack {
                                        Image(systemName: "checkmark")
                                            .opacity(id == selected ? 1 : 0)
                                        Text(id)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 0)
                                    }
                                    .font(.callout)
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else {
                ProgressView("Loading models…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(width: 300, height: errorMessage == nil ? 320 : nil)
        .task { await load() }
    }

    private func filtered(_ models: [String]) -> [String] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return models }
        return models.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    private func load() async {
        errorMessage = nil
        models = nil
        do {
            models = try await ScriptGenerator.listModels(settings: settings, apiKey: apiKey)
        } catch let error as ScriptGenerationError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
