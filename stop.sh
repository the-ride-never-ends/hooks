# Read a Stop event and count failures for this hook and session.
name=${0##*/}
name=${name%.sh}
attempt=1
counter=

read_attempt() {
  local session previous
  session=$(jq -r '.session_id // empty' <<< "$input")
  [[ -n $session ]] || return 0
  [[ $session =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "Invalid session ID."; exit 1; }
  counter=$hooks/.stop/$name.$session
  [[ -f $counter ]] || return 0

  # Consume the count. Only another failure saves it again.
  previous=$(<"$counter")
  rm -- "$counter"
  jq -e '.stop_hook_active == true' <<< "$input" >/dev/null || return 0
  case $previous in
    1|2) attempt=$((previous + 1)) ;;
    3) log_event "allow final report after three failed stops"; exit 0 ;;
    *) echo "Invalid Stop count."; exit 1 ;;
  esac
}

# The third exit 2 gives the model one last response for the report.
block() {
  if [[ -n $counter ]]; then
    mkdir -m 700 -p -- "$hooks/.stop" || exit 1
    printf '%s\n' "$attempt" > "$counter" || exit 1
  fi
  printf 'Stop check failed (%d/3). %s\n' "$attempt" "$1" >&2
  if (( attempt == 3 )); then
    echo "Do not use tools or try another fix." >&2
    echo "In one or two sentences, tell the user what failed and why. Then end the turn." >&2
  else
    echo "${2:-Correct the error before you finish.}" >&2
  fi
  exit 2
}
trap 'block "Error at line $LINENO of ${0##*/}."' ERR

source "$hooks/logging.sh"
log_path=$hooks/logs/$name.log
scratch=
trap 'log_event "finish status=$?"; if [[ -n $scratch ]]; then rm -rf -- "$scratch"; fi' EXIT
log_event start
input=$(cat)
read_attempt
cwd=$(jq -er '.cwd | strings | select(length > 0)' <<< "$input") ||
  block "The event needs a working directory."
cd -- "$cwd"
