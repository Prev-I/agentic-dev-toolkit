# Claude Code Routing Capability Evidence — 2026-12-22

Claude Code 2.1.355, 2026-12-22. Recorded with the
[Opus and Sonnet 5.6](../decisions/2026-12-22-opus-and-sonnet-5-6.md) decision.
Method as in [`2026-11-10-capability.md`](2026-11-10-capability.md): each call
ran from a scratch directory with the user's installed `~/.claude` settings and
hook loaded. `CLAUDE_CODE_EFFORT_LEVEL` was unset, and the installed settings
carry no top-level `effortLevel`, so `--effort` was the only effort input. The
installed settings still held the 5.5 profile; `--model` named the full ID, so
the alias slots did not take part.

## Successful-call capability

`claude -p --model <id> --effort <level> --output-format json 'Reply with exactly OK'`:

| Model | Effort | Roles | is_error | result | modelUsage |
|---|---|---|---|---|---|
| `claude-opus-5-6` | `high` | Build, Reviewer | `False` | `'OK'` | `claude-opus-5-6` |
| `claude-opus-5-6` | `xhigh` | Plan | `False` | `'OK'` | `claude-opus-5-6` |
| `claude-sonnet-5-6` | `medium` | General | `False` | `'OK'` | `claude-sonnet-5-6` |

## Evidence boundary

One successful call per pair. The alias slots, the hook and a Build-session
dispatch were not re-observed with the 5.6 IDs; they rest on the mechanism
recorded on 2026-12-08. Fitness for each role is not shown.
