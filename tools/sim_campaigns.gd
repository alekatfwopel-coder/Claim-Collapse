extends SceneTree
## AI plays both sides of many campaigns. Reports win rates and typical scores.
##   godot --headless -s tools/sim_campaigns.gd -- --count=50 [--power=valdoro] [--age=1] [--verbose]

func _init() -> void:
	var count := 40
	var only := ""
	var verbose := false
	var age := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--count="):
			count = int(a.get_slice("=", 1))
		elif a.begins_with("--power="):
			only = a.get_slice("=", 1)
		elif a.begins_with("--age="):
			age = int(a.get_slice("=", 1))
		elif a == "--verbose":
			verbose = true
	var db := CardDB.new()
	var gen := MapGenerator.new()
	var powers: Array = db.power_ids()
	var wins := {}
	var games := {}
	var stats := {"len": 0.0, "pp": 0.0, "rp": 0.0, "capital": 0, "actions": {}}
	var biomes: Array = gen.biome_ids()
	for g in count:
		var a: String = only if only != "" else powers[g % powers.size()]
		var b: String = powers[(g / powers.size() + 1 + powers.find(a)) % powers.size()]
		if b == a:
			b = powers[(powers.find(a) + 1) % powers.size()]
		var map := gen.generate(500 + g, biomes[g % biomes.size()], age if age > 0 else 1 + g % 3)
		var gs := GameState.new()
		gs.setup(db, map, [a, b], [db.starter_deck(a), db.starter_deck(b)], 900 + g, [true, true])
		var ais := [RivalAI.new(g), RivalAI.new(g + 7)]
		var turns := 0
		while not gs.over and turns < 100:
			for act in ais[gs.current].take_turn(gs):
				stats["actions"][act["kind"]] = stats["actions"].get(act["kind"], 0) + 1
			turns += 1
		if not gs.over:
			printerr("game %d did not finish" % g)
			continue
		var w: String = a if gs.winner == 0 else b
		wins[w] = wins.get(w, 0) + 1
		games[a] = games.get(a, 0) + 1
		games[b] = games.get(b, 0) + 1
		stats["len"] += gs.round_number
		stats["pp"] += gs.prestige(0)
		stats["rp"] += gs.prestige(1)
		if gs.end_reason.find("Capital") != -1:
			stats["capital"] += 1
		if verbose:
			print("game %d %s vs %s on %s: %s wins (%s)" % [g, a, b, map["biome"], w, gs.end_reason])
	print("Win rates:")
	for p in powers:
		if games.get(p, 0) > 0:
			print("  %-12s %5.1f%% of %d games" % [p, 100.0 * wins.get(p, 0) / games[p], games[p]])
	print("Average round reached %.1f, Prestige %.1f vs %.1f, Capital captures %d of %d" % [
		stats["len"] / count, stats["pp"] / count, stats["rp"] / count, stats["capital"], count])
	print("Actions taken: %s" % [stats["actions"]])
	quit()
