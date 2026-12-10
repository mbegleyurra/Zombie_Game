#!/usr/bin/env python3
"""Re-runnable edit for the gun swap (agent/guns2): the game now has only the four Kuptchi pack guns
(pistol, smg, m4, shotgun) and their ammo (9mm, 5.56, 12ga). Hand-placed loot in data/hand_map/placements.json
(and the baked loot markers / interiors of both worlds) that names a removed gun or ammo is renamed to its closest remaining item. Pure text replacement of quoted ids,
nothing else in the file changes. Idempotent; `--check` only reports what would change (exit 1 if anything would).
    python3 tools/edits/guns2_edit.py [--check]
"""
import os
import re
import sys

FILES = [
    "data/hand_map/placements.json",
    # Dead Acres 1 and 2 baked loot markers / furnished interiors (agent/integrate7: the swap merged onto the new world)
    "scenes/world/baked/markers.tscn",
    "scenes/world2/baked/markers.tscn",
    "scenes/world2/baked/buildings.tscn",
    "scenes/world2/interiors_showcase.tscn",
]
RENAME = {
    "weapon_hunting": "weapon_shotgun",   # bolt hunting rifle -> the farm-country pump gun
    "weapon_ak": "weapon_smg",
    "weapon_ar": "weapon_m4",
    "weapon_ar_t1": "weapon_smg",
    "weapon_ar_t2": "weapon_m4",
    "weapon_ar_t3": "weapon_m4",
    "ammo_762": "ammo_556",
    "ammo_545": "ammo_9mm",
    "ammo_68": "ammo_556",
    "ammo_300": "ammo_556",
}


def main():
    check = "--check" in sys.argv
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    changed = 0
    for rel in FILES:
        p = os.path.join(root, rel)
        s = open(p, encoding="utf-8").read()
        pat = re.compile(r'"(' + "|".join(re.escape(k) for k in RENAME) + r')"')
        n = len(pat.findall(s))
        if n:
            changed += n
            print(f"{rel}: {n} ids to rename" if check else f"{rel}: renamed {n} ids")
            if not check:
                s = pat.sub(lambda m: '"' + RENAME[m.group(1)] + '"', s)
                open(p, "w", encoding="utf-8").write(s)
    if changed == 0:
        print("nothing to do")
    sys.exit(1 if (check and changed) else 0)


if __name__ == "__main__":
    main()
