# shellcheck shell=bash disable=SC2154 # here: set by dispatch.sh.
# The chain of a board: an ordered list of approved cards that the orchestrator runs one
# worker at a time (chain.md). dispatch.sh sources this file after lib.sh, and sets here
# (the skill folder).
#
# The chain file has one line for each card, in chain order: STATE TAB TITLE TAB SESSION.
# STATE is wait, next (chosen, not started yet), started or skipped. SESSION is the
# worker session of a started line. The files are in the chain/ folder of the state
# folder: guard.sh refuses a worker write there, as the chain approves the starts.

chain_file() { printf '%s/chain/%s.tsv\n' "$(state_dir)" "$(board_slug "$1")"; }
chain_draft_file() { printf '%s/chain/%s.draft.tsv\n' "$(state_dir)" "$(board_slug "$1")"; }
chain_policy_file() { printf '%s/chain/%s.policy\n' "$(state_dir)" "$(board_slug "$1")"; }
chain_question_file() { printf '%s/chain/%s.draft.question\n' "$(state_dir)" "$(board_slug "$1")"; }

# chain_worker BOARD SESSION: print the address of the workers record of SESSION on
# BOARD, live or not: a worker that a restart closed waits for a resume. Exit 1 with no
# record.
chain_worker() {
  local f
  f=$(workers_file)
  [ -n "$2" ] && [ -f "$f" ] || return 1
  awk -F '\t' -v b="$1" -v s="$2" '$3 == b && $5 == s { print $1; found = 1; exit } END { exit !found }' "$f"
}

# chain_write FILE: replace FILE with stdin, with a temp file and mv.
chain_write() {
  cat >"$1.tmp.$$" && mv "$1.tmp.$$" "$1"
}

# chain_status BOARD: print the status line of the chain of BOARD, or nothing.
chain_status() {
  local f state title session current="" next="" started=0 skipped=0 left=0 addr
  f=$(chain_file "$1")
  [ -f "$f" ] || return 0
  while IFS=$'\t' read -r state title session; do
    case $state in
      started)
        started=$((started + 1))
        # The braces end the name: in a UTF-8 locale the bash of macOS takes the bytes of »
        # as letters of the name.
        if addr=$(chain_worker "$1" "$session"); then
          current="«${title}» ($(rex_short "$addr")) · "
        fi
        ;;
      skipped) skipped=$((skipped + 1)) ;;
      next)
        next="next «${title}» · "
        left=$((left + 1))
        ;;
      wait) left=$((left + 1)) ;;
    esac
  done <"$f"
  printf 'Chain: %s%s%s started, %s skipped, %s left.\n' "$current" "$next" "$started" "$skipped" "$left"
}

# chain_id FILE: the id of the content of a draft. The start question names it, so a
# pick approves the cards of the question, not a later draft.
chain_id() { cksum <"$1" | cut -d ' ' -f1; }

# chain_left FILE: the count of the wait and next lines of FILE.
chain_left() { awk -F '\t' '$1 == "wait" || $1 == "next" { n++ } END { print n + 0 }' "$1"; }

# chain_end BOARD WHAT: move the chain file of BOARD to <slug>.<time>.WHAT.tsv, and remove
# its policy file.
chain_end() {
  local f
  f=$(chain_file "$1")
  mv "$f" "${f%.tsv}.$(date +%Y%m%d-%H%M%S).$2.tsv"
  rm -f "$(chain_policy_file "$1")"
}

# chain_key TITLE: the key of TITLE with no [project]: the letters and digits in lower
# case, so the name of rule 5 (no quotes, backticks or $) matches its card. A title with
# no ASCII letter or digit keeps its whole text, as an empty key matches each name.
chain_key() {
  local k
  k=$(title_core "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//; s/-*$//')
  printf '%s\n' "${k:-$(title_core "$1")}"
}

# chain_take BOARD NAME: exit 0 when NAME is the next card of the chain of BOARD, and print
# the push policy of the chain approval. Else a dispatch: line on stderr and exit 2.
chain_take() {
  local f title
  f=$(chain_file "$1")
  [ ! -f "$f" ] || title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$f")
  if [ -z "${title:-}" ] || [ "$(chain_key "$title")" != "$(chain_key "$2")" ]; then
    printf 'dispatch: %s is not the next card of the chain of %s.\n' "$2" "$1" >&2
    return 2
  fi
  cat "$(chain_policy_file "$1")" 2>/dev/null || printf 'ask\n'
}

# chain_started BOARD NAME SESSION: the next card NAME of the chain of BOARD now runs in
# the worker SESSION.
chain_started() {
  local f
  f=$(chain_file "$1")
  [ -f "$f" ] || return 0
  _rex_lock "$f" || return 1
  awk -F '\t' -v s="$3" 'BEGIN { OFS = "\t" } $1 == "next" { $1 = "started"; $3 = s } { print }' "$f" | chain_write "$f"
  _rex_unlock "$f"
}

# chain_closed BOARD SESSION: tell the orchestrator to start the next card, when SESSION
# is the current worker of the chain of BOARD.
chain_closed() {
  local f
  f=$(chain_file "$1")
  [ -n "$2" ] && [ -f "$f" ] || return 0
  if awk -F '\t' -v s="$2" '$1 == "started" && $3 == s { found = 1 } END { exit !found }' "$f"; then
    printf 'chain: run dispatch.sh chain next %s\n' "$1" >&2
  fi
}

# chain_next BOARD: the next step of the chain of BOARD (chain.md). It waits while the
# worker of a started card has a record, else it takes the first due card of the next and
# wait lines, and skips the cards before it. board-scan.sh due tells which cards are due:
# not done, not gone, not waiting and with no worker.
chain_next() {
  local f rc=0
  f=$(chain_file "$1")
  [ -f "$f" ] || return 0
  _rex_lock "$f" || return 1
  chain_next_locked "$1" "$f" || rc=$?
  _rex_unlock "$f"
  return "$rc"
}

# chain_next_locked BOARD FILE: chain_next with the lock of FILE.
chain_next_locked() {
  local board=$1 f=$2 scan due out state title session current="" titles=()
  while IFS=$'\t' read -r state title session; do
    if [ "$state" = started ] && current=$(chain_worker "$board" "$session"); then
      printf 'chain: waits for «%s» (%s).\n' "$title" "$(rex_short "$current")"
      return 0
    fi
    [ "$state" != next ] && [ "$state" != wait ] || titles+=("$title")
  done <"$f"
  due=""
  if [ ${#titles[@]} -gt 0 ]; then
    scan=${BOARD_SCAN:-$here/board-scan.sh}
    if ! due=$(BOARD_SCAN_CHAIN=off "$scan" due "$board" "${titles[@]}"); then
      return 1
    fi
  fi
  # The due board tasks: N. [PRIORITY ]TITLE — REST.
  due=$(awk '/^== / { on = ($0 == "== Due board tasks ==") ; next } on && /^[0-9]+\. / { sub(/^[0-9]+\. /, ""); sub(/^(🔴|🟠|🟡|🟢) /, ""); print }' <<<"$due")
  # ENVIRON, as awk -v reads the backslashes, and the macOS awk refuses a newline in it.
  # Each due line goes to the longest title it starts with, so a title that starts
  # another title does not take its line.
  out=$(CHAIN_DUE=$due awk -F '\t' '
    BEGIN { OFS = "\t"; n = split(ENVIRON["CHAIN_DUE"], d, "\n") }
    { st[NR] = $1; ti[NR] = $2; se[NR] = $3 }
    END {
      for (i = 1; i <= n; i++) {
        best = 0
        for (j = 1; j <= NR; j++) {
          p = ti[j] " — "
          if ((st[j] == "next" || st[j] == "wait") && length(p) > best && substr(d[i], 1, length(p)) == p) { best = length(p); k = j }
        }
        if (best) rest[k] = substr(d[i], best + 1)
      }
      for (j = 1; j <= NR; j++) {
        if (!done && (st[j] == "next" || st[j] == "wait")) {
          if (j in rest) { st[j] = "next"; done = 1; say[++m] = "chain: start «" ti[j] "» — " rest[j] "." }
          else { st[j] = "skipped"; say[++m] = "chain: skipped «" ti[j] "»: not due, done, gone, waits or has a worker." }
        }
        print st[j], ti[j], se[j]
      }
      for (i = 1; i <= m; i++) print "#say " say[i]
    }' "$f") || return 1
  grep -v '^#say ' <<<"$out" | chain_write "$f"
  sed -n 's/^#say //p' <<<"$out"
  if ! awk -F '\t' '$1 == "next" || $1 == "wait" { found = 1 } END { exit !found }' "$f"; then
    printf 'chain: done: %s started, %s skipped.\n' "$(awk -F '\t' '$1 == "started"' "$f" | wc -l | tr -d ' ')" \
      "$(awk -F '\t' '$1 == "skipped"' "$f" | wc -l | tr -d ' ')"
    chain_end "$board" "done"
  fi
}

chain_usage() {
  printf 'usage: dispatch.sh chain draft BOARD FILE [--wait ADDRESS] | set BOARD --answer K | next BOARD | skip BOARD | stop BOARD | show BOARD\n' >&2
  exit 2
}

# chain_cmd SUB ARGS...: the dispatch.sh chain commands.
chain_cmd() {
  local sub=${1:-} board=${2:-} f draft n id title dup addr session approval policy
  [ -n "$board" ] || chain_usage
  f=$(chain_file "$board")
  draft=$(chain_draft_file "$board")
  case $sub in
    draft)
      local list=${3:-} wait_addr=""
      [ -f "$list" ] || chain_usage
      if [ $# -eq 5 ] && [ "$4" = --wait ]; then
        wait_addr=$5
      elif [ $# -ne 3 ]; then
        chain_usage
      fi
      if [ -f "$f" ]; then
        printf 'dispatch: a chain runs on the board %s. Stop it first.\n' "$board" >&2
        exit 2
      fi
      dup=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$list" | grep -v '^$' | sort | uniq -d | head -n 1)
      if [ -n "$dup" ]; then
        printf 'dispatch: the title «%s» is twice in %s.\n' "$dup" "$list" >&2
        exit 2
      fi
      session=""
      if [ -n "$wait_addr" ]; then
        addr=$(worker_addr "$wait_addr")
        session=$(awk -F '\t' -v a="$addr" -v b="$board" '$1 == a && $3 == b { print $5; exit }' "$(workers_file)" 2>/dev/null)
        if [ -z "$session" ]; then
          printf 'dispatch: no worker %s on the board %s.\n' "$wait_addr" "$board" >&2
          exit 2
        fi
      fi
      mkdir -p "${f%/*}"
      sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$list" | grep -v '^$' |
        awk -v s="$session" 'BEGIN { OFS = "\t" } NR == 1 && s != "" { print "started", $0, s; next } { print "wait", $0, "" }' |
        chain_write "$draft"
      n=$(wc -l <"$draft" | tr -d ' ')
      id=$(chain_id "$draft")
      # The start question for dispatch.sh question: the board view shows its text, so it
      # names each card. A bullet, as the options have the numbers.
      {
        printf 'Start the chain of %s cards, id %s, one worker at a time?\n' "$n" "$id"
        awk -F '\t' '{ print "- " $2 ($1 == "started" ? " (runs now)" : "") }' "$draft"
        printf '\nstart\nno\n'
      } | chain_write "$(chain_question_file "$board")"
      printf 'draft: %s — %s cards, id %s.\nquestion file: %s\n' "$draft" "$n" "$id" "$(chain_question_file "$board")"
      ;;
    set)
      if [ $# -ne 4 ] || [ "$3" != --answer ] || ! [[ "$4" =~ ^[1-9][0-9]*$ ]]; then chain_usage; fi
      if [ -f "$f" ]; then
        printf 'dispatch: a chain runs on the board %s. Stop it first.\n' "$board" >&2
        exit 2
      fi
      if [ ! -f "$draft" ]; then
        printf 'dispatch: no chain draft for %s: run chain draft first.\n' "$board" >&2
        exit 2
      fi
      n=$(wc -l <"$draft" | tr -d ' ')
      approval=$(answer_take "$board" "$4" chain "$draft" "$n cards, id $(chain_id "$draft")") || exit 2
      policy=${approval#*$'\n'}
      mv "$draft" "$f"
      rm -f "$(chain_question_file "$board")"
      printf '%s\n' "$policy" >"$(chain_policy_file "$board")"
      chain_status "$board"
      ;;
    show)
      [ $# -eq 2 ] || chain_usage
      if [ -f "$f" ]; then chain_status "$board"; else printf 'No chain.\n'; fi
      ;;
    stop)
      [ $# -eq 2 ] || chain_usage
      if [ ! -f "$f" ]; then
        printf 'No chain.\n'
        return 0
      fi
      _rex_lock "$f" || exit 1
      n=$(chain_left "$f")
      chain_end "$board" stopped
      _rex_unlock "$f"
      printf 'chain: stopped: %s cards left.\n' "$n"
      ;;
    next)
      [ $# -eq 2 ] || chain_usage
      chain_next "$board" || exit 1
      ;;
    skip)
      [ $# -eq 2 ] || chain_usage
      title=""
      [ ! -f "$f" ] || title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$f")
      if [ -z "$title" ]; then
        printf 'dispatch: the chain of %s has no next card.\n' "$board" >&2
        exit 1
      fi
      _rex_lock "$f" || exit 1
      awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "next" { $1 = "skipped" } { print }' "$f" | chain_write "$f"
      _rex_unlock "$f"
      printf 'chain: skipped «%s».\n' "$title"
      ;;
    *) chain_usage ;;
  esac
}
