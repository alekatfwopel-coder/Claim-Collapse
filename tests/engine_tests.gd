class_name EngineTests
extends RefCounted
## Checks for the rules engine, the rival AI and the run. Called by run_tests.gd.

const KNOWN_SYMBOLS := ["ship", "boat", "wagon", "settler", "musket", "cannon", "raid",
	"coin1", "coin2", "fur", "sugar", "spice", "silver"]

var check: Callable
var db := CardDB.new()
var gen := MapGenerator.new()


func _init(check_fn: Callable) -> void:
	check = check_fn


func run_all() -> void:
	_test_card_data()
	_test_setup()
	_test_full_campaigns()
	_test_unrest_does_not_collapse()
	_test_siege_capture()
	_test_hand_redraw()
	_test_determinism()
	_test_run()


func _new_game(seed_value: int, age: int = 1, rival: String = "belcourt") -> GameState:
	var map := gen.generate(seed_value, gen.biome_ids()[seed_value % gen.biome_ids().size()], age)
	var gs := GameState.new()
	gs.setup(db, map, ["valdoro", rival], [db.starter_deck("valdoro"), db.starter_deck(rival)], seed_value)
	return gs


func _test_card_data() -> void:
	for pid in db.powers:
		var pw: Dictionary = db.powers[pid]
		for k in ["name", "signature", "signature_text", "capital_symbols", "starter"]:
			check.call(pw.has(k), "power %s has %s" % [pid, k])
		for id in pw["starter"]:
			check.call(db.cards.has(id), "starter card %s of %s exists" % [id, pid])
		check.call(not db.pool(pid).is_empty(), "power %s has cards to find" % pid)
	for id in db.cards:
		var c: Dictionary = db.cards[id]
		for k in ["name", "power", "rarity"]:
			check.call(c.has(k), "card %s has %s" % [id, k])
		check.call(c["power"] in ["neutral", "status"] or db.powers.has(c["power"]), "card %s belongs to a known power" % id)
		for s in c.get("symbols", []):
			check.call(s in KNOWN_SYMBOLS, "card %s symbol %s is known" % [id, s])
		check.call(c["rarity"] in ["starter", "common", "uncommon", "rare", "status"], "card %s rarity is known" % id)
	for k in ["hand_size", "actions_per_turn", "rounds", "collapse_unrest", "keep_hand"]:
		check.call(db.rules.has(k), "rules.json has %s" % k)
	check.call(int(db.rule("collapse_unrest")) == 0, "Collapse is off (decided 2026-12-24)")


func _test_setup() -> void:
	var gs := _new_game(11)
	for i in 2:
		var p: Dictionary = gs.players[i]
		check.call(p["hand"].size() == int(db.rule("hand_size")), "player %d draws a full hand" % i)
		check.call(gs.cities[p["capital"]]["owner"] is int and gs.cities[p["capital"]]["owner"] == i, "player %d owns its Capital" % i)
		var city_cards := 0
		for zone in ["deck", "hand"]:
			for c in p[zone]:
				if c["def"] == "city":
					city_cards += 1
		check.call(city_cards == gs.owned(i).size(), "player %d has one City card per city held" % i)
	check.call(gs.current == GameState.PLAYER and gs.players[0]["actions"] == int(db.rule("actions_per_turn")), "player moves first with full actions")
	check.call(gs.market.size() == int(db.rule("market_size")), "market is full")


## AI plays both sides; every legal action must apply, and cards must never be
## duplicated or lost.
func _test_full_campaigns() -> void:
	var rivals := ["belcourt", "austerholt", "zahir", "marevento"]
	for g in 8:
		var gs := _new_game(300 + g, 1 + g % 3, rivals[g % rivals.size()])
		var ais := [RivalAI.new(g), RivalAI.new(g + 50)]
		var all_ok := true
		var uids_ok := true
		var gold_ok := true
		var steps := 0
		while not gs.over and steps < 600:
			steps += 1
			var a: Dictionary = ais[gs.current].choose(gs)
			if not gs.apply(a):
				all_ok = false
				break
			for p in gs.players:
				if p["gold"] < 0:
					gold_ok = false
			if steps % 10 == 0 and not _uids_unique(gs):
				uids_ok = false
		var label := "campaign %d" % g
		check.call(all_ok, label + ": every chosen legal action applies")
		check.call(gs.over, label + ": finishes")
		check.call(gold_ok, label + ": gold never goes negative")
		check.call(uids_ok and _uids_unique(gs), label + ": no card is in two places")
		check.call(gs.winner in [0, 1] and gs.end_reason != "", label + ": has a winner and a reason")
		var res := gs.result()
		check.call(res["won"] == (gs.winner == 0), label + ": result matches the winner")


func _uids_unique(gs: GameState) -> bool:
	var seen := {}
	for p in gs.players:
		for zone in ["deck", "hand", "discard", "spent", "legacy", "reserve"]:
			for c in p[zone]:
				if seen.has(c["uid"]):
					return false
				seen[c["uid"]] = true
	for s in gs.sieges:
		for c in s["att_cards"] + s["def_cards"]:
			if seen.has(c["uid"]):
				return false
			seen[c["uid"]] = true
	return true


func _test_unrest_does_not_collapse() -> void:
	var gs := _new_game(21)
	var p: Dictionary = gs.players[0]
	for k in 3:
		p["hand"].append(db.new_card("unrest"))
	var held := gs.owned(0).size()
	gs.apply({"kind": "end", "cards": [], "free": true, "label": ""})
	gs.apply({"kind": "end", "cards": [], "free": true, "label": ""})
	check.call(gs.owned(0).size() == held, "holding 3 Unrest loses no city")
	var unrest_total := 0
	for zone in ["deck", "hand", "discard"]:
		for c in p[zone]:
			if c["def"] == "unrest":
				unrest_total += 1
	check.call(unrest_total == 3, "Unrest stays in the deck to clog it")


func _test_siege_capture() -> void:
	var gs := _new_game(31)
	# A rival village (not the Capital) to attack.
	var target := ""
	for id in gs.owned(1):
		if gs.cities[id]["tier"] != "capital":
			target = id
	check.call(target != "", "rival starts with a village")
	if target == "":
		return
	gs.sieges.append({"target": target, "attacker": 0, "defender": 1, "att": 3, "def": 0, "att_cards": [], "def_cards": []})
	check.call(gs.is_besieged(target), "siege is registered")
	gs.apply({"kind": "end", "cards": [], "free": true, "label": ""})   # rival's turn: defence too weak to break it
	check.call(gs.is_besieged(target), "defender cannot break a siege it is losing")
	gs.apply({"kind": "end", "cards": [], "free": true, "label": ""})   # player's turn starts: capture
	check.call(gs.cities[target]["owner"] is int and gs.cities[target]["owner"] == 0, "attacker captures at a lead of 2 or more")
	var ruin := false
	for zone in ["deck", "hand", "discard"]:
		for c in gs.players[1][zone]:
			if c["def"] == "ruin" and c["city"] == target:
				ruin = true
	check.call(ruin, "the old owner's City card becomes a Ruin")
	check.call(gs.players[0]["captured"] > 0, "capturing scores Prestige")


func _test_hand_redraw() -> void:
	var gs := _new_game(41)
	var before: Array = gs.players[0]["hand"].map(func(c): return c["uid"])
	gs.apply({"kind": "end", "cards": [], "free": true, "label": ""})
	var after: Array = gs.players[0]["hand"].map(func(c): return c["uid"])
	check.call(after.size() == int(db.rule("hand_size")), "a fresh hand is drawn at the end of the turn")
	var kept := 0
	for u in before:
		if u in after:
			kept += 1
	check.call(kept < before.size(), "the old hand is discarded, not kept")


func _test_determinism() -> void:
	var logs: Array = []
	for k in 2:
		var gs := _new_game(51)
		var ais := [RivalAI.new(1), RivalAI.new(2)]
		var t := 0
		while not gs.over and t < 40:
			ais[gs.current].take_turn(gs)
			t += 1
		logs.append("\n".join(gs.log_lines))
	check.call(logs[0] == logs[1], "same seeds play out the same campaign")


func _test_run() -> void:
	var run := RunState.new(db, gen)
	run.start("valdoro", 77)
	check.call(run.route.size() == RunState.FLOORS_PER_AGE, "route has one row per floor")
	check.call(run.route.back().size() == 1 and run.route.back()[0]["type"] == "boss", "each Age ends in one boss")
	check.call(run.route[0].all(func(n): return n["type"] == "campaign"), "the first floor is campaigns")
	for f in run.route.size() - 1:
		for j in run.route[f + 1].size():
			var reached := false
			for n in run.route[f]:
				if j in n["next"]:
					reached = true
			check.call(reached, "floor %d node %d can be reached" % [f + 1, j])
	check.call(run.reachable().size() == run.route[0].size(), "every first-floor node is open at the start")
	run.enter(0, 0)
	var gs := run.make_campaign()
	check.call(gs.players[1]["hand"].size() == int(db.rule("hand_size")) - 1, "Age 1 rivals draw one card fewer")
	var deck_before := run.deck.size()
	gs.over = true
	gs.winner = 0
	gs.end_reason = "test"
	var res := run.finish_campaign(gs)
	check.call(res["won"] and res["gold"] > 0 and run.gold > 0, "a won campaign pays gold")
	check.call(res["card_choices"].size() == 3, "a won campaign offers 3 cards")
	check.call(run.deck.size() == deck_before, "the deck is unchanged until a card is picked")
	var c: Dictionary = run.upgradable()[0]
	var n_before: int = c["extra"].size()
	run.upgrade_card(c)
	check.call(c["upgraded"] and c["extra"].size() == n_before + 1, "an upgrade adds a symbol")
	run.after_node()
	check.call(run.reachable().size() >= 1, "after a node the next floor is open")
	var lose_gs := run.make_campaign()
	lose_gs.over = true
	lose_gs.winner = 1
	lose_gs.end_reason = "test"
	run.finish_campaign(lose_gs)
	check.call(run.finished and not run.victory, "losing a campaign ends the run")
