Retro Weapon Pack (PSX-Weapons) by Kuptchi
==========================================

Source: Kuptchi "Retro Weapon Pack" V1 (RetroWeaponPack_V1.zip, Readme.pdf).
License (from the pack's Readme.pdf): free for personal and commercial projects, no attribution required
(appreciated). Do not resell or redistribute the pack itself as an asset pack.

What Dead Acres uses (copied unchanged from the pack, only the files the game needs):
  Guns/Pistol_01/  Pistol_01.fbx, Pistol_01_AdditionalMeshes.fbx (magazines), Pistol_01_Albedo.png   -> "pistol"  (Colt M1911, 9mm)
  Guns/SMG_01/     SMG_01.fbx, SMG_01_AdditionalMeshes.fbx, SMG_01_Albedo.png                         -> "smg"     (suppressed Micro Uzi, 9mm)
  Guns/Rifle_01/   Rifle_01.fbx, Rifle_01_AdditionalMeshes.fbx, Rifle_01_Albedo.png                   -> "m4"      (M4 / AR-15, 5.56)
  Guns/Shotgun_01/ Shotgun_01.fbx, Shotgun_01_Albedo.png                                              -> "shotgun" (Remington 870, 12ga)
  Projectiles/     Projectiles.fbx + Projectiles_Albedo.png (second material of the magazines, buckshot shell)
  FP_Arms/         FP_Arms.fbx + FPS_Arms_Albedo.png (first-person arms rig)
  FX/              MuzzleFlash.png

anims/arms_<gun>.res and anims/gun_<gun>.res are the pack's animation FBX files (FP_Arms/FBX_Files/Animations/* and
Guns/*/Animations/*, ~670 MB) baked into Godot AnimationLibrary resources by tools/kuptchi/bake_anims.gd. The bake adds
one-key rest tracks for bones a clip does not animate (each pack clip carries its own rest pose). Not shipped: .blend
files, the raw animation FBX files, BlockoutAssets, smoke / debris meshes.

Readme.pdf setup notes followed: textures drawn with nearest filtering and no compression (GunMesh.material),
roughness 1, specular 0; the second material slot of magazines / shells uses the Projectiles texture.
