# Opus and Sonnet 5.6

## Decision

The user moved the profile to the newest release of each model family. Opus and
Sonnet change. Haiku and Fable stay: Claude Code's Claude API reference, with its
model table cached on 2026-12-10, lists Haiku 5.5 as the current Haiku and Fable
5.2 as the newest Fable, the releases the profile already runs.

| Role or slot | Before | After | Effort |
|---|---|---|---|
| Build (main session) | `claude-opus-5-5` | `claude-opus-5-6` | `high`, unchanged |
| Plan | `claude-opus-5-5` | `claude-opus-5-6` | `xhigh`, unchanged |
| Reviewer | `claude-opus-5-5` | `claude-opus-5-6` | `high`, unchanged |
| General | `claude-sonnet-5-5` | `claude-sonnet-5-6` | `medium`, unchanged |
| `ANTHROPIC_DEFAULT_OPUS_MODEL` | `claude-opus-5-5` | `claude-opus-5-6` | — |
| `ANTHROPIC_DEFAULT_SONNET_MODEL` | `claude-sonnet-5-5` | `claude-sonnet-5-6` | — |

Build's effort moves with its key: `modelSettings.claude-opus-5-6.effortLevel`
is `high`. Both families move together because the
[alias slot decision](2026-12-08-alias-slots-pinned.md) requires one version per
family: every role's model must match its family's slot.

## Rationale

- **The user chose the newer releases.** No release notes or model
  documentation were read for this record.
- **Each pair works on this account.** One call per model and effort pair
  returned `OK` on Claude Code 2.1.355, with `modelUsage` naming the requested
  model ([2026-12-22 evidence](../evidence/2026-12-22-capability.md)).
- **Effort is unchanged.** No reason to change effort came with the model
  change. Every role sets its effort explicitly, so a different default effort
  in the new models does not reach the profile.

## Known risks

- **Pricing not re-checked.** No price was read for this record.
- **No dispatch evidence for 5.6.** Only direct `-p` calls were made. That a
  dispatch lands on the 5.6 IDs rests on the frontmatter, the hook and the
  alias slots observed before.
- **A leftover key in an installed profile.** The merge adds
  `modelSettings.claude-opus-5-6` and does not remove
  `modelSettings.claude-opus-5-5`, which an earlier install wrote. The old entry
  is inert once `model` names 5.6. The rollback removes only the 5.6 entry, so
  delete the 5.5 entry by hand if you want it gone.

## Consequences

`settings.fragment.json`, `agents/planner.md`, `agents/reviewer.md`,
`agents/general-purpose.md`, `profile-test.sh` and `install-docs-test.sh` name
the 5.6 IDs. The README's model map, alias note, deviations 1 and 2, rollback
snippet and verification status reflect them. An installed profile needs the
three agent files re-copied and the settings fragment merged again.

## Evidence boundary

Live capability evidence is in
[`../evidence/2026-12-22-capability.md`](../evidence/2026-12-22-capability.md).
No role-fixture evidence exists.

Later corrections are appended as dated addenda, never edited in place.
