import SwiftSyntax

/// Flags `@unchecked Sendable` (or `@unchecked Swift.Sendable`) in a type's or extension's
/// conformance list. `@unchecked` on any other protocol is out of scope.
public final class UncheckedSendableVisitor: SyntaxVisitor {
    public private(set) var findings: [Finding] = []
    private let locationConverter: SourceLocationConverter

    public init(locationConverter: SourceLocationConverter) {
        self.locationConverter = locationConverter
        super.init(viewMode: .all)
    }

    override public func visitPost(_ node: AttributedTypeSyntax) {
        guard node.parent?.is(InheritedTypeSyntax.self) == true,
              ["Sendable", "Swift.Sendable"].contains(node.baseType.trimmedDescription),
              node.attributes.contains(where: {
                  $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "unchecked"
              })
        else { return }

        let location = node.startLocation(converter: locationConverter)
        let typeName = Self.conformingTypeName(of: node).map { "\($0): " } ?? ""
        findings.append(Finding(
            line: location.line,
            column: location.column,
            expression: typeName + node.trimmedDescription,
            type: .uncheckedSendable
        ))
    }

    /// The name of the type or extension whose inheritance clause contains `node`.
    private static func conformingTypeName(of node: AttributedTypeSyntax) -> String? {
        guard let declaration = node.parent?.parent?.parent?.parent else { return nil }
        if let decl = declaration.as(ClassDeclSyntax.self) { return decl.name.text }
        if let decl = declaration.as(StructDeclSyntax.self) { return decl.name.text }
        if let decl = declaration.as(EnumDeclSyntax.self) { return decl.name.text }
        if let decl = declaration.as(ActorDeclSyntax.self) { return decl.name.text }
        if let decl = declaration.as(ProtocolDeclSyntax.self) { return decl.name.text }
        if let decl = declaration.as(ExtensionDeclSyntax.self) { return decl.extendedType.trimmedDescription }
        return nil
    }
}
