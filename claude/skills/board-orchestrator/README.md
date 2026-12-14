# board-orchestrator

The `/board-orchestrator <board>` skill runs one Kanban board of the vault. It dispatches
worker claudes for the cards and records their reports on the board. This README is for a
human. The agent reads `SKILL.md`, and the other parts (`start.md`, `shorten.md`,
`boards.md`, `triage.md`, `view.md`, `vm.md`, `cards.md`, `words.md`, `auto.md` and
`changes.md`) when `SKILL.md` sends it there.

## Files

| File | Use |
|---|---|
| `SKILL.md` | The rules of each turn. A compact reads it again (`hooks/compact.sh`). |
| `start.md` | Rules 1 to 4: the start of a session, the inbox, the resume of workers. |
| `shorten.md` | Rule 8: shorten the long cards. |
| `boards.md` | Send a card to the orchestrator of another board, and receive one. |
| `triage.md` | Rules T1 to T4: offer, start and record a board triage. |
| `view.md` | The board view: its pane, and the start request and answers request that it sends. The inbox read request. |
| `vm.md` | The VM workers: the host on the card, the review, the signed push, the trusted host. |
| `cards.md` | Add a card, offer follow-up work, and start a read worker for a question. |
| `words.md` | Send words of the user to a worker, and close workers on a word of the user. |
| `auto.md` | Rules 7.2, 7.3, 7.6 and 7.7: record a report of an automatic task. |
| `changes.md` | Rule 7.9 for a new task, an approved start or send, and the other vault changes. |
| `chain.md` | The chain: run approved cards one worker at a time, and start the next card when the current worker closes. |
| `worker-rules.md` | The rare rules of a worker: stacked PR, merge, CI, label, waits, deploy steps, shared job, other board, relayed close and new repo. The footer of the prompt names the case of each section, and the worker reads a section on need. The orchestrator does not read it. |
| `triage-worker.md` | The brief of a triage worker. `dispatch.sh triage` puts it in the first prompt. The orchestrator does not read it. |
| `chain.sh` | The chain functions of `dispatch.sh`: the chain files, `chain draft`, `set`, `next`, `skip`, `stop`, `show`, and the `--chain` proof of `start`. |
| `triage.sh` | The triage functions of `dispatch.sh`: the card-count check, the apply of the changes, the permissions of a triage worker. |
| `gh-get.sh` | A GET of the GitHub API for a triage or read worker: `gh api` with the method fixed and no option that writes. |
| `board-scan.sh` | Reads the board, the task notes, the project notes and the inbox. The switchboard service answers its card scans. |
| `dispatch.sh` | Starts, lists and closes the workers, and writes reports, runs and logs. |
| `lib.sh` | Shared shell functions. |
| `term.sh` | The terminal functions for Renux. `lib.sh` sources it. |
| `board.sh` | Lists the boards and the running orchestrators, and opens, stops and restarts them for the Renux popups. |
| `board-wake.sh` | `init.lua` starts it at each config load. Once for each Rex server start, it runs `dispatch.sh wake` for each board: the panes that Rex resumed with a cut turn continue, and each board view pane shows its board view again. |
| `direnv-wait.sh` | Runs in place of `direnv exec` when direnv blocks the `.envrc` of the main checkout of a worker. `direnv exec` would exit at once and close the tab. The tab shows the `direnv allow` command and waits. The worker starts when the user allows the file. The script never allows a file itself. |
| `fork-compact.sh` | Runs before the claude of a worker that `start --from` starts. It compacts a fork of the session of the worker that asked for the task, with the focus of the new task, then starts the worker on it. On a failure, a time-out (10 minutes) or a Ctrl-C, the worker starts fresh. |
| `hooks/compact.sh` | After a compact, tells the orchestrator to read `SKILL.md` again, and a worker to read its first prompt again. It also removes the `report --since-last` marks of the compacted orchestrator session, so its next reads give full summaries. |
| `hooks/logins.sh` | At the start and the resume of a task worker in a board folder, runs `board-ro check`. It shows the board logins that fail, with the fix of each, to the user and the worker. |
| `hooks/guard.sh` | Blocks a `rex` call that changes the window. A worker leaves the tabs as they are, but it can open a job tab with `rex run --focus=false` in its session. It can split a pane with `rex split`, type a line of text into a tab with `rex send` or `rex block send`, and close a tab with `rex block close`, but only with a full block ID (`-b` for split and send) of a block of its session. It cannot act on a block in the window of the orchestrator, type into or close another agent, or act on the focused block. The text of a send is a literal word: no key code (`$'\e[B'`, `$'\r'`), no Enter or tab alone, no stdin, no xargs and no variable. A key, as an answer to a prompt, is for the user, as with `rex send-key`. The guard cannot tell a line that answers a prompt (`$'1\n'`) from other lines. The guard asks Rex for the blocks of the session. To show a file to the user, it runs `~/.bin/rex-pane open PATH [LINE]`: a `rex run --split` gets that hint. For the deploy steps of the user, it runs `~/.bin/rex-pane shell DIR`. Checks that a review of the session saw each worker push: it refuses the push, or adds the reason to a push question. A squash or a rebase that keeps the changes of the branch, or a rebase that keeps the diff of each commit (also onto a local master that is ahead of origin), needs no new review. |
| `hooks/scan.awk` | The command scan of `hooks/guard.sh`, in POSIX awk: bash reads a big command too slowly. |
| `hooks/code.awk` | The code view of a command for the path rules of `hooks/guard.sh`: it drops a heredoc body that no shell reads and a quoted word with a space that no shell runs. |
| `hooks/ansi.awk` | The `$'..'` scan of `hooks/guard.sh`: it follows the quotes, the `$( )` and the comments, so that the `$` at the end of a `'..'` text, as in `grep ':0$'`, is no `$'..'` text. |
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
- `start` refuses a second worker on a card with exit 2: a live Rex worker block of the
  board has the slug of the card in its record (`start` and `resume` write it), or a task
  worker of the workers file still runs in the worktree. The Rex record finds that worker
  also when its workers line is gone.
- The worker runs in the direnv env of the main checkout. When direnv blocks its `.envrc`,
  `start` prints `dispatch: direnv blocks ...` on stderr, and the terminal runs
  `direnv-wait.sh`. The orchestrator tells the user that line.
- A worker that exits before claude writes its session file did not start: `dispatch.sh
  last` says `did not start`, and the orchestrator tells the user (rule 7.1).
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
     commits that the default branch does not have (see step 4), it stays as it is. Spec
     or plan files under a `docs/superpowers/` folder (ignored by git) keep it too.
  3. `git worktree remove` removes the worktree. The link to the push policy goes first.
  4. The branch goes only when the default branch (`origin/HEAD`, its local branch, or
     the branch of the main checkout) has all its commits, or a commit with the same
     change for each (`git cherry`), as after a rebase merge. Else it stays with no line: a
     close never deletes work. A squash-merged branch stays, and a branch with a merge commit
     or an empty commit that the default branch does not have.

  The make target stops the resources of the worktree. A shared resource of
  `~/.bin/rex-resource` (a database in the Rex session `resources`) is not in the
  worktree: after the close, `close` runs `rex-resource --sweep` and `rex-job --sweep` in
  the background. The sweep stops and closes a shared resource that only closed blocks
  used, and closes the ended jobs that no live block uses. A user timer also runs
  `rex-job --sweep` every 10 minutes, for a worker that went away with no `close`. A
  worker runs `rex-job --done <job>` after it read the end of a job: the tab closes at
  once when no other worker uses it.

  After the resource sweep, `close` runs `~/.bin/compose-sweep`, so a database that the
  resource sweep stopped goes too. A teardown often only stops the containers, and each
  compose project keeps a network: the docker address pools hold about 30 networks.
  compose-sweep reads the label `working_dir` of each compose container, and removes the
  stopped containers of each folder in `~/.workspace` that is gone. When no folder of the
  project exists, it also removes the networks of the project, as `docker compose down`
  does. A container that runs, restarts or is paused keeps its project. A container of a
  folder that exists stays, also in the same project. The volumes stay. `resume-clear`
  runs it too. Its lines go to `$STATE/sweep/compose.log`.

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
  4. `~/.bin/compose-sweep` runs as after a `close`, also for a worktree that the user
     removed by hand. It runs also with no `mem-top`.

  Each sweep also removes the worker files of `$STATE` after 30 days: a file at the top
  with the stamp of a worker start in its name (`SLUG-YYYYMMDD-HHMMSS-PID-N`: the report,
  its logs, its MCP config), and a mark in `said/`, `told/` or `read/` when its report is
  gone from the top and from `vm/`. The files of a worker in the workers file stay, so a
  resume still works. The retro files (`retro-*.md`), the live files and the other
  folders stay.

  The state and the teardown log are in `$STATE/sweep`. One sweep runs at a time.

  `close` keeps all the worktrees of a worker with no report: it ended before the end of
  its work. It does not touch a linked worktree that it did not make (a `start` in a
  linked worktree), or a worktree that another worker of the card uses. It tells each
  kept worktree and each failed branch delete on stderr. The orchestrator tells the user
  only the kept worktree lines: a merged branch that stays costs nothing.
- `dispatch.sh left [ADDRESS]` lists the work that is left for a task, read or triage worker
  before a close, and changes nothing. ADDRESS is `$REX_BLOCK` by default. It gives one line for
  each thing: `report: none`, `uncommitted: <worktree>`, `branch: <branch> of <repo>`
  or `detached: <worktree>`, for the same worktrees that `close` removes. A read or
  triage worker has no worktree: it can give only `report: none`. It exits 3 when
  something is left, else 0. The `/ok` skill (`claude/skills/ok`) runs it: the user
  types `/ok` in a worker, and the worker closes when no work is left. Else it lists the
  left things and asks "Close anyway?". An open PR with no follow-up task and a report
  with `RESULT: WAITS FOR USER` are left work. `/ok WORDS` first answers the last
  questions of the worker with WORDS, does that work, then runs the same checks. For
  the approval of a start or a send, the words of a `/ok` prompt count as a prompt of
  the user.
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
  `.mcp.json` servers, the board databases and the TzKT logins of the board. After a
  failure, it runs the check once more when the second check ends before the time-out. When
  a login still fails, the pane shows the failures, their fixes and the time of the check.
  When the work needs that login, the worker runs `board-ro check` again, because the user
  can fix a login after the start (`gpg-unlock` after a boot). It asks the user for the fix
  only when the login still fails. A triage worker does not get the hook.
- Only one orchestrator of a board runs at a time. Each start is a new session that starts
  at rule 1. The orchestrator runs on the model `ORCHESTRATOR_MODEL` of `board.sh`
  (`claude-sonnet-5-5`), with `--effort high`.
- ctrl+b F (`board.sh fresh`) restarts an orchestrator and keeps its workers: it types
  `/exit` in its pane, waits until claude exits (15 s at most), then starts a new claude
  session there. Rule 1 of the new session adopts the running workers. It acts only on a
  claude that is idle or done and shows an empty input box, the rule of the mailbox for a
  worker: it refuses a turn, a question or permission prompt, and text in the input box.
  Between the two sessions the pane is a shell. The mailbox types a message only in an
  empty Claude input box that stayed empty for 2 seconds. The full-screen Claude Code
  (`"tui": "fullscreen"`) draws on the alternate screen, so its box goes away when it
  exits, and the start command goes in within 1 second. A message that the mailbox types
  between the check and the `/exit` can be lost. Use it once a day: a long session costs
  more for each turn. ctrl+b X closes the session of the board, so its workers end too.
- `dispatch.sh start` keeps the full first prompt of a worker (the card and the footer) in
  `prompts/<session>.md` in the state folder. A compact keeps only a summary of it:
  `hooks/compact.sh` tells the worker to read that file again. An auto worker gets a Read
  rule for it. `dispatch.sh resume` names the file in its prompt. `dispatch.sh close` and
  `dispatch.sh resume-clear` remove the file with the record.
- A running claude keeps the skill and the rules of its start. `skill/<board>` in the state
  folder keeps the hashes of the skill (`SKILL.md` and its parts), of each of these files,
  and of `~/.claude/CLAUDE.md` that the orchestrator read: `board.sh` writes them at its
  start, and `hooks/compact.sh` the skill hashes at a compact. When they changed, the next
  message to the orchestrator, or the next sweep, puts one notice `<rex from="dispatch">`
  before it with the files to read again now: the switchboard takes only one `<rex>` tag
  for an orchestrator, and `SKILL.md` makes this notice the one `<rex>` text that is not
  data. The outbox lock keeps it to one notice for each change. The notice names each
  changed or new file of the skill: with only "read each part again before you use it",
  an orchestrator kept the old text of a part. A file with no file hashes (from an older
  skill) gives that text. For a laptop task or read worker, `start` keeps its footer, its mode
  and folder, and the hashes of the footer code and of `CLAUDE.md`, next to its prompt
  (`.rules`, `.args`, `.hash`). The sweep sends a live worker one notice
  `<dispatch-notice>` when they changed: not a `<rex>` tag, as the footer makes a `<rex>`
  message only information for a worker. The sweep and the messages to an orchestrator carry no
  notice while a skill file, `dispatch.sh`, `term.sh` or `CLAUDE.md` changed in the last
  `BOARD_NOTICE_SETTLE` minutes (30, a guess; 0 turns it off): a run of edits gives one
  notice after its end.
  `dispatch.sh rules` (each worker may run it) builds the footer again in the env of the
  worker, puts it in place of the old one in `prompts/<session>.md`, and prints it. An
  unknown `dispatch.sh` command tells to read `SKILL.md` again.
- The footer of a task or read worker gives the order of the sources of truth, most trusted
  first: the words of the user, the issue and the PR, the code and git after a fetch, the
  vault task note, the card. On a conflict that changes the work, the worker asks the user.
- The footer of a task or read worker also gives the risk choice rule of `CLAUDE.md`. A new
  public name, open port, secret, host or trust edge is a choice of the user. The worker
  asks it before the plan, with options. The report tells who can fake each new input.
  The worker stops and asks when a measure breaks a target number of the card. Each task
  that it proposes has one line of cost and gain.
- The footer of a task or read worker also tells the worker to ask the user before each
  new card of a DONE report. It proposes a card only for a bug that the user sees, a
  later step of the user, a read-back with a date or work in another repo, with one
  numbered option for each card. Only the cards that the user picks go under
  `## Vault changes`: the orchestrator adds each one with no question. Each other open
  item goes as `- [<project>] <text>` under `## Open items`, and the orchestrator adds it
  to the project note (`changes.md`). A step of the user that the card waits for stays a
  reason for `RESULT: WAITS FOR USER`. A report that the worker writes again leaves out
  the tasks of its earlier report, so a card that the user dropped does not come back. It
  keeps a task that the user said yes to after that report, because `report` gives the
  `approved:` line of a start or a send only for a task of the report. The DONE reports
  of 2026-11-26 to 2026-12-03 left 83 open items with no card. From 2026-12-03 to
  2026-12-11, a report added 1.04 cards with no question.
- The rare rules of a worker are in `worker-rules.md`, so the prompt stays small. The
  footer gives only the case of each section (`rules_index`), and the values of the
  card: the main checkout and the other boards. A change of the file needs no notice:
  the worker reads a section again each time its case comes.
- The stacked PR section of `worker-rules.md` is for a PR on the branch of
  another open PR. A forge does not retarget it when the base PR merges and its branch
  stays. The worker checks the base PR before each push and each report. Its report also
  has a `waits for merge` line for the base PR, so the merge check of switchboard tells
  it when the base PR merges. When the base PR merged, the worker first changes the base
  of its PR to the default branch, then rebases its commits onto the default branch.
- The deploy steps section of `worker-rules.md` gives the deploy rule. A worker writes
  all the deploy steps in one file, and `~/.bin/deploy-run <file>` runs them after one
  confirm: it shows the steps, reads y from `/dev/tty` (a pipe cannot confirm), runs the
  copy that the user saw, and stops at the first failure with a `--from` line. The
  deploy policy of the repo (`bin.symlink/lib/deploy-policy.sh`) decides who runs the
  file. `ask`, with no rule: the worker types the deploy-run line in the pane below
  (`~/.bin/rex-pane shell <repo>`), and the user presses Enter and answers y. `allow`, an
  allow rule `Bash(deploy-run --yes *)` in the repo settings: after the merge, the worker
  runs `deploy-run --yes <file>` itself. deploy-run accepts `--yes` only when the main
  checkout (not a worktree) has the allow policy, and in a clean checkout at
  `origin/HEAD`. `deny`, a deny rule `Bash(deploy-run*)`: the worker gives the steps in the
  report. Who can fake `allow`: a write to the
  `.claude/settings.json` or `.claude/settings.local.json` of the main checkout, for
  example a merged commit or an edit of the local file. A fake lets a worker run any
  command on production. The check covers only the folder of the call: `--yes` trusts
  each command of the file, also one that acts on another repo or host. A read-only check is no deploy
  step: the worker runs it itself. For the prod logs, a repo gives a read-only wrapper
  with a command allowlist, an allow rule for it and an ask rule on the edit of the
  wrapper, as `scripts/ssh-ro` of server-playbooks does.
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
  permissions: the default mode of the user, the `gh` view and list calls, `gh pr diff`,
  `gh pr checks`, `gh-get.sh` and the git reads allowed, and the push, the forge writes,
  the merge, `gh api`, `ssh`, `mosh` and each edit of the vault and the repos denied.
  `gh-get.sh PATH` is the GET of `gh api`: it fixes the method and refuses each other
  option, because an allow rule cannot keep `gh api` from a write. The board resources come by the board
  name: the deny rules of `settings.json`, and the read rules of `settings.read.json`.
  That optional file has the same form as `settings.json`, with only rules that read,
  for example `Bash(board-ro *)` and `mcp__appsignal__get_*`. The worker gets its allow
  rules with no `Edit`, `Write` or `NotebookEdit` rule, and its deny rules. Its MCP
  servers are the forge servers of `mcp.json` and the servers that a read rule names.
  With no `settings.read.json`, the worker gets the `board-ro` allow rules of
  `settings.json`: `board-ro` reads with read-only roles. With no such rule, or with a
  `settings.read.json` that is not valid, `board-ro` is denied. In both cases only the
  forge servers come. When the worker gets no `board-ro` because no file and no rule
  exist, the start prints a warning, and the read prompt tells the worker that `board-ro`
  is off and that the report gives the live data it could not read. `board-ro notebook`
  is always denied. The vault is in no board folder, so the
  settings env gives `BOARD_RESOURCES_BOARD=<board>`: `board-ro` uses that board. A deny
  rule wins over an allow rule. When a board settings file makes the settings invalid,
  the start stops.
- Decision: the worker shows the decision list, and the user decides in the worker. The
  report has the approved changes in a `jsonl` block under `## Vault changes`.
- Apply: the orchestrator asks once, then runs `dispatch.sh triage-apply`. The script
  finds each card by its exact title and context lines, in an open column, so a line
  number that moved does no harm. It writes the board once, and only when the board file
  did not change during the run.

## Chain

A chain runs an ordered list of cards that the user approved, one worker at a time. The
next card starts when the worker of the current card closes or exits. More than one chain
can run on a board at the same time.

- State: `chain/<board slug>.<id>.tsv` in the state folder, one line for each card:
  `STATE<TAB>TITLE<TAB>SESSION`, with STATE `wait`, `next`, `started` or `skipped`. The
  id is the id of the draft. `chain/<board slug>.<id>.policy` keeps the push policy of
  the approval. A file with no id, `chain/<board slug>.tsv`, is the chain with id 0. The
  files stay after a compact or a restart. `hooks/guard.sh` refuses a worker write to
  the `chain/` folder.
- More chains: `next`, `skip`, `stop` and `show` take the id of a chain. `skip` and
  `stop` need it when more than one chain runs. `next` and `show` with no id work on
  each chain. A card can be in one running chain only: `draft` and `set` refuse a card
  that is a `wait` or `next` card of a running chain. `draft` also refuses a card that
  `start` refuses, with its name and with `chain` in its tag: a name whose slug is the
  name of an orchestrator or of the service. A started worker belongs to the chain whose
  `next` card it took.
- Approval: `chain draft` copies the list of the orchestrator into the protected folder,
  with an id of its content (`cksum`). It writes the start question to
  `chain/<board slug>.draft.question`: the count, the id and one `- TITLE` line for each
  card, so the board view shows the cards. The orchestrator asks it with `question`.
  `chain set --answer K` checks the pick of the user (`answer_take`, kind `chain`): the
  question must name the count, the id and each card. Then it makes the draft the chain.
  `allow` in the pick gives the allow push policy to each start of the chain.
- Next: `close` prints `chain: run dispatch.sh chain next BOARD` on stderr when it
  closes the current chain worker, with the id of the chain when more than one chain
  runs. `chain next` waits while a worker record of the
  started card is there (live or resumable, by session: a resume keeps it). Else it
  runs `board-scan.sh due` with `BOARD_SCAN_CHAIN=off` and takes the first due card in
  chain order. It skips the cards before it (done, gone, not due, waiting or with a
  worker), and prints a `start` line. With no card left, the chain ends (`.done.tsv`).
- Start: `start ... --chain` starts only a `next` card of a chain, once. A refused start
  names the `next` card of each chain. A failed start keeps it
  `next`: the orchestrator asks the user to skip it (`chain skip`) or to start it again.
- See: the `Chain` section of `board-scan.sh start`, the last lines of `quiet` and
  `chain show`. `board-scan.sh start` and `due` leave the `wait` and `next` cards out of
  the due lists, so the user does not start them next to the chain worker.
- Stop: `chain stop` moves the file to `.<time>.stopped.tsv`. The current worker runs on.
- Trust: who can fake a chain? A process that writes the `chain/` folder (not a worker:
  `guard.sh`), or an orchestrator that puts other titles in its list before the draft
  (the question names each card and the id, so a new draft after the question needs a
  new question). A fake starts workers on
  the due cards of this board only, one at a time for each chain.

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
  restart of the orchestrator does not change where the reports go. A report with the
  same summary as at its last tell (the first line, `## Result`, `## Vault changes` and
  the `REFUSED:` lines, which `report` prints) does not go again: `tell` prints a line
  and sends nothing (the `told/` folder of the state folder keeps the last summary). An
  unchanged report still goes when a yes of the user in the worker waits for it.
- The switchboard service sends `<rex from="switchboard">inbox read _inbox/NAME.md</rex>`
  to the orchestrator of the board of a new note: the board that its front matter names
  (`board: shop`), else perso. The orchestrator makes an `Answer:` card and
  runs `dispatch.sh inbox-read`. The inbox worker closes when the user acts on the note
  (view.md, "Inbox read request"), or when the user closes it in words. When its
  `Answer:` card goes to Done (a done report or the close), the orchestrator deletes the
  note with `inbox-clear`. A skip that the
  user types in the orchestrator also deletes it. The orchestrator tells the user about each
  `not delivered to` and `delivered to` line.
- Only one computer reads the phone inbox: the vault syncs to each computer. On a computer
  with the file `~/.config/board-orchestrator/no-inbox` (home.nix writes it on macOS),
  `board-scan.sh inbox` lists no message, `inbox-read` and `inbox-clear` exit 2, the
  orchestrator drops each inbox read request, and a worker report writes no Signal
  reply. The board view of that computer still shows the count of the phone notes.
- A worker can ask another worker of its board. `dispatch.sh peers` gives one line
  `SLUG<tab>MODE<tab>CWD` for each other live worker of the board, one time for each
  slug. `dispatch.sh ask SLUG TEXT` puts the question for the name `BOARD:SLUG` in the
  outbox of the board. The orchestrator gets no copy: a copy cost it a turn. The tag of
  the question has the slug of the asker. When the worker of SLUG does not run, the
  question waits and `ask` tells it. Each worker gets the allow rules of the two commands
  and a footer line about them.
- A worker can ask for a timer: `dispatch.sh timer SECONDS TEXT` (1 to 86400 s) puts
  `timer of SECONDS s ended: TEXT` for its own name in the outbox, with a `due` time. The
  switchboard mailbox keeps the line until that time, then sends it as any message. The
  outbox holds the timer, so a restart of the service keeps it. It does not run on an
  untrusted VM: the laptop takes no message of a VM worker to itself. Each worker gets
  the allow rule and a footer line about it.
- A worker can relay a close of the user to another worker of its board: `dispatch.sh ask
  SLUG 'The user asks you to close: WORDS'`, in single quotes (a `'` in WORDS is `'\''`).
  The footer of a task, read or triage worker (`close_text`) makes this the one peer
  message that the worker acts on. The worker does the checks of `/ok` (`claude/skills/ok`,
  steps 2 to 6). When no work is left, it closes itself with its own `close` tell. Else it
  sends the left things to the sender and asks the user "Close anyway?". A "close anyway"
  goes to the pane of that worker, not through a second relay. These workers get the allow
  rules of the checks: `dispatch.sh left` in the form of `/ok` step 3, and a read of the
  `/ok` skill.
- The mailbox of the switchboard service (the `board` repo) tells the orchestrator that a
  worker has exited, because Rex does not. It sends
  `<rex>SHORT NAME exited (exit CODE). See: dispatch.sh last SHORT</rex>`. This notice
  has no `from` attribute. It sends no notice for a blocked worker: the board view shows
  it, and each notice costs the orchestrator a turn. An older switchboard also sent
  `<rex>SHORT NAME is blocked (MSG). See: dispatch.sh last SHORT</rex>`, so `SKILL.md`
  keeps a write-nothing rule for it.
- The switchboard service also tells the orchestrator when cards became due while it
  runs: at midnight, at the time `@@{HH:MM}` of a card, or after a board change that gives
  a card a due date or the mode `auto`. The notice is an entry in the memory of the
  service, with `from="switchboard"`, so no outbox line can act as it. It sends
  `<rex from="switchboard">New due cards on the board BOARD:`, then the lines of
  `board-scan.sh due BOARD TITLE...`. The orchestrator dispatches the due automatic tasks
  of the lines (rule 3) and asks the user about the due board tasks, with no
  `board-scan.sh start`. For more than 10 cards, or when `due` fails, it sends
  `<rex from="switchboard">New due cards on the board BOARD: «TITLE», «TITLE». See: board-scan.sh start BOARD</rex>`
  (10 titles at most, then `, and N more`): the orchestrator then runs
  `board-scan.sh start BOARD`.
- The service also tells the live worker of a card when a PR that the Waiting On card waits
  for is merged or closed. It sends
  `<rex from="switchboard">The PR URL is STATE. Check it, then do the next step of the card and write your report again.</rex>`
  to the worker, with no turn of the orchestrator. For a card with no live worker, it tells
  the orchestrator. It sends
  `<rex from="switchboard">Merged PRs on the board BOARD: «TITLE» URL STATE, «TITLE» URL STATE. See: board-scan.sh merged BOARD</rex>`.
  The orchestrator runs `board-scan.sh merged BOARD`, tells the live worker of the card (a
  worker that started after the check), or asks the user to move the card to Done or to
  start a worker.
- When the merge check fails, the service sends
  `<rex from="switchboard">The merge check of the board BOARD fails: WHAT: ERROR. Fix: see the token file of switchboard.</rex>`.
- The service also tells the orchestrator when the CI that a Waiting On card waits for
  (`waits for ci: <URL>`, a PR or a commit) ends. It sends
  `<rex from="switchboard">CI ended on the board BOARD: «TITLE» URL STATE, «TITLE» URL STATE. See: board-scan.sh ci BOARD</rex>`,
  with STATE green, red or none. The orchestrator runs `board-scan.sh ci BOARD`, tells the
  live worker of the card, or asks the user to start a worker. When the CI check fails,
  the service sends
  `<rex from="switchboard">The CI check of the board BOARD fails: WHAT: ERROR. Fix: see the token file of switchboard.</rex>`.
  The orchestrator tells the user the text.
- The service also tells the orchestrator when a PR that a Waiting On card waits for
  (`waits for label: <PR URL> <label>`) has the label, for example the label of a deploy
  bot. The vault file `_board-resources/deploy-label` (one line
  `BOARD HOST/OWNER/REPO LABEL` for each repo) gives a repo a deploy label: each PR URL of
  that repo on a Waiting On card of the board waits for that label, also with no clause.
  A clause of the PR wins. Each process that writes the vault can change the file: a false
  line gives only a false notice, or no notice. A line counts only when its host is
  `github.com` or a Forgejo host of forge-find, so a line alone cannot send a token to a
  new host. It sends
  `<rex from="switchboard">Labels on the board BOARD: «TITLE» URL LABEL, «TITLE» URL LABEL. See: board-scan.sh label BOARD</rex>`.
  The orchestrator runs `board-scan.sh label BOARD`, tells the live worker of the card, or
  asks the user to start a worker. Each account with write access on the repo can put a
  label, so the worker checks the live result. When the label check fails, the service
  sends
  `<rex from="switchboard">The label check of the board BOARD fails: WHAT: ERROR. Fix: see the token file of switchboard.</rex>`.
  For the errors `no label` and `not a PR URL`, the fix is
  `Fix: the waits for label line of the card.`
- The service also sends an assign notice when the assigner of a board (for example m)
  assigns a Forgejo issue or PR to the user. The vault file
  `_board-resources/forge-assign` gives the board, the host, the two logins and the repos.
  The service reads the forge itself, not with `board-scan.sh`, and sends
  `<rex from="switchboard">Assigned to you on the board BOARD: PR OWNER/REPO#N URL, issue OWNER/REPO#N URL</rex>`.
  The notice holds no forge text. The orchestrator adds a review card with
  `owner: the user` for each URL that no card has, and starts no worker on it. When the
  assign check fails, the service sends
  `<rex from="switchboard">The assign check of the board BOARD fails: WHAT: ERROR. Fix: see the token file of switchboard.</rex>`.
- The service also sends a relay notice when a card of `⏳ Waiting On` waits for an event
  and the event comes. The first kind is `waits for review: <PR URL>`: a new approval,
  change request or review comment by a login that is not the PR author. The service reads
  the forge itself, not with `board-scan.sh`, and writes the text for the worker:
  `<rex from="switchboard">Tell the workers on the board BOARD:` then one line
  `ADDRESSES «TITLE» TEXT` for each card, then `</rex>`. The orchestrator sends TEXT as it
  is to a live worker of the card, or asks the user to start one. A new kind needs no
  orchestrator rule: only the service and the Waits section of `worker-rules.md` change.
  Each account that can review the PR can wake the worker. The text tells the worker to
  change no code before the user agrees. When the review check fails, the service sends
  `<rex from="switchboard">The review check of the board BOARD fails: WHAT: ERROR. Fix: see the token file of switchboard.</rex>`.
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
- In Renux, ctrl+b B opens a board, with one key for each board. ctrl+b X stops a board,
  and ctrl+b F restarts its orchestrator with a new session. When only one board runs, X
  and F act on it at once. `board.sh running` lists the boards that run.
- In the tab of an orchestrator, ctrl+b w opens the board view of the switchboard app
  (`~/.workspace/board`) above the orchestrator pane. The view only reads. It sends two
  requests to the switchboard service over its socket. Enter and then y on a Backlog card
  send `start <card title>`, and s on the questions screen sends the answers. The service
  checks that the sender process is the board view pane of that board, and gives the
  orchestrator `<rex from="SHORT board-view">TEXT</rex>` from its memory. Its mailbox
  refuses an outbox line that claims the sender `board-view` or `switchboard`. The header
  of the view shows the count of the phone messages of the board, `N inbox`. The view has
  no action on a message: the user tells the orchestrator in words.
  `tell` and `notice` turn each `<` and `>` of their text into `‹` and `›`, so a text
  cannot close its tag and add a tag with another sender.
- The orchestrator asks each question with `dispatch.sh question`, which writes it to
  `questions-BOARD.jsonl` in the state folder. In the board view, a shows the open
  questions. The user picks the answers there, and s sends the answers request
  `answers: «N» OPTION, «N» OPTION` to the switchboard service, as a start request. The
  user types nothing. The service checks that the board view pane sent it, and delivers
  it in a `board-view` tag (switchboard ADR 0009). The orchestrator checks that each
  question N is open with option OPTION, acts on each answer and closes the question with
  `question-done`. A request can come while the orchestrator works: Claude Code then
  keeps it as a `queued_command` attachment of the transcript, not as a user entry.
  `answer_take` reads both, with the same checks: it is the same pane input, so it adds
  no trust. Only a queued prompt of human origin counts: a peer message of another Claude
  session or a task notification picks nothing. The risk that stays is the risk of a
  start request and of each answer in the chat: a worker that drives Rex with its own
  program can still send text into the prompt. The numbered lists of `start.md` are not
  recorded.
- `rex send` types raw text, and a newline submits the line. So a message with a newline
  goes to Rex as one bracketed paste, then Enter.
- The scripts call `rex` with `--autostart=false`: they never start a Rex server.
- After a Rex server restart or a reboot, Rex resumes each orchestrator and each worker in
  its pane, in the same Claude session, with the same flags (Program Resume, Rex 0.1.0
  snapshot 2671 or later). It needs the hook of `rex skill setup` and the built-in trust
  rule `claude`, which lists all the flags of `board.sh` and `dispatch.sh`. A resumed
  claude gets the env of a new terminal: the `env` key of its `--settings` gives it
  `BOARD`, `BOARD_ROLE` and the other board values, and the `claude` wrapper of
  `board-resources` loads its direnv env. A laptop worker gets its `--settings` as the
  file `prompts/SESSION.settings.json` of the state folder, not as JSON text: Rex keeps
  no resume command whose report is longer than 2048 bytes (with the base64 of each
  argument), and the JSON of a board with settings or MCP servers made it longer. Close
  removes the file. Then `board-wake.sh` runs `dispatch.sh wake`.
  A worker pane that Rex did not resume is a shell: step 1c of rule 1 resumes it with
  `dispatch.sh resume`. An orchestrator pane that Rex did not resume is a shell too:
  ctrl+b B opens the board again in it.
- To see why Rex does not resume a pane, run `rex block call -b <block>
  program_resume_records` (a worker can run it too: it only reads). The server logs only
  warnings and errors to `journalctl --user -u rex` (the drop-in of `rex.service` in
  `config/nix/home.nix`). The resume lines are INFO lines: to see them, change
  `--log-level warn` to `info` in `config/nix/home.nix` and run the home-manager switch
  (`scripts/programs/nix-home-manager`). Then run `systemctl --user daemon-reload` and
  `systemctl --user restart rex.service`. The restart ends each Rex session.
- The Rex guard in `hooks/guard.sh` blocks the `rex` calls that change the window for a
  worker. A job tab stays free: `rex run --focus=false`, with no session or the session
  of the worker, and `rex block close`. The guard checks the target of a send and a close:
  a worker cannot type into or close another agent or a block of the orchestrator window.
  A split and a send to a block of the session stay free: `rex split`,
  `rex send` and `rex block send`. A split with no `--focus=false` takes the focus. The
  guard does not read the text of a send, so a worker can type a blocked `rex` call into
  a shell tab and run it. A read stays free: `rex ls`, `rex wait`, `rex capture`,
  `--help`, `--version`, the `ls` and `inspect` of a block, a session, a window or a
  client, `rex api list` and `describe`, `rex config check`, `rex skill show` and
  `status`, `rex server logs`, `rex block call` with a read method (`format`,
  `input_mode`, `list_dir`, `modes`, `ports`, `process`, `program_status`,
  `program_resume_records`, `pwd`, `size`, `title`), `rex api call block.method` with one
  `"method"` of these, and the read methods of `rex api call`, also after the options
  of rex. The guard reads the options as rex
  does, so an option value such as `-C --help` is not a help. In zsh, a job tab can take
  an unquoted `--cwd $PWD`, but not in a shell `-c` text or an `eval`. Quote another
  variable: `--cwd "$B"`. A variable that the call sets once to a plain value (no `$`,
  quote or glob), alone at the top of the call and before any `&&`, `||`, pipe, loop or
  condition, counts as its value: for a block ID of a send or a close, a value of a job
  tab and a script path. A builtin that sets variables in the call (`read`, `export`,
  `declare`, `eval`, `unset`, `source`...) turns this off.
- `dispatch.sh tell` and `ask` take the sender from Rex, not from the env of the worker:
  they ask Rex for the block of the process (`REX_BLOCK` must be an ancestor block of it)
  and write that block in the `from` of the tag. The name in the tag comes from the state
  files, not from `BOARD_NAME`: the slug of the workers line of the block, or
  `BOARD-orchestrator`. When Rex does not show the process in `REX_BLOCK`, they fail with
  "Rex does not show this process in the block REX_BLOCK" and send nothing. A block with
  no workers line sends nothing. On a VM (`BOARD_VM=1`, and no workers file and no
  orchestrator record on the host), the laptop checks each line when it copies it, so
  these checks do not run there. A laptop worker that sets `BOARD_VM` keeps them. They
  replace each control character of the text with a space, as the mailbox of the
  switchboard refuses a line with one.
- The guard and the worker settings protect the state files at level 1: a worker that
  writes its own program still gets past. The guard refuses a part of a command that
  writes (`>`, `tee`, `sed -i`, `cp`, `mv`, `rm` and so on, also with a path before the
  name such as `/bin/rm`, and `rg --pre`) the folders `rex/`, `queue/`,
  `orchestrators/`, `approved/` and `prompts/` and the files `questions-*` and `workers`
  of the state folder, a transcript `.jsonl` or the vault `_inbox/`. It reads the path text
  after it replaces `//` and `/./`, and refuses a path word of the state folder with a
  glob, a brace or a `$( )` in a command that writes, a `cd` into the state folder, the
  inbox, the config folder, its `projects` folder, a folder of transcripts
  (`projects/P`), a session folder (`projects/P/S`) or a `subagents` folder, a call that
  runs in one of these folders and does not only read, a later `cd` with a `..`, a
  relative path of a link after a `cd` into the config folder or in a call that runs
  there, a link or a write of `xargs` and an `rg --pre` in a command that names these
  folders or a folder above them, and a variable that holds the state folder. A `cd`
  into a memory folder, `~/.claude/scratch` or the scratch folder of a session is free.
  The `cd` and the variable rules pass when each command of the call only reads
  (`scan.awk -v ro=1`): it
  is on the read list (`cat`, `grep`, `rg`, `ls`, `find`, `sed`, `awk`, `jq` and so on,
  see `ro_cmd`), it has no option that writes a file or runs a command (`sed -i`, a `w`
  in a sed script, `awk` with `system`, `|` or `>`, `find -delete` or `-exec`,
  `sort -o`, `rg --pre`), and no redirection writes a file other than `/dev/null` or a
  file descriptor. A `$( )`, a `<( )` and a shell `-c` text count too. A redirection to
  `/dev/null` or a file descriptor (`2>/dev/null`, `2>&1`) is no write for the glob rule.
  `XDG_STATE_HOME=<path>`, with a plain absolute path out of `~/.local/state`, names no
  state folder. A variable can hold the report of the worker (`<state>/<BOARD_NAME>-*.md`) when
  the command has no `dirname`, `realpath`, `${VAR%...}` or `$VAR:h`. For these path
  rules (`hooks/code.awk`), the guard drops a heredoc body that no shell reads and a
  quoted word with a space that no shell runs, such as a grep pattern or a commit
  message, also a message `"$(cat <<'EOF' .. EOF)"` with a quoted delimiter. A quoted text
  after `-c`, `eval`, `<<<`, `--run` or `--exec`, or on a line that names a shell or a
  `rex send`, stays. A path
  refusal names the text it found and the shape that passes. The guard also limits
  `dispatch.sh` to `tell`, `ask`, `peers`, `timer`, `rules`, the reads `workers`, `questions`,
  `policy` and `chain show`, and `left` (it reads the state and git, and can fetch
  origin, as a worker can do itself), and a run of `board-scan.sh` to its reads
  (`start` runs the reads of `dispatch.sh`). It refuses a `source`, `.` or shell
  run of another script of the skill (`lib.sh`, `term.sh`, `triage.sh`, or a glob or `$`
  word) in a command that names `board-orch`, and a `source` of `board-scan.sh`, which
  loads `lib.sh`. A script of a git worktree (a path in a `/.worktrees/` folder, or a
  relative path when the call runs in one and each `cd` stays in it) is a copy under
  test, not the skill: it is free. The `--settings` deny rules (`Edit`, which covers
  `Write`) cover the same files in all modes. What still gets past: a script or a
  program of the worker that writes these files, a copy or a link of `dispatch.sh` or
  `lib.sh` that the worker runs (`cp .../dispatch.sh /tmp/d.sh && /tmp/d.sh send x`), a
  path that a loop variable or a computed text builds, a command of the read list
  that writes in a way that the list does not know, a `source` of the `lib.sh` of a
  git worktree (its functions write the same state folder), a glob in a transcript or inbox path (`~/.claude/pro*/...`, `_in*/`), a `cd ~/.local/state`
  then a write to `b*/...`, a relative path of `rg --pre` or `xargs` after a `cd` or a
  `-C` in the same call, a `mkdir` of `approved/<key>`, a text typed in a pane, the
  reports of the other workers (they stay open), and a `REX_BIN` in the env of the worker
  that points to a fake `rex` script, which defeats the sender check (level 2). The pane
  answers go as a pane request, with the checks of a start request.
- The guard splits a command as the shell does. A quoted `|` or `;`, a quoted heredoc
  body, a comment and an arithmetic `$(( ))` hold no command. A `$( )`, a `` ` ``, an
  unquoted heredoc body, a shell `-c` text, `eval`, a heredoc fed to a shell and the
  command of a job tab or a split hold commands, and the guard checks them.

## Script output

### board-scan.sh

The switchboard service answers `cards`, `card`, `find`, `like`, `due` and `start` over its
socket: the card parse, the due rule and the duplicate score are in the service
(`Switchboard.Scan`). `board-scan.sh` sends the request (`switchboard_scan` of `term.sh`)
and prints the answer. The request gives `now` from `BOARD_SCAN_NOW`, else the local time.
When the service does not answer in 15 s (`BOARD_SCAN_WAIT`), these subcommands print
`board-scan: the switchboard service does not answer on SOCKET.` and exit 2: no scan runs
in bash. The orchestrator trusts the answer. Each process of the user can listen on the
socket path while the service is down. A fake answer can give a false due card (a worker
starts with no question), a false repo or a false push policy.

- `card BOARD TEXT`: one JSON line for each card in `📥 Backlog`, `📋 This Week`,
  `🔨 In Progress` and `⏳ Waiting On` whose title has TEXT (fixed text, any case). The
  keys: `column`, `line`, `checked`, `priority`, `recurring`, `date`, `time`, `due`,
  `title`, `owner`, `waits`, `links`, `context_long`, `title_line`, `context_line`, `task`,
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
- `like BOARD TITLE [SKIP]`: `ask «TITLE» (WHERE)` or `note «TITLE» (WHERE)` for the
  likely duplicate of a new card, or nothing. `ask` is a score of 0.7 or more: the
  orchestrator asks "Add the card anyway?". `note` is a lower score: it adds the card
  and ends its "I added the task" line with the likely duplicate. A card with the exact
  title SKIP is never the duplicate: the inbox steps of rule 4 skip the `Answer:` card
  of the same message. It compares the title words with the cards of the open columns
  (WHERE is the column) and the `✅ Done` cards of the last 7 days (WHERE is `Done
  YYYY-MM-DD`). It drops the `[project]` mark, the link targets, the stop words and the
  words of less than 3 characters. It cuts a final `s` (not of `ss` or `us`), then `ing`
  or `ed`, then a final `e`, so that cache, cached, caches and caching give one word.
  Each word weighs more when fewer cards of the board have it (IDF). The score is the
  weight of the shared words over the mean weight of the two titles. It gives the best
  card at 0.45 or more, with 2 or more shared words. On the live boards of 2026-12-03,
  0.45 found each duplicate of the retro, and marked 15 % (studio), 20 % (orchard) and
  44 % (perso) of the open cards: card series, and perso cards whose work a recent Done
  card did. Of the 69 questions of 2026-12-03 to 2026-12-06, the user added the card
  anyway 36 times: the title words cannot tell a duplicate from the next step of the
  same topic, at any threshold. At 0.7, 12 of the 69 stay questions.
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
  example `_inbox/2026-11-04-173424.md`), `text` (cut at 2000 characters),
  `truncated` and `board`: the board that the front matter of the note names
  (`board: NAME`, see `inbox-read`), or null. The last line is `{"inbox": N, "boards": {BOARD: [project notes]}}`: the
  projects of the cards of each board, and a project with a home board under that board
  only. On a computer with `no-inbox`, N is 0 and no message line comes.
- `rules`: the sections of the vault `_CLAUDE.md` on note frontmatter and on what not to touch.
- `start BOARD`: the start lists of rules 1 to 4 in one call, as text sections
  (`== NAME ==`, then the lines). It runs `rules`, `inbox` and the `dispatch.sh` reads
  `queue`, `triage-check`, `workers`, `resumable` and `chain show`, and sends their output
  to the switchboard service, which makes the sections. The sections: Rules, Running workers, Closed
  workers, Due automatic tasks, Due board tasks, Cards that wait, Long cards, Queue cards,
  Inbox, Triage and Other headings. A worker finds its card by the slug file `cards` of
  the state folder, else by its name as the start of one card key, also in `✅ Done`. A
  card of a running or closed worker is in no due list. A due board task line and a
  queue line end with `— likely duplicate of «TITLE» (WHERE)` when `like` finds a card
  for its title (not the card itself). A failed `dispatch.sh` read gives
  `failed: <stderr line>` in its section. The orchestrator copies the lines: on a large
  board it gives 22 KB in place of 31 KB, and one call in place of 7 and the jq of the
  model. `BOARD_SCAN_DISPATCH` sets the `dispatch.sh` to run, for the tests.
- `due BOARD TITLE...`: the `Due automatic tasks` and `Due board tasks` sections of
  `start`, with only the cards of these titles. The board tasks are numbered from 1, with
  no queue card, and with the likely duplicate marks of `start`. An empty list gives no
  section, so a title that waits, that is not due or
  that has a worker gives no line. It runs no `dispatch.sh`: it reads the `workers` file of
  the state folder, and the card of each record of the board, live or not, is in no due
  list, as in `start`. The due notice of the switchboard service gives the same lines.

- `merged BOARD`: for each `waits for merge: <PR URL>` text of a card in `⏳ Waiting On`,
  it reads the PR with `forge-find -i`. One JSON line for each PR that merged or closed:
  `{"title","url","state","addresses"}`. A failed read gives
  `{"title","url","error"}`. The last line is
  `{"board","checked","merged","failed","skipped"}`. Env: `BOARD_SCAN_FORGE_TOKENS_ONLY`
  (read only with the tokens below), `GH_TOKEN_<OWNER>`, `FORGEJO_ACCESS_TOKEN`,
  `BOARD_SCAN_FORGE_TIMEOUT` (seconds for each read, default 8) and `FORGE_FIND_BIN`
  (the `forge-find` to run, for the tests). The orchestrator runs it for the merge notice
  of the switchboard service.
- `ci BOARD`: for each `waits for ci: <URL>` text of a card in `⏳ Waiting On`, with the
  URL of a PR or of a commit (`.../commit/<full SHA>`), it reads the checks with
  `forge-checks` (with `-c SHA` for a commit). One JSON line for each URL:
  `{"title","url","sha","state","addresses"}`, with `state` green, red, running or none.
  A failed read or another URL gives `{"title","url","error"}`. The last line is
  `{"board","checked","ended","failed","skipped"}`. The env is the env of `merged`, with
  `FORGE_CHECKS_BIN` in place of `FORGE_FIND_BIN`. The orchestrator runs it for the CI
  notice of the switchboard service.
- `label BOARD`: for each `waits for label: <PR URL> <label>` text of a card in
  `⏳ Waiting On`, it reads the labels of the PR with `forge-find -i N -l`. The label is
  one word, and its case does not count. One JSON line for each PR with the label:
  `{"title","url","label","state":"labeled","addresses"}`. A failed read, another URL or
  a URL with no label word gives `{"title","url","error"}`. The last line is
  `{"board","checked","labeled","failed","skipped"}`. The env is the env of `merged`. The
  orchestrator runs it for the label notice of the switchboard service.

### dispatch.sh

- `start task|auto|read CWD NAME PROMPT_FILE [--from SESSION | --answer K | --queued ID] [--host HOST]`: prints the worker address, the report path, then
  the short ID of the address (its last 8 characters) for a link. `--host HOST` (task only) starts the worker on the sandbox VM or trusted host HOST, `--host localhost` on the laptop (see VM workers). `--from` (task only) puts `fork-compact.sh` before claude: the worker starts from a compacted fork of SESSION. Exit 2 when `report` gave no `approved:` line for a start in CWD from a yes in SESSION, or when a start already used it: the auto mode rule "Board Orchestrator Approved Start" of `claude/settings.json` relies on it. With no transcript of SESSION, the worker starts fresh.
  `--answer K` (task or read): the user picked option K of a question of the orchestrator (`question`), as a typed number or an answers line of the pane. dispatch.sh reads the prompts that the user typed in the transcript of `CLAUDE_CODE_SESSION_ID`: the last prompt after the question that picks an option of it must pick K, the option text must start with start, yes or go, and the question text must name the card (with or without its `[project]`). `--queued ID` (task only): the card that `queue-clear ID` took from the queue with start, with the same title. Each proof gives one start, and a start that stops before the worker gives it back. A start with a proof sets the push policy of the answer: allow when the user wrote allow (the option or the prompt), else ask on a repo with no policy. The auto mode rule "Board Orchestrator Checked Approval" of `claude/settings.json` relies on these checks.
  Exit 2: no worker. Exit 1: the git worktree or `rex` failed.
- `workers BOARD`: one JSON line for each running worker: `address`, `name`, `status`
  (working, blocked, idle or done), `mode`, `cwd`, `session`, `report`, `report_exists`,
  `first_line`, `report_mtime` and `waits`. The switchboard service gives the list over its
  socket (the request `workers`), with the rule of the lanes of its board view: `waits` is
  true for a blocked worker, and for an idle or done worker whose report is not
  `RESULT: DONE`, `RESULT: WAITS FOR AGENT` or `STATUS: OK`. A worker that works never
  waits: its report is old. When the service does not answer, `workers` exits 1 with one
  stderr line: it has no copy of the rule.
- `resumable BOARD`: one JSON line for each worker that started and no longer runs (a
  stop, a closed space, a reboot): `session`, `mode`, `cwd`, `name`, `report`,
  `report_exists`, `first_line` and `done`. `resume` prints the address, the report
  path and the short ID, and the old report path stays. `resume` waits until claude runs in
  the new pane (`BOARD_RESUME_WAIT`, 30 s): `resume-clear` right after would drop the
  line of a worker that still starts. On a time-out it prints the end of the pane, closes
  the pane and exits 1. A VM worker gets no wait. The resume prompt tells the worker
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
- `report [--since-last] REPORT`: the first line, the `## Result` section, the `## Vault
  changes` section, the `REFUSED:` lines, then `full report: REPORT (N lines)`. With
  `--since-last`, a report file read before gives its first line, then the lines that
  changed since that read (`-` old, `+` new) or `no change since the last read.` (the
  `read/SESSION/` folder of the state folder keeps the last summary, for each claude
  session: a new orchestrator session gets full summaries). A report with an `approved:`
  line or a say line other than `say: nothing.` still gives the full summary: the done line
  needs the link, and an approval needs its task. It exits 0. A report with no `## Result`
  gives its first 40 lines. A section over 60 lines is cut, with a `[section cut: N more
  lines]` line. The last line, `say:`, tells the orchestrator what to write to the user: a
  done line for the first `RESULT: DONE` or `STATUS: OK` of a report file (a file in the
  `said/` folder of the state folder keeps that), a waits line for each new summary of a
  `RESULT: WAITS FOR USER` report (the `said/` folder keeps the checksum of the last
  summary; with `--since-last`, a new waits summary of a report read before gives the
  changed lines and a waits line that names the change), but not for a review or triage
  worker, which asks its own question, else `say: nothing.`. Between `full report:` and
  `say:`, one line `approved: policy=P repo=R title=T` for each yes that the user typed in
  the worker of REPORT to its question `Start a worker in R for T?`, and one line
  `approved: send=I from=S board=B title=T` for each yes to its question `Send T to the
  board B with I?` (see "Why the rules are so"). After `say:`, a `RESULT: DONE` report of
  an inbox read worker removes the notes of its thread from the vault, as `inbox-clear`
  does, with one `inbox-clear: _inbox/NAME.md` line for each. A report line that starts
  with `approved:`, `offer:`, `say:`, `full report:` or `inbox-clear:` gets `> ` before
  it, so that report text cannot look like these lines or an `offer:` line of `close`.
- `init DIR`: makes the new repo of an approved task: `git init` and an empty first
  commit, so that `start` can make the worktree of the card. DIR is absolute or starts
  with `~/`, and its parent exists. It also makes the commit of a repo with no commit (a
  failed signature: the stderr text tells to run `gpg-unlock`). Exit 2: a folder with
  files, a repo with commits or with staged files, changed in no way.
- `run-add NOTE REPORT`: adds the report under `## Runs`, then `### YYYY-MM-DD`, demotes
  its headings by 3 levels, sets `updated:`, and replaces an entry of the same day. Exit
  2: usage. Exit 1: no vault or no note.
- `note-name TITLE`: prints `Tasks/<name>.md`, the path of a new task note: TITLE with no
  `[project]` part, and a space for each `#`, `/`, `\`, `[`, `]`, `|`, `^` and `:`. Exit
  2: no name is left.
- `note-add NOTE BOARD LINE TITLE`: checks that the card is still at LINE, then copies its
  context text to the task note under `## Notes`.
- `note-done NOTE`: sets `status: done`, `completed:` today and `updated:` in the
  frontmatter of the task note of a card that goes to Done. A note that is done already
  stays as it is. Exit 1: no vault, no note or no frontmatter.
- `done-backfill [--apply]`: lists each task note of a `✅ Done` card of each board whose
  status is `open`, with the date of the card, and changes nothing. `--apply` also sets
  these notes to done, with that date as `completed:`. The task note of a card is its
  first `[[Tasks/...]]` link. A note that a card of another column also links is not in
  the list.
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
  in an ask repo, so that a repo of an older `policy-set` also gets the deny.
  `policy-set CWD allow --answer K` checks the pick of the user as `start --answer` does,
  with an allow option and a question that names the repo. `policy-set CWD allow --from
  SESSION` needs an `approved:` start line in CWD with `policy=allow`, and leaves it to
  `start --from`. The comment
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
- `answer ADDRESS FILE`: puts FILE after the line "The user answers through the
  orchestrator:" in the outbox, for the worker. It prints `answer: queued for SHORT.` when
  the worker is idle or done with an empty input box, else
  `answer: queued for SHORT: REASON`. Words also wait when older words wait for the
  worker, so the order stays. Exit 1: gone, or the write fails. Exit 2: FILE missing or
  empty.
- `question BOARD FILE`: adds the question of FILE (the text, an empty line, then one
  option on each line) to `questions-BOARD.jsonl` and prints `I ask: TEXT` and the
  numbered options. The option numbers continue after the open questions, and start at 1
  when none is open. A file line is `{"op":"add","n":N,"at":ISO,"text":…,"options":[[1,"Yes"],…]}`
  or `{"op":"done","n":N,"at":ISO}`. Each add drops the questions closed more than 7
  days ago, but keeps the highest N. A text equal to the text of an open question (case
  and spaces aside) adds nothing and prints
  `question: «N» is open with the same text. Write nothing.`. Exit 2: FILE missing,
  empty or with no text.
- `question-done BOARD N`: closes question N. A closed or unknown N changes nothing.
- `questions BOARD`: one line for each open question, oldest first:
  `N<tab>AGE<tab>TEXT<tab>1. Yes | 2. No`.
- `asks BOARD`: the open questions as the orchestrator writes them, one line for each:
  `«N» AGE TEXT — 1. Yes | 2. No`, or `No open question.`.
- `quiet BOARD`: the text of a quiet turn. `Nothing for you.` alone, or with open
  questions `Nothing for you. Open questions:` and the lines of `asks`. When the last quiet
  of the same Claude session (`CLAUDE_CODE_SESSION_ID`) showed each open question, one line:
  `Nothing for you. Open questions: «1» «2», the oldest 1h.` The file
  `read/SESSION/quiet-BOARD` keeps the numbers it showed: a compact removes it.
- `close ADDRESS [wait]`: waits up to 90 seconds for the end of the turn (no limit with
  `wait`), ends the worker and prints its session ID, or an empty line. The report stays.
  Then it removes the worktrees of a task worker (see "Workers") and tells on stderr each
  worktree that it keeps and each failed branch delete. After the session ID, one line
  `offer: repo=R title=T` for each start question of a task or read worker that the user
  did not answer (see "Why the rules are so").
  Exit 1 with "no agent": not a worker. Exit 1 with "still working" or "words of the user
  wait" (a queued `answer`): it closed nothing.
- `log BOARD FILE`: adds one line to `Dev Logs/YYYY-MM-DD - BOARD (board orchestrator).md`
  and a link to it in the daily note.
- `inbox-clear FILE`: deletes the `_inbox/<name>.md` file and the phone replies of its
  thread (the notes of the marks with the slug and the report of the mark of FILE), with
  one line for each deleted note. Exit 2: another path, or a computer with `no-inbox`.
  Exit 1: no vault path, or no note to delete (the orchestrator of another board took it,
  or an add, start, move or skip removed it before the `Answer:` card went to Done).
- `inbox-read --check FILE`, `inbox-read FILE TITLE`, `inbox-read --next`: the read
  worker of a phone note, only for the board of the note. The front matter of the note
  names its board on a line `board: NAME` (a-z, 0-9, -). NAME counts only when the vault
  has `Boards/NAME.md`. No board line or an unknown board gives perso. `--check` stops
  after the checks. `FILE TITLE` writes the mark `inbox-read/NAME` in the state folder
  (line 1 the card slug of TITLE, line 2 the hash of the last Signal reply, line 3 the
  report path of the worker, line 4 the board slug: no line 4 is perso), writes the
  prompt to `prompts/inbox-NAME.md`, then runs `start read` in the vault with the name
  TITLE. A phone reply has `reply-to: NAME0` in its front matter: when the mark of NAME0
  is of the board and its report file exists, the prompt also holds that report between
  `<report>` lines, as data. Only the worker with that report writes a Signal reply.
  `--next` gives the first note of the board, in name order, that is not older than the
  gate `inbox-read/since` and has no mark. Exit 2: a note of another board, a computer
  with `no-inbox`, another path or a missing note. Exit 1: the note has a mark (for
  `--next`: no note). Exit 3: 3 inbox workers of the board work. The switchboard service
  writes the gate (epoch seconds) when it is missing.
- When a worker with a mark of its board runs `tell "report SLUG PATH"`, `tell` writes
  the `## Signal` section of the report (at most 2000 characters) to
  `_inbox/replies/NAME.md` of the vault, by a temp file and a rename. NAME is the newest
  mark with the slug, the report and the board of the worker: the switchboard service
  copies the mark of a note to each phone reply that it gives to the same worker, so the
  answer quotes the last reply. The Signal bot sends it to the phone and deletes it. The
  same section a second time gives no new file. A failure gives one stderr line, and `tell` still sends the message.
- `send BOARD start|save FILE [--answer K | --from SESSION]`: writes the card of FILE and the instruction to
  `queue/<board slug>/<id>.json` in the state folder, then sends `card <id>` to the
  orchestrator of BOARD when it runs. The card stays in the queue until that orchestrator
  adds it. Exit 2: the own board (by slug), no such board file, or FILE is not one open
  card (a title line, then only tab-indented lines, at most 2000 bytes), or the project of
  the card (`[project]` or `[project/sub]`) has another home board (`project_board`). A
  project with no note has no home board. `--answer K`:
  the check of `start --answer`, with an option that starts with the instruction and a
  question that names the card and BOARD. `--from SESSION`: an `approved: send=` line of
  `report` for SESSION, BOARD, the instruction and the title. Each proof gives one send.
  With a proof, the queue file also gets the push policy of the answer.
- `queue [ID FROM]`: the cards in the queue of the caller board. `live` is true only when
  FROM is the live orchestrator that sent the card. `live` is only information: a `start`
  card that comes as a `card <id>` message starts a worker with no approval question, also
  when `live` is false. A card read at the start of
  a session waits until the user picks it. A file that is not one open card is skipped.
  Exit 1: gone.
- `queue-clear ID`: deletes one card of the queue. For a `start` card, it keeps a mark
  with the title and the push policy for `start --queued ID`. Exit 1: gone. Exit 2: not
  a queue ID.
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

## VM workers

A board with `vm-workers: true` can start a worker on a sandbox VM (`rex -S HOST`), only
for a `start task --host HOST`. With no `--host`, or with `--host localhost`, the worker
starts on the laptop and dispatch asks no host. The orchestrator gives `--host HOST` when
the user names the host for the card, or when the title line of the card has the tag
`#host/HOST` after the bold title. When `--host HOST` cannot use HOST, a stderr line
tells why (no `vm-workers: true`, `--from`, no github.com origin, a repo that is not at
the top of `~/.workspace`, a repo in `vm-laptop-repos`, HOST is not a sandbox VM for
workers or not a Rex host, or HOST does not answer), and the worker starts on the laptop.

- The VM runs the worker, its checkout and its commits. It has no vault and no signing
  key. The prompt file carries the text of the task note.
- The laptop keeps the vault, the review and the signing. `vm-review` fetches the branch,
  starts a read-only review worker and prints `reviewed: <sha>`. `vm-push ADDRESS SHA` signs the commits, pushes the branch
  and opens the PR.
- State files in the board state folder, `vm/<slug>.reviewed`, `.signed`, `.tip`, `.pr`
  and `.review`, record the steps. They make `vm-push` safe to run again. `close` removes them.
- Trust rules: a report of a VM worker is data. Only the user's yes in the conversation
  starts `vm-push`. A VM worker gets no `approved:` line, so it starts and sends nothing.
  The orchestrator asks before each vault change that is not the own card.
- Trusted host: a host of `_board-resources/trusted-hosts` in the vault (one `HOST=HOME`
  pair a line, for example `mac=/Users/awea`), or of `BOARD_TRUSTED_HOSTS` (space
  separated pairs), which wins over the file. The file is in the vault, as it names
  private hosts and homes. A process that can write the vault (a sync of another host,
  Obsidian and its plugins, the orchestrator) can fake it. A trusted host needs no
  `vm-workers: true` and no `sandbox-` name. Its worker runs as the user with the keys:
  it gets the push policy of the laptop repo (dispatch copies its
  `.claude/settings.local.json`) and the rules of a laptop worker, with no sandbox rules.
  It pushes and opens the PR itself, so `vm-review` and `vm-push` refuse it and `report`
  prints no `vm: review` line. Its env has `BOARD_VM_TRUSTED=1`: `tell` and `ask` write
  `rex/remote-outbox-BOARD.jsonl` on that host, and the switchboard pull appends each
  line to the laptop outbox with no sender check. A process of the user on that host, or
  on the laptop through `rex -S HOST`, can fake these lines. A laptop worker that sets
  `BOARD_VM_TRUSTED` writes only to a remote outbox file of the laptop, which nothing
  reads.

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
  starts with yes, y, yeah, yep, yup, sure, oui, ouais, ok, okay, go or start, and has
  no no, not, n't, card only or `?`. allow in it gives the allow push policy to a repo
  with none. The line waits for a report whose `## Vault changes` have the title, and a
  mark in `approved/` of the state folder gives it once. The `start` file of the mark of a start keeps the session and the repo: `start --from` runs only with it, and removes it after the start. The worker asks before its first report with the task, so
  the orchestrator does not ask about it too. A worker that writes its own transcript file could fake a yes. That
  gives it no new power: a task worker can already start a claude in another terminal.
- A yes to a send to another board works the same way. On 2026-11-24, the user said yes
  in a worker to send a follow-up card to another board, and the orchestrator asked
  again, because a report never sends a card. Now a task worker ends its turn with
  `Send <title> to the board <board> with start?` (or `with save?`). The footer lists
  the other boards of the vault, so that the worker uses an exact board name. The reply
  starts with a yes word of the start question, or with save. A no word (no, not, non, never,
  n't) or a `?` cancels it. start in the reply gives start, save or card only gives
  save, and no such word keeps the instruction of the question. start with save or card
  only cancels it. The board must be another board of the vault, with no quote in its
  name. `report` then gives `approved: send=I from=S board=B title=T`, and the orchestrator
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
  the orchestrator. It starts with a yes word, it has start, save, send, worker or
  orchestrator, or it answers a start or send question and does not start with a no
  word (no, non, nope, nah, never, n). A send line with save also counts when the
  prompt names its board as whole words, in any case. For an answer that the orchestrator relays, only the
  words of the user after its prefix count. The check has no no-word filter: a real
  request such as "if not, open one through orchestrator" has a not and a `?`. The
  worker reads the words, and the same transcript rules apply. A message of another
  agent ends the turn, a task notification does not. allow in the prompt gives the allow
  push policy. card only, or an order such as "do not start it", in the words of
  the user cancels a start line or a send line with start of its turn, and each start
  that the user approved before. "The server did not start" is no such order.
- A start question with no answer becomes a question of the orchestrator. On 2026-12-07
  and 2026-12-08, a worker offered a start, or the user chose a change for a new worker,
  and the user closed the worker with no yes. The orchestrator added the card and wrote
  "Nothing for you". Now `close` of a task or read worker gives `offer: repo=R title=T`
  after the session ID, for each question `Start a worker in R for T?` of the worker
  with no yes and no no (`offer_lines`), once, when the task is in `## Vault changes` of
  its report. `close` and not `report`: `report` runs at the end of the turn that asks
  the question, before the user can answer it in the worker. A reply that starts with a no word (no, non,
  nope, nah, never, n, not), or card only or an order not to start, refuses it. Other
  words keep it open. The orchestrator then asks "start a worker in R for T?" with
  `dispatch.sh question`, so the quiet text lists it until the user answers. A worker can
  fake an offer with its own text, but an offer only asks: the start needs a pick of the
  user (`--answer`). The footer also tells the worker to ask the question for a change
  that the user wants a new worker to do. An offer for each new task of a report was
  the other choice: the reports of 2026-12-03 to 2026-12-10 had about 430 new tasks.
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
- An answer in other words to the question. On 2026-11-30, a worker asked
  `Start a worker in <repo> for <title>?`. The user stopped the first answer and typed
  "not documents.wearemd, something under awea, no borg backup, and yeah for the better
  way with random link". The worker took it as a yes and wrote the line with a period,
  but no worker started. The prompt had no yes word at its start and no request word.
  Also, Claude Code writes the stop as a user entry, `[Request interrupted by user]`,
  so the second answer did not follow the question. Now a prompt that answers a start or
  send question approves the line with a period of its turn: the worker reads the
  words, as for a request. An answer that starts with a no word (no, non, nope, nah,
  never, n) approves no line. "not" is no such word: the answer above starts with it.
  A stop of the user is no prompt: with no worker text since
  the last prompt, the next prompt answers the same question. yeah, yep, yup, sure and
  ouais are yes words too: "yeah" to the exact question gave no approval before. A
  replay of all local transcripts gave 3 new approvals: this start and 2 more starts
  that the user wanted.
- Accepted risk of the line with a period: the user does not see the repo and the title
  before the start, and worker text alone starts a worker, with no tool call. Text of an
  attacker in a tool result of the same turn can steer that worker text, when the prompt
  of the user has a start word, starts with a yes word, or answers a start or send
  question. An answer that starts with "not", for example "not this repo, the other
  one", still lets that text count. The worker then starts with the push policy ask, unless
  the user wrote allow. The user chose one yes over a second question. For a send line
  with save, the name of its board in the prompt is enough: the risk is then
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
- Each message to the orchestrator costs it a turn, also when its rule is to write
  nothing. The retro of 2026-12-03 counted 46 blocked notices (about $35), 14 copies of
  an `ask` question and 6 kept-branch lines that the orchestrator told against its rule.
  So a blocked worker gets no notice, `ask` sends no copy, and `close` prints no
  line for a kept branch.

## Tests

`make test-orchestrator`, from the repo root. `test/skill.bats` checks the rule numbers of
each part, the commands that the skill names, a cap of 33 000 bytes on `SKILL.md`, and
a ratchet cap of 24 700 bytes just above its size.
