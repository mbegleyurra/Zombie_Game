# Developer mode

Cheats and debug tools for testing Dead Acres. Off by default.

## Turning it on

| How | When it works |
| --- | --- |
| **F3** in game | Debug builds: editor runs, `godot --path .`, debug exports |
| `--dev` command-line flag, e.g. `godot --path . -- --dev` | Same builds. Dev mode is on as soon as you're in a game |
| Project setting `dead_acres/dev_mode/auto_enable = true` | Same as `--dev`, set in project.godot |
| Exported **release** builds | Only if `dead_acres/dev_mode/allow_in_release = true`. Defaults to false, so F3 and `--dev` do nothing in a shipped game |

When dev mode is on, a red **DEV MODE** tag sits at the top of the screen and lists the active cheats.

**Multiplayer:** dev mode works in solo and host games only. A client can't turn it on, and it switches off when you join someone else's game. The host owns zombies, spawning, time and vehicles, so all cheats run there. Cars you spawn are created on every connected peer. Players who join later don't get them.

## Keys (while dev mode is on)

| Key | Action |
| --- | --- |
| F3 | Dev mode on/off. Turning it off resets every cheat |
| ` (backquote) | Open/close the dev panel. The mouse is released while it's open. Esc also closes it |
| F5 | God mode: no damage, and health, food and water stay full |
| F6 | Noclip/fly: WASD moves along the camera direction, Space up, Ctrl down, Shift 4x faster, no collision |
| F7 | Infinite ammo, no reloading: magazines stay full and chambered |
| F8 | Debug overlay: FPS, draw calls, position, yaw/pitch, speed, time, zombie count, node count |
| F9 | Spawn one zombie 7 m in front of you |
| F10 | Kill all zombies (and skeletons) |

## Dev panel (`)

- **Player:** god mode, noclip, infinite ammo, movement speed x0.5 / x1 / x2 / x4 / x8. The speed setting also applies to noclip.
- **Items:** all weapons, 200 rounds of every ammo type, medkits/food/water/planks/scrap, one of every item. You get a large backpack first. If the grid is full, items are added anyway.
- **Zombies:** spawn 1 or 5 in front of you, kill all, turn the spawner on/off.
- **Time of day:** 00:00, 06:00, 09:00, 12:00, 18:00 and 21:00, plus pausing the clock.
- **Vehicles:** spawn a drivable car of the chosen type in front of you, facing the way you look. Teleport to the nearest vehicle.
- **Debug:** the overlay, and collision shapes drawn for everything within 35 m. Terrain-sized shapes are skipped.
- **Teleport:** one button for each named location. The list comes from Markers/Locations.

## Files

- `scripts/dev/dev_mode.gd`: the `DevMode` autoload. It holds the state, hotkeys and cheat API.
- `scripts/dev/dev_panel.gd`: the UI (tag, overlay, panel).
- `scripts/dev/dev_collision_view.gd`: draws the collision shapes.
- Hooks in `scripts/player/player.gd`: `dev_god` (`_hurt` ignores damage), `dev_noclip` (normal movement is skipped), `dev_speed_mult`.
- Tests: `tests/t_dev_mode.gd` (headless) and `tests/r_dev_panel.gd` (screenshots, run with xvfb-run).
