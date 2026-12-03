#!/usr/bin/env bats
# Tests of forge-pr. A fake curl, gh and bao on PATH log their arguments, their stdin and
# the JSON data they send, and print the fixture in $FIXTURE, so that no test calls a real
# forge.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  FP="$BATS_TEST_DIRNAME/../forge-pr"
  LOG="$BATS_TEST_TMPDIR/log"
  FIXTURE="$BATS_TEST_TMPDIR/fixture.json"
  mkdir -p "$LOG" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/repo"
  # The fake copies the data file of --data-binary @FILE (curl) or --input FILE (gh): the
  # script deletes that file when it ends.
  for cmd in curl gh bao; do
    cat >"$BATS_TEST_TMPDIR/bin/$cmd" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$LOG/$cmd.args"
printf '%s\n' "\$@" >>"$LOG/$cmd.all"
[ -t 0 ] || cat >"$LOG/$cmd.stdin"
prev=''
for a in "\$@"; do
  case \$prev in --data-binary) cp "\${a#@}" "$LOG/$cmd.data" ;; --input) cp "\$a" "$LOG/$cmd.data" ;; esac
  prev=\$a
done
if [ $cmd = bao ]; then printf 'bao-token\n'; exit 0; fi
cat "$FIXTURE"
exit "\${FAKE_EXIT:-0}"
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/$cmd"
  done
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH" LOG FIXTURE
  export FORGEJO_ACCESS_TOKEN=env-token FORGE_FIND_FORGEJO_HOSTS=git.example.net
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  unset BAO_ADDR FORGE_FIND_BAO_PATH
  cd "$BATS_TEST_TMPDIR/repo" || return
  git init -q -b feat .
  git remote add origin ssh://forgejo@git.example.net:2222/own/app.git
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  cat >"$FIXTURE" <<'EOF'
{"number":12,"state":"open","merged":false,"title":"Add x",
 "html_url":"https://git.example.net/own/app/pulls/12","body":"a long body"}
EOF
}

# url: the URL that the fake curl got last (its last argument).
url() { tail -n 1 "$LOG/curl.args"; }
# data: one field of the JSON data that the fake curl or gh sent.
data() { jq -c ".$2" "$LOG/$1.data"; }

@test "Forgejo create: opens the PR of the current branch on the default branch, prints one line" {
  printf 'line 1\nline 2\n' >"$BATS_TEST_TMPDIR/body.md"
  run "$FP" create -t "Add x" -F "$BATS_TEST_TMPDIR/body.md"
  [ "$status" -eq 0 ]
  [ "$output" = "https://git.example.net/own/app/pulls/12 #12 open Add x" ]
  [ "$(url)" = "https://git.example.net/api/v1/repos/own/app/pulls" ]
  grep -qx POST "$LOG/curl.args"
  [ "$(data curl title)" = '"Add x"' ]
  [ "$(data curl body)" = '"line 1\nline 2\n"' ]
  [ "$(data curl head)" = '"feat"' ]
  [ "$(data curl base)" = '"main"' ]
}

@test "Forgejo create: -b gives the body, -B the base and -S the head branch" {
  run "$FP" create -t T -b "short body" -B release -S topic
  [ "$status" -eq 0 ]
  [ "$(data curl body)" = '"short body"' ]
  [ "$(data curl base)" = '"release"' ]
  [ "$(data curl head)" = '"topic"' ]
}

@test "Forgejo create: -F - reads the body on stdin" {
  run "$FP" create -t T -F - <<<"from stdin"
  [ "$status" -eq 0 ]
  [ "$(data curl body)" = '"from stdin\n"' ]
}

@test "Forgejo create: with no origin/HEAD, the repo API gives the default branch" {
  git symbolic-ref -d refs/remotes/origin/HEAD
  echo '{"default_branch":"trunk","number":3,"state":"open","title":"T","html_url":"https://git.example.net/own/app/pulls/3"}' >"$FIXTURE"
  run "$FP" create -t T
  [ "$status" -eq 0 ]
  grep -qx 'https://git.example.net/api/v1/repos/own/app' "$LOG/curl.all"
  [ "$(data curl base)" = '"trunk"' ]
}

@test "create: no title is a usage error" {
  run "$FP" create -b body
  [ "$status" -eq 2 ]
  [ ! -e "$LOG/curl.args" ]
}

@test "create: a detached HEAD and no -S is a usage error" {
  git commit -q --allow-empty -m one
  git checkout -q --detach
  run "$FP" create -t T
  [ "$status" -eq 2 ]
  [[ "$output" == *"-S"* ]]
  [ ! -e "$LOG/curl.args" ]
}

@test "create: -b and -F together are a usage error" {
  run "$FP" create -t T -b x -F -
  [ "$status" -eq 2 ]
}

@test "Forgejo edit: sends only the fields given, prints one line" {
  run "$FP" edit -b "new body" 12
  [ "$status" -eq 0 ]
  [ "$output" = "https://git.example.net/own/app/pulls/12 #12 open Add x" ]
  [ "$(url)" = "https://git.example.net/api/v1/repos/own/app/pulls/12" ]
  grep -qx PATCH "$LOG/curl.args"
  [ "$(jq -c 'keys' "$LOG/curl.data")" = '["body"]' ]
}

@test "Forgejo edit: -t, -B and -s closed set the title, the base and the state" {
  echo '{"number":12,"state":"closed","merged":false,"title":"New","html_url":"https://git.example.net/own/app/pulls/12"}' >"$FIXTURE"
  run "$FP" edit -t New -B dev -s closed 12
  [ "$status" -eq 0 ]
  [ "$output" = "https://git.example.net/own/app/pulls/12 #12 closed New" ]
  [ "$(jq -c '.' "$LOG/curl.data")" = '{"title":"New","base":"dev","state":"closed"}' ]
}

@test "edit: a merged PR prints merged" {
  echo '{"number":12,"state":"closed","merged":true,"title":"Add x","html_url":"u"}' >"$FIXTURE"
  run "$FP" edit -t "Add x" 12
  [ "$output" = "u #12 merged Add x" ]
}

@test "edit: no field, no number, a bad number or a bad state is a usage error" {
  run "$FP" edit 12
  [ "$status" -eq 2 ]
  run "$FP" edit -t T
  [ "$status" -eq 2 ]
  run "$FP" edit -t T 1x
  [ "$status" -eq 2 ]
  run "$FP" edit -s merged 12
  [ "$status" -eq 2 ]
  [ ! -e "$LOG/curl.args" ]
}

@test "no action or an unknown action is a usage error" {
  run "$FP"
  [ "$status" -eq 2 ]
  run "$FP" merge 12
  [ "$status" -eq 2 ]
  [ ! -e "$LOG/curl.args" ]
}

@test "a PR with a long body prints one line, and a title with a newline stays on it" {
  jq -n '{number: 5, state: "open", merged: false, title: "a\nb", html_url: "u",
    body: ("x" * 8000)}' >"$FIXTURE"
  run "$FP" edit -t "a" 5
  [ "$status" -eq 0 ]
  [ "$output" = "u #5 open a b" ]
}

@test "Forgejo: the token goes to curl on stdin, not in its arguments" {
  run "$FP" create -t T
  [ "$status" -eq 0 ]
  if grep -q env-token "$LOG/curl.args"; then false; fi
  grep -qx 'Authorization: token env-token' "$LOG/curl.stdin"
}

@test "Forgejo: with no FORGEJO_ACCESS_TOKEN, bao gives the token" {
  unset FORGEJO_ACCESS_TOKEN
  export BAO_ADDR=https://bao.example.net
  run "$FP" create -t T
  [ "$status" -eq 0 ]
  grep -qx 'Authorization: token bao-token' "$LOG/curl.stdin"
}

@test "the config file of forge-find gives the Forgejo hosts" {
  unset FORGE_FIND_FORGEJO_HOSTS
  mkdir -p "$XDG_CONFIG_HOME/forge-find"
  printf 'FORGE_FIND_FORGEJO_HOSTS=git.example.net\n' >"$XDG_CONFIG_HOME/forge-find/config"
  run "$FP" create -t T
  [ "$status" -eq 0 ]
}

@test "a host that is not a known forge gets no token" {
  unset FORGEJO_ACCESS_TOKEN
  git remote set-url origin git@gitlab.com:o/r.git
  run "$FP" create -t T
  [ "$status" -eq 2 ]
  [[ "$output" == *"FORGE_FIND_FORGEJO_HOSTS"* ]]
  [ ! -e "$LOG/bao.args" ]
  [ ! -e "$LOG/curl.args" ]
}

@test "an API error prints the message of the forge" {
  echo '{"message":"pull request already exists for these targets"}' >"$FIXTURE"
  FAKE_EXIT=22 run "$FP" create -t T
  [ "$status" -eq 1 ]
  [[ "$output" == *"already exists"* ]]
}

@test "no data file stays after the call" {
  run "$FP" create -t T -b body
  [ "$status" -eq 0 ]
  data_file=$(grep -A1 -x -- --data-binary "$LOG/curl.args" | tail -n 1)
  [ ! -e "${data_file#@}" ]
}

@test "-R and -H set the repo and the host" {
  git remote remove origin
  run "$FP" create -R own/lib -H git.example.net -B main -t T
  [ "$status" -eq 0 ]
  [ "$(url)" = "https://git.example.net/api/v1/repos/own/lib/pulls" ]
}

@test "GitHub create: posts with gh api, prints one line" {
  git remote set-url origin git@github.com:o/r.git
  echo '{"number":7,"state":"open","merged":false,"title":"Fix","html_url":"https://github.com/o/r/pull/7"}' >"$FIXTURE"
  run "$FP" create -t Fix -b body
  [ "$status" -eq 0 ]
  [ "$output" = "https://github.com/o/r/pull/7 #7 open Fix" ]
  grep -qx POST "$LOG/gh.args"
  grep -qx 'repos/o/r/pulls' "$LOG/gh.args"
  [ "$(data gh head)" = '"feat"' ]
  [ "$(data gh base)" = '"main"' ]
  [ ! -e "$LOG/curl.args" ]
}

@test "GitHub edit: patches with gh api" {
  git remote set-url origin https://github.com/o/r.git
  echo '{"number":7,"state":"open","merged":false,"title":"Fix","html_url":"https://github.com/o/r/pull/7"}' >"$FIXTURE"
  run "$FP" edit -b "new" 7
  [ "$status" -eq 0 ]
  grep -qx PATCH "$LOG/gh.args"
  grep -qx 'repos/o/r/pulls/7' "$LOG/gh.args"
  [ "$(jq -c '.' "$LOG/gh.data")" = '{"body":"new"}' ]
}

@test "GitHub: with no origin/HEAD, gh gives the default branch" {
  git remote set-url origin git@github.com:o/r.git
  git symbolic-ref -d refs/remotes/origin/HEAD
  echo '{"default_branch":"trunk","number":7,"state":"open","title":"Fix","html_url":"u"}' >"$FIXTURE"
  run "$FP" create -t Fix
  [ "$status" -eq 0 ]
  grep -qx 'repos/o/r' "$LOG/gh.all"
  [ "$(data gh base)" = '"trunk"' ]
}

@test "create: with -R or -H, the base comes from the forge, not from origin/HEAD" {
  echo '{"default_branch":"trunk","number":3,"state":"open","title":"T","html_url":"u"}' >"$FIXTURE"
  run "$FP" create -R own/lib -t T
  [ "$status" -eq 0 ]
  grep -qx 'https://git.example.net/api/v1/repos/own/lib' "$LOG/curl.all"
  [ "$(data curl base)" = '"trunk"' ]
  rm "$LOG/curl.all"
  run "$FP" create -H git.example.net -t T
  [ "$status" -eq 0 ]
  grep -qx 'https://git.example.net/api/v1/repos/own/app' "$LOG/curl.all"
  [ "$(data curl base)" = '"trunk"' ]
}

@test "GitHub: an API error prints the message and the errors of the forge" {
  git remote set-url origin git@github.com:o/r.git
  echo '{"message":"Validation Failed","errors":[{"message":"A pull request already exists for o:feat."}]}' >"$FIXTURE"
  FAKE_EXIT=1 run "$FP" create -t T
  [ "$status" -eq 1 ]
  [[ "$output" == *"Validation Failed: A pull request already exists"* ]]
}

@test "create: -F reads a process substitution, a missing file is a usage error" {
  run "$FP" create -t T -F <(printf 'piped')
  [ "$status" -eq 0 ]
  [ "$(data curl body)" = '"piped"' ]
  run "$FP" create -t T -F "$BATS_TEST_TMPDIR/none.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"none.md"* ]]
}

@test "edit: -S is a usage error" {
  run "$FP" edit -S topic -t T 12
  [ "$status" -eq 2 ]
  [ ! -e "$LOG/curl.args" ]
}

@test "GitHub create: -d and --draft open a draft PR, and the line says draft" {
  git remote set-url origin git@github.com:o/r.git
  echo '{"number":7,"state":"open","draft":true,"merged":false,"title":"Fix","html_url":"https://github.com/o/r/pull/7"}' >"$FIXTURE"
  run "$FP" create -d -t Fix -b body
  [ "$status" -eq 0 ]
  [ "$output" = "https://github.com/o/r/pull/7 #7 draft Fix" ]
  [ "$(data gh draft)" = 'true' ]
  [ "$(data gh title)" = '"Fix"' ]
  run "$FP" create --draft -t Fix -b body
  [ "$status" -eq 0 ]
  [ "$(data gh draft)" = 'true' ]
}

@test "Forgejo create: -d puts WIP: before the title, as Forgejo has no draft field" {
  run "$FP" create -d -t "Add x" -b body
  [ "$status" -eq 0 ]
  [ "$(data curl title)" = '"WIP: Add x"' ]
  [ "$(data curl draft)" = 'null' ]
  # A title with a WIP prefix keeps it.
  run "$FP" create --draft -t "[WIP] Add x" -b body
  [ "$(data curl title)" = '"[WIP] Add x"' ]
}

@test "create with no -d is not a draft, and edit -d is a usage error" {
  git remote set-url origin git@github.com:o/r.git
  echo '{"number":7,"state":"open","merged":false,"title":"Fix","html_url":"https://github.com/o/r/pull/7"}' >"$FIXTURE"
  run "$FP" create -t Fix -b body
  [ "$(data gh draft)" = 'null' ]
  run "$FP" edit -d -t T 7
  [ "$status" -eq 2 ]
}
