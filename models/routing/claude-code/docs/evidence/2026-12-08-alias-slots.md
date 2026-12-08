# Alias Slot Evidence — 2026-12-08

Claude Code 2.1.339, 2026-12-08, Anthropic API. Method as in
[`2026-10-09-capability.md`](2026-10-09-capability.md): `claude -p` in an empty
scratch project, `--setting-sources project,local`, and the parent session's
`CLAUDE_CODE_SUBAGENT_MODEL`, `CLAUDE_CODE_EFFORT_LEVEL`, `ANTHROPIC_MODEL` and
`ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU,FABLE}_MODEL` unset, so no user setting,
hook or env applied. Each probe then set only the slots named in its row. The
model that served each request is read from `modelUsage` in the JSON output.
Nothing under `~/.claude` was changed.

## Documentation

From the Claude Code docs as read on 2026-12-08, through a summarizing fetch
tool, so the wording may differ slightly from the live page:

- env-vars: "`ANTHROPIC_DEFAULT_OPUS_MODEL`: Model ID that the `opus` alias
  resolves to, and that `opusplan` uses while Plan Mode is active." The
  `SONNET` entry reads the same for `sonnet`, and `opusplan` outside Plan Mode.
  "`ANTHROPIC_DEFAULT_FABLE_MODEL`: Model ID that the `fable` alias resolves
  to".
- model-config: "Unless you set `ANTHROPIC_DEFAULT_FABLE_MODEL`, the `fable`
  alias resolves to Fable 5 in Claude apps gateway sessions and to Fable 5.2
  everywhere else."
- model-config: "Aliases point to the recommended version for your provider
  and update over time. To pin to a specific version, use the full model name
  [...] or set the corresponding environment variable".
- sub-agents: the per-invocation `model` parameter wins over the agent's
  `model` field, and "On an Agent tool call, the parameter takes a model
  alias, not a full model ID or `inherit`."

The docs do not say that a per-call alias resolves through the slots. A2
below establishes that by observation.

## A1: the slot selects the alias's model

`claude -p --model <alias> --output-format json 'Reply with exactly OK'`:

| Alias | Slot value | is_error | result | modelUsage |
|---|---|---|---|---|
| `opus` | `claude-opus-5-5` | `False` | `'OK'` | `claude-opus-5-5` |
| `opus` | `claude-haiku-5-5` (control) | `False` | `'OK'` | `claude-haiku-5-5` |
| `opus` | unset | `False` | `'OK'` | `claude-opus-5-5` |
| `sonnet` | `claude-sonnet-5-5` | `False` | `'OK'` | `claude-sonnet-5-5` |
| `sonnet` | `claude-haiku-5-5` (control) | `False` | `'OK'` | `claude-haiku-5-5` |
| `sonnet` | unset | `False` | `'OK'` | `claude-sonnet-5-5` |
| `fable` | `claude-fable-5-2` | `False` | `'OK'` | `claude-fable-5-2` |
| `fable` | `claude-haiku-5-5` (control) | `False` | `'OK'` | `claude-haiku-5-5` |

**`VERIFIED`.** The controls show the variable is what picks the model. Unset,
each alias already resolves to the model the profile runs, so pinning changes
nothing today; it stops the alias moving later. `fable` unset was not run, to
avoid a second Fable call; per the model-config line quoted above it is
expected to resolve to Fable 5.2 here, which was not observed.

## A2: a per-call `model` on an `Agent` dispatch follows the slot

Session `--model claude-opus-5-5` (a full ID, so the session itself is outside
every slot), `--allowedTools Agent`, asked to dispatch `general-purpose` once
with an explicit `model` alias and the prompt `Reply with exactly PONG`. The
haiku slot was set to `claude-haiku-4-5` in every run, so a background request
would show as Haiku 4.5, and `claude-haiku-5-5` can only come from the slot
under test.

| Per-call `model` | Slots set | result | modelUsage |
|---|---|---|---|
| `sonnet` | `SONNET=claude-haiku-5-5`, `HAIKU=claude-haiku-4-5` | `'PONG'` | `claude-haiku-5-5`, `claude-opus-5-5` |
| `fable` | `FABLE=claude-haiku-5-5`, `HAIKU=claude-haiku-4-5` | `'PONG'` | `claude-haiku-5-5`, `claude-opus-5-5` |
| `sonnet` | `HAIKU=claude-haiku-4-5` only | `'PONG'` | `claude-opus-5-5`, `claude-sonnet-5-5` |

**`VERIFIED`.** The subagent ran on the model its alias's slot named, both for
`sonnet`, which Superpowers passes, and for `fable`. Which aliases a given
plugin passes was not observed here. No background request appeared in any run.

## Not covered

- An agent file's `model: sonnet` frontmatter alias. The bundle's agents name
  full IDs, so it does not apply to them.
- `opusplan` and the `[1m]` suffixes combined with a pinned slot.
- Billing: a `-p` call shows nothing about whether a request draws on usage
  credits.

Later corrections are appended as dated addenda, never edited in place.
