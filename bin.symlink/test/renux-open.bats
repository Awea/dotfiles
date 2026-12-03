#!/usr/bin/env bats
# Tests of renux-open, with a fake Leaf, Fresh and picture-view that write their arguments.
# Run: bats bin.symlink/test/

setup() {
  RO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/renux-open"
  LOG="$BATS_TEST_TMPDIR/log"
  for prog in leaf fresh picture-view; do
    printf '#!/bin/sh\n{ printf "%%s" "%s"; printf " [%%s]" "$@"; echo; } >>"%s"\n' \
      "$prog" "$LOG" >"$BATS_TEST_TMPDIR/$prog"
    chmod +x "$BATS_TEST_TMPDIR/$prog"
  done
  export LEAF_BIN="$BATS_TEST_TMPDIR/leaf" FRESH_BIN="$BATS_TEST_TMPDIR/fresh"
  export PICTURE_VIEW_BIN="$BATS_TEST_TMPDIR/picture-view"
}

@test "the peek opens a markdown file in Leaf" {
  run "$RO" view 12 "notes/a b.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "leaf [open] [notes/a b.md]" ]
}

@test "the markdown extension can be in capitals or long" {
  "$RO" view 1 README.MD
  "$RO" view 1 doc.markdown
  [ "$(grep -c '^leaf ' "$LOG")" -eq 2 ]
}

@test "the peek opens another file in Fresh at its line" {
  run "$RO" view 42 src/main.zig
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "fresh [src/main.zig:42]" ]
}

@test "a name with .md before its end opens in Fresh" {
  run "$RO" view 3 notes.md.orig
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "fresh [notes.md.orig:3]" ]
}

@test "a usage error exits 2 and starts nothing" {
  run "$RO" view 12
  [ "$status" -eq 2 ]
  run "$RO"
  [ "$status" -eq 2 ]
  run "$RO" +14 notes/a.md
  [ "$status" -eq 2 ]
  [ ! -e "$LOG" ]
}

@test "the peek opens a picture in picture-view" {
  run "$RO" view 1 shot.png
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "picture-view [shot.png]" ]
}

@test "the peek opens a mermaid file in picture-view" {
  run "$RO" view 3 flow.mmd
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "picture-view [flow.mmd]" ]
}

@test "the extension can be in capitals and the path has spaces" {
  for f in "My Diagram.MMD" "a b.PNG" x.svg y.JPEG z.webp p.gif q.jpg r.bmp; do
    "$RO" view 1 "$f"
  done
  [ "$(grep -c '^picture-view ' "$LOG")" -eq 8 ]
  grep -qxF 'picture-view [My Diagram.MMD]' "$LOG"
}

@test "each picture type that Renux opens at once goes to picture-view, not Fresh" {
  for f in a.ico b.tif c.tiff d.avif e.heic; do
    "$RO" view 1 "$f"
  done
  [ "$(grep -c '^picture-view ' "$LOG")" -eq 5 ]
}

@test "a pdf still opens in Fresh" {
  run "$RO" view 1 doc.pdf
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "fresh [doc.pdf:1]" ]
}

@test "with no PICTURE_VIEW_BIN, renux-open runs the picture-view next to it" {
  unset PICTURE_VIEW_BIN
  dir="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$dir"
  cp "$RO" "$dir/renux-open"
  cp "$BATS_TEST_TMPDIR/picture-view" "$dir/picture-view"
  run "$dir/renux-open" view 1 shot.png
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "picture-view [shot.png]" ]
}
