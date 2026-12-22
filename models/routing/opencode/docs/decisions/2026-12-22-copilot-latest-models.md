# Copilot Latest Models

## Decision

The user asked for every role on the newest model of its line, and for every
role except Breakglass on GitHub Copilot. Breakglass stays on direct OpenAI. The
v2 profile becomes `v8-opencode2-2026-12-22`:

| Role | Before | After | Variant |
|---|---|---|---|
| default model | `github-copilot/gpt-6.1-sol` | `github-copilot/gpt-6.2-sol` | — |
| Build | `github-copilot/gpt-6.1-sol` | `github-copilot/gpt-6.2-sol` | `high` |
| General | `github-copilot/gpt-6.1-sol` | `github-copilot/gpt-6.2-sol` | `medium` |
| Compaction | `github-copilot/claude-sonnet-5.5` | `github-copilot/claude-sonnet-5.6` | `low` |
| Expert | `openai/gpt-6-astra` | `github-copilot/gpt-6.3-astra` | `xhigh` |
| Plan | `github-copilot/claude-opus-5.5` | unchanged | `xhigh` |
| Reviewer | `github-copilot/claude-opus-5.5` | unchanged | `high` |
| Explore, Scout, Title, Summary | `github-copilot/gpt-6-luna` | unchanged | as before |
| Breakglass | `openai/gpt-6.1-sol` | unchanged | `max` |

Variants, modes, permissions, prompts and step limits are unchanged. The 1.x
bundle and its manifest stay frozen.

## Rationale

- **Expert moves to Copilot.** The user chose it. Copilot serves GPT-6.3 Astra,
  and it answered at `xhigh`. The service had no `openai` credential on
  2026-12-22, so Expert as previously pinned could not answer at all.
- **Sol and Sonnet move to their newest releases.** Both answered at the
  variants their roles use ([evidence](../evidence/2026-12-22-copilot-latest-capability.md)).
- **Plan and Reviewer stay on Opus 5.5.** Copilot listed Opus 5.6 to the CLI but
  refused it on this account with a 400, and the service's own catalogue
  omitted it. Pinning it would leave Plan and Reviewer without a model. Moving
  them is a one-line change per role once Copilot serves Opus 5.6 to this
  account, which likely needs the organization's Copilot model policy.
- **Breakglass is unchanged.** It stays on direct OpenAI, as the user asked.
  GPT-6.2 Sol could not be verified there because the service had no OpenAI
  credential, so it keeps GPT-6.1 Sol rather than an untested ID.
- **Luna is already the newest.** No newer Luna is offered.

## Known risks

- **Expert loses provider separation.** It now shares Copilot's provider,
  quota and policy with every routine role. It keeps its separation by model
  line and by escalation-only use. A Copilot outage or quota exhaustion now
  reaches Expert too, and Breakglass is the only path off Copilot.
- **Breakglass is not reachable today.** That is unchanged by this decision,
  but it is newly visible: with no `openai` credential, the human-only recovery
  path does not work until the credential is restored.
- **Build and Breakglass drift apart.** Breakglass is one Sol generation behind
  Build, so a recovery session no longer runs the same model generation as the
  session it recovers.
- **No role fitness evidence.** One trivial call per target; no screening.
  Expert's change of model generation (GPT-6 Astra to GPT-6.3 Astra) is the
  largest and is unscreened.

## Consequences

`v2/opencode.jsonc`, `v2/manifests/current-routing-targets.json` and
`v2/.opencode/model-routing.md` carry the new profile. `v2-bundle-test.sh` no
longer requires the v2 models to equal the frozen 1.x manifest: it keeps the
role set, modes and forbidden references tied to 1.x, takes the models from
the v2 manifest, and asserts that only Breakglass is on `openai`. The v2 mock
API fixtures and the observer fixtures that model an aligned v2 session follow
the new pins. An installed profile needs `activate-profile.sh` run again with
the new bundle, then `verify-effective-routing.sh --call`.

## Evidence boundary

Live evidence is in
[`../evidence/2026-12-22-copilot-latest-capability.md`](../evidence/2026-12-22-copilot-latest-capability.md).

Later corrections are appended as dated addenda, never edited in place.
