# Notes for coding assistants

These notes apply to any AI coding tool working in this repo.

- Engine: Godot 4 (4.7.x), GDScript only. Keep everything plain text: scripts, scenes (`.tscn`), data (`.json`).
- Game data (biomes, cards, numbers) belongs in `data/*.json`, not hard-coded in scripts.
- Rules code (`src/mapgen/`, and later `src/rules/`, `src/ai/`) must not depend on nodes or rendering, so it runs headless in tests.
- Generation must be deterministic: the same seed, biome and Age always give the same map. Use only the seeded `RandomNumberGenerator` passed through the pipeline, never `randi()` or `randf()` globals.
- Before committing, run `godot --headless --import` once, then `godot --headless -s tests/run_tests.gd`. It must exit 0.
- If you change generator output on purpose, refresh golden maps with `-- --update-golden` and say so in the commit message.
- Warnings are treated as errors for type inference from Variants; give such variables an explicit type.
- Keep `.gd.uid` files in the repo; they are Godot's stable script ids.
