import Foundation
import Testing
@testable import CaiporaCore

struct TestedRuleDraftTests {
    private func examples(_ root: TempDir, _ names: [String], text: Bool = true) throws -> RuleSamples {
        let files = try names.enumerated().map { index, name in
            try RuleSamples.read(root.path + "/" + name, root: root.path, nested: [], includeText: text, shouldMatch: index < 2)
        }
        return try RuleSamples(root: root.path, nested: [], includeText: text, files: files)
    }

    private func taxBills(_ root: TempDir) throws -> (Rule, RuleSamples) {
        let names = ["scan-01.pdf", "scan-02.pdf", "scan-03.pdf", "scan-04.pdf"]
        let texts = [
            "COTA ÚNICA - IPTU 2025\nINSCRIÇÃO: 0.590.654-0\nPAGAMENTOS EM PARCELAS - COTA 01",
            "Cota Unica – IPTU 2026\nInscrição : 1.234.567-8\nPagamentos em parcelas - Cota 01",
            "CERTIDÃO DE ELEMENTOS CADASTRAIS\nIPTU 2025\nINSCRIÇÃO: 0.590.654-0",
            "COTA ÚNICA - IPTU 2025\nINSCRIÇÃO: sem número"
        ]
        for (name, text) in zip(names, texts) { makeTextPDF(at: root.path + "/" + name, text: text, fontSize: 14) }
        var base = makeRule(name: "IPTU")
        base.conditions = [
            makeCondition(.extension_, .is, "pdf", ruleId: base.id),
            makeCondition(.contents, .matchesRegex, #"INSCRIÇÃO IMOBILIÁRIA: (?<inscricao>\d+)"#, ruleId: base.id)
        ]
        base.actions = [makeAction(.rename, .object(["pattern": .string("IPTU {inscricao}")]), ruleId: base.id)]
        return (base, try examples(root, names))
    }

    private func answer(_ rule: Rule) -> String {
        #"{"rule":\#(RuleJSON.encode(rule)),"explanation":"Updated."}"#
    }

    private func corrected(_ base: Rule) -> Rule {
        var draft = base
        draft.conditions = [
            makeCondition(.extension_, .is, "pdf"),
            makeCondition(.contents, .matchesRegex, #"(?i)cota\s+[uú]nica\s*[-–]\s*iptu\s+(?<ano>\d{4})"#),
            makeCondition(.contents, .matchesRegex, #"(?i)inscri[çc][ãa]o\s*:\s*(?<inscricao>\d\.\d{3}\.\d{3}-\d)"#)
        ]
        draft.actions = [
            makeAction(.rename, .object(["pattern": .string("IPTU {ano} {inscricao}")])),
            makeAction(.sortIntoSubfolder, .object(["subfolder": .string("Guias")]), position: 1)
        ]
        return draft
    }

    @Test func failedTaxRuleCorrectsItselfUsingLocalTestsAndKeepsIdentity() async throws {
        let root = TempDir()
        let (base, samples) = try taxBills(root)
        let thread = try RuleReviewer.draftConversation(rule: base, folderPath: root.path, creating: false, goal: "Corrigir carnês de IPTU")
        var overlyBroad = corrected(base)
        overlyBroad.conditions.remove(at: 1)
        overlyBroad.actions[0].params = .object(["pattern": .string("IPTU {inscricao}")])
        let result = try await RuleReviewer.correctDraft(rule: base, conversation: thread, samples: samples) { conversation in
            let message = try #require(conversation.messages.last?.content)
            if conversation.messages.count == 2 {
                #expect(message.contains("0.590.654-0") && message.contains("Before editing") && message.contains("failedConditions"))
                return answer(overlyBroad)
            }
            #expect(message.contains("scan-03.pdf") && message.contains("Unexpected match"))
            #expect(message.contains("0.590.654-0") && message.contains("Guias/IPTU 0.590.654-0.pdf"))
            return answer(corrected(base))
        }
        #expect(result.test.passed && result.attempts == 2)
        #expect(result.edit.rule.id == base.id)
        #expect(result.test.results.first?.preview?.captures["inscricao"] == "0.590.654-0")
        #expect(result.test.results.first?.preview?.actions.last?.targetPath == root.path + "/Guias/IPTU 2025 0.590.654-0.pdf")
        #expect(!FileManager.default.fileExists(atPath: root.path + "/Guias"))
        #expect(result.test.results.suffix(2).allSatisfy { $0.preview?.actions.isEmpty == true })
    }

    @Test func createFromDocumentsAndRoundTripThroughAllPaths() async throws {
        let root = TempDir()
        let folder = WatchedFolder(path: root.path)
        let base = Rule(folderId: folder.id, name: "New Rule")
        let first = root.file("A.txt", contents: "CONTRATO DE LOCAÇÃO\nCódigo: 982")
        let second = root.file("B.txt", contents: "Contrato de locac\u{0327}a\u{0303}o\nCódigo: 357")
        let other = root.file("C.txt", contents: "Contrato de venda\nCódigo: 784")
        let samples = try examples(root, ["A.txt", "B.txt", "C.txt"])
        let thread = try RuleReviewer.draftConversation(rule: base, folderPath: root.path, creating: true, goal: "Organizar os contratos de locação")
        let proposal = makeRule(name: "Locação", conditions: [
            makeCondition(.contents, .matchesRegex, #"contrato\s+de\s+locação"#, caseInsensitive: true),
            makeCondition(.contents, .matchesRegex, #"Código:\s*(?<codigo>\d+)"#)
        ], actions: [makeAction(.rename, .object(["pattern": .string("Contrato {codigo}")]))])
        let result = try await RuleReviewer.correctDraft(rule: base, conversation: thread, samples: samples) { _ in answer(proposal) }
        #expect(result.test.passed && !result.edit.rule.enabled && result.edit.rule.name == "Locação")
        let db = try Database(path: ":memory:")
        try db.insertFolder(folder)
        var enabled = result.edit.rule
        enabled.enabled = true
        try db.insertRule(enabled)
        let rules = try db.listRules(folderId: folder.id)
        #expect(RuleEngine.previewFile(path: first, depth: 0, rules: rules)?.rules.first?.actions.first?.targetPath == root.path + "/Contrato 982.txt")
        #expect(RuleEngine.run(path: first, depth: 0, rules: rules, batchId: "manual", root: root.path).history.first?.status == .applied)
        let watcher = WatcherCoordinator(db: db)
        watcher.handle(path: second)
        watcher.handle(path: other)
        #expect(FileManager.default.fileExists(atPath: root.path + "/Contrato 357.txt"))
        #expect(FileManager.default.fileExists(atPath: other))
        #expect(try db.listHistory().count == 1)
    }

    @Test func nameOnlyRejectsContentAndCorrectsInvalidOrEmptyPatterns() async throws {
        let root = TempDir()
        let names = ["Recibo-01.txt", "recibo-02.txt", "Recibo-03.csv", "outro.txt"]
        for name in names { _ = root.file(name, contents: "PRIVATE SENTINEL") }
        let samples = try examples(root, names, text: false)
        let base = Rule(folderId: "f", name: "New Rule")
        let thread = try RuleReviewer.draftConversation(rule: base, folderPath: root.path, creating: true, goal: "Recibos TXT só pelo nome")
        var proposal = makeRule(name: "Recibos", actions: [makeAction(.rename, .object(["pattern": .string("Doc-{id}")]))])
        let result = try await RuleReviewer.correctDraft(rule: base, conversation: thread, samples: samples) { conversation in
            let prompt = conversation.messages.map(\.content).joined()
            #expect(!prompt.contains("PRIVATE SENTINEL"))
            let attempt = (conversation.messages.count - 2) / 2
            switch attempt {
            case 0: return "{}"
            case 1: proposal.conditions = [makeCondition(.contents, .matchesRegex, #"(?<id>\d+)"#)]
            case 2: proposal.conditions = [makeCondition(.name, .matchesRegex, #"(?<id>\d*)"#)]
            default:
                #expect(conversation.messages.last?.content.contains("Regex matches empty") == true)
                proposal.conditions = [makeCondition(.extension_, .is, "txt"), makeCondition(.name, .matchesRegex, #"^recibo-(?<id>\d+)$"#, caseInsensitive: true)]
            }
            return answer(proposal)
        }
        #expect(result.test.passed && result.attempts == 4)
        #expect(result.test.results.first?.preview?.actions.first?.targetPath == root.path + "/Doc-01.txt")
        #expect(samples.files.allSatisfy { $0.excerpt == nil && $0.strategy == nil })
        for sample in samples.files {
            let attrs = try FileManager.default.attributesOfItem(atPath: sample.path)
            let key = ContentExtractor.CacheKey(path: sample.path, size: try #require(attrs[.size] as? UInt64),
                                                modified: try #require(attrs[.modificationDate] as? Date))
            #expect(ContentExtractor.ExtractionCache.lookup(key) == nil)
        }
    }

    @Test func suggestedFilesRespectScopeConsentAndExcerptLimit() throws {
        let root = TempDir()
        let document = "Inscrição IPTU " + String(repeating: "á", count: 3_000) + "UNSHARED"
        _ = root.dir("Entrada")
        _ = root.file("Entrada/scan-a.txt", contents: document)
        _ = root.file("Entrada/scan-b.txt", contents: document)
        _ = root.file("outro.txt", contents: "nota fiscal")
        let nested = root.dir("Outras regras")
        let excluded = root.file("Outras regras/IPTU.txt", contents: document)
        let link = root.path + "/IPTU-link.txt"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: excluded)
        let rule = makeRule(name: "IPTU", enabled: false, recursionDepth: 1)
        let files = try RuleSamples.suggest(for: rule, goal: "inscrição IPTU", root: root.path, nested: [nested], includeText: true)
        #expect(files.map(\.relativeName).sorted() == ["Entrada/scan-a.txt", "Entrada/scan-b.txt", "outro.txt"])
        #expect(files.map(\.shouldMatch) == [true, true, false])
        let samples = try RuleSamples(root: root.path, nested: [nested], includeText: true, files: files)
        #expect(samples.files.first?.excerpt?.count == 3_000)
        #expect(!samples.message.contains("UNSHARED") && !samples.message.contains(root.path))
        for item in [link, excluded] {
            #expect(throws: ScriptGenerationError.self) {
                try RuleSamples.read(item, root: root.path, nested: [nested], includeText: true, shouldMatch: false)
            }
        }
        #expect(throws: ScriptGenerationError.self) {
            try RuleSamples(root: root.path, nested: [], includeText: true, files: [files[0], files[0]])
        }
        _ = root.file("Entrada/scan-a.txt", contents: "changed")
        #expect(throws: ScriptGenerationError.self) { try samples.checkFiles() }
    }

    @Test func localTestSupersedesOnlyContradictedHistoryAndPersistsTheVerdict() throws {
        let root = TempDir()
        let (base, samples) = try taxBills(root)
        let review = RuleReview(summary: "", suggestions: [])
        var old = RuleReviewRecord(rule: base, folderPath: root.path, goal: "OBSOLETE", review: review)
        old.finish(.saved, savedRule: base)
        var working = RuleReviewRecord(rule: base, folderPath: root.path, goal: "CURRENT", review: review)
        working.finish(.saved, savedRule: corrected(base))
        let checked = try samples.checkedHistory([old, working], for: base)
        #expect(checked[0].supersededByTest == true)
        #expect(checked[1].supersededByTest == nil)
        let db = try Database(path: ":memory:")
        for entry in checked { try db.saveReviewRecord(entry) }
        let prompt = try #require(RuleReviewMemory.promptSection(try db.getReviewRecords(), currentRuleId: base.id))
        #expect(prompt.contains("SUPERSEDED") && !prompt.contains("OBSOLETE") && prompt.contains("CURRENT"))
        try db.deleteAllReviewRecords()
        #expect(try db.countReviewRecords() == 0)
    }

    @Test func neverAcceptsFourFailedDraftsOrLosesTheLastTestOnReply() async throws {
        let root = TempDir()
        for name in ["a.txt", "b.txt", "c.csv"] { _ = root.file(name) }
        let samples = try examples(root, ["a.txt", "b.txt", "c.csv"], text: false)
        let rule = makeRule(name: "txt", actions: [makeAction(.rename, .object(["pattern": .string("new-{name}")]))])
        let thread = try RuleReviewer.draftConversation(rule: rule, folderPath: root.path, creating: true, goal: "Only TXT")
        var calls = 0
        let result = try await RuleReviewer.correctDraft(rule: rule, conversation: thread, samples: samples) { _ in
            calls += 1
            return answer(rule)
        }
        #expect(calls == 4 && !result.test.passed && !result.edit.rule.enabled)
        let followUp = try result.replying("Somente TXT")
        #expect(followUp.messages.last?.content.contains("Unexpected match") == true)
    }

    @Test func emptyMatchesAndOptionalGroupsNeedCorrectionEvenWhenExamplesHappenToPass() throws {
        let root = TempDir()
        for name in ["A1.txt", "A2.txt"] { _ = root.file(name) }
        let samples = try examples(root, ["A1.txt", "A2.txt"], text: false)
        var rule = makeRule(name: "Select A", conditions: [makeCondition(.name, .matchesRegex, "(?=A)")],
                            actions: [makeAction(.rename, .object(["pattern": .string("new-{name}")]))])
        #expect(try !samples.test(rule).passed)
        rule.conditions = [makeCondition(.name, .matchesRegex, #"^A(?:(?<number>\d+))?$"#)]
        rule.actions[0].params = .object(["pattern": .string("new-{number}")])
        #expect(try !samples.test(rule).passed)
        rule.actions[0].params = .object(["pattern": .string("new-{number|unknown}")])
        #expect(try samples.test(rule).passed)
    }

    // Synthetic examples only. The normal suite runs without any provider.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAIPORA_TEST_AI_CLI"] == "codex"))
    func installedModelOnThreeScenarios() async throws {
        let root = TempDir()
        let (taxRule, bills) = try taxBills(root)
        let settings = AISettings(enabled: true, provider: .codexCLI)
        let blank = Rule(folderId: "fixture", name: "New Rule")
        _ = root.file("a.txt", contents: "CONTRATO DE LOCAÇÃO\nCódigo: 982")
        _ = root.file("b.txt", contents: "Contrato de locac\u{0327}a\u{0303}o\nCódigo: 357")
        _ = root.file("c.txt", contents: "Contrato de venda\nCódigo: 784")
        let leases = try examples(root, ["a.txt", "b.txt", "c.txt"])
        let names = ["Recibo-01.txt", "recibo-02.txt", "Recibo-03.csv", "outro.txt"]
        for name in names { _ = root.file(name, contents: "SENTINEL") }
        let receipts = try examples(root, names, text: false)
        let cases = [
            (taxRule, bills, "Corrija esta regra para carnês de IPTU em PDF com cota única. Renomeie para IPTU seguido de espaço, ano do documento, espaço e inscrição completa com pontuação. Mova para a subpasta Guias.", "Guias/IPTU 2025 0.590.654-0.pdf"),
            (blank, leases, "Apenas contratos de locação TXT. Renomeie para Contrato seguido de espaço e código do documento, mantendo a extensão.", "Contrato 982.txt"),
            (blank, receipts, "Só pelo nome e extensão, mova os TXT cujo nome começa com Recibo- (ignore maiúsculas) para a subpasta Recibos.", "Recibos/Recibo-01.txt")
        ]
        for (base, samples, goal, expected) in cases {
            let thread = try RuleReviewer.draftConversation(rule: base, folderPath: root.path, creating: base.actions.isEmpty, goal: goal)
            let result = try await RuleReviewer.testedDraft(rule: base, conversation: thread, samples: samples, settings: settings, apiKey: "")
            #expect(result.test.passed)
            #expect(result.test.results.first?.preview?.actions.last?.targetPath == root.path + "/" + expected)
            #expect(!result.edit.conditionNotes.isEmpty)
            print("Synthetic draft \(expected): \(result.attempts) attempt(s), passed: \(result.test.passed)")
            // Optional held-out PDFs are evaluated locally after generation.
            // No paths, results or excerpts from them enter the conversation.
            if base.id == taxRule.id, let directory = ProcessInfo.processInfo.environment["CAIPORA_TEST_IPTU_HOLDOUT"] {
                let paths = try FileManager.default.contentsOfDirectory(atPath: directory).sorted()
                let files = try paths.map { name in
                    try RuleSamples.read(directory + "/" + name, root: directory, nested: [], includeText: true, shouldMatch: name.hasPrefix("match-"))
                }
                let heldOut = try RuleSamples(root: directory, nested: [], includeText: true, files: files)
                let report = try heldOut.test(result.edit.rule)
                let hits = report.results.filter { $0.passed && $0.shouldMatch }.count
                let skips = report.results.filter { $0.passed && !$0.shouldMatch }.count
                print("Held-out local PDFs: \(hits) matches, \(skips) excluded, total \(files.count)")
                let exact = report.results.contains { row in
                    row.preview?.actions.last?.targetPath?.contains("0.590.654-0") == true
                }
                #expect(report.passed)
                #expect(exact)
            }
        }
    }
}
