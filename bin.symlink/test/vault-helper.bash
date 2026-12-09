# Shared setup of the vault-sync and vault-leader tests: a bare repo as the remote, a git
# copy of the vault in a test HOME, and fakes of gpg, the host name, the timers, the
# notifications and ssh. Each fake writes its argv to $FAKE_LOG.
# shellcheck shell=bash
# shellcheck disable=SC2034 # The tests read the variables that vault_setup sets.

vault_setup() {
  BIN="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name Test
  git config --global user.email test@example.com
  git config --global user.signingkey FAKEKEY
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false

  FAKE_BIN="$BATS_TEST_TMPDIR/bin"
  export FAKE_LOG="$BATS_TEST_TMPDIR/fake.log" FAKE_GPG_LOCKED="$BATS_TEST_TMPDIR/gpg-locked"
  export FAKE_SSH_FAIL="$BATS_TEST_TMPDIR/ssh-fails" FAKE_ACTIVE_RUNS="$BATS_TEST_TMPDIR/active-runs"
  export FAKE_HOST=pop-os FAKE_MAC_HOST=MBP-de-Awea FAKE_OS=Linux
  mkdir -p "$FAKE_BIN"
  : >"$FAKE_LOG"
  fake_commands
  export PATH="$FAKE_BIN:$PATH"

  REMOTE="$BATS_TEST_TMPDIR/remote.git"
  export VAULT_REMOTE="$REMOTE" VAULT_GIT_DIR="$HOME/second-brain"
  VAULT="$VAULT_GIT_DIR"
  STATUS="$HOME/.local/state/vault-sync/status.json"
}

fake_commands() {
  local real_uname name
  real_uname=$(command -v uname)
  cat >"$FAKE_BIN/gpg" <<'EOF'
#!/bin/sh
echo "gpg $*" >>"$FAKE_LOG"
cat >/dev/null
# FAKE_GPG_HOOK runs once, at the first signature: a write during a run, after git add -A.
if [ -n "${FAKE_GPG_HOOK:-}" ] && [ ! -e "$FAKE_LOG.hooked" ]; then
  touch "$FAKE_LOG.hooked"
  sh -c "$FAKE_GPG_HOOK"
fi
if [ -e "$FAKE_GPG_LOCKED" ]; then
  echo "gpg: signing failed: No pinentry" >&2
  exit 2
fi
printf '\n[GNUPG:] SIG_CREATED D 1 8 00 0 FAKE\n' >&2
printf -- '-----BEGIN PGP SIGNATURE-----\n\nfake\n-----END PGP SIGNATURE-----\n'
EOF
  cat >"$FAKE_BIN/hostname" <<'EOF'
#!/bin/sh
if [ "${1:-}" = -s ]; then echo "$FAKE_HOST"; else echo "$FAKE_HOST.home"; fi
EOF
  cat >"$FAKE_BIN/scutil" <<'EOF'
#!/bin/sh
[ "$*" = "--get LocalHostName" ] && echo "$FAKE_MAC_HOST"
EOF
  cat >"$FAKE_BIN/uname" <<EOF
#!/bin/sh
if [ \$# -eq 0 ]; then echo "\$FAKE_OS"; else exec "$real_uname" "\$@"; fi
EOF
  cat >"$FAKE_BIN/ssh" <<'EOF'
#!/bin/sh
echo "ssh $*" >>"$FAKE_LOG"
if [ -e "$FAKE_SSH_FAIL" ]; then
  echo "git@github.com: Permission denied (publickey)." >&2
  exit 255
fi
echo "Hi Awea! You've successfully authenticated, but GitHub does not provide shell access." >&2
exit 1
EOF
  # launchctl print exits 113 for a job that is not loaded.
  for name in systemctl launchctl notify-send osascript; do
    cat >"$FAKE_BIN/$name" <<EOF
#!/bin/sh
echo "$name \$*" >>"\$FAKE_LOG"
[ "$name \$1" = "launchctl print" ] && exit 113
[ "$name \$2" = "systemctl disable" ] && [ -e "\$FAKE_ACTIVE_RUNS.disable-fails" ] && exit 1
# A unit named in \$FAKE_ACTIVE_RUNS.unit-fails fails each systemctl call.
[ "$name" = systemctl ] && [ -s "\$FAKE_ACTIVE_RUNS.unit-fails" ] &&
  case "\$*" in *"\$(cat "\$FAKE_ACTIVE_RUNS.unit-fails")"*) exit 1 ;; esac
# systemctl is-active: active for the count in \$FAKE_ACTIVE_RUNS, then inactive (exit 3).
if [ "$name \$2" = "systemctl is-active" ]; then
  n=\$(cat "\$FAKE_ACTIVE_RUNS" 2>/dev/null || echo 0)
  [ "\$n" -gt 0 ] || exit 3
  echo \$((n - 1)) >"\$FAKE_ACTIVE_RUNS"
fi
exit 0
EOF
  done
  chmod +x "$FAKE_BIN"/*
}

# make_remote LEADER: a remote with one commit: .vault-leader, a .gitignore and a note.
make_remote() {
  local seed="$BATS_TEST_TMPDIR/seed"
  git init -q --bare "$REMOTE"
  git init -q "$seed"
  printf '%s\n' "$1" >"$seed/.vault-leader"
  printf '_inbox/\n' >"$seed/.gitignore"
  printf 'first note\n' >"$seed/note.md"
  git -C "$seed" add -A
  git -C "$seed" commit -q -m seed
  git -C "$seed" push -q "$REMOTE" main
}

# clone_vault: the git copy of the vault at $VAULT.
clone_vault() { git clone -q "$REMOTE" "$VAULT"; }

# remote_commit FILE TEXT: another machine pushes TEXT to FILE.
remote_commit() {
  local other="$BATS_TEST_TMPDIR/other"
  [ -d "$other" ] || git clone -q "$REMOTE" "$other"
  git -C "$other" pull -q --ff-only
  printf '%s\n' "$2" >"$other/$1"
  git -C "$other" add -A
  git -C "$other" commit -q -m "other: $1"
  git -C "$other" push -q origin main
}

remote_head() { git --git-dir="$REMOTE" rev-parse main; }
remote_file() { git --git-dir="$REMOTE" show "main:$1"; }
status_of() { jq -r ".$1" "$STATUS"; }
