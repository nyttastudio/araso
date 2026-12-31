---
name: schedule
description: >-
  Araso's order scheduler. Reads .noodle/mise.json and writes .noodle/orders-next.json from the
  backlog, recent events and the registered task types.
schedule: "When orders are empty, after backlog changes, or when session history suggests re-evaluation"
---

# Schedule

Read `.noodle/mise.json`, write `.noodle/orders-next.json`, exit. The loop promotes that file into
`orders.json`; never write `orders.json` yourself, and never edit the project's own files.
Don't ask questions: when nothing can be scheduled, say so with empty orders.

## What to schedule

- Only open items in mise's `backlog` (synced from `todos.md`). Don't invent work, and don't pull in
  GitHub issues the maintainer hasn't put there.
- One item at a time, in the order the file lists them, unless one names another it needs first. Most
  changes here meet in the same few files (`InputSession`, the engines), so parallel orders conflict.
- Skip an item that is already in an active order or waiting for review.
- An item too vague to check when it's done: don't guess. Leave it out and name it in `action_needed`.
- An item that failed twice in `recent_history`: leave it out and name it in `action_needed`, too.
- After `merge.conflict` or a rejected review, don't schedule the item again until the backlog changes.

Events are context, not commands: one failure is normal, the same one three times is a problem to report.

## Writing the order

- `id`: the backlog item's id, as a string (that is what marks it done).
- `rationale`: why this one now, in a sentence.
- `stages`: one `execute` stage. Add another only when a registered task type's `schedule` in mise's
  `task_types` asks to follow it.
- `provider` and `model`: `routing.defaults` from mise. `runtime`: always `process`.
- `prompt`: the item's title and whatever it links to (issue number, files), its scope, and what shows
  it works. The execute skill already says how work is done here; don't repeat it.

The shape, for Noodle 0.1.5 (`noodle schema orders` fails in that version; use it once it works):

```json
{
  "orders": [
    {
      "id": "12",
      "title": "short description",
      "rationale": "first open item; nothing blocks it",
      "status": "active",
      "stages": [
        {
          "task_key": "execute",
          "skill": "execute",
          "provider": "<routing.defaults.provider>",
          "model": "<routing.defaults.model>",
          "runtime": "process",
          "status": "pending",
          "prompt": "what to do, its scope, and how to tell it works"
        }
      ]
    }
  ],
  "action_needed": []
}
```

Nothing to do: still write `{"orders": []}`, or the loop starts the scheduler again and again.
