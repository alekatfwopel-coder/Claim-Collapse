class_name RunState
extends RefCounted
## One roguelike run: a power, its deck, Crown Favor and gold, and a route map of
## three Ages. Each Age is a few floors of nodes ending in a boss campaign.
## Pure data and rules: the screens in src/ui/ drive it.

const FLOORS_PER_AGE := 6          # floor 5 is the boss
const NODE_WEIGHTS := {"campaign": 5, "elite": 1, "port": 2, "shipyard": 2, "court": 2}
const PLAYABLE_POWERS := ["valdoro"]

var db: CardDB
var gen: MapGenerator
var rng := RandomNumberGenerator.new()
var seed_value := 0
var power := ""
var deck: Array = []
var gold := 0
var favor := 10
var age := 1
var floor_index := -1              # -1 = not on the map yet this Age
var node_index := -1
var route: Array = []              # route[floor] = Array of nodes
var finished := false
var victory := false
var removals := 0
var campaigns_won := 0
var history: Array[String] = []
var events: Array = []
var campaign_mask: ShapeMask       # terrain of the campaign map made last, for drawing


func _init(card_db: CardDB = null, generator: MapGenerator = null) -> void:
	db = card_db if card_db else CardDB.new()
	gen = generator if generator else MapGenerator.new()
	var data := CardDB._load_json("res://data/events.json")
	events = data.get("events", [])


func start(power_id: String, seed_in: int) -> void:
	power = power_id
	seed_value = seed_in
	rng.seed = seed_in
	deck = db.starter_deck(power_id)
	favor = db.rule("starting_favor")
	gold = 0
	age = 1
	_build_route()


func _build_route() -> void:
	route.clear()
	floor_index = -1
	node_index = -1
	var biomes: Array = gen.biome_ids()
	var rivals: Array = db.power_ids().filter(func(x): return x != power)
	for f in FLOORS_PER_AGE:
		var nodes: Array = []
		var count := 1 if f == FLOORS_PER_AGE - 1 else rng.randi_range(2, 3)
		for k in count:
			var t := "boss" if f == FLOORS_PER_AGE - 1 else _roll_type(f)
			nodes.append({"type": t, "biome": biomes[rng.randi() % biomes.size()],
				"rival": rivals[rng.randi() % rivals.size()], "seed": rng.randi() % 1000000, "next": []})
		route.append(nodes)
	# Connect each node to one or two nodes on the next floor.
	for f in FLOORS_PER_AGE - 1:
		var here: Array = route[f]
		var there: Array = route[f + 1]
		for k in here.size():
			var j := int(round(float(k) / maxf(1, here.size() - 1) * (there.size() - 1))) if here.size() > 1 else 0
			here[k]["next"] = [j]
			if rng.randf() < 0.5 and there.size() > 1:
				var j2 := clampi(j + (1 if rng.randf() < 0.5 else -1), 0, there.size() - 1)
				if j2 != j:
					here[k]["next"].append(j2)
		# Every node on the next floor must be reachable.
		for j in there.size():
			var reached := false
			for n in here:
				if j in n["next"]:
					reached = true
			if not reached:
				here[mini(j, here.size() - 1)]["next"].append(j)


func _roll_type(f: int) -> String:
	if f == 0:
		return "campaign"
	var total := 0
	for k in NODE_WEIGHTS:
		total += NODE_WEIGHTS[k]
	var r := rng.randi() % total
	for k in NODE_WEIGHTS:
		r -= NODE_WEIGHTS[k]
		if r < 0:
			return k
	return "campaign"


## Nodes the player may pick next, as [floor, index] pairs.
func reachable() -> Array:
	var out: Array = []
	if floor_index == -1:
		for k in route[0].size():
			out.append([0, k])
		return out
	if floor_index >= route.size() - 1:
		return out
	for j in route[floor_index][node_index]["next"]:
		out.append([floor_index + 1, j])
	return out


func enter(f: int, k: int) -> Dictionary:
	floor_index = f
	node_index = k
	return route[f][k]


func current_node() -> Dictionary:
	return route[floor_index][node_index]


# --- Campaigns ----------------------------------------------------------------------------

## Builds a GameState for the current campaign node.
func make_campaign() -> GameState:
	var node := current_node()
	var map := gen.generate(node["seed"], node["biome"], age)
	campaign_mask = gen.last_mask()
	var rival_deck: Array = db.starter_deck(node["rival"])
	var bonus: int = db.rule("rival_age_bonus_cards")[age - 1]
	if node["type"] == "elite":
		bonus += 2
	if node["type"] == "boss":
		bonus += int(db.rule("boss_bonus_cards"))
	var pool: Array = db.pool(node["rival"])
	for k in bonus:
		rival_deck.append(db.new_card(pool[rng.randi() % pool.size()]))
	var player_deck: Array = deck.duplicate()
	if favor < int(db.rule("low_favor_threshold")):
		player_deck.append(db.new_card("unrest"))
	var gs := GameState.new()
	gs.setup(db, map, [power, node["rival"]], [player_deck, rival_deck], node["seed"] + 17)
	if node["type"] == "elite" or node["type"] == "boss":
		gs.players[1]["gold"] += 3
	elif age == 1:
		gs.set_hand_bonus(GameState.RIVAL, -1)   # Age 1 rivals are still finding their feet
	return gs


## The rival for the current campaign: sharper and bolder in later Ages,
## at elites and at bosses. Age 1 rivals make more mistakes.
func make_rival_ai() -> RivalAI:
	var node := current_node()
	var aggression := 0.85 + 0.1 * age
	var noise: float = [2.0, 1.2, 0.6][age - 1]
	if node["type"] == "elite":
		aggression += 0.15
		noise -= 0.4
	if node["type"] == "boss":
		aggression += 0.3
		noise -= 0.6
	return RivalAI.new(node["seed"], aggression, maxf(noise, 0.3))


## Applies a finished campaign. Returns a summary for the reward screen.
func finish_campaign(gs: GameState) -> Dictionary:
	var res := gs.result()
	var p: Dictionary = gs.players[0]
	# Cards bought during the campaign join the run deck; Fleeting cards leave.
	for c in p.get("bought", []):
		deck.append(c)
	deck = deck.filter(func(c): return not c.get("fleeting", false))
	if not res["won"]:
		finished = true
		victory = false
		history.append("Lost at Age %d, floor %d: %s" % [age, floor_index + 1, res["reason"]])
		return res
	campaigns_won += 1
	var node := current_node()
	var earned := 15 + 5 * age + (15 if node["type"] == "elite" else 0) + (30 if node["type"] == "boss" else 0)
	if power == "valdoro":
		earned += int(p["gold"])   # Treasure Fleet: campaign gold banks into the run
	for c in deck:
		earned += int(db.def_of(c).get("win_gold", 0))
	gold += earned
	res["gold"] = earned
	res["favor_lost"] = 0
	if not res["capital_taken"] and res["margin"] < int(db.rule("triumph_margin")):
		favor -= int(db.rule("narrow_win_favor_loss"))
		res["favor_lost"] = int(db.rule("narrow_win_favor_loss"))
	res["triumph"] = res["favor_lost"] == 0
	res["card_choices"] = card_choices(3, node["type"] != "campaign")
	var cities: Array = []
	for id in res["held"]:
		cities.append(gs.cities[id].duplicate())
	res["colony_choices"] = cities
	history.append("Won at Age %d against %s (%s)." % [age, db.powers[node["rival"]]["name"], res["reason"]])
	if favor <= 0:
		finished = true
		victory = false
		history.append("The Crown lost faith in you.")
	return res


func card_choices(n: int, better: bool) -> Array:
	var pool: Array = db.pool(power, "uncommon" if better else "common")
	var out: Array = []
	for k in n:
		var id: String = pool[rng.randi() % pool.size()]
		if out.any(func(c): return c["def"] == id) and pool.size() > n:
			id = pool[rng.randi() % pool.size()]
		out.append(db.new_card(id))
	return out


func add_card(c: Dictionary) -> void:
	deck.append(c)


func add_colony(city: Dictionary) -> void:
	var c := db.new_card("colony")
	c["colony"] = {"name": city["name"], "symbols": city["symbols"].duplicate(), "prestige": city["prestige"]}
	deck.append(c)


## Call after the reward screen; moves to the next Age after a boss.
func after_node() -> void:
	if finished:
		return
	if floor_index == FLOORS_PER_AGE - 1:
		if age >= 3:
			finished = true
			victory = true
			history.append("The three Ages are won.")
		else:
			age += 1
			_build_route()


# --- Port, shipyard, court -----------------------------------------------------------------

func shop_stock() -> Array:
	var out: Array = []
	for c in card_choices(5, false):
		out.append({"card": c, "price": price_of(c)})
	return out


func price_of(c: Dictionary) -> int:
	return int(db.def_of(c).get("cost", 3)) * 9 + rng.randi_range(-3, 3)


func removal_price() -> int:
	return 40 + 20 * removals


func remove_card(uid: int) -> void:
	for k in deck.size():
		if deck[k]["uid"] == uid:
			deck.remove_at(k)
			return


func upgrade_card(c: Dictionary) -> void:
	if c["upgraded"]:
		return
	c["upgraded"] = true
	var syms: Array = c["colony"].get("symbols", []) if c["def"] == "colony" else db.def_of(c).get("symbols", [])
	# An upgrade adds one more of the card's main symbol, or a Coin if it has none.
	var add := "coin1"
	for s in syms:
		if s != "coin2":
			add = s
			break
	c["extra"].append(add)


func upgradable() -> Array:
	return deck.filter(func(c): return not c["upgraded"] and not db.is_status(c))


func random_event() -> Dictionary:
	return events[rng.randi() % events.size()]


func apply_event_choice(choice: Dictionary) -> String:
	var notes: Array = []
	for e in choice.get("effects", []):
		match e["op"]:
			"gold":
				gold = maxi(0, gold + int(e["n"]))
				notes.append("%+d gold" % int(e["n"]))
			"favor":
				favor = mini(int(db.rule("starting_favor")), favor + int(e["n"]))
				notes.append("%+d Crown Favor" % int(e["n"]))
			"card":
				deck.append(db.new_card(e["id"]))
				notes.append("gained %s" % db.cards[e["id"]]["name"])
			"unrest":
				for k in int(e["n"]):
					var u := db.new_card("unrest")
					u["lingering"] = true
					deck.append(u)
				notes.append("gained lasting Unrest")
			"remove_weakest":
				var weakest: Dictionary = {}
				for c in deck:
					if db.is_status(c) or c["def"] == "colony":
						continue
					if weakest.is_empty() or db.def_of(c).get("symbols", []).size() < db.def_of(weakest).get("symbols", []).size():
						weakest = c
				if not weakest.is_empty():
					remove_card(weakest["uid"])
					notes.append("removed %s" % db.card_name(weakest))
			"upgrade_random":
				var options := upgradable()
				if not options.is_empty():
					var pick: Dictionary = options[rng.randi() % options.size()]
					upgrade_card(pick)
					notes.append("upgraded %s" % db.card_name(pick))
	if favor <= 0:
		finished = true
		victory = false
	return ", ".join(notes) if not notes.is_empty() else "nothing changes"
