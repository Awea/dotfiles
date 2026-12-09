---
name: review-loop
description: Run the review loop, a Fable review, or hand a branch to the user for reviewr. Load it when the user asks for the review loop, a Fable review, or to review a branch by hand, in any words ("I want to review it", "open it in reviewr").
---

# Review loop

## Loop and Fable review

- Run the review loop only when the user asks for it. In the loop, fix the findings, then
  send the new commit range to the same reviewer with `SendMessage`. When you reject a
  finding, send the rejected findings with their reasons. Stop when the reviewer writes
  only `no findings`, or after 3 rounds. Report the open findings.
- The reviewer runs in the background, so the loop spans several turns. When the loop
  ends, hand the branch to the user (see Reviewr handoff below).
- Run the Fable review only when the user asks for it. Do not offer it: the user asks for it
  when needed. For it, start a new `reviewer` with `model: "fable"` on `base..HEAD`, and fix
  its findings.

## Reviewr handoff

- Hand a branch to the user for reviewr when the user asks to review it by hand, in any
  words: "I want to review it", "open it in reviewr", "check out the worktree for
  reviewr". Also hand it over when the review loop ends.
- Do not check out the branch and do not change your folder for it. Give reviewr the
  worktree of the branch. When no worktree holds the branch, add one with
  `git worktree add` and give its root.
- In Renux (`REX_BLOCK` set), run `~/.config/rex/bin/reviewr-target <worktree root>`.
  Give no base: reviewr always shows all the changes of the branch of that worktree. Then
  tell the user to press ctrl+b d on your pane. Run it again for each new branch.
- Outside Renux, give the worktree root and the short SHA of the base
  (`git rev-parse --short <base>`). In reviewr, the user presses `b` for the branch scope,
  then presses `B`, types the short SHA of the base commit and picks the row it adds. A
  branch name such as `master` resolves to `origin/master`, so it also shows the unpushed
  commits.
- Then ask the user to send the comments from reviewr.
