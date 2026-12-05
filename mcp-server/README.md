# Swift Guardian MCP server

Gives coding agents (Claude Code, Cursor, any MCP client) deterministic checks for unsafe Swift
patterns — and a way to **verify their own fixes before writing them**.

The server is a thin Python layer over the `swift-guardian` CLI (`--format json`, `--diff`,
`verify`, `rules`). All analysis happens in Swift with SwiftSyntax; no Claude API key is needed.

## Tools

| Tool | Input | Use it to |
|---|---|---|
| `analyze` | `path` (absolute file or directory) | Find force unwraps, `try!`, `as!` and concurrency escape hatches before editing, or report on a project |
| `analyze_diff` | `repo_path` (absolute), `base` (git ref, default `HEAD`) | Check only the lines your change touched, plus new untracked files |
| `verify_patch` | `original_path` (absolute), `patched_content` (full new file) | Check a fix **before** writing it: still parses, no new unsafe patterns, code not deleted, type-checks when possible |
| `list_rules` | — | Each rule with an explanation, a safe alternative, its category (`crash-safety` / `concurrency`), a one-line `why` and `remediation` (`supported` / `unsupported`) |

`verify_patch` takes the new content, not a path, so a bad patch never touches the real file.

## Setup

```bash
# 1. Build the CLI (from the repo root)
swift build -c release

# 2. Install the server's dependencies
cd mcp-server
uv sync
```

Requires Swift 5.9+, Python 3.15+ and [uv](https://docs.astral.sh/uv/). Set `SWIFT_GUARDIAN_BIN`
to use a binary somewhere other than `../.build/release/swift-guardian`.

## Use it from Claude Code

Add a `.mcp.json` to the project you want checked:

```json
{
  "mcpServers": {
    "swift-guardian": {
      "command": "uv",
      "args": ["run", "--directory", "/absolute/path/to/swift-guardian/mcp-server", "python", "server.py"]
    }
  }
}
```

Suggested agent workflow (put it in the project's `AGENTS.md`):

1. After editing Swift code, call `analyze_diff` — an empty `findings` list means the change added no unsafe patterns.
2. For each finding, write the fix and call `verify_patch`; write it to disk only if `verified` is `true`.

## Design notes

- **Errors the agent can act on.** Expected failures raise `ToolError` with a fix-it message
  (relative path, missing binary, invalid `base`, CLI error). Unexpected exceptions are hidden
  by the MCP SDK, so they never leak internals.
- **Exit codes.** `verify` exits `1` for a rejected patch: that's a result (`verified: false`),
  not an error. Only exit `2` (`{"error": …}`) becomes a `ToolError`.
- **Untrusted arguments.** Tool arguments come from an agent, so they're treated like user
  input: paths must be absolute and exist, and `base` can't start with `-` (that would let
  it be read as a git option, e.g. `--output=<file>`).
- **No shell.** The CLI is run with an argument list, never through a shell.

## Development

```bash
uv run mcp dev server.py   # MCP Inspector in the browser
uv run pytest -v           # unit tests; end-to-end tests run when the CLI is built
```
