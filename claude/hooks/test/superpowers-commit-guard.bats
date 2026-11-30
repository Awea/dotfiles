#!/usr/bin/env bats
# Tests for claude/hooks/superpowers-commit-guard.py.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../superpowers-commit-guard.py"

setup() {
  repo="$BATS_TEST_TMPDIR/repo"
  git init -q "$repo"
  git -C "$repo" config user.email test@example.com
  git -C "$repo" config user.name test
  git -C "$repo" config commit.gpgsign false
  mkdir -p "$repo/src/app/docs/superpowers/specs" "$repo/docs/superpowers/plans"
  echo one >"$repo/src/app/main.txt"
  printf 'docs/superpowers/\n' >"$repo/.gitignore"
  git -C "$repo" add .gitignore src/app/main.txt
  git -C "$repo" commit -qm init
  # A spec in a subfolder: the root pattern of .gitignore does not match it.
  echo spec >"$repo/src/app/docs/superpowers/specs/2026-11-23-probe-design.md"
  # A plan at the root: .gitignore matches it.
  echo plan >"$repo/docs/superpowers/plans/2026-11-23-probe.md"
}

# guard COMMAND [CWD]: run the hook on a Bash tool call with COMMAND, in CWD.
guard() {
  jq -cn --arg c "$1" --arg d "${2:-$repo}" \
    '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' >"$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" <"$BATS_TEST_TMPDIR/in.json"
}

refused() {
  [ "$status" -eq 2 ] || { echo "status $status, output: $output"; return 1; }
  [[ "$output" == *"superpowers spec or plan"* ]] || { echo "output: $output"; return 1; }
  [[ "$output" == *"${1:-docs/superpowers/}"* ]] || { echo "output: $output"; return 1; }
}

allowed() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ -z "$output" ]
}

@test "refuses a commit with a staged spec in a subfolder" {
  git -C "$repo" add src/app/docs/superpowers
  guard 'git commit -m "add the probe"'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses a commit with a force-added plan at the root" {
  git -C "$repo" add -f docs/superpowers/plans/2026-11-23-probe.md
  guard 'git commit -m x'
  refused docs/superpowers/plans/2026-11-23-probe.md
}

@test "allows a commit when no spec or plan is staged" {
  echo two >"$repo/src/app/main.txt"
  git -C "$repo" add src/app/main.txt
  guard 'git commit -m "change main"'
  allowed
}

@test "allows a commit that removes a spec from the repo" {
  git -C "$repo" add src/app/docs/superpowers
  git -C "$repo" commit -qm spec
  git -C "$repo" rm -q --cached src/app/docs/superpowers/specs/2026-11-23-probe-design.md
  guard 'git commit -m "remove the probe spec"'
  allowed
}

@test "refuses git add -A then commit when a subfolder spec is not ignored" {
  guard 'git add -A && git commit -m x'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "allows git add -A when .gitignore matches docs/superpowers in all folders" {
  printf '**/docs/superpowers/\n' >"$repo/.gitignore"
  guard 'git add -A && git commit -m "ignore the specs"'
  allowed
}

@test "refuses git add -f of an ignored plan" {
  guard 'git add -f docs/superpowers/plans/2026-11-23-probe.md'
  refused docs/superpowers/plans/2026-11-23-probe.md
}

@test "allows git add of another file while a spec is not ignored" {
  echo two >"$repo/src/app/main.txt"
  guard 'git add src/app/main.txt && git commit -m "change main"'
  allowed
}

@test "refuses git stage of a spec" {
  guard 'git stage src/app'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses git commit -am when a tracked spec changed" {
  git -C "$repo" add src/app/docs/superpowers
  git -C "$repo" commit -qm spec
  echo more >>"$repo/src/app/docs/superpowers/specs/2026-11-23-probe-design.md"
  guard 'git commit -am "update"'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "reads the message of a short option group as a message, not a path" {
  git -C "$repo" add src/app/docs/superpowers
  guard 'git commit -qm update'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "allows a commit of other paths while a spec is staged" {
  git -C "$repo" add src/app/docs/superpowers
  echo two >"$repo/src/app/main.txt"
  guard 'git commit -m x -- src/app/main.txt'
  allowed
}

@test "refuses a commit that names a changed spec" {
  git -C "$repo" add src/app/docs/superpowers
  git -C "$repo" commit -qm spec
  echo more >>"$repo/src/app/docs/superpowers/specs/2026-11-23-probe-design.md"
  guard 'git commit -m x src/app/docs/superpowers/specs/2026-11-23-probe-design.md'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "follows git -C from another folder" {
  guard "git -C $repo add -A" "$BATS_TEST_TMPDIR"
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "follows a cd before the add" {
  guard "cd $repo/src && git add . && git commit -m x" "$BATS_TEST_TMPDIR"
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "follows a relative cd" {
  guard "cd src/app && git add docs" "$repo"
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "reads the shell line of bash -c" {
  guard "bash -c 'git add -A && git commit -m x'"
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "allows a message that names docs/superpowers" {
  echo two >"$repo/src/app/main.txt"
  git -C "$repo" add src/app/main.txt
  guard 'git commit -m "ignore docs/superpowers in all folders"'
  allowed
}

@test "allows a command with no git add or commit" {
  guard 'git status && ls docs/superpowers'
  allowed
}

@test "allows a commit outside a repo" {
  guard 'git commit -m x' "$BATS_TEST_TMPDIR"
  allowed
}

@test "allows an add with a missing path" {
  guard 'git add no-such-file'
  allowed
}

@test "refuses a commit with a redirect and a pipe after it" {
  git -C "$repo" add src/app/docs/superpowers
  guard 'git commit -m x 2>&1 | tail -3'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses an add with a redirect after it" {
  guard 'git add -A 2>/dev/null'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses an add after a VAR=value word" {
  guard 'GIT_EDITOR=true git add -A'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses a commit after env and a VAR=value word" {
  git -C "$repo" add src/app/docs/superpowers
  guard 'env FOO=1 git commit -m x'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "refuses an add in a then branch" {
  guard 'if true; then git add -A; fi'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "follows when-free bash -c" {
  guard '~/.bin/when-free bash -c "git add -A"'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "allows a heredoc body line that holds git add -A" {
  guard "$(printf '%s\n' 'git commit -F - <<EOF' 'git add -A' 'EOF')"
  allowed
}

@test "refuses a heredoc commit with an apostrophe in the body" {
  git -C "$repo" add src/app/docs/superpowers
  guard "$(printf '%s\n' "git commit -F - <<'EOF'" "Don't stop" 'EOF')"
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "reads the command after a quoted word that starts with #" {
  guard 'git commit -m "#12 fix" && git add -A'
  refused src/app/docs/superpowers/specs/2026-11-23-probe-design.md
}

@test "drops a comment" {
  guard "$(printf '%s\n' 'git status # see; git add -A' 'ls')"
  allowed
}

@test "refuses the first commit of a named spec" {
  fresh="$BATS_TEST_TMPDIR/fresh"
  git init -q "$fresh"
  mkdir -p "$fresh/docs/superpowers"
  echo p >"$fresh/docs/superpowers/p.md"
  git -C "$fresh" add docs/superpowers/p.md
  guard 'git commit -m init docs/superpowers/p.md' "$fresh"
  refused docs/superpowers/p.md
}
