class_name MapView
extends Control
## Draws a campaign map in ink on parchment and reports clicks on cities.
## Shows owners, sieges, the rival's Intent, and which cities have actions.

signal city_clicked(id: String)
signal city_hovered(id: String)

var gs: GameState
var map: Dictionary = {}
var biome := "great_river"
var actionable: Dictionary = {}      # id -> true: cities with an action for the player
var highlight := ""                  # city under a hovered action
var selected := ""
var _terrain: ImageTexture
var _scale := 1.0
var _offset := Vector2.ZERO
var _hover := ""
var _pos: Dictionary = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	resized.connect(_fit)


func setup(game: GameState, mask: ShapeMask) -> void:
	gs = game
	map = game.map
	biome = map.get("biome", "great_river")
	_pos.clear()
	for c in map["cities"]:
		_pos[c["id"]] = Vector2(c["pos"][0], c["pos"][1])
	_terrain = bake_terrain(mask, biome) if mask else null
	_fit()


func _fit() -> void:
	if map.is_empty():
		return
	var canvas := Vector2(map["canvas"][0], map["canvas"][1])
	_scale = minf(size.x / canvas.x, size.y / canvas.y)
	_offset = (size - canvas * _scale) * 0.5
	queue_redraw()


func to_screen(p: Vector2) -> Vector2:
	return _offset + p * _scale


func city_screen_pos(id: String) -> Vector2:
	return to_screen(_pos[id])


## Paints land, sea and lakes as a parchment wash, with an inked coastline.
static func bake_terrain(mask: ShapeMask, biome_id: String) -> ImageTexture:
	var cell := 5
	var w := int(mask.width) / cell
	var h := int(mask.height) / cell
	var kinds := PackedByteArray()
	kinds.resize(w * h)
	for y in h:
		for x in w:
			var p := Vector2(x * cell + cell * 0.5, y * cell + cell * 0.5)
			var k := 0
			if mask.is_sea(p):
				k = 1
			elif mask.lake_index(p) != -1:
				k = 2
			kinds[y * w + x] = k
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.05
	var land: Color = Parchment.BIOME_TINT.get(biome_id, Parchment.PAPER)
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var k := kinds[y * w + x]
			var n := noise.get_noise_2d(x, y) * 0.06
			var col: Color
			if k == 0:
				col = land
				if mask.kind == "oases":
					var p := Vector2(x * cell, y * cell)
					for c in mask.oasis_centers:
						if p.distance_to(c) < mask.oasis_radius:
							col = land.lerp(Color("#b9c48c"), 0.45)
			elif k == 1:
				col = Parchment.SEA
			else:
				col = Parchment.LAKE
			# Ink the coast: any cell whose neighbour differs between land and water.
			var edge := false
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var xx: int = x + d.x
				var yy: int = y + d.y
				if xx >= 0 and yy >= 0 and xx < w and yy < h and (kinds[yy * w + xx] == 0) != (k == 0):
					edge = true
			if edge:
				col = Parchment.INK_SOFT if k == 0 else col.darkened(0.25)
			elif k == 1:
				# Sea gets darker away from the shore by a noise wash.
				col = col.lerp(Parchment.SEA_DEEP, clampf(0.5 + noise.get_noise_2d(x * 0.5, y * 0.5), 0.0, 1.0) * 0.5)
			img.set_pixel(x, y, Color(col.r + n, col.g + n, col.b + n * 0.6))
	return ImageTexture.create_from_image(img)


func _city_at(screen: Vector2) -> String:
	var best := ""
	var best_d := 26.0
	for id in _pos:
		var d := to_screen(_pos[id]).distance_to(screen)
		if d < best_d:
			best_d = d
			best = id
	return best


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _city_at(event.position)
		if h != _hover:
			_hover = h
			city_hovered.emit(h)
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var id := _city_at(event.position)
		if id != "":
			city_clicked.emit(id)
			accept_event()


func _draw() -> void:
	if map.is_empty():
		return
	var canvas := Vector2(map["canvas"][0], map["canvas"][1])
	draw_rect(Rect2(Vector2.ZERO, size), Parchment.PAPER_DARK)
	if _terrain:
		draw_texture_rect(_terrain, Rect2(_offset, canvas * _scale), false)
	draw_rect(Rect2(_offset, canvas * _scale), Parchment.INK_SOFT, false, 3.0)
	for river in map["shape"].get("rivers", []):
		var pts := PackedVector2Array()
		for p in river:
			pts.append(to_screen(Vector2(p[0], p[1])))
		draw_polyline(pts, Parchment.RIVER, 6.0 * _scale, true)
	# Links.
	for l in map["links"]:
		var a := to_screen(_pos[l["a"]])
		var b := to_screen(_pos[l["b"]])
		match l["type"]:
			"sea": draw_dashed_line(a, b, Color("#3e5f6e"), 2.0, 10.0)
			"river": draw_line(a, b, Color("#2f5560"), 4.0, true)
			"road": draw_line(a, b, Color("#6b4a2b"), 3.5, true)
			"trail": draw_dashed_line(a, b, Color(Parchment.INK_SOFT, 0.7), 1.5, 5.0)
	# Sieges: a crossed-swords line from the attacker's side.
	for s in gs.sieges:
		var t := to_screen(_pos[s["target"]])
		var col := Parchment.owner_color(s["attacker"])
		draw_arc(t, 30, 0, TAU, 32, col, 4.0, true)
		draw_line(t + Vector2(-34, -34), t + Vector2(-22, -22), col, 4.0)
		draw_line(t + Vector2(34, -34), t + Vector2(22, -22), col, 4.0)
		_outlined(t + Vector2(-28, 48), "%d vs %d" % [s["att"], s["def"]], 13, Parchment.PAPER_LIGHT, col)
	# Rival Intent marker.
	var intent: Dictionary = gs.players[GameState.RIVAL].get("intent", {})
	if intent.has("target") and gs.cities.has(intent["target"]):
		var t2 := to_screen(_pos[intent["target"]])
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.005)
		draw_arc(t2, 36 + pulse * 3, 0, TAU, 40, Color(Parchment.WAX, 0.85), 3.0, true)
		_outlined(t2 + Vector2(-30, -42), "Intent", 13, Parchment.PAPER_LIGHT, Parchment.WAX)
	var f := Parchment.font()
	var fb := Parchment.bold()
	for c in map["cities"]:
		var id: String = c["id"]
		var p := to_screen(_pos[id])
		var fill := Parchment.owner_color(c["owner"])
		if actionable.has(id):
			draw_circle(p, 24, Color(Parchment.GOLD, 0.35))
			draw_arc(p, 24, 0, TAU, 32, Parchment.GOLD, 2.0, true)
		if id == highlight or id == selected:
			draw_arc(p, 28, 0, TAU, 32, Parchment.INK, 3.0, true)
		if id == _hover:
			draw_arc(p, 26, 0, TAU, 32, Color(Parchment.INK, 0.6), 2.0, true)
		if c["fort"]:
			_draw_star(p, 21, Parchment.INK)
		if c["tier"] == "capital":
			var r := Rect2(p - Vector2(16, 16), Vector2(32, 32))
			draw_rect(r, fill)
			draw_rect(r, Parchment.INK, false, 3.0)
			draw_string(fb, p + Vector2(-6, 6), "C", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Parchment.PAPER_LIGHT if c["owner"] != null else Parchment.INK)
		else:
			var radius := 15.0 if c["tier"] == "town" else 12.0
			draw_circle(p, radius, fill)
			draw_arc(p, radius, 0, TAU, 28, Parchment.INK, 2.0, true)
			if c["tier"] == "town":
				draw_arc(p, radius - 5, 0, TAU, 24, Parchment.INK, 1.5, true)
			if c["tier"] == "port":
				draw_string(fb, p + Vector2(-5, 5), "P", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Parchment.INK)
		if c["settler_required"] and c["owner"] == null:
			draw_string(fb, p + Vector2(-5, 5), "S", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Parchment.INK)
		var name_col := Parchment.INK
		var label := "%s %s" % [c["name"], "*".repeat(int(c["prestige"]))]
		var w := f.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		_outlined(p + Vector2(-w * 0.5, -21), label, 13, name_col, Parchment.PAPER_LIGHT)
		# Symbol initials under the city.
		var syms: Array = []
		for s in c["symbols"]:
			syms.append(Parchment.SYMBOLS.get(s, [s])[0])
		var st := " ".join(syms)
		var w2 := f.get_string_size(st, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		_outlined(p + Vector2(-w2 * 0.5, 30), st, 11, Parchment.INK_SOFT, Parchment.PAPER_LIGHT)
	if intent.has("target"):
		queue_redraw()   # keep the Intent ring pulsing


func _draw_star(p: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 17:
		var a := k * TAU / 16.0
		var rr := r if k % 2 == 0 else r * 0.8
		pts.append(p + Vector2(cos(a), sin(a)) * rr)
	draw_polyline(pts, col, 2.0, true)


func _outlined(at: Vector2, text: String, font_size: int, col: Color, outline: Color) -> void:
	var f := Parchment.bold()
	draw_string_outline(f, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, Color(outline, 0.9))
	draw_string(f, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
