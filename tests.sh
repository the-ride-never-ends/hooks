#!/usr/bin/env bash
# Check the whole project on every stop attempt, including retries.
cwd=$(jq -er '.cwd | strings | select(length > 0)') || {
  echo "Stop hook requires a working directory." >&2
  exit 2
}
cd -- "$cwd" || exit 2
while [[ ! -f pyproject.toml ]]; do
  [[ $PWD == / ]] && exit 0
  cd .. || exit 2
done

ruff check . >&2 || exit 2
python=$(poetry env info --executable) && [[ -x "$python" ]] || {
  echo "No Poetry environment in $PWD. Run poetry install." >&2
  exit 2
}
mypy --python-executable "$python" . >&2 || exit 2
poetry run pytest -q -x >&2 || exit 2
