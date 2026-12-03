# shellcheck shell=bash
# The terminal layer of the board-orchestrator scripts: Rex only. lib.sh sources this file
# after it sets REX. Each term_X function calls rex_X. A terminal address is a Rex block ID
# ("block:..." or its last 8 hex digits).

# term_self: the address of the terminal of the caller.
term_self() { printf '%s\n' "${REX_BLOCK:-}"; }

# Calls with an address.
term_get() { rex_get "$@"; }
term_label() { rex_label "$@"; }
term_send() { rex_send "$@"; }
# term_tell NAME TEXT, term_post NAME TEXT and term_waiting NAME: the outbox of the board
# of the name NAME (BOARD:orchestrator or BOARD:SLUG). See outbox_add.
term_tell() { outbox_add "$1" "$(_rex_tag "$2")"; }
term_post() { outbox_add "$1" "$2"; }
term_waiting() { outbox_waiting "$1"; }
# term_prompt_state ADDR: empty, typed or none. See rex_prompt_state.
term_prompt_state() { rex_prompt_state "$@"; }
term_read() { rex_read "$@"; }
term_wait() { rex_wait "$@"; }
term_park() { rex_park "$@"; }
term_kill() { rex_kill "$@"; }
term_rm() { rex_rm "$@"; }
term_focus_agent() { rex_focus_agent "$@"; }
term_focus_pane() { rex_focus_pane "$@"; }
term_space_close() { rex_space_close "$@"; }

# Calls with no address.
term_names() { rex_names; }
term_ping() { rex_ping; }
term_run_worker() { rex_run_worker "$@"; }
term_space_new() { rex_space_new "$@"; }
term_tell_cmd() { rex_tell_cmd "$@"; }
term_tell_rule() { rex_tell_rule; }

# The Rex versions. A Rex block ID is "block:<uuid>". The short form is its last 8
# characters. A record in $(state_dir)/rex/<block ID>.json keeps the labels of the block:
# {board, role, session, typed, rex_session, window, name}.
# _rex_api METHOD JSON: call a method of the Rex control API.
_rex_api() { "${REX[@]}" api call "$1" "$2" 2>/dev/null; }

# _rex_rec_file BLOCK: the path of the record of the full block ID BLOCK.
_rex_rec_file() { printf '%s/rex/%s.json\n' "$(state_dir)" "$1"; }

# _rex_blocks: one JSON line {session_id, block_id, window_id} for each live terminal block
# of each session.
_rex_blocks() {
  local s
  for s in $(_rex_api session.list '{}' | jq -r '.sessions[]?.session_id'); do
    _rex_api session.list_blocks "$(jq -cn --arg s "$s" '{session_id: $s}')" |
      jq -c --arg s "$s" '.blocks[]? | select(.creator_name == "com.superlogical.terminal")
        | {session_id: $s, block_id, window_id}'
  done
}

# rex_short ADDR: the last 8 characters of the block ID.
rex_short() { printf '%s\n' "${1: -8}"; }

# rex_full ADDR: the full block ID of a full ID or of an 8-hex suffix. The record file names
# come first, then the live blocks, then the workers file: the record and the block of an
# exited worker can be gone. Exit 1 when there is none.
rex_full() {
  local f full
  [ -n "$1" ] || return 1
  case "$1" in
    block:*) printf '%s\n' "$1"; return 0 ;;
  esac
  for f in "$(state_dir)"/rex/*"$1".json; do
    [ -f "$f" ] || continue
    full=$(basename "$f" .json)
    printf '%s\n' "$full"
    return 0
  done
  full=$(_rex_blocks | jq -r --arg s "$1" 'select(.block_id | endswith($s)) | .block_id' | head -1)
  if [ -z "$full" ] && [ -f "$(state_dir)/workers" ]; then
    full=$(awk -F '\t' -v s="$1" '$1 ~ /^block:/ && substr($1, length($1) - 7) == s { a = $1 } END { print a }' \
      "$(state_dir)/workers")
  fi
  [ -n "$full" ] || return 1
  printf '%s\n' "$full"
}

# _rex_live SESSION BLOCK: exit 0 when session.list_blocks has the block.
_rex_live() {
  _rex_api session.list_blocks "$(jq -cn --arg s "$1" '{session_id: $s}')" |
    jq -e --arg b "$2" 'any(.blocks[]?; .block_id == $b)' >/dev/null 2>&1
}

# _rex_gone SESSION BLOCK: exit 0 only when Rex answers and SESSION does not list the full
# block ID BLOCK. A failed call is not a gone block.
_rex_gone() {
  local blocks
  blocks=$(_rex_api session.list_blocks "$(jq -cn --arg s "$1" '{session_id: $s}')") || return 1
  jq -e '.blocks | type == "array"' <<<"$blocks" >/dev/null 2>&1 || return 1
  ! jq -e --arg b "$2" 'any(.blocks[]; .block_id == $b)' <<<"$blocks" >/dev/null 2>&1
}

# rex_session_of ADDR: the Rex session of the block. The record first, then a search.
rex_session_of() {
  local full session
  full=$(rex_full "$1") || return 1
  if [ -f "$(_rex_rec_file "$full")" ]; then
    session=$(jq -r '.rex_session // empty' "$(_rex_rec_file "$full")" 2>/dev/null)
    if [ -n "$session" ]; then printf '%s\n' "$session"; return 0; fi
  fi
  session=$(_rex_blocks | jq -r --arg b "$full" 'select(.block_id == $b) | .session_id' | head -1)
  [ -n "$session" ] || return 1
  printf '%s\n' "$session"
}

# rex_record ADDR: the JSON of the record. Exit 1 when there is none or the block is gone.
rex_record() {
  local full session
  full=$(rex_full "$1") || return 1
  [ -f "$(_rex_rec_file "$full")" ] || return 1
  session=$(rex_session_of "$full") || return 1
  _rex_live "$session" "$full" || return 1
  cat "$(_rex_rec_file "$full")"
}

# rex_record_set BLOCK JSON: merge JSON into the record, and make it when there is none.
rex_record_set() {
  local full file old
  full=$(rex_full "$1") || return 1
  file=$(_rex_rec_file "$full")
  mkdir -p "$(dirname "$file")"
  old=$(cat "$file" 2>/dev/null || printf '{}')
  if jq -c --argjson n "$2" '. + $n' <<<"$old" >"$file.tmp.$$"; then
    mv "$file.tmp.$$" "$file"
  else
    rm -f "$file.tmp.$$"
    return 1
  fi
}

# rex_record_rm BLOCK: delete the record.
rex_record_rm() {
  local full
  full=$(rex_full "$1") || full=$1
  rm -f "$(_rex_rec_file "$full")"
}

# _rex_method SESSION BLOCK METHOD: the JSON of a terminal method of the block.
_rex_method() {
  _rex_api block.method "$(jq -cn --arg s "$1" --arg b "$2" --arg m "$3" \
    '{session_id: $s, block_id: $b, method: $m}')"
}

# REX_TOP_JQ: the jq function top, the first process of a pane in the answer of
# block.method process. On Linux that is the child: the command of the pane, or its shell.
# On macOS, Rex starts the shell of a pane through /usr/bin/login: the child is login, and
# the first process is the one under it. ancestors lists the processes from the child down
# to the parent of the foreground: the process under login is ancestors[1], or the
# foreground itself when login is its parent.
# shellcheck disable=SC2034 # dispatch.sh uses it.
REX_TOP_JQ='def top: if .child.path == "/usr/bin/login" then (.ancestors[1] // .foreground) else .child end;'

# rex_get ADDR: the answers of Rex in the shape of the old get JSON. Exit 1 when the block is gone.
rex_get() {
  local full session proc st rec
  full=$(rex_full "$1") || return 1
  session=$(rex_session_of "$full") || return 1
  _rex_live "$session" "$full" || return 1
  proc=$(_rex_method "$session" "$full" process) || return 1
  st=$(_rex_method "$session" "$full" program_status) || st='{}'
  rec=$(cat "$(_rex_rec_file "$full")" 2>/dev/null) || rec='{}'
  # Claude reports its version as the process name, so the name comes from the path.
  # The status: the root record of the agent (no id). Claude keeps it on working while a
  # background shell or subagent runs, also when its turn ended. The record "turn" of
  # claude/hooks/turn-status.sh then tells that the agent waits for the user: done.
  jq -cn --arg a "$full" --argjson p "$proc" --argjson st "$st" --argjson r "$rec" "$REX_TOP_JQ"'
    def base: split("/") | last;
    def agent_status: [.records[]? | select(.app != null)] as $all
      | ([$all[] | select(.id == null)][0] // [$all[] | select(.id != "turn")][0]) as $root
      | if $root == null then {}
        elif $root.state == "working" and any($all[]; .id == "turn") then {app: $root.app, state: "done"}
        else {app: $root.app, state: $root.state} end;
    {address: $a, state: "live",
     pid: ($p | top.pid),
     # An ancestor entry has a path and no invoked_path: take the path on macOS only.
     argv: [$p | if .child.path == "/usr/bin/login" then (top | .invoked_path // .path)
       else .child.invoked_path end],
     foreground: {name: ($p.foreground.invoked_path // "" | base), pid: $p.foreground.pid},
     status: ($st | agent_status),
     labels: {board: $r.board, "board.role": $r.role, "board.session": $r.session,
              "board.typed": $r.typed} | with_entries(select(.value != null))}'
}

# rex_names: the window labels of the session of the caller.
rex_names() {
  _rex_api session.view "$(jq -cn --arg s "${REX_SESSION:-}" '{session_id: $s}')" |
    jq -r '.windows[]?.label // empty' 2>/dev/null
}

# rex_label ADDR KEY=VALUE...: board, board.role, board.session and board.typed go into the record.
rex_label() {
  local addr=$1 kv key field
  shift
  for kv in "$@"; do
    key=${kv%%=*}
    case "$key" in
      board) field=board ;;
      board.role) field=role ;;
      board.session) field=session ;;
      board.typed) field=typed ;;
      *) continue ;;
    esac
    rex_record_set "$addr" "$(jq -cn --arg f "$field" --arg v "${kv#*=}" '{($f): $v}')"
  done
}

# _rex_target ADDR: set the variables full and session for the block.
_rex_target() {
  full=$(rex_full "$1") || return 1
  session=$(rex_session_of "$full") || return 1
}

# rex_send ADDR TEXT: type TEXT and Enter. rex send types the raw bytes, and a newline
# submits the line before it. So a TEXT with a newline goes as one bracketed paste: zsh and
# Claude Code then keep it as one input until the Enter. Exit 1 when the text did not go,
# exit 2 when the text went and the Enter did not.
rex_send() {
  local full session text=$2
  _rex_target "$1" || return 1
  case "$text" in
    *$'\n'* | *$'\r'*) text=$'\e[200~'"$text"$'\e[201~' ;;
  esac
  "${REX[@]}" send -s "$session" -b "$full" -- "$text" >/dev/null || return 1
  "${REX[@]}" send-key -s "$session" -b "$full" enter >/dev/null || return 2
}

# _rex_tag TEXT: TEXT tagged with the sender, as a message to an agent.
_rex_tag() {
  local self short name board
  self=$(term_self)
  short=$(rex_short "$self")
  board=${BOARD:-$(rex_record "$self" | jq -r '.board // empty')}
  name=${BOARD_NAME:-$(board_slug "$board")-orchestrator}
  printf '<rex from="%s %s">%s</rex>' "$short" "$name" "$1"
}

# rex_message ADDR TEXT: a message to an agent, tagged with the sender.
rex_message() { rex_send "$1" "$(_rex_tag "$2")"; }

# A message to an agent waits in the outbox of the board of the agent. rex send types the
# text at the cursor, and its Enter sends the text of the user with it. The mailbox of the
# switchboard service reads the input box of Claude Code and sends the outbox. While the
# service is down, the messages wait in the outbox.

# outbox_file BOARD: the outbox file of BOARD. One JSON line for each message: {to: name,
# text, at: epoch seconds}, and optional from and receipt names.
outbox_file() { printf '%s/rex/outbox-%s.jsonl\n' "$(state_dir)" "$(board_slug "$1")"; }

# name_of ADDR: the name of the block ADDR. BOARD:orchestrator when the record
# orchestrator-BOARD names the block, else BOARD:NAME from the last workers line of the
# block. Exit 1 when the block has no name.
name_of() {
  local short f addr line
  [ -n "$1" ] || return 1
  short=$(rex_short "$1")
  for f in "$(state_dir)"/orchestrator-*; do
    [ -f "$f" ] || continue
    addr=$(cut -f1 "$f")
    [ -n "$addr" ] && [ "$(rex_short "$addr")" = "$short" ] || continue
    printf '%s:orchestrator\n' "${f##*/orchestrator-}"
    return 0
  done
  f="$(state_dir)/workers"
  [ -f "$f" ] || return 1
  line=$(awk -F '\t' -v s="$short" 'substr($1, length($1) - 7) == s { line = $0 } END { if (line != "") print line }' "$f")
  [ -n "$line" ] || return 1
  printf '%s:%s\n' "$(board_slug "$(cut -f3 <<<"$line")")" "$(cut -f7 <<<"$line")"
}

# self_name: the name of the block of the caller (REX_BLOCK), else nothing.
self_name() { [ -z "${REX_BLOCK:-}" ] || name_of "$REX_BLOCK" || true; }

# switchboard_socket: the path of the socket of the switchboard service. The app had the
# name "board" before: until "make install" of switchboard, the old service listens on
# board.sock. So when switchboard.sock is not a socket and board.sock is, use board.sock.
switchboard_socket() {
  local dir=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}
  dir=${dir%/}
  if [ -n "${SWITCHBOARD_SOCKET:-}" ]; then
    printf '%s\n' "$SWITCHBOARD_SOCKET"
  elif [ ! -S "$dir/switchboard.sock" ] && [ -S "$dir/board.sock" ]; then
    printf '%s\n' "$dir/board.sock"
  else
    printf '%s\n' "$dir/switchboard.sock"
  fi
}

# switchboard_mailbox BOARD: exit 0 when the switchboard service runs the mailbox of
# BOARD. The service delivers the outbox and makes the worker notices then. A missing
# socket, a refused connect, a close with no line, or a time-out (1 s) gives exit 1.
switchboard_mailbox() {
  local req reply
  req=$(jq -cn --arg s "$1" '{v:1, mailbox:$s}') || return 1
  reply=$(perl -MIO::Socket::UNIX -e '
    my ($path, $req) = @ARGV;
    $SIG{ALRM} = sub { exit 1 };
    alarm 1;
    my $s = IO::Socket::UNIX->new(Peer => $path, Timeout => 1) or exit 1;
    $s->timeout(1);
    print $s "$req\n";
    my $line = <$s>;
    exit 1 unless defined $line;
    print $line;
  ' "$(switchboard_socket)" "$req" 2>/dev/null) || return 1
  jq -e '.mailbox == true' <<<"$reply" >/dev/null 2>&1
}

# _rex_lock FILE and _rex_unlock FILE: a lock on FILE, as the folder FILE.lock with the pid
# of the holder in FILE.lock/pid. mkdir works on Linux and macOS, flock does not. A lock
# whose holder is dead is stale. A lock with no pid yet is stale after one minute. The
# lock takes BOARD_OUTBOX_LOCK_TRIES tries (default 100), 0.1 s apart. The unlock removes
# only a lock of the caller, so a second unlock (a trap) never removes the lock of another.
_rex_lock() {
  local lock="$1.lock" i=0 pid=""
  until mkdir "$lock" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt "${BOARD_OUTBOX_LOCK_TRIES:-100}" ]; then
      printf 'dispatch: the queue %s is locked by %s.\n' "$1" "${pid:-?}" >&2
      return 1
    fi
    pid=$(cat "$lock/pid" 2>/dev/null || true)
    if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } ||
      { [ -z "$pid" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; }; then
      # Read the pid again: another caller can have taken the lock meanwhile.
      [ "$(cat "$lock/pid" 2>/dev/null || true)" != "$pid" ] || rm -rf "$lock"
      continue
    fi
    sleep 0.1
  done
  printf '%s\n' "${BASHPID:-$$}" >"$lock/pid"
}
_rex_unlock() {
  [ "$(cat "$1.lock/pid" 2>/dev/null || true)" != "${BASHPID:-$$}" ] || rm -rf "$1.lock"
}

# outbox_add TO TEXT [RECEIPT]: add TEXT for the name TO to the outbox of the board of
# TO. The line has the name of the sender as from, when it has one, and RECEIPT when it is
# given: the mailbox then sends a "delivered" line to RECEIPT. When the mailbox of the
# switchboard service does not answer, stderr says that TEXT waits. Exit 1 when the lock
# fails, or when TO is not a name BOARD:X.
outbox_add() {
  local board=${1%%:*} file from
  [[ $1 == ?*:?* ]] || return 1
  file=$(outbox_file "$board")
  from=$(self_name)
  mkdir -p "${file%/*}"
  _rex_lock "$file" || return 1
  jq -cn --arg t "$1" --arg x "$2" --arg f "$from" --arg r "${3:-}" --argjson at "$(date +%s)" \
    '{to: $t, text: $x, at: $at} + (if $f != "" then {from: $f} else {} end)
      + (if $r != "" then {receipt: $r} else {} end)' >>"$file"
  _rex_unlock "$file"
  # A board with no orchestrator record does not run, so the service has no mailbox for
  # it. The line waits for the next start of that board: that is no fault.
  [ -f "$(record_file "$board")" ] || return 0
  switchboard_mailbox "$(board_slug "$board")" ||
    printf 'dispatch: the switchboard service does not answer. The message waits in the queue.\n' >&2
}

# outbox_waiting TO: exit 0 when the outbox has a line for the name TO.
outbox_waiting() {
  local file
  file=$(outbox_file "${1%%:*}")
  [ -s "$file" ] || return 1
  jq -enR --arg t "$1" '[inputs | fromjson? | select(type == "object" and .to == $t)] | length > 0' \
    "$file" >/dev/null 2>&1
}

# rex_prompt_state ADDR: the input box of the Claude Code in ADDR. empty: the box shows no
# typed text. typed: it shows typed text. none: no input box, for example in a dialog. The
# box is the lines between the last two rule lines that start with the prompt sign. A rule
# line starts with a run of ─: the top one can end with a label, such as the session name.
# Claude Code shows a suggestion as dim text in the box: the check skips dim text, so it
# reads the VT format, not the text format.
rex_prompt_state() {
  local full session
  if ! _rex_target "$1"; then printf 'none\n'; return 0; fi
  "${REX[@]}" capture -s "$session" -b "$full" --format vt 2>/dev/null | perl -e '
    my @all; my @text;
    while (defined(my $l = <STDIN>)) {
      $l =~ s/[\r\n]//g;
      my ($dim, $a, $t) = (0, "", "");
      while (length $l) {
        if ($l =~ s/^\e\[([0-9;:]*)m//) {
          my @p = split /[;:]/, $1, -1;
          @p = (0) unless @p;
          while (@p) {
            my $x = shift @p;
            $x = 0 if $x eq "";
            if ($x == 38 || $x == 48 || $x == 58) {
              my $k = shift(@p) // 0;
              splice @p, 0, ($k == 5 ? 1 : $k == 2 ? 3 : 0);
            } elsif ($x == 0 || $x == 22) { $dim = 0 }
            elsif ($x == 2) { $dim = 1 }
          }
        } elsif ($l =~ s/^\e\[(\d*)C//) {
          my $n = $1 eq "" ? 1 : $1;
          $a .= " " x $n; $t .= " " x $n;
        } elsif ($l =~ s/^\e\[[0-9;?:<=>]*[ -\/]*[@-~]//) {
        } elsif ($l =~ s/^\e[\]P_^].*?(?:\a|\e\\|$)//) {
        } elsif ($l =~ s/^\e.?//) {
        } else {
          $l =~ s/^([^\e]+)//;
          $a .= $1;
          $t .= $1 unless $dim;
        }
      }
      push @all, $a; push @text, $t;
    }
    my @r = grep { $all[$_] =~ /^\s*(?:\xe2\x94\x80){8,}/ } 0 .. $#all;
    for (my $i = $#r - 1; $i >= 0; $i--) {
      my ($top, $end) = ($r[$i], $r[$i + 1]);
      next unless $end > $top + 1 && $all[$top + 1] =~ /^\s*\xe2\x9d\xaf/;
      my $box = join " ", @text[$top + 1 .. $end - 1];
      $box =~ s/\xe2\x9d\xaf//;
      $box =~ s/\xc2\xa0/ /g;
      print $box =~ /\S/ ? "typed\n" : "empty\n";
      exit 0;
    }
    print "none\n";
  '
}

rex_read() {
  local full session
  _rex_target "$1" || return 1
  "${REX[@]}" capture -s "$session" -b "$full" 2>/dev/null
}

# rex_wait ADDR SECONDS: print exit when the block is gone, status when the agent does not
# work, timeout after SECONDS. It never prints message.
rex_wait() {
  local start=$SECONDS json state
  while :; do
    if ! json=$(rex_get "$1"); then printf 'exit\n'; return 0; fi
    state=$(jq -r '.status.state // empty' <<<"$json")
    if [ "$state" != working ]; then printf 'status\n'; return 0; fi
    if [ $((SECONDS - start)) -ge "$2" ]; then printf 'timeout\n'; return 0; fi
    sleep "${BOARD_REX_POLL:-2}"
  done
}

rex_park() { :; }

rex_kill() {
  local full session
  _rex_target "$1" || return 1
  _rex_api block.close "$(jq -cn --arg s "$session" --arg b "$full" '{session_id: $s, block_id: $b}')" >/dev/null
}

rex_rm() { rex_record_rm "$1"; }

# rex_ping: exit 1 and a message on stderr when Rex does not answer.
rex_ping() {
  local err
  err=$("${REX[@]}" server status 2>&1 >/dev/null) || {
    printf 'rex does not answer: %s\n' "${err%%$'\n'*}" >&2
    return 1
  }
}

# rex_run_worker CWD NAME BOARD SESSION -- CMD...: start a worker window. Print its block ID.
rex_run_worker() {
  local cwd=$1 name=$2 board=$3 session=$4 out window block
  if [ "${5:-}" != "--" ]; then
    printf 'term: rex_run_worker needs -- before the command\n' >&2
    return 2
  fi
  shift 5
  out=$("${REX[@]}" window new -s "${REX_SESSION:-}" --cwd "$cwd" --focus=false --json "$name" -- \
    env "BOARD=$board" BOARD_ROLE=worker "BOARD_SESSION=$session" "BOARD_NAME=$name" \
    "BOARD_ORCHESTRATOR=${REX_BLOCK:-}" "$@") || return 1
  window=$(jq -r '.window_id // empty' <<<"$out")
  block=$(jq -r '.block_ids[0] // empty' <<<"$out")
  [ -n "$block" ] || return 1
  rex_record_set "$block" "$(jq -cn --arg b "$board" --arg s "$session" --arg rs "${REX_SESSION:-}" \
    --arg w "$window" --arg n "$name" \
    '{board: $b, role: "worker", session: $s, rex_session: $rs, window: $w, name: $n}')"
  printf '%s\n' "$block"
}

# rex_show SESSION WINDOW: show the window to the client of the caller, when there is one.
rex_show() {
  [ -n "${REX_CLIENT:-}" ] || return 0
  "${REX[@]}" -C "$REX_CLIENT" "do" session.select \
    --args "$(jq -cn --arg s "$1" --arg w "$2" '{session_id: $s, window_id: $w}')" >/dev/null
}

# rex_space_new BOARD VAULT: open the session of the orchestrator. Print its block ID.
rex_space_new() {
  local out session window block
  out=$("${REX[@]}" new "$1 orchestrator" --window orchestrator --cwd "$2" --json) || return 1
  session=$(jq -r '.session_id // empty' <<<"$out")
  window=$(jq -r '.initial_windows[0].window_id // empty' <<<"$out")
  block=$(jq -r '.initial_windows[0].block_ids[0] // empty' <<<"$out")
  [ -n "$block" ] || return 1
  rex_record_set "$block" "$(jq -cn --arg b "$1" --arg s "$session" --arg w "$window" \
    '{board: $b, role: "orchestrator", rex_session: $s, window: $w}')"
  rex_show "$session" "$window" || true
  printf '%s\n' "$block"
}

# rex_focus_pane ADDR: show the window of the block and focus the block.
rex_focus_pane() {
  local full session window
  _rex_target "$1" || return 1
  window=$(jq -r '.window // empty' "$(_rex_rec_file "$full")" 2>/dev/null)
  if [ -z "$window" ]; then
    window=$(_rex_blocks | jq -r --arg b "$full" 'select(.block_id == $b) | .window_id' | head -1)
  fi
  rex_show "$session" "$window" || true
  _rex_api session.focus_block "$(jq -cn --arg s "$session" --arg b "$full" '{session_id: $s, block_id: $b}')" >/dev/null
}
rex_focus_agent() { rex_focus_pane "$@"; }

# rex_space_close ADDR: kill the session of ADDR, and delete the record of ADDR. Exit 2 when
# there is no session to close: the block is unknown or has no orchestrator record (a worker
# shares the session of the orchestrator). Exit 1 when the kill fails: the record stays.
# The record goes before the kill: when the caller runs in that session, the kill ends the
# caller.
rex_space_close() {
  local full session rec
  full=$(rex_full "$1") || return 2
  session=$(rex_session_of "$full") || return 2
  rec=$(cat "$(_rex_rec_file "$full")" 2>/dev/null) || return 2
  [ "$(jq -r '.role // empty' <<<"$rec" 2>/dev/null)" = orchestrator ] || return 2
  rm -f "$(_rex_rec_file "$full")"
  if ! "${REX[@]}" kill "$session" >/dev/null 2>&1; then
    printf '%s\n' "$rec" >"$(_rex_rec_file "$full")"
    return 1
  fi
}

# rex_tell_cmd TEXT: the command that a worker runs to send TEXT to its orchestrator. The
# path is absolute: the allow rule must match the command that the worker types.
rex_tell_cmd() { printf '%s/.claude/skills/board-orchestrator/dispatch.sh tell "%s"\n' "$HOME" "$1"; }

# rex_tell_rule: the allow rule for that command.
rex_tell_rule() { printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh tell *)\n' "$HOME"; }

# rex_ask_rules: the allow rules for dispatch.sh peers and dispatch.sh ask, one on each line.
rex_ask_rules() {
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh peers)\n' "$HOME"
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh ask *)\n' "$HOME"
}
