# Do Not Route OpenCode Through Headroom

## Decision

`NO_GO` for routing an OpenCode gateway provider through a Headroom proxy.

- OpenCode keeps reaching its gateway directly.
- The native plugin stays `HOLD` under the 2026-09-12 decision.
- The current OpenCode optimization stays `NONE`.

The provider-level proxy path is a new option, not in that decision's matrix.
Option C, the explicit API, remains `NOT_EVALUATED`.

## Context

The owner wanted every OpenCode role except `breakglass` to go through
Headroom, to lower gateway cost and to lengthen sessions. Before any cutover,
an isolated A/B comparison was required; its design and plan date from
2026-11-30. The comparison ran the same model on the same workloads, once
direct and once through Headroom `0.45.0` in `cache` mode.

- **S1 (`build`) failed** the cost criterion.
- **S2 (`reviewer`) passed** the five criteria.

The spec allowed a scoped go, reviewer only. After S1, the owner chose to run
S2 and then close, so no scoped go was adopted.

## Rationale

- **The mechanism is weak on OpenCode traffic.**
  - By its own records, Headroom compressed 0.1 % of input tokens on build
    workloads and 7.6 % on reviewer workloads.
  - Its content router excluded `Read` and `Glob` results by design, which is
    43 % of its route decisions. Most of the rest were too small, or would not
    have paid to compress. Only 4 requests took the compression path.
  - `cache` mode also freezes earlier turns.
- **The screenings were dominated by trajectory variance.**
  - The total-spend gaps followed the agent's step counts: hr +17 % on build
    and -24 % on reviewer.
  - Headroom's own saving estimate is 0.3 % and at most 10.8 %, far too small
    to account for those gaps.
  - The reviewer workloads where hr was cheapest had no material compression.
  - S2's formal pass therefore cannot be credited to Headroom.
- **The cost of adoption is fixed and real.**
  - Every OpenCode session would depend on one more process.
  - That process's readiness depends on reaching the gateway, which is behind
    a VPN.
  - That is not worth a saving near zero.

What was observed about the proxy path itself:

- usage and cost pass through unchanged;
- there were no stability failures;
- correctness and cache share stayed within the criteria.

Those observations are limited in two ways. Correctness was barely exercised,
since only 7 requests were materially compressed. Cache behaviour was
measured on one non-Claude model.

The no-go is about benefit, not breakage. See the
[comparison evidence](../evidence/2026-11-30-opencode-comparison.md).

## What Would Reopen It

- A Headroom release whose content router compresses `Read` and `Glob` tool
  results, or makes that configurable. Measure it with the same harness,
  starting with probe P2 on a file-read tool result.
- A `token`-mode evaluation, weighed against losing prompt-cache discounts.
  Coding traffic had a cached share near 0.83.
- A reviewer-only route, measured over many more runs, if a role-scoped saving
  of up to about 10 % becomes worth an extra process.
- A Claude-model screening through the gateway, if prompt caching behind
  Headroom becomes relevant. It must also test the git-diff correctness risk
  (Headroom #5050) at volume.
