extends Node2D
## Debug map viewer: draws a generated map with its check numbers.
##
## Keys: N = new seed, B = next biome, A = next Age, S = save map JSON (to user://maps/).
## Command line (after `--`): --seed=123 --biome=desert --age=2 --screenshot=out/map.png

const LAND_COLORS := {
	"archipelago": Color("#9db86f"),
	"jungle": Color("#4f7d43"),
	"great_river": Color("#a3ab6b"),
	"desert": Color("#dcbc7c"),
	"frozen_frontier": Color("#b9c9d1"),
}
const SEA := Color("#1f4460")
const LAKE := Color("#4e86b4")
const RIVER := Color("#3d79ad")
const OWNER_COLORS := {"player": Color("#2f6dc4"), "rival": Color("#c23b3b")}
const INDEPENDENT := Color("#8a5bb5")
const NEUTRAL := Color("#f4f0e4")
const INK := Color("#1d1d1d")
const SYMBOL_SHORT := {
	"ship": "Sh", "boat": "Bt", "wagon": "Wg", "settler": "St", "musket": "Mu",
	"coin1": "$1", "coin2": "$2", "fur": "Fur", "sugar": "Sug", "spice": "Spc", "silver": "Ag",
}

var generator := MapGenerator.new()
var map: Dictionary = {}
var seed := 1
var biome := "great_river"
var age := 1
var _terrain: ImageTexture
var _screenshot_path := ""
var _hud: Label


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if not (a.begins_with("--") and "=" in a):
			continue
		var kv := a.substr(2).split("=", true, 1)
		match kv[0]:
			"seed": seed = int(kv[1])
			"biome": biome = kv[1]
			"age": age = int(kv[1])
			"screenshot": _screenshot_path = kv[1]
	# Leave room above the map for the info panel.
	scale = Vector2(0.9, 0.9)
	position = Vector2(80, 88)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = Label.new()
	_hud.position = Vector2(12, 8)
	_hud.add_theme_color_override("font_color", Color.WHITE)
	_hud.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud.add_theme_constant_override("outline_size", 6)
	_hud.add_theme_font_size_override("font_size", 13)
	layer.add_child(_hud)
	_regenerate()
	if _screenshot_path != "":
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_screenshot_path).get_base_dir())
		img.save_png(_screenshot_path)
		print("Saved screenshot %s" % _screenshot_path)
		get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_N:
			seed += 1
			_regenerate()
		KEY_B:
			var ids := generator.biome_ids()
			biome = ids[(ids.find(biome) + 1) % ids.size()]
			_regenerate()
		KEY_A:
			age = age % 3 + 1
			_regenerate()
		KEY_S:
			_save()


func _regenerate() -> void:
	map = generator.generate(seed, biome, age)
	_terrain = _bake_terrain(generator.last_mask())
	_hud.text = _hud_text()
	queue_redraw()


func _save() -> void:
	DirAccess.make_dir_recursive_absolute("user://maps")
	var path := "user://maps/%s_age%d_seed%d.json" % [biome, age, seed]
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(map, "  "))
	print("Saved %s" % ProjectSettings.globalize_path(path))


## Paint land, sea and lakes into a small image once per map.
func _bake_terrain(mask: ShapeMask) -> ImageTexture:
	var cell := 6
	var w := int(mask.width) / cell
	var h := int(mask.height) / cell
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var land: Color = LAND_COLORS.get(biome, Color.DARK_OLIVE_GREEN)
	for y in h:
		for x in w:
			var p := Vector2(x * cell + cell * 0.5, y * cell + cell * 0.5)
			var col := land
			if mask.is_sea(p):
				col = SEA
			elif mask.lake_index(p) != -1:
				col = LAKE
			elif mask.kind == "oases":
				var near := INF
				for c in mask.oasis_centers:
					near = minf(near, p.distance_to(c))
				if near < mask.oasis_radius:
					col = land.lerp(Color("#9bb36a"), 0.35)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


func _draw() -> void:
	if map.is_empty():
		return
	var size := Vector2(map["canvas"][0], map["canvas"][1])
	draw_texture_rect(_terrain, Rect2(Vector2.ZERO, size), false)
	for river in map["shape"].get("rivers", []):
		var pts := PackedVector2Array()
		for p in river:
			pts.append(Vector2(p[0], p[1]))
		draw_polyline(pts, RIVER, 7.0, true)

	var pos := {}
	for c in map["cities"]:
		pos[c["id"]] = Vector2(c["pos"][0], c["pos"][1])
	for l in map["links"]:
		var a: Vector2 = pos[l["a"]]
		var b: Vector2 = pos[l["b"]]
		match l["type"]:
			"sea": draw_dashed_line(a, b, Color("#cde9ff"), 3.0, 12.0)
			"river": draw_line(a, b, Color("#1f5e96"), 5.0, true)
			"road": draw_line(a, b, Color("#6b4a2b"), 4.0, true)
			"trail": draw_dashed_line(a, b, Color("#3b3b3b"), 2.0, 6.0)

	var font := ThemeDB.fallback_font
	for c in map["cities"]:
		var p: Vector2 = pos[c["id"]]
		var owner = c["owner"]
		var fill := NEUTRAL
		if owner is String:
			fill = OWNER_COLORS.get(owner, INDEPENDENT)
		if c["fort"]:
			draw_circle(p, 21.0, INK, false, 3.0)
		if c["tier"] == "capital":
			var r := Rect2(p - Vector2(17, 17), Vector2(34, 34))
			draw_rect(r, fill)
			draw_rect(r, INK, false, 3.0)
		else:
			var radius := 15.0 if c["tier"] == "port" else 13.0
			draw_circle(p, radius, fill)
			draw_circle(p, radius, INK, false, 2.0)
			if c["tier"] == "port":
				draw_circle(p, 6.0, INK, false, 2.0)
		if c["settler_required"]:
			draw_string(font, p + Vector2(-5, 5), "S", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, INK)
		var label := "%s %s" % [c["name"], "*".repeat(int(c["prestige"]))]
		var syms: Array = []
		for s in c["symbols"]:
			syms.append(SYMBOL_SHORT.get(s, s))
		_outlined(font, p + Vector2(-40, -22), label, 14)
		_outlined(font, p + Vector2(-40, 34), " ".join(syms), 12)


func _outlined(font: Font, at: Vector2, text: String, font_size: int) -> void:
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, Color(0, 0, 0, 0.8))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


func _hud_text() -> String:
	var ch: Dictionary = map["checks"]
	var display: String = generator.config["biomes"][biome]["display_name"]
	var lines := [
		"%s  |  Age %d  |  seed %d  |  %d cities, %d links" % [display, age, seed, map["cities"].size(), map["links"].size()],
		"passed: %s  tries: %s  swaps: %s" % [ch.get("passed"), ch.get("tries"), ch.get("swaps", 0)],
		"Capital distance %s  home value gap %s  middle centrality %s  separate routes %s  expansion room %s" % [
			ch.get("capital_distance"), ch.get("home_value_gap"), ch.get("middle_centrality"), ch.get("disjoint_routes"), ch.get("expansion_room")],
		"link mix %s" % [ch.get("link_mix")],
		"Brown road, blue river, white dashes sea lane, dark dashes trail (raid only). Square Capital, ring Fort, S Settler required. Blue you, red rival, purple independent.",
		"N new seed   B biome   A Age   S save JSON",
	]
	return "\n".join(lines)
