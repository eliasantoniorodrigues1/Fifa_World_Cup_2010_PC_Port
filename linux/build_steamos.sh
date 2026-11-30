#!/usr/bin/env bash
# SteamOS (or any Linux with podman): builds the port inside an Ubuntu 24.04
# container with rootless podman, so nothing is installed on the read-only
# system. Takes the same options as build_linux.sh:
#
#   linux/build_steamos.sh --iso "/path/to/2010 World Cup.iso"
#
# Needs about 11 GB free (SDK, build cache, extracted game, container image).
# The game is installed to --prefix (default ~/Games/fifa-world-cup-2010) and
# runs on the host; the container is only used to compile.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
IMAGE="localhost/fwc10-linux-builder:ubuntu24.04"
ISO=""
GAME_DATA=""
PREFIX="${HOME}/Games/fifa-world-cup-2010"
WORK="${XDG_CACHE_HOME:-${HOME}/.cache}/fwc10-linux"
PASS=()
DESKTOP_ENTRY=1

while [ $# -gt 0 ]; do
  case "$1" in
    --iso)              ISO="$(readlink -f "${2:?}")"; shift 2 ;;
    --game-data)        GAME_DATA="$(readlink -f "${2:?}")"; shift 2 ;;
    --prefix)           PREFIX="${2:?}"; shift 2 ;;
    --work)             WORK="${2:?}"; shift 2 ;;
    --jobs)             PASS+=(--jobs "${2:?}"); shift 2 ;;
    --no-desktop-entry) DESKTOP_ENTRY=0; shift ;;
    -h|--help)          sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)                  echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done
[ -n "$ISO" ] || [ -n "$GAME_DATA" ] || { echo "Give --iso or --game-data." >&2; exit 1; }
command -v podman >/dev/null || { echo "podman is required (SteamOS 3.5+ includes it)." >&2; exit 1; }

mkdir -p "$PREFIX" "$WORK"
PREFIX="$(cd "$PREFIX" && pwd)"
WORK="$(cd "$WORK" && pwd)"

if ! podman image exists "$IMAGE" ||
   [ "$REPO_ROOT/linux/Containerfile" -nt "$WORK/.container-built" ]; then
  echo "==> Building the container image (first run downloads about 1 GB)"
  podman build -t "$IMAGE" -f "$REPO_ROOT/linux/Containerfile" "$REPO_ROOT/linux"
  touch "$WORK/.container-built"
fi

# Same absolute paths inside and outside, so the manifest, symlinks and the
# installed files are valid on the host.
MOUNTS=(-v "$REPO_ROOT:$REPO_ROOT:ro" -v "$PREFIX:$PREFIX" -v "$WORK:$WORK")
ARGS=(--prefix "$PREFIX" --work "$WORK" --no-desktop-entry "${PASS[@]}")
if [ -n "$ISO" ]; then
  MOUNTS+=(-v "$(dirname "$ISO"):$(dirname "$ISO"):ro")
  ARGS+=(--iso "$ISO")
else
  MOUNTS+=(-v "$GAME_DATA:$GAME_DATA")
  ARGS+=(--game-data "$GAME_DATA")
fi

podman run --rm --userns=keep-id --security-opt label=disable \
  -e HOME="$WORK/.home" -e XDG_CACHE_HOME="$WORK/.home/.cache" \
  "${MOUNTS[@]}" "$IMAGE" \
  bash "$REPO_ROOT/linux/build_linux.sh" "${ARGS[@]}"

if [ "$DESKTOP_ENTRY" = 1 ]; then
  apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$apps"
  cat > "$apps/fifa-world-cup-2010.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=2010 FIFA World Cup South Africa
Comment=Native Linux port by earlog (built from your own ISO)
Exec="$PREFIX/run.sh"
Path=$PREFIX
Icon=$([ -f "$PREFIX/art/icon.png" ] && echo "$PREFIX/art/icon.png" || echo applications-games)
Terminal=false
Categories=Game;
EOF
  echo "Menu entry: $apps/fifa-world-cup-2010.desktop"
  # Steam lives on the host, outside the build container.
  if [ -d "$PREFIX/art" ]; then
    python3 "$REPO_ROOT/linux/steam_artwork.py" "$PREFIX"
  fi
fi
