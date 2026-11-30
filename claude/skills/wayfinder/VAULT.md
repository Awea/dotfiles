# Wayfinder in the vault

This file tells where the map, the tickets, the blocking links, the frontier and the map
card live. It replaces the "Wayfinding operations" doc of upstream. Wayfinder uses no
GitHub issue, no label and no remote branch.

Before the first vault read or write of a session:

1. Read the vault path from `$OBSIDIAN_VAULT_PATH`. When it is empty, ask the user.
2. Read `_CLAUDE.md` at the root of the vault. Its note rules apply to each note below:
   the frontmatter, the `## For future agent` preamble, the links and the dates.
3. Load the vault MCP tools of obsidian-second-brain with ToolSearch (`obsidian`):
   - `obsidian_save_note` creates a note (`title`, `content`, `type`, `tags`, `path`,
     `summary`). The `summary` becomes the `## For future agent` preamble.
     `obsidian_update_note` cannot create a note.
   - `obsidian_update_note` changes a note (`path`, `append`, `heading`, `set_fields`).
     `set_fields` replaces only the line of the key, so write each list field, for
     example `blocked-by`, in flow form on one line: `["[[Tasks/A]]", "[[Tasks/B]]"]`.
   - `obsidian_replace_text` changes a card (`path`, `old_text`, `new_text`).
4. When the MCP tools are not available, use Read, Write and Edit only on the map, ticket
   and research notes. Then edit no card: tell the user the card text to add or change.

## Map note

- Path: `Tasks/<map title>.md`. The title tells the destination as an action, for
  example "Find the way to a self-hosted board app".
- Frontmatter: `type: task`, `wayfinder: map`, `status: open`, `date`, `tags` (with
  `task` and `wayfinder`), `related-projects: ["[[Projects/<project>]]"]`,
  `ai-first: true`.
- Body: the `## For future agent` preamble, then the four sections of the map body in
  `SKILL.md`: Destination, Notes, Decisions so far, Not yet specified, Out of scope.
- When the map is clear: `status: done`.

## Ticket note

- Path: `Tasks/<ticket title>.md`. The title is the question in short form, for example
  "Decide where the board app stores its state".
- Frontmatter:
  - `type: task`, `date`, `tags` (with `task` and `wayfinder`), `ai-first: true`
  - `wayfinder: grilling`, `prototype`, `research` or `task`
  - `map: "[[Tasks/<map title>]]"`
  - `blocked-by: ["[[Tasks/<ticket title>]]", ...]`, or `[]`
  - `status: open`, `in-progress`, `done` or `dropped`
  - `claimed: <YYYY-MM-DD>`, only once a session claims it
- Body: the `## For future agent` preamble, then `## Question`. The answer goes under
  `## Resolution` on resolution, not before.
- Assets: a research ticket links its `Research/` note. A prototype ticket gives the
  local branch `prototype/<name>` and its last commit. The prototype branch stays on
  this machine.

## Research note

- Path: `Research/<YYYY-MM-DD> - <ticket title>.md`, `type: research`, with the vault
  rules for sources: each external fact has its URL and its date.
- The research subagent writes it. The subagent prompt gives the ticket question, the
  vault path, the note path and the `_CLAUDE.md` rules. The subagent writes only that
  note. Then the main session links the note from the ticket and records the resolution.

## Frontier

The tickets of a map are the notes in `Tasks/` whose `map` field links to the map. Find
them with a fixed-string grep, because `[[` is a bracket expression for a plain grep:

```bash
grep -rlF -- 'map: "[[Tasks/<map title>]]"' "$OBSIDIAN_VAULT_PATH/Tasks"
```

No result for a map that has lines in Decisions so far or Not yet specified means a bad
query, not a clear map. Check the `map:` line of a known ticket before you go on.

A ticket is on the frontier when all of these are true:

- `status: open`
- no `claimed` field
- each note in `blocked-by` has `status: done` or `status: dropped`

When a `blocked-by` link points to a note that does not exist (for example a renamed
ticket), the ticket stays blocked. Tell the user the ticket and the broken link.

The order of the frontier is the order of `date`, then the title.

## Claim

1. Read the ticket note again just before the claim.
2. When it has a `claimed` field or a status other than `open`, another session took it:
   choose another ticket.
3. Else set `claimed: <today>` and `status: in-progress` with `obsidian_update_note`
   `set_fields`, before any other work on the ticket.

## Resolve

1. Append the answer under `## Resolution` of the ticket note. Give the date and the
   facts that later tickets need.
2. Set `status: done` on the ticket.
3. Append one line to `## Decisions so far` of the map note:
   `- [[Tasks/<ticket title>|<ticket title>]]: <one-line gist of the answer>`.
4. Update the context line of the map card (see Map card).

A ticket ruled out of scope gets `status: dropped`, and one line in `## Out of scope` of
the map note, not in `## Decisions so far`.

## Map card

The map has one card on the board of its project. Its tickets have no card.

- Board: the file in `Boards/` whose `card` facts list the project in `projects`. Run
  `bash ~/.claude/skills/board-orchestrator/board-scan.sh card <board> '<map title>'`.
  The last line gives the board facts.
- Card form:
  - title line: `- [ ] 🟢 **[<project>] <map title>**`
  - context line, after one tab: `Wayfinder map: <N> open tickets, next: <ticket title>. Run /wayfinder in a plain session. [[Tasks/<map title>]] [[Projects/<project>]]`
- Charting: run `card` with the map title.
  When a card with that title exists, tell the user and add nothing.
  Else insert the card at the top of `## 📥 Backlog`. `old_text` is the heading and its
  line end, and also the blank line when `blank_after` of that column is true.
- Each session that resolves a ticket: replace the context line with the new count and the
  next frontier ticket.
- A clear map: move the card to the top of `## ✅ Done`. Copy the form of `done_top` from
  the last line of `card`: `- [x]`, a strikethrough of the title or not, and the format of
  the ` ✅ <date>` mark, with `today` as the date. When `done_top` is null, use
  `- [x]` and ` ✅ <YYYY-MM-DD>` at the end of the title line. Context line:
  `Wayfinder map clear: <N> decisions. [[Tasks/<map title>]] [[Projects/<project>]]`.

## Board edits

The board orchestrator and the user edit the board at the same time. For each card edit:

1. Just before the edit, read the card line again with `board-scan.sh card`. Use the line
   whose `title` is `[<project>] <map title>` and whose `column` is the column that you
   expect. When no line or more than one line agrees, tell the user and edit nothing
   (the charting insert has its own rule in Map card).
2. Edit with `obsidian_replace_text`. `old_text` is the exact text from that read, and it
   occurs once in the board file. On a failure, read the card again and retry once.
3. Move a card in this order, so that a failure leaves a duplicate, never a lost card:
   insert it at the top of the target column first, then remove the old lines. Use
   `blank_after` of the board facts for the blank line after the column heading.
4. Change no other card.
