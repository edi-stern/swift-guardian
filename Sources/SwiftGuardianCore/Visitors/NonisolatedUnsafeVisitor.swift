import SwiftSyntax

/// Flags the `nonisolated(unsafe)` modifier. Plain `nonisolated` is fine and not reported.
public final class NonisolatedUnsafeVisitor: SyntaxVisitor {
    public private(set) var findings: [Finding] = []
    private let locationConverter: SourceLocationConverter

    public init(locationConverter: SourceLocationConverter) {
        self.locationConverter = locationConverter
        super.init(viewMode: .all)
    }

    override public func visitPost(_ node: DeclModifierSyntax) {
        guard node.name.text == "nonisolated", node.detail?.detail.text == "unsafe" else { return }

        var expression = "nonisolated(unsafe)"
        if let variable = node.parent?.parent?.as(VariableDeclSyntax.self) {
            expression += " \(variable.bindingSpecifier.text)"
            if let pattern = variable.bindings.first?.pattern {
                expression += " \(pattern.trimmedDescription)"
            }
        }
        let location = node.startLocation(converter: locationConverter)
        findings.append(Finding(
            line: location.line,
            column: location.column,
            expression: expression,
            type: .nonisolatedUnsafe
        ))
    }
}
