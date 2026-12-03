# Board orchestrator: words of the user for a worker

This part of the board-orchestrator skill tells how you send words of the user to a
worker, and how you close workers on a word of the user. All the rules of `SKILL.md`
apply here.

## Words for a worker

Send words to a worker only when the user names that worker ("tell the worker of <card>
...", "answer <card>: ..."), or the card, the PR or the branch of one live worker. Else
start a new worker, with no question. When two or more fit, ask which one.

1. Write the exact words of the user to a new scratchpad file.
2. Run `dispatch.sh answer <address> <file>`.
3. On `answer: queued for <short>.`, tell the user "Sent to the worker.".
4. On `answer: queued for <short>:` and a reason, the worker is busy. Tell the user
   "Queued: the worker gets it when it is idle.". Do not send it again.
5. When the line says `blocked`, add "The worker waits for a permission in its pane:
   <address>.". On exit 1, also give the worker address.

Never answer a worker question yourself.

## Close on a word of the user

The user writes "close done", "close <card>" or "close 01a1ef15" in this conversation.

- For "close done", run `workers BOARD`. Take each worker with `status` idle or done and
  a `first_line` that starts with `RESULT: DONE`.
- For the other two, take that worker. Ask the user when you are not sure which.
- Skip a VM worker when `vm-push` did not print the PR and the user did not answer its
  sign question (`vm.md`).

Run `dispatch.sh close <address>` for each, then the close record (rule 6). Tell the
user "Closed: <card titles>.", or "No done worker.". On exit 1 with "words of the user
wait", tell the user, and close that worker later.

## The chain

The user asks for a chain (cards one at a time), asks to stop it, or asks about it: read
`~/.claude/skills/board-orchestrator/chain.md` and follow it.
