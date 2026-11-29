import Foundation

/// Parses unified diff output (`git diff -U0`) into the changed line numbers per file,
/// on the new-file side. Used by `--diff` to report only findings an author just introduced.
public enum DiffParser {
    public static func changedLines(in diff: String) -> [String: Set<Int>] {
        var result: [String: Set<Int>] = [:]
        var currentFile: String?

        for rawLine in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("+++ ") {
                let path = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                if path == "/dev/null" {
                    currentFile = nil
                } else {
                    currentFile = path.hasPrefix("b/") ? String(path.dropFirst(2)) : path
                }
            } else if line.hasPrefix("@@"), let file = currentFile {
                // "@@ -a[,b] +c[,d] @@": c = first new line, d = number of new lines (default 1).
                guard let added = line.split(separator: " ").first(where: { $0.hasPrefix("+") }) else { continue }
                let parts = added.dropFirst().split(separator: ",")
                guard let first = parts.first, let start = Int(first) else { continue }
                let count = parts.count > 1 ? (Int(parts[1]) ?? 1) : 1
                guard count > 0 else { continue }  // pure deletion: nothing new to check
                result[file, default: []].formUnion(start..<(start + count))
            }
        }
        return result
    }
}
