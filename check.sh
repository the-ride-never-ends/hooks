#!/usr/bin/env bash
hooks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 2
source "$hooks/logging.sh" || exit 2
log_path=$hooks/logs/check.log
trap 'log_event "finish status=$?"' EXIT
log_event start
input=$(cat)
cd "$(jq -r .cwd <<< "$input")" || exit 2

check_file() {
  local file root py report diagnostics
  file=$(realpath -m "$1")
  cd "$(dirname "$file")" || return 1
  root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  cd "$root" || return 1
  if [[ ! -f pyproject.toml ]]; then log_event "skip: no Python project"; return 0; fi
  py=$(run_check poetry env info --executable)
  [ -x "$py" ] || { echo "No Poetry env in $root. Run: poetry install" >&2; return 1; }
  if ! report=$(run_check ruff check --no-fix "$file"); then
    diagnostics=$(run_check ruff check --no-fix --output-format json "$file" 2>/dev/null)
    if ! jq -e 'type == "array" and length > 0 and all(.[]; .fix.applicability == "safe")' \
        <<< "$diagnostics" >/dev/null 2>&1; then
      printf '%s\n' "$report" >&2
      return 1
    fi
    run_check ruff check --quiet --fix --no-unsafe-fixes "$file" >&2 || return 1
    run_check ruff check --quiet --no-fix "$file" >&2 || return 1
  fi
  run_check mypy --no-error-summary --python-executable "$py" "$file" >&2 || return 1
}

# Claude Code sends tool_input.file_path; Codex sends a patch in tool_input.command
files=$(
  jq -r '.tool_input.file_path // empty' <<< "$input"
  jq -r '.tool_input.command // empty' <<< "$input" | sed -nE 's/^\*\*\* (Add|Update) File: //p'
)

status=0
while IFS= read -r file; do
  [[ "$file" == *.py ]] || continue
  if ! (check_file "$file"); then
    printf 'Edit check failed for %s.\n' "$file" >&2
    status=2
  fi
done <<< "$files"
exit "$status"
