#!/usr/bin/env bash
# Runs the Hermes rex plugin tests (rex_plugin_test.py). Pure logic: no Rex
# server or Hermes install is needed, only python3.
set -uo pipefail
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
if ! command -v python3 >/dev/null; then
	echo "python3 not found"
	exit 77
fi
PYTHONDONTWRITEBYTECODE=1 exec python3 "$HERE/rex_plugin_test.py"
