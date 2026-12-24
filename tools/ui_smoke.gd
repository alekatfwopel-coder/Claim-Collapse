extends SceneTree
## Plays whole campaigns through the battle screen's own buttons (with the AI
## choosing for you) to catch errors in the UI code.
##   godot --headless -s tools/ui_smoke.gd -- --count=2

func _initialize() -> void:
	var count := 2
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--count="):
			count = int(a.get_slice("=", 1))
	var db := CardDB.new()
	var gen := MapGenerator.new()
	for g in count:
		var run := RunState.new(db, gen)
		run.start("valdoro", 500 + g)
		run.enter(0, 0)
		var gs := run.make_campaign()
		var battle := BattleScreen.new()
		battle.headless_demo = true
		root.add_child(battle)
		var me_ai := RivalAI.new(g)
		battle.start(gs, run.campaign_mask, run.make_rival_ai())
		battle._on_city_clicked(gs.players[0]["capital"])
		var steps := 0
		while not gs.over and steps < 500:
			steps += 1
			var a := me_ai.choose(gs)
			if a["kind"] == "end":
				battle._on_end_turn()
			else:
				if a.has("target"):
					battle._on_city_clicked(a["target"])
				battle._do_action(a)
		battle._show_market()
		battle._show_deck()
		battle._close_overlay()
		battle._show_game_over()
		var res := run.finish_campaign(gs)
		print("campaign %d: over=%s steps=%d %s" % [g, gs.over, steps, res["reason"]])
		battle.queue_free()
	print("UI smoke done")
	quit()
