# Claim & Collapse

A roguelike area control deckbuilder. You lead one of five colonial powers through procedurally generated point-to-point maps. The cities you hold are the cards in your deck.

The game design lives in the project's design doc (core rules, card list, map generator spec). This repository holds the game, built in **Godot 4** (tested with 4.7.2) using GDScript.

## What's here so far

A **playable first version**: one nation (the Valdoro Crown, the conquistadors) and a full short run of three Ages.

- **Campaigns** on generated maps against an AI rival from one of the other four powers. Draw 5 cards, take 2 actions, settle, develop, fortify, besiege and raid. Most Prestige after 10 rounds wins, or take the enemy Capital. The rival shows its **Intent** on the map.
- **The run**: a route map per Age with campaigns, elite campaigns, ports, shipyards and court events, ending in a boss. Win cards and keep a city as a Colony card after each campaign. Lose a campaign and the run ends.
- Parchment look, drawn in code (no image assets yet).

| Battle | Route map |
| --- | --- |
| ![Battle](docs/screens/battle.png) | ![Route](docs/screens/route.png) |

The map generator and its debug viewer (`scenes/map_viewer.tscn`) are still here:

| Biome | Example (Age 2, seed 7) |
| --- | --- |
| Archipelago | ![Archipelago](docs/mapgen/archipelago.png) |
| Jungle | ![Jungle](docs/mapgen/jungle.png) |
| Great River | ![Great River](docs/mapgen/great_river.png) |
| Desert | ![Desert](docs/mapgen/desert.png) |
| Frozen Frontier | ![Frozen Frontier](docs/mapgen/frozen_frontier.png) |

## Running it

1. Install [Godot 4](https://godotengine.org/download) (the standard version, not .NET).
2. Open Godot, choose **Import**, and pick this folder's `project.godot`.
3. Press **F5** (Run). The main menu opens.

In a campaign: click a city ringed in gold to see what you can do there, use the other actions on the right, and press **End turn** (or **E**). Hover an action to see which cards it plays.

To open the map viewer instead, open `scenes/map_viewer.tscn` and press **F6**. Viewer keys: **N** new seed, **B** next biome, **A** next Age, **S** save the map as JSON.

## Command line

```sh
# Run all tests (exit code 0 = pass)
godot --headless -s tests/run_tests.gd

# After an intended generator change, refresh the saved "golden" maps
godot --headless -s tests/run_tests.gd -- --update-golden

# Generate one map as JSON
godot --headless -s tools/generate_map.gd -- --seed=48213 --biome=great_river --age=1 --out=out/map.json

# Generate many maps and report pass rates and link mixes
godot --headless -s tools/seed_sweep.gd -- --count=100

# AI plays both sides of many campaigns: win rates per power and action counts
godot --headless -s tools/sim_campaigns.gd -- --count=40 [--power=valdoro] [--age=1]

# AI plays whole runs as Valdoro
godot --headless -s tools/sim_runs.gd -- --count=5

# Plays campaigns through the battle screen's buttons to catch UI errors
godot --headless -s tools/ui_smoke.gd -- --count=2

# Screenshot a game screen (needs a display or Xvfb): menu, route, battle, reward, port, court
godot -- --screen=battle --seed=7 --turns=6 --screenshot=out/battle.png

# Screenshot the map viewer
godot res://scenes/map_viewer.tscn -- --seed=7 --biome=desert --age=2 --screenshot=out/desert.png
```

The first time, run `godot --headless --import` so Godot registers the scripts' class names.

## Layout

| Path | What it is |
| --- | --- |
| `data/mapgen.json` | All generator settings: map sizes per Age, one row per biome, name syllables |
| `src/mapgen/map_generator.gd` | The 10-step pipeline: shape, cities, links, Capitals, independents, stats, repairs |
| `src/mapgen/shape_mask.gd` | Each biome's land, sea, lakes and rivers |
| `src/mapgen/map_checks.gd` | Fairness and readability checks |
| `src/mapgen/graph_utils.gd` | Graph helpers (distances, planarity, separate routes) |
| `data/cards.json` | The five powers and every card: symbols, costs, effects |
| `data/rules.json` | Rule numbers: hand size, actions, rounds, siege leads, prices |
| `data/events.json` | Court events |
| `src/rules/` | Rules engine: `CardDB` loads the data, `GameState` runs a campaign (headless, no UI) |
| `src/ai/rival_ai.gd` | The rival: scores legal actions with a personality per power, announces its Intent |
| `src/run/run_state.gd` | The run: route map, campaigns, rewards, port, shipyard, court |
| `src/ui/` | Screens: `main.gd` (menu, route, rewards...), `battle_screen.gd`, `map_view.gd`, `card_view.gd`, `parchment.gd` (look) |
| `src/viewer/` | Debug map viewer |
| `scenes/` | `main.tscn` (the game) and `map_viewer.tscn` |
| `tests/` | Test runner and golden maps |
| `tools/` | Command-line scripts |
