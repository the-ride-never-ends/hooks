#!/usr/bin/env bash
# Exercise the experimental Stop command in a temporary Git worktree.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp"/{hooks,bin,work/src}
cp -- "$repo"/{entanglement.sh,stop.sh,logging.sh,tests.sh,turn.jq} "$tmp/hooks/"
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

# GIVEN one hook, WHEN it fails three times, THEN it permits the report.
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
rm broken.py

# GIVEN two Stop hooks, WHEN both fail, THEN both reasons share one instruction.
echo 21 > pyproject.toml
echo '{"type":"user","message":{"content":"work"}}' > "$tmp/events"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/bin/ruff"
chmod +x "$tmp/bin/ruff"
event=$(jq --arg path "$tmp/events" '.transcript_path = $path' <<< "$event")
retry=$(jq '.stop_hook_active = true' <<< "$event")

run_pair() {
  local tests_pid score_pid tests_status=0 score_status=0
  echo "$2" > staged.py
  "$tmp/hooks/tests.sh" <<< "$1" 2> "$tmp/tests" &
  tests_pid=$!
  "$hook" <<< "$1" 2> "$tmp/score" &
  score_pid=$!
  wait "$tests_pid" || tests_status=$?
  wait "$score_pid" || score_status=$?
  echo "$tests_status $score_status"
  cat "$tmp/tests" "$tmp/score"
}

fail_tests() {
  cat >> "$tmp/events" <<'JSON'
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"edit","name":"Edit","input":{"file_path":"edited.py"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"edit"}]}}
JSON
}

fail_tests
run_pair "$event" 20 > "$tmp/pair"
grep -qFx '2 2' "$tmp/pair"
grep -qF 'Ruff failed.' "$tmp/pair"
grep -qF '"staged.py"' "$tmp/pair"
grep -F 'Correct the error' "$tmp/pair" > "$tmp/instructions"

# GIVEN alternating failures, WHEN the third Stop fails, THEN request one report.
run_pair "$event" 21 > "$tmp/pair"
grep -qFx '2 0' "$tmp/pair"
echo '{"type":"user","message":{"content":"work"}}' >> "$tmp/events"
run_pair "$retry" 20 > "$tmp/pair"
grep -qFx '0 2' "$tmp/pair"
grep -qF '(2/3)' "$tmp/pair"
fail_tests
run_pair "$retry" 20 > "$tmp/pair"
grep -E 'one or two sentences|Correct the error' "$tmp/pair" >> "$tmp/instructions"
printf '%s\n' 'Correct the error before you finish.' \
  'In one or two sentences, tell the user which checks failed and why. Then end the turn.' > "$tmp/expected"
diff -u "$tmp/expected" "$tmp/instructions"

# GIVEN the report, WHEN the model stops, THEN both hooks permit the stop.
expected='0 0'
actual=$(run_pair "$retry" 20)
[[ $actual == "$expected" ]] || { echo "Expected $expected, got $actual." >&2; exit 1; }
echo "Entanglement hook tests passed."
