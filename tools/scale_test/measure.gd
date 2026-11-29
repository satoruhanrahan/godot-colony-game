extends Node

# One measurement in one process, in the COPY of the project that make_copy.py builds (bigger map, timing wrappers). Environment:
#   SCALE_TASK  gen | passes | path | save | savegame | jobs | lookups | render | colonists
#   SCALE_AREA  the area factor (only recorded; the copy already has the size)
#   SCALE_N     jobs: the number of open jobs; colonists: the number of colonists
#   SCALE_OUT   a folder for files the task writes (the save file)
# Prints one line "RESULT <json>" and quits. Nothing outside this folder refers to this file.

const Prof = preload("res://tools/scale_test/prof.gd")

var result: Dictionary = {}
var rng := RandomNumberGenerator.new()
var side: int = 20
var land_ratio: float = 1.0
var world: Node = null
var view: SubViewport = null

var WaterMapLib: GDScript
var IslandGenLib: GDScript

func _ready() -> void:
	rng.seed = 1234
	Engine.max_fps = 0
	var task: String = OS.get_environment("SCALE_TASK")
	result = {"task": task, "area": int(OS.get_environment("SCALE_AREA")), "n": int(OS.get_environment("SCALE_N")), "display": DisplayServer.get_name()}
	WaterMapLib = load("res://scripts/water_map.gd")
	IslandGenLib = load("res://scripts/island_gen.gd")
	var land: Rect2i = IslandGenLib.DEFAULT_PARAMS["land_rect"]
	side = land.size.x
	land_ratio = float(side * side) / 400.0
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_window().size = Vector2i(960, 540)
	match task:
		"gen":
			await _gen()
		"passes":
			await _make_world(false)
			_passes()
		"path":
			await _make_world(false)
			_paths()
		"save":
			await _make_world(false)
			await _save()
		"savegame":
			await _make_world(false)
			await _savegame()
		"jobs":
			await _make_world(false)
			await _jobs()
		"lookups":
			await _make_world(false)
			await _lookups()
		"render":
			await _make_world(true)
			await _render()
		"colonists":
			await _make_world(true)
			await _colonists()
	print("RESULT " + JSON.stringify(result))
	get_tree().quit()

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _ms(t0: int) -> float:
	return snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.001)

# Median milliseconds of `reps` calls (fewer when they are slow: at most `budget_ms` in all).
func _time(f: Callable, reps: int = 5, budget_ms: float = 4000.0) -> float:
	var samples: Array = []
	var spent: float = 0.0
	for i in reps:
		var t0: int = Time.get_ticks_usec()
		f.call()
		var ms: float = _ms(t0)
		samples.append(ms)
		spent += ms
		if spent > budget_ms:
			break
	samples.sort()
	return samples[samples.size() / 2]

# --- the world ------------------------------------------------------------------------------------------------------

# The game's own scene at the copy's size: the ground painted over the whole land square and the fixed counts of things multiplied by the land area, as in make_copy.py's note.
func _make_world(in_view: bool) -> void:
	var food: Resource = load("res://scripts/food_config.gd").cfg()
	food.flat_stones_on_map = int(round(12 * land_ratio))
	food.branches_on_map = int(round(8 * land_ratio))
	var scene := load("res://scenes/lumberjack_test.tscn") as PackedScene
	var t0: int = Time.get_ticks_usec()
	var made: Node = scene.instantiate()
	made.trees_count_multiplier = 1.8 * land_ratio
	made.get_node("BerryField").bush_count = int(round(10 * land_ratio))
	made.get_node("GrassField").patch_count = int(round(12 * land_ratio))
	var ground: TileMapLayer = made.get_node("Ground")
	for y in side:
		for x in side:
			if ground.get_cell_source_id(Vector2i(x, y)) == -1:
				ground.set_cell(Vector2i(x, y), 0, Vector2i(0, 0))
	result["instantiate_ms"] = _ms(t0)
	var host: Node = self
	if in_view:
		# (as the game shows it: the world in 480 x 270, drawn twice that size)
		var box := SubViewportContainer.new()
		box.stretch = true
		box.stretch_shrink = 2
		box.size = Vector2(960, 540)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(box)
		view = SubViewport.new()
		view.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
		view.audio_listener_enable_2d = true
		box.add_child(view)
		host = view
	var t1: int = Time.get_ticks_usec()
	host.add_child(made)
	result["enter_tree_ms"] = _ms(t1)
	var t2: int = Time.get_ticks_usec()
	await _frames(6)
	result["first_frames_ms"] = _ms(t2)
	world = made
	var colony: Node = get_tree().get_first_node_in_group("colony")
	colony.ship.next_arrival = 1.0e12
	colony.friend_needs_tools = false
	result["counts"] = _counts()

func _counts() -> Dictionary:
	var out: Dictionary = {"cells": WaterMapLib.cols * WaterMapLib.rows, "map": "%dx%d" % [WaterMapLib.cols, WaterMapLib.rows], "land_square": side}
	var land: int = 0
	for v in WaterMapLib.tiles:
		land += 1 if v == 0 else 0
	out["land_cells"] = land
	for g in ["trees", "boulders", "rocky_mounds", "clay_deposits", "berry_bushes", "grass_patches", "ground_items", "build_blockers"]:
		out[g] = get_tree().get_nodes_in_group(g).size()
	out["nodes"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	out["objects"] = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	return out

# --- A1, A2: generation and memory ----------------------------------------------------------------------------------

func _gen() -> void:
	await _frames(10)
	var mem0: int = OS.get_static_memory_usage()
	var params: Dictionary = {"margin": 9, "protect": [[Vector2i(5, 2), 4.5]]}
	result["island_gen_ms"] = _time(func() -> void: IslandGenLib.build_island(11, params), 5, 20000.0)
	var mem1: int = OS.get_static_memory_usage()
	await _make_world(false)
	await _frames(30)
	var mem2: int = OS.get_static_memory_usage()
	result["mem_before_mb"] = snappedf(mem0 / 1048576.0, 0.1)
	result["mem_after_island_mb"] = snappedf(mem1 / 1048576.0, 0.1)
	result["mem_world_mb"] = snappedf(mem2 / 1048576.0, 0.1)
	result["mem_world_added_mb"] = snappedf((mem2 - mem0) / 1048576.0, 0.1)
	result["mem_peak_mb"] = snappedf(OS.get_static_memory_peak_usage() / 1048576.0, 0.1)

# --- A5 and the per-frame cost of the whole-map work ------------------------------------------------------------------

func _passes() -> void:
	var tree: SceneTree = get_tree()
	var p: Dictionary = {}
	var cols: int = WaterMapLib.cols
	var rows: int = WaterMapLib.rows
	var origin: Vector2i = WaterMapLib.origin
	var land := PackedByteArray()
	land.resize(cols * rows)
	for i in cols * rows:
		var k: int = WaterMapLib.tiles[i]
		land[i] = 0 if k == 2 or k == 3 else (2 if k == 1 else 1)
	var params: Dictionary = IslandGenLib.DEFAULT_PARAMS.duplicate()
	params["margin"] = 9
	params["protect"] = [[Vector2i(5, 2), 4.5]]
	var land_rect: Rect2i = params["land_rect"]
	var stream: Array[Vector2i] = []
	for c in WaterMapLib.creek_tiles:
		stream.append(c)
	var boulders: Array[Vector2i] = []
	boulders.assign(WaterMapLib.island["boulders"])
	var mounds: Array[Vector2i] = []
	mounds.assign(WaterMapLib.island["mounds"])
	p["island: ocean distance (BFS from land)"] = _time(func() -> void: IslandGenLib._distance_to_land(land, cols, rows))
	p["island: sea reaching the edge (flood)"] = _time(func() -> void: IslandGenLib._sea_reaching_edge(land, cols, rows))
	p["island: one connected land (flood)"] = _time(func() -> void: IslandGenLib._walkable_component(land, cols, rows, origin, {}, [Vector2i(5, 2)] as Array[Vector2i]))
	p["island: stream carving"] = _time(func() -> void: IslandGenLib._carve_stream(land.duplicate(), cols, rows, origin, land_rect, params, 11), 3)
	p["island: boulder placement"] = _time(func() -> void: IslandGenLib._place_boulders(land, cols, rows, origin, params, 11), 3)
	p["island: mound placement"] = _time(func() -> void: IslandGenLib._place_mounds(land, cols, rows, origin, params, 11, boulders), 3)
	p["island: clay placement"] = _time(func() -> void: IslandGenLib._place_clay(land, cols, rows, origin, params, 11, boulders, mounds, stream), 3)
	var layer: Node = tree.get_first_node_in_group("water_layer")
	var player: Node2D = world.get_node("MainCharacter")
	var cabin: Vector2 = world.get_node("Cabin").position
	p["water layer: shore pieces"] = _time(func() -> void: layer._find_pieces(), 3)
	p["water layer: ocean depth levels"] = _time(func() -> void: layer._find_levels(), 3)
	p["routing grid build (AStarGrid2D)"] = _time(func() -> void: WaterMapLib._build_astar(), 3, 30000.0)
	p["nearest fresh/any water (called every frame)"] = _time(func() -> void: WaterMapLib.nearest_water(player.global_position, true), 20)
	p["nearest ocean (called every frame)"] = _time(func() -> void: WaterMapLib.nearest_ocean(player.global_position), 20)
	p["find fresh water for a job"] = _time(func() -> void: WaterMapLib.find_fresh_water_near(player.global_position), 10)
	var DockLib = load("res://scripts/dock_planner.gd")
	var dock: Dictionary = DockLib.dock_data(world.hull_anchor)
	p["dock planner (placement search)"] = _time(func() -> void: DockLib.plan(cabin, [], 3, Vector2i(-9999, -9999), dock), 2, 60000.0)
	p["tree scatter (placement)"] = _time(func() -> void: world._compute_trees(cabin), 1)
	var points: Array = world.tree_layout["points"]
	var Sites = load("res://scripts/landing_sites.gd")
	p["landing sites search"] = _time(func() -> void: Sites.find_sites(points), 1)
	var Fit = load("res://scripts/island_fit.gd")
	p["fit scene things to the island"] = _time(func() -> void: Fit.fit(world), 1)
	var Foot = load("res://scripts/footprints.gd")
	var Ground = load("res://scripts/ground_placement.gd")
	p["collect all obstacle rects (every replan)"] = _time(func() -> void: Foot.base_rects(tree), 20)
	var spots: Array = _land_spots(200)
	p["one placement check (rect_blocked)"] = _time(func() -> void:
		for s in spots.slice(0, 50):
			Foot.rect_blocked(tree, Rect2(s - Vector2(8, 8), Vector2(16, 16))), 3) / 50.0
	p["one free-ground search"] = _time(func() -> void:
		for s in spots.slice(0, 20):
			Ground.find_free_ground_near(tree, s, Vector2(14, 10), Rect2(0, 0, side * 32, side * 32)), 3) / 20.0
	var obstacles: Array[Rect2] = Foot.base_rects(tree)
	p["reachability flood of the whole map"] = _time(func() -> void: WaterMapLib.flood(player.position, obstacles), 1)
	p["whole-map generate (WaterMap.generate)"] = _time(func() -> void: WaterMapLib.generate(cabin, 11, [[Vector2i(5, 2), 4.5]], 9), 3, 30000.0)
	result["passes_ms"] = p

# --- A4: paths --------------------------------------------------------------------------------------------------------

func _land_spots(n: int) -> Array:
	var out: Array = []
	var guard: int = 0
	while out.size() < n and guard < n * 60:
		guard += 1
		var at := Vector2(rng.randf_range(24.0, side * 32.0 - 24.0), rng.randf_range(32.0, side * 32.0 - 16.0)).round()
		if WaterMapLib.kind_at_tile(WaterMapLib.tile_of(at)) == 0 and WaterMapLib.kind_at_tile(WaterMapLib.tile_of(at + Vector2(0, -16))) == 0:
			out.append(at)
	return out

func _pairs(n: int, long: bool) -> Array:
	var spots: Array = _land_spots(600)
	var out: Array = []
	var span: float = side * 32.0
	var guard: int = 0
	while out.size() < n and guard < n * 400:
		guard += 1
		var a: Vector2 = spots[rng.randi() % spots.size()]
		var b: Vector2 = spots[rng.randi() % spots.size()]
		var d: float = a.distance_to(b)
		if (long and d >= span * 0.75) or (not long and d >= 32.0 and d <= 8.0 * 32.0):
			out.append([a, b])
	return out

func _paths() -> void:
	var tree: SceneTree = get_tree()
	var Foot = load("res://scripts/footprints.gd")
	var friend: Node = get_tree().get_first_node_in_group("colonists")
	var margin: float = friend.path_margin
	var out: Dictionary = {"astar_points": WaterMapLib._sub_cols() * WaterMapLib._sub_rows(), "astar_build_ms": _time(func() -> void: WaterMapLib._build_astar(), 3, 30000.0)}
	out["obstacles"] = Foot.base_rects(tree).size()
	for long in [false, true]:
		var pairs: Array = _pairs(1000, long)
		var name_text: String = "long" if long else "short"
		out[name_text + "_pairs"] = pairs.size()
		var distance: float = 0.0
		for pair in pairs:
			distance += (pair[0] as Vector2).distance_to(pair[1])
		out[name_text + "_mean_cells"] = snappedf(distance / maxf(1, pairs.size()) / 32.0, 0.1)
		for count in [1, 10, 100, 1000]:
			if pairs.is_empty():
				continue
			# the grid search (used when the straight line meets the sea)
			var found: int = 0
			var t0: int = Time.get_ticks_usec()
			var done: int = 0
			for i in count:
				var pair: Array = pairs[i % pairs.size()]
				var a: Vector2i = WaterMapLib._nearest_free_sub(WaterMapLib._sub_of(pair[0]))
				var b: Vector2i = WaterMapLib._nearest_free_sub(WaterMapLib._sub_of(pair[1]))
				found += 1 if WaterMapLib._astar.get_id_path(a, b).size() >= 2 else 0
				done += 1
				if _ms(t0) > 30000.0:
					break
			out["%s_astar_%d_ms" % [name_text, count]] = snappedf(_ms(t0) * float(count) / float(done), 0.001)
			# the walk path a colonist really asks for (obstacle rects collected each time, then routed round their corners)
			var t1: int = Time.get_ticks_usec()
			var done2: int = 0
			var blocked: int = 0
			for i in count:
				var pair2: Array = pairs[i % pairs.size()]
				var path: Array = Foot.path_around(Foot.base_rects(tree), pair2[0], pair2[1], margin)
				done2 += 1
				if _ms(t1) > 30000.0:
					break
			out["%s_walk_%d_ms" % [name_text, count]] = snappedf(_ms(t1) * float(count) / float(done2), 0.001)
			out["%s_walk_%d_done" % [name_text, count]] = done2
		# how many of the walk paths still run through an obstacle
		var rects: Array[Rect2] = Foot.base_rects(tree)
		var through: int = 0
		var checked: int = mini(100, pairs.size())
		for i in checked:
			var cur: Vector2 = pairs[i][0]
			var hit: bool = false
			for wp in Foot.path_around(rects, pairs[i][0], pairs[i][1], margin):
				for r in rects:
					if not r.has_point(pairs[i][0]) and not r.has_point(pairs[i][1]) and Foot.segment_hits_rect(cur, wp, r.grow(-0.5)):
						hit = true
						break
				cur = wp
			through += 1 if hit else 0
		out[name_text + "_walk_paths_through_obstacles"] = "%d of %d" % [through, checked]
	if ResourceLoader.exists("res://scripts/nav_grid.gd"):
		_nav_measures(out)
	result["paths"] = out

# --- A6: saving ------------------------------------------------------------------------------------------------------

func _save() -> void:
	var tree: SceneTree = get_tree()
	var colony: Node = tree.get_first_node_in_group("colony")
	var spots: Array = _near_spots(world.get_node("MainCharacter").position, 40, 200.0)
	for i in 19:
		colony.spawn_settler(&"woodcutter", spots[i % spots.size()])
	await _frames(10)
	var out: Dictionary = {"colonists": colony.colonists.size()}
	var state: Array = [{}]
	out["save_state_ms"] = _time(func() -> void: state[0] = colony.save_state(), 5)
	var text: Array = [""]
	out["json_ms"] = _time(func() -> void: text[0] = JSON.stringify(state[0]), 5)
	out["json_kb"] = snappedf(text[0].to_utf8_buffer().size() / 1024.0, 0.01)
	out["binary_kb"] = snappedf(var_to_bytes(state[0]).size() / 1024.0, 0.01)
	var path: String = OS.get_environment("SCALE_OUT") + "/save_current.json"
	var t0: int = Time.get_ticks_usec()
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text[0])
	f.close()
	out["write_ms"] = _ms(t0)
	var parsed: Array = [null]
	out["read_parse_ms"] = _time(func() -> void: parsed[0] = JSON.parse_string(FileAccess.get_file_as_string(path)), 5)
	var t1: int = Time.get_ticks_usec()
	colony.load_state(parsed[0])
	out["load_state_ms"] = _ms(t1)
	await _frames(5)
	# what the game does not save yet: an ESTIMATE of a whole-world snapshot (the tiles and one record per thing)
	var snap: Array = [{}]
	out["world_snapshot_ms"] = _time(func() -> void: snap[0] = _snapshot(), 3, 20000.0)
	var packed: Array = [PackedByteArray()]
	out["world_binary_ms"] = _time(func() -> void: packed[0] = var_to_bytes(snap[0]), 3, 20000.0)
	out["world_binary_kb"] = snappedf(packed[0].size() / 1024.0, 0.1)
	out["world_binary_zstd_kb"] = snappedf(packed[0].compress(FileAccess.COMPRESSION_ZSTD).size() / 1024.0, 0.1)
	var world_text: Array = [""]
	out["world_json_ms"] = _time(func() -> void: world_text[0] = JSON.stringify(snap[0]), 3, 20000.0)
	out["world_json_kb"] = snappedf(world_text[0].to_utf8_buffer().size() / 1024.0, 0.1)
	out["world_parse_binary_ms"] = _time(func() -> void: bytes_to_var(packed[0]), 3, 20000.0)
	out["world_things"] = snap[0]["things"].size()
	result["save"] = out

# --- The save system (stage 3): the real save and load of this world, 20 colonists --------------------------------------------

func _savegame() -> void:
	var tree: SceneTree = get_tree()
	var colony: Node = tree.get_first_node_in_group("colony")
	var spots: Array = _near_spots(world.get_node("MainCharacter").position, 40, 200.0)
	for i in 19:
		colony.spawn_settler(&"woodcutter", spots[i % spots.size()])
	await _frames(60)
	var files: GDScript = load("res://scripts/save_files.gd")
	var system: GDScript = load("res://scripts/save_system.gd")
	var saver: GDScript = load("res://scripts/world_saver.gd")
	var ui: Node = tree.root.get_node("Ui")
	files.root = OS.get_environment("SCALE_OUT") + "/saves"
	var out: Dictionary = {"colonists": colony.colonists.size()}
	ui.hold_pause = true
	ui.update_pause()
	var captures: Array = []
	var writes: Array = []
	var made: Dictionary = {}
	for i in 5:
		made = system.save(world, "slot1", "scale", true)
		captures.append(made["capture_ms"])
		writes.append(made["write_ms"])
	out["captures_ms_in_order"] = captures.map(func(v) -> float: return snappedf(v, 0.1))
	captures.sort()
	writes.sort()
	out["capture_ms"] = snappedf(captures[2], 0.1)
	out["capture_ms_max"] = snappedf(captures[4], 0.1)
	out["write_ms"] = snappedf(writes[2], 0.1)
	out["state_kb"] = snappedf(float(made["bytes"]) / 1024.0, 0.1)
	var before: Dictionary = saver.capture(world)
	var sums: Dictionary = {"changed": 0, "added": 0, "removed": 0}
	for key in before["chunks"]:
		for list in sums:
			sums[list] += before["chunks"][key][list].size()
	out["chunks"] = before["chunks"].size()
	out["things"] = sums
	var read_ms: Array = []
	var read: Dictionary = {}
	for i in 3:
		var t0: int = Time.get_ticks_usec()
		read = files.read("slot1")
		read_ms.append(_ms(t0))
	read_ms.sort()
	out["read_ms"] = read_ms[1]
	var loads: Array = []
	var problems: Array = []
	for i in 3:
		var loaded: Dictionary = await system.replace_world(tree, world, self, read["state"], true)
		world = loaded["world"]
		loads.append(loaded["ms"])
		problems = loaded["problems"]
	loads.sort()
	out["load_ms"] = snappedf(loads[1], 0.1)
	out["load_problems"] = problems.size()
	out["first_problems"] = problems.slice(0, 5)
	var after: Dictionary = saver.capture(world)
	out["identical_after_load"] = files.text_of(before) == files.text_of(after)
	out["counts_after_load"] = _counts()
	ui.hold_pause = false
	ui.update_pause()
	result["savegame"] = out

func _snapshot() -> Dictionary:
	var things: Array = []
	for g in ["trees", "boulders", "rocky_mounds", "clay_deposits", "berry_bushes", "grass_patches", "ground_items", "buildings", "plank_piles", "storages", "crates", "toolboxes", "pit_saws"]:
		for n in get_tree().get_nodes_in_group(g):
			things.append({"g": g, "x": n.global_position.x, "y": n.global_position.y, "name": String(n.name), "state": n.get("state"), "kind": String(n.kind) if "kind" in n and n.kind is StringName else ""})
	return {"tiles": WaterMapLib.tiles, "cols": WaterMapLib.cols, "rows": WaterMapLib.rows, "things": things}

func _near_spots(centre: Vector2, n: int, reach: float) -> Array:
	var out: Array = []
	var guard: int = 0
	while out.size() < n and guard < n * 200:
		guard += 1
		var at: Vector2 = (centre + Vector2(rng.randf_range(-reach, reach), rng.randf_range(-reach, reach))).round()
		if at.x > 24 and at.y > 32 and at.x < side * 32 - 24 and at.y < side * 32 - 16 and WaterMapLib.kind_at_tile(WaterMapLib.tile_of(at)) == 0:
			out.append(at)
	while out.size() < n:
		out.append(centre)
	return out

# --- A7: the job board -----------------------------------------------------------------------------------------------

func _storage(at: Vector2) -> Node2D:
	var host: Node2D = load("res://scenes/Storage.tscn").instantiate()
	host.position = at
	world.add_child(host)
	var room: Node2D = host.get_interior()
	var crate: Node2D = load("res://scenes/Crate.tscn").instantiate()
	crate.position = room.to_world(Vector2(64, 96))
	world.add_child(crate)
	return host

func _jobs() -> void:
	var tree: SceneTree = get_tree()
	var n: int = int(OS.get_environment("SCALE_N"))
	var colony: Node = tree.get_first_node_in_group("colony")
	var friend: Node = colony.colonists[0]
	var player: Node2D = world.get_node("MainCharacter")
	friend.process_mode = Node.PROCESS_MODE_DISABLED
	var store: Node2D = _storage(_near_spots(player.position, 1, 90.0)[0])
	var spots: Array = _land_spots(maxi(n, 1) + 10)
	var trees: Array = []
	var blueprints: Array = []
	var third: int = n / 3
	var t0: int = Time.get_ticks_usec()
	for i in third:
		var t: Node2D = load("res://scenes/Tree.tscn").instantiate()
		t.position = spots[i % spots.size()]
		world.add_child(t)
		trees.append(t)
	var table_type: Resource = load("res://assets/table_type.tres")
	for i in third:
		var b: Node2D = load("res://scenes/Building.tscn").instantiate()
		b.building_type = table_type
		b.position = spots[(third + i) % spots.size()]
		world.add_child(b)
		blueprints.append(b)
	var Piles = load("res://scripts/plank_piles.gd")
	var Stone = load("res://scripts/large_stone.gd")
	for i in n - 2 * third:
		var at: Vector2 = spots[(2 * third + i) % spots.size()]
		if i % 2 == 0:
			var pile: Node2D = Piles.PILE_SCENE.instantiate()
			pile.position = at
			pile.count = 2
			world.add_child(pile)
		else:
			var s: Node2D = Stone.new()
			s.position = at
			world.add_child(s)
	store.add_planks(4)
	result["spawn_ms"] = _ms(t0)
	await _frames(10)
	var out: Dictionary = {"jobs": n, "trees_now": tree.get_nodes_in_group("trees").size(), "blueprints": blueprints.size(), "plank_piles": tree.get_nodes_in_group("plank_piles").size(), "large_stones": tree.get_nodes_in_group("large_stones").size()}
	friend.position = player.position + Vector2(20, 0)
	var scans: Dictionary = {}
	for kind in ["nothing to do", "lumberjack role", "hauler role", "builder role", "chop task", "build task"]:
		var samples: Array = []
		var got: String = "-"
		var spent: float = 0.0
		for rep in 40:
			friend.order_ai._skips.clear()
			friend.orders.tasks.clear()
			friend.orders.roles.clear()
			colony.anyone.orders.tasks.clear()
			match kind:
				"lumberjack role":
					friend.orders.roles.append(&"lumberjack")
				"hauler role":
					friend.orders.roles.append(&"hauler")
				"builder role":
					friend.orders.roles.append(&"builder")
				"chop task":
					friend.orders.ensure_task(&"chop")["trees"] = trees.duplicate()
				"build task":
					friend.orders.ensure_task(&"build")["blueprints"] = blueprints.duplicate()
			var t1: int = Time.get_ticks_usec()
			var job = colony.job_board.pick_for(friend)
			var ms: float = _ms(t1)
			samples.append(ms)
			spent += ms
			if job != null:
				got = job.describe()
				job.release()
			if spent > 6000.0:
				break
		samples.sort()
		scans[kind] = {"median_ms": samples[samples.size() / 2], "max_ms": samples[samples.size() - 1], "reps": samples.size(), "picked": got}
	out["scans"] = scans
	# what the world costs per frame with the jobs standing, unmarked and then marked for a task (the marks are redrawn every frame)
	friend.orders.tasks.clear()
	friend.orders.roles.clear()
	out["frame_idle"] = await _frame_profile(60)
	friend.orders.ensure_task(&"chop")["trees"] = trees.duplicate()
	friend.orders.ensure_task(&"build")["blueprints"] = blueprints.duplicate()
	out["frame_marked"] = await _frame_profile(60)
	result["job_board"] = out

# Average wall milliseconds a frame (nothing is drawn headless) and the timed functions, over at most `frames` frames or 20 s.
func _frame_profile(frames: int) -> Dictionary:
	await _frames(3)
	Prof.start()
	var t0: int = Time.get_ticks_usec()
	var done: int = 0
	while done < frames and _ms(t0) < 20000.0:
		await get_tree().process_frame
		done += 1
	var ms: float = _ms(t0) / maxf(1, done)
	var by: Dictionary = Prof.stop(done)
	return {"frame_ms": snappedf(ms, 0.01), "frames": done, "timed": _top(by, 8)}

func _top(by: Dictionary, n: int) -> Dictionary:
	var keys: Array = by.keys()
	keys.sort_custom(func(a, b) -> bool: return by[a][0] > by[b][0])
	var out: Dictionary = {}
	for k in keys.slice(0, n):
		out[k] = by[k]
	return out

# --- A3: drawing -----------------------------------------------------------------------------------------------------

func _stats(values: Array) -> Dictionary:
	var s: Array = values.duplicate()
	s.sort()
	var total: float = 0.0
	for v in s:
		total += v
	if s.is_empty():
		return {}
	return {"mean": snappedf(total / s.size(), 0.01), "p50": snappedf(s[s.size() / 2], 0.01), "p95": snappedf(s[int(s.size() * 0.95)], 0.01), "max": snappedf(s[s.size() - 1], 0.01)}

# Frame times as they come, for `seconds` (or 1200 frames). `each` runs every frame (moving the camera, keeping people fed).
func _sample(seconds: float, each: Callable = Callable()) -> Dictionary:
	var rid: RID = view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	await _frames(5)
	var frame: Array = []
	var cpu: Array = []
	var gpu: Array = []
	var script: Array = []
	var physics: Array = []
	var draws: Array = []
	var last: int = Time.get_ticks_usec()
	var t0: int = last
	Prof.start()
	while frame.size() < 1200 and (_ms(t0) < seconds * 1000.0 or frame.size() < 12) and _ms(t0) < seconds * 4000.0:
		await get_tree().process_frame
		var now: int = Time.get_ticks_usec()
		var dt: float = float(now - last) / 1000000.0
		last = now
		if each.is_valid():
			each.call(dt)
		frame.append(dt * 1000.0)
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		script.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		physics.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
		draws.append(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))
	var by: Dictionary = Prof.stop(frame.size())
	var f: Dictionary = _stats(frame)
	return {"frames": frame.size(), "frame_ms": f, "fps": snappedf(1000.0 / maxf(0.001, f["mean"]), 0.1), "render_cpu_ms": _stats(cpu)["mean"], "render_gpu_ms": _stats(gpu)["mean"],
		"process_ms": _stats(script)["mean"], "physics_ms": _stats(physics)["mean"], "draw_calls": _stats(draws)["mean"], "timed": _top(by, 80)}

func _render() -> void:
	var player: Node2D = world.get_node("MainCharacter")
	await get_tree().create_timer(4.0).timeout
	var out: Dictionary = {}
	out["video_mb"] = snappedf(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0, 0.1)
	out["still"] = await _sample(10.0)
	var cam := Camera2D.new()
	view.add_child(cam)
	cam.position = player.position
	cam.make_current()
	var way := [Vector2(1, 1).normalized()]
	out["moving"] = await _sample(10.0, func(dt: float) -> void:
		cam.position += way[0] * 220.0 * minf(dt, 0.1)
		if cam.position.x > side * 32 or cam.position.y > side * 32 or cam.position.x < 0 or cam.position.y < 0:
			way[0] = -way[0])
	cam.position = player.position
	var water: Node = get_tree().get_first_node_in_group("water_layer")
	water.set_process(false)
	out["still, water layer not updating"] = await _sample(6.0)
	water.visible = false
	out["still, water layer hidden"] = await _sample(6.0)
	water.visible = true
	water.set_process(true)
	result["render"] = out

# --- B: colonists ----------------------------------------------------------------------------------------------------

const ROLES: Array[StringName] = [&"lumberjack", &"hauler", &"builder", &"farmer", &"cook", &"miner", &"smith", &"sawyer"]

func _colonists() -> void:
	var tree: SceneTree = get_tree()
	var k: int = int(OS.get_environment("SCALE_N"))
	var colony: Node = tree.get_first_node_in_group("colony")
	var clock: Node = tree.get_first_node_in_group("game_clock")
	var player: Node2D = world.get_node("MainCharacter")
	var home: Vector2 = player.position
	var Items = load("res://scripts/items.gd")
	# work for everybody, round the settlement: stores, trees, blueprints, a farm zone, a campfire and a mill_stone, a forge, a pit saw, dig marks in the mine
	for i in 1 + k / 25:
		var s: Node2D = _storage(_near_spots(home, 1, 150.0 + i * 20.0)[0])
		s.add_planks(500)
		s.logs_stored = 60
	for at in _near_spots(home, k * 3, 420.0):
		var t: Node2D = load("res://scenes/Tree.tscn").instantiate()
		t.position = at
		world.add_child(t)
	var table_type: Resource = load("res://assets/table_type.tres")
	for at in _near_spots(home, k, 300.0):
		var b: Node2D = load("res://scenes/Building.tscn").instantiate()
		b.building_type = table_type
		b.position = at
		world.add_child(b)
	for at in _near_spots(home, k, 300.0):
		Items.spawn(&"flat_stone", world, at)
	for at in _near_spots(home, k / 2 + 2, 200.0):
		Items.spawn(&"wheat_sheaf", world, at)
	for at in _near_spots(home, 1 + k / 20, 160.0):
		var fire: Node2D = load("res://scenes/Campfire.tscn").instantiate()
		fire.position = at
		world.add_child(fire)
		var mill_stone: Node2D = load("res://scenes/GrindingStone.tscn").instantiate()
		mill_stone.position = at + Vector2(30, 10)
		world.add_child(mill_stone)
	var plots: Node = load("res://scripts/plot_manager.gd").get_for(tree)
	var marked: int = 0
	for at in _near_spots(home, k * 6, 260.0):
		marked += 1 if plots.set_farm(plots.cell_of(at)) else 0
	var entrance: Node = tree.get_first_node_in_group("mine_entrances")
	var dug_marks: int = 0
	if entrance != null:
		var room: Node = entrance.get_interior()
		for y in room.rows:
			for x in room.cols:
				if dug_marks < k * 4 and room.mark_cell(Vector2i(x, y)) == "":
					dug_marks += 1
	var spots: Array = _near_spots(home, maxi(k, 1), 160.0)
	var t0: int = Time.get_ticks_usec()
	for i in k - colony.colonists.size():
		colony.spawn_settler(&"none", spots[i])
	result["spawn_ms"] = _ms(t0)
	await _frames(2)
	for i in colony.colonists.size():
		var c: Node = colony.colonists[i]
		c.position = spots[i % spots.size()]
		c.waypoints.clear()
		c.state = c.State.IDLE
		c.arriving = false
		c.orders.roles.clear()
		c.orders.roles.append(ROLES[i % ROLES.size()])
		c.orders.set_stance(0, c.position)
	var keep := func(_dt: float) -> void:
		if Engine.get_process_frames() % 30 == 0:
			for c in colony.colonists:
				if is_instance_valid(c):
					c.hunger.value = 100.0
					c.rest.value = 100.0
			clock.set_time(1, 0.3)
	# a spell of work before measuring
	var w0: int = Time.get_ticks_msec()
	var warm: int = 0
	while Time.get_ticks_msec() - w0 < 20000:
		await get_tree().process_frame
		warm += 1
		keep.call(0.0)
	var states: Dictionary = {}
	var jobs: Dictionary = {}
	for c in colony.colonists:
		var s: String = c.State.keys()[c.state]
		states[s] = int(states.get(s, 0)) + 1
		var j: String = c.order_ai.work_job.type if c.order_ai.work_job != null else &""
		var label: String = c.order_ai.work_job.describe().get_slice(" ", 0) if c.order_ai.work_job != null else "(no job)"
		jobs[label] = int(jobs.get(label, 0)) + 1
	var out: Dictionary = {"colonists": colony.colonists.size(), "farm_cells": marked, "dig_marks": dug_marks, "states_after_warmup": states, "jobs_after_warmup": jobs, "warmup_frames": warm, "counts": _counts()}
	out["working"] = await _sample(20.0, keep)
	world.y_sort_enabled = false
	out["y_sort_off"] = await _sample(6.0, keep)
	world.y_sort_enabled = true
	for g in tree.root.find_children("*", "Node", true, false):
		var script: Script = g.get_script()
		if script != null and (script.resource_path.ends_with("held_item_guard.gd") or script.resource_path.ends_with("colonist_view_guard.gd")):
			g.process_mode = Node.PROCESS_MODE_DISABLED
	out["debug_guards_off"] = await _sample(6.0, keep)
	result["colony"] = out

# --- Stage 1: each converted lookup, the old way and the new, and what a standing-still frame looks at ----------------------

# Median ms of one call, with the debug switch on (the old way) and off.
func _old_new(f: Callable, reps: int = 15) -> Dictionary:
	var Index = load("res://scripts/spatial_index.gd")
	Index.full_scan = true
	var old: float = _time(f, reps)
	Index.full_scan = false
	return {"old_ms": old, "new_ms": _time(f, reps)}

func _lookups() -> void:
	var tree: SceneTree = get_tree()
	var Index = load("res://scripts/spatial_index.gd")
	var Foot = load("res://scripts/footprints.gd")
	var Ground = load("res://scripts/ground_placement.gd")
	var Logi = load("res://scripts/logistics.gd")
	var Hover = load("res://scripts/hover_names.gd")
	var Beds = load("res://scripts/bed_finder.gd")
	var colony: Node = tree.get_first_node_in_group("colony")
	var player: Node2D = world.get_node("MainCharacter")
	var friend: Node2D = colony.colonists[0]
	var out: Dictionary = {}
	# standing still: nobody else working, 600 frames
	for c in colony.colonists:
		c.process_mode = Node.PROCESS_MODE_DISABLED
	await _frames(60)
	var most: int = 0
	var total: int = 0
	var before: int = Index.cells_visited + Index.objects_visited
	for i in 600:
		await tree.process_frame
		var now: int = Index.cells_visited + Index.objects_visited
		most = maxi(most, now - before)
		total += now - before
		before = now
	out["standing_still_600_frames"] = {"most_per_frame": most, "mean_per_frame": snappedf(total / 600.0, 0.1)}
	var inter: Node = player.get_node("Interaction")
	var water: Node = tree.get_first_node_in_group("water_layer")
	var spots: Array = _land_spots(200)
	var calls: Dictionary = {}
	calls["nearest water"] = _old_new(func() -> void: WaterMapLib.nearest_water(player.global_position, true))
	calls["nearest ocean"] = _old_new(func() -> void: WaterMapLib.nearest_ocean(player.global_position))
	calls["fresh water for a job"] = _old_new(func() -> void: WaterMapLib.find_fresh_water_near(player.global_position))
	var step: Array = [0]
	calls["both water sounds, walking (per move)"] = _old_new(func() -> void:
		step[0] += 1
		var at: Vector2 = player.global_position + Vector2(step[0] % 40, 0)
		water.listen(1, at, 288.0)
		water.listen(2, at, 320.0), 41)
	calls["50 placement checks (rect_blocked)"] = _old_new(func() -> void:
		for s in spots.slice(0, 50):
			Foot.rect_blocked(tree, Rect2(s - Vector2(8, 8), Vector2(16, 16))))
	calls["20 free-ground searches"] = _old_new(func() -> void:
		for s in spots.slice(0, 20):
			Ground.find_free_ground_near(tree, s, Vector2(14, 10), Rect2(0, 0, side * 32, side * 32)), 5)
	calls["prompt candidates (per frame)"] = _old_new(func() -> void: inter._candidates([] if Index.full_scan else inter._spots()))
	calls["hover name (per frame)"] = _old_new(func() -> void: Hover.hovered(tree, player.position + Vector2(30, -10), player))
	calls["nearest large stone"] = _old_new(func() -> void: Logi.nearest_stone(tree, player.position))
	calls["material source (branch)"] = _old_new(func() -> void: Logi.material_source(tree, &"branch", player.position))
	calls["loose logs"] = _old_new(func() -> void: Logi.loose_logs(tree))
	calls["crate items"] = _old_new(func() -> void: Logi.crate_items(tree))
	calls["ripe bush"] = _old_new(func() -> void: friend.eat._find_ripe_bush())
	calls["bed"] = _old_new(func() -> void: Beds.choose(tree, friend, friend.position, null))
	# the job searches with work all over the map: 300 trees, 300 loose logs / piles / stones, 100 blueprints
	var Piles = load("res://scripts/plank_piles.gd")
	var Stone = load("res://scripts/large_stone.gd")
	_storage(_near_spots(player.position, 1, 90.0)[0])
	var places: Array = _land_spots(800)
	var table_type: Resource = load("res://assets/table_type.tres")
	var trees: Array = []
	var blueprints: Array = []
	for i in places.size():
		var node: Node2D
		match i % 8:
			0, 1, 2:
				node = load("res://scenes/Tree.tscn").instantiate()
				trees.append(node)
			3:
				node = load("res://scenes/Building.tscn").instantiate()
				node.building_type = table_type
				blueprints.append(node)
			4, 5:
				node = Piles.PILE_SCENE.instantiate()
				node.count = 2
			_:
				node = Stone.new()
		node.position = places[i]
		world.add_child(node)
	await _frames(10)
	friend.position = player.position + Vector2(20, 0)
	var picking := func(roles: Array, task: String) -> void:
		friend.order_ai._skips.clear()
		friend.orders.tasks.clear()
		friend.orders.roles.clear()
		for r in roles:
			friend.orders.roles.append(r)
		if task == "chop":
			friend.orders.ensure_task(&"chop")["trees"] = trees.duplicate()
		elif task == "build":
			friend.orders.ensure_task(&"build")["blueprints"] = blueprints.duplicate()
		var job = colony.job_board.pick_for(friend)
		if job != null:
			job.release()
	calls["job pick: hauler, 800 things"] = _old_new(func() -> void: picking.call([&"hauler"], ""), 9)
	calls["job pick: lumberjack"] = _old_new(func() -> void: picking.call([&"lumberjack"], ""), 9)
	calls["job pick: builder, 100 blueprints"] = _old_new(func() -> void: picking.call([&"builder"], ""), 9)
	calls["job pick: chop task, 300 trees"] = _old_new(func() -> void: picking.call([], "chop"), 9)
	friend.orders.tasks.clear()
	friend.orders.roles.clear()
	friend.orders.ensure_task(&"chop")["trees"] = trees.duplicate()
	friend.orders.ensure_task(&"build")["blueprints"] = blueprints.duplicate()
	var marks: Node = tree.get_first_node_in_group("designation_mode")
	calls["draw 400 marks (per frame)"] = _old_new(func() -> void: marks._update_marks())
	out["calls"] = calls
	result["lookups"] = out

# --- Stage 2: the navigation grid: building it, keeping it, asking it (appended to the path measurement) --------------------

func _nav_measures(out: Dictionary) -> void:
	var tree: SceneTree = get_tree()
	var Nav = load("res://scripts/nav_grid.gd")
	var friend: Node = tree.get_first_node_in_group("colonists")
	var margin: float = friend.path_margin
	var grid = Nav.world()
	var built = Nav.new()
	var mem0: int = OS.get_static_memory_usage()
	built.rebuild(tree)
	var mem1: int = OS.get_static_memory_usage()
	out["grid_solids"] = built.solid_count()
	out["grid_cells_listed"] = built._cells.size()
	out["grid_memory_kb"] = snappedf((mem1 - mem0) / 1024.0, 0.1)
	out["grid_build_ms"] = _time(func() -> void: built.rebuild(tree), 7)
	# one change: a solid thing taken out and put back (two updates), timed over many
	var some: Array = tree.get_nodes_in_group("trees").slice(0, 50)
	out["update_ms"] = _time(func() -> void:
		for n in some:
			grid.forget(n)
			grid.sync(n), 7) / (2.0 * some.size())
	for long in [false, true]:
		var pairs: Array = _pairs(1000, long)
		var name_text: String = "long" if long else "short"
		for count in [1, 10, 100, 1000]:
			var t0: int = Time.get_ticks_usec()
			var done: int = 0
			for i in count:
				var pair: Array = pairs[i % pairs.size()]
				grid.route(pair[0], pair[1], margin)
				done += 1
				if _ms(t0) > 30000.0:
					break
			out["%s_nav_%d_ms" % [name_text, count]] = snappedf(_ms(t0) * float(count) / float(done), 0.001)
	var fine_before: int = Nav.fine_routes
	var pairs_f: Array = _pairs(200, false)
	var t1: int = Time.get_ticks_usec()
	for p in pairs_f:
		grid.fine_route(p[0], p[1], margin)
	out["fine_route_short_ms"] = snappedf(_ms(t1) / pairs_f.size(), 0.001)
	# the mine's floor grid
	var entrance: Node = tree.get_first_node_in_group("mine_entrances")
	if entrance != null:
		var mine: Node = entrance.get_interior()
		out["mine_cells"] = mine.cols * mine.rows
		out["mine_grid_build_ms"] = _time(func() -> void: mine._build_nav(), 7)
		out["mine_update_ms"] = _time(func() -> void:
			for i in 200:
				mine._nav.set_point_solid(Vector2i(2 + i % 20, 2), true)
				mine._nav.set_point_solid(Vector2i(2 + i % 20, 2), false), 5) / 400.0
