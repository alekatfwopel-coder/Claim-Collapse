extends SceneTree
## The AI plays whole runs as the player, making simple picks, to test the run loop.
##   godot --headless -s tools/sim_runs.gd -- --count=10

func _init() -> void:
	var count := 5
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--count="):
			count = int(a.get_slice("=", 1))
	var db := CardDB.new()
	var gen := MapGenerator.new()
	var reached := {}
	var wins := 0
	for r in count:
		var run := RunState.new(db, gen)
		run.start("valdoro", 1000 + r)
		var guard := 0
		while not run.finished and guard < 100:
			guard += 1
			var options := run.reachable()
			var pick: Array = options[run.rng.randi() % options.size()]
			var node := run.enter(pick[0], pick[1])
			match node["type"]:
				"campaign", "elite", "boss":
					var gs := run.make_campaign()
					var ais := [RivalAI.new(r), RivalAI.new(r + 3, run.rival_aggression())]
					var turns := 0
					while not gs.over and turns < 100:
						ais[gs.current].take_turn(gs)
						turns += 1
					var res := run.finish_campaign(gs)
					if res["won"]:
						run.add_card(res["card_choices"][0])
						if not res["colony_choices"].is_empty():
							run.add_colony(res["colony_choices"][0])
				"port":
					var stock := run.shop_stock()
					if run.gold >= stock[0]["price"]:
						run.gold -= stock[0]["price"]
						run.add_card(stock[0]["card"])
				"shipyard":
					var ups := run.upgradable()
					if not ups.is_empty():
						run.upgrade_card(ups[0])
				"court":
					var ev := run.random_event()
					run.apply_event_choice(ev["choices"][ev["choices"].size() - 1])
			run.after_node()
		var key := "age %d floor %d" % [run.age, run.floor_index + 1]
		if run.victory:
			key = "victory"
			wins += 1
		reached[key] = reached.get(key, 0) + 1
		print("run %d: %s, deck %d cards, favor %d, gold %d. %s" % [r, key, run.deck.size(), run.favor, run.gold, run.history.back()])
	print("Victories: %d of %d. Endings: %s" % [wins, count, reached])
	quit()
