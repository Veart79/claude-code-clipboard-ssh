#!/bin/bash
#
# Grabs an image from the local clipboard, uploads it to a remote host over
# SSH, and makes the resulting path available where Claude Code (running on
# that remote host) can pick it up — working around the fact that Claude
# Code's native Ctrl+V image paste reads the clipboard of whichever machine
# it is actually running on, which is useless when that machine is a
# headless SSH target. See README.md for the full explanation.

# --- SETTINGS ---
REMOTE_USER="user"
REMOTE_HOST="your-server-host-or-ip"
REMOTE_DIR="/tmp/claude-clip-${REMOTE_USER}"      # dedicated dir, not /tmp directly (see README: permissions)
LOCAL_TMP_DIR="${XDG_RUNTIME_DIR:-/tmp}/claude-clip"
CTRL_PATH="${XDG_RUNTIME_DIR:-/tmp}/ssh-cm-%r@%h:%p"

# If launched from WezTerm (see integrations/wezterm.lua), the pane id is
# passed as the first argument, so the result can be sent straight back to
# that pane via `wezterm cli send-text` instead of blocking WezTerm's UI
# thread while waiting for scp to finish.
PANE_ID="${1:-}"

mkdir -p "$LOCAL_TMP_DIR"
notify() { notify-send "Clipboard -> SSH" "$1" -u "${2:-normal}"; }

# Clean up anything older than a week so these directories don't grow forever.
find "$LOCAL_TMP_DIR" -type f -mtime +7 -delete 2>/dev/null

# --- detect the session type and figure out what image mime type (if any)
#     is actually sitting in the clipboard right now ---
if [ "$XDG_SESSION_TYPE" = "wayland" ] && command -v wl-paste >/dev/null 2>&1; then
    MIME=$(wl-paste --list-types 2>/dev/null | grep -m1 '^image/')
    READ_CLIP() { wl-paste --type "$MIME"; }
    WRITE_CLIP() { wl-copy; }
elif command -v xclip >/dev/null 2>&1; then
    MIME=$(xclip -selection clipboard -t TARGETS -o 2>/dev/null | grep -m1 '^image/')
    READ_CLIP() { xclip -selection clipboard -t "$MIME" -o; }
    WRITE_CLIP() { xclip -selection clipboard; }
else
    notify "Neither wl-paste nor xclip found" critical
    exit 1
fi

# Fallback: file managers (Nautilus etc.) put a text/uri-list in the
# clipboard when you "copy" an image file, not raw image/* bytes.
if [ -z "$MIME" ]; then
    URI_LIST_CMD=""
    if [ "$XDG_SESSION_TYPE" = "wayland" ]; then
        URI_LIST_CMD="wl-paste --type text/uri-list"
    else
        URI_LIST_CMD="xclip -selection clipboard -t text/uri-list -o"
    fi
    SRC_FILE=$($URI_LIST_CMD 2>/dev/null | head -1 | sed 's#^file://##' | tr -d '\r\n')
    if [ -n "$SRC_FILE" ] && [ -f "$SRC_FILE" ]; then
        LOCAL_FILE="$SRC_FILE"
    else
        notify "No image in the clipboard" critical
        exit 1
    fi
else
    EXT="${MIME#image/}"
    [ "$EXT" = "jpeg" ] && EXT="jpg"
    TS=$(date +%Y%m%d-%H%M%S-%N)
    LOCAL_FILE="$LOCAL_TMP_DIR/clip-$TS.$EXT"
    READ_CLIP > "$LOCAL_FILE" 2>/dev/null
    if [ ! -s "$LOCAL_FILE" ]; then
        notify "Could not read the image from the clipboard" critical
        rm -f "$LOCAL_FILE"
        exit 1
    fi
fi

# --- reuse one SSH connection so every paste doesn't pay a full handshake ---
ssh -o ControlMaster=auto -o ControlPath="$CTRL_PATH" -o ControlPersist=10m \
    "${REMOTE_USER}@${REMOTE_HOST}" \
    "mkdir -p '$REMOTE_DIR' && chmod 700 '$REMOTE_DIR' && find '$REMOTE_DIR' -type f -mtime +7 -delete" || {
    notify "Could not connect to the server" critical
    exit 1
}

REMOTE_FILE="${REMOTE_DIR}/$(basename "$LOCAL_FILE")"
scp -q -o ControlPath="$CTRL_PATH" "$LOCAL_FILE" "${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_FILE}"
if [ $? -ne 0 ]; then
    notify "Failed to copy the file to the server" critical
    exit 1
fi

# Only remove the local file if it was our own clipboard dump, not the
# user's original file (the text/uri-list case above).
[[ "$LOCAL_FILE" == "$LOCAL_TMP_DIR"/* ]] && rm -f "$LOCAL_FILE"

echo -n "$REMOTE_FILE" | WRITE_CLIP
notify "Path copied: $REMOTE_FILE" low

if [ -n "$PANE_ID" ]; then
    # Called from WezTerm: type the path directly into that pane.
    printf '%s' "$REMOTE_FILE" | wezterm cli send-text --pane-id "$PANE_ID"
else
    # Run manually / from an OS-level hotkey: just print the path to stdout.
    printf '%s' "$REMOTE_FILE"
fi
