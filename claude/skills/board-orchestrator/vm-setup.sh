#!/usr/bin/env bash
# vm-setup.sh URL REPO SLUG BASE LOG [PROMPT_FROM PROMPT_TO] -- CMD...: run on a sandbox VM before the worker claude.
# It clones URL into ~/.workspace/REPO when missing, fetches origin, adds the worktree
# ~/.workspace/.worktrees/REPO/SLUG on the branch SLUG (new from origin/BASE, or the old
# one), puts the repo settings next to PROMPT_FROM in it when it has none, runs make
# worktree-setup there when the target exists, and keeps the output in LOG.
# The last line of LOG is "vm-setup: exit N". Then it runs CMD in the worktree: CMD runs
# also when a step fails, and the worker reads the log. With PROMPT_FROM and PROMPT_TO it
# first copies the prompt file, where the compact hook reads it.
set -uo pipefail
pfrom="" pto=""
if [ $# -ge 8 ] && [ "$8" = -- ]; then
  pfrom=$6 pto=$7
  set -- "${@:1:5}" -- "${@:9}"
fi
if [ $# -lt 6 ] || [ "$6" != -- ]; then
  printf 'usage: vm-setup.sh URL REPO SLUG BASE LOG [PROMPT_FROM PROMPT_TO] -- CMD...\n' >&2
  exit 2
fi
url=$1 repo=$2 slug=$3 base=$4 log=$5
shift 6
if [ -n "$pfrom" ] && [ -f "$pfrom" ]; then
  mkdir -p "$(dirname "$pto")" && cp "$pfrom" "$pto"
fi
ws="$HOME/.workspace"
rs=""
[ -z "$pfrom" ] || rs="${pfrom%.md}.settings.local.json"
dir="$ws/.worktrees/$repo/$slug"
mkdir -p "$(dirname "$log")"
free=()
[ ! -x "$HOME/.bin/when-free" ] || free=("$HOME/.bin/when-free")
steps() {
  set -e
  printf 'vm-setup: %s in %s\n' "$slug" "$dir"
  if [ ! -d "$ws/$repo/.git" ]; then
    mkdir -p "$(dirname "$ws/$repo")"
    git clone "$url" "$ws/$repo"
  fi
  git -C "$ws/$repo" fetch origin
  if [ ! -d "$dir" ]; then
    mkdir -p "$(dirname "$dir")"
    if git -C "$ws/$repo" show-ref --verify --quiet "refs/heads/$slug"; then
      git -C "$ws/$repo" worktree add "$dir" "$slug"
    else
      git -C "$ws/$repo" worktree add -b "$slug" "$dir" "origin/$base"
    fi
  fi
  # A trusted host gets the push policy of the laptop repo (dispatch.sh vm_stage).
  if [ -n "$rs" ] && [ -f "$rs" ] && [ ! -e "$dir/.claude/settings.local.json" ]; then
    mkdir -p "$dir/.claude"
    cp "$rs" "$dir/.claude/settings.local.json"
  fi
  if make -C "$dir" -n worktree-setup >/dev/null 2>&1; then
    ${free[@]+"${free[@]}"} make -C "$dir" worktree-setup
  fi
}
trap : INT
(steps) 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
printf 'vm-setup: exit %s\n' "$status" >>"$log"
printf 'vm-setup: exit %s\n' "$status"
trap - INT
cd "$dir" 2>/dev/null || cd "$HOME" || true
exec "$@"
