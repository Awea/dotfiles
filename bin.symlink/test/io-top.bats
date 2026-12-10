#!/usr/bin/env bats
# Tests of io-top. A fake process table, fake disk numbers and a fake IO pressure file come
# from files. The fake commands print the file of the first sample at the first call and
# the file of the second sample after.
# Run: ASDF_BATS_VERSION=1.8.2 bats bin.symlink/test/
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  IT="$BATS_TEST_DIRNAME/../io-top"
  T=$BATS_TEST_TMPDIR
  for kind in ps disk; do
    cat >"$T/$kind.sh" <<EOF
#!/usr/bin/env bash
if [ -e "$T/$kind.called" ]; then cat "$T/${kind}2"; else : >"$T/$kind.called"; cat "$T/${kind}1"; fi
EOF
    chmod +x "$T/$kind.sh"
    : >"$T/${kind}1"
    : >"$T/${kind}2"
  done
  export IO_TOP_PROC="$T/ps.sh" IO_TOP_DISK="$T/disk.sh" IO_TOP_PSI="$T/psi"
  export IO_TOP_STORE="$T/store"
  unset IO_TOP_PCT IO_TOP_NIX_MIN
  psi 1.50 0.75
}

# psi SOME FULL: the fake IO pressure file, avg10 values in %.
psi() {
  printf 'some avg10=%s avg60=2.00 avg300=1.00 total=100\nfull avg10=%s avg60=1.00 avg300=0.50 total=50\n' \
    "$1" "$2" >"$T/psi"
}

# proc SAMPLE PID STAT READ_BYTES WRITE_BYTES NAME: a row of the fake process table.
proc() { printf '%s\t%s\t%s\t%s\t%s\n' "${@:2}" >>"$T/ps$1"; }

# disk SAMPLE NAME READ_SECTORS WRITE_SECTORS IO_MS: a row of the fake disk numbers.
disk() { printf '%s %s %s %s\n' "${@:2}" >>"$T/disk$1"; }

@test "the report shows the IO pressure and the disk rates" {
  psi 12.30 8.10
  disk 1 nvme0n1 0 0 0
  disk 2 nvme0n1 2048 8192 870
  disk 1 sda 0 0 0
  disk 2 sda 2048 0 100
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "IO pressure: some 12.3 %, full 8.1 % (avg10). Disk: read 2.0 MB/s, write 4.0 MB/s, busy 87 %." ]
}

@test "the report says when the IO pressure is not available" {
  rm "$T/psi"
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "IO pressure: not available." ]
}

@test "the report ranks the writers by write rate" {
  proc 1 101 S 0 0 claude
  proc 2 101 S 0 4194304 claude
  proc 1 102 S 0 0 zed
  proc 2 102 S 1048576 1048576 zed
  proc 1 103 S 0 0 idle
  proc 2 103 S 0 0 idle
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "Top writers in 0 s (your processes only, root ones need sudo iotop):" ]
  [[ "${lines[3]}" =~ ^\ +4\.0\ +0\.0\ +1\ \ claude$ ]]
  [[ "${lines[4]}" =~ ^\ +1\.0\ +1\.0\ +1\ \ zed$ ]]
  [[ "$output" != *idle* ]]
}

@test "the report ranks a small write rate in a locale with a decimal comma" {
  proc 1 101 S 0 0 small
  proc 2 101 S 0 314573 small
  proc 1 102 S 0 0 reader
  proc 2 102 S 1048576 0 reader
  LC_ALL=fr_FR.UTF-8 run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "${lines[3]}" =~ ^\ +0\.3\ +0\.0\ +1\ \ small$ ]]
  [[ "${lines[4]}" =~ ^\ +0\.0\ +1\.0\ +1\ \ reader$ ]]
}

@test "the report divides the bytes by the sample seconds" {
  proc 1 101 S 0 0 claude
  proc 2 101 S 0 4194304 claude
  run "$IT" -s 2
  [ "$status" -eq 0 ]
  [[ "${lines[3]}" =~ ^\ +2\.0\ +0\.0\ +1\ \ claude$ ]]
}

@test "the report groups a name with spaces" {
  proc 1 101 S 0 0 'Isolated Web Co'
  proc 2 101 S 0 1048576 'Isolated Web Co'
  proc 1 102 S 0 0 'Isolated Web Co'
  proc 2 102 S 0 1048576 'Isolated Web Co'
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "${lines[3]}" =~ ^\ +2\.0\ +0\.0\ +2\ \ Isolated\ Web\ Co$ ]]
}

@test "the report counts a new process and skips an ended one" {
  proc 1 101 S 0 9999999999 gone
  proc 2 102 S 0 3145728 new
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "${lines[3]}" =~ ^\ +3\.0\ +0\.0\ +1\ \ new$ ]]
  [[ "$output" != *gone* ]]
}

@test "the report cuts the top list at -n" {
  for i in 1 2 3; do
    proc 1 "10$i" S 0 0 "prog$i"
    proc 2 "10$i" S 0 "$((i * 1048576))" "prog$i"
  done
  run "$IT" -s 0 -n 2
  [ "$status" -eq 0 ]
  [[ "${lines[3]}" =~ prog3$ ]]
  [[ "${lines[4]}" =~ prog2$ ]]
  [[ "$output" != *prog1* ]]
}

@test "the report says when no process of the user reads or writes" {
  proc 1 101 S 0 0 claude
  proc 2 101 S 0 0 claude
  proc 2 1 S - - systemd
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "Top writers in 0 s: none of your processes reads or writes." ]
}

@test "the report says the writers are not available with no bytes for each process, as on macOS" {
  proc 1 101 S - - claude
  proc 2 101 S - - claude
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "Top writers: not available on this host (no bytes for each process)." ]
}

@test "the report lists the processes in D state, and in U state as on macOS" {
  proc 2 201 D 0 0 'kworker/u82:20+flush-259:0'
  proc 2 202 DNsl 0 0 nix-daemon
  proc 2 203 U 0 0 mds_stores
  proc 2 204 S 0 0 zsh
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"Processes in D state:"$'\n'"  201 D kworker/u82:20+flush-259:0"$'\n'"  202 DNsl nix-daemon"$'\n'"  203 U mds_stores"* ]]
  [[ "$output" != *zsh* ]]
}

@test "the report says when no process is in D state" {
  proc 2 204 S 0 0 zsh
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"Processes in D state: none."* ]]
}

@test "the report shows the new store copies, newest first" {
  mkdir -p "$T/store/aaa-source" "$T/store/.links"
  sleep 1
  mkdir -p "$T/store/bbb-src"
  : >"$T/store/ccc-foo.drv"
  : >"$T/store/ddd.lock"
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"New $T/store copies in 60 min: 2, 0 MB. Newest:"$'\n'"  bbb-src"$'\n'"  aaa-source"* ]]
  [[ "$output" != *.links* && "$output" != *.drv* && "$output" != *.lock* ]]
}

@test "the report says none for a store with no store" {
  run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"New $T/store copies in 60 min: none."* ]]
}

@test "the report says none for a store with no new copy" {
  mkdir -p "$T/store/aaa-source"
  # -cmin -0 finds no path: each path of the store is then an old copy.
  IO_TOP_NIX_MIN=0 run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"New $T/store copies in 0 min: none."* ]]
}

@test "the report says none when a store path goes away before its sort" {
  mkdir -p "$T/store/aaa-source" "$T/bin"
  printf '#!/usr/bin/env bash\necho "ls: cannot access" >&2\nexit 2\n' >"$T/bin/ls"
  chmod +x "$T/bin/ls"
  PATH="$T/bin:$PATH" run "$IT" -s 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"New $T/store copies in 60 min: none."* ]]
}

@test "a bad -n or -s exits 2 with the usage" {
  run "$IT" -s 08
  [ "$status" -eq 2 ]
  [[ "$output" == "io-top: usage: "* ]]
  run "$IT" -n 0
  [ "$status" -eq 2 ]
  run "$IT" -n x
  [ "$status" -eq 2 ]
  [[ "$output" == "io-top: usage: "* ]]
  run "$IT" -s
  [ "$status" -eq 2 ]
  run "$IT" --nope
  [ "$status" -eq 2 ]
}

# watch_env: fake pidstat, iostat and sudo on the PATH, and a watch that stops after one
# spike. The fake sudo runs a command when SUDO_OK is 0, as sudo -n with no password.
watch_env() {
  mkdir -p "$T/bin"
  printf '#!/usr/bin/env bash\necho "pidstat $*"\n' >"$T/bin/pidstat"
  printf '#!/usr/bin/env bash\necho "iostat $*"\n' >"$T/bin/iostat"
  cat >"$T/bin/sudo" <<'SUDO'
#!/usr/bin/env bash
[ "${SUDO_OK:-0}" -eq 0 ] || exit 1
[ "$1" = -n ] && shift
[ "$1" = true ] && exit 0
echo "sudo $*"
SUDO
  chmod +x "$T/bin/pidstat" "$T/bin/iostat" "$T/bin/sudo"
  export PATH="$T/bin:$PATH" IO_TOP_STATE="$T/state" IO_TOP_POLL=0 IO_TOP_GAP=0 IO_TOP_SPIKES=1
  export IO_TOP_BUSY_SAMPLE=0
}

@test "--watch saves a spike folder at the limit of 25 %" {
  watch_env
  psi 25.00 20.00
  run "$IT" --watch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "io-top: waits for an IO pressure of 25 % or more, with a disk 20 % busy or more. Stop with ctrl+c." ]
  dir=$(echo "$T"/state/spike-*)
  [ -d "$dir" ]
  [[ "${lines[1]}" =~ ^io-top:\ spike\ at\ [0-9:]{8},\ IO\ pressure\ 25\.0\ %:\ $dir$ ]]
  grep -q '^some avg10=25.00' "$dir/psi.txt"
  grep -q '^IO pressure: some 25.0 %' "$dir/report.txt"
  [ "$(cat "$dir/pidstat.txt")" = "pidstat -d -h -l 2 3" ]
  [ "$(cat "$dir/iostat.txt")" = "iostat -x 2 3" ]
  [ "$(cat "$dir/iotop.txt")" = "sudo iotop -b -o -t -n 3 -d 2" ]
}

@test "--watch takes the limit from IO_TOP_PCT" {
  watch_env
  psi 5.00 1.00
  IO_TOP_PCT=5 run "$IT" --watch
  [ "$status" -eq 0 ]
  [[ "${lines[1]}" == "io-top: spike at "* ]]
}

@test "--watch skips iotop when sudo asks a password" {
  watch_env
  psi 30.00 20.00
  SUDO_OK=1 run "$IT" --watch
  [ "$status" -eq 0 ]
  dir=$(echo "$T"/state/spike-*)
  [ -f "$dir/report.txt" ]
  [ ! -e "$dir/iotop.txt" ]
}

@test "--watch stops with no IO pressure file, as on macOS" {
  watch_env
  rm "$T/psi"
  run "$IT" --watch
  [ "$status" -eq 2 ]
  [ "$output" = "io-top: --watch reads /proc/pressure/io: Linux only." ]
}

@test "--watch saves a spike when the disk is busy" {
  watch_env
  psi 75.00 20.00
  disk 1 nvme0n1 0 0 0
  disk 2 nvme0n1 0 0 200
  run "$IT" --watch
  [ "$status" -eq 0 ]
  [[ "${lines[1]}" == "io-top: spike at "* ]]
  [ -d "$(echo "$T"/state/spike-*)" ]
}

@test "--watch skips an IO pressure with an idle disk, as when-free does" {
  watch_env
  psi 75.00 20.00
  disk 1 nvme0n1 0 0 0
  disk 2 nvme0n1 0 0 190
  IO_TOP_POLL=1 run timeout 3 "$IT" --watch
  [ "$status" -eq 124 ]
  [ "${#lines[@]}" -eq 1 ]
  [ ! -e "$T/state" ]
}

@test "--watch takes the busy limit from IO_TOP_BUSY" {
  watch_env
  psi 75.00 20.00
  disk 1 nvme0n1 0 0 0
  disk 2 nvme0n1 0 0 50
  IO_TOP_BUSY=5 run "$IT" --watch
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "io-top: waits for an IO pressure of 25 % or more, with a disk 5 % busy or more. Stop with ctrl+c." ]
  [[ "${lines[1]}" == "io-top: spike at "* ]]
}

@test "--watch reads a busy limit with a decimal point" {
  watch_env
  psi 75.00 20.00
  disk 1 nvme0n1 0 0 0
  disk 2 nvme0n1 0 0 190
  IO_TOP_BUSY=20.5 IO_TOP_POLL=1 run timeout 3 "$IT" --watch
  [ "$status" -eq 124 ]
  [ ! -e "$T/state" ]
}
