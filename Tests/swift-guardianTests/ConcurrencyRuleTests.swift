import Testing
import Foundation
@testable import SwiftGuardianCore

// MARK: - Helpers

/// Lines of a fixture that end with `// FLAG`: exactly the lines the rule must report.
private func flaggedLines(in source: String) -> [Int] {
    source.components(separatedBy: "\n").enumerated()
        .filter { $0.element.hasSuffix("// FLAG") }
        .map { $0.offset + 1 }
}

/// Fails the test if it is ever asked for a fix; records what it was asked about otherwise.
final class RecordingFixProvider: FixProvider {
    private(set) var askedAbout: [FindingType] = []
    let response: String

    init(response: String) {
        self.response = response
    }

    func proposeFix(for finding: Finding, excerpt _: String, range _: ClosedRange<Int>, feedback _: String?) async throws -> String {
        askedAbout.append(finding.type)
        return response
    }
}

let concurrencyTypes: [FindingType] = [.uncheckedSendable, .nonisolatedUnsafe, .assumeIsolated, .mainSync]

// MARK: - Detection (fixtures)

@Suite("Concurrency rules")
struct ConcurrencyRuleTests {

    @Test(arguments: [
        ("unchecked_sendable", FindingType.uncheckedSendable),
        ("nonisolated_unsafe", FindingType.nonisolatedUnsafe),
        ("assume_isolated", FindingType.assumeIsolated),
        ("main_sync", FindingType.mainSync),
    ])
    func reportsExactlyTheFlaggedLines(fixture: String, type: FindingType) throws {
        let source = try fixtureSource(fixture)
        let expected = flaggedLines(in: source)
        let findings = Analyzer.analyze(source: source)

        #expect(!expected.isEmpty)
        #expect(findings.filter { $0.type == type }.map(\.line) == expected)
        // Comments, strings and look-alikes must not show up as any other rule either.
        #expect(findings.filter { $0.type != type }.isEmpty)
    }

    @Test func uncheckedSendableExpressionNamesTheType() {
        let source = """
        final class Cache: @unchecked Sendable {}
        extension Legacy: @unchecked Sendable {}
        """
        #expect(Analyzer.analyze(source: source).map(\.expression) == [
            "Cache: @unchecked Sendable",
            "Legacy: @unchecked Sendable",
        ])
    }

    @Test func nonisolatedUnsafeExpressionNamesTheVariable() {
        let source = """
        nonisolated(unsafe) var counter = 0
        enum Config { nonisolated(unsafe) static let shared = Config() }
        """
        let findings = Analyzer.analyze(source: source)
        #expect(findings.map(\.expression) == [
            "nonisolated(unsafe) var counter",
            "nonisolated(unsafe) let shared",
        ])
        #expect(findings.first?.column == 1)
    }

    @Test func callRulesReportTheCalleeOnly() {
        let source = """
        func f(db: Database) {
            MainActor.assumeIsolated {
                work()
            }
            db.assumeIsolated { _ in }
            DispatchQueue.main.sync(execute: work)
        }
        """
        let findings = Analyzer.analyze(source: source)
        #expect(findings.map(\.expression) == [
            "MainActor.assumeIsolated",
            "db.assumeIsolated",
            "DispatchQueue.main.sync",
        ])
        #expect(findings.map(\.line) == [2, 5, 6])
        #expect(findings.first?.column == 5)
    }

    @Test func plainSendableAndOtherUncheckedAttributesAreIgnored() {
        let source = """
        struct A: Sendable {}
        final class B: @unchecked SomeProtocol {}
        final class C: @preconcurrency Sendable {}
        """
        #expect(Analyzer.analyze(source: source).isEmpty)
    }

    @Test func aliasedMainQueueIsAKnownLimitation() {
        // Syntax-only detection: documented in the README, pinned here so a change is noticed.
        let source = "let q = DispatchQueue.main\nq.sync {}"
        #expect(Analyzer.analyze(source: source).isEmpty)
    }
}

// MARK: - Rule metadata

@Suite("Rule metadata")
struct RuleMetadataTests {

    @Test func crashSafetyRulesAreRemediable() {
        for type in [FindingType.forceUnwrap, .forceTry, .forceCast] {
            #expect(type.category == .crashSafety)
            #expect(type.isRemediable)
        }
    }

    @Test func concurrencyRulesAreDetectionOnly() {
        for type in concurrencyTypes {
            #expect(type.category == .concurrency)
            #expect(!type.isRemediable)
        }
    }

    @Test func everyRuleHasAOneLineWhy() {
        for type in FindingType.allCases {
            #expect(!type.why.isEmpty)
            #expect(!type.why.contains("\n"))
        }
    }

    @Test func ruleIDsAreSnakeCase() {
        #expect(FindingType.allCases.map(\.ruleID) == [
            "force_unwrap", "force_try", "force_cast",
            "unchecked_sendable", "nonisolated_unsafe", "assume_isolated", "main_sync",
        ])
    }
}

// MARK: - Remediation never touches concurrency findings

@Suite("Concurrency remediation")
struct ConcurrencyRemediationTests {

    @Test func concurrencyFindingsAreNeverSentToTheFixProvider() async {
        let source = """
        final class Cache: @unchecked Sendable {}
        nonisolated(unsafe) var counter = 0
        func f() {
            MainActor.assumeIsolated {}
            DispatchQueue.main.sync {}
        }
        """
        let provider = RecordingFixProvider(response: "")
        let report = await RemediationEngine(provider: provider, contextRadius: 0).run(source: source)
        #expect(provider.askedAbout.isEmpty)
        #expect(report.outcomes.isEmpty)
        #expect(report.fixedSource == source)
    }

    @Test func crashSafetyFindingsInTheSameFileAreStillFixed() async {
        let source = "final class Cache: @unchecked Sendable {}\nlet a: Int? = 1\nlet b = a!"
        let provider = RecordingFixProvider(response: "let b = a ?? 0")
        let report = await RemediationEngine(provider: provider, contextRadius: 0).run(source: source)
        #expect(provider.askedAbout == [.forceUnwrap])
        #expect(report.verifiedCount == 1)
        #expect(report.remainingRemediableFindings.isEmpty)
        #expect(report.remainingFindings.map(\.type) == [.uncheckedSendable])
    }

    @Test func aFixMayNotRemoveAConcurrencyFindingAsASideEffect() throws {
        let source = "nonisolated(unsafe) var cache: [String: Int] = [:]\nlet b = a!"
        let target = try #require(Analyzer.analyze(source: source).first { $0.type == .forceUnwrap })
        let patched = "var cache: [String: Int] = [:]\nlet b = a ?? 0"
        #expect(FixVerifier.verify(original: source, patched: patched, target: target)
            == .rejected(.changedDetectionOnlyCode([.nonisolatedUnsafe])))
    }

    @Test func remediableFilterKeepsOnlyCrashSafetyFindings() {
        let findings = Analyzer.analyze(source: "final class C: @unchecked Sendable {}\nlet b = a!")
        #expect(findings.remediable.map(\.type) == [.forceUnwrap])
    }
}

// MARK: - verify: only findings new compared with the original fail no_new_findings

@Suite("Verify with existing escape hatches")
struct VerifyNewFindingsTests {

    private func gate(_ name: String, in result: PatchVerification) -> GateStatus? {
        result.gates.first { $0.name == name }?.status
    }

    @Test func existingUncheckedSendableStaysPatchable() async {
        let original = """
        import Foundation

        final class Cache: @unchecked Sendable {
            var items: [String: URL] = [:]
        }

        func load(s: String) -> URL {
            return URL(string: s)!
        }
        """
        let patched = """
        import Foundation

        final class Cache: @unchecked Sendable {
            var items: [String: URL] = [:]
        }

        func load(s: String) -> URL? {
            guard let url = URL(string: s) else { return nil }
            return url
        }
        """
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(result.verified)
        #expect(gate("no_new_findings", in: result) == .passed)
        #expect(result.remainingFindings.map(\.rule) == ["unchecked_sendable"])
    }

    @Test func editingInsideAnExistingMainSyncIsNotANewFinding() async {
        let original = "func f() {\n    DispatchQueue.main.sync {\n        old()\n    }\n}"
        let patched = "func f() {\n    DispatchQueue.main.sync {\n        old()\n        log()\n    }\n}"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .passed)
    }

    @Test func movingCodeAroundAnExistingFindingIsNotNew() async {
        // Line numbers change, rule + expression do not.
        let original = "nonisolated(unsafe) var counter = 0\nlet b = a!"
        let patched = "import Foundation\n\n// Shared counter\nnonisolated(unsafe) var counter = 0\nlet b = a ?? 0\nprint(a)"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .passed)
    }

    @Test func addingAnUncheckedSendableIsRejected() async {
        let original = "final class Cache {\n    var items: [String] = []\n}"
        let patched = "final class Cache: @unchecked Sendable {\n    var items: [String] = []\n}"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(!result.verified)
        #expect(gate("no_new_findings", in: result) == .failed)
        let detail = result.gates.first { $0.name == "no_new_findings" }?.detail ?? ""
        #expect(detail.contains("@unchecked Sendable"))
    }

    @Test func addingASecondCopyOfAnExistingPatternIsRejected() async {
        let original = "func f() {\n    DispatchQueue.main.sync {}\n}"
        let patched = "func f() {\n    DispatchQueue.main.sync {}\n    DispatchQueue.main.sync {}\n}"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .failed)
    }

    @Test func swappingOneForceUnwrapForAnotherIsRejected() async {
        let original = "let b = a!\nprint(c)"
        let patched = "let b = a ?? 0\nprint(c!)"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .failed)
    }

    @Test func fixingAnInnerPatternDoesNotMakeTheOuterOneNew() async {
        let original = "func f(s: String) throws {\n    let d = try! Data(contentsOf: URL(string: s)!)\n    print(d)\n}"
        let patched = "func f(s: String) throws {\n    guard let url = URL(string: s) else { return }\n    let d = try! Data(contentsOf: url)\n    print(d)\n}"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .passed)
        #expect(result.verified)
    }

    @Test func whitespaceOnlyChangesToAnExistingFindingAreNotNew() async {
        let original = "let x = try! load( a )"
        let patched = "let x = try! load(a)\nprint(x)"
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(gate("no_new_findings", in: result) == .passed)
    }
}

// MARK: - JSON snapshot (new fields are additive; the contract with the MCP server)

@Suite("Concurrency JSON")
struct ConcurrencyJSONTests {

    @Test func analysisReportSnapshot() {
        let source = """
        final class Cache: @unchecked Sendable {}
        nonisolated(unsafe) var counter = 0
        func f() {
            MainActor.assumeIsolated {}
            DispatchQueue.main.sync {}
            let b = a!
        }
        """
        let findings = Analyzer.analyze(source: source).map { FindingReport(file: "a.swift", finding: $0) }
        let json = JSONOutput.string(AnalysisReport(mode: "path", filesScanned: 1, findings: findings))
        #expect(json == Self.expectedReport)
    }

    @Test func rulesOutputCarriesCategoryWhyAndRemediation() throws {
        let json = JSONOutput.string(FindingType.allCases.map(RuleInfo.init))
        let rules = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        #expect(rules.count == 7)
        for rule in rules {
            // Existing fields are still there.
            for key in ["id", "name", "explanation", "safeAlternative", "category", "why", "remediation"] {
                #expect(rule[key] is String, "missing \(key) in \(rule["id"] ?? "?")")
            }
        }
        let byID = Dictionary(uniqueKeysWithValues: rules.map { ($0["id"] as! String, $0) })
        #expect(byID["force_unwrap"]?["category"] as? String == "crash-safety")
        #expect(byID["force_unwrap"]?["remediation"] as? String == "supported")
        #expect(byID["main_sync"]?["category"] as? String == "concurrency")
        #expect(byID["main_sync"]?["remediation"] as? String == "unsupported")
    }

    static let expectedReport = #"""
    {
      "filesScanned" : 1,
      "findings" : [
        {
          "category" : "concurrency",
          "column" : 20,
          "expression" : "Cache: @unchecked Sendable",
          "file" : "a.swift",
          "guarded" : false,
          "line" : 1,
          "message" : "`@unchecked Sendable` tells the compiler to trust that the type is thread-safe without checking it.",
          "remediation" : "unsupported",
          "rule" : "unchecked_sendable",
          "why" : "Turns off data-race checking for the whole type, so any unprotected mutable state is a race the compiler won't report."
        },
        {
          "category" : "concurrency",
          "column" : 1,
          "expression" : "nonisolated(unsafe) var counter",
          "file" : "a.swift",
          "guarded" : false,
          "line" : 2,
          "message" : "`nonisolated(unsafe)` lets any thread read and write this variable with no isolation check.",
          "remediation" : "unsupported",
          "rule" : "nonisolated_unsafe",
          "why" : "Opts the variable out of isolation checking, so concurrent access is a data race the compiler won't report."
        },
        {
          "category" : "concurrency",
          "column" : 5,
          "expression" : "MainActor.assumeIsolated",
          "file" : "a.swift",
          "guarded" : false,
          "line" : 4,
          "message" : "`assumeIsolated` asserts at runtime that the code already runs on the actor, and crashes if it does not.",
          "remediation" : "unsupported",
          "rule" : "assume_isolated",
          "why" : "Replaces a compile-time isolation check with a runtime trap."
        },
        {
          "category" : "concurrency",
          "column" : 5,
          "expression" : "DispatchQueue.main.sync",
          "file" : "a.swift",
          "guarded" : false,
          "line" : 5,
          "message" : "`DispatchQueue.main.sync` blocks the current thread until the main queue runs the block.",
          "remediation" : "unsupported",
          "rule" : "main_sync",
          "why" : "Deadlocks when called on the main thread, and blocks the calling thread everywhere else."
        },
        {
          "category" : "crash-safety",
          "column" : 13,
          "expression" : "a!",
          "file" : "a.swift",
          "guarded" : false,
          "line" : 6,
          "message" : "`value!` crashes the app at runtime if the optional is nil.",
          "remediation" : "supported",
          "rule" : "force_unwrap",
          "why" : "Turns a missing value into a crash instead of a handled case."
        }
      ],
      "mode" : "path",
      "summary" : {
        "assume_isolated" : 1,
        "force_unwrap" : 1,
        "main_sync" : 1,
        "nonisolated_unsafe" : 1,
        "unchecked_sendable" : 1
      },
      "tool" : "swift-guardian"
    }
    """#
}
