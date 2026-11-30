#!/usr/bin/env bash
# Builds the launcher icon and the Steam library artwork from the art inside
# the user's own ISO (the Xbox 360 dashboard background in GameData/nxeart),
# signed "earlog · linux port". Nothing is downloaded and no game art is kept
# in this repository: run it against your own extracted ISO.
#
#   linux/make_artwork.sh <GameData folder> <output folder>
#
# Output (PNG): icon.png 256x256, capsule.png 600x900 (library grid),
# wide.png 920x430 (recent games), hero.png 1920x620 (game page banner).
# Needs ImageMagick (convert) and python3.

set -euo pipefail

GAME_DATA="${1:?usage: make_artwork.sh <GameData> <output folder>}"
OUT="${2:?usage: make_artwork.sh <GameData> <output folder>}"
REPO_ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
SIGNATURE="earlog"
TAGLINE="LINUX PORT"

command -v convert >/dev/null || { echo "make_artwork.sh: ImageMagick (convert) not found" >&2; exit 1; }
[ -f "$GAME_DATA/nxeart" ] || { echo "make_artwork.sh: $GAME_DATA/nxeart not found" >&2; exit 1; }

FONT_BOLD=""
FONT_REGULAR=""
for candidate in /usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf \
                 /usr/share/fonts/TTF/DejaVuSans-Bold.ttf; do
  [ -f "$candidate" ] && FONT_BOLD="$candidate" && FONT_REGULAR="${candidate/-Bold/}" && break
done
[ -n "$FONT_BOLD" ] || { echo "make_artwork.sh: DejaVu Sans font not found" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The dashboard art is an STFS (PIRS) package; the DLC installer reads it.
python3 -I "$REPO_ROOT/tools/install_xcontent.py" --root "$TMP/x" "$GAME_DATA/nxeart" >/dev/null
BG="$(find "$TMP/x" -name nxebg.jpg | head -1)"
[ -n "$BG" ] || { echo "make_artwork.sh: nxebg.jpg not found in nxeart" >&2; exit 1; }

mkdir -p "$OUT"

# Signature: small "LINUX PORT" tagline over a bold "earlog", white with a
# soft shadow, placed in a corner by the caller (-gravity).
signature() {  # <width> <height> <tagline px> <name px> <output>
  convert -size "${1}x${2}" xc:none -gravity southeast \
    -font "$FONT_REGULAR" -pointsize "$3" -kerning 3 \
    -fill '#0008' -annotate +2+$(( $4 + $4 / 3 - 2 )) "$TAGLINE" \
    -fill '#ffffffd0' -annotate +4+$(( $4 + $4 / 3 )) "$TAGLINE" \
    -font "$FONT_BOLD" -pointsize "$4" -kerning 1 \
    -fill '#0009' -annotate +2+$(( $4 / 6 - 2 )) "$SIGNATURE" \
    -fill white -annotate +4+$(( $4 / 6 )) "$SIGNATURE" \
    "$5"
}

# Library capsule 600x900: the centre of the background (title and emblem),
# darkened towards the bottom so the signature reads on any part of it.
convert "$BG" -gravity center -crop 720x1080+0+0 +repage -resize 600x900! \
  \( -size 600x260 'gradient:rgba(0,0,0,0)-rgba(0,0,0,0.7)' \
     -background none -gravity south -extent 600x900 \) -composite \
  "$TMP/capsule.png"
signature 560 120 15 44 "$TMP/sig_capsule.png"
convert "$TMP/capsule.png" "$TMP/sig_capsule.png" -gravity southeast -geometry +20+22 \
  -composite "$OUT/capsule.png"

# Wide capsule 920x430 for the recent games shelf.
convert "$BG" -resize 920x518 -gravity north -crop 920x430+0+28 +repage "$TMP/wide.png"
signature 400 80 11 30 "$TMP/sig_wide.png"
convert "$TMP/wide.png" "$TMP/sig_wide.png" -gravity southeast -geometry +18+14 \
  -composite "$OUT/wide.png"

# Hero 1920x620 for the game page: the band from the title down to the
# emblem (y 300-920 of the 1080p background), both left whole.
convert "$BG" -crop 1920x620+0+300 +repage "$TMP/hero.png"
signature 600 120 16 46 "$TMP/sig_hero.png"
convert "$TMP/hero.png" "$TMP/sig_hero.png" -gravity southeast -geometry +40+30 \
  -composite "$OUT/hero.png"

# Icon 256x256 from the project's game logo.
convert "$REPO_ROOT/icons/game_logo.png" -resize 256x256 -background none -gravity center \
  -extent 256x256 "$OUT/icon.png"
