# Workflow

- Use a subagent only for independent work that runs in parallel, or for a wide search
  that would put many file dumps into the main context. Do a task of a few tool calls
  inline. Each subagent starts at 20k to 30k tokens before it does any work.
  Subagent-driven execution of a plan is an exception.
- Give each subagent one task.
- When you start more than one subagent, wait until all of them finish. Do not write a
  summary of the results before that.
- Use the Explore agent for a search, not general-purpose: it starts at about half the
  tokens.
- Subagents run on Sonnet by default (`CLAUDE_CODE_SUBAGENT_MODEL`). Explore and other
  search subagents also run on Sonnet: pass no model. Never pass Opus or Fable to an
  implementation subagent, also for a fix wave, a task with design judgment or a skill
  that asks for the most capable model: the hook `implementer-model.sh` refuses it. When
  Sonnet is stuck on a task, do the task in the main agent.
- Set the subagent effort level: `high` for Explore and other search subagents, `low` for
  implementation subagents, `medium` for a `reviewer` of a small range (see Verification).
- Run the focused checks first and the full check at the end. During a task, run only the
  checks of its files: its tests, and the format and lint of the changed files. Run the
  full check (the whole test suite, `make quality` and similar) after the last task and
  before the final whole-branch review. Run it again before a push only when the code
  changed after it. An implementer never runs the full check, also when its prompt
  template asks for it: write this in each implementer prompt.
- Review with the `reviewer` agent type. Its file sets its model, tools and default effort.

# Glossary and ADRs

- Before you plan or change a repo, read its `GLOSSARY.md` when it has one. When it has a
  `GLOSSARY-MAP.md`, read the map and the `GLOSSARY.md` of the context you work in. When
  the context is not clear, ask. Use the glossary terms in code, docs and replies. When a
  word of the user does not agree with the glossary, ask which meaning is correct.
- Before you plan or change a repo, list its `docs/adr/` folder when it has one, and the
  `docs/adr/` folder of the context you work in. Read each ADR whose title is related to
  the work. Do not change a decision of an ADR without the approval of the user.
- After a decision with the user, offer an ADR when the decision is hard to reverse, a
  future reader can find it strange, and it is a real choice between costs. Write it
  only after a yes, in the format of `~/.claude/skills/domain-modeling/ADR-FORMAT.md`,
  in the `docs/adr/` folder of the context that the decision changes.
- Do not make a `GLOSSARY.md` or a `docs/adr/` folder unasked. The user runs
  `/domain-modeling` to build the glossary.

# Code comments

- Match the comments of the file: their number and their style. A file with few comments
  gets few new comments. A query gets the comment style of the other queries of the repo.
- Write a comment only for a reason that the code does not show. Do not repeat the code.
- A comment tells what the code does now. Do not name the task, the card, the review or
  the past change in it, for example "after the reorg". The commit message tells these.

# Risk choices

- A risk choice is the choice of the user. These are risk choices: a new public name (a
  DNS name, a URL), an open port, a secret, a new host, and a new trust edge. A trust
  edge is an input that a program trusts, for example a pane that answers as the user.
- Ask each risk choice before the plan, not in a side note of the design or the report.
  Give 2 or more options, with the risk and the cost of each.
- For each new input that a program trusts, tell who can fake it and what a fake can do.
  Tell it in the design and in the report.
- When a measure breaks a target number of the card, the issue or the spec, stop and ask
  the user before you continue. Give the target, the measure and the options. For example, a
  view takes 57 to 105 ms for a 5 ms target.
- When you propose a task, give it one line of cost and gain: the work, and what the user
  gets.

# Git

- Write a commit message as a subject `<scope>: <summary>`, a blank line, then a body
  that tells what changes and why. When a repo has its own commit style, use that style.
  Its `CLAUDE.md`, its contributing docs or its recent `git log` show the style. For
  example, the dotfiles put a gitmoji before `<scope>: <summary>` and write no body.
- Never add a signature to commit messages: no `Co-Authored-By` trailer and no
  generated-by line. GPG signing stays on.
- Do not test the gpg-agent cache before a commit. When a commit fails to sign, ask the
  user to run `gpg-unlock`. Never use `--no-gpg-sign`.
- Write each issue or PR reference as a full link to the forge, never as a bare number:
  `[#656](https://forge.example/owner/repo/issues/656)` or
  `[PR #659](https://forge.example/owner/repo/pulls/659)`. This applies to chat replies,
  notes, docs and PR bodies. Comments on the forge and commit messages keep a bare `#N`,
  because the forge makes the link.
- A squash puts each fix into the commit of the branch that added that code. Do not keep
  the fixes as one new commit. A squash rule in the repo `CLAUDE.md` comes first.
- Make each fix with `git commit --fixup=<commit>`. When a fix changes the code of 2
  commits, make one fixup commit for each. Then run
  `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>`. After a conflict, run
  `GIT_EDITOR=true git rebase --continue`.
- When the branch is already on the remote, push the squash with
  `git push --force-with-lease`. Never pull the old commits back.

# Verification

- When the user states a fact, for example "it is rebased", take it as true. Do not
  check it. Check it only when the user asks you to check it.
- Read the live state before you claim a cause, a fix or a state that the user did not
  state: the code, `git fetch`, the host, the issue. Memory, notes and cached refs go
  stale.
- Before you claim the state of an issue or a PR (open, closed, merged), run
  `forge-find -i <N>`. Before you claim a draft, review or CI state, for example "ready
  for review" or "waits for your merge", read the PR with the forge MCP.
- Watch each new test fail before the fix. Stash the fix or change the code to prove it.
- Run a final whole-branch review once for each branch, before its first push or merge.
  Start one `reviewer` on `base..HEAD` with the goal, and fix its findings.
  This review is the final whole-branch review of a superpowers skill. In native
  execution, run no review per task: the final review and the review before each push
  are the only reviews.
- Before each push, review the new code that no reviewer saw, for example your fixes of
  the findings of the final review. Send the commit range of that code to the same
  reviewer with `SendMessage` when it is still open. Else start a new `reviewer` on that
  range. Wait for its answer. Do this check also when the user did not ask for the review
  loop. When it gives new findings, fix them and send them once more. When it still gives
  findings, report them and ask the user before the push.
- A small range has 200 inserted and deleted lines or less, the sum of the 2 numbers of
  `git diff --shortstat <range>`. Pass `effort: "medium"` to a new `reviewer` of a small
  range. Else pass no effort: the reviewer file sets `high`.
- Push in a call of its own, with no git commit, merge, cherry-pick, revert or am in it.
- Skip the review when no new code exists since the last review: a rebase with an equal
  `git range-diff`, fixes that the reviewer checked in the loop, or fixes of the user
  comments from reviewr. Write "no new review: <reason>" in the report.
- Resume a reviewer at most 2 times with `SendMessage`. Each resume reads its whole
  context again: one reviewer grew to 330k. After 2 resumes, start a new `reviewer` on the
  new range, with the goal and the open findings.
- Load the `review-loop` skill when the user asks for the review loop, a Fable review or a
  review of a branch by hand (reviewr). Do not offer the Fable review.

# Shell

- The Bash tool runs zsh. An unquoted `$VAR` does not split into words, and an unquoted
  glob such as `--include=*.ex` fails. Quote globs. Run loops in `bash -c`.
- Keep long command output out of the context. Write an output that can be long (a test
  run, a log, a build, an API reply, a query) to a file in the scratchpad, then read it
  with `head`, `tail` or `grep`. Read the full file only when the parts do not answer.
- Write the temporary files of a command to the scratchpad, not to `/tmp`, and leave
  them there. Do not remove them with `rm` in the command. An `rm` of a path with a
  variable, or in a command that Claude Code cannot parse, makes Claude Code ask the user.
- Put a file that you show to the user (an image, an example, a draft to review) in
  `~/.cache/claude-shown/<task>/`. Never put it in `/tmp`, `$TMPDIR` or the scratchpad:
  a reboot or the OS cleanup deletes the files in these folders. A Stop hook blocks a
  reply that links a file in a temporary folder.
- Put `~/.bin/when-free` before the command of a build or a test suite. It waits until
  the CPU load, the free RAM and, on Linux, the disk let the command start, for all agents
  of all boards. Its lines in the terminal tell why it waits. A long wait is not an error:
  wait again. It runs one program: for env vars write
  `when-free env MIX_ENV=test mix test`, for a shell line `when-free bash -c '...'`. A hook
  refuses a heavy `mix` task (test, compile, dialyzer) without `when-free`.
- When when-free names `mem-top` or `io-top`, or the host or the disk is slow, run
  `~/.bin/mem-top` (RAM, swap, idle dev servers) or `~/.bin/io-top` (`io-top --watch`
  saves each IO pressure spike). Tell the user what holds the RAM or loads the disk the most.
- Each turn reads the whole context again. When you know the next reads (`grep`, `sed -n`,
  `cat`, `git show`), put them in one Bash call or in parallel calls of one turn, not in a
  turn for each read.
- Never run `pkill -f <pattern>`. The pattern is also in the command line of the Bash tool
  shell, so on Linux `pkill -f` kills that shell. List the processes with
  `pgrep -fa <pattern>` (`pgrep -fl` on macOS). Then run `kill <pid>` on the target. On
  Linux the list also shows the Bash tool shell: its command line holds `pgrep`.
- The `!` prefix of the prompt gives the command no keyboard input. Never suggest `!` for
  a command that asks for input, for example `aws configure`, a login or a password
  prompt. In Rex, type it in the pane below (`rex-workflow` skill). Outside Rex, tell the
  user to run that command in a terminal and to tell you when it is done.
- In a Rex terminal (`REX_BLOCK` set), load the `rex-workflow` skill when you start a task,
  run a slow command (a build, a test suite, a deploy), need the user to run a command or
  open a file for the user. Outside Rex, or before the skill is loaded, run a slow command
  as a background Bash call (`run_in_background`), and write its output to a file in the
  scratchpad.

# Live data

- Load the `live-data` skill before you read live data (a database, TzKT, Nomad, Loki,
  AppSignal, Aiven, a board MCP server), and before you claim or push a query or a data rule
  that works.

## Keep the results small

- To find or list issues and PRs, run `~/.bin/forge-find [-s all] [-t pulls] <words>`.
  `forge-find -i <N>` gives the state of one issue or PR. To open or edit a PR, run
  `~/.bin/forge-pr create -t <title> -F <body file>` (`-d` for a draft, not `gh pr create --draft`) or
  `~/.bin/forge-pr edit [-t <title>] [-F <body file>] <N>`. They print one line for each
  item. Do not use the search, list, create and update PR tools of the forge MCP: they
  return 8 KB to 58 KB.
- Read a full issue only when you need its body or its comments. Read the comments of a
  long issue with a `limit` of 10 or less, and read the last page first.

# Replies

- Write each file path in a reply as a link to the absolute path:
  `[docs/spec.md](file:///home/awea/repo/docs/spec.md)`. Add a line as `#L12`.
- In a reply to the user, do not show a change as a diff, a code snippet or a config
  entry, unless the user asks for it. Give the file link and tell the change in words.
  The user reads the changes in reviewr. A subagent report can quote code.
- When the user must run commands outside Rex, give all of them, in order, in one code
  block, ready to paste. Write each command to run from the root of the checkout you work
  in: in a worktree, the worktree root. For a subfolder, use a flag such as `make -C <dir>` or
  `git -C <dir>`, not `cd <dir> &&`. When the tool has no such flag, use a subshell:
  `(cd <dir> && <cmd>)`.
- When you ask for a PR or a PR body edit, show the title and the body first. Keep them
  short: the body is a list. When you ask for a push, also after a squash, list the
  commits with `git log --oneline <base>..HEAD`.
- Explain each name that the user did not use or see before. Explain it in the sentence
  where it first appears: a tool, a skill, an ADR, a code name or a term of yours. For
  example, write "the ADR (the decision note in `docs/adr/`)", not "the ADR" alone.
- When the user must pick items from a set, show the set in the same reply as a numbered
  list: its items are the answer options. Do not ask "what to leave out?" with no list.
- When a reply asks the user to choose, number only the answer options. Write the steps
  and the other lists of that reply as bullets, so that a number answer has one meaning.
  When the reply asks more than one question, continue the numbers from one question to
  the next, so that each number appears once.
