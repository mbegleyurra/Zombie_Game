# Dead Acres - Progress Log

Godot: /home/kali/tools/godot/godot (4.7.2). Language: GDScript. No git, no commits.
Setting: modern rural region (farms, gas station, hospital). Co-op 2-4 players, host-based. PVP later.
Style: low poly (Deep Rock Galactic look) with a higher polygon count than before.
Note: this VM uses software rendering, so Rat tests logic, scripts and networking, not frame rate.

Check command (headless): /home/kali/tools/godot/godot --headless --path /home/kali/Documents/ZombieGame --quit-after 120

## Ownership
- PLAGUEMASTER (engineer): world, terrain, buildings, loot, day/night
- MASTER CHIEF (engineer-2): player, weapons (realistic ballistics, ammo, reload, recoil), zombie AI
- GRIM REAPER (engineer-3): multiplayer (ENet host/join), player building, networked state sync
- RAT (engineer-4): tests only

## Rounds

### MASTER CHIEF: player, weapons, zombies (done)
- Files: scenes/player/player.tscn, scenes/zombies/zombie.tscn, scripts/player/{player,smoke_test}.gd,
  scripts/weapons/{weapon_data,weapon_db,gun_mesh,weapon_controller}.gd, scripts/zombies/{zombie,spawner}.gd
- Player scene node name = peer id. Player owns a "PlayerSync" MultiplayerSynchronizer; do not add a second one for the same props.
- World must contain ONE node with scripts/zombies/spawner.gd (class ZombieSpawner, group "spawner") at the same path on all peers.
  Day/night: put a node in group "daynight" with get_night_factor() -> 0..1, or call spawner.set_night_factor(f).
- Weapon ids (Kuptchi pack guns only, see Guns2 below): pistol(9mm) smg(9mm) m4(556) shotgun(12ga). player.give_weapon(id), player.add_item("556", n).
- Bullet collision masks: world=layer 1, players=layer 2, zombies=layer 3 (value 4). Anything bullets should stop on must be on layer 1.
- Interact: any collider (or a parent up to 3 levels) with interact(player) and optional get_prompt() -> String; E key.
- Smoke test: godot --headless --path . --script res://scripts/player/smoke_test.gd  (46 checks)

### Round 1 - RAT verdict: NOT WORKING
Passing: world determinism, interiors, 5 guns fire/reload, zombie states, building place/remove, headless check 0 errors.
Defects (see tests/ROUND1_REPORT.md): no zombies in main, two local players when hosting, host seed ignored, loot ammo ids mismatch, loot never feeds building, no guns lootable, host-to-client sync broken, weapons fire in build mode, zombies ignore built pieces, main scene skips menu.

### Round 2 - dispatched to engineers with all 10 defects split by ownership

### Round 2 (engineers done, lead verified)
- Fixed: spawner in main.gd, one local player, host seed used, loot feeds Building, weapons lootable, ammo id mapping, no firing in build mode, zombies attack built pieces, host sync (t_mp_real 12/12), menu as main scene with Play Solo, faceted meshes.
- Lead re-run: t_world, t_mp_main, t_loot_r2, t_solo_r2, t_round2, t_solo, t_mp_real, selftest, smoke_test all pass; project and main scene load with no errors.
- Open: t_core fails 1 check ("picked-up planks become usable Building material": stock 3 -> 3). Passes in t_loot_r2, so either the t_core setup or a real bug in the t_core path. RAT to adjudicate in round 3.
- Not yet verified: visuals, frame rate, real mouse input, two-process co-op with real player, zombie spawning in live play.

### Round 5 - MASTER CHIEF (D2 fix + zombie feel)
- D2: Player.request_damage now sends through scripts/player/damage_relay.gd (child node "DamageRelay" on every Player, no synchronizer, so the "peer cannot see this node" check never blocks it). Hits are retried every 0.4 s until acked, deduplicated by (sender, seq). Health stays owned/replicated by PlayerSync.
- Zombie: replicated `winding` flag = planted wind-up (arms overhead, no step cycle), 0.55 s walker / 0.35 runner / 0.8 bloater; strike plays on every peer on the falling edge. Hits interrupt a wind-up and shove the zombie back (existing flinch/stagger kept). Footsteps: zombies make none.
- Reload times per gun already differ (WeaponDB reload_tactical/reload_empty; shotgun per shell); unchanged.
- New test: tests/t_r5_dmg.gd (host + early client + late joiner, 13 PASS).
- smoke_test.gd zombie-hit window widened 14 s -> 20 s (wind-up is longer).

### Zombies: Polyy.AI models + voices (agent/zombies2)
- Every zombie is one of the 16 Polyy.AI "3D Zombies Pack" models (CC0, assets/polyy_zombies/, README/LICENSE inside).
  Model = pool[variant_seed % size] (variant_seed is replicated, so all peers match): walker -> 13 everyday models,
  runner -> zombie_runner (x2 weight) / yellow_hoodie / red_dress / green_sweater, bloater -> zombie_bloater,
  NEW kind brute (Zombie.KIND_BRUTE = 3, 220 hp, hits 28) -> zombie_brute. Heights 1.60-1.95 m (short models scaled up), capsule sized per model.
- Clips are the models' own (AnimationPlayer in manual mode, advanced in Zombie._process): Idle, Shamble (walk; runners sped up),
  Reach (chasing), Drag (one leg gone), Attack (started on the replicated wind-up's rising edge, timed so the swipe peaks at 0.85 s
  = when the wind-up ends). Walk playback rate = ground speed / feet-planted speed (measured per model), capped at 2.6x (runner 3.4x).
- Hit regions use the posed Mixamo bones (mixamorig_Head etc.): head line = Head bone origin (chin); limb hits trace the shot line
  through bone capsules. Dismemberment cuts the part's triangles out of the skinned mesh and throws them as a textured gib.
- Voice: AudioStreamPlayer3D "Voice" per zombie (assets/audio/zombies, CC0 by ianzazz): groans every 4-12 s, aggro shout on
  state -> CHASE, attack sound on wind-up, runners use fastzombie1.ogg; max 30 m, 6 voices at once per peer.
- Tests: tests/t_polyy_zombies.gd; renders: tests/r_polyy_zombies.gd (xvfb).
### Guns2 - Kuptchi Retro Weapon Pack guns + first gun sounds (agent/guns2)
- The game has exactly four guns, all from the Kuptchi Retro Weapon Pack (assets/kuptchi_weapons, free for any use):
  pistol = Pistol_01 / Colt M1911 in 9mm (9 rd, semi), smg = SMG_01 / suppressed Micro Uzi (9mm, 20 rd, 1100 rpm auto),
  m4 = Rifle_01 / M4-AR-15 flat-top (5.56, 30 rd STANAG, auto), shotgun = Shotgun_01 / Remington 870 (12ga, 4 rd tube, per-shell).
  Removed: ak, hunting, ar, ar_t1..3 and the 7.62 / 5.45 / 6.8 / .300 ammo (loot, recipes, ItemDB, map placements via tools/edits/guns2_edit.py).
- The player spawns with all four guns (pistol in hand) plus 9mm / 5.56 / 12ga reserve.
- First-person: scripts/weapons/viewmodel.gd = the pack's FP_Arms rig with per-gun clips (draw, hide, breathing/walk/run/crouch,
  aim start/end + aiming cycles, fire / fire_aim, reload; shotgun reload_start/step/end). Clips are baked from the 670 MB of pack FBX into
  assets/kuptchi_weapons/anims/*.res by tools/kuptchi/bake_anims.gd (run in a scratch project holding the raw pack). Clip speed = WeaponData time.
  ADS: AdsCorrection puts GunMesh meta sight_front on the view axis with the sight line (sight_dir) parallel to it.
- Sounds: scripts/weapons/gun_audio.gd, WAVs cut by tools/audio/make_gun_sfx.py from the CC0 Military SFX Pack v0.2 into assets/audio/guns.
  Shooter: AudioStreamPlayer (polyphony 8, randomizer + pitch jitter); other peers: AudioStreamPlayer3D on the shooter via _rpc_shot_fx / _rpc_gun_sfx.
- Tests: tests/t_kuptchi_guns.gd (headless), tests/r_kuptchi_guns.gd (game render: hip/ADS/reload/third person), tests/r_kuptchi_clips.gd (clip frames).

### Tarkov-style gear, hotbar 1-7, medical slots (agent/inv3)
- Rules: scripts/player/inventory_grid.gd (pure logic). Screen: scripts/ui/inventory_ui.gd. HUD hotbar: scripts/ui/hud.gd.
  Icons: scripts/ui/item_icons.gd loads assets/icons/<item id>.png, baked from each item's own 3D model by
  tools/icons/bake_icons.gd (xvfb, then `godot --headless --import`; revert unrelated .godot changes). Items without a
  picture get a flat category silhouette (_cat_<category>.png) - re-run the baker after adding items with models.
- Equipment slots (ItemDB.EQUIP_SLOTS): helmet, armor, rig, backpack, primary, sling, holster (pistols only), melee.
  Item defs name theirs with "equip_slot"; containers carry "grid": [cols, rows] (rig_chest 4x2; packs 4x4 / 5x5 / 6x7).
  Pockets: 4 x 1x1 always. Rig: small kit only (<= 2x2, no guns / packs / gear). Backpack: anything.
- player.inventory (id -> count) is still the count everything reads/writes (crafting, reload, building, loot); grids are
  reconciled with it (sync): new units go ammo/meds -> rig, pockets, pack; materials -> pack; surplus (reload, use)
  leaves the rig first, then pockets, then pack. Units that fit nowhere stay counted in player.gear_overflow (UNSORTED).
- Contract API (armor branch): player.get_equipped(slot) -> state ({} if empty; "id" + extra keys like "durability"),
  player.set_equipped(slot, state) (raw setter, owner), signal equipment_changed(slot). Worn gear replicates as
  equip_net (JSON of {slot: {id, durability, max_durability}}, PlayerSync ON_CHANGE); remote copies rebuild
  player.equipment from it and emit equipment_changed per slot. Item states keep extra keys on every move (grid, slot,
  container, ground: LootItem.state, add_item_state()).
- Hotbar: 1 primary, 2 sling, 3 holster, 4 melee (knife / bat / hatchet: scripts/weapons/melee.gd, request_hit), 5-7
  quick slots (consumables / meds, used from rig + pockets only), 8 9 0 medical slots (medkit, bandage, free); H/J/K kept.
  Wheel cycles the filled 1-4 slots. A gun picked up goes to a free gun slot (drawn) or the backpack (not drawn).
- Looting: E on a container opens the inventory screen with the container grid (Hud.open_loot); legacy
  container.interact(player) still gives everything. Contents stay per peer (no host sync, as before).
- Spawn kit: M4 primary, R870 sling, M1911 holster (in hand), Uzi in the expedition pack, knife, Scav chest rig with the
  ammo + medkit + bandage + water, food + bandage in the pockets.
- Tests: tests/t_tarkov_inv.gd, tests/t_equip_mp.gd (two processes); renders tests/r_tarkov_inv.gd.
### Armour + no skeletons outdoors (agent/armor3)
- Skeletons: SkeletonSpawner.open_world (new, default false) gates the outdoor spawn loop, so neither world1 nor world2
  spawns KayKit skeletons outdoors any more; the world1 dungeon guard markers (group dungeon_skeleton_spawn) still
  spawn their guards. Baked skeleton_spawn markers are left in place (unused). t_skeletons asserts 0 outdoors.
- Armour items (ItemDB.ARMOR_ITEMS, type "armor", equip_slot helmet / armor): helmet_riot, helmet_scrap, helmet_moto
  (2x2), armor_police_vest, armor_scrap_plate, armor_tire (3x3). Stats: protection (fraction stopped at full
  durability), max_durability, speed_mult, parts.
- scripts/items/armor_system.gd (static): absorb(player, damage, part) / pick_part / wear / equip_from_inventory /
  speed_mult / look_of / hud_rows / bonus_loot. Equipment: player.get_equipped(slot) / set_equipped(slot, state)
  when present (inventory branch contract), else meta "equipped" = {slot: {id, durability, max_durability}}.
  Protection = base x lerp(0.35, 1, durability fraction); 0 durability = none; wear 0.6 durability per incoming damage.
- Damage hook: Player.request_damage rolls the struck part on the sender (zombie: 25% head / 75% torso; bullets: head
  shot = head, else 70% torso / 30% limbs), DamageRelay carries it, Player._hurt calls ArmorSystem.absorb once.
- Visuals: PlayerModel.set_armor(look) on head / torso BoneAttachment3D (Player.armor_look "helmet|armor" is replicated
  by PlayerSync); hair / hats are tucked inside the helmet (PlayerModel.tuck_point). Models: assets/armor/models/*.scn
  (procedural, CC0, tools/armor/build_armor_models.gd), vests lie flat as pickups (*_ground.scn). Icons:
  assets/icons/<id>.png (tools/armor/render_armor_icons.gd). HUD: scripts/ui/armor_hud.gd rows under the vitals.
- Loot: police (vest, riot), warehouse / barn / farm (scrap, tyre), gas station + wild (moto) table entries; baked
  containers (fixed contents) get ArmorSystem.bonus_loot rolled on top in LootContainer._ready (deterministic).
- Dev: DevMode.give_armor() / panel button "Armor". Tests: tests/t_armor.gd (host + client process + world2 child),
  renders tests/r_armor.gd, tests/r_armor_hud.gd.
