#!/usr/bin/env python3
"""Cut the gun sounds Dead Acres uses out of the CC0 'Military SFX Pack v0.2' (hamsunqiu, curated folder).

Each output is mono 44.1 kHz 16-bit WAV, starts at the transient (no lead-in silence, so the shot is heard on the
frame the gun fires), is cut to a length that suits rapid fire and fades out at the end. Source files are listed
per output; nothing is synthesised. Run from the project root:
    python3 tools/audio/make_gun_sfx.py /path/to/military_sfx_pack_v0.2/curated [name ...]
(names: only re-cut those outputs)
"""
import os
import subprocess
import sys

import numpy as np

FF = os.environ.get("FFMPEG", "/home/kali/.hermes/tools/ffmpeg-9.0.1-linux-x64/bin/ffmpeg")
SR = 44100
OUT = "assets/audio/guns"

# out name: (source file, start offset s (None = auto onset), length s, fade-out s, peak dBFS)
CUTS = {
    # M1911 pistol: two handgun shots
    "pistol_fire_01": ("pistols/pi_hand/pi_hand_single_near_01.wav", None, 0.45, 0.15, -1.0),
    "pistol_fire_02": ("pistols/pi_hand/pi_hand_single_near_04.wav", None, 0.65, 0.25, -1.0),
    "pistol_reload": ("pistols/pi_hand/pi_hand_reload_near_04.wav", None, 1.45, 0.1, -3.0),
    # Micro Uzi (the model wears a suppressor): the suppressed pistol shot
    "smg_fire_01": ("pistols/pi_hand/pi_hand_single_near_03.wav", None, 0.7, 0.35, -2.0),
    "smg_reload": ("pistols/pi_hand/pi_hand_reload_near_03.wav", None, 2.33, 0.1, -3.0),
    # M4 carbine: three rifle reports + the rifle magazine change
    "rifle_fire_01": ("assault_rifles/ar/ar_single_near_01.wav", None, 0.8, 0.35, -1.0),
    "rifle_fire_02": ("assault_rifles/ar/ar_single_near_02.wav", None, 0.8, 0.35, -1.0),
    "rifle_fire_03": ("assault_rifles/ar/ar_single_near_03.wav", None, 0.8, 0.35, -1.0),
    "rifle_reload": ("assault_rifles/ar/ar_reload_near_01.wav", None, 1.3, 0.1, -3.0),
    # Remington 870: two shotgun blasts + the pump (sg_bolt = shotgun chambering)
    "shotgun_fire_01": ("shotguns/sg/sg_single_near_01.wav", None, 0.45, 0.15, -1.0),
    "shotgun_fire_02": ("shotguns/sg/sg_single_near_04.wav", None, 1.2, 0.5, -1.0),
    "shotgun_pump": ("shotguns/sg/sg_bolt_near_02.wav", None, 0.4, 0.05, -3.0),
    # one shell pushed into the Remington's tube: a short, quiet metal click from the bolt-handling recording
    "shotgun_shell": ("shotguns/sg/sg_bolt_near_01.wav", 1.06, 0.18, 0.08, -12.0),
    # dry fire: the first (release) click of the pistol reload recording
    "dry_click": ("pistols/pi_hand/pi_hand_reload_near_04.wav", None, 0.12, 0.04, -6.0),
}


def load(path):
    raw = subprocess.run([FF, "-v", "quiet", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0


def onset(x):
    env = np.abs(x)
    thr = env.max() * 10 ** (-30 / 20)
    i = int(np.argmax(env > thr))
    return max(0, i - int(0.003 * SR))


def main():
    src = sys.argv[1]
    os.makedirs(OUT, exist_ok=True)
    only = set(sys.argv[2:])
    for name, (f, start, length, fade, peak_db) in CUTS.items():
        if only and name not in only:
            continue
        x = load(os.path.join(src, f))
        s = onset(x) if start is None else int(start * SR)
        y = x[s:s + int(length * SR)].copy()
        nf = min(len(y), int(fade * SR))
        if nf > 0:
            y[-nf:] *= np.linspace(1.0, 0.0, nf) ** 2
        ni = min(len(y), int(0.002 * SR))
        y[:ni] *= np.linspace(0.0, 1.0, ni)
        y *= 10 ** (peak_db / 20) / max(np.abs(y).max(), 1e-6)
        pcm = (np.clip(y, -1, 1) * 32767).astype(np.int16).tobytes()
        out = os.path.join(OUT, name + ".wav")
        subprocess.run([FF, "-v", "quiet", "-y", "-f", "s16le", "-ar", str(SR), "-ac", "1", "-i", "-", out],
                       input=pcm, check=True)
        print(f"{out}: {len(y)/SR:.2f}s from {f} @ {s/SR:.3f}s")


if __name__ == "__main__":
    main()
