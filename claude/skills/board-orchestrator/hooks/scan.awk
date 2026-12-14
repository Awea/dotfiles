# scan.awk: the command scan of guard.sh. It reads a shell command on stdin and prints
# the reason to block it, and a line "check KIND BLOCK" for each rex send, split and close,
# or nothing. POSIX awk only: it runs with the awk of macOS, gawk and mawk.
# -v sess=SESSION: the Rex session of the worker. -v sessfree=1: the command
# does not set REX_SESSION, so the text $REX_SESSION is the session of the worker.
# -v zsh=1: zsh runs the command, so an unquoted $PWD is one word.
# -v cwd=DIR: the folder of the call. A relative script of a git worktree (/.worktrees/)
# is no script of the orchestrator.
# -v ro=1: the read mode. Print "ro" when each simple command is on the read list (ro_cmd)
# and no redirection writes a file, else "write". The rex, dispatch.sh and board-scan.sh
# checks do not run in this mode.
#
# The scan follows the quotes of the shell: a quoted ; & | or newline does not split a
# command. A $( ), a ` `, a ( ), an unquoted heredoc body, a shell -c TEXT, an eval and a
# heredoc fed to a shell hold commands. A quoted heredoc body, a comment, an arithmetic
# $(( )) and the target of a redirection hold none.
#
# Speed: each text goes once into the array G, one char for each element, so a read of a
# char takes a constant time. A substr in the awk of macOS counts the chars of the whole
# string, and a scan with substr takes a time that grows with the square of the size.
#
# The state: G the chars, GN their number. The text of the scan is G[B + 1] to G[B + L],
# P the position in it (from 1). W the word (at most 4096 chars), WLEN its length, IW 1
# when the word has a quote, SK 1 when the next word is the target of a redirection, WST
# the position of the start of the word, 0 before a word. seg[i] is the word i of a
# simple command after quote removal, and seg["s", i] to seg["e", i] its text in G before
# quote removal. DEPTH the level of the text: HD[DEPTH, i] its pending heredocs,
# NH[DEPTH] their number, LS[DEPTH] 1 when its line has a shell.

{ cmd = cmd (NR > 1 ? "\n" : "") $0 }

END {
  READM = " format input_mode list_dir modes ports process program_status program_resume_records pwd size title "
  # setv: a builtin that sets a variable in a way the scan cannot read. nolit: setv, a
  # source, a . or an arithmetic (( )): no variable has a plain value (lit).
  setv = setv_in(cmd)
  nolit = setv || src_in(cmd) || cmd ~ /[(][(]/
  # cmdq: the text with no quotes, so that a quote in a name (bo"ard-orch") hides no name.
  cmdq = cmd
  gsub(/["'\\]/, "", cmdq)
  scan_text(cmd)
  if (ro) print (WR ? "write" : "ro")
}

function setv_in(t) {
  return t ~ /(^|[^A-Za-z0-9_.-])(read|declare|typeset|local|export|readonly|eval|mapfile|readarray|getopts|let|unset|select|vared|zparseopts)([^A-Za-z0-9_-]|$)|print(f)?[ \t]+-v/
}

function src_in(t) { return t ~ /(^|[^A-Za-z0-9_.-])source([^A-Za-z0-9_-]|$)|(^|[;&|({ \t\n])[.][ \t]/ }

# blk(reason): print the reason, and the hint HINT when a check set it. In the read mode,
# a blocked command is a write.
function blk(reason) {
  if (ro) { print "write"; exit }
  print reason
  if (HINT != "") print "hint " HINT
  exit
}

# arg(seg, i): the word i of the command, or "".
function arg(seg, i) { return i <= seg["n"] ? seg[i] : "" }

function base(w) {
  sub(/.*\//, "", w)
  return w
}

# at(i): the char i of the text, or "" out of the text.
function at(i) { return (i >= 1 && i <= L) ? G[B + i] : "" }

# gtext(s, e): the chars G[s] to G[e - 1], at most 4096.
function gtext(s, e,   t, i) {
  t = ""
  if (e - s > 4096) e = s + 4096
  for (i = s; i < e; i++) t = t G[i]
  return t
}

# addw(x): add x to the word. A word longer than 4096 chars is not a command name or an
# option, so the end of a long word is not kept.
function addw(x) {
  if (WLEN < 4096) {
    W = W x
    WLEN += length(x)
  }
}

# scan_text(t): put the text t in G and scan its commands.
function scan_text(t,   n, tmp, i, b) {
  n = split(t, tmp, "")
  b = GN
  for (i = 1; i <= n; i++) G[b + i] = tmp[i]
  GN += n
  scan_range(b, n, 1)
}

# scan_range(b, n, cmds): scan the n chars after G[b]: its commands when cmds is 1, else
# only its $( ) and ` ` (the body of an unquoted heredoc).
function scan_range(b, n, cmds,   sB, sP, sL, sw, swl) {
  sB = B; sP = P; sL = L; sw = W; swl = WLEN
  B = b; P = 1; L = n
  DEPTH++
  NH[DEPTH] = 0; LS[DEPTH] = 0
  if (cmds) sub_cmd("")
  else scan_body()
  DEPTH--
  B = sB; P = sP; L = sL; W = sw; WLEN = swl
}

# sub_cmd(end): scan the commands up to end with a new word, then go back to the word.
function sub_cmd(end,   sw, swl, siw, ssk, swst, sko, ska) {
  sw = W; swl = WLEN; siw = IW; ssk = SK; swst = WST; sko = SKO; ska = SKA
  W = ""; WLEN = 0; IW = 0; SK = 0; WST = 0
  # SUBN: the level of ( ), $( ) and ` `.
  if (end != "") SUBN++
  scan_cmd(end)
  if (end != "") SUBN--
  W = sw; WLEN = swl; IW = siw; SK = ssk; WST = swst; SKO = sko; SKA = ska
}

# scan_cmd(end): scan the commands from P up to end: ")", "`" or "" for the end of the
# text.
function scan_cmd(end,   c, n, seg) {
  seg["n"] = 0
  while (P <= L) {
    c = G[B + P]
    if (!WST && index(" \t\n;&|()<>", c) == 0) WST = P
    if (c == " " || c == "\t") {
      flush(seg); P++
    } else if (c == "\n") {
      flush(seg); end_seg(seg); P++
      read_heredocs()
    } else if (c == ";" || c == "&" || c == "|") {
      # After a && , a || , a pipe or a & at the top, a set can run in a subshell or not at
      # all.
      if (c != ";" && DEPTH == 1 && !SUBN) COND = 1
      flush(seg); end_seg(seg); P++
    } else if (c == "(" && ro && SK && index("<>", at(P - 1))) {
      # In the read mode, a <( ) or >( ) is a word of the command.
      SK = 0; P++; sub_cmd(")"); addw("<()"); IW = 1
    } else if (c == "(") {
      flush(seg); end_seg(seg)
      # An arithmetic (( )) command.
      if (at(P + 1) == "(") { P += 2; skip_arith() }
      else { P++; sub_cmd(")") }
    } else if (c == ")") {
      flush(seg); end_seg(seg); P++
      if (end == ")") return
    } else if (c == "`") {
      P++
      if (end == "`") { flush(seg); end_seg(seg); return }
      sub_cmd("`"); IW = 1
    } else if (c == "'") {
      P++
      while (P <= L && G[B + P] != "'") { addw(G[B + P]); P++ }
      IW = 1; P++
    } else if (c == "\"") {
      P++; IW = 1
      scan_dq()
    } else if (c == "\\") {
      n = at(P + 1)
      if (n != "\n") { addw(n); IW = 1 }
      P += 2
    } else if (c == "$") {
      IW = 1
      if (at(P + 1) == "'") {
        P += 2
        while (P <= L && (n = G[B + P]) != "'") {
          if (n == "\\") { addw(n); P++; n = at(P) }
          addw(n); P++
        }
        P++
      } else scan_dollar()
    } else if (c == "#") {
      # A comment starts only at the start of a word.
      if (W == "" && !IW) { while (P <= L && G[B + P] != "\n") P++ }
      else { addw(c); P++ }
    } else if (c == "<" && at(P + 1) == "<" && at(P + 2) == "<") {
      flush(seg); P += 3; SK = 1; SKO = 0
    } else if (c == "<" && at(P + 1) == "<") {
      flush(seg); P += 2
      heredoc_word()
    } else if (c == "<" || c == ">") {
      # A file descriptor number before the operator is not a word.
      if (!IW && W ~ /^[0-9]+$/) { W = ""; WLEN = 0 }
      flush(seg)
      # SKO: the operator writes (a >). SKA: it has a &, so a number or - is a file
      # descriptor.
      SKO = 0; SKA = 0
      while (P <= L && index("<>&|", G[B + P]) > 0) {
        if (G[B + P] == ">") SKO = 1
        else if (G[B + P] == "&") SKA = 1
        P++
      }
      SK = 1
    } else {
      addw(c); P++
    }
  }
  flush(seg); end_seg(seg)
}

# flush(seg): end the word. The word after a redirection is its target, not a word.
function flush(seg,   n) {
  if (W != "" || IW) {
    if (SK) {
      SK = 0
      if (ro && SKO && W != "/dev/null" && !(SKA && !IW && W ~ /^([0-9]+|-)$/)) WR = 1
    } else {
      n = ++seg["n"]
      seg[n] = W
      seg["s", n] = B + WST
      seg["e", n] = B + P
    }
  }
  W = ""; WLEN = 0; IW = 0; WST = 0
}

# end_seg(seg): end the simple command and check it.
function end_seg(seg) {
  if (seg["n"] > 0) check_words(seg)
  split("", seg)
  seg["n"] = 0; SK = 0
}

# scan_dq(): scan a double-quoted text from P up to its end quote. Only $( ) and ` `
# hold commands in it.
function scan_dq(   c, n) {
  while (P <= L) {
    c = G[B + P]
    if (c == "\"") { P++; return }
    if (c == "\\") {
      n = at(P + 1)
      if (n == "$" || n == "`" || n == "\"" || n == "\\") addw(n)
      else if (n != "\n") addw(c n)
      P += 2
    } else if (c == "$") {
      scan_dollar()
    } else if (c == "`") {
      P++; sub_cmd("`")
    } else {
      addw(c); P++
    }
  }
}

# scan_dollar(): scan the $ at P. A $( ) holds commands. A $(( )) and a ${ } are parts
# of the word. In the read mode, a $[ ] (arithmetic) and a zsh $~x (a glob) are writes.
function scan_dollar(   n, s) {
  n = at(P + 1)
  if (n == "(" && at(P + 2) == "(") { P += 3; skip_arith(); addw("$(())") }
  else if (n == "(") { P += 2; sub_cmd(")"); addw("$()") }
  else if (n == "{") {
    P += 2; s = P; addw("${"); scan_brace()
    if (ro) brace_ro(gtext(B + s, B + P - 1))
  } else {
    if (ro && (n == "[" || n == "~")) WR = 1
    addw("$"); P++
  }
}

# brace_ro(t): in the read mode, a ${ } that can run a text is a write: a zsh flag ${(e)},
# a zsh glob ${~}, a bash name in a variable ${!x}, a bash prompt ${x@P}, or a subscript
# other than @, * or a number.
function brace_ro(t) {
  if (t ~ /^[(~!]|@P/) WR = 1
  gsub(/\[([@*]|-?[0-9]+)\]/, "", t)
  if (index(t, "[")) WR = 1
}

# skip_arith(): skip an arithmetic text from P up to its )). A << in it is a shift. In the
# read mode, an arithmetic text is a write: the shell expands a $( ) or a subscript in it.
function skip_arith(   depth, c) {
  if (ro) WR = 1
  depth = 2
  while (P <= L && depth > 0) {
    c = G[B + P]
    if (c == "(") depth++
    else if (c == ")") depth--
    P++
  }
}

# scan_brace(): scan a ${ } from P up to its }. A # or a space in it is a part of the word.
function scan_brace(   c) {
  while (P <= L) {
    c = G[B + P]
    if (c == "}") { addw(c); P++; return }
    if (c == "\\") { addw(at(P + 1)); P += 2 }
    else if (c == "'") {
      P++
      while (P <= L && G[B + P] != "'") { addw(G[B + P]); P++ }
      P++
    } else if (c == "\"") { P++; scan_dq() }
    else if (c == "$") scan_dollar()
    else if (c == "`") { P++; sub_cmd("`") }
    else { addw(c); P++ }
  }
}

# heredoc_word(): read the delimiter word after << or <<-, and keep it for the body. A
# quote in the word makes a quoted heredoc: its body has no expansion.
function heredoc_word(   strip, quoted, delim, c) {
  strip = "_"; quoted = "_"; delim = ""
  if (at(P) == "-") { strip = "-"; P++ }
  while (P <= L && index(" \t", G[B + P]) > 0) P++
  while (P <= L) {
    c = G[B + P]
    if (index(" \t\n;&|<>()", c) > 0) break
    if (c == "'" || c == "\"") quoted = "q"
    else if (c == "\\") { quoted = "q"; P++; delim = delim at(P) }
    else delim = delim c
    P++
  }
  HD[DEPTH, ++NH[DEPTH]] = strip quoted delim
}

# read_heredocs(): after a newline, skip the body of each heredoc of the line. The body
# of a heredoc fed to a shell is a script. The body of another unquoted heredoc can hold
# a $( ) or a ` `.
function read_heredocs(   n, i, h, shell, list, delim, dl, st, k, bst, bend) {
  n = NH[DEPTH]; shell = LS[DEPTH]
  for (i = 1; i <= n; i++) list[i] = HD[DEPTH, i]
  NH[DEPTH] = 0; LS[DEPTH] = 0
  for (i = 1; i <= n; i++) {
    h = list[i]
    delim = substr(h, 3); dl = length(delim)
    bst = P; bend = L + 1
    while (P <= L) {
      st = P
      while (P <= L && G[B + P] != "\n") P++
      # The line is st to P - 1. <<- removes its leading tabs.
      k = st
      if (substr(h, 1, 1) == "-") while (k < P && G[B + k] == "\t") k++
      if (P - k == dl && gtext(B + k, B + P) == delim) { bend = st; P++; break }
      P++
    }
    if (shell) scan_range(B + bst - 1, bend - bst, 1)
    else if (substr(h, 2, 1) != "q" && has_sub(bst, bend)) scan_range(B + bst - 1, bend - bst, 0)
  }
}

# has_sub(s, e): 1 when the chars s to e - 1 of the text hold a $( or a `.
function has_sub(s, e,   k, c) {
  for (k = s; k < e; k++) {
    c = G[B + k]
    if (c == "`" || (c == "$" && k + 1 < e && G[B + k + 1] == "(")) return 1
  }
  return 0
}

# scan_body(): scan the $( ) and ` ` of the body of an unquoted heredoc.
function scan_body(   c) {
  while (P <= L) {
    c = G[B + P]
    W = ""; WLEN = 0
    if (c == "$") scan_dollar()
    else if (c == "`") { P++; sub_cmd("`") }
    else if (c == "\\") P += 2
    else P++
  }
}

# check_words(seg): check one simple command, with its words after quote removal. The
# command word is the first one after the VAR=value words, the prefix words (do, time,
# xargs...) and the options of a prefix. eval runs its words as a command.
function check_words(seg,   n, j, k, w, p, xa) {
  n = seg["n"]
  # A shell anywhere in the command (timeout 10 bash -c, find -exec sh -c) runs the
  # text after its -c.
  for (k = 1; k <= n; k++) {
    p = base(seg[k])
    if (p == "bash" || p == "sh" || p == "zsh" || p == "dash") { shell_at(seg, k); shell_script(seg, k) }
  }
  # find -exec and -execdir start a command up to its ; or +.
  for (k = 1; k <= n; k++) if (seg[k] == "-exec" || seg[k] == "-execdir") exec_sub(seg, k)
  if (ro) { set_lit(seg); ro_words(seg); return }
  set_lit(seg)
  j = 1; xa = 0
  while (j <= n) {
    w = seg[j]
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { j++; continue }
    p = base(w)
    if (index(" do then else elif if while until ! { command exec source . ", " " p " ") > 0 && p !~ / /) {
      # source and . load a script into the shell: a script of the orchestrator (lib.sh,
      # term.sh...) other than dispatch.sh gives its functions (outbox_add...) to the worker.
      if ((p == "source" || p == ".") && orch_script(lit_or(arg(seg, j + 1)))) blk("load the scripts of the orchestrator")
      # board-scan.sh loads lib.sh: a source of it gives the worker the functions too.
      if ((p == "source" || p == ".") && base(lit_or(arg(seg, j + 1))) == "board-scan.sh") blk("load the scripts of the orchestrator")
      j++
    } else if (index(" time env nohup xargs sudo nice timeout when-free ", " " p " ") > 0 && p !~ / /) {
      if (p == "xargs") xa = 1
      j++
      while (j <= n && seg[j] ~ /^-./) {
        w = seg[j]
        # env -S splits its value into a command and runs it: an S in a group of short
        # options (-iS), or a prefix of --split-string (--sp). The value is the text after
        # the S or the =, else the next word. The env of macOS takes a folder after -P.
        if (p == "env" && w ~ /^-[^-]*S/) {
          w = substr(w, index(w, "S") + 1)
          env_split(w != "" ? w : arg(seg, j + 1))
        } else if (p == "env" && w ~ /^--s/) {
          env_split(index(w, "=") ? substr(w, index(w, "=") + 1) : arg(seg, j + 1))
        }
        w = seg[j]
        if ((p == "xargs" && w ~ /^-[ILnPdsEa]$/) || (p == "env" && (w ~ /^-[^-]*[uCSP]$/ || w ~ /^--[ucs][a-z-]*$/)) ||
            (p == "sudo" && w ~ /^-[ugChpUrtD]$/) || (p == "nice" && w == "-n") ||
            (p == "timeout" && w ~ /^-[sk]$/)) j += 2
        else j++
      }
      # The duration of timeout.
      if (p == "timeout") j++
    } else break
  }
  if (j > n) return
  p = base(seg[j])
  if (litw(seg[j]) != "") p = base(litw(seg[j]))
  if (p == "eval") {
    w = ""
    for (k = j + 1; k <= n; k++) w = w (k > j + 1 ? " " : "") seg[k]
    scan_text(w)
  } else if (p == "rex") rex_check(seg, j, xa)
  else if (p == "dispatch.sh") disp_check(seg, j, xa)
  else if (p == "board-scan.sh") bscan_check(seg, j, xa)
  else if (seg[j] ~ /board-orch/ && seg[j] ~ /[*?[{]/) {
    # A glob or a brace in the name of a script of the orchestrator: the guard cannot tell
    # which script runs.
    w = arg(seg, j + 1)
    blk(w != "" ? "run dispatch.sh " w : "load the scripts of the orchestrator")
  }
}

# set_lit(seg): keep the plain value of each variable that the simple command sets, when
# the command only sets variables, at the top of the call (no subshell, shell -c text or
# eval), before any condition, loop or pipe. The name has one set in the whole call and
# the value has only safe marks: LIT[NAME]. With nolit, LITX[NAME]: a job tab reads it
# when nolit comes only from its own command (tab_lit).
function set_lit(seg,   n, i, r, name, v, t) {
  n = seg["n"]
  if (DEPTH != 1 || SUBN || COND || LITOFF) { cond_word(seg); return }
  for (i = 1; i <= n; i++) if (seg[i] !~ /^[A-Za-z_][A-Za-z0-9_]*=/) { cond_word(seg); return }
  for (i = 1; i <= n; i++) {
    r = gtext(seg["s", i], seg["e", i])
    name = substr(r, 1, index(r, "=") - 1)
    v = substr(r, index(r, "=") + 1)
    if (v !~ "^[A-Za-z0-9_./:@+=,~-]+$" || substr(v, 2) ~ /~/) continue
    if (name ~ /^(REX_|BASH|ZSH)|^(PWD|OLDPWD|RANDOM|SRANDOM|SECONDS|LINENO|REPLY|OPTARG|OPTIND|IFS|PATH|HOME|CDPATH)$/) continue
    if (lit_once(name)) { if (nolit) LITX[name] = v; else LIT[name] = v }
  }
}

# lit_once(name): 1 when the call has one set NAME= of the variable, and each other use of
# the name is $NAME or ${NAME}.
function lit_once(name,   t, k, ln, a, pre, post, sets) {
  t = cmd; ln = length(name); a = 0; sets = 0
  while ((k = index(t, name)) > 0) {
    a += k
    pre = a > 1 ? substr(cmd, a - 1, 1) : ""
    post = substr(cmd, a + ln, 1)
    t = substr(t, k + ln); a += ln - 1
    if (pre ~ /[A-Za-z0-9_]/ || post ~ /[A-Za-z0-9_]/) continue
    if (post == "=" && (pre == "" || index(" \t\n;&|(", pre))) sets++
    else if (pre == "$" || (pre == "{" && post == "}" && substr(cmd, a - ln - 1, 1) == "$")) continue
    else return 0
  }
  return sets == 1
}

# cond_word(seg): a keyword of a condition, a loop or a group at the top ends the sets
# that lit reads.
function cond_word(seg) {
  if (DEPTH == 1 && !SUBN && inlist(seg[1], " if while until for case select do then else elif { ! function ")) COND = 1
  if (seg[1] ~ /[(][)]$/ || seg[2] ~ /^[(][)]/) COND = 1
}

# litw(w): the word w with its variable at the start ($N, ${N}, "$N", and a plain rest
# such as /lib.sh) replaced by the plain value of N, or "" when the scan cannot read it.
function litw(w) { return lit_in(w, LIT) }

# lit_in(w, A): litw(w) with the values of the array A.
function lit_in(w, A,   name, rest) {
  if (w ~ /^"[^"]*"$/) w = substr(w, 2, length(w) - 2)
  if (w ~ /^[$][{][A-Za-z_][A-Za-z0-9_]*[}]/) {
    name = substr(w, 3, index(w, "}") - 3)
    rest = substr(w, index(w, "}") + 1)
  } else if (match(w, /^[$][A-Za-z_][A-Za-z0-9_]*/)) {
    name = substr(w, 2, RLENGTH - 1)
    rest = substr(w, RLENGTH + 1)
  } else return ""
  if (!(name in A) || rest !~ /^[A-Za-z0-9_.\/@+=,-]*$/) return ""
  return A[name] rest
}

# lit_or(w): litw(w), or w when the scan cannot read it.
function lit_or(w) { return litw(w) != "" ? litw(w) : w }

# ro_words(seg): in the read mode, set WR when the command word is not a read. A for line
# holds no command.
function ro_words(seg,   n, j, w) {
  n = seg["n"]
  for (j = 1; j <= n; j++) {
    w = seg[j]
    if (w == "for") return
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ && risky_name(substr(w, 1, index(w, "=") - 1))) WR = 1
    if (w !~ /^[A-Za-z_][A-Za-z0-9_]*=/ && !inlist(w, " in do done if then else elif fi while until { } ! time ")) break
  }
  if (j <= n && !ro_cmd(seg, j)) WR = 1
}

# risky_name(v): 1 when the variable v can change how a command runs: a name in capitals
# of 3 chars or more (PATH, LD_PRELOAD, RIPGREP_CONFIG_PATH) other than the locale and
# terminal names, or a zsh array of paths.
function risky_name(v) {
  if (v ~ /^[A-Z][A-Z0-9_][A-Z0-9_]+$/ && v !~ /^(LC_[A-Z_]+|LANG|TZ|NO_COLOR|COLUMNS|TERM)$/) return 1
  return inlist(v, " path fpath cdpath manpath module_path mailpath ")
}

# ro_cmd(seg, j): 1 when the command at the word j only reads: a name of the read list,
# with no option that writes a file or runs a command. A path (./cat) is no name of the list.
function ro_cmd(seg, j,   p, n, i, w, files) {
  p = seg[j]; n = seg["n"]
  if (inlist(p, " cat head tail grep egrep fgrep ls wc cut tr column nl tac rev jq diff cmp stat du " \
    "basename dirname realpath readlink date pwd echo true false : sleep cksum md5sum " \
    "sha256sum od cd pushd popd ")) return 1
  # A word with an expansion can give an option to a command that checks its options. [[
  # reads its operators before the expansion.
  if (p != "[[") for (i = j + 1; i <= n; i++) if (word_exp(seg, i)) return 0
  # An arithmetic or -v test expands a subscript, and the subscript can run a $( ).
  if (inlist(p, " test [ [[ ")) {
    for (i = j + 1; i <= n; i++) if (inlist(seg[i], " -eq -ne -lt -le -gt -ge -v -R ")) return 0
    return 1
  }
  if (p == "printf") return arg(seg, j + 1) !~ /^-v/
  if (p == "sed") return sed_args(seg, j)
  if (p == "awk") return awk_ro(seg, j)
  if (p == "bash" || p == "sh" || p == "zsh" || p == "dash") return shell_c(seg, j)
  for (i = j + 1; i <= n; i++) {
    w = seg[i]
    if (p == "rg" && (w == "--pre" || w ~ /^--pre=/)) return 0
    if (p == "sort" && (w ~ /^--(o|com)/ || w ~ /^-[^-]*o/)) return 0
    if (p == "find" && inlist(w, " -exec -execdir -ok -okdir -delete -fprint -fprint0 -fprintf -fls ")) return 0
    if (p == "tree" && (w ~ /^-[^-]*[oR]/ || w ~ /^--o/)) return 0
    if (p == "file" && (w ~ /^-[^-]*C/ || w ~ /^--c/)) return 0
    # uniq and xxd write their second file.
    if ((p == "uniq" && inlist(w, " -f -s -w ")) || (p == "xxd" && inlist(w, " -c -cols -g -groupsize -l -len -s -seek -o -n -name "))) i++
    else if (w !~ /^-./) files++
  }
  if (p == "uniq" || p == "xxd") return files <= 1
  return inlist(p, " rg sort find tree file ")
}

# word_exp(seg, i): 1 when the word i has an expansion ($x, $( ), ` `, $'..', a brace
# {a,b}) that the scan cannot read: a plain value (lit) that does not start with - or +
# is no expansion.
function word_exp(seg, i,   r, k, c, sq, dq, v) {
  r = gtext(seg["s", i], seg["e", i])
  if (r == "") r = seg[i]
  sq = 0; dq = 0
  for (k = 1; k <= length(r); k++) {
    c = substr(r, k, 1)
    if (sq) { if (c == "'") sq = 0; continue }
    if (c == "\\") { k++; continue }
    if (c == "'" && !dq) sq = 1
    else if (c == "\"") dq = !dq
    else if (c == "{" && !dq) return 1
    else if (c == "`" || (c == "$" && substr(r, k + 1, 1) ~ /[A-Za-z0-9_{(@*#?$!'"-]/)) {
      v = litw(seg[i])
      return v == "" || v ~ /^[-+]/
    }
  }
  return 0
}

# shell_c(seg, j): 1 when the shell at the word j runs a -c text: shell_at checks its
# commands. A script file or the input of the shell is no read.
function shell_c(seg, j,   i, w) {
  for (i = j + 1; i <= seg["n"]; i++) {
    w = seg[i]
    if (w ~ /^--/) continue
    if (w ~ /^-.*c/) return 1
    if (w ~ /^[-+].*[oO]$/) { i++; continue }
    if (w !~ /^[-+]/) return 0
  }
  return 0
}

# awk_ro(seg, j): 1 when the awk at the word j runs a program text with no system, pipe,
# redirection, getline or @ (an extension or an indirect call), and only the options -F
# and -v.
function awk_ro(seg, j,   n, i, w) {
  n = seg["n"]
  for (i = j + 1; i <= n; i++) {
    w = seg[i]
    if (w == "--") { i++; break }
    if (w == "-F" || w == "-v") { i++; continue }
    if (w ~ /^-[Fv]./) continue
    if (w ~ /^-./) return 0
    break
  }
  return i <= n && seg[i] !~ /system|getline|@|[|>]/
}

# sed_args(seg, j): 1 when the sed at the word j has only the options of a read (-n -E -r
# -s -u -z, -e and their long names), and each script is a read (sed_ro). GNU sed reads
# the options after the script too.
function sed_args(seg, j,   n, i, k, w, c, sc, has) {
  n = seg["n"]; has = 0
  for (i = j + 1; i <= n; i++) {
    w = seg[i]
    if (w == "--") {
      if (!has && i < n) return sed_ro(seg[i + 1])
      return has
    }
    if (w ~ /^--expression=/) { if (!sed_ro(substr(w, 14))) return 0; has = 1; continue }
    if (w == "--expression") { if (!sed_ro(arg(seg, ++i))) return 0; has = 1; continue }
    if (w ~ /^--/) {
      if (!inlist(w, " --quiet --silent --regexp-extended --separate --unbuffered --null-data " \
        "--zero-terminated --posix --debug --sandbox ")) return 0
      continue
    }
    if (w ~ /^-./) {
      for (k = 2; k <= length(w); k++) {
        c = substr(w, k, 1)
        if (c == "e") {
          sc = substr(w, k + 1)
          if (sc == "") sc = arg(seg, ++i)
          if (!sed_ro(sc)) return 0
          has = 1
          break
        }
        if (!index("nErsuz", c)) return 0
      }
      continue
    }
    if (!has) { if (!sed_ro(w)) return 0; has = 1 }
  }
  return has
}

# sed_ro(s): 1 when the sed script s has only addresses, the commands p d q Q = l n N g G
# h H x z P D { } ! : b t T, and s or y with the flags g p i I m M and digits. The w and W
# commands and flags write a file, and e runs a command.
function sed_ro(s,   n, i, c, d, k) {
  n = length(s); i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (index(" \t\n;}", c)) { i++; continue }
    if (c == "#") { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
    i = sed_addr(s, i)
    if (i > 0 && substr(s, i, 1) == ",") i = sed_addr(s, i + 1)
    if (i < 0) return 0
    while (index(" \t!", substr(s, i, 1)) && i <= n) i++
    c = substr(s, i, 1)
    if (c == "") return 0
    i++
    if (c == "{") continue
    if (index("pdqQ=lnNgGhHxzPD", c)) {
      if (index("qQl", c)) while (i <= n && index(" 0123456789", substr(s, i, 1))) i++
    } else if (index(":btT", c)) {
      while (i <= n && index(";\n}", substr(s, i, 1)) == 0) i++
    } else if (c == "s" || c == "y") {
      d = substr(s, i, 1)
      if (d == "" || d == "\\" || d == "\n") return 0
      i++
      for (k = 0; k < 2; k++) {
        while (i <= n && substr(s, i, 1) != d) {
          if (substr(s, i, 1) == "\\") i++
          else if (k == 0 && substr(s, i, 1) == "[" && sed_brk(s, i, d)) return 0
          i++
        }
        if (i > n) return 0
        i++
      }
      if (c == "s") while (i <= n && index("gpiImM0123456789", substr(s, i, 1))) i++
    } else return 0
    while (i <= n && index(" \t", substr(s, i, 1))) i++
    if (i <= n && index(";\n}#", substr(s, i, 1)) == 0) return 0
  }
  return 1
}

# sed_addr(s, i): the position after the sed address at i (a line, $, first~step, +N,
# ~N, /re/ or \cREc with the flags I and M), i when there is none, -1 for an open regex.
function sed_addr(s, i,   n, c, d) {
  n = length(s); c = substr(s, i, 1)
  if (c != "" && index("+~0123456789", c)) {
    i++
    while (i <= n && index("~0123456789", substr(s, i, 1))) i++
    return i
  }
  if (c == "$") return i + 1
  if (c != "/" && c != "\\") return i
  if (c == "\\") i++
  d = substr(s, i, 1)
  if (d == "" || d == "\n") return -1
  i++
  while (i <= n && substr(s, i, 1) != d) {
    if (substr(s, i, 1) == "\\") i++
    else if (substr(s, i, 1) == "[" && sed_brk(s, i, d)) return -1
    i++
  }
  if (i > n) return -1
  i++
  while (index("IM", substr(s, i, 1)) && i <= n) i++
  return i
}

# sed_brk(s, i, d): 1 when the bracket at i holds the delimiter d: sed reads the bracket
# first, so the end of the regex is not where the scan finds it.
function sed_brk(s, i, d,   n, c, k) {
  n = length(s); i++
  if (substr(s, i, 1) == "^") i++
  if (substr(s, i, 1) == "]") i++
  while (i <= n && substr(s, i, 1) != "]") {
    # A class [:alpha:], [=a=] or [.a.] ends at its own :], =] or .].
    if (substr(s, i, 1) == "[" && index(":=.", c = substr(s, i + 1, 1)) && c != "") {
      k = index(substr(s, i + 2), c "]")
      if (k == 0 || index(substr(s, i, k + 3), d)) return 1
      i += k + 3
      continue
    }
    if (substr(s, i, 1) == d) return 1
    i++
  }
  return 0
}

# orch_script(w): 1 when the path w names a file of the skill folder other than dispatch.sh
# and board-scan.sh.
# A relative name (lib.sh), a glob or a $ word counts when the command text names the skill.
function orch_script(w,   b) {
  # A worker sources a copy of the skill in a git worktree to test it. Its functions still
  # write the state folder: the README tells this gap.
  if (w ~ /\/\.worktrees\// && w !~ /\.\.|[*?[{$]/) return 0
  if (w ~ /^[A-Za-z0-9_.]/ && w !~ /\.\.|[*?[{$]/ && wt_cwd()) return 0
  if (w ~ /board-orch/) return base(w) != "dispatch.sh" && base(w) != "board-scan.sh"
  b = base(w)
  if (index(cmdq, "board-orch") == 0) return w ~ /skills\// && w ~ /[*?[{$]/ && b ~ /^(lib|term|triage)|[*?[{$]/
  return b == "lib.sh" || b == "term.sh" || b == "triage.sh" || w ~ /[*?[{$]/
}

# wt_cwd(): 1 when the call runs in a folder of a git worktree: the cwd has /.worktrees/,
# the call has no .., no option that changes the folder of a command (-C, -execdir), no
# path of the skill out of a git worktree, no shell option, no cdpath, no builtin that sets
# a variable in a way the scan cannot read (setv), and each cd of the call goes to one
# relative folder or to one /.worktrees/ folder.
function wt_cwd(   t, w, a, i, k) {
  if (cwd !~ /\/\.worktrees\// || cwd ~ /\.\./ || index(tolower(cmdq), "cdpath") || index(cmd, "..") || setv) return 0
  if (cmd ~ /(^|[^A-Za-z0-9_-])(-[A-Za-z]*[CD]|--chdir|--directory|-execdir)/) return 0
  # A shell option (cdablevars, autocd) changes what a cd or a name does.
  if (index(cmd, "setopt") || index(cmd, "shopt") || cmd ~ /set[ \t]+[-+][A-Za-z]*o/) return 0
  k = split(cmdq, a, /[ \t\n;&|()<>=]+/)
  for (i = 1; i <= k; i++) if (a[i] ~ /board-orch/ && a[i] ~ /^[\/~$]/ && a[i] !~ /\/\.worktrees\//) return 0
  t = cmd
  while (match(t, /(^|[^A-Za-z0-9_.-])(cd|pushd)/)) {
    t = substr(t, RSTART + RLENGTH)
    if (substr(t, 1, 1) ~ /[A-Za-z0-9_.-]/) continue
    # The options and the redirections, then the folder.
    while (match(t, /^[ \t]+(-[-A-Za-z@]+|[0-9]*&?[<>][>&|]*[ \t]*[^ \t\n;&|)<>]*)/)) t = substr(t, RLENGTH + 1)
    match(t, /^[ \t]*[^ \t\n;&|)<>]*/)
    w = substr(t, RSTART, RLENGTH)
    t = substr(t, RSTART + RLENGTH)
    sub(/^[ \t]*/, "", w)
    if (w ~ /[$`~*?[{]/ || w == "" || w ~ /^[-+]/) return 0
    if (w !~ /\/\.worktrees\// && w ~ /^\//) return 0
    # zsh reads cd OLD NEW as a change of $PWD, also with a redirection between them.
    while (match(t, /^[ \t]*[0-9]*&?[<>][>&|]*[ \t]*[^ \t\n;&|)<>]*/)) t = substr(t, RLENGTH + 1)
    if (t ~ /^[ \t]+[^ \t\n;&|)]/) return 0
  }
  return 1
}

# exec_sub(seg, k): check the command that the find option at the word k runs.
function exec_sub(seg, k,   cs, i, m) {
  m = 0
  for (i = k + 1; i <= seg["n"] && seg[i] != ";" && seg[i] != "+"; i++) cs[++m] = seg[i]
  cs["n"] = m
  # LITOFF: a set in a command of find -exec or of a job tab does not set the call.
  LITOFF++
  if (m > 0) check_words(cs)
  LITOFF--
}

# disp_check(seg, j, xa): block a dispatch.sh call (the word j) that is not tell, ask, rules,
# peers, timer or left: a worker runs no orchestrator command. left (the /ok skill) reads the
# state and git, and can fetch origin, as a worker can do itself. The help and no
# argument (the usage) are free. After xargs, the arguments come from the input, so the
# call is blocked.
function disp_check(seg, j, xa,   a) {
  a = arg(seg, j + 1)
  if (a == "" && xa) a = "(arguments of xargs)"
  if (a == "" || inlist(a, " tell ask peers timer rules left workers questions policy -h --help ")) return
  if (a == "chain" && arg(seg, j + 2) == "show") return
  blk("run dispatch.sh " a)
}

# bscan_check(seg, j, xa): block a board-scan.sh call (the word j) that is not a read of
# the vault: start runs the reads of dispatch.sh, and resumable closes the terminal of a
# lost worker. A variable or a glob can be start. No argument prints the usage. After
# xargs, the arguments come from the input, so the call is blocked.
function bscan_check(seg, j, xa,   a) {
  a = arg(seg, j + 1)
  if (a == "" && xa) a = "(arguments of xargs)"
  if (a == "" || inlist(a, " cards card find prompt home inbox rules due like merged ci label -h --help ")) return
  blk("run board-scan.sh " a)
}

# shell_script(seg, k): the shell k runs a script file: check it when it is dispatch.sh. An
# option n (bash -n) only reads the file, so it runs nothing.
function shell_script(seg, k,   i, w, nopt) {
  for (i = k + 1; i <= seg["n"]; i++) {
    w = lit_or(seg[i])
    if (w ~ /^--/) continue
    if (w ~ /^-.*c/) return
    if (w ~ /^[-+].*[oO]$/) { if (w ~ /^-[^-]*n/) nopt = 1; i++; continue }
    if (w ~ /^[-+]/) { if (w ~ /^-[^-]*n/) nopt = 1; continue }
    if (base(w) == "dispatch.sh" && !nopt) disp_check(seg, i, 0)
    else if (base(w) == "board-scan.sh" && !nopt) bscan_check(seg, i, 0)
    else if (orch_script(w) && !nopt) blk("load the scripts of the orchestrator")
    return
  }
}

# shell_at(seg, k): the word k is a shell. Scan the text after its -c. A shell with no -c
# reads its commands from its input: a heredoc of the line holds commands.
function shell_at(seg, k,   i, w) {
  for (i = k + 1; i <= seg["n"]; i++) {
    w = seg[i]
    if (w ~ /^--/) continue
    if (w ~ /^-.*c/) { scan_text(arg(seg, i + 1)); return }
    # -o and -O take the next word, also at the end of a group such as -euo.
    if (w ~ /^[-+].*[oO]$/) { i++; continue }
    if (w ~ /^[-+]/) continue
    break
  }
  LS[DEPTH] = 1
}

# inlist(w, list): 1 when the word w is one of the words of the list " a b c ".
function inlist(w, list) { return w != "" && w !~ / / && index(list, " " w " ") > 0 }

# rex_check(seg, j, xa): block a rex call (the word j) that changes the Renux window. A read
# (ls, wait, capture, help, an ls or an inspect, a read of the API, the list or the check
# of hosts, home with no command, sessions with no argument) and a call that only prints
# the help stay free. rex has no sessions command: rex sessions prints an error. rex cp
# copies files and stays free: the path rules of guard.sh check its paths. rex send, rex block send, rex split and rex block close
# print a line "check KIND BLOCK" for each block they act on, and stay free here: guard.sh
# reads the line and asks Rex where the block is. KIND is type for a send, place for a split,
# close for a close. BLOCK is the value of the -b or --block option, or the argument of
# close, after quote removal, or - when there is none. The guard also checks the command
# of a split.
#
# The guard reads the words as rex (cobra and pflag) does. First cobra finds the command
# words (rex block ls): the words that are not options, up to --. For it, a long option
# with no = and a 2-char short option take the next word as their value, except
# --autostart, --verbose, --help, -v and -h. Then pflag reads the other words: the
# options of the whole call and the arguments of the command. For it, a short option or a
# group of them (-vs) takes the next word when its last letter is not v or h. A --help or
# a -h that is not the value of an option prints the help. pflag stops at --.
function rex_check(seg, j, xa,   n, i, w, want, nc, cmd, at1, isc, help, na, args, sub1, a3, a4) {
  n = seg["n"]
  # rex has no --version option: rex --version prints an error and changes nothing.
  if (n == j + 1 && seg[n] == "--version") return
  nc = 0; want = 1
  for (i = j + 1; i <= n && nc < want; i++) {
    w = seg[i]
    if (w == "--") break
    if (w ~ /^--./) {
      if (index(w, "=") == 0 && !inlist(w, " --autostart --verbose --help ")) i++
    } else if (w ~ /^-./) {
      if (length(w) == 2 && w != "-v" && w != "-h") i++
    } else {
      cmd[++nc] = w; isc[i] = 1
      if (nc == 1) at1 = i
      if (nc == 1 && inlist(w, " block session window client server config api hosts home skill ")) want = 2
    }
  }
  # The help. Here a short option takes the next word when its last letter is not v or h:
  # more words than pflag takes, so that a value is never a help.
  help = 0
  for (i = j + 1; i <= n; i++) {
    if (isc[i]) continue
    w = seg[i]
    if (w == "--") break
    if (w == "--help" || w == "-h") help = 1
    else if (w ~ /^--./) {
      if (index(w, "=") == 0 && !inlist(w, " --autostart --verbose ")) i = next_arg(i, n, isc)
    } else if (w ~ /^-./) {
      if (w !~ /[vh]$/) i = next_arg(i, n, isc)
    }
  }
  if (help) return
  # The arguments of the command, with the short options of rex api call: -s, -S, -C and -w
  # take the next word when they end their group (-vs x), not with a value in the word
  # (-srs1 or -s=rs1).
  na = 0
  for (i = j + 1; i <= n; i++) {
    if (isc[i]) continue
    w = seg[i]
    if (w == "--") {
      for (i++; i <= n; i++) if (!isc[i]) args[++na] = seg[i]
      break
    }
    if (w ~ /^--./) {
      if (index(w, "=") == 0 && !inlist(w, " --autostart --verbose --help ")) i = next_arg(i, n, isc)
    } else if (w ~ /^-./) {
      if (w ~ /^-[vh]*[sCSw]$/) i = next_arg(i, n, isc)
    } else args[++na] = w
  }
  sub1 = cmd[1]; a3 = cmd[2]; a4 = args[1]
  if (inlist(sub1, " capture help version keymap ls list wait whoami events actions cp ")) return
  if (sub1 == "sessions" && opts_only(seg, at1 + 1)) return
  if (sub1 == "hosts" && (a3 == "" || inlist(a3, " list ls check "))) return
  if (sub1 == "home" && a3 == "") return
  if (sub1 == "skill") {
    if (inlist(a3, " show status ")) return
    sub1 = "skill " a3
  }
  if (sub1 == "send") { emit_blocks(seg, j, isc, "type"); send_text(seg, j, isc, xa); return }
  if (sub1 == "split") { emit_blocks(seg, j, isc, "place"); split_cmd(seg, at1 + 1); return }
  if (sub1 == "run") {
    # A job tab has no option before run: the scan of its options starts after run.
    if (at1 == j + 1 && job_tab(seg, j + 2)) return
  } else if (sub1 == "block") {
    # rex has no block info and no block get: they print the help of rex block.
    if (a3 == "send") { emit_blocks(seg, j, isc, "type"); send_text(seg, j, isc, xa); return }
    if (a3 == "close") {
      if (na == 0) print "check close -"
      for (i = 1; i <= na; i++) print "check close " clean(lit_or(args[i]))
      return
    }
    if (inlist(a3, " ls list inspect info get types capture ")) return
    if (a3 == "call" && inlist(block_method(seg, j, isc, 1), READM)) return
    # rex block call ID METHOD: rex reads ID as the method, and no method has the name of
    # a block ID, so the call is a read of METHOD or an error.
    if (a3 == "call" && block_id(block_method(seg, j, isc, 1)) && inlist(block_method(seg, j, isc, 2), READM)) return
    sub1 = "block " a3
  } else if (sub1 == "session" || sub1 == "window" || sub1 == "client") {
    if (inlist(a3, " ls list inspect ")) return
    sub1 = sub1 " " a3
  } else if (sub1 == "server") {
    if (a3 == "status" || a3 == "logs") return
    sub1 = "server " a3
  } else if (sub1 == "config") {
    if (a3 == "check") return
    sub1 = "config " a3
  } else if (sub1 == "api" && a3 != "call") {
    if (inlist(a3, " list ls describe ")) return
    sub1 = "api " a3
  } else if (sub1 == "api") {
    if (inlist(a4, " session.list session.list_blocks session.list_clients session.view session.describe_block " \
      "target.resolve help.all session.help client.list client.inspect server.status " \
      "com.superlogical.terminal.title com.superlogical.terminal.process com.superlogical.terminal.program_status " \
      "com.superlogical.terminal.pwd com.superlogical.terminal.size com.superlogical.terminal.shell " \
      "com.superlogical.terminal.format com.superlogical.terminal.input_mode com.superlogical.terminal.list_dir " \
      "com.superlogical.terminal.modes com.superlogical.terminal.ports com.superlogical.terminal.program_resume_records ")) return
    if (a4 == "block.method" && api_method(args[2])) return
    sub1 = "api call " a4
  }
  blk("change the Renux window (rex" (sub1 != "" ? " " sub1 : "") ")")
}

# block_method(seg, j, isc, k): the word k of rex block call that is no option and no
# option value. The word 1 is the method.
function block_method(seg, j, isc, k,   n, i, w, dd) {
  n = seg["n"]; dd = 0
  for (i = j + 1; i <= n; i++) {
    if (isc[i]) continue
    w = seg[i]
    if (!dd && w == "--") dd = 1
    else if (!dd && (value_opt(w) || w ~ /^-[vh]*[bswcSC]$/)) i = next_arg(i, n, isc)
    else if ((dd || w !~ /^-/) && --k == 0) return w
  }
  return ""
}

# opts_only(seg, k): 1 when each word from k is an option, so that no option hides a word.
function opts_only(seg, k,   i) {
  for (i = k; i <= seg["n"]; i++) if (seg[i] !~ /^-./ || seg[i] == "--") return 0
  return 1
}

# block_id(w): 1 when w is a literal block ID: hex digits and dashes with a digit, after an
# optional block:. A method name has no digit.
function block_id(w) { return w ~ /^(block:)?[0-9a-f-]*[0-9][0-9a-f-]*$/ }

# api_method(t): 1 when the JSON text t has one "method" key, with a read method. A \ can
# hide a second key.
function api_method(t,   m) {
  if (index(t, "\\") || gsub(/"method"/, "&", t) != 1) return 0
  if (!match(t, /"method"[ \t\n]*:[ \t\n]*"[a-z_]+"/)) return 0
  m = substr(t, RSTART, RLENGTH)
  sub(/^"method"[ \t\n]*:[ \t\n]*"/, "", m)
  sub(/"$/, "", m)
  return inlist(m, READM)
}

# clean(t): the text t on one line, so that it is one line of the output.
function clean(t) { gsub(/[\n\r]/, " ", t); return t }

# emit_blocks(seg, j, isc, kind): print "check KIND BLOCK" for each -b or --block option of
# the call (the words after j, up to --), or "check KIND -" when it has none. An option
# with a value takes the next word, so that --label -b is not a block option.
function emit_blocks(seg, j, isc, kind,   n, i, w, v, found, rest) {
  n = seg["n"]; found = 0
  for (i = j + 1; i <= n; i++) {
    if (isc[i]) continue
    w = seg[i]
    if (w == "--") break
    if (w ~ /^--block(=|$)/) {
      if (w == "--block") { i = next_arg(i, n, isc); v = arg(seg, i) } else v = substr(w, 9)
    } else if (w ~ /^-[vh]*b/) {
      rest = w; sub(/^-[vh]*b/, "", rest)
      if (rest == "") { i = next_arg(i, n, isc); v = arg(seg, i) } else { sub(/^=/, "", rest); v = rest }
    } else {
      if (value_opt(w) || w ~ /^-[vh]*[swcSC]$/) i = next_arg(i, n, isc)
      continue
    }
    found = 1
    print "check " kind " " (v == "" ? "-" : clean(lit_or(v)))
  }
  if (!found) print "check " kind " -"
}

# send_text(seg, j, isc, xa): block a rex send that types a key, as rex send-key: a key or
# an answer to a prompt is for the user. The text is a line only when each word of it is a
# text that the scan can read, with no key code. xa: 1 after xargs.
function send_text(seg, j, isc, xa,   n, i, w, t, dd) {
  n = seg["n"]; t = 0; dd = 0
  # After xargs, the text comes from the input.
  if (xa) send_unread()
  for (i = j + 1; i <= n; i++) {
    if (isc[i]) continue
    w = seg[i]
    if (!dd && w == "--") dd = 1
    else if (!dd && (value_opt(w) || w ~ /^-[vh]*[bswcSC]$/)) i = next_arg(i, n, isc)
    else if (dd || w !~ /^-./) { if (send_word(gtext(seg["s", i], seg["e", i]), w)) t = 1 }
  }
  if (!t) send_unread()
}

# send_word(r, w): block the word r of a rex send text, before quote removal (w after it),
# when it has a key code, an expansion or a glob (a file name can hold a key code), or when
# it is only newlines, tabs and spaces (an Enter or a key). A key code is a control char
# other than a tab and a newline (also a C1 char in UTF-8), or its escape in $'..'.
# Return 1 when the text has a char: rex can read an empty text from stdin.
function send_word(r, w,   ctrl, c1, k, c, q, nx, txt, sp) {
  if (r == "") r = w
  for (k = 1; k < 32; k++) if (k != 9 && k != 10) ctrl = ctrl sprintf("%c", k)
  ctrl = ctrl sprintf("%c", 127)
  for (k = 128; k < 160; k++) c1 = c1 sprintf("%c", k)
  q = ""; txt = 0; sp = 0
  for (k = 1; k <= length(r); k++) {
    c = substr(r, k, 1); nx = substr(r, k + 1, 1)
    if (index(ctrl, c) || (c == sprintf("%c", 194) && nx != "" && index(c1, nx))) send_key()
    if (q == "'" && c == "'") q = ""
    else if (q == "$" && c == "'") q = ""
    else if (q == "$" && c == "\\") {
      if (index(ctrl, nx)) send_key()
      k++
      if (nx == "n" || nx == "t") sp = 1
      else if (index("\\'\"?", nx)) txt = 1
      else send_key()
    } else if (q != "'" && q != "$" && (c == "`" || (c == "$" && nx ~ /[A-Za-z0-9_{(@*#?$!"-]/ && !(q == "\"" && nx == "\"")))) send_unread()
    else if (q == "" && c == "$" && nx == "'") { q = "$"; k++ }
    else if (q == "" && c == "'") q = "'"
    else if (q != "'" && q != "$" && c == "\"") q = q == "\"" ? "" : "\""
    else if (q != "'" && q != "$" && c == "\\") {
      if (index(ctrl, nx)) send_key()
      k++
      if (nx != "\n") txt = 1
    } else if (q == "" && index("*?[", c)) send_unread()
    else if (c == " " || c == "\t" || c == "\n") sp = 1
    else txt = 1
  }
  if (sp && !txt) send_key()
  return txt
}

function send_key() {
  HINT = "rex send types a line of text into a tab that you made. To answer a prompt, ask the user."
  blk("type a key with rex send (a key code or an Enter alone)")
}

function send_unread() {
  HINT = "Give the text as a literal word: rex send -b BLOCK 'make test'."
  blk("type a text that it cannot read with rex send (stdin, a variable, a glob or a $( ))")
}

# next_arg(i, n, isc): the index of the value of the option at i: the next word that is
# not a command word. pflag reads the words with no command word.
function next_arg(i, n, isc) {
  for (i++; i <= n && isc[i]; i++) ;
  return i
}

# job_tab(seg, k): 1 when the words from k are the options of a job tab: rex run
# --focus=false, with no session or the session of the worker, and only the options of a
# job tab (no --split, --block or --window). An option with a value takes the next word,
# as the program does. Each value is a word that the shell does not change. The words
# after -- are the command of the tab: the guard checks them too. A block in place of the
# session gets a hint when it is the one fault: own is -1 for it.
function job_tab(seg, k,   n, i, r, take, focus, own, bad, ended, other, xr) {
  n = seg["n"]; own = 1; take = ""; focus = 0; bad = 0; ended = 0; other = 0; HINT = ""; xr = ""
  for (i = k; i <= n; i++) {
    r = gtext(seg["s", i], seg["e", i])
    if (litw(r) != "") r = litw(r)
    else if (DEPTH == 1 && lit_in(r, LITX) != "") { xr = r; r = lit_in(r, LITX) }
    if (take == "session") { if (!own_session(r)) own = own && blk_text(r) ? -1 : 0; take = ""; continue }
    if (take == "value") { if (!value_ok(r)) bad = vhint(r); take = ""; continue }
    if (r == "--") { ended = i; break }
    if (r == "--focus=false") focus = 1
    else if (r == "--focus" || r ~ /^--focus=/) focus = 0
    else if (r == "-s" || r == "--session") take = "session"
    else if (r ~ /^--session=/) { if (!own_session(substr(r, 11))) own = own && blk_text(substr(r, 11)) ? -1 : 0 }
    else if (r == "-c" || r == "--cwd" || r == "--shell" || r == "--label") take = "value"
    else if (r ~ /^--(cwd|shell|label)=/) { if (!value_ok(lit_or(substr(r, index(r, "=") + 1)))) bad = vhint(r) }
    else if (r != "--keep-open" && r != "--interactive" && r != "--json" && r != "--wait") other = 1
  }
  if (xr != "" && !(ended && tab_lit(ended < n ? seg["s", ended + 1] : length(cmd) + 1, seg["e", n]))) bad = vhint(xr)
  # The hint of a value counts only when the value is the one fault.
  if (!ended || !focus || own != 1 || other) HINT = ""
  if (ended && focus && own == -1 && sessfree && !other && !bad)
    HINT = "Give the session, -s \"$REX_SESSION\", in place of the block, -s \"$REX_BLOCK\"."
  bad = bad || other
  if (!ended || !focus || own != 1 || bad) return 0
  cmd_from(seg, ended + 1)
  return 1
}

# tab_lit(s, e): 1 when the call out of the chars s to e - 1, the command of a job tab,
# has no source and no setv, and the call has no (( )). The job tab runs its command in its
# own shell, so a source in it does not set a variable of the call.
function tab_lit(s, e,   t) {
  t = substr(cmd, 1, s - 1) substr(cmd, e)
  return !setv_in(t) && !src_in(t) && cmd !~ /[(][(]/
}

# vhint(r): set the hint for the value r of a job tab that the guard cannot read. Give 1.
function vhint(r) {
  HINT = "A job tab takes each value as plain text, and " r " is not one: write the folder as text (in zsh, $PWD works)."
  return 1
}

# value_opt(w): 1 when the option w of rex run, rex split or rex send takes the next word
# as its value, also when that word is -- or --help.
function value_opt(w) {
  return index(" -s --session -w --window -b --block -c --cwd --shell --label --split --ratio " \
    "-S --server -C --client --timeout --color ", " " w " ") > 0 && w !~ / /
}

# env_split(t): scan the text t of env -S as a command. In it, env reads \_ as a space.
function env_split(t) {
  gsub(/\\_/, " ", t)
  scan_text(t)
}

# split_cmd(seg, k): check the command of a rex split, with its options from the word k.
# An option with a value takes the next word, as the program does. The command starts
# after the first -- that is not a value, or at the first word that is not an option.
function split_cmd(seg, k,   n, i) {
  n = seg["n"]
  for (i = k; i <= n; i++) {
    if (seg[i] == "--") { i++; break }
    if (seg[i] !~ /^-/) break
    # A group of short options (-vb) takes the next word when it ends with a value letter.
    if (value_opt(seg[i]) || seg[i] ~ /^-[vh]*[bswcSC]$/) i++
  }
  cmd_from(seg, i)
}

# cmd_from(seg, k): check the words from k as a command of their own.
function cmd_from(seg, k,   n, i, tab) {
  n = seg["n"]
  split("", tab)
  tab["n"] = 0
  for (i = k; i <= n; i++) {
    tab[++tab["n"]] = seg[i]
    tab["s", tab["n"]] = seg["s", i]
    tab["e", tab["n"]] = seg["e", i]
  }
  LITOFF++
  if (tab["n"] > 0) check_words(tab)
  LITOFF--
}

# value_ok(r): 1 when the shell gives the text r as one word: a word of safe marks, or a
# word in one pair of quotes. A $( ) in a quoted word is a command of its own: the scan
# checks it. In zsh, an unquoted $PWD or ${PWD}, with a path of safe marks after a /, is
# also one word: zsh does not split it. Only at the top of the command: in a shell -c
# text, an eval or a heredoc fed to a shell, the shell can split it.
function value_ok(r) {
  return r ~ "^[A-Za-z0-9_./:@+=,~-]+$" || r ~ "^\"([^\"\\\\]|\\\\.)*\"$" || r ~ "^'[^']*'$" ||
    (zsh && DEPTH == 1 && r ~ "^[$]([{]PWD[}]|PWD)(/[A-Za-z0-9_./:@+=,~-]*)?$")
}

# blk_text(r): 1 when the text r is $REX_BLOCK, in quotes or braces or not.
function blk_text(r) {
  return r ~ /^"?[$]([{]REX_BLOCK[}]|REX_BLOCK)"?$/
}

# own_session(r): 1 when the text r is the session of the worker. The text $REX_SESSION
# counts only when the command does not set REX_SESSION.
function own_session(r,   v) {
  if (r == "$REX_SESSION" || r == "\"$REX_SESSION\"") return sessfree + 0
  if (!value_ok(r)) return 0
  v = r
  sub(/^["']/, "", v)
  sub(/["']$/, "", v)
  return sess != "" && v == sess
}
