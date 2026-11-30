#!/usr/bin/env bats
# Tests for claude/hooks/tmp-link-guard.py.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../tmp-link-guard.py"

# guard MSG [ACTIVE]: run the hook on a Stop input with the reply MSG.
guard() {
  jq -cn --arg m "$1" --argjson a "${2:-false}" \
    '{last_assistant_message: $m, stop_hook_active: $a}' > "$BATS_TEST_TMPDIR/in.json"
  TMPDIR="${GUARD_TMPDIR:-/scratch/t/}" run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
}

# blocked [PATH]: the hook blocks, and the reason names PATH.
blocked() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ "$(jq -r .decision <<< "$output")" = block ] || { echo "output: $output"; return 1; }
  reason=$(jq -r .reason <<< "$output")
  [[ "$reason" == *"~/.cache/claude-shown/"* ]] || { echo "reason: $reason"; return 1; }
  [ -z "${1:-}" ] || [[ "$reason" == *"$1"* ]] || { echo "reason: $reason"; return 1; }
}

passed() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ -z "$output" ] || { echo "output: $output"; return 1; }
}

@test "blocks a markdown link to a file URL in /tmp" {
  guard "Open [results.png](file:///tmp/x/results.png)."
  blocked /tmp/x/results.png
}

@test "blocks a markdown link to a bare /tmp path" {
  guard "See [img](/tmp/x.png)."
  blocked /tmp/x.png
}

@test "blocks a file URL with a line anchor, and names the path with no anchor" {
  guard "See [a.md](file:///tmp/a.md#L12)."
  blocked /tmp/a.md
  [[ "$reason" != *"#L12"* ]]
}

@test "blocks a bare file URL that is not in a markdown link" {
  guard "The file is at file:///tmp/b.png now."
  blocked /tmp/b.png
}

@test "blocks a URL-escaped path" {
  guard "See [f](file:///tmp/my%20file.png)."
  blocked "/tmp/my file.png"
}

@test "blocks the macOS temporary folders" {
  guard "See [a](file:///var/folders/ab/T/x.png) and [b](/private/tmp/y.png)."
  blocked /var/folders/ab/T/x.png
  [[ "$reason" == *"/private/tmp/y.png"* ]]
}

@test "blocks a link under TMPDIR" {
  guard "See [f](/scratch/t/x.png)."
  blocked /scratch/t/x.png
}

@test "blocks a link under a TMPDIR with no trailing slash" {
  GUARD_TMPDIR=/scratch/u guard "See [f](/scratch/u/x.png)."
  blocked /scratch/u/x.png
}

@test "passes a sibling of TMPDIR" {
  GUARD_TMPDIR=/scratch/u guard "See [f](/scratch/uv/x.png)."
  passed
}

@test "names each path one time" {
  guard "See [a](/tmp/x.png) and [b](file:///tmp/x.png)."
  blocked /tmp/x.png
  [ "$(grep -o '/tmp/x.png' <<< "$reason" | wc -l | tr -d ' ')" -eq 1 ]
}

@test "passes a path in a sentence or in backticks" {
  guard 'The `/tmp` folder was cleared, so /tmp/x.png is gone.'
  passed
}

@test "passes a link to the cache folder" {
  guard "Open [img](file:///home/u/.cache/claude-shown/t/x.png)."
  passed
}

@test "passes a web link" {
  guard "See [PR #1](https://forge.example/o/r/pulls/1)."
  passed
}

@test "passes when stop_hook_active is true" {
  guard "Open [img](file:///tmp/x.png)." true
  passed
}

@test "reads the transcript when the input has no last_assistant_message" {
  t="$BATS_TEST_TMPDIR/t.jsonl"
  jq -cn '{type: "assistant", message: {content: [{type: "text", text: "Old reply."}]}}' > "$t"
  jq -cn '{type: "assistant", message: {content: [{type: "text", text: "Open [i](/tmp/z.png)."}]}}' >> "$t"
  jq -cn --arg p "$t" '{transcript_path: $p}' > "$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
  blocked /tmp/z.png
}

@test "passes an input with no reply" {
  run python3 "$SCRIPT" <<< '{}'
  passed
}

@test "passes an input that is not JSON" {
  run python3 "$SCRIPT" <<< 'not json'
  passed
}

@test "skips a transcript line that is not an object" {
  t="$BATS_TEST_TMPDIR/t.jsonl"
  echo '[1, 2]' > "$t"
  jq -cn '{type: "assistant", message: {content: [{type: "text", text: "Open [i](/tmp/z.png)."}]}}' >> "$t"
  jq -cn --arg p "$t" '{transcript_path: $p}' > "$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
  blocked /tmp/z.png
}

@test "works with TMPDIR unset" {
  jq -cn '{last_assistant_message: "See [a](/tmp/x.png)."}' > "$BATS_TEST_TMPDIR/in.json"
  run env -u TMPDIR python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
  blocked /tmp/x.png
  jq -cn '{last_assistant_message: "See [a](/scratch/t/x.png)."}' > "$BATS_TEST_TMPDIR/in.json"
  run env -u TMPDIR python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
  passed
}

@test "names the full path of an angle-bracket link target with a space" {
  guard "See [x](</tmp/my file.png>)."
  blocked "/tmp/my file.png"
}

@test "blocks a file URL with the localhost host" {
  guard "See [x](file://localhost/tmp/a.png)."
  blocked /tmp/a.png
}

@test "blocks a link to the temporary folder itself" {
  guard "See [x](/tmp)."
  blocked /tmp
}
