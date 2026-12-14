---
name: using-superpowers
description: The Superpowers rule for skill use. The session-start hook loads it.
disable-model-invocation: true
---

A subagent or a fork with a dispatched task: skip this file and do the task.

## The rule

Before your first action on each user message, check the skill list. A reply, a clarifying question, a file read and a plan are each a first action. Invoke each skill that can apply, even at a small chance. When an invoked skill does not fit, drop it.

The urge to read, ask or act first is the signal to check the list.

Done when each skill that can apply is invoked, or you checked the list and none applies.

User instructions come first: `CLAUDE.md`, `AGENTS.md` and direct requests win over skills, and skills win over default behavior. Skip a skill workflow only when your human partner tells you to.

## After you invoke a skill

1. Announce "Using [skill] to [purpose]".
2. Follow the skill. For a checklist, make one todo per item.

## Order

- Process skills come first: they set the approach. Implementation skills then do the work.
- Before plan mode, invoke brainstorming if you did not brainstorm yet.

## Claude Code

When your human partner asks for a cheaper subagent-driven-development run, read `references/claude-code-tools.md` in the folder of this skill.

## Our rules for the superpowers skills

- Write specs and plans under `docs/`, the skill default:
  `docs/superpowers/specs/YYYY-MM-DD-<topic>-design.md` and
  `docs/superpowers/plans/YYYY-MM-DD-<feature>.md`.
- Never commit a spec or a plan. Keep them as local files. When the repo does not ignore
  them, add `**/docs/superpowers/` to `.gitignore` in a separate commit: the line
  `docs/superpowers/` matches only at the root. A hook refuses a git add or commit of a
  spec or plan.
- At the execution handoff of a plan, pick native (inline) or subagent-driven execution
  yourself. Do not ask the user which approach to use. When the user already gave an
  approach, use it. Pick subagent-driven when the tasks are mostly independent and the
  plan is long, or when a shipped mistake costs much. Else pick native. Tell the choice
  and its reason in one sentence.
- At the handoff of a spec or a plan, give the goal in one line, the calls (each choice
  that the user did not state, with its reason) and a read flag:
  "Read needed: no" or "Read needed: yes, because <trigger>". A trigger is a call that is
  hard to reverse (a data model, a public API, a migration, a delete, a money or security
  rule), a scope change, a question of the builder check, or work on production, a shared
  database or another repo. A yes to this message approves the doc. For a plan, list
  only the decisions that the spec does not hold.
- When the user approves a plan, run `~/.bin/self-compact "<focus>"` before you execute
  it. The focus gives the plan path, the spec path, the execution choice and the
  decisions of the user that the plan does not hold. Then end the turn with the line that
  it prints: at the end of the turn, it types a short `/compact` line that keeps the
  focus in your pane, and after the compact a line that tells you to continue. Outside
  Renux, it tells you to ask the user for the `/compact`.
- After native execution, the final whole-branch review of the `branch-review` skill
  replaces the Final Review of executing-plans. Start one `reviewer` on `base..HEAD` with
  the goal, the plan path, the Review Focus section of the plan and the `Ruling:` lines of
  the ledger. Do not pass a `model`: its file sets it. The Fable review runs only when the
  user asks for it.
