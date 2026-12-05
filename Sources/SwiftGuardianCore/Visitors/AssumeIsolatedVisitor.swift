import SwiftSyntax

/// Flags calls to `assumeIsolated` on an actor or global actor, e.g.
/// `MainActor.assumeIsolated { … }` or `database.assumeIsolated { … }`.
public final class AssumeIsolatedVisitor: SyntaxVisitor {
    public private(set) var findings: [Finding] = []
    private let locationConverter: SourceLocationConverter

    public init(locationConverter: SourceLocationConverter) {
        self.locationConverter = locationConverter
        super.init(viewMode: .all)
    }

    override public func visitPost(_ node: FunctionCallExprSyntax) {
        guard let callee = node.calledExpression.as(MemberAccessExprSyntax.self),
              callee.base != nil,
              callee.declName.baseName.text == "assumeIsolated"
        else { return }

        let location = node.startLocation(converter: locationConverter)
        // The callee only: the closure body may be long, and editing it must not make the
        // finding look new to `verify`.
        findings.append(Finding(
            line: location.line,
            column: location.column,
            expression: callee.trimmedDescription,
            type: .assumeIsolated
        ))
    }
}
