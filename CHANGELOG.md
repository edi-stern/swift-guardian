# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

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

[0.1.0]: https://github.com/edi-stern/swift-guardian/releases/tag/v0.1.0
