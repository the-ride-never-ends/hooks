#!/usr/bin/env bash
input=$(cat)
cd "$(jq -r .cwd <<< "$input")" || exit 2

check_file() {
  local file root py diagnostics
  file=$(realpath -m "$1")
  cd "$(dirname "$file")" || return 1
  root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  cd "$root" || return 1
  [ -f pyproject.toml ] || return 0
  py=$(poetry env info --executable)
  [ -x "$py" ] || { echo "No Poetry env in $root. Run: poetry install" >&2; return 1; }
  if ! ruff check "$file" 1>&2; then
    diagnostics=$(ruff check --output-format json "$file" 2>/dev/null)
    [ -n "$diagnostics" ] && jq -e 'type == "array" and length > 0 and all(.[]; .fix != null)' <<< "$diagnostics" >/dev/null 2>&1 || return 1
    ruff check --fix "$file" 1>&2
    ruff check "$file" 1>&2 || return 3
  fi
  mypy --python-executable "$py" "$file" 1>&2 || return 1
}

# Claude Code sends tool_input.file_path; Codex sends a patch in tool_input.command
files=$(
  jq -r '.tool_input.file_path // empty' <<< "$input"
  jq -r '.tool_input.command // empty' <<< "$input" | sed -nE 's/^\*\*\* (Add|Update) File: //p'
)

status=0
while IFS= read -r file; do
  [[ "$file" == *.py ]] || continue
  if (check_file "$file"); then
    :
  else
    result=$?
    [ "$result" -eq 3 ] && exit 1
    status=2
  fi
done <<< "$files"
exit "$status"