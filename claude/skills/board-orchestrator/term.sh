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
term_tell() { local t; t=$(_rex_tag "$2") || return 1; outbox_add "$1" "$t"; }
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
# HOST is the Rex host of a worker (empty: local). A failed call to a host gives one stderr line.
_rex_api() {
  local host=${3:-} out err
  if [ -z "$host" ]; then "${REX[@]}" api call "$1" "$2" 2>/dev/null; return; fi
  err=$(mktemp) || return 1
  out=$("${REX[@]}" -S "$host" api call "$1" "$2" 2>"$err") || {
    printf 'rex host %s: %s\n' "$host" "$(head -n 1 "$err")" >&2
    rm -f "$err"
    return 1
  }
  rm -f "$err"
  printf '%s\n' "$out"
}

# _rex HOST ARGS...: run rex, on the host HOST when it is not empty. A failed call to a host
# gives one stderr line with the host. A local call keeps its stderr, or drops it when
# _REX_QUIET is set.
_rex() {
  local host=$1 err rc
  shift
  if [ -z "$host" ]; then
    if [ -n "${_REX_QUIET:-}" ]; then "${REX[@]}" "$@" 2>/dev/null; else "${REX[@]}" "$@"; fi
    return
  fi
  err=$(mktemp) || return 1
  "${REX[@]}" -S "$host" "$@" 2>"$err" && rc=0 || rc=$?
  [ "$rc" -eq 0 ] || printf 'rex host %s: %s\n' "$host" "$(head -n 1 "$err")" >&2
  rm -f "$err"
  return "$rc"
}

# rex_host ADDR: the Rex host of the worker. With a vault, the card is the source of truth
# (ADR 0006 of switchboard): the token SHORT@HOST of the card (card_host). A card with no
# token (the docs remove it before close and resume-clear) falls back to the field host of
# the record. Nothing: local.
rex_host() {
  local full host
  if vault_path >/dev/null 2>&1; then
    host=$(card_host "$1")
    if [ -n "$host" ]; then
      printf '%s\n' "$host"
      return 0
    fi
  fi
  full=$(rex_full "$1") || return 0
  jq -r '.host // empty' "$(_rex_rec_file "$full")" 2>/dev/null || true
}

# rex_cp_from HOST REMOTE_ABS LOCAL: copy a file of the host to LOCAL.
rex_cp_from() { _rex "$1" cp ":$2" "$3"; }

# rex_cp_to HOST LOCAL REMOTE_ABS [-r]: copy a file (or with -r a folder) to the host.
rex_cp_to() {
  local host=$1 local_path=$2 remote=$3
  shift 3
  _rex "$host" cp "$@" "$local_path" ":$remote"
}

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

# _rex_live SESSION BLOCK [HOST]: exit 0 when session.list_blocks has the block.
_rex_live() {
  local blocks
  blocks=$(_rex_api session.list_blocks "$(jq -cn --arg s "$1" '{session_id: $s}')" "${3:-}") || return 1
  jq -e --arg b "$2" 'any(.blocks[]?; .block_id == $b)' <<<"$blocks" >/dev/null 2>&1
}

# _rex_gone SESSION BLOCK [HOST]: exit 0 only when Rex answers and SESSION does not list the full
# block ID BLOCK. A failed call is not a gone block.
_rex_gone() {
  local blocks
  blocks=$(_rex_api session.list_blocks "$(jq -cn --arg s "$1" '{session_id: $s}')" "${3:-}") || return 1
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
  _rex_live "$session" "$full" "$(rex_host "$full")" || return 1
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

# _rex_method SESSION BLOCK METHOD [HOST]: the JSON of a terminal method of the block.
_rex_method() {
  _rex_api block.method "$(jq -cn --arg s "$1" --arg b "$2" --arg m "$3" \
    '{session_id: $s, block_id: $b, method: $m}')" "${4:-}"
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
  local full session proc st rec host
  full=$(rex_full "$1") || return 1
  session=$(rex_session_of "$full") || return 1
  host=$(rex_host "$full")
  _rex_live "$session" "$full" "$host" || return 1
  proc=$(_rex_method "$session" "$full" process "$host") || return 1
  st=$(_rex_method "$session" "$full" program_status "$host") || st='{}'
  rec=$(cat "$(_rex_rec_file "$full")" 2>/dev/null) || rec='{}'
  # Claude reports its version as the process name, so the name comes from the path.
  # The status: the root record of the agent (no id). Claude keeps it on working while a
  # background shell or subagent runs, also when its turn ended. The record "turn" of
  # claude/hooks/turn-status.sh then tells that the agent waits for the user: done. The
  # record "watch" of zsh/pane-watch.zsh is the watched command of a shell, not an agent.
  jq -cn --arg a "$full" --argjson p "$proc" --argjson st "$st" --argjson r "$rec" "$REX_TOP_JQ"'
    def base: split("/") | last;
    def agent_status: [.records[]? | select(.app != null and .id != "watch")] as $all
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
  local full session host text=$2
  _rex_target "$1" || return 1
  host=$(rex_host "$full")
  case "$text" in
    *$'\n'* | *$'\r'*) text=$'\e[200~'"$text"$'\e[201~' ;;
  esac
  _rex "$host" send -s "$session" -b "$full" -- "$text" >/dev/null || return 1
  _rex "$host" send-key -s "$session" -b "$full" enter >/dev/null || return 2
}

# on_vm: true in a worker on a remote host: BOARD_VM is 1, and the state folder has no
# workers file and no orchestrator record (a sandbox VM), or BOARD_VM_TRUSTED is 1 (a trusted
# host, which can run boards too). A laptop worker that sets BOARD_VM is not on a VM, so it
# keeps the laptop checks. With BOARD_VM_TRUSTED it keeps the Rex sender check, and writes
# only the remote outbox (outbox_file), which no mailbox of its host reads.
on_vm() {
  [ "${BOARD_VM:-}" = 1 ] || return 1
  [ "${BOARD_VM_TRUSTED:-}" = 1 ] ||
    { [ ! -e "$(state_dir)/workers" ] && ! compgen -G "$(records_dir)/*" >/dev/null; }
}

# on_trusted: true in a worker on a trusted host.
on_trusted() { [ "${BOARD_VM_TRUSTED:-}" = 1 ] && on_vm; }

# rex_caller_block: REX_BLOCK, when Rex shows the caller in that block: the pid of the
# process child of the block is this shell or one of its ancestors. Else exit 1, no output.
# So a worker cannot send in the name of another block with a faked REX_BLOCK. A pass is
# kept in _rex_caller for the subshells of this process: a tell or an ask checks 3 to 5
# times. The file sets it empty, so a value from the env is never a pass.
_rex_caller=""
rex_caller_block() {
  local pid child n=0
  [ -n "${REX_SESSION:-}" ] && [ -n "${REX_BLOCK:-}" ] || return 1
  if [ -n "$_rex_caller" ] && [ "$_rex_caller" = "$$ $REX_SESSION $REX_BLOCK" ]; then
    printf '%s\n' "$REX_BLOCK"
    return 0
  fi
  # A VM worker: the laptop rebuilds and checks each line that it copies from the VM
  # (Switchboard.Mailbox.Pull), so the VM needs no check here. The laptop takes the lines
  # of a trusted host as they are: the Rex of that host shows its worker.
  if on_vm && ! on_trusted; then
    printf '%s\n' "$REX_BLOCK"
    return 0
  fi
  child=$(_rex_method "$REX_SESSION" "$REX_BLOCK" process 2>/dev/null | jq -r '.child.pid // empty' 2>/dev/null) || return 1
  [[ "$child" =~ ^[0-9]+$ ]] || return 1
  pid=$$
  while [ "$n" -lt 64 ] && [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 0 ]; do
    if [ "$pid" = "$child" ]; then
      _rex_caller="$$ $REX_SESSION $REX_BLOCK"
      printf '%s\n' "$REX_BLOCK"
      return 0
    fi
    pid=$(command -p ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') || return 1
    n=$((n + 1))
  done
  return 1
}

# clean_ctrl TEXT: TEXT with each control char (C0 other than newline and tab, DEL, C1)
# replaced by a space. The mailbox of the switchboard refuses a line with one of them.
clean_ctrl() {
  local out
  out=$(
    printf '%s' "$1" | jq -Rrs 'gsub("[\u0001-\u0008\u000b-\u001f\u007f-\u009f]"; " ")'
    printf x
  ) || return 1
  out=${out%x}
  printf '%s' "${out%$'\n'}"
}

# _rex_tag TEXT: TEXT tagged with the sender, as a message to an agent. The name of the
# sender comes from the state files, not from BOARD_NAME, which a worker can set: the slug
# of its workers line, or BOARD-orchestrator for an orchestrator. On a VM, the laptop
# rebuilds the tag (Switchboard.Mailbox.Pull), so BOARD_NAME stays. Exit 1 and no output
# when Rex does not show the caller in REX_BLOCK, or when the block has no name.
_rex_tag() {
  local self short name board text
  self=$(rex_caller_block) || return 1
  if on_vm; then
    board=${BOARD:-$(rex_record "$self" | jq -r '.board // empty')}
    name=${BOARD_NAME:-$(board_slug "$board")-orchestrator}
  elif name=$(name_of "$self"); then
    case "$name" in
      *:orchestrator) name="${name%%:*}-orchestrator" ;;
      *) name=${name#*:} ;;
    esac
  else
    # An orchestrator before its record (records_dir): the board of its block record.
    board=$(rex_record "$self" | jq -r 'select(.role == "orchestrator") | .board // empty') || board=""
    [ -n "$board" ] || return 1
    name="$(board_slug "$board")-orchestrator"
  fi
  text=$(
    clean_ctrl "$1"
    printf x
  )
  text=${text%x}
  short=$(rex_short "$self")
  printf '<rex from="%s %s">%s</rex>' "$short" "$name" "$text"
}

# rex_message ADDR TEXT: a message to an agent, tagged with the sender.
rex_message() { local t; t=$(_rex_tag "$2") || return 1; rex_send "$1" "$t"; }

# A message to an agent waits in the outbox of the board of the agent. rex send types the
# text at the cursor, and its Enter sends the text of the user with it. The mailbox of the
# switchboard service reads the input box of Claude Code and sends the outbox. While the
# service is down, the messages wait in the outbox.

# outbox_file BOARD: the outbox file of BOARD. One JSON line for each message: {to: name,
# text, at: epoch seconds}, and optional from and receipt names.
# The laptop pulls the remote outbox of a worker on a trusted host: the mailbox of the host
# reads only outbox-BOARD.jsonl.
outbox_file() {
  local name=outbox
  ! on_trusted || name='remote-outbox'
  printf '%s/rex/%s-%s.jsonl\n' "$(state_dir)" "$name" "$(board_slug "$1")"
}

# name_of ADDR: the name of the block ADDR. BOARD:orchestrator when the record
# of BOARD (records_dir) names the block, else BOARD:NAME from the last workers line of the
# block. Exit 1 when the block has no name.
name_of() {
  local short f addr line
  [ -n "$1" ] || return 1
  short=$(rex_short "$1")
  for f in "$(records_dir)"/*; do
    [ -f "$f" ] || continue
    addr=$(cut -f1 "$f")
    [ -n "$addr" ] && [ "$(rex_short "$addr")" = "$short" ] || continue
    printf '%s:orchestrator\n' "${f##*/}"
    return 0
  done
  f="$(state_dir)/workers"
  [ -f "$f" ] || return 1
  line=$(awk -F '\t' -v s="$short" 'substr($1, length($1) - 7) == s { line = $0 } END { if (line != "") print line }' "$f")
  [ -n "$line" ] || return 1
  printf '%s:%s\n' "$(board_slug "$(cut -f3 <<<"$line")")" "$(cut -f7 <<<"$line")"
}

# self_name: the name of the block of the caller (see rex_caller_block), else nothing.
self_name() {
  local self
  self=$(rex_caller_block) || return 0
  name_of "$self" || true
}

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

# switchboard_ask REQUEST SECONDS: send the JSON line REQUEST to the switchboard service and
# print its answer line. A missing socket, a refused connect, a close with no line, or a
# time-out of SECONDS gives exit 1.
switchboard_ask() {
  perl -MIO::Socket::UNIX -e '
    my ($path, $req, $wait) = @ARGV;
    $SIG{ALRM} = sub { exit 1 };
    alarm $wait;
    my $s = IO::Socket::UNIX->new(Peer => $path, Timeout => $wait) or exit 1;
    $s->timeout($wait);
    print $s "$req\n";
    my $line = <$s>;
    exit 1 unless defined $line;
    print $line;
  ' "$(switchboard_socket)" "$1" "$2" 2>/dev/null
}

# switchboard_mailbox BOARD: exit 0 when the switchboard service runs the mailbox of
# BOARD. The service delivers the outbox and makes the worker notices then. A missing
# socket, a refused connect, a close with no line, or a time-out (1 s) gives exit 1.
switchboard_mailbox() {
  local req reply
  req=$(jq -cn --arg s "$1" '{v:1, mailbox:$s}') || return 1
  reply=$(switchboard_ask "$req" 1) || return 1
  jq -e '.mailbox == true' <<<"$reply" >/dev/null 2>&1
}

# switchboard_scan KIND BOARD [ARGS...]: the board scan KIND (cards, card, find, like, due or
# start) of the switchboard service. The service owns the card parse, the due rule and the
# duplicate score. Print the out and err text of the answer, and exit with its code. The
# request gives now from BOARD_SCAN_NOW ("YYYY-MM-DD HH:MM"), else the local time, chain
# false with BOARD_SCAN_CHAIN=off, and the inputs of start from the JSON file
# BOARD_SCAN_INPUTS. No answer in BOARD_SCAN_WAIT seconds (default 15), a missing socket, a
# refused connect, a close with no line or a bad answer give a stderr line and exit 2.
switchboard_scan() {
  local kind=$1 board=$2 now chain=true
  shift 2
  now=${BOARD_SCAN_NOW:-$(date '+%F %H:%M')}
  [ "${BOARD_SCAN_CHAIN:-}" != off ] || chain=false
  # perl builds the request: jq takes an argument that starts with - as an option.
  perl -MIO::Socket::UNIX -MJSON::PP -MEncode=decode -e '
    my ($path, $wait, $kind, $board, $now, $chain, $inputs, @args) = @ARGV;
    $path = decode("UTF-8", $path);
    binmode STDOUT, ":encoding(UTF-8)";
    binmode STDERR, ":encoding(UTF-8)";
    my $json = JSON::PP->new->utf8->canonical;
    my %req = (v => 1, scan => decode("UTF-8", $kind), board => decode("UTF-8", $board),
      args => [map { decode("UTF-8", $_) } @args], now => $now,
      chain => $chain eq "true" ? JSON::PP::true : JSON::PP::false);
    if ($inputs ne "") {
      $req{inputs} = eval { open(my $fh, "<:raw", $inputs) or die; local $/; $json->decode(<$fh>) };
      if (ref $req{inputs} ne "HASH") {
        print STDERR "board-scan: no start inputs in ", decode("UTF-8", $inputs), ".\n";
        exit 2;
      }
    }
    my $gone = sub { print STDERR "board-scan: the switchboard service does not answer on $path.\n"; exit 2 };
    $SIG{ALRM} = $gone;
    $SIG{PIPE} = "IGNORE";
    alarm $wait;
    my $s = IO::Socket::UNIX->new(Peer => $path) or $gone->();
    print $s $json->encode(\%req), "\n";
    my $line = <$s>;
    $gone->() unless defined $line && $line =~ /\S/;
    alarm 0;
    my $ans = eval { $json->decode($line) };
    if (ref $ans eq "HASH" && defined $ans->{error}) {
      print STDERR "board-scan: the switchboard service gives the error: $ans->{error}.\n";
      exit 2;
    }
    my $code = ref $ans eq "HASH" ? $ans->{exit} : undef;
    if (!defined $code || ref $code || $code !~ /^\d{1,3}$/ || $code > 255) {
      print STDERR "board-scan: the switchboard service gives a bad answer on $path.\n";
      exit 2;
    }
    print STDOUT $ans->{out} // "";
    print STDERR $ans->{err} // "";
    exit $code;
  ' -- "$(switchboard_socket)" "${BOARD_SCAN_WAIT:-15}" "$kind" "$board" "$now" "$chain" "${BOARD_SCAN_INPUTS:-}" "$@"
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

# outbox_add TO TEXT [RECEIPT [DUE]]: add TEXT for the name TO to the outbox of the board of
# TO. The line has the name of the sender as from, when it has one, and RECEIPT when it is
# given: the mailbox then sends a "delivered" line to RECEIPT. With DUE (epoch seconds),
# the mailbox sends the line only from that time on. When the mailbox of the
# switchboard service does not answer, stderr says that TEXT waits. Exit 1 when the lock
# fails, or when TO is not a name BOARD:X. An orchestrator that read an older skill or
# CLAUDE.md (skill_notice) gets a notice line before TEXT. An empty TEXT queues only that
# notice.
outbox_add() {
  local board=${1%%:*} file from notice=""
  [[ $1 == ?*:?* ]] || return 1
  file=$(outbox_file "$board")
  from=$(self_name)
  # A VM has no workers file, so the name comes from the env. The laptop switchboard
  # checks the from field of each line it copies.
  ! on_vm || from="$(board_slug "${BOARD:-}"):${BOARD_SLUG:-}"
  mkdir -p "${file%/*}"
  _rex_lock "$file" || return 1
  # Under the lock of the outbox: one notice for each change, also for 2 senders at once.
  if [[ $1 == *:orchestrator ]] && ! on_vm && ! notice_settling && notice=$(skill_notice "$board"); then
    jq -cn --arg t "$1" --arg x "$notice" --argjson at "$(date +%s)" '{to: $t, text: $x, at: $at}' >>"$file" &&
      skill_seen "$board" || true
  fi
  [ -z "$2" ] ||
    jq -cn --arg t "$1" --arg x "$2" --arg f "$from" --arg r "${3:-}" --arg d "${4:-}" \
      --argjson at "$(date +%s)" \
      '{to: $t, text: $x, at: $at} + (if $f != "" then {from: $f} else {} end)
        + (if $r != "" then {receipt: $r} else {} end)
        + (if $d != "" then {due: ($d | tonumber)} else {} end)' >>"$file"
  _rex_unlock "$file"
  # A VM has no mailbox service: the laptop copies the outbox when the worker is idle.
  if on_trusted; then
    printf 'tell: the message waits on this host: the laptop takes it when you are idle.\n' >&2
    return 0
  fi
  if on_vm; then
    switchboard_mailbox "$(board_slug "$board")" ||
      printf 'tell: the message waits on the VM: the laptop takes it when you are idle.\n' >&2
    return 0
  fi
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
  local full session host
  if ! _rex_target "$1"; then printf 'none\n'; return 0; fi
  host=$(rex_host "$full")
  _REX_QUIET=1 _rex "$host" capture -s "$session" -b "$full" --format vt | perl -e '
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
  local full session host
  _rex_target "$1" || return 1
  host=$(rex_host "$full")
  _REX_QUIET=1 _rex "$host" capture -s "$session" -b "$full"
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
  _rex_api block.close "$(jq -cn --arg s "$session" --arg b "$full" '{session_id: $s, block_id: $b}')" "$(rex_host "$full")" >/dev/null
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

# rex_run_worker CWD NAME BOARD SESSION [--host HOST --rex-session RSESSION] -- CMD...: start a
# worker window. Print its block ID. With --host the window opens on that Rex host in the Rex
# session RSESSION, with no orchestrator block in its env, and the record keeps host and
# rex_session.
rex_run_worker() {
  local cwd=$1 name=$2 board=$3 session=$4 out window block host="" rsession=${REX_SESSION:-}
  local -a orch=()
  shift 4
  while [ $# -gt 1 ]; do
    case "$1" in
      --host) host=$2 ;;
      --rex-session) rsession=$2 ;;
      *) break ;;
    esac
    shift 2
  done
  if [ "${1:-}" != "--" ]; then
    printf 'term: rex_run_worker needs -- before the command\n' >&2
    return 2
  fi
  shift
  [ -n "$host" ] || orch=("BOARD_ORCHESTRATOR=${REX_BLOCK:-}")
  out=$(_rex "$host" window new -s "$rsession" --cwd "$cwd" --focus=false --json "$name" -- \
    env "BOARD=$board" BOARD_ROLE=worker "BOARD_SESSION=$session" "BOARD_NAME=$name" \
    ${orch[@]+"${orch[@]}"} "$@") || return 1
  window=$(jq -r '.window_id // empty' <<<"$out")
  block=$(jq -r '.block_ids[0] // empty' <<<"$out")
  [ -n "$block" ] || return 1
  rex_record_set "$block" "$(jq -cn --arg b "$board" --arg s "$session" --arg rs "$rsession" \
    --arg w "$window" --arg n "$name" --arg h "$host" \
    '{board: $b, role: "worker", session: $s, rex_session: $rs, window: $w, name: $n}
      + (if $h != "" then {host: $h} else {} end)')"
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

# rex_ask_rules: the allow rules for dispatch.sh peers, dispatch.sh ask and dispatch.sh
# rules, one on each line.
rex_ask_rules() {
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh peers)\n' "$HOME"
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh ask *)\n' "$HOME"
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh timer *)\n' "$HOME"
  printf 'Bash(%s/.claude/skills/board-orchestrator/dispatch.sh rules)\n' "$HOME"
}
