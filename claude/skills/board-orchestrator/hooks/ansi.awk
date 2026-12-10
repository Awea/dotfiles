# ansi.awk: the $'..' scan of guard.sh. It reads a shell command on stdin and exits 0 when
# the shell reads a $'..' text in it, else 1. It follows the shell: a '..' text, a "..."
# text (no $'..' text in it), a $( .. ), a ( .. ), a (( .. )), a ` .. `, a ${ .. }, a
# heredoc and a # comment. In a ${ .. } a $' counts, also in a "..." text: bash reads
# "${x:-$'a'}" as $'..'. A heredoc body with a $' counts, as a shell can read it. A text
# that is still open at the end counts too: the scan cannot see where it ends. A $( .. ) or
# a ( .. ) with a case word stays open to the end, so it counts: the ) of a case pattern
# does not close it. POSIX awk only.

{ cmd = cmd (NR > 1 ? "\n" : "") $0 }

END {
  N = split(cmd, G, "")
  # S[1..n]: the open contexts. c: code (the top, a $( or a ( ), d: a "..." text, b: a
  # ` .. `, r: a ${ .. }, a: a (( .. )), p: a ( .. ) in a (( .. )). K[n]: the case words
  # of a c context. H[1..nh]: the heredocs that start at the next line, and HT[k]
  # 1 for a <<-.
  n = 0; push("c")
  nh = 0
  i = 1
  while (i <= N) {
    c = G[i]; t = S[n]
    if (c == "\\") { i += 2; continue }
    if (c == "\n" && nh > 0) { i = bodies(i + 1); continue }
    if (t == "d") {
      if (c == "\"") n--
      else if (c == "$" && G[i + 1] == "(" && G[i + 2] == "(") { push("a"); i += 2 }
      else if (c == "$" && G[i + 1] == "(") { push("c"); i++ }
      else if (c == "$" && G[i + 1] == "{") { push("r"); i++ }
      else if (c == "`") push("b")
      i++
      continue
    }
    if (c == "$" && G[i + 1] == "'") exit 0
    if (c == "'") {
      i++
      while (i <= N && G[i] != "'") i++
      if (i > N) exit 0
    } else if (c == "\"") push("d")
    else if (c == "$" && G[i + 1] == "(" && G[i + 2] == "(") { push("a"); i += 2 }
    else if (c == "$" && G[i + 1] == "(") { push("c"); i++ }
    else if (c == "$" && G[i + 1] == "{") { push("r"); i++ }
    else if (t == "a" || t == "p") {
      if (c == "(") push("p")
      else if (c == ")" && t == "p") n--
      else if (c == ")" && G[i + 1] == ")") { n--; i++ }
    } else if (c == "(" && G[i + 1] == "(" && t == "c" && start(i)) { push("a"); i++ }
    else if (c == "(") push("c")
    else if (c == ")" && t == "c" && K[n] > 0) { }
    else if (c == ")" && t == "c" && n > 1) n--
    else if (c == "}" && t == "r") n--
    else if (c == "`") { if (t == "b") n--; else push("b") }
    else if (c == "#" && t != "r" && start(i)) {
      while (i + 1 <= N && G[i + 1] != "\n") i++
    } else if (c == "<" && G[i + 1] == "<" && G[i + 2] != "<" && G[i - 1] != "<" && t != "r") i = heredoc(i + 2) - 1
    else if (t == "c" && start(i) && keyword(i, "case")) K[n]++
    i++
  }
  exit (n > 1 || nh > 0 ? 0 : 1)
}

function push(k) { S[++n] = k; K[n] = 0 }

# start(i): 1 when G[i] starts a word.
function start(i) { return i == 1 || index(" \t\n;&|(`", G[i - 1]) > 0 }

# keyword(i, w): 1 when the word at G[i] is w.
function keyword(i, w,   k) {
  for (k = 1; k <= length(w); k++) if (G[i + k - 1] != substr(w, k, 1)) return 0
  return i + length(w) > N || index(" \t\n;&|)", G[i + length(w)]) > 0
}

# heredoc(i): read the delimiter of a << at G[i] (after the <<) into H, and return the
# index after it.
function heredoc(i,   d, dash) {
  dash = 0
  if (G[i] == "-") { dash = 1; i++ }
  while (G[i] == " " || G[i] == "\t") i++
  d = ""
  while (i <= N && index(" \t\n;&|<>()", G[i]) == 0) {
    if (index("'\"\\", G[i]) == 0) d = d G[i]
    i++
  }
  if (d == "") exit 0
  H[++nh] = d; HT[nh] = dash
  return i
}

# bodies(i): skip the heredoc bodies that start at G[i], and return the index after them.
# A body with a $' or with no end line counts as a $'..' text.
function bodies(i,   j, k, l, e) {
  for (k = 1; k <= nh; k++) {
    while (1) {
      if (i > N) exit 0
      e = i
      while (e <= N && G[e] != "\n") e++
      l = ""
      for (j = i; j < e; j++) l = l G[j]
      i = e + 1
      if (HT[k]) sub(/^\t+/, "", l)
      if (l == H[k]) break
      if (index(l, "$'") > 0) exit 0
    }
  }
  nh = 0
  return i
}
