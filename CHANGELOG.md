# Changelog

## 0.2.0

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
