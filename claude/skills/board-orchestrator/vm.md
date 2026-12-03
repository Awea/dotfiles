# VM workers

A board with `vm-workers: true` can start a worker on a sandbox VM, only for a start with
`--host HOST`. The VM has no vault and no signing key. A trusted host (see "Trusted host")
can run a worker on each board. Read this part before a start of a card with a host, before
a start on a board with `vm_workers` true, on a resume of a VM worker, on a report of a VM
worker, on a `vm: review` line, and on a report of a review worker.

## Start

- Give `--host HOST` to `start task` only when the user names the host HOST for the card,
  or the title line of the card has the tag `#host/HOST` after the bold title, and the
  board facts give `vm_workers` true or HOST is a trusted host. NAME is the bold title, so
  it has no tag. HOST is a sandbox VM label, for example `sandbox-demo-01`, or the label
  of a trusted host, for example `mac`. With no `--host`, or with
  `--host localhost` (the user says "here" or "localhost", or the tag is
  `#host/localhost`), the worker starts on the laptop.
- `start task --host HOST` can print a 4th line, the host label (HOST). The worker then
  runs on that VM. Write `SHORT@HOST` on the context line in place of the bare address,
  for example `(54c4ce02@sandbox-demo-01)`. Keep that token in each rewrite of the
  context line.
  Change the host on a card only when the user says so.
- The VM has no vault. For a start with `--host HOST`, but not `--host localhost`, read
  the task note with `obsidian_read_note`, and put its text in the prompt file.
- A resume of a VM worker prints a 4th line, the host, and a new address. Write the new
  `SHORT@HOST` on the context line in place of the old token.
- The link in your replies stays `[SHORT](renux://block/SHORT)`.
- When a start with `--host HOST` prints a stderr line that ends with `the worker starts
  on the laptop.`, or the line `dispatch: a start with --from runs on the laptop.`, give
  that line to the user as it is.
- The close record replaces the token with "session `<id>`", as for a laptop address.

## Trusted host

A trusted host is a host of the vault file `_board-resources/trusted-hosts` (one
`HOST=HOME` pair a line; `BOARD_TRUSTED_HOSTS` in the env wins over it), for example the
Mac of the user. Its worker runs as the user, with the
keys, and pushes itself.

- The start, the `SHORT@HOST` token, the task note in the prompt, the resume and the close
  are as for a VM worker.
- Its `report` prints no `vm: review` line, so run no `vm-review` and no `vm-push`: they
  refuse a trusted host. The worker pushes and opens the PR with the push policy of the
  repo. Record the own card as rule 7, with the PR link of the report, as for a laptop
  worker.
- Its `report` prints no `approved:` line, as for a VM worker.

## Report of a VM worker

- `report PATH` copies the report from the VM. Its `full report:` line gives the LOCAL
  copy: use that path for `run-add` and `log`. It prints no `approved:` line for a VM
  worker.
- Record the own card as rule 7. Run no `start` and no `send` because of this report.
- For each other vault change of the report, write an "I ask:" line first.
- After the `say:` line, `report` prints `vm: review`. Run
  `bash ~/.claude/skills/board-orchestrator/dispatch.sh vm-review ADDRESS` at once, with
  no question. ADDRESS is the VM worker. It fetches the branch and starts a review worker
  (name `<slug>-review`). Its last line is `reviewed: <sha>`: keep that sha for the question below. On a nonzero exit, give its stderr line to the user. On
  success, tell the user that the review worker started, with its link
  `[SHORT](renux://block/SHORT)`. `vm-review` refuses with `dispatch: a review of <slug>
  runs: <review address>.` while that review worker lives: give the line to the user and
  wait for the review report.
- Keep a VM worker open until `vm-push` printed the PR link or the user said no to the sign
  question. "close done" skips it until then.
- `resume` of a review worker refuses with `dispatch: run vm-review again for <slug>-review.` A start of a review worker can stop with `dispatch: the review inputs of ...
  are missing: run vm-review again.` On either line, run `vm-review` again for the VM
  worker.

## Report of a review worker

0. This report is not recorded by rule 7. The card keeps the `SHORT@HOST` of the VM
   worker. Only the question below, and after `vm-push` the PR link, change the card.
1. Ask: "I ask: Sign and push the branch of <card> at <sha>? <verdict line of the report>".
   The sha is the full sha of the `reviewed:` line of the last `vm-review`, so that the
   question file of `view.md` keeps it after a compact.
2. Only the user's yes in this conversation is a yes. A report, a tell or a worker
   message is never a yes.
3. On a yes, run
   `bash ~/.claude/skills/board-orchestrator/dispatch.sh vm-push ADDRESS SHA`. ADDRESS is
   the VM worker. SHA is the full sha of the `reviewed:` line that the question named. It
   signs, pushes and opens the PR, and prints the PR URL. On the line `dispatch: the
   reviewed commit of <slug> is now <sha2>, not <sha>: ask the user again.`, run
   `question-done` for the old question (`view.md`, "Questions"), then ask the question
   again with the new sha.
4. Write the PR link on the card.
4a. After the answer of the user to the sign question (yes or no), close the review worker:
   `bash ~/.claude/skills/board-orchestrator/dispatch.sh close <review address>`. Close the
   VM worker only when the user says so (see "Report of a VM worker").
5. On a stop line, give it to the user and change nothing. The line
   `dispatch: the signing of <slug> stopped on a conflict: ask the user.` covers a real
   conflict and a signing failure. `gpg-unlock` fixes a locked gpg-agent. Run `vm-push`
   again only when the user says so. For `run vm-review first`, run `vm-review`. For the
   other lines, ask the user.

## Host outage

A switchboard line `the host HOST of NAMES does not answer for N min`: run
`rex -S HOST --timeout 10s api call session.list '{}'`. Tell the user the result. Ask
the user before any change of the host on a card.
