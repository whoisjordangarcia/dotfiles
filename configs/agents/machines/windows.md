# Windows desktop

Facts about this machine that agents can't see from a repo. Profile design: `docs/windows-native.md`.

- **Hardware:** Ryzen 9 5900X, RTX 4090, ASUS ROG Strix B550-E, 32 GB DDR4-3600 CL16 (G.Skill).
- **Shells:** PowerShell 5.1 is the default; `pwsh` is not installed. Git Bash reports `OSTYPE=cygwin`, not `msys`.
- **Python:** `python3.exe` is a copy of `python.exe` made by `script/python/windows/setup.sh`. python.org's build
  ships no `python3`, and the Store stubs were removed because they only print an error.
  `PYTHONUTF8=1` is set for the user; without it, scripts that print non-ASCII crash on the ANSI codepage.
- **`jq` output:** the native `jq.exe` writes CRLF, so `$(jq -r ...)` keeps a trailing `\r` in Git Bash. Use `jq -b`.
- **Line endings:** `.gitattributes` forces LF on shell scripts; bash fails on CRLF.
- **Symlinks:** need an elevated shell or Developer Mode (on since 2026-12-04); setup accepts either and offers to turn
  Developer Mode on. On 2026-12-05 `~/.claude/settings.json`, CLAUDE.md, hooks and skills silently stopped loading
  from non-elevated links (.NET "untrusted mount point", Node/Claude Code `EUNKNOWN`); fixed by relinking from an
  admin shell. Re-tested 2026-12-11 (build 26200): non-elevated links were followed by Node, PowerShell and cmd.
  If configs stop loading again, re-run the module elevated - links are recreated on every Windows run.
- **PowerShell profile:** `$PROFILE` is a stub dot-sourcing `configs/powershell/profile.ps1` (zsh alias ports).
- **Hardware tools already run here:** MSI Afterburner, FanControl (as a service), HWiNFO, LibreHardwareMonitor.
  FanControl owns case and CPU fans; Afterburner owns only the GPU fan curve.
