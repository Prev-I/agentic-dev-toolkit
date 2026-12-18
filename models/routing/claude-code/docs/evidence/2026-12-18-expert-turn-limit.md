# Expert Turn Limit Evidence — 2026-12-18

Read on 2026-12-18 from the subagent transcripts Claude Code keeps under
`~/.claude/projects/<project>/<session>/subagents/`: `agent-<id>.jsonl`, with
`agent-<id>.meta.json` naming the agent type. All nine transcripts on this
workstation whose `agentType` is `expert` were read. They come from two
workspaces and start on 2026-12-06. No older transcript was on disk. Every
request in them was served by `claude-fable-5-2`. The installed
`agents/expert.md` was last written on 2026-12-02 and was byte-identical to
the bundle's when compared on 2026-12-18, with `maxTurns: 6`. No model call
was made for this record, and nothing under `~/.claude` was changed to produce
it.

A turn is one assistant message, counted by distinct message id. A read or
search is one `Read`, `Grep` or `Glob` call. The report is the turn that calls
`SubagentHandback`. In these transcripts the harness tells the agent that its
final report is delivered through that call, and no run put its answer
anywhere else.

## Documentation

From the Claude Code sub-agents page as read on 2026-12-18, through a
summarizing fetch tool, so the wording may differ slightly from the live page:

- `maxTurns`: "Maximum number of agentic turns before the subagent stops. When
  the subagent reaches the limit, Claude Code returns its output marked as
  partial, and Claude can resume it to continue. The partial marking requires
  Claude Code v2.1.246 or later".

The page does not say whether the turn that returns the answer counts, or
whether the subagent is told its limit. T1 and T2 below establish both by
observation.

## T1: the report turn counts, and seven of nine runs stopped before it

| Run | Date | Claude Code | Reads and searches per turn | Report at turn | Stopped at the limit |
|---|---|---|---|---|---|
| 1 | 2026-12-06 | 2.1.337 | 3, 4, 4, 4, 3, 4 | 7 | yes |
| 2 | 2026-12-06 | 2.1.337 | 3, 4, 3, 4, 2, 4 | 7 | yes |
| 3 | 2026-12-09 | 2.1.340 | 9, 3, 2 | 4 | no |
| 4 | 2026-12-10 | 2.1.340 | 4, 5, 4, 5, 5, 5 | 7 | yes |
| 5 | 2026-12-12 | 2.1.346 | 3, 6, 6, 7, 7, 7 | 7 | yes |
| 6 | 2026-12-12 | 2.1.346 | 2, 6, 6, 6, 4 | 6 | no |
| 7 | 2026-12-12 | 2.1.346 | 1, 4, 3, 4, 2, 3 | 7 | yes |
| 8 | 2026-12-13 | 2.1.346 | 2, 4, 2, 7, 5, 7 | 7 | yes |
| 9 | 2026-12-18 | 2.1.346 | 3, 2, 3, 3, 5, 3 | 7 | yes |

For each run marked yes, the calling session's transcript holds the notice
`Agent "<description>" stopped at its 6-turn limit (partial result;
SendMessage to task-id to continue)`. In each, the sixth turn held only reads
and searches, and the run had produced no text. The partial result the docs
describe was therefore empty. The caller then sent the agent a message, and
the report came in the next turn. The caller messaged run 8 a second time
after its report. That run then made three more reads and reported again at
turn 9.

**`VERIFIED`** on Claude Code 2.1.337 to 2.1.346. With `maxTurns: 6` a run has
five turns to read in, and the sixth must be the report. Run 6 is the only run
that read in five turns, and the only six-turn run that delivered. No report
was lost, because every stopped run was resumed. Each resume cost the caller
one more exchange.

## T2: nothing told the agent its limit

The agent file's prompt did not name the limit. In the nine transcripts, the
only message the harness adds is the one that says a report must go through
`SubagentHandback`. A turn limit is named only by the callers, in the messages
that resumed a stopped run. One caller's first prompt asked for an answer
"within your turn budget", without a number.

**`OBSERVED`**, not documented. The docs neither promise nor rule out such a
message.

## T3: how a run spends its turns

- A run made 14 to 36 reads and searches, 1 to 9 in a turn.
- In the seven stopped runs, the six turns took 32 to 251 seconds, from the
  first message of the first turn to the last message of the sixth.
- The callers' prompts were 568 to 7,204 characters long. Five of the nine
  did not hold the decision packet: they gave the path of a file that did.
  Every prompt named source files to read, and none held a fenced excerpt of
  one.

Read from the transcripts. Nothing here was measured under controlled
conditions.

## Not covered

- No run was made with `maxTurns: 12` or with a prompt that states the limit.
  That the agent groups its reads, or reports by a given turn, when told its
  budget is expected, not shown.
- Cost per turn was not broken down. That a twelve-turn run costs more than a
  six-turn run that is then resumed is not shown either way.
- Claude Code versions after 2.1.346 were not observed.
- Whether a resumed run gets a fresh limit was not examined. Run 8 took three
  turns after its stop, over two messages from its caller.
- Whether inline packets shorten a run is not shown. Of the two runs that
  finished within the limit, one had its packet inline and one did not.
- These are nine runs from one user's work, not a sample.

Later corrections are appended as dated addenda, never edited in place.
