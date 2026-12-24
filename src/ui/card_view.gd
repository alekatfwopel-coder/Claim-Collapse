class_name CardView
extends Control
## One card drawn in the parchment style. Set `card`, `gs` (for symbols and city
## names) or `db`, then it draws itself. Emits `pressed` when clicked.

signal pressed(card: Dictionary)

const SIZE := Vector2(132, 184)

var card: Dictionary = {}
var gs: GameState
var db: CardDB
var highlighted := false
var dimmed := false
var selectable := false
var _hover := false


func _init() -> void:
	custom_minimum_size = SIZE
	size = SIZE
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_entered.connect(func(): _hover = true; queue_redraw())
	mouse_exited.connect(func(): _hover = false; queue_redraw())


func setup(c: Dictionary, game: GameState = null, card_db: CardDB = null) -> CardView:
	card = c
	gs = game
	db = card_db if card_db else (game.db if game else null)
	tooltip_text = _tooltip()
	queue_redraw()
	return self


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		pressed.emit(card)
		accept_event()


func _symbols() -> Array:
	if gs:
		return gs.symbols(card)
	var syms: Array = []
	if card["def"] == "colony":
		syms = card["colony"].get("symbols", []).duplicate()
	else:
		syms = db.def_of(card).get("symbols", []).duplicate()
	syms.append_array(card.get("extra", []))
	return syms


func _name() -> String:
	return db.card_name(card, gs.cities if gs else {})


func _kind_color() -> Color:
	var r := db.rarity(card)
	if db.is_status(card):
		return Color("#b9ad9a") if card["def"] == "ruin" else Color("#c9a89a")
	match r:
		"city": return Color("#d7e0e6")
		"colony": return Color("#dfe6d2")
		"starter": return Parchment.PAPER_LIGHT
		"common": return Color("#f6ecd2")
		"uncommon": return Color("#efe2c0")
		"rare": return Color("#f2dca6")
	return Parchment.PAPER_LIGHT


func _draw() -> void:
	if card.is_empty() or db == null:
		return
	var lift := Vector2(0, -8) if (_hover and selectable) else Vector2.ZERO
	var r := Rect2(Vector2(2, 2) + lift, SIZE - Vector2(4, 4))
	draw_rect(Rect2(r.position + Vector2(3, 4), r.size), Color(0, 0, 0, 0.22))
	draw_rect(r, _kind_color())
	var border := Parchment.GOLD if highlighted else Parchment.INK_SOFT
	draw_rect(r, border, false, 4.0 if highlighted else 2.0)
	var f := Parchment.font()
	var fb := Parchment.bold()
	# Header band.
	var band := Rect2(r.position + Vector2(4, 4), Vector2(r.size.x - 8, 34))
	var band_col := Parchment.PAPER_DARK
	if db.is_city(card) and gs:
		band_col = Parchment.owner_color(gs.cities[card["city"]]["owner"]).lerp(Parchment.PAPER_DARK, 0.45)
	elif db.def_of(card).get("power", "neutral") != "neutral" and not db.is_status(card):
		band_col = Color(db.powers[db.def_of(card)["power"]]["color"]).lerp(Parchment.PAPER_DARK, 0.55)
	draw_rect(band, band_col)
	draw_multiline_string(fb, band.position + Vector2(4, 14), _name(), HORIZONTAL_ALIGNMENT_CENTER, band.size.x - 8, 13, 2, Parchment.INK)
	# Subtitle: type and cost.
	var sub := ""
	if db.is_city(card) and gs:
		var c: Dictionary = gs.cities[card["city"]]
		sub = "%s, %d Prestige" % [String(c["tier"]).capitalize(), c["prestige"]]
	elif db.is_status(card):
		sub = "Status"
	elif card["def"] == "colony":
		sub = "Colony"
	else:
		sub = "%s, cost %d" % [db.rarity(card).capitalize(), int(db.def_of(card).get("cost", 0))]
	draw_string(f, r.position + Vector2(0, 52), sub, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 11, Parchment.INK_SOFT)
	# Symbol chips, wrapped.
	var x := r.position.x + 6
	var y := r.position.y + 58
	for s in _symbols():
		var info: Array = Parchment.SYMBOLS.get(s, [s])
		var w := f.get_string_size(info[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 10
		if x + w > r.end.x - 4:
			x = r.position.x + 6
			y += 21
		Parchment.draw_chip(self, Vector2(x, y), s, 12)
		x += w + 4
	# Keyword badges.
	var badges: Array = []
	if card.get("grow", 0) > 0:
		badges.append("Grown +%d" % card["grow"])
	if card.get("veteran", 0) > 0:
		badges.append("Veteran +%d" % card["veteran"])
	if card.get("annex", "") != "":
		badges.append("Annexed %s" % card["annex"])
	if card.get("fleeting", false):
		badges.append("Fleeting")
	if card.get("lingering", false):
		badges.append("Lasting")
	var text := db.card_text(card)
	if db.is_city(card):
		text = "Start Settle or Besiege from here."
	if not badges.is_empty():
		text = ", ".join(badges) + ". " + text
	draw_multiline_string(f, Vector2(r.position.x + 6, y + 36), text, HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 12, 11, 7, Parchment.INK)
	if dimmed:
		draw_rect(r, Color(0.2, 0.15, 0.1, 0.35))


func _tooltip() -> String:
	if card.is_empty() or db == null:
		return ""
	var lines := [_name()]
	var syms := _symbols()
	if not syms.is_empty():
		lines.append("Symbols: " + Parchment.symbol_words(syms))
	var t := db.card_text(card)
	if t != "":
		lines.append(t)
	return "\n".join(lines)
