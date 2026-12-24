class_name CardDB
extends RefCounted
## Loads data/cards.json and data/rules.json and makes card instances.
##
## A card instance is a Dictionary that lives in the run deck and is reused in
## every campaign, so run-long changes (Inscribe, Grow, Veteran, upgrades) stick:
##   {"uid": 12, "def": "regulars", "extra": [], "grow": 0, "veteran": 0,
##    "upgraded": false, "city": "", "annex": "", "fleeting": false, "colony": {}}
## "def" is a card id, or "city" (a map city, see "city"), "colony", "unrest", "ruin".

const CARDS_PATH := "res://data/cards.json"
const RULES_PATH := "res://data/rules.json"

const GOODS := ["fur", "sugar", "spice", "silver"]
const TRANSPORT_FOR_LINK := {"sea": "ship", "river": "boat", "road": "wagon"}

var cards: Dictionary = {}
var powers: Dictionary = {}
var rules: Dictionary = {}
var _next_uid := 1


func _init() -> void:
	var data: Dictionary = _load_json(CARDS_PATH)
	cards = data.get("cards", {})
	powers = data.get("powers", {})
	rules = _load_json(RULES_PATH)


static func _load_json(path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Could not read %s" % path)
		return {}
	return parsed


func power_ids() -> Array:
	return powers.keys()


func rule(key: String):
	return rules[key]


func new_card(def_id: String) -> Dictionary:
	var inst := {"uid": _next_uid, "def": def_id, "extra": [], "grow": 0, "veteran": 0,
		"upgraded": false, "city": "", "annex": "", "fleeting": false, "colony": {}}
	_next_uid += 1
	if cards.has(def_id) and cards[def_id].get("fleeting", false):
		inst["fleeting"] = true
	return inst


func new_city_card(city_id: String) -> Dictionary:
	var inst := new_card("city")
	inst["city"] = city_id
	return inst


## Keeps uids unique after loading a saved run.
func bump_uid(uid: int) -> void:
	_next_uid = maxi(_next_uid, uid + 1)


func starter_deck(power: String) -> Array:
	var deck: Array = []
	for id in powers[power]["starter"]:
		deck.append(new_card(id))
	return deck


## Cards a power can find in rewards and markets: its own pool plus neutral cards.
func pool(power: String, min_rarity: String = "common") -> Array:
	var out: Array = []
	for id in cards:
		var c: Dictionary = cards[id]
		if c["power"] != "neutral" and c["power"] != power:
			continue
		if c["rarity"] == "starter" or c["rarity"] == "status":
			continue
		if min_rarity == "uncommon" and c["rarity"] == "common":
			continue
		out.append(id)
	return out


func def_of(inst: Dictionary) -> Dictionary:
	return cards.get(inst["def"], {})


func is_status(inst: Dictionary) -> bool:
	return inst["def"] == "unrest" or inst["def"] == "ruin"


func is_city(inst: Dictionary) -> bool:
	return inst["def"] == "city"


func is_charter(inst: Dictionary) -> bool:
	return not is_status(inst) and not is_city(inst)


## Display name. City names come from the campaign map.
func card_name(inst: Dictionary, map_cities: Dictionary = {}) -> String:
	match inst["def"]:
		"city":
			var c: Dictionary = map_cities.get(inst["city"], {})
			return c.get("name", inst["city"])
		"colony":
			return "%s (Colony)" % inst["colony"].get("name", "Colony")
		"ruin":
			var rc: Dictionary = map_cities.get(inst["city"], {})
			return "Ruin of %s" % rc.get("name", "a city")
	var n: String = def_of(inst).get("name", inst["def"])
	return n + ("+" if inst["upgraded"] else "")


func card_text(inst: Dictionary) -> String:
	match inst["def"]:
		"city":
			return "City card. Play it as the starting point to Settle or Besiege next to it, or for its symbols."
		"colony":
			return "A city you kept from an earlier campaign. Use it for its symbols."
	var t: String = def_of(inst).get("text", "")
	if inst["annex"] != "":
		t += " (Annexed)"
	return t


func rarity(inst: Dictionary) -> String:
	if is_city(inst):
		return "city"
	if inst["def"] == "colony":
		return "colony"
	return def_of(inst).get("rarity", "common")
