import Foundation

/// Finds the Swift files to analyse under a path.
public enum SwiftFileFinder {
    /// Files swift-guardian writes itself; scanning them would report its own output.
    static let generatedSuffixes = [".suggested.swift", ".fixed.swift"]

    /// True when `path` exists and is a directory.
    public static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// For a file, returns that file. For a directory, returns every `.swift` file below it,
    /// sorted, skipping hidden directories (such as `.build` and `.git`) and generated output.
    public static func swiftFiles(at path: String) -> [String] {
        guard isDirectory(path) else { return [path] }

        let root = URL(fileURLWithPath: path)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var files: [String] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name.hasSuffix(".swift"), !isGenerated(name) else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            files.append((path as NSString).appendingPathComponent(relativePath(of: url, under: root)))
        }
        return files.sorted()
    }

    static func isGenerated(_ fileName: String) -> Bool {
        generatedSuffixes.contains { fileName.hasSuffix($0) }
    }

    /// Keeps reported paths in the form the user typed instead of resolved absolute paths.
    private static func relativePath(of url: URL, under root: URL) -> String {
        let rootComponents = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let fileComponents = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return fileComponents.dropFirst(rootComponents.count).joined(separator: "/")
    }
}
