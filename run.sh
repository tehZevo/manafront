#!/usr/bin/env bash
# Helper for running Manafront with the portable Godot in .godot/bin.
#   ./run.sh editor        open the Godot editor
#   ./run.sh               run the game (menu)
#   ./run.sh host [mode]   listen server, you play too (mode: koth, ctf or siege)
#   ./run.sh join [addr]   join a server (default 127.0.0.1)
#   ./run.sh server [mode] headless dedicated server
#   ./run.sh duo [mode]    host + one client window, for local multiplayer testing
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
GODOT="${GODOT:-$DIR/.godot/bin/Godot_v4.8-stable_linux.x86_64}"
case "${1:-}" in
  editor) exec "$GODOT" --path "$DIR" -e ;;
  host)   exec "$GODOT" --path "$DIR" -- --host ${2:+--mode "$2"} ;;
  join)   exec "$GODOT" --path "$DIR" -- --join "${2:-127.0.0.1}" ;;
  server) exec "$GODOT" --path "$DIR" --headless -- --server ${2:+--mode "$2"} ;;
  duo)
    "$GODOT" --path "$DIR" -- --host ${2:+--mode "$2"} &
    sleep 1
    "$GODOT" --path "$DIR" -- --join 127.0.0.1
    wait ;;
  "")     exec "$GODOT" --path "$DIR" ;;
  *)      echo "unknown command: $1" >&2; exit 1 ;;
esac
