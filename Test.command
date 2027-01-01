#!/bin/bash
set -eu
DIR="$HOME/Library/Application Support/bunrecord/bridge-v1"
echo "bunrecord 0.6 bridge diagnostic (read-only)"
echo "Open Photoshop > Plugins > bunrecord Bridge > Connection status."
if [[ -f "$DIR/bridge.json" ]]; then echo "Bridge folder: FOUND"; else echo "Bridge folder: NOT FOUND"; fi
if [[ -f "$DIR/ready.json" ]]; then
  NOW=$(date +%s)
  MOD=$(stat -f '%m' "$DIR/ready.json")
  if (( NOW - MOD < 15 )); then echo "Plugin heartbeat: RECENT"; else echo "Plugin heartbeat: STALE"; fi
else
  echo "Plugin heartbeat: NOT FOUND"
fi
echo "If you just connected, wait a few seconds and run the test again."
read -r -p "Press Enter to exit…" _
