import Foundation

/// A compiler-level gate run after the rule checks pass.
public protocol CompileCheck {
    /// Compiler errors present in `patched` but not in `original`.
    /// Returns nil when the check could not run (no compiler, missing SDK, ...).
    func newErrors(original: String, patched: String) async -> [String]?
}

/// Type-checks one file on its own with the local compiler (`xcrun swiftc -typecheck`) and
/// reports only the errors a patch adds. Comparing against the original's errors lets the
/// check work on files that use types defined elsewhere: those "cannot find type" errors
/// exist before and after the patch, so they cancel out.
public final class SwiftTypeChecker: CompileCheck {
    private let fileName: String
    private var cache: [String: [String]] = [:]

    public init(fileName: String) {
        self.fileName = URL(fileURLWithPath: fileName).lastPathComponent
    }

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun")
    }

    public func newErrors(original: String, patched: String) async -> [String]? {
        guard let before = errors(in: original), let after = errors(in: patched) else { return nil }
        return Self.added(before: before, after: after)
    }

    /// Errors the file has before any fix, so the CLI can warn when the input does not compile.
    public func baselineErrors(for source: String) -> [String]? {
        errors(in: source)
    }

    /// Multiset difference: each error in `before` cancels one identical error in `after`.
    static func added(before: [String], after: [String]) -> [String] {
        var remaining = before
        return after.filter { error in
            if let index = remaining.firstIndex(of: error) {
                remaining.remove(at: index)
                return false
            }
            return true
        }
    }

    func errors(in source: String) -> [String]? {
        if let cached = cache[source] { return cached }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-guardian-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let file = directory.appendingPathComponent(fileName)
        do {
            try source.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = Self.compilerArguments(for: source) + [file.path]
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        // Read before waiting: a full pipe would otherwise block the compiler forever.
        let output = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let errors = Self.parseErrors(String(decoding: output, as: UTF8.self))
        // A failure with no error lines means the compiler did not run properly.
        if process.terminationStatus != 0 && errors.isEmpty { return nil }
        cache[source] = errors
        return errors
    }

    static func compilerArguments(for source: String) -> [String] {
        let importsUIKit = source.components(separatedBy: "\n").contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("import UIKit")
        }
        guard importsUIKit else { return ["--sdk", "macosx", "swiftc", "-typecheck"] }
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        return ["--sdk", "iphonesimulator", "swiftc", "-typecheck", "-target", "\(arch)-apple-ios17.0-simulator"]
    }

    /// "/tmp/x/File.swift:17:30: error: 'async' call in a function that does not support concurrency"
    /// becomes the message alone. Locations are dropped because a patch shifts line numbers.
    static func parseErrors(_ output: String) -> [String] {
        output.components(separatedBy: "\n").compactMap { line in
            guard let range = line.range(of: ": error: ") else { return nil }
            return String(line[range.upperBound...])
        }
    }
}
