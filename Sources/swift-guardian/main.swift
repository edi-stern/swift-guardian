import SwiftGuardianCore
import SwiftSyntax
import SwiftParser
import Foundation

// MARK: - Functions

func analyzeFile(_ path: String) async -> [Finding] {
    do {
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let findings = Analyzer.analyze(source: source, fileName: path)
        return NilCheckDetector.markGuarded(findings, in: source)
    } catch {
        FileHandle.standardError.write(Data("❌ Error reading \(path): \(error.localizedDescription)\n".utf8))
        return []
    }
}

/// Builds the optional build/test gate: writes the candidate source over the file, runs the
/// command, and always restores the original contents afterwards.
func makeCommandCheck(command: String, filePath: String, original: String) -> (String) async -> Bool {
    return { patched in
        do {
            try patched.write(toFile: filePath, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        defer { try? original.write(toFile: filePath, atomically: true, encoding: .utf8) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

// MARK: - Machine-readable helpers (JSON output, git diff)

func printJSON<T: Encodable>(_ value: T) {
    print(JSONOutput.string(value))
}

func failJSON(_ message: String) -> Never {
    printJSON(["error": message])
    exit(2)
}

/// Runs git in `directory` and returns stdout, or nil when git fails.
func runGit(_ args: [String], in directory: String) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["git", "-C", directory] + args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)
}

/// Analyses one file and marks force unwraps that have a nil check nearby.
func reportFindings(forFile path: String, displayPath: String) -> [FindingReport] {
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
        FileHandle.standardError.write(Data("❌ Error reading \(path)\n".utf8))
        return []
    }
    let findings = NilCheckDetector.markGuarded(Analyzer.analyze(source: source, fileName: path), in: source)
    return findings.map { FindingReport(file: displayPath, finding: $0) }
}

/// Findings in a file or directory (no Claude calls, nothing written).
func pathReport(_ path: String) -> AnalysisReport {
    let files = SwiftFileFinder.swiftFiles(at: path)
    let findings = files.flatMap { reportFindings(forFile: $0, displayPath: $0) }
    return AnalysisReport(mode: "path", filesScanned: files.count, findings: findings)
}

/// Findings only on lines changed since `base` (default HEAD), plus untracked Swift files.
/// Paths in the report are relative to the repository root.
func diffReport(in path: String, base: String) -> AnalysisReport {
    guard let rootOutput = runGit(["rev-parse", "--show-toplevel"], in: path) else {
        failJSON("not a git repository: \(path)")
    }
    let root = rootOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let diff = runGit(["diff", "-U0", "--no-color", base], in: root) else {
        failJSON("git diff failed for base '\(base)'")
    }

    var changed = DiffParser.changedLines(in: diff)
    // New files git doesn't track yet: every line counts as changed.
    let untracked = runGit(["ls-files", "--others", "--exclude-standard"], in: root) ?? ""
    for relativePath in untracked.split(separator: "\n").map(String.init) where relativePath.hasSuffix(".swift") {
        changed[relativePath, default: []] = []   // listed below in untrackedSet: whole file is checked
    }
    let untrackedSet = Set(untracked.split(separator: "\n").map(String.init))

    var findings: [FindingReport] = []
    var scanned = 0
    for (relativePath, lines) in changed.sorted(by: { $0.key < $1.key }) where relativePath.hasSuffix(".swift") {
        let fullPath = root + "/" + relativePath
        guard FileManager.default.fileExists(atPath: fullPath) else { continue }
        scanned += 1
        let wholeFile = untrackedSet.contains(relativePath)
        findings += reportFindings(forFile: fullPath, displayPath: relativePath)
            .filter { wholeFile || lines.contains($0.line) }
    }
    return AnalysisReport(mode: "diff", filesScanned: scanned, findings: findings)
}

// MARK: - Entry point

let usage = """
Usage: swift-guardian <path-to-swift-file-or-directory> [options]
       swift-guardian --diff [--base <git-ref>] [<path-in-repo>] [--format json]
       swift-guardian verify <original.swift> <patched.swift> [--no-typecheck]
       swift-guardian rules

Report options:
  --format json             Print findings as JSON (no Claude calls, no files written)
  --diff                    Only report findings on lines changed since --base (default HEAD),
                            plus untracked Swift files


Options (single file only):
  --fix                     Generate fixes with Claude and keep only the ones that pass verification
  --verify-command "<cmd>"  Also require this command (e.g. "swift build") to succeed for each fix; implies --fix
  --no-typecheck            Skip the compiler check (by default each fix must add no new compiler errors)
  --attempts <n>            Attempts per finding, with feedback on each rejection (default 2)
  --in-place                Overwrite the original file instead of writing <name>.fixed.swift
"""

let arguments = Array(CommandLine.arguments.dropFirst())

func optionValue(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

// MARK: - Subcommands and report modes (used by the MCP server and CI)

if arguments.first == "rules" {
    printJSON(FindingType.allCases.map(RuleInfo.init))
    exit(0)
}

if arguments.first == "verify" {
    let paths = Array(arguments.dropFirst()).filter { !$0.hasPrefix("--") }
    guard paths.count == 2 else {
        failJSON("usage: swift-guardian verify <original.swift> <patched.swift> [--no-typecheck]")
    }
    guard let original = try? String(contentsOfFile: paths[0], encoding: .utf8),
          let patched = try? String(contentsOfFile: paths[1], encoding: .utf8) else {
        failJSON("could not read \(paths[0]) or \(paths[1])")
    }
    let useTypeCheck = !arguments.contains("--no-typecheck") && SwiftTypeChecker.isAvailable
    let checker: CompileCheck? = useTypeCheck ? SwiftTypeChecker(fileName: paths[0]) : nil
    let result = await PatchVerifier.verify(
        original: original, patched: patched, fileName: paths[0], compileCheck: checker
    )
    printJSON(result)
    exit(result.verified ? 0 : 1)
}

let jsonOutput = optionValue("--format") == "json"
let diffMode = arguments.contains("--diff")
let diffBase = optionValue("--base") ?? "HEAD"

let verifyCommand = optionValue("--verify-command")
let fixMode = arguments.contains("--fix") || verifyCommand != nil
let inPlace = arguments.contains("--in-place")
let typeCheckEnabled = !arguments.contains("--no-typecheck")
let maxAttempts = optionValue("--attempts").flatMap { Int($0) } ?? 2
let optionValueIndices = Set(["--verify-command", "--attempts", "--format", "--base"].compactMap { name in
    arguments.firstIndex(of: name).map { $0 + 1 }
})

let positionalPath = arguments.enumerated().first(where: { item in
    !item.element.hasPrefix("--") && !optionValueIndices.contains(item.offset)
})?.element

guard let inputPath = positionalPath ?? (diffMode ? "." : nil) else {
    print(usage)
    exit(1)
}

guard FileManager.default.fileExists(atPath: inputPath) else {
    if jsonOutput { failJSON("path not found: \(inputPath)") }
    print("❌ Path not found: \(inputPath)")
    exit(1)
}

// MARK: - Report-only modes: JSON and/or diff (no Claude calls, nothing written)

if jsonOutput || diffMode {
    let report = diffMode ? diffReport(in: inputPath, base: diffBase) : pathReport(inputPath)
    if jsonOutput {
        printJSON(report)
    } else if report.findings.isEmpty {
        print("✅ No unsafe patterns on lines changed since \(diffBase)")
    } else {
        print("⚠️  Found \(report.findings.count) unsafe pattern(s) on lines changed since \(diffBase)\n")
        for finding in report.findings {
            let guardedNote = finding.guarded ? " [guarded]" : ""
            print("   \(finding.file):\(finding.line):\(finding.column): \(finding.expression) (\(finding.rule))\(guardedNote)")
        }
    }
    exit(0)
}

let isDirectory = SwiftFileFinder.isDirectory(inputPath)
let files = SwiftFileFinder.swiftFiles(at: inputPath)

// MARK: - Analyse

var allFindings: [(file: String, finding: Finding)] = []

for file in files {
    let findings = await analyzeFile(file)
    for finding in findings {
        allFindings.append((file: file, finding: finding))
    }
}

guard !allFindings.isEmpty else {
    print("✅ No unsafe patterns found in \(inputPath)")
    exit(0)
}

// MARK: - Directory mode: report only, no Claude suggestions

if isDirectory {
    if fixMode {
        print("ℹ️  --fix works on a single file; showing a report for the directory instead.\n")
    }
    print("⚠️  Found \(allFindings.count) unsafe pattern(s) across \(files.count) files\n")
    var currentFile = ""
    for item in allFindings {
        if item.file != currentFile {
            currentFile = item.file
            print("\n📄 \(currentFile)")
        }
        let f = item.finding
        let guardedNote = f.isGuarded ? " [guarded]" : ""
        let categoryNote = f.type.isRemediable ? "" : " [\(f.type.category.rawValue), detection only]"
        print("   Line \(f.line), Col \(f.column): \(f.expression)\(guardedNote)\(categoryNote)")
    }
} else {
    // MARK: - Single file mode
    let filePath = files[0]
    let source = try String(contentsOfFile: filePath, encoding: .utf8)
    let findings = allFindings.map { $0.finding }

    if fixMode {
        // MARK: Verified remediation: propose, verify, retry, keep only what passes
        print("⚠️  Found \(findings.count) unsafe pattern(s) in \(filePath)")
        let gateNote = verifyCommand.map { " (gate: `" + $0 + "`)" } ?? ""
        var typeChecker: SwiftTypeChecker?
        if typeCheckEnabled && SwiftTypeChecker.isAvailable {
            let checker = SwiftTypeChecker(fileName: filePath)
            if let baseline = checker.baselineErrors(for: source) {
                typeChecker = checker
                if !baseline.isEmpty {
                    print("⚠️  This file has \(baseline.count) compiler error(s) when type-checked on its own.")
                    print("   Fixes are only rejected for errors they add, so check these first:")
                    for error in baseline.prefix(5) { print("     • \(error)") }
                }
            } else {
                print("ℹ️  The compiler could not run on this file; fixes will not be type-checked.")
            }
        } else if typeCheckEnabled {
            print("ℹ️  xcrun not found; fixes will not be type-checked.")
        }
        let detectionOnly = findings.filter { !$0.type.isRemediable }
        if !detectionOnly.isEmpty {
            print("ℹ️  \(detectionOnly.count) concurrency finding(s) are reported only, never auto-fixed:")
            for f in detectionOnly { print("     • Line \(f.line): \(f.expression) (\(f.type.ruleID))") }
        }
        print("🔧 Generating fixes and verifying each one\(gateNote)...\n")

        let engine = RemediationEngine(
            provider: ClaudeFixProvider(),
            maxAttempts: maxAttempts,
            compileCheck: typeChecker,
            externalCheck: verifyCommand.map { makeCommandCheck(command: $0, filePath: filePath, original: source) }
        )
        let report = await engine.run(source: source, fileName: filePath)

        for outcome in report.outcomes {
            let f = outcome.finding
            let tries = outcome.attempts == 1 ? "1 attempt" : "\(outcome.attempts) attempts"
            switch outcome.result {
            case .verified:
                if outcome.gates.contains(.typeCheck) || outcome.gates.contains(.command) {
                    let checks = [
                        outcome.gates.contains(.typeCheck) ? "type-checked" : nil,
                        outcome.gates.contains(.command) ? "command passed" : nil
                    ].compactMap { $0 }.joined(separator: ", ")
                    print("  ✅ Line \(f.line): \(f.expression): fixed and verified, \(checks) (\(tries))")
                } else {
                    print("  ☑️  Line \(f.line): \(f.expression): fixed, rules checked only, not compiled (\(tries))")
                }
                for extra in outcome.alsoResolved {
                    print("     ↳ also resolved line \(extra.line): \(extra.expression)")
                }
            case .rejected(let reason):
                print("  ❌ Line \(f.line): \(f.expression): rejected after \(tries): \(reason)")
            }
        }

        if report.verifiedCount > 0 {
            let outputPath = inPlace
                ? filePath
                : URL(fileURLWithPath: filePath).deletingPathExtension().appendingPathExtension("fixed.swift").path
            try report.fixedSource.write(toFile: outputPath, atomically: true, encoding: .utf8)
            print("\n📝 \(report.verifiedCount) verified fix(es) written to:\n   \(outputPath)")
        } else {
            print("\nNo fix passed verification; the file was left unchanged.")
        }
        let remediableCount = findings.remediable.count
        let resolvedCount = remediableCount - report.remainingRemediableFindings.count
        print("   Verified fixes: \(report.verifiedCount)  Rejected: \(report.rejectedCount)")
        print("   Unsafe patterns resolved: \(resolvedCount) of \(remediableCount) fixable\n")
    } else {

        print("⚠️  Found \(findings.count) unsafe pattern(s) in \(filePath)\n")

        var suggestions: [String] = []

        // isGuarded was already set when the file was analysed.
        for guardedFinding in findings {
            let context = ContextExtractor.extract(from: source, around: guardedFinding.line)

            print("  Line \(guardedFinding.line), Col \(guardedFinding.column): \(guardedFinding.expression)")
            if guardedFinding.isGuarded {
                print("  ⚠️  Note: a nil check was detected nearby")
            }
            print(context)

            guard guardedFinding.type.isRemediable else {
                // Concurrency rules are detection-only: no Claude call, a static note instead.
                let note = guardedFinding.type.detectionOnlyNote
                suggestions.append(note)
                print("\n  ℹ️  \(note.replacingOccurrences(of: "\n", with: "\n     "))\n")
                continue
            }
            print("\n  💡 Asking Claude for a fix...")

            do {
                let suggestion = try await ClaudeService.suggest(for: guardedFinding, context: context)
                suggestions.append(suggestion)
                print("  ✅ Suggestion:\n\(suggestion)\n")
            } catch {
                suggestions.append("Could not generate suggestion")
                print("  ❌ Error: \(error.localizedDescription)\n")
            }
        }

        let annotated = SourceAnnotator.annotate(
            source: source,
            findings: findings,
            suggestions: suggestions
        )
        try SourceAnnotator.write(annotatedSource: annotated, originalPath: filePath)
    }
}

// MARK: - Summary

let updatedForSummary = allFindings.map { $0.finding }
let totalUnwraps = updatedForSummary.filter { $0.type == .forceUnwrap }.count
let guardedUnwraps = updatedForSummary.filter { $0.type == .forceUnwrap && $0.isGuarded }.count
let totalTries = updatedForSummary.filter { $0.type == .forceTry }.count
let totalCasts = updatedForSummary.filter { $0.type == .forceCast }.count
let concurrencyCounts = FindingType.allCases
    .filter { $0.category == .concurrency }
    .map { type in (type, updatedForSummary.filter { $0.type == type }.count) }
    .filter { $0.1 > 0 }
let concurrencyLines = concurrencyCounts.isEmpty
    ? ""
    : "\n   Concurrency (detection only):\n" + concurrencyCounts
        .map { "     \($0.0.ruleID): \($0.1)" }.joined(separator: "\n")

let summaryTitle = (fixMode && !isDirectory) ? "📊 Found (before fixes)" : "📊 Summary"
print("""
\(summaryTitle)
   Force unwraps : \(totalUnwraps) (\(guardedUnwraps) guarded)
   Force try     : \(totalTries)
   Force casts   : \(totalCasts)\(concurrencyLines)
   Total         : \(allFindings.count)
""")
