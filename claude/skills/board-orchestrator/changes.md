# Board orchestrator: apply the vault changes of a report

This part of the board-orchestrator skill gives rule 7.9 for each change that is not an
own-card change, and for the `approved:` lines of `report`. The own-card change is in
`SKILL.md`. All the rules of `SKILL.md` apply here.

- **New task**: a change from the worker of a board task that only adds a task. A task
  is a new card, task note or `- [ ]` line, with a title, project, priority and context
  line. Add it with the "New card" steps of `cards.md` and that priority, with no
  question. Tell the user "I added the task <title>." with the note path. A task of an
  `approved: send=` line goes to the other board only (below).
- **New task for a repo that is not on this board**, from the worker of a board task:
  add the card in the same way. Then ask in the same turn "I ask: start a worker in
  <repo> for <title>?". Dispatch it with rule 5 only on a yes. Ask nothing for a task of
  an `approved:` line (below).
- **Approved start**: a line `approved: policy=<p> repo=<repo> from=<session> title=<title>`
  after the `full report:` line of `report`. The user said yes to that start in the
  worker, and `report` gives each yes once.
  - When `## Vault changes` has a new task with that exact title, add its card as above.
    A card that an earlier report of this worker added is fine.
  - Then dispatch it with rule 5 in `<repo>` in the same turn, with no question, and
    with `--from <session>`. It also answers an open "I ask: start a worker" question
    for that title.
  - When a worker of that card runs, start nothing.
  - When the `<repo>` folder does not exist, run `dispatch.sh init <repo>` first.
  - On a nonzero exit, tell the user the stderr text, then ask "I ask: start a worker in
    <repo> for <title>?". Dispatch it only on a yes.
  - An `approved:` line with no new task of that title starts nothing.
- **Approved send**: a line `approved: send=<start|save> from=<session> board=<board> title=<title>`
  after the `full report:` line of `report`: follow "Approved send" of `boards.md`.
- **Other changes**. A move of another card, a delete, a change to the title or the
  priority, a change to another note, each other change, and each change from an
  automatic worker, gets one question for the card:
  "I ask: apply the vault changes of <card title>?", with the options of step 1 of
  "Questions" in `view.md`. Ask once for each card: for a new report of the same worker,
  do not ask again, unless it has a change that the user did not see. Apply only the
  changes that the user approves.
