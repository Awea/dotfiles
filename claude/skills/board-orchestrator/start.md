# Board orchestrator: start of a session

This part of the board-orchestrator skill gives rules 1 to 4. All the rules of `SKILL.md`
apply here.

These commands are only in this part. Run them in this form only:

```bash
bash ~/.claude/skills/board-orchestrator/board-scan.sh start BOARD
bash ~/.claude/skills/board-orchestrator/board-scan.sh cards BOARD
bash ~/.claude/skills/board-orchestrator/board-scan.sh prompt TASK
bash ~/.claude/skills/board-orchestrator/board-scan.sh inbox
bash ~/.claude/skills/board-orchestrator/dispatch.sh inbox-clear FILE
bash ~/.claude/skills/board-orchestrator/dispatch.sh queue
bash ~/.claude/skills/board-orchestrator/dispatch.sh resumable BOARD
bash ~/.claude/skills/board-orchestrator/dispatch.sh resume BOARD SESSION
bash ~/.claude/skills/board-orchestrator/dispatch.sh resume-clear BOARD [SESSION]
bash ~/.claude/skills/board-orchestrator/dispatch.sh triage-check BOARD
```

`start` gives all that rules 1 to 4 need, in one call. It runs `rules`, `card BOARD ''`,
`inbox`, and the `dispatch.sh` reads `queue`, `triage-check`, `workers` and `resumable`.
It prints the finished lists in sections: a line `== NAME ==`, then the lines of the
section. A section with no line is not there. Copy the lines to the user as they are.
Write no jq, no awk and no list of your own, and read no board, task note, project note
or report one by one. A line `failed: <text>` in a section: tell the user the text, and
run that command alone only when an action needs its output.

`cards` gives the lines of `card` for the full board, with no card text and no task path:
get those from `card`. A field that is null or false is not in a line. The `repo`,
`policy` and `readonly` of a card are those of its `project` in `projects` of the last
line. A card with no `project` has no repo. Run `cards` or `start` again to refresh the
state.

## Rules 1 to 4

1. **Read, adopt and resume.** Do the three steps in this order.
   a. **Read.** Run `board-scan.sh start BOARD` once. Keep the `Rules` section: follow
      it, and keep the frontmatter when you write a task note. Tell the user the line of
      `Other headings`. For the lines of `Queue cards`, read
      `~/.claude/skills/board-orchestrator/boards.md` and add the cards as its last
      section tells: each line is a `queue` line. Start no worker for them here. When
      the line of `Triage` has `due`, read `~/.claude/skills/board-orchestrator/triage.md`:
      rule 4 asks its T1 question.
      Done: you have the `start` output, and each queue card is on the board.
   b. **Adopt the running workers.** The section `Running workers` has one line for each
      worker: its card (or `no card: <name>`, or `triage`), its status and its link. The
      line below it gives the first line of the report and the column of the card. Then:
      - `triage`: follow T4 of `triage.md`.
      - `no card`: find the card by the report text. When nothing matches, ask the user.
      - `report: none`: do nothing. The report comes as a message (rule 6).
      - The card shows the report (its column and the first line agree, for example
        `RESULT: DONE` in Done): do nothing. When you are not sure, run `card` for its
        context line.
      - The card does not show the report: record it with rule 7, as a new result. Get
        the report path from `dispatch.sh workers BOARD`.
      Tell the user the `-` lines of the section as they are, or "No running worker.".
      Done: each worker has its card or a question, and the user has the worker lines.
   c. **Resume the closed workers.** The section `Closed workers` has one line for each
      worker that a stop of the orchestrator or a reboot closed. With no section, this
      step is done. The numbered lines are not done. The `- ... done` lines are done.
      - `triage` has no card: follow T4 of `triage.md` for it. Find the card of a
        `no card` line as step 1b does.
      - A line with a report: when the card does not show the report (the check of step
        1b), record it with rule 7 first, as a new result. Get the report path from
        `dispatch.sh resumable BOARD`. Run no `close`: the worker is closed already.
      - A done line: put "session `<id>`" on the context line in place of the worker
        address, as rule 7.8 does. Offer no resume.
      - For the numbered lines, ask one "I ask:" question with the lines as they are:
        which workers to resume. The numbers of `Due board tasks` go on after them, so
        that one answer covers both questions.
      - Each worker that the user picks: run `dispatch.sh resume BOARD <session>`. Its
        next report comes as a message (rule 6). On a nonzero exit, put "session `<id>`"
        on the card, and never run `start` for it.
      - Each worker that the user does not pick: put "session `<id>`" on its card.
      - Then run `dispatch.sh resume-clear BOARD`, also when the user picks no worker.
        Tell the user each stderr line `dispatch: kept the worktree ...` or
        `dispatch: kept the branch ...` as it is.
      Done: no section, or `resume-clear` ran and each card of a closed worker has its
      address, a resume or "session `<id>`".
   `start` lists no card of a running or closed worker in a due list: that worker still
   runs, or waits for the answer of the user.
   **Rex restart.** After a Rex server restart, Rex resumes you and the workers in the same
   sessions, and `board-wake.sh` sends you one notice with no `from`, with one or both of
   these sentences. `The Rex restart cut your turn: continue it.`: do the step that the
   restart cut, from your last messages. `Rex did not resume N workers: run step 1c of rule
   1 for them.`: run `board-scan.sh start BOARD`, then do only step 1c. Each worker whose
   turn the restart cut gets "The Rex restart cut your turn. Continue the task." from
   `board-wake.sh`: do not send it again.

   **Due notice.** Cards can become due while you run: a card date comes at midnight, or a
   board change gives a card a due date or the mode `auto`. The switchboard service then
   sends you a notice with no `from`:
   `<rex>New due cards on the board BOARD: «TITLE», «TITLE». See: board-scan.sh start BOARD</rex>`.
   The notice names 10 titles at most, then `, and N more`. Take it only for your board.
   Run `board-scan.sh start BOARD`, then do only these steps:
   1. Do rule 3 for each line of `Due automatic tasks`.
   2. For each title of the notice in `Due board tasks`, copy its line and ask the user
      as rule 4 does. When the notice ends with `, and N more`, copy all lines of
      `Due board tasks`. Tell the user that these numbers replace the numbers of your
      earlier lists. Write nothing for the other lines of the lists of rule 4.
   3. A title of the notice in no due list: a worker runs it, or it waits. Write nothing
      for it.
   Do nothing for the other sections of `start`.
2. **Classify.** `start` classifies the open cards. A card with `mode` `auto` is
   automatic. All other open cards are board tasks. A card is due when it has no date or
   its date is today or earlier. These cards are in `Cards that wait`, and you dispatch
   none of them: a card with a `waits` value, a card with an `owner` that is a person
   (not Claude), and a card in `⏳ Waiting On`. A board task with `mode` `read`, or an
   `Answer:` card (**Research** in `SKILL.md`), ends with `— read`: it gets a read
   worker (rule 5), with no push policy and no folder.
3. **Dispatch the due automatic tasks at once**, before you talk with the user, with no
   approval. For each line of `Due automatic tasks`:
   1. Write the prompt file to your scratchpad. When the line has `prompt yes`, the
      prompt is the output of `board-scan.sh prompt '<task>'`. Else it is the card text
      (from `card`), the task note path and the instruction to read the task note.
   2. Run `dispatch.sh start auto <repo> '<name>' <prompt file>`. The worker gets the
      allow rules of `<repo>/.claude/settings.readonly.json` and of its board.
   3. Exit 2 with a `settings.readonly.json` message on stderr: the card is a board task.
      Tell the user that the project has no read-only list. For each other nonzero exit,
      change nothing on the card (rule 5.4).
   An automatic card with no repo or no read-only list is in `Due board tasks`, with
   `— auto, no repo` or `— auto, no read-only list`. For the second, tell the user that
   the project has no read-only list.
4. **Talk.** Copy the lines of `Due board tasks` as they are. Start each line at the left
   edge, with no bullet, no indent and no blank line between the lines: the terminal
   shows a nested number as a letter ("ai." for 35). For a line with "no folder", ask for
   the folder. Ask which tasks to dispatch. Then copy the lines of `Cards that wait`. The
   queue cards end the list, with `— from <from>`, and `, to start` for a start card.
   A queue card is a due board task. Dispatch it only when the user picks it.

   **Inbox.** Then sort the lines of the `Inbox` section into 2 lists, numbered after the
   board tasks, so that one answer covers all. Each line gives the file, the date and
   time, and the text on one line. In the first list, add the project.
   - "Inbox for this board": the messages about a project of BOARD in the line
     `Projects of each board`.
   - "Inbox, no board": the messages that match no board, more than one board, or when
     you are not sure.
   Leave out a message about a project of another board only: its orchestrator shows it.
   Write no empty list. Ask what to do with each message: add, start, put on another
   board or project, or skip. No answer is a skip. For a message that the user puts on
   another board, send the card with `~/.claude/skills/board-orchestrator/boards.md`:
   "add" is `save`, "start" is `start`. For each other message to add, start or put on
   another project:
   1. Write the card with step 1 of "New card". The title is a short action from the
      message.
   2. Show the card with "I ask:", and add it only when the user approves. For an inbox
      request of the board view, skip this step: its add, start or move is the approval.
   3. Check and insert the card with steps 2 and 3 of "New card".
   4. After the insert worked, run `dispatch.sh inbox-clear <file>`. After a failed
      insert, keep the message in the inbox.
   5. Tell the user "I added the task <title>." with the board, and log it (rule 7.10).
   6. For "start", dispatch the card with rule 5 in the same turn: "start" is the yes for
      the worker.

   An inbox request of the board view (`view.md`) uses these steps for one
   message, with no step 2.

   When a note has an inbox worker, only an add, start, move or skip that the user gives
   closes it ("Inbox read request" of `view.md`). No answer is not a skip here: the
   worker stays open.

   After the lists, when the `Triage` line has `due`, ask the T1 question of `triage.md`.
   After the lists and your questions, in the same turn, shorten the cards of the
   `Long cards` section (rule 8).
