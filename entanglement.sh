#!/usr/bin/env bash
# Check the files that Git lists as new or changed.
set -euo pipefail
exec 1>&2

hooks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
source "$hooks/stop.sh"
command -v git >/dev/null || block "Git is not on the command path."
root=$(git rev-parse --show-toplevel 2>/dev/null) || {
  log_event "skip: no Git worktree"
  exit 0
}
cd -- "$root"
scratch=$(mktemp -d)
# Report a rename as a deletion and an addition so each record has one path.
git status --porcelain=v1 -z --no-renames --untracked-files=all \
  --ignore-submodules=all > "$scratch/changes"

failed=0
while IFS= read -r -d '' entry; do
  file=${entry:3}
  [[ ${entry:0:2} != *D* && -f $file && ! -L $file ]] || continue
  if ! run_check entanglement file --metrics mi --format json -- "$file" \
      > "$scratch/report" 2> "$scratch/error"; then
    # Entanglement 1.1 returns an error for unsupported file types.
    [[ $(<"$scratch/error") == "Error: No registered grammar supports "* ]] && continue
    cat "$scratch/error"
    block "Entanglement failed for $file."
  fi
  finding=$(jq -er --arg path "$file" '
    .files | select(type == "array" and length == 1)
    | .[0].maintainability_index.score | numbers
    | if . <= 20 then "\($path | @json) has a maintainability score of \(.)." else "" end
  ' "$scratch/report") || block "Invalid Entanglement report for $file."
  if [[ -n $finding ]]; then
    printf '%s\n' "$finding"
    failed=1
  fi
done < "$scratch/changes"
(( failed == 0 )) || block "Each file must have a maintainability score above 20."
