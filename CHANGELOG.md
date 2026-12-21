# Changelog

Changes are grouped by type and Git commit, newest first.

Last Updated: 2026-12-20T16:49:19-08:00

## Unreleased

## 3f1e867 · 2026-12-20

### Fixed

- The edit hook reports unresolved Ruff errors with exit code 2 and checks
  the rest of the patch. It omits corrected errors and success messages.

## f04f343 · 2026-12-20

### Fixed

- The test and Entanglement hooks now count each failed Stop once.
  Both can report errors, but only one requests a retry or a final report.

## bf5065d · 2026-12-20

### Added

- The experimental Entanglement hook lists changed files with a score of
  20 or lower. It has its own three-failure limit and is not enabled.

## 4922a3c · 2026-12-19

### Added

- After three consecutive Stop failures, the model gets one final response
  to explain the failure. The hook then lets the turn end.

## c34f75b · 2026-12-19

### Fixed

- The Stop hook now tells Codex to continue when a check fails without a message.

## 7f3b4fe · 2026-12-19

### Added

- Both hooks write a runtime log. Each log has a 1 MB limit and is ignored by Git.

## eb4a2af · 2026-12-19

### Changed

- The Bash Stop hook checks edited Python files and related tests for the current turn.

## 919fdbd · 2026-12-19

### Added

- Added the file-edit and Stop hooks.
