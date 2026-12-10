---
name: branch-review
description: The steps of the final review of a branch, the review before each push, the fix commits, the squash and the push. Load it before you start a reviewer on a branch, commit a fix to a branch, squash or push.
---

# Branch review

## Review

- Run a final whole-branch review once for each branch, before its first push or merge.
  Start one `reviewer` on `base..HEAD` with the goal, and fix its findings.
  This review is the final whole-branch review of a superpowers skill.
- Before each push, review the new code that no reviewer saw, for example your fixes of
  the findings of the final review. Send the commit range of that code to the same
  reviewer with `SendMessage` when it is still open. Else start a new `reviewer` on that
  range. Wait for its answer. Do this check also when the user did not ask for the review
  loop. When it gives new findings, fix them and send them once more. When it still gives
  findings, report them and ask the user before the push.
- A small range has 200 inserted and deleted lines or less, the sum of the 2 numbers of
  `git diff --shortstat <range>`. Pass `effort: "medium"` to a new `reviewer` of a small
  range. Else pass no effort: the reviewer file sets `high`.
- Pass `model: "sonnet"` to a new `reviewer` of a small range, except to the final
  whole-branch review. Else pass no model: the reviewer file sets Opus.
- Skip the review when no new code exists since the last review: a rebase with an equal
  `git range-diff`, fixes that the reviewer checked in the loop, or fixes of the user
  comments from reviewr. Write "no new review: <reason>" in the report.
- Resume a reviewer at most 2 times with `SendMessage`. Each resume reads its whole
  context again: one reviewer grew to 330k. After 2 resumes, start a new `reviewer` on the
  new range, with the goal and the open findings.

## Fixes and push

- A squash puts each fix into the commit of the branch that added that code. Do not keep
  the fixes as one new commit. A squash rule in the repo `CLAUDE.md` comes first.
- Make each fix with `git commit --fixup=<commit>`. When a fix changes the code of 2
  commits, make one fixup commit for each. Then run
  `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>`. After a conflict, run
  `GIT_EDITOR=true git rebase --continue`.
- Push in a call of its own, with no git commit, merge, cherry-pick, revert or am in it.
- When the branch is already on the remote, push the squash with
  `git push --force-with-lease`. Never pull the old commits back.
