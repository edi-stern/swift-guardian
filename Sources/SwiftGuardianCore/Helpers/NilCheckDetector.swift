import SwiftSyntax
import SwiftParser
import Foundation

public enum NilCheckDetector {
    public static func isGuarded(
        expression: String,
        source: String,
        around line: Int,
        radius: Int = 3
    ) -> Bool {
        let variableName = extractVariableName(from: expression)
        guard !variableName.isEmpty else { return false }

        let lines = source.components(separatedBy: "\n")
        let start = max(0, line - 1 - radius)
        let end = min(lines.count - 1, line - 1 + radius)
        let contextSource = lines[start...end].joined(separator: "\n")

        let wrappedSource = "func __context__() {\n\(contextSource)\n}"
        let tree = Parser.parse(source: wrappedSource)
        let visitor = NilCheckVisitor(variableName: variableName)
        visitor.walk(tree)
        return visitor.isGuarded
    }
    
    /// Sets `isGuarded` on every force unwrap that has a nil check nearby. Other finding
    /// types are returned unchanged, since a nil check does not apply to them.
    public static func markGuarded(_ findings: [Finding], in source: String) -> [Finding] {
        findings.map { finding in
            guard finding.type == .forceUnwrap else { return finding }
            return finding.update(isGuarded: isGuarded(expression: finding.expression, source: source, around: finding.line))
        }
    }

    public static func extractVariableName(from expression: String) -> String{
        expression
            .replacingOccurrences(of: "!", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
