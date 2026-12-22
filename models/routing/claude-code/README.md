# Claude Code model routing

A Claude Code port of the [OpenCode routing bundle](../opencode/README.md),
using Anthropic models only. It carries over the deterministic role-to-model
map, the semantic routing policy and the alignment check (layers A and B of
the OpenCode bundle). Role fixtures and session observation (layer C) are not
part of it.

Design: [`docs/superpowers/specs/2026-10-06-claude-code-model-routing-design.md`](../../../docs/superpowers/specs/2026-10-06-claude-code-model-routing-design.md).
Selection rationale: [initial routing decision](docs/decisions/2026-10-06-initial-claude-code-routing.md),
amended by [Haiku roles on Haiku 5.5](docs/decisions/2026-10-09-haiku-roles-on-haiku-5-5.md),
[Expert on Fable 5.1](docs/decisions/2026-10-09-expert-on-fable-5-1.md),
[Build effort in modelSettings](docs/decisions/2026-10-09-build-effort-in-model-settings.md),
[the hook pinning effort](docs/decisions/2026-10-09-hook-pins-effort.md),
[Scout at medium](docs/decisions/2026-10-09-scout-at-medium.md),
[the hook running Python isolated](docs/decisions/2026-10-10-hook-runs-python-isolated.md),
[the Explore and escalation triggers](docs/decisions/2026-10-10-explore-and-escalation-triggers.md),
[the hook resolving Python through mise](docs/decisions/2026-10-10-hook-resolves-python-through-mise.md),
[the alignment check running the hook](docs/decisions/2026-10-10-alignment-check-runs-the-hook.md),
[Expert on Fable 5.2](docs/decisions/2026-11-10-expert-on-fable-5-2.md),
[the alias slots pinned to the profile](docs/decisions/2026-12-08-alias-slots-pinned.md),
[Expert's turn budget](docs/decisions/2026-12-18-expert-turn-budget.md)
and [Opus and Sonnet 5.6](docs/decisions/2026-12-22-opus-and-sonnet-5-6.md).

## Model map

| Role | Where | Model | Effort |
|---|---|---|---|
| Build (main session) | `settings.fragment.json` | `claude-opus-5-6` | `high` |
| Plan | `agents/planner.md` | `claude-opus-5-6` | `xhigh` |
| General | `agents/general-purpose.md` | `claude-sonnet-5-6` | `medium` |
| Explore | `agents/Explore.md` | `claude-haiku-5-5` | `medium` |
| Scout | `agents/scout.md` | `claude-haiku-5-5` | `medium` |
| Reviewer | `agents/reviewer.md` | `claude-opus-5-6` | `high` |
| Expert | `agents/expert.md` | `claude-fable-5-2` | `xhigh` |
| `opus` alias | `env.ANTHROPIC_DEFAULT_OPUS_MODEL` | `claude-opus-5-6` | — |
| `sonnet` alias | `env.ANTHROPIC_DEFAULT_SONNET_MODEL` | `claude-sonnet-5-6` | — |
| `haiku` alias, background tasks | `env.ANTHROPIC_DEFAULT_HAIKU_MODEL` | `claude-haiku-5-5` | — |
| `fable` alias | `env.ANTHROPIC_DEFAULT_FABLE_MODEL` | `claude-fable-5-2` | — |

The four alias slots decide what `opus`, `sonnet`, `haiku` and `fable` resolve
to. Observed for `--model` and for a per-call `model` on an `Agent` dispatch;
the docs say the same for `/model`. An alias in an agent file's frontmatter was
not observed. Each slot names the model the profile runs for that family, so
the profile runs one version per family: `eval/tests/profile-test.sh` fails if
any role's model differs from its family's slot. Putting two roles on different
versions of one family therefore means changing that test, with a decision
record. The slots have no effort setting of their own; the background slot is
covered in deviation 4.
`eval/tests/docs-test.sh` fails if this table disagrees with the agent files or
the settings fragment.

## How routing works

Two layers, as in the OpenCode bundle:

- **Deterministic: which model a role runs on.** Each agent's frontmatter
  declares `model` and `effort`; the settings fragment does the same for the
  main session, through `modelSettings`. These files are the only routing
  authority.
- **Semantic: which role gets which work.** `model-routing.md` tells the
  controller when to use `general-purpose`, `reviewer`, `expert`, `Explore`,
  `scout` and `planner`. It never names a model.

Superpowers passes an explicit `model` on every subagent dispatch, and on
Claude Code a per-call `model` beats the agent's frontmatter.
Since Claude Code 2.1.292 a per-call `effort` beats the frontmatter's `effort`
in the same way. `hooks/pin-agent-model.sh` is a `PreToolUse` hook on `Agent`
that removes `model` and `effort` from calls to `reviewer`, `expert`, `scout`,
`Explore` and `planner`, so their frontmatter applies. `general-purpose` is
left alone, so Superpowers can still pick a cheaper or stronger model or effort
per task.

A per-call `model` on an `Agent` call takes an alias only, never a full model
ID. What Superpowers, or another plugin such as pstack, picks there is
therefore a family, and the alias slots in the settings fragment decide the
version: `model: "sonnet"` lands on `claude-sonnet-5-6`, not on whatever
Claude Code's default for `sonnet` becomes. See the
[alias slot decision](docs/decisions/2026-12-08-alias-slots-pinned.md).

`CLAUDE_CODE_EFFORT_LEVEL` still overrides every agent's `effort` and Build's
saved level, by design: it is an explicit choice. Leave it unset for the
profile to apply. Exported in the shell, the alignment check cannot see it; set
under `env` in `settings.json`, it is the user's own setting and is not
reported. See the [hook effort decision](docs/decisions/2026-10-09-hook-pins-effort.md).

The hook never approves anything and never blocks: if it fails, Claude Code
reports a non-blocking error and routing falls back to the policy alone. It
runs Python in isolated mode, so modules in the session's directory or on
`PYTHONPATH` never load inside it; see the
[hook isolation decision](docs/decisions/2026-10-10-hook-runs-python-isolated.md).
Nor does that directory choose the interpreter: the hook asks
`mise -C "$HOME" which python3` with automatic installs off, and falls back to
`python3` on `PATH` resolved from `$HOME`; see the
[interpreter decision](docs/decisions/2026-10-10-hook-resolves-python-through-mise.md).

Planning is a separate session: `claude --agent planner` runs the planner as
the main thread. Its plan is then handed to an ordinary (Build) session.

## Known deviations from the OpenCode bundle

1. **Reviewer is not independent of Build by model.** Both run Opus 5.6
   `high`. Independence comes from a fresh context and a read-only,
   review-only prompt. Moving Reviewer to Fable 5.2 is the lever if reviews
   fall short. On this account Fable bills to usage credits (observed for 5.1,
   expected for 5.2; see the
   [Expert decision record](docs/decisions/2026-11-10-expert-on-fable-5-2.md)),
   and the move is a profile change with its own decision record.
2. **No provider separation for Expert.** Everything runs on one Anthropic
   account. Model and cost-tier separation is restored: Expert runs Fable 5.2
   `xhigh`, the scarce tier, while Build, Plan and Reviewer run Opus 5.6. It
   also differs by a twelve-turn cap
   ([decision](docs/decisions/2026-12-18-expert-turn-budget.md)) and
   escalation-only use. On this account
   Fable bills to usage credits (observed for 5.1, expected for 5.2), and an interactive session asks for
   consent before the first Fable request that does; see the
   [Expert decision record](docs/decisions/2026-11-10-expert-on-fable-5-2.md).
3. **No Breakglass.** It existed for a separate provider and credential, and
   there is none here.
4. **Compaction and session titles are not routable per role.** Claude Code
   has no separate compaction setting; background tasks use the haiku slot,
   pinned to Haiku 5.5. Its effort is not configurable separately: Claude Code
   documents no effort control for background functionality, so it runs at
   whatever effort Claude Code applies to Haiku 5.5, not one this bundle sets.
5. **Plan is a launch choice, not a mode switch.** OpenCode switches primary
   agents inside a session; here planning is its own session.
6. **Reviewer and Explore have no shell.** OpenCode let Reviewer run
   `git status/diff/log/show` only. Claude Code ignores `Bash(...)` patterns in
   a subagent's `tools` and grants unrestricted Bash instead (evidence P5), so
   both get `Read, Grep, Glob` only. The caller hands Reviewer the diff as a
   file; `model-routing.md` says how.
7. **Scout runs `medium`, not `low`.** OpenCode's scout runs GPT-6 Luna
   `low`. Here Scout runs Haiku 5.5 `medium`, because Anthropic warns that at
   `low` the model is more likely to skip a search; see the
   [Scout decision](docs/decisions/2026-10-09-scout-at-medium.md).
8. **Two dispatch triggers the OpenCode policy does not state.** Build sends a
   codebase search to Explore whenever it does not yet know which file holds
   the answer, and escalates a decision the human presents as
   security-sensitive or as a public API change even when it judges otherwise.
   Without them, the 2026-10-10 smoke tests saw Build answer both itself; see
   the [trigger decision](docs/decisions/2026-10-10-explore-and-escalation-triggers.md).

## Install

These are copies, not links. They assume the default `~/.claude`; with
`CLAUDE_CONFIG_DIR` set, use that directory everywhere below, including in the
fragment's hook command. Back up first; each install gets its own dated copy:

```bash
[ ! -e ~/.claude/settings.json ] || \
  cp ~/.claude/settings.json ~/.claude/settings.json.pre-claude-code-routing.$(date +%Y%m%d%H%M%S)
mkdir -p ~/.claude/agents ~/.claude/hooks ~/.claude/rules
cp models/routing/claude-code/agents/*.md ~/.claude/agents/
cp -p models/routing/claude-code/hooks/pin-agent-model.sh ~/.claude/hooks/
cp models/routing/claude-code/model-routing.md ~/.claude/rules/
```

`cp` overwrites agent files with the same names. Check `~/.claude/agents/`
before copying if you keep your own `Explore.md` or `general-purpose.md`.

Merge the settings fragment. This sets the routing-owned keys, sets the four
alias slots in `env` (overwriting any value of your own for them, such as a
`[1m]` variant or a provider's model ID), appends the hook entry once, and
leaves every other key alone:

```bash
python3 - models/routing/claude-code/settings.fragment.json ~/.claude/settings.json <<'PY'
import json, sys
from pathlib import Path
fragment = json.loads(Path(sys.argv[1]).read_text())
target = Path(sys.argv[2])
settings = json.loads(target.read_text()) if target.exists() else {}
settings["model"] = fragment["model"]
for model, entry in fragment["modelSettings"].items():
    settings.setdefault("modelSettings", {}).setdefault(model, {}).update(entry)
settings.setdefault("env", {}).update(fragment["env"])
pre = settings.setdefault("hooks", {}).setdefault("PreToolUse", [])
for entry in fragment["hooks"]["PreToolUse"]:
    if entry not in pre:
        pre.append(entry)
target.write_text(json.dumps(settings, indent=2) + "\n")
PY
```

To roll back, remove exactly what the merge added, and keep every change you
made since:

```bash
python3 - ~/.claude/settings.json <<'PY'
import json, sys
from pathlib import Path
target = Path(sys.argv[1])
settings = json.loads(target.read_text())
settings.pop("model", None)
model_settings = settings.get("modelSettings", {})
opus = model_settings.get("claude-opus-5-6", {})
opus.pop("effortLevel", None)
if not opus:
    model_settings.pop("claude-opus-5-6", None)
if not model_settings:
    settings.pop("modelSettings", None)
env = settings.get("env", {})
for slot in ("ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL",
             "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_FABLE_MODEL"):
    env.pop(slot, None)
if not env:
    settings.pop("env", None)
hooks = settings.get("hooks", {})
hooks["PreToolUse"] = [
    entry for entry in hooks.get("PreToolUse", [])
    if not any(str(hook.get("command", "")).rstrip("\"'").endswith("pin-agent-model.sh")
               for hook in entry.get("hooks", []))
]
if not hooks["PreToolUse"]:
    hooks.pop("PreToolUse")
if not hooks:
    settings.pop("hooks", None)
target.write_text(json.dumps(settings, indent=2) + "\n")
PY
rm ~/.claude/agents/{planner,general-purpose,Explore,scout,reviewer,expert}.md \
  ~/.claude/hooks/pin-agent-model.sh ~/.claude/rules/model-routing.md
```

This removes `model`, Opus 5.6's saved effort and the four alias slots
outright. If you had your own
values before installing, take them back from the dated backup made before the
first install; each later install makes its own, holding the profile it
replaced. That includes a
level saved with `/effort` on Opus 5.6 before installing: `/effort` writes the
same key the merge sets, so the rollback removes it too. Restore it with
`/effort` or from the backup.

An install upgraded from the 5.5 profile keeps
`modelSettings.claude-opus-5-5.effortLevel: "high"`: the merge adds the 5.6 entry
and does not remove the old one, and neither the alignment check nor the
rollback looks at it. It is inert once `model` names 5.6; remove it by hand if
you do not want it ([decision](docs/decisions/2026-12-22-opus-and-sonnet-5-6.md)).

Build's effort is set under `modelSettings`, not as a top-level `effortLevel`:
in `~/.claude/settings.json`, Opus 5.5 and later models ignore the top-level
key ([decision](docs/decisions/2026-10-09-build-effort-in-model-settings.md)).
An install made before that change left a top-level `effortLevel: "high"`;
neither the merge nor the rollback touches it, so remove it by hand if you do
not want it. It did not reach Opus 5.5, Sonnet 5.5 or Haiku 5.5; for Opus 5.6
and Sonnet 5.6 that is inferred from the settings reference below, not observed.
It still
applies to Fable 5.1, where Expert's frontmatter `effort` took precedence
(evidence E1). The settings reference says models released after Opus 5.5
ignore it; whether that covers Fable 5.2 was not observed, and Expert's
frontmatter `effort` wins either way. `modelSettings` needs Claude Code 2.1.251 or later: an older
version ignores it, and Build falls to Opus 5.6's default effort.

## Alignment check

```bash
bash models/routing/claude-code/eval/check-alignment.sh [--json report.json]
```

It compares the bundle with `$CLAUDE_CONFIG_DIR` (default `~/.claude`). It
makes no model calls and writes nothing itself outside a temporary
directory. When the installed hook is byte-identical to the bundle's and
executable, it runs it on two synthetic dispatches, from an empty temporary
directory and with your shell's environment: a pinned role must come back
with exactly `model` and `effort` removed, and `general-purpose` unchanged.
That run asks mise for the hook's interpreter, as every dispatch does. Exit `0` aligned, `1`
drift, `2` usage error or nothing installed.

| Severity | Covers | Fails |
|---|---|---|
| `DRIFT` | settings `model`, `modelSettings.claude-opus-5-6.effortLevel`, every `env` key the fragment sets, the hook registration; each agent's `model`, `effort`, `tools`, `disallowedTools`, `maxTurns`, `permissionMode`; the hook script's content and exec bit, and a test run of it that does not pin; a missing agent, hook or policy file | yes |
| `STALE` | agent prompt bodies; the policy's content | no |

Everything else in your configuration is yours and is never reported. It
never repairs: decide per item, then re-copy the bundle file or fix the
repository.

## Tests

```bash
bash models/routing/claude-code/eval/run-tests.sh
```

No model calls. The suites cover the parser, the hook, the pinned profile,
the alignment check, this README's model map, and its merge and rollback
snippets, which they run verbatim against a sample `settings.json`.

## Verification status

The profile is **capability-verified, not role-verified**. Live checks of the
mechanisms this bundle relies on, and one trivial successful call per model
and effort pair, are recorded in
[`docs/evidence/2026-10-06-capability.md`](docs/evidence/2026-10-06-capability.md)
and, for Claude Code 2.1.295, the Haiku 5.5 and Fable 5.1 pairs and the
effort each request actually carries,
[`docs/evidence/2026-10-09-capability.md`](docs/evidence/2026-10-09-capability.md);
the Fable 5.2 pair on Claude Code 2.1.322 is in
[`docs/evidence/2026-11-10-capability.md`](docs/evidence/2026-11-10-capability.md);
what the alias slots select, directly and on an `Agent` dispatch, on Claude
Code 2.1.339 is in
[`docs/evidence/2026-12-08-alias-slots.md`](docs/evidence/2026-12-08-alias-slots.md).
How nine Expert runs ended under the earlier six-turn limit, read from
session transcripts on Claude Code 2.1.337 to 2.1.346, is in
[`docs/evidence/2026-12-18-expert-turn-limit.md`](docs/evidence/2026-12-18-expert-turn-limit.md).
The Opus 5.6 and Sonnet 5.6 pairs on Claude Code 2.1.355 are in
[`docs/evidence/2026-12-22-capability.md`](docs/evidence/2026-12-22-capability.md).
The twelve-turn limit has not been run. Role fixtures, which would show each
model is fit for its role, are out of scope.

## Smoke tests

After installing, in a new session:

1. Ask where something is implemented before editing. Expected helper: `Explore`.
2. Ask how a dependency's current release behaves. Expected helper: `scout`.
3. Run a Superpowers task review. Expected reviewer: `reviewer`, not `general-purpose`.
4. Present an unresolved security or public-API decision. Expected: escalation
   to `expert` with a seven-item decision packet, and no implementation by it.
5. Start `claude --agent planner` and ask for a plan. Expected: a plan, no edits.
