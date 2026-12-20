#!/usr/bin/env bash
# Check successful edits from this turn, including on a Stop retry.
set -Eeuo pipefail
trap 'exit 2' ERR
exec 1>&2

hooks=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
input=$(cat)
cwd=$(jq -er '.cwd | strings | select(length > 0)' <<< "$input")
cd -- "$cwd"
cwd=$(pwd -P)
while [[ ! -f pyproject.toml ]]; do
  [[ $PWD == / ]] && exit 0
  cd ..
done
root=$PWD
transcript=$(jq -er '.transcript_path | strings | select(length > 0)' <<< "$input")
[[ $transcript == /* ]] || transcript=$cwd/$transcript
turn=$(jq -r '.turn_id // ""' <<< "$input")
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
# tac can receive SIGPIPE when jq finds the start of the turn.
jq -nj --arg turn "$turn" -f "$hooks/turn.jq" < <(tac -- "$transcript") > "$scratch/paths"

declare -A changed=() checks=() tests=()
while IFS= read -r -d '' path; do
  [[ $path == /* ]] || path=$cwd/$path
  IFS= read -r -d '' path < <(realpath -mz -- "$path")
  [[ $path == "$root"/* ]] || continue
  changed["${path#"$root"/}"]=1
done < "$scratch/paths"
(( ${#changed[@]} )) || exit 0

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
  ruff check -- "${!checks[@]}"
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

(( ${#checks[@]} || ${#tests[@]} )) || exit 0
python=$(poetry env info --executable)
[[ -x $python ]] || { echo "No Poetry environment in $PWD. Run poetry install."; exit 2; }
if (( ${#checks[@]} )); then
  mypy --python-executable "$python" -- "${!checks[@]}"
fi
if (( ${#tests[@]} )); then
  # Pytest returns 5 when the project markers deselect all selected tests.
  "$python" -m pytest -q -x -- "${!tests[@]}" || { result=$?; [[ $result == 5 ]] || exit 2; }
fi
