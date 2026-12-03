# scan.awk: the command scan of guard.sh. It reads a shell command on stdin and prints
# the reason to block it, and a line "check KIND BLOCK" for each rex send, split and close,
# or nothing. POSIX awk only: it runs with the awk of macOS, gawk and mawk.
# -v sess=SESSION: the Rex session of the worker. -v sessfree=1: the command
# does not set REX_SESSION, so the text $REX_SESSION is the session of the worker.
# -v zsh=1: zsh runs the command, so an unquoted $PWD is one word.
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

END { scan_text(cmd) }

# blk(reason): print the reason, and the hint HINT when a check set it.
function blk(reason) {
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
function sub_cmd(end,   sw, swl, siw, ssk, swst) {
  sw = W; swl = WLEN; siw = IW; ssk = SK; swst = WST
  W = ""; WLEN = 0; IW = 0; SK = 0; WST = 0
  scan_cmd(end)
  W = sw; WLEN = swl; IW = siw; SK = ssk; WST = swst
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
      flush(seg); end_seg(seg); P++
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
      flush(seg); P += 3; SK = 1
    } else if (c == "<" && at(P + 1) == "<") {
      flush(seg); P += 2
      heredoc_word()
    } else if (c == "<" || c == ">") {
      # A file descriptor number before the operator is not a word.
      if (!IW && W ~ /^[0-9]+$/) { W = ""; WLEN = 0 }
      flush(seg); P++
      while (P <= L && index("<>&|", G[B + P]) > 0) P++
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
    if (SK) SK = 0
    else {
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
# of the word.
function scan_dollar(   n) {
  n = at(P + 1)
  if (n == "(" && at(P + 2) == "(") { P += 3; skip_arith(); addw("$(())") }
  else if (n == "(") { P += 2; sub_cmd(")"); addw("$()") }
  else if (n == "{") { P += 2; addw("${"); scan_brace() }
  else { addw("$"); P++ }
}

# skip_arith(): skip an arithmetic text from P up to its )). A << in it is a shift.
function skip_arith(   depth, c) {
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
  j = 1; xa = 0
  while (j <= n) {
    w = seg[j]
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { j++; continue }
    p = base(w)
    if (index(" do then else elif if while until ! { command exec source . ", " " p " ") > 0 && p !~ / /) {
      # source and . load a script into the shell: a script of the orchestrator (lib.sh,
      # term.sh...) other than dispatch.sh gives its functions (outbox_add...) to the worker.
      if ((p == "source" || p == ".") && orch_script(arg(seg, j + 1))) blk("load the scripts of the orchestrator")
      # board-scan.sh loads lib.sh: a source of it gives the worker the functions too.
      if ((p == "source" || p == ".") && base(arg(seg, j + 1)) == "board-scan.sh") blk("load the scripts of the orchestrator")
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
  if (p == "eval") {
    w = ""
    for (k = j + 1; k <= n; k++) w = w (k > j + 1 ? " " : "") seg[k]
    scan_text(w)
  } else if (p == "rex") rex_check(seg, j)
  else if (p == "dispatch.sh") disp_check(seg, j, xa)
  else if (p == "board-scan.sh") bscan_check(seg, j, xa)
  else if (seg[j] ~ /board-orch/ && seg[j] ~ /[*?[{]/) {
    # A glob or a brace in the name of a script of the orchestrator: the guard cannot tell
    # which script runs.
    w = arg(seg, j + 1)
    blk(w != "" ? "run dispatch.sh " w : "load the scripts of the orchestrator")
  }
}

# orch_script(w): 1 when the path w names a file of the skill folder other than dispatch.sh
# and board-scan.sh.
# A relative name (lib.sh), a glob or a $ word counts when the command text names the skill.
function orch_script(w,   b) {
  if (w ~ /board-orch/) return base(w) != "dispatch.sh" && base(w) != "board-scan.sh"
  b = base(w)
  if (index(cmd, "board-orch") == 0) return w ~ /skills\// && w ~ /[*?[{$]/ && b ~ /^(lib|term|triage)|[*?[{$]/
  return b == "lib.sh" || b == "term.sh" || b == "triage.sh" || w ~ /[*?[{$]/
}

# exec_sub(seg, k): check the command that the find option at the word k runs.
function exec_sub(seg, k,   cs, i, m) {
  m = 0
  for (i = k + 1; i <= seg["n"] && seg[i] != ";" && seg[i] != "+"; i++) cs[++m] = seg[i]
  cs["n"] = m
  if (m > 0) check_words(cs)
}

# disp_check(seg, j, xa): block a dispatch.sh call (the word j) that is not tell, ask, rules,
# peers or left: a worker runs no orchestrator command. left (the /ok skill) reads the
# state and git, and can fetch origin, as a worker can do itself. The help and no
# argument (the usage) are free. After xargs, the arguments come from the input, so the
# call is blocked.
function disp_check(seg, j, xa,   a) {
  a = arg(seg, j + 1)
  if (a == "" && xa) a = "(arguments of xargs)"
  if (a == "" || a == "tell" || a == "ask" || a == "peers" || a == "rules" || a == "left" || a == "-h" || a == "--help") return
  blk("run dispatch.sh " a)
}

# bscan_check(seg, j, xa): block a board-scan.sh call (the word j) that is not a read of
# the vault: start runs the reads of dispatch.sh, and resumable closes the terminal of a
# lost worker. A variable or a glob can be start. No argument prints the usage. After
# xargs, the arguments come from the input, so the call is blocked.
function bscan_check(seg, j, xa,   a) {
  a = arg(seg, j + 1)
  if (a == "" && xa) a = "(arguments of xargs)"
  if (a == "" || inlist(a, " cards card find prompt home inbox rules due -h --help ")) return
  blk("run board-scan.sh " a)
}

# shell_script(seg, k): the shell k runs a script file: check it when it is dispatch.sh. An
# option n (bash -n) only reads the file, so it runs nothing.
function shell_script(seg, k,   i, w, nopt) {
  for (i = k + 1; i <= seg["n"]; i++) {
    w = seg[i]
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

# rex_check(seg, j): block a rex call (the word j) that changes the Renux window. A read
# (ls, wait, capture, help, an ls or an inspect, a read of the API, the list or the check
# of hosts, home with no command) and a call that only prints the help stay free. rex cp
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
function rex_check(seg, j,   n, i, w, want, nc, cmd, at1, isc, help, na, args, sub1, a3, a4) {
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
      if (nc == 1 && inlist(w, " block session window client server config api hosts home ")) want = 2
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
  if (sub1 == "hosts" && (a3 == "" || inlist(a3, " list ls check "))) return
  if (sub1 == "home" && a3 == "") return
  if (sub1 == "send") { emit_blocks(seg, j, isc, "type"); return }
  if (sub1 == "split") { emit_blocks(seg, j, isc, "place"); split_cmd(seg, at1 + 1); return }
  if (sub1 == "run") {
    # A job tab has no option before run: the scan of its options starts after run.
    if (at1 == j + 1 && job_tab(seg, j + 2)) return
  } else if (sub1 == "block") {
    # rex has no block info and no block get: they print the help of rex block.
    if (a3 == "send") { emit_blocks(seg, j, isc, "type"); return }
    if (a3 == "close") {
      if (na == 0) print "check close -"
      for (i = 1; i <= na; i++) print "check close " clean(args[i])
      return
    }
    if (inlist(a3, " ls list inspect info get types capture ")) return
    sub1 = "block " a3
  } else if (sub1 == "session" || sub1 == "window" || sub1 == "client") {
    if (inlist(a3, " ls list inspect ")) return
    sub1 = sub1 " " a3
  } else if (sub1 == "server") {
    if (a3 == "status") return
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
      "com.superlogical.terminal.pwd com.superlogical.terminal.size com.superlogical.terminal.shell ")) return
    sub1 = "api call " a4
  }
  blk("change the Renux window (rex" (sub1 != "" ? " " sub1 : "") ")")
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
    print "check " kind " " (v == "" ? "-" : clean(v))
  }
  if (!found) print "check " kind " -"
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
# after -- are the command of the tab: the guard checks them too.
function job_tab(seg, k,   n, i, r, take, focus, own, bad, ended, other) {
  n = seg["n"]; own = 1; take = ""; focus = 0; bad = 0; ended = 0; other = 0; HINT = ""
  for (i = k; i <= n; i++) {
    r = gtext(seg["s", i], seg["e", i])
    if (take == "session") { if (!own_session(r)) own = 0; take = ""; continue }
    if (take == "value") { if (!value_ok(r)) bad = vhint(r); take = ""; continue }
    if (r == "--") { ended = i; break }
    if (r == "--focus=false") focus = 1
    else if (r == "--focus" || r ~ /^--focus=/) focus = 0
    else if (r == "-s" || r == "--session") take = "session"
    else if (r ~ /^--session=/) { if (!own_session(substr(r, 11))) own = 0 }
    else if (r == "-c" || r == "--cwd" || r == "--shell" || r == "--label") take = "value"
    else if (r ~ /^--(cwd|shell|label)=/) { if (!value_ok(substr(r, index(r, "=") + 1))) bad = vhint(r) }
    else if (r != "--keep-open" && r != "--interactive" && r != "--json" && r != "--wait") other = 1
  }
  # The hint of a value counts only when the value is the one fault.
  if (!ended || !focus || !own || other) HINT = ""
  bad = bad || other
  if (!ended || !focus || !own || bad) return 0
  cmd_from(seg, ended + 1)
  return 1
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
  if (tab["n"] > 0) check_words(tab)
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
