# gamescope-tty-portal

One-shot installer and user-level configuration for cross-TTY Gamescope screensharing (video and audio) without a desktop environment.

Built for lightweight Linux gaming setups where you run [`smtty`](https://github.com/dillacorn/smtty) (Steam Big Picture in Gamescope) on **TTY1** and a Discord TUI client like [`concord`](https://github.com/chojs23/concord) (or any other XDG ScreenCast portal client) on **TTY2** with zero desktop environment and no tmux workaround.

## Why this exists

Valve's [`xdg-desktop-portal-gamescope`](https://gitlab.steamos.cloud/holo/xdg-desktop-portal-gamescope) expects SteamOS's `start-gamescope-session` script:

1. It installs `gamescope.portal` into `/usr/share/xdg-desktop-portal/gamescope-portals/` instead of `/usr/share/xdg-desktop-portal/portals/`, so `xdg-desktop-portal` does not discover it on non-SteamOS systems.
2. When `XDG_DESKTOP_PORTAL_DIR` is set, `xdg-desktop-portal` looks for `portals.conf` inside `$XDG_DESKTOP_PORTAL_DIR` rather than `~/.config/xdg-desktop-portal/`.

Because all TTYs for your user share the same systemd user session, D-Bus session bus and `/run/user/$UID/gamescope-0` Wayland socket, wiring up `XDG_DESKTOP_PORTAL_DIR` and `portals.conf` via user systemd drop-ins makes Gamescope ScreenCast and Screenshot work seamlessly across TTYs.

## Quick install

```bash
git clone https://github.com/wundervrc/gamescope-tty-portal.git
cd gamescope-tty-portal
./install.sh
```

What `./install.sh` does:
- Fetches a pinned, tested commit (`c99b9f7a6357e4753391c13933ef8bbfc3a9b7bb`) of `xdg-desktop-portal-gamescope` from the `evlaV` GitHub mirror (`https://github.com/evlaV/xdg-desktop-portal-gamescope.git`, mirroring `gitlab.steamos.cloud/holo/xdg-desktop-portal-gamescope`), compiles it inside `$XDG_CACHE_HOME` (on disk, not `/tmp` tmpfs) and installs it into `/usr` (prompting for `sudo`) if it is not already installed. Temporary build files are cleaned up automatically.
- Creates `~/.local/share/xdg-desktop-portal-gamescope/` with a symlink to `gamescope.portal` and a `portals.conf` binding `default`, `Access`, `ScreenCast` and `Screenshot` to `gamescope`.
- Adds systemd user drop-ins for `xdg-desktop-portal.service` and `xdg-desktop-portal-gamescope.service` (persists across reboots).
- Installs `gscast` to `~/.local/bin/gscast` for listing and switching between multiple Gamescope sessions.
- Reloads and restarts the user portal services and verifies `org.freedesktop.portal.ScreenCast` on D-Bus.

> **Note for desktop environment users:** This script is intended for headless TTY-only setups (no DE). Because `XDG_DESKTOP_PORTAL_DIR` applies to your entire systemd user session, it hides other desktop portals (GTK, KDE, Hyprland, etc.) until you run `./install.sh --uninstall`. Installing `xdg-desktop-portal-gamescope` directly into `/usr` also writes files outside your distro's package manager; pass `--configure-only` if you installed it via a distro/AUR package.

### Options

```text
./install.sh --configure-only   Skip building; only write user portal config and systemd drop-ins
./install.sh --force-build      Rebuild and reinstall xdg-desktop-portal-gamescope
./install.sh --prefix DIR       Install prefix for meson (default: /usr)
./install.sh --ref REF          Git commit, tag or branch to build (default: c99b9f7a6357e4753391c13933ef8bbfc3a9b7bb)
./install.sh --uninstall        Remove user portal config, gscast and systemd drop-ins created by this script
```

## Switching between multiple Gamescope sessions (`gscast`)

If you run more than one Gamescope instance across TTYs (for example `smtty` on TTY1 and `helium-browser` on TTY3), `xdg-desktop-portal-gamescope` streams `gamescope-0` by default. Use `gscast` to pick which session is shared:

```bash
gscast                 # interactive picker (lists live sessions and ignores stale sockets)
gscast list            # show active Gamescope sessions and current portal target
gscast 2               # switch by list number (then start or restart stream in Concord)
gscast gamescope-1     # switch by socket name
gscast --live 2        # experimental: also try hot-swapping an active PipeWire video link live
```

## Requirements

- **Runtime:** `bash` 4+, `gamescope`, `pipewire`, `wireplumber`, `xdg-desktop-portal`, `systemd` user session
- **Optional (`gscast --live`):** `python3`, `pw-dump` and `pw-link`
- **Build (only when compiling `xdg-desktop-portal-gamescope`):** `git`, `meson`, `ninja`, `rust`/`cargo`, `pkg-config`, `dbus` and `systemd` dev headers

## Usage tips

- Launch `smtty` (or standalone `gamescope`) on **TTY1**, switch to **TTY2** (`Ctrl+Alt+F2`) and start screensharing in Concord (or any other portal client).
- You do not need to launch a game first; Steam Big Picture inside Gamescope is already exposed as a PipeWire `Video/Source`.
- Some clients wait only a few seconds for the first video frame after starting a stream (for example, Concord has a 5-second startup timeout).
- **Mouse look stops after switching TTYs:** In some Proton/Unity games, switching from TTY1 to TTY2 and back can drop relative mouse input while menus and clicks still work (same Gamescope raw-input re-grab quirk as [ValveSoftware/gamescope#2042](https://github.com/ValveSoftware/gamescope/issues/2042)). **Workaround:** open and close the Steam overlay (`Shift+Tab`) while jiggling the mouse to re-acquire raw mouse look. You can also test `PROTON_ENABLE_WAYLAND=1 %command%` in a game's Steam launch options.

## License

[MIT](LICENSE)
