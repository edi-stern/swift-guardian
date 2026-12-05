import Testing
import Foundation
@testable import SwiftGuardianCore

// MARK: - DiffParser

@Suite struct DiffParserTests {
    @Test func parsesAddedAndChangedLinesOnTheNewSide() {
        let diff = """
        diff --git a/Sources/App/ViewModel.swift b/Sources/App/ViewModel.swift
        --- a/Sources/App/ViewModel.swift
        +++ b/Sources/App/ViewModel.swift
        @@ -10,0 +11,2 @@ final class ViewModel {
        +    let a = b!
        +    let c = d!
        @@ -40 +42 @@ func load() {
        -    old
        +    new
        """
        let lines = DiffParser.changedLines(in: diff)
        #expect(lines["Sources/App/ViewModel.swift"] == [11, 12, 42])
    }

    @Test func ignoresPureDeletionsAndDeletedFiles() {
        let diff = """
        --- a/Gone.swift
        +++ /dev/null
        @@ -1,3 +0,0 @@
        -a
        -b
        -c
        --- a/Kept.swift
        +++ b/Kept.swift
        @@ -5,2 +4,0 @@
        -x
        -y
        """
        let lines = DiffParser.changedLines(in: diff)
        #expect(lines["Gone.swift"] == nil)
        #expect(lines["Kept.swift"] == nil)
    }

    @Test func handlesPathsWithSpaces() {
        let diff = """
        +++ b/Best In Town/Features/Home.swift
        @@ -1 +1 @@
        """
        #expect(DiffParser.changedLines(in: diff)["Best In Town/Features/Home.swift"] == [1])
    }
}

// MARK: - PatchVerifier

@Suite struct PatchVerifierTests {
    let original = """
    import Foundation

    func load(s: String) -> URL {
        return URL(string: s)!
    }
    """

    private func gate(_ name: String, in result: PatchVerification) -> GateStatus? {
        result.gates.first { $0.name == name }?.status
    }

    @Test func acceptsASafeRewrite() async {
        let patched = """
        import Foundation

        func load(s: String) -> URL? {
            guard let url = URL(string: s) else { return nil }
            return url
        }
        """
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(result.verified)
        #expect(result.findingsBefore == 1)
        #expect(result.findingsAfter == 0)
        #expect(gate("type_checks", in: result) == .skipped)
        #expect(result.compiled == false)
    }

    @Test func rejectsDeletingTheCode() async {
        let patched = """
        import Foundation

        func load(s: String) -> URL? {
            return nil
        }
        """
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(!result.verified)
        #expect(gate("code_preserved", in: result) == .failed)
    }

    @Test func rejectsTradingOneUnsafePatternForAnother() async {
        let patched = """
        import Foundation

        func load(s: String) -> URL {
            return try! makeURL(s)
        }
        """
        let result = await PatchVerifier.verify(original: original, patched: patched, fileName: "a.swift", compileCheck: nil)
        #expect(!result.verified)
        #expect(gate("no_new_findings", in: result) == .failed)
    }

    @Test func rejectsAnUnchangedFile() async {
        let result = await PatchVerifier.verify(original: original, patched: original, fileName: "a.swift", compileCheck: nil)
        #expect(!result.verified)
        #expect(gate("changed", in: result) == .failed)
    }
}

// MARK: - JSON shape (field names are a contract with the MCP server)

@Suite struct JSONReportTests {
    @Test func analysisReportHasStableFieldNames() throws {
        let finding = Finding(line: 3, column: 7, expression: "x!", type: .forceUnwrap)
        let report = AnalysisReport(mode: "path", filesScanned: 1, findings: [FindingReport(file: "a.swift", finding: finding)])
        let json = JSONOutput.string(report)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        #expect(object["tool"] as? String == "swift-guardian")
        #expect(object["filesScanned"] as? Int == 1)
        #expect((object["summary"] as? [String: Int])?["force_unwrap"] == 1)
        let first = try #require((object["findings"] as? [[String: Any]])?.first)
        #expect(first["rule"] as? String == "force_unwrap")
        #expect(first["line"] as? Int == 3)
        #expect(first["guarded"] as? Bool == false)
        // Added in 0.2.0 (additive only).
        #expect(first["category"] as? String == "crash-safety")
        #expect(first["remediation"] as? String == "supported")
        #expect((first["why"] as? String)?.isEmpty == false)
    }

    @Test func everyRuleIsListed() {
        #expect(FindingType.allCases.map(RuleInfo.init).map(\.id) == [
            "force_unwrap", "force_try", "force_cast",
            "unchecked_sendable", "nonisolated_unsafe", "assume_isolated", "main_sync",
        ])
    }
}
