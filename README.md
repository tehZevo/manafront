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
./run.sh host [mode] [bots]   # listen server, you play too (mode: koth | ctf | siege)
./run.sh join [addr]   # join (default 127.0.0.1)
./run.sh server [mode] [bots] # headless dedicated server
./run.sh duo [mode] [bots]    # host + client window, for local multiplayer testing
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
| Abilities | Q / E |
| Ultimate | F (when charged) |
| Swap hero | 1 / 2 / 3 (respawns you at your base) |
| Release / grab mouse | Esc / click |

## Teams

Ember (orange) vs Tide (blue). New players join the smaller team. There's no friendly fire.

## Heroes

Heroes are data files in `data/heroes/`, weapons are in `data/weapons/`, and ability kinds are listed in `scripts/ability_data.gd`.

| Hero | Role | HP | Weapon | Q | E | F (ultimate) |
| --- | --- | --- | --- | --- | --- | --- |
| Sprocket | Damage | 200 | Spark Rifle (automatic) | Blink Dash | Overcharge (faster firing, 4s) | Arc Nova (160 damage to enemies within 9m) |
| Bulwark | Tank | 350 | Scatter Cannon (shotgun) | Rocket Leap | Fortify (half damage taken, 4s) | Iron Bastion (team takes 35% damage, 5s) |
| Thistle | Support | 175 | Thorn Pistol | Bloom Pulse (heal 70 nearby) | Tailwind (team speed boost, 4s) | Overgrowth (healing zone, 60 HP/s, 5s) |

**Ult charge:** 1 point per damage dealt (to heroes, minions, or buildings) or health healed, plus 5 points per
second. Sprocket needs 2000 points; Bulwark and Thistle need 1500. Charge is kept through death but lost on hero swap.

## Game modes

Matches rotate KOTH → CTF → Siege. The end screen shows for 8 seconds, then the next mode starts.

- **King of the Hill:** the gold center platform is the point. Stand on it alone to capture it (6s). The owning team
  scores 1 point per second while holding it, but not while it's contested. First to 60 wins, with a 5-minute limit.
- **Capture the Flag:** each team's flag sits in its corner. Grab the enemy flag and bring it to your own flag's
  base. Your flag must be at home to score. Dropped flags return after 10s, or right away if a teammate touches them.
  First to 3 wins, with an 8-minute limit.
- **Siege:** a long one-lane map (built next to the arena at x = 200). Each team has an outer tower, an inner tower,
  and a base. They must be destroyed in that order; until then the next one is shielded. Towers and bases shoot the
  nearest enemy minion, otherwise the nearest enemy hero. Minion waves (4 per team) spawn every 25s, walk the lane, and
  fight the nearest enemy: minions first, then buildings, then heroes. Kill the enemy wave to push your own minions
  forward. Heroes deal half damage to buildings. Destroying the enemy base wins. At the 15-minute limit, more
  buildings destroyed wins, then more total building health.

## AI heroes

The host sets how many in the menu, or with `--bots N` / the `[bots]` argument to `run.sh`. Bots run on the
server (`scripts/bot_brain.gd`). They walk the navmesh to the current objective (the point, a flag or flag
carrier, or behind their frontmost minion in Siege), shoot the nearest visible enemy (heroes, then minions, then
buildings), and use abilities and ultimates with simple rules based on each ability's kind.

## Pathfinding

The server bakes a navmesh from the maps' collision when hosting (`Arena/NavRegion`, about 50 ms). Minions and
bots follow it with `NavigationAgent3D`.

## Kill feed

The top-right feed shows eliminations, plus point captures, flag events, and buildings destroyed.

## Networking model

- The **owning client** moves its character. Position and rotation sync through `OwnerSync`.
- The **server** owns team, hero, health, ammo, status effects, and alive/dead status (`ServerSync`). It runs all hit
  detection, abilities, and objectives. Clients only request shots, reloads, abilities, and hero swaps. Movement
  abilities (dash, leap) are applied by the owner once the server approves them. The server checks ammo and fire rate, then raycasts from the
  character's head toward the client's crosshair point.
- Movement is not cheat-proof yet. That needs server-side movement with client prediction, which comes later.

## Layout

- `scenes/main.tscn`: menu, networking, player spawner, match HUD
- `scripts/match.gd`: match flow, scores, timer, mode rotation
- `scenes/arena.tscn`: grey-box test map (CSG) with team spawns, KOTH point, and flags
- `scripts/koth_point.gd`, `scenes/flag.tscn`, `scripts/flag.gd`: objectives
- `scripts/structure.gd`, `scenes/minion.tscn`, `scripts/minion.gd`: siege towers, bases, and minions
- `scenes/player.tscn`, `scripts/player.gd`: character, camera, shooting, abilities, HUD
- `data/`: heroes and weapons (`HeroData`, `WeaponStats`, `AbilityData` resources)
