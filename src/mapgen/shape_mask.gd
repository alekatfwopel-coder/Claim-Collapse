class_name ShapeMask
extends RefCounted
## The biome's shape: where land, sea, lakes and rivers are.
## Pipeline step 2. Everything here is driven by the seeded RNG passed to build().

var kind: String = ""
var width: float = 1600.0
var height: float = 900.0
var margin: float = 60.0

var _noise := FastNoiseLite.new()
var _sea_side: String = ""        # "west", "south", "north", "east" or "" (islands use their own test)
var _sea_offset: float = 0.0
var island_centers: Array[Vector2] = []
var island_radii: Array[float] = []
var lake_centers: Array[Vector2] = []
var lake_radii: Array[float] = []
var oasis_centers: Array[Vector2] = []
var oasis_radius: float = 150.0
var rivers: Array[PackedVector2Array] = []

const RIVER_BANK := 75.0      # a link "follows" a river if it stays this close to it
const RIVER_CLEARANCE := 18.0 # cities are not placed on top of the river line
const COAST_RING := 55.0      # a city is coastal if sea lies within this distance
const LAKE_SHORE := 55.0


func build(biome: Dictionary, rng: RandomNumberGenerator, canvas: Dictionary) -> void:
	kind = biome["mask"]
	width = canvas["width"]
	height = canvas["height"]
	margin = canvas["margin"]
	_noise.seed = rng.randi()
	_noise.frequency = 0.004
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	match kind:
		"islands":
			_build_islands(biome, rng)
		"mainland":
			_sea_side = "west"
			_sea_offset = 110.0
			var start := Vector2(width - 1.0, rng.randf_range(height * 0.25, height * 0.75))
			var end := Vector2(_sea_offset, rng.randf_range(height * 0.3, height * 0.7))
			rivers.append(_meander(start, end, rng, 70.0))
		"river":
			_sea_side = "south"
			_sea_offset = 110.0
			_build_great_river(biome, rng)
		"oases":
			_sea_side = "north"
			_sea_offset = 70.0
			_build_oases(biome, rng)
		"lakes":
			_sea_side = "east"
			_sea_offset = 100.0
			_build_lakes(biome, rng)
		_:
			push_error("Unknown mask kind: %s" % kind)


# --- Queries -----------------------------------------------------------------

func is_sea(p: Vector2) -> bool:
	if kind == "islands":
		return island_index(p) == -1
	var wobble := _noise.get_noise_2dv(p) * 45.0
	match _sea_side:
		"west": return p.x < _sea_offset + wobble
		"east": return p.x > width - _sea_offset + wobble
		"south": return p.y > height - _sea_offset + wobble
		"north": return p.y < _sea_offset + wobble
	return false


func lake_index(p: Vector2) -> int:
	for i in lake_centers.size():
		var wobble := _noise.get_noise_2dv(p * 1.7) * 0.18
		if p.distance_to(lake_centers[i]) / lake_radii[i] + wobble < 1.0:
			return i
	return -1


func island_index(p: Vector2) -> int:
	var best := -1
	var best_d := 1.0
	for i in island_centers.size():
		var d := p.distance_to(island_centers[i]) / island_radii[i] + _noise.get_noise_2dv(p) * 0.25
		if d < best_d:
			best_d = d
			best = i
	return best


func is_water(p: Vector2) -> bool:
	return is_sea(p) or lake_index(p) != -1


## Can a city be placed here? Land, inside the margin, off the river line, and
## (in the desert) inside an oasis.
func can_place(p: Vector2) -> bool:
	if p.x < margin or p.y < margin or p.x > width - margin or p.y > height - margin:
		return false
	if is_water(p):
		return false
	if dist_to_river(p) < RIVER_CLEARANCE:
		return false
	if kind == "oases":
		var in_oasis := false
		for c in oasis_centers:
			if p.distance_to(c) < oasis_radius:
				in_oasis = true
				break
		if not in_oasis:
			return false
	return true


func is_coastal(p: Vector2) -> bool:
	# Islands are small: every town is close enough to a harbour.
	var ring := COAST_RING * (2.2 if kind == "islands" else 1.0)
	for i in 12:
		var dir := Vector2.RIGHT.rotated(TAU * i / 12.0)
		if is_sea(p + dir * ring):
			return true
	return false


## Index of the lake this point sits on the shore of, or -1.
func shore_lake(p: Vector2) -> int:
	for i in 12:
		var dir := Vector2.RIGHT.rotated(TAU * i / 12.0)
		var li := lake_index(p + dir * LAKE_SHORE)
		if li != -1:
			return li
	return -1


func dist_to_river(p: Vector2) -> float:
	var best := INF
	for path in rivers:
		for i in path.size() - 1:
			var q := Geometry2D.get_closest_point_to_segment(p, path[i], path[i + 1])
			best = min(best, p.distance_to(q))
	return best


func segment_crosses_sea(a: Vector2, b: Vector2) -> bool:
	return _segment_any(a, b, func(p: Vector2) -> bool: return is_sea(p))


func segment_crosses_lake(a: Vector2, b: Vector2) -> bool:
	return _segment_any(a, b, func(p: Vector2) -> bool: return lake_index(p) != -1)


## True if the whole segment runs along a river (every sample near the river).
func segment_follows_river(a: Vector2, b: Vector2) -> bool:
	if rivers.is_empty():
		return false
	for i in 7:
		var p := a.lerp(b, i / 6.0)
		if dist_to_river(p) > RIVER_BANK:
			return false
	return true


## Candidate city spots on river banks and lake shores, so water features
## actually carry river links. Returned shuffled.
func feature_points(rng: RandomNumberGenerator) -> Array[Vector2]:
	var pts: Array[Vector2] = []
	for path in rivers:
		for i in path.size() - 1:
			var a := path[i]
			var b := path[i + 1]
			var normal := (b - a).orthogonal().normalized()
			for side in [-1.0, 1.0]:
				pts.append(a.lerp(b, rng.randf()) + normal * side * rng.randf_range(30.0, 50.0))
	for li in lake_centers.size():
		for k in 16:
			var dir := Vector2.RIGHT.rotated(TAU * k / 16.0 + rng.randf() * 0.3)
			pts.append(lake_centers[li] + dir * (lake_radii[li] * 1.15 + rng.randf_range(20.0, 40.0)))
	var out: Array[Vector2] = []
	for p in pts:
		if can_place(p):
			out.append(p)
	for i in range(out.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var t := out[i]
		out[i] = out[j]
		out[j] = t
	return out


func placeable_fraction(rng: RandomNumberGenerator, samples: int = 1500) -> float:
	var hits := 0
	for i in samples:
		if can_place(Vector2(rng.randf() * width, rng.randf() * height)):
			hits += 1
	return float(hits) / samples


# --- Builders ----------------------------------------------------------------

func _segment_any(a: Vector2, b: Vector2, test: Callable) -> bool:
	var steps := maxi(2, int(a.distance_to(b) / 10.0))
	for i in range(1, steps):
		if test.call(a.lerp(b, float(i) / steps)):
			return true
	return false


func _build_islands(biome: Dictionary, rng: RandomNumberGenerator) -> void:
	var count := rng.randi_range(biome["islands"][0], biome["islands"][1])
	var min_gap := 330.0
	var attempts := 0
	while island_centers.size() < count and attempts < 2000:
		attempts += 1
		var c := Vector2(rng.randf_range(margin + 120, width - margin - 120), rng.randf_range(margin + 100, height - margin - 100))
		var ok := true
		for o in island_centers:
			if c.distance_to(o) < min_gap:
				ok = false
				break
		if ok:
			island_centers.append(c)
			island_radii.append(rng.randf_range(130.0, 200.0))
		elif attempts % 300 == 0:
			min_gap *= 0.9


func _build_great_river(biome: Dictionary, rng: RandomNumberGenerator) -> void:
	var top := Vector2(rng.randf_range(width * 0.35, width * 0.65), 0.0)
	var mouth := Vector2(rng.randf_range(width * 0.35, width * 0.65), height)
	var trunk := _meander(top, mouth, rng, 90.0)
	rivers.append(trunk)
	var count := rng.randi_range(biome["tributaries"][0], biome["tributaries"][1])
	for i in count:
		var join := trunk[rng.randi_range(int(trunk.size() * 0.2), int(trunk.size() * 0.7))]
		var left := (i % 2 == 0)
		var start := Vector2(0.0 if left else width, rng.randf_range(height * 0.05, height * 0.6))
		rivers.append(_meander(start, join, rng, 50.0))


func _build_oases(biome: Dictionary, rng: RandomNumberGenerator) -> void:
	var count := rng.randi_range(biome["oases"][0], biome["oases"][1])
	var min_gap := 300.0
	var attempts := 0
	while oasis_centers.size() < count and attempts < 3000:
		attempts += 1
		var c := Vector2(rng.randf_range(margin + 80, width - margin - 80), rng.randf_range(margin + 120, height - margin - 80))
		var ok := true
		for o in oasis_centers:
			if c.distance_to(o) < min_gap:
				ok = false
				break
		if ok:
			oasis_centers.append(c)
		elif attempts % 300 == 0:
			min_gap *= 0.9


func _build_lakes(biome: Dictionary, rng: RandomNumberGenerator) -> void:
	var count := rng.randi_range(biome["lakes"][0], biome["lakes"][1])
	var attempts := 0
	while lake_centers.size() < count and attempts < 2000:
		attempts += 1
		var r := rng.randf_range(85.0, 140.0)
		var c := Vector2(rng.randf_range(margin + r + 60, width - _sea_offset - r - 120), rng.randf_range(margin + r + 40, height - margin - r - 40))
		var ok := true
		for i in lake_centers.size():
			if c.distance_to(lake_centers[i]) < r + lake_radii[i] + 160.0:
				ok = false
				break
		if ok:
			lake_centers.append(c)
			lake_radii.append(r)
	# One river drains a lake to the sea.
	if not lake_centers.is_empty():
		var src := lake_centers[0]
		rivers.append(_meander(src, Vector2(width, src.y + rng.randf_range(-150, 150)), rng, 50.0))


## A wandering polyline from start to end.
func _meander(start: Vector2, end: Vector2, rng: RandomNumberGenerator, amplitude: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := 24
	var normal := (end - start).orthogonal().normalized()
	var phase := rng.randf() * TAU
	var freq := rng.randf_range(1.5, 3.0)
	for i in steps + 1:
		var t := float(i) / steps
		var envelope := sin(t * PI)  # pinned at both ends
		var offset := sin(t * TAU * freq * 0.5 + phase) * amplitude * envelope
		pts.append(start.lerp(end, t) + normal * offset)
	return pts
