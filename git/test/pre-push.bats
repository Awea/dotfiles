#!/usr/bin/env bats
# Tests for git/hooks/pre-push: refuse a push that adds a private name to this public repo.
# Run: bats git/test/

HOOK="$BATS_TEST_DIRNAME/../hooks/pre-push"
ZERO=0000000000000000000000000000000000000000

setup() {
  # On macOS, TMPDIR is under /var, a link to /private/var: use the real path.
  BATS_TEST_TMPDIR="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  export BOARD_RESOURCES_HOME="$BATS_TEST_TMPDIR/config"
  mkdir -p "$BOARD_RESOURCES_HOME/alpha" "$BOARD_RESOURCES_HOME/beta"
  printf '# a comment\n\nGammaCorp\n  delta.example  \n' >"$BOARD_RESOURCES_HOME/beta/private-words"
  # No global config: no GPG signing and no hooks of the user.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@example.test
  export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=tester@example.test
  git init -q "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  commit a.txt "hello" "base"
  BASE=$(git rev-parse HEAD)
}

# commit FILE TEXT [MESSAGE]: add the line TEXT to FILE and commit it.
commit() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >>"$1"
  git add "$1"
  git commit -q -m "${3:-change}"
}

# check [LOCAL_SHA] [REMOTE_SHA]: run the hook on a push of master from REMOTE_SHA to LOCAL_SHA.
check() {
  printf 'refs/heads/master %s refs/heads/master %s\n' "${1:-$(git rev-parse HEAD)}" "${2:-$BASE}" \
    >"$BATS_TEST_TMPDIR/in"
  run "$HOOK" origin git@example.test:me/dotfiles.git <"$BATS_TEST_TMPDIR/in"
}

refused() {
  [ "$status" -eq 1 ] || { echo "status $status, output: $output"; return 1; }
  [[ "$output" == *"private"* ]] || { echo "output: $output"; return 1; }
  [[ "$output" == *"--no-verify"* ]] || { echo "output: $output"; return 1; }
  local want
  for want in "$@"; do
    [[ "$output" == *"$want"* ]] || { echo "no '$want' in output: $output"; return 1; }
  done
}

allowed() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ -z "$output" ]
}

@test "a push with no private name passes" {
  commit b.txt "a plain line"
  check
  allowed
}

@test "a board folder name in an added line is refused, with the commit, the file and the name" {
  commit sub/b.txt "the alpha board"
  check
  refused "$(git rev-parse --short HEAD)" "sub/b.txt" "alpha" "the alpha board"
}

@test "a name of the private-words file of a board is refused" {
  commit b.txt "see delta.example/x"
  check
  refused "delta.example"
}

@test "the match ignores the case" {
  commit b.txt "made by gammacorp"
  check
  refused "gammacorp"
  commit c.txt "ALPHA"
  check
  refused "ALPHA"
}

@test "a name inside a longer word passes" {
  commit b.txt "alphabet betamax my_alpha alpha2"
  check
  allowed
}

@test "a name between punctuation is refused" {
  commit b.txt "path/alpha-x"
  check
  refused "alpha"
}

@test "a name in a removed line only passes" {
  commit b.txt "the alpha board"
  local first
  first=$(git rev-parse HEAD)
  printf 'another line\n' >b.txt
  git commit -q -am "rewrite"
  check "$(git rev-parse HEAD)" "$first"
  allowed
}

@test "a name that a later commit of the push removes is refused" {
  commit b.txt "the alpha board"
  printf 'another line\n' >b.txt
  git commit -q -am "rewrite"
  check
  refused "alpha"
}

@test "a name in the commit message is refused" {
  commit b.txt "a plain line" "fix the beta deploy"
  check
  refused "beta" "message"
}

@test "a name in the author email is refused" {
  GIT_AUTHOR_EMAIL=me@gammacorp.test commit b.txt "a plain line"
  check
  refused "gammacorp"
}

@test "a name in a new file path is refused" {
  commit alpha/notes.txt "a plain line"
  check
  refused "alpha/notes.txt"
}

@test "a new branch checks only the commits that the remote does not have" {
  commit b.txt "the alpha board"
  git update-ref refs/remotes/origin/master HEAD
  commit c.txt "a plain line"
  check "$(git rev-parse HEAD)" "$ZERO"
  allowed
  commit d.txt "beta"
  check "$(git rev-parse HEAD)" "$ZERO"
  refused "beta"
}

@test "a delete of a branch passes" {
  commit b.txt "the alpha board"
  check "$ZERO" "$(git rev-parse HEAD)"
  allowed
}

@test "a remote commit that is not local checks the commits that the remote does not have" {
  commit b.txt "the alpha board"
  check "$(git rev-parse HEAD)" 1234567890123456789012345678901234567890
  refused "alpha"
}

@test "with no board folder the push is refused, with the folder" {
  rm -r "$BOARD_RESOURCES_HOME/alpha" "$BOARD_RESOURCES_HOME/beta"
  commit b.txt "a plain line"
  check
  [ "$status" -eq 1 ]
  [[ "$output" == *"$BOARD_RESOURCES_HOME"* ]] || { echo "output: $output"; return 1; }
  [[ "$output" == *"--no-verify"* ]] || { echo "output: $output"; return 1; }
}

@test "the hook works through a link in the hooks folder" {
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/pre-push"
  HOOK="$BATS_TEST_TMPDIR/pre-push"
  commit b.txt "the alpha board"
  check
  refused "alpha"
}

@test "a name in the path of a new empty file is refused" {
  mkdir -p alpha
  : >alpha/.keep
  git add alpha/.keep
  git commit -q -m "keep"
  check
  refused "alpha/.keep"
}

@test "a name in the path of a new binary file is refused" {
  printf '\000\001\002' >alpha.bin
  git add alpha.bin
  git commit -q -m "binary"
  check
  refused "alpha.bin"
}

@test "a name in a path with a non-ASCII letter is refused, with the path as its label" {
  commit "alpha/é.txt" "a plain line"
  commit "c.txt" "the beta board"
  check
  refused "alpha/é.txt" "c.txt: the beta board"
}

@test "a name in the remote ref is refused" {
  commit b.txt "a plain line"
  printf 'refs/heads/master %s refs/heads/alpha-wip %s\n' "$(git rev-parse HEAD)" "$ZERO" \
    >"$BATS_TEST_TMPDIR/in"
  run "$HOOK" origin git@example.test:me/dotfiles.git <"$BATS_TEST_TMPDIR/in"
  refused "refs/heads/alpha-wip"
}

@test "a name in the message of a pushed tag is refused" {
  git tag -a -m "the alpha release" v1
  printf 'refs/tags/v1 %s refs/tags/v1 %s\n' "$(git rev-parse v1)" "$ZERO" >"$BATS_TEST_TMPDIR/in"
  run "$HOOK" origin git@example.test:me/dotfiles.git <"$BATS_TEST_TMPDIR/in"
  refused "the alpha release"
}

@test "a name that a merge adds keeps the file as its label" {
  git checkout -q -b side
  commit m.txt "side line"
  git checkout -q -
  commit n.txt "main line"
  git merge -q --no-commit side 2>/dev/null || true
  printf 'the alpha board\n' >>m.txt
  git add m.txt
  git commit -q -m "merge"
  check
  refused "m.txt: the alpha board"
}

@test "a pushed object that is not a commit refuses the push" {
  check "$(git hash-object -w a.txt)"
  [ "$status" -eq 1 ] || { echo "status $status, output: $output"; return 1; }
  [[ "$output" == *"check failed"* ]] || { echo "output: $output"; return 1; }
  [ "$(grep -c "check failed" <<<"$output")" -eq 1 ] || { echo "output: $output"; return 1; }
}

@test "a delete of a remote branch with a name passes" {
  printf '(delete) %s refs/heads/alpha-wip %s\n' "$ZERO" "$(git rev-parse HEAD)" >"$BATS_TEST_TMPDIR/in"
  run "$HOOK" origin git@example.test:me/dotfiles.git <"$BATS_TEST_TMPDIR/in"
  allowed
}

@test "a line of a public parent in a merge passes" {
  git checkout -q -b side
  commit m.txt "the alpha line"
  git update-ref refs/remotes/origin/side HEAD
  git checkout -q -
  commit m.txt "main line"
  git merge -q side 2>/dev/null || true
  printf 'main line\nthe alpha line\n' >m.txt
  git add m.txt
  git commit -q -m "merge"
  check
  allowed
}

@test "a name inside a phrase of the public-phrases file passes" {
  # The file next to the hook lists the phrase "trade-off", which holds the name "off".
  mkdir -p "$BOARD_RESOURCES_HOME/off"
  commit b.txt "a Trade-off and two trade-offs"
  check
  allowed
}

@test "a public phrase hides only its own text: the same name next to it is refused" {
  mkdir -p "$BOARD_RESOURCES_HOME/off"
  commit b.txt "a trade-off, then off"
  check
  refused "off"
  commit c.txt "alpha trade-off"
  check
  refused "alpha"
}

@test "the hook reads the public-phrases file next to it, also through a link" {
  mkdir -p "$BOARD_RESOURCES_HOME/off"
  ln -s "$HOOK" "$BATS_TEST_TMPDIR/pre-push"
  HOOK="$BATS_TEST_TMPDIR/pre-push"
  commit b.txt "a trade-off"
  check
  allowed
}
