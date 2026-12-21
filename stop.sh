# Count a Stop once, even when both checks fail.
hook=${0##*/}
hook=${hook%.sh}
attempt=1
counter=

read_attempt() {
  local session last seen count failed
  session=$(jq -r '.session_id // empty' <<< "$input")
  [[ -n $session ]] || return 0
  [[ $session =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "Invalid session ID."; exit 1; }
  active=$(jq -r '.stop_hook_active == true' <<< "$input")
  counter=$hooks/.stop/$session
  mkdir -m 700 -p -- "$hooks/.stop" || exit 1
  {
    flock -x 8 || exit 1
    [[ -s $counter ]] || return 0
    read -r last seen count failed < "$counter"
    [[ $count =~ ^[1234]$ ]] || { echo "Invalid Stop count."; exit 1; }

    # Each command runs once per Stop. The second command joins the same attempt.
    if [[ $active == "$last" && $seen != "$hook" && $seen != both ]]; then
      attempt=$count
      seen=both
    elif [[ $active == true && $failed == yes ]]; then
      attempt=$((count + 1))
      seen=$hook
      failed=no
    else
      rm -- "$counter"
      return 0
    fi
    if [[ $seen == both && $attempt == 4 ]]; then
      rm -- "$counter"
    else
      echo "$active $seen $attempt $failed" > "$counter"
    fi
  } 8<"$hooks/.stop"
  if (( attempt == 4 )); then
    log_event "allow final report after three failed stops"
    exit 0
  fi
}

# Both reasons reach the model. Only the first failure gives instructions.
block() {
  local last seen count failed
  if [[ -n $counter ]]; then
    {
      flock -x 8 || exit 1
      seen=$hook
      if [[ -s $counter ]]; then
        read -r last seen count failed < "$counter"
        if [[ $failed == yes ]]; then
          echo "$active both $attempt yes" > "$counter" || exit 1
          printf '%s\n' "$1" >&2
          exit 2
        fi
      fi
      echo "$active $seen $attempt yes" > "$counter" || exit 1
    } 8<"$hooks/.stop"
  fi
  printf 'Stop check failed (%d/3). %s\n' "$attempt" "$1" >&2
  if (( attempt == 3 )); then
    echo "Do not use tools or try another fix." >&2
    echo "In one or two sentences, tell the user which checks failed and why. Then end the turn." >&2
  else
    echo "${2:-Correct the error before you finish.}" >&2
  fi
  exit 2
}
trap 'block "Error at line $LINENO of ${0##*/}."' ERR

source "$hooks/logging.sh"
log_path=$hooks/logs/$hook.log
scratch=
trap 'log_event "finish status=$?"; if [[ -n $scratch ]]; then rm -rf -- "$scratch"; fi' EXIT
log_event start
input=$(cat)
read_attempt
cwd=$(jq -er '.cwd | strings | select(length > 0)' <<< "$input") ||
  block "The event needs a working directory."
cd -- "$cwd"
