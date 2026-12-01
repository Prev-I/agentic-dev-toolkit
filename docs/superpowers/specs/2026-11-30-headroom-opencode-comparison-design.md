# Headroom for OpenCode: Comparison Before Cutover

Date: 2026-11-30. Status: approved by the owner on 2026-11-30.

## Intent

The owner wants every OpenCode role except `breakglass` to reach the organization's
LiteLLM gateway through Headroom. The goal is two benefits together: lower gateway
cost, and longer sessions with fewer compactions because less input reaches the
model per turn.

Before any role moves, an isolated A/B comparison must show that Headroom
delivers this on our traffic without raising cost or lowering quality. This
document designs that comparison. The cutover is a separate, later design,
written only if the comparison passes.

Why a proxy is now worth evaluating, when the 2026-09-12 decision held the
OpenCode plugin:

- The hold was about the native plugin, which intercepts HTTP across the whole
  OpenCode process. Here OpenCode reaches Headroom through one provider's
  `baseURL`, so no process-global interception is involved. In 2.x the Telegram
  channel also runs as a separate unit.
- A loopback proxy between a sandboxed OpenCode server and the gateway is
  already proven on this host. That is the counting proxy of 2026-11-22,
  recorded in the workspace's `docs/opencode-service/README.md`.
- Headroom `0.45.0` (toolkit #104) reads `OPENAI_TARGET_API_URL`
  (`headroom/providers/registry.py:145` in the installed package), so it can
  forward `/v1/chat/completions` to an OpenAI-compatible gateway without code
  changes.

The comparison is the isolated evaluation that the plugin-hold decision's
promotion criteria ask for, applied to the proxy path: gateway isolation,
outage behavior, provider compatibility, correctness, measured compression
benefit, and cache behavior.

## Decisions Already Made (owner)

- **End state, if the comparison passes:** every role except `breakglass` goes
  through Headroom. `breakglass` stays on direct OpenAI.
- **Accepted risk:** with Headroom down, OpenCode sessions fail, including
  those from Telegram and the LAN. There is no automatic fallback.
  `breakglass` is the manual escape.
- **Two Headroom profiles in the end state.** The existing `default` profile
  on `127.0.0.1:8787` (Anthropic backend) stays untouched for Claude Code. OpenCode
  will get its own profile.
- **Approach A:** a throwaway comparison first, then the toolkit work and the
  live cutover only on success.
- **Pass criteria**, proposed in conversation and accepted by the owner:
  - cost per task no higher than direct;
  - scores no worse;
  - input tokens per call measurably lower.

## Goals

1. Measure, per role workload, the gateway-reported cost and the prompt tokens
   of the same task run direct and through Headroom.
2. Measure prompt-cache behavior on both paths (`cached_tokens`,
   `cache_write_tokens`), including on a Claude model through LiteLLM.
3. Measure correctness: screening scores, and reviewer findings compared
   between the two paths.
4. Observe proxy behavior: errors, stalls, and the readiness dependency on the
   gateway and VPN.
5. Record a go/no-go outcome with its evidence. A go becomes the input to the
   cutover design.

## Non-Goals

- No change to `~/.config/opencode/opencode.jsonc`, `opencode.service`, the
  Telegram sidecar, or Caddy.
- No change to the `headroom-default` profile, its unit, or its manifest.
- No change to `headroom-runtime.sh`, and no second persistent profile. That is
  cutover work.
- No `headroom wrap`, no `headroom-opencode` plugin, no Headroom MCP tools.
- No change to routing profiles or role-to-model mapping.

## Anti-Goals

The comparison fails as a piece of work, even if it produces numbers, if:

- it touches a live OpenCode session or the live config;
- it leaves a persistent process, unit, or profile behind;
- it writes a gateway credential into a tracked file or a log;
- the two candidates are not measured the same way, so the comparison is
  biased.

## Constraints

- OpenCode `2.4.2` live; the runner builds each sandbox from a provider
  fragment (`--providers FILE`, keys `providers` and `policies` only;
  `v2config.py:344-369`) and a credentials file. The live config is never read
  for a candidate's provider.
- The gateway is OpenAI-compatible LiteLLM at the organization's gateway URL,
  reachable only on the corporate VPN. It reports cost per call
  (`--provider-priced`).
- The gateway caches byte-identical requests (workspace issue 12, open).
  A repeated direct request can therefore come back from the gateway cache,
  which would make the direct candidate look cheaper or faster than it is.
- Headroom readiness depends on reaching its upstream (toolkit #104 evidence).
- Headroom keeps state in `~/.headroom/`: the compression cache, the CCR store,
  and savings statistics. The `default` profile uses the same directory.
- Screening records stay untracked, in a local untracked directory outside this repository.
  Results are summarized in tracked evidence.

## Approaches Considered

| | Approach | Trade-off | Outcome |
|---|---|---|---|
| A | Throwaway proxy and sandboxed provider now; toolkit profile and cutover later, only on success | Cheapest; touches nothing live. The trial proxy is not the final service, so the service must be validated again at cutover | **Chosen by the owner** |
| B | Build the toolkit's second profile first, then compare against the real service | Tests the final artifact, but builds everything before knowing whether it pays | Rejected |
| C | A hand-made second persistent profile outside the toolkit | A permanent service invisible to the toolkit audit, removed by hand: the cost of B without its guarantees | Rejected |

## Design

### Topology

```
sandboxed OpenCode (runner)
  |-- candidate direct --------------------------> counting proxy B --> gateway
  +-- candidate hr ----> headroom (throwaway) ---> counting proxy A --> gateway
```

Both candidates pass through a counting proxy, so that both are logged the same
way. The counting proxy is
`an earlier local counting-proxy spike` in the workspace. It logs
`usage` (prompt, cached, and cache-write tokens, cost) and never logs content or
credential values.

The `hr` candidate's Headroom upstream is its counting proxy. The proxy's own
upstream is the gateway. Using two proxy instances keeps the two logs
separate. A single instance with a request tag is also acceptable, left to the
builder.

### Provider Fragment

The fragment declares two providers with the same models as the live `gateway`
provider, in the 2.x shape: `package` set to
`aisdk:@ai-sdk/openai-compatible`, and `settings.baseURL`.

- `gateway`, with `baseURL` pointing at counting proxy B.
- `gateway-hr`, with `baseURL` pointing at Headroom (`http://127.0.0.1:<port>/v1`).

Each model and variant entry, including `claude-fable`, is copied from the
live `gateway` provider without a declared `cost`. Both providers are named
`--provider-priced`, so the gateway-reported cost is the ledger. The runner's
redaction scan covers the credentials file whichever provider uses the key.

The credentials file supplies the same gateway virtual key to both. It is
built at run time from the live `auth.json`, kept out of every tracked path,
and deleted at the end.

### Throwaway Headroom

- Run `headroom proxy` in the foreground. Bind it to `127.0.0.1` only, on a
  free port other than `8787`. Use `--mode cache`.
- Turn off telemetry, the beacon, and the update check, as the
  toolkit component does.
- Set `OPENAI_TARGET_API_URL` to counting proxy A.
- Use the same `0.45.0` binary the toolkit pins.
- Set `HEADROOM_WORKSPACE_DIR` to a directory inside the record. Headroom
  `0.45.0` reads it (`headroom/paths.py:43`) for its savings, cache, and
  statistics files. A few modules still hard-code `~/.headroom`, such as the
  TTL observations in `headroom/cache/ttl_observations.py`. Note what lands
  there; the `default` profile is idle, so that residue is tolerable.
- The proxy does not receive the gateway key in its environment. It forwards
  the client's `Authorization` header, as the 2026-11-30 Claude path did with
  Anthropic. Probe P1 below confirms this.
- Stop it at the end, and remove the files it created under `~/.headroom`
  during the run.

Mode: `cache` only, my call. It is the mode the cutover would run. It
compresses the newest turn and leaves earlier turns untouched, which matters
here because cache hits are part of the cost criterion. `token` mode is out
of scope. If `cache` mode saves too little to pass, `token` mode becomes a
separate follow-up question, not a third candidate in this run.

### Probes Before the Screenings

These are two cheap checks, each a one-call capability probe per candidate,
run before any screening is approved:

- **P1, passthrough.** One streamed call through the `hr` chain. The gateway's
  final-chunk `usage` must reach OpenCode unchanged, including `cost`,
  `prompt_tokens_details.cached_tokens`, and `cache_write_tokens`. Under
  `--provider-priced` a missing cost halts the runner (`UNREPORTED_COST`), so
  this must hold first. Compare the field values with counting proxy A's log
  line for the same call. The client's `Authorization` header must reach the
  gateway, which means no 401.
  - If P1 fails, stop and bring the failure to the owner. Live OpenCode cost
    tracking reads the same field, so this is a finding about the cutover
    itself, not only about this comparison.
- **P2, compression happens.** Using the savings records under the trial
  workspace directory, confirm that `cache` mode compresses at least one
  tool-output-heavy request on `/v1/chat/completions`. If no request is ever
  compressed, criterion 3 cannot pass. Report that to the owner before
  spending screening budget.

### Screenings

Run screenings with the existing runner (`run-screening.sh`). In each
screening the same model appears as two candidates: `direct=model:gateway/...`
and `hr=model:gateway-hr/...`. The runner alternates candidate order per rep and
workload. Pass `--provider-priced gateway --provider-priced gateway-hr`.

| Screening | Role file | Model (live mapping) | Why |
|---|---|---|---|
| S1 | `build` (`coding`) | `gpt-sol#high` (build) | Tool-heavy coding session; the main target of compression |
| S2 | `reviewer` (6 workloads) | `gpt-sol#high` (reviewer) | Reads diffs and code. Correctness risk: Headroom #5050, Kompress dropping changed `git diff` lines |
| S3 | `reviewer` (6 workloads) | `claude-fable#xhigh` (expert) | Prompt caching of a Claude model through LiteLLM; the most expensive role |

Runs per candidate: `3`, my call. Three is the minimum that shows variance at
all.

Cost is not trivial. Earlier single-run reviewer screenings on the gateway cost
0.70 credits (`gpt-luna#low`) and 28.17 credits. On 2026-11-30 the owner
approved the spend for all three screenings, Fable included, with no fixed
overall ceiling. Each record's cap is set from the probes and the runner's
`prepare` output, then written into `approval.json`. The record states the cap
and the reason for it.

**Order: S1, then S2, then S3.** Stop if one fails, unless the failure is
specific to one model. S3 (Fable) is the most expensive and runs last.

### Gateway Response Cache Guard

A direct request that is byte-identical to an earlier one must not be served
from the gateway cache without being noticed. The builder must either:

- make each run's prompt unique, if the runner allows it without changing the
  workload's meaning; or
- detect gateway cache hits from the counting proxy log, for example a
  near-zero-latency response or the `x-litellm-cache-key` header, then flag and
  exclude them.

Whichever is used must be recorded.

The guard applies to both paths, since the `hr` chain also ends at the
gateway.

Editing the untracked counting-proxy spike is acceptable. Use a copy inside the
record, so the 2026-11-22 evidence stays as it was. That copy may also log the
`x-litellm-cache-key` header and latency.

A workload with fewer than two comparable runs per candidate is rerun once.
If it is still short, it is `INCONCLUSIVE`, which does not count as a failure.
A screening with any `INCONCLUSIVE` workload cannot produce a full go.

### Measurements per Run, and Which Source Decides

| Quantity | Authoritative source | Note |
|---|---|---|
| Cost | runner ledger (gateway-reported `usage.cost`) | Matched the gateway exactly once title generation was off (toolkit #96). A ledger/proxy mismatch over 1% is investigated before scoring |
| Prompt, cached, and cache-write tokens | counting proxy logs | Taken downstream of Headroom, so post-compression, which is what the gateway bills |
| Tokens before and after compression | Headroom savings records in the trial workspace directory | Diagnostic only; explains the effect but decides nothing |
| Score | the role's scorer (`reviewer-v2.py` against fixture ground truth; `build-quality-oc2.py`) | Already part of the runner's `score` phase |

### Pass Criteria

Evaluated on the comparable runs (excluding flagged cache hits), per screening:

Statistics are taken per workload over comparable runs, then pooled per
screening as the median of the per-workload values. The thresholds are my
call.

1. **Cost:** the pooled median of the per-workload ratio `hr / direct` of the
   median cost per run is `<= 1.00`, and no workload's ratio exceeds `1.10`.
2. **Correctness:** no workload's median score through Headroom is below
   direct's minimum score for that workload. For the reviewer, this applies
   to each scorer metric, so a finding that the fixture expects and that
   direct always catches cannot quietly drop.
3. **Tokens:** the pooled median ratio of the mean prompt tokens per call
   is `<= 0.95`, and `hr` is lower in a majority of workloads.
4. **Cache:** the pooled cached-token share (cached ÷ prompt tokens) through
   Headroom is no more than 5 percentage points below direct. This applies to
   every screening and matters most for S3.
5. **Stability:** there are no proxy-caused errors or stalls.
   - A call error that occurs only on `hr`, while the direct call nearest in
     time succeeded, counts against Headroom.
   - A failure on both paths, or a VPN or gateway outage, is environmental. The
     affected workload is rerun, and it does not count as a failure.

All five pass on all three screenings: go. Any failure: no-go, or a scoped go,
for example "every role except reviewer". A scoped go goes back to the owner,
because it changes the agreed end state.

A known limit: screening tasks are short. They measure cost, correctness, and
per-call tokens, but not session length or compaction frequency. The
session-length benefit is inferred from per-call tokens, and checked during an
observation period after cutover. That period belongs to the cutover design.

### Outputs

- Screening records in a local untracked directory outside this repository (`v2-headroom-*`).
- An evidence record in the toolkit,
  `headroom-runtime/docs/evidence/YYYY-MM-DD-opencode-comparison.md`. It holds
  the topology, versions, the cache-guard method, per-screening tables, the pass
  or fail result for each criterion, and the outcome.
- A decision record in the toolkit, `headroom-runtime/docs/decisions/`. On go,
  it supersedes the plugin hold for the proxy path and names the cutover as
  next. On no-go, it records why the hold stays.
- An addendum in the workspace's `docs/opencode-service/README.md`, as the
  workspace convention requires.

## Left to the Builder

- The ports, the record directory names, and how the counting proxy instances
  are started.
- The cleanup steps for residue under `~/.headroom`.
- The cache-guard method, from the two options above.
- Each record's cap, within the owner's overall ceiling. The owner approves
  it in `approval.json`.
- Whether the comparison needs a small helper script. If so, it stays untracked
  with the records, and the analysis is reproducible from the logs.
