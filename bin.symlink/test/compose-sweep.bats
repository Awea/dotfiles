#!/usr/bin/env bats
# Tests of compose-sweep. A fake docker on PATH prints the containers of a file and writes
# each other call to a file. docker network ls prints the network net-PROJECT of its label
# filter.
# Run: bats bin.symlink/test/

setup() {
  CS="$BATS_TEST_DIRNAME/../compose-sweep"
  T=$BATS_TEST_TMPDIR
  mkdir -p "$T/bin" "$T/ws/live"
  cat >"$T/bin/docker" <<EOF
#!/usr/bin/env bash
if [ "\$1" = ps ]; then
  [ -e "$T/down" ] && exit 1
  cat "$T/containers"
  exit 0
fi
printf '%s\n' "\$*" >>"$T/calls"
if [ "\$1" = rm ] && [ -e "$T/fail" ]; then
  echo boom >&2
  exit 1
fi
if [ "\$1 \$2" = "network ls" ]; then
  for a in "\$@"; do case \$a in label=com.docker.compose.project=*) echo "net-\${a##*=}" ;; esac; done
fi
exit 0
EOF
  chmod +x "$T/bin/docker"
  PATH="$T/bin:$PATH"
  export COMPOSE_SWEEP_WORKSPACE="$T/ws"
  : >"$T/containers"
  : >"$T/calls"
}

# row NAME PROJECT STATE WORKDIR: a container of the fake docker.
row() { printf '%s\t%s\t%s\t%s\n' "$@" >>"$T/containers"; }

@test "removes a stack whose folder is gone" {
  row a-db-1 a exited "$T/ws/gone"
  row a-web-1 a exited "$T/ws/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ "$output" = "compose-sweep: removed the stack a of $T/ws/gone" ]
  [ "$(cat "$T/calls")" = "rm a-db-1
rm a-web-1
network ls -q --filter label=com.docker.compose.project=a
network rm net-a" ]
}

@test "keeps a stack whose folder exists" {
  row b-db-1 b exited "$T/ws/live"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a gone stack with a running container" {
  row c-db-1 c running "$T/ws/gone"
  row c-web-1 c exited "$T/ws/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a gone stack with a container that restarts or is paused" {
  row r-db-1 r restarting "$T/ws/gone-r"
  row r-web-1 r exited "$T/ws/gone-r"
  row q-db-1 q paused "$T/ws/gone-q"
  row p-db-1 p restarting "$T/ws/gone-p"
  row p-s3-1 p exited "$T/ws/live"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "removes a created or dead container of a gone stack" {
  row s-db-1 s created "$T/ws/gone"
  row s-web-1 s dead "$T/ws/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ "$output" = "compose-sweep: removed the stack s of $T/ws/gone" ]
}

@test "removes the stack of a gone folder of a linked workspace, by either path" {
  mkdir -p "$T/real"
  ln -s "$T/real" "$T/link"
  export COMPOSE_SWEEP_WORKSPACE="$T/link"
  row a-db-1 a exited "$T/link/gone"
  row b-db-1 b exited "$T/real/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ "$output" = "compose-sweep: removed the stack a of $T/link/gone
compose-sweep: removed the stack b of $T/real/gone" ]
}

@test "removes only the gone containers of a shared project name" {
  row p-db-1 p exited "$T/ws/gone"
  row p-s3-1 p exited "$T/ws/live"
  run "$CS"
  [ "$status" -eq 0 ]
  [ "$output" = "compose-sweep: removed the container p-db-1 of p ($T/ws/gone)" ]
  [ "$(cat "$T/calls")" = "rm p-db-1" ]
}

@test "keeps a running gone container of a shared project name" {
  row p-db-1 p running "$T/ws/gone"
  row p-s3-1 p exited "$T/ws/live"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a gone folder outside the workspace" {
  row d-db-1 d exited "$T/other/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a folder that only starts with the workspace name" {
  row e-db-1 e exited "$T/ws-old/gone"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a container with no working dir label" {
  row f-db-1 f exited ""
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}

@test "keeps a working dir with a space whole" {
  row g-db-1 g exited "$T/ws/gone dir"
  run "$CS"
  [ "$status" -eq 0 ]
  [ "$output" = "compose-sweep: removed the stack g of $T/ws/gone dir" ]
}

@test "goes on after a failed rm, and keeps the network of the stack" {
  row a-db-1 a exited "$T/ws/gone-a"
  row b-db-1 b exited "$T/ws/gone-b"
  touch "$T/fail"
  run "$CS"
  [ "$status" -eq 0 ]
  [[ "$output" == *boom* ]]
  [[ "$output" != *removed* ]]
  [ "$(cat "$T/calls")" = "rm a-db-1
rm b-db-1" ]
}

@test "does nothing when docker is missing or down" {
  row a-db-1 a exited "$T/ws/gone"
  mkdir "$T/nodocker"
  for tool in bash cat cut sort; do ln -s "$(command -v "$tool")" "$T/nodocker/$tool"; done
  run env PATH="$T/nodocker" "$BASH" "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  touch "$T/down"
  run "$CS"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$T/calls" ]
}
