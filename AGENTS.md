# Swift Guardian

Open-source static analyser for Swift (SwiftSyntax). Finds unsafe patterns (force unwrap,
`try!`, `as!`), generates fixes with the Claude API, and keeps a fix only if it passes
verification gates. Also exposed to coding agents as an MCP server (Python). Public repo:
github.com/edi-stern/swift-guardian.

## Repo map
- `Sources/SwiftGuardianCore/Visitors/` — one SyntaxVisitor per rule
- `Sources/SwiftGuardianCore/Remediation/` — fix engine and gates: `FixVerifier` (one finding),
  `PatchVerifier` (whole-file patch from an agent), `PreservationCheck`, `CompileCheck` (xcrun swiftc)
- `Sources/SwiftGuardianCore/Reporting/` — JSON output types, `DiffParser`
- `Sources/SwiftGuardianCore/Network/` — Claude API calls (`ClaudeService`, `ClaudeFixProvider`)
- `Sources/swift-guardian/main.swift` — CLI: report, `--fix`, `--format json`, `--diff`, `verify`, `rules`
- `Tests/swift-guardianTests/` — Swift Testing; `Fixtures/` for sample sources
- `TestFiles/` — manual sample files with known findings
- `mcp-server/` — Python MCP server (uv, `mcp` SDK v2) wrapping the CLI

## Commands
- Build: `swift build` · release binary: `swift build -c release`
- Swift tests: `swift test` · one suite: `swift test --filter PatchVerifierTests`
- MCP server tests: `cd mcp-server && uv run pytest -v`
- Try the MCP server: `cd mcp-server && uv run mcp dev server.py`
- Manual run: `swift build && .build/debug/swift-guardian TestFiles/ --format json`

## Architecture
- Detection is syntax-based (SwiftSyntax), never regex. New rule = new visitor + a `FindingType`
  case + `ruleID`, `explanation`, `safeAlternative` + tests with a fixture.
- `Analyzer` is the single entry point for detection. The verifier re-runs the same `Analyzer`,
  so a fix is always checked by exactly the rules that found the issue. Never fork the logic.
- Core (`SwiftGuardianCore`) has no CLI or I/O concerns; `main.swift` stays thin. New logic goes in
  the core with tests; the CLI only parses arguments and prints.

## Traps (read before touching these areas)
- **JSON output is a contract** with `mcp-server/` and CI users. Add fields, never rename or remove
  them. `MachineOutputTests` (Swift) and `tests/test_server.py` (Python) pin the shape — keep both green.
- **Exit codes are a contract:** report modes exit 0; `verify` exits 0 = verified, 1 = rejected
  (a result, not an error); 2 = error with `{"error": "..."}` on **stdout**. The MCP server relies on this.
- **Report modes never call Claude and never write files** (`--format json`, `--diff`, `verify`, `rules`).
  Only the human report mode and `--fix` call the API.
- **Gates are the product.** Never weaken a gate to make a test pass. `code_preserved` exists because
  deleting the flagged line passes every other gate. A skipped type check must be reported as
  `skipped` (never `passed`), and `compiled: false` must stay visible.
- **Type check is macOS-only** (`xcrun`). Anything that needs it must degrade to `skipped` on Linux/CI.
- **Generated files:** directory scans must skip the tool's own output (`*.suggested.swift`,
  `*.fixed.swift`) and hidden/build directories (`.build`, `.git`).
- **Untrusted input in the MCP server:** tool arguments come from agents and the text they read.
  Paths must be absolute and exist; `base` must not start with `-` (git option injection). Raise
  `ToolError` for anything the agent should read — other exceptions are hidden by the SDK.

## Claude API
- Key from `ANTHROPIC_API_KEY` only. Never hard-code, log or commit a key.
- **Tests never call the network.** Use the `FixProvider` protocol with stubs (`StubFixProvider`).
- Model and token settings live next to each call; changing the model can change which request
  options are valid (e.g. thinking settings) — check the API docs before switching.

## Testing
- Every rule and every gate has tests: a positive case, a negative case, and the trick case
  (e.g. a "fix" that deletes code, or swaps `!` for `try!`).
- Bug fix ⇒ first a test that fails, then the fix; it must fail before and pass after.
- Python: fake `subprocess.run` with `monkeypatch` for error paths; end-to-end tests skip when the
  binary isn't built.

## Privacy (public repo)
- Never commit personal files (CVs, notes, `Claude outputs/`), keys, or real code from employers.
- Fixtures are synthetic Swift written for tests.

## How to work
- Changes touching >3 files, a new rule, a new gate or any JSON/CLI change: propose a plan first and wait.
- Keep diffs focused; don't reformat unrelated code.
- Before saying "done": `swift test` and `uv run pytest`. If you couldn't run something, say exactly what.
- Never commit, push or tag; I review and do that.

## When you get something wrong
Tell me which rule was missing or unclear, so I can add it here or turn it into a check.
