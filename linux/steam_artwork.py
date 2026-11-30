#!/usr/bin/env python3
"""Install the library artwork for the port's non-Steam shortcut.

Finds every Steam shortcut (userdata/*/config/shortcuts.vdf) whose executable
is <install folder>/run.sh and copies the images made by make_artwork.sh into
that account's config/grid folder under the shortcut's app id:

  capsule.png -> <appid>p.png       (library grid, 600x900)
  wide.png    -> <appid>.png        (recent games, 920x430)
  hero.png    -> <appid>_hero.png   (game page banner, 1920x620)

and, when Steam is not running, points the shortcut's icon at icon.png (only
that string in shortcuts.vdf changes; a backup is kept next to it). Steam
rewrites shortcuts.vdf while it runs, so with Steam open the icon is left
alone and the script says so. Steam shows new artwork after it is restarted
(or after switching between Game Mode and Desktop Mode).

  python3 linux/steam_artwork.py <install folder>
"""

import glob
import os
import shutil
import struct
import subprocess
import sys

ART = {"capsule.png": "{}p.png", "wide.png": "{}.png", "hero.png": "{}_hero.png"}


def parse_map(data, pos):
    """Parses one binary VDF map starting at pos; returns (dict, next pos)."""
    result = {}
    while True:
        kind = data[pos]
        pos += 1
        if kind == 0x08:
            return result, pos
        end = data.index(b"\x00", pos)
        key = data[pos:end].decode("utf-8", "replace").lower()
        pos = end + 1
        if kind == 0x00:
            result[key], pos = parse_map(data, pos)
        elif kind == 0x01:
            end = data.index(b"\x00", pos)
            result[key] = data[pos:end].decode("utf-8", "replace")
            pos = end + 1
        elif kind in (0x02, 0x03):
            result[key] = struct.unpack_from("<i" if kind == 0x02 else "<f", data, pos)[0]
            pos += 4
        elif kind == 0x07:
            result[key] = struct.unpack_from("<Q", data, pos)[0]
            pos += 8
        else:
            raise ValueError("unknown VDF field type 0x%02x" % kind)


def shortcuts(vdf_path):
    with open(vdf_path, "rb") as f:
        data = f.read()
    if not data or data[0] != 0x00:
        return []
    root, _ = parse_map(data, 1 + data.index(b"\x00", 1))
    return list(root.values())


def steam_running():
    try:
        return subprocess.run(["pgrep", "-x", "steam"], stdout=subprocess.DEVNULL).returncode == 0
    except OSError:
        return True  # cannot tell: assume it is, and leave shortcuts.vdf alone


def set_shortcut_icon(vdf_path, appid, icon):
    """Replaces the icon string of one shortcut in place; True if changed."""
    with open(vdf_path, "rb") as f:
        data = f.read()
    marker = b"\x02appid\x00" + struct.pack("<I", appid)
    start = data.find(marker)
    if start < 0:
        return False
    following = data.find(b"\x02appid\x00", start + len(marker))
    end = following if following >= 0 else len(data)
    key = b"\x01icon\x00"
    field = data.find(key, start, end)
    if field < 0:
        return False
    value_start = field + len(key)
    value_end = data.index(b"\x00", value_start)
    new_value = icon.encode("utf-8")
    if data[value_start:value_end] == new_value:
        return False
    backup = vdf_path + ".fwc10-backup"
    if not os.path.exists(backup):
        shutil.copyfile(vdf_path, backup)
    updated = data[:value_start] + new_value + data[value_end:]
    with open(vdf_path + ".tmp", "wb") as f:
        f.write(updated)
    os.replace(vdf_path + ".tmp", vdf_path)
    return True


def main():
    if len(sys.argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    prefix = os.path.realpath(sys.argv[1])
    launcher = os.path.join(prefix, "run.sh")
    art_dir = os.path.join(prefix, "art")
    if not all(os.path.isfile(os.path.join(art_dir, name)) for name in ART):
        print("No artwork in %s (run make_artwork.sh first)." % art_dir)
        return 1

    steam_roots = [os.path.expanduser(p) for p in
                   ("~/.local/share/Steam", "~/.steam/steam",
                    "~/.var/app/com.valvesoftware.Steam/.local/share/Steam")]
    icon = os.path.join(art_dir, "icon.png")
    can_edit_vdf = os.path.isfile(icon) and not steam_running()
    seen = set()
    installed = 0
    icon_pending = []
    for root in steam_roots:
        for vdf in glob.glob(os.path.join(root, "userdata", "*", "config", "shortcuts.vdf")):
            vdf = os.path.realpath(vdf)
            if vdf in seen:
                continue
            seen.add(vdf)
            try:
                entries = shortcuts(vdf)
            except (OSError, ValueError, IndexError, struct.error) as error:
                print("Skipping %s: %s" % (vdf, error))
                continue
            for entry in entries:
                exe = str(entry.get("exe", "")).strip().strip('"')
                if not exe or os.path.realpath(os.path.expanduser(exe)) != launcher:
                    continue
                appid = entry.get("appid", 0) & 0xFFFFFFFF
                if not appid:
                    continue
                grid = os.path.join(os.path.dirname(vdf), "grid")
                os.makedirs(grid, exist_ok=True)
                for source, target in ART.items():
                    shutil.copyfile(os.path.join(art_dir, source),
                                    os.path.join(grid, target.format(appid)))
                print("Steam artwork installed for \"%s\" (app id %d) in %s"
                      % (entry.get("appname", "?"), appid, grid))
                installed += 1
                if os.path.isfile(icon) and entry.get("icon") != icon:
                    if can_edit_vdf and set_shortcut_icon(vdf, appid, icon):
                        print("Shortcut icon set to %s" % icon)
                    elif not can_edit_vdf:
                        icon_pending.append(appid)
    if icon_pending:
        print("Steam is running, so the shortcut icon was left unchanged. Close Steam "
              "(Steam > Exit) and run this again to set it:\n  python3 %s \"%s\""
              % (os.path.abspath(__file__), prefix))
    if not installed:
        print("No Steam shortcut points to %s yet. Add the game to Steam "
              "(Add a Non-Steam Game), then run:\n  python3 %s \"%s\""
              % (launcher, os.path.abspath(__file__), prefix))
    return 0


if __name__ == "__main__":
    sys.exit(main())
