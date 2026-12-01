# Headroom for OpenCode: Comparison Evidence

## Status

| Area | Status |
|---|---|
| Provider-level proxy path for OpenCode (a provider's `baseURL` set to Headroom) | `NO_GO`, not adopted |
| OpenCode plugin | `HOLD` |
| Current OpenCode optimization | `NONE` |

The provider-level proxy path is not one of the options in the 2026-09-12
plugin-hold matrix. It is a new option. It differs from option C, the explicit
API, in that OpenCode itself is unchanged, and option C remains
`NOT_EVALUATED`.

- **Dates:** 2026-11-30 to 2026-12-01.
- **Design:** `docs/superpowers/specs/2026-11-30-headroom-opencode-comparison-design.md`.
- **Plan:** `docs/superpowers/plans/2026-11-30-headroom-opencode-comparison.md`.

## Topology and Versions

```
sandboxed OpenCode (runner)
  |-- direct: gateway    --------------------------> counting proxy B :18801 --> gateway
  +-- hr:     gateway-hr --> Headroom :18800 ------> counting proxy A :18802 --> gateway
```

- **Upstream:** the organization's OpenAI-compatible LiteLLM gateway, reachable only on a VPN, which reports cost per call. `gateway` and `gateway-hr` stand for the two provider IDs used.
- **Software:** OpenCode `2.4.2` in the runner's sandboxes; Headroom `0.45.0`, run in the foreground with `--mode cache`.
- **Headroom environment:** telemetry, beacon, and update check off; `HEADROOM_WORKSPACE_DIR` set inside the trial directory; `OPENAI_TARGET_API_URL=http://127.0.0.1:18802/v1`.
- **Everything bound to loopback.**
- **No credential in any process environment.** Clients sent their own `Authorization` header.
- **Gateway response-cache guard.** A run is excluded when any of its calls carries `x-litellm-cache-key`, or when every call is under 300 ms. No run was excluded.
- **Analysis.** A local script joins each proxy line to the run whose window holds it, a window being the previous run's end to this run's end. It checks the runner ledger against the summed `usage.cost` of the proxy lines, with a 1 % tolerance, and applies the spec's five criteria. It has 25 tests and was reviewed twice before use.

## Probes

| Probe | Result |
|---|---|
| P1, passthrough | PASS. The final streamed `usage` was identical at the client and at the gateway side of Headroom: cost `5.5e-06`, 15 prompt tokens, cached and cache-write fields equal. The client's `Authorization` reached the gateway |
| P2, compression happens | PASS, small. A synthetic tool result of 300 JSON log records went from 18,371 to 17,321 prompt tokens, 5.7 % |

## Screenings

Each screening used one model on both paths, `gpt-sol#high`, with provider-reported pricing and 3 runs per candidate.

### S1: `build` (workloads `coding`, `gate`)

`COMPLETE`: 12 of 12 runs `OK`. Total spend on runs: direct $1.107, hr $1.296.

| Criterion | Result | Detail |
|---|---|---|
| cost | fail | pooled ratio 1.057; coding 1.221, gate 0.892 |
| correctness | pass | every coding check passed on both paths; gate `NON_ADHERENT` on both |
| tokens | fail | pooled 0.896, but hr was lower in only 1 of 2 workloads |
| cache | pass | cached share 0.592 direct, 0.590 hr |
| stability | pass | no failure on either path |

Outcome: **NO_GO**.

### S2: `reviewer` (6 workloads)

`INCOMPLETE`. The direct candidate hit its per-candidate cap of 150 credits ($1.50) at run 33 of 36. Every workload still had at least 2 comparable runs per candidate. Total spend on runs: direct $1.412, hr $1.074.

| Criterion | Result | Detail |
|---|---|---|
| cost | pass | pooled ratio 0.727; per workload 0.56 to 0.98 |
| correctness | pass | no regression on any scorer metric |
| tokens | pass | pooled 0.910; hr lower in 4 of 6 |
| cache | pass | cached share 0.362 direct, 0.344 hr |
| stability | pass | no failure on either path |

Outcome: **GO** on the criteria.

In both screenings:

- no ledger/proxy cost mismatch exceeded 1 %;
- the two proxy lines outside every run window were the capability probes.

## What Headroom Actually Did

These figures are Headroom's own per-request savings records, from the trial workspace. The cost gap is the difference in total spend on runs, which is not the per-workload median ratio that the criteria use.

| Screening | Requests | Tokens before | Saved | Share | Headroom's saving estimate | hr vs direct, total spend |
|---|---|---|---|---|---|---|
| S1 build | 71 | 1,577,340 | 1,349 | 0.1 % (19 per request) | $0.004 (0.3 % of hr spend) | +17 % |
| S2 reviewer | 88 | 507,073 | 38,594 | 7.6 % | $0.116 (at most 10.8 % of hr spend) | -24 % |

- **In S2, 81 of 88 requests saved 6 tokens each, and the other 7 saved 5,444 each.** The 7 fell in runs 02, 11, 20 and 26: `clean` r1, `R-ERROR` r1, `R-API` r2 and `clean` r3.
  - In each of those workloads they fell in its most expensive hr runs (both large ones in `clean`). Compression fired on long trajectories and did not make them cheap.
  - The workloads where hr was cheapest had no large compression: R-BOUNDARY (ratio 0.56), R-API's other runs (workload ratio 0.58), and R-AUTH (0.61).
- **Headroom's content router left most OpenCode requests uncompressed.** Its route decisions over both screenings were:

  | Route | Count | Share |
  |---|---|---|
  | `excluded_tool` (`Read`/`Glob` results, excluded by design) | 69 | 43 % |
  | `shell_small_result` | 34 | |
  | `user_msg` | 24 | |
  | `ratio_too_high` (compression would not pay) | 28 | |
  | compressed (`cache_miss` or `cache_hit`) | 4 | |

  In `cache` mode, earlier turns are frozen.
- **Step counts varied far more than compression could explain.**
  - S1: the hr coding runs took 15, 16 and 20 steps, direct took 12, 16 and 12.
  - S2: hr ran 4 to 8 steps, direct up to 12. Hr took fewer steps in 10 of 14 non-tied pairs, which is not significant (sign test, p ≈ 0.18).
  - At 3 runs per candidate, trajectory variance went in opposite directions in the two screenings. Headroom's measured savings are far too small to account for the gaps.
  - Whether a constant rewrite of 6 or 19 tokens changes trajectories was not measured.

## Scope of the Measurements

- **Correctness held, but it was barely exercised:** only 7 requests were compressed materially. The open Headroom #5050 risk (changed `git diff` lines dropped) was not tested at volume.
- **Cache share was measured on `gpt-sol` only.** S3 (`claude-fable#xhigh`) was not run, on the owner's instruction to close after S2. Claude prompt caching through LiteLLM behind Headroom remains unmeasured.

## Outcome

**NO_GO for routing OpenCode through Headroom.**

- S1 fails its cost criterion.
- S2 passes formally, but the benefit cannot be credited to Headroom. Headroom's own measured savings are about 0 % on build traffic and at most about 11 % on reviewer traffic.
- That is too little to carry the cutover's accepted risk, which is that every OpenCode session would depend on one more process.

The spec allowed a scoped go: a reviewer-only route, given S2's pass. After S1, the owner chose to run S2 and then close. A scoped go is therefore not adopted, and the decision record lists it as a condition for reopening.

Spend:

- S1: about $2.42, including the capability probes;
- S2: about $2.51;
- probes P1 and P2: about $0.002.

## Teardown

Each of the following was verified on 2026-12-01 after the last screening:

- The harness was stopped, and ports 18800 to 18802 had no listener.
- The credentials copy was scanned for first: `v2config.py redact` ran over the trial directory and both screening records, and exited 0, meaning nothing was found. The copy was then deleted.
- `headroom-default.service` was `active`, and the component audit returned `PASS`.
- The live `opencode.jsonc` sha256 was equal to the baseline taken before the first start.
- `~/.headroom` held no new top-level entry compared with the baseline listing. Two files there changed during the trial: `logs/proxy-8787.log` and `subscription_state.json`. Both belong to the `default` profile on port 8787, which kept running. The trial's own state went to its `HEADROOM_WORKSPACE_DIR`, so nothing had to be removed.

## Side Finding

On OpenCode 2.4.2, the screening runner read `GET /api/model` before the sandbox's own providers were listed. They arrive about 2 s after start, so `prepare` refused every gateway candidate.

Commit `ed90f6c` fixes this in `v2_sandbox_serve`, which now waits for the declared models, and adds a test.

The live routing verifier reads the catalog once, too (`verify-effective-routing.sh`). It is left as a follow-up.

## Local-Only Files

These are kept outside this repository, in the operator's untracked workspace:

- the trial directory: the counting-proxy copy, the harness scripts, the analysis script and its tests, the probe results, each screening's comparison and logs, and the Headroom workspaces;
- the two screening records, `v2-headroom-s1-build-2026-11-30` and `v2-headroom-s2-reviewer-sol-2026-11-30`.
