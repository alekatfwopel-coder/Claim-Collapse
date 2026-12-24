extends Control
## The game: main menu, route map, campaigns, rewards, port, shipyard, court and
## the end of the run. Each screen is built in code by a _show_* function.
##
## Command line (after `--`), for testing and screenshots:
##   --screen=menu|route|battle|reward|port|court  --seed=N  --turns=N  --screenshot=path

var db := CardDB.new()
var gen := MapGenerator.new()
var run: RunState
var _screen: Control
var _args := {}


func _ready() -> void:
	theme = Parchment.theme()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and "=" in a:
			var kv := a.substr(2).split("=", true, 1)
			_args[kv[0]] = kv[1]
	var screen: String = _args.get("screen", "menu")
	if screen != "menu":
		_new_run(int(_args.get("seed", "1")), false)
	match screen:
		"menu": _show_menu()
		"route": _show_route()
		"battle":
			run.enter(0, 0)
			_show_battle(int(_args.get("turns", "0")))
		"reward":
			run.enter(0, 0)
			var gs := run.make_campaign()
			var ais := [RivalAI.new(1), RivalAI.new(2)]
			while not gs.over:
				ais[gs.current].take_turn(gs)
			gs.winner = GameState.PLAYER
			_show_reward(run.finish_campaign(gs))
		"port":
			run.gold = 120
			_show_port()
		"court": _show_court()
	if _args.has("screenshot"):
		for k in 4:
			await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path: String = _args["screenshot"]
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
		img.save_png(path)
		print("Saved screenshot %s" % path)
		get_tree().quit()


func _new_run(seed_value: int, show: bool = true) -> void:
	run = RunState.new(db, gen)
	run.start("valdoro", seed_value)
	if show:
		_show_route()


func _clear() -> Control:
	if _screen:
		_screen.queue_free()
	_screen = Control.new()
	_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_screen)
	var bg := ColorRect.new()
	bg.color = Parchment.PAPER
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_screen.add_child(bg)
	return _screen


func _panel(at: Vector2, size: Vector2, parent: Control = null) -> VBoxContainer:
	var p := PanelContainer.new()
	p.position = at
	p.size = size
	p.add_theme_stylebox_override("panel", Parchment.box(Parchment.PAPER_LIGHT, Parchment.INK_SOFT, 2, 8, 22))
	(parent if parent else _screen).add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	p.add_child(v)
	return v


func _wrap(text: String, size: int = 16, color: Color = Parchment.INK) -> Label:
	var l := Parchment.label(text, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _status_bar(s: Control) -> void:
	var bar := PanelContainer.new()
	bar.position = Vector2(8, 6)
	bar.size = Vector2(1584, 46)
	bar.add_theme_stylebox_override("panel", Parchment.box(Parchment.PAPER_DARK, Parchment.INK_SOFT, 2, 4, 6))
	s.add_child(bar)
	var h := HBoxContainer.new()
	bar.add_child(h)
	var l := Parchment.label("%s   ·   Age %d of 3   ·   Gold %d   ·   Crown Favor %d   ·   Deck %d cards" % [
		db.powers[run.power]["name"], run.age, run.gold, run.favor, run.deck.size()], 17, Parchment.INK, true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	var b := Parchment.button("View deck", 14)
	b.pressed.connect(func(): _deck_picker("Your deck", run.deck, Callable()))
	h.add_child(b)


# --- Menu ---------------------------------------------------------------------------------

func _show_menu() -> void:
	var s := _clear()
	var title := Parchment.label("Claim & Collapse", 64, Parchment.INK, true)
	title.position = Vector2(0, 70)
	title.size = Vector2(1600, 80)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.add_child(title)
	var sub := Parchment.label("A deckbuilding game of empires on a new continent", 22, Parchment.INK_SOFT)
	sub.position = Vector2(0, 155)
	sub.size = Vector2(1600, 30)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.add_child(sub)

	var v := _panel(Vector2(150, 230), Vector2(620, 560))
	v.add_child(Parchment.label("Choose your Crown", 24, Parchment.INK, true))
	for id in db.power_ids():
		var pw: Dictionary = db.powers[id]
		var ok: bool = id in RunState.PLAYABLE_POWERS
		var b := Parchment.button("%s%s" % [pw["name"], "" if ok else "   (coming later)"], 18)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = not ok
		b.custom_minimum_size = Vector2(570, 44)
		b.tooltip_text = "%s\n%s: %s" % [pw.get("flavour", ""), pw.get("signature", ""), pw.get("signature_text", "")]
		b.pressed.connect(func(): _new_run(randi() % 1000000))
		v.add_child(b)
		if ok:
			v.add_child(_wrap("%s  %s: %s" % [pw.get("flavour", ""), pw.get("signature", ""), pw.get("signature_text", "")], 14, Parchment.INK_SOFT))
	var q := Parchment.button("Quit", 16)
	q.pressed.connect(func(): get_tree().quit())
	v.add_child(q)

	var h := _panel(Vector2(830, 230), Vector2(620, 560))
	h.add_child(Parchment.label("How to play", 24, Parchment.INK, true))
	h.add_child(_wrap(
		"A run is three Ages. In each Age you pick a path across the route map: campaigns against a rival empire, ports, shipyards and court events, ending with a boss campaign.\n\n" +
		"A campaign lasts 10 rounds. Each turn you draw 5 cards and take 2 actions. Your cards carry symbols: Ships, Boats and Wagons move along sea lanes, rivers and roads; Settlers found towns; Muskets and Cannon fight; Gold pays for things.\n\n" +
		"Click a city ringed in gold to see what you can do there. Every city you hold becomes a card in your deck. Most Prestige after 10 rounds wins, or take the enemy Capital to win at once.\n\n" +
		"Watch the red Intent marker: it shows where the rival will strike next. Lose a campaign and the run is over.", 15))
	return


# --- Route map ----------------------------------------------------------------------------

const NODE_NAMES := {"campaign": "Campaign", "elite": "Elite campaign", "port": "Port", "shipyard": "Shipyard", "court": "Court", "boss": "Boss campaign"}
const NODE_HELP := {
	"campaign": "Fight a rival for a region. Win to earn gold, a card and a Colony.",
	"elite": "A stronger rival with a better reward.",
	"port": "Buy cards or pay to remove one.",
	"shipyard": "Upgrade a card, or rest to regain Crown Favor.",
	"court": "An event at court, with a choice to make.",
	"boss": "The Age's great rival. Win to move to the next Age.",
}


func _show_route() -> void:
	if run.finished:
		_show_run_end()
		return
	var s := _clear()
	_status_bar(s)
	var title := Parchment.label("Age %d: choose your path" % run.age, 28, Parchment.INK, true)
	title.position = Vector2(40, 64)
	s.add_child(title)
	var reach := {}
	for r in run.reachable():
		reach["%d_%d" % [r[0], r[1]]] = true
	var canvas := RouteCanvas.new()
	canvas.position = Vector2(40, 120)
	canvas.size = Vector2(1520, 700)
	s.add_child(canvas)
	var pos := {}
	var floors := run.route.size()
	for f in floors:
		var nodes: Array = run.route[f]
		for k in nodes.size():
			var x := 110.0 + f * (1300.0 / (floors - 1))
			var y := 350.0 + (k - (nodes.size() - 1) * 0.5) * 210.0
			pos["%d_%d" % [f, k]] = Vector2(x, y)
	canvas.lines = []
	for f in floors - 1:
		for k in run.route[f].size():
			for j in run.route[f][k]["next"]:
				canvas.lines.append([pos["%d_%d" % [f, k]], pos["%d_%d" % [f + 1, j]]])
	if run.floor_index >= 0:
		canvas.current = pos["%d_%d" % [run.floor_index, run.node_index]]
	for f in floors:
		for k in run.route[f].size():
			var node: Dictionary = run.route[f][k]
			var key := "%d_%d" % [f, k]
			var b := Parchment.button(NODE_NAMES[node["type"]], 15)
			var rival_name: String = db.powers[node["rival"]]["name"]
			var biome_name: String = gen.config["biomes"][node["biome"]]["display_name"]
			if node["type"] in ["campaign", "elite", "boss"]:
				b.text += "\n%s\nvs %s" % [biome_name, rival_name]
			b.tooltip_text = NODE_HELP[node["type"]]
			b.custom_minimum_size = Vector2(170, 0)
			b.disabled = not reach.has(key)
			if node["type"] == "boss":
				b.add_theme_stylebox_override("normal", Parchment.box(Color("#f0d9b0"), Parchment.WAX, 3, 6, 8))
			if f < run.floor_index or (f == run.floor_index and k == run.node_index):
				b.modulate = Color(1, 1, 1, 0.55)
			b.position = pos[key] - Vector2(85, 34)
			var ff: int = f
			var kk: int = k
			b.pressed.connect(func(): _enter_node(ff, kk))
			canvas.add_child(b)


func _enter_node(f: int, k: int) -> void:
	var node := run.enter(f, k)
	match node["type"]:
		"campaign", "elite", "boss": _show_battle()
		"port": _show_port()
		"shipyard": _show_shipyard()
		"court": _show_court()


# --- Campaign -----------------------------------------------------------------------------

func _show_battle(pre_turns: int = 0) -> void:
	var s := _clear()
	var gs := run.make_campaign()
	var node := run.current_node()
	var ai := run.make_rival_ai()
	# For screenshots: let the AI play a few turns on both sides first.
	if pre_turns > 0:
		var helper := RivalAI.new(5)
		for t in pre_turns:
			if gs.over:
				break
			(helper if gs.current == 0 else ai).take_turn(gs)
	else:
		# The rival shows its first Intent before you move.
		ai.announce_intent(gs, GameState.RIVAL)
	var battle := BattleScreen.new()
	s.add_child(battle)
	battle.start(gs, run.campaign_mask, ai)
	battle.finished.connect(func(g: GameState): _show_reward(run.finish_campaign(g)))


func _show_reward(res: Dictionary) -> void:
	var s := _clear()
	_status_bar(s)
	if not res["won"]:
		_show_run_end()
		return
	var v := _panel(Vector2(120, 70), Vector2(1360, 780))
	v.add_child(Parchment.label("Campaign won" + (": a Triumph!" if res.get("triumph", false) else ""), 30, Parchment.INK, true))
	var line := "%s  You earned %d gold." % [res["reason"], res.get("gold", 0)]
	if res.get("favor_lost", 0) > 0:
		line += "  A narrow win costs %d Crown Favor." % res["favor_lost"]
	v.add_child(_wrap(line, 17))
	if run.finished:
		var b0 := Parchment.button("Continue", 18)
		b0.pressed.connect(_show_run_end)
		v.add_child(b0)
		return
	var state := {"card": false, "colony": res["colony_choices"].is_empty()}
	var cont := Parchment.button("Continue to the route map", 18)
	var update_cont := func(): cont.disabled = not (state["card"] and state["colony"])
	v.add_child(Parchment.label("Choose a card to add to your deck", 20, Parchment.INK, true))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	v.add_child(row)
	for c in res["card_choices"]:
		var view := CardView.new().setup(c, null, db)
		view.selectable = true
		view.pressed.connect(func(card):
			if state["card"]:
				return
			run.add_card(card)
			state["card"] = true
			for other in row.get_children():
				if other is CardView:
					other.dimmed = other.card != card
					other.highlighted = other.card == card
					other.queue_redraw()
			update_cont.call())
		row.add_child(view)
	var skip := Parchment.button("Skip", 14)
	skip.pressed.connect(func(): state["card"] = true; skip.disabled = true; update_cont.call())
	row.add_child(skip)
	if not res["colony_choices"].is_empty():
		v.add_child(Parchment.label("Keep one city as a Colony card (its symbols stay in your deck)", 20, Parchment.INK, true))
		var crow := HFlowContainer.new()
		crow.add_theme_constant_override("h_separation", 10)
		v.add_child(crow)
		for city in res["colony_choices"]:
			var cb := Parchment.button("%s\n%s" % [city["name"], Parchment.symbol_words(city["symbols"])], 14)
			cb.custom_minimum_size = Vector2(190, 0)
			cb.pressed.connect(func():
				if state["colony"]:
					return
				run.add_colony(city)
				state["colony"] = true
				for other in crow.get_children():
					other.disabled = true
				update_cont.call())
			crow.add_child(cb)
	cont.pressed.connect(func():
		run.after_node()
		_show_route())
	update_cont.call()
	v.add_child(cont)


# --- Port, shipyard, court -----------------------------------------------------------------

func _show_port() -> void:
	var s := _clear()
	_status_bar(s)
	var v := _panel(Vector2(120, 70), Vector2(1360, 780))
	v.add_child(Parchment.label("The Port", 30, Parchment.INK, true))
	v.add_child(_wrap("Merchants and mercenaries for hire. Prices in gold.", 16, Parchment.INK_SOFT))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	v.add_child(row)
	for item in run.shop_stock():
		var col := VBoxContainer.new()
		row.add_child(col)
		col.add_child(CardView.new().setup(item["card"], null, db))
		var b := Parchment.button("Buy, %d gold" % item["price"], 14)
		b.disabled = run.gold < item["price"]
		b.pressed.connect(func():
			if run.gold < item["price"]:
				return
			run.gold -= item["price"]
			run.add_card(item["card"])
			b.disabled = true
			b.text = "Bought"
			_refresh_status())
		col.add_child(b)
	var rem := Parchment.button("Remove a card from your deck, %d gold" % run.removal_price(), 16)
	rem.disabled = run.gold < run.removal_price()
	rem.pressed.connect(func():
		_deck_picker("Remove which card?", run.deck, func(card):
			run.gold -= run.removal_price()
			run.removals += 1
			run.remove_card(card["uid"])
			rem.disabled = true
			rem.text = "Card removed"
			_refresh_status()))
	v.add_child(rem)
	_leave_button(v)


func _show_shipyard() -> void:
	var s := _clear()
	_status_bar(s)
	var v := _panel(Vector2(300, 150), Vector2(1000, 500))
	v.add_child(Parchment.label("The Shipyard", 30, Parchment.INK, true))
	v.add_child(_wrap("Refit one card, or rest the crews and send good reports home.", 16, Parchment.INK_SOFT))
	var up := Parchment.button("Upgrade a card (adds one more of its main symbol)", 17)
	var rest := Parchment.button("Rest: regain 3 Crown Favor", 17)
	up.pressed.connect(func():
		_deck_picker("Upgrade which card?", run.upgradable(), func(card):
			run.upgrade_card(card)
			run.after_node()
			_show_route()))
	rest.pressed.connect(func():
		run.favor = mini(int(db.rule("starting_favor")), run.favor + 3)
		run.after_node()
		_show_route())
	v.add_child(up)
	v.add_child(rest)


func _show_court() -> void:
	var s := _clear()
	_status_bar(s)
	var ev := run.random_event()
	var v := _panel(Vector2(300, 150), Vector2(1000, 520))
	v.add_child(Parchment.label(ev["title"], 30, Parchment.INK, true))
	v.add_child(_wrap(ev["text"], 18))
	var result := _wrap("", 16, Parchment.INK_SOFT)
	var buttons: Array = []
	for ch in ev["choices"]:
		var b := Parchment.button(ch["label"], 17)
		b.disabled = run.gold < int(ch.get("needs_gold", 0))
		b.pressed.connect(func():
			result.text = "Result: " + run.apply_event_choice(ch) + "."
			for other in buttons:
				other.disabled = true
			_refresh_status()
			_leave_button(v))
		buttons.append(b)
		v.add_child(b)
	v.add_child(result)


func _leave_button(v: VBoxContainer) -> void:
	var b := Parchment.button("Back to the route map", 17)
	b.pressed.connect(func():
		run.after_node()
		_show_route())
	v.add_child(b)


func _refresh_status() -> void:
	# Rebuild the status bar text in place.
	for ch in _screen.get_children():
		if ch is PanelContainer and ch.position == Vector2(8, 6):
			ch.queue_free()
	_status_bar(_screen)


func _deck_picker(title: String, cards: Array, on_pick: Callable) -> void:
	var overlay := Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_screen.add_child(overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.1, 0.07, 0.04, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(dim)
	var v := _panel(Vector2(120, 60), Vector2(1360, 790), overlay)
	v.add_child(Parchment.label(title, 26, Parchment.INK, true))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(1310, 620)
	v.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 9
	scroll.add_child(grid)
	for c in cards:
		var view := CardView.new().setup(c, null, db)
		view.selectable = on_pick.is_valid()
		if on_pick.is_valid():
			view.pressed.connect(func(card):
				overlay.queue_free()
				on_pick.call(card))
		grid.add_child(view)
	var close := Parchment.button("Close", 16)
	close.pressed.connect(func(): overlay.queue_free())
	v.add_child(close)


# --- End of run ---------------------------------------------------------------------------

func _show_run_end() -> void:
	var s := _clear()
	var v := _panel(Vector2(300, 120), Vector2(1000, 640))
	v.add_child(Parchment.label("The New World is yours" if run.victory else "Recalled to the Old World", 34, Parchment.INK, true))
	v.add_child(_wrap("Campaigns won: %d. Reached Age %d." % [run.campaigns_won, run.age], 18))
	for h in run.history:
		v.add_child(_wrap("· " + h, 15, Parchment.INK_SOFT))
	var b := Parchment.button("New run", 20)
	b.pressed.connect(func(): _new_run(randi() % 1000000))
	v.add_child(b)
	var m := Parchment.button("Main menu", 16)
	m.pressed.connect(_show_menu)
	v.add_child(m)


class RouteCanvas extends Control:
	var lines: Array = []
	var current := Vector2(-1, -1)

	func _draw() -> void:
		for l in lines:
			draw_dashed_line(l[0], l[1], Parchment.INK_SOFT, 2.5, 9.0)
		if current.x >= 0:
			draw_arc(current, 100, 0, TAU, 48, Parchment.WAX, 3.0, true)
