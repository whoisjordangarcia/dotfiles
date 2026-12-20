#!/bin/bash
#===============================================================================
# settings_test.sh — assertions for settings_schema.py, offline.
#
# The fixture reference below mirrors the real settings-reference.md format (the
# summary table plus one `### \`key\`` section per key), pinning the parsing and
# every check against a known input.
#
#   bash configs/claude/settings_test.sh   # must end with "All N tests passed"
#===============================================================================

set -uo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
CHECK="$SCRIPT_DIR/settings_schema.py"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/ref.md" <<'EOF'
| Key | What it does | Category | Scope |
| --- | --- | --- | --- |
| [`attribution`](#attribution) | Customize the attribution | Git and attribution | Any file |
| [`attribution.commit`](#attribution-commit) | Change or hide the trailer | Git and attribution | Any file |
| [`autoConnectIde`](#autoconnectide) | Connect to a running IDE | Global config settings | Global config |
| [`effortLevel`](#effortlevel) | Set the effort level | Model | Any file |
| [`feedbackDrafts`](#feedbackdrafts) | Control feedback drafts | Privacy and telemetry | User or managed |
| [`includeCoAuthoredBy`](#includecoauthoredby) | Deprecated; use `attribution` to hide or change [commit](#x) attribution | Git and attribution | Any file |
| [`requiredMinimumVersion`](#requiredminimumversion) | Refuse to start on an older version | Updates and versioning | Managed |
| [`voiceEnabled`](#voiceenabled) | Turn on voice dictation with the older single-key form | Interface and terminal | Any file |
| [`taskOutputMaxChars`](#taskoutputmaxchars) | Removed in v2.1.277, together with the `TaskOutput` tool | Memory and context | Any file |

### `attribution`

* **Scope**: [`Any file`](#scopes)
* **Type**: object with `commit` and `pr` strings and a `sessionUrl` Boolean, or `false` to hide all attribution

### `attribution.commit`

* **Type**: string

### `autoConnectIde`

* **Type**: Boolean

### `effortLevel`

* **Type**: string, one of:
  * `"low"`: the least reasoning
  * `"high"`: balances token usage and intelligence
* **Default**: unset

### `feedbackDrafts`

* **Type**: string, one of `"notify"`, `"quiet"`, or `"off"`. A `"loud"` value is not a value
  * `"notify"`: shows a card

### `includeCoAuthoredBy`

* **Type**: Boolean

### `requiredMinimumVersion`

* **Type**: string, a version number such as `2.1.0`

### `voiceEnabled`

<Warning>
  Deprecated since v2.1.92, when the [`voice`](#voice) object replaced it. Claude Code still reads it.
</Warning>

* **Type**: Boolean

### `taskOutputMaxChars`

* **Type**: number
EOF

cat >"$TMP/base.json" <<'EOF'
{"$id": "https://json.schemastore.org/claude-code-settings.json", "type": "object",
 "properties": {"attribution": {"type": "object", "description": "from schemastore"}}}
EOF

pass=0
fail=0

# Every check and schema assertion runs in ONE python3 process that imports settings_schema.py and calls its
# main() per case (argv set, stdout+stderr captured, the exit status taken from the return/SystemExit), instead
# of a python3 per case. The real command line is still run once, by the "docs format" check below.
CASES=()
# assert <expect-pass|expect-fail> <label> <settings-json> [expected-output-substring]
assert() { CASES+=(assert "$1" "$2" "$3" "${4:-}"); }
# check_schema <label> <python expression over `p` (the generated properties)>
check_schema() { CASES+=(schema "$1" "$2" "" ""); }
run_cases() {
	local line before=$((pass + fail))
	# Written to a file first: bash 3.2 (macOS) cannot parse a heredoc inside <( ).
	cat >"$TMP/settings_batch.py" <<'PY'
import contextlib, importlib.util, io, json, sys

sys.stdout.reconfigure(encoding="utf-8")
check, tmp, args = sys.argv[1], sys.argv[2], sys.argv[3:]
spec = importlib.util.spec_from_file_location("settings_schema", check)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
section = None
for i in range(0, len(args), 5):
    kind, a, b, c, d = args[i : i + 5]
    if kind != section:
        print({"assert": "check:", "schema": "schema:"}[kind])
        section = kind
    if kind == "schema":
        label, expr = a, b
        p = json.load(open(f"{tmp}/schema.json"))["properties"]
        try:
            ok = bool(eval(expr, {"p": p}))
        except Exception:
            ok = False
        print(f"  {'✓' if ok else '✗'} {label}")
        continue
    mode, label, body, want = a, b, c, d
    with open(f"{tmp}/s.json", "w") as f:
        f.write(body)
    sys.argv = [check, "--ref", f"{tmp}/ref.md", "--base", f"{tmp}/base.json", "--out", f"{tmp}/schema.json", f"{tmp}/s.json"]
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
        try:
            rc = mod.main()
        except SystemExit as e:
            rc = e.code if isinstance(e.code, int) else 1
        except Exception as e:  # a crash is a failure with its message, like the CLI's traceback
            print(repr(e), file=sys.stderr)
            rc = 1
    rc = rc or 0
    out = buf.getvalue().rstrip("\n")
    if ((mode == "expect-pass" and rc == 0) or (mode == "expect-fail" and rc == 1)) and (not want or want in out):
        print(f"  ✓ {label}")
    else:
        print(f"  ✗ {label} (exit={rc}, expected {mode}" + (f", output containing '{want}'" if want else "") + ")")
        for line in out.split("\n"):
            print(f"      {line}")
PY
	while IFS= read -r line; do
		echo "$line"
		case "$line" in
		"  ✓ "*) pass=$((pass + 1)) ;;
		"  ✗ "*) fail=$((fail + 1)) ;;
		esac
	done < <(python3 -I "$TMP/settings_batch.py" "$CHECK" "$TMP" "${CASES[@]}")
	# a helper that died early must not read as a short, all-green run
	if (( pass + fail - before != ${#CASES[@]} / 5 )); then
		echo "  ✗ only $((pass + fail - before)) of $((${#CASES[@]} / 5)) checks reported a result"
		fail=$((fail + 1))
	fi
}

assert expect-pass "valid settings pass" \
	'{"$schema":"./settings.schema.json","effortLevel":"high","feedbackDrafts":"off","attribution":{"commit":""}}'
assert expect-pass "a key Claude Code writes itself passes" '{"skipWorkflowUsageWarning":true}'
assert expect-pass "a union type admits each of its members" '{"attribution":false}'
assert expect-fail "deprecated key is flagged, with the docs' reason" '{"includeCoAuthoredBy":false}' 'Deprecated; use `attribution`'
assert expect-fail "the reason drops markdown link targets" '{"includeCoAuthoredBy":false}' 'change commit attribution'
assert expect-fail "a key retired only in its section's <Warning> is flagged" '{"voiceEnabled":true}' 'Deprecated since v2.1.92, when the `voice` object'
assert expect-fail "removed key is flagged" '{"taskOutputMaxChars":1}' 'Removed in v2.1.277'
assert expect-fail "undocumented key is flagged" '{"mcpServers":{}}' 'mcpServers: not in the settings reference'
assert expect-fail "Global config key is flagged" '{"autoConnectIde":true}' '~/.claude.json'
assert expect-fail "Managed-only key is flagged" '{"requiredMinimumVersion":"2.1.0"}' 'managed settings only'
assert expect-fail "wrong type is flagged" '{"feedbackDrafts":false}' 'is boolean false, docs allow string'
assert expect-fail "inline enum rejects an unlisted value" '{"feedbackDrafts":"loud"}' 'not one of notify, quiet, off'
assert expect-fail "bullet enum rejects an unlisted value" '{"effortLevel":"max"}' 'not one of low, high'
assert expect-fail "nested documented key is type-checked" '{"attribution":{"commit":false}}' 'attribution.commit: is boolean'

check_schema "schemastore entries are kept" 'p["attribution"]["description"] == "from schemastore"'
check_schema "keys schemastore lacks are added with their type" 'p["feedbackDrafts"]["type"] == "string" and p["feedbackDrafts"]["enum"] == ["notify","quiet","off"]'
check_schema "deprecated keys carry deprecated + deprecationMessage" 'p["includeCoAuthoredBy"]["deprecated"] is True and p["includeCoAuthoredBy"]["deprecationMessage"].startswith("Deprecated")'
check_schema "keys settings.json ignores are struck through too" 'p["autoConnectIde"].get("deprecated") is True'
check_schema "live keys are not marked deprecated" '"deprecated" not in p["effortLevel"]'
check_schema "dotted keys stay out of top-level properties" '"attribution.commit" not in p'

run_cases

echo "docs format:"
printf 'no table here\n' >"$TMP/empty.md"
"$CHECK" --ref "$TMP/empty.md" --base "$TMP/base.json" --out "$TMP/schema.json" "$TMP/s.json" >/dev/null 2>&1
if [[ $? -eq 2 ]]; then
	echo "  ✓ an unparseable reference exits 2 instead of passing everything"
	pass=$((pass + 1))
else
	echo "  ✗ an unparseable reference exits 2 instead of passing everything"
	fail=$((fail + 1))
fi

echo
if [[ $fail -eq 0 ]]; then
	echo "All $pass tests passed"
	exit 0
fi
echo "$fail of $((pass + fail)) tests FAILED"
exit 1
