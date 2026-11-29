import Foundation

// Machine-readable output for `--format json`, `rules` and `verify`.
// Consumed by the MCP server and CI; keep field names stable (add, never rename).

public extension FindingType {
    /// Stable identifier used in JSON output.
    var ruleID: String {
        switch self {
        case .forceUnwrap: return "force_unwrap"
        case .forceTry: return "force_try"
        case .forceCast: return "force_cast"
        }
    }

    var explanation: String {
        switch self {
        case .forceUnwrap: return "`value!` crashes the app at runtime if the optional is nil."
        case .forceTry: return "`try!` crashes the app at runtime if the call throws."
        case .forceCast: return "`as!` crashes the app at runtime if the value has a different type."
        }
    }

    var safeAlternative: String {
        switch self {
        case .forceUnwrap: return "Use `guard let` / `if let`, optional chaining, or `??` with a sensible default."
        case .forceTry: return "Use `do { try … } catch { … }`, or `try?` when failure can be ignored safely."
        case .forceCast: return "Use `as?` with `guard let` / `if let`, and handle the failure case."
        }
    }
}

public struct RuleInfo: Encodable, Equatable {
    public let id: String
    public let name: String
    public let explanation: String
    public let safeAlternative: String

    public init(_ type: FindingType) {
        id = type.ruleID
        name = type.displayName
        explanation = type.explanation
        safeAlternative = type.safeAlternative
    }
}

public struct FindingReport: Encodable, Equatable {
    public let file: String
    public let line: Int
    public let column: Int
    public let rule: String
    public let expression: String
    /// True when a nil check was detected near a force unwrap.
    public let guarded: Bool
    public let message: String

    public init(file: String, finding: Finding) {
        self.file = file
        line = finding.line
        column = finding.column
        rule = finding.type.ruleID
        expression = finding.expression
        guarded = finding.isGuarded
        message = finding.type.explanation
    }
}

public struct AnalysisReport: Encodable {
    public let tool = "swift-guardian"
    /// "path" (a file or directory) or "diff" (only lines changed since a git ref).
    public let mode: String
    public let filesScanned: Int
    public let findings: [FindingReport]
    /// Count per rule id, e.g. ["force_unwrap": 3].
    public let summary: [String: Int]

    public init(mode: String, filesScanned: Int, findings: [FindingReport]) {
        self.mode = mode
        self.filesScanned = filesScanned
        self.findings = findings
        self.summary = findings.reduce(into: [:]) { $0[$1.rule, default: 0] += 1 }
    }
}

public enum JSONOutput {
    public static func string<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return #"{"error":"could not encode output"}"#
        }
        return text
    }
}
