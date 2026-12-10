# shellcheck shell=bash
# Shared code of vault-sync and vault-leader: the git copy of the vault, the host name,
# the status file that the switchboard pane reads, the log, the notifications, the timer
# and one sync run. The caller sets VAULT_BIN to the folder of the scripts (for vault-gpg).
#
# VAULT_GIT_DIR is the git copy (default ~/second-brain). The scripts do not read
# OBSIDIAN_VAULT_PATH: before the cutover it names the Dropbox or the Syncthing copy.

VAULT_LABEL=fr.awea.vault-sync
VAULT_STATE="$HOME/.local/state/vault-sync"
VAULT_ERROR=""

vault_dir() { printf '%s\n' "${VAULT_GIT_DIR:-$HOME/second-brain}"; }

vault_os() { if [ "$(uname)" = Darwin ]; then echo macos; else echo linux; fi; }

# The macOS hostname changes with the network, LocalHostName does not.
vault_host() {
  if [ "$(vault_os)" = macos ]; then scutil --get LocalHostName; else hostname -s; fi
}

vault_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# vault_log MSG: one line in the log and on stderr (the journal of the unit).
vault_log() {
  local log="$VAULT_STATE/vault-sync.log"
  mkdir -p "$VAULT_STATE"
  printf '%s %s\n' "$(vault_now)" "$*" >>"$log"
  printf '%s\n' "$*" >&2
  if [ "$(wc -l <"$log")" -gt 5000 ]; then
    tail -n 2500 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
  fi
}

# vault_notify KIND MSG: a desktop notification, at most one for each KIND each hour.
vault_notify() {
  local stamp="$VAULT_STATE/notified-$1" now last
  now=$(date +%s)
  last=$(cat "$stamp" 2>/dev/null || echo 0)
  [ $((now - last)) -ge 3600 ] || return 0
  mkdir -p "$VAULT_STATE"
  echo "$now" >"$stamp"
  if [ "$(vault_os)" = macos ]; then
    # The text goes in as an argument, not in the AppleScript source.
    osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "vault"' \
      -e 'end run' "$2" >/dev/null 2>&1 || true
  else
    notify-send vault "$2" >/dev/null 2>&1 || true
  fi
}

# The first line of .vault-leader in the working tree, or of origin/main after the last fetch.
vault_local_leader() { head -n 1 .vault-leader 2>/dev/null | tr -d '[:space:]'; }
vault_remote_leader() {
  local l
  l=$(git show origin/main:.vault-leader 2>/dev/null | head -n 1 | tr -d '[:space:]')
  printf '%s\n' "${l:-none}"
}

vault_pending() { git status --porcelain | wc -l | tr -d ' '; }
vault_ahead() { git rev-list --count origin/main..main 2>/dev/null || echo 0; }

# vault_status ERROR: write status.json of the current repo, through a temp file and a rename.
vault_status() {
  local tmp last
  mkdir -p "$VAULT_STATE"
  last=$(cat "$VAULT_STATE/last-push" 2>/dev/null || true)
  tmp=$(mktemp "$VAULT_STATE/status.json.XXXXXX")
  printf '{\n  "host": "%s",\n  "leader": "%s",\n  "last_push_at": %s,\n  "pending_changes": %s,\n  "error": %s,\n  "updated_at": "%s"\n}\n' \
    "$(vault_host)" "$(vault_remote_leader)" "$(vault_json "$last")" "$(vault_pending)" \
    "$(vault_json "${1:-}")" "$(vault_now)" >"$tmp"
  mv "$tmp" "$VAULT_STATE/status.json"
}

vault_json() { if [ -n "$1" ]; then printf '"%s"' "$1"; else printf null; fi; }

# vault_commit SUBJECT [BODY]: a signed commit of the index. vault-gpg never opens a
# prompt. Returns 3 when gpg cannot sign (empty agent cache), 1 on another error. LC_ALL=C:
# the test of the git message needs the English text.
vault_commit() {
  local out
  if out=$(LC_ALL=C git -c gpg.program="$VAULT_BIN/vault-gpg" commit -q -S -m "$1" ${2:+-m "$2"} 2>&1); then
    return 0
  fi
  vault_log "commit failed: $out"
  case "$out" in
    *"gpg failed to sign"*) return 3 ;;
    *) return 1 ;;
  esac
}

# vault_push: push main, never with force. Keeps the time of a push that worked.
vault_push() {
  local out
  if out=$(git push -q origin main 2>&1); then
    mkdir -p "$VAULT_STATE"
    vault_now >"$VAULT_STATE/last-push"
    return 0
  fi
  vault_log "push failed: $out"
  return 1
}

# vault_usage on|off: the Alloy that pushes the Claude usage of the leader to
# Grafana (system/claude-usage). Linux only: on macOS it does nothing yet.
vault_usage() {
  [ "$(vault_os)" = linux ] || return 0
  if [ "$1" = on ]; then
    # The unit waits up to 60 s for the clock sync before it starts: take does not wait.
    systemctl --user enable --now --no-block claude-usage-alloy.service
  else
    systemctl --user disable --now claude-usage-alloy.service
  fi
}

# vault_timer on|off: the timer of vault-sync (systemd on Linux, launchd on macOS).
vault_timer() {
  if [ "$(vault_os)" = linux ]; then
    if [ "$1" = on ]; then
      systemctl --user enable --now vault-sync.timer
    else
      local i=0 rc=0
      systemctl --user disable --now vault-sync.timer || rc=$?
      # The timer stops, a run that started goes on: wait for its end, at most 60 s. A stop
      # of the service would kill git in the middle of a command.
      while [ $i -lt 60 ] && systemctl --user is-active -q vault-sync.service; do
        sleep 1
        i=$((i + 1))
      done
      ! systemctl --user is-active -q vault-sync.service || rc=1
      return $rc
    fi
    return
  fi
  local dom plist
  dom="gui/$(id -u)"
  plist="$HOME/Library/LaunchAgents/$VAULT_LABEL.plist"
  if [ "$1" = on ]; then
    [ -f "$plist" ] || {
      echo "no $plist: run make vault-units" >&2
      return 1
    }
    launchctl enable "$dom/$VAULT_LABEL" || return 1
    launchctl print "$dom/$VAULT_LABEL" >/dev/null 2>&1 || launchctl bootstrap "$dom" "$plist"
  else
    launchctl bootout "$dom/$VAULT_LABEL" >/dev/null 2>&1 || true
    launchctl disable "$dom/$VAULT_LABEL"
  fi
}

# vault_change_list: the changes of the tree except .vault-leader, one line each, at most
# 50 lines and a count of the rest. The body of a commit.
vault_change_list() {
  local n
  n=$(git status --short | grep -vc ' \.vault-leader$' || true)
  git status --short | grep -v ' \.vault-leader$' | head -n 50 || true
  [ "$n" -le 50 ] || printf '... and %s more\n' "$((n - 50))"
}

# vault_sync_run: one run of vault-sync in the git copy (the current folder). Returns 1
# on an error and sets VAULT_ERROR: gpg-locked, push-rejected, leader-moved, fetch-failed.
# A commit failure for another reason returns 1 with no VAULT_ERROR.
vault_sync_run() {
  local host leader n rc=0 c=0
  VAULT_ERROR=""
  host=$(vault_host)
  leader=$(vault_local_leader)
  if [ "$leader" != "$host" ]; then
    vault_log "the leader is ${leader:-none}, not $host: no commit"
    return 0
  fi
  if ! git fetch -q origin 2>/dev/null; then
    VAULT_ERROR="fetch-failed"
    vault_log "fetch failed: no commit"
    return 1
  fi
  leader=$(vault_remote_leader)
  if [ "$leader" != "$host" ]; then
    VAULT_ERROR="leader-moved"
    vault_log "the leader on origin is now $leader: no commit, no push"
    if [ "$(vault_pending)" -gt 0 ] || [ "$(vault_ahead)" -gt 0 ]; then
      vault_notify leader-moved "$leader is the vault leader: this host keeps changes that are not pushed"
    fi
    return 1
  fi

  if [ -n "$(git status --porcelain)" ]; then
    git add -A
    n=$(git status --short | wc -l | tr -d ' ')
    vault_commit "vault: auto-commit from $host" "$(vault_change_list)" || c=$?
    case $c in
      0) vault_log "committed $n changes" ;;
      3)
        VAULT_ERROR="gpg-locked"
        vault_notify gpg-locked "vault: run gpg-unlock"
        rc=1
        ;;
      *)
        vault_notify commit-failed "vault: the commit failed, see $VAULT_STATE/vault-sync.log"
        rc=1
        ;;
    esac
  fi

  n=$(vault_ahead)
  if [ "$n" -gt 0 ]; then
    if vault_push; then
      vault_log "pushed $n commits"
    else
      VAULT_ERROR=${VAULT_ERROR:-push-rejected}
      vault_notify push-rejected "vault: the push was rejected, see $VAULT_STATE/vault-sync.log"
      rc=1
    fi
  fi
  return $rc
}
