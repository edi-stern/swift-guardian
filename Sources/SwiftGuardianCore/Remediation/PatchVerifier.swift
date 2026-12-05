import Foundation

public enum GateStatus: String, Encodable {
    case passed, failed, skipped
}

public struct GateResult: Encodable, Equatable {
    public let name: String
    public let status: GateStatus
    public let detail: String?
}

public struct PatchVerification: Encodable {
    /// True when no gate failed. A skipped type check still counts as verified;
    /// check `compiled` to know whether the compiler actually ran.
    public let verified: Bool
    public let compiled: Bool
    public let gates: [GateResult]
    public let findingsBefore: Int
    public let findingsAfter: Int
    public let remainingFindings: [FindingReport]
}

/// Verifies a whole-file patch written by someone else (typically a coding agent), with the
/// same gates as `--fix`: still parses, no unsafe pattern that the original did not have, flagged code preserved rather
/// than deleted, and (when available) no new compiler errors. Unlike `FixVerifier` it does not
/// need to know which finding the patch targeted.
public enum PatchVerifier {
    public static func verify(
        original: String,
        patched: String,
        fileName: String,
        compileCheck: CompileCheck?
    ) async -> PatchVerification {
        var gates: [GateResult] = []

        let changed = patched != original
        gates.append(GateResult(
            name: "changed",
            status: changed ? .passed : .failed,
            detail: changed ? nil : "the patched file is identical to the original"
        ))

        let parses = !(Analyzer.hasSyntaxErrors(patched) && !Analyzer.hasSyntaxErrors(original))
        gates.append(GateResult(
            name: "parses",
            status: parses ? .passed : .failed,
            detail: parses ? nil : "the patched file no longer parses as valid Swift"
        ))

        let beforeFindings = Analyzer.analyze(source: original, fileName: fileName)
        let afterFindings = Analyzer.analyze(source: patched, fileName: fileName)
        // Only findings that are new compared with the original fail, so files that already
        // contain escape hatches (e.g. an existing `@unchecked Sendable`) stay patchable.
        let introduced = NewFindings.introduced(before: beforeFindings, after: afterFindings)
        gates.append(GateResult(
            name: "no_new_findings",
            status: introduced.isEmpty ? .passed : .failed,
            detail: introduced.isEmpty ? nil
                : "new unsafe patterns: " + introduced
                    .map { "\($0.type.displayName) `\($0.expression)` (line \($0.line))" }
                    .joined(separator: ", ")
        ))

        // Every finding that was rewritten away must keep the calls and names it used,
        // so "fixing" by deleting the line fails.
        var removed = Set<String>()
        for finding in beforeFindings
        where !afterFindings.contains(where: { $0.type == finding.type && $0.expression == finding.expression }) {
            removed.formUnion(PreservationCheck.removedReferences(original: original, patched: patched, target: finding))
        }
        gates.append(GateResult(
            name: "code_preserved",
            status: removed.isEmpty ? .passed : .failed,
            detail: removed.isEmpty ? nil : "no longer used: " + removed.sorted().joined(separator: ", ")
        ))

        var compiled = false
        if let compileCheck {
            if let errors = await compileCheck.newErrors(original: original, patched: patched) {
                compiled = true
                gates.append(GateResult(
                    name: "type_checks",
                    status: errors.isEmpty ? .passed : .failed,
                    detail: errors.isEmpty ? nil : errors.prefix(3).joined(separator: "; ")
                ))
            } else {
                gates.append(GateResult(name: "type_checks", status: .skipped, detail: "the compiler could not run on this file"))
            }
        } else {
            gates.append(GateResult(name: "type_checks", status: .skipped, detail: "type checking disabled or xcrun not available"))
        }

        return PatchVerification(
            verified: !gates.contains { $0.status == .failed },
            compiled: compiled,
            gates: gates,
            findingsBefore: beforeFindings.count,
            findingsAfter: afterFindings.count,
            remainingFindings: afterFindings.map { FindingReport(file: fileName, finding: $0) }
        )
    }
}
