#!/usr/bin/env python3
"""Test helper for the rexinbox suites: one warm Python that forks a child per `py` call.

A fresh python3 that loads rexinbox-data costs ~65 ms (interpreter + stdlib imports); the suites ran ~30 of
them. This process imports everything once, then for each request forks a child that behaves like a new
`python3` run: the caller's environment, cwd, argv and stdin, a fresh copy of rexinbox-data and ai_stats
(they read the environment at import), its own stdout, and its exit code. Driven by `py` in
rexinbox_testlib.sh; REXINBOX_TEST_FRESH_PY=1 there skips it and runs a real python3 per call.

usage: rexinbox_testpy.py CONTROL_FIFO   (each line written to it is a request directory, see serve())
"""
import atexit, importlib.machinery, importlib.util, os, select, signal, sys, time, traceback, types

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))


def warm():
    """Import rexinbox-data once so the children find its stdlib imports cached, then forget the
    repo's own modules (ai_stats) so each child imports them again under its own environment."""
    before, path = set(sys.modules), list(sys.path)
    try:
        loader = importlib.machinery.SourceFileLoader("rexinbox_data", os.path.join(HERE, "rexinbox-data"))
        loader.exec_module(importlib.util.module_from_spec(importlib.util.spec_from_loader("rexinbox_data", loader)))
    except Exception:
        pass
    for name in set(sys.modules) - before:
        f = getattr(sys.modules[name], "__file__", None) or ""
        if os.path.abspath(f).startswith(REPO + os.sep):
            del sys.modules[name]
    sys.path[:] = path


def run(d):
    """The child: become `python3 ARGV` as the caller would have run it; write the exit code to d/done."""
    rc = 1
    try:
        signal.signal(signal.SIGCHLD, signal.SIG_DFL)
        with open(d + ".env", "rb") as f:
            env = [x.decode("utf-8", "surrogateescape") for x in f.read().split(b"\0") if x]
        os.environ.clear()
        os.environ.update(x.split("=", 1) for x in env if "=" in x)
        time.tzset()
        with open(d + ".argv", "rb") as f:
            argv = [x.decode("utf-8", "surrogateescape") for x in f.read().split(b"\0")[:-1]]
        with open(d + ".cwd", "rb") as f:
            os.chdir(f.read().decode("utf-8", "surrogateescape"))
        stdin = d + ".stdin"
        fd = os.open(stdin if os.path.exists(stdin) else os.devnull, os.O_RDONLY)
        os.dup2(fd, 0); os.close(fd)
        fd = os.open(d + ".out", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.dup2(fd, 1); os.close(fd)
        enc = dict(encoding=sys.stdout.encoding, errors=sys.stdout.errors)
        sys.stdin = open(0, "r", closefd=False, encoding=sys.stdin.encoding, errors=sys.stdin.errors)
        sys.stdout = open(1, "w", closefd=False, **enc)
        main = types.ModuleType("__main__")
        main.__builtins__ = __builtins__
        sys.modules["__main__"] = main
        try:
            if argv[0] == "-":
                sys.argv, sys.path[0] = argv, ""
                exec(compile(sys.stdin.read(), "<stdin>", "exec"), main.__dict__)
            elif argv[0] == "-c":
                sys.argv, sys.path[0] = ["-c", *argv[2:]], ""
                exec(compile(argv[1], "<string>", "exec"), main.__dict__)
            else:
                sys.argv, sys.path[0] = argv, os.path.dirname(os.path.abspath(argv[0]))
                # like `python3 FILE`, but from the bytecode cache: compiling rexinbox-data is ~25 ms a run
                main.__file__, main.__cached__ = argv[0], None
                exec(importlib.machinery.SourceFileLoader("__main__", argv[0]).get_code("__main__"), main.__dict__)
            rc = 0
        except SystemExit as e:
            if e.code is None:
                rc = 0
            elif isinstance(e.code, int):
                rc = e.code
            else:
                print(e.code, file=sys.stderr)
                rc = 1
        except BaseException as e:  # as python3 prints it, without this file's frame
            traceback.print_exception(type(e), e, e.__traceback__.tb_next)
            rc = 1
        atexit._run_exitfuncs()
        sys.stdout.flush()
        sys.stderr.flush()
    except BaseException:
        traceback.print_exc()
    finally:
        try:
            with open(d + ".done", "w") as f:
                f.write(f"{rc & 255}\n")
        finally:
            os._exit(rc & 255)


def serve(ctl):
    """Each line on the control FIFO is a request directory holding argv, env and cwd (NUL-separated),
    maybe stdin, and a FIFO `done` the caller reads the exit code from; the child writes d/out."""
    parent = os.getppid()
    signal.signal(signal.SIGCHLD, signal.SIG_IGN)  # children are reaped for us
    fd = os.open(ctl, os.O_RDWR)  # read-write: no EOF when a writer closes
    buf = b""
    while True:
        if not select.select([fd], [], [], 1.0)[0]:
            if os.getppid() != parent:  # the suite is gone
                return
            continue
        buf += os.read(fd, 65536)
        *lines, buf = buf.split(b"\n")
        for line in lines:
            if line and os.fork() == 0:
                os.close(fd)
                run(line.decode("utf-8", "surrogateescape"))


if __name__ == "__main__":
    warm()
    serve(sys.argv[1])
