extends SceneTree
## Generate many maps per biome and Age and report how the generator does.
##   godot --headless -s tools/seed_sweep.gd -- --count=200 [--biome=desert] [--age=2]
## Target from the design doc: 95% of seeds pass within 5 tries.

func _init() -> void:
	var count := 100
	var only_biome := ""
	var only_age := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--count="):
			count = int(a.get_slice("=", 1))
		elif a.begins_with("--biome="):
			only_biome = a.get_slice("=", 1)
		elif a.begins_with("--age="):
			only_age = int(a.get_slice("=", 1))
	var gen := MapGenerator.new()
	var all_ok := true
	print("biome            age  pass%  within5%  avg_tries  avg_gap  avg_middle  sea  river  road  trail  ms/map")
	for biome in gen.biome_ids():
		if only_biome != "" and biome != only_biome:
			continue
		var target: Dictionary = gen.config["biomes"][biome]["link_mix"]
		for age in [1, 2, 3]:
			if only_age != 0 and age != only_age:
				continue
			var passed := 0
			var within5 := 0
			var tries := 0.0
			var gap := 0.0
			var middle := 0.0
			var mix := {"sea": 0.0, "river": 0.0, "road": 0.0, "trail": 0.0}
			var t0 := Time.get_ticks_msec()
			for s in count:
				var m := gen.generate(1000 + s, biome, age)
				var c: Dictionary = m["checks"]
				tries += c.get("tries", 0)
				if c.get("passed", false):
					passed += 1
					if c["tries"] <= 5:
						within5 += 1
					gap += c["home_value_gap"]
					middle += c["middle_centrality"]
					for k in mix:
						mix[k] += c["link_mix"][k]
			var ms := float(Time.get_ticks_msec() - t0) / count
			var p := maxi(1, passed)
			print("%-16s %3d  %5.1f  %8.1f  %9.2f  %7.3f  %10.3f  %4.2f  %5.2f  %4.2f  %5.2f  %6.0f" % [
				biome, age, 100.0 * passed / count, 100.0 * within5 / count, tries / count, gap / p, middle / p,
				mix["sea"] / p, mix["river"] / p, mix["road"] / p, mix["trail"] / p, ms])
			print("%-16s      target link mix: sea %.2f river %.2f road %.2f trail %.2f" % ["", target["sea"], target["river"], target["road"], target["trail"]])
			if passed < count:
				all_ok = false
	quit(0 if all_ok else 1)
