# Manafront

Cartoony magitech, objective-based third-person hero shooter (KOTH, CTF, ...). Built with Godot 4.8.

## Setup

The engine isn't installed system-wide. Download the portable build into `.godot/bin` (gitignored):

```sh
mkdir -p .godot/bin && cd .godot/bin
curl -LO https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_linux.x86_64.zip
unzip Godot_v4.8-stable_linux.x86_64.zip && rm Godot_v4.8-stable_linux.x86_64.zip
```

Or point `GODOT=/path/to/godot` at any Godot 4.8 binary.

## Running

```sh
./run.sh editor        # open the editor
./run.sh               # menu (Host / Join)
./run.sh host          # listen server, you play too
./run.sh join [addr]   # join (default 127.0.0.1)
./run.sh server        # headless dedicated server
./run.sh duo           # host + client window, for local multiplayer testing
```

Port: UDP 24680.

## Controls

| Action | Input |
| --- | --- |
| Move | WASD |
| Look | Mouse |
| Jump | Space |
| Sprint | Shift (forward only; cancelled by aiming or firing) |
| Fire | Left mouse (hold for automatic fire) |
| Aim down sights | Right mouse (closer camera, zoom, slower movement) |
| Reload | R (also automatic when empty) |
| Release / grab mouse | Esc / click |

## Networking model

- The **owning client** moves its character. Position and rotation sync through `OwnerSync`.
- The **server** owns health, ammo, reloading, and alive/dead status (`ServerSync`), and runs all hit detection.
  Clients only request shots and reloads. The server checks ammo and fire rate, then raycasts from the
  character's head toward the client's crosshair point.
- Movement is not cheat-proof yet. That needs server-side movement with client prediction, which comes later.

## Layout

- `scenes/main.tscn`: menu, networking, player spawner
- `scenes/arena.tscn`: grey-box test map (CSG) with spawn points
- `scenes/player.tscn`, `scripts/player.gd`: character, camera, shooting, HUD
- `data/rifle.tres`: weapon stats (`WeaponStats` resource)
