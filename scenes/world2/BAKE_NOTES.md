# Dead Acres 2 — baked world (scenes/world2)

A second, independent world built from scratch alongside the classic one (`scenes/world/*` is untouched). It is
generated once by a deterministic generator and baked into plain, editable scenes: every building, road piece, car,
tree, prop, loot node and marker is a real node you can select, move, copy or delete in the editor. Nothing is
generated at runtime.

## Choosing the world

- **Main menu**: "World:" picker above Play Solo — *New World (Dead Acres 2)* (default) or *Classic World*.
- **Command line**: `--world=2` / `--world=1` (e.g. `godot --path . -- --world=1 --solo`). Overrides the menu default.
- **Multiplayer**: the host's choice is `Net.world_id`; `network.gd` sends it to each joining client (`_rpc_world`,
  right before the welcome), so clients load the host's world.
- Scripts/tests that skip the menu (instance `scenes/main.tscn` directly) get the **classic** world unless they set
  `Net.world_id = 2` or pass `--world=2`, so every existing test keeps testing the classic world.
- Runtime: `main.gd` sets `world.baked_scene = WORLD2_SCENE` on `scenes/world/world.tscn` (world_builder.gd), which
  loads `scenes/world2/world2.tscn` with the same API as the classic world (locations, spawn points, loot registry,
  height queries). `world.world_id` is 1 or 2.

## Regenerating

```
cd <project>
godot --headless --path . --script res://tools/bake_world2.gd      # ~10 s, rewrites scenes/world2/baked/*
godot --headless --fixed-fps 60 --path . --script res://tests/t_world2.gd
```

WARNING: re-baking OVERWRITES hand edits in `scenes/world2/baked/*.tscn` (the bake clears `baked/res/` and the
sub-scenes first). The bake furnishes rooms with `tools/worldgen2/interiors.gd` (class `Interiors2`, the interiors
library) when that file exists, else with the small built-in fallback (`tools/worldgen2/w2_furnish_fallback.gd`).
Textures: `python3 tools/worldgen2/make_textures.py` (only if you change them; PNGs are committed in
`assets/world2/tex/`, then `godot --headless --path . --import`).

## Layout (metres; +X east, +Z south)

| Zone | Where | Contents |
|---|---|---|
| City centre | streets at x, z = -180, -120, -60, 0, 60, 120, 180 (12 m avenues with parking strips, 3 m sidewalks + kerbs, crosswalks, stop lines) | 36 blocks of 42 x 42 m lots (6 x 6) |
| Suburbs | 186..276: avenues continue outward (8 m streets, 2 m sidewalks both sides), middle ring street at +-245 (sidewalks both sides), ring road at +-282 (sidewalk on the town side) | 148 houses (3 plans; about a third without a detached garage; a few lots that fall away too steeply to the ring road stay empty) in three rows per band (facing the city edge, both sides of the middle ring) plus corner lots, 4 cul-de-sacs (Willow Court, Aspen Close, Birch Court, Maple Close); corner squares 186..239: Willow Park (player spawn, SW), Lincoln Park (NW), ball field (NE), trailer park (SE) |
| Farmland | outside the ring road to the map edge | country roads x = 0 / z = 0 with power lines and hedgerow trees, 8 farmsteads (two per country road, Bauer Orchard on its own county road), 68 fenced fields (wheat, corn, plowed, pasture with bales), 9 woods, creek with 2 culverts in the east |
| Edge | invisible walls at +-450 (`Props/Boundary/Wall_N/S/E/W`: StaticBody3D, collision only, 80 m tall); terrain continues to +-480; road-closed barriers + signs where the country roads leave; haze (`DayNight.fog_scale = 1.35`) | |

Map scale (agent/bigmap): 1.5x linear (2.25x area) over the old 600 m map (walls +-300, terrain +-320). Sizes of
streets, lots and buildings are unchanged; the extra room holds more blocks, streets, houses and farms. The 16
original landmark blocks are the inner 4 x 4 (block indices 1..4); the 20 new perimeter blocks:
(0,0) Elmwood Apartments (3 floors) · (1,0) Market Street Shops · (2,0) Ridgeview Offices + pawn shop · (3,0) North Side
Shops · (4,0) Birchwood Apartments · (5,0) Starlite Motor Inn (hotel) · (0,1) Union Street Shops · (0,2) Riverside
Apartments · (0,3) West End Shops (incl. Savings bank) · (0,4) County Offices + records · (5,1) Hillcrest Apartments ·
(5,2) Canal Street Shops · (5,3) Speedy Gas · (5,4) East End Shops · (0,5) South Side Shops · (1,5) Cedar Grove Apartments
· (2,5) Harbor Street Shops · (3,5) Lakeside Offices + insurance · (4,5) Willow Terrace Apartments (3 floors) · (5,5)
Valu Foods (grocery). Counts before -> after: city blocks 16 -> 36, buildings 167 -> 341, houses 64 -> 148, farms 5
(4 + orchard) -> 8, fields 26 -> 68, trees 683 -> 1645, vehicles 135 -> 242, locations 25 -> 48, zombie markers 300
-> 650 (`ZombieSpawner.POPULATION[2]` 220 -> 400).
Perf (r_world2_perf, software GL): world load 4.5 -> 9.2 s; street-level draw calls about +25 % (downtown 1861 ->
2323, cross street 2095 -> 2430) with small buildings (houses, garages, sheds) now drawn only within 300 m
(`vis_ranges.gd small_shell_range`); suburb / farm views unchanged (1403 -> 1675, 376 -> 381).

Inner city blocks (bx, bz from the north-west of the inner 4 x 4): (0,0) Saint Brigid's Church + graveyard · (1,0) Maple Court Apartments
(4 floors) · (2,0) Grand Hotel (3 floors) · (3,0) Fire Station No. 1 · (0,1) Fresh Mart Grocery + car park ·
(1,1) Town Square (memorial, benches) · (2,1) Main Street Shops: Rosie's Diner, Pharmacy, Hardware · (3,1) Police
Department + walled car park · (0,2) Oakwood Apartments (4 floors) · (1,2) St. Mary's Hospital (2 floors, ER +
ambulance bay) · (2,2) downtown towers · (3,2) Quik Gas (shop, canopy, pumps) · (0,3) downtown towers · (1,3) Town
Hall (2 floors) · (2,3) downtown towers · (3,3) Riverside Logistics Warehouse (loading dock, yard, trucks).
Farms: Miller, Pine Hill (N), Hollow Creek (E), Bauer Orchard (E, county road), Johnson, Walker Ranch (S), Cedar
Ridge, Henderson (W): farmhouse with porch, red barn, silo, fuel tank, hay bales, tractor + pickup, rail-fenced yard.

The 17 downtown towers (Kenney commercial kit) are closed facades (meta `closed`); every other building is enterable.

## Buildings

Each building is one node (`<location group>/<Name>`, or `Suburbs/House_N/House_N` + `Garage`):

- `Shell` (MeshInstance3D): outer walls, roof, parapet, trims — `Interior` (visibility range 70–140 m): linings,
  partitions, floors, ceilings, stairs — `Glass`: window panes — `Collision` (StaticBody3D, box shapes: walls between
  door openings, slabs, stair ramps, roof) — `Sign` (Label3D) — `Furniture/F<floor>_<room>`: what the interiors
  library placed.
- Metadata: `rooms` ([{name, kind, f, aabb (building-local inner room box), doors}]), `entrances`
  ([outside, inside] world points per exterior door), `footprint`, `floors`, `location_type`.
- Multi-storey buildings (apartments, hotel, hospital, town hall) have a scissor stair (two 4 m flights + landing,
  tilted box ramp colliders, railing on the top floor) in a 3 x 7.2 m stairwell next to the corridor.
- Moving a building node moves its meshes, colliders and furniture together. Wall shapes are baked meshes
  (`baked/res/meshes/*.res`, one surface per material); change them by editing the spec in
  `tools/worldgen2/w2_plans.gd` and re-baking, or replace the mesh.
- Materials are shared `.tres` files in `baked/res/mats/` (world-triplanar textures from `assets/world2/tex/`), so
  e.g. recolouring `siding_blue.tres` recolours every blue house.

## Files

| File | Contents |
|---|---|
| `world2.tscn` | Root `World` (meta world_id = 2): instances the 7 sub-scenes + `DayNight` (time 9:00, fog_scale 1.35). |
| `baked/terrain.tscn` | `Terrain` (script `scripts/world2/terrain2.gd`): 100 `Chunk_X_Z` (64 m, 2 m grid, generated LODs) with trimesh colliders made from the same triangles. Graded relief (see "Terrain" below): downtown level at 0, roads on their own smooth profiles, buildings on level pads, rolling farmland (about -3 .. +9 m). |
| `baked/roads.tscn` | `Road_NNN` (UV-mapped city / suburban / country textures, draped 2.5 cm over the graded ground) and `Junction_NNN` (on their level plateaus; crosswalks + stop lines in the city). No collision (the terrain under them is the road bed). |
| `baked/buildings.tscn` | Location groups `<type>_<id>` (meta loc_id / location_type / location_name) holding buildings + site work (car parks with bay lines, aprons, forecourt, graveyard, yards); `Suburbs/House_N`; `Downtown_N`. |
| `baked/vegetation.tscn` | `KayKitForest`: trees (meta kind = "tree", trunk collider) and bushes. Read by the map. |
| `baked/props.tscn` | `Sidewalks`, `StreetLights` (lamps + power lines), `TrafficLights`, `Signs`, `Yards` (fences), `Fields`, `Boundary` (walls, barriers). |
| `baked/vehicles.tscn` | `Vehicles/Car_N`: drivable `VehicleBody3D` + `vehicle.gd` (exported `kind`), group `vehicles`, same node setup as the classic `vehicles.tscn`. |
| `baked/markers.tscn` | `PlayerSpawns` (8, group player_spawn), `Locations` (group location: id/type/name/radius), `ZombieSpawns` (650, group zombie_spawn: index/roll/variant_seed), `VehicleSpawns`, `LootContainers` (loot_container.gd, baked contents, meta location / w2_table), `GroundLoot` (loot_item.gd). Root meta: roads, spawn_center, hand_footprints (map), footprints_exact, world_id, boundary. No skeleton markers. |
| `baked/res/` | meshes/, shapes/ (terrain + sloped-pad trimesh), mats/, heightmap.res (481 x 481, 2 m cells, origin -480; `terrain2.gd height_at` interpolates it on the mesh's own triangles), groundmap.res (map tint), bake_manifest.json (counts, `terrain_*` stats). |

## Runtime notes

- Zombie population (fixed, no respawning): at world load the host places `ZombieSpawner.POPULATION[2]` = **400**
  zombies on the 650 `ZombieSpawns` markers (`scripts/zombies/spawner.gd`, the one setting to change), each 60 m cell
  getting its share of the markers (city ~45 %, suburbs ~30 %, farmland incl. woods ~25 %), none within 45 m of a player
  spawn. Nothing is added later (no timer, no nightfall horde, no refill); kills are permanent. Far zombies go dormant
  (frozen beyond 85 m, hidden beyond 150 m) instead of being despawned. Move / add / delete `ZombieSpawns` markers in
  the editor to change where they stand; the count never exceeds the usable markers.
- Skeletons: there are no skeleton markers; `spawn_markers.gd` now reads the loaded world's markers scene
  (`use_scene`), so nothing falls back to the classic world's skeleton rows and no skeleton spawns in world2.
- Zombie spawn markers are outdoors (sidewalks, lots, yards, farmyards, fields) because the spawner seats a zombie on
  the highest ground under its marker.
- Loot: container contents are baked from world2 tables (`w2_ctx.gd TABLES`: residential, grocery, diner, pharmacy,
  hardware, office, fire_station + the classic police / hospital / warehouse / church / farm / barn / gas_station);
  each container's `table` names the closest classic table for editor re-rolls.

## Interiors (Interiors2 library)

Rooms are furnished by `tools/worldgen2/interiors.gd` (`Interiors2.furnish(holder, kind, room, doors, seed)`, 32 room
kinds, Kenney Furniture Kit + merged-box prims). Integration in `tools/worldgen2/w2_ctx.gd furnish_room()`:

- **Doors**: `doors[0]` is the room's main entrance for the library (church altar opposite it, vehicles park facing
  it). `w2_building.gd _add_door` therefore puts exterior doors first (spec order), then room-to-room doors.
- **Containers are the furniture**: every `loot_containers` entry names the piece that IS the container (fridge,
  wardrobe, gun rack, med cabinet ...). `adopt_furniture()` replaces that wrapper with a `loot_container.gd`
  StaticBody3D in place (same name/transform/metas, meta `furniture`), moves the model under its `Body` (darkened
  when searched) and uses the piece's fitted box as its collision; `label` gives the prompt ("Search Wardrobe").
  These containers live in `buildings.tscn` under `Furniture/F<floor>_<room>` and move with the building; only
  containers not tied to furniture stay in `markers.tscn/LootContainers`. loot_container.gd's stand-in models
  (vending machine for fridges/lockers) are not used for them.
- **Loot**: container contents roll the library's per-piece table (fridge -> food, med cabinet -> hospital, gun
  rack -> police); generic "wild" cupboards use the building's world2 table. Ground items use the library's concrete
  `item` id (count from the table's range); `category` is only a fallback.
- Equal-size box shapes are shared across the bake; `Interiors2.clear_cache()` runs after the bake.
- Room sizes were adjusted so every room gets sensible contents (library needs walkways + appliance clearances):
  apartment units = 4.4 m kitchen (doors at its bathroom end), 2.6 m bathroom (door in the far corner), 3.5 m
  second bedroom along the corridor, living room along the facade, main bedroom at the far end; house plan 1
  bathroom/hall 2.4 m; shop WCs 2.7 m; detached garage side door near the back corner (room for the car).
- Audit: `godot --headless --path . --script res://tests/a_world2_rooms.gd [-- report.md]` (pieces per room and
  kind, rooms with <= 1 piece, missing essentials: toilet, fridge, bed, altar, car in garages ...). The bake
  manifest also carries `room_audit`. Probe one room: `tools/worldgen2/probe_room.gd -- kind sx sz "x,z;x,z" [seed]`.
- Renders in the world: `tests/r_world2_interiors.gd` (xvfb) — each landmark room from its main door, from above
  the furniture, and an orthographic plan view.
- Containers test: `tests/t_world2_furniture_loot.gd` (model under Body, no stand-in, collision, prompt, interact ray,
  search darkens + drops contents).
- Draw calls: `scripts/world2/vis_ranges.gd` culls whole rooms (furniture + the pickups lying in them) while the
  camera is in the same building on another storey, or beyond `room_range_inside` (10 m, same building) /
  `room_range_outside` (24 m); small pieces standing on furniture and shelf books end at `clutter_range` (9 m).
  r_world2_perf (llvmpipe) before -> after the real interiors: downtown 1654 -> 1630, street_cross 1625 -> 1836,
  suburb 975 -> 920, inside_apartment 1960 -> 2045 draw calls (without the room culling: 2067 / 3135 / 2432 / 5889).

## Tester run 3 fixes (agent/w2fix)

- Lighting: every room / corridor / stairwell gets a ceiling fixture (emissive panel merged into the shell) and a
  hidden OmniLight3D (group `w2_light`, metas f / fy / kind / base_energy / flicker; 957 lights). Street lamps:
  emissive lens + ground pool merged into `StreetLights/LampLenses|LampPools` and a hidden SpotLight3D each
  (`w2_street_light`, 143). `scripts/world2/lights2.gd` (node `Lights2` in world2.tscn) turns on the 8 room lights
  nearest the camera (same building + storey when indoors, corridors / stairs weighted first) and at night the 6
  nearest street lamps; fixture emission follows DayNight. gl_compatibility: <= 8 omni per mesh, no shadows.
- Indoor vehicles: `W2Ctx._drivable_vehicles` replaces every vehicle prop the library parks (garage, fire bay,
  barn) by a vehicle.gd car (metas `indoor`, `room`; group `vehicles`), nose toward the door. `_clear_lanes` removes
  library pieces in the strip in front of each car (and the loot / containers on them) and any piece within 0.55 m
  of an exterior door centre. Probe: `tests/t_w2_driveout.gd` (every indoor car drives its length + 2.5 m out).
- Door zones: 4.5 m clear zone in front of every exterior door (`Markers` meta `door_zones`); cars / trees / props
  are refused there (rejects logged in the manifest `car_rejects`).
- Room kinds passed to Interiors2 (fall back via `W2Ctx.KIND_FALLBACK` until the library knows them):
  church_vestry, hardware_store, police_briefing, fire_bunks, townhall_chamber / townhall_records /
  townhall_reception, commercial_kitchen (diner + hotel kitchens), laundry (hotel), public_wc (shop / warehouse /
  gas WCs), staff_room (hospital + fire station offices).
- Layout: 5 farms (Bauer Orchard on its own county road), varied farmsteads, fields trimmed around obstacles
  (`_fit_field`), suburbs with offset lots + cul-de-sacs, NE ball field, SE trailer park, downtown storefront blocks
  on paved plazas. Trees: Quaternius Ultimate Nature (CC0, `assets/quaternius_nature/`), trunks >= 2.4 m apart and
  >= 8 m inside the boundary; runtime ranges tree 200 m / bush 85 m (vis_ranges.gd).
- r_world2_perf (llvmpipe) before -> after: downtown 1630 -> 2081, street_cross 1836 -> 2659, suburb 920 -> 1659,
  farm 339 -> 423, inside_apartment 2045 -> 2243, aerial_city 1924 -> 2459 draw calls (17 more buildings, fixtures,
  688 trees vs 387, 74 more cars); frame_ms unchanged within llvmpipe noise.

## integrate6 (w2fix + w2rooms)

- Indoor vehicles now come from the Interiors2 contract: `furnish()` returns `vehicles` [{pos, yaw, heading, kind,
  key, size, door}] (holder-local) and instances no vehicle props. `W2Ctx._drivable_vehicles(holder, building, res)`
  makes one vehicle.gd car per record: rotation.y = building yaw + `heading`, class from `kind` (sedan / suv /
  firetruck / tractor) with body-style variants inside the class (`VEHICLE_VARIANTS`: sedan -> sedan /
  hatchback-sports / sedan-sports, suv -> suv / suv-luxury). Any stray vehicle prop is dropped
  (`vehicle_props_dropped`). 72 indoor cars (64 garages: 26 sedan-class / 38 suv-class, 2 fire trucks, 6 tractors).
- Detached garages all share the spec name "Garage": their rooms got identical seeds (identical furniture, every car an
  SUV). `W2Ctx.name_seen` numbers repeated spec names and `_furnish` mixes the repeat index into the room seed.
- `_clear_lanes` post-pass (counts in manifest stats + lists `vehicle_lane_cleared`, `window_cleared`):
  vehicle drive-out strip (safety net: 0 pieces, the library keeps the lane), exterior door 0.55 m sweep, wide
  exterior doors (> 1.6 m: garage / bay / barn / double doors) keep the full opening x 1.2 m inside clear
  (`wide_door_cleared` 113: garage tyres / drums / chests, fire-bay lockers behind the pillar, barn planks; a removed
  furniture container drops its loot container too - the library names it by string), and wall-mounted
  pieces (>= 0.3 m above the floor, not on other furniture) that hang over a window opening are removed
  (`window_cleared` 142: wall cabinets, hoods, notice boards; w2_building records `win_boxes` per building).
- Detached garage door 3.0 -> 3.6 m (`Plans.garage`): Interiors2 parks the car up to 0.7 m off-centre to keep a
  walkway to the side door and an SUV clipped the 3.0 m frame (all 38 SUVs failed t_w2_driveout). The generator now
  checks every indoor car against its door width (`vehicle_door_tight`, 0).
- Interiors2 `_bathroom`: when the entry corridor eats the free wall of a small bathroom the toilet retries with
  relaxed corridors (8 apartment bathrooms had none).
- Perf (`scripts/world2/vis_ranges.gd`): interiors of small buildings (< 260 m2) 50 m, indoor parked cars 40 m while
  still in their building, room_range_outside 24 -> 18 m, tree_range 200 -> 160 m. vehicle.gd: a driverless car that
  stands still on its wheels for 1 s is put to sleep (it rocked on its brakes and crept ~2 cm/s forever, 135 awake
  bodies + ON_CHANGE sync traffic); collisions / a driver wake it (`tests/t_vehicle_park_sleep.gd`).
- r_world2_perf draw calls before -> after: downtown 2084 -> 1797, street_cross 2676 -> 2044, suburb 1626 -> 1335,
  farm 423 -> 365, inside_apartment 2302 -> 1944, aerial_city 2467 -> 2029. `tests/r_w2_drawcats.gd -- suburb`
  prints the per-category cost of a view.

## Tester run 4 fixes (agent/run4fix)

- Door clear corridors for EVERY door (exterior, side and interior): the interiors planner keeps 1.0 m x 2.5 m
  (main door) / 2.4 m (all other doors, was 2.0) free, and the generator re-checks it world-side
  (`w2_ctx.door_corridors` + `_clear_lanes`: floor furniture in a 1.0 x 2.4 m strip straight in from any door is
  removed; manifest `door_corridor_cleared`, 0 in this bake). Shallow rooms: the strip stops 0.65 m short of the far
  wall. Shop gondola rows are shifted (or dropped) so an aisle lines up with the entrance (`_rows_shift`,
  `_row_blocks_door`): no shelf dead ahead of the Quik Gas door. `_bathroom` places the toilet first.
- No fence across / in front of a doorway: every exterior door registers a 4.5 m approach strip
  (`ctx.door_approaches`); `rail_fence` / `panel_fence` leave a gate gap where they cross one (`ctx.fence_spans`,
  manifest `fence_door_gaps`: MachineShed side door, House_6, House_18).
- `tests/t_w2_doors.gd`: player capsule (r 0.35) walked through every room door from both sides (1532) and 4 m out
  of every exterior door; furniture / fence within 2.0 m = FAIL.
- New Interiors2 kinds (`tools/worldgen2/interiors.gd`, prims in `interiors/prims.gd`): `bookstore` (Books & Gifts),
  `bank_hall` + `bank_vault` (teller counter with glass screen, queue barriers, loan desks / vault door, deposit
  boxes; the bank has no back street door and no vault windows), `liquor_store`, `storeroom` (every shop back room
  and the hospital stores: stocked shelving, no till), `kiosk` (ball-field concession), `machine_shed` (Farm 22),
  `small_bathroom` (trailers: toilet, basin, shower). Fire station "office" is an `office` (it was a second
  kitchen-like staff room). `tests/a_world2_rooms.gd` checks essentials AND forbidden pieces per kind.
- ROAD CLOSED lettering is sized to fit the board face (2.2 m of text on the 2.44 m face).
- Interior metals no longer mirror the sky: prims cap metallic at 0.2 / roughness >= 0.55, w2 "metal" mats 0.2 / 0.6,
  pack materials with metallic > 0.2 (Kenney carpetBlue 0.5) get a non-metal override (`Interiors2._unshine`).

## Terrain (agent/terrain2)

Generator: `tools/worldgen2/w2_terrain.gd` (W2Terrain). The bake lays the world out twice: a **planning pass**
(`gen.planning`, no meshes / models / furniture) records every pad and ramp the ground has to be graded for, then
`W2Terrain.solve()` grades the heightfield and the real pass builds everything on it. Layout is identical in both
passes (deterministic RNGs, occupancy only), so nothing else moved.

- **Natural ground** `natural(x, z)`: 0 downtown (|x|, |z| <= 128), mild undulation in the suburbs (about +-1.5 m),
  rolling farmland hills (3 noise layers, +-4 m, small 0.3-0.5 m bumps, rising ~1.8 m toward the edge), an east-west
  ridge across the south farmland (+4.6 m, the south road cuts through it) and a creek valley (-3.2 m swale + bed)
  crossing the east road and the orchard road (both on fill with box culverts). The two corner squares with the ball
  field and the trailer park (and their streets) are level at 0.
- **Roads**: every road is a straight line with its own longitudinal profile at 1 m stations (`W2Terrain.lines`):
  natural ground averaged across the road, slope-limited, three box blurs (smooth vertical curves), then re-blended
  onto level plateaus (+-7 m) at every junction; the limiter tightens until the final grade is <= 6.2 %. No crossfall.
  Ring junction heights come from the smoothed ground (+-1.3 m, corners +-2 m, neighbours <= 1.8 m apart). The
  country roads keep <= 2 % along the frontage of farms with short lanes; the orchard road is a level T.
  The road **core** (carriageway + sidewalks + 0.3 m verge; country 2.5 m shoulder) is exactly at the profile.
- **Pads** (`add_level`): every building outside downtown gets a level pad = footprint + 2 m on sides with a
  ground-floor door, `pad_min` elsewhere (house 1.5, garage 1.0), shrunk to stay 0.4 m clear of street cores.
  House + garage share the lot's level (`gen.site_h`): the natural ground's lean, 8-40 cm above the street, so the
  driveway (`add_street_ramp`, start edge follows the road's grade) stays under ~11 %. Garages on the left of a lot
  are mirrored so the side door faces the house. Farmsteads are one level core (yard + buildings) within 7 % of a
  lane ramp from the road shoulder. Cul-de-sac bulbs are level discs; the first cul-de-sac lots moved 1.5 m off
  the avenue sidewalk (a garage used to clip it).
- **Solve**: inside a core the ground is the constraint height (roads > ramps > pads > downtown). Outside, an
  inverse-distance (Shepard) blend of nearby constraints and the natural ground; each bank is
  `B = max(Bmin, 5 * |dh|)` wide, so cuts / fills slope at most ~19 deg (no cliffs).
- **Draping**: `W2Terrain.drape()` clips the terrain's own triangles to a polygon and lifts them (roads 2.5 cm,
  pads 3 cm, sidewalks 6 cm, fields 4 cm, lamp pools 11 cm), so a surface never dips under or floats over the
  ground; `drape_wall()` builds kerbs / skirts through the grid and diagonal crossings. Graded sidewalks collide as
  <= 6 m tilted boxes; sloped pads (driveways, lanes) get a trimesh collider. Level pads stay flat slabs at the pad
  height (bays / lines are pad-local).
- **Placement**: everything uses `gen.height()` = the solved grid on the mesh triangles (trees, props, fences, cars
  at the highest ground under their footprint + 6 cm, zombie / player spawns, lamps, signs, culverts).
- Probes: `tools/worldgen2/probe_roads2.gd [-- line names]` (per-road grade / cut / fill, profile tables),
  `probe_terrain2.gd -- out.png` (stats + hillshade), `probe_pad2.gd -- House_9 Garage` (ground round a building).
- Tests: `tests/t_world2.gd` terrain block (relief std dev / range / slopes, downtown level, road grade / bumps /
  crossfall on every centreline, road vertices on the ground, sidewalk probes, building pads level, door thresholds,
  parked cars resting on the ground, outdoor props / trees / spawns on the terrain); `tests/t_w2_terrain_drive.gd`
  (SUV drives all four country roads incl. the ridge cut and creek fill, and two off-road hill lines);
  `tests/r_w2_terrain.gd -- /abs/outdir` (xvfb renders).

- Results at bake time: range -3.25 .. 9.32 m inside the wall, std dev 1.69 m outside downtown, slopes <5 deg 68 %,
  5-10 21 %, 10-15 8 %, >15 2.5 % (field / ditch banks); roads max grade 6.0 %, max bump 0.011 m / 2 m, crossfall 0;
  max cut / fill 2.7 m (ridge / creek); 131 of 167 buildings dead level all round, the rest have one side banked
  down beside a lower neighbour (foundation band shows, <= 0.9 m); 8 doors got steps. Perf (r_world2_perf, xvfb):
  draw calls +3..6 % (street_downtown 1797 -> 1856, suburb 1346 -> 1406, farm 365 -> 369, aerial 2029 -> 2156),
  frame times within noise.

## Terrain 3 (agent/terrain3, tester run 7)

- **Doors**: `gen_world2._door_steps` now handles every ground-floor door (house doorstep slab or threshold slab as the
  landing). Where the landing stands more than `STEP_OK` (8.5 cm) above the ground in front, it builds visual concrete
  steps (risers <= 17 cm, 32 cm treads) over ONE tilted ramp collider through their nosings (<= 28 deg), and makes the
  threshold slab solid. The real player is a capsule CharacterBody without step-up logic: it climbs lips up to ~8 cm,
  so every step is a slope for it. Gas station: the office door lines up with the back door (you see into the shop).
  Test: `tests/t_w2_doors_player.gd` drives the REAL player (main.tscn, real W key events, no jump) into and out of
  every exterior door; garage / barn doors blocked by the parked vehicle use the free side lane beside it, garage side
  doors on a narrow passage are approached along the passage. Needs captured mouse input, so run it under xvfb with the
  dummy renderer (fast): `xvfb-run -a godot --rendering-driver dummy --audio-driver Dummy --fixed-fps 60 --path .
  --script res://tests/t_w2_doors_player.gd [-- log.txt [name filter]]` (~14 min for all 304 doors).
  `tests/x7_lip.gd` (tester probe) lists the biggest single step on every door approach.
- **Roads**: vertical curves are limited per line (`_curv_limit`): ring and country roads crest / sag radius >= 400 m
  (no airtime for the sports sedan at ~160 km/h; t_w2_terrain_drive drives all four ring sides at top speed), town
  streets >= 140 m. A free stretch between two level junction plateaus is rebuilt from clamped second differences with
  a least-norm correction that meets both ends; open ends track the target with a curvature-bounded follower. Ring
  junctions up to +-2.3 m (corners 3.0, neighbours <= 1.3 m apart); the cul-de-sacs are level with their T.
  `probe_roads2.gd` prints grade, cut / fill and the tightest crest / sag radius per line (`CHORD=1` env for 1 m).
- **Suburb relief**: `natural()` adds a long-wave swell (`n_sub`, about +-2.6 m) across the suburbs; avenues climb to the
  ring at up to 6 %. Lots stepping with a climbing street: each house / garage pad level is clamped to the lots graded
  before it (+-0.08 m + 0.6 x the gap, `w2_rural` / `_rect_gap`); `pad_room` leaves 1.3 m of bank per metre of level
  difference; the soil cap round a building may lower a higher neighbour's fringe by up to 0.55 m (its foundation band
  covers that); `_relax_cliffs` then limits any remaining step between unprotected grid vertices to 1.15 m (30 deg).
  Result: steepest outside the creek 58 % (t_world2 limit), 3.9 % of samples over 15 deg; 116 of 167 buildings on
  fully level ground (t_world2 now asks >= 68 %, was 75 %: more garages have one banked side on the slopes).
- **Ground shading**: `assets/world2/terrain2.gdshader` (ShaderMaterial, gl_compatibility): grass x vertex RGB (lusher
  in hollows / near the creek, drier on rises, ridge tops and farmland), dirt where vertex alpha says bare (steep banks,
  cut / fill along roads and pads, the creek's muddy margin) or the ground gets steep, rock on the steepest cuts.
  Vertex colours from `gen_world2._ground_tint` (relative height = grid minus a 26 m box blur).
- **Creek**: a meandering centreline (CREEK polyline + two sine waves, Chaikin-smoothed) with a carved channel
  (`channel_h`: 0.9 m flat bed, banks to 3.4 m, 1.05 m deep) on a bed profile that only falls downstream; where the
  valley floor would climb downstream it is lowered as a broad trough (`creek_depth`, `_vextra`). The water surface
  (`assets/world2/creek_water.gdshader`: murky green-brown, scrolling ripple normals, mostly opaque) is level across
  the channel, the banks hide its edges; no collider (walk in, drive over the culverts). Stones on the bed, mossy
  boulders, reed stands and grass tufts on the banks (Quaternius Ultimate Nature CC0: Rock_2/3/5, Rock_Moss_3, Grass,
  Grass_Short, Plant_3; recoloured, merged into one mesh per 120 m stretch). Culverts (`W2Terrain._carve_creek`,
  `w2_rural._culvert`): the headwall stands where the road fill has come down to 1.9 m over the bed, with a real
  1.6 x 1.2 m opening into a dark barrel, a closed end box + top slab behind it, flared wing walls, an apron and riprap.
  The map tint shows the creek as a blue line.
- **Fields**: wheat / corn are a continuous canopy draped over the field with a straight vertical edge all round
  (corn rows as thin two-sided walls inside); plowed furrows taper into the soil at the ends. No more sawtooth.
- **Map**: the baked ground tint carries a hillshade (light from the NW) - the M map and minimap show relief.
- Probes: `tools/worldgen2/probe_slopes2.gd` (slope histogram, t_world2's metric per zone, steepest cells).
- Renders: `tests/r_w2_terrain3.gd -- /abs/outdir` (creek, culverts, suburb climb, steep bank, fields, doors, aerials),
  `tests/r_w2_map3.gd -- /abs/outdir` (minimap + M map through main.tscn).

## Polish 2 (agent/polish2, tester run 8)

- **Culverts** (`W2Terrain._carve_creek`, `w2_rural._culvert`): the creek polyline runs straight and square to the road
  at both crossings (`CREEK` vertices, `CULVERT_AT`; the meander fades out within ~30 m), centred 1 m off a grid line.
  Round each crossing the road fill is a planar 1:`EMB_SLOPE` (1:2) embankment from the shoulder down to the natural
  ground; the headwall face is on the last grid line where that fill still stands over the lintel (east road and
  orchard road: 8 m from the road centre, headwall 2.2-2.4 m over the bed). One straight 1.6 x 1.2 m barrel runs
  under the road from headwall to headwall (daylight at the far end; water runs through it; floor / wall / roof
  colliders). The 3 terrain cells behind each headwall are left out of the terrain mesh (`W2Terrain.holes`); the
  culvert's `Cover` (terrain-shaded mesh on the uncarved embankment plane + trimesh collider) closes them. Weathered
  concrete (`culvert_concrete`, `culvert_stain`), no mud tint over the barrel. `t_world2` checks every culvert sits
  under a road with the creek through it (and every creek-road crossing has one). Culvert nodes carry meta `axis`
  ([crossing point, creek direction]), `faces`, `road`. Probe: `tools/worldgen2/probe_culverts2.gd`.
- **Country-road earthworks** (`W2Terrain._country_banks`): where only a country road shapes the ground, the soft
  Shepard bank becomes a planar 1:2 cut / fill bank with a crisp top / toe. Fields move their sides off banks steeper
  than ~15 deg (`w2_rural._off_banks`, 11 fields trimmed), so the cut stays bare beside the road with the fence on top.
- **Ground shader** (`assets/world2/terrain2.gdshader`): bare soil from vertex alpha (`gen_world2._ground_tint`: cut faces
  strongly, fills lightly - turf on them with worn patches, creek mud) + per-pixel slope, broken by procedural value
  noise; stones (`rock_face.png`) in patches on cut faces (UV2.x = cut depth) and steep ground; soil = `soil.png`
  (grit, pebbles). Both textures from `tools/worldgen2/make_ground_tex.py`. Hollow / crest grass tint slightly stronger.
- **Creek water** (`assets/world2/creek_water.gdshader`): murky green-brown, sky reflection (Schlick, rough 0.2) plus a
  little sky tint toward grazing angles, see-through over the shallow edges; lit, so it darkens at dusk / night.
- **Wheat** (`w2_rural._wheat_fins`, `assets/world2/crop_fin.gdshader`): canopy at 0.55 m under a crossed grid of
  alpha-scissored stalk cards every 0.55 m (`wheat_stalks.png`, `tools/worldgen2/make_crop_cards.py`), ears to 0.95 m
  swaying in a gusting wind, lit with an up-bent normal (no dark walls). The outer rows are part of the `Crop` mesh
  (clean straight edges at any distance); inner rows are a separate `Stalks` mesh drawn within 85 m. Corn unchanged.
- Renders: `tests/r_polish2.gd -- /abs/outdir` (culverts front / from road / side / aerial, ridge cut + creek fill at
  eye level day + dusk, creek water, wheat eye level + aerial edge).

## Sidewalks (agent/bigmap)

- Every city / suburban street side has exactly one sidewalk strip with its kerb on the road edge (ring road: town
  side only; cul-de-sacs and country roads have none). City blocks: `Block_<bx>_<bz>` rings (3 m); city edge
  streets' outer side: `Edge_*` (3 m); suburbs: `Sub_*` (2 m) run from the back of the `Edge_*` strip (or, on the
  outer side of the corner streets, from the corner junction) to the back of the ring road's inner sidewalk, which
  runs between the continuation road edges; `Corner_<sx>_<sz>` squares join the two corner streets' sidewalks round
  each outer city corner; cul-de-sac mouths cut the avenue sidewalk.
- Fixed (user report "multiple sidewalks on one side"): ring-corner strips overlapped (4 x 4 m2), the avenue
  sidewalk ran straight across both cul-de-sac mouths (on the carriageway, the kerb with road behind it), Willow
  Park's 49 m path ran parallel 2.8 m behind the street sidewalk (a second sidewalk), and 96 corner gaps (ring T
  junctions, outer city corners).
- Every strip carries meta `sidewalk` = [[Rect2, road dir], ...]; `Props/Sidewalks` carries `streets` (road
  segments with half widths), `walks` (sidewalk-paved pads) and `layout`. Rules in `tools/worldgen2/w2_sidewalks.gd`
  (overlaps, on carriageway, kerb off the road edge, stacked / parallel walks, gaps); probe
  `tools/worldgen2/probe_sidewalks2.gd [-- dump]` (generator, planning pass, ~7 s); `tests/t_world2.gd` runs the same
  check on the baked world; renders `tests/r_w2_sidewalks.gd -- /abs/outdir` (xvfb, ortho close-ups).

## Verify

- `tests/t_world2.gd` — world loads via main.tscn, landmarks, boundary (rays, walker, car), terrain, cars (kinds,
  overlaps, on pavement, settle), prop audit, every door walkable, stairs climbable, spawns, loot, zombies, map UI.
- `tests/t_w2_doors.gd` — capsule walk through every door (both sides) + 4 m out of every exterior door.
- `tests/t_w2_doors_player.gd` — the real player walks into / out of every exterior door (xvfb, see Terrain 3).
- `tests/t_world2_select.gd` — menu default + picker, host -> client world propagation (2 processes).
- `tests/r_world2_shots.gd` (xvfb) — aerial / landmark / street / interior / farm / edge screenshots.
- `tests/r_world2_perf.gd` (xvfb) — node count, draw calls per viewpoint (`-- 2` or `-- 1` for the classic world).

## Character spawns

Players pick Hillbilly / City Folk / Suburbs before a game (`scripts/player/characters.gd`); each starts (and respawns)
at its home, computed at runtime from the baked world by `scripts/world/character_spawns.gd` (cached as World meta
`character_homes`, the zone measures as `character_zones`). No coordinates are hard-coded and no bake markers are
needed: everything is relative to the world, so a resized map (e.g. wall +-300 -> +-450) keeps working as long as the
zone order stays city -> suburbs -> farms -> edge and the data below is baked:

- Zones: town centroid = mean of the non-farm locations; **downtown** = the inner cluster of non-farm locations (split
  at the largest gap >= 40 m in their distances from the centroid; the corner parks / ball field / trailer park sit
  beyond it); **farmland** starts at the nearest `farm` location's distance minus its radius; the **suburban ring**
  is in between (at least 30 m wide). The **map wall** is the Markers meta `boundary` (Rect2), else the terrain HALF.
- **City Folk** (no gun): the downtown location within half the downtown radius of the centroid with the most loot
  (container entries + ground piles) within 60 m; spawn = the road point in front of it (leaning to the centre),
  clear of vehicles.
- **Suburbs** (M1911 + 18 x 9mm): suburban houses = nodes with meta `location_type = "house"` up to three levels
  under the world (`World/Suburbs/House_N/House_N`, front = its sibling `Walk`); classic world: the `house` rows of
  the `hand_footprints` meta. Of the houses in the ring (not within farm radius + 10 m of a farm), the 12 nearest the
  ring's middle are tried; the one whose street spot is nearest the middle wins. Keep that node layout (or
  `location_type = "house"` on the house node) when the suburbs are rebaked.
- **Hillbilly** (Remington 870 + 10 x 12ga): road points every 4 m along the `roads` meta, all four co-op slots at
  least max(20 m, 8 % of the wall half size) inside the wall, on walkable ground (terrain normal y >= 0.93), no
  vehicle within 8.75 m; points within farm radius + 60 m of a farm first; the one farthest from the centroid wins.
  So keep a country road (or farm lane) running out towards the wall past a farmstead.
- Co-op: slot 0..3 of a home stand 2.5 m apart along the road (0, +2.5, -2.5, +5 m).
- Zombies: `ZombieSpawner._spawn_points` keeps the start population 45 m away from every character home (all slots).
- Check after a bake: `tests/t_spawn_loadout.gd` prints each home's place + source and checks the zones (city in
  central downtown, suburbs in the ring, hillbilly near the wall and past the farms, outward order, slots apart).
