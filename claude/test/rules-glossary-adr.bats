#!/usr/bin/env bats
# Tests for the glossary and ADR rules in claude/CLAUDE.md.
# Run: bats claude/test/

rules="$BATS_TEST_DIRNAME/../CLAUDE.md"

@test "an agent reads the glossary of the repo before work" {
  grep -qF -- '- Before you plan or change a repo, read its `GLOSSARY.md` when it has one. When it has a' "$rules"
  grep -qF '`GLOSSARY-MAP.md`, read the map and the `GLOSSARY.md` of the context you work in. When' "$rules"
  grep -qF 'the context is not clear, ask. Use the glossary terms in code, docs and replies. When a' "$rules"
  grep -qF 'word of the user does not agree with the glossary, ask which meaning is correct.' "$rules"
}

@test "an agent reads the ADRs of the repo and of its context before work" {
  grep -qF -- '- Before you plan or change a repo, list its `docs/adr/` folder when it has one, and the' "$rules"
  grep -qF '`docs/adr/` folder of the context you work in. Read each ADR whose title is related to' "$rules"
  grep -qF 'the work. Do not change a decision of an ADR without the approval of the user.' "$rules"
}

@test "an agent offers an ADR after a decision, in the domain-modeling format" {
  grep -qF -- '- After a decision with the user, offer an ADR when the decision is hard to reverse, a' "$rules"
  grep -qF 'future reader can find it strange, and it is a real choice between costs. Write it' "$rules"
  grep -qF 'only after a yes, in the format of `~/.claude/skills/domain-modeling/ADR-FORMAT.md`,' "$rules"
  grep -qF 'in the `docs/adr/` folder of the context that the decision changes.' "$rules"
  [ -f "$BATS_TEST_DIRNAME/../skills/domain-modeling/ADR-FORMAT.md" ]
}

@test "an agent makes no glossary or ADR folder unasked" {
  grep -qF -- '- Do not make a `GLOSSARY.md` or a `docs/adr/` folder unasked. The user runs' "$rules"
  grep -qF '`/domain-modeling` to build the glossary.' "$rules"
  run grep -qF 'only to have one' "$rules"
  [ "$status" -eq 1 ]
}
