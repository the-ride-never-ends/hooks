# Changelog

Changes are grouped by type and Git commit, newest first.

Last Updated: 2026-12-19T19:00:26-08:00

## Unreleased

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
