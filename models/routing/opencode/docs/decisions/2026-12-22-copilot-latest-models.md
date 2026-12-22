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
  omitted it. Pinning it would leave Plan and Reviewer without a model. They
  can move once Copilot serves Opus 5.6 to this account, which likely needs the
  organization's Copilot model policy. That move touches the config, the
  manifest, the routing policy's family table and Superpowers row, and the
  observer fixture's Plan and Reviewer rows.
- **Breakglass is unchanged.** It stays on direct OpenAI, as the user asked.
  GPT-6.2 Sol could not be verified there because the service had no OpenAI
  credential, so it keeps GPT-6.1 Sol rather than an untested ID.
- **Luna is already the newest.** The catalogue offers no Luna after
  `gpt-6-luna`; GPT-6.2 Sol and GPT-6.3 Astra are likewise the newest of their
  lines there ([evidence](../evidence/2026-12-22-copilot-latest-capability.md)).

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
role set, variants, modes and forbidden references tied to 1.x, takes the models from
the v2 manifest, and asserts that only Breakglass is on `openai`. The v2 mock
API fixtures and the observer fixtures that model an aligned v2 session follow
the new pins. The Expert prompt, `v2/.opencode/agents/expert.md`, no longer
says it needs an OpenAI subscription.

An installed profile needs `v2/.opencode/.` copied again (the routing policy and
the Expert prompt changed; the alignment check reports a body-only difference
as STALE, exit 0, so it does not force the copy), `activate-profile.sh` run
again with the new bundle, then `verify-effective-routing.sh`. Expect Breakglass
to be MISMATCH, and the overall result with it, for as long as the service has
no `openai` credential: the verifier reports a model that `/api/model` does not
list. Every other role should PASS.

## Monitoring And Rollback

Watch Expert's answers for regressions after its move to GPT-6.3 Astra, and
Build and General for the signals named in the
[2026-10-03 alignment](2026-10-03-current-routing-alignment.md). To roll back,
activate the previous profile, `v7-opencode2-2026-11-21`, from `main` at
`bd6bb03` (`v2/opencode.jsonc` with `v2/manifests/current-routing-targets.json`),
and copy that commit's `v2/.opencode/.` again. Its Expert needs an `openai`
credential, which the service did not have on 2026-12-22.

## Evidence boundary

Live evidence is in
[`../evidence/2026-12-22-copilot-latest-capability.md`](../evidence/2026-12-22-copilot-latest-capability.md).

Later corrections are appended as dated addenda, never edited in place.
