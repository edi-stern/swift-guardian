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
        case .uncheckedSendable: return "unchecked_sendable"
        case .nonisolatedUnsafe: return "nonisolated_unsafe"
        case .assumeIsolated: return "assume_isolated"
        case .mainSync: return "main_sync"
        }
    }

    var explanation: String {
        switch self {
        case .forceUnwrap: return "`value!` crashes the app at runtime if the optional is nil."
        case .forceTry: return "`try!` crashes the app at runtime if the call throws."
        case .forceCast: return "`as!` crashes the app at runtime if the value has a different type."
        case .uncheckedSendable:
            return "`@unchecked Sendable` tells the compiler to trust that the type is thread-safe without checking it."
        case .nonisolatedUnsafe:
            return "`nonisolated(unsafe)` lets any thread read and write this variable with no isolation check."
        case .assumeIsolated:
            return "`assumeIsolated` asserts at runtime that the code already runs on the actor, and crashes if it does not."
        case .mainSync:
            return "`DispatchQueue.main.sync` blocks the current thread until the main queue runs the block."
        }
    }

    var safeAlternative: String {
        switch self {
        case .forceUnwrap: return "Use `guard let` / `if let`, optional chaining, or `??` with a sensible default."
        case .forceTry: return "Use `do { try … } catch { … }`, or `try?` when failure can be ignored safely."
        case .forceCast: return "Use `as?` with `guard let` / `if let`, and handle the failure case."
        case .uncheckedSendable:
            return "Make the type checkably Sendable (immutable `let` state, a value type or an `actor`), or protect its state with `Mutex` and document why `@unchecked` is still needed."
        case .nonisolatedUnsafe:
            return "Use a `let` of a Sendable type, isolate the variable to an actor (e.g. `@MainActor`), or wrap it in `Mutex`."
        case .assumeIsolated:
            return "Mark the caller with the actor (e.g. `@MainActor`), or hop to it with `await` / `Task { @MainActor in … }`."
        case .mainSync:
            return "Use `DispatchQueue.main.async`, or `await MainActor.run { … }` from async code."
        }
    }

    /// One line on why the pattern matters.
    var why: String {
        switch self {
        case .forceUnwrap: return "Turns a missing value into a crash instead of a handled case."
        case .forceTry: return "Turns a recoverable error into a crash."
        case .forceCast: return "Turns an unexpected type into a crash."
        case .uncheckedSendable:
            return "Turns off data-race checking for the whole type, so any unprotected mutable state is a race the compiler won't report."
        case .nonisolatedUnsafe:
            return "Opts the variable out of isolation checking, so concurrent access is a data race the compiler won't report."
        case .assumeIsolated: return "Replaces a compile-time isolation check with a runtime trap."
        case .mainSync: return "Deadlocks when called on the main thread, and blocks the calling thread everywhere else."
        }
    }

    /// Shown instead of a Claude suggestion for detection-only findings.
    var detectionOnlyNote: String {
        "\(category.rawValue), detection only: \(why)\nSafer: \(safeAlternative)"
    }

    /// "supported" when `--fix` may generate a fix, "unsupported" for detection-only rules.
    var remediation: String {
        isRemediable ? "supported" : "unsupported"
    }
}

public struct RuleInfo: Encodable, Equatable {
    public let id: String
    public let name: String
    public let explanation: String
    public let safeAlternative: String
    /// Added in 0.2.0: "crash-safety" or "concurrency".
    public let category: String
    /// Added in 0.2.0: one line on why the pattern matters.
    public let why: String
    /// Added in 0.2.0: "supported" or "unsupported" (detection only).
    public let remediation: String

    public init(_ type: FindingType) {
        id = type.ruleID
        name = type.displayName
        explanation = type.explanation
        safeAlternative = type.safeAlternative
        category = type.category.rawValue
        why = type.why
        remediation = type.remediation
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
    /// Added in 0.2.0: "crash-safety" or "concurrency".
    public let category: String
    /// Added in 0.2.0: one line on why the pattern matters.
    public let why: String
    /// Added in 0.2.0: "supported" or "unsupported" (not sent to AI remediation).
    public let remediation: String

    public init(file: String, finding: Finding) {
        self.file = file
        line = finding.line
        column = finding.column
        rule = finding.type.ruleID
        expression = finding.expression
        guarded = finding.isGuarded
        message = finding.type.explanation
        category = finding.type.category.rawValue
        why = finding.type.why
        remediation = finding.type.remediation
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
