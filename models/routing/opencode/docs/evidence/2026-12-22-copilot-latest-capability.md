# OpenCode 2 Capability Evidence — 2026-12-22

OpenCode 2.4.2, 2026-12-22, through the user's background service. Recorded with
the [Copilot latest models](../decisions/2026-12-22-copilot-latest-models.md)
decision.

## Catalogue

`opencode api GET /api/model` on the service, read twice because the first read
after start can be empty. The second read listed 35 models, 25 on
`github-copilot` and 10 on `opencode`, and none on `openai`. Each of these was
`status: active`, `enabled: true`, with variants `low` to `max`:
`claude-opus-5.5`, `claude-sonnet-5.6`, `gpt-6.2-sol`, `gpt-6.3-astra`.
`gpt-6-luna` adds `none`.

The Copilot models in that read, by line, newest last:

| Line | Models |
|---|---|
| Claude Opus | `claude-opus-5.5` |
| Claude Sonnet | `claude-sonnet-5`, `claude-sonnet-5.5`, `claude-sonnet-5.6` |
| Claude Haiku | `claude-haiku-4.5`, `claude-haiku-5.5` |
| GPT Sol | `gpt-5.6-sol`, `gpt-6-sol`, `gpt-6.1-sol`, `gpt-6.2-sol` |
| GPT Luna | `gpt-5.6-luna`, `gpt-6-luna` |
| GPT Astra | `gpt-6-astra`, `gpt-6.2-astra`, `gpt-6.3-astra` |

The rest were `auto`, `gpt-5.3-codex`, `gpt-6.1-terra`, four Gemini models,
`grok-4.7` and two `mai-code-2` models, none of them on a routed line.

`claude-opus-5.6` was **not** in the service's catalogue, although the CLI's
`opencode models` listed `github-copilot/claude-opus-5.6`. The provider's base
URL is Copilot Business. `opencode auth list` showed one stored credential,
GitHub Copilot (OAuth); the service had no `openai` credential.

## Successful-call capability

`opencode run --archived --model <provider/model#variant> --format json 'Reply with exactly: CAPABILITY_OK'`:

| Target | Roles | Result |
|---|---|---|
| `github-copilot/gpt-6.2-sol#high` | Build | `CAPABILITY_OK` |
| `github-copilot/gpt-6.2-sol#medium` | General | `CAPABILITY_OK` |
| `github-copilot/claude-sonnet-5.6#low` | Compaction | `CAPABILITY_OK` |
| `github-copilot/gpt-6.3-astra#xhigh` | Expert | `CAPABILITY_OK` |
| `github-copilot/claude-opus-5.6#xhigh` | Plan (candidate) | error 400 `provider.invalid-request`: "The requested model is not supported." |
| `github-copilot/claude-opus-5.6#high` | Reviewer (candidate) | same 400 |
| `github-copilot/claude-opus-5.6` (no variant) | — | `provider.no-route`: "Model unavailable" |
| `openai/gpt-6.2-sol#max` | Breakglass (candidate) | `provider.no-route`: "Model unavailable" |

Controls, the pins in place before this change:

| Target | Roles | Result |
|---|---|---|
| `github-copilot/claude-opus-5.5#high` | Reviewer | `CAPABILITY_OK` |
| `openai/gpt-6.1-sol#max` | Breakglass | `provider.no-route`: "Model unavailable" |
| `openai/gpt-6-astra#xhigh` | Expert | `provider.no-route`: "Model unavailable" |

## Evidence boundary

One trivial call per target, through `opencode run` and not through
`verify-effective-routing.sh --call` against an activated profile: the live
config still held the previous profile. The JSON events did not name the model
that answered, so these calls show that each target answers, not which model
the route resolved to. Role fitness is not shown.

The `openai` failures show that the service had no OpenAI credential, not that
OpenAI lacks the models: neither the old nor the candidate Breakglass target
could be tested. The Opus 5.6 failure is Copilot's answer for this account, and
probably reflects the organization's Copilot model policy rather than the model.
