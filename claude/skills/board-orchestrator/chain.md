# Board orchestrator: the chain

This part of the board-orchestrator skill tells how you run a chain: an ordered list of
cards that the user approved, one worker at a time. The next card starts when the worker
of the current card closes or exits. All the rules of `SKILL.md` apply here.

These commands are only in this part. Run them in this form only:

```bash
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain draft BOARD FILE [--wait ADDRESS]
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain set BOARD --answer K
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain next BOARD
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain skip BOARD
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain stop BOARD
bash ~/.claude/skills/board-orchestrator/dispatch.sh chain show BOARD
```

The chain is in the state folder, so it stays after a compact and a restart. While it
runs, `board-scan.sh start` and the due notices leave its cards out of the due lists,
and show a `Chain` section or line.

## Set a chain

The user asks to run cards one at a time, for example "chain 3, 5 and 7" or "chain the
due cards, one by one".

1. Write the card titles in the order of the user to a new scratchpad file, one title on
   each line, as `title` of `card` gives it (with its `[project]`).
2. Run `chain draft BOARD <file>`. When a worker runs the first card now, add
   `--wait <address of that worker>`: the chain then waits for it first. Exit 2: tell
   the user the stderr text and stop.
3. Ask with `dispatch.sh question BOARD <file>`, with the file of the `question file:`
   line of `draft`. Do not change that file: it names each card, and `chain set` checks
   it. Write the output of `question` to the user.
4. On a pick of `start`, run `chain set BOARD --answer K`, then `chain next BOARD`.
   On a failed check, tell its stderr and ask again. On `no`, start nothing.

## The chain lines

Do each `chain:` line of a command, in this way:

- `chain: run dispatch.sh chain next BOARD` (a stderr line of `close`): run it.
- `chain: start «TITLE» — …`: dispatch that card with rule 5 at once, with no question,
  and add `--chain` to `start` (a read card: `start read … --chain`). The chain approval
  is the yes of the user, and `start` checks it.
- `chain: waits for «TITLE» (SHORT).`: write nothing.
- `chain: skipped «TITLE»: …`, `chain: done: …` and `chain: stopped: …`: tell the user
  the line as it is.
- A `--chain` start with a nonzero exit: tell the user the stderr text, then ask with
  `dispatch.sh question`: "Skip «TITLE» in the chain, or start it again?", with the
  options `skip` and `start again`. On `skip`, run `chain skip BOARD`, then
  `chain next BOARD`. On `start again`, do rule 5 for it again. Never start it again
  with no answer.

## Session start

When the `start` output has a `Chain` section, run `chain next BOARD` after step 1c of
rule 1, and do its lines. It starts the next card when the current worker closed while
you did not run.

## Words of the user

- "Stop the chain": run `chain stop BOARD`, and tell the user its line. The current
  worker runs on.
- "Chain?" or a question about the chain: run `chain show BOARD`, and tell the user its
  line.
- A new chain while one runs: stop the running chain first only when the user says so.
