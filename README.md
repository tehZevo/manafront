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
./run.sh host [mode] [nobots] # listen server, you play too (mode: koth | ctf | siege)
./run.sh join [addr]   # join (default 127.0.0.1)
./run.sh server [mode] [nobots] # headless dedicated server
./run.sh duo [mode] [nobots]  # host + client window, for local multiplayer testing
```

Port: UDP 24680.

## Controls

| Action | Input |
| --- | --- |
| Move | WASD |
| Look | Mouse |
| Jump | Space |
| Fire | Left mouse (hold for automatic fire) |
| Movement / buff ability | Shift |
| Ability | E |
| Alt ability / barrier / aim down sights | Right mouse: the hero's alt ability or barrier if it has one, otherwise aim down sights (closer camera, zoom, slower movement) |
| Reload | R (also automatic when empty) |
| Ultimate | Q (when charged) |
| Swap hero | 1 / 2 / 3 / 4 (respawns you at your base) |
| Release / grab mouse | Esc / click |

## Teams

Ember (orange) vs Tide (blue). New players join the smaller team. There's no friendly fire, and teammates walk
through each other (enemies still block). Reloading shows a ring around the crosshair. When you're hit, the screen
edges flash red (stronger for bigger hits) and a red arc around the crosshair points at whoever hit you.

## Heroes

Heroes are data files in `data/heroes/`, weapons are in `data/weapons/`, and ability kinds are listed in `scripts/ability_data.gd`.

| Hero | Role | HP | Weapon | Shift | E | Right mouse | Q (ultimate) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Sprocket | Damage | 200 | Spark Rifle (automatic) | Blink Dash | Overcharge (faster firing, 4s) | Aim down sights | Arc Nova (160 damage to enemies within 9m) |
| Bulwark | Tank | 350 | Scatter Cannon (shotgun) | Rocket Leap | Fortify (half damage taken, 4s) | Shockwave (55 damage within 4.5m) | Iron Bastion (team takes 35% damage, 5s) |
| Thistle | Support | 175 | Thorn Pistol | Tailwind (team speed boost, 4s) | Bloom Pulse (heal 70 nearby) | Aim down sights | Overgrowth (healing zone, 60 HP/s, 5s) |
| Palisade | Tank | 400 | Breaker Cannon (heavy single shot, 40) | Charge | Slam (45 damage within 5m) | Hold: Barrier | Seismic Crash (120 damage within 8m) |

**Palisade's Barrier:** hold right mouse to raise a hologram wall in front of him. It has 600 HP of its own and
soaks all enemy fire from the front (bullets, minions, tower lasers, novas) for him and anyone behind it;
teammates shoot through it. He moves at 65% speed and can't shoot while it's up. Lowered, it recharges at
120 HP/s after 1.5s. If it breaks it can't be raised again until fully recharged. Tune with `shield_max`,
`shield_regen` and `shield_regen_delay` in the hero file.

Every weapon has damage falloff: full damage up close, fading to a fraction at long range (Spark Rifle: full to
18m, 35% at 38m+. Scatter Cannon: full to 7m, 25% at 18m+. Thorn Pistol: full to 22m, 45% at 42m+. Breaker Cannon: full to 10m, 30% at 25m+). Tune with
`falloff_start`, `falloff_end` and `falloff_min` in the weapon files.

There's no sprint; base move speeds are about 12% higher instead. To give a hero a right-mouse ability, set
`ability_alt` in its hero file (that hero then loses aim down sights).

**Ult charge:** 1 point per damage dealt (to heroes, minions, or buildings) or health healed, plus 5 points per
second. Sprocket needs 1000 points, Bulwark 750, Thistle 1250 and Palisade 900. Charge is kept through death but lost on hero swap.

## Game modes

Matches rotate KOTH → CTF → Siege. Each starts with a 3-second pre-round showing the mode's name and goal,
with a beep on the last three seconds. You can look around and swap heroes but can't move, shoot or use abilities
(change the length with `--preround <seconds>`). The end screen shows for 8 seconds, then the next mode starts.

- **King of the Hill:** the gold center platform is the point. Stand on it without enemies to capture it (8s alone; each extra teammate adds 25% speed, up to 2x). The owning team
  scores 1 point per second while holding it, but not while it's contested. First to 60 wins, with a 5-minute limit.
- **Capture the Flag:** each team's flag sits in its corner. Grab the enemy flag and bring it to your own flag's
  base. Your flag must be at home to score. Dropped flags return after 10s, or right away if a teammate touches them.
  First to 3 wins, with an 8-minute limit.
- **Siege:** a long one-lane map (built next to the arena at x = 200). Each team has two lane towers (1500 HP,
  never shielded), staggered 34 m apart so no spot is in range of two at once, two smaller base turrets flanking
  the base (1000 HP, shielded while either lane tower stands) and a base (2500 HP,
  shielded while either base turret stands). Towers, turrets and bases lock a continuous laser onto the closest enemy
  (hero or minion) in range and in sight: 40 / 30 / 65 damage per second. Minion waves (6 per team) spawn every 25s,
  walk the lane, and fight the nearest enemy: minions first, then buildings, then heroes. Kill the enemy wave to push
  your own minions forward. Destroying the enemy base wins. At the 15-minute limit, more buildings destroyed wins,
  then more total building health. A sidebar on the left shows every building's health bar by team (dimmed =
  shielded) and the next-wave timer.

## AI heroes

Matches are 6v6. Bots fill every slot humans aren't using: when a human joins, they go to the team with fewer
humans and a bot on that team leaves; when they leave, a bot takes their place. Turn this off with the menu checkbox,
`--no-bots`, or the `nobots` argument to `run.sh`. Bots run on the server (`scripts/bot_brain.gd`). They walk the navmesh to the current objective (the point, a flag or flag
carrier, or behind their frontmost minion in Siege), shoot the nearest visible enemy (heroes, then minions, then
buildings), and use abilities and ultimates with simple rules based on each ability's kind.

## Pathfinding

The server bakes a navmesh from the maps' collision when hosting (`Arena/NavRegion`, about 50 ms). Minions and
bots follow it with `NavigationAgent3D`.

## Sounds

All sound effects are synthesized by `tools/gen_sfx.py` (numpy) into `assets/sfx/`, so there are no outside assets.
Tweak a sound in the script and re-run `python3 tools/gen_sfx.py`. `scripts/sfx.gd` plays them: `Sfx.play(name)`
for your own player and UI, `Sfx.play_at(name, pos)` for positional sounds. Covered: shots (one per weapon,
`fire_sound` in the weapon file), hit and kill confirms, bullets whizzing past you, reload, empty clicks, damage
taken, death, respawn, jump, landing, footsteps, every ability kind, ult ready, minion and tower shots, flag and point
events, buildings destroyed, and match start/end.

## Kill feed

The top-right feed shows eliminations, plus point captures, flag events, and buildings destroyed.

## Networking model

The server is authoritative for everything, movement included.

- **Your player:** the client sends its inputs every physics tick (`submit_inputs`: move, look, buttons, with a
  sequence number; the last 3 are repeated to cover packet loss). The server runs the same movement code on them.
  The client predicts locally so movement feels instant. Each server snapshot says which input it processed last.
  If the client's prediction for that input is more than 10 cm off, it snaps to the server state and replays the
  inputs since then.
- **Everyone else** (other players, bots, minions): clients render them about 6 ticks (100 ms) in the past and
  blend between the two server snapshots around that time (`SnapshotBuffer`, `NetClock`).
- The server also owns team, hero, health, ammo, effects and alive/dead (`ServerSync`), and runs all hit detection,
  abilities (dash and leap included) and objectives. Clients only request shots, reloads, abilities and hero swaps.
  Shots are checked for ammo and fire rate, then raycast from the character's head toward the client's crosshair
  point. Shots are lag-compensated (`scripts/lag_comp.gd`): the client sends the server tick it was seeing others at,
  and the server checks the shot against where players and minions were at that tick (up to 250 ms back), so you
  hit what was under your crosshair.

## Layout

- `scenes/main.tscn`: menu, networking, player spawner, match HUD
- `scripts/match.gd`: match flow, scores, timer, mode rotation
- `scenes/arena.tscn`: grey-box test map (CSG) with team spawns, KOTH point, and flags
- `scripts/koth_point.gd`, `scenes/flag.tscn`, `scripts/flag.gd`: objectives
- `scripts/structure.gd`, `scenes/minion.tscn`, `scripts/minion.gd`: siege towers, bases, and minions
- `scenes/player.tscn`, `scripts/player.gd`: character, camera, shooting, abilities, HUD
- `data/`: heroes and weapons (`HeroData`, `WeaponStats`, `AbilityData` resources)
