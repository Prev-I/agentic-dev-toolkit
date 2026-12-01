# Headroom-for-OpenCode Comparison Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run an isolated A/B comparison of the organization's gateway reached directly
and through a throwaway Headroom `0.45.0`, and record a go/no-go against the
spec's five criteria.

**Architecture:** Each screening runs OpenCode sandboxes from the existing
runner, `run-screening.sh`, with two candidates on the same model:
`direct` on provider `gateway` and `hr` on provider `gateway-hr`.

- `direct` reaches the gateway through counting proxy B.
- `hr` reaches it through a foreground Headroom and counting proxy A.

A stdlib-only analysis script joins the runner records and the proxy logs and
evaluates the criteria. Nothing live is touched.

**Tech Stack:** Bash, Python 3 stdlib (`unittest`), Headroom `0.45.0` (already
installed), OpenCode `2.4.2`, the toolkit's OpenCode v2 adapter.

**Spec:** `docs/superpowers/specs/2026-11-30-headroom-opencode-comparison-design.md`

## Global Constraints

- **Paths:**
  - trial root `$TRIAL`: a local directory outside this repository, never tracked;
  - screening records: `$SCREENINGS/v2-headroom-s{1,2,3}-*-2026-11-30/`, where `$SCREENINGS` is another local untracked directory outside this repository.
- **Ports, loopback only:** Headroom `18800`, counting proxy B (direct) `18801`, counting proxy A (hr) `18802`. Never `8787`, and never touch `headroom-default.service`.
- **Headroom environment:**
  - `HEADROOM_TELEMETRY=off`, `HEADROOM_BEACON=off`, `HEADROOM_UPDATE_CHECK=off`;
  - `HEADROOM_WORKSPACE_DIR=$TRIAL/headroom-ws`;
  - `OPENAI_TARGET_API_URL=http://127.0.0.1:18802/v1`;
  - flags `--mode cache --host 127.0.0.1 --port 18800 --no-telemetry`.
- **Gateway key:**
  - lives only in `$TRIAL/inputs/credentials.json` (mode 600), built as `jq '{gateway: .<id>, "gateway-hr": .<id>}' ~/.local/share/opencode/auth.json`;
  - never in a process environment, command line, log, or tracked file;
  - delete it in Task 6.
- **Screenings:**
  - models: S1 `build` on `gpt-sol#high`; S2 `reviewer` on `gpt-sol#high`; S3 `reviewer` on `claude-fable#xhigh`;
  - `--runs 3`, with `--provider-priced gateway --provider-priced gateway-hr`;
  - run in order S1, S2, S3, and stop at the first screening whose failure is not model-specific.
- **Caps, in credits (1 credit = $0.01):** S1 `300`, S2 `300`, S3 `1500`. Lower one only if the probe shows it would never be reached. Raise one only with a written reason in the evidence. The owner approved all three screenings on 2026-11-30.
- **Pass thresholds** (spec, "Pass Criteria"):
  - cost: pooled ratio `<= 1.00`, and no workload above `1.10`;
  - correctness: `hr` median `>=` direct min, per metric;
  - tokens: pooled ratio `<= 0.95`, and `hr` lower in a majority of workloads;
  - cache share: `hr >=` direct `- 0.05`;
  - stability: no `hr`-only errors;
  - a workload with fewer than 2 comparable runs is `INCONCLUSIVE`.
- **Off limits:** `~/.config/opencode/`, `opencode.service`, the Telegram sidecar, Caddy, and `headroom-runtime.sh`.

## Review Focus

1. **The VPN drops mid-screening.** Both candidates error. This must be marked environmental and the workload rerun, not counted against `hr`. Test: `test_both_paths_failing_is_environmental` (Task 2).
2. **A gateway response-cache hit on a repeated direct request.** Latency near zero, or an `x-litellm-cache-key` header. The run must be excluded rather than lower direct's cost. Test: `test_cache_hit_runs_are_excluded` (Task 2).
3. **A Headroom stall on one large request.** Upstream #4967 reported this on 0.44. It shows as a runner timeout on `hr` only and must count as a stability failure. Test: `test_hr_only_timeout_fails_stability` (Task 2).
4. **A stray proxy log line outside every run window.** Examples are the capability probe and retries. It must not be attributed to a workload. Test: `test_lines_outside_run_windows_are_ignored` (Task 2).
5. **Headroom strips `usage.cost` on streamed responses.** This makes the runner halt with `UNREPORTED_COST`. It must be caught by probe P1 before any screening spend. Check: Task 1, Step 6.

---

### Task 1: Trial harness and probes P1 and P2

**Files (all untracked, under `$TRIAL`):**
- Create: `tools/counting-proxy.py`. Copy it from `an earlier local counting-proxy spike`; the original stays unchanged.
- Create: `tools/trial-up.sh`, `tools/trial-down.sh`
- Create: `inputs/providers.json`, `inputs/credentials.json`
- Create: `probes/p1.md`, `probes/p2.md`

**Interfaces:**
- Produces:
  - `counting-proxy.py UPSTREAM_ROOT LOG_FILE PORT` writes one JSON line per request. The fields are the original's (`t`, `ms`, `method`, `path`, `model`, `stream`, `status`, `cost_header`, `usage`) plus `cache_key: bool`, which records whether the response carried `x-litellm-cache-key`.
  - Log files: `$TRIAL/logs/direct.jsonl` (B) and `$TRIAL/logs/hr.jsonl` (A).
  - `inputs/providers.json` is a fragment with only `providers`. `gateway` has `settings.baseURL` `http://127.0.0.1:18801/v1`, and `gateway-hr` has `http://127.0.0.1:18800/v1`. Both use package `aisdk:@ai-sdk/openai-compatible` and carry the four live models with their variants and no `cost`. Copy those entries from `an earlier local provider fragment`, checking them against the live `gateway` provider.

- [ ] **Step 0: Take a baseline.**
  - Write `sha256sum ~/.config/opencode/opencode.jsonc` and `find ~/.headroom -maxdepth 1 -printf '%f\n' | sort` to `$TRIAL/baseline.txt`.
  - Task 6 checks against it.
- [ ] **Step 1: Copy the proxy and make the port an argument.** Add the third argument `PORT`, bound to `127.0.0.1`. Add the `cache_key` field. Never log a header value.
- [ ] **Step 2: Write `trial-up.sh` and `trial-down.sh`.**
  - `up` starts B, then A, then Headroom with the Global Constraints environment. It records the PIDs in `$TRIAL/pids`, then waits until `curl -fsS http://127.0.0.1:18800/readyz` reports `ready:true`.
  - `down` stops the PIDs and verifies that the three ports are free.
- [ ] **Step 3: Write the fragment and credentials.** Validate the fragment with the adapter's `v2config.py`. The build command must accept it: run `build_config` through the module's CLI with an empty base. Expected: exit 0.
- [ ] **Step 4: Bring the harness up.**
  - Run: `bash $TRIAL/tools/trial-up.sh && ss -ltn | grep -E ':1880[012]'`
  - Expected: three listeners, all on `127.0.0.1`.
- [ ] **Step 5: Check that the gateway is reachable through both chains with no key in the environment.**
  - Run `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18801/v1/models`, then the same against `18800`.
  - Expected: `401` from both. The request reached the gateway unauthenticated, and `logs/hr.jsonl` gains a line, which proves Headroom routed to A.
- [ ] **Step 6: Probe P1, passthrough.**
  - Send one streamed `gpt-luna` chat completion with `stream_options.include_usage: true` through `18800`. Send the key as `Authorization: Bearer`, read from `inputs/credentials.json` into a shell variable and never echoed.
  - Capture the final `usage` chunk seen by the client.
  - Expected:
    - status 200;
    - the client's `usage.cost`, `prompt_tokens`, and `prompt_tokens_details.cached_tokens` equal the line in `logs/hr.jsonl` for the same call;
    - `usage.cost > 0`.
  - Write the comparison, with values only and no content, to `probes/p1.md`.
  - **If P1 fails, stop the plan and report to the owner** (spec, "Probes Before the Screenings").
- [ ] **Step 7: Probe P2, compression happens.**
  - Send one `gpt-luna` request through `18800` whose last message is a `role: tool` result holding about 300 lines of repetitive JSON log records.
  - Expected: `$TRIAL/headroom-ws` gains a savings record for the request, with `saved > 0`.
  - Record before, after, and saved in `probes/p2.md`.
  - **If `saved` is 0, stop and report to the owner.**
- [ ] **Step 8: Bring the harness down and up again**, so the screenings start with empty logs. Archive the probe logs to `probes/`.

### Task 2: Analysis script

**Files (untracked):**
- Create: `$TRIAL/tools/compare.py`
- Test: `$TRIAL/tools/test_compare.py` (`unittest`, stdlib only), with fixtures under `$TRIAL/tools/fixtures/`

**Interfaces:**
- Consumes:
  - a screening record directory, with `protocol.json`, `runs/NN-WORKLOAD-rREP-KEY/dispatch/dispatch.json`, and `scores/`;
  - the two proxy logs.
- Produces: `python3 -I compare.py RECORD_DIR --direct-log FILE --hr-log FILE --out DIR`, which writes `DIR/comparison.json` and `DIR/comparison.md` and exits `0` for go, `1` for no-go, `3` for inconclusive.
- `comparison.json` schema:
  - top level: `{"screening", "workloads": {W: {...}}, "pooled": {...}, "criteria": {"cost","correctness","tokens","cache","stability"}: {"pass": bool, "detail": str}, "outcome": "GO"|"NO_GO"|"INCONCLUSIVE", "excluded": [...]}`;
  - each workload: `{"direct": {"runs", "cost", "prompt_tokens_per_call", "cached_share", "scores"}, "hr": {...}, "status": "OK"|"INCONCLUSIVE"}`.

Join rules, decided here:
- A proxy line belongs to the run whose time window contains its `t`. Windows are sequential, because the runner dispatches one run at a time.
- Take each window from that run's dispatch files: use their own start and end timestamps if `dispatch.json` carries them, otherwise the run directory's earliest and latest file mtime.
- Confirm the rule on S1's first run before trusting it. Lines outside every window are ignored.
- A run is a cache hit when any of its lines has `cache_key: true`, or when the run's direct calls all have `ms < 300`.
- Scores: `reviewer` writes `scores/KEY-rREP.json` per run; see an existing example under `an earlier local reviewer record`. `build` writes the record-level `scores/build-quality.json`. Read its per-candidate, per-run entries.

- [ ] **Step 1: Write the failing tests** against small synthetic fixtures, with two workloads and three reps per candidate:
  - `test_cost_ratio_pass_and_fail`: `hr` costs `[0.9, 1.0, 1.1]` against direct `[1.0, 1.0, 1.0]` pass. A workload at ratio `1.11` fails the cost criterion.
  - `test_token_ratio_requires_five_percent_and_majority`: a pooled ratio of `0.96` fails; `0.94` with `hr` lower in both workloads passes.
  - `test_cached_share_tolerance`: `hr` `0.70` against direct `0.74` passes; `0.68` against `0.74` fails.
  - `test_correctness_uses_direct_minimum`: `hr` median `0.8` against direct scores `[0.8, 0.9, 1.0]` passes; `0.79` fails.
  - `test_cache_hit_runs_are_excluded`: a direct run with `cache_key: true` is listed in `excluded` and left out of the ratios.
  - `test_fewer_than_two_comparable_runs_is_inconclusive`: the workload status is `INCONCLUSIVE`, the outcome is `INCONCLUSIVE`, and the exit code is `3`.
  - `test_both_paths_failing_is_environmental`: errors on both candidates in the same rep do not fail stability.
  - `test_hr_only_timeout_fails_stability`: an `hr` run classified as a timeout or error, while the neighboring direct run is OK, fails stability and gives `NO_GO` with exit `1`.
  - `test_lines_outside_run_windows_are_ignored`: a line before the first window changes no number.
- [ ] **Step 2: Run them and see them fail.** Run: `cd $TRIAL/tools && python3 -I -m unittest test_compare -v`. Expected: errors, because the `compare` module does not exist yet.
- [ ] **Step 3: Implement `compare.py`** with the schema and join rules above.
  - Statistics: per-workload medians over comparable runs; pooled values are the median of per-workload ratios; the cached share is cached tokens ÷ prompt tokens.
  - Thresholds are the Global Constraints values, as module constants.
- [ ] **Step 4: Run the tests again.** Same command. Expected: all pass.
- [ ] **Step 5: Get it reviewed.** Dispatch `reviewer` on `compare.py` and the tests together, with the spec's "Pass Criteria" section. Fix the findings before Task 3.

### Task 3: Screening S1 (`build`, `gpt-sol#high`)

**Files:** record `$SCREENINGS/v2-headroom-s1-build-2026-11-30/` (runner-owned), and `$TRIAL/results/s1/`.

**Interfaces:** consumes the Task 1 harness, which must be up, and Task 2's `compare.py`.

- [ ] **Step 1: Prepare.**
  - Run from the toolkit root: `models/routing/opencode/eval/runtime/opencode-v2-adapter/run-screening.sh prepare --role build --out <record> --candidate direct=model:gateway/gpt-sol#high --candidate hr=model:gateway-hr/gpt-sol#high --runs 3 --budget 300 --providers $TRIAL/inputs/providers.json --credentials $TRIAL/inputs/credentials.json --provider-priced gateway --provider-priced gateway-hr`
  - Expected: exit 0, with the approval object on stdout and one stderr line naming both candidates as `provider_reported`.
- [ ] **Step 2: Approve.** Write that exact object to `<record>/approval.json`. The owner's 2026-11-30 approval covers this screening.
- [ ] **Step 3: Dispatch.**
  - Run: `run-screening.sh dispatch --out <record> --providers … --credentials …`
  - Expected: `status.json` reads `COMPLETE`.
  - If it halts with `UNREPORTED_COST` on `hr`, stop and report: this is a P1 regression.
  - If it halts for an environmental cause such as the VPN, follow the rerun rule.
- [ ] **Step 4: Score.**
  - Run: `run-screening.sh score --out <record>`
  - Expected: exit 0, and `result.md` lists both candidates.
- [ ] **Step 5: Compare.**
  - Run: `python3 -I $TRIAL/tools/compare.py <record> --direct-log $TRIAL/logs/direct.jsonl --hr-log $TRIAL/logs/hr.jsonl --out $TRIAL/results/s1`
  - Check the window join on the first run by hand.
  - Archive both logs into `$TRIAL/results/s1/`, then bring the harness down and up again, so the next screening's logs are empty.
- [ ] **Step 6: Gate.**
  - `GO`: continue to Task 4.
  - `NO_GO` on stability or cost: stop and report to the owner.
  - `INCONCLUSIVE`: rerun the short workloads once, then decide.

### Task 4: Screening S2 (`reviewer`, `gpt-sol#high`)

The steps are Task 3's, with `--role reviewer`, record `v2-headroom-s2-reviewer-sol-2026-11-30`, cap `300`, and results in `$TRIAL/results/s2/`.

- [ ] **Steps 1-6:** as in Task 3, with these values.

### Task 5: Screening S3 (`reviewer`, `claude-fable#xhigh`)

The steps are Task 3's, with `--role reviewer`, `claude-fable#xhigh` on both providers, record `v2-headroom-s3-reviewer-fable-2026-11-30`, cap `1500`, and results in `$TRIAL/results/s3/`.

- [ ] **Steps 1-6:** as in Task 3, with these values. At the gate, check the cache criterion for S3 explicitly: Claude through LiteLLM is the case the spec singles out.

### Task 6: Teardown, evidence, decision, and handoff

**Files:**
- Create: `headroom-runtime/docs/evidence/2026-11-30-opencode-comparison.md` (toolkit)
- Create: `headroom-runtime/docs/decisions/2026-11-30-opencode-proxy-path.md` (toolkit)
- Modify: `headroom-runtime/README.md`, the Files table; `docs/headroom-runtime.md`, Policy and References (toolkit)
- Modify: `docs/opencode-service/README.md`, a new dated addendum at the end (workspace)

- [ ] **Step 1: Tear down.**
  - Run `trial-down.sh`.
  - Delete `inputs/credentials.json`.
  - Remove the files the trial created under `~/.headroom` (compare against the listing in `$TRIAL/baseline.txt`).
  - Verify:
    - ports `18800`-`18802` are free;
    - `headroom-default` is still `active`, with audit `PASS`;
    - the `opencode.jsonc` sha256 equals the baseline.
- [ ] **Step 2: Scan for the key.**
  - Scan every file under `$TRIAL` and the three records for the key with the adapter's `v2config.py redact` scan. Run the scan before the credentials file is deleted, so it has the key to search for.
  - Expected: no match.
- [ ] **Step 3: Write the evidence.** Include:
  - topology, versions, ports, and the cache-guard method;
  - P1 and P2 values;
  - per screening, the `comparison.md` table, each criterion's pass or fail, and the outcome;
  - spend per record;
  - what landed in `~/.headroom` and how it was removed.
- [ ] **Step 4: Write the decision.**
  - On a full go: the proxy path moves to `TRIAL` for OpenCode, the native plugin stays `HOLD`, and the next step is the cutover design (second toolkit profile, all roles except `breakglass`, an observation period).
  - On no-go or a scoped result: say which criterion failed and what would reopen the question, such as `token` mode or a later Headroom release.
  - Update the runbook's Policy line and References to match.
- [ ] **Step 5: Get it reviewed.** Write `git diff main..HEAD` to a scratch file and dispatch `reviewer` on it, with the spec. Fix the findings.
- [ ] **Step 6: Commit and open the PR in the toolkit.**
  - `git add headroom-runtime/ docs/headroom-runtime.md docs/superpowers/plans/2026-11-30-headroom-opencode-comparison.md`
  - Commit `docs: record the Headroom-for-OpenCode comparison`, push the branch, and open a PR, following the repository policy.
- [ ] **Step 7: Write the workspace addendum.**
  - Add it to `docs/opencode-service/README.md`: the outcome, the key numbers, a link to the toolkit PR, and the local-only file locations.
  - Commit it in the workspace on its own; never in the same commit as toolkit files. Integrate it the way the workspace's `.repository-policy.yaml` says. If the file is absent, ask the owner.
