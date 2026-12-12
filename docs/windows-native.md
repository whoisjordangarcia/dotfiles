# Windows-native profile — design

Date: 2026-11-02 · Status: design approved; rollout step 1 landed (profile slot, installer, LF rules, CI workflow); step 2 is written and partly verified on the PC, with its real run blocked on Developer Mode (see "Step 2 status"); steps 4–5 (tweaks, debloat, restore point) are written and tested (see "Steps 4–5 status"); steps 3, 6 and 7 are not implemented. This file is canonical.

## Goal

Give the Windows PC a first-class dotfiles profile alongside `mac` and `linux_omarchy`: a curl-able, WinUtil-style
(Chris Titus Tech) checklist that is **lighter** than WinUtil and covers only what the user wants — selected tools,
Windows optimisation tweaks, and the PC's hardware tooling (4090 undervolt, monitoring, fan control).

## Scope

In: Git/CLI (git, ssh, gh, lazygit), Claude/agents (settings, shared memory, skills, codex/opencode config),
glazeWM + Windows Terminal, Windows tweaks (privacy, debloat, Explorer/UX, performance/power), hardware group
(MSI Afterburner + saved undervolt profile, FanControl, HWiNFO, LibreHardwareMonitor).

Out: neovim, starship and a PowerShell profile (explicitly not wanted on Windows); zsh, tmux, ghostty (no native
build); WSL (not chosen); a general-purpose app catalogue (that is WinUtil's job).

Not on Windows by design: the `ghostmux`, `show-image`, `show-html`, `win11-vm` and `ida-vm` skills (macOS, a POSIX tty,
or the Omarchy laptop's VM; filtered in `script/skills/setup.sh`), and the Rex plugins in `configs/rex/init.lua` —
rexdiff ships macOS builds only and Amber (with rex-annotate, which shells out to `/bin/sh`/`stty` and
`pbpaste`/`wl-paste`) supports macOS and Linux only. `init.lua` loads both optionally, so Rex starts without them.

## Architecture

Fresh box flow: `bootstrap.ps1` → winget installs Git for Windows (ships bash) → Git Bash runs `bin/dot` →
`script/windows_installation.sh` → `run_components` → each module's `setup.sh`.

| Piece | Role |
|---|---|
| `bootstrap.ps1` (repo root) | Curl-able (`irm <raw-url> \| iex`). Needs an elevated shell or Developer Mode (stops otherwise; `-DryRun` only warns), installs Git for Windows, clones the repo, shows the checklist, runs `dot run <modules>` under Git Bash. |
| `script/windows_components.sh` | Side-effect-free; defines `component_installation` (same contract as the other `*_components.sh`). |
| `script/windows_installation.sh` | Same shape as `mac_installation.sh`. |
| `bin/dot` `detect_system` | `msys*\|cygwin*` branch returning `windows`. Git Bash on the PC reports `OSTYPE=cygwin` (with `MSYSTEM=MINGW64`), so both spellings matter. |

Reused: `run_components`, `log.sh`, the test runner. `symlink.sh` gains `require_native_symlinks`, and `dot_env.sh` gains
`dot_claude_settings_name`.

Symlinks: `script/common/symlink.sh` exports `MSYS`/`CYGWIN=winsymlinks:nativestrict` so `ln -s` makes real NTFS
symlinks and fails loudly rather than silently copying. `require_native_symlinks` lets a module link when the shell is
elevated (`net session` succeeds) **or** Developer Mode is on (`AllowDevelopmentWithoutDevLicense` = 1); with neither, it
runs `script/windows/enable-developer-mode.ps1` (one UAC prompt) and stops before touching anything if that is declined.
`bootstrap.ps1` applies the same rule. Caveat: an earlier session saw Claude Code report `EUNKNOWN` on a non-elevated
`~/.claude/settings.json` link (Windows' "untrusted" link, ERROR_UNTRUSTED_MOUNT_POINT); re-tested 2026-12-11 on build
26200, non-elevated file and directory links were followed by Node `fs.statSync`, PowerShell and cmd. If a linked config
stops loading, re-run its module from an admin shell: since Git Bash cannot tell a trusted link from an untrusted one,
`link_file`, `memory-sync.sh` and `script/skills/setup.sh` recreate existing links on every Windows run. Claude's
`settings.json` is a symlink to `settings.windows.json`, as on macOS (where it links the work or personal file).

PowerShell profile (`powershell` module): `$PROFILE` for 5.1 and 7 is a two-line stub that dot-sources
`configs/powershell/profile.ps1`, so it needs no symlink. The profile ports the zsh aliases (`c`, `ca`, `cy`, `cr`,
`cb`, git shortcuts); `reload` re-sources it.

## Checklist groups (bootstrap UX)

Plain numbered `Read-Host` prompt (works in Windows PowerShell 5.1 and PowerShell 7; `Out-GridView` is absent from 7).
Nothing runs until the user confirms the resolved module list.

| # | Group | Tier | Default |
|---|---|---|---|
| 1 | Git / CLI | user | on |
| 2 | Claude / agents | user | on |
| 3 | glazeWM + Windows Terminal | user | on |
| 4 | Privacy / telemetry | user (HKCU) + admin (HKLM policy) | on |
| 5 | Debloat | admin | **off** |
| 6 | Explorer / UX | user | on |
| 7 | Performance / power | admin | on |
| 8 | Hardware (Afterburner, FanControl, HWiNFO) | admin | on |
| 9 | BIOS / RAM audit (read-only) | user | on |

## Modules

- Each tweak module is `script/windows/<name>/setup.sh`, a shim calling
  `powershell.exe -NoProfile -File configs/windows/<name>.ps1` so `dot run` stays uniform.
- **Tweak data is vendored from WinUtil (MIT), not hand-written.** `configs/windows/tweaks.json` and
  `configs/windows/appx.json` hold only the entries the user selected, copied from ChrisTitusTech/winutil
  `config/tweaks.json` / `config/appx.json`, pinned to a recorded commit SHA, with the licence and source commit in
  `configs/windows/THIRD_PARTY.md`. The format is WinUtil's: `registry[]` with `Path/Name/Value/Type/OriginalValue`
  (`<RemoveEntry>` = delete on undo), optional `service[]`, `InvokeScript`/`UndoScript`. Rationale: a wrong registry
  key breaks Windows, and WinUtil's catalogue is vetted by a large user base. Refreshing is a manual, reviewed
  re-copy at a new SHA; nothing downloads WinUtil at install time.
- **Our own runner** (`configs/windows/Invoke-Tweaks.ps1`) applies and undoes those entries. It adds what WinUtil
  lacks: user/admin tiers and a *dynamic* undo log — the value found on this machine at apply time is recorded in
  `~/.local/state/dot/windows-undo.json` and restored on undo (WinUtil's `OriginalValue` is the Windows default, which
  is wrong for a machine the user had already customised). Every step is idempotent.
- **Tweak and debloat groups do not go through Git Bash.** They run from `bootstrap.ps1` in PowerShell directly; only
  the dotfile groups (Git/CLI, Claude/agents, glazeWM + terminal) go through `bin/dot`. Git for Windows is still always
  installed first, because the checklist and tweak data come from the clone.
- **Presets:** `bootstrap.ps1` accepts `-Preset Minimal|Standard|Full` and `-Groups <list>` for unattended runs, via
  `& ([ScriptBlock]::Create((irm <pinned-raw-url>))) -Preset Standard` (the form WinUtil uses, because `irm | iex`
  cannot pass parameters). Pester tests validate the JSON (every registry entry has an `OriginalValue`; every preset
  key exists) and run in the Windows CI job.
- **Debloat:** only apps listed in `configs/windows/appx.json` (vendored subset, WinUtil format: `PackageId`,
  `StoreId`) are removed, including their provisioned copies so they do not return for new users. Each run prints the
  list and asks to confirm. The user edits the JSON, not the script.
- **Restore point:** `Checkpoint-Computer` runs before any admin-tier step.
- **Terminal:** Windows Terminal (ships with Windows 11, no install); its `settings.json` is versioned in
  `configs/windows/`.
- **Hardware:** winget installs `Guru3D.Afterburner`, `Rem0o.FanControl`, `REALiX.HWiNFO` and
  `LibreHardwareMonitor.LibreHardwareMonitor` (IDs from memory; the module runs `winget show <id>` first and fails
  clearly on a wrong ID). It restores the Afterburner profile (`Profile1.cfg`, the 4090 voltage/frequency curve) and
  the FanControl config from `configs/windows/hardware/`, and enables "apply at startup". FanControl owns case and CPU
  fans; Afterburner owns only the GPU fan curve, so they never contend for a header.

## BIOS / RAM audit (read-only)

Windows cannot write BIOS settings or DRAM timings on a custom-built PC; those are firmware-only. The module
`script/windows/bios-audit/setup.sh` therefore **reports, never changes**: it prints a pass/fail table and, for each
failure, the exact BIOS setting to change. The user applies fixes by hand in BIOS.

| Check | Source | Pass condition |
|---|---|---|
| RAM running at rated speed (XMP/EXPO on) | `Win32_PhysicalMemory` `ConfiguredClockSpeed` vs `Speed` | configured == rated |
| RAM timings (tCL-tRCD-tRP-tRAS) | HWiNFO sensor CSV export (installed by group 8) | recorded in the report for comparison with the kit's rated timings |
| Resizable BAR on | `nvidia-smi -q` BAR1 total | large BAR1 (not 256 MiB) |
| GPU PCIe gen / width | `nvidia-smi --query-gpu=pcie.link.gen.current,pcie.link.width.current` | gen 4 x16 under load |
| Secure Boot / TPM | `Confirm-SecureBootUEFI`, `Get-Tpm` | on / present |
| Virtualization, XMP profile, Above 4G Decoding | `systeminfo`, `Win32_Processor` | virtualization on; others reported as advisory |

The CPU is a Ryzen 9 5900X (AM4, Zen 3, DDR4, PCIe 4.0), so the audit also checks the AMD-specific items:

| Check | Source | Pass condition |
|---|---|---|
| Memory:Infinity Fabric ratio | HWiNFO sensor export (MCLK, FCLK) | FCLK == MCLK (1:1); on DDR4-3600 that is FCLK 1800 |
| RAM speed class | `Win32_PhysicalMemory` | DDR4-3600 CL16 is the AM4 sweet spot; anything under DDR4-3200 is flagged |
| AMD chipset driver / power plan | `Get-CimInstance Win32_PowerPlan` | an AMD Ryzen power plan is present and active |
| Resizable BAR prerequisite | BIOS AGESA version (`Win32_BIOS`) | AGESA new enough for Resizable BAR on the board (advisory) |

Out of scope: tuning secondary/tertiary timings (done in BIOS with a stability tool such as TestMem5 or y-cruncher;
the audit only records the result). Board, CPU and RAM-kit model are read from the machine at run time, not hard-coded.

## Error handling

Today `dot run`/`run_components` stop at the first failing module. The independent-modules behaviour below is
planned for `bootstrap.ps1`: one failure is reported at the end and does not abort the rest. Hard stops: Developer
Mode still off after its admin prompt, no network for winget. Admin-tier groups without elevation are skipped with a message, not partially run.

## Security

Public repo: no secrets, tokens, hostnames or serials; Afterburner/FanControl configs are inspected before commit.
`irm | iex` runs whatever the URL serves and the user's command gate flags `curl | sh`, so the README documents a
commit-pinned variant and `bootstrap.ps1` stays small enough to read in one sitting.

## Testing

- **Bash tests (any OS):** `script/windows_test.sh` covers detection, components, checklist groups, the bootstrap's
  ASCII and `irm | iex` rules, and the git setup's migration, which runs the real script in a scratch `HOME` with a fake
  `ln` standing in for Developer Mode.
- **CI (added in rollout step 1, never yet executed by a runner):** `.github/workflows/test.yml` has a `suites` job
  that runs `script/test.sh` on `macos-latest`/`ubuntu-latest`, and a `windows` job on `windows-latest` that runs
  `script/windows_test.sh` under Git Bash plus a PowerShell parse check. The full suite does not run under Git Bash yet.
- **Manual:** one real run on the PC for registry, winget and Afterburner behaviour.

Required checks from `AGENTS.md` still apply: `bash script/dot_test.sh` for the `bin/dot` change, `./bin/dot test`
before committing.

## Rollout (each step independently committable)

1. `detect_system` msys branch, `windows_components.sh`, `windows_installation.sh`, tests, CI job.
2. `bootstrap.ps1` + Git/CLI and Claude/agents modules.
3. glazeWM and Windows Terminal.
4. User-tier tweaks (privacy HKCU, Explorer/UX).
5. Admin tier: performance/power, debloat, privacy HKLM, restore point.
6. Hardware group.
7. BIOS / RAM audit (read-only report).

## Related, separate from this spec

Drift fix on the Mac (shipped 2026-11-02): `~/.claude/CLAUDE.md` and OpenCode `AGENTS.md` re-linked via
`memory-sync`; Mac-only instructions moved to `configs/agents/machines/mac.md`, now a committed file.

## Step 2 status

Written: `bootstrap.ps1`, `configs/windows/groups.json`, `script/common/winget.sh`, modules `python/windows`,
`node/windows`, `gh/windows`, `lazygit/windows`, plus Windows handling in the `git`, `ssh` and `claude` modules.

Verified on the PC: `bootstrap.ps1` parses, `-DryRun` resolves its module list, it stops on Developer Mode in both the
`-File` and `irm | iex` forms, and `python/windows` installed and ran for real. **Not yet run for real**, because
symlinks need Developer Mode: `git`, `ssh`, `lazygit/windows`, `claude`, `agents`, `codex`, `opencode`.

What the PC showed that this design had not anticipated:

- **Python is a prerequisite.** Hooks call `python3`, which is a Store stub until `python/windows` runs. It also needs
  `PYTHONUTF8=1`, or scripts printing non-ASCII crash on the ANSI codepage.
- **`configs/ssh/config` breaks every connection here**, because `ControlMaster` cannot bind its socket. Windows links
  `configs/ssh/config.windows` instead, after moving any hand-written hosts into `~/.ssh/hosts.local`.
- **An existing `~/.gitconfig` is kept**, not deleted: the first run copies it to `~/.gitconfig.local`, which the
  template includes last.
- **nvim and bat are not on PATH here.** `script/git/setup.sh` falls back from `editor = nvim` to `vim` and drops
  `pager = bat` when the tool is missing, on every platform (2026-11-09, `script/git/setup_test.sh`); on Windows it also
  drops the macOS-only `sshCommand`. `configs/git/` is LF via `.gitattributes`; keep new template dirs covered.
- **Live `settings.json` had Windows-only keys.** These are in a third complete file, `settings.windows.json`, chosen by
  `dot_claude_settings_name`. It is `settings.personal.json` plus four Windows keys (`defaultShell`, the PowerShell tool,
  `PYTHONUTF8`, the node statusline command), so a change to one must be made to the other by hand. Rebuilt from
  `settings.personal.json` on 2026-12-04. A live file already there is moved aside by `link_file` (backup mode keeps it).
- **`[ValidateSet]` on a bootstrap parameter breaks `irm | iex`.** `windows_test.sh` now rejects it.
- **The statusline (statusline-mod) works on Windows** (2026-12-04). `settings.windows.json` runs
  `node "$HOME/.../cli/statusline.ts" --one-line`, which works under PowerShell (`defaultShell`) and bash alike: no
  `VAR=1` prefix and no `~/.claude/statusline.sh` link, which needs Developer Mode. On Windows the CLI and the mod keep
  their state and caches under `%TEMP%` (Git Bash's `/tmp`); bare `/tmp` would be `C:\tmp`. A backslash `cwd` is
  normalised to `C:/...` (`slashPath` in `payload.ts`), so the repo name, worktree name and dev-server matching work.
  Dev servers come from one PowerShell call (`Get-NetTCPConnection` + `Win32_Process` command lines), about 1 s,
  cached 30 s; Windows can't read another process's cwd, so a server is matched by its command line only. Clicking a
  PR or app row opens it through `rundll32 url.dll,FileProtocolHandler`. `windows_test.sh` covers the command and the
  render; `register.test.ts` has a Windows case.

Open:

- **`./bin/dot test` is not green on Windows.** `brave`, `sd-backup`, `gate_test`, `statusline_test` and `disk_survey`
  still fail, as they did before step 2. Causes seen so far: `/tmp` paths inside Python source (`brave`), the macOS-only
  gate (`gate_test`), and a `zsh` dependency plus native `jq.exe` CRLF (`statusline_test`). As of 2026-12-04
  `statusline_test` is 135 of 157 here: the 22 failures are fixtures that hand native node a Git Bash path
  (`/tmp/statusline-lines.X`) as the payload's `cwd`, which node cannot open. Claude Code never sends one. `sd-backup` and `disk_survey`
  are not diagnosed. Use `script/windows_test.sh` plus the suite for what changed.
- **Hardware step correction:** there is no `Profile1.cfg`. Afterburner keeps profiles as `[Profile1]` sections in
  `Profiles/VEN_..._BUS_<n>_...cfg`, and that name changes with the PCIe bus (this PC has both `BUS_8` and `BUS_59`),
  so the restore has to target the current device's file.
- **glazeWM step:** the app is not installed, though `~/.glzr/glazewm/config.yaml` exists and differs from
  `configs/glazeWM/config.yaml`. Decide which config wins before step 3.
- **`configs/autohotkey/no-start-menu.ahk`** is untracked and not in this design.

## Steps 4–5 status

Written 2026-11-11 and tested on the PC: `configs/windows/Invoke-Tweaks.ps1` (the runner), the vendored
`tweaks.json`/`appx.json` plus `THIRD_PARTY.md`, `script/windows/vendor-winutil.py` (re-copies the entries `groups.json`
names at a given WinUtil commit) and four groups in `groups.json`: `explorer-ux` (user), `privacy`, `system` (admin, on
by default) and `debloat` (admin, off by default, `Full` preset only). Pinned to WinUtil `2ef5e5dc`.

- **Selection syntax.** A group lists WinUtil keys. A toggle must say `=on` or `=off`, and a plain tweak must not
  (`windows_test.sh` checks both). `skip` names registry values or services inside a selected tweak to leave alone
  (`privacy` skips `WerSvc`, so Windows Error Reporting keeps working for crash triage).
- **Apply/undo.** Undo restores the value recorded the first time the tweak was applied, from
  `~/.local/state/dot/windows-undo.json`, not WinUtil's `OriginalValue`. Re-applying never overwrites that record. Undo
  of a removed app reinstalls it with `winget --source msstore` from its `StoreId`.
- **Restore point.** The runner creates one before any admin-tier apply. `Checkpoint-Computer` exists only in Windows
  PowerShell, and Windows allows one per 24 h by default; either case is a warning, not a stop.
- **Tests.** `script/windows/tweaks_test.ps1` runs the real runner against a fixture that writes only to
  `HKCU:\Software\DotfilesTweaksTest`. `windows_test.sh` runs it when `powershell.exe` exists.
- **Deliberately not selected**, because they break this PC:
  - `DisableBGapps` stops MSIX apps (Wave Link, Codex) running in the background.
  - `RazerBlock` sets `SearchOrderConfig=0`, which stops Windows Update from finding drivers for new hardware.
  - `Services`, `DisableIPv6`, `RemoveEdge`, `RemoveOneDrive` and `Display`.
  - The Xbox, Photos, Notepad, Snipping Tool and Phone Link apps (games and screenshots depend on them).
  - `Location` (auto time zone uses it).
- **Status on the PC (2026-11-11):** nearly everything selected was already set by earlier hand-tuning. Status shows
  four differences:
  - Sticky Keys flag bits: cosmetic.
  - Game Mode: absent, which already means on.
  - `Start_TrackProgs`.
  - `EnableActivityFeed`: 0 on the PC, 1 in current WinUtil, which keeps clipboard history working.
- **Gotchas hit:**
  - `$PSScriptRoot` is empty inside a `param()` default in Windows PowerShell 5.1.
  - `Get-ItemProperty` shows a DWORD as unsigned (0xFFFFFFFF reads 4294967295), so compare through `RegistryKey.GetValue`.
  - `New-Item -Force` on an existing registry key wipes its values, so only create missing keys.
  - WinUtil's JSON has raw newlines in strings: parse it with `strict=False`.

## WinTool window

Added 2026-11-12 because the user wanted WinUtil's point-and-click experience: `configs/windows/Show-WinTool.ps1`
(WPF, Windows PowerShell 5.1, never needs admin itself).

- **Install tab:** WinUtil's whole `config/applications.json` (vendored in full by `vendor-winutil.py`, same pinned
  commit) plus our own `apps.extra.json` for tools WinUtil lacks (FanControl, LibreHardwareMonitor, Zebar). Installed
  status comes from `winget export`. "Save ticks to dotfiles" writes `apps.picked.json`, which is pre-ticked next time.
- **Tweaks / Debloat tabs:** the `groups.json` groups, driven through `Invoke-Tweaks.ps1 -Only <keys>` (keeps each
  group's tier and `skip` list) and `-StatusJson <file>`. Appx status works unelevated, for the current user only.
- **Jobs:** each action is a generated script in a hidden `powershell.exe`; a job with admin-tier items starts through
  UAC (`runas`) for that job only. Output is appended line by line to `~/.local/state/dot/wintool/job-*.log` and tailed
  into the log pane; winget's spinner and progress-bar lines are filtered out.
- **Gotchas hit:** a `GetNewClosure()` callback cannot see the script's functions and variables, so job callbacks get
  their data through the job; `$x = if (...) { $emptyCollection }` unrolls to `$null`.
- `privacy` now also skips `Start_TrackProgs`: WinUtil sets it to 0, which turns off Win+R history and Start's
  "most used" list.
