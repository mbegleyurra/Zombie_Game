# Dismemberment overhaul (branch agent/gore)

## Model change
The Kenney Mini zombie (chibi, one bone per limb) could not lose a forearm or a shin. All zombie kinds now use
the Kenney **Animated Characters Survivors** model (CC0, downloaded from kenney.nl into
`assets/kenney/animated-survivors/`, License.txt included): one skinned mesh on a humanoid rig with
upper arm / forearm / hand, thigh / shin / foot, spine, neck and head bones, and two real zombie skins.

| kind | skin | build |
|---|---|---|
| walker | zombieA (torn brown shirt) | 1.74 m |
| runner | zombieC (dark skull shirt, dark hair) | 1.80 m, 10 % slimmer |
| bloater | zombieA tinted sick green | 1.80 m, 1.5x wide |

Animation is procedural (`scripts/zombies/zombie_rig.gd`: poses written in a character frame, independent of
the FBX Z-up bone axes); the pack's own clips are only idle/run/jump.

## Severable parts (`severed` bits, replicated)
head 1, upper arm L/R 2/4, thigh L/R 8/16, forearm L/R 32/64, shin L/R 128/256, torso (upper body off at the
waist) 512. The hit part comes from the shot line traced through the posed limb segments (first limb it
enters); limbs within 15 cm of a limb hit share the wound.

Thresholds are "trauma" (`Zombie.trauma_of`): damage x clamp(damage/45, 0.5, 2) so heavy rounds tear far more
than the same damage spread over several hits. Walker part HP: forearm 24, upper arm 34, shin 40, thigh 56
(runner x0.9, bloater x1.5). Head: a killing headshot, 90 % of max health of accumulated head damage, or one
150+ hit. Shotgun: a burst of 3+ pellets dumps its load on the limb at the centre of its impacts
(`_burst_shock`). Point-blank buckshot (100+ pooled torso damage) on a killing shot splits the body at the waist.

Measured (tests/t_dismember.gd): pistol 3-4 hits for an upper arm, 4-5 for a thigh; 7.62 takes a forearm in one
hit, a thigh in two; hunting rifle anything in one; shotgun at 5 m aimed at an arm takes it 11-12 / 12 (real
3.8 deg pellet cone through the physics), centre-mass at 5 m takes ~9 of 24 upper arms; at 20 m 0 / 12.

## Gore visuals (local per peer)
- The severed limb's own triangles are cut out of the body mesh and thrown as a RigidBody3D gib (sleeve, hand,
  shoe), along the shot with spin, with a torn-flesh cap + bone stub on its torn end and a short blood trail.
- Body stump: ragged flesh cap + splintered bone at the joint, follows the pose; arterial spurt pulses ~4 s
  (neck 6 s), then dribbles.
- Blood bursts + flesh chunks on sever, irregular blood pools under hits, a blood trail while a wounded zombie
  moves.
- Caps: 14 gibs (20 s life), 64 pools (90 s), 10 spurts.

## Behaviour by missing parts (server authority, every peer animates from `severed`)
| missing | behaviour |
|---|---|
| one hand / forearm | swings with the other arm only, -30 % damage, -10 % reach; stump flops |
| one whole arm | -35 % damage, -15 % reach, body leans to the lost side, bigger sway |
| both arms (any part) | no grabbing: bite / headbutt lunge only, reach 0.95 m, half damage, quick lunge, weak vs barricades |
| one leg or shin | hops on the good leg (x0.42 speed, surges each hop), arms out for balance, body over the good leg; falls easily (30 % per hit, random stumbles) and gets back up |
| both legs | crawls on its arms (army crawl, head up), x0.27 speed surging with each pull, low horizontal collision capsule (top 0.42 m), bites ankles: reach 1.25 m from the torso centre, 60 % damage |
| both legs + one arm | slower crawl (x0.18), 42 % damage |
| no arms, no legs | squirms in place (x0.05), 0.85 m bite for 35 % damage |
| head | dead; the headless body staggers 0.7 s with arms jerking, neck fountains, then collapses |
| torso split | dead; legs collapse, upper body flies off |
| leg shot while running (not severed) | 55 % chance to go down for 1.3-2 s; a fresh leg loss always knocks it down |

Limb hitboxes follow the arms (and the legs of a crawler) only while they stick out of the movement capsule, so
shots at outstretched hands land and a penetrating round is never counted twice for one body part.

## Multiplayer fix found on the way
Godot decides spawn visibility the moment a spawned node emits `ready`, inside the spawner's
`add_child`, i.e. before `ZombieSpawner._gate_visibility` ran. A peer that had joined but not yet built its
scene could get a zombie spawn packet for a spawner it did not have, which broke its replication cache for
every later zombie (t_r5_late "early joiner sees the zombies" failed intermittently before, reliably once
spawns got a little slower). `Zombie._setup_sync` now hides the synchronizer from not-ready peers itself.

## Tests
- `tests/t_dismember.gd` (new, headless): every part from a hit at that part, real limb gibs, stumps, decap,
  weapon thresholds incl. real shotgun pellets, hitboxes, behaviour per combination, crawler hunts and bites,
  caps, late-join replay.
- `tests/t_mp_gore.gd` (new, two processes): host severs, client reproduces (triangles, stump, gait, crawl shape),
  client's own shot travels to the host and comes back severed, decapitation replicates.
- `tests/r_dismember_render.gd` (xvfb): real shots through the weapon controller + side close-ups.
- Updated for the new model / thresholds: t_gore.gd, t_qa_motion.gd, t_kenney_walker.gd.

### Results (full set vs. untouched-branch baseline)
No new failures. t_gore 25/0, t_dismember 86/0, t_mp_gore 12/0, t_core 97/0, smoke_test 51/0, t_kenney_walker 14/0,
t_qa_motion 13/0, t_mp_real 12/0, t_r5_dmg 11/0, t_skeletons 59/0 (baseline 3 fails), t_r5_late 12/0 (baseline 1),
t_r4_mp4 49/0 (baseline 1), t_r3_mp_main 16/0 (baseline 1 + 192 script errors), boot 120 frames 0 script errors.
Unchanged pre-existing failures: t_r4_zombies 2 (runner shirt colour, bloater day/night mix), r4_test 2
(of baseline 3), t_kenney 8 (church/pickups/SpringArm checks), t_backpacks 2 (inventory UI).

## Screenshots
`~/Documents/gore_shots/final/`: A* shotgun blows an arm off (gib in flight, stump close-ups), B* rifle
decapitation (neck spurt), C* shin shot knock-down + one-legged hopper, D* legless crawler, E* armless biter,
F* squirming torso. Player views include the gun.
`~/Documents/gore_shots/kinds/`: walker/runner/bloater on the new model. `~/Documents/gore_shots/before/`: old model, before this branch.
