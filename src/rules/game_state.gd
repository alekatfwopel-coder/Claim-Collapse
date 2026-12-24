class_name GameState
extends RefCounted
## One campaign: two empires on one generated map, 10 rounds, highest Prestige wins.
## Pure rules: no nodes, no drawing. The battle screen and the AI both call
## legal_actions() and apply(), so the rival plays by exactly the same rules.
##
## EFFECTS: card data keys this file understands (see data/cards.json):
##   symbols        ship boat wagon settler musket cannon coin1 coin2 raid fur sugar spice silver
##   action         trade | govern | rewrite | annex | inscribe   (costs an action)
##   free           list of ops, played without using an action:
##                  draw n, gold n, unrest n, remove_unrest n, flag <name>, promote_self,
##                  promote_weakest, gold_per_promoted, rival_unrest n, peek, add_cards,
##                  take_independent, cancel_intent
##   on_play        ops run whenever the card is played
##   block_raid, defend_bonus, village_siege_bonus, musket_per_town, no_raid,
##   grow {on: play|siege_win, max}, veteran <max>, win_gold, leave_unrest, fleeting

signal changed

const PLAYER := 0
const RIVAL := 1

var db: CardDB
var rng := RandomNumberGenerator.new()
var map: Dictionary
var cities: Dictionary = {}        # id -> city Dictionary from the map (owner, tier, fort...)
var adj: Dictionary = {}           # id -> Array of {"to": id, "type": link type}
var players: Array = []            # two Dictionaries, see _new_player()
var current := PLAYER
var round_number := 1
var sieges: Array = []             # {"target", "attacker", "defender", "att", "def", "att_cards", "def_cards"}
var market: Array = []             # card instances for sale
var log_lines: Array[String] = []
var over := false
var winner := -1
var end_reason := ""
var last_events: Array = []        # events since the last apply(), for the screen to animate


# --- Setup -------------------------------------------------------------------------

## run_decks: [player deck, rival deck], Arrays of card instances (reused, not copied).
func setup(card_db: CardDB, the_map: Dictionary, powers: Array, run_decks: Array, seed_value: int, ai_flags: Array = [false, true]) -> void:
	db = card_db
	map = the_map
	rng.seed = seed_value
	for c in map["cities"]:
		cities[c["id"]] = c
		adj[c["id"]] = []
	for l in map["links"]:
		adj[l["a"]].append({"to": l["b"], "type": l["type"]})
		adj[l["b"]].append({"to": l["a"], "type": l["type"]})
	var cap_ids := [map["capitals"]["player"], map["capitals"]["rival"]]
	var owner_names := ["player", "rival"]
	for i in 2:
		var p := _new_player(i, powers[i], cap_ids[i], ai_flags[i])
		players.append(p)
		# Capitals carry their power's symbols.
		cities[cap_ids[i]]["symbols"] = db.powers[powers[i]]["capital_symbols"].duplicate()
		var deck: Array = run_decks[i].duplicate()
		for c in map["cities"]:
			if c["owner"] == owner_names[i]:
				deck.append(db.new_city_card(c["id"]))
		p["deck"] = deck
		_shuffle(p["deck"])
		p["gold"] = db.rule("starting_gold")
		_draw(p, db.rule("hand_size"))
	# Owners in the map are "player"/"rival"/"indN"; use player indexes for empires.
	for id in cities:
		var o = cities[id]["owner"]
		if o == "player":
			cities[id]["owner"] = PLAYER
		elif o == "rival":
			cities[id]["owner"] = RIVAL
	_refill_market()
	log_event("Campaign begins: %s against %s." % [power_name(PLAYER), power_name(RIVAL)])
	_start_turn()


func _new_player(index: int, power: String, capital: String, is_ai: bool) -> Dictionary:
	return {
		"index": index, "power": power, "capital": capital, "ai": is_ai,
		"deck": [], "hand": [], "discard": [], "spent": [], "legacy": [], "reserve": [],
		"gold": 0, "captured": 0, "actions": 0, "flags": {}, "free_used": {},
		"intent": {}, "peeked": [], "bribed_this_turn": false,
	}


## Changes a player's hand size for this campaign (the run uses -1 for easy rivals).
func set_hand_bonus(i: int, n: int) -> void:
	var p: Dictionary = players[i]
	p["hand_bonus"] = n
	while n < 0 and not p["hand"].is_empty():
		p["deck"].push_front(p["hand"].pop_back())
		n += 1


func power_name(i: int) -> String:
	return db.powers[players[i]["power"]]["name"]


func power_of(i: int) -> String:
	return players[i]["power"]


func other(i: int) -> int:
	return 1 - i


func log_event(text: String) -> void:
	log_lines.append(text)
	last_events.append({"type": "log", "text": text})


# --- Deck handling ---------------------------------------------------------------------

func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var t = arr[i]
		arr[i] = arr[j]
		arr[j] = t


func _draw(p: Dictionary, n: int) -> void:
	for k in n:
		if p["deck"].is_empty():
			if p["discard"].is_empty():
				return
			p["deck"] = p["discard"]
			p["discard"] = []
			_shuffle(p["deck"])
		p["hand"].append(p["deck"].pop_back())


func _find_in_hand(p: Dictionary, uid: int) -> Dictionary:
	for c in p["hand"]:
		if c["uid"] == uid:
			return c
	return {}


func _remove_from_hand(p: Dictionary, uid: int) -> Dictionary:
	for i in p["hand"].size():
		if p["hand"][i]["uid"] == uid:
			var c: Dictionary = p["hand"][i]
			p["hand"].remove_at(i)
			return c
	return {}


## Moves played cards from hand to discard and runs their on-play effects.
func _play_cards(p: Dictionary, uids: Array, to_zone: String = "discard") -> Array:
	var played: Array = []
	for uid in uids:
		var c := _remove_from_hand(p, uid)
		if c.is_empty():
			continue
		played.append(c)
		if to_zone != "":
			p[to_zone].append(c)
		var d := db.def_of(c)
		var grow: Dictionary = d.get("grow", {})
		if grow.get("on", "") == "play":
			c["grow"] = mini(c["grow"] + 1, int(grow["max"]) - _base_coin(c))
		for op in d.get("on_play", []):
			_run_op(p, c, op)
	return played


func add_unrest(p: Dictionary, n: int, why: String) -> void:
	for k in n:
		p["discard"].append(db.new_card("unrest"))
	if n > 0:
		log_event("%s gains %d Unrest (%s)." % [power_name(p["index"]), n, why])


# --- Card symbols -------------------------------------------------------------------------

func symbols(c: Dictionary) -> Array:
	var out: Array = []
	match c["def"]:
		"city":
			out = cities[c["city"]]["symbols"].duplicate()
		"colony":
			out = c["colony"].get("symbols", []).duplicate()
		"unrest", "ruin":
			return []
		_:
			out = db.def_of(c).get("symbols", []).duplicate()
	out.append_array(c["extra"])
	return out


func count_symbol(c: Dictionary, sym: String) -> int:
	var n := 0
	for s in symbols(c):
		if s == sym:
			n += 1
	return n


func _base_coin(c: Dictionary) -> int:
	var v := 0
	for s in symbols(c):
		if s == "coin1":
			v += 1
		elif s == "coin2":
			v += 2
	return v


func coin_value(c: Dictionary) -> int:
	return _base_coin(c) + int(c["grow"])


func goods_count(c: Dictionary) -> int:
	var n := 0
	for s in symbols(c):
		if s in CardDB.GOODS:
			n += 1
	return n


func has_transport(c: Dictionary, link_type: String) -> bool:
	var need: String = CardDB.TRANSPORT_FOR_LINK.get(link_type, "")
	return need != "" and count_symbol(c, need) > 0


func raid_value(p: Dictionary, c: Dictionary) -> int:
	if db.def_of(c).get("no_raid", false):
		return 0
	var n := count_symbol(c, "raid")
	if power_of(p["index"]) == "zahir":
		n += count_symbol(c, "ship")
	return n


## Siege strength of one card. attacking: true for the besieger.
func strength(p: Dictionary, c: Dictionary, target: String, attacking: bool) -> int:
	var d := db.def_of(c)
	var s := count_symbol(c, "musket")
	if attacking:
		s += 2 * count_symbol(c, "cannon")
	s += mini(int(c["veteran"]), int(d.get("veteran", 0)))
	if d.has("musket_per_town"):
		s += mini(towns_held(p["index"]), int(d["musket_per_town"]))
	if s > 0 and attacking and cities[target]["tier"] == "village":
		s += int(d.get("village_siege_bonus", 0))
	if s > 0 and not attacking:
		s += int(d.get("defend_bonus", 0))
	if "coastal" in cities[target].get("tags", []) and count_symbol(c, "ship") > 0:
		s = maxi(s, 1)
	return s


## How much a card is worth keeping: the AI and auto-picks spend the cheapest cards first.
func worth(c: Dictionary) -> float:
	if db.is_status(c):
		return -1.0
	var w := float(symbols(c).size()) + coin_value(c) * 0.3
	var d := db.def_of(c)
	if d.has("action") or d.has("free"):
		w += 1.5
	if db.is_city(c):
		w += 1.0
	return w


# --- Board queries -------------------------------------------------------------------------

func owned(i: int) -> Array:
	var out: Array = []
	for id in cities:
		if cities[id]["owner"] is int and cities[id]["owner"] == i:
			out.append(id)
	return out


func towns_held(i: int) -> int:
	var n := 0
	for id in owned(i):
		if cities[id]["tier"] == "town":
			n += 1
	return n


func is_independent(id: String) -> bool:
	var o = cities[id]["owner"]
	return o is String and String(o).begins_with("ind")


func is_besieged(id: String) -> bool:
	for s in sieges:
		if s["target"] == id:
			return true
	return false


## Cities linked back to the Capital through your own cities (no trails).
func supplied(i: int) -> Dictionary:
	var cap: String = players[i]["capital"]
	var out := {}
	if not (cities[cap]["owner"] is int and cities[cap]["owner"] == i):
		return out
	var queue: Array = [cap]
	out[cap] = true
	while not queue.is_empty():
		var u: String = queue.pop_front()
		for e in adj[u]:
			var v: String = e["to"]
			if e["type"] == "trail" or out.has(v):
				continue
			if cities[v]["owner"] is int and cities[v]["owner"] == i:
				out[v] = true
				queue.append(v)
	return out


## Hop distance from the player's Capital (movement links only).
func hops_from_capital(i: int, target: String) -> int:
	var cap: String = players[i]["capital"]
	var dist := {cap: 0}
	var queue: Array = [cap]
	while not queue.is_empty():
		var u: String = queue.pop_front()
		if u == target:
			return dist[u]
		for e in adj[u]:
			if e["type"] != "trail" and not dist.has(e["to"]):
				dist[e["to"]] = dist[u] + 1
				queue.append(e["to"])
	return 99


## Hops from the nearest owned city over every link type, for raids.
func raid_distance(i: int, target: String) -> int:
	var dist := {}
	var queue: Array = []
	for id in owned(i):
		dist[id] = 0
		queue.append(id)
	while not queue.is_empty():
		var u: String = queue.pop_front()
		if u == target:
			return dist[u]
		for e in adj[u]:
			if not dist.has(e["to"]):
				dist[e["to"]] = dist[u] + 1
				queue.append(e["to"])
	return 99


func defence(target: String) -> int:
	var c: Dictionary = cities[target]
	var d: int = db.rule("base_defence")
	if c["tier"] == "capital":
		d = db.rule("capital_defence")
	if c["fort"] or _annexed_fort(target):
		d += db.rule("fort_defence")
	return d


func _annexed_fort(target: String) -> bool:
	var o = cities[target]["owner"]
	if not (o is int):
		return false
	for zone in ["deck", "hand", "discard"]:
		for c in players[o][zone]:
			if c["def"] == "city" and c["city"] == target and c["annex"] == "fort":
				return true
	return false


func _annexed_town(i: int, target: String) -> bool:
	for zone in ["deck", "hand", "discard"]:
		for c in players[i][zone]:
			if c["def"] == "city" and c["city"] == target and c["annex"] == "town":
				return true
	return false


func city_prestige(i: int, id: String) -> int:
	var c: Dictionary = cities[id]
	var v: int = c["prestige"]
	if c["tier"] == "town" or _annexed_town(i, id):
		v *= int(db.rule("town_multiplier"))
	return v


func prestige(i: int) -> int:
	var total: int = players[i]["captured"]
	for id in owned(i):
		total += city_prestige(i, id)
	var per: int = db.rule("promote_prestige") + (1 if power_of(i) == "belcourt" else 0)
	total += players[i]["legacy"].size() * per
	return total


func unrest_in_hand(p: Dictionary) -> int:
	var n := 0
	for c in p["hand"]:
		if c["def"] == "unrest":
			n += 1
	return n


## Valdoro's Treasure Fleet: sieges open with +1 strength.
func opening_bonus(i: int) -> int:
	return 1 if power_of(i) == "valdoro" else 0


func promote_cost(i: int) -> int:
	return 3 if power_of(i) == "belcourt" else db.rule("promote_cost")


# --- Turn flow ----------------------------------------------------------------------------

func _start_turn() -> void:
	var p: Dictionary = players[current]
	p["actions"] = db.rule("actions_per_turn")
	p["flags"] = {}
	p["free_used"] = {}
	p["bribed_this_turn"] = false
	log_event("— Round %d: %s's turn —" % [round_number, power_name(current)])
	_resolve_sieges()
	if over:
		return
	_check_collapse(p)
	emit_signal("changed")


func _resolve_sieges() -> void:
	for s in sieges.duplicate():
		var lead: int = s["att"] - s["def"]
		if s["attacker"] == current and lead >= int(db.rule("siege_attacker_lead")):
			_capture(s)
		elif s["defender"] == current and -lead >= int(db.rule("siege_defender_lead")):
			_break_siege(s)
		if over:
			return


func _end_siege(s: Dictionary, winner_i: int) -> void:
	sieges.erase(s)
	var loser_i: int = s["defender"] if winner_i == s["attacker"] else s["attacker"]
	var win_cards: Array = s["att_cards"] if winner_i == s["attacker"] else s["def_cards"]
	var lose_cards: Array = s["def_cards"] if winner_i == s["attacker"] else s["att_cards"]
	if winner_i >= 0:
		for c in win_cards:
			var vmax := int(db.def_of(c).get("veteran", 0))
			if vmax > 0:
				c["veteran"] = mini(c["veteran"] + 1, vmax)
			players[winner_i]["discard"].append(c)
		# Grow cards that grow on siege wins, anywhere in the winner's deck.
		for zone in ["deck", "hand", "discard"]:
			for c in players[winner_i][zone]:
				var g: Dictionary = db.def_of(c).get("grow", {})
				if g.get("on", "") == "siege_win":
					c["grow"] = mini(c["grow"] + 1, int(g["max"]) - _base_coin(c))
	if loser_i >= 0 and loser_i < 2:
		# The loser spends its strongest committed Charter card for the campaign.
		var best := -1
		for k in lose_cards.size():
			if db.is_charter(lose_cards[k]) and (best == -1 or worth(lose_cards[k]) > worth(lose_cards[best])):
				best = k
		for k in lose_cards.size():
			if k == best:
				players[loser_i]["spent"].append(lose_cards[k])
				log_event("%s loses %s in the fighting." % [power_name(loser_i), db.card_name(lose_cards[k], cities)])
			else:
				players[loser_i]["discard"].append(lose_cards[k])


func _capture(s: Dictionary) -> void:
	var t: String = s["target"]
	var a: int = s["attacker"]
	var c: Dictionary = cities[t]
	var old_owner = c["owner"]
	var value: int = c["prestige"]
	players[a]["captured"] += db.rule("captured_town_prestige") if c["tier"] == "town" else db.rule("captured_village_prestige")
	log_event("%s captures %s!" % [power_name(a), c["name"]])
	last_events.append({"type": "capture", "city": t, "by": a})
	_end_siege(s, a)
	if c["tier"] == "capital":
		_transfer_city(t, a, old_owner)
		_finish(a, "%s took the enemy Capital, %s." % [power_name(a), c["name"]])
		return
	c["tier"] = "village"
	c["fort"] = false
	_transfer_city(t, a, old_owner)
	if power_of(a) == "valdoro":
		players[a]["gold"] += value
		log_event("Treasure Fleet: +%d gold." % value)
	add_unrest(players[a], 1 if power_of(a) == "valdoro" else 0, "plunder breeds resentment")


func _break_siege(s: Dictionary) -> void:
	log_event("%s holds %s; the siege is broken." % [power_name(s["defender"]), cities[s["target"]]["name"]])
	last_events.append({"type": "siege_broken", "city": s["target"]})
	_end_siege(s, s["defender"])


## Moves ownership; the old owner's card becomes a Ruin and the new owner gains the card.
func _transfer_city(t: String, to, from) -> void:
	cities[t]["owner"] = to
	if from is int:
		for zone in ["deck", "hand", "discard", "reserve"]:
			for card in players[from][zone]:
				if card["def"] == "city" and card["city"] == t:
					card["def"] = "ruin"
	if to is int:
		var restored := false
		for zone in ["deck", "hand", "discard", "reserve"]:
			for card in players[to][zone]:
				if card["def"] == "ruin" and card["city"] == t:
					card["def"] = "city"
					restored = true
		if not restored:
			players[to]["discard"].append(db.new_city_card(t))


## Optional rule, off by default (collapse_unrest = 0): Unrest only clogs the deck.
func _check_collapse(p: Dictionary) -> void:
	var limit: int = db.rule("collapse_unrest")
	if limit <= 0 or unrest_in_hand(p) < limit:
		return
	var i: int = p["index"]
	var worst := ""
	var worst_d := -1
	for id in owned(i):
		if cities[id]["tier"] == "capital" or is_besieged(id):
			continue
		var d := hops_from_capital(i, id)
		if d > worst_d:
			worst_d = d
			worst = id
	# The Unrest burns out either way.
	for c in p["hand"].duplicate():
		if c["def"] == "unrest":
			_remove_from_hand(p, c["uid"])
			p["spent"].append(c)
	if worst == "":
		log_event("%s's people riot, but there is no city to lose." % power_name(i))
		return
	log_event("COLLAPSE: %s revolts against %s and turns neutral." % [cities[worst]["name"], power_name(i)])
	last_events.append({"type": "collapse", "city": worst})
	cities[worst]["tier"] = "village"
	_transfer_city(worst, null, i)


func end_turn() -> void:
	if over:
		return
	var p: Dictionary = players[current]
	var extra := 0
	if power_of(current) == "austerholt":
		extra = mini(towns_held(current), 2)
	var target: int = int(db.rule("hand_size")) + extra + int(p.get("hand_bonus", 0))
	if not db.rule("keep_hand"):
		# Slay the Spire style: the unplayed hand is discarded and a fresh one drawn.
		p["discard"].append_array(p["hand"])
		p["hand"] = []
	if p["hand"].size() < target:
		_draw(p, target - p["hand"].size())
	if current == RIVAL:
		round_number += 1
		if round_number > int(db.rule("rounds")):
			_finish_on_prestige()
			return
	current = other(current)
	_start_turn()


func _finish_on_prestige() -> void:
	var a := prestige(PLAYER)
	var b := prestige(RIVAL)
	if a >= b:
		_finish(PLAYER, "Prestige %d to %d." % [a, b])
	else:
		_finish(RIVAL, "Prestige %d to %d." % [b, a])


func _finish(w: int, reason: String) -> void:
	over = true
	winner = w
	end_reason = reason
	log_event("Campaign over: %s wins. %s" % [power_name(w), reason])
	last_events.append({"type": "over", "winner": w})
	emit_signal("changed")


func margin() -> int:
	return prestige(PLAYER) - prestige(RIVAL)


# --- Market ----------------------------------------------------------------------------------

func _refill_market() -> void:
	var pool: Array = db.pool(power_of(PLAYER))
	for id in db.pool(power_of(RIVAL)):
		if not (id in pool):
			pool.append(id)
	while market.size() < int(db.rule("market_size")) and not pool.is_empty():
		market.append(db.new_card(pool[rng.randi() % pool.size()]))


func market_cost(c: Dictionary) -> int:
	return int(db.def_of(c).get("cost", 3))


func can_buy(i: int, c: Dictionary) -> bool:
	var pw: String = db.def_of(c)["power"]
	return pw == "neutral" or pw == power_of(i)


# --- Legal actions ---------------------------------------------------------------------------

## Every action the current player can take now. Each is a Dictionary with
## "kind", "label", "cards" (uids played), "free" (true if it costs no action)
## and kind-specific fields such as "target".
func legal_actions(i: int = -1) -> Array:
	if i == -1:
		i = current
	var out: Array = []
	if over or i != current:
		return out
	var p: Dictionary = players[i]
	if p["actions"] > 0:
		_settle_actions(p, out)
		_develop_fortify_actions(p, out)
		_siege_actions(p, out)
		_raid_actions(p, out)
		_economy_actions(p, out)
		_card_actions(p, out)
		_bribe_actions(p, out)
	_free_actions(p, out)
	out.append({"kind": "end", "label": "End turn", "cards": [], "free": true})
	return out


## Cheapest card in `pool` that passes `test` and is not in `used`.
func _pick(pool: Array, used: Array, test: Callable) -> Dictionary:
	var best: Dictionary = {}
	for c in pool:
		if c["uid"] in used or not test.call(c):
			continue
		if best.is_empty() or worth(c) < worth(best):
			best = c
	return best


func _usable_city_cards(p: Dictionary) -> Array:
	var sup := supplied(p["index"])
	var out: Array = []
	for c in p["hand"]:
		if c["def"] == "city" and sup.has(c["city"]) and not is_besieged(c["city"]):
			out.append(c)
	return out


## Hand cards that can pay for symbols: Charter, Colony, and usable City cards.
func _payers(p: Dictionary) -> Array:
	var sup := supplied(p["index"])
	var out: Array = []
	for c in p["hand"]:
		if db.is_status(c):
			continue
		if c["def"] == "city" and (not sup.has(c["city"]) or is_besieged(c["city"])):
			continue
		out.append(c)
	return out


func _names(uids: Array) -> String:
	var p: Dictionary = players[current]
	var parts: Array = []
	for uid in uids:
		parts.append(db.card_name(_find_in_hand(p, uid), cities))
	return ", ".join(parts)


func _settle_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	var payers := _payers(p)
	var no_origin: bool = p["flags"].get("settle_no_origin", false)
	var no_settler: bool = p["flags"].get("settle_no_settler", false)
	var origins := _usable_city_cards(p)
	var sup := supplied(i)
	var seen := {}
	for id in cities:
		if cities[id]["owner"] != null:
			continue
		# Find a route in: an origin City card (or any supplied city with Royal Charter).
		for e in adj[id]:
			if e["type"] == "trail" or seen.has(id):
				continue
			var from: String = e["to"]
			var origin: Dictionary = {}
			if no_origin:
				if not sup.has(from):
					continue
			else:
				for oc in origins:
					if oc["city"] == from:
						origin = oc
						break
				if origin.is_empty():
					continue
			var used: Array = [] if origin.is_empty() else [origin["uid"]]
			var link_type: String = e["type"]
			var transport := _pick(payers, used, func(c): return has_transport(c, link_type))
			if transport.is_empty():
				continue
			used.append(transport["uid"])
			if cities[id]["settler_required"] and not no_settler:
				var settler := _pick(payers, used, func(c): return count_symbol(c, "settler") > 0)
				if settler.is_empty():
					continue
				used.append(settler["uid"])
			seen[id] = true
			var far := hops_from_capital(i, id) >= int(db.rule("far_settle_hops"))
			out.append({"kind": "settle", "target": id, "cards": used, "free": false, "far": far,
				"label": "Settle %s%s" % [cities[id]["name"], " (+1 Unrest, far)" if far else ""]})


func _develop_fortify_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	var payers := _payers(p)
	for oc in _usable_city_cards(p):
		var id: String = oc["city"]
		var c: Dictionary = cities[id]
		if c["tier"] == "village":
			var used: Array = [oc["uid"]]
			var ok := true
			if not p["flags"].get("develop_no_settler", false):
				var s := _pick(payers, used, func(x): return count_symbol(x, "settler") > 0)
				if s.is_empty():
					ok = false
				else:
					used.append(s["uid"])
			if ok:
				out.append({"kind": "develop", "target": id, "cards": used, "free": false,
					"label": "Develop %s into a Town" % c["name"]})
		if not c["fort"] and p["gold"] >= int(db.rule("fortify_cost")):
			out.append({"kind": "fortify", "target": id, "cards": [oc["uid"]], "free": false,
				"label": "Fortify %s (%d gold)" % [c["name"], db.rule("fortify_cost")]})
	if i < 0:
		pass


func _siege_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	var payers := _payers(p)
	var attacking := false
	for s in sieges:
		if s["attacker"] == i:
			attacking = true
	if not attacking:
		var origins := _usable_city_cards(p)
		var seen := {}
		for oc in origins:
			for e in adj[oc["city"]]:
				var t: String = e["to"]
				var o = cities[t]["owner"]
				if e["type"] == "trail" or o == null or (o is int and o == i) or is_besieged(t) or seen.has(t):
					continue
				var used: Array = [oc["uid"]]
				var link_type: String = e["type"]
				var transport := _pick(payers, used, func(c): return has_transport(c, link_type))
				if transport.is_empty():
					continue
				used.append(transport["uid"])
				var best: Dictionary = {}
				var best_s := 0
				for c in payers:
					if c["uid"] in used:
						continue
					var st := strength(p, c, t, true)
					var cost := count_symbol(c, "cannon") * int(db.rule("cannon_fire_cost"))
					if st > best_s and cost <= p["gold"]:
						best_s = st
						best = c
				if best.is_empty():
					continue
				used.append(best["uid"])
				best_s += opening_bonus(i)
				seen[t] = true
				out.append({"kind": "besiege", "target": t, "cards": used, "free": false, "strength": best_s,
					"defence": defence(t),
					"label": "Besiege %s (strength %d vs defence %d)" % [cities[t]["name"], best_s, defence(t)]})
	for s in sieges:
		if s["attacker"] != i and s["defender"] != i:
			continue
		var att: bool = s["attacker"] == i
		var best: Dictionary = {}
		var best_s := 0
		for c in payers:
			var st := strength(p, c, s["target"], att)
			var cost := count_symbol(c, "cannon") * int(db.rule("cannon_fire_cost")) if att else 0
			if st > best_s and cost <= p["gold"]:
				best_s = st
				best = c
		if not best.is_empty():
			out.append({"kind": "reinforce", "target": s["target"], "cards": [best["uid"]], "free": false, "strength": best_s,
				"label": "Reinforce %s with %s (+%d)" % [cities[s["target"]]["name"], db.card_name(best, cities), best_s]})


func _raid_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	var o := other(i)
	var raiders: Array = []
	var total := 0
	for c in _payers(p):
		var r := raid_value(p, c)
		if r > 0:
			raiders.append(c)
			total += r
	if total == 0:
		return
	raiders.sort_custom(func(a, b): return raid_value(p, a) > raid_value(p, b))
	for id in owned(o):
		var c: Dictionary = cities[id]
		if c["tier"] == "capital" or c["fort"] or _annexed_fort(id):
			continue
		var dist := raid_distance(i, id)
		if dist > total:
			continue
		var used: Array = []
		var got := 0
		for r in raiders:
			if got >= dist:
				break
			used.append(r["uid"])
			got += raid_value(p, r)
		out.append({"kind": "raid", "target": id, "cards": used, "free": false,
			"label": "Raid %s (range %d)" % [c["name"], dist]})


func _economy_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	var charter_coins: Array = []
	var all_coins: Array = []
	var gold_a := 0
	var gold_b := 0
	for c in _payers(p):
		var v := coin_value(c)
		if v <= 0:
			continue
		all_coins.append(c["uid"])
		gold_b += v
		if not db.is_city(c):
			charter_coins.append(c["uid"])
			gold_a += v
	if not charter_coins.is_empty():
		out.append({"kind": "collect", "cards": charter_coins, "free": false, "gold": gold_a,
			"label": "Collect %d gold from Charter cards" % gold_a})
	if all_coins.size() > charter_coins.size():
		out.append({"kind": "collect", "cards": all_coins, "free": false, "gold": gold_b,
			"label": "Collect %d gold from all coin cards" % gold_b})
	# Buying from the Crown Market.
	for k in market.size():
		var mc: Dictionary = market[k]
		if can_buy(i, mc) and p["gold"] >= market_cost(mc):
			out.append({"kind": "muster", "index": k, "cards": [], "free": false,
				"label": "Buy %s (%d gold)" % [db.card_name(mc), market_cost(mc)]})
	# Promote.
	if p["gold"] >= promote_cost(i):
		for c in p["hand"]:
			if db.is_charter(c):
				out.append({"kind": "promote", "cards": [c["uid"]], "free": false,
					"label": "Promote %s (%d gold)" % [db.card_name(c), promote_cost(i)]})


func _card_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	for c in p["hand"]:
		var action: String = db.def_of(c).get("action", "")
		match action:
			"trade":
				var goods: Array = [c["uid"]]
				var n := goods_count(c)
				for g in _payers(p):
					if g["uid"] != c["uid"] and goods_count(g) > 0:
						goods.append(g["uid"])
						n += goods_count(g)
				var price: int = db.rule("goods_price")
				for id in owned(i):
					if cities[id]["tier"] == "port":
						price = db.rule("port_goods_price")
				var gold: int = n * price + coin_value(c)
				out.append({"kind": "trade", "cards": goods, "free": false, "gold": gold,
					"label": "Trade with %s: %d gold" % [db.card_name(c), gold]})
			"govern":
				out.append({"kind": "govern", "cards": [c["uid"]], "free": false,
					"label": "Govern: clear Unrest and Ruins from hand, draw 1"})
			"rewrite":
				var trail := _best_trail(i)
				if not trail.is_empty():
					out.append({"kind": "rewrite", "cards": [c["uid"]], "free": false, "a": trail["a"], "b": trail["b"],
						"label": "Build a road from %s to %s" % [cities[trail["a"]]["name"], cities[trail["b"]]["name"]]})
			"annex":
				var host := _annex_host(p, c)
				if not host.is_empty():
					out.append({"kind": "annex", "cards": [c["uid"]], "free": false, "host": host["uid"],
						"label": "Annex %s to %s" % [db.card_name(c), db.card_name(host, cities)]})
			"inscribe":
				var host2 := _inscribe_host(p, c)
				if not host2.is_empty():
					out.append({"kind": "inscribe", "cards": [c["uid"]], "free": false, "host": host2["uid"],
						"label": "Inscribe %s onto %s" % [db.def_of(c)["inscribe"], db.card_name(host2, cities)]})


func _best_trail(i: int) -> Dictionary:
	var mine := {}
	for id in owned(i):
		mine[id] = true
	var best: Dictionary = {}
	var best_len := -1.0
	for l in map["links"]:
		if l["type"] != "trail" or not (mine.has(l["a"]) or mine.has(l["b"])):
			continue
		var a: Array = cities[l["a"]]["pos"]
		var b: Array = cities[l["b"]]["pos"]
		var length := Vector2(a[0], a[1]).distance_to(Vector2(b[0], b[1]))
		if length > best_len:
			best_len = length
			best = l
	return best


func _annex_host(p: Dictionary, card: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for c in p["hand"]:
		if c["def"] == "city" and c["annex"] == "" and cities[c["city"]]["owner"] is int and cities[c["city"]]["owner"] == p["index"]:
			if best.is_empty() or cities[c["city"]]["prestige"] > cities[best["city"]]["prestige"]:
				best = c
	return best


func _inscribe_host(p: Dictionary, card: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for c in p["hand"]:
		if c["uid"] == card["uid"] or not db.is_charter(c) or symbols(c).size() >= 4:
			continue
		if best.is_empty() or worth(c) > worth(best):
			best = c
	return best


func _bribe_actions(p: Dictionary, out: Array) -> void:
	var i: int = p["index"]
	if power_of(i) != "marevento" or p["bribed_this_turn"]:
		return
	var sup := supplied(i)
	var discount := 2 if p["flags"].get("cheap_bribe", false) else 0
	var seen := {}
	for id in sup:
		for e in adj[id]:
			var t: String = e["to"]
			var c: Dictionary = cities[t]
			if seen.has(t) or c["owner"] == null or (c["owner"] is int and c["owner"] == i):
				continue
			if c["tier"] != "village" or c["fort"] or is_besieged(t):
				continue
			var cost := maxi(0, 2 * int(c["prestige"]) - discount)
			if p["gold"] < cost:
				continue
			seen[t] = true
			out.append({"kind": "bribe", "target": t, "cards": [], "free": false, "cost": cost,
				"label": "Bribe %s (%d gold)" % [c["name"], cost]})


func _free_actions(p: Dictionary, out: Array) -> void:
	for c in p["hand"]:
		var ops: Array = db.def_of(c).get("free", [])
		if ops.is_empty() or p["free_used"].has(c["uid"]):
			continue
		if not _free_ok(p, c, ops):
			continue
		out.append({"kind": "free", "cards": [c["uid"]], "free": true,
			"label": "Play %s (free): %s" % [db.card_name(c), db.def_of(c).get("text", "").trim_prefix("Free: ")]})


func _free_ok(p: Dictionary, card: Dictionary, ops: Array) -> bool:
	for op in ops:
		match op["op"]:
			"remove_unrest":
				if unrest_in_hand(p) == 0:
					return false
			"promote_self":
				if owned(p["index"]).size() < int(op.get("min_cities", 0)):
					return false
			"promote_weakest":
				if p["gold"] < int(op["cost"]) or _weakest_charter(p, card).is_empty():
					return false
			"take_independent":
				if _independent_neighbour(p["index"]) == "":
					return false
	return true


func _weakest_charter(p: Dictionary, except: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for c in p["hand"]:
		if c["uid"] == except["uid"] or not db.is_charter(c):
			continue
		if best.is_empty() or worth(c) < worth(best):
			best = c
	return best


func _independent_neighbour(i: int) -> String:
	for id in supplied(i):
		for e in adj[id]:
			if e["type"] != "trail" and is_independent(e["to"]) and not is_besieged(e["to"]):
				return e["to"]
	return ""


# --- Applying actions ----------------------------------------------------------------------

## Applies an action from legal_actions(). Returns false if it is no longer legal.
func apply(action: Dictionary) -> bool:
	last_events.clear()
	if over:
		return false
	var p: Dictionary = players[current]
	var i: int = current
	if action["kind"] == "end":
		end_turn()
		return true
	if not action["free"]:
		if p["actions"] <= 0:
			return false
		p["actions"] -= 1
	match action["kind"]:
		"settle":
			var t: String = action["target"]
			_play_cards(p, action["cards"])
			_transfer_city(t, i, null)
			# The new city card goes on top of the discard pile (A Few Acres of Snow).
			log_event("%s settles %s." % [power_name(i), cities[t]["name"]])
			last_events.append({"type": "settle", "city": t, "by": i})
			if action.get("far", false):
				add_unrest(p, 1, "far from the Capital")
		"develop":
			var t2: String = action["target"]
			_play_cards(p, action["cards"])
			cities[t2]["tier"] = "town"
			log_event("%s develops %s into a Town." % [power_name(i), cities[t2]["name"]])
		"fortify":
			var t3: String = action["target"]
			_play_cards(p, action["cards"])
			p["gold"] -= int(db.rule("fortify_cost"))
			cities[t3]["fort"] = true
			log_event("%s fortifies %s." % [power_name(i), cities[t3]["name"]])
		"besiege":
			_do_besiege(p, action)
		"reinforce":
			_do_reinforce(p, action)
		"raid":
			_do_raid(p, action)
		"collect":
			_play_cards(p, action["cards"])
			p["gold"] += int(action["gold"])
			log_event("%s collects %d gold." % [power_name(i), action["gold"]])
		"trade":
			_play_cards(p, action["cards"])
			p["gold"] += int(action["gold"])
			log_event("%s trades for %d gold." % [power_name(i), action["gold"]])
		"muster":
			var k: int = action["index"]
			var mc: Dictionary = market[k]
			p["gold"] -= market_cost(mc)
			market.remove_at(k)
			p["discard"].append(mc)
			p.get_or_add("bought", []).append(mc)
			log_event("%s buys %s." % [power_name(i), db.card_name(mc)])
			_refill_market()
		"promote":
			var pc := _remove_from_hand(p, action["cards"][0])
			p["gold"] -= promote_cost(i)
			p["legacy"].append(pc)
			log_event("%s promotes %s into its Legacy." % [power_name(i), db.card_name(pc)])
		"govern":
			_play_cards(p, action["cards"])
			var cleared := 0
			for c in p["hand"].duplicate():
				if cleared < 2 and db.is_status(c):
					_remove_from_hand(p, c["uid"])
					p["spent"].append(c)
					cleared += 1
			_draw(p, 1)
			log_event("%s governs: %d status cards cleared." % [power_name(i), cleared])
		"rewrite":
			_play_cards(p, action["cards"])
			for l in map["links"]:
				if l["type"] == "trail" and ((l["a"] == action["a"] and l["b"] == action["b"]) or (l["a"] == action["b"] and l["b"] == action["a"])):
					l["type"] = "road"
			for id in [action["a"], action["b"]]:
				for e in adj[id]:
					if e["to"] == action["a"] or e["to"] == action["b"]:
						e["type"] = "road"
			log_event("%s builds a road from %s to %s." % [power_name(i), cities[action["a"]]["name"], cities[action["b"]]["name"]])
			last_events.append({"type": "rewrite"})
		"annex":
			var host := _find_in_hand(p, action["host"])
			var card := _remove_from_hand(p, action["cards"][0])
			host["annex"] = db.def_of(card).get("annex", "fort")
			p["spent"].append(card)
			log_event("%s annexes %s to %s." % [power_name(i), db.card_name(card), db.card_name(host, cities)])
		"inscribe":
			var host2 := _find_in_hand(p, action["host"])
			var card2 := _remove_from_hand(p, action["cards"][0])
			var sym: String = db.def_of(card2)["inscribe"]
			host2["extra"].append(sym)
			p["spent"].append(card2)
			log_event("%s inscribes %s onto %s." % [power_name(i), sym, db.card_name(host2)])
		"bribe":
			var t4: String = action["target"]
			p["gold"] -= int(action["cost"])
			p["bribed_this_turn"] = true
			var from = cities[t4]["owner"]
			_transfer_city(t4, i, from)
			log_event("%s bribes %s to switch sides." % [power_name(i), cities[t4]["name"]])
			last_events.append({"type": "capture", "city": t4, "by": i})
		"free":
			_do_free(p, action)
		_:
			push_error("Unknown action %s" % action["kind"])
			return false
	emit_signal("changed")
	return true


func _do_besiege(p: Dictionary, action: Dictionary) -> void:
	var i: int = p["index"]
	var t: String = action["target"]
	var cards: Array = action["cards"]
	var strength_uid: int = cards[cards.size() - 1]
	var sc := _find_in_hand(p, strength_uid)
	var st := strength(p, sc, t, true) + opening_bonus(i)
	p["gold"] -= count_symbol(sc, "cannon") * int(db.rule("cannon_fire_cost"))
	_play_cards(p, cards.slice(0, cards.size() - 1))
	_remove_from_hand(p, strength_uid)
	var o = cities[t]["owner"]
	var s := {"target": t, "attacker": i, "defender": o if o is int else -1,
		"att": st, "def": defence(t), "att_cards": [sc], "def_cards": []}
	sieges.append(s)
	log_event("%s besieges %s: strength %d against %d." % [power_name(i), cities[t]["name"], st, s["def"]])
	last_events.append({"type": "siege", "city": t, "by": i})


func _do_reinforce(p: Dictionary, action: Dictionary) -> void:
	var i: int = p["index"]
	for s in sieges:
		if s["target"] != action["target"]:
			continue
		var att: bool = s["attacker"] == i
		var c := _find_in_hand(p, action["cards"][0])
		var st := strength(p, c, s["target"], att)
		if att:
			p["gold"] -= count_symbol(c, "cannon") * int(db.rule("cannon_fire_cost"))
		_remove_from_hand(p, c["uid"])
		if att:
			s["att"] += st
			s["att_cards"].append(c)
		else:
			s["def"] += st
			s["def_cards"].append(c)
		log_event("%s reinforces %s (+%d). Now %d against %d." % [power_name(i), cities[s["target"]]["name"], st, s["att"], s["def"]])


func _do_raid(p: Dictionary, action: Dictionary) -> void:
	var i: int = p["index"]
	var t: String = action["target"]
	var o := other(i)
	_play_cards(p, action["cards"])
	var dp: Dictionary = players[o]
	# The defender blocks automatically with a Militia or the raided city's own card.
	var blocker: Dictionary = {}
	for c in dp["hand"]:
		if db.def_of(c).get("block_raid", false) or (c["def"] == "city" and c["city"] == t):
			blocker = c
			break
	if not blocker.is_empty():
		_remove_from_hand(dp, blocker["uid"])
		dp["discard"].append(blocker)
		log_event("%s raids %s, but %s blocks it with %s." % [power_name(i), cities[t]["name"], power_name(o), db.card_name(blocker, cities)])
		return
	var c: Dictionary = cities[t]
	if c["tier"] == "town":
		c["tier"] = "village"
		log_event("%s raids %s: the Town is burned back to a village." % [power_name(i), c["name"]])
	else:
		_transfer_city(t, null, o)
		p["captured"] += db.rule("captured_village_prestige")
		log_event("%s raids %s: the village is lost." % [power_name(i), c["name"]])
	last_events.append({"type": "raid", "city": t, "by": i})
	add_unrest(dp, int(db.rule("raid_unrest")), "raided")
	if power_of(i) == "zahir":
		var stolen := mini(2, dp["gold"])
		dp["gold"] -= stolen
		p["gold"] += stolen
		if stolen > 0:
			log_event("Corsairs steal %d gold." % stolen)


func _do_free(p: Dictionary, action: Dictionary) -> void:
	var uid: int = action["cards"][0]
	var c := _find_in_hand(p, uid)
	var ops: Array = db.def_of(c).get("free", [])
	p["free_used"][uid] = true
	var promote_self := false
	for op in ops:
		if op["op"] == "promote_self":
			promote_self = true
	if promote_self:
		_remove_from_hand(p, uid)
		p["legacy"].append(c)
		log_event("%s promotes %s for free." % [power_name(p["index"]), db.card_name(c)])
		return
	log_event("%s plays %s." % [power_name(p["index"]), db.card_name(c)])
	_play_cards(p, [uid])
	for op in ops:
		_run_op(p, c, op)


func _run_op(p: Dictionary, card: Dictionary, op: Dictionary) -> void:
	var i: int = p["index"]
	match op["op"]:
		"draw":
			_draw(p, int(op["n"]))
		"gold":
			p["gold"] += int(op["n"])
		"unrest":
			add_unrest(p, int(op["n"]), db.card_name(card))
		"remove_unrest":
			var n: int = op["n"]
			for c in p["hand"].duplicate():
				if n > 0 and c["def"] == "unrest":
					_remove_from_hand(p, c["uid"])
					p["spent"].append(c)
					n -= 1
		"flag":
			p["flags"][op["flag"]] = true
		"promote_weakest":
			var w := _weakest_charter(p, card)
			if not w.is_empty() and p["gold"] >= int(op["cost"]):
				p["gold"] -= int(op["cost"])
				_remove_from_hand(p, w["uid"])
				p["legacy"].append(w)
				log_event("%s promotes %s." % [power_name(i), db.card_name(w)])
		"gold_per_promoted":
			p["gold"] += p["legacy"].size()
		"rival_unrest":
			var rp: Dictionary = players[other(i)]
			for k in int(op["n"]):
				rp["deck"].append(db.new_card("unrest"))
			_shuffle(rp["deck"])
			log_event("%s slips Unrest into %s's deck." % [power_name(i), power_name(other(i))])
		"peek":
			var names: Array = []
			for c in players[other(i)]["hand"]:
				names.append(db.card_name(c, cities))
			p["peeked"] = names
			if not p["ai"]:
				log_event("Rival hand: %s." % ", ".join(names))
		"add_cards":
			for k in int(op["n"]):
				var nc := db.new_card(op["card"])
				nc["fleeting"] = true
				nc["no_leave_unrest"] = true
				p["hand"].append(nc)
		"take_independent":
			var t := _independent_neighbour(i)
			if t != "":
				_transfer_city(t, i, cities[t]["owner"])
				log_event("%s signs a treaty: %s joins them." % [power_name(i), cities[t]["name"]])
		"cancel_intent":
			players[other(i)]["intent"] = {}
			log_event("%s's plans are thrown into confusion." % power_name(other(i)))


# --- Campaign result -------------------------------------------------------------------------

## Summary for the run screen after the campaign ends.
func result() -> Dictionary:
	var held: Array = []
	for id in owned(PLAYER):
		if cities[id]["tier"] != "capital":
			held.append(id)
	return {"won": winner == PLAYER, "margin": margin(), "reason": end_reason,
		"player_prestige": prestige(PLAYER), "rival_prestige": prestige(RIVAL), "held": held,
		"capital_taken": end_reason.find("Capital") != -1}
