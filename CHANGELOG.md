# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [0.2.0] - Unreleased

### Added

- Four concurrency rules, **detection only** (never sent to Claude for a fix):
  - `unchecked_sendable` — `@unchecked Sendable` in a type or extension conformance list
  - `nonisolated_unsafe` — the `nonisolated(unsafe)` modifier
  - `assume_isolated` — `MainActor.assumeIsolated { … }` / `actor.assumeIsolated { … }` calls
  - `main_sync` — `DispatchQueue.main.sync` calls
- New JSON fields (additive; existing fields and exit codes are unchanged):
  - `rules`: `category` (`crash-safety` | `concurrency`), `why`, `remediation` (`supported` | `unsupported`)
  - each finding in `--format json` / `--diff` / `verify`: `category`, `why`, `remediation`
- `--diff` reports the new rules on changed lines, like the existing ones.

### Changed

- **`verify` behaviour:** `no_new_findings` now matches findings on rule + expression (whitespace
  ignored, not line number) instead of counting per rule. A patch fails only if it contains a finding
  the original did not have:
  - a file that already contains an escape hatch (e.g. `@unchecked Sendable`) stays patchable;
  - a patch that **adds** a concurrency escape hatch is now rejected (`verified: false`, exit code 1)
    where 0.1 had no such rule;
  - a patch that swaps one finding for another of the same rule (e.g. removes `a!`, adds `c!`) is now
    rejected; 0.1 counted per rule and let it pass `no_new_findings`.
  - Fixing a pattern nested inside another (`try! Data(contentsOf: URL(string: s)!)`) still passes.
- `--fix`: a fix is rejected if it removes a concurrency finding as a side effect.
- `--fix` summary: "resolved X of N fixable" counts crash-safety findings only.
- Human report and suggestion mode: concurrency findings print a static note instead of calling Claude.

### Known limitations

- Detection is syntax-only: aliases are not followed (`let q = DispatchQueue.main; q.sync {}` is not
  caught), and `assume_isolated` matches any `x.assumeIsolated(…)` call regardless of the type of `x`.

## [0.1.0] - Unreleased

First public release.

### Added

- Syntax-based detection (SwiftSyntax) of three rules: `force_unwrap` (`x!`), `force_try`
  (`try!`) and `force_cast` (`as!`). Force unwraps with a nearby nil check are marked `guarded`.
- File and recursive directory scanning. Directory scans skip hidden directories (`.build`,
  `.git`) and the tool's own output (`*.suggested.swift`, `*.fixed.swift`).
- Suggestion mode: asks Claude for a fix per finding and writes them as comments to
  `<name>.suggested.swift`.
- `--fix`: generates fixes with Claude and keeps only those that pass every gate: parses,
  finding resolved, no new unsafe patterns, code preserved, no new compiler errors
  (`xcrun swiftc -typecheck`, skip with `--no-typecheck`), and an optional `--verify-command`.
  Rejected fixes are retried with the reason (`--attempts`). Output goes to `<name>.fixed.swift`
  or over the original with `--in-place`.
- Report modes that never call Claude or write files:
  - `--format json` for a file or directory
  - `--diff [--base <ref>]` for lines changed since a git ref, plus untracked Swift files
  - `verify <original> <patched>` to check a whole-file patch against the same gates
    (`changed`, `parses`, `no_new_findings`, `code_preserved`, `type_checks`), each reported as
    `passed`, `failed` or `skipped`
  - `rules` to list the rules with explanation and safe alternative
- Stable exit codes: report modes exit 0; `verify` exits 0 (verified), 1 (rejected) or 2 (error,
  with `{"error": "..."}` on stdout).
- MCP server (`mcp-server/`, Python, uv) with four tools: `analyze`, `analyze_diff`,
  `verify_patch` and `list_rules`. Tool arguments are validated as untrusted input.
- CI runs `swift test` and the MCP server's pytest suite.

[0.2.0]: https://github.com/edi-stern/swift-guardian/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/edi-stern/swift-guardian/releases/tag/v0.1.0
