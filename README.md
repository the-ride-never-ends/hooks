# Harness Hooks

Run Python checks for files edited with Claude Code or Codex. The Stop hook
checks the successful edits recorded in the current turn. A read-only turn
starts no check tools.

Last Updated: 2026-12-20T16:47:50-08:00

## Installation

Use Linux or WSL with Bash 4.4 or later, GNU coreutils, GNU awk, GNU xargs,
jq 1.6 or later, ripgrep, and `flock` from util-linux. Install Ruff, mypy,
and Poetry on the command path. Install the project's pytest dependencies
in its Poetry environment.

```bash
git clone https://github.com/the-ride-never-ends/hooks.git ~/.claude/hooks
```

Keep the scripts and filters in the same directory. In the Claude or Codex
hook settings, set the Stop command to the absolute path of `tests.sh`.
The hook reads the event from standard input. It needs no credentials or
environment variables.

## Usage

The Stop hook runs Ruff and mypy on existing Python files edited in the
current Poetry project. It runs edited pytest files and selects related
`test_*.py` and `*_test.py` files by module name, direct imports, and public
package exports. A change to `conftest.py` selects tests in its directory
and below it. A test can also match a fixture filename or a feature marker.
Project pytest options still apply. If pytest selects no tests, the hook
accepts exit code 5.

`check.sh` checks each edited Python file. It applies Ruff fixes only if
Ruff marks every fix for that file as safe. It reports errors that remain
and checks the other files in the patch. An edit error does not count
toward the Stop limit.

Only `tests.sh` runs at Stop by default.
Codex can show a final answer before the Stop checks finish.
If a selected check fails, the Stop hook writes a reason to standard error
and exits with code 2. Codex needs both to continue the turn.

The first two failures ask the model to correct the error. After three
consecutive failures, the hook asks the model to explain the failure in
one or two sentences and end the turn. The next Stop permits the report
without another check. The failure can still be present.

The limit applies to failed Stop attempts in one turn. If both Stop hooks
run, they share the limit. One or both can fail on each attempt. Each
failure returns code 2 with its diagnostic. Only the first failure gives
instructions to the model. The count resets when all checks pass or a new
turn starts.

Each hook runs once per Stop. The hooks use `session_id` and
`stop_hook_active` from Claude Code or Codex. They record the attempt,
which hooks ran, and the failure status in one file per session in `.stop/`.

The hook uses the edit events in the transcript. Shell writes without an
edit event and dependencies loaded at runtime can escape selection.

For a directory outside a Poetry project, the hook exits with status zero.

```bash
printf '%s\n' '{"cwd":"/"}' | bash ./tests.sh && echo "Stop hook passed"
```

## Experimental Entanglement check

`entanglement.sh` is a separate Stop hook. It is not enabled. To try it,
put Git and Entanglement 1.1.0 on the command path. Run this command
from the Git worktree you want to check.

```bash
jq -n --arg cwd "$PWD" '{cwd: $cwd}' | bash ~/.claude/hooks/entanglement.sh
```

The hook checks the current contents of staged, unstaged, and untracked
files across the worktree. It skips deleted files, ignored untracked files,
symbolic links, submodules, and file types that Entanglement cannot read.
For each file with a score of 20 or lower, the hook writes the repository
path and score to standard error. It then exits with code 2. It does not
round scores or use function scores.
An analysis error also blocks the stop and identifies the file.

The experimental hook shares the three-failure limit with `tests.sh`.
It writes to `logs/entanglement.log`.

## Runtime logs

Follow both hooks while they run.

```bash
tail -F ~/.claude/hooks/logs/{check,tests}.log
```

`check.log` records file-edit checks. `tests.log` records Stop checks.
Each entry includes the time, process ID, and elapsed seconds. The hooks
record each check command before it starts and its status when it ends.
Use the last `finish` entry in `tests.log` to check the Stop decision.
Status 0 permits the turn to end. Status 2 requests more work. The hook
sends the reason to the model.

Each log holds up to 1 MB (1,000,000 bytes). If the next entry would exceed
the limit, the hook clears that file and writes the new entry. Git ignores
the log directory.

## Tests

Run the offline checks from the repository root. These checks use local
command substitutes, so they do not need a Poetry environment.

```bash
bash tests/stop.sh
bash tests/logging.sh
bash tests/entanglement.sh
```

## License

[MIT License](LICENSE)
