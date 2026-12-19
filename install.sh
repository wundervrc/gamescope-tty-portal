#!/usr/bin/env bash
# gamescope-tty-portal: one-shot installer and configurator for cross-TTY
# Gamescope screensharing via xdg-desktop-portal-gamescope.
# License: MIT

set -euo pipefail
umask 022

readonly REPO_URL="https://github.com/evlaV/xdg-desktop-portal-gamescope.git"
readonly DEFAULT_PREFIX="/usr"
readonly DEFAULT_REF="c99b9f7a6357e4753391c13933ef8bbfc3a9b7bb"

PREFIX="$DEFAULT_PREFIX"
REF="$DEFAULT_REF"
REF_SET=0
CONFIGURE_ONLY=0
FORCE_BUILD=0
UNINSTALL=0
BUILD_DIR=""

info()  { printf '[info] %s\n' "$*"; }
warn()  { printf '[warn] %s\n' "$*" >&2; }
error() { printf '[error] %s\n' "$*" >&2; }
die()   { error "$*"; exit 1; }

usage() {
  cat <<EOF
Usage: install.sh [OPTIONS]

Build/install xdg-desktop-portal-gamescope (if not already installed) and
configure user-level systemd drop-ins so xdg-desktop-portal exposes Gamescope
ScreenCast and Screenshot across TTYs without a desktop environment.

Options:
  --configure-only   Skip cloning/building xdg-desktop-portal-gamescope;
                     only write user portal config and systemd drop-ins.
  --force-build      Rebuild and reinstall xdg-desktop-portal-gamescope even
                     if it is already installed.
  --prefix DIR       Install prefix for meson (default: $DEFAULT_PREFIX).
  --ref REF          Git commit, tag or branch to build (default: $DEFAULT_REF).
  --uninstall        Remove user portal config and systemd drop-ins created
                     by this script (does not uninstall system binaries).
  -h, --help         Show this help message.
EOF
}

cleanup() {
  if [[ -n "$BUILD_DIR" && -d "$BUILD_DIR" ]]; then
    rm -rf -- "$BUILD_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

validate_prefix() {
  local p="$1"
  if [[ -z "$p" || "$p" != /* || "$p" =~ [[:space:][:cntrl:]] ]]; then
    die "Invalid --prefix '$p': must be an absolute path with no whitespace or control characters."
  fi
  if [[ "$p" =~ (^|/)\.\.(/|$) ]]; then
    die "Invalid --prefix '$p': path traversal ('..') is not allowed."
  fi
  # Strip trailing slashes unless prefix is root "/"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  PREFIX="$p"
}

validate_ref() {
  local r="$1"
  if [[ -z "$r" || ! "$r" =~ ^[A-Za-z0-9._/-]+$ || "$r" == -* || "$r" == *".."* ]]; then
    die "Invalid --ref '$r': contains disallowed characters."
  fi
}

parse_args() {
  while (($# > 0)); do
    case "$1" in
      --configure-only)
        CONFIGURE_ONLY=1
        ;;
      --force-build)
        FORCE_BUILD=1
        ;;
      --prefix)
        (($# >= 2)) || die "--prefix requires a directory argument."
        shift
        validate_prefix "$1"
        ;;
      --ref)
        (($# >= 2)) || die "--ref requires a git ref argument."
        shift
        REF="$1"
        REF_SET=1
        validate_ref "$REF"
        ;;
      --uninstall)
        UNINSTALL=1
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "Unknown option: $1 (use --help for usage)"
        ;;
    esac
    shift
  done

  if ((CONFIGURE_ONLY && FORCE_BUILD)); then
    die "--configure-only and --force-build cannot be used together."
  fi
  if ((UNINSTALL && (CONFIGURE_ONLY || FORCE_BUILD || REF_SET))); then
    die "--uninstall cannot be combined with --configure-only, --force-build or --ref."
  fi
}

ensure_not_root() {
  if ((EUID == 0)); then
    die "Do not run this script as root. Run it as your regular user; sudo will be invoked only for 'meson install' if needed."
  fi
  if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
    die "HOME is unset or does not exist."
  fi
}

# Validate an XDG base directory per XDG Base Directory spec (ignore relative paths).
safe_xdg_dir() {
  local val="${1:-}"
  local fallback="$2"
  if [[ -z "$val" || "$val" != /* ]]; then
    printf '%s' "$fallback"
    return 0
  fi
  if [[ "$val" =~ [[:cntrl:]] || "$val" == *'"'* || "$val" == *\\* ]]; then
    die "XDG directory contains unsupported characters (control chars, quotes or backslashes): $val"
  fi
  while [[ "$val" != "/" && "$val" == */ ]]; do
    val="${val%/}"
  done
  printf '%s' "$val"
}

user_portal_dir() {
  local data_home
  data_home="$(safe_xdg_dir "${XDG_DATA_HOME:-}" "$HOME/.local/share")"
  printf '%s/xdg-desktop-portal-gamescope' "$data_home"
}

user_systemd_dir() {
  local cfg=""
  if command -v systemd-path >/dev/null 2>&1; then
    cfg="$(systemd-path user-configuration 2>/dev/null || true)"
  fi
  if [[ -z "$cfg" || "$cfg" != /* ]]; then
    cfg="$HOME/.config"
  fi
  printf '%s/systemd/user' "$cfg"
}

portal_installed() {
  local base="$PREFIX"
  [[ "$base" == "/" ]] && base=""
  local portal_file="$base/share/xdg-desktop-portal/gamescope-portals/gamescope.portal"
  [[ -f "$portal_file" ]] || return 1
  [[ -x "$base/libexec/xdg-desktop-portal-gamescope" || -x "$base/lib/xdg-desktop-portal-gamescope" ]]
}

check_build_deps() {
  local missing=()
  local cmd
  for cmd in git meson ninja cargo rustc pkg-config; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ((${#missing[@]} > 0)); then
    die "Missing build dependencies: ${missing[*]}"
  fi
  if ! pkg-config --exists dbus-1 systemd; then
    die "Missing pkg-config development files for dbus-1 or systemd."
  fi
}

check_runtime_deps() {
  if ! command -v gamescope >/dev/null 2>&1; then
    warn "gamescope was not found in PATH. Install gamescope before streaming."
  fi
  if ! command -v pipewire >/dev/null 2>&1; then
    warn "pipewire was not found in PATH. Install pipewire for video and audio."
  fi
  if ! command -v wireplumber >/dev/null 2>&1; then
    warn "wireplumber was not found in PATH. Install wireplumber for PipeWire session management."
  fi
  if [[ ! -x /usr/lib/xdg-desktop-portal && ! -x /usr/libexec/xdg-desktop-portal ]]; then
    warn "xdg-desktop-portal binary was not found in /usr/lib or /usr/libexec. Install xdg-desktop-portal."
  fi
}

build_and_install_portal() {
  check_build_deps

  local cache_root
  cache_root="$(safe_xdg_dir "${XDG_CACHE_HOME:-}" "$HOME/.cache")"
  mkdir -p -- "$cache_root"
  BUILD_DIR="$(mktemp -d -- "$cache_root/gamescope-tty-portal.XXXXXX")"

  info "Fetching xdg-desktop-portal-gamescope ($REF) into $BUILD_DIR..."
  git init --quiet -- "$BUILD_DIR/src"
  if git -C "$BUILD_DIR/src" fetch --depth 1 -- "$REPO_URL" "$REF" 2>/dev/null; then
    git -C "$BUILD_DIR/src" checkout --quiet --detach FETCH_HEAD
  else
    git -C "$BUILD_DIR/src" fetch -- "$REPO_URL"
    git -C "$BUILD_DIR/src" checkout --quiet --detach "$REF"
  fi

  info "Configuring and compiling xdg-desktop-portal-gamescope..."
  meson setup --prefix "$PREFIX" -- "$BUILD_DIR/build" "$BUILD_DIR/src"
  meson compile -C "$BUILD_DIR/build"

  info "Installing xdg-desktop-portal-gamescope into $PREFIX..."
  if [[ -w "$PREFIX" ]]; then
    meson install -C "$BUILD_DIR/build" --no-rebuild
  else
    local meson_path
    meson_path="$(command -v meson)"
    if [[ "$meson_path" != /usr/bin/* && "$meson_path" != /bin/* ]]; then
      warn "meson is at $meson_path; sudo may use a different system meson from secure_path."
    fi
    command -v sudo >/dev/null 2>&1 || die "sudo is required to install into $PREFIX."
    sudo meson install -C "$BUILD_DIR/build" --no-rebuild
  fi
}

write_file_atomic() {
  local target="$1"
  local mode="$2"
  local dir tmp
  dir="$(dirname -- "$target")"
  mkdir -p -- "$dir"
  tmp="$(mktemp -- "$dir/.tmp.XXXXXX")"
  if ! { cat > "$tmp" && chmod "$mode" -- "$tmp" && mv -f -- "$tmp" "$target"; }; then
    rm -f -- "$tmp"
    die "Failed to write $target"
  fi
}

configure_user_portal() {
  local base="$PREFIX"
  [[ "$base" == "/" ]] && base=""
  local portal_src="$base/share/xdg-desktop-portal/gamescope-portals/gamescope.portal"
  [[ -f "$portal_src" ]] || die "Expected $portal_src to exist. Run without --configure-only or check --prefix."

  local udir sdir
  udir="$(user_portal_dir)"
  sdir="$(user_systemd_dir)"

  mkdir -p -- "$udir"
  ln -sfn -- "$portal_src" "$udir/gamescope.portal"

  write_file_atomic "$udir/portals.conf" 0644 <<'EOF'
[preferred]
default=gamescope
org.freedesktop.impl.portal.Access=gamescope
org.freedesktop.impl.portal.ScreenCast=gamescope
org.freedesktop.impl.portal.Screenshot=gamescope
EOF

  # Use %h in systemd drop-in when using default XDG_DATA_HOME; escape '%' if custom.
  local dropin_portal_dir
  if [[ -z "${XDG_DATA_HOME:-}" || "${XDG_DATA_HOME}" != /* ]]; then
    dropin_portal_dir="%h/.local/share/xdg-desktop-portal-gamescope"
  else
    dropin_portal_dir="${udir//%/%%}"
  fi

  write_file_atomic "$sdir/xdg-desktop-portal.service.d/gamescope.conf" 0644 <<EOF
[Service]
Environment="XDG_DESKTOP_PORTAL_DIR=$dropin_portal_dir"
Environment="XDG_CURRENT_DESKTOP=gamescope"
EOF

  write_file_atomic "$sdir/xdg-desktop-portal-gamescope.service.d/gamescope.conf" 0644 <<'EOF'
[Service]
Environment="XDG_CURRENT_DESKTOP=gamescope"
EOF

  info "Wrote user portal config to $udir"
  info "Wrote systemd user drop-ins under $sdir"

  local script_dir
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -f "$script_dir/gscast" ]]; then
    mkdir -p -- "$HOME/.local/bin"
    install -m 0755 -- "$script_dir/gscast" "$HOME/.local/bin/gscast"
    info "Installed multi-Gamescope switcher to $HOME/.local/bin/gscast"
    case ":${PATH:-}:" in
      *":$HOME/.local/bin:"*) ;;
      *) warn "$HOME/.local/bin is not in your PATH; add it to run 'gscast' directly." ;;
    esac
  fi
}

setup_user_bus_env() {
  local uid
  uid="$(id -u)"
  if [[ -z "${XDG_RUNTIME_DIR:-}" && -d "/run/user/$uid" ]]; then
    export XDG_RUNTIME_DIR="/run/user/$uid"
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "/run/user/$uid/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus"
  fi
}

reload_and_verify() {
  setup_user_bus_env

  if ! command -v systemctl >/dev/null 2>&1; then
    warn "systemctl not found; reload your user portal services manually."
    return 0
  fi

  local reload_err=""
  if ! reload_err="$(systemctl --user daemon-reload 2>&1)"; then
    warn "Could not reload systemd user instance: ${reload_err:-no active user session}"
    warn "After logging in, run: systemctl --user daemon-reload && systemctl --user restart xdg-desktop-portal.service"
    return 0
  fi

  info "Restarting xdg-desktop-portal user services..."
  if ! systemctl --user restart xdg-desktop-portal.service; then
    warn "Failed to restart xdg-desktop-portal.service. Check: journalctl --user -u xdg-desktop-portal.service"
    return 0
  fi
  systemctl --user restart xdg-desktop-portal-gamescope.service 2>/dev/null || true

  if command -v busctl >/dev/null 2>&1; then
    local introspect=""
    introspect="$(busctl --user introspect org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop 2>/dev/null || true)"
    if printf '%s\n' "$introspect" | grep -q '^org\.freedesktop\.portal\.ScreenCast[[:space:]]'; then
      info "Verified: org.freedesktop.portal.ScreenCast is active on D-Bus."
    else
      warn "org.freedesktop.portal.ScreenCast was not detected on D-Bus. Check: journalctl --user -u xdg-desktop-portal.service"
    fi
  fi
}

do_uninstall() {
  local udir sdir
  udir="$(user_portal_dir)"
  sdir="$(user_systemd_dir)"

  info "Removing user portal config, switcher and systemd drop-ins..."
  rm -f -- \
    "$udir/gamescope.portal" \
    "$udir/portals.conf" \
    "$sdir/xdg-desktop-portal.service.d/gamescope.conf" \
    "$sdir/xdg-desktop-portal-gamescope.service.d/gamescope.conf"

  if [[ -f "$HOME/.local/bin/gscast" ]] && grep -q 'xdg-desktop-portal-gamescope' "$HOME/.local/bin/gscast" 2>/dev/null; then
    rm -f -- "$HOME/.local/bin/gscast"
  fi

  setup_user_bus_env
  local rt_dropin="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/systemd/user/xdg-desktop-portal-gamescope.service.d/target.conf"
  rm -f -- "$rt_dropin"

  rmdir --ignore-fail-on-non-empty -- \
    "$udir" \
    "$sdir/xdg-desktop-portal.service.d" \
    "$sdir/xdg-desktop-portal-gamescope.service.d" \
    "$(dirname -- "$rt_dropin")" 2>/dev/null || true

  if command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload >/dev/null 2>&1; then
    systemctl --user unset-environment GAMESCOPE_WAYLAND_DISPLAY 2>/dev/null || true
    systemctl --user restart xdg-desktop-portal.service 2>/dev/null || true
  fi

  info "Uninstall complete. (System binaries under $PREFIX were left untouched.)"
}

main() {
  parse_args "$@"
  ensure_not_root

  if ((UNINSTALL)); then
    do_uninstall
    exit 0
  fi

  check_runtime_deps

  if ((CONFIGURE_ONLY)); then
    info "Skipping build (--configure-only)."
  elif ((FORCE_BUILD)) || ! portal_installed; then
    build_and_install_portal
  else
    info "xdg-desktop-portal-gamescope is already installed under $PREFIX (use --force-build to rebuild)."
  fi

  configure_user_portal
  reload_and_verify

  info "Done! Start smtty (or gamescope) on TTY1 and share from Discord, Concord or any portal client on TTY2."
}

main "$@"
