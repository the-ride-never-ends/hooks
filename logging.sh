# Write one event at a time. Release the lock before running any check.
log_event() {
  local LC_ALL=C limit=1000000 line size
  [[ -n $log_path ]] || return 0
  printf -v line '%(%Y-%m-%dT%H:%M:%S%z)T pid=%d elapsed=%ds %s' -1 "$$" "$SECONDS" "$1"
  if (( ${#line} >= limit )); then line="${line:0:limit-4}..."; fi
  if ! (
    umask 077
    mkdir -p -- "${log_path%/*}" || exit 1
    exec 9>>"$log_path" || exit 1
    flock -x 9 || exit 1
    size=$(stat -c %s -- "$log_path") || exit 1
    if (( size + ${#line} + 1 > limit )); then
      : > "$log_path" || exit 1
    fi
    printf '%s\n' "$line" >&9
  ); then
    printf 'Cannot write hook log %s\n' "$log_path" >&2
    log_path=
  fi
  return 0
}

run_check() {
  local status=0 command
  # Quote each argument so that paths occupy one log line.
  LC_ALL=C printf -v command '%q ' "$@"
  log_event "run ${command% }"
  "$@" || status=$?
  log_event "done ${1##*/} status=$status"
  return "$status"
}
