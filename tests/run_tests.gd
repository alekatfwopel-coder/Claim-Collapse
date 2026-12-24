extends SceneTree
## Headless test runner. Exit code 0 = all passed.
##   godot --headless -s tests/run_tests.gd
##   godot --headless -s tests/run_tests.gd -- --update-golden   (after an intended generator change)

const GOLDEN_DIR := "res://tests/golden"
const GOLDEN_SEEDS := [101, 202]

var _failures: Array[String] = []
var _count := 0


func _init() -> void:
	var update_golden := "--update-golden" in OS.get_cmdline_user_args()
	_test_centrality()
	_test_disjoint_routes()
	_test_planarity()
	var gen := MapGenerator.new()
	_test_determinism(gen)
	_test_maps(gen)
	_test_golden(gen, update_golden)
	EngineTests.new(_check).run_all()
	print("")
	if _failures.is_empty():
		print("All %d checks passed." % _count)
		quit(0)
	else:
		for f in _failures:
			printerr("FAIL: " + f)
		printerr("%d of %d checks failed." % [_failures.size(), _count])
		quit(1)


func _check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_failures.append(what)


func _test_centrality() -> void:
	_check(is_equal_approx(GraphUtils.centrality(3, 3), 1.0), "centrality equal distances is 1")
	_check(is_equal_approx(GraphUtils.centrality(0, 5), 0.0), "centrality at a Capital is 0")
	_check(is_equal_approx(GraphUtils.centrality(1, 3), 0.5), "centrality 1 vs 3 is 0.5")


func _test_disjoint_routes() -> void:
	# A square 0-1-2-3-0 has two separate routes from 0 to 2.
	var square := [{"a": 0, "b": 1, "type": "road"}, {"a": 1, "b": 2, "type": "road"}, {"a": 2, "b": 3, "type": "road"}, {"a": 3, "b": 0, "type": "road"}]
	_check(GraphUtils.disjoint_routes(GraphUtils.adjacency(4, square), 0, 2) == 2, "square has 2 separate routes")
	# A bow tie through city 2 has only one, since both routes share city 2.
	var bow := [{"a": 0, "b": 1, "type": "road"}, {"a": 1, "b": 2, "type": "road"}, {"a": 0, "b": 2, "type": "road"},
		{"a": 2, "b": 3, "type": "road"}, {"a": 3, "b": 4, "type": "road"}, {"a": 2, "b": 4, "type": "road"}]
	_check(GraphUtils.disjoint_routes(GraphUtils.adjacency(5, bow), 0, 4) == 1, "bow tie has 1 separate route")


func _test_planarity() -> void:
	var pos := [Vector2(0, 0), Vector2(10, 10), Vector2(0, 10), Vector2(10, 0)]
	var crossing := [{"a": 0, "b": 1, "type": "road"}, {"a": 2, "b": 3, "type": "road"}]
	_check(not GraphUtils.is_planar(pos, crossing), "crossing links are detected")
	var touching := [{"a": 0, "b": 1, "type": "road"}, {"a": 1, "b": 2, "type": "road"}]
	_check(GraphUtils.is_planar(pos, touching), "links sharing a city are allowed")


func _test_determinism(gen: MapGenerator) -> void:
	var a := JSON.stringify(gen.generate(42, "great_river", 1))
	var b := JSON.stringify(MapGenerator.new().generate(42, "great_river", 1))
	_check(a == b, "same seed gives the same map")
	var c := JSON.stringify(gen.generate(43, "great_river", 1))
	_check(a != c, "different seeds give different maps")


func _test_maps(gen: MapGenerator) -> void:
	for biome in gen.biome_ids():
		for age in [1, 2, 3]:
			for s in 3:
				var map := gen.generate(10 + s, biome, age)
				_check_map(map, gen.config["ages"][str(age)], "%s age %d seed %d" % [biome, age, 10 + s])


func _check_map(map: Dictionary, age_cfg: Dictionary, label: String) -> void:
	var ch: Dictionary = map["checks"]
	_check(ch.get("passed", false), label + ": passes all checks")
	var n: int = map["cities"].size()
	_check(n >= age_cfg["cities"][0] and n <= age_cfg["cities"][1], label + ": city count in range")
	var ids := {}
	var names := {}
	for c in map["cities"]:
		ids[c["id"]] = c
		names[c["name"]] = true
		_check(c["symbols"].size() >= 1 and c["symbols"].size() <= 4, label + ": %s has 1 to 4 symbols" % c["id"])
	_check(ids.size() == n, label + ": city ids are unique")
	_check(names.size() == n, label + ": city names are unique")
	var seen := {}
	for l in map["links"]:
		_check(ids.has(l["a"]) and ids.has(l["b"]), label + ": link ends exist")
		_check(l["type"] in ["sea", "river", "road", "trail"], label + ": link type is known")
		var key := [l["a"], l["b"]] if l["a"] < l["b"] else [l["b"], l["a"]]
		_check(not seen.has(key), label + ": no duplicate links")
		seen[key] = true
	var cap_p: String = map["capitals"]["player"]
	var cap_r: String = map["capitals"]["rival"]
	_check(ids[cap_p]["owner"] == "player" and ids[cap_r]["owner"] == "rival", label + ": Capitals owned")
	_check(ids[cap_p]["tier"] == "capital" and ids[cap_r]["tier"] == "capital", label + ": Capitals have the capital tier")
	# Starting villages sit next to their own Capital; no Settler requirement next to a Capital.
	var neighbours := {}
	for l in map["links"]:
		if l["type"] == "trail":
			continue
		neighbours[l["a"]] = neighbours.get(l["a"], []) + [l["b"]]
		neighbours[l["b"]] = neighbours.get(l["b"], []) + [l["a"]]
	for c in map["cities"]:
		if c["tier"] != "capital" and (c["owner"] == "player" or c["owner"] == "rival"):
			var cap := cap_p if c["owner"] == "player" else cap_r
			_check(cap in neighbours.get(c["id"], []), label + ": starting village %s is next to its Capital" % c["id"])
		if c["tier"] != "capital" and c["settler_required"]:
			var near: Array = neighbours.get(c["id"], [])
			_check(not (cap_p in near) and not (cap_r in near), label + ": no Settler requirement next to a Capital")


func _test_golden(gen: MapGenerator, update: bool) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(GOLDEN_DIR))
	for biome in gen.biome_ids():
		for s in GOLDEN_SEEDS:
			var path := "%s/%s_seed%d.json" % [GOLDEN_DIR, biome, s]
			var text := JSON.stringify(gen.generate(s, biome, 1), "  ")
			if update or not FileAccess.file_exists(path):
				var f := FileAccess.open(path, FileAccess.WRITE)
				f.store_string(text + "\n")
				print("Wrote golden map %s" % path)
				continue
			var stored := FileAccess.get_file_as_string(path).strip_edges()
			_check(stored == text, "golden map %s is unchanged (run with --update-golden if the change is intended)" % path)
