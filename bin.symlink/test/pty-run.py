#!/usr/bin/env python3
# Test helper of deploy-run.bats: run a command with a terminal of its own, so that the
# test never reads the real terminal of the user.
#
#   Usage: pty-run.py [--no-tty] [--answer TEXT]... -- CMD [ARG...]
#
# Default: run CMD in a new pty, which is its /dev/tty. Copy its output to stdout. Each
# time the output shows "[y/N]" or "READ>", type the next answer and a newline. Exit with
# the exit code of CMD. --no-tty: run CMD in a new session with no terminal at all.
# A run of more than 30 s is stopped, so that a test fails and does not hang.

import os
import pty
import signal
import sys

MARKS = (b"[y/N]", b"READ>")


def parse(argv):
    no_tty, answers, i = False, [], 0
    while i < len(argv):
        if argv[i] == "--no-tty":
            no_tty, i = True, i + 1
        elif argv[i] == "--answer":
            answers.append(argv[i + 1])
            i += 2
        elif argv[i] == "--":
            i += 1
            break
        else:
            break
    if i >= len(argv):
        sys.exit("usage: pty-run.py [--no-tty] [--answer TEXT]... -- CMD [ARG...]")
    return no_tty, answers, argv[i:]


def first_mark(buf):
    ends = [buf.find(m) + len(m) for m in MARKS if m in buf]
    return min(ends) if ends else -1


def main():
    no_tty, answers, cmd = parse(sys.argv[1:])
    if no_tty:
        pid = os.fork()
        if pid == 0:
            os.setsid()
            os.execvp(cmd[0], cmd)
        fd = None
    else:
        pid, fd = pty.fork()
        if pid == 0:
            os.execvp(cmd[0], cmd)

    def stop(_sig, _frame):
        os.kill(pid, signal.SIGKILL)

    signal.signal(signal.SIGALRM, stop)
    signal.alarm(30)
    buf = b""
    while fd is not None:
        try:
            data = os.read(fd, 1024)
        except OSError:
            break
        if not data:
            break
        sys.stdout.buffer.write(data)
        sys.stdout.flush()
        buf += data
        end = first_mark(buf)
        while end >= 0 and answers:
            os.write(fd, answers.pop(0).encode() + b"\n")
            buf = buf[end:]
            end = first_mark(buf)
    _, status = os.waitpid(pid, 0)
    sys.exit(os.waitstatus_to_exitcode(status))


main()
