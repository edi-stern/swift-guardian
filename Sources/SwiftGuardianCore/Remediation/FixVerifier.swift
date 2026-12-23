/// Why a proposed fix was not accepted.
public enum RejectionReason: Equatable, CustomStringConvertible {
    case providerError(String)
    case unparseableResponse
    case patchOutOfRange
    case unchanged
    case syntaxError
    case findingNotResolved
    case introducedFindings([FindingType])
    case verificationCommandFailed
    case removedCode([String])
    case newCompilerErrors([String])
    case changedDetectionOnlyCode([FindingType])

    public var description: String {
        switch self {
        case .providerError(let message): return "the fix provider failed: \(message)"
        case .unparseableResponse: return "the response did not contain usable Swift code"
        case .patchOutOfRange: return "the patch did not fit the requested lines"
        case .unchanged: return "the code was returned unchanged"
        case .syntaxError: return "the patched file no longer parses as valid Swift"
        case .findingNotResolved: return "the unsafe pattern is still present"
        case .introducedFindings(let types):
            let names = types.map(\.displayName).joined(separator: ", ")
            return "the fix introduced new unsafe patterns: \(names)"
        case .verificationCommandFailed: return "the verification command (build or tests) failed"
        case .removedCode(let references):
            return "the fix deleted code instead of making it safe (no longer used: \(references.joined(separator: ", ")))"
        case .newCompilerErrors(let errors):
            return "the patched file has new compiler errors: \(errors.prefix(3).joined(separator: "; "))"
        case .changedDetectionOnlyCode(let types):
            let names = types.map(\.displayName).joined(separator: ", ")
            return "the fix removed code that is reported but not auto-fixed (\(names)); leave it unchanged"
        }
    }
}

public enum VerificationResult: Equatable {
    case verified
    case rejected(RejectionReason)
}

/// Checks a patched source against the original with the same rules that found the issue:
/// the file must still parse, the target finding must be gone, nothing new may appear, and
/// the code the finding was part of must still be there.
public enum FixVerifier {
    public static func verify(original: String, patched: String, target: Finding) -> VerificationResult {
        guard patched != original else { return .rejected(.unchanged) }

        if Analyzer.hasSyntaxErrors(patched) && !Analyzer.hasSyntaxErrors(original) {
            return .rejected(.syntaxError)
        }

        let before = countsByType(Analyzer.analyze(source: original))
        let after = countsByType(Analyzer.analyze(source: patched))

        let introduced = FindingType.allCases.filter { (after[$0] ?? 0) > (before[$0] ?? 0) }
        if !introduced.isEmpty { return .rejected(.introducedFindings(introduced)) }

        // Concurrency findings are detection-only: a fix for another finding must not touch them.
        let removedDetectionOnly = FindingType.allCases
            .filter { !$0.isRemediable && (after[$0] ?? 0) < (before[$0] ?? 0) }
        if !removedDetectionOnly.isEmpty { return .rejected(.changedDetectionOnlyCode(removedDetectionOnly)) }

        guard (after[target.type] ?? 0) < (before[target.type] ?? 0) else {
            return .rejected(.findingNotResolved)
        }

        let removed = PreservationCheck.removedReferences(original: original, patched: patched, target: target)
        if !removed.isEmpty { return .rejected(.removedCode(removed)) }
        return .verified
    }

    /// Counting by type (not by exact text) keeps the check stable when fixing an inner
    /// pattern changes the text of an outer one, e.g. `try! Data(contentsOf: URL(string: s)!)`.
    static func countsByType(_ findings: [Finding]) -> [FindingType: Int] {
        findings.reduce(into: [:]) { $0[$1.type, default: 0] += 1 }
    }
}
