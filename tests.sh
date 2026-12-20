#!/usr/bin/env bash
# Check successful edits from this turn, including on a Stop retry.
set -euo pipefail
exec 1>&2

# Codex needs a message on stderr to continue the turn after exit 2.
block() {
  printf 'Stop check failed. %s\n' "$1" >&2
  exit 2
}
trap 'block "Check the error at line $LINENO of tests.sh and try again."' ERR

hooks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
source "$hooks/logging.sh"
log_path=$hooks/logs/tests.log
scratch=
trap 'log_event "finish status=$?"; if [[ -n $scratch ]]; then rm -rf -- "$scratch"; fi' EXIT
log_event start
input=$(cat)
cwd=$(jq -er '.cwd | strings | select(length > 0)' <<< "$input") ||
  block "The event needs a working directory."
cd -- "$cwd"
cwd=$(pwd -P)
while [[ ! -f pyproject.toml ]]; do
  if [[ $PWD == / ]]; then log_event "skip: no Python project"; exit 0; fi
  cd ..
done
root=$PWD
log_event "read edits for $(printf '%q' "$root")"
transcript=$(jq -er '.transcript_path | strings | select(length > 0)' <<< "$input") ||
  block "The event needs a transcript path."
[[ $transcript == /* ]] || transcript=$cwd/$transcript
turn=$(jq -r '.turn_id // ""' <<< "$input")
scratch=$(mktemp -d)
# tac can receive SIGPIPE when jq finds the start of the turn.
jq -nj --arg turn "$turn" -f "$hooks/turn.jq" < <(tac -- "$transcript") > "$scratch/paths"

declare -A changed=() checks=() tests=()
while IFS= read -r -d '' path; do
  [[ $path == /* ]] || path=$cwd/$path
  IFS= read -r -d '' path < <(realpath -mz -- "$path")
  [[ $path == "$root"/* ]] || continue
  changed["${path#"$root"/}"]=1
done < "$scratch/paths"
if (( ! ${#changed[@]} )); then log_event "skip: no recorded project edits"; exit 0; fi

: > "$scratch/modules"

declare -a scopes=() literals=() stems=()
for path in "${!changed[@]}"; do
  name=${path##*/}
  case $name in
    *.py|*.pyi)
      [[ ! -f $path ]] || checks["$path"]=1
      case $name in
        test_*.py|*_test.py) [[ ! -f $path ]] || tests["$path"]=1; continue ;;
        conftest.py) scopes+=("$(dirname -- "$path")/") ;;
      esac
      mod=${path#src/}
      mod=${mod%.*}
      mod=${mod%/__init__}
      printf '%s\n' "${mod//\//.}" >> "$scratch/modules"
      stems+=("${mod##*/}")
      # Search public names from the nearest package out to its parents.
      dir=$(dirname -- "$path")
      while [[ $dir != . && $dir != / ]]; do
        if [[ -f $dir/__init__.py ]]; then
          awk -v names="$scratch/modules" -v exports=1 -f "$hooks/imports.awk" \
            "./$dir/__init__.py" > "$scratch/exports"
          cat "$scratch/exports" >> "$scratch/modules"
        fi
        dir=$(dirname -- "$dir")
      done ;;
    *)
      literals+=(-e "$name")
      if [[ $name == *.feature && -f $path ]]; then
        stems+=("${name%.feature}")
        while read -r tag; do
          literals+=(-e "pytest.mark.${tag#@}")
        done < <(grep -oE '@[[:alnum:]_]+' -- "$path")
      fi ;;
  esac
done

if (( ${#checks[@]} )); then
  run_check ruff check -- "${!checks[@]}" || block "Fix the Ruff errors before you finish."
fi

if [[ -s $scratch/modules ]] || (( ${#literals[@]} )); then
  # Restrict discovery to visible pytest modules. Pass paths as separate arguments.
  rg --files -0 -g 'test_*.py' -g '*_test.py' -- . > "$scratch/candidates" || [[ $? == 1 ]]
  while IFS= read -r -d '' path; do
    path=${path#./}
    for scope in "${scopes[@]}"; do
      if [[ $scope == ./ || $path == "$scope"* ]]; then tests["$path"]=1; fi
    done
    name=${path##*/}
    for stem in "${stems[@]}"; do
      if [[ $name == "test_$stem.py" || $name == "${stem}_test.py" ]]; then tests["$path"]=1; fi
    done
  done < "$scratch/candidates"
  if [[ -s $scratch/modules ]]; then
    xargs -0 -r awk -v names="$scratch/modules" -f "$hooks/imports.awk" -- \
      < "$scratch/candidates" > "$scratch/matched"
    while IFS= read -r -d '' path; do tests["${path#./}"]=1; done < "$scratch/matched"
  fi
  if (( ${#literals[@]} )); then
    rg -lwF0 -g 'test_*.py' -g '*_test.py' "${literals[@]}" -- . > "$scratch/matched" || [[ $? == 1 ]]
    while IFS= read -r -d '' path; do tests["${path#./}"]=1; done < "$scratch/matched"
  fi
fi

log_event "selected python_files=${#checks[@]} test_files=${#tests[@]}"
(( ${#checks[@]} || ${#tests[@]} )) || exit 0
python=$(run_check poetry env info --executable) && [[ -x $python ]] ||
  block "No Poetry environment in $PWD. Run poetry install."
if (( ${#checks[@]} )); then
  run_check mypy --python-executable "$python" -- "${!checks[@]}" ||
    block "Fix the mypy errors before you finish."
fi
if (( ${#tests[@]} )); then
  # Pytest returns 5 when the project markers deselect all selected tests.
  run_check "$python" -m pytest -q -x -- "${!tests[@]}" || [[ $? == 5 ]] ||
    block "Fix the pytest failure before you finish."
fi
