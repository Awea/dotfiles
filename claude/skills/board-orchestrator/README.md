# board-orchestrator

The `/board-orchestrator <board>` skill runs one Kanban board of the vault. It dispatches
worker claudes for the cards and records their reports on the board. This README is for a
human. The agent reads `SKILL.md`, and `start.md`, `shorten.md`, `boards.md`,
`triage.md` and `view.md` when `SKILL.md` sends it there.

## Files

| File | Use |
|---|---|
| `SKILL.md` | The rules of each turn. A compact reads it again (`hooks/compact.sh`). |
| `start.md` | Rules 1 to 4: the start of a session, the inbox, the resume of workers. |
| `shorten.md` | Rule 8: shorten the long cards. |
| `boards.md` | Send a card to the orchestrator of another board, and receive one. |
| `triage.md` | Rules T1 to T4: offer, start and record a board triage. |
| `view.md` | The board view: its pane, and the start request and inbox request that it sends. |
| `triage-worker.md` | The brief of a triage worker. `dispatch.sh triage` puts it in the first prompt. The orchestrator does not read it. |
| `triage.sh` | The triage functions of `dispatch.sh`: the card-count check, the apply of the changes, the permissions of a triage worker. |
| `board-scan.sh` | Reads the board, the task notes, the project notes and the inbox. |
| `dispatch.sh` | Starts, lists and closes the workers, and writes reports, runs and logs. |
| `lib.sh` | Shared shell functions. |
| `term.sh` | The terminal functions for Renux. `lib.sh` sources it. |
| `board.sh` | Lists the boards and the running orchestrators, and opens and stops them for the Renux popups. |
| `board-wake.sh` | `init.lua` starts it at each config load. Once for each Rex server start, it runs `dispatch.sh wake` for each board: the panes that Rex resumed with a cut turn continue, and each board view pane shows its board view again. |
| `fork-compact.sh` | Runs before the claude of a worker that `start --from` starts. It compacts a fork of the session of the worker that asked for the task, with the focus of the new task, then starts the worker on it. On a failure, a time-out (10 minutes) or a Ctrl-C, the worker starts fresh. |
| `hooks/compact.sh` | After a compact, tells the orchestrator to read `SKILL.md` again, and a worker to read its first prompt again. |
| `hooks/logins.sh` | At the start and the resume of a task worker in a board folder, runs `board-ro check`. It shows the board logins that fail, with the fix of each, to the user and the worker. |
| `hooks/guard.sh` | Blocks a `rex` call that changes the window. A worker leaves the tabs as they are, but it can open a job tab with `rex run --focus=false` in its session and close a tab with `rex block close`. It can split a pane with `rex split` and type into a tab with `rex send` or `rex block send`. To show a file to the user, it runs `~/.bin/rex-pane open PATH [LINE]`: a `rex run --split` gets that hint. Checks that a review of the session saw each worker push: it refuses the push, or adds the reason to a push question. |
| `hooks/scan.awk` | The command scan of `hooks/guard.sh`, in POSIX awk: bash reads a big command too slowly. |
| `test/*.bats` | The bats tests. `test/skill.bats` checks the skill text. |

## Workers

- A worker is a tab of the board session (see "Renux"). It ends when the orchestrator
  session ends.
- A worker has an address: its Rex block ID.
- A task worker gets the slug of its card: its branch, worktree and agent name. When 2
  card titles give the same slug, the second card gets the slug with `-2`.
- The worktree of a card goes in `~/.workspace/.worktrees/<repo>/<slug>`. `<repo>` is the
  path of the repo in `~/.workspace`, for example `acme/shop`. A repo outside
  `~/.workspace` gets `_ext` and its full path, for example `_ext/home/me/code/api`. So
  `~/.workspace` shows only the main checkouts. `close` also removes the empty folders
  of the repo in `.worktrees`. When the folder is in use, the
  worktree gets `<slug>-2`. A worker that started before this layout keeps its worktree
  beside the repo (`<repo>-<slug>`), and `close` still removes that worktree.
- When `start` makes a new worktree and the repo has a make target `worktree-setup`, the
  worker terminal runs `worktree-setup.sh` before claude. It runs `make worktree-setup`
  in the start folder (else the worktree root) and keeps the output in a log beside the
  report. The prompt gives the worker that log. A worktree used again gets no setup.
- A done worker keeps its worktree and branch: the user can still refuse the changes.
  `dispatch.sh close` removes them after it ends the worker, also the worktree of the card
  in each other repo of the board (`~/.workspace/.worktrees/<repo>/<slug>`):
  1. When the repo has a make target `worktree-teardown`, `close` runs it in the start
     folder (else the worktree root), for example to stop a database. It runs in the
     direnv env of the main checkout, as the worker, so a nix devshell gives its tools.
     The output goes to a log beside the report. When make fails, the worktree stays.
     The target runs also for a worktree that stays (the next steps, or no report): the
     worker is gone, so its dev servers stop.
  2. When the worktree has changes that are not committed, or a detached HEAD with
     commits that the default branch does not have (see step 4), it stays as it is.
  3. `git worktree remove` removes the worktree. The link to the push policy goes first.
  4. The branch goes only when the default branch (`origin/HEAD`, its local branch, or
     the branch of the main checkout) has all its commits, or a commit with the same
     change for each (`git cherry`), as after a rebase merge. Else it stays: a close
     never deletes work. A squash-merged branch stays, and a branch with a merge commit
     or an empty commit that the default branch does not have.

  The make target stops the resources of the worktree. A shared resource of
  `~/.bin/rex-resource` (a database in the Rex session `resources`) is not in the
  worktree: after the close, `close` runs `rex-resource --sweep` and `rex-job --sweep` in
  the background. The sweep stops and closes a shared resource that only closed blocks
  used, and closes the ended jobs that no live block uses. A user timer also runs
  `rex-job --sweep` every 10 minutes, for a worker that went away with no `close`. A
  worker runs `rex-job --done <job>` after it read the end of a job: the tab closes at
  once when no other worker uses it.

  A worker that exits or loses its tab gets no `close`. So every 10 minutes the user timer
  also runs `dispatch.sh sweep` (`dispatch.sh sweep SESSION` limits the RAM notice to an
  orchestrator of SESSION):
  1. `~/.bin/mem-top --orphans` lists the processes with no terminal in a card worktree
     (`~/.workspace/.worktrees`) when no process of that worktree has a terminal and no
     `claude` runs in a worktree of the same card, in any repo.
  2. For each worktree with a new set of such processes, the sweep runs its
     `worktree-teardown` (as `close` does), and tells the orchestrator of the board of the
     card: `<rex>sweep: stopped the dev servers of CARD (no worker): NAME (pid N, M MB).</rex>`.
     A repo with no target gets only the message: the sweep kills nothing. The same
     processes at the next sweep give no second run.
  3. When `mem-top --check` warns (swap at 80 % or more, or less than 2048 MB
     available), the sweep tells an orchestrator of SESSION the warning and the top 5
     programs, at most once an hour for all sessions.

  The state and the teardown log are in `$STATE/sweep`. One sweep runs at a time.

  `close` keeps all the worktrees of a worker with no report: it ended before the end of
  its work. It does not touch a linked worktree that it did not make (a `start` in a
  linked worktree), or a worktree that another worker of the card uses. It tells each
  kept worktree or branch on stderr.
- `dispatch.sh left [ADDRESS]` lists the work that is left for a task or read worker before a
  close, and changes nothing. ADDRESS is `$REX_BLOCK` by default. It gives one line for
  each thing: `report: none`, `uncommitted: <worktree>`, `branch: <branch> of <repo>`
  or `detached: <worktree>`, for the same worktrees that `close` removes. A read worker
  has no worktree: it can give only `report: none`. It exits 3 when
  something is left, else 0. The `/ok` skill (`claude/skills/ok`) runs it: the user
  types `/ok` in a worker, and the worker closes when no work is left. Else it lists the
  left things and asks "Close anyway?". An open PR with no follow-up task and a report
  with `RESULT: WAITS FOR USER` are left work.
- A worker that a stop of the orchestrator ended gets no `close`. `resume-clear` drops
  the worktrees of a worker with `RESULT: DONE` in the same steps as `close`. A branch
  stays with a line when the default branch has neither its commits nor their changes
  (step 4), for example after a squash.
- To resume a closed worker with `claude --resume <session>`, the worktree must be
  there. When `close` or `resume-clear` removed it, first run `git worktree add <same path> <kept branch>`.
- An automatic worker gets the allow rules of `<repo>/.claude/settings.readonly.json`,
  the allow rules and MCP servers of its board, the `dispatch.sh tell` rule and an edit rule for
  its report.
- A read worker (`start read`) is for a card with `mode: read` in its task note. It needs
  no push policy, no `settings.readonly.json` and no worktree: it runs in the repo of the
  card, or in the vault when the card has no repo. It gets the settings of a triage
  worker (`read_only_settings` in `triage.sh`): gh and git reads, a Read rule for the
  vault and the repos of its board, and deny rules for the pushes, the forge writes, the
  merges, the git writes and the edits of the vault and the repos. It also gets the board
  resources of a triage worker (see Triage): the deny rules of the board, the read rules
  of `settings.read.json`, the forge MCP servers and the servers of the read rules. It
  gets the `dispatch.sh tell` rule and an edit rule for its report. It keeps the settings of the repo: a deny rule wins over an allow
  rule of the repo, and another call asks the user. It reports with `RESULT:` and closes
  like a task worker. `left` checks only its report.
- A task worker in a board folder gets the SessionStart hook `hooks/logins.sh` (startup and
  resume, time-out 30 s). It runs `board-ro check` for the board MCP servers, the repo
  `.mcp.json` servers, the board databases and the TzKT logins of the board. When a login
  fails, the pane shows the failures and their fixes, and the worker asks the user for the
  fix when the work needs that login. A triage worker does not get the hook.
- Only one orchestrator of a board runs at a time. To restart, close the old orchestrator
  first (alt-shift-x). Each start is a new session that starts at rule 1.
- `dispatch.sh start` keeps the full first prompt of a worker (the card and the footer) in
  `prompts/<session>.md` in the state folder. A compact keeps only a summary of it:
  `hooks/compact.sh` tells the worker to read that file again. An auto worker gets a Read
  rule for it. `dispatch.sh resume` names the file in its prompt. `dispatch.sh close` and
  `dispatch.sh resume-clear` remove the file with the record.
- The footer of a task or read worker gives the order of the sources of truth, most trusted
  first: the words of the user, the issue and the PR, the code and git after a fetch, the
  vault task note, the card. On a conflict that changes the work, the worker asks the user.
- The footer of a task worker also gives the rule for a stacked PR, a PR on the branch of
  another open PR. A forge does not retarget it when the base PR merges and its branch
  stays. The worker checks the base PR before each push and each report. When the base
  PR merged, the worker rebases its commits onto the default branch and changes the base
  of its PR.
- `SKILL.md` keeps `disable-model-invocation: true`. It stops worker claudes from loading
  the skill and its `Bash(dispatch.sh *)` permission. `test/skill.bats` checks it.

## Triage

A board triage finds the open cards that are done, obsolete or stale, with a proof for
each. The procedure comes from a first triage run of 2026-11-20. The board notes and the
lessons of each run stay in the vault note `Knowledge/Board triage procedure.md`.

- Trigger: the user asks, or `triage-check` finds more open cards than the limit at the
  start of a session. The limit is `triage-limit: N` in the frontmatter of the board, else
  100. After an offer or a start, the next offer comes 14 days later at the earliest
  (`triage/<board slug>` in the state folder).
- Worker: `dispatch.sh triage BOARD` starts one triage worker of the board, with no card
  and no worktree, in the vault. It gets `triage-worker.md`, the board, the repos of the
  board projects and a cards file (`board-scan.sh card BOARD ''`, beside the report). Its
  permissions: the default mode of the user, the `gh` view and list calls and the git
  reads allowed, and the push, the forge writes, the merge, `gh api`, `ssh`, `mosh` and
  each edit of the vault and the repos denied. The board resources come by the board
  name: the deny rules of `settings.json`, and the read rules of `settings.read.json`.
  That optional file has the same form as `settings.json`, with only rules that read,
  for example `Bash(board-ro *)` and `mcp__appsignal__get_*`. The worker gets its allow
  rules with no `Edit`, `Write` or `NotebookEdit` rule, and its deny rules. Its MCP
  servers are the forge servers of `mcp.json` and the servers that a read rule names.
  With no valid `settings.read.json`, `board-ro` is denied and only the forge servers
  come. `board-ro notebook` is always denied. The vault is in no board folder, so the
  settings env gives `BOARD_RESOURCES_BOARD=<board>`: `board-ro` uses that board. A deny
  rule wins over an allow rule. When a board settings file makes the settings invalid,
  the start stops.
- Decision: the worker shows the decision list, and the user decides in the worker. The
  report has the approved changes in a `jsonl` block under `## Vault changes`.
- Apply: the orchestrator asks once, then runs `dispatch.sh triage-apply`. The script
  finds each card by its exact title and context lines, in an open column, so a line
  number that moved does no harm. It writes the board once, and only when the board file
  did not change during the run.

## Renux

The skill runs in Renux (Rex). A terminal address is a Rex block ID `block:…` (8 hex digits
also work). `term.sh` holds the `rex_` version of each terminal function.

| Item | In Renux |
|---|---|
| Orchestrator | Session "BOARD orchestrator", first tab labeled "orchestrator" |
| Worker | A tab of the board session, labeled with the worker name |
| Env of the caller | `REX_BLOCK` and `REX_SESSION` |
| Labels | A state file for each block |
| End of a worker | `board.sh stop` closes the session, so its tabs close |
| Message | `<rex from="SHORT NAME">…</rex>` |
| Read a worker | `rex capture`, or `dispatch.sh last` |
| Blocked and exit | The mailbox of the switchboard service |

The state folder keeps the old name `board-orchestrator-hc`: it holds live state.

- The orchestrator record keeps two columns: the address and the board.
- A worker reports with `dispatch.sh tell "report SLUG PATH"`. `tell` sends the text to the
  orchestrator in the right form, to the name `BOARD:orchestrator` (BOARD is the slug of
  the board name). The mailbox finds the live block of the name at each send. So a
  restart of the orchestrator does not change where the reports go.
- The switchboard service sends `<rex from="switchboard">inbox read _inbox/NAME.md</rex>`
  to the perso orchestrator for a new note. The orchestrator makes an `Answer:` card and
  runs `dispatch.sh inbox-read`. The inbox worker closes when the user acts on the note
  (view.md, "Inbox read request"). The orchestrator tells the user about each
  `not delivered to` and `delivered to` line.
- Only one computer reads the phone inbox: the vault syncs to each computer. On a computer
  with the file `~/.config/board-orchestrator/no-inbox` (home.nix writes it on macOS),
  `board.sh open` removes the gate, `board-scan.sh inbox` lists no message, `inbox-read`
  and `inbox-clear` exit 2, and a worker report writes no Signal reply. The board view of
  that computer still shows the phone notes, but the orchestrator refuses each action on
  them.
- A worker can ask another worker of its board. `dispatch.sh peers` gives one line
  `SLUG<tab>MODE<tab>CWD` for each other live worker of the board, one time for each
  slug. `dispatch.sh ask SLUG TEXT` puts the question for the name `BOARD:SLUG` in the
  outbox of the board, and a copy `<rex>‹ASKER› asked ‹SLUG›: TEXT</rex>` for
  `BOARD:orchestrator`. The tag of the question has the slug of the asker. When the
  worker of SLUG does not run, the question waits and `ask` tells it. Each worker gets the
  allow rules of the two commands and a footer line about them.
- The mailbox of the switchboard service (the `board` repo) tells the orchestrator that a
  worker is blocked or has exited, because Rex does not. It sends
  `<rex>SHORT NAME is blocked (MSG). See: dispatch.sh last SHORT</rex>` or
  `<rex>SHORT NAME exited (exit CODE). See: dispatch.sh last SHORT</rex>`. These notices
  have no `from` attribute.
- The switchboard service also tells the orchestrator when cards became due while it
  runs: at midnight, or after a board change that gives a card a due date or the mode
  `auto`. It sends
  `<rex>New due cards on the board BOARD: «TITLE», «TITLE». See: board-scan.sh start BOARD</rex>`,
  with no `from`. It names 10 titles at most, then `, and N more`.
  The orchestrator runs `board-scan.sh start BOARD`, dispatches the due automatic tasks
  (rule 3) and asks the user about the due board tasks of the notice.
- When the user closes the tab of a running worker, Rex sends `block_closed` and no
  `terminal.child_exited`. The mailbox then sends
  `<rex>SHORT NAME exited (tab closed). See: dispatch.sh last SHORT</rex>`. The record
  keeps one exit notice: an exit and a closed tab of the same worker send one notice.
  `dispatch.sh close` marks the record first, so its own block close sends none.
- Each message to an agent (`tell`, `send`, `answer`, `remind`, `wake` and `sweep`) waits
  in the outbox of the board of the agent, `$STATE/rex/outbox-BOARD.jsonl`. A line is
  `{to, text, at}`, with the name of the sender as `from` when it has one, and a
  `receipt` name for `send`. `to` is a name: `BOARD:orchestrator`, or `BOARD:SLUG` for a
  worker (SLUG is the NAME column of its last workers line). The mailbox finds the live
  block of the name at each send. A line to a name with no live block waits. Rex types a
  message at the cursor, and its Enter would send the text that the user types with it.
  The mailbox sends the outbox when the input box stays empty for 2 seconds. A worker
  gets its words only when it is idle or done, as text in a permission prompt can select
  an option. The lock of the outbox is the folder `outbox-BOARD.jsonl.lock` with the pid
  of its holder: a lock of a dead process does not count.
- `tell` asks the service socket (`$SWITCHBOARD_SOCKET`, else
  `$XDG_RUNTIME_DIR/switchboard.sock`) with `switchboard_mailbox BOARD`. Before the
  switchboard install, it uses the socket `board.sock` of the old service. When the
  mailbox does not answer, stderr says that the message waits in the queue. The messages
  go when the service starts again.
- In Renux, ctrl+b B opens a board, with one key for each board. ctrl+b X stops a board.
  When only one board runs, it stops at once. `board.sh running` lists the boards that run.
- In the tab of an orchestrator, ctrl+b w opens the board view of the switchboard app
  (`~/.workspace/board`) above the orchestrator pane. The view only reads. It sends two
  requests, with `BOARD_NAME=board-view`. Enter and then y on a Backlog card run
  `dispatch.sh tell "start <card title>"`. Enter on a phone message and then a, s, m or x
  run `dispatch.sh tell "inbox add|start|move|skip _inbox/NAME.md"`. The orchestrator
  checks the sender with `view-check` first. On an add or a start, it writes the card
  and adds it with no second question: the key of the view is the approval. It asks only
  for the project of a message with no board. On a move, it asks for the board or project
  and adds the card with no other question. It asks the user before it deletes the
  message.
  `tell` and `notice` turn each `<` and `>` of their text into `‹` and `›`, so a text
  cannot close its tag and add a tag with another sender.
- `rex send` types raw text, and a newline submits the line. So a message with a newline
  goes to Rex as one bracketed paste, then Enter.
- The scripts call `rex` with `--autostart=false`: they never start a Rex server.
- After a Rex server restart or a reboot, Rex resumes each orchestrator and each worker in
  its pane, in the same Claude session, with the same flags (Program Resume, Rex 0.1.0
  snapshot 2671 or later). It needs the hook of `rex skill setup` and the built-in trust
  rule `claude`, which lists all the flags of `board.sh` and `dispatch.sh`. A resumed
  claude gets the env of a new terminal: the `env` key of its `--settings` gives it
  `BOARD`, `BOARD_ROLE` and the other board values, and the `claude` wrapper of
  `board-resources` loads its direnv env. Then `board-wake.sh` runs `dispatch.sh wake`.
  A worker pane that Rex did not resume is a shell: step 1c of rule 1 resumes it with
  `dispatch.sh resume`. An orchestrator pane that Rex did not resume is a shell too:
  ctrl+b B opens the board again in it.
- To see why Rex does not resume a pane, run `rex block call -b <block>
  program_resume_records` (the guard refuses it to a worker). The server logs only
  warnings and errors to `journalctl --user -u rex` (the drop-in of `rex.service` in
  `config/nix/home.nix`). The resume lines are INFO lines: to see them, change
  `--log-level warn` to `info` in `config/nix/home.nix` and run the home-manager switch
  (`scripts/programs/nix-home-manager`). Then run `systemctl --user daemon-reload` and
  `systemctl --user restart rex.service`. The restart ends each Rex session.
- The Rex guard in `hooks/guard.sh` blocks the `rex` calls that change the window for a
  worker. A job tab stays free: `rex run --focus=false`, with no session or the session
  of the worker, and `rex block close`. The guard cannot tell who started a block, so a
  worker can also close a tab of another agent. A split and a send stay free: `rex split`,
  `rex send` and `rex block send`. A split with no `--focus=false` takes the focus. The
  guard does not read the text of a send, so a worker can type a blocked `rex` call into
  a shell tab and run it. A read stays free: `rex ls`, `rex wait`, `rex capture`,
  `--help`, `--version`, the `ls` and `inspect` of a block, a session, a window or a
  client, `rex api list` and `describe`, `rex config check` and the read methods of
  `rex api call`, also after the options of rex. The guard reads the options as rex
  does, so an option value such as `-C --help` is not a help. In zsh, a job tab can take
  an unquoted `--cwd $PWD`, but not in a shell `-c` text or an `eval`. Quote another
  variable: `--cwd "$B"`.
- The guard splits a command as the shell does. A quoted `|` or `;`, a quoted heredoc
  body, a comment and an arithmetic `$(( ))` hold no command. A `$( )`, a `` ` ``, an
  unquoted heredoc body, a shell `-c` text, `eval`, a heredoc fed to a shell and the
  command of a job tab or a split hold commands, and the guard checks them.

## Script output

### board-scan.sh

- `card BOARD TEXT`: one JSON line for each card in `📥 Backlog`, `📋 This Week`,
  `🔨 In Progress` and `⏳ Waiting On` whose title has TEXT (fixed text, any case). The
  keys: `column`, `line`, `checked`, `priority`, `recurring`, `date`, `due`, `title`,
  `owner`, `waits`, `links`, `context_long`, `title_line`, `context_line`, `task`,
  `task_exists` and `project`, also when null or false. With a task note, also `mode`,
  `recurrence` and `prompt`. `repo` is the `repo:` folder of the project note, or null.
  With a repo, also `policy` (`invalid` for a settings file that is not valid JSON) and
  `readonly` (the count of allow rules in `settings.readonly.json`). `home` is the home
  board of the project when it is another board (see `home`), else null.
  - `links`: the markdown links of the card with a scheme.
  - `context_long`: the context text has more than 200 characters, with no count for the
    tab and the `[[Tasks/...]]` and `[[Projects/...]]` links. The skill writes at most 180,
    so a new card does not come back at the next scan.
  - `context_line`: all the tab-indented lines after the title line, joined with a line
    end. It is empty for a card with none.
  - The last line:
    `{"done": N, "board": BOARD, "today": YYYY-MM-DD, "blank_after": {...}, "done_top": ..., "other": N, "projects": {...}}`.
    `blank_after` tells for each column if a blank line follows its heading. `done_top` is
    the top card of `✅ Done`, or null. `other` counts the cards under other headings.
    Only `cards` names those headings on stderr. Exit 2 is a board error.
- `cards BOARD`: the same lines with no card text, task path or repo, and with no null or
  false field. The Bash tool shows only 30 000 characters of an output.
- `card BOARD ''`: the full `card` line of each card of the open columns. The triage
  worker gets it as its cards file.
- `find BOARD TEXT`: the `card` line of each card whose title line or context line has
  TEXT (fixed text, any case), also in `✅ Done`, with `match` (`title` or `context`).
  The title matches come first, each group in board order. At most 10 card lines, then
  the summary line of `card` with `found`, the count of all the matches. An empty TEXT
  is a usage error (exit 2): the Done column of a board can have 500 cards.
- `home PROJECT`: the home board of a project (`dotfiles`, `Projects/dotfiles` or
  `[[Projects/dotfiles]]`): the `board:` field of its note, for example
  `board: [[Boards/perso]]`. A project with a home board belongs to that board only:
  `inbox` lists it under that board only, `start` puts its cards of another board in
  Cards that wait ("project of the board perso"), and `dispatch.sh start` refuses a repo
  whose project notes all have another home board. It prints nothing for a project with
  no home board.
- `prompt TASK`: the prompt block of a task note, with no fence lines. Exit 1: no prompt
  block. Exit 2: no note.
- `inbox`: one JSON line for each phone message in `_inbox`, oldest first: `file` (for
  example `_inbox/2026-11-04-173424.md`), `text` (cut at 2000 characters) and
  `truncated`. The last line is `{"inbox": N, "boards": {BOARD: [project notes]}}`: the
  projects of the cards of each board, and a project with a home board under that board
  only. On a computer with `no-inbox`, N is 0 and no message line comes.
- `rules`: the sections of the vault `_CLAUDE.md` on note frontmatter and on what not to touch.
- `start BOARD`: the start lists of rules 1 to 4 in one call, as text sections
  (`== NAME ==`, then the lines). It runs `rules`, `card BOARD ''`, `inbox` and the
  `dispatch.sh` reads `queue`, `triage-check`, `workers` and `resumable` (in the
  background, while the board scan runs). The sections: Rules, Running workers, Closed
  workers, Due automatic tasks, Due board tasks, Cards that wait, Long cards, Queue cards,
  Inbox, Triage and Other headings. A worker finds its card by the slug file `cards` of
  the state folder, else by its name as the start of one card key, also in `✅ Done`. A
  card of a running or closed worker is in no due list. A failed `dispatch.sh` read gives
  `failed: <stderr line>` in its section. The orchestrator copies the lines: on a large
  board it gives 22 KB in place of 31 KB, and one call in place of 7 and the jq of the
  model. `BOARD_SCAN_DISPATCH` sets the `dispatch.sh` to run, for the tests.

### dispatch.sh

- `start task|auto|read CWD NAME PROMPT_FILE [--from SESSION]`: prints the worker address, the report path, then
  the short ID of the address (its last 8 characters) for a link. `--from` (task only) puts `fork-compact.sh` before claude: the worker starts from a compacted fork of SESSION. With no transcript of SESSION, the worker starts fresh.
  Exit 2: no worker. Exit 1: the git worktree or `rex` failed.
- `workers BOARD`: one JSON line for each running worker: `address`, `name`, `status`
  (working, blocked, idle or done), `mode`, `cwd`, `session`, `report`, `report_exists`,
  `first_line`, `report_mtime` and `waits`. `waits` is true for a blocked worker, and for
  an idle or done worker whose report is not `RESULT: DONE` or `STATUS: OK`. A worker that
  works never waits: its report is old.
- `resumable BOARD`: one JSON line for each worker that started and no longer runs (a
  stop, a closed space, a reboot): `session`, `mode`, `cwd`, `name`, `report`,
  `report_exists`, `first_line` and `done`. `resume` prints the address, the report
  path and the short ID, and the old report path stays. The resume prompt tells the worker
  that the orchestrator has its report file, so the worker does not send the same report
  again. `resume-clear` empties the list.
  After a reboot, a worker terminal can hold a shell in the place of its claude. `workers`
  skips that shell, and `resumable` and `resume` close it (kill, rm), so no empty tab stays.
- `wake BOARD`: `board-wake.sh` runs it once after a Rex server start. Rex resumes the
  claude of each board pane in the same session, idle. For each worker whose transcript
  ends in a cut turn (not an end of turn, an Esc of the user or a local command), it queues
  "The Rex restart cut your turn. Continue the task. ..." for the mailbox, and prints
  `continue ADDR`. It sends the orchestrator one `<rex>` notice when its own turn was cut,
  or when worker panes came back as a shell (Rex did not resume them: step 1c of rule 1),
  and prints `notice ADDR`. Rex brings back a board view pane (ctrl+b w) as a shell with
  the same label, not with its command. When that shell is idle, wake types
  `exec ~/.local/bin/switchboard view BOARD` and Enter into it, and prints `view ADDR`.
  A pane with no claude session or no shell yet is tried again every
  `BOARD_WAKE_EVERY` seconds (5), for `BOARD_WAKE_WAIT` seconds (120).
- `report REPORT`: the first line, the `## Result` section, the `## Vault changes`
  section, the `REFUSED:` lines, then `full report: REPORT (N lines)`. A report with no
  `## Result` gives its first 40 lines. A section over 60 lines is cut, with a
  `[section cut: N more lines]` line. The last line, `say:`, tells the orchestrator what
  to write to the user: a done line for the first `RESULT: DONE` or `STATUS: OK` of a
  report file (a file in the `said/` folder of the state folder keeps that), else
  `say: nothing.`. Between `full report:` and `say:`, one line
  `approved: policy=P repo=R title=T` for each yes that the user typed in the worker of
  REPORT to its question `Start a worker in R for T?`, and one line
  `approved: send=I board=B title=T` for each yes to its question
  `Send T to the board B with I?` (see "Why the rules are so"). A
  report line that starts with `approved:`, `say:` or `full report:` gets `> ` before
  it, so that report text cannot look like these lines.
- `init DIR`: makes the new repo of an approved task: `git init` and an empty first
  commit, so that `start` can make the worktree of the card. DIR is absolute or starts
  with `~/`, and its parent exists. It also makes the commit of a repo with no commit (a
  failed signature: the stderr text tells to run `gpg-unlock`). Exit 2: a folder with
  files, a repo with commits or with staged files, changed in no way.
- `run-add NOTE REPORT`: adds the report under `## Runs`, then `### YYYY-MM-DD`, demotes
  its headings by 3 levels, sets `updated:`, and replaces an entry of the same day. Exit
  2: usage. Exit 1: no vault or no note.
- `note-add NOTE BOARD LINE TITLE`: checks that the card is still at LINE, then copies its
  context text to the task note under `## Notes`.
- `policy CWD`: `deny`, `ask`, `allow` or `missing`. Only a deny of each push (`Bash(git
  push*)` or `Bash(git push:*)`) gives `deny`: a deny of a deploy remote, such as
  `Bash(git push mainnet*)`, leaves the policy to the ask and allow rules. `policy-set CWD
  allow|ask` writes the push rules to `.claude/settings.local.json` of the project, and
  adds the merge rules to `permissions.deny`: `tea pr merge`, `tea pulls merge` and the
  Forgejo merge tool, and `gh pr merge` for an `origin` on `github.com`. For another
  `origin`, it writes the Forgejo rules and removes the `gh` rules that it wrote before.
  `ask` also adds the comment and review rules to `permissions.deny`: `gh pr comment`, `gh
  issue comment` and `gh pr review`, or the Forgejo comment and review tools. `allow`
  removes that deny and allows the comments. `start task` runs `policy-set CWD ask` again
  in an ask repo, so that a repo of an older `policy-set` also gets the deny. The comment
  rules include the `tea` comment and review calls on each forge. The worker footer of
  `ask` tells the worker to push, open, close or edit a PR only when the user asks. With
  each policy, the guard checks the review of a worker push. The check fails when no
  `reviewer` agent ran in the session, the pushed branch changed after the last review,
  the same call makes a commit before the push, or the hook cannot find the repo of the
  push. The check adds no question: when the push asks the user (the ask policy), the
  question also tells the review reason, and the yes lets the push run. Else the guard
  refuses the push and tells the worker to send the new commit range to the reviewer, then
  to push again in a call of its own. A review is a `reviewer` agent call, or a
  `SendMessage` call to that agent. The hook finds the pushed branch (the branch of the
  first refspec, else HEAD) at the time of the review in its reflog, 30 s after the call.
  It compares a checksum of the branch diff from the default branch of origin, with no
  line numbers and no blob IDs. A squash or a clean rebase keeps that checksum, so the
  check passes. A branch delete has no review check. The prompt of a task worker gives the
  policy of its card repo, and a push rule in the `CLAUDE.md` of that repo comes first.
- `last ADDRESS`: the last assistant message of the worker (at most 3000 characters), else
  the last 40 lines of its screen. Exit 1: the worker is gone.
- `remind ADDRESS REPORT`: asks an idle or done worker to write its report again. The words
  wait in the outbox, and it prints `remind: queued for SHORT.`. Exit 1: the worker is
  gone or works, or the write fails.
- `view-check SHORT`: exit 0 and `view-check: ok` when SHORT ends the ID of exactly one live
  block in the window of the caller, with the block label `board view`, whose child runs
  `/nix/store/HASH-switchboard-VERSION/bin/.switchboard-view-wrapped BOARD` (or the old
  `HASH-board-VERSION/bin/.board-view-wrapped`) for the board of the caller (`ps` from
  the default PATH). Exit 1 with a `view-check:` line on stderr
  otherwise. Exit 2: not in Renux,
  or SHORT has less than 8 characters.
- `answer ADDRESS FILE`: puts FILE after the line "The user answers through the
  orchestrator:" in the outbox, for the worker. It prints `answer: queued for SHORT.` when
  the worker is idle or done with an empty input box, else
  `answer: queued for SHORT: REASON`. Words also wait when older words wait for the
  worker, so the order stays. Exit 1: gone, or the write fails. Exit 2: FILE missing or
  empty.
- `close ADDRESS [wait]`: waits up to 90 seconds for the end of the turn (no limit with
  `wait`), ends the worker and prints its session ID, or an empty line. The report stays.
  Then it removes the worktrees of a task worker (see "Workers") and tells on stderr each
  worktree or branch that it keeps.
  Exit 1 with "no agent": not a worker. Exit 1 with "still working" or "words of the user
  wait" (a queued `answer`): it closed nothing.
- `log BOARD FILE`: adds one line to `Dev Logs/YYYY-MM-DD - BOARD (board orchestrator).md`
  and a link to it in the daily note.
- `inbox-clear FILE`: deletes one `_inbox/<name>.md` file. Exit 2: another path, or a
  computer with `no-inbox`. Exit 1: the file is gone (the orchestrator of another board
  took it).
- `inbox-read --check FILE`, `inbox-read FILE TITLE`, `inbox-read --next`: the read worker
  of a phone note, only for the perso board. `--check` stops after the checks. `FILE
  TITLE` writes the mark `inbox-read/NAME` in the state folder (line 1 the card slug of
  TITLE, line 2 the hash of the last Signal reply, line 3 the report path of the worker),
  writes the prompt to `prompts/inbox-NAME.md`, then runs `start read` in the vault with
  the name TITLE. Only the worker with that report writes a Signal reply. `--next` gives
  the first note, in name order, that is not older than the gate `inbox-read/since` and
  has no mark. Exit 2: not the perso board, a computer with `no-inbox`, another path or a
  missing note. Exit 1: the note has a mark (for `--next`: no note). Exit 3: 3 inbox
  workers work. `board.sh open perso` writes the gate (epoch seconds) when it is missing.
- When a worker with a mark runs `tell "report SLUG PATH"`, `tell` writes the `## Signal`
  section of the report (at most 2000 characters) to `_inbox/replies/NAME.md` of the
  vault, by a temp file and a rename. The Signal bot sends it to the phone and deletes
  it. The same section a second time gives no new file. A failure gives one stderr line,
  and `tell` still sends the message.
- `send BOARD start|save FILE`: writes the card of FILE and the instruction to
  `queue/<board slug>/<id>.json` in the state folder, then sends `card <id>` to the
  orchestrator of BOARD when it runs. The card stays in the queue until that orchestrator
  adds it. Exit 2: the own board (by slug), no such board file, or FILE is not one open
  card (a title line, then only tab-indented lines, at most 2000 bytes).
- `queue [ID FROM]`: the cards in the queue of the caller board. `live` is true only when
  FROM is the live orchestrator that sent the card. `live` is only information: a `start`
  card that comes as a `card <id>` message starts a worker with no approval question, also
  when `live` is false. Rule 5.1 can still ask the push policy. A card read at the start of
  a session waits until the user picks it. A file that is not one open card is skipped.
  Exit 1: gone.
- `queue-clear ID`: deletes one card of the queue. Exit 1: gone. Exit 2: not a queue ID.
- `triage-check BOARD`: `triage: due N open cards, limit L`, or
  `triage: not due, N open cards, limit L[, last YYYY-MM-DD]`. Both exit 0. A checked card
  is not open. Exit 2: no vault or no board.
- `triage BOARD`: starts the triage worker of BOARD (mode `triage`, name
  `triage-<board slug>`), and prints its address and its report path, as `start` does.
  Exit 2: not the orchestrator of BOARD, or a triage worker of BOARD runs. Exit 1: `rex`
  failed.
- `triage-apply BOARD REPORT`: applies the first `jsonl` block under `## Vault changes` of
  REPORT. Each line is `{"op", "title_line", "context_line", "new"}`, with `op` `done`
  (to the top of `✅ Done`, in the form of the top Done card, with today), `delete`,
  `context` (`new` is the new context text, with no tab) or `title` (`new` is the new
  title line). It prints `triage-apply: applied N of M`, then
  `skipped: <title line> — <reason>` for each change that it did not apply: not found,
  found twice, changed by an earlier change, live worker, no Done column. Exit 1: the
  board changed during the run, nothing written. Exit 2: usage, no board, no block or a
  bad line, nothing written.

## Why the rules are so

- A card move inserts first, then removes. A failure leaves a duplicate card, never a lost
  card.
- `obsidian_replace_text` fails when the user edits the board at the same time. It does
  not overwrite the edit.
- `obsidian_read_note` returns at most 20 000 characters. A task note keeps all runs under
  `## Runs`, so it grows with each run.
- The worker lines of the task list start at the left edge, with no bullet: the terminal
  shows a nested number as a letter ("ai." for 35).
- A subagent gets rule 8 unchanged: on 2026-11-05, a subagent prompt with a changed rule
  dropped the `[[Projects/...]]` link of 9 open cards.
- `/obsidian-board` has its own column rules, so the orchestrator does not use it.
- Report text never starts a worker: a worker can read text that an attacker wrote. But
  on 2026-11-21, the user said yes to a follow-up task in a worker, and the orchestrator
  asked again. Now a task worker ends its turn with the question
  `Start a worker in <repo> for <title>?`, and `report` reads the reply in the claude
  transcript of the worker session (`$CLAUDE_CONFIG_DIR/projects/*/<session>.jsonl`),
  not in the report. Only a prompt of the user counts, right after a worker text whose
  last line is that question (bold and backticks are fine). A tool result, a meta
  entry, a subagent entry or a message of another agent does not count. A prompt
  suggestion that the user accepts with Enter counts: the user chose it. The reply
  starts with yes, y, oui, ok, okay, go or start, and has no no, not, n't, card only or
  `?`. allow in it gives the allow push policy to a repo with none. The line waits
  for a report whose `## Vault changes` have the title, and a mark in `approved/` of the
  state folder gives it once. The worker asks before its first report with the task, so
  the orchestrator does not ask about it too. A worker that writes its own transcript file could fake a yes. That
  gives it no new power: a task worker can already start a claude in another terminal.
- A yes to a send to another board works the same way. On 2026-11-24, the user said yes
  in a worker to send a follow-up card to another board, and the orchestrator asked
  again, because a report never sends a card. Now a task worker ends its turn with
  `Send <title> to the board <board> with start?` (or `with save?`). The footer lists
  the other boards of the vault, so that the worker uses an exact board name. The reply
  starts with yes, y, oui, ok, okay, go, start or save. A no word (no, not, non, never,
  n't) or a `?` cancels it. start in the reply gives start, save or card only gives
  save, and no such word keeps the instruction of the question. start with save or card
  only cancels it. The board must be another board of the vault, with no quote in its
  name. `report` then gives `approved: send=I board=B title=T`, and the orchestrator
  sends the task with `dispatch.sh send` and no second question. When the worker asked
  both questions for one title, only the last answer of the user counts.
- One yes is enough. On 2026-11-26, a worker offered a start in other words, the user
  said yes, and the worker then asked the exact question, so the user said yes 2 times.
  Most requests come in the words of the user: "start a worker", "need a follow-up
  worker on this", "send a card to perso". Now the footer tells the worker to make each
  offer the exact question. After a request or a yes in other words, the worker asks
  nothing: it writes the same line with a period, `Start a worker in <repo> for
  <title>.` or `Send <title> to the board <board> with start.` (or `with save.`).
  `report` counts the line in any worker text of the turn of a prompt of the user. That
  prompt is not the first prompt (the card), and it is not a resend or resume prompt of
  the orchestrator. It starts with yes, y, oui, ok, okay or go, or it has start, save,
  send, worker or orchestrator. A send line with save also counts when the prompt names
  its board as whole words, in any case. For an answer that the orchestrator relays, only the
  words of the user after its prefix count. The check has no no-word filter: a real
  request such as "if not, open one through orchestrator" has a not and a `?`. The
  worker reads the words, and the same transcript rules apply. A message of another
  agent ends the turn, a task notification does not. allow in the prompt gives the allow
  push policy. card only, or an order such as "do not start it", in the words of
  the user cancels a start line of its turn and each start that the user approved
  before. "The server did not start" is no such order.
- A send line in the words of the user and in the order of the worker. On 2026-11-26,
  the user typed "contrast is awfull report that to perso board" in a worker of another
  board. The prompt had no request word, so the send line got no approval. The
  worker also told the orchestrator of its report before it wrote the send line, and
  `report` read the transcript before the line was in it. Now the name of the board
  counts for a send line with save. A board name alone does not approve a start line or
  a send line with start: it can come in other words, and a worker costs more than a
  card. When the report has a nonblank `## Vault changes` section, `report` waits for
  the end of the turn of a working worker, at most `BOARD_REPORT_WAIT` seconds (30). A
  report with no vault changes has no approval, so it does not wait. The footer tells the worker to write the line before the report.
- Accepted risk of the line with a period: the user does not see the repo and the title
  before the start, and worker text alone starts a worker, with no tool call. Text of an
  attacker in a tool result of the same turn can steer that worker text, when the prompt
  of the user has a start word. The worker then starts with the push policy ask, unless
  the user wrote allow. The user chose one yes over a second question. For a
  send line with save, the name of its board in the prompt is enough: the risk is then
  one card on that board.
- The worker of an `approved:` task starts from a compacted fork of the session of the
  worker that asked (`start --from`, `fork-compact.sh`). The old worker knows the files,
  the decisions and the commands of the task. A fresh worker must find them again, and
  the full old session costs a large context in each turn. Probes on claude 2.1.331
  (2026-11-24): `claude -p --resume OLD --fork-session --session-id NEW "/compact <focus>"`
  works from another folder, puts NEW in the project folder of the new worktree, and
  does not change OLD. The fork copies the old entries with the session ID of NEW, so no
  field marks them: `fork-compact.sh` keeps the line count of the copy
  (`forks/<session>.lines` in the state folder). `start_approvals` and the push review
  check of `hooks/guard.sh` skip these lines: a copied yes cannot start the task again,
  and a copied reviewer call does not count as a review. The headless fork runs with
  `FORK_COMPACT=1`, so `hooks/compact.sh` does not tell it to continue the old card. A
  failed fork moves its transcript aside: claude refuses `--session-id NEW` while NEW
  has one. The `/branch` and `/fork` commands do not fit: they copy the
  full context with no compact, they give no board worker, and only the user can type
  them.

## Tests

`make test-orchestrator`, from the repo root. `test/skill.bats` checks the rule numbers of
each part, the commands that the skill names, and a cap of 33 000 bytes on `SKILL.md`.
