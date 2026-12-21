#!/usr/bin/env bash
# Exercise the public hook with recorded events and command-line checks.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
mkdir -p bin pkg tests hooks
cp -- "$repo"/{check.sh,tests.sh,stop.sh,logging.sh,turn.jq,imports.awk} hooks/
hook=$tmp/hooks/tests.sh
touch pyproject.toml
printf '%s\n' 'count = 1' > pkg/engine.py
printf '%s\n' 'from .engine import count as total' > pkg/__init__.py
printf '%s\n' 'from pkg import total' > 'tests/test public_test.py'
printf '%s\n' 'def test_unrelated(): assert False' > tests/test_unrelated.py

export PATH="$tmp/bin:$PATH" LOG="$tmp/commands"
cat > bin/check <<'CHECK'
#!/usr/bin/env bash
name=${0##*/}
if [[ $name == ruff ]]; then
  grep -qF ' run ruff check ' "$TRACE" || exit 91
  if [[ ${!#} == */locations.py ]]; then
    case " $* " in
      *" --output-format json "*) printf '[{"fix":{"applicability":"%s"}}]\n' "$SAFETY" ;;
      *" --fix "*) echo "Fix failed." ;;
      *) echo "PLC0414 in locations.py" ;;
    esac
    exit 1
  fi
fi
if [[ $name == poetry ]]; then
  [[ $name != "${FAIL:-}" ]] || exit 1
  printf '%s\n' "${0%/*}/python"
else
  printf '%s' "$name" >> "$LOG"
  printf ' <%s>' "$@" >> "$LOG"
  printf '\n' >> "$LOG"
  [[ $name != "${FAIL:-}" ]]
fi
CHECK
chmod +x bin/check
for name in ruff poetry mypy python; do ln -s check "bin/$name"; done

codex='{"cwd":".","transcript_path":"events","session_id":"one","turn_id":"now","stop_hook_active":false}'
claude='{"cwd":".","transcript_path":"events","session_id":"two","stop_hook_active":false}'
export TRACE="$tmp/hooks/logs/tests.log"
cat > events <<'JSON'
{"type":"event_msg","payload":{"type":"task_started","turn_id":"old"}}
{"type":"event_msg","payload":{"type":"item_completed","turn_id":"old","item":{"type":"FileChange","status":"completed","changes":{"tests/test_unrelated.py":{}}}}}
{"type":"event_msg","payload":{"type":"task_started","turn_id":"now"}}
JSON
: > "$LOG"
bash "$hook" <<< "$codex"
[[ ! -s $LOG ]] || { echo "A read-only turn ran checks." >&2; exit 1; }

cat >> events <<'JSON'
{"type":"event_msg","payload":{"type":"item_completed","turn_id":"now","item":{"type":"FileChange","status":"completed","changes":{"pkg/engine.py":{}}}}}
JSON
cat > expected <<EOF_EXPECTED
ruff <check> <--> <pkg/engine.py>
mypy <--python-executable> <$tmp/bin/python> <--> <pkg/engine.py>
python <-m> <pytest> <-q> <-x> <--> <tests/test public_test.py>
EOF_EXPECTED
"$hook" <<< "$codex"
diff -u expected "$LOG"

# GIVEN a silent failure, WHEN the model stops, THEN stderr gives a reason.
expect_block() {
  local tool=$1 event=$2 expected=$3 blocked=2 status=0 reason
  reason=$(FAIL="$tool" "$hook" <<< "$event" 2>&1 >/dev/null) || status=$?
  [[ $status == "$blocked" && ${reason,,} == *"$expected"* ]] || {
    echo "Expected $blocked and $expected on stderr. Got $status and '$reason'." >&2
    exit 1
  }
}
expect_block ruff "$codex" ruff
expect_block poetry "$codex" poetry
expect_block mypy "$codex" mypy
expect_block python "$codex" pytest
expect_block '' '{"cwd":"."}' transcript
expect_block '' '{}' directory

# GIVEN two failed stops, WHEN a third check fails, THEN request a short report.
retry=$(jq '.stop_hook_active = true' <<< "$codex")
other=$(jq '.session_id = "other"' <<< "$codex")
expect_block ruff "$codex" "(1/3)"
expect_block mypy "$retry" "(2/3)"
expect_block ruff "$other" "(1/3)"
expect_block python "$retry" "one or two sentences"

# GIVEN the model's report, WHEN it stops, THEN no check runs again.
: > "$LOG"
FAIL=ruff "$hook" <<< "$retry"
[[ ! -s $LOG ]] || { echo "The hook checked the report." >&2; exit 1; }

# GIVEN a pending report, WHEN a new turn starts, THEN it starts at one.
expect_block ruff "$codex" "(1/3)"
expect_block ruff "$retry" "(2/3)"
expect_block ruff "$retry" "one or two sentences"
expect_block ruff "$codex" "(1/3)"

# GIVEN a successful stop, WHEN checks fail again, THEN the count starts at one.
"$hook" <<< "$retry"
expect_block ruff "$retry" "(1/3)"

cat > events <<'JSON'
{"type":"user","message":{"content":"work"}}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"ok","name":"Edit","input":{"file_path":"pkg/engine.py"}},{"type":"tool_use","id":"bad","name":"Write","input":{"file_path":"tests/test_unrelated.py"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"ok"},{"type":"tool_result","tool_use_id":"bad","is_error":true}]}}
JSON
: > "$LOG"
bash "$hook" <<< "$claude"
diff -u expected "$LOG"
retry=$(jq '.stop_hook_active = true' <<< "$claude")
expect_block ruff "$claude" ruff
expect_block mypy "$retry" mypy
expect_block python "$retry" "one or two sentences"
FAIL=ruff "$hook" <<< "$retry"
grep -qF ' finish status=2' "$TRACE"

export TRACE="$tmp/hooks/logs/check.log"
touch edit.py
post='{"cwd":".","tool_input":{"file_path":"edit.py"}}'
bash hooks/check.sh <<< "$post"
grep -qF ' done mypy status=0' "$TRACE"
status=0
blocked=2
expected=edit.py
reason=$(FAIL=mypy bash hooks/check.sh <<< "$post" 2>&1) || status=$?
[[ $status == "$blocked" && $reason == *"$expected"* ]] || {
  echo "Expected $blocked and $expected. Got $status and '$reason'." >&2
  exit 1
}
grep -qF ' done mypy status=1' "$TRACE"
grep -qF ' finish status=2' "$TRACE"

# GIVEN a lint error, WHEN a patch changes two files, THEN report both failures.
touch locations.py
patch='{"cwd":".","tool_input":{"command":"*** Update File: locations.py\n*** Add File: edit.py"}}'
expect_patch() {
  local expected=$2 status=0 reason
  reason=$(SAFETY="$1" FAIL=mypy bash hooks/check.sh <<< "$patch" 2>&1) || status=$?
  [[ $status == "$blocked" && $reason == "$expected"* && $reason == *edit.py* ]] || {
    echo "Expected $blocked, $expected and edit.py. Got $status and '$reason'." >&2
    exit 1
  }
}
expect_patch unsafe PLC0414
expect_patch safe "Fix failed."
echo "Stop hook tests passed."
