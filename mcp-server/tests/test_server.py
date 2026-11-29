"""
Tests for the Swift Guardian MCP server.

Run:  uv run pytest -v

Three kinds of tests:
  1. Input checks      — pure Python, no binary needed
  2. run_cli errors    — subprocess is faked with monkeypatch, so every failure path is tested
  3. End to end        — call the real swift-guardian binary; skipped if it isn't built
"""
import json
import os
import subprocess
from types import SimpleNamespace

import pytest
from mcp.server.mcpserver.exceptions import ToolError

import server

# Swift-style mental model:
#   def test_x():            → func testX()
#   assert a == b            → #expect(a == b)
#   with pytest.raises(E):   → #expect(throws: E.self) { ... }
#   tmp_path                 → a fresh temp folder per test (pytest gives it to you)
#   monkeypatch              → temporarily replace a function/attribute; undone after the test


# ─── 1. Input checks ──────────────────────────────────────────────────────────

def test_relative_path_is_rejected_with_a_helpful_message():
    with pytest.raises(ToolError, match="relative path"):
        server.require_absolute_path("Sources/App")


def test_missing_path_is_rejected(tmp_path):
    missing = tmp_path / "does-not-exist"
    with pytest.raises(ToolError, match="Path not found"):
        server.require_absolute_path(str(missing))


def test_tilde_is_expanded(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    assert server.require_absolute_path("~") == str(tmp_path)


def test_base_starting_with_dash_is_rejected(tmp_path):
    with pytest.raises(ToolError, match="Invalid base"):
        server.analyze_diff(str(tmp_path), base="--output=/tmp/x")


# ─── 2. run_cli error paths (fake subprocess) ────────────────────────────────

def fake_run(stdout="", stderr="", returncode=0):
    """Returns a stand-in for subprocess.run that produces this result."""
    def _run(*args, **kwargs):
        return SimpleNamespace(stdout=stdout, stderr=stderr, returncode=returncode)
    return _run


def test_missing_binary_tells_the_agent_how_to_build_it(monkeypatch):
    def _raise(*args, **kwargs):
        raise FileNotFoundError()
    monkeypatch.setattr(server.subprocess, "run", _raise)

    with pytest.raises(ToolError, match="swift build -c release"):
        server.run_cli(["rules"])


def test_exit_code_2_surfaces_the_cli_error_message(monkeypatch):
    monkeypatch.setattr(
        server.subprocess, "run",
        fake_run(stdout=json.dumps({"error": "path not found: /x"}), returncode=2),
    )
    with pytest.raises(ToolError, match="path not found: /x"):
        server.run_cli(["/x", "--format", "json"])


def test_exit_code_1_is_a_result_not_an_error(monkeypatch):
    monkeypatch.setattr(
        server.subprocess, "run",
        fake_run(stdout=json.dumps({"verified": False}), returncode=1),
    )
    assert server.run_cli(["verify", "/a.swift", "/b.swift"]) == {"verified": False}


def test_timeout_is_reported(monkeypatch):
    def _timeout(*args, **kwargs):
        raise subprocess.TimeoutExpired(cmd="swift-guardian", timeout=120)
    monkeypatch.setattr(server.subprocess, "run", _timeout)

    with pytest.raises(ToolError, match="longer than 120 s"):
        server.run_cli(["rules"])


def test_non_json_output_is_reported(monkeypatch):
    monkeypatch.setattr(server.subprocess, "run", fake_run(stdout="Segmentation fault", returncode=139))
    with pytest.raises(ToolError, match="Unexpected output"):
        server.run_cli(["rules"])


def test_verify_patch_removes_its_temp_file(tmp_path, monkeypatch):
    original = tmp_path / "A.swift"
    original.write_text("let x = 1\n")
    seen = {}

    def _run(cmd, **kwargs):
        seen["temp_path"] = cmd[-1]                      # last argument = the patched temp file
        seen["existed_during_run"] = os.path.exists(cmd[-1])
        return SimpleNamespace(stdout=json.dumps({"verified": True}), stderr="", returncode=0)
    monkeypatch.setattr(server.subprocess, "run", _run)

    result = server.verify_patch(str(original), "let x = 2\n")

    assert result == {"verified": True}
    assert seen["existed_during_run"]                    # the CLI could read it...
    assert not os.path.exists(seen["temp_path"])         # ...and it was cleaned up afterwards


# ─── 3. End to end (real binary) ─────────────────────────────────────────────

needs_binary = pytest.mark.skipif(
    not os.path.exists(server.BIN),
    reason=f"swift-guardian not built at {server.BIN}; run `swift build -c release`",
)

UNSAFE = """import Foundation

func load(s: String) -> URL {
    return URL(string: s)!
}
"""

SAFE_FIX = """import Foundation

func load(s: String) -> URL? {
    guard let url = URL(string: s) else { return nil }
    return url
}
"""

DELETED = """import Foundation

func load(s: String) -> URL? {
    return nil
}
"""


@needs_binary
def test_analyze_finds_a_force_unwrap(tmp_path):
    file = tmp_path / "Unsafe.swift"
    file.write_text(UNSAFE)

    report = server.analyze(str(file))

    assert report["summary"] == {"force_unwrap": 1}
    assert report["findings"][0]["line"] == 4


@needs_binary
def test_verify_patch_accepts_a_safe_fix(tmp_path):
    file = tmp_path / "Unsafe.swift"
    file.write_text(UNSAFE)

    result = server.verify_patch(str(file), SAFE_FIX)

    assert result["verified"] is True
    assert result["findingsAfter"] == 0


@needs_binary
def test_verify_patch_rejects_deleting_the_code(tmp_path):
    file = tmp_path / "Unsafe.swift"
    file.write_text(UNSAFE)

    result = server.verify_patch(str(file), DELETED)

    assert result["verified"] is False
    gates = {gate["name"]: gate["status"] for gate in result["gates"]}
    assert gates["code_preserved"] == "failed"
