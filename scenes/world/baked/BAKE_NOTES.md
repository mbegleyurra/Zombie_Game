# Baked world (Phase 1 bake + Phase 2 runtime)

The generated Dead Acres world (tools/worldgen/gen_world.gd, HandLayout.HAND_SEED) baked once into editable scenes.
Open `res://scenes/world/world_baked.tscn` in the editor: every building, model, tree, bush, rock, grass tuft, road
piece, loot node and marker is a real node you can select, move, copy or delete. There is no MultiMesh anywhere in
scenes/world (the bake aborts if one appears; tests/t_editable_world.gd checks it).

## Editing by hand

- **Vegetation**: `Vegetation/KayKitForest/{Trees,Bushes,Rocks,Grass}/<Model>_NNNN`, each an instance of
  `scenes/world/props/vegetation/<Model>.tscn` (rocks with a collider use `<Model>_Solid.tscn`). Every tree and big rock
  carries its own `Body` StaticBody3D + `Shape` inside the prop scene, so moving / scaling / deleting the node moves
  its collider too. To add one, instance a prop scene anywhere under `KayKitForest` (the root's meta `kind` makes it
  count). The map, spawn placement (`kaykit_resources.blocked_by_dressing`) and tests read the nodes through
  `scripts/world/forest_data.gd`, so they follow every edit; there is no stored copy of the positions.
  Editing a prop scene (e.g. a bigger trunk collider) changes every instance of that model.
- **Kenney dressing and roadside lights**: each model wrapper owns its collider (`Body`/`Shape` child) and is an
  editor group (`_edit_group_`), so one click selects the whole object.
- **Roads**: `Roads/Road_NNN` (one per road segment) and `Roads/Junction_NNN` (one per junction tile), each a
  MeshInstance3D at its own centre. Move or delete a piece freely. Reshaping a piece means editing its mesh in a 3D tool
  or re-baking. Roads have no collision; `road_distance` uses Markers meta `roads`, which is NOT updated by moving a
  piece.
- **Terrain**: 64 `Terrain/Chunk_X_Z` baked mesh nodes, each with its own trimesh collider. Move or delete a chunk in
  the editor. Godot has no built-in mesh sculpting, so changing the ground shape means editing
  `res/terrain_mesh_NNNN.res` in a 3D tool (or a terrain plugin) and replacing `res/terrain_shape_NNNN.res` with a
  matching trimesh (Mesh > Create Trimesh Static Body). `res/heightmap.res` does not follow such edits (see Heightmap
  format).

## Phase 2: how the game uses it

- The game never generates world content. `scripts/world/world_builder.gd` only instances `world_baked.tscn` and hoists
  the Roads/Buildings/Vegetation/Props/Dungeon/Vehicles children under `World`.
- `Terrain` gets `scripts/world/baked_terrain.gd`: `height_at` / `normal_at` (heightmap.res), `ground_color` /
  `forest_density` (groundmap.res), `road_distance` (Markers meta `roads`).
- Zombie / skeleton spawners and loot read `markers.tscn` through `scripts/world/spawn_markers.gd` (falls back to the
  markers.tscn SceneState when no world is loaded). Nothing under scripts/ reads data/hand_map/placements.json.
- The generator scripts live only in `tools/worldgen/` (bake-only; nothing under scripts/ or scenes/ loads them).

## Re-running the bake

```
cd /home/kali/Documents/Zombie_Game
rm -rf scenes/world/baked/*.tscn scenes/world/baked/res scenes/world/world_baked.tscn   # keep this file
/home/kali/tools/godot/godot --headless --path . --script res://tools/bake_world.gd     # ~17 s
/home/kali/tools/godot/godot --headless --path . --script res://tools/verify_bake.gd    # exit 0 = PASS
```

WARNING: re-baking OVERWRITES hand edits. It uses the generator kept in tools/worldgen/. The scenes are the source of
truth for the game. Clear `res/` before a re-bake: files are numbered, and stale files would otherwise remain.
Re-baking is deterministic: the only file that differs between two runs is markers.tscn.

## Files

| File | Contents |
|---|---|
| `scenes/world/world_baked.tscn` | Root `World` (Node3D): instances the 8 sub-scenes below + `DayNight` (day_night.gd, time_hours = 9). Written as plain text, no overrides. |
| `baked/terrain.tscn` | `Terrain`: 64 `Chunk_X_Z` MeshInstance3D (64 m each, mesh = `res/terrain_mesh_NNNN.res`, material `res/mat_*.tres`, visibility_range_end 300), each with child `Collision` StaticBody3D + CollisionShape3D (trimesh `res/terrain_shape_NNNN.res`). No terrain.gd script. |
| `baked/roads.tscn` | `Roads`: 123 terrain-hugging road pieces (62 `Road_NNN` + 61 `Junction_NNN`, meshes `res/roads_mesh_NNNN.res`), no collision (as before). The bake raises any road vertex below heightmap height + 0.041 m onto it (120 vertices, mostly the dungeon approach cut the 1 m grid cannot follow; `road_vertices_raised` in the manifest). |
| `baked/buildings.tscn` | `Buildings`: the 12 location roots (`hospital_0` ... `farm_11`, meta loc_id/location_type/location_name) with all factory geometry and authored graveyard/farm models, plus `HandWorld` (23 cottages, 24 city towers, CityInteriors, street lamps, street cars, storefront props, `Collision` body). Loot containers were moved OUT to markers.tscn. 2890 model instances at bake time (2415 after tools/edits/map_edit.py). |
| `baked/vegetation.tscn` | `KayKitForest`: 2450 prop-scene instances in `Trees` (520), `Bushes` (260), `Rocks` (170), `Grass` (1500); 564 per-object colliders (trees + big rocks). |
| `scenes/world/props/vegetation/` | 34 prop scenes (one per model, `_Solid` = with collider) + `res/` with the 26 shared model meshes (meta `source_asset`). Written once by the bake when missing, never overwritten: hand edits survive a re-bake. |
| `baked/props.tscn` | `Props` (roadside street lights, each with its own collider) and `KenneyDressing` (155 models, 131 of them with their own collider). |
| `baked/dungeon.tscn` | `Dungeon`: walls, floors, stairs, surface gate, torches/lights, 12 `Door_N` (dungeon_door.gd) and its `Collision`. Containers, pickups and guard markers were moved to markers.tscn. |
| `baked/vehicles.tscn` | `Vehicles`: 10 drivable `Car_N` (vehicle.gd, exported `kind`) at the authored spawn (height + 0.7), zero velocity. |
| `baked/markers.tscn` | `Markers`: all gameplay data (see below). |
| `baked/res/heightmap.res` | Height sampling without generation (see below). |
| `baked/res/groundmap.res` | Map tint image; alpha channel = forest density. Read by baked_terrain.gd and the map UI. |
| `baked/res/*.res, *.tres` | 64 terrain meshes, 64 terrain trimesh shapes, 123 road piece meshes, 2 dungeon meshes, 29 materials. |
| `baked/res/bake_manifest.json` | Builder counts + per-scene node/semantic counts, used by verify_bake.gd. |

Total size: about 16 MB under baked/ plus 0.44 MB of vegetation prop scenes (vegetation.tscn 0.66 MB).

## markers.tscn

| Child group node | Node type | Godot group | Data |
|---|---|---|---|
| `PlayerSpawns/PlayerSpawn_0..7` | Marker3D | `player_spawn` | meta `slot` (int). Position = old get_spawn_point(i) (includes the +0.8 m lift). |
| `Locations/<type>_<id>` | Marker3D | `location` | meta `id` (int), `type`, `name` (String), `radius` (float); rotation.y = old `rot`; position = old `pos`. |
| `ZombieSpawns/Zombie_000..252` | Marker3D | `zombie_spawn` | meta `index`, `roll` (kind roll 0..1), `variant_seed`; rotation.y = yaw; y = ground height. Same order as ZOMBIE_SPAWNS rows. |
| `SkeletonSpawns/Skeleton_000..157` | Marker3D | `skeleton_spawn` | meta `index`, `roll` (type roll), `variant_seed`. Same order as SKELETON_SPAWNS rows. |
| `DungeonSkeletonSpawns/Guard_NN` | Marker3D | `dungeon_skeleton_spawn` | the dungeon builder's own guard markers, unchanged (13). |
| `VehicleSpawns/Car_N` | Marker3D | `vehicle_spawn` | meta `kind`. Same transform as the baked car. |
| `LootContainers/Container_N` | StaticBody3D, loot_container.gd or dungeon_container.gd | `interactable`, `loot_container` | exported `loot_id`, `kind`, `table`, `is_open`, `contents` ([{id,count}], baked from placements.json); dungeon ones also exported `dkind`, `model_size`. 109 nodes. |
| `GroundLoot/Loot_N` | StaticBody3D, loot_item.gd | `interactable`, `loot_item` | exported `item_id`, `count`, `loot_id`. 141 nodes (52 building pickups, dungeon pickups, resource scatter). |

The `Markers` root also holds metadata that the world used to publish: `dungeon_site`, `hand_footprints`, `citykit`, `spawn_center`, `roads` (road segments for road_distance).

Loot ids are 1..250, unique, and unchanged from the generated run, so container contents and pickup model variants stay identical.

## Heightmap format

`res/heightmap.res` is an `Image`, FORMAT_RF (one float32 per pixel), 517 x 517.
- Pixel (i, j) = terrain.height_at(origin.x + i * cell, origin.y + j * cell)
- meta `origin` = Vector2(-258, -258), meta `cell` = 1.0, meta `size` = 517
- Covers x, z in [-258, 258]; the world spans [-256, 256].
- Values are exact to height_at at grid points (max error read back from disk: 2e-6).
- Between grid points, sample bilinearly (as terrain.gd did for its relief grid). The baked terrain mesh uses the same 1 m vertices, so bilinear sampling follows the visible mesh triangles closely, but not exactly (bilinear vs. triangle split).
- If the terrain is hand-edited later, the heightmap is NOT updated automatically.

## Script changes this phase made (needed so baked state survives save/load)

- loot_container.gd: `loot_id, kind, table, is_open, contents` are `@export`. `_ready` re-finds the `Body` child when setup() did not run.
- dungeon_container.gd: `dkind, model_size` are `@export`. `_ready` re-finds the `Model` child.
- loot_item.gd: `item_id, count, loot_id` are `@export`.
- vehicle.gd: `kind` is `@export`.
- dungeon_door.gd: `is_open, hinge_x` are `@export`. `_ready` re-finds the `Hinge` and `Leaf` children.

Behaviour of the generated path is unchanged: t_handmap, t_dungeon_access and t_vehicles pass.

## Not baked / limitations (read before Phase 2)

1. **Ground loot and vehicle visuals are not in the files.** loot_item.gd and vehicle.gd build their model, collision and wheels in `_ready()`, so the bake strips those children (otherwise they would be built twice). In the editor, the 141 ground pickups and 10 cars appear as bare bodies at the right transform. At runtime they look and work as before. To see them in the editor, those scripts would need `@tool` or a placeholder.
2. **Signal wiring is runtime only.** register_loot() connections (picked_up / opened -> world) and `loot_by_id` are not serialised. The Phase 2 world script must walk groups `loot_item` / `loot_container` and register each node.
3. **DayNight** is a fresh day_night.gd node (sun, moon and environment are built in `_ready`), not baked.
4. **Terrain generator data** (flat pads, road beds) is not saved. Only its results are: meshes, collision, heightmap, groundmap and the road list (Markers meta `roads`). `road_distance` and `forest_density` are served from those by baked_terrain.gd; `is_clear` / `patch_at` have no baked equivalent.
5. **12 dungeon doorway models are saved as plain nodes**, not as glb instances, because their door leaf was moved into the door's Hinge. All other imported models are instances of their .glb/.gltf (2890 + 173 + 233 + 115).
6. **Imported sub-resources** (meshes and materials that the builders pulled out of models, e.g. the forest meshes in `scenes/world/props/vegetation/res/`) are copied out of the model files. Swapping the source glb does not update those copies. Each copied mesh carries meta `source_asset` = the .glb/.gltf it came from; tests/t_no_primitives.gd uses it to tell asset meshes from code-generated ones.
7. **Copied metadata**: HandWorld meta `footprints` / `citykit`, CityInteriors meta `rooms` / `placed` and Markers meta `roads` are derived lists. They do not follow nodes you move in the editor. (Vegetation has no copied list: it is read from the nodes.)
8. Zombie and skeleton spawners read the `zombie_spawn` / `skeleton_spawn` markers (same rows, same order as the old placements.json sections) via spawn_markers.gd.
9. Inline arrays left in .tscn: only 6-point roof hulls (ConvexPolygonShape3D) and the metadata lists above. No mesh or terrain arrays.

## Edit after the bake: every car is drivable (tools/edits/vehicles_edit.py)

All 41 static Kenney car models (props.tscn `KenneyDressing/<kind>_N`, buildings.tscn location / `HandWorld` cars and
their bake collider boxes in `<location>/Collision`) were replaced by drivable `Vehicles/Car_10..Car_50` (vehicle.gd,
exported `kind` = the Kenney model name), so vehicles.tscn now holds 51 cars and markers.tscn 51 `VehicleSpawns/Car_N`.
Spots were checked for car-on-car overlap (oriented footprints, 0.4 m gap), walls/props and uneven ground; the police
station cars stand in one nose-out row. Re-apply after a merge (text edits only, idempotent):
`python3 tools/edits/vehicles_edit.py` (`--check` = dry run). Re-plan spots (pre-edit scenes only):
`godot --headless --path . --script res://tools/edits/plan_vehicles.gd`. Verify: `tests/t_vehicles_all.gd`.
A re-bake brings the static cars back (the generator still places them); re-run the edit script afterwards.

## Scripted map clean-up (tools/edits/map_edit.py)

The baked scenes were later tidied by a re-runnable TEXT-edit script (no Godot re-save, small mergeable diffs):

```
python3 tools/edits/map_edit.py              # idempotent; --dry-run only reports
/home/kali/tools/godot/godot --headless --path . --script res://tools/edits/refresh_manifest.gd   # sync manifest counts
/home/kali/tools/godot/godot --headless --path . --script res://tools/edits/audit_world.gd -- /tmp/audit.json  # road / building / floating audit
```

- The location factory used a stretched `survival/box-large.glb` as the visual for every primitive that was not a wall
  panel or floor, so window sills, lintels, signs, beds, counters, pews, the bell tower, hay bales, shipping containers,
  shelf planks, parking lines and two whole car wrecks were cardboard boxes. They are now metal panels, KayKit beds and
  tables, graveyard benches / altar / hay bales, Kenney shipping containers and a dumpster, or removed (the box-built
  wrecks lost their colliders too). Cardboard stays only on the warehouse racks and in its corner crate stack.
- Church walls are KayKit stone, farm walls timber planks; outdoor slabs (police lot, forecourts, loading yard) asphalt.
- The steeple cross no longer floats 4.5 m above the tower; camp cardboard boxes became supply chests; 4 vegetation
  nodes were nudged off the road surface; small box/dumpster clusters were added under `<location>/MapDressing`.
- Counts after the pass: buildings.tscn 2415 model instances (was 2890), 984 building collision shapes (was 991).

## Church clean-up (tools/edits/church_edit.py)

Re-runnable TEXT edits on the Saint Brigid Chapel (`church_2`, buildings.tscn) and its loot containers (markers.tscn).
Run after map_edit.py; both are idempotent, and replaying map_edit.py then church_edit.py is a no-op on these scenes.

```
python3 tools/edits/map_edit.py && python3 tools/edits/church_edit.py     # --dry-run only reports
/home/kali/tools/godot/godot --headless --path . --script res://tools/edits/refresh_manifest.gd
/home/kali/tools/godot/godot --headless --path . --script res://tests/t_church.gd
```

- Pews: the graveyard `bench.glb` has its backrest on model -Z; map_edit.py had yawed it -90 deg, so all 10 pews faced
  the entrance. Pews now use yaw +90 deg (fixed in map_edit.py too): seats face the altar, 2 banks, 2 m centre aisle.
- Removed: 3 pumpkins (2 carved), 2 loose candles pushed into the back fence, a shovel-in-dirt clipping a headstone,
  and the 2 headstones standing in the graveyard gateway (plus their colliders in `church_2/Collision`).
- The graveyard iron fence was one model stretched 13 m / 4 m per run; it is re-tiled with 1 m segments (68).
- Gate pillars moved onto the fence line; the crooked pine that grew through the back wall moved into the empty corner.
- Church loot containers keep their contents: the altar chest (was a second altar stone in front of the altar) is a
  low wooden side cabinet with a stone top (graveyard `altar-wood`, a credence table) on the dais beside the altar
  (it was a KayKit domed treasure chest until the mapfix pass); 2 cupboards (shop shelves of cardboard) and the locker (arcade vending machine against
  a pew under a window) are KayKit storage trunks (kind "crate", collider fitted) by the vestry walls.

## Named locations read as real buildings (tools/edits/locations_edit.py)

Re-runnable TEXT edits on the 12 factory locations (buildings.tscn) and the church medkits (markers.tscn). Nodes are
matched by location type + local centre + size + current model; a second run reports nothing to change.

Full replay order after a merge or on fresh scenes (each script is idempotent; replaying the whole chain is a no-op):

```
python3 tools/edits/map_edit.py
python3 tools/edits/church_edit.py
python3 tools/edits/locations_edit.py          # --dry-run only reports
python3 tools/edits/vehicles_edit.py           # independent of the three above (cars only)
/home/kali/tools/godot/godot --headless --path . --script res://tools/edits/refresh_manifest.gd
/home/kali/tools/godot/godot --headless --path . --script res://tools/verify_bake.gd
```

- **Church gate**: the two 1.5 m gate pillars (their colliders cut into the iron fence colliders, t_kenney) now flank a
  new opening in the churchyard's street-side stone wall: the 3 wall pieces in front of the back gate are removed with
  their colliders, so the iron-fence gate (urns either side) opens onto the road. The memorial cross moved beside it.
- **Floors** (were deck planks with gaps: grass showed through): stone flags in the church (+ a plain underlay that
  closes the KayKit tile joints), solid boards in farmhouses / barns / on the altar dais, smooth concrete in hospital,
  police, gas stations and warehouse.
- **Flat roofs** (hospital, police, gas-station shop and canopy, church vestibule; were gappy planks): KayKit ceiling
  tiles (dark top, ceiling underside).
- **Gable roofs** (church, warehouse, farmhouse, barn; were one stretched open rafter frame): two closed slopes (dark
  ceiling tiles on church / farmhouse, corrugated metal on barn / warehouse) + closed gable triangles (two
  `tile-slantHigh` wedges per end) under `<loc>/Roof*/Tiles`. The convex roof collider is unchanged; doors untouched.
- **Walls**: hospital and gas stations rendered plaster (`tile-low` on edge), police brick outside / plaster inside;
  farm walls solid vertical boards. The corrugated shed panel (it shimmered at range) stays only on the warehouse.
- **Lots**: police lot and forecourts were 2 m `road-square` tiles (white kerb grid, sunken asphalt under the grass):
  one raised asphalt surface each (+5 bay lines at the police). The warehouse yard's outer half lies under a road bed
  (terrain up to 0.4 m above the pad), so it gets a concrete apron along the building only.
- **Police fence**: the farm rail fence is a low brick wall (1 m, same gate gaps); its colliders were lowered to match.
- **Church medkits** (Loot_38/39/40) moved off the aisle to the floor by the walls. Every medkit pickup now shows a red
  first-aid case (`mini/aid-defibrillator-red.glb`, scripts/world/pickup_visuals.gd) instead of an open cardboard box.
- Model sizes: `tools/edits/model_bounds.json` (re-dump with `tools/edits/dump_bounds.gd`). Picking models:
  `tools/edits/r_lineup.gd` (labelled render grid), `tools/edits/probe_models.gd` (AABB + top/bottom vertex centroids).
- tests/t_r5_walk.gd: the warehouse used to be "unreachable" only because the terrain at its yard entrance is 0.4 m
  above the warehouse origin and the test capsule floated a fixed 0.2 m above the origin (inside the terrain). The
  capsule now follows the terrain where it rises above the pad; police, warehouse and church pass (all loot reachable).

## Zombie population (runtime)

Fixed, no respawning: at world load the host places `ZombieSpawner.POPULATION[1]` = **200** zombies on the classic
world's 253 zombie spawn markers (`scripts/zombies/spawner.gd`, the one setting to change), each 60 m cell getting its
share of the markers (inner ring < 100 m ~14, 100-170 m ~56, outer ~130), none within 45 m of a player spawn. Nothing
is added later (no timer, no nightfall horde, no refill); kills are permanent; far zombies go dormant instead of being
despawned. Dungeon skeleton guards: one per `dungeon_skeleton_spawn` marker, spawned once when a player first comes
within 40 m, never respawned.
