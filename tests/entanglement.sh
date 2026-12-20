#!/usr/bin/env bash
# Exercise the experimental Stop command in a temporary Git worktree.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp"/{hooks,bin,work/src}
cp -- "$repo"/{entanglement.sh,stop.sh,logging.sh,tests.sh} "$tmp/hooks/"
hook=$tmp/hooks/entanglement.sh
export PATH="$tmp/bin:$PATH" LOG="$tmp/files"
cat > "$tmp/bin/entanglement" <<'CHECK'
#!/usr/bin/env bash
set -eu
file=${!#}
printf '%s\n' "$file" >> "$LOG"
case $file in
  *.md) echo "Error: No registered grammar supports $file" >&2; exit 1 ;;
  invalid.py) echo '{}' ; exit 0 ;;
  broken.py) echo "Analysis failed." >&2; exit 1 ;;
esac
printf '{"files":[{"maintainability_index":{"score":%s},"functions":[{"maintainability_index":{"score":20}}]}]}\n' "$(cat -- "$file")"
CHECK
chmod +x "$tmp/bin/entanglement"

cd "$tmp/work"
git init -q
printf 'ignored.py\n' > .gitignore
for file in unchanged.py removed.py old.py src/edited.py; do echo 20 > "$file"; done
git add .
git -c user.name=Test -c user.email=test@example.invalid commit -qm "Test files"
event='{"cwd":"src","session_id":"example","stop_hook_active":false}'
retry=$(jq '.stop_hook_active = true' <<< "$event")

# GIVEN a clean worktree, WHEN the hook runs, THEN it starts no analysis.
: > "$LOG"
"$hook" <<< "$event"
[[ ! -s $LOG ]] || { echo "A clean worktree started an analysis." >&2; exit 1; }

git mv old.py 'src/moved file.py'
git rm -q removed.py
echo 20.0 > src/edited.py
echo 20 > staged.py
git add staged.py
echo 20 > ignored.py
echo 20 > ./-new.py
echo 19.99 > lower.py
echo 20.01 > higher.py
touch notes.md
ln -s unchanged.py link.py

expect_failure() {
  local input=$1 expected=$2 status=0 blocked=2
  "$hook" <<< "$input" > "$tmp/out" 2> "$tmp/error" || status=$?
  [[ $status == "$blocked" && ! -s $tmp/out && $(<"$tmp/error") == *"$expected"* ]] || {
    echo "Expected $blocked and $expected. Got $status and $(<"$tmp/error")." >&2
    exit 1
  }
}

# GIVEN changed files, WHEN scores differ, THEN list file scores of 20 or less.
expect_failure "$event" "(1/3)"
printf '%s\n' '-new.py' lower.py src/edited.py 'src/moved file.py' staged.py > "$tmp/expected"
sed -n 's/^"\(.*\)" has a maintainability score.*/\1/p' "$tmp/error" | LC_ALL=C sort > "$tmp/actual"
diff -u "$tmp/expected" "$tmp/actual"

# GIVEN two hooks, WHEN both run, THEN each has its own count.
"$tmp/hooks/tests.sh" <<< "$retry"
expect_failure "$retry" "(2/3)"
expect_failure "$retry" "one or two sentences"
: > "$LOG"
"$hook" <<< "$retry"
[[ ! -s $LOG ]] || { echo "The hook checked the final report." >&2; exit 1; }

# GIVEN corrected scores, WHEN the hook runs, THEN it permits a stop.
for file in ./-new.py lower.py src/edited.py 'src/moved file.py' staged.py; do echo 21 > "$file"; done
"$hook" <<< "$event"

# GIVEN a tool or report error, WHEN the hook fails, THEN name the file.
touch invalid.py
expect_failure "$event" invalid.py
mv invalid.py broken.py
expect_failure "$retry" broken.py
echo "Entanglement hook tests passed."
