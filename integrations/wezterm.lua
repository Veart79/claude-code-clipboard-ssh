local wezterm = require 'wezterm'
local act = wezterm.action

local config = wezterm.config_builder()

-- Your usual settings (font, theme, etc.) can live here too, e.g.:
-- config.font_size = 12
-- config.color_scheme = 'Tokyo Night'

-- Fast LOCAL clipboard check (no network, sub-millisecond) — safe to run
-- synchronously.
local function clipboard_has_image()
  local ok, stdout
  if os.getenv 'WAYLAND_DISPLAY' then
    ok, stdout = wezterm.run_child_process { 'wl-paste', '--list-types' }
  else
    ok, stdout = wezterm.run_child_process { 'xclip', '-selection', 'clipboard', '-t', 'TARGETS', '-o' }
  end
  return ok and stdout ~= nil and stdout:find 'image/' ~= nil
end

config.keys = {
  {
    key = 'v',
    mods = 'CTRL|SHIFT',   -- adjust to whatever combo you use for paste
    action = wezterm.action_callback(function(window, pane)
      if clipboard_has_image() then
        -- The network part (ssh/scp) MUST run in the background — never
        -- call it synchronously from a key binding. wezterm.run_child_process
        -- blocks WezTerm's UI thread until the child exits, and scp over a
        -- real network is easily slow enough to cause dropped/queued
        -- keystrokes and confusing delayed pastes.
        wezterm.background_child_process {
          '/opt/scripts/remote-paste.sh',
          tostring(pane:pane_id()),
        }
      else
        -- Plain text in the clipboard — just paste normally, don't touch
        -- the script at all.
        window:perform_action(act.PasteFrom 'Clipboard', pane)
      end
    end),
  },
}

return config
