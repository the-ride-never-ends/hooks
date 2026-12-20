#!/usr/bin/env bash
# Exercise the public hook with recorded events and command-line checks.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
mkdir -p bin pkg tests hooks
cp -- "$repo"/{check.sh,tests.sh,logging.sh,turn.jq,imports.awk} hooks/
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
fi
if [[ $name == poetry ]]; then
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

codex='{"cwd":".","transcript_path":"events","turn_id":"now"}'
claude='{"cwd":".","transcript_path":"events"}'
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

cat > events <<'JSON'
{"type":"user","message":{"content":"work"}}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"ok","name":"Edit","input":{"file_path":"pkg/engine.py"}},{"type":"tool_use","id":"bad","name":"Write","input":{"file_path":"tests/test_unrelated.py"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"ok"},{"type":"tool_result","tool_use_id":"bad","is_error":true}]}}
JSON
: > "$LOG"
bash "$hook" <<< "$claude"
diff -u expected "$LOG"
for tool in ruff mypy python; do
  status=0
  FAIL="$tool" "$hook" <<< "$(jq '.stop_hook_active = true' <<< "$claude")" || status=$?
  [[ $status == 2 ]] || { echo "$tool failure returned $status on retry." >&2; exit 1; }
done
grep -qF ' finish status=2' "$TRACE"

export TRACE="$tmp/hooks/logs/check.log"
touch edit.py
post='{"cwd":".","tool_input":{"file_path":"edit.py"}}'
bash hooks/check.sh <<< "$post"
grep -qF ' done mypy status=0' "$TRACE"
status=0
FAIL=mypy bash hooks/check.sh <<< "$post" || status=$?
[[ $status == 2 ]] || { echo "PostToolUse returned $status on a mypy failure." >&2; exit 1; }
grep -qF ' done mypy status=1' "$TRACE"
grep -qF ' finish status=2' "$TRACE"
echo "Stop hook tests passed."
