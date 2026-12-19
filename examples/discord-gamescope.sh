#!/usr/bin/env bash
# Example: run the official Discord client inside its own Gamescope on a TTY so
# its screenshare goes through xdg-desktop-portal-gamescope (and therefore
# follows whatever session `gscast` is targeting).
#
# Discord decides between X11 capture and the PipeWire ScreenCast portal by
# looking at XDG_SESSION_TYPE / WAYLAND_DISPLAY. Inside Gamescope those say
# X11, so Discord would only capture its own isolated Xwayland display. We set
# them to Wayland for Discord while keeping its UI on XWayland
# (--ozone-platform=x11).
#
# Override any of these when launching, e.g.:
#   GS_WIDTH=2560 GS_HEIGHT=1440 GS_REFRESH=144 GS_OUTPUT=DP-1 ./discord-gamescope.sh
# License: MIT

set -euo pipefail

GS_WIDTH="${GS_WIDTH:-1920}"
GS_HEIGHT="${GS_HEIGHT:-1080}"
GS_REFRESH="${GS_REFRESH:-60}"
GS_OUTPUT="${GS_OUTPUT:-}"          # e.g. eDP-1, DP-1, HDMI-A-1 (empty = let gamescope pick)
DISCORD_CMD="${DISCORD_CMD:-}"      # e.g. "discord-canary"; auto-detected if empty

for v in GS_WIDTH GS_HEIGHT GS_REFRESH; do
  [[ "${!v}" =~ ^[0-9]+$ ]] || { printf '[error] %s must be a number (got "%s")\n' "$v" "${!v}" >&2; exit 1; }
done

gs_args=(-f -W "$GS_WIDTH" -H "$GS_HEIGHT" -w "$GS_WIDTH" -h "$GS_HEIGHT" -r "$GS_REFRESH")
[[ -n "$GS_OUTPUT" ]] && gs_args+=(-O "$GS_OUTPUT")

if [[ -z "$DISCORD_CMD" ]]; then
  if command -v discord >/dev/null 2>&1; then
    DISCORD_CMD="discord"
  elif command -v flatpak >/dev/null 2>&1 && flatpak info com.discordapp.Discord >/dev/null 2>&1; then
    DISCORD_CMD="flatpak"
  else
    printf '[error] Discord not found (no `discord` in PATH and no com.discordapp.Discord flatpak). Set DISCORD_CMD.\n' >&2
    exit 1
  fi
fi

export GS_WIDTH GS_HEIGHT DISCORD_CMD

if [[ "$DISCORD_CMD" == "flatpak" ]]; then
  # Flatpak needs the variables passed into the sandbox explicitly.
  exec gamescope "${gs_args[@]}" -- sh -c '
    wl="${GAMESCOPE_WAYLAND_DISPLAY:-gamescope-0}"
    exec flatpak run --env=XDG_SESSION_TYPE=wayland --env=WAYLAND_DISPLAY="$wl" \
      com.discordapp.Discord --ozone-platform=x11 --window-size="$GS_WIDTH,$GS_HEIGHT" "$@"
  ' _ "$@"
fi

exec gamescope "${gs_args[@]}" -- sh -c '
  XDG_SESSION_TYPE=wayland WAYLAND_DISPLAY="${GAMESCOPE_WAYLAND_DISPLAY:-gamescope-0}" \
    exec $DISCORD_CMD --ozone-platform=x11 --window-size="$GS_WIDTH,$GS_HEIGHT" "$@"
' _ "$@"
