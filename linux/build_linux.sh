#!/usr/bin/env bash
# Builds and installs the native Linux (Vulkan) version of the 2010 FIFA World
# Cup PC port from your own legally obtained Xbox 360 ISO.
#
#   linux/build_linux.sh --iso "/path/to/2010 World Cup.iso"
#   linux/build_linux.sh --game-data /path/to/extracted-iso
#
# Options:
#   --iso FILE         Xbox 360 ISO to extract (needs ~6 GB free in --prefix)
#   --game-data DIR    already extracted ISO (contains default.xex)
#   --prefix DIR       install folder           (default: ~/Games/fifa-world-cup-2010)
#   --work DIR         build cache: SDK + build (default: ~/.cache/fwc10-linux)
#   --jobs N           parallel compile jobs    (default: CPU count - 1, max 8)
#   --no-desktop-entry do not create the application-menu entry
#
# Nothing from the game is downloaded or redistributed: the ISO is only read
# locally and the generated code stays on this machine. On SteamOS use
# linux/build_steamos.sh, which runs this script inside a container.

set -euo pipefail

REXGLUE_URL="https://github.com/rexglue/rexglue-sdk.git"
REXGLUE_COMMIT="c94f5ebdcb3c9d1a460ca48e04f9758448f8d518"
EXTRACT_XISO_URL="https://github.com/XboxDev/extract-xiso.git"
EXTRACT_XISO_COMMIT="3f5b62cfe68f000b0e3c8a30104973f3a297948e"

REPO_ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
ISO=""
GAME_DATA=""
PREFIX="${HOME}/Games/fifa-world-cup-2010"
WORK="${XDG_CACHE_HOME:-${HOME}/.cache}/fwc10-linux"
JOBS=""
DESKTOP_ENTRY=1

log()  { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\n\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

usage() { sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --iso)              ISO="${2:?--iso needs a file}"; shift 2 ;;
    --game-data)        GAME_DATA="${2:?--game-data needs a folder}"; shift 2 ;;
    --prefix)           PREFIX="${2:?--prefix needs a folder}"; shift 2 ;;
    --work)             WORK="${2:?--work needs a folder}"; shift 2 ;;
    --jobs)             JOBS="${2:?--jobs needs a number}"; shift 2 ;;
    --no-desktop-entry) DESKTOP_ENTRY=0; shift ;;
    -h|--help)          usage 0 ;;
    *)                  printf 'Unknown option: %s\n\n' "$1" >&2; usage 1 ;;
  esac
done

[ -n "$ISO" ] || [ -n "$GAME_DATA" ] || { printf 'Give --iso or --game-data.\n\n' >&2; usage 1; }
[ -z "$ISO" ] || [ -f "$ISO" ] || die "ISO not found: $ISO"
[ -z "$GAME_DATA" ] || [ -f "$GAME_DATA/default.xex" ] || die "default.xex not found in $GAME_DATA"

if [ -z "$JOBS" ]; then
  JOBS=$(( $(nproc) - 1 ))
  [ "$JOBS" -ge 1 ] || JOBS=1
  [ "$JOBS" -le 8 ] || JOBS=8
fi

mkdir -p "$PREFIX" "$WORK"
PREFIX="$(cd "$PREFIX" && pwd)"
WORK="$(cd "$WORK" && pwd)"
SDK="$WORK/rexglue-sdk"
PROJECT="$WORK/WorldCup2010Rex"
BUILD_DIR="$PROJECT/out/build/linux-amd64-release"
RUNTIME_DIR="$BUILD_DIR/runtime"

# ---------------------------------------------------------------------------
log "[1/7] Checking build tools"

pick_compiler() {
  local cc cxx major
  for cc in clang-20 clang-21 clang-22 clang; do
    command -v "$cc" >/dev/null || continue
    cxx="${cc/clang/clang++}"
    command -v "$cxx" >/dev/null || continue
    major=$("$cc" -dumpversion | cut -d. -f1)
    if [ "$major" -ge 20 ]; then CC_BIN="$cc"; CXX_BIN="$cxx"; return 0; fi
  done
  return 1
}

missing=()
pick_compiler || missing+=("clang 20 or newer (clang-20 / clang++-20)")
for tool in cmake ninja git python3 pkg-config; do
  command -v "$tool" >/dev/null || missing+=("$tool")
done
if command -v cmake >/dev/null; then
  cmake_version=$(cmake --version | head -1 | awk '{print $3}')
  [ "$(printf '%s\n3.25\n' "$cmake_version" | sort -V | head -1)" = "3.25" ] ||
    missing+=("cmake 3.25 or newer (found $cmake_version)")
fi
# SDL3 silently drops a backend whose headers are missing; these decide
# whether gamepads (udev), the window (Wayland/X11) and audio work at all.
if command -v pkg-config >/dev/null; then
  for pc in libudev wayland-client xkbcommon x11 x11-xcb libpulse libpipewire-0.3 alsa; do
    pkg-config --exists "$pc" || missing+=("development files for $pc")
  done
fi

if [ "${#missing[@]}" -gt 0 ]; then
  printf '\nMissing:\n' >&2
  printf '  - %s\n' "${missing[@]}" >&2
  cat >&2 <<'EOF'

Install them and run this script again, for example:

  Ubuntu 24.04 / Debian 13:
    sudo apt install clang-20 lld-20 cmake ninja-build git python3 pkg-config \
      libudev-dev libwayland-dev wayland-protocols libxkbcommon-dev libx11-dev \
      libx11-xcb-dev libxss-dev libgtk-3-dev libdecor-0-dev libvulkan-dev \
      libpulse-dev libpipewire-0.3-dev libasound2-dev
  Arch Linux:
    sudo pacman -S --needed clang lld cmake ninja git python pkgconf systemd-libs \
      wayland wayland-protocols libxkbcommon libx11 libxss gtk3 libdecor \
      vulkan-icd-loader libpulse pipewire alsa-lib
  Fedora:
    sudo dnf install clang lld cmake ninja-build git python3 pkgconf-pkg-config \
      systemd-devel wayland-devel wayland-protocols-devel libxkbcommon-devel \
      libX11-devel libXScrnSaver-devel gtk3-devel libdecor-devel \
      vulkan-loader-devel pulseaudio-libs-devel pipewire-devel alsa-lib-devel

SteamOS: use linux/build_steamos.sh instead (no system changes needed).
EOF
  exit 1
fi
info "compiler: $CC_BIN / $CXX_BIN ($("$CC_BIN" -dumpversion)), $JOBS jobs"
info "install:  $PREFIX"
info "cache:    $WORK"

# ---------------------------------------------------------------------------
log "[2/7] Preparing the game data"

if [ -n "$ISO" ]; then
  GAME_DATA="$PREFIX/GameData"
  if [ -f "$GAME_DATA/default.xex" ] && [ -f "$GAME_DATA/fifadllzf.xex" ]; then
    info "already extracted: $GAME_DATA"
  else
    XISO_SRC="$WORK/extract-xiso"
    XISO="$XISO_SRC/build/extract-xiso"
    if [ ! -x "$XISO" ]; then
      info "building extract-xiso"
      [ -d "$XISO_SRC/.git" ] || git clone -q "$EXTRACT_XISO_URL" "$XISO_SRC"
      git -C "$XISO_SRC" fetch -q origin "$EXTRACT_XISO_COMMIT" 2>/dev/null || true
      git -C "$XISO_SRC" checkout -q "$EXTRACT_XISO_COMMIT"
      cmake -S "$XISO_SRC" -B "$XISO_SRC/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER="$CC_BIN" >/dev/null
      cmake --build "$XISO_SRC/build" >/dev/null
    fi
    info "extracting $(basename "$ISO") (about 6 GB)"
    rm -rf "$GAME_DATA.partial"
    "$XISO" -d "$GAME_DATA.partial" "$ISO" >/dev/null
    [ -f "$GAME_DATA.partial/default.xex" ] || die "extraction did not produce default.xex"
    rm -rf "$GAME_DATA"
    mv "$GAME_DATA.partial" "$GAME_DATA"
  fi
fi
GAME_DATA="$(cd "$GAME_DATA" && pwd)"
for xex in default.xex fifadllzf.xex; do
  [ -f "$GAME_DATA/$xex" ] || die "$xex not found in $GAME_DATA"
done

# ---------------------------------------------------------------------------
log "[3/7] Preparing the ReXGlue SDK"

PATCHES=("$REPO_ROOT/patches/rexglue-v0.3-local.patch" "$REPO_ROOT/patches/rexglue-linux.patch")
patch_stamp="$(cat "${PATCHES[@]}" | sha256sum | cut -c1-16)"
if [ ! -f "$SDK/.fwc10-patched-$patch_stamp" ]; then
  if [ -d "$SDK/.git" ]; then
    info "resetting the SDK to $REXGLUE_COMMIT (patches changed)"
    git -C "$SDK" checkout -q -f "$REXGLUE_COMMIT"
    git -C "$SDK" clean -q -fd -e out/
  else
    info "cloning the SDK (about 2 GB with submodules)"
    git clone -q "$REXGLUE_URL" "$SDK"
    git -C "$SDK" checkout -q "$REXGLUE_COMMIT"
  fi
  # MoltenVK is macOS-only and large.
  git -C "$SDK" -c submodule.thirdparty/moltenvk.update=none \
    submodule update -q --init --recursive --jobs 8
  for patch in "${PATCHES[@]}"; do
    info "applying $(basename "$patch")"
    git -C "$SDK" apply --whitespace=nowarn "$patch"
  done
  rm -f "$SDK"/.fwc10-patched-*
  touch "$SDK/.fwc10-patched-$patch_stamp"
fi

CODEGEN="$SDK/out/linux-amd64/Release/rexglue"
if [ ! -x "$CODEGEN" ] || [ "$SDK/.fwc10-patched-$patch_stamp" -nt "$CODEGEN" ]; then
  info "building the code generator"
  (cd "$SDK" && cmake --preset linux-amd64 -DCMAKE_C_COMPILER="$CC_BIN" \
    -DCMAKE_CXX_COMPILER="$CXX_BIN" -DREXGLUE_BUILD_TESTS=OFF \
    -DREXGLUE_ENABLE_TRACY=OFF) > "$WORK/sdk-configure.log" 2>&1 ||
    die "SDK configure failed, see $WORK/sdk-configure.log"
  cmake --build "$SDK/out/build/linux-amd64" --config Release --target rexglue \
    --parallel "$JOBS" > "$WORK/sdk-build.log" 2>&1 ||
    die "SDK build failed, see $WORK/sdk-build.log"
fi
[ -x "$CODEGEN" ] || die "code generator not found: $CODEGEN"

# ---------------------------------------------------------------------------
log "[4/7] Generating code from the game (first run: about 5 minutes)"

mkdir -p "$PROJECT"
TEMPLATE="$REPO_ROOT/Installer/recomp-template"
for item in CMakeLists.txt CMakePresets.json config src; do
  rm -rf "${PROJECT:?}/$item"
  cp -r "$TEMPLATE/$item" "$PROJECT/"
done
cat > "$PROJECT/worldcup2010_manifest.toml" <<EOF
[project]
name = "worldcup2010"
sdk_version = "0.10.0"
game_root = "$GAME_DATA"

[entrypoint]
file_path = "$GAME_DATA/default.xex"
out_directory_path = "generated/default"
includes = ["config/default_overrides.toml"]

[[modules]]
guest_path = "game:\\\\fifadllzf.xex"
file_path = "$GAME_DATA/fifadllzf.xex"
out_directory_path = "generated/fifadllzf_xex"
includes = ["config/fifadllzf_overrides.toml"]
EOF

fingerprint="$(cat "$PROJECT/worldcup2010_manifest.toml" "$CODEGEN" "$GAME_DATA"/*.xex \
  "$PROJECT"/config/*.toml | sha256sum | cut -c1-32)"
if [ "$(cat "$PROJECT/codegen.fingerprint" 2>/dev/null)" != "$fingerprint" ] ||
   [ ! -f "$PROJECT/generated/default/sources.cmake" ] ||
   [ ! -f "$PROJECT/generated/fifadllzf_xex/sources.cmake" ]; then
  rm -rf "$PROJECT/generated" "$PROJECT/codegen.fingerprint"
  (cd "$PROJECT" && "$CODEGEN" --log-file "$WORK/codegen.log" codegen worldcup2010_manifest.toml \
    > "$WORK/codegen.out" 2>&1) || die "code generation failed, see $WORK/codegen.out"
  echo "$fingerprint" > "$PROJECT/codegen.fingerprint"
else
  info "game code is up to date"
fi

# ---------------------------------------------------------------------------
log "[5/7] Compiling the game (first run: 10-30 minutes)"

(cd "$PROJECT" && cmake --preset linux-amd64-release -DREXSDK_DIR="$SDK" \
  -DREXGLUE_USE_VULKAN=ON -DREXGLUE_BUILD_TESTS=OFF -DREXGLUE_ENABLE_TRACY=OFF \
  -DREXGLUE_OUTPUT_DIRECTORY="$RUNTIME_DIR" \
  -DCMAKE_C_COMPILER="$CC_BIN" -DCMAKE_CXX_COMPILER="$CXX_BIN" \
  -DCMAKE_C_FLAGS=-mssse3 -DCMAKE_CXX_FLAGS=-mssse3) > "$WORK/game-configure.log" 2>&1 ||
  die "game configure failed, see $WORK/game-configure.log"
(cd "$PROJECT" && cmake --build --preset linux-amd64-release --parallel "$JOBS") \
  > "$WORK/game-build.log" 2>&1 || die "game build failed, see $WORK/game-build.log"

EXE="$BUILD_DIR/FIFA World Cup 2010"
GAME_LIB="$BUILD_DIR/libworldcup2010_fifadllzf.so"
for file in "$EXE" "$GAME_LIB" "$RUNTIME_DIR/librexruntime.so" "$RUNTIME_DIR/librexgpu-xenos.so"; do
  [ -f "$file" ] || die "build output missing: $file"
done

# ---------------------------------------------------------------------------
log "[6/7] Installing to $PREFIX"

install -m 755 "$EXE" "$PREFIX/"
install -m 644 "$GAME_LIB" "$RUNTIME_DIR/librexruntime.so" "$RUNTIME_DIR/librexgpu-xenos.so" "$PREFIX/"
install -m 755 "$REPO_ROOT/linux/run.sh" "$PREFIX/run.sh"
if [ -f "$PREFIX/worldcup2010.toml" ]; then
  info "keeping your existing worldcup2010.toml"
else
  install -m 644 "$REPO_ROOT/linux/worldcup2010.toml" "$PREFIX/worldcup2010.toml"
fi
if [ "$GAME_DATA" != "$PREFIX/GameData" ]; then
  ln -sfn "$GAME_DATA" "$PREFIX/GameData"
fi
mkdir -p "$GAME_DATA/metadata/sounds"
install -m 644 "$REPO_ROOT/sounds/Sequence 01.wav" "$GAME_DATA/metadata/sounds/achievement_unlock.wav"

# ---------------------------------------------------------------------------
log "[7/7] Finishing"

# Launcher icon and Steam library artwork, made from the dashboard art in the
# user's own ISO (GameData/nxeart) and signed "earlog · linux port".
ICON="applications-games"
if command -v convert >/dev/null; then
  if bash "$REPO_ROOT/linux/make_artwork.sh" "$GAME_DATA" "$PREFIX/art"; then
    ICON="$PREFIX/art/icon.png"
    info "artwork: $PREFIX/art"
  else
    info "artwork skipped (make_artwork.sh failed)"
  fi
else
  info "artwork skipped: install ImageMagick for the icon and Steam library art"
fi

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
Icon=$ICON
Terminal=false
Categories=Game;
EOF
  info "menu entry: $apps/fifa-world-cup-2010.desktop"
  if [ -d "$PREFIX/art" ]; then
    python3 "$REPO_ROOT/linux/steam_artwork.py" "$PREFIX" | sed 's/^/    /'
  fi
fi

cat <<EOF

Done. Start the game with:
  "$PREFIX/run.sh"

To play from Steam (Game Mode, controllers through Steam Input):
  Steam > Games > Add a Non-Steam Game > "2010 FIFA World Cup South Africa"
  (or browse to $PREFIX/run.sh)

Settings live in $PREFIX/worldcup2010.toml; saves in
~/.local/share/FIFA World Cup 2010.
EOF
