import Foundation
import Testing
@testable import CaiporaCore

struct AICommandLineTests {
    private func executable(in dir: TempDir, script: String) throws -> String {
        let path = dir.file("test cli", contents: "#!/bin/sh\nset -eu\n" + script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        return path
    }

    @Test(arguments: [AIProvider.codexCLI, .claudeCode])
    func draftAndReplyUseTheCLIWithoutAPIKeys(_ provider: AIProvider) async throws {
        let dir = TempDir()
        let answer = #"""
        {"rule":{"name":"PDFs","enabled":true,"conditionMatch":"all","recursionDepth":0,"conditionGroups":[{"match":"all","conditions":[{"kind":"extension","operator":"is","value":"pdf"}]}],"actions":[{"kind":"sort_into_subfolder","params":{"subfolder":"PDFs"}}]},"explanation":"Organized."}
        """#
        let claude = try JSONSerialization.data(withJSONObject: ["result": answer, "is_error": false])
        let path = try executable(in: dir, script: """
        case "$*" in
          "login status") echo 'Logged in using ChatGPT' >&2; exit 0 ;;
          *"auth status --json") echo '{"loggedIn":true,"authMethod":"claude.ai"}'; exit 0 ;;
        esac
        test -z "${OPENAI_API_KEY-}${ANTHROPIC_API_KEY-}${CODEX_HOME-}"
        case "$*" in *injection*|*secret*) exit 9 ;; esac
        cat > '\(dir.path)/prompt'
        case "$*" in
          *"--sandbox read-only"*"--disable shell_tool"*"--model test-model"*) echo '\(answer)' > answer; echo 'unrelated output' ;;
          *"--strict-mcp-config --tools  --permission-mode dontAsk"*"--model test-model"*) echo '\(String(decoding: claude, as: UTF8.self))' ;;
          *) exit 1 ;;
        esac
        """)
        let db = try Database(path: ":memory:")
        let settings = AISettings(enabled: true, provider: provider, model: "test-model")
        try settings.save(to: db)
        #expect(AISettings.load(from: db) == settings)
        #expect(RuleReviewer.serviceHost(settings) == provider.label)
        let base = Rule(folderId: "folder", name: "New Rule")
        try await AICommandLine.$executableOverride.withValue(path) {
            let (edit, thread) = try await RuleReviewer.draft(
                rule: base, folderPath: "/tmp/Example", creating: true,
                goal: "PDFs $(touch '\(dir.path)/injection')", settings: settings, apiKey: "secret")
            #expect(thread.mode == .create)
            #expect(edit.rule.id == base.id && edit.rule.folderId == base.folderId)
            #expect(edit.rule.name == "PDFs" && !edit.rule.enabled)
            #expect(edit.rule.actions.first?.kind == .sortIntoSubfolder)
            let (reply, _) = try await RuleReviewer.reply("Repeat", to: thread, rule: base, settings: settings, apiKey: "")
            guard case .edit(let next) = reply else { Issue.record("Expected a draft"); return }
            #expect(next.rule.name == "PDFs" && !next.rule.enabled)
        }
        let prompt = try String(contentsOfFile: dir.path + "/prompt", encoding: .utf8)
        #expect(prompt.contains("injection") && prompt.contains("Organized.") && prompt.contains("Repeat"))
        #expect(!prompt.contains("secret"))
        #expect(!FileManager.default.fileExists(atPath: dir.path + "/injection"))
    }

    @Test func rejectsMissingLoginAPIKeyAndInvalidModelBeforeSubmitting() async throws {
        let dir = TempDir()
        let path = try executable(in: dir, script: """
        case "$*" in
          "login status") echo "Logged in using an API key" >&2 ;;
          *"auth status --json") echo '{"loggedIn":false}' ;;
          *) touch '\(dir.path)/sent' ;;
        esac
        """)
        await AICommandLine.$executableOverride.withValue(path) {
            for cli in [AICommandLine.codex, .claude] {
                await #expect(throws: ScriptGenerationError.self) {
                    try await cli.complete(messages: [], model: "")
                }
                await #expect(throws: ScriptGenerationError.self) {
                    try await cli.complete(messages: [], model: "--other-option")
                }
            }
        }
        #expect(!FileManager.default.fileExists(atPath: dir.path + "/sent"))
    }

    @Test func existingAIControlsUseTheSelectedCLIAndRejectErrors() async throws {
        let dir = TempDir()
        let path = try executable(in: dir, script: """
        if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
        cat > prompt
        if grep -q 'review file-automation rules' prompt; then
            echo '{"summary":"Check the extension","suggestions":[]}' > answer
        elif grep -q 'failure-case' prompt; then
            cat prompt >&2
            echo 'usage limit' >&2
            exit 1
        else
            echo 'echo "sample"' > answer
        fi
        """)
        let settings = AISettings(enabled: true, provider: .codexCLI)
        try await AICommandLine.$executableOverride.withValue(path) {
            let (analysis, _) = try await RuleReviewer.review(rule: Rule(folderId: "folder", name: "PDFs"),
                folderPath: nil, otherRules: [], settings: settings, apiKey: "")
            #expect(analysis.summary == "Check the extension")
            let script = try await ScriptGenerator.generate(description: "Print sample", language: .shell(.bash),
                                                            settings: settings, apiKey: "")
            #expect(script == #"echo "sample""#)
            do {
                _ = try await ScriptGenerator.generate(description: "failure-case private text", language: .shell(.bash),
                                                       settings: settings, apiKey: "")
                Issue.record("Expected a CLI failure")
            } catch let error as ScriptGenerationError {
                #expect(!error.message.contains("private text"))
            }
        }
    }

    @Test func cancelAndTimeoutStopTheProcess() async throws {
        let dir = TempDir()
        let path = try executable(in: dir, script: "exec /bin/sleep 30")
        await AICommandLine.$executableOverride.withValue(path) {
            await #expect(throws: ScriptGenerationError.self) {
                try await AICommandLine.codex.run(arguments: [], timeout: 0.1)
            }
            let task = Task { try await AICommandLine.claude.run(arguments: [], timeout: 10) }
            try? await Task.sleep(for: .milliseconds(150))
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test func editedDraftPreservesCaseOptionThroughDatabasePreviewManualAndWatcher() throws {
        let dir = TempDir()
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = Rule(folderId: folder.id, name: "Original", enabled: true)
        rule.conditions = [makeCondition(.name, .contains, "report", ruleId: rule.id, caseInsensitive: true)]
        rule.actions = [makeAction(.rename, .object(["pattern": .string("before.txt")]), ruleId: rule.id)]
        try db.insertRule(rule)
        #expect(RuleReviewer.json(for: rule).contains("caseInsensitive"))
        let content = #"""
        {"rule":{"name":"Different","enabled":false,"conditionMatch":"all","conditionGroups":[{"match":"all","conditions":[{"kind":"name","operator":"contains","value":"report"}]}],"actions":[{"kind":"rename","params":{"pattern":"after.txt"}}]}}
        """#
        let edit = try RuleReviewer.edit(fromContent: content, rule: rule)
        #expect(edit.rule.name == rule.name && edit.rule.enabled)
        #expect(try db.listRules(folderId: folder.id).first?.actions.first?.params["pattern"]?.stringValue == "before.txt")
        try db.saveRule(edit.rule, sharingWith: [])
        let saved = try db.listRules(folderId: folder.id)
        #expect(saved.count == 1 && saved.first?.conditions.first?.caseInsensitive == true)
        let file = dir.file("REPORT.txt")
        let target = dir.path + "/after.txt"
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: saved, root: dir.path)?.rules.first?.actions.first?.targetPath == target)
        #expect(!FileManager.default.fileExists(atPath: target))
        let run = RuleEngine.run(path: file, depth: 0, rules: saved, batchId: "manual", root: dir.path)
        #expect(run.history.first?.status == .applied)
        try FileManager.default.moveItem(atPath: target, toPath: file)
        WatcherCoordinator(db: db).handle(path: file)
        #expect(FileManager.default.fileExists(atPath: target))
        #expect(try db.listHistory().map(\.ruleId) == [rule.id])
    }

    @Test func directDraftRejectsMissingGoalsAndBrokenRulesAndHidesUploadCredentials() throws {
        var rule = Rule(folderId: "folder", name: "Upload")
        rule.actions = [makeAction(.upload, .object([ActionParam.uploadURL: .string("sftp://me:secret@host.test/in/")]))]
        let thread = try RuleReviewer.draftConversation(rule: rule, folderPath: nil, creating: false, goal: "Only PDFs")
        #expect(!thread.messages.contains { $0.content.contains("secret") })
        #expect(throws: ScriptGenerationError.self) {
            try RuleReviewer.draftConversation(rule: rule, folderPath: nil, creating: false, goal: "  ")
        }
        for malformed in [#"{"rule":"oops"}"#, #"{"rule":{"actions":[{"kind":"ignore"}]}}"#] {
            #expect(throws: ScriptGenerationError.self) { try RuleReviewer.edit(fromContent: malformed, rule: rule) }
        }
    }

    // Explicit opt-in only. Uses a synthetic request and no watched folders.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAIPORA_TEST_AI_CLI"] != nil))
    func installedCLI() async throws {
        let provider: AIProvider = ProcessInfo.processInfo.environment["CAIPORA_TEST_AI_CLI"] == "claude" ? .claudeCode : .codexCLI
        let settings = AISettings(enabled: true, provider: provider)
        let base = Rule(folderId: "fixture", name: "New Rule")
        let (draft, _) = try await RuleReviewer.draft(rule: base, folderPath: nil, creating: true,
            goal: "Para arquivos com extensão pdf, use sort_into_subfolder com subpasta Comprovantes.", settings: settings, apiKey: "")
        #expect(!draft.rule.enabled && draft.rule.name != "New Rule")
        #expect(draft.rule.actions.first?.params["subfolder"]?.stringValue == "Comprovantes")
        let (edit, _) = try await RuleReviewer.draft(rule: draft.rule, folderPath: nil, creating: false,
            goal: "Altere apenas o destino para a subpasta Recibos.", settings: settings, apiKey: "")
        #expect(edit.rule.id == base.id && edit.rule.name == draft.rule.name)
        #expect(edit.rule.actions.first?.params["subfolder"]?.stringValue == "Recibos")
    }
}
