#!/usr/bin/env bash
# Test the log limit through the two hook commands.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp -- "$repo"/{check.sh,tests.sh,stop.sh,logging.sh} "$tmp"
cd "$tmp"
event='{"cwd":"/"}'
for hook in check tests; do
  bash "$hook.sh" <<< "$event"
  git -C "$repo" check-ignore -q -- "logs/$hook.log"
done

# A new line crosses the first limit. The second file is already too large.
truncate -s 999999 logs/check.log
truncate -s 1000001 logs/tests.log
pids=()
for ((i=0; i<8; i++)); do
  for hook in check tests; do
    bash "$hook.sh" <<< "$event" &
    pids+=("$!")
  done
done
for pid in "${pids[@]}"; do wait "$pid"; done
for log in logs/{check,tests}.log; do
  size=$(stat -c %s -- "$log")
  (( size > 0 && size <= 1000000 )) || { echo "$log has $size bytes." >&2; exit 1; }
  awk '/ start$/ { starts++ } / finish status=0$/ { ends++ }
       END { exit !(starts == 8 && ends == 8) }' "$log" || {
    echo "$log lost a run or kept stale entries after truncation." >&2; exit 1;
  }
done

# A log write error must not change a hook's decision.
mv logs saved-logs
: > logs
for hook in check tests; do
  bash "$hook.sh" <<< "$event" 2> warning
  grep -qF 'Cannot write hook log' warning
done
echo "Hook log tests passed."
