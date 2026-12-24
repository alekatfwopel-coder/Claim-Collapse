# Claim & Collapse

A roguelike area control deckbuilder. You lead one of five colonial powers through procedurally generated point-to-point maps. The cities you hold are the cards in your deck.

The game design lives in the project's design doc (core rules, card list, map generator spec). This repository holds the game, built in **Godot 4** (tested with 4.7.2) using GDScript.

## What's here so far

The **map generator** and a **debug map viewer**. Card rules, AI and the run structure come next.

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
3. Press **F5** (Run). The map viewer opens.

Viewer keys: **N** new seed, **B** next biome, **A** next Age, **S** save the map as JSON.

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

# Save a screenshot of the viewer (needs a display or Xvfb)
godot -- --seed=7 --biome=desert --age=2 --screenshot=out/desert.png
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
| `src/viewer/` and `scenes/` | Debug map viewer |
| `tests/` | Test runner and golden maps |
| `tools/` | Command-line scripts |
