import SwiftSyntax
import SwiftParser

/// Finds the innermost function, initializer, accessor or subscript around a line, so the
/// model can see the signature (is it `async`? does it `throw`? what does it return?)
/// while still rewriting only a few lines.
public enum EnclosingDeclaration {
    /// Lines of the innermost enclosing declaration, or nil at top level or when it is
    /// longer than `maxLines`.
    public static func lineRange(in source: String, around line: Int, maxLines: Int = 120) -> ClosedRange<Int>? {
        let tree = Parser.parse(source: source)
        let finder = Finder(converter: SourceLocationConverter(fileName: "input.swift", tree: tree), line: line)
        finder.walk(tree)
        guard let best = finder.best, best.count <= maxLines else { return nil }
        return best
    }

    private final class Finder: SyntaxVisitor {
        let converter: SourceLocationConverter
        let line: Int
        var best: ClosedRange<Int>?

        init(converter: SourceLocationConverter, line: Int) {
            self.converter = converter
            self.line = line
            super.init(viewMode: .sourceAccurate)
        }

        private func consider(_ node: some SyntaxProtocol) {
            let start = node.startLocation(converter: converter, afterLeadingTrivia: true).line
            let end = node.endLocation(converter: converter, afterTrailingTrivia: false).line
            guard start <= line, line <= end else { return }
            if let current = best, end - start >= current.count - 1 { return }
            best = start...end
        }

        override func visitPost(_ node: FunctionDeclSyntax) { consider(node) }
        override func visitPost(_ node: InitializerDeclSyntax) { consider(node) }
        override func visitPost(_ node: DeinitializerDeclSyntax) { consider(node) }
        override func visitPost(_ node: AccessorDeclSyntax) { consider(node) }
        override func visitPost(_ node: SubscriptDeclSyntax) { consider(node) }
    }
}
