---
name: execute
description: >-
  How a change to Araso is made by a Noodle agent: scope, worktree, checks, commits, and the handover
  for the maintainer's review.
schedule: "When backlog items are ready for implementation"
---

# Execute

The order's prompt says what to do; this says how. Read `AGENTS.md` first: it has the architecture, the
commands and the pitfalls, and it wins where this file differs. Work without asking questions.

## Scope

Write down in a sentence or two what changes and what doesn't, then keep to it. Something else worth
fixing goes in the handover message, not in the change. If the order is wrong or incomplete, say so
there instead of quietly doing something different.

## Worktree

- Never edit the main checkout. The loop normally starts you inside `.worktrees/<name>`; stay there.
  Otherwise `noodle worktree create <name>` and run commands with `noodle worktree exec <name> <command>`.
- **Don't run `noodle worktree merge`, push, or open a pull request.** Merging is the maintainer's.

## Implement

- Fix the cause where AGENTS.md says that kind of thing belongs (scores and word lists before a rule
  for one case), with a test that fails without the change.
- Behavior users see: README.md and README.en.md together, and name the website copy in the handover.
- UI strings go through `L("…")` with their Korean. Never log typed text.

## Verify

Run what the change can affect, and fix failures before committing:

| Changed | Check |
|---|---|
| Any Swift | `swift build`, `swift test --filter <suite>` while working, `swift test` once at the end |
| Decisions, splits, word lists | the wrong-split checks in AGENTS.md ("New split or heuristic rules"), numbers before and after |
| `InputSession`, `ArasoService` | `swift test --filter ServiceTests` too |
| `windows/` C++ | `windows/scripts/check-cross.sh` |
| `linux/` | `linux/scripts/build.sh --test` on Linux; from a Mac, say it wasn't run |

Never run these, since they change or take over the maintainer's computer: `scripts/install.sh`,
`scripts/typing-test/run.sh`, `scripts/record-demo/record.sh`, `scripts/release.sh`, the app's
`--register` or `--uninstall`. Where a change needs real typing to be sure, say so in the handover.

## Commit

One commit per logical change, in the style of `git log`: a Korean sentence saying what works now, no
type prefix, and why in the body when it isn't obvious.

## Hand over for review

After the last commit, always end with a blocking message:

```sh
root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
noodle --project-dir "$root" event emit stage_message --session "$NOODLE_SESSION_ID" \
  --payload '{"message": "<what changed, what was checked, what was not>", "blocking": true}'
```

`--project-dir` matters: without it, the message goes to the worktree's own `.noodle/`, where the loop
never looks. Check that `$root/.noodle/sessions/$NOODLE_SESSION_ID/events.ndjson` now has it.

It is what holds the work for the maintainer: Noodle 0.1.5 merges a finished stage into the local main
branch by itself, also with `mode = "supervised"`, unless the stage left this message. So never emit
`stage_yield` instead, and send the message also when the work is only partly done.
