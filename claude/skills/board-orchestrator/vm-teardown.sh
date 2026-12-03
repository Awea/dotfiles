#!/usr/bin/env bash
# vm-teardown.sh WORKTREE LOG: run on a sandbox VM when the laptop closes a worker. It removes
# the worktree WORKTREE when, after a fetch, origin/<its branch> exists (vm-push pushed signed
# copies of the commits, so no origin ref holds the VM HEAD) and the worktree has no change
# that is not committed. Else it keeps the worktree and says so. Its output goes to LOG too.
set -uo pipefail
work=${1:-}
log=${2:-/dev/null}
if [ -z "$work" ] || [ ! -d "$work" ]; then
  printf 'vm-teardown: no worktree %s.\n' "$work" >&2
  exit 2
fi
teardown() {
  if ! top=$(git -C "$work" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
    printf 'vm-teardown: %s is not a git worktree.\n' "$work"
    return 0
  fi
  top=$(dirname "$top")
  branch=$(git -C "$work" symbolic-ref -q --short HEAD 2>/dev/null) || branch=""
  GIT_TERMINAL_PROMPT=0 git -C "$work" fetch -q origin 2>/dev/null || true
  if [ -z "$branch" ] || ! git -C "$work" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null 2>&1; then
    printf 'vm-teardown: kept the worktree %s: no origin/%s branch.\n' "$work" "$branch"
    return 0
  fi
  if [ -n "$(git -C "$work" status --porcelain 2>/dev/null)" ]; then
    printf 'vm-teardown: kept the worktree %s: it has changes that are not committed.\n' "$work"
    return 0
  fi
  if git -C "$top" worktree remove "$work" 2>&1; then
    printf 'vm-teardown: removed the worktree %s.\n' "$work"
  else
    printf 'vm-teardown: kept the worktree %s: git worktree remove failed.\n' "$work"
  fi
}
mkdir -p "$(dirname "$log")" 2>/dev/null || true
teardown 2>&1 | tee -a "$log"
exit "${PIPESTATUS[0]}"
