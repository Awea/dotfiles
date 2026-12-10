# code.awk: the code view of guard.sh for its path rules. It reads a shell command on
# stdin and prints it with the text that the shell does not run removed:
# - the body of a heredoc that no shell reads: a heredoc with a quoted delimiter, or an
#   unquoted one with no $( and no ` in it, on a line with no bash, sh, zsh, dash, ksh,
#   eval, source or . word. A python3 - <<'EOF' body is data for the path rules.
# - a quoted word with a space in it, which is a whole word (a grep pattern, a commit
#   message), except after a word that runs its text: a -c (bash -c, also -lc or -euc),
#   eval, the -S of env, a <<<, --run, --exec or -x, and the target of a >, >| or >&. A
#   double-quoted word with a $( or a ` stays. A line that names a shell (a text piped to
#   sh), a rex send, a send-keys, a watch or a command that writes keeps all its quoted
#   words, but not a message after -m or --message: no command that writes takes a text
#   with a space there, and the message of a commit can name a write.
# - a message after -m or --message that is "$(cat <<'EOF' .. EOF)" alone, on a line that
#   runs no text: the body of a quoted heredoc is text for cat. A body line that starts
#   with the delimiter keeps the word: bash ends the heredoc at EOF) too.
# A comment stays as it is, so that its quotes do not open a text. A \037 before its #
# marks it for guard.sh. A backslash and a newline out of a quote and a comment join 2
# lines into one command: the view has a space there. A << after an open (( is a shift.
# POSIX awk only.

{ cmd = cmd (NR > 1 ? "\n" : "") $0 }

END {
  N = split(cmd, G, "")
  nl = split(cmd, LINES, "\n")
  # LR: the line runs a text (keep its quoted words, and copy them). LW: the line writes a
  # file (keep its quoted words in place).
  # A line that ends with an odd run of \ goes on in the next line: the flags also read
  # the joined lines.
  for (k = 1; k <= nl; k = e + 1) {
    t = LINES[k]
    for (e = k; e < nl && match(LINES[e], /\\+$/) && RLENGTH % 2 == 1; e++)
      t = substr(t, 1, length(t) - 1) LINES[e + 1]
    r = runs_text(t); w = writes(t)
    for (j = k; j <= e; j++) { LR[j] = r || runs_text(LINES[j]); LW[j] = w || writes(LINES[j]) }
  }
  ln = 1
  out = ""; line = ""; prev = ""; cur = ""; nh = 0; copies = ""
  i = 1
  while (i <= N) {
    c = G[i]
    if (c == "'") {
      j = i + 1
      while (j <= N && G[j] != "'") j++
      word(i, j, 0)
      i = j + 1
    } else if (c == "\"" && (j = catdoc(i)) > 0) {
      emit("\"\""); cur = "''"
      i = j
    } else if (c == "\"") {
      j = i + 1
      while (j <= N && G[j] != "\"") { if (G[j] == "\\") j++; j++ }
      word(i, j, 1)
      i = j + 1
    } else if (c == "\\") {
      if (G[i + 1] == "\n") {
        # The shell drops the \ and the newline: a word goes on in the next line.
        if (cur == "") emit(" ")
        ln++
      } else {
        emit(c G[i + 1]); cur = cur c G[i + 1]
      }
      i += 2
    } else if (c == "#" && cur == "" && (i == 1 || index(" \t\n;&|(", G[i - 1]) > 0)) {
      emit("\037")
      while (i <= N && G[i] != "\n") { emit(G[i]); i++ }
    } else if (c == "<" && G[i + 1] == "<" && G[i + 2] != "<" && G[i - 1] != "<" && !arith()) {
      i = heredoc(i + 2)
    } else if (c == "\n") {
      emit(copies); copies = ""
      emit(c); i++; ln++
      endword(); prev = ""
      i = bodies(i)
      line = ""
    } else if (c == " " || c == "\t") {
      emit(c); endword(); i++
    } else if ((c == "|" || c == "&") && G[i - 1] == ">") {
      emit(c); cur = cur c; i++
    } else if (index(";&|()`", c) > 0) {
      emit(c); endword(); prev = ""; i++
    } else {
      emit(c); cur = cur c; i++
    }
  }
  printf "%s%s", out, copies
}

function emit(t) { out = out t; line = line t }

# arith(): 1 when the line has an open (( : a << in it is a shift.
function arith(   t, o) {
  t = line
  o = gsub(/\(\(/, "", t)
  return o > gsub(/\)\)/, "", t)
}

function endword() {
  if (cur != "") prev = cur
  cur = ""
}

# word(s, e, dq): the quoted text G[s] to G[e]. Drop it when it is a whole word with a space
# and the word before it does not run it.
# A word after a >, >| or >& is the target of a redirection: it stays. The lines that the word spans,
# and the lines that a \ at the end joins to them, decide when a line keeps its words.
function word(s, e, dq,   t, k, whole, nx, run, wr, msg) {
  t = ""
  for (k = s; k <= e && k <= N; k++) t = t G[k]
  run = LR[ln]; wr = LW[ln]
  for (k = ln + gsub(/\n/, "\n", t); ln < k; ) { ln++; if (LR[ln]) run = 1; if (LW[ln]) wr = 1 }
  # In double quotes the shell drops a \ and a newline.
  if (dq) gsub(/\\\n/, "", t)
  for (k = ln; k < nl && LINES[k] ~ /\\$/; ) { k++; if (LR[k]) run = 1; if (LW[k]) wr = 1 }
  nx = (e + 1 <= N) ? G[e + 1] : ""
  msg = (cur == "" && (prev ~ /^-[A-Za-z]*m$/ || prev == "--message")) || cur == "--message="
  whole = ((cur == "" || msg) && (nx == "" || index(" \t\n;&|)", nx) > 0))
  if (runs(prev)) run = 1
  if (whole && t ~ /[ \t\n]/ && !run && (msg || (!wr && prev !~ />[|&]?$/)) && !(dq && (index(t, "$(") || index(t, "`")))) {
    emit(dq ? "\"\"" : "''")
    cur = "''"
    return
  }
  # A kept text that a shell can run stays in place, so that its command keeps all its
  # words. A copy of it at the end of the line starts a command of its own, so that its cd
  # is at the start of a command.
  emit(t)
  if (whole && run && t ~ /[ \t\n]/) copies = copies " ; " t
  cur = cur t
}

# catdoc(i): for the message word "$(cat <<'D'\nBODY\nD\n)" that starts at i, the position
# after its closing quote, else 0. No heredoc of the line waits for its body, and the line
# runs no text. A " or a ) in the body does not end the word.
function catdoc(i,   s, h, d, strip, n, L, k, l, p, t) {
  if (nh > 0 || LR[ln] || runs(prev)) return 0
  if (!((cur == "" && (prev ~ /^-[A-Za-z]*m$/ || prev == "--message")) || cur == "--message=")) return 0
  s = substr(cmd, i)
  k = index(s, "\n")
  if (k == 0) return 0
  h = substr(s, 1, k - 1)
  if (h !~ /^"\$\(cat[ \t]+<<-?[ \t]*('[A-Za-z0-9_.-]+'|"[A-Za-z0-9_.-]+")[ \t]*$/) return 0
  strip = (h ~ /<<-/)
  d = h
  sub(/^[^<]*<<-?[ \t]*./, "", d)
  sub(/.[ \t]*$/, "", d)
  n = split(substr(s, k + 1), L, "\n")
  p = k + 1
  for (k = 1; k <= n; k++) {
    l = L[k]
    if (strip) sub(/^\t+/, "", l)
    p += length(L[k]) + 1
    if (l == d) break
    if (substr(l, 1, length(d)) == d) return 0
  }
  if (k > n) return 0
  if (!match(substr(s, p), /^[ \t\n]*\)"/)) return 0
  p += RLENGTH
  t = substr(s, p, 1)
  if (t != "" && index(" \t\n;&|)", t) == 0) return 0
  t = substr(s, 1, p - 1)
  ln += gsub(/\n/, "", t)
  line = ""
  return i + p - 1
}

# runs_text(l): 1 when the line l runs a text: a shell, a rex send, a send-keys or a watch.
function runs_text(l) {
  return shell_line(l) || l ~ /rex[ \t].*send|send-keys|(^|[ \t;&|(`])watch[ \t]/
}

# writes(l): 1 when the line l has a command word that writes a file.
function writes(l) {
  return (" " l) ~ /[ \t;&|(`<{!](\/([^ \t]*\/)?)?(tee|cp|mv|rm|ln|dd|truncate|install|sponge)[ \t]/ ||
    l ~ /(sed|perl)[ \t].*(-[a-zA-Z]*i|--in-place)/ || (" " l) ~ /[ \t\/]rg[ \t].*--pre([ \t]|=)/
}

# runs(w): 1 when the word w makes the next word a command text.
function runs(w) {
  return w ~ /^-[A-Za-z]*c$/ || w == "eval" || w ~ /^-[A-Za-z]*S$/ || w ~ /^--split-string/ ||
    w ~ /<<<$/ || w ~ /^--(run|exec|command)$/ || w == "-x"
}

# shell_line(l): 1 when the line l has a word that runs a shell text.
function shell_line(l) {
  return (" " l " ") ~ /[ \t;&|(`\/](bash|sh|zsh|dash|ksh|eval|source|\.)[ \t\n;&|)]/
}

# heredoc(p): read the delimiter after << at p, keep it for the next newline, and give the
# position after it.
function heredoc(p,   strip, q, d, c) {
  emit("<<")
  strip = 0; q = 0; d = ""
  if (G[p] == "-") { strip = 1; emit("-"); p++ }
  while (p <= N && (G[p] == " " || G[p] == "\t" || (G[p] == "\\" && G[p + 1] == "\n"))) {
    if (G[p] == "\\") { p += 2; ln++ } else { emit(G[p]); p++ }
  }
  while (p <= N) {
    c = G[p]
    if (c == "\\" && G[p + 1] == "\n") { p += 2; ln++; continue }
    if (index(" \t\n;&|<>()", c) > 0) break
    if (c == "'" || c == "\"") q = 1
    else if (c == "\\") { q = 1; emit(c); p++; c = G[p]; d = d c }
    else d = d c
    emit(c); p++
  }
  nh++
  HD[nh] = d; HQ[nh] = q; HS[nh] = strip
  return p
}

# bodies(p): after a newline at p - 1, the bodies of the heredocs of the line. Give the
# position after the last delimiter line.
function bodies(p,   k, shell, st, e, s, l, body, keep, found) {
  if (nh == 0) return p
  shell = shell_line(line)
  for (k = 1; k <= nh; k++) {
    body = ""; found = 0
    while (p <= N) {
      st = p
      while (p <= N && G[p] != "\n") p++
      l = ""
      for (e = st; e < p; e++) l = l G[e]
      s = l
      if (HS[k]) sub(/^\t+/, "", s)
      p++; ln++
      if (s == HD[k]) { found = 1; break }
      body = body l "\n"
    }
    keep = shell || (!HQ[k] && (index(body, "$(") || index(body, "`")))
    if (keep) out = out body
    if (found) out = out l (p <= N + 1 ? "\n" : "")
  }
  nh = 0
  return p
}
