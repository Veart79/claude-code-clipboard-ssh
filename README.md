# claude-code-clipboard-ssh

Paste images into [Claude Code](https://github.com/anthropics/claude-code) when it's
running on a remote machine over SSH — a workaround for a limitation that
currently has no native fix.

## The problem

Claude Code's Ctrl+V image paste works by shelling out to a clipboard tool
(`xclip` / `wl-paste` on Linux, `pbpaste` on macOS) **on whatever machine the
`claude` process is actually running on**. If you SSH into a remote server
and run `claude` there, Ctrl+V tries to read the clipboard *of that remote
server* — which is usually a headless box with no X11/Wayland session and no
image in its "clipboard" at all. Nothing gets pasted.

This is a known, currently unresolved limitation:

- [#42712 — Support OSC 52/5522 clipboard for image paste over SSH](https://github.com/anthropics/claude-code/issues/42712) (closed, not planned)
- [#47519 — Support clipboard image paste over SSH sessions in the CLI](https://github.com/anthropics/claude-code/issues/47519) (closed, not planned)

The first issue is worth reading in full: someone built a shim that makes
`xclip` speak the newer OSC 52 / OSC 5522 terminal clipboard protocols (which
tunnel clipboard access through the terminal escape sequences instead of a
local clipboard daemon, so they work transparently over SSH). It works for
text, and it *can* work for images in terminals that support OSC 5522 (Kitty,
since v0.44.1) — but it hits a hard race condition: Claude Code spawns
`xclip` as a subprocess, and both that subprocess and Claude Code's own TUI
try to read the terminal's escape-sequence response from the same PTY at the
same time. Whichever one wins the race is random. The fix has to happen
inside Claude Code itself (reading the escape sequence in-process, no
subprocess), and that hasn't landed.

Practical upshot: **no terminal, however new, currently makes native Ctrl+V
image paste work reliably over SSH with Claude Code.** Upgrading your
terminal will not fix this by itself.

## The workaround

Claude Code *does* officially support attaching an image by referencing its
file path in the prompt (`"Analyze this image: /path/to/image.png"`) — and in
practice, if you paste a string that resolves to an existing image file, the
CLI recognizes it and loads the image inline instead of leaving it as plain
text.

So instead of fighting the clipboard, this script sidesteps it entirely:

1. Grab the image straight from your **local** clipboard (no SSH-side
   clipboard tooling needed — the remote host stays headless).
2. `scp` it to a directory on the remote host, with a unique
   timestamped filename (no collisions with previous pastes, no directory
   flooding old images with fresh ones).
3. Get the resulting remote path in front of you, ready to paste into the
   Claude Code prompt — either via your system clipboard (works with *any*
   terminal), or typed directly into the terminal pane for you (WezTerm /
   Kitty, one keypress, no manual paste step).

Claude Code then reads the path exactly like any other user-provided image
path and attaches it.

## Requirements

- `xclip` (X11) or `wl-clipboard` (Wayland) on the **client** machine only —
  the remote host needs nothing graphical.
- `notify-send` (`libnotify-bin`) for status notifications.
- Passwordless SSH to the remote host (a key loaded in `ssh-agent` — the
  script runs `ssh`/`scp` non-interactively and will hang or fail if a
  password/passphrase prompt has nowhere to go).

## Setup

1. Copy `remote-paste.sh` somewhere on the client machine, e.g.
   `/opt/scripts/remote-paste.sh`, and edit `REMOTE_USER` / `REMOTE_HOST` at
   the top.
   ```bash
   sudo mkdir -p /opt/scripts
   sudo cp remote-paste.sh /opt/scripts/remote-paste.sh
   sudo chown "$USER":"$USER" /opt/scripts/remote-paste.sh
   sudo chmod 755 /opt/scripts/remote-paste.sh
   ```
2. Confirm passwordless SSH works:
   ```bash
   ssh -o BatchMode=yes -o ConnectTimeout=5 REMOTE_USER@REMOTE_HOST echo ok
   ```
   If it asks for a password, run `ssh-copy-id` first and make sure your key
   is loaded in `ssh-agent` (`ssh-add -l`).
3. Test it manually: copy an image to your clipboard, then run
   `/opt/scripts/remote-paste.sh`. You should get a "path copied" desktop
   notification and the path should land in your clipboard.
4. Wire it into your terminal or window manager — see below.

### Option A — any terminal, via an OS-level hotkey

Bind a keyboard shortcut (e.g. GNOME Settings → Keyboard → Custom
Shortcuts — this works under both X11 and Wayland sessions, unlike X11-only
tools like `xbindkeys`) to run `/opt/scripts/remote-paste.sh` directly. The
script copies the resulting path into your system clipboard; paste it into
Claude Code with your terminal's normal paste shortcut.

This is the most portable option (works with GNOME Terminal, Konsole,
whatever), at the cost of an extra manual paste step.

### Option B — WezTerm, one keypress

See [`integrations/wezterm.lua`](integrations/wezterm.lua). Merge the
`config.keys` entry into your own `~/.config/wezterm/wezterm.lua` (or use the
file as-is if you don't have one yet), adjusting the path to
`remote-paste.sh` if needed.

Ctrl+Shift+V then does the right thing automatically: if there's an image in
the clipboard, it runs the script in the **background** (not blocking
WezTerm's UI — see the comment in the file for why that matters) and types
the resulting path straight into the pane once the upload finishes; if the
clipboard has plain text, it just pastes normally.

### Option C — Kitty, one keypress

See [`integrations/kitty.conf.snippet`](integrations/kitty.conf.snippet). Add
those lines to your `kitty.conf`. Uses Kitty's remote-control API
(`kitty @ send-text`) to type the result into the focused window — this has
worked for years and, unlike the native OSC 5522 image protocol, does not
depend on a recent Kitty version.

## Notes

- Files are written with a timestamp in the name
  (`clip-20260704-141943-961413182.png`), so re-reading an old path later in
  a conversation is always safe — it can never silently point at a different
  image than the one that was there when you pasted it.
- Both the local temp directory and the remote directory are auto-cleaned of
  files older than a week on every run.
- The remote directory is created with `chmod 700` — on a shared/multi-user
  server, other users can't read your pasted images.
- SSH connection reuse (`ControlMaster`/`ControlPersist`) is enabled so
  repeated pastes don't each pay a full SSH handshake.

## License

MIT — see [LICENSE](LICENSE).
