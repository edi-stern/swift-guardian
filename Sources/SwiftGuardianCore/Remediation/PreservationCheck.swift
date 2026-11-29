import SwiftSyntax
import SwiftParser

/// Guards against "fixes" that remove an unsafe pattern by deleting the code around it.
/// Every call and every name the flagged expression uses must still be used at least as
/// often in the patched file. A rewrite such as `URL(string: s)!` → `guard let url =
/// URL(string: s) else { return }` keeps `URL(…)` and `s`; deleting the line does not.
enum PreservationCheck {
    /// References from the target expression that the patch removed, sorted; empty when none.
    static func removedReferences(original: String, patched: String, target: Finding) -> [String] {
        let required = ReferenceCounter.count(in: Parser.parse(source: target.expression))
        guard !required.isEmpty else { return [] }
        let before = ReferenceCounter.count(in: Parser.parse(source: original))
        let after = ReferenceCounter.count(in: Parser.parse(source: patched))
        return required.keys.sorted().filter { (after[$0] ?? 0) < (before[$0] ?? 0) }
    }
}

/// Counts calls (as "callee(…)") and plain name references. Member names after a dot are
/// not counted on their own; they are covered by the call that uses them.
final class ReferenceCounter: SyntaxVisitor {
    private(set) var counts: [String: Int] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    static func count(in tree: some SyntaxProtocol) -> [String: Int] {
        let counter = ReferenceCounter()
        counter.walk(tree)
        return counter.counts
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        let callee = node.calledExpression.trimmedDescription.filter { !$0.isWhitespace }
        counts["\(callee)(…)", default: 0] += 1
    }

    override func visitPost(_ node: DeclReferenceExprSyntax) {
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            return
        }
        counts[node.baseName.text, default: 0] += 1
    }
}
