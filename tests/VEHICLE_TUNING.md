# Vehicle tuning (agent/carfix)

Measured with `godot --headless --fixed-fps 60 --path . --script res://tests/t_vehicle_speed_look.gd` (flat floor;
turning uses a speed-holding throttle, full lock). "old" = commit 3d85f9d.

## Top speed (-25%) and 0-60 km/h

| kind | top old -> new (km/h) | 0-60 old -> new (s) |
|---|---|---|
| sedan / taxi | 171 -> 129 | 3.58 -> 4.42 |
| sedan-sports | 214 -> 161 | 2.87 -> 3.43 |
| hatchback-sports | 200 -> 150 | 2.85 -> 3.43 |
| race | 235 -> 177 | 2.23 -> 2.72 |
| race-future | 249 -> 187 | 2.27 -> 2.72 |
| police | 207 -> 156 | 3.30 -> 3.88 |
| suv | 161 -> 121 | 3.67 -> 4.48 |
| suv-luxury | 175 -> 131 | 3.73 -> 4.50 |
| van | 143 -> 107 | 4.28 -> 5.37 |
| ambulance | 157 -> 118 | 4.00 -> 4.92 |
| delivery (-flat) | 132 -> 99 | 4.22 -> 5.37 |
| truck (-flat) | 136 -> 102 | 4.48 -> 5.68 |
| garbage-truck | 104 -> 78 | 4.93 -> 6.52 |
| firetruck | 125 -> 94 | 4.65 -> 6.00 |
| tractor | 65 -> 49 | 4.20 -> never (top 49) |
| tractor-police | 75 -> 57 | 4.20 -> never (top 57) |
| tractor-shovel | 58 -> 43 | never -> never |

Reverse 12 -> 9 m/s. Engine force -25% (accel spec x0.75), so 0-to-top time stays about the same. Brakes unchanged.

## Turning (sharper)

Changes: steer lock +10-30% per kind, speed-sensitive steering target grip x1.5, steer rate 2.5 -> 3.5 rad/s
(full lock in ~0.17 s, same speed back to centre), front tyre grip 2.4 -> 2.8 (rear 2.7 -> 3.0). Anti-roll and yaw
assist unchanged. All kinds: min up.y 1.00, max slip <= 11 deg in full-lock turns.

| kind | radius @15 km/h (m) | 90 deg @40 km/h (s) | 90 deg @90 km/h (s) |
|---|---|---|---|
| sedan | 3.01 -> 2.59 | 1.88 -> 1.28 | 4.08 -> 2.73 |
| sedan-sports | 3.28 -> 2.85 | 1.67 -> 1.13 | 3.60 -> 2.42 |
| police | 3.77 -> 3.25 | 1.78 -> 1.20 | 3.85 -> 2.58 |
| race-future | 4.57 -> 3.96 | 1.63 -> 1.10 | 3.70 -> 2.48 |
| suv | 3.73 -> 3.19 | 2.08 -> 1.42 | 4.38 -> 2.93 |
| van | 5.29 -> 4.31 | 2.42 -> 1.63 | 5.28 -> 3.53 |
| ambulance | 5.39 -> 4.37 | 2.38 -> 1.62 | 5.17 -> 3.45 |
| truck | 7.71 -> 5.83 | 2.58 -> 1.75 | 5.57 -> 3.72 |
| garbage-truck | 7.51 -> 5.70 | 2.90 -> 1.97 | 6.00 -> (top 78 km/h) |
| firetruck | 7.48 -> 5.74 | 2.97 -> 2.00 | 6.32 -> 4.22 |
| tractor | 2.77 -> 2.53 | 2.68 -> 1.80 | - |

The Kenney cars are small (sedan 2.8 m long), so their turning circles were already under the 5.5 m asked for at
walking speed; they still got ~15% tighter.

## Control directions

- Steering: physics was right (A turns left), but the front wheel MESHES were turned by -steering, so A showed the
  wheels pointing right. Fixed in vehicle.gd `_spin_wheels`; tyre spin was already rolling forward.
- Free look: yaw was right in both views; the chase camera's pitch was inverted (mouse up looked down). Fixed; the
  car and on-foot look now share `Player.look_delta()`.

## Turning +25% (agent/polish)

Owner: "make the cars turn about 25%" (on top of the carfix numbers above). `vehicle.gd` `TURN_GAIN = 1.25`: every
kind's steer lock and speed-sensitive steering grip target are multiplied by it in `_build` (the SPECS table keeps the
carfix numbers), and `STEER_RATE` 3.5 -> 4.375 rad/s so full lock still takes ~0.17 s. Tyre grip, anti-roll, yaw assist
and engine untouched: top speeds are identical (max difference 0.0 m/s over all 20 kinds).

Average over all kinds: radius at 15 km/h x0.81, time to turn 90 deg x0.81 at 40 km/h and at 90 km/h (yaw rate
+23-25%). Stability in full-lock turns: min up.y 1.00 for every kind, max slip 13 deg (race cars at 40 km/h), no
spin-outs or rollovers. `t_vehicle_speed_look.gd` asserts radius <= 0.9x and 90-deg times <= 0.9x of the carfix
numbers (TURN_CARFIX), plus the old upright / no-spin checks.

Before = carfix (commit 6593a2c), after = agent/polish:

| kind | radius @15 km/h (m) | 90 deg @40 km/h (s) | 90 deg @90 km/h (s) | min up.y 40/90 | max slip 40/90 (deg) |
|---|---|---|---|---|---|
| sedan | 2.59 -> 2.11 | 1.28 -> 1.03 | 2.73 -> 2.28 | 1.00/1.00 | 4/0 |
| taxi | 2.55 -> 2.06 | 1.27 -> 1.02 | 2.72 -> 2.28 | 1.00/1.00 | 4/0 |
| sedan-sports | 2.85 -> 2.34 | 1.13 -> 0.92 | 2.42 -> 2.02 | 1.00/1.00 | 6/1 |
| hatchback-sports | 3.29 -> 2.64 | 1.15 -> 0.92 | 2.42 -> 2.00 | 1.00/1.00 | 7/1 |
| race | 4.49 -> 3.69 | 1.13 -> 0.95 | 2.40 -> 1.88 | 1.00/1.00 | 13/2 |
| race-future | 3.96 -> 3.20 | 1.10 -> 0.90 | 2.48 -> 1.90 | 1.00/1.00 | 13/2 |
| police | 3.25 -> 2.61 | 1.20 -> 0.97 | 2.58 -> 2.12 | 1.00/1.00 | 7/1 |
| suv | 3.19 -> 2.61 | 1.42 -> 1.17 | 2.93 -> 2.42 | 1.00/1.00 | 4/1 |
| suv-luxury | 3.67 -> 2.93 | 1.45 -> 1.18 | 3.12 -> 2.52 | 1.00/1.00 | 6/1 |
| van | 4.31 -> 3.42 | 1.63 -> 1.33 | 3.53 -> 2.83 | 1.00/1.00 | 6/1 |
| ambulance | 4.37 -> 3.43 | 1.62 -> 1.32 | 3.45 -> 2.77 | 1.00/1.00 | 6/1 |
| delivery | 4.34 -> 3.51 | 1.68 -> 1.38 | 3.43 -> 2.77 | 1.00/1.00 | 4/1 |
| delivery-flat | 5.32 -> 4.32 | 1.72 -> 1.40 | 3.50 -> 2.82 | 1.00/1.00 | 6/1 |
| truck | 5.83 -> 4.61 | 1.75 -> 1.42 | 3.72 -> 3.00 | 1.00/1.00 | 9/1 |
| truck-flat | 5.21 -> 4.23 | 1.75 -> 1.43 | 3.72 -> 2.98 | 1.00/1.00 | 7/1 |
| garbage-truck | 5.70 -> 4.61 | 1.97 -> 1.60 | - (top < 90) | 1.00/1.00 | 5/0 |
| firetruck | 5.74 -> 4.70 | 2.00 -> 1.63 | 4.22 -> 3.38 | 1.00/1.00 | 6/1 |
| tractor | 2.53 -> 2.07 | 1.80 -> 1.45 | - (top < 90) | 1.00/1.00 | 3/0 |
| tractor-police | 2.39 -> 1.97 | 1.83 -> 1.48 | - (top < 90) | 1.00/1.00 | 3/0 |
| tractor-shovel | 3.22 -> 2.74 | 2.18 -> 1.77 | - (top < 90) | 1.00/1.00 | 5/0 |
