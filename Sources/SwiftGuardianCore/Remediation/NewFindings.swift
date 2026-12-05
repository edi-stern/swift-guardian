/// Which findings in a patched file are new compared with the original, used by the
/// `no_new_findings` gate of `verify`.
///
/// Findings are matched on rule + expression (whitespace ignored), never on line number, so
/// moving code or editing around an existing finding does not make it new, while adding a
/// second copy of a pattern, or swapping one force unwrap for another, does.
enum NewFindings {
    static func introduced(before: [Finding], after: [Finding]) -> [Finding] {
        var unmatchedBefore = before
        var unmatchedAfter: [Finding] = []
        for finding in after {
            if let index = unmatchedBefore.firstIndex(where: { key($0) == key(finding) }) {
                unmatchedBefore.remove(at: index)
            } else {
                unmatchedAfter.append(finding)
            }
        }

        // Fixing a pattern nested inside another changes the outer one's text:
        // `try! Data(contentsOf: URL(string: s)!)` → `try! Data(contentsOf: url)`. That outer
        // finding was rewritten, not added. It may pair with one changed finding of its rule.
        var rewritten = unmatchedBefore.filter { outer in
            unmatchedBefore.contains { inner in
                inner != outer && normalized(outer.expression).contains(normalized(inner.expression))
            }
        }
        return unmatchedAfter.filter { finding in
            guard let index = rewritten.firstIndex(where: { $0.type == finding.type }) else { return true }
            rewritten.remove(at: index)
            return false
        }
    }

    private static func key(_ finding: Finding) -> String {
        "\(finding.type.ruleID):\(normalized(finding.expression))"
    }

    private static func normalized(_ expression: String) -> String {
        expression.filter { !$0.isWhitespace }
    }
}
