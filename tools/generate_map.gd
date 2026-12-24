extends SceneTree
## Command line: generate one map and print or save it as JSON.
##   godot --headless -s tools/generate_map.gd -- --seed=48213 --biome=great_river --age=1 [--out=out/map.json]

func _init() -> void:
	var args := {"seed": "1", "biome": "great_river", "age": "1", "out": ""}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and "=" in a:
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
	var map := MapGenerator.new().generate(int(args["seed"]), args["biome"], int(args["age"]))
	var text := JSON.stringify(map, "  ")
	if args["out"] != "":
		DirAccess.make_dir_recursive_absolute(args["out"].get_base_dir())
		var f := FileAccess.open(args["out"], FileAccess.WRITE)
		f.store_string(text)
		print("Saved %s (passed=%s, tries=%s)" % [args["out"], map["checks"].get("passed"), map["checks"].get("tries")])
	else:
		print(text)
	quit(0 if map["checks"].get("passed", false) else 1)
