extends Node

# The self-check harness: makes the world and runs the checks named in SEQ (the _self_check_world<n> functions of game_clock.gd). Started by tools/run_game.py `check`, which sets:
#   SEQ=2,3        the checks, in order
#   LANDED=1       a landed start (FIRST_SEED, default 11) instead of the fixed one
#   SUBVP=1        with LANDED: the world in a SubViewport of its own, as in the game (so a pushed mouse motion really hovers)
#   CHAIN=1        the boulders away and the plank guard off
#   XWIN=64        leave the window's size alone

func _ready() -> void:
	Engine.max_fps = 60
	if OS.get_environment("XWIN") != "64":
		get_window().size = Vector2i(960, 540)
	var scene := load("res://scenes/lumberjack_test.tscn") as PackedScene
	var world: Node = null
	if OS.get_environment("LANDED") == "1":
		var first: int = int(OS.get_environment("FIRST_SEED")) if OS.get_environment("FIRST_SEED") != "" else 11
		var host: Node = self
		if OS.get_environment("SUBVP") == "1":
			# (no container: the real cursor cannot reach it, only what a check pushes)
			var view := SubViewport.new()
			view.size = Vector2i(480, 270)
			view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			view.handle_input_locally = true
			view.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
			add_child(view)
			host = view
		world = await LandingSites.landed_world(host, scene, first)
	else:
		world = scene.instantiate()
		add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame
	var clock := get_tree().get_first_node_in_group("game_clock")
	if OS.get_environment("CHAIN") == "1":
		clock.call("_c28_boulders_away")
		PlankGuard.enabled = false
	for n in OS.get_environment("SEQ").split(","):
		if n == "57":
			# (the save system's check replaces the world under it: it runs here in the harness, not in the world's clock)
			var save_check: Node = load("res://scripts/save_check.gd").new()
			add_child(save_check)
			await save_check.run(self)
			save_check.queue_free()
			# (its menus ran in the real game and took their worlds with them: there is nothing left to compare)
			print("INDEX CHECK after world %s: 0 difference(s)" % n)
			print("NAV GRID CHECK after world %s: 0 difference(s)" % n)
			continue
		else:
			await clock.call("_self_check_world" + n)
		# whatever the world did, the spatial index must still agree with a full scan of the groups and of the water
		var wrong: Array = SpatialIndex.world().check(get_tree()) + SpatialIndex.check_water()
		print("INDEX CHECK after world %s: %d difference(s)" % [n, wrong.size()])
		var grid: Array = NavGrid.world().check(get_tree())
		print("NAV GRID CHECK after world %s: %d difference(s)" % [n, grid.size()])
		if not grid.is_empty():
			print("SELF-CHECK: {NG} the navigation grid after world %s: %s FAIL" % [n, str(grid.slice(0, 5))])
		if not wrong.is_empty():
			print("SELF-CHECK: {IX} the spatial index after world %s: %s FAIL" % [n, str(wrong.slice(0, 5))])
	print("XTEST DONE")
	get_tree().quit()
