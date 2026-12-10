Gun sounds - "Military SFX Pack v0.2" (hamsunqiu "Modern Military Weapons Sound Pack", curated folder)
=====================================================================================================

All source recordings are CC0 (public domain): commercial use and redistribution allowed, no attribution required.
The original pack notes are kept here: PACK_README.txt (README.txt), manifest_csv.txt (manifest.csv, renamed so
Godot does not import it as a translation table) and SOURCES_CC0.txt (freesound / opengameart source pages).

The WAVs in this folder are cut from the pack by tools/audio/make_gun_sfx.py (mono 44.1 kHz, trimmed to the
transient, faded out). Nothing is synthesised. File -> pack source -> use in game:
  pistol_fire_01.wav   pistols/pi_hand/pi_hand_single_near_01.wav      M1911 shot (variant 1)
  pistol_fire_02.wav   pistols/pi_hand/pi_hand_single_near_04.wav      M1911 shot (variant 2)
  pistol_reload.wav    pistols/pi_hand/pi_hand_reload_near_04.wav      M1911 magazine change
  smg_fire_01.wav      pistols/pi_hand/pi_hand_single_near_03.wav      suppressed Micro Uzi shot ("silenced pistol shot")
  smg_reload.wav       pistols/pi_hand/pi_hand_reload_near_03.wav      Micro Uzi magazine change
  rifle_fire_01..03    assault_rifles/ar/ar_single_near_01..03.wav     M4 shots (3 variants)
  rifle_reload.wav     assault_rifles/ar/ar_reload_near_01.wav         M4 magazine change
  shotgun_fire_01.wav  shotguns/sg/sg_single_near_01.wav               Remington 870 shot (variant 1)
  shotgun_fire_02.wav  shotguns/sg/sg_single_near_04.wav               Remington 870 shot (variant 2)
  shotgun_pump.wav     shotguns/sg/sg_bolt_near_02.wav                 pump stroke (after each shot, end of an empty reload)
  dry_click.wav        first 0.12 s of pistols/pi_hand/pi_hand_reload_near_04.wav   empty-gun trigger click
