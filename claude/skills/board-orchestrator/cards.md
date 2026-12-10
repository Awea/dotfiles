# Board orchestrator: add a card

This part of the board-orchestrator skill tells how you add a card, offer follow-up
work and start a read worker for a question. All the rules of `SKILL.md` apply here.

## New card

A card comes from the inbox (rule 4), from follow-up work, or from the
`## Vault changes` of a report (rule 7.9).

1. Write the card: `- [ ] 🟢 **[<project>] <title>**`, then one tab-indented context
   line (rule 7): a short summary of the work ("From the inbox <file>." for an inbox
   message) and `[[Projects/<project>]]`. The title is a short action. Use the board,
   project, title and priority that the user gives. A busy project can have a subproject:
   `**[<project>/<subproject>] <title>**`, for example `[shop/checkout]`. Give one
   subproject at most. The link stays `[[Projects/<project>]]`. The switchboard pane
   filters the cards on the subproject.
2. Run `board-scan.sh home <project>`, with the project only, not the subproject. When it
   prints another board, follow "Home board" of `boards.md`: add nothing.
3. Run `card` with the title. When the card exists, tell the user and add nothing.
   Run `board-scan.sh like BOARD '<title>'`. For a card from the `## Vault changes` of
   a report, add the title of the card of that report as SKIP: a follow-up always looks
   like its source card. When it gives `ask «X» (W)` and the user
   did not type a request for this card in this conversation, ask alone "I ask: «X»
   (W) looks like the same work. Add the card anyway?", also in a "no question" path.
   No yes: add nothing. A request that the user typed here (also "worker on <X>")
   takes `ask` as `note`. An inbox message, a board view add or start, a card from
   another board and the `## Vault changes` of a report are no typed request. Else
   insert the card at the top of `## 📥 Backlog`, as in rule 7a. After `note «X» (W)`,
   end your "I added the task" line with ` — likely duplicate of «X» (W)`: the user
   removes the card when it is a duplicate.

## Follow-up work

When you offer new work for a new card (for example the next step of a done card), ask
one question: "I ask: add a card for <title> and start a worker on it, or card only?" A
yes to the work means "start it".

- Yes: add the card, tell the user "I added the task <title>.", log it (rule 7.10), and
  dispatch it with rule 5 in the same turn.
- "Card only": add the card, and start no worker.
- Any other answer, or none: add nothing.
- For a project of another board, send the card with `boards.md`: a yes is `start`,
  "card only" is `save`. Start no worker yourself.

When the words of the user ask for the work ("worker on <X>", also with a "?"), that is
the yes, with no question. Only "card only", "save" or "add" give a card only.

When 2 or more cards change one live job, add one deploy card that runs after the last
merge, not a deploy step on each card.

## Research

A question of the user that needs a read worker (**Research** in `SKILL.md`):

1. Add a card `- [ ] 🟢 **[<project>] Answer: <question>**` with "New card". With no
   project, write no `[<project>]`: the worker runs in the vault. It is a read card,
   with no rule 5.1.
2. Dispatch it at once with rule 5 and `start read`, with no question. The question of
   the user is the approval.
3. Write the exact words of the user in the prompt, and "Answer under ## Result of your
   report. Change nothing.".
4. Tell the user "I started a read worker for <title>: <address>.".
