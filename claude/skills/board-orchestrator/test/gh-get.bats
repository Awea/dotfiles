#!/usr/bin/env bats
# gh-get.sh: a GET of the GitHub API for a worker that only reads.

bats_require_minimum_version 1.5.0
load helper

# A fake gh writes its arguments, one on each line, to GH_ARGS.
setup() {
  base_setup
  GH_ARGS="$BATS_TEST_TMPDIR/gh.args"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"%s"\n' "$GH_ARGS" >"$BATS_TEST_TMPDIR/bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

get() { run --separate-stderr bash "$SKILL_DIR/gh-get.sh" "$@"; }

# refused ARG...: gh-get.sh exits 2 with the usage and runs no gh.
refused() {
  get "$@"
  [ "$status" -eq 2 ] && [[ "$stderr" == *"usage: gh-get.sh"* ]] && [ ! -e "$GH_ARGS" ]
}

@test "gh-get.sh runs gh api with the method GET on the path" {
  get 'repos/o/r/pulls/12/comments?per_page=100'
  [ "$status" -eq 0 ]
  [ "$(cat "$GH_ARGS")" = "$(printf '%s\n' api --method GET -- 'repos/o/r/pulls/12/comments?per_page=100')" ]
}

@test "gh-get.sh passes --paginate, --slurp, and --jq or -q as one --jq=EXPR, before or after the path" {
  get --paginate repos/o/r/pulls --jq '.[].number' --slurp -q .
  [ "$status" -eq 0 ]
  [ "$(cat "$GH_ARGS")" = "$(printf '%s\n' api --method GET --paginate '--jq=.[].number' --slurp --jq=. -- repos/o/r/pulls)" ]
}

@test "gh-get.sh refuses each option that writes or sends a body" {
  for opt in -X --method -f -F --field --raw-field --input -H --header --hostname -XPOST -fa=1 --method=POST; do
    refused repos/o/r/issues "$opt" x || { echo "option: $opt"; return 1; }
  done
}

@test "gh-get.sh refuses a URL with a host, a path that starts with a dash, and two paths" {
  refused https://example.com/x
  refused -- repos/o/r
  refused repos/o/r repos/o/s
}

@test "gh-get.sh refuses no path and a --jq with no value" {
  refused
  refused repos/o/r --jq
}
