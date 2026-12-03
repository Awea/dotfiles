# Board orchestrator: record a report of an automatic task

This part of the board-orchestrator skill gives rules 7.2, 7.3, 7.6 and 7.7, and the
close of an automatic worker. They add to rule 7 of `SKILL.md`. All the rules of
`SKILL.md` apply here.

- 7.2 **`STATUS: REFUSED`**: for each `REFUSED: <command>` line, write "command refused
  by the allow list: `<command>`" on the context line, and tell the user the same. Give
  no other cause and no `🔴`. The card stays in its column with its date, so it runs
  again. A recurring card also gets the report under `## Runs` (rule 7.3, with no date
  change). A one-time card gets only the new context line.
- 7.3 **Recurring card** (`🔁`): run `dispatch.sh run-add "<task>" <report>`. It adds
  the full report to the task note under `## Runs`. Set the card `@{date}` to today plus
  `recurrence` (`<N>d` or `<N>w`), keep `@@{HH:MM}`. The card stays in its column.
  Replace the result of the last run on the context line.
- 7.6 **`STATUS: STOP`**: also set the priority to `🔴`, and put the STOP values on the
  context line. Give no alert. A later run leaves the priority as it is: the user puts
  it back.
- 7.7 A recurring card never goes to `## ✅ Done`.
- **Close** (rule 7.8): on an automatic done (rule 7.4, or a recurring card with
  `STATUS: OK`), run `dispatch.sh close <address>` before the record, so that one edit
  does all. Put "session `<id>`" on the context line, or nothing when the ID is empty.
