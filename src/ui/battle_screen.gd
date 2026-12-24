class_name BattleScreen
extends Control
## The campaign screen: parchment map, your hand, the city panel and actions,
## the rival's Intent and the log. The rival plays its turn step by step.

signal finished(gs: GameState)

const RIVAL_STEP := 0.6

var gs: GameState
var ai: RivalAI
var _map: MapView
var _hand_box: HBoxContainer
var _pile_label: Label
var _top: Label
var _top_right: Label
var _intent_label: Label
var _city_title: Label
var _city_info: Label
var _city_actions: VBoxContainer
var _general: VBoxContainer
var _log: RichTextLabel
var _end_btn: Button
var _market_btn: Button
var _overlay: Control
var _selected := ""
var _busy := false
var _hover_cards: Array = []
var _log_seen := 0
var headless_demo := false


func start(game: GameState, mask: ShapeMask, rival_ai: RivalAI) -> void:
	gs = game
	ai = rival_ai
	theme = Parchment.theme()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()
	_map.setup(gs, mask)
	_refresh()


# --- Layout -------------------------------------------------------------------------------

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Parchment.PAPER
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var top := PanelContainer.new()
	top.position = Vector2(8, 6)
	top.size = Vector2(1584, 46)
	top.add_theme_stylebox_override("panel", Parchment.box(Parchment.PAPER_DARK, Parchment.INK_SOFT, 2, 4, 6))
	add_child(top)
	var tb := HBoxContainer.new()
	top.add_child(tb)
	_top = Parchment.label("", 17, Parchment.INK, true)
	_top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tb.add_child(_top)
	_top_right = Parchment.label("", 17, Parchment.INK, true)
	tb.add_child(_top_right)

	_map = MapView.new()
	_map.position = Vector2(8, 58)
	_map.size = Vector2(1164, 600)
	_map.city_clicked.connect(_on_city_clicked)
	add_child(_map)

	_intent_label = Parchment.label("", 15, Parchment.PAPER_LIGHT, true)
	var ib := PanelContainer.new()
	ib.add_theme_stylebox_override("panel", Parchment.box(Parchment.WAX, Parchment.INK, 2, 4, 6))
	ib.position = Vector2(18, 66)
	ib.add_child(_intent_label)
	add_child(ib)

	# Hand.
	var hand_panel := PanelContainer.new()
	hand_panel.position = Vector2(8, 664)
	hand_panel.size = Vector2(1164, 230)
	hand_panel.add_theme_stylebox_override("panel", Parchment.box(Parchment.PAPER_DARK, Parchment.INK_SOFT, 2, 6, 8))
	add_child(hand_panel)
	var hrow := HBoxContainer.new()
	hrow.add_theme_constant_override("separation", 12)
	hand_panel.add_child(hrow)
	var piles := VBoxContainer.new()
	piles.custom_minimum_size = Vector2(120, 0)
	hrow.add_child(piles)
	piles.add_child(Parchment.label("Your hand", 18, Parchment.INK, true))
	_pile_label = Parchment.label("", 14, Parchment.INK_SOFT)
	piles.add_child(_pile_label)
	_market_btn = Parchment.button("Crown Market")
	_market_btn.pressed.connect(_show_market)
	piles.add_child(_market_btn)
	var deck_btn := Parchment.button("View deck")
	deck_btn.pressed.connect(_show_deck)
	piles.add_child(deck_btn)
	_hand_box = HBoxContainer.new()
	_hand_box.add_theme_constant_override("separation", 8)
	hrow.add_child(_hand_box)

	# Right column.
	var side := VBoxContainer.new()
	side.position = Vector2(1180, 58)
	side.size = Vector2(412, 836)
	side.add_theme_constant_override("separation", 8)
	add_child(side)

	var city_panel := PanelContainer.new()
	city_panel.custom_minimum_size = Vector2(412, 250)
	side.add_child(city_panel)
	var cv := VBoxContainer.new()
	city_panel.add_child(cv)
	_city_title = Parchment.label("Choose a city", 19, Parchment.INK, true)
	cv.add_child(_city_title)
	_city_info = Parchment.label("Cities ringed in gold have something you can do. Click one.", 14, Parchment.INK_SOFT)
	_city_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_city_info.custom_minimum_size = Vector2(390, 0)
	cv.add_child(_city_info)
	_city_actions = VBoxContainer.new()
	cv.add_child(_city_actions)

	var gen_panel := PanelContainer.new()
	gen_panel.custom_minimum_size = Vector2(412, 230)
	side.add_child(gen_panel)
	var gv := VBoxContainer.new()
	gen_panel.add_child(gv)
	gv.add_child(Parchment.label("Other actions", 17, Parchment.INK, true))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(390, 190)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	gv.add_child(scroll)
	_general = VBoxContainer.new()
	_general.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_general)

	_end_btn = Parchment.button("End turn", 20)
	_end_btn.custom_minimum_size = Vector2(412, 46)
	_end_btn.pressed.connect(_on_end_turn)
	side.add_child(_end_btn)

	var log_panel := PanelContainer.new()
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(log_panel)
	_log = RichTextLabel.new()
	_log.scroll_following = true
	_log.add_theme_font_size_override("normal_font_size", 13)
	_log.add_theme_color_override("default_color", Parchment.INK)
	log_panel.add_child(_log)


# --- Refresh ------------------------------------------------------------------------------

func _refresh() -> void:
	var me: Dictionary = gs.players[GameState.PLAYER]
	var rv: Dictionary = gs.players[GameState.RIVAL]
	_top.text = "Round %d of %d   ·   %s   ·   Actions left %d   ·   Gold %d" % [
		mini(gs.round_number, int(gs.db.rule("rounds"))), gs.db.rule("rounds"),
		"Your turn" if gs.current == GameState.PLAYER else "%s is moving" % gs.power_name(GameState.RIVAL),
		me["actions"] if gs.current == GameState.PLAYER else 0, me["gold"]]
	_top_right.text = "Prestige: you %d, %s %d   " % [gs.prestige(0), gs.power_name(1), gs.prestige(1)]
	var intent: Dictionary = rv.get("intent", {})
	if intent.has("target"):
		_intent_label.text = "%s's Intent: %s %s" % [gs.power_name(1), _intent_verb(intent["kind"]), gs.cities[intent["target"]]["name"]]
	else:
		_intent_label.text = "%s (rival, gold %d)" % [gs.power_name(1), rv["gold"]]
	_pile_label.text = "Deck %d\nDiscard %d\nLegacy %d" % [me["deck"].size(), me["discard"].size(), me["legacy"].size()]

	var actions: Array = gs.legal_actions(GameState.PLAYER) if (gs.current == GameState.PLAYER and not _busy) else []
	var act := {}
	for a in actions:
		if a.has("target"):
			act[a["target"]] = true
	_map.actionable = act
	_map.selected = _selected
	_map.queue_redraw()

	for ch in _hand_box.get_children():
		ch.queue_free()
	for c in me["hand"]:
		var view := CardView.new().setup(c, gs)
		view.highlighted = c["uid"] in _hover_cards
		view.dimmed = gs.db.is_status(c)
		_hand_box.add_child(view)

	_fill_city_panel(actions)
	for ch in _general.get_children():
		ch.queue_free()
	for a in actions:
		if a.has("target") or a["kind"] in ["end", "muster"]:
			continue
		_general.add_child(_action_button(a))
	if _general.get_child_count() == 0:
		_general.add_child(Parchment.label("Nothing else to do with this hand.", 14, Parchment.INK_SOFT))
	_end_btn.disabled = _busy or gs.current != GameState.PLAYER or gs.over
	_market_btn.disabled = gs.over

	while _log_seen < gs.log_lines.size():
		var line: String = gs.log_lines[_log_seen]
		_log_seen += 1
		if line.begins_with("—"):
			_log.append_text("\n[b]%s[/b]\n" % line)
		else:
			_log.append_text(line + "\n")

	if gs.over and _overlay == null:
		_show_game_over()


func _intent_verb(kind: String) -> String:
	match kind:
		"besiege", "attack": return "march on"
		"raid": return "raid"
		"settle": return "settle"
		"reinforce": return "press the siege at"
	return "eye"


func _fill_city_panel(actions: Array) -> void:
	for ch in _city_actions.get_children():
		ch.queue_free()
	if _selected == "":
		return
	var c: Dictionary = gs.cities[_selected]
	var owner := "Unclaimed"
	if c["owner"] is int:
		owner = "You" if c["owner"] == 0 else gs.power_name(1)
	elif c["owner"] is String:
		owner = "Independent"
	_city_title.text = "%s (%s)" % [c["name"], owner]
	var lines: Array = []
	lines.append("%s, %d Prestige. Symbols: %s." % [String(c["tier"]).capitalize(), c["prestige"], Parchment.symbol_words(c["symbols"])])
	if c["owner"] != null:
		lines.append("Defence %d%s." % [gs.defence(_selected), ", fortified" if c["fort"] else ""])
	if c["settler_required"] and c["owner"] == null:
		lines.append("Needs a Settler to found.")
	for s in gs.sieges:
		if s["target"] == _selected:
			lines.append("Under siege by %s: %d against %d. The attacker captures at a lead of %d at the start of their turn; the defender breaks it at a lead of %d." % [
				gs.power_name(s["attacker"]), s["att"], s["def"], gs.db.rule("siege_attacker_lead"), gs.db.rule("siege_defender_lead")])
	var n := 0
	for a in actions:
		if a.get("target", "") == _selected:
			_city_actions.add_child(_action_button(a))
			n += 1
	if n == 0 and gs.current == GameState.PLAYER:
		lines.append("Nothing you can do here with this hand.")
	_city_info.text = "\n".join(lines)


func _action_button(a: Dictionary) -> Button:
	var b := Parchment.button(a["label"] + ("" if a["free"] else "   (1 action)"), 14)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size = Vector2(380, 0)
	var used := gs._names(a["cards"]) if not a["cards"].is_empty() else ""
	b.tooltip_text = "Plays: %s" % used if used != "" else ""
	b.mouse_entered.connect(func():
		_hover_cards = a["cards"]
		_map.highlight = a.get("target", "")
		_update_hand_highlight())
	b.mouse_exited.connect(func():
		_hover_cards = []
		_map.highlight = ""
		_update_hand_highlight())
	b.pressed.connect(func(): _do_action(a))
	return b


func _update_hand_highlight() -> void:
	for v in _hand_box.get_children():
		if v is CardView:
			v.highlighted = v.card["uid"] in _hover_cards
			v.queue_redraw()
	_map.queue_redraw()


# --- Input --------------------------------------------------------------------------------

func _on_city_clicked(id: String) -> void:
	_selected = id
	_refresh()


func _do_action(a: Dictionary) -> void:
	if _busy or gs.current != GameState.PLAYER:
		return
	_hover_cards = []
	_map.highlight = ""
	gs.apply(a)
	_refresh()


func _on_end_turn() -> void:
	if _busy or gs.current != GameState.PLAYER:
		return
	gs.apply({"kind": "end", "label": "End turn", "cards": [], "free": true})
	_refresh()
	_run_rival()


func _run_rival() -> void:
	_busy = true
	_refresh()
	var me: int = gs.current
	for guard in 30:
		if gs.over or gs.current != me:
			break
		if not headless_demo:
			await get_tree().create_timer(RIVAL_STEP).timeout
		var action := ai.choose(gs)
		if action["kind"] == "end":
			ai.announce_intent(gs, me)
			gs.apply(action)
			break
		gs.apply(action)
		if action.has("target"):
			_map.highlight = action["target"]
		_refresh()
	_map.highlight = ""
	_busy = false
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_E and not _busy and gs.current == GameState.PLAYER:
			_on_end_turn()
		elif event.keycode == KEY_ESCAPE and _overlay and not gs.over:
			_close_overlay()


# --- Overlays -----------------------------------------------------------------------------

func _open_overlay(title: String) -> VBoxContainer:
	_close_overlay()
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.1, 0.07, 0.04, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(dim)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Parchment.box(Parchment.PAPER, Parchment.INK, 3, 8, 20))
	panel.position = Vector2(200, 130)
	panel.size = Vector2(1200, 620)
	_overlay.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	panel.add_child(v)
	v.add_child(Parchment.label(title, 26, Parchment.INK, true))
	return v


func _close_overlay() -> void:
	if _overlay:
		_overlay.queue_free()
		_overlay = null


func _show_market() -> void:
	var v := _open_overlay("The Crown Market")
	var me: Dictionary = gs.players[0]
	v.add_child(Parchment.label("Buy a card with gold for 1 action. It goes to your discard pile and stays in your deck for the rest of the run. You have %d gold." % me["gold"], 15, Parchment.INK_SOFT))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	v.add_child(row)
	var buys := {}
	if gs.current == 0 and not _busy:
		for a in gs.legal_actions(0):
			if a["kind"] == "muster":
				buys[a["index"]] = a
	for k in gs.market.size():
		var col := VBoxContainer.new()
		row.add_child(col)
		var c: Dictionary = gs.market[k]
		col.add_child(CardView.new().setup(c, gs))
		var b := Parchment.button("Buy (%d gold)" % gs.market_cost(c), 14)
		if buys.has(k):
			var a: Dictionary = buys[k]
			b.pressed.connect(func():
				_close_overlay()
				_do_action(a))
		else:
			b.disabled = true
			if not gs.can_buy(0, c):
				b.text = "Rival's card"
		col.add_child(b)
	var close := Parchment.button("Close", 16)
	close.pressed.connect(_close_overlay)
	v.add_child(close)


func _show_deck() -> void:
	var v := _open_overlay("Your cards this campaign")
	var me: Dictionary = gs.players[0]
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(1150, 470)
	v.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 8
	scroll.add_child(grid)
	for zone in ["hand", "deck", "discard", "legacy", "spent"]:
		for c in me[zone]:
			grid.add_child(CardView.new().setup(c, gs))
	var close := Parchment.button("Close", 16)
	close.pressed.connect(_close_overlay)
	v.add_child(close)


func _show_game_over() -> void:
	var res := gs.result()
	var v := _open_overlay("Victory" if res["won"] else "Defeat")
	v.add_child(Parchment.label(gs.end_reason, 20))
	v.add_child(Parchment.label("Final Prestige: you %d, %s %d." % [res["player_prestige"], gs.power_name(1), res["rival_prestige"]], 17))
	if res["won"] and not res["capital_taken"] and res["margin"] < int(gs.db.rule("triumph_margin")):
		v.add_child(Parchment.label("A narrow win. The Crown expected more: you will lose %d Crown Favor." % gs.db.rule("narrow_win_favor_loss"), 16, Parchment.WAX))
	var b := Parchment.button("Continue", 20)
	b.custom_minimum_size = Vector2(240, 50)
	b.pressed.connect(func(): finished.emit(gs))
	v.add_child(b)
