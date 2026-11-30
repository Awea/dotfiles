---
name: handoff
description: Compact the current conversation into a handoff document for another agent to pick up.
argument-hint: "What will the next session be used for?"
disable-model-invocation: true
---

<!-- Source: https://github.com/mattpocock/skills/blob/4ae2317ddb22b046e26455e4f9c9b3aaaf62212d/skills/productivity/handoff/SKILL.md (MIT, Matt Pocock), with a file name, a completion criterion and a folder that a reboot keeps -->

Write a handoff document summarising the current conversation so a fresh agent can continue the work. Save it as `handoff-<topic>-<YYYY-MM-DD>.md` in `~/.cache/claude-shown/handoff/` (make the folder first) - not the current workspace, and not a temporary folder: a reboot deletes it.

Include a "suggested skills" section in the document, naming which skills the next agent should call the Skill tool for.

Do not duplicate content already captured in other artifacts (specs, plans, ADRs, issues, commits, diffs). Reference them by path or URL instead.

Redact any sensitive information, such as API keys, passwords, or personally identifiable information.

If the user passed arguments, treat them as a description of what the next session will focus on and tailor the doc accordingly.

Done: the reply gives the full path of the file, and a fresh agent can start the next step from the file alone.
