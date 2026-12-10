#!/bin/bash
# Runs the polish-round regression set headless; one log per test in $1 (default /tmp/polish_logs).
# Usage: tests/run_polish.sh [outdir] [test ...]
cd "$(dirname "$0")/.."
G=/home/kali/tools/godot/godot
OUT=${1:-/tmp/polish_logs}
shift
mkdir -p "$OUT"
TESTS=${@:-"t_crosshair_accuracy t_blaster_guns t_core t_dev_mode t_inventory_ui t_respawn t_vehicles t_vehicles_all t_vehicles_mp t_vehicle_speed_look t_spawn_loadout t_siren smoke_test boot"}
for t in $TESTS; do
  case $t in
    smoke_test) args="--script res://scripts/player/smoke_test.gd" ;;
    boot) args="--quit-after 120" ;;
    *) args="--script res://tests/$t.gd" ;;
  esac
  ff=""; case $t in t_vehicles_mp) ff="" ;; t_vehicle*|t_siren) ff="--fixed-fps 60" ;; esac
  timeout 900 $G --headless $ff --path . $args > "$OUT/$t.log" 2>&1
  rc=$?
  nf=$(grep -c "^FAIL\|FAIL " "$OUT/$t.log")
  ne=$(grep -c "SCRIPT ERROR" "$OUT/$t.log")
  echo "$t rc=$rc fail_lines=$nf script_errors=$ne"
done
