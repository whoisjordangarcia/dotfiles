#!/usr/bin/env python3
"""Test helper for theme_test.sh: run `theme_preview.py --check` on many inputs
in ONE interpreter.

Each python3 start costs ~20 ms locally but 150-300 ms on a GitHub macOS runner,
and theme_test.sh used to launch one per fixture (26 in all) — that alone was
4.5-7.7 s of CI time. This loads theme_preview.py once and calls its real
main() per input with sys.argv set exactly as the CLI would see it, so the same
code path decides each exit status.

    theme_check_batch.py <outdir> <spec>...
      spec = "@shipped" (--check with no file: every shipped theme) or a path
    writes <outdir>/<i>.rc and <outdir>/<i>.out for the i-th spec (0-based)
"""

import contextlib
import importlib.util
import io
import os
import sys
import traceback

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("theme_preview", os.path.join(here, "theme_preview.py"))
tp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tp)

outdir, inputs = sys.argv[1], sys.argv[2:]
for i, arg in enumerate(inputs):
    argv = ["theme_preview.py", "--check"] + ([] if arg == "@shipped" else [arg])
    buf = io.StringIO()
    saved = sys.argv
    sys.argv = argv
    try:
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
            rc = tp.main()
    except SystemExit as e:  # mirror sys.exit() semantics
        rc = e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
    except Exception:  # an uncaught exception exits 1 under the real CLI
        buf.write(traceback.format_exc())
        rc = 1
    finally:
        sys.argv = saved
    with open(os.path.join(outdir, f"{i}.rc"), "w") as fh:
        fh.write(f"{rc or 0}\n")
    with open(os.path.join(outdir, f"{i}.out"), "w") as fh:
        fh.write(buf.getvalue())
