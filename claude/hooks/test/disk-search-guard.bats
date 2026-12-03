#!/usr/bin/env bats
# Tests for claude/hooks/disk-search-guard.py.
# Run: bats claude/hooks/test/

SCRIPT="$BATS_TEST_DIRNAME/../disk-search-guard.py"

# guard COMMAND [CWD]: run the hook on a Bash tool call with COMMAND, in CWD.
guard() {
  jq -cn --arg c "$1" --arg d "${2:-/tmp}" \
    '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' > "$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
}

# tool NAME INPUT [CWD]: run the hook on a call of the tool NAME with the JSON INPUT.
tool() {
  jq -cn --arg t "$1" --argjson i "$2" --arg d "${3:-/tmp}" \
    '{tool_name: $t, cwd: $d, tool_input: $i}' > "$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
}

refused() {
  [ "$status" -eq 2 ] || { echo "status $status, output: $output"; return 1; }
  [[ "$output" == *"searches the whole disk"* ]]
}

allowed() {
  [ "$status" -eq 0 ] || { echo "status $status, output: $output"; return 1; }
  [ -z "$output" ]
}

@test "refuses find /" {
  guard "find / -name token"
  refused
}

@test "refuses find / with no other argument" {
  guard "find /"
  refused
}

@test "refuses sudo find /" {
  guard "sudo find / -name '*.hcl'"
  refused
}

@test "refuses find / after the options of sudo" {
  guard "sudo -u root -E find / -name token"
  refused
}

@test "refuses find . after cd /" {
  guard "cd / && find . -name token"
  refused
}

@test "refuses find with no path after cd /" {
  guard "cd /; find -name token"
  refused
}

@test "refuses find . when the shell is in /" {
  guard "find . -name token" /
  refused
}

@test "refuses fd . /" {
  guard "fd . /"
  refused
}

@test "refuses fdfind with a pattern and /" {
  guard "fdfind -H token /"
  refused
}

@test "refuses fd --search-path /" {
  guard "fd token --search-path /"
  refused
}

@test "refuses fd --search-path=/" {
  guard "fd token --search-path=/"
  refused
}

@test "refuses fd with no path after cd /" {
  guard "cd / && fd token"
  refused
}

@test "refuses rg --files /" {
  guard "rg --files /"
  refused
}

@test "refuses rg PATTERN /" {
  guard "rg -i token /"
  refused
}

@test "refuses rg -e PATTERN /" {
  guard "rg -e token /"
  refused
}

@test "refuses rg with no path after cd /" {
  guard "cd / && rg token"
  refused
}

@test "refuses grep -r PATTERN /" {
  guard "grep -rn token /"
  refused
}

@test "refuses grep --recursive PATTERN /" {
  guard "grep --recursive token /"
  refused
}

@test "refuses ag PATTERN /" {
  guard "ag token /"
  refused
}

@test "refuses ls -R /" {
  guard "ls -laR /"
  refused
}

@test "refuses tree /" {
  guard "tree -L 9 /"
  refused
}

@test "refuses root paths in other forms" {
  for p in // /. /./ /.. '/*' '/.*' '~/../..' '$HOME/../..'; do
    guard "find $p -name token"
    refused || { echo "path $p"; return 1; }
  done
}

@test "refuses find / in bash -c" {
  guard "bash -c 'find / -name token'"
  refused
}

@test "refuses find / in a rex run" {
  guard "rex run -s main --label t --cwd /tmp --json -- ~/.bin/rex-starter BLOCK ~/.bin/when-free find / -name token"
  refused
}

@test "refuses find / after rex-starter --name in a rex run" {
  guard "rex run -s main --label t --json -- ~/.bin/rex-starter --name 'web job' BLOCK find / -name token"
  refused
}

@test "refuses find / after timeout, nice and xargs" {
  for c in "timeout 60 find / -name token" "nice -n 10 find /" "ls | xargs -n1 find /"; do
    guard "$c"
    refused || { echo "command $c"; return 1; }
  done
}

@test "refuses find / in a command substitution" {
  guard 'x="$(find / -name token)"; echo "$x"'
  refused
}

@test "refuses find / in backticks" {
  guard 'echo `find / -name token`'
  refused
}

@test "refuses find / on the second line" {
  guard "$(printf 'cd /tmp\nfind / -name token')"
  refused
}

@test "names the command in the message" {
  guard "sudo find / -name token"
  refused
  [[ "$output" == *"find /"* ]]
}

@test "allows find in a named folder" {
  guard "find /etc -name '*.conf'"
  allowed
}

@test "allows find . in a folder that is not /" {
  guard "find . -name token" /home
  allowed
}

@test "allows find . after cd to another folder" {
  guard "cd / && cd etc && find . -name token"
  allowed
}

@test "allows a relative path after cd /" {
  guard "cd / && find etc -name token"
  allowed
}

@test "allows rg with the pattern /" {
  guard "rg / notes.md"
  allowed
}

@test "allows rg that reads a pipe in /" {
  guard "cat notes.md | rg token" /
  allowed
}

@test "allows grep without -r in /" {
  guard "grep token /etc/hosts" /
  allowed
}

@test "allows grep -r in a named folder" {
  guard "grep -rn token /etc"
  allowed
}

@test "allows ls / and ls -la /" {
  guard "ls -la /"
  allowed
}

@test "allows du and df on /" {
  guard "df -h / && du -sh /var"
  allowed
}

@test "allows find / in text that runs no find" {
  guard "echo find / && git commit -m 'find / is slow'"
  allowed
}

@test "allows fd with -x after a named folder" {
  guard "fd -e md . /tmp -x grep -l token /"
  allowed
}

@test "allows a call that it cannot parse" {
  guard "echo 'unclosed"
  allowed
}

@test "allows an input with no command" {
  echo '{"tool_name":"Bash","tool_input":{}}' > "$BATS_TEST_TMPDIR/in.json"
  run python3 "$SCRIPT" < "$BATS_TEST_TMPDIR/in.json"
  allowed
}

@test "refuses the Grep tool on /" {
  tool Grep '{"pattern": "token", "path": "/"}'
  refused
}

@test "refuses the Grep tool with no path in /" {
  tool Grep '{"pattern": "token"}' /
  refused
}

@test "refuses the Glob tool on /" {
  tool Glob '{"pattern": "**/token", "path": "/"}'
  refused
}

@test "refuses the Glob tool with an absolute pattern from /" {
  tool Glob '{"pattern": "/**/token"}'
  refused
}

@test "allows the Grep tool in a named folder" {
  tool Grep '{"pattern": "token", "path": "/etc"}' /
  allowed
}

@test "allows the Glob tool with an absolute pattern in a named folder" {
  tool Glob '{"pattern": "/etc/**/*.conf"}'
  allowed
}

@test "refuses find . after cd with no folder when HOME is /" {
  HOME=/ guard "cd && find . -name token"
  refused
}

@test "allows find . after cd - when HOME is /" {
  HOME=/ guard "cd - && find . -name token"
  allowed
}

@test "allows a search command in single quotes" {
  guard "git commit -m 'claude: refuse \`find /\` in a hook'"
  allowed
  guard "echo '\$(find /)'"
  allowed
}

@test "allows a search command in a heredoc body" {
  guard "$(printf '%s\n' 'gh pr create --body "$(cat <<'"'"'EOF'"'"'' 'The hook refuses `rg --files /` now.' 'EOF' ')"')"
  allowed
  guard "$(printf '%s\n' "cat > notes.md <<'EOF'" 'find / -name x is slow' 'EOF')"
  allowed
}

@test "refuses a search after a heredoc" {
  guard "$(printf '%s\n' "cat > notes.md <<-EOF" 'text' '	EOF' 'find / -name x')"
  refused
}

@test "allows a heredoc line that starts with rg in /" {
  guard "$(printf '%s\n' "cat > notes.md <<EOF" 'rg is fast' 'EOF')" /
  allowed
}

@test "refuses find / in a double-quoted substitution" {
  guard 'git commit -m "files: $(find / -name x)"'
  refused
}

@test "allows escaped backticks in double quotes" {
  guard 'git commit -m "refuse \`find /\` now"'
  allowed
}

@test "refuses find / after a comment that ends in a semicolon" {
  guard "$(printf '%s\n' 'echo x # comment;' 'find / -name x')"
  refused
}

@test "refuses grep -r with a quoted pattern that starts with #" {
  guard 'grep -r "#TODO" /'
  refused
}

@test "refuses rg with a redirection in /" {
  guard "rg foo 2>/dev/null" /
  refused
  guard "rg foo >out.txt 2>&1" /
  refused
}

@test "allows command -v in /" {
  guard "command -v tree" /
  allowed
}

@test "allows a search after a cd in a subshell" {
  guard "(cd / && ls); rg foo"
  allowed
}

@test "allows a search after popd" {
  guard "pushd / >/dev/null; popd; rg foo"
  allowed
}

@test "refuses find / after the options of bash" {
  guard 'bash -o pipefail -c "find / -name x"'
  refused
  guard 'bash --login -c "find / -name x"'
  refused
  guard 'bash -euo pipefail -c "find / -name x"'
  refused
}

@test "refuses ag -G with a pattern in /" {
  guard "ag -G py foo" /
  refused
}

@test "refuses find . after env -C /" {
  guard "env -C / find ."
  refused
}

@test "refuses grep -r with no path after a pipe in /" {
  guard "ls | grep -r foo" /
  refused
}

@test "refuses the Glob tool with a relative pattern that climbs to /" {
  tool Glob '{"pattern": "../../**/x"}' /home/awea
  refused
}

@test "allows the Glob tool with a relative pattern in a folder" {
  tool Glob '{"pattern": "../**/x"}' /home/awea
  allowed
}
