public struct Finding: Equatable {
    public let line: Int
    public let column: Int
    public let expression: String
    public let type: FindingType
    public let isGuarded: Bool
    
    public init(line: Int, column: Int, expression: String, type: FindingType, isGuarded: Bool = false) {
        self.line = line
        self.column = column
        self.expression = expression
        self.type = type
        self.isGuarded = isGuarded
    }
    
    public func update(isGuarded: Bool) -> Finding {
        .init(line: line, column: column, expression: expression, type: type, isGuarded: isGuarded)
    }
}

public enum FindingType: CaseIterable, Sendable {
    case forceUnwrap
    case forceTry
    case forceCast
    case uncheckedSendable
    case nonisolatedUnsafe
    case assumeIsolated
    case mainSync

    public var displayName: String {
        switch self {
        case .forceUnwrap: return "force unwrap (!)"
        case .forceTry: return "force try (try!)"
        case .forceCast: return "force cast (as!)"
        case .uncheckedSendable: return "unchecked Sendable (@unchecked Sendable)"
        case .nonisolatedUnsafe: return "nonisolated(unsafe)"
        case .assumeIsolated: return "assumeIsolated"
        case .mainSync: return "DispatchQueue.main.sync"
        }
    }

    public var category: RuleCategory {
        switch self {
        case .forceUnwrap, .forceTry, .forceCast: return .crashSafety
        case .uncheckedSendable, .nonisolatedUnsafe, .assumeIsolated, .mainSync: return .concurrency
        }
    }

    /// Whether `--fix` and the suggestion mode may send this finding to Claude. Concurrency
    /// findings are detection-only: the right fix depends on the design, and the easy "fix"
    /// hides the problem instead of solving it.
    public var isRemediable: Bool {
        category == .crashSafety
    }
}

public enum RuleCategory: String, Sendable {
    case crashSafety = "crash-safety"
    case concurrency
}

public extension Sequence where Element == Finding {
    /// Only the findings that may be sent to AI remediation.
    var remediable: [Finding] { filter { $0.type.isRemediable } }
}
