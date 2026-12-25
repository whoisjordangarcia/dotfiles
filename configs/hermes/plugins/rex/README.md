# rex — Hermes plugin for Claude Code in Rex

Lets Hermes (on WhatsApp, Discord, anywhere) start, watch, read and continue
Claude Code sessions running in [Rex](https://www.superlogical.com/rex) on your
machines. Everything goes through the `rex` CLI (`rex -S HOST ...`), never ssh.

| Tool | Does |
|---|---|
| `rex_hosts` | Lists your Rex hosts and whether each is reachable (`rex hosts check`). |
| `rex_list_agents` | Lists the agents on a host with status **waiting** (needs you; with `kind`: permission/question/auth), **working**, **done**, **error** or **idle**. Waiting ones come first. One `rex do collect.lua` round trip reads every pane. |
| `rex_start_claude` | `rex new LABEL -- claude [-- PROMPT]` in a directory. Fails with a clear message if the directory doesn't exist. |
| `rex_read` | The end of an agent's screen (`rex capture --trim --unwrap`), with Claude's input box and statusline removed. |
| `rex_send` | Sends a follow-up (`rex send --submit`, text sent over stdin) and/or keys (`rex send-key`, e.g. `1`, `enter`, `escape`), and can wait for the turn to finish. |
| `rex_wait` | Polls `program_status` until the agent stops working, then returns its last lines. |

An agent is one Rex **block** (pane), not a Rex session: one session can hold
many tabs, each running its own Claude. Tools accept a `block_id`, its last 8+
characters, or a unique tab name or title ("the homeassistant one").

## Safety

Whoever can message Hermes can type into Claude Code on your Mac, so:

- Only paired users can message Hermes (`hermes pairing`). Keep it that way.
- `rex_send` refuses blocks that aren't running Claude Code, so a shell can't be
  driven from chat. `allow_any_block: true` lifts this. Don't set it.
- The command that starts Claude comes from the `claude_command` setting; the
  model only picks the directory and the prompt.
- `allowed_hosts` limits which Rex hosts can be used.

## Settings

Under `plugins.entries.rex.settings` in the Hermes `config.yaml` (or the plugin's
settings form in the Desktop app):

| Key | Default | |
|---|---|---|
| `default_host` | `""` | Host label used when the model names none, e.g. `mac-mini`. Empty = the rex server on the Hermes machine itself. |
| `allowed_hosts` | `[]` | Only these host labels; empty = any. |
| `default_cwd` | `~` | Start directory on the target (`~` is the target's home). |
| `claude_command` | `[claude]` | e.g. `[claude, --permission-mode, acceptEdits]`. |
| `allow_any_block` | `false` | See Safety. |
| `rex_path` | `rex` | Path to the binary if not on PATH. |
| `command_timeout` | `30` | Seconds per rex call. |

## Install

### 1. On the Mac (the machine whose Claude sessions you drive)

Check, don't change: these are already set up on the Mac mini.

```sh
rex server status    # "tailscale: running · <node>.<tailnet>.ts.net"
rex skill status     # Claude Code: skill current, hook current
```

If they aren't: `rex server tailscale on` serves Rex on the tailnet (start the
server with `--tailscale` to keep it on across restarts), and
`rex skill setup --agent claude` makes Claude Code report its status, which is
what `rex_list_agents` and `rex_wait` read. Without it every agent shows `none`.

By default the Mac's Rex server admits **only its owner's Tailscale identity**.
The container must therefore be on the tailnet as you, not as a tagged node.
(The other option, `rex server tailscale on --allow-tailnet-members`, lets
anyone on the tailnet in. That's your call.)

### 2. In the Hermes container (Proxmox LXC)

Run these as the user Hermes runs as: rex keeps its hosts in that user's home.

1. **Tailscale** in the LXC, signed in with your own account. An unprivileged
   LXC needs `/dev/net/tun` passed through; see Tailscale's Proxmox LXC guide.
2. **The Linux `rex` binary.** From the Mac, `rex server install --label hermes
   ssh://<container>` installs Rex there without sudo (it also sets up a Rex
   server in the container, which this plugin doesn't need). Or copy a Linux
   build from Superlogical. Keep it close to the Mac's version (`rex version`
   shows the API revision).
3. **Add the Mac as a host**, using the address that `rex server tailscale pair --json`
   prints on the Mac:

   ```sh
   rex hosts add mac-mini <mac-node>.<tailnet>.ts.net
   rex hosts check            # mac-mini  reachable
   rex -S mac-mini ls         # your sessions
   ```

4. **The plugin.** Copy this folder in as `~/.hermes/plugins/rex/`, e.g. from the Mac:

   ```sh
   rsync -a --delete ~/dev/dotfiles/configs/hermes/plugins/rex/ <container>:.hermes/plugins/rex/
   ```

   Then, in the container:

   ```sh
   hermes plugins doctor ~/.hermes/plugins/rex --ci
   hermes plugins enable rex
   hermes config set plugins.entries.rex.settings.default_host mac-mini
   hermes config set plugins.entries.rex.settings.default_cwd '~/dev'
   hermes gateway restart
   ```

   If you saved a per-platform tool selection with `hermes tools`, check that the
   `rex` toolset is on for WhatsApp and Discord.

5. **Try it** from WhatsApp: "what are my Claude sessions on the mac mini doing?",
   "start Claude in ~/dev/dotfiles and have it fix the failing test", "what is the
   homeassistant one asking?", "tell it yes".

If the tools don't appear, `rex` isn't on the gateway's PATH (each tool's check
looks for it; set `rex_path`), or see `HERMES_PLUGINS_DEBUG=1 hermes plugins list`.

## Tests

```sh
bash configs/hermes/rex_plugin_test.sh     # from the dotfiles root; no Rex or Hermes needed
```
