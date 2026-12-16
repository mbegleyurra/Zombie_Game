# Dead Acres 3 — baked world (scenes/world3)

A third world (world_id 3, the menu default) whose layout is modelled on a real Midwestern county seat, Albia, Iowa:
a courthouse square in the middle of a platted grid, a business district on the four streets round the square,
older houses on the grid blocks around it, post-war subdivisions of curving streets and cul-de-sacs grown out along
the roads, a highway commercial strip at the east edge of town, a railroad with a depot and a grain elevator south
of downtown, a creek and woodlots on the west side, and gravel section roads with farmsteads and fields outside.
It uses only the Dead Acres 2 building / prop / interior kits. World 2 (`scenes/world2`) and the classic world are
unchanged and still selectable.

## Choosing the world

- **Main menu**: "World:" picker — *New World (Dead Acres 3)* (default), *Dead Acres 2*, *Classic World*.
- **Command line**: `--world=3|2|1`. **Multiplayer**: the host sends its choice to clients (`network.gd _rpc_world`).
- Runtime: `main.gd` sets `world.baked_scene = WORLD3_SCENE`; `world.world_id` is 3. The zombie population is
  400, as on world 2 (`main.gd` sets `spawner.population_override`).

## Regenerating

```
godot --headless --path . --script res://tools/bake_world3.gd           # ~90 s, rewrites scenes/world3/baked/*
godot --headless --fixed-fps 60 --path . --script res://tests/t_world3.gd
xvfb-run -a -s '-screen 0 1280x720x24' godot --path . --resolution 1280x720 --script res://tests/r_w3_views.gd -- /abs/outdir
```

WARNING: re-baking OVERWRITES hand edits in `scenes/world3/baked/*.tscn`.

## Where things are

- `tools/worldgen3/w3_layout.gd` — the plan: grid lines, block uses, level plats, road network (highways, section
  roads, subdivision streets), rail line, creek. Edit this to change the town.
- `tools/worldgen3/w3_terrain.gd` — terrain (extends the Dead Acres 2 solver): one smooth, grade-limited road-surface
  field that every road follows, level junction plateaus, level plats downtown / strip / parks.
- `tools/worldgen3/gen_world3.gd` — roads, sidewalks, street furniture, boundary, zombie spawns (extends gen_world2).
- `tools/worldgen3/w3_town.gd`, `w3_homes.gd`, `w3_country.gd` — town sites, houses, rail / farms / fields / woods.
- `tools/bake_world3.gd` — the bake (extends `tools/bake_world2.gd` with world3 paths and world_id 3).
