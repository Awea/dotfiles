---
name: wayfinder
description: "Plan a huge chunk of work (more than one agent session can hold) as a shared map of decision tickets in the vault, and resolve them one at a time until the way to the destination is clear, with the wayfinder skill of mattpocock/skills."
disable-model-invocation: true
---

<!-- Source: https://github.com/mattpocock/skills/blob/d65391149dbb5fe76478e76fa8d5122b2aa5a70e/skills/engineering/wayfinder/SKILL.md (MIT, Matt Pocock) -->

**Board worker stop.** Run `echo "$BOARD_ROLE"` first. When it prints `worker`
(`BOARD_ROLE=worker`), stop before any vault read or write: a board worker does not edit the
vault. Tell the user to run `/wayfinder` in a plain Claude session, and end the turn.

A loose idea has arrived, too big for one agent session, and wrapped in fog: the way from here to the **destination** isn't visible yet. Wayfinding is about finding that way, not charging at the destination. This skill charts the way as a **shared map** in the vault, then works its **decision tickets** (questions whose resolution is a decision, not slices of a build to execute) one at a time until the route is clear.

The destination varies per effort, and naming it is the first act of charting: it shapes every ticket. It might be a spec to hand off and iterate on, a decision to lock before planning starts, or a change made in place like a data-structure migration. The map is domain-agnostic: engineering work, course content, whatever fits the shape.

## Plan, don't do

Wayfinder is **planning** by default: each ticket resolves a decision, and the map is done when the way is clear, with nothing left to decide before someone goes and does the thing. The pull to just do the work is usually the signal you've reached the edge of the map and it's time to hand off. An effort can override this in its **Notes**, carrying execution into the map itself, but absent that, produce decisions, not deliverables.

## Refer by name

Every map and ticket is a vault note, so it has a **name**: its title. In everything the human reads (narration, the map's Decisions-so-far), refer to it by that name, never by a bare path or slug. A wall of paths is illegible; names read at a glance. The note path doesn't vanish: in the vault a name is its wikilink, `[[Tasks/<title>|<title>]]`, so the path rides _inside_ the name, never stands in for it.

## The Map

The map is a single note in the vault, with `wayfinder: map` in its frontmatter, the canonical artifact. Its tickets are ticket notes whose `map` field links to the map. The map has one card on the board of its project. The tickets have no card: they are decisions, not implementation work, and the board orchestrator must not start a worker on them.

The map is an **index**, not a store. It lists the decisions made and points at the tickets that hold their detail; a decision lives in exactly one place, its ticket, so the map never restates it, only gists it and links.

**Where the map, its tickets, blocking, frontier queries and the map card physically live is in [VAULT.md](VAULT.md).** Read it before the first vault read or write of a session.

### The map body

The whole map at low resolution, loaded once per session. Open tickets are **not** listed: they are open ticket notes of the map, found by query.

```markdown
## Destination

<what reaching the end of this map looks like: the spec, decision, or change this effort is finding its way to. One or two lines; every session orients to it before choosing a ticket.>

## Notes

<domain; skills every session should consult; standing preferences for this effort>

## Decisions so far

<!-- the index: one line per done ticket, enough to judge relevance, then zoom the link for the detail the ticket holds -->

- [[Tasks/<done ticket title>|<done ticket title>]]: <one-line gist of the answer>

## Not yet specified

<!-- see "Fog of war": in-scope fog you can't ticket yet; graduates as the frontier advances -->

## Out of scope

<!-- see "Out of scope": work ruled beyond the destination; dropped, never graduates -->
```

### Tickets

Each ticket is a **ticket note** of the map; its title is its identity. Its body is the question, sized to one 100K token agent session:

```markdown
## Question

<the decision or investigation this ticket resolves>
```

Each ticket carries a `wayfinder` field, one of `research`, `prototype`, `grilling`, `task` (see [Ticket Types](#ticket-types)). The map card is the only card of a map: a ticket never gets a card or a triage tag like `ready-for-agent`, because tickets are decisions, not implementation work.

A session **claims** a ticket by setting its `claimed` field, **first**, before any work, so concurrent sessions skip it. That field _is_ the claim: an open ticket with no `claimed` field is unclaimed.

Blocking uses the `blocked-by` field of the ticket note: a list of links to the tickets that block it. A ticket is **unblocked** when every ticket blocking it is done or dropped; the **frontier** is the open, unblocked, unclaimed tickets, the edge of the known.

The answer isn't part of the question; it's recorded on resolution (see [Work through the map](#work-through-the-map)). Assets created while resolving a ticket are linked from the note, not pasted in.

## Ticket Types

Every ticket is either **HITL** (human in the loop, worked _with_ a human who speaks for themselves) or **AFK**, driven by the agent alone. A HITL ticket only resolves through that live exchange; the agent never stands in for the human's side of it (a grilling agent that answers its own questions has broken this).

- **Research** (AFK): Reading documentation, third-party APIs, or local resources like knowledge bases to surface a fact a decision waits on. Resolved by a subagent with a fresh context window: it writes its findings to a `Research/` note (see [VAULT.md](VAULT.md)) that the ticket links. Use when knowledge outside the current working directory is required.
- **Prototype** (HITL): Raise the fidelity of the discussion by making a cheap, rough, concrete artifact to react to (an outline, a rough take, a stub, or UI/logic code): read `~/.claude/skills/prototype/SKILL.md` and follow it. Prototype code stays on a local `prototype/<name>` branch that never leaves this machine; the ticket links the branch and its last commit as an asset. Use when "how should it look" or "how should it behave" is the key question.
- **Grilling** (HITL): Conversation. The default case. Always read `~/.claude/skills/grilling/SKILL.md` and `~/.claude/skills/domain-modeling/SKILL.md`, and follow both.
- **Task** (HITL or AFK): Manual work that must happen before a _decision_ can be made: nothing to decide, prototype, or research, but the discussion is blocked until it's done. Signing up for a service so its API can be judged, provisioning access, moving data so its shape can be seen. This is the one type that _does_ rather than decides, and it earns its place by unblocking a decision, not by delivering the destination. The agent drives it alone where it can (AFK); otherwise it hands the human a precise checklist (HITL). Resolved when the work is done; the answer records what was done and any resulting facts (credentials location, new URLs, row counts) later tickets depend on.

## Fog of war

The map is _deliberately_ incomplete: don't chart what you can't yet see. Beyond the live tickets lies the **fog of war**: the dim view of decisions and investigations you can tell are coming but can't yet pin down, because they hang on questions still open. Resolving a ticket clears the fog ahead of it, graduating whatever's now specifiable into fresh tickets, one at a time, until the way to the destination is clear and no tickets remain.

The map's **Not yet specified** section is where that dim view is written down: the suspected question, the area to revisit later. It's the undiscovered frontier _toward_ the destination: everything here is in scope, just not sharp enough to ticket. Write as loosely or as fully as the view allows; it doubles as a signpost for collaborators reading where the effort is headed.

**Fog or ticket?** The test is whether you can state the question precisely now, _not_ whether you can answer it now.

- **Ticket when** the question is already sharp, even if it's blocked and you can't act on it yet.
- **Not yet specified when** you can't yet phrase it that sharply. Don't pre-slice the fog into ticket-sized pieces: it's coarser than a ticket, and one patch may graduate into several tickets, or none, once the frontier reaches it.

**Not yet specified** excludes what's already decided (Decisions so far), what's already a live ticket, and what's out of scope (the next section).

## Out of scope

Fog only ever gathers _toward_ the destination. The destination fixes the scope, so work beyond it is **out of scope**: it isn't fog, and it doesn't belong in **Not yet specified**. It gets its own **Out of scope** section on the map: work you've consciously ruled out of _this_ effort. Scope, not sharpness, lands it here.

Out-of-scope work never graduates (the frontier stops at the destination), so it returns only if the destination is redrawn, and then as a fresh effort, not a resumption.

Ruling something out of scope is a scoping act, not a step on the route. When a ticket that already exists turns out to sit past the destination (mis-scoped in while charting, or exposed by a resolution), **drop it** (set its status to `dropped`: a dropped ticket is unambiguously off the frontier) and leave one line in the **Out of scope** section: the gist plus why it's out of scope, linking the dropped ticket. It stays out of **Decisions so far**, which records the route actually walked; a scope boundary isn't a step on it.

## Invocation

Two modes. Either way, **never resolve more than one ticket per session**, with the exception of research tickets.

### Chart the map

User invokes with a loose idea.

1. **Name the destination.** Read `~/.claude/skills/grilling/SKILL.md` and `~/.claude/skills/domain-modeling/SKILL.md`, and follow both to pin down what this map is finding its way to: the spec, decision, or change. The destination fixes the scope, so it's settled first.
2. **Map the frontier.** Grill again, **breadth-first** this time: fan out across the whole space rather than deep on any one thread, surfacing the open decisions and the first steps takeable now. **If this surfaces no fog** (the way to the destination is already clear, the whole journey small enough for one session), you don't need a map. Stop and ask the user how they'd like to proceed.
3. **Create the map note** (`wayfinder: map`): Destination and Notes filled in, Decisions-so-far empty, the fog sketched into **Not yet specified**. Add its map card to the board (see [VAULT.md](VAULT.md)).
4. **Create the ticket notes you can specify now**, then wire the `blocked-by` links in a **second pass** (a ticket needs its final title before another ticket can link to it). Write cross-references in that pass too, with real note titles: a link to a title that does not exist makes an empty note. Wiring sorts them into the frontier and the blocked; everything you can't yet specify stays in the fog: the **Not yet specified** section.
5. **Fire the research subagents.** For each `research` ticket you just created, spin up a subagent with a fresh context window to resolve it in parallel. It writes its findings to a `Research/` note that the ticket links. Research lives in the vault, on no branch.
6. Stop: charting is one session's work; it hand-resolves nothing.

### Work through the map

User invokes with a map (its title or note path). A ticket is **optional**: without one, you pick the next decision, not the user.

1. Load the **map**: the low-res view, not every ticket body.
2. Choose the ticket. If the user named one, use it. Otherwise take the first frontier ticket in order. **Claim it**: set its `claimed` field before any work.
3. Resolve it as the type its `wayfinder` field names (see [Ticket Types](#ticket-types)). Read the field, not just the body: the body never states the type. **Zoom as needed**: read the full body of any related or done ticket on demand; read `~/.claude/skills/<name>/SKILL.md` for whichever skills the `## Notes` block names. If in doubt, read and follow the grilling and domain-modeling skill files.
4. Record the resolution: write the answer under `## Resolution` in the ticket note, set its status to `done`, **append a context pointer** to the map's Decisions-so-far, and update the context line of the map card.
5. Add newly-surfaced tickets (create-then-wire); graduate any fog the answer has made specifiable, clearing each graduated patch from **Not yet specified** so it lives only as its new ticket. If the answer reveals that a ticket (this one or another) sits beyond the destination, **rule it out of scope** rather than resolving it on the route. If the decision invalidates other parts of the map, update or drop those tickets.
6. When no ticket with status `open` or `in-progress` and nothing in **Not yet specified** remain, the map is clear. Set the status of the map note to `done`, move the map card to Done, and tell the user that the map is clear. Name no next skill: the user picks the next step.

The user may run unblocked tickets in parallel, so expect other sessions to be editing the vault concurrently.
