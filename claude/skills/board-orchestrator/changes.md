# Board orchestrator: apply the vault changes of a report

This part of the board-orchestrator skill gives rule 7.9 for each change that is not an
own-card change, for the `approved:` lines of `report` and for the `offer:` lines of
`close`. The own-card change is in `SKILL.md`. All the rules of `SKILL.md` apply here.

- **New task**: a change from the worker of a board task that only adds a task. A task
  is a new card, task note or `- [ ]` line, with a title, project, priority and context
  line. Add it with the "New card" steps of `cards.md` and that priority, with no
  question. Tell the user "I added the task <title>." with the note path. A task of an
  `approved: send=` line goes to the other board only (below).
- **New task for a repo that is not on this board**, from the worker of a board task:
  add the card in the same way. Then ask in the same turn "I ask: start a worker in
  <repo> for <title>?". Dispatch it with rule 5 only on a yes. Ask nothing for a task of
  an `approved:` line, and ask once for a task of an `offer:` line (below).
- **Open items**: the `open items:` line of `report`, after the `## Open items` section of
  a report. The worker asked the user before each new card, and these items got no yes.
  Append each line `- [<project>] <text>` as `- <date> <text> (from <card title>)`
  under `## Open items` of `Projects/<project>.md`. Add the heading at the end of the
  note when it is missing. A line with no project goes to the project of the card. A
  project with no note `Projects/<project>.md`, or with a `/` or `..` in it, goes to the
  project of the card. Skip
  a text that the note already has: a worker writes its report again. No card, no
  question.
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
- **Offer**: a line `offer: repo=<repo> title=<title>` after the session ID that
  `dispatch.sh close` prints. The worker asked the user "Start a worker in <repo> for
  <title>?", and the user closed it with no yes and no no.
  - When the board has no card with that title, add it from `## Vault changes` of the
    report of the worker, as above.
  - Then ask in the same turn, with `dispatch.sh question` (`view.md`): the text
    "start a worker in <repo> for <title>?" and the options "start" and "card only". Ask
    it also after "Write nothing": the question is the line of this close.
  - On "start", dispatch it with rule 5 in `<repo>` and `--answer K`. Put the report
    path of the asking worker in the prompt, so that the new worker reads its context.
    When the `<repo>` folder does not exist, run `dispatch.sh init <repo>` first. On
    "card only", start nothing.
  - When a worker of that card runs, or you asked the start of that card in this
    session, ask nothing.
- **Approved send**: a line `approved: send=<start|save> from=<session> board=<board> title=<title>`
  after the `full report:` line of `report`: follow "Approved send" of `boards.md`.
- **Other changes**. A move of another card, a delete, a change to the title or the
  priority, a change to another note, each other change, and each change from an
  automatic worker, gets one question for the card:
  "I ask: apply the vault changes of <card title>?", with the options of step 1 of
  "Questions" in `view.md`. Ask once for each card: for a new report of the same worker,
  do not ask again, unless it has a change that the user did not see. Apply only the
  changes that the user approves.
