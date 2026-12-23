import json, os, subprocess, tempfile
from mcp.server.mcpserver import MCPServer
from mcp.server.mcpserver.exceptions import ToolError

HERE = os.path.dirname(os.path.abspath(__file__))     # folder containing server.py
BIN = os.environ.get(
    "SWIFT_GUARDIAN_BIN",
    os.path.join(HERE, "..", ".build", "release", "swift-guardian"),
)
mcp = MCPServer("swift-guardian")

def run_cli(args: list[str]) -> dict | list:
    """Run swift-guardian and parse its JSON output. Exit 0/1 = result, 2 = error."""

    try:
        result = subprocess.run([BIN, *args], capture_output=True, text=True, timeout=120)
    except FileNotFoundError:
        raise ToolError(f"swift-guardian not found at {BIN}; run `swift build -c release` in the repo root.")
    except subprocess.TimeoutExpired:
        raise ToolError("Analysis took longer than 120 s; try a smaller path.")

    try:
        output = json.loads(result.stdout)
    except json.JSONDecodeError:
        details = (result.stderr or result.stdout)[:300]
        raise ToolError(f"Unexpected output from swift-guardian (exit {result.returncode}): {details}")

    if result.returncode == 2:
        message = output.get("error", "unknown error") if isinstance(output, dict) else "unknown error"
        raise ToolError(f"swift-guardian: {message}")

    return output

@mcp.tool()
def list_rules() -> list[dict]:
    """List the unsafe Swift patterns Swift Guardian detects, with a safe alternative for each.
    Each rule has a category (crash-safety or concurrency), a one-line why, and remediation:
    "unsupported" rules (concurrency) are reported only; fix them by changing the design, not by deleting the annotation."""
    return run_cli(["rules"])

def require_absolute_path(path: str) -> str:
    """Return a clean absolute path, or raise an error the agent can act on."""
    path = os.path.expanduser(path)          # turns "~/Desktop/x" into "/Users/eduard/Desktop/x"
    if not os.path.isabs(path):
        raise ToolError(
            f"'{path}' is a relative path. Pass an absolute path, "
            f"e.g. /Users/you/project/Sources — the server does not run in your working directory."
        )
    if not os.path.exists(path):
        raise ToolError(f"Path not found: {path}")
    return path


@mcp.tool()
def analyze(path: str) -> dict:
    """Scan a Swift file or directory (absolute path) for unsafe patterns: force unwrap, force try, force cast,
    and concurrency escape hatches (@unchecked Sendable, nonisolated(unsafe), assumeIsolated, DispatchQueue.main.sync).
    Returns each finding with file, line, rule, expression, category and remediation. Use before editing, or on a whole project for a report."""
    path = require_absolute_path(path)
    return run_cli([path, "--format", "json"])

@mcp.tool()
def analyze_diff(repo_path: str, base: str = "HEAD") -> dict:
    """Check only the Swift lines changed in a git repo since base (default HEAD, i.e. your uncommitted changes), plus new untracked Swift files. 
    repo_path must be absolute. Use after editing Swift code and before saying you're done; an empty findings list means your changes added no unsafe patterns."""
    if base.startswith("-"):
        raise ToolError(f"Invalid base '{base}': must be a git ref like HEAD, main or origin/main.")
    repo_path = require_absolute_path(repo_path)
    return run_cli(["--diff", "--base", base, repo_path, "--format", "json"])


@mcp.tool()
def verify_patch(original_path: str, patched_content: str) -> dict:
    """Check a proposed fix BEFORE writing it: pass the absolute path of the original Swift file
    and the full new file content. Runs Swift Guardian's gates (still parses, no new unsafe patterns,
    code not deleted, type-checks when possible). Returns verified=true/false with each gate's result.
    Only write the patch to disk if verified is true."""
    original_path = require_absolute_path(original_path)          # step 1
    if not original_path.endswith(".swift"):
        raise ToolError(f"Not a Swift file: {original_path}")

    temp = tempfile.NamedTemporaryFile(                            # step 2
        mode="w", suffix=".swift", delete=False, encoding="utf-8"
    )
    try:
        temp.write(patched_content)
        temp.close()                                               # flush to disk before the CLI reads it
        return run_cli(["verify", original_path, temp.name])       # step 3
    finally:
        os.remove(temp.name)                                       # step 4: runs even if step 3 raised

if __name__ == "__main__":
    mcp.run(transport="stdio")