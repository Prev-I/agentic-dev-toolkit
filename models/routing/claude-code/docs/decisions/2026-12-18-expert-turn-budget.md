# Expert Turn Budget

## Decision

The user raised Expert's `maxTurns` from 6 to 12 and approved a "Turn budget"
section in the agent's prompt. The section states the limit, asks for the
reads and searches of a turn to be sent together, and asks for the report by
turn 10. Model, effort, `tools` and `disallowedTools` are unchanged. No other
role changes. This supersedes the `maxTurns: 6` of the
[initial routing decision](2026-10-06-initial-claude-code-routing.md), which
the two Expert records since kept.

## Context

Build sessions kept reporting that an Expert run had stopped at its limit
before writing its report. Nine Expert runs had transcripts on disk. Seven
stopped at the sixth turn while still reading, and the caller had to resume
each one to get a report
([2026-12-18 evidence](../evidence/2026-12-18-expert-turn-limit.md), T1).

## Rationale

- **The limit counts the turn that delivers the report.** With `maxTurns: 6`
  a run has five turns to read in. The one run that read in five turns is the
  only six-turn run that delivered (T1).
- **The cap removed no work.** Every stopped run was resumed and then
  reported, so the reading was paid for either way. The cap added one
  exchange to seven escalations out of nine.
- **Nothing tells the agent its limit.** The harness sends no such message
  (T2), so the prompt does. A model that does not know its budget cannot plan
  for it.
- **12 is an estimate.** The stopped runs were still reading at turn six, so
  how many turns they needed is unknown. Each reported in the turn after its
  resume, but the resume asked for the report. The prompt asks for the
  report by turn 10. That leaves nine turns of reading and a margin of two.
  The margin is there because the agent counts its own turns and may miscount.
- **The policy is unchanged.** `model-routing.md` already asks for code
  references and spec excerpts in the packet. Five of the nine prompts gave a
  path to the packet instead (T3). That is a matter of how callers follow the
  policy, not of what it says.

## Known risks

- **Not verified by a run.** No Expert run was made under the new limit or
  the new prompt section, because each one bills Fable to usage credits. The
  first real escalation is the test.
- **A run can now cost more.** The worst case doubles from six Fable turns to
  twelve. Whether a twelve-turn run costs more than a six-turn run plus its
  resume was not measured.
- **The limit is written twice.** The frontmatter holds it for Claude Code and
  the prompt holds it for the model. `profile-test.sh` fails when the prompt
  lacks the sentence that states the frontmatter's limit.
  The "by turn 10" line is not checked and must be moved by hand.
- **The agent may ignore the budget.** A run that still stops at the limit is
  resumed as before, with `SendMessage`.
- **An installed profile shows `DRIFT` until updated.** The alignment check
  compares `maxTurns`, so an install made before this change fails the check
  until `agents/expert.md` is copied again.

## Consequences

`agents/expert.md` sets `maxTurns: 12` and carries the "Turn budget" section.
`profile-test.sh` pins 12 and checks that the prompt states the same number.
The README's selection-rationale links, deviation 2 and verification status
reflect the change. The "six-turn cap" in earlier decision records stands as
history. An installed profile needs `agents/expert.md` re-copied.

## Evidence boundary

Transcript evidence is in
[`../evidence/2026-12-18-expert-turn-limit.md`](../evidence/2026-12-18-expert-turn-limit.md).
It shows how runs ended under the old limit. No evidence exists for the new
one, and no role-fixture evidence exists.

Later corrections are appended as dated addenda, never edited in place.
