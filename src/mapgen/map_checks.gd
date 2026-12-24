class_name MapChecks
extends RefCounted
## Fairness and readability checks (design doc: "Fairness and readability checks").
## Works on the map Dictionary produced by MapGenerator.

const MAX_HOME_GAP := 0.15
const MIN_EXPANSION_ROOM := 3
const MIN_MIDDLE_CENTRALITY := 0.6
const MIN_DEGREE := 2
const MAX_DEGREE := 4


## City value V = Prestige + Coin value + 0.5 per other symbol + 1 if Port.
static func city_value(city: Dictionary) -> float:
	var v: float = city["prestige"]
	for s in city["symbols"]:
		if s == "coin1":
			v += 1.0
		elif s == "coin2":
			v += 2.0
		else:
			v += 0.5
	if city["tier"] == "port":
		v += 1.0
	return v


static func run(map: Dictionary, age_cfg: Dictionary, min_spacing: float) -> Dictionary:
	var cities: Array = map["cities"]
	var links: Array = map["links"]
	var n := cities.size()
	var index := {}
	for i in n:
		index[cities[i]["id"]] = i
	var positions: Array = []
	for c in cities:
		positions.append(Vector2(c["pos"][0], c["pos"][1]))
	var idx_links: Array = []
	for l in links:
		idx_links.append({"a": index[l["a"]], "b": index[l["b"]], "type": l["type"]})

	var adj := GraphUtils.adjacency(n, idx_links)
	var move_adj := GraphUtils.adjacency(n, idx_links, ["trail"])
	var cap_p: int = index[map["capitals"]["player"]]
	var cap_r: int = index[map["capitals"]["rival"]]
	var d_p := GraphUtils.bfs(move_adj, cap_p)
	var d_r := GraphUtils.bfs(move_adj, cap_r)
	var deg := GraphUtils.degrees(n, idx_links)

	var r := {}
	r["connected"] = GraphUtils.is_graph_connected(adj)
	r["movement_connected"] = GraphUtils.is_graph_connected(move_adj)
	r["planar"] = GraphUtils.is_planar(positions, idx_links)
	r["degree_ok"] = deg.size() > 0 and Array(deg).min() >= MIN_DEGREE and Array(deg).max() <= MAX_DEGREE
	var cap_dist: int = d_p[cap_r]
	r["capital_distance"] = cap_dist
	r["capital_distance_ok"] = cap_dist >= age_cfg["capital_distance"][0] and cap_dist <= age_cfg["capital_distance"][1]

	# Home value: sum of V within 3 hops of each Capital.
	var home_p := 0.0
	var home_r := 0.0
	for i in n:
		var v := city_value(cities[i])
		if d_p[i] >= 0 and d_p[i] <= 3:
			home_p += v
		if d_r[i] >= 0 and d_r[i] <= 3:
			home_r += v
	var mean := (home_p + home_r) / 2.0
	r["home_value"] = [snappedf(home_p, 0.01), snappedf(home_r, 0.01)]
	r["home_value_gap"] = snappedf(absf(home_p - home_r) / mean, 0.001) if mean > 0 else 1.0

	# Expansion room: neutral cities within 2 hops of each Capital.
	var room_p := 0
	var room_r := 0
	for i in n:
		if cities[i]["owner"] != null:
			continue
		if d_p[i] >= 0 and d_p[i] <= 2:
			room_p += 1
		if d_r[i] >= 0 and d_r[i] <= 2:
			room_r += 1
	r["expansion_room"] = mini(room_p, room_r)

	# Contested middle: richest quarter of non-Capital cities should sit between the Capitals.
	var scored: Array = []
	for i in n:
		if i == cap_p or i == cap_r:
			continue
		scored.append([city_value(cities[i]), GraphUtils.centrality(d_p[i], d_r[i])])
	scored.sort_custom(func(x, y): return x[0] > y[0])
	var top := maxi(1, int(round(scored.size() * 0.25)))
	var csum := 0.0
	for i in top:
		csum += scored[i][1]
	r["middle_centrality"] = snappedf(csum / top, 0.001)

	r["disjoint_routes"] = GraphUtils.disjoint_routes(move_adj, cap_p, cap_r, 2)

	var min_d := INF
	for i in n:
		for j in range(i + 1, n):
			min_d = minf(min_d, positions[i].distance_to(positions[j]))
	r["min_spacing"] = snappedf(min_d, 0.1)

	r["hard_ok"] = r["connected"] and r["movement_connected"] and r["planar"] and r["degree_ok"] \
		and r["capital_distance_ok"] and r["disjoint_routes"] >= 2 and min_d >= min_spacing
	r["soft_ok"] = r["home_value_gap"] <= MAX_HOME_GAP and r["expansion_room"] >= MIN_EXPANSION_ROOM \
		and r["middle_centrality"] >= MIN_MIDDLE_CENTRALITY
	r["passed"] = r["hard_ok"] and r["soft_ok"]
	return r
