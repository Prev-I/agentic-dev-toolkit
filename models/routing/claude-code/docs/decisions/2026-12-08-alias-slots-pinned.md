# Alias Slots Pinned to the Profile

## Decision

The user chose to keep full model IDs in the agent files and the settings
fragment, and to pin the model aliases to the same IDs. The fragment's `env`
now sets all four alias slots, not only the haiku one:

| Variable | Value |
|---|---|
| `ANTHROPIC_DEFAULT_OPUS_MODEL` | `claude-opus-5-5` |
| `ANTHROPIC_DEFAULT_SONNET_MODEL` | `claude-sonnet-5-5` |
| `ANTHROPIC_DEFAULT_HAIKU_MODEL` | `claude-haiku-5-5` (unchanged) |
| `ANTHROPIC_DEFAULT_FABLE_MODEL` | `claude-fable-5-2` |

No role changes model or effort.

## Context

The question was whether the bundle should name aliases (`opus`, `sonnet`)
instead of full IDs, so that it agrees with plugins that can only name
aliases. Superpowers passes `model: "sonnet"` on implementation dispatches.
pstack ([`michael-denyer/pstack-claude`](https://github.com/michael-denyer/pstack-claude),
MIT), read at 0.9.174 and not observed running, names an alias per role in its
skills and lists `fable` among the default seats of its review and design
panels. On an `Agent` call the per-call `model` takes an alias only, so
neither plugin can name a version. Both plugins' choices were therefore following Claude Code's
alias defaults, while the profile's own roles stayed on pinned IDs. A model
release would have split the two silently.

## Rationale

- **Full IDs stay.** Each model change so far came with its own record of
  price and behaviour: the Haiku 5.5 move found a prompt-length price threshold
  and about 30% more tokens per text. Aliases would bring such changes in with
  a Claude Code update, unreviewed. The alignment check also needs a fixed
  value to compare, and Build's effort is keyed by the full ID under
  `modelSettings`.
- **The slots close the gap from the other side.** With each slot naming the
  profile's model for its family, an alias picked by any plugin resolves to
  the same version the profile runs. A model change stays one decision; it now
  updates the slot as well, and `profile-test.sh` fails if it does not.
- **It works on dispatches, not only on `--model`.** The docs describe the
  slots as deciding what an alias resolves to but say nothing about subagent
  dispatches. A control run showed an `Agent` call with `model: "sonnet"` and
  with `model: "fable"` landing on the slot's model
  ([2026-12-08 evidence](../evidence/2026-12-08-alias-slots.md), A2).
- **Today it changes nothing observable.** Unset, `opus` and `sonnet` were
  observed resolving to Opus 5.5 and Sonnet 5.5 (A1). `fable` unset was not
  run; the docs say it resolves to Fable 5.2 outside Claude apps gateway
  sessions. The pins only stop them moving.

## Known risks

- **The slots apply to the user too.** `/model opus` and `--model sonnet` stop
  following newer releases until a decision moves the slot. That is the point,
  but it applies to the human as well as to plugins.
- **The fable slot does not limit Fable use.** It fixes the version, not how
  often a plugin picks Fable. A plugin whose panels include a Fable seat still
  spends it on every run; that is a policy question for `model-routing.md`, not
  a routing one.
- **Not covered by the evidence.** `opusplan`, the `[1m]` suffixes with a
  pinned slot, `/model`, and a frontmatter alias were not observed (evidence,
  Not covered). A plugin agent whose frontmatter names an alias is expected,
  not shown, to follow the slot.
- **The merge overwrites the user's own slot values.** A slot pinned to a
  `[1m]` variant or a provider's model ID is replaced, and the rollback then
  removes it rather than restoring it; the dated backup holds the old value.
- **Nested runs inherit the pins.** `env` in settings reaches every process
  Claude Code starts, so a `claude -p` started from a Bash tool call runs with
  the pinned slots too. A probe that needs a clean alias must unset them, as
  the evidence method does.
- **One version per family.** `profile-test.sh` requires every role to equal
  its family's slot, so two roles on different versions of one family need
  that test changed, with a decision record.
- **Dropping a slot later leaves it installed.** The check compares only what
  the fragment sets, and the rollback names the slots literally, so a slot
  removed from a future fragment stays in an installed `settings.json` until
  removed by hand. That record should say so.
- **The rollback names the slots literally.** A slot added later must be added
  to the README's rollback snippet too. `install-docs-test.sh` fails when the
  snippet misses one of the fragment's `env` keys.

## Consequences

`settings.fragment.json` sets the four slots. `check_alignment.py` derives the
`env` keys it compares from the fragment, so every slot is `DRIFT` when changed
or removed. `profile-test.sh` pins the four values and checks that every
role's model equals its family's slot. The README's model map, routing
explanation, rollback snippet, alignment table and verification status cover
the slots. An installed profile needs the settings merge re-run.

## Evidence boundary

Live evidence is in
[`../evidence/2026-12-08-alias-slots.md`](../evidence/2026-12-08-alias-slots.md).
No role-fixture evidence exists.

Later corrections are appended as dated addenda, never edited in place.
