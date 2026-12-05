import SwiftSyntax

/// Flags `DispatchQueue.main.sync` calls. `async`, other queues and `sync` methods on other
/// types are not reported. Syntax-only: an alias such as `let q = DispatchQueue.main` is not
/// followed (documented limitation).
public final class MainSyncVisitor: SyntaxVisitor {
    public private(set) var findings: [Finding] = []
    private let locationConverter: SourceLocationConverter

    public init(locationConverter: SourceLocationConverter) {
        self.locationConverter = locationConverter
        super.init(viewMode: .all)
    }

    override public func visitPost(_ node: FunctionCallExprSyntax) {
        guard let callee = node.calledExpression.as(MemberAccessExprSyntax.self),
              callee.declName.baseName.text == "sync",
              let queue = callee.base?.as(MemberAccessExprSyntax.self),
              queue.declName.baseName.text == "main",
              let type = queue.base,
              ["DispatchQueue", "Dispatch.DispatchQueue"].contains(type.trimmedDescription.filter { !$0.isWhitespace })
        else { return }

        let location = node.startLocation(converter: locationConverter)
        findings.append(Finding(
            line: location.line,
            column: location.column,
            expression: callee.trimmedDescription,
            type: .mainSync
        ))
    }
}
