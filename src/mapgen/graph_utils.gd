class_name GraphUtils
extends RefCounted
## Small graph helpers shared by the generator, the checks and the tests.
## Cities are indexed 0..n-1; links are Dictionaries with "a", "b" and "type".


static func adjacency(n: int, links: Array, skip_types: Array = []) -> Array:
	var adj: Array = []
	adj.resize(n)
	for i in n:
		adj[i] = []
	for l in links:
		if l["type"] in skip_types:
			continue
		adj[l["a"]].append(l["b"])
		adj[l["b"]].append(l["a"])
	return adj


## Hop distance from start to every city (-1 if unreachable).
static func bfs(adj: Array, start: int, blocked: Dictionary = {}) -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(adj.size())
	dist.fill(-1)
	dist[start] = 0
	var queue: Array[int] = [start]
	var head := 0
	while head < queue.size():
		var u: int = queue[head]
		head += 1
		for v in adj[u]:
			if dist[v] == -1 and not blocked.has(v):
				dist[v] = dist[u] + 1
				queue.append(v)
	return dist


static func is_graph_connected(adj: Array) -> bool:
	if adj.is_empty():
		return true
	return not (-1 in bfs(adj, 0))


## Component id per city.
static func components(adj: Array) -> PackedInt32Array:
	var comp := PackedInt32Array()
	comp.resize(adj.size())
	comp.fill(-1)
	var next := 0
	for s in adj.size():
		if comp[s] != -1:
			continue
		var d := bfs(adj, s)
		for i in adj.size():
			if d[i] != -1:
				comp[i] = next
		next += 1
	return comp


static func degrees(n: int, links: Array) -> PackedInt32Array:
	var deg := PackedInt32Array()
	deg.resize(n)
	deg.fill(0)
	for l in links:
		deg[l["a"]] += 1
		deg[l["b"]] += 1
	return deg


static func has_link(links: Array, a: int, b: int) -> bool:
	for l in links:
		if (l["a"] == a and l["b"] == b) or (l["a"] == b and l["b"] == a):
			return true
	return false


## True if no two links cross (links sharing a city may touch at it).
static func is_planar(positions: Array, links: Array) -> bool:
	for i in links.size():
		for j in range(i + 1, links.size()):
			var l1: Dictionary = links[i]
			var l2: Dictionary = links[j]
			if l1["a"] in [l2["a"], l2["b"]] or l1["b"] in [l2["a"], l2["b"]]:
				continue
			var hit = Geometry2D.segment_intersects_segment(positions[l1["a"]], positions[l1["b"]], positions[l2["a"]], positions[l2["b"]])
			if hit != null:
				return false
	return true


## Number of routes between s and t that share no city other than s and t
## (capped at `cap`). Unit-capacity max flow on a node-split graph.
static func disjoint_routes(adj: Array, s: int, t: int, cap: int = 2) -> int:
	var n := adj.size()
	# Node v becomes v_in = 2v and v_out = 2v+1.
	var capacity := {}
	var nbrs: Array = []
	nbrs.resize(n * 2)
	for i in n * 2:
		nbrs[i] = []
	var add_edge := func(u: int, v: int, c: int) -> void:
		capacity[Vector2i(u, v)] = capacity.get(Vector2i(u, v), 0) + c
		if not capacity.has(Vector2i(v, u)):
			capacity[Vector2i(v, u)] = 0
		nbrs[u].append(v)
		nbrs[v].append(u)
	for v in n:
		add_edge.call(2 * v, 2 * v + 1, 1000 if (v == s or v == t) else 1)
		for w in adj[v]:
			add_edge.call(2 * v + 1, 2 * w, 1)
	var source := 2 * s + 1
	var sink := 2 * t
	var flow := 0
	while flow < cap:
		var parent := {source: -1}
		var queue: Array[int] = [source]
		var head := 0
		while head < queue.size() and not parent.has(sink):
			var u: int = queue[head]
			head += 1
			for v in nbrs[u]:
				if not parent.has(v) and capacity[Vector2i(u, v)] > 0:
					parent[v] = u
					queue.append(v)
		if not parent.has(sink):
			break
		var v: int = sink
		while parent[v] != -1:
			var u: int = parent[v]
			capacity[Vector2i(u, v)] -= 1
			capacity[Vector2i(v, u)] += 1
			v = u
		flow += 1
	return flow


## Centrality c = 1 - |d1 - d2| / (d1 + d2). 1 = equally far from both Capitals.
static func centrality(d1: int, d2: int) -> float:
	if d1 + d2 <= 0:
		return 0.0
	return 1.0 - absf(d1 - d2) / float(d1 + d2)
