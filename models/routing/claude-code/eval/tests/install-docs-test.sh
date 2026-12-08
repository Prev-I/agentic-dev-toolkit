#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
# shellcheck source=models/routing/claude-code/eval/tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

# The README's merge and rollback snippets are what a person actually runs
# against their own settings.json. This runs both, verbatim, and pins that a
# merge followed by a rollback gives back exactly what the user had, however
# often it is repeated: restoring an old backup instead would throw away every
# settings change made since the first install.

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

py - "$bundle/README.md" "$workdir" <<'PY' || fail "README snippets could not be extracted"
import re, sys
from pathlib import Path
readme, work = Path(sys.argv[1]).read_text(encoding="utf-8"), Path(sys.argv[2])
for marker, name in (("Merge the settings fragment", "merge.py"), ("To roll back", "rollback.py")):
    section = readme.split(marker, 1)[1]
    block = re.search(r"<<'PY'\n(.*?)\nPY\n", section, re.S)
    assert block, f"no python snippet after {marker!r}"
    (work / name).write_text(block.group(1) + "\n", encoding="utf-8")
PY

# The user's own modelSettings in three shapes: an Opus 5.5 entry with other
# fields, another model only, and none at all. Rollback must give each back
# exactly, including removing the containers the merge created.
base='"theme": "dark", "env": {"MY_VAR": "1"}, "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/bin/true"}]}]}'
for own in ', "modelSettings": {"claude-sonnet-5-5": {"effortLevel": "low"}, "claude-opus-5-5": {"autoCompactWindow": "auto"}}' \
           ', "modelSettings": {"claude-sonnet-5-5": {"effortLevel": "low"}}' \
           ''; do
  user="{$base$own}"
  printf '%s\n' "$user" >"$workdir/settings.json"

  for _ in 1 2; do
    python3 "$workdir/merge.py" "$bundle/settings.fragment.json" "$workdir/settings.json"
  done
  py - "$workdir/settings.json" "$user" <<'PY' || fail "merge did not add the routing keys exactly once"
import json, sys
from routing import pin_hook_commands
s, own = json.load(open(sys.argv[1])), json.loads(sys.argv[2]).get("modelSettings", {})
assert s["model"] == "claude-opus-5-5" and "effortLevel" not in s, s
want = {model: dict(entry) for model, entry in own.items()}
want.setdefault("claude-opus-5-5", {})["effortLevel"] = "high"
assert s["modelSettings"] == want, s["modelSettings"]
assert s["env"] == {"MY_VAR": "1",
                    "ANTHROPIC_DEFAULT_OPUS_MODEL": "claude-opus-5-5",
                    "ANTHROPIC_DEFAULT_SONNET_MODEL": "claude-sonnet-5-5",
                    "ANTHROPIC_DEFAULT_HAIKU_MODEL": "claude-haiku-5-5",
                    "ANTHROPIC_DEFAULT_FABLE_MODEL": "claude-fable-5-2"}, s["env"]
assert len(pin_hook_commands(s)) == 1, s["hooks"]
assert s["theme"] == "dark", s
PY

  python3 "$workdir/rollback.py" "$workdir/settings.json"
  # The rollback names Build's model literally; it must be the fragment's.
  python3 - "$bundle/settings.fragment.json" "$workdir/rollback.py" <<'PY' || fail "rollback does not name the fragment's model and every env key"
import json, sys
fragment = json.load(open(sys.argv[1]))
rollback = open(sys.argv[2]).read()
for name in [fragment["model"], *fragment["env"]]:
    assert f'"{name}"' in rollback, name
PY
  py - "$workdir/settings.json" "$user" <<'PY' || fail "rollback did not restore the user's own settings"
import json, sys
assert json.load(open(sys.argv[1])) == json.loads(sys.argv[2]), open(sys.argv[1]).read()
PY
done

printf 'PASS: install-docs-test\n'
