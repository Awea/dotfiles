# shellcheck shell=bash disable=SC2154 # here: set by dispatch.sh.
# The chains of a board: ordered lists of approved cards. The orchestrator runs each chain
# one worker at a time (chain.md), and more than one chain at the same time. dispatch.sh
# sources this file after lib.sh, and sets here (the skill folder).
#
# The chain file has one line for each card, in chain order: STATE TAB TITLE TAB SESSION
# TAB BASE TAB REPORT. STATE is wait, next (chosen, not started yet), started, skipped,
# paused or reverted. SESSION is the worker session of a started line, BASE the commit
# of its worktree at the start and REPORT its report path. The files are in the chain/
# folder of the state folder: guard.sh refuses a worker write there, as the chain approves
# the starts. Each chain has the id of its draft: <slug>.<id>.tsv and <slug>.<id>.policy.
# The id 0 is the chain of <slug>.tsv and <slug>.policy, a chain with no id in its file
# name.
#
# A one-branch chain also has <slug>[.<id>].branch: its branch on line 1, and the folder
# of its first start on line 2. Each card works on that branch, in one worktree. Its last
# line has the branch as its title: the report worker, which reads the reports and the
# commits of the chain.

chain_file() {
  if [ "${2:-0}" = 0 ]; then
    printf '%s/chain/%s.tsv\n' "$(state_dir)" "$(board_slug "$1")"
  else
    printf '%s/chain/%s.%s.tsv\n' "$(state_dir)" "$(board_slug "$1")" "$2"
  fi
}
chain_policy_file() {
  if [ "${2:-0}" = 0 ]; then
    printf '%s/chain/%s.policy\n' "$(state_dir)" "$(board_slug "$1")"
  else
    printf '%s/chain/%s.%s.policy\n' "$(state_dir)" "$(board_slug "$1")" "$2"
  fi
}
chain_branch_file() {
  local f
  f=$(chain_file "$1" "$2")
  printf '%s.branch\n' "${f%.tsv}"
}
# chain_branch BOARD ID: the branch of a one-branch chain, else nothing.
chain_branch() { sed -n 1p "$(chain_branch_file "$1" "$2")" 2>/dev/null || true; }
chain_draft_file() { printf '%s/chain/%s.draft.tsv\n' "$(state_dir)" "$(board_slug "$1")"; }
chain_question_file() { printf '%s/chain/%s.draft.question\n' "$(state_dir)" "$(board_slug "$1")"; }

# chain_ids BOARD: the ids of the running chains of BOARD, one on each line, in number
# order. An ended chain has a time in its file name, so it is not in the list.
chain_ids() {
  local dir slug f
  dir="$(state_dir)/chain"
  slug=$(board_slug "$1")
  for f in "$dir/$slug.tsv" "$dir/$slug".*.tsv; do
    [ -f "$f" ] || continue
    f=${f##*/}
    f=${f#"$slug"}
    f=${f%.tsv}
    f=${f#.}
    if [ -z "$f" ]; then
      printf '0\n'
    elif [[ "$f" =~ ^[0-9]+$ ]]; then
      printf '%s\n' "$f"
    fi
  done | sort -n
}

# chain_pick BOARD [ID]: print the id of the chain of BOARD that a command works on: ID,
# else the one chain of BOARD. Exit 1 with no chain. An unknown ID, or no ID while more
# than one chain runs: a dispatch: line on stderr and exit 2.
chain_pick() {
  local ids
  ids=$(chain_ids "$1")
  if [ -n "${2:-}" ]; then
    if ! [[ "$2" =~ ^[0-9]+$ ]] || ! grep -Fqx -- "$2" <<<"$ids"; then
      printf 'dispatch: no chain %s on the board %s.\n' "$2" "$1" >&2
      return 2
    fi
    printf '%s\n' "$2"
  elif [ -z "$ids" ]; then
    return 1
  elif [ "$(wc -l <<<"$ids")" -gt 1 ]; then
    printf 'dispatch: %s chains run on the board %s. Give the id of one: %s.\n' \
      "$(wc -l <<<"$ids" | tr -d ' ')" "$1" "$(paste -sd ' ' - <<<"$ids" | sed 's/ /, /g')" >&2
    return 2
  else
    printf '%s\n' "$ids"
  fi
}

# chain_label BOARD ID: the name of the chain ID in a line: "Chain", or "Chain ID" while
# more than one chain runs on BOARD.
chain_label() {
  if [ "$(chain_ids "$1" | wc -l)" -gt 1 ]; then printf 'Chain %s\n' "$2"; else printf 'Chain\n'; fi
}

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

# chain_status BOARD [ID]: print the status line of the chain ID of BOARD, or of each chain
# of BOARD. Nothing with no chain.
chain_status() {
  local id
  if [ -n "${2:-}" ]; then
    chain_status_of "$1" "$2"
    return 0
  fi
  for id in $(chain_ids "$1"); do
    chain_status_of "$1" "$id"
  done
}

# chain_status_of BOARD ID: the status line of the chain ID of BOARD.
chain_status_of() {
  local f state title session current="" next="" started=0 skipped=0 left=0 addr branch more=""
  f=$(chain_file "$1" "$2")
  [ -f "$f" ] || return 0
  branch=$(chain_branch "$1" "$2")
  [ -z "$branch" ] || more=", one branch $branch"
  while IFS=$'\t' read -r state title session _; do
    if [ -n "$branch" ] && [ "$title" = "$branch" ]; then
      [ "$state" != started ] || ! addr=$(chain_worker "$1" "$session") || current="«${title}» ($(rex_short "$addr")) · "
      [ "$state" != next ] || next="next «${title}» · "
      continue
    fi
    case $state in
      paused)
        started=$((started + 1))
        current="«${title}» paused · "
        ;;
      started)
        started=$((started + 1))
        # The braces end the name: in a UTF-8 locale the bash of macOS takes the bytes of »
        # as letters of the name.
        if addr=$(chain_worker "$1" "$session"); then
          current="«${title}» ($(rex_short "$addr")) · "
        fi
        ;;
      skipped | reverted) skipped=$((skipped + 1)) ;;
      next)
        next="next «${title}» · "
        left=$((left + 1))
        ;;
      wait) left=$((left + 1)) ;;
    esac
  done <"$f"
  printf '%s: %s%s%s started, %s skipped, %s left%s.\n' "$(chain_label "$1" "$2")" "$current" "$next" "$started" "$skipped" "$left" "$more"
}

# chain_id FILE: the id of the content of a draft. The start question names it, so a
# pick approves the cards of the question, not a later draft.
chain_id() { cksum <"$1" | cut -d ' ' -f1; }

# chain_left FILE: the count of the wait and next lines of FILE.
chain_left() { awk -F '\t' '$1 == "wait" || $1 == "next" { n++ } END { print n + 0 }' "$1"; }

# chain_end BOARD ID WHAT: move the file of the chain ID of BOARD to
# <file>.<time>.WHAT.tsv, and remove its policy file.
chain_end() {
  local f
  f=$(chain_file "$1" "$2")
  mv "$f" "${f%.tsv}.$(date +%Y%m%d-%H%M%S).$3.tsv"
  rm -f "$(chain_policy_file "$1" "$2")" "$(chain_branch_file "$1" "$2")"
}

# chain_with_next BOARD NAME: print the id of the chain of BOARD whose next card is NAME,
# by chain_key. Exit 1 when no chain has it.
chain_with_next() {
  local id title key
  key=$(chain_key "$2")
  for id in $(chain_ids "$1"); do
    title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$(chain_file "$1" "$id")")
    if [ -n "$title" ] && [ "$(chain_key "$title")" = "$key" ]; then
      printf '%s\n' "$id"
      return 0
    fi
  done
  return 1
}

# chain_key TITLE: the key of TITLE with no [project]: the letters and digits in lower
# case, so the name of rule 5 (no quotes, backticks or $) matches its card. A title with
# no ASCII letter or digit keeps its whole text, as an empty key matches each name.
chain_key() {
  local k
  k=$(title_core "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//; s/-*$//')
  printf '%s\n' "${k:-$(title_core "$1")}"
}

# chain_take BOARD NAME: exit 0 when NAME is the next card of a chain of BOARD, and print
# the push policy of the approval of that chain. Else a dispatch: line on stderr that names
# the next card of each chain, and exit 2.
chain_take() {
  local id title nexts=""
  if ! id=$(chain_with_next "$1" "$2"); then
    if [ "$(chain_ids "$1" | wc -l)" -gt 1 ]; then
      for id in $(chain_ids "$1"); do
        title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$(chain_file "$1" "$id")")
        if [ -n "$title" ]; then nexts="$nexts chain $id: «${title}»."; else nexts="$nexts chain $id: no next card."; fi
      done
      printf 'dispatch: %s is not the next card of a chain of %s.%s\n' "$2" "$1" "$nexts" >&2
    else
      printf 'dispatch: %s is not the next card of the chain of %s.\n' "$2" "$1" >&2
    fi
    return 2
  fi
  cat "$(chain_policy_file "$1" "$id")" 2>/dev/null || printf 'ask\n'
}

# chain_started BOARD NAME SESSION BASE REPORT CWD: the next card NAME of a chain of BOARD
# now runs in the worker SESSION, from the commit BASE, with the report REPORT. The worker
# belongs to that chain only. A one-branch chain keeps CWD of its first start.
chain_started() {
  local id f title="" b
  id=$(chain_with_next "$1" "$2") || return 0
  f=$(chain_file "$1" "$id")
  _rex_lock "$f" || return 1
  # A stop, an end or a skip can change the file before the lock.
  [ ! -f "$f" ] || title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$f")
  if [ -n "$title" ] && [ "$(chain_key "$title")" = "$(chain_key "$2")" ]; then
    awk -F '\t' -v s="$3" -v b="$4" -v r="$5" 'BEGIN { OFS = "\t" } $1 == "next" { $1 = "started"; $3 = s; $4 = b; $5 = r } { print }' "$f" | chain_write "$f"
    b=$(chain_branch_file "$1" "$id")
    if [ -f "$b" ] && [ "$(wc -l <"$b")" -lt 2 ]; then printf '%s\n' "$6" >>"$b"; fi
  fi
  _rex_unlock "$f"
}

# chain_closed BOARD SESSION REPORT CWD: tell the orchestrator to start the next card of
# each chain of BOARD whose current worker is SESSION. The line names the chain while more
# than one chain runs. A card of a one-branch chain with no RESULT: DONE in REPORT, or with
# uncommitted changes in CWD, pauses the chain instead: its work is on the branch of the
# next cards, and the user decides.
chain_closed() {
  local id ids f title branch base n why
  [ -n "$2" ] || return 0
  ids=$(chain_ids "$1")
  for id in $ids; do
    f=$(chain_file "$1" "$id")
    title=$(awk -F '\t' -v s="$2" '$1 == "started" && $3 == s { print $2; exit }' "$f")
    if [ -n "$title" ]; then
      branch=$(chain_branch "$1" "$id")
      why=""
      if [ -n "$branch" ] && [ "$title" != "$branch" ]; then
        chain_fix_base "$1" "$id" "$2" "$branch" || return 1
        if ! report_done "${3:-}"; then
          why="no RESULT: DONE"
        elif [[ "$(worktree_left "${4:-}")" == *'uncommitted: '* ]]; then
          why="uncommitted changes"
        fi
      fi
      if [ -n "$why" ]; then
        base=$(awk -F '\t' -v s="$2" '$1 == "started" && $3 == s { print $4; exit }' "$f")
        n=$(git -C "$(sed -n 2p "$(chain_branch_file "$1" "$id")")" rev-list --count "$base..refs/heads/$branch" 2>/dev/null) || n=0
        _rex_lock "$f" || return 1
        awk -F '\t' -v s="$2" 'BEGIN { OFS = "\t" } $1 == "started" && $3 == s { $1 = "paused" } { print }' "$f" | chain_write "$f"
        _rex_unlock "$f"
        printf 'chain: paused: «%s»%s closed with %s, %s commits on %s. Ask the user: keep, revert or stop.\n' "$title" "$(chain_of_label "$1" "$id")" "$why" "$n" "$branch" >&2
        continue
      fi
      if [ "$(wc -l <<<"$ids")" -gt 1 ]; then
        printf 'chain: run dispatch.sh chain next %s %s\n' "$1" "$id" >&2
      else
        printf 'chain: run dispatch.sh chain next %s\n' "$1" >&2
      fi
    fi
  done
}

# chain_start_base DIR: the first commit of a one-branch chain in the repo of DIR: the
# local default branch when it has commits that origin/HEAD lacks, as the user merges
# there, else origin/HEAD, else HEAD.
chain_start_base() {
  local o name l
  if ! o=$(git -C "$1" rev-parse -q --verify 'origin/HEAD^{commit}' 2>/dev/null); then
    git -C "$1" rev-parse -q --verify 'HEAD^{commit}'
    return
  fi
  name=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || name=""
  if [ -n "$name" ] && l=$(git -C "$1" rev-parse -q --verify "refs/heads/${name#origin/}^{commit}" 2>/dev/null) &&
    ! git -C "$1" merge-base --is-ancestor "$l" "$o"; then
    printf '%s\n' "$l"
  else
    printf '%s\n' "$o"
  fi
}

# chain_fix_base BOARD ID SESSION BRANCH: a worker can reset the chain branch before its
# first commit, for example to the local default branch. The base of its line becomes the
# nearest merge base of BRANCH with that base, origin/HEAD or the local default branch, so
# the revert and the report read only the commits of the card.
chain_fix_base() {
  local f repo tip base ref cand n best="" min=""
  f=$(chain_file "$1" "$2")
  repo=$(sed -n 2p "$(chain_branch_file "$1" "$2")")
  tip="refs/heads/$4"
  base=$(awk -F '\t' -v s="$3" '$1 == "started" && $3 == s { print $4; exit }' "$f")
  [ -n "$base" ] && [ -n "$repo" ] || return 0
  for ref in "$base" refs/remotes/origin/HEAD \
    "refs/heads/$(git -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')" HEAD; do
    cand=$(git -C "$repo" merge-base "$ref" "$tip" 2>/dev/null) || continue
    n=$(git -C "$repo" rev-list --count "$cand..$tip") || continue
    if [ -z "$min" ] || [ "$n" -lt "$min" ]; then best=$cand min=$n; fi
  done
  [ -n "$best" ] && [ "$best" != "$base" ] || return 0
  _rex_lock "$f" || return 1
  awk -F '\t' -v s="$3" -v b="$best" 'BEGIN { OFS = "\t" } $1 == "started" && $3 == s { $4 = b } { print }' "$f" | chain_write "$f"
  _rex_unlock "$f"
}

# chain_of_label BOARD ID: " (chain ID)" while more than one chain runs on BOARD.
chain_of_label() {
  if [ "$(chain_ids "$1" | wc -l)" -gt 1 ]; then printf ' (chain %s)' "$2"; fi
}

# report_done FILE: exit 0 when the report FILE starts with RESULT: DONE.
report_done() {
  [ -f "$1" ] && [[ "$(head -n 1 "$1" | tr -d '\r')" == 'RESULT: DONE'* ]]
}

# chain_role BOARD SESSION: print "card ID BRANCH" when SESSION runs a card of the
# one-branch chain ID of BOARD, or "report ID BRANCH" when it is the report worker of
# that chain. Exit 1 else.
chain_role() {
  local id branch title
  [ -n "$2" ] || return 1
  for id in $(chain_ids "$1"); do
    branch=$(chain_branch "$1" "$id")
    [ -n "$branch" ] || continue
    title=$(awk -F '\t' -v s="$2" '$1 == "started" && $3 == s { print $2; exit }' "$(chain_file "$1" "$id")")
    [ -n "$title" ] || continue
    if [ "$title" = "$branch" ]; then printf 'report %s %s\n' "$id" "$branch"; else printf 'card %s %s\n' "$id" "$branch"; fi
    return 0
  done
  return 1
}

# chain_report_text BOARD ID: the cards of the one-branch chain ID for the prompt of its
# report worker, and the first base commit after a tab.
chain_report_text() {
  awk -F '\t' -v b="$(chain_branch "$1" "$2")" '
    $2 == b { next }
    { t = t (t == "" ? "" : "; ") "«" $2 "» " $1 }
    $1 == "started" || $1 == "paused" || $1 == "reverted" { t = t ", base " $4 ", report " $5; if (base == "") base = $4 }
    END { print t "\t" base }' "$(chain_file "$1" "$2")"
}

# chain_next BOARD [ID]: the next step of the chain ID of BOARD, or of each chain of BOARD
# (chain.md). It waits while the worker of a started card has a record, else it takes the
# first due card of the next and wait lines, and skips the cards before it.
# board-scan.sh due tells which cards are due: not done, not gone, not waiting and with no
# worker.
chain_next() {
  local id rc=0
  for id in ${2:-$(chain_ids "$1")}; do
    chain_next_of "$1" "$id" || rc=$?
  done
  return "$rc"
}

# chain_next_of BOARD ID: chain_next for the chain ID, with the lock of its file.
chain_next_of() {
  local f rc=0
  f=$(chain_file "$1" "$2")
  [ -f "$f" ] || return 0
  _rex_lock "$f" || return 1
  chain_next_locked "$1" "$f" "$2" || rc=$?
  _rex_unlock "$f"
  return "$rc"
}

# chain_next_locked BOARD FILE ID: chain_next_of with the lock of FILE.
chain_next_locked() {
  local board=$1 f=$2 id=$3 scan due out state title session current="" titles=() branch
  branch=$(chain_branch "$board" "$id")
  while IFS=$'\t' read -r state title session _; do
    if [ "$state" = started ] && current=$(chain_worker "$board" "$session"); then
      printf 'chain: waits for «%s» (%s).\n' "$title" "$(rex_short "$current")"
      return 0
    fi
    if [ "$state" = paused ]; then
      printf 'chain: paused at «%s»%s: ask the user keep, revert or stop.\n' "$title" "$(chain_of_label "$board" "$id")"
      return 0
    fi
    if { [ "$state" = next ] || [ "$state" = wait ]; } && { [ -z "$branch" ] || [ "$title" != "$branch" ]; }; then
      titles+=("$title")
    fi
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
  # The report line of a one-branch chain (its title is the branch) comes when no card is
  # left, and only after a started card.
  out=$(CHAIN_DUE=$due CHAIN_BRANCH=$branch CHAIN_CWD="$(sed -n 2p "$(chain_branch_file "$board" "$id")" 2>/dev/null)" awk -F '\t' '
    BEGIN { OFS = "\t"; n = split(ENVIRON["CHAIN_DUE"], d, "\n"); b = ENVIRON["CHAIN_BRANCH"] }
    { st[NR] = $1; ti[NR] = $2; rest[NR] = substr($0, length($1) + 1) }
    b != "" && $2 == b { rp = NR }
    $1 == "started" || $1 == "paused" || $1 == "reverted" { ran = 1 }
    END {
      for (i = 1; i <= n; i++) {
        best = 0
        for (j = 1; j <= NR; j++) {
          p = ti[j] " — "
          if (j != rp && (st[j] == "next" || st[j] == "wait") && length(p) > best && substr(d[i], 1, length(p)) == p) { best = length(p); k = j }
        }
        if (best) due[k] = substr(d[i], best + 1)
      }
      for (j = 1; j <= NR; j++) {
        if (!done && j != rp && (st[j] == "next" || st[j] == "wait")) {
          if (j in due) { st[j] = "next"; done = 1; say[++m] = "chain: start «" ti[j] "» — " due[j] "." }
          else { st[j] = "skipped"; say[++m] = "chain: skipped «" ti[j] "»: not due, done, gone, waits or has a worker." }
        }
      }
      if (!done && rp && (st[rp] == "next" || st[rp] == "wait")) {
        if (ran) { st[rp] = "next"; say[++m] = "chain: report «" b "» — " ENVIRON["CHAIN_CWD"] "." }
        else st[rp] = "skipped"
      }
      for (j = 1; j <= NR; j++) print st[j] rest[j]
      for (i = 1; i <= m; i++) print "#say " say[i]
    }' "$f") || return 1
  grep -v '^#say ' <<<"$out" | chain_write "$f"
  sed -n 's/^#say //p' <<<"$out"
  if ! awk -F '\t' '$1 == "next" || $1 == "wait" { found = 1 } END { exit !found }' "$f"; then
    printf 'chain: done: %s%s started, %s skipped.\n' "$(chain_done_label "$board" "$id")" \
      "$(awk -F '\t' -v b="$branch" '$2 != b && ($1 == "started" || $1 == "paused")' "$f" | wc -l | tr -d ' ')" \
      "$(awk -F '\t' -v b="$branch" '$2 != b && ($1 == "skipped" || $1 == "reverted")' "$f" | wc -l | tr -d ' ')"
    chain_end "$board" "$id" "done"
  fi
}

# chain_names_ok FILE [WAIT]: exit 0 when start takes a name of each title of FILE, but
# the first title when WAIT is set, as it runs now. start refuses a name whose slug is the
# name of an orchestrator or of the service (the list of its check in dispatch.sh), and
# the orchestrator then adds the word chain in the tag (chain.md). Else a dispatch: line.
chain_names_ok() {
  local t name retry k skip=${2:+1}
  while IFS= read -r t; do
    if [ -n "$skip" ]; then skip="" && continue; fi
    name=$(tr -d "\`\"'\$" <<<"$t")
    if [[ $name =~ ^\[([^]]*)\] ]]; then
      retry="[${BASH_REMATCH[1]} chain] $(title_core "$name")"
    else
      retry="[chain] $name"
    fi
    for k in "$(board_slug "$name")" "$(board_slug "$retry")"; do
      case "$k" in
        orchestrator | *-orchestrator | board-view | switchboard) ;;
        *) continue 2 ;;
      esac
    done
    printf 'dispatch: start refuses the card «%s»: its name gives the slug %s, also with chain in its tag, the name of an orchestrator or of the service. Give the card another title.\n' "$t" "$k" >&2
    return 1
  done < <(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$1" | grep -v '^$')
}

chain_usage() {
  printf 'usage: dispatch.sh chain draft BOARD FILE [--wait ADDRESS] | set BOARD --answer K | next|skip|stop|show|keep|revert BOARD [ID]\n' >&2
  exit 2
}

# chain_in_use BOARD LINES: exit 2 with a dispatch: line when a card of the chain LINES is
# a wait or next card of a running chain of BOARD, by chain_key: two chains would start it,
# and start --chain finds the chain of a card by its key.
chain_in_use() {
  local id state title used="" key
  for id in $(chain_ids "$1"); do
    while IFS=$'\t' read -r state title _; do
      [ "$state" != wait ] && [ "$state" != next ] || used="$used$(chain_key "$title")"$'\t'"$id"$'\n'
    done <"$(chain_file "$1" "$id")"
  done
  [ -n "$used" ] || return 0
  while IFS=$'\t' read -r _ title _; do
    [ -n "$title" ] || continue
    key=$(chain_key "$title")
    id=$(CHAIN_KEY=$key awk -F '\t' '$1 == ENVIRON["CHAIN_KEY"] { print $2; exit }' <<<"$used")
    if [ -n "$id" ]; then
      printf 'dispatch: «%s» is in the chain %s of the board %s.\n' "$title" "$id" "$1" >&2
      exit 2
    fi
  done <<<"$2"
}

# chain_done_label BOARD ID: "chain ID: " while more than one chain runs on BOARD.
chain_done_label() {
  if [ "$(chain_ids "$1" | wc -l)" -gt 1 ]; then printf 'chain %s: ' "$2"; fi
}

# chain_cmd SUB ARGS...: the dispatch.sh chain commands. next, skip, stop and show take
# the id of a chain: it is needed while more than one chain runs on the board.
chain_cmd() {
  local sub=${1:-} board=${2:-} f draft n id dup addr session approval policy rc lines option branch
  [ -n "$board" ] || chain_usage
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
      dup=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$list" | grep -v '^$' | sort | uniq -d | head -n 1)
      if [ -n "$dup" ]; then
        printf 'dispatch: the title «%s» is twice in %s.\n' "$dup" "$list" >&2
        exit 2
      fi
      chain_names_ok "$list" "$wait_addr" || exit 2
      session=""
      if [ -n "$wait_addr" ]; then
        addr=$(worker_addr "$wait_addr")
        session=$(awk -F '\t' -v a="$addr" -v b="$board" '$1 == a && $3 == b { print $5; exit }' "$(workers_file)" 2>/dev/null)
        if [ -z "$session" ]; then
          printf 'dispatch: no worker %s on the board %s.\n' "$wait_addr" "$board" >&2
          exit 2
        fi
      fi
      lines=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$list" | grep -v '^$' |
        awk -v s="$session" 'BEGIN { OFS = "\t" } NR == 1 && s != "" { print "started", $0, s; next } { print "wait", $0, "" }')
      chain_in_use "$board" "$lines"
      mkdir -p "${draft%/*}"
      { [ -z "$lines" ] || printf '%s\n' "$lines"; } | chain_write "$draft"
      n=$(wc -l <"$draft" | tr -d ' ')
      id=$(chain_id "$draft")
      # The start question for dispatch.sh question: the board view shows its text, so it
      # names each card. A bullet, as the options have the numbers.
      {
        printf 'Start the chain of %s cards, id %s, one worker at a time?\n' "$n" "$id"
        awk -F '\t' '{ print "- " $2 ($1 == "started" ? " (runs now)" : "") }' "$draft"
        printf '\nstart\nstart one branch\nno\n'
      } | chain_write "$(chain_question_file "$board")"
      printf 'draft: %s — %s cards, id %s.\nquestion file: %s\n' "$draft" "$n" "$id" "$(chain_question_file "$board")"
      ;;
    set)
      if [ $# -ne 4 ] || [ "$3" != --answer ] || ! [[ "$4" =~ ^[1-9][0-9]*$ ]]; then chain_usage; fi
      if [ ! -f "$draft" ]; then
        printf 'dispatch: no chain draft for %s: run chain draft first.\n' "$board" >&2
        exit 2
      fi
      id=$(chain_id "$draft")
      f=$(chain_file "$board" "$id")
      if [ -f "$f" ]; then
        printf 'dispatch: the chain %s runs on the board %s.\n' "$id" "$board" >&2
        exit 2
      fi
      chain_in_use "$board" "$(cat "$draft")"
      n=$(wc -l <"$draft" | tr -d ' ')
      # The text of the pick: "start one branch" gives a one-branch chain. answer_take
      # runs in a subshell, so it cannot give the text back next to its two lines.
      option=$(questions_json "$(questions_file "$board")" | jq -r --argjson k "$4" "$questions_open"'
        [open[] | select(any(.options[]?; .[0] == $k))] | .[0].options[]? | select(.[0] == $k) | .[1]')
      branch=""
      if grep -Eiq '^[[:space:]]*start one branch' <<<"$option"; then
        if grep -q '^started' "$draft"; then
          printf 'dispatch: a one-branch chain cannot start with a card that runs now, on its own branch. Pick start.\n' >&2
          exit 2
        fi
        # board_slug keeps it at most 30 characters, so the report worker gets the branch
        # as its slug, and its close removes the chain worktree (drop_card_worktrees).
        branch=$(board_slug "chain $(title_core "$(head -n 1 "$draft" | cut -f2)")")
        for n in $(chain_ids "$board"); do
          if [ "$(chain_branch "$board" "$n")" = "$branch" ]; then
            printf 'dispatch: the chain %s of %s has the branch %s.\n' "$n" "$board" "$branch" >&2
            exit 2
          fi
        done
      fi
      n=$(wc -l <"$draft" | tr -d ' ')
      approval=$(answer_take "$board" "$4" chain "$draft" "$n cards, id $id") || exit 2
      policy=${approval#*$'\n'}
      printf '%s\n' "$policy" >"$(chain_policy_file "$board" "$id")"
      if [ -n "$branch" ]; then
        printf 'wait\t%s\t\n' "$branch" >>"$draft"
        printf '%s\n' "$branch" >"$(chain_branch_file "$board" "$id")"
      fi
      mv "$draft" "$f"
      rm -f "$(chain_question_file "$board")"
      chain_status "$board" "$id"
      ;;
    show | stop | next | skip | keep | revert)
      [ $# -eq 2 ] || [ $# -eq 3 ] || chain_usage
      rc=0
      if [ $# -eq 2 ] && { [ "$sub" = show ] || [ "$sub" = next ]; }; then
        # show and next work on each chain when no ID is given.
        id=""
        [ -n "$(chain_ids "$board")" ] || rc=1
      else
        id=$(chain_pick "$board" "${3:-}") || rc=$?
      fi
      [ "$rc" -ne 2 ] || exit 2
      chain_sub "$sub" "$board" "$id" "$rc"
      ;;
    *) chain_usage ;;
  esac
}

# chain_sub SUB BOARD ID RC: show, stop, next or skip of the chain ID of BOARD, or of each
# chain with no ID. RC 1: no chain runs.
chain_sub() {
  local sub=$1 board=$2 id=$3 f n title
  case $sub in
    show)
      if [ "$4" -eq 1 ]; then printf 'No chain.\n'; else chain_status "$board" "$id"; fi
      ;;
    stop)
      if [ "$4" -eq 1 ]; then
        printf 'No chain.\n'
        return 0
      fi
      f=$(chain_file "$board" "$id")
      _rex_lock "$f" || exit 1
      if [ ! -f "$f" ]; then
        _rex_unlock "$f"
        printf 'No chain.\n'
        return 0
      fi
      n=$(chain_left "$f")
      chain_end "$board" "$id" stopped
      _rex_unlock "$f"
      printf 'chain: stopped: %s cards left.\n' "$n"
      ;;
    next)
      [ "$4" -eq 1 ] || chain_next "$board" "$id" || exit 1
      ;;
    skip)
      title=""
      f=$(chain_file "$board" "$id")
      [ "$4" -eq 1 ] || title=$(awk -F '\t' '$1 == "next" { print $2; exit }' "$f")
      if [ -z "$title" ]; then
        printf 'dispatch: the %s of %s has no next card.\n' "$(chain_label "$board" "${id:-0}" | tr '[:upper:]' '[:lower:]')" "$board" >&2
        exit 1
      fi
      _rex_lock "$f" || exit 1
      if [ ! -f "$f" ]; then
        _rex_unlock "$f"
        printf 'dispatch: the chain %s of %s ended.\n' "$id" "$board" >&2
        exit 1
      fi
      awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "next" { $1 = "skipped" } { print }' "$f" | chain_write "$f"
      _rex_unlock "$f"
      printf 'chain: skipped «%s».\n' "$title"
      ;;
    keep | revert)
      [ "$4" -ne 1 ] || { printf 'No chain.\n'; return 0; }
      chain_resume "$sub" "$board" "$id"
      ;;
  esac
}

# chain_resume keep|revert BOARD ID: the answer of the user for the paused card of the
# chain ID. keep makes it started again. revert reverts its commits on the chain branch
# (git revert, so no commit is lost), and marks it reverted. Then chain next goes on.
chain_resume() {
  local f title base cwd branch wt n out
  f=$(chain_file "$2" "$3")
  _rex_lock "$f" || exit 1
  title=$(awk -F '\t' '$1 == "paused" { print $2; exit }' "$f" 2>/dev/null)
  if [ -z "$title" ]; then
    _rex_unlock "$f"
    printf 'dispatch: the %s of %s has no paused card.\n' "$(chain_label "$2" "$3" | tr '[:upper:]' '[:lower:]')" "$2" >&2
    exit 1
  fi
  if [ "$1" = revert ]; then
    base=$(awk -F '\t' '$1 == "paused" { print $4; exit }' "$f")
    cwd=$(sed -n 2p "$(chain_branch_file "$2" "$3")")
    branch=$(chain_branch "$2" "$3")
    wt=$(git -C "$cwd" worktree list --porcelain 2>/dev/null |
      awk -v b="refs/heads/$branch" '/^worktree / { w = substr($0, 10) } $0 == "branch " b { print w; exit }')
    if [ -z "$wt" ] || ! n=$(git -C "$wt" rev-list --count "$base..HEAD" 2>/dev/null); then
      _rex_unlock "$f"
      printf 'dispatch: no worktree of the branch %s with the commit %s.\n' "$branch" "$base" >&2
      exit 1
    fi
    if [[ "$(worktree_left "$wt")" == *'uncommitted: '* ]]; then
      _rex_unlock "$f"
      printf 'dispatch: the worktree %s has uncommitted changes: the user commits or removes them first, then answer keep or revert again.\n' "$wt" >&2
      exit 1
    fi
    if [ "$n" -gt 0 ] && ! out=$(git -C "$wt" revert --no-edit "$base..HEAD" 2>&1); then
      git -C "$wt" revert --abort >/dev/null 2>&1 || true
      _rex_unlock "$f"
      printf 'dispatch: git revert failed in %s: %s\nWhen the signature failed, ask the user to run gpg-unlock, then run chain revert again.\n' "$wt" "$out" >&2
      exit 1
    fi
  fi
  awk -F '\t' -v s="$([ "$1" = keep ] && echo started || echo reverted)" 'BEGIN { OFS = "\t" } $1 == "paused" { $1 = s } { print }' "$f" | chain_write "$f"
  _rex_unlock "$f"
  if [ "$1" = keep ]; then
    printf 'chain: kept the commits of «%s».\n' "$title"
  else
    printf 'chain: reverted %s commits of «%s».\n' "$n" "$title"
  fi
}
