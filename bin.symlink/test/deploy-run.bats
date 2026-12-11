#!/usr/bin/env bats
# Tests of deploy-run. Each confirm goes through pty-run.py, which gives the run a
# terminal of its own: no test reads the real terminal of the user.
# Run: bats bin.symlink/test/

bats_require_minimum_version 1.5.0

setup() {
  DR="$BATS_TEST_DIRNAME/../deploy-run"
  PTY="$BATS_TEST_DIRNAME/pty-run.py"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  printf '[user]\n\tname = t\n\temail = t@t\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = master\n' >"$GIT_CONFIG_GLOBAL"
  W="$BATS_TEST_TMPDIR/work"
  mkdir -p "$W"
  cd "$W" || return 1
  F="$BATS_TEST_TMPDIR/deploy.txt"
}

# steps LINE...: write each LINE to the steps file F.
steps() { printf '%s\n' "$@" >"$F"; }

# confirm ANSWER... -- ARG...: run deploy-run with the answers typed in its terminal.
confirm() {
  local -a answers=()
  while [ "$1" != -- ]; do
    answers+=(--answer "$1")
    shift
  done
  shift
  run python3 "$PTY" "${answers[@]}" -- "$DR" "$@"
}

# checkout: a bare origin and a clone $M of it, with origin/HEAD set. The tests cd to $M.
checkout() {
  O="$BATS_TEST_TMPDIR/origin.git" M="$BATS_TEST_TMPDIR/main"
  git init -q --bare "$O"
  git clone -q "$O" "$M" 2>/dev/null
  git -C "$M" commit -q --allow-empty -m one
  git -C "$M" push -q origin HEAD
  git -C "$M" remote set-head origin -a >/dev/null
  cd "$M" || return 1
}

# allow: commit and push the allow rule of deploy-run --yes in $M.
allow() {
  mkdir -p "$M/.claude"
  printf '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}\n' >"$M/.claude/settings.json"
  git -C "$M" add .claude/settings.json
  git -C "$M" commit -q -m allow
  git -C "$M" push -q origin HEAD
}

@test "shows the numbered steps and their titles" {
  steps '# Pull the merged code' 'git pull' '' 'echo two'
  confirm n -- "$F"
  [[ "$output" == *"1. Pull the merged code"* ]]
  [[ "$output" == *"   git pull"* ]]
  [[ "$output" == *"2. echo two"* ]]
}

@test "runs all steps after y, in order" {
  steps 'echo one >>out' 'echo two >>out'
  confirm y -- "$F"
  [ "$status" -eq 0 ]
  [ "$(cat out)" = $'one\ntwo' ]
  [[ "$output" == *"2 steps done"* ]]
}

@test "runs nothing after n" {
  steps 'echo one >>out'
  confirm n -- "$F"
  [ "$status" -eq 1 ]
  [ ! -e out ]
  [[ "$output" == *"nothing ran"* ]]
}

@test "runs the copy that the user confirmed" {
  steps "printf 'echo changed >>out\n' >'$F'" 'echo two >>out'
  confirm y -- "$F"
  [ "$status" -eq 0 ]
  [ "$(cat out)" = two ]
}

@test "stops at the first failure with its exit code and the restart line" {
  steps true 'exit 7' 'echo three >>out'
  confirm y -- "$F"
  [ "$status" -eq 7 ]
  [ ! -e out ]
  [[ "$output" == *"step 2 of 3 failed with exit 7"* ]]
  [[ "$output" == *"deploy-run --from 2 $F"* ]]
}

@test "--from 2 runs from step 2" {
  steps 'echo one >>out' 'echo two >>out' 'echo three >>out'
  confirm y -- --from 2 "$F"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Run steps 2 to 3?"* ]]
  [ "$(cat out)" = $'two\nthree' ]
}

@test "--from 4 of 3 steps exits 2" {
  steps true true true
  run "$DR" --from 4 "$F" </dev/null
  [ "$status" -eq 2 ]
}

@test "writes the output to FILE.log" {
  steps 'echo hello-one' 'echo hello-two'
  confirm y -- "$F"
  [ "$status" -eq 0 ]
  grep -q '^deploy-run .*: steps 1 to 2 of ' "$F.log"
  grep -q '^hello-one' "$F.log"
  grep -q '^hello-two' "$F.log"
}

@test "a step keeps its quotes, pipes and &&" {
  steps "printf '%s\n' 'a b' | tr a-z A-Z && echo ok"
  confirm y -- "$F"
  [ "$status" -eq 0 ]
  [[ "$output" == *"A B"* ]]
  [[ "$output" == *"ok"* ]]
}

@test "a CRLF file and a last line with no newline still run" {
  printf 'echo one >>out\r\necho two >>out' >"$F"
  confirm y -- "$F"
  [ "$status" -eq 0 ]
  [ "$(cat out)" = $'one\ntwo' ]
}

@test "a step reads the terminal" {
  steps "printf 'READ>'; read -r x; echo \"got \$x\""
  confirm y secret -- "$F"
  [ "$status" -eq 0 ]
  [[ "$output" == *"got secret"* ]]
}

@test "no terminal and no --yes exits 2" {
  steps 'echo one >>out'
  run python3 "$PTY" --no-tty -- "$DR" "$F"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no terminal"* ]]
  [ ! -e out ]
}

@test "a FILE with no step exits 2" {
  steps '# only a title' ''
  run "$DR" "$F" </dev/null
  [ "$status" -eq 2 ]
}

@test "--yes is refused under the ask policy" {
  checkout
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"ask"* ]]
  [ ! -e ../out ]
}

@test "--yes is refused when only the worktree settings allow it" {
  checkout
  git worktree add -q --detach "$BATS_TEST_TMPDIR/wt" origin/HEAD
  mkdir -p "$BATS_TEST_TMPDIR/wt/.claude"
  printf '{"permissions":{"allow":["Bash(deploy-run --yes *)"]}}\n' >"$BATS_TEST_TMPDIR/wt/.claude/settings.json"
  cd "$BATS_TEST_TMPDIR/wt"
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"ask"* ]]
  [ ! -e ../out ]
}

@test "--yes is refused in a dirty tree" {
  checkout
  allow
  printf 'x\n' >tracked
  git add tracked
  git commit -q -m tracked
  git push -q origin HEAD
  printf 'y\n' >tracked
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"has changes"* ]]
  [ ! -e ../out ]
}

@test "--yes is refused off origin/HEAD" {
  checkout
  allow
  git commit -q --allow-empty -m local
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"origin/HEAD"* ]]
  [ ! -e ../out ]
}

@test "--yes is refused when origin has no HEAD" {
  checkout
  allow
  git -C "$O" symbolic-ref HEAD refs/heads/none
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"origin/HEAD"* ]]
  [ ! -e ../out ]
}

@test "--yes runs at origin/HEAD under the allow policy" {
  checkout
  allow
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat ../out)" = one ]
  [[ "$output" != *"[y/N]"* ]]
}

@test "--yes is refused when a local origin/HEAD names an unmerged branch" {
  checkout
  allow
  git switch -q -c feat
  git commit -q --allow-empty -m unmerged
  git push -q origin feat
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/feat
  steps 'echo one >>../out'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"origin/HEAD"* ]]
  [ ! -e ../out ]
}

@test "--yes reads the checkout of the folder, not GIT_DIR" {
  checkout
  allow
  git init -q "$BATS_TEST_TMPDIR/ask"
  git -C "$BATS_TEST_TMPDIR/ask" commit -q --allow-empty -m ask
  cd "$BATS_TEST_TMPDIR/ask"
  steps 'echo one >>../out'
  GIT_DIR="$M/.git" GIT_WORK_TREE="$M" run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused"*"ask"* ]]
  [ ! -e ../out ]
}

@test "the restart line keeps --yes" {
  checkout
  allow
  steps true 'exit 7'
  run "$DR" --yes "$F" </dev/null
  [ "$status" -eq 7 ]
  [[ "$output" == *"deploy-run --yes --from 2 $F"* ]]
}
