class_name RivalAI
extends RefCounted
## The rival empire. It scores every legal action with simple weights, picks the
## best, and repeats until it ends its turn. Before ending it announces an Intent:
## the city it means to go after next, shown on the map like Slay the Spire's intents.
##
## Personality weights per power make each rival feel different.

const PERSONALITY := {
	"valdoro": {"settle": 1.0, "siege": 1.4, "develop": 0.8, "economy": 0.9, "raid": 1.0},
	"belcourt": {"settle": 1.0, "siege": 0.8, "develop": 1.1, "economy": 1.3, "raid": 0.9},
	"austerholt": {"settle": 1.3, "siege": 0.9, "develop": 1.4, "economy": 1.0, "raid": 0.6},
	"zahir": {"settle": 1.0, "siege": 1.0, "develop": 0.8, "economy": 1.0, "raid": 1.6},
	"marevento": {"settle": 1.0, "siege": 0.9, "develop": 0.9, "economy": 1.2, "raid": 1.0},
}

var aggression := 1.0   # raised by Age and for bosses
var noise := 0.3        # random spread in its choices: higher = more mistakes (easier)
var rng := RandomNumberGenerator.new()


func _init(seed_value: int = 0, aggression_level: float = 1.0, noise_level: float = 0.3) -> void:
	rng.seed = seed_value
	aggression = aggression_level
	noise = noise_level


## Plays the current player's whole turn. Returns the actions taken.
func take_turn(gs: GameState) -> Array:
	var taken: Array = []
	var me: int = gs.current
	for guard in 30:
		if gs.over or gs.current != me:
			break
		var action := choose(gs)
		if action["kind"] == "end":
			announce_intent(gs, me)
			gs.apply(action)
			taken.append(action)
			break
		gs.apply(action)
		taken.append(action)
	return taken


func choose(gs: GameState) -> Dictionary:
	var actions := gs.legal_actions()
	var best: Dictionary = actions.back()
	var best_score := 0.0
	for a in actions:
		var s := score(gs, a) + rng.randf() * noise
		if s > best_score:
			best_score = s
			best = a
	return best


func score(gs: GameState, a: Dictionary) -> float:
	var me: int = gs.current
	var p: Dictionary = gs.players[me]
	var w: Dictionary = PERSONALITY.get(gs.power_of(me), PERSONALITY["valdoro"])
	var rounds_left: int = int(gs.db.rule("rounds")) - gs.round_number
	var cost := 0.0
	for uid in a.get("cards", []):
		cost += maxf(0.0, gs.worth(gs._find_in_hand(p, uid))) * 0.25
	var intent: String = p["intent"].get("target", "")
	var on_intent := 2.0 if a.get("target", "") == intent and intent != "" else 0.0
	var s := 0.0
	match a["kind"]:
		"settle":
			var c: Dictionary = gs.cities[a["target"]]
			s = (4.0 + c["prestige"] * 2.0 + c["symbols"].size() * 0.5 + c.get("centrality", 0.5) * 2.0) * w["settle"]
			if a.get("far", false):
				s -= 2.0 + gs.unrest_in_hand(p)
		"develop":
			var c2: Dictionary = gs.cities[a["target"]]
			s = (2.5 + c2["prestige"] * 2.0) * w["develop"]
			if rounds_left <= 3:
				s += 2.0
		"fortify":
			s = 4.5 if _threatened(gs, me, a["target"]) else 0.3
		"besiege":
			var t: Dictionary = gs.cities[a["target"]]
			var lead: int = a["strength"] - a["defence"]
			s = (3.0 + t["prestige"] * 1.5 + lead * 2.0) * w["siege"] * aggression
			if t["tier"] == "capital":
				s += 6.0 if lead >= 0 else 0.0
			if lead < -1:
				s -= 4.0
			if gs.is_independent(a["target"]):
				s -= 1.0
		"reinforce":
			s = _reinforce_score(gs, me, a)
		"raid":
			var rc: Dictionary = gs.cities[a["target"]]
			s = (3.0 + rc["prestige"] * 1.5) * w["raid"]
		"collect":
			s = (1.0 + a["gold"] * 0.9) * w["economy"] if p["gold"] < 6 else 0.6
		"trade":
			s = a["gold"] * 1.1 * w["economy"]
		"muster":
			var mc: Dictionary = gs.market[a["index"]]
			s = 1.5 + gs.market_cost(mc) * 0.5 if rounds_left >= 3 else 0.2
		"promote":
			s = 3.5 if rounds_left <= 2 else 0.4
		"govern":
			var bad := 0
			for c3 in p["hand"]:
				if gs.db.is_status(c3):
					bad += 1
			s = bad * 3.0 - 0.5
		"rewrite", "annex", "inscribe":
			s = 2.5
		"bribe":
			s = 5.0 + gs.cities[a["target"]]["prestige"] * 2.0
		"free":
			s = 2.5
		"end":
			s = 0.1
	return s + on_intent - cost


func _threatened(gs: GameState, me: int, city: String) -> bool:
	if gs.is_besieged(city):
		return true
	for e in gs.adj[city]:
		var o = gs.cities[e["to"]]["owner"]
		if o is int and o != me:
			return true
	return false


func _reinforce_score(gs: GameState, me: int, a: Dictionary) -> float:
	for s in gs.sieges:
		if s["target"] != a["target"]:
			continue
		var lead: int = s["att"] - s["def"]
		if s["attacker"] == me:
			if lead >= int(gs.db.rule("siege_attacker_lead")):
				return 0.2
			return 5.0 + (3.0 if lead + int(a["strength"]) >= 2 else 0.0)
		# Defending: losing the city is bad, a Capital is worse.
		var danger := 9.0 if lead >= 0 else 1.0
		if gs.cities[s["target"]]["tier"] == "capital":
			danger += 6.0
		return danger
	return 0.0


## Picks the city the rival means to go after next turn, and records it so the
## player can see it. Best enemy city next to the rival's land, else the best
## neutral city to settle.
func announce_intent(gs: GameState, me: int) -> void:
	var best := ""
	var best_v := -1.0
	var kind := "settle"
	for id in gs.owned(me):
		for e in gs.adj[id]:
			if e["type"] == "trail":
				continue
			var t: String = e["to"]
			var c: Dictionary = gs.cities[t]
			var v := float(c["prestige"])
			var k := "settle"
			if c["owner"] is int and c["owner"] != me:
				v = c["prestige"] * 1.5 * aggression + (4.0 if c["tier"] == "capital" else 0.0) - gs.defence(t)
				k = "attack"
			elif c["owner"] != null:
				continue
			if v > best_v:
				best_v = v
				best = t
				kind = k
	if best == "":
		gs.players[me]["intent"] = {}
		return
	gs.players[me]["intent"] = {"target": best, "kind": kind}
	var verb := "march on" if kind == "attack" else "settle"
	gs.log_event("%s's Intent: %s %s." % [gs.power_name(me), verb, gs.cities[best]["name"]])
