class_name MapGenerator
extends RefCounted
## Builds a one-on-one campaign map from (seed, biome, age).
## Follows the ten-step pipeline in the design doc's "Map generator v0.1" tab.
## The same inputs always produce the same map.
##
## Usage:
##   var map := MapGenerator.new().generate(48213, "great_river", 1)
##   print(JSON.stringify(map, "  "))

const DATA_PATH := "res://data/mapgen.json"
const MAX_TRIES := 50
const MAX_SWAPS := 5

var config: Dictionary

# Working state for one attempt.
var _rng: RandomNumberGenerator
var _mask: ShapeMask
var _biome: Dictionary
var _age_cfg: Dictionary
var _biome_id: String
var _pos: Array[Vector2] = []
var _cities: Array[Dictionary] = []
var _links: Array[Dictionary] = []
var _delaunay: Array[Vector2i] = []
var _cap_p := -1
var _cap_r := -1


func _init(cfg: Dictionary = {}) -> void:
	config = cfg if not cfg.is_empty() else load_config()


static func load_config() -> Dictionary:
	var text := FileAccess.get_file_as_string(DATA_PATH)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Could not read %s" % DATA_PATH)
		return {}
	return parsed


## The shape mask of the last generated map, for viewers that draw terrain.
func last_mask() -> ShapeMask:
	return _mask


func biome_ids() -> Array:
	return config["biomes"].keys()


## Step 1 to 10. Retries with derived seeds until a map passes every check.
func generate(seed: int, biome_id: String, age: int) -> Dictionary:
	assert(config["biomes"].has(biome_id), "Unknown biome %s" % biome_id)
	var last: Dictionary = {}
	for attempt in MAX_TRIES:
		var map := _attempt(seed, biome_id, age, attempt)
		last = map
		if map["checks"]["passed"]:
			return map
	push_warning("No passing map for seed %d %s age %d after %d tries" % [seed, biome_id, age, MAX_TRIES])
	return last


func _attempt(seed: int, biome_id: String, age: int, attempt: int) -> Dictionary:
	# Step 1: inputs.
	_biome_id = biome_id
	_biome = config["biomes"][biome_id]
	_age_cfg = config["ages"][str(age)]
	_rng = RandomNumberGenerator.new()
	_rng.seed = _derive_seed(seed, biome_id, age, attempt)
	_pos.clear()
	_cities.clear()
	_links.clear()
	_delaunay.clear()
	_cap_p = -1
	_cap_r = -1
	var notes: Array[String] = []

	# Step 2: shape mask.
	_mask = ShapeMask.new()
	_mask.build(_biome, _rng, config["canvas"])

	# Step 3: place cities.
	var target := _rng.randi_range(_age_cfg["cities"][0], _age_cfg["cities"][1])
	if not _place_cities(target):
		notes.append("not enough room for %d cities" % target)
		return _failed(seed, age, attempt, notes)

	# Steps 4 and 5: connect and tidy.
	_connect()
	_tidy_degrees()
	# Step 6: type the links.
	_type_links()

	# Step 7: Capitals.
	if not _place_capitals():
		notes.append("no Capital pair in range")
		return _failed(seed, age, attempt, notes)
	_make_trails()
	_place_starting_villages()

	# Step 8: independent peoples.
	_place_independents(2)

	# Step 9: roll city stats.
	_roll_stats()

	# Step 10: check, repair, print.
	var checks := MapChecks.run(_to_map(seed, age, attempt, {}), _age_cfg, config["canvas"]["min_spacing"])
	var swaps := 0
	if checks["hard_ok"] and checks["expansion_room"] < MapChecks.MIN_EXPANSION_ROOM:
		_place_independents(3)
		checks = MapChecks.run(_to_map(seed, age, attempt, {}), _age_cfg, config["canvas"]["min_spacing"])
	while checks["hard_ok"] and not checks["soft_ok"] and swaps < MAX_SWAPS:
		var swapped := false
		if checks["home_value_gap"] > MapChecks.MAX_HOME_GAP:
			swapped = _swap_for_home_value()
		elif checks["middle_centrality"] < MapChecks.MIN_MIDDLE_CENTRALITY:
			swapped = _swap_for_middle()
		if not swapped:
			break
		swaps += 1
		checks = MapChecks.run(_to_map(seed, age, attempt, {}), _age_cfg, config["canvas"]["min_spacing"])
	_ensure_playable()
	checks = MapChecks.run(_to_map(seed, age, attempt, {}), _age_cfg, config["canvas"]["min_spacing"])
	checks["tries"] = attempt + 1
	checks["swaps"] = swaps
	checks["link_mix"] = _link_mix()
	return _to_map(seed, age, attempt, checks)


func _derive_seed(seed: int, biome_id: String, age: int, attempt: int) -> int:
	var b := biome_ids().find(biome_id)
	return ((seed * 1_000_003 + attempt * 7919) * 31 + b * 131 + age) & 0x7FFFFFFF


func _failed(seed: int, age: int, attempt: int, notes: Array[String]) -> Dictionary:
	var map := _to_map(seed, age, attempt, {"passed": false, "hard_ok": false, "soft_ok": false, "tries": attempt + 1, "notes": notes})
	return map


# --- Step 3: placement ---------------------------------------------------------

func _place_cities(target: int) -> bool:
	var w: float = config["canvas"]["width"]
	var h: float = config["canvas"]["height"]
	var min_spacing: float = config["canvas"]["min_spacing"]
	var area := _mask.placeable_fraction(_rng) * w * h
	if area <= 0.0:
		return false
	# Random sequential placement fills about 0.7 * area / r^2 points.
	var want := int(ceil(target * 1.3))
	var r := sqrt(0.7 * area / want)
	var candidates: Array[Vector2] = []
	var features := _mask.feature_points(_rng)
	var feature_count := 0
	for round_i in 10:
		candidates.clear()
		feature_count = 0
		for i in 6000 + features.size():
			var from_feature := i < features.size()
			var p := features[i] if from_feature else Vector2(_rng.randf() * w, _rng.randf() * h)
			if not _mask.can_place(p):
				continue
			var ok := true
			for q in candidates:
				if p.distance_squared_to(q) < r * r:
					ok = false
					break
			if ok:
				candidates.append(p)
				if from_feature:
					feature_count += 1
		if candidates.size() >= want:
			break
		r = maxf(min_spacing, r * 0.9)
	if candidates.size() < target:
		return false
	# Thin to the target count by farthest-point sampling, for an even spread.
	# Spots on river banks and lake shores (the first feature_count candidates)
	# get a bonus so water features keep their cities.
	var chosen: Array[Vector2] = [candidates[_rng.randi() % candidates.size()]]
	var best_d: Array[float] = []
	for c in candidates:
		best_d.append(c.distance_to(chosen[0]))
	while chosen.size() < target:
		var bi := 0
		var bs := -1.0
		for i in candidates.size():
			var score := best_d[i] * (1.4 if i < feature_count else 1.0)
			if score > bs:
				bs = score
				bi = i
		var p := candidates[bi]
		chosen.append(p)
		for i in candidates.size():
			best_d[i] = minf(best_d[i], candidates[i].distance_to(p))
	# Sort left to right, top to bottom, so ids read naturally on the map.
	chosen.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x + a.y * 0.2 < b.x + b.y * 0.2)
	_pos = chosen
	for i in _pos.size():
		_cities.append({
			"coastal": _mask.is_coastal(_pos[i]),
			"lake": _mask.shore_lake(_pos[i]),
			"island": _mask.island_index(_pos[i]) if _mask.kind == "islands" else -1,
			"owner": null,
		})
	return true


# --- Steps 4 and 5: connections ------------------------------------------------

func _connect() -> void:
	var packed := PackedVector2Array(_pos)
	var tris := Geometry2D.triangulate_delaunay(packed)
	var seen := {}
	for t in range(0, tris.size(), 3):
		for k in 3:
			var a := tris[t + k]
			var b := tris[t + (k + 1) % 3]
			var e := Vector2i(mini(a, b), maxi(a, b))
			if not seen.has(e):
				seen[e] = true
				_delaunay.append(e)
	# Gabriel graph over the valid Delaunay links: keep a-b if no other city
	# lies inside the circle whose diameter is a-b. Planar by construction.
	for e in _delaunay:
		if not _link_allowed(e.x, e.y):
			continue
		var mid := (_pos[e.x] + _pos[e.y]) * 0.5
		var r2 := _pos[e.x].distance_squared_to(_pos[e.y]) * 0.25
		var empty := true
		for i in _pos.size():
			if i != e.x and i != e.y and _pos[i].distance_squared_to(mid) < r2:
				empty = false
				break
		if empty:
			_links.append({"a": e.x, "b": e.y, "type": "road"})
	_join_components()


## A link may cross open sea only between two coastal cities.
func _link_allowed(a: int, b: int) -> bool:
	if _mask.segment_crosses_sea(_pos[a], _pos[b]):
		return _cities[a]["coastal"] and _cities[b]["coastal"]
	return true


func _join_components() -> void:
	for guard in _pos.size():
		var adj := GraphUtils.adjacency(_pos.size(), _links)
		var comp := GraphUtils.components(adj)
		if Array(comp).max() == 0:
			return
		var best := Vector2i(-1, -1)
		var best_len := INF
		var best_allowed := false
		for e in _delaunay:
			if comp[e.x] == comp[e.y]:
				continue
			var allowed := _link_allowed(e.x, e.y)
			var length := _pos[e.x].distance_to(_pos[e.y])
			# Prefer allowed links; fall back to any Delaunay link.
			if (allowed and not best_allowed) or (allowed == best_allowed and length < best_len):
				best = e
				best_len = length
				best_allowed = allowed
		if best.x == -1:
			return
		_links.append({"a": best.x, "b": best.y, "type": "road"})


func _median_length(links: Array) -> float:
	var lengths: Array[float] = []
	for l in links:
		lengths.append(_pos[l["a"]].distance_to(_pos[l["b"]]))
	if lengths.is_empty():
		return 0.0
	lengths.sort()
	return lengths[lengths.size() / 2]


func _tidy_degrees() -> void:
	var n := _pos.size()
	# Cap at 4 links: drop the longest link unless it would split the map
	# or leave the other city below 2 links.
	var deg := GraphUtils.degrees(n, _links)
	for i in n:
		while deg[i] > MapChecks.MAX_DEGREE:
			var mine: Array = []
			for l in _links:
				if l["a"] == i or l["b"] == i:
					mine.append(l)
			mine.sort_custom(func(x, y): return _len(x) > _len(y))
			var removed := false
			for l in mine:
				var other: int = l["b"] if l["a"] == i else l["a"]
				if deg[other] <= MapChecks.MIN_DEGREE:
					continue
				_links.erase(l)
				if GraphUtils.is_graph_connected(GraphUtils.adjacency(n, _links)):
					deg[i] -= 1
					deg[other] -= 1
					removed = true
					break
				_links.append(l)
			if not removed:
				break
	# Raise to at least 2 links with the shortest unused Delaunay link.
	var spare := _spare_delaunay()
	for i in n:
		if deg[i] >= MapChecks.MIN_DEGREE:
			continue
		for e in spare:
			if (e.x == i or e.y == i):
				var other := e.y if e.x == i else e.x
				if deg[other] < MapChecks.MAX_DEGREE and _link_allowed(e.x, e.y) and not GraphUtils.has_link(_links, e.x, e.y):
					_links.append({"a": e.x, "b": e.y, "type": "road"})
					deg[i] += 1
					deg[other] += 1
					if deg[i] >= MapChecks.MIN_DEGREE:
						break
	# Add back short links for loops until the biome's links-per-city target.
	var target := int(round(n * float(_biome["links_per_city"])))
	var median := _median_length(_links)
	for e in _spare_delaunay():
		if _links.size() >= target:
			break
		if GraphUtils.has_link(_links, e.x, e.y):
			continue
		if deg[e.x] >= MapChecks.MAX_DEGREE or deg[e.y] >= MapChecks.MAX_DEGREE:
			continue
		var max_len := median * (2.6 if _mask.kind in ["oases", "islands"] else 2.0)
		if _pos[e.x].distance_to(_pos[e.y]) > max_len or not _link_allowed(e.x, e.y):
			continue
		_links.append({"a": e.x, "b": e.y, "type": "road"})
		deg[e.x] += 1
		deg[e.y] += 1


## Delaunay links not yet used, shortest first. Any subset of Delaunay links
## is planar, so adding these never creates crossings.
func _spare_delaunay() -> Array[Vector2i]:
	var spare: Array[Vector2i] = []
	for e in _delaunay:
		if not GraphUtils.has_link(_links, e.x, e.y):
			spare.append(e)
	spare.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _pos[a.x].distance_squared_to(_pos[a.y]) < _pos[b.x].distance_squared_to(_pos[b.y]))
	return spare


func _len(l: Dictionary) -> float:
	return _pos[l["a"]].distance_to(_pos[l["b"]])


# --- Step 6: link types --------------------------------------------------------

func _type_links() -> void:
	for l in _links:
		var a: int = l["a"]
		var b: int = l["b"]
		if _mask.segment_crosses_sea(_pos[a], _pos[b]):
			l["type"] = "sea"
		elif _mask.segment_crosses_lake(_pos[a], _pos[b]):
			l["type"] = "river"
		elif _cities[a]["lake"] != -1 and _cities[a]["lake"] == _cities[b]["lake"]:
			l["type"] = "river"
		elif _mask.segment_follows_river(_pos[a], _pos[b]):
			l["type"] = "river"
		else:
			l["type"] = "road"


## Turn the longest roads into trails (raid only) toward the biome's share.
## Runs after the Capitals are placed so it can keep every city reachable,
## two separate routes between the Capitals, and their distance in range.
func _make_trails() -> void:
	var share: float = _biome["link_mix"]["trail"]
	var want := int(round(share * _links.size()))
	if want <= 0:
		return
	var roads: Array = _links.filter(func(l): return l["type"] == "road")
	roads.sort_custom(func(x, y): return _len(x) > _len(y))
	var hi: int = _age_cfg["capital_distance"][1]
	var made := 0
	for l in roads:
		if made >= want:
			break
		l["type"] = "trail"
		var adj := _move_adj()
		var ok := GraphUtils.is_graph_connected(adj) \
			and GraphUtils.disjoint_routes(adj, _cap_p, _cap_r, 2) >= 2 \
			and GraphUtils.bfs(adj, _cap_p)[_cap_r] <= hi
		if ok:
			made += 1
		else:
			l["type"] = "road"


func _link_mix() -> Dictionary:
	var mix := {"sea": 0, "river": 0, "road": 0, "trail": 0}
	for l in _links:
		mix[l["type"]] += 1
	var total := maxi(1, _links.size())
	for k in mix:
		mix[k] = snappedf(float(mix[k]) / total, 0.01)
	return mix


# --- Steps 7 and 8: Capitals, starting villages, independents --------------------

func _move_adj() -> Array:
	return GraphUtils.adjacency(_pos.size(), _links, ["trail"])


func _place_capitals() -> bool:
	var n := _pos.size()
	var adj := _move_adj()
	var deg := GraphUtils.degrees(n, _links)
	var lo: int = _age_cfg["capital_distance"][0]
	var hi: int = _age_cfg["capital_distance"][1]
	# Room to grow: a Capital wants at least 5 cities within 2 hops
	# (2 starting villages + 3 to expand into).
	var near_count: Array[int] = []
	var dists: Array = []
	for a in n:
		var d := GraphUtils.bfs(adj, a)
		dists.append(d)
		var c := 0
		for v in n:
			if v != a and d[v] >= 1 and d[v] <= 2:
				c += 1
		near_count.append(c)
	var room_needed: int = _age_cfg["starting_villages"] + MapChecks.MIN_EXPANSION_ROOM
	for min_deg in [3, 2]:
		var best: Array[Vector2i] = []
		var best_key := -1
		for a in n:
			if deg[a] < min_deg:
				continue
			var d: PackedInt32Array = dists[a]
			for b in range(a + 1, n):
				if deg[b] < min_deg or d[b] < lo or d[b] > hi:
					continue
				if _cities[a]["coastal"] != _cities[b]["coastal"]:
					continue
				var roomy := 1 if (near_count[a] >= room_needed and near_count[b] >= room_needed) else 0
				var routes := mini(2, GraphUtils.disjoint_routes(adj, a, b, 2))
				var key := routes * 100 + roomy * 10 + d[b]
				if key > best_key:
					best_key = key
					best = [Vector2i(a, b)]
				elif key == best_key:
					best.append(Vector2i(a, b))
		if not best.is_empty():
			var pick := best[_rng.randi() % best.size()]
			# The player gets the western Capital so maps read left to right.
			if _pos[pick.x].x <= _pos[pick.y].x:
				_cap_p = pick.x
				_cap_r = pick.y
			else:
				_cap_p = pick.y
				_cap_r = pick.x
			_cities[_cap_p]["owner"] = "player"
			_cities[_cap_r]["owner"] = "rival"
			return true
	return false


func _place_starting_villages() -> void:
	var adj := _move_adj()
	var count: int = _age_cfg["starting_villages"]
	for side in [[_cap_p, "player", _cap_r], [_cap_r, "rival", _cap_p]]:
		var cap: int = side[0]
		var other_adj: Array = adj[side[2]]
		var options: Array = []
		for v in adj[cap]:
			if _cities[v]["owner"] == null and not (v in other_adj):
				options.append(v)
		_shuffle(options)
		for i in mini(count, options.size()):
			_cities[options[i]]["owner"] = side[1]


## Clusters of 2 to 3 cities about equally far from both Capitals and off the
## shortest path between them. min_hops = how far they must stay from a Capital.
func _place_independents(min_hops: int) -> void:
	for c in _cities:
		if c["owner"] is String and String(c["owner"]).begins_with("ind"):
			c["owner"] = null
	var adj := _move_adj()
	var d_p := GraphUtils.bfs(adj, _cap_p)
	var d_r := GraphUtils.bfs(adj, _cap_r)
	var cap_d: int = d_p[_cap_r]
	var groups := _rng.randi_range(_age_cfg["independents"][0], _age_cfg["independents"][1])
	var used := {}
	for g in groups:
		var size := _rng.randi_range(_age_cfg["independent_size"][0], _age_cfg["independent_size"][1])
		var owner := "ind%d" % (g + 1)
		var seed_city := -1
		for relax in 3:
			var options: Array = []
			for i in _pos.size():
				if _cities[i]["owner"] != null or used.has(i):
					continue
				if d_p[i] < min_hops or d_r[i] < min_hops:
					continue
				if relax < 1 and d_p[i] + d_r[i] <= cap_d:
					continue  # on a shortest path between the Capitals
				if absi(d_p[i] - d_r[i]) > 1 + relax:
					continue
				options.append(i)
			if not options.is_empty():
				seed_city = options[_rng.randi() % options.size()]
				break
		if seed_city == -1:
			continue
		var members: Array = [seed_city]
		used[seed_city] = true
		var frontier: Array = adj[seed_city].duplicate()
		_shuffle(frontier)
		for v in frontier:
			if members.size() >= size:
				break
			if _cities[v]["owner"] == null and not used.has(v) and d_p[v] >= min_hops and d_r[v] >= min_hops:
				members.append(v)
				used[v] = true
		for m in members:
			_cities[m]["owner"] = owner


# --- Step 9: city stats ------------------------------------------------------------

func _roll_stats() -> void:
	var adj := _move_adj()
	var d_p := GraphUtils.bfs(adj, _cap_p)
	var d_r := GraphUtils.bfs(adj, _cap_r)
	var used_names := {}
	var deg := GraphUtils.degrees(_pos.size(), _links)
	for i in _pos.size():
		var c := _cities[i]
		var cen := GraphUtils.centrality(d_p[i], d_r[i])
		var link_types := _link_types_at(i)
		c["name"] = _make_name(used_names)
		c["centrality"] = snappedf(cen, 0.001)
		var is_capital := (i == _cap_p or i == _cap_r)
		if is_capital:
			c["tier"] = "capital"
			c["prestige"] = 3
			c["symbols"] = _roll_symbols(2, link_types, 0.5, true)
		else:
			c["tier"] = "port" if (c["coastal"] and "sea" in link_types) else "village"
			var prestige := 1
			if _rng.randf() < 0.3 + 0.4 * cen:
				prestige += 1
			if _rng.randf() < 0.1 + 0.3 * cen:
				prestige += 1
			c["prestige"] = prestige
			var count := 1
			if _rng.randf() < 0.6:
				count += 1
			if _rng.randf() < 0.15 + 0.2 * cen:
				count += 1
			c["symbols"] = _roll_symbols(count, link_types, cen, false)
		var near_capital := d_p[i] <= 1 or d_r[i] <= 1
		c["settler_required"] = (not is_capital) and (not near_capital) and _rng.randf() < float(_biome["settler_required"])
		c["fort"] = (not is_capital) and deg[i] >= 3 and _rng.randf() < 0.10
		var tags: Array = []
		if c["coastal"]:
			tags.append("coastal")
		if "river" in link_types:
			tags.append("river")
		if c["lake"] != -1:
			tags.append("lake")
		c["tags"] = tags


func _link_types_at(i: int) -> Array:
	var types: Array = []
	for l in _links:
		if l["a"] == i or l["b"] == i:
			types.append(l["type"])
	return types


## Symbols weighted toward the links around the city, no duplicates.
func _roll_symbols(count: int, link_types: Array, cen: float, transport_only: bool) -> Array:
	var weights := {"ship": 0.0, "boat": 0.0, "wagon": 0.0}
	for t in link_types:
		match t:
			"sea": weights["ship"] += 3.0
			"river": weights["boat"] += 3.0
			"road": weights["wagon"] += 2.0
			"trail": weights["wagon"] += 1.0
	if not transport_only:
		weights["coin"] = 3.0
		weights["settler"] = 2.0
		weights["musket"] = 2.0
		weights["goods"] = 2.0
	else:
		weights["settler"] = 1.0
		weights["coin"] = 1.0
	var picked: Array = []
	for k in count:
		var total := 0.0
		for key in weights:
			total += weights[key]
		if total <= 0.0:
			break
		var roll := _rng.randf() * total
		var choice := ""
		for key in weights:
			roll -= weights[key]
			if roll <= 0.0:
				choice = key
				break
		if choice == "":
			choice = weights.keys().back()
		weights[choice] = 0.0
		match choice:
			"coin":
				picked.append("coin2" if _rng.randf() < 0.15 + 0.25 * cen else "coin1")
			"goods":
				picked.append(_weighted_key(_biome["goods"]))
			_:
				picked.append(choice)
	return picked


func _weighted_key(weights: Dictionary) -> String:
	var total := 0.0
	for k in weights:
		total += float(weights[k])
	var roll := _rng.randf() * total
	for k in weights:
		roll -= float(weights[k])
		if roll <= 0.0:
			return k
	return weights.keys().back()


func _make_name(used: Dictionary) -> String:
	var parts: Dictionary = config["names"][_biome_id]
	for i in 50:
		var name: String = parts["start"][_rng.randi() % parts["start"].size()] + parts["end"][_rng.randi() % parts["end"].size()]
		if not used.has(name):
			used[name] = true
			return name
	var fallback := "City %d" % used.size()
	used[fallback] = true
	return fallback


# --- Step 10: repairs ----------------------------------------------------------------

const _STAT_KEYS := ["prestige", "symbols", "settler_required"]


func _swap_stats(a: int, b: int) -> void:
	for k in _STAT_KEYS:
		var tmp = _cities[a][k]
		_cities[a][k] = _cities[b][k]
		_cities[b][k] = tmp
	# A Settler requirement never sits next to a Capital.
	var adj := _move_adj()
	for i in [a, b]:
		if _cap_p in adj[i] or _cap_r in adj[i]:
			_cities[i]["settler_required"] = false


func _value(i: int) -> float:
	return MapChecks.city_value(_cities[i])


func _swappable(i: int) -> bool:
	return i != _cap_p and i != _cap_r


## Move value from the richer home region to the poorer one.
func _swap_for_home_value() -> bool:
	var adj := _move_adj()
	var d_p := GraphUtils.bfs(adj, _cap_p)
	var d_r := GraphUtils.bfs(adj, _cap_r)
	var home_p := 0.0
	var home_r := 0.0
	for i in _pos.size():
		if d_p[i] <= 3:
			home_p += _value(i)
		if d_r[i] <= 3:
			home_r += _value(i)
	var rich_d := d_p if home_p > home_r else d_r
	var poor_d := d_r if home_p > home_r else d_p
	var best_rich := -1
	var best_poor := -1
	for i in _pos.size():
		if not _swappable(i):
			continue
		if rich_d[i] <= 3 and poor_d[i] > 3 and (best_rich == -1 or _value(i) > _value(best_rich)):
			best_rich = i
		if poor_d[i] <= 3 and rich_d[i] > 3 and (best_poor == -1 or _value(i) < _value(best_poor)):
			best_poor = i
	if best_rich == -1 or best_poor == -1 or _value(best_rich) <= _value(best_poor):
		return false
	_swap_stats(best_rich, best_poor)
	return true


## Move a rich city's stats from the edge toward the middle.
func _swap_for_middle() -> bool:
	var rich_edge := -1
	var poor_mid := -1
	for i in _pos.size():
		if not _swappable(i):
			continue
		var cen: float = _cities[i]["centrality"]
		if cen < 0.5 and (rich_edge == -1 or _value(i) > _value(rich_edge)):
			rich_edge = i
		if cen >= 0.7 and (poor_mid == -1 or _value(i) < _value(poor_mid)):
			poor_mid = i
	if rich_edge == -1 or poor_mid == -1 or _value(rich_edge) <= _value(poor_mid):
		return false
	_swap_stats(rich_edge, poor_mid)
	return true


## Each empire's starting cards must carry every transport needed to leave home.
func _ensure_playable() -> void:
	var needs_symbol := {"sea": "ship", "river": "boat", "road": "wagon"}
	for side in [[_cap_p, "player"], [_cap_r, "rival"]]:
		var home: Array = []
		for i in _pos.size():
			if _cities[i]["owner"] == side[1]:
				home.append(i)
		var have := {}
		for i in home:
			for s in _cities[i]["symbols"]:
				have[s] = true
		var needed := {}
		for l in _links:
			if l["type"] == "trail":
				continue
			var a_home: bool = l["a"] in home
			var b_home: bool = l["b"] in home
			if a_home != b_home:
				needed[needs_symbol[l["type"]]] = true
		for sym in needed:
			if have.has(sym):
				continue
			# Write it onto a starting village with room, else the Capital.
			var target: int = side[0]
			for i in home:
				if i != side[0] and _cities[i]["symbols"].size() < 4:
					target = i
					break
			if _cities[target]["symbols"].size() < 4:
				_cities[target]["symbols"].append(sym)
				have[sym] = true


# --- Output ---------------------------------------------------------------------------

func _id(i: int) -> String:
	return "c%02d" % (i + 1)


func _to_map(seed: int, age: int, attempt: int, checks: Dictionary) -> Dictionary:
	var cities: Array = []
	for i in _cities.size():
		var c := _cities[i]
		cities.append({
			"id": _id(i),
			"name": c.get("name", _id(i)),
			"pos": [int(round(_pos[i].x)), int(round(_pos[i].y))],
			"tier": c.get("tier", "village"),
			"prestige": c.get("prestige", 1),
			"symbols": c.get("symbols", []).duplicate(),
			"tags": c.get("tags", []).duplicate(),
			"settler_required": c.get("settler_required", false),
			"fort": c.get("fort", false),
			"owner": c["owner"],
			"centrality": c.get("centrality", 0.0),
		})
	var links: Array = []
	for l in _links:
		links.append({"a": _id(l["a"]), "b": _id(l["b"]), "type": l["type"]})
	var independents: Array = []
	var groups := {}
	for i in _cities.size():
		var o = _cities[i]["owner"]
		if o is String and String(o).begins_with("ind"):
			if not groups.has(o):
				groups[o] = []
			groups[o].append(_id(i))
	for k in groups:
		independents.append({"id": k, "cities": groups[k]})
	var capitals := {}
	if _cap_p != -1:
		capitals = {"player": _id(_cap_p), "rival": _id(_cap_r)}
	return {
		"version": 1,
		"seed": seed,
		"biome": _biome_id,
		"age": age,
		"attempt_seed": _rng.seed if _rng else 0,
		"canvas": [config["canvas"]["width"], config["canvas"]["height"]],
		"cities": cities,
		"links": links,
		"capitals": capitals,
		"independents": independents,
		"checks": checks,
		"shape": _shape_summary(),
	}


## Enough of the mask for a viewer to draw the background.
func _shape_summary() -> Dictionary:
	if _mask == null:
		return {}
	var rivers: Array = []
	for path in _mask.rivers:
		var pts: Array = []
		for p in path:
			pts.append([int(p.x), int(p.y)])
		rivers.append(pts)
	return {"kind": _mask.kind, "rivers": rivers}


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi() % (i + 1)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
