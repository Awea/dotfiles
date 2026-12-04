#!/usr/bin/env bats
# Tests of forge-checks. A fake curl and gh on PATH answer by URL or subcommand: each call
# of a kind (pull, status, checks) reads the next fixture $FIX/<kind>.<n>.json, and the last
# one repeats. So a test can give a sequence of CI states, and no test calls a real forge.
# Run: bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  FC="$BATS_TEST_DIRNAME/../forge-checks"
  LOG="$BATS_TEST_TMPDIR/log"
  FIX="$BATS_TEST_TMPDIR/fix"
  mkdir -p "$LOG" "$FIX" "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/repo"
  # next KIND: print the next fixture of KIND, and log the call.
  cat >"$BATS_TEST_TMPDIR/bin/next" <<'EOF'
#!/usr/bin/env bash
kind=$1 n=1
[ ! -f "$LOG/$kind.n" ] || n=$(($(cat "$LOG/$kind.n") + 1))
printf '%s\n' "$n" >"$LOG/$kind.n"
while [ "$n" -gt 1 ] && [ ! -f "$FIX/$kind.$n.json" ]; do n=$((n - 1)); done
cat "$FIX/$kind.$n.json"
EOF
  cat >"$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
url=${!#}
printf '%s\n' "$url" >>"$LOG/curl.urls"
[ -t 0 ] || cat >"$LOG/curl.stdin"
if [ -n "${FAKE_CURL_FAIL:-}" ]; then printf '{"message":"%s"}' "$FAKE_CURL_FAIL"; exit 22; fi
case $url in
  */pulls/*) next pull ;;
  */status\?*) next status ;;
esac
EOF
  cat >"$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LOG/gh.calls"
case $1 in
  api)
    case $* in
      */check-runs*)
        if [ -n "${FAKE_GH_RUNS_ERR:-}" ]; then printf 'gh: %s\n' "$FAKE_GH_RUNS_ERR" >&2; exit 1; fi
        next runs
        ;;
      */actions/runs*)
        if [ -n "${FAKE_GH_ARUNS_ERR:-}" ]; then printf 'gh: %s\n' "$FAKE_GH_ARUNS_ERR" >&2; exit 1; fi
        next aruns
        ;;
      */commits/*/status*) next cstatus ;;
      *) next pull ;;
    esac
    ;;
  pr)
    next checks
    [ -z "${FAKE_GH_STDERR:-}" ] || printf '%s\n' "$FAKE_GH_STDERR" >&2
    exit "${FAKE_GH_EXIT:-0}"
    ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/"*
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH" LOG FIX
  export FORGEJO_ACCESS_TOKEN=env-token FORGE_FIND_FORGEJO_HOSTS=git.example.net
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  export FORGE_CHECKS_POLL=0 FORGE_CHECKS_SETTLE=0 FORGE_CHECKS_NONE=0
  unset BAO_ADDR FORGE_FIND_BAO_PATH FAKE_CURL_FAIL FAKE_GH_EXIT FAKE_GH_STDERR FAKE_GH_RUNS_ERR FAKE_GH_ARUNS_ERR
  cd "$BATS_TEST_TMPDIR/repo" || return
  git init -q .
  git remote add origin ssh://forgejo@git.example.net:2222/own/app.git
  pull 1 abcdef1234567890
}

# pull N SHA: the Nth reply of the PR read.
pull() {
  printf '{"number":42,"html_url":"https://git.example.net/own/app/pulls/42","head":{"sha":"%s"}}' "$2" >"$FIX/pull.$1.json"
}

# status N CONTEXT=STATE...: the Nth reply of the Forgejo commit status read.
status() {
  local n=$1 s items=""
  shift
  for s in "$@"; do items="$items${items:+,}{\"context\":\"${s%=*}\",\"status\":\"${s#*=}\"}"; done
  printf '{"statuses":[%s]}' "$items" >"$FIX/status.$n.json"
}

# checks N NAME=BUCKET...: the Nth reply of gh pr checks.
checks() {
  local n=$1 s items=""
  shift
  for s in "$@"; do items="$items${items:+,}{\"name\":\"${s%=*}\",\"bucket\":\"${s#*=}\"}"; done
  printf '[%s]' "$items" >"$FIX/checks.$n.json"
}

# runs N NAME=STATUS:CONCLUSION...: the Nth reply of the GitHub check runs of a commit.
runs() {
  local n=$1 s items=""
  shift
  for s in "$@"; do
    items="$items${items:+,}{\"name\":\"${s%=*}\",\"status\":\"$(cut -d: -f1 <<<"${s#*=}")\",\"conclusion\":\"$(cut -d: -f2 <<<"${s#*=}")\"}"
  done
  printf '{"total_count":0,"check_runs":[%s]}' "$items" >"$FIX/runs.$n.json"
}

# cstatus N CONTEXT=STATE...: the Nth reply of the GitHub combined status of a commit.
cstatus() {
  local n=$1 s items=""
  shift
  for s in "$@"; do items="$items${items:+,}{\"context\":\"${s%=*}\",\"state\":\"${s#*=}\"}"; done
  printf '{"statuses":[%s]}' "$items" >"$FIX/cstatus.$n.json"
}

# aruns N NAME=STATUS:CONCLUSION[:WORKFLOW:RUN]...: the Nth reply of the GitHub Actions
# runs of a commit. WORKFLOW is the workflow id (default: the position), RUN the run number
# (default: 1).
aruns() {
  local n=$1 s items="" i=0 f
  shift
  for s in "$@"; do
    i=$((i + 1))
    IFS=: read -r -a f <<<"${s#*=}:"
    items="$items${items:+,}{\"name\":\"${s%=*}\",\"status\":\"${f[0]}\",\"conclusion\":\"${f[1]}\",\"event\":\"push\",\"head_branch\":\"main\",\"workflow_id\":${f[2]:-$i},\"run_number\":${f[3]:-1}}"
  done
  printf '{"total_count":0,"workflow_runs":[%s]}' "$items" >"$FIX/aruns.$n.json"
}

NOT_ACCESSIBLE='Resource not accessible by personal access token (HTTP 403)'

SHA=0123456789abcdef0123456789abcdef01234567

@test "Forgejo: all checks pass gives green and exit 0" {
  status 1 "CI / build=success" "lint=success"
  run "$FC" 42
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "https://git.example.net/own/app/pulls/42 #42 abcdef1" ]
  [ "${lines[1]}" = "pass CI / build" ]
  [ "${lines[2]}" = "pass lint" ]
  [ "${lines[3]}" = "green" ]
  grep -qx 'https://git.example.net/api/v1/repos/own/app/pulls/42' "$LOG/curl.urls"
  grep -qx 'https://git.example.net/api/v1/repos/own/app/commits/abcdef1234567890/status?limit=50&page=1' "$LOG/curl.urls"
  grep -q 'env-token' "$LOG/curl.stdin"
}

@test "Forgejo: a failure or an error gives red and exit 3" {
  status 1 "build=success" "deploy-scripts=failure" "other=error"
  run "$FC" 42
  [ "$status" -eq 3 ]
  [ "${lines[2]}" = "fail deploy-scripts" ]
  [ "${lines[3]}" = "fail other" ]
  [ "${lines[4]}" = "red" ]
}

@test "Forgejo: reads the next page of checks when a page is full" {
  local i items=()
  for i in $(seq 1 50); do items+=("c$i=success"); done
  status 1 "${items[@]}"
  status 2 "late=failure"
  run "$FC" 42
  [ "$status" -eq 3 ]
  [ "${lines[51]}" = "fail late" ]
  grep -q '/status?limit=50&page=2$' "$LOG/curl.urls"
}

@test "Forgejo: a pending check without -w gives running and exit 4" {
  status 1 "build=success" "deploy-scripts=pending"
  run "$FC" 42
  [ "$status" -eq 4 ]
  [ "${lines[2]}" = "running deploy-scripts" ]
  [ "${lines[3]}" = "running" ]
}

@test "Forgejo: skipped is skip and warning is pass, both green" {
  status 1 "a=skipped" "b=warning"
  run "$FC" 42
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "skip a" ]
  [ "${lines[2]}" = "pass b" ]
  [ "${lines[3]}" = "green" ]
}

@test "Forgejo: -w waits until no check runs" {
  status 1 "build=pending"
  status 2 "build=pending"
  status 3 "build=failure"
  run "$FC" -w 42
  [ "$status" -eq 3 ]
  [ "${lines[-1]}" = "red" ]
  [ "$(grep -c '/status?' "$LOG/curl.urls")" -ge 3 ]
}

@test "Forgejo: -w checks again after the settle time and waits for a late check" {
  status 1 "discover=success"
  status 2 "discover=success" "build matrix=pending"
  status 3 "discover=success" "build matrix=success"
  run "$FC" -w 42
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "pass build matrix" ]
  [ "${lines[-1]}" = "green" ]
}

@test "Forgejo: -w with no check at all ends with no checks and exit 5" {
  status 1
  run "$FC" -w -t 1 42
  [ "$status" -eq 5 ]
  [ "${lines[-1]}" = "no checks" ]
}

@test "Forgejo: -w ends at the time-out with running and exit 4" {
  status 1 "build=pending"
  FORGE_CHECKS_POLL=1 run "$FC" -w -t 0 42
  [ "$status" -eq 4 ]
  [ "${lines[-1]}" = "running" ]
}

@test "Forgejo: each poll reads the PR again and uses its new head commit" {
  status 1 "build=pending"
  status 2 "build=success"
  pull 2 fedcba9876543210
  run "$FC" -w 42
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "https://git.example.net/own/app/pulls/42 #42 fedcba9" ]
  grep -q '/commits/fedcba9876543210/status?' "$LOG/curl.urls"
}

@test "Forgejo: a forge error exits 1 with the message of the forge" {
  FAKE_CURL_FAIL="token is invalid" run "$FC" -w 42
  [ "$status" -eq 1 ]
  [[ "$output" == *"token is invalid"* ]]
}

@test "GitHub: maps the buckets of gh pr checks" {
  git remote set-url origin git@github.com:own/app.git
  checks 1 "test=pass" "auto-merge=skipping" "e2e=fail" "old=cancel"
  run "$FC" 42
  [ "$status" -eq 3 ]
  [ "${lines[1]}" = "pass test" ]
  [ "${lines[2]}" = "skip auto-merge" ]
  [ "${lines[3]}" = "fail e2e" ]
  [ "${lines[4]}" = "fail old" ]
  [ "${lines[5]}" = "red" ]
  grep -qx 'api repos/own/app/pulls/42' "$LOG/gh.calls"
  grep -qx 'pr checks 42 -R own/app --json name,bucket' "$LOG/gh.calls"
}

@test "GitHub: a pending check with the exit 8 of gh gives running" {
  git remote set-url origin git@github.com:own/app.git
  checks 1 "test=pending"
  FAKE_GH_EXIT=8 run "$FC" 42
  [ "$status" -eq 4 ]
  [ "${lines[1]}" = "running test" ]
  [ "${lines[2]}" = "running" ]
}

@test "GitHub: no checks reported gives no checks and exit 5" {
  git remote set-url origin git@github.com:own/app.git
  : >"$FIX/checks.1.json"
  FAKE_GH_EXIT=1 FAKE_GH_STDERR="no checks reported on the 'x' branch" run "$FC" 42
  [ "$status" -eq 5 ]
  [ "${lines[-1]}" = "no checks" ]
}

@test "GitHub: another gh error exits 1 with its message" {
  git remote set-url origin git@github.com:own/app.git
  : >"$FIX/checks.1.json"
  FAKE_GH_EXIT=1 FAKE_GH_STDERR="HTTP 404: Not Found" run "$FC" 42
  [ "$status" -eq 1 ]
  [[ "$output" == *"HTTP 404: Not Found"* ]]
}

@test "usage: no number, a bad number or a bad -t exits 2" {
  run "$FC"
  [ "$status" -eq 2 ]
  run "$FC" 4x2
  [ "$status" -eq 2 ]
  run "$FC" -t x 42
  [ "$status" -eq 2 ]
}

@test "Forgejo: -c reads the status of the commit and gives its URL" {
  status 1 "build=success" "lint=success"
  run "$FC" -c "$SHA"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "https://git.example.net/own/app/commit/$SHA 0123456" ]
  [ "${lines[1]}" = "pass build" ]
  [ "${lines[3]}" = "green" ]
  grep -qx "https://git.example.net/api/v1/repos/own/app/commits/$SHA/status?limit=50&page=1" "$LOG/curl.urls"
  ! grep -q '/pulls/' "$LOG/curl.urls"
}

@test "GitHub: -c maps the check runs and the statuses of the commit" {
  git remote set-url origin git@github.com:own/app.git
  runs 1 "test=completed:success" "docs=completed:skipped" "e2e=in_progress:"
  cstatus 1 "deploy=success"
  run "$FC" -c "$SHA"
  [ "$status" -eq 4 ]
  [ "${lines[0]}" = "https://github.com/own/app/commit/$SHA 0123456" ]
  [ "${lines[1]}" = "pass test" ]
  [ "${lines[2]}" = "skip docs" ]
  [ "${lines[3]}" = "running e2e" ]
  [ "${lines[4]}" = "pass deploy" ]
  [ "${lines[5]}" = "running" ]
  ! grep -q 'pulls\|pr checks' "$LOG/gh.calls"
}

@test "GitHub: -c with a failed check run or a failed status gives red" {
  git remote set-url origin git@github.com:own/app.git
  runs 1 "test=completed:failure" "lint=completed:neutral"
  cstatus 1 "deploy=pending" "old=error"
  run "$FC" -c "$SHA"
  [ "$status" -eq 3 ]
  [ "${lines[1]}" = "fail test" ]
  [ "${lines[2]}" = "pass lint" ]
  [ "${lines[3]}" = "running deploy" ]
  [ "${lines[4]}" = "fail old" ]
  [ "${lines[5]}" = "red" ]
}

@test "GitHub: -c with no check run and no status gives no checks" {
  git remote set-url origin git@github.com:own/app.git
  runs 1
  cstatus 1
  run "$FC" -c "$SHA"
  [ "$status" -eq 5 ]
  [ "${lines[-1]}" = "no checks" ]
}

@test "GitHub: -c reads every page of the check runs and of the statuses" {
  git remote set-url origin git@github.com:own/app.git
  runs 1 "build=completed:success"
  runs 2 "lint=completed:failure"
  cat "$FIX/runs.2.json" >>"$FIX/runs.1.json"
  cstatus 1 "deploy=success"
  cstatus 2 "docs=pending"
  cat "$FIX/cstatus.2.json" >>"$FIX/cstatus.1.json"
  run "$FC" -c "$SHA"
  [ "$status" -eq 3 ]
  [[ "$output" == *"fail lint"* ]]
  [[ "$output" == *"pass build"* ]]
  [[ "$output" == *"running docs"* ]]
  grep -q -- "--paginate repos/own/app/commits/$SHA/check-runs" "$LOG/gh.calls"
  grep -q -- "--paginate repos/own/app/commits/$SHA/status" "$LOG/gh.calls"
}

@test "GitHub: -c reads the Actions runs when the token cannot read the check runs" {
  git remote set-url origin git@github.com:own/app.git
  export FAKE_GH_RUNS_ERR=$NOT_ACCESSIBLE
  aruns 1 "CI=completed:success" "deploy=in_progress:"
  cstatus 1 "docs=success"
  run "$FC" -c "$SHA"
  [ "$status" -eq 4 ]
  [ "${lines[1]}" = "pass CI" ]
  [ "${lines[2]}" = "running deploy" ]
  [ "${lines[3]}" = "pass docs" ]
  grep -q -- "--paginate repos/own/app/actions/runs?head_sha=$SHA" "$LOG/gh.calls"
}

@test "GitHub: a PR whose checks the token cannot read gives the Actions runs of its head commit" {
  git remote set-url origin git@github.com:own/app.git
  pull 1 "$SHA"
  export FAKE_GH_STDERR="GraphQL: Resource not accessible by personal access token (repository.pullRequest.statusCheckRollup)"
  export FAKE_GH_EXIT=1 FAKE_GH_RUNS_ERR=$NOT_ACCESSIBLE
  aruns 1 "CI=completed:failure"
  cstatus 1
  run "$FC" 42
  [ "$status" -eq 3 ]
  [ "${lines[0]}" = "https://git.example.net/own/app/pulls/42 #42 0123456" ]
  [ "${lines[1]}" = "fail CI" ]
  grep -q -- "actions/runs?head_sha=$SHA" "$LOG/gh.calls"
}

@test "GitHub: -c keeps only the newest run of a workflow" {
  git remote set-url origin git@github.com:own/app.git
  export FAKE_GH_RUNS_ERR=$NOT_ACCESSIBLE
  aruns 1 "CI=completed:failure:7:1" "CI=completed:success:7:2" "lint=completed:success:8:1"
  printf '{"total_count":0,"workflow_runs":[{"name":"CI","status":"in_progress","conclusion":"","event":"pull_request","workflow_id":7,"run_number":3}]}' >>"$FIX/aruns.1.json"
  cstatus 1
  run "$FC" -c "$SHA"
  [ "$status" -eq 4 ]
  [ "${#lines[@]}" -eq 5 ]
  [[ "$output" != *"fail CI"* ]]
  [[ "$output" == *"pass CI"* ]]
  [[ "$output" == *"running CI"* ]]
  [[ "$output" == *"pass lint"* ]]
}

@test "GitHub: -c keeps a running run of a workflow on another branch" {
  git remote set-url origin git@github.com:own/app.git
  export FAKE_GH_RUNS_ERR=$NOT_ACCESSIBLE
  aruns 1 "CI=completed:success:7:6"
  printf '{"total_count":0,"workflow_runs":[{"name":"CI","status":"in_progress","conclusion":"","event":"push","head_branch":"other","workflow_id":7,"run_number":5}]}' >>"$FIX/aruns.1.json"
  cstatus 1
  run "$FC" -c "$SHA"
  [ "$status" -eq 4 ]
  [[ "$output" == *"running CI"* ]]
}

@test "GitHub: -c with no Actions read either exits 1 and names the permission" {
  git remote set-url origin git@github.com:own/app.git
  export FAKE_GH_RUNS_ERR=$NOT_ACCESSIBLE FAKE_GH_ARUNS_ERR=$NOT_ACCESSIBLE
  run "$FC" -c "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Actions: Read"* ]]
  ! grep -q "commits/$SHA/status" "$LOG/gh.calls"
}

@test "GitHub: -c with another error of the check runs exits 1 with its message" {
  git remote set-url origin git@github.com:own/app.git
  export FAKE_GH_RUNS_ERR="HTTP 502"
  run "$FC" -c "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"HTTP 502"* ]]
  ! grep -q actions/runs "$LOG/gh.calls"
}

@test "usage: -c with a short SHA, or -c with a number, exits 2" {
  run "$FC" -c 0123456
  [ "$status" -eq 2 ]
  [[ "$output" != *"illegal option"* ]]
  [[ "$output" == *"(number | -c sha)"* ]]
  run "$FC" -c "$SHA" 42
  [ "$status" -eq 2 ]
}
