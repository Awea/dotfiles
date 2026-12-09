#!/usr/bin/env bats
# Tests of when-free. A fake probe reads "LOAD CORES MEM_MB [IO]" from a file, and a fake
# busy probe reads the disk busy share from another file.
# shellcheck disable=SC2030,SC2031 # Each test sets its own env: bats runs each test in a subshell.

setup() {
  WF="$BATS_TEST_DIRNAME/../when-free"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  LOCK="$XDG_STATE_HOME/when-free/lock"
  PROBE_FILE="$BATS_TEST_TMPDIR/probe"
  printf '#!/usr/bin/env bash\ncat %q\n' "$PROBE_FILE" >"$BATS_TEST_TMPDIR/probe.sh"
  chmod +x "$BATS_TEST_TMPDIR/probe.sh"
  export WHEN_FREE_PROBE="$BATS_TEST_TMPDIR/probe.sh"
  BUSY_FILE="$BATS_TEST_TMPDIR/busy"
  printf '#!/usr/bin/env bash\ncat %q\n' "$BUSY_FILE" >"$BATS_TEST_TMPDIR/busy.sh"
  chmod +x "$BATS_TEST_TMPDIR/busy.sh"
  export WHEN_FREE_BUSY_PROBE="$BATS_TEST_TMPDIR/busy.sh"
  busy 100
  export WHEN_FREE_POLL=0.2 WHEN_FREE_HOLD=0 WHEN_FREE_LOAD=0.7 WHEN_FREE_MEM_MB=4096 WHEN_FREE_IO=10
  export WHEN_FREE_BUSY=20
  # The memory check of the host could warn: a quiet fake replaces it.
  printf '#!/usr/bin/env bash\n[ -f %q ] || exit 0\ncat %q\nexit 1\n' "$BATS_TEST_TMPDIR/warn" "$BATS_TEST_TMPDIR/warn" \
    >"$BATS_TEST_TMPDIR/memcheck.sh"
  chmod +x "$BATS_TEST_TMPDIR/memcheck.sh"
  export WHEN_FREE_MEM_CHECK="$BATS_TEST_TMPDIR/memcheck.sh"
  probe 1.0 20 16000
}

# A test that fails or stops leaves its background when-free: stop them, so that none
# polls for ever after the run.
teardown() {
  local pids
  pids=$(jobs -p)
  [ -z "$pids" ] || kill -CONT $pids 2>/dev/null || true
  [ -z "$pids" ] || kill $pids 2>/dev/null || true
}

probe() { printf '%s\n' "$*" >"$PROBE_FILE"; }
busy() { printf '%s\n' "$1" >"$BUSY_FILE"; }

# fake_disks FIRST SECOND: use the real busy sample on a fake /sys/block and fake disk
# numbers. The fake prints FIRST at each odd call and SECOND at each even call, so each
# sample reads FIRST, then SECOND. The disks are nvme0n1 and loop0, and nvme0n1p1 is a
# partition. Each argument is "NVME_MS PART_MS LOOP_MS", the io_ticks of each device.
fake_disks() {
  unset WHEN_FREE_BUSY_PROBE
  mkdir -p "$BATS_TEST_TMPDIR/block/nvme0n1" "$BATS_TEST_TMPDIR/block/loop0"
  export WHEN_FREE_SYS_BLOCK="$BATS_TEST_TMPDIR/block"
  export WHEN_FREE_BUSY_SAMPLE=0.5
  # shellcheck disable=SC2086 # Each argument holds three numbers.
  diskstats $1 >"$BATS_TEST_TMPDIR/disks1"
  # shellcheck disable=SC2086 # Each argument holds three numbers.
  diskstats $2 >"$BATS_TEST_TMPDIR/disks2"
  # shellcheck disable=SC2016 # The fake script expands its own $n.
  printf '#!/usr/bin/env bash\nn=$(($(cat %q 2>/dev/null || echo 0) + 1))\necho "$n" >%q\ncat %q/disks$((2 - n %% 2))\n' \
    "$BATS_TEST_TMPDIR/calls" "$BATS_TEST_TMPDIR/calls" "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/disks.sh"
  chmod +x "$BATS_TEST_TMPDIR/disks.sh"
  export WHEN_FREE_DISKSTATS_CMD="$BATS_TEST_TMPDIR/disks.sh"
}

# diskstats NVME_MS PART_MS LOOP_MS: print the diskstats lines with these io_ticks.
diskstats() {
  printf ' 259 0 nvme0n1 1 0 8 1 1 0 8 1 0 %s 2 0 0 0 0 0 0\n' "$1"
  printf ' 259 1 nvme0n1p1 1 0 8 1 1 0 8 1 0 %s 2 0 0 0 0 0 0\n' "$2"
  printf '   7 0 loop0 1 0 8 1 1 0 8 1 0 %s 2 0 0 0 0 0 0\n' "$3"
}

# wait_for FILE: wait up to 5 s for FILE to exist.
wait_for() {
  for _ in $(seq 50); do
    [ -e "$1" ] && return 0
    sleep 0.1
  done
  return 1
}

# wait_grep TEXT FILE: wait up to 5 s for TEXT in FILE.
wait_grep() {
  for _ in $(seq 50); do
    grep -q "$1" "$2" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

@test "runs the command at once when the machine is free" {
  run "$WF" echo hello
  [ "$status" -eq 0 ]
  [ "$output" = hello ]
}

@test "gives the exit code of the command" {
  run "$WF" bash -c 'exit 3'
  [ "$status" -eq 3 ]
}

@test "shows the usage and exits 2 with no command" {
  run "$WF"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage: when-free"* ]]
}

@test "WHEN_FREE=off runs the command with no probe" {
  export WHEN_FREE_PROBE=/nonexistent
  WHEN_FREE=off run "$WF" echo off
  [ "$status" -eq 0 ]
  [ "$output" = off ]
}

@test "waits while the load is high and starts when it drops" {
  probe 18.0 20 16000
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "waits for the CPU" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  probe 2.0 20 16000
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "waits while the free RAM is low" {
  probe 1.0 20 1000
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "waits for RAM" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  probe 1.0 20 8000
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "waits while the disk IO pressure is high and names it" {
  probe 1.0 20 16000 41.27
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "waits for the disk" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  grep -q "IO pressure 41.3 % (/proc/pressure/io some avg10, limit 10 %), disk 100 % busy (limit 20 %)" "$BATS_TEST_TMPDIR/err"
  grep -q "limit 20 %)\. Run io-top to see what loads it\.$" "$BATS_TEST_TMPDIR/err"
  probe 1.0 20 16000 3.50
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "WHEN_FREE_IO sets the IO pressure limit" {
  export WHEN_FREE_IO=50
  probe 1.0 20 16000 41.27
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  [ ! -s "$BATS_TEST_TMPDIR/err" ]
}

@test "the default IO pressure limit is 25 %" {
  unset WHEN_FREE_IO
  probe 1.0 20 16000 24.9
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  rm "$BATS_TEST_TMPDIR/ran"
  probe 1.0 20 16000 25.1
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "limit 25 %" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  probe 1.0 20 16000 3.0
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "a probe with no IO field does not wait for the disk" {
  probe 1.0 20 16000
  run "$WF" echo ran
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
}

@test "the real probe reads the some avg10 of the IO pressure file on Linux" {
  [ -r /proc/loadavg ] || skip "Linux only"
  unset WHEN_FREE_PROBE
  export WHEN_FREE_LOAD=1000 WHEN_FREE_MEM_MB=0
  export WHEN_FREE_PSI_IO="$BATS_TEST_TMPDIR/io"
  printf 'some avg10=41.27 avg60=9.50 avg300=4.79 total=1\nfull avg10=2.00 avg60=7.27 avg300=3.84 total=1\n' >"$WHEN_FREE_PSI_IO"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "IO pressure 41.3 %" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  printf 'some avg10=3.00 avg60=9.50 avg300=4.79 total=1\nfull avg10=50.00 avg60=7.27 avg300=3.84 total=1\n' >"$WHEN_FREE_PSI_IO"
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "does not wait for a high IO pressure while the disk is idle" {
  probe 1.0 20 16000 74.43
  busy 2
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  [ ! -s "$BATS_TEST_TMPDIR/err" ]
}

@test "waits for a high IO pressure while the disk is busy, and starts when the disk is idle" {
  probe 1.0 20 16000 41.27
  busy 85
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "disk 85 % busy (limit 20 %)" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  busy 3
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "WHEN_FREE_BUSY sets the disk busy limit" {
  export WHEN_FREE_BUSY=60
  probe 1.0 20 16000 41.27
  busy 50
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  [ ! -s "$BATS_TEST_TMPDIR/err" ]
}

@test "the default disk busy limit is 20 %" {
  unset WHEN_FREE_BUSY
  probe 1.0 20 16000 41.27
  busy 19
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  rm "$BATS_TEST_TMPDIR/ran"
  busy 21
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "disk 21 % busy (limit 20 %)" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  busy 3
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "the real busy sample reads the io_ticks of the whole disks only" {
  [ -r /proc/loadavg ] || skip "Linux only"
  probe 1.0 20 16000 41.27
  # In 0.5 s: nvme0n1 10 ms (2 %), its partition and loop0 500 ms each.
  fake_disks "1000 1000 1000" "1010 1500 1500"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  [ ! -s "$BATS_TEST_TMPDIR/err" ]
}

@test "the real busy sample gives the io_ticks share of the sample time" {
  [ -r /proc/loadavg ] || skip "Linux only"
  probe 1.0 20 16000 41.27
  # In 0.5 s: nvme0n1 450 ms, 90 %.
  fake_disks "1000 1000 1000" "1450 1000 1000"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "disk 90 % busy (limit 20 %)" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  probe 1.0 20 16000 3.0
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "with no disk numbers, a high IO pressure still makes it wait" {
  unset WHEN_FREE_BUSY_PROBE
  export WHEN_FREE_DISKSTATS=/nonexistent
  probe 1.0 20 16000 41.27
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "IO pressure 41.3 % (/proc/pressure/io some avg10, limit 10 %)\. Run io-top to see what loads it\.$" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  # The missing disk file writes no error.
  run grep -v "^when-free: waits for the disk" "$BATS_TEST_TMPDIR/err"
  [ "$status" -eq 1 ]
  probe 1.0 20 16000 3.0
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
}

@test "the real probe does not wait for the disk when the IO pressure file is gone" {
  unset WHEN_FREE_PROBE
  export WHEN_FREE_LOAD=1000 WHEN_FREE_MEM_MB=0 WHEN_FREE_PSI_IO=/nonexistent
  run "$WF" echo ran
  [ "$status" -eq 0 ]
  [ "$output" = ran ]
}

@test "the next start waits for the hold of the last start" {
  export WHEN_FREE_HOLD=2
  "$WF" sleep 10 &
  first=$!
  wait_for "$LOCK/pid"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  second=$!
  wait_grep "waits for its turn" "$BATS_TEST_TMPDIR/err"
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$second"
  kill "$first"
}

@test "the hold ends when the command stops" {
  export WHEN_FREE_HOLD=30
  "$WF" true
  run "$WF" echo next
  [ "$status" -eq 0 ]
  [ "$output" = next ]
}

@test "removes a lock whose process is dead" {
  mkdir -p "$LOCK"
  bash -c 'exit 0' &
  dead=$!
  wait "$dead"
  printf '%s\n' "$dead" >"$LOCK/pid"
  run "$WF" echo free
  [ "$status" -eq 0 ]
  [[ "$output" == *free* ]]
}

@test "removes a lock whose pid is now another process" {
  mkdir -p "$LOCK"
  printf '%s\n' "$$" >"$LOCK/pid"
  run "$WF" echo free
  [ "$status" -eq 0 ]
  [[ "$output" == *free* ]]
}

@test "takes a comma in WHEN_FREE_LOAD as a decimal point" {
  export WHEN_FREE_LOAD=0,7
  probe 2.0 20 16000
  run "$WF" echo comma
  [ "$status" -eq 0 ]
  [ "$output" = comma ]
}

@test "a stop during a long poll ends the wait at once" {
  export WHEN_FREE_POLL=10
  probe 18.0 20 16000
  "$WF" true 2>/dev/null &
  pid=$!
  wait_for "$LOCK/pid"
  start=$(date +%s)
  kill -TERM "$pid"
  wait "$pid" || true
  [ $(($(date +%s) - start)) -lt 3 ]
  [ ! -e "$LOCK" ]
}

@test "a stop during a long busy sample ends the wait at once" {
  [ -r /proc/loadavg ] || skip "Linux only"
  probe 1.0 20 16000 41.27
  fake_disks "1000 1000 1000" "1450 1000 1000"
  export WHEN_FREE_BUSY_SAMPLE=10
  "$WF" true 2>/dev/null &
  pid=$!
  wait_for "$BATS_TEST_TMPDIR/calls"
  start=$(date +%s)
  kill -TERM "$pid"
  wait "$pid" || true
  [ $(($(date +%s) - start)) -lt 3 ]
  [ ! -e "$LOCK" ]
}

@test "a stop during the wait removes the lock" {
  probe 18.0 20 16000
  "$WF" true 2>/dev/null &
  pid=$!
  wait_for "$LOCK/pid"
  kill -TERM "$pid"
  wait "$pid" || true
  [ ! -e "$LOCK" ]
}

@test "runs the command with a warning when the probe fails" {
  export WHEN_FREE_PROBE=false
  run "$WF" echo ran
  [ "$status" -eq 0 ]
  [[ "$output" == *"cannot read the load"* ]]
  [[ "$output" == *ran* ]]
}

@test "shows the memory warning once and runs the command at once" {
  printf 'RAM: swap 16.6/19.5 GiB (85 %%), 7.8 GiB available.\n' >"$BATS_TEST_TMPDIR/warn"
  run "$WF" echo ran
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "when-free: RAM: swap 16.6/19.5 GiB (85 %), 7.8 GiB available. Run mem-top to see what holds it." ]
  [ "${lines[1]}" = ran ]
}

@test "takes the lock and runs when its state folder is gone during the wait" {
  sleep 30 &
  holder=$!
  mkdir -p "$LOCK"
  printf '%s|%s\n' "$holder" "$(LC_ALL=C ps -o lstart= -p "$holder")" >"$LOCK/pid"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "waits for its turn" "$BATS_TEST_TMPDIR/err"
  rm -rf "$XDG_STATE_HOME"
  wait_for "$BATS_TEST_TMPDIR/ran"
  wait "$pid"
  kill "$holder"
}

@test "the helper of the hold ends when its state folder is gone" {
  export WHEN_FREE_HOLD=1
  mark="hold-$$-$RANDOM"
  "$WF" true "$mark"
  rm -rf "$XDG_STATE_HOME"
  sleep 3
  ! pgrep -f "when-free true $mark" >/dev/null
}

# hold_lock: start a process that holds the lock, as a run after its start. Prints its pid.
hold_lock() {
  sleep 60 &
  holder=$!
  mkdir -p "$LOCK"
  printf '%s|%s\n' "$holder" "$(LC_ALL=C ps -o lstart= -p "$holder")" >"$LOCK/pid"
  printf '%s\n' "$1" >"$LOCK/cmd"
}

@test "the first run in the queue starts first, even when it polls less often" {
  hold_lock "sleep 60"
  WHEN_FREE_POLL=2 "$WF" bash -c "echo first >>'$BATS_TEST_TMPDIR/order'" 2>/dev/null &
  first=$!
  wait_for "$XDG_STATE_HOME/when-free/queue/0000000001/pid"
  WHEN_FREE_POLL=0.1 "$WF" bash -c "echo second >>'$BATS_TEST_TMPDIR/order'" 2>/dev/null &
  second=$!
  wait_for "$XDG_STATE_HOME/when-free/queue/0000000002/pid"
  kill "$holder"
  wait "$first"
  wait "$second"
  [ "$(cat "$BATS_TEST_TMPDIR/order")" = "$(printf 'first\nsecond')" ]
}

@test "the wait line shows the current holder of the lock and its command" {
  hold_lock "mix test"
  old=$holder
  "$WF" true 2>"$BATS_TEST_TMPDIR/err" &
  pid=$!
  wait_grep "pid $old (mix test) holds the lock" "$BATS_TEST_TMPDIR/err"
  hold_lock "vagrant up"
  kill "$old"
  wait_grep "pid $holder (vagrant up) holds the lock" "$BATS_TEST_TMPDIR/err"
  kill "$holder"
  wait "$pid"
}

@test "the wait line shows the starts before it in the queue" {
  hold_lock "mix test"
  "$WF" true 2>/dev/null &
  first=$!
  wait_for "$XDG_STATE_HOME/when-free/queue/0000000001/pid"
  "$WF" true 2>"$BATS_TEST_TMPDIR/err" &
  second=$!
  wait_grep "waits for its turn: 1 start before it, pid $holder (mix test) holds the lock." "$BATS_TEST_TMPDIR/err"
  kill "$holder"
  wait "$first"
  wait "$second"
}

# The next tests run when-free in the background: a run that waits for ever fails its
# test, and does not stop the whole file.

@test "a dead run in the queue does not block the queue" {
  mkdir -p "$XDG_STATE_HOME/when-free/queue/0000000001"
  bash -c 'exit 0' &
  dead=$!
  wait "$dead"
  printf '%s|x\n' "$dead" >"$XDG_STATE_HOME/when-free/queue/0000000001/pid"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>/dev/null &
  wait_for "$BATS_TEST_TMPDIR/ran"
  [ ! -e "$XDG_STATE_HOME/when-free/queue/0000000001" ]
}

@test "a place in the queue with no pid after 10 s does not block the queue" {
  mkdir -p "$XDG_STATE_HOME/when-free/queue/0000000001"
  touch -t 202001010000 "$XDG_STATE_HOME/when-free/queue/0000000001"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>/dev/null &
  wait_for "$BATS_TEST_TMPDIR/ran"
  [ ! -e "$XDG_STATE_HOME/when-free/queue/0000000001" ]
}

@test "a file in the queue does not block the queue" {
  mkdir -p "$XDG_STATE_HOME/when-free/queue"
  touch -t 202001010000 "$XDG_STATE_HOME/when-free/queue/0000000001"
  "$WF" touch "$BATS_TEST_TMPDIR/ran" 2>/dev/null &
  wait_for "$BATS_TEST_TMPDIR/ran"
}

@test "a stopped run in the queue does not block the queue" {
  hold_lock "mix test"
  "$WF" touch "$BATS_TEST_TMPDIR/first" 2>/dev/null &
  first=$!
  wait_for "$XDG_STATE_HOME/when-free/queue/0000000001/pid"
  kill -STOP "$first"
  "$WF" touch "$BATS_TEST_TMPDIR/second" 2>/dev/null &
  second=$!
  kill "$holder"
  wait_for "$BATS_TEST_TMPDIR/second"
  wait "$second"
  kill -CONT "$first"
  wait_for "$BATS_TEST_TMPDIR/first"
  wait "$first"
}

@test "a stop during the wait in the queue removes its place" {
  hold_lock "mix test"
  "$WF" true 2>/dev/null &
  pid=$!
  wait_for "$XDG_STATE_HOME/when-free/queue/0000000001/pid"
  kill -TERM "$pid"
  wait "$pid" || true
  [ ! -e "$XDG_STATE_HOME/when-free/queue/0000000001" ]
  kill "$holder"
}

@test "the run that takes the lock leaves the queue" {
  run "$WF" echo ran
  [ "$status" -eq 0 ]
  [ -d "$XDG_STATE_HOME/when-free/queue" ]
  [ -z "$(ls -A "$XDG_STATE_HOME/when-free/queue")" ]
}
