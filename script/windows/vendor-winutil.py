#!/usr/bin/env python3
"""Copy the WinUtil tweak and appx entries that configs/windows/groups.json selects.

    python script/windows/vendor-winutil.py <commit-sha>

Writes configs/windows/tweaks.json, configs/windows/appx.json, applications.json and THIRD_PARTY.md.
tweaks/appx are the subset groups.json names; applications.json is WinUtil's whole install catalogue,
which Show-WinTool.ps1 lists for picking (our own additions live in apps.extra.json).
Entries are copied unchanged from ChrisTitusTech/winutil at that commit (MIT).
Nothing downloads WinUtil at install time: refreshing is this script plus a reviewed diff.
Design: docs/windows-native.md
"""
import json
import re
import sys
import urllib.request
from pathlib import Path

REPO = "ChrisTitusTech/winutil"
ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "configs" / "windows"


def fetch(sha: str, path: str) -> str:
    url = f"https://raw.githubusercontent.com/{REPO}/{sha}/{path}"
    with urllib.request.urlopen(url, timeout=30) as response:
        return response.read().decode("utf-8")


def subset(catalogue: dict, keys: list, kind: str) -> dict:
    missing = [k for k in keys if k not in catalogue]
    if missing:
        sys.exit(f"{kind}: not in WinUtil at this commit: {', '.join(missing)}")
    return {k: catalogue[k] for k in sorted(keys)}


def main() -> None:
    if len(sys.argv) != 2 or not re.fullmatch(r"[0-9a-f]{40}", sys.argv[1]):
        sys.exit("usage: vendor-winutil.py <full 40-character winutil commit sha>")
    sha = sys.argv[1]

    groups = json.loads((OUT / "groups.json").read_text(encoding="utf-8"))["groups"]
    tweak_keys = sorted({t.split("=")[0] for g in groups for t in g.get("tweaks", [])})
    appx_keys = sorted({a for g in groups for a in g.get("appx", [])})

    # WinUtil's JSON carries raw newlines inside script strings, so parse leniently.
    tweaks = subset(json.loads(fetch(sha, "config/tweaks.json"), strict=False), tweak_keys, "tweaks")
    appx = subset(json.loads(fetch(sha, "config/appx.json"), strict=False), appx_keys, "appx")
    apps = json.loads(fetch(sha, "config/applications.json"), strict=False)
    source = {"repo": f"https://github.com/{REPO}", "commit": sha, "license": "MIT"}

    for name, data in (("tweaks.json", tweaks), ("appx.json", appx), ("applications.json", apps)):
        body = {"_source": source, **data}
        # ASCII keeps Windows PowerShell 5.1 from misreading it as the ANSI codepage.
        (OUT / name).write_text(json.dumps(body, indent=2, ensure_ascii=True) + "\n", encoding="ascii", newline="\n")

    licence = fetch(sha, "LICENSE").strip()
    (OUT / "THIRD_PARTY.md").write_text(
        "# Third-party content\n\n"
        "`tweaks.json` and `appx.json` are subsets of WinUtil's `config/tweaks.json` and `config/appx.json`;\n"
        "`applications.json` is WinUtil's `config/applications.json` in full. All three are\n"
        f"copied unchanged from https://github.com/{REPO} at commit `{sha}`\n"
        "by `script/windows/vendor-winutil.py`. WinUtil's licence:\n\n"
        f"```\n{licence}\n```\n",
        encoding="utf-8",
        newline="\n",
    )
    print(f"Vendored {len(tweaks)} tweaks, {len(appx)} removable apps and {len(apps)} installable apps from {REPO}@{sha[:7]}")


if __name__ == "__main__":
    main()
