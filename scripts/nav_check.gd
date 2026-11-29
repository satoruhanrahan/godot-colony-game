extends Node

# THE SELF-CHECK OF THE NAVIGATION GRID (world 56, game_clock.gd). Console only. One OK / FAIL line per item; item 9 (bug-bash and rendering runs) is a run of its own.
# NAV56=<digits> runs only those items.

const WaterMap = preload("res://scripts/water_map.gd")
const Items = preload("res://scripts/items.gd")
const LargeStone = preload("res://scripts/large_stone.gd")
const MineGen = preload("res://scripts/mine_gen.gd")

var clock: Node
var world: Node
var tree: SceneTree
var player: Node2D
var friend: Node2D
var colony: Node
var build: Node
var rng := RandomNumberGenerator.new()
var made: Array = []

func run(owner_clock: Node) -> void:
	clock = owner_clock
	tree = get_tree()
	world = clock.get_parent()
	player = tree.get_first_node_in_group("player")
	friend = tree.get_first_node_in_group("colonists")
	colony = tree.get_first_node_in_group("colony")
	build = tree.get_first_node_in_group("build_mode")
	rng.seed = 20261129
	if player == null or friend == null:
		_say(1, false, "no player or colonist in this world")
		return
	var guard: Node = tree.get_first_node_in_group("held_item_guard")
	if guard != null:
		guard.count_check = false
	await _frames(5)
	var only: String = OS.get_environment("NAV56")
	# (the walks are compared first, in the untouched world)
	# (the walks and the pairs are compared in a world as play makes it; the grid's torture comes after; the long run builds its own)
	for item in [8, 7, 5, 6, 23, 1, 4, 10]:
		if only == "" or only.contains(str(item).left(1)):
			await call("_item%d" % item)

func _say(item: int, ok: bool, text: String) -> void:
	clock._q("N%d" % item, text, ok)

func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame

func _land_spot() -> Vector2:
	for i in 60:
		var p := Vector2(rng.randf_range(16.0, 624.0), rng.randf_range(24.0, 628.0)).round()
		if not WaterMap.is_water(WaterMap.tile_of(p)):
			return p
	return Vector2(320, 320)

# The colonist stood still and ours to move: nothing of his own runs.
func _hold(c: Node2D) -> void:
	c.order_ai.release_all(true)
	c.process_mode = Node.PROCESS_MODE_DISABLED
	c.waypoints.clear()
	c.state = c.State.IDLE
	c.hunger.value = 100.0
	c.rest.value = 100.0
	c.orders.roles.clear()
	c.orders.tasks.clear()

func _let_go(c: Node2D) -> void:
	c.process_mode = Node.PROCESS_MODE_INHERIT

# One walk with the colonist's own walking (order_ai.go) at a fixed step: the places he passed. `change` = [step, callable] runs once on the way.
# `phase`: seconds the old planner's half-second timer is shifted by after the first plan (how much it differs from itself).
func _walk(c: Node2D, start: Vector2, goal: Vector2, old: bool, goals: Array = [], change: Array = [], phase: float = 0.0) -> Array:
	NavGrid.old_path = old
	c.position = start
	c.waypoints.clear()
	c._route.forget()
	c._reset_stuck()
	c.order_ai._replan = 0.0
	var track: Array = [start]
	var step: int = 0
	var target: Vector2 = goal
	while step < 1500:
		if not goals.is_empty():
			target = goals[mini(step / 20, goals.size() - 1)]
		if change.size() == 2 and step == change[0]:
			change[1].call()
		await tree.process_frame
		var there: bool = c.order_ai.go(target, 1.0 / 60.0)
		if step == 0 and phase > 0.0:
			c.order_ai._replan = phase
		track.append(c.position)
		step += 1
		if there and (goals.is_empty() or step / 20 >= goals.size() - 1):
			break
	NavGrid.old_path = false
	return track

func _crosses(path: Array, from: Vector2, rect: Rect2) -> bool:
	var a: Vector2 = from
	for b in path:
		if Footprints.segment_hits_rect(a, b, rect.grow(-0.5)):
			return true
		a = b
	return false

func _building(type_name: String, at: Vector2, built: bool) -> Node2D:
	for t in build.building_types:
		if t.type_name == type_name:
			var node: Node2D = (t.scene if t.scene != null else load("res://scenes/Building.tscn")).instantiate()
			if "building_type" in node:
				node.building_type = t
			elif "starts_built" in node:
				node.starts_built = built
			node.position = at
			world.add_child(node)
			if built and "building_type" in node and node.has_method("finish_building"):
				node.finish_building()
			return node
	return null

# A settlement as the game would let it be built: every building where the build mode allows it, trees on free ground.
func _settlement(buildings: int, trees: int) -> Array[Node]:
	var out: Array[Node] = []
	var types: Array = build.building_types.filter(func(t) -> bool: return not t.pier and not t.mine_site and not t.indoor_only)
	var tries: int = 0
	var placed: int = 0
	while placed < buildings and tries < 600:
		tries += 1
		var type: BuildingType = types[rng.randi() % types.size()]
		var at: Vector2 = (_land_spot() / 16.0).round() * 16.0
		if bool(build.check_outdoor(type, at, false)["ok"]):
			out.append(_building(type.type_name, at, rng.randf() < 0.6))
			placed += 1
			await tree.process_frame
	placed = 0
	tries = 0
	while placed < trees and tries < 600:
		tries += 1
		var spot: Vector2 = _land_spot()
		if not Footprints.rect_blocked(tree, Rect2(spot - Vector2(12, 12), Vector2(24, 16))):
			var t: Node2D = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
			t.position = spot
			world.add_child(t)
			out.append(t)
			placed += 1
	await _frames(3)
	return out

# --- (8) walking looks the same ------------------------------------------------------------------------------------------------

func _item8() -> void:
	_hold(friend)
	var worst: float = 0.0
	var worst_self: float = 0.0
	var worst_walk: String = ""
	var steps: int = 0
	var differing: int = 0
	var differing_self: int = 0
	var cases: Array = []
	for i in 16:
		var a: Vector2 = _land_spot()
		var b: Vector2 = _land_spot()
		while a.distance_to(b) < 150.0:
			b = _land_spot()
		cases.append({"name": "walk %d" % i, "from": a, "to": b})
	# straight through the settlement's own things, and into the shore and round the creek
	for pair in [[Vector2(100, 130), Vector2(330, 60)], [Vector2(40, 600), Vector2(600, 40)], [Vector2(610, 600), Vector2(60, 80)], [Vector2(320, 320), Vector2(150, 90)]]:
		cases.append({"name": "across", "from": pair[0], "to": pair[1]})
	# a goal that keeps moving (following somebody)
	var moving: Array = []
	for i in 14:
		moving.append(Vector2(200 + i * 22, 300 + (i % 5) * 16))
	cases.append({"name": "a moving goal", "from": Vector2(100, 200), "to": moving[-1], "goals": moving})
	# something put down across the way while he walks
	var placed: Array = []
	cases.append({"name": "a table put down on the way", "from": Vector2(120, 420), "to": Vector2(460, 424), "change": [60, func() -> void: placed.append(_building("Table", Vector2(290, 430), false))]})
	for case in cases:
		var tracks: Array = []
		# the old planner, the new, and the old again with its timer a quarter second later
		for run_of in [[true, 0.0], [false, 0.0], [true, 0.25]]:
			tracks.append(await _walk(friend, case["from"], case["to"], run_of[0], case.get("goals", []), case.get("change", []), run_of[1]))
			for node in placed:
				node.free()
			placed.clear()
			await _frames(2)
		var most: float = _apart(tracks[0], tracks[1])
		var own: float = _apart(tracks[0], tracks[2])
		steps += tracks[1].size()
		if most > 0.5:
			differing += 1
			print("WALK DIFFERS %s %s -> %s: new up to %.1f px (old against itself %.1f)" % [case["name"], case["from"], case["to"], most, own])
		if own > 0.5:
			differing_self += 1
		if most > worst:
			worst = most
			worst_walk = case["name"]
		worst_self = maxf(worst_self, own)
	_let_go(friend)
	_say(8, worst <= maxf(worst_self, 0.5), "(8) walking looks the same: %d walks (%d steps) walked the old way and the new; largest difference between where he was at the same step %.2f px%s, in %d walks over 0.5 px; the old planner against itself with its half-second timer a quarter second later: %.2f px, %d walks" % [cases.size(), steps, worst, " (%s)" % worst_walk if worst > 0.0 else "", differing, worst_self, differing_self])

# How far apart two walks are at the same step, at most.
func _apart(a: Array, b: Array) -> float:
	var most: float = 0.0
	for i in maxi(a.size(), b.size()):
		most = maxf(most, a[mini(i, a.size() - 1)].distance_to(b[mini(i, b.size() - 1)]))
	return most

# --- (7) doors and the mine ------------------------------------------------------------------------------------------------------

func _go_until(c: Node2D, point: Vector2, frames: int) -> bool:
	for i in frames:
		await tree.process_frame
		if c.order_ai.go(point, 1.0 / 30.0):
			return true
		if c.order_ai.stuck_events > 50:
			return false
	return false

func _item7() -> void:
	_hold(friend)
	var results: Array = []
	var ok: bool = true
	# into the mine and back
	var entrance: Node2D = tree.get_first_node_in_group("mine_entrances")
	if entrance == null:
		_say(7, false, "(7) no mine entrance in this world")
		return
	var mine: MineInterior = entrance.get_interior()
	var inside: Vector2 = mine.snap_floor(mine.door_world() + Vector2(0, -96))
	var outside: Vector2 = entrance.door_position() + Vector2(60, 60)
	friend.position = outside
	friend.order_ai.stuck_events = 0
	var entries: int = friend.order_ai.room_entries
	var went: bool = await _go_until(friend, inside, 1800)
	var in_there: bool = friend.order_ai.in_mine() and friend.position.distance_to(inside) < 2.0
	var back: bool = await _go_until(friend, outside, 1800)
	var out_again: bool = not friend.order_ai.in_mine() and friend.position.distance_to(outside) < 2.0
	ok = went and in_there and back and out_again and friend.order_ai.room_entries == entries + 1
	results.append("mine: in %s (at the spot %s), out %s (at the spot %s)" % [went, in_there, back, out_again])
	# into a house and back
	var house: Node2D = _building("House", Vector2(420, 220), true)
	await _frames(3)
	var room: Node2D = house.get_interior()
	var in_room: Vector2 = room.floor_rect_world().get_center().round()
	friend.position = Vector2(430, 330)
	var h_in: bool = await _go_until(friend, in_room, 1800)
	var h_there: bool = friend.order_ai.room_here() == room
	var h_back: bool = await _go_until(friend, Vector2(430, 330), 1800)
	var h_out: bool = friend.order_ai.room_here() == null and friend.position.distance_to(Vector2(430, 330)) < 2.0
	ok = ok and h_in and h_there and h_back and h_out
	results.append("house: in %s / %s, out %s / %s" % [h_in, h_there, h_back, h_out])
	friend.order_ai.leave_room_now()
	house.free()
	_let_go(friend)
	_say(7, ok, "(7) doors: %s" % "; ".join(results))

# --- (5) blocked on the way --------------------------------------------------------------------------------------------------------

func _item5() -> void:
	_hold(friend)
	var times: Array = []
	var ok: bool = true
	for trial in 6:
		var y: float = 360.0 + trial * 36.0
		var from := Vector2(110, y)
		var to := Vector2(500, y)
		friend.position = from
		friend.waypoints.clear()
		friend._route.forget()
		var placed: Node2D = null
		var at_step: int = -1
		var avoided_after: float = -1.0
		var seconds: float = 0.0
		var rect := Rect2()
		var entered: bool = false
		for step in 900:
			await tree.process_frame
			var delta: float = get_process_delta_time()
			var there: bool = friend.order_ai.go(to, delta)
			if step == 20:
				placed = _building("Table", (friend.position + Vector2(60, 3)).round(), false)
				rect = NavGrid.rect_of_shape(placed.get_node("Collision/Shape"))
				at_step = step
			elif at_step >= 0:
				seconds += delta
				entered = entered or rect.grow(-0.5).has_point(friend.position)
				if avoided_after < 0.0 and not _crosses(friend.waypoints, friend.position, rect):
					avoided_after = seconds
			if there:
				break
		times.append(snappedf(avoided_after, 0.001))
		ok = ok and avoided_after >= 0.0 and avoided_after <= 1.0 and not entered and friend.position.distance_to(to) < 2.0
		placed.free()
		await _frames(2)
	_let_go(friend)
	_say(5, ok, "(5) a blueprint put across the way 60 px ahead, 6 times: the new way round it after %s s; never walked into it, and arrived: %s" % [times, ok])

# --- (6) unreachable --------------------------------------------------------------------------------------------------------------------

func _item6() -> void:
	_hold(friend)
	var entrance: Node2D = tree.get_first_node_in_group("mine_entrances")
	var mine: MineInterior = entrance.get_interior()
	# a floor cell shut off from the rest: dug in the middle of the rock
	var lone := Vector2i(-1, -1)
	for y in range(2, mine.rows - 2):
		for x in range(2, mine.cols - 2):
			var c := Vector2i(x, y)
			var alone: bool = mine.kind_at(c) == MineGen.ROCK
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					alone = alone and not mine.walkable(c + Vector2i(dx, dy))
			if alone and lone.x < 0:
				lone = c
	mine.dig_cell(lone)
	var inside: Vector2 = mine.snap_floor(mine.door_world() + Vector2(0, -64))
	friend.position = inside
	var target: Vector2 = mine.cell_centre(lone)
	var job := {"stuck0": friend.order_ai.stuck_events}
	var before: int = mine.searches
	var frames_to_fail: int = -1
	friend.order_ai.new_target()
	for i in 180:
		await tree.process_frame
		friend.order_ai.go(target, 1.0 / 60.0)
		if frames_to_fail < 0 and friend.order_ai.unreachable if "unreachable" in friend.order_ai else false:
			frames_to_fail = i
		if frames_to_fail < 0 and friend.order_ai.stuck_events - job["stuck0"] >= 3:
			frames_to_fail = i
	var searched: int = mine.searches - before
	var stayed: bool = friend.position.distance_to(inside) < 2.0
	# the floor changes: it is looked for again
	var other := Vector2i(lone.x, lone.y + 1)
	mine.dig_cell(other)
	var before2: int = mine.searches
	for i in 60:
		await tree.process_frame
		friend.order_ai.go(target, 1.0 / 60.0)
	var again: int = mine.searches - before2
	friend.order_ai.leave_room_now()
	friend.position = Vector2(320, 320)
	_let_go(friend)
	# and as a job: the dig order on a cell nobody can reach is released with its reason, as before
	var ok: bool = frames_to_fail >= 0 and frames_to_fail <= 1 and searched == 1 and stayed and again >= 1 and again <= 2
	_say(6, ok, "(6) a goal with no way to it: the walk is reported unreachable in frame %d; searched %d time(s) in 180 frames (then the same answer from the cache); after the floor changed searched %d time(s); he did not move %s" % [frames_to_fail, searched, again, stayed])

# --- (1) the grid against a recomputation ----------------------------------------------------------------------------------------

func _item1() -> void:
	friend.process_mode = Node.PROCESS_MODE_DISABLED
	var entrance: Node2D = tree.get_first_node_in_group("mine_entrances")
	var mine: MineInterior = entrance.get_interior()
	var ops: Dictionary = {}
	var wrong: Array = []
	var checks: int = 0
	var house: Node2D = _building("House", Vector2(420, 220), true)
	var room: Node2D = house.get_interior()
	for i in 10000:
		var roll: int = rng.randi() % 16
		var live: Array = made.filter(func(n) -> bool: return is_instance_valid(n) and not n.is_queued_for_deletion())
		made = live
		if made.size() > 220 and roll < 8:
			roll = 8 + rng.randi() % 4
		var pick: Node2D = null if made.is_empty() else made[rng.randi() % made.size()]
		var op: String = ""
		match roll:
			0, 1:
				op = "build a blueprint"
				var type: BuildingType = build.building_types.filter(func(t) -> bool: return not t.pier and not t.mine_site)[rng.randi() % (build.building_types.size() - 2)]
				var at: Vector2 = _land_spot()
				if type.indoor_only:
					at = (room.floor_rect_world().position + room.floor_rect_world().size * Vector2(rng.randf(), rng.randf())).round()
				made.append(_building(type.type_name, at, false))
			2:
				op = "finish building"
				if pick != null and pick.is_in_group("buildings") and pick.state != pick.State.BUILT:
					pick.finish_building()
			3, 4:
				op = "a tree appears"
				var t: Node2D = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
				t.position = _land_spot()
				world.add_child(t)
				made.append(t)
			5:
				op = "a boulder appears"
				var b: Node2D = (load("res://scenes/Boulder.tscn") as PackedScene).instantiate()
				b.position = _land_spot()
				world.add_child(b)
				made.append(b)
			6:
				op = "furniture, stores, pit saws, toolboxes"
				var paths: Array = ["res://scenes/Crate.tscn", "res://scenes/Table.tscn", "res://scenes/Storage.tscn", "res://scenes/PitSaw.tscn", "res://scenes/ToolBox.tscn", "res://scenes/Campfire.tscn", "res://scenes/Sawmill.tscn", "res://scenes/Forge.tscn", "res://scenes/GrindingStone.tscn"]
				var n: Node2D = (load(paths[rng.randi() % paths.size()]) as PackedScene).instantiate()
				n.position = _land_spot()
				world.add_child(n)
				made.append(n)
			7:
				op = "pit saw built or unbuilt"
				var pits: Array = tree.get_nodes_in_group("pit_saws")
				if not pits.is_empty():
					var pit: Node = pits[rng.randi() % pits.size()]
					pit.stage = pit.Stage.BUILT if pit.stage != pit.Stage.BUILT else pit.Stage.MARKED
					pit._apply_stage()
			8:
				op = "cancel or remove"
				if pick != null and pick != house:
					made.erase(pick)
					if pick.is_in_group("buildings") and pick.state != pick.State.BUILT and rng.randf() < 0.5:
						pick.cancel()
					else:
						pick.queue_free()
			9:
				op = "cut a tree"
				if pick != null and pick.is_in_group("trees"):
					var roll2: float = rng.randf()
					if roll2 < 0.4:
						pick.rotation_degrees = [90.0, -90.0, 45.0, 0.0][rng.randi() % 4]
					elif roll2 < 0.7 and pick.has_node("Trunk"):
						pick.get_node("Trunk").queue_free()
					else:
						made.erase(pick)
						pick.queue_free()
			10:
				op = "quarry a boulder away"
				if pick != null and pick.is_in_group("boulders"):
					pick.remove_from_group("boulders")
					pick.remove_from_group("build_blockers")
					made.erase(pick)
					pick.queue_free()
			11:
				op = "move"
				if pick != null:
					pick.position = _land_spot()
			12:
				op = "toolbox lifted or set down"
				var boxes: Array = tree.get_nodes_in_group("toolboxes")
				var carried: Array = made.filter(func(n) -> bool: return n.has_method("is_carried") and n.is_carried())
				if not carried.is_empty() and rng.randf() < 0.5:
					carried[0].end_carried(_land_spot())
				elif not boxes.is_empty():
					var box: Node = boxes[rng.randi() % boxes.size()]
					if not box.is_carried():
						box.begin_carried(player)
			13, 14:
				op = "dig a mine cell"
				var c := Vector2i(rng.randi() % mine.cols, rng.randi() % mine.rows)
				if mine.kind_at(c) == MineGen.ROCK or mine.kind_at(c) == MineGen.ORE:
					mine.dig_cell(c)
			15:
				# (a door has no state in this game: going through one changes nothing that is solid; a room's furniture does)
				op = "furniture in a room"
				var rect: Rect2 = room.floor_rect_world()
				var f: Node2D = (load("res://scenes/Table.tscn") as PackedScene).instantiate()
				f.position = (rect.position + rect.size * Vector2(rng.randf(), rng.randf())).round()
				world.add_child(f)
				made.append(f)
		ops[op] = int(ops.get(op, 0)) + 1
		if i % 100 == 99:
			# (shapes switched off take effect at the end of the frame)
			await _frames(2)
			checks += 1
			var grid_wrong: Array = NavGrid.world().check(tree)
			for y in mine.rows:
				for x in mine.cols:
					if mine.nav().is_point_solid(Vector2i(x, y)) == mine.walkable(Vector2i(x, y)):
						grid_wrong.append("mine cell %d,%d" % [x, y])
			if not grid_wrong.is_empty():
				wrong.append("after %d: %s" % [i + 1, grid_wrong.slice(0, 3)])
	# the player's pier: water that becomes walkable and back (the grid reads the water itself)
	var water_before: int = WaterMap.version
	var sea := Vector2i(-9999, -9999)
	for y in range(WaterMap.origin.y, WaterMap.origin.y + WaterMap.rows):
		for x in range(WaterMap.origin.x, WaterMap.origin.x + WaterMap.cols):
			if sea.x < -9000 and WaterMap.is_ocean(Vector2i(x, y)):
				sea = Vector2i(x, y)
	WaterMap.add_pier_cells([sea] as Array[Vector2i])
	var walkable_pier: bool = not WaterMap.deep_at(WaterMap.tile_rect(sea).get_center())
	WaterMap.remove_pier_cells([sea] as Array[Vector2i])
	var pier_ok: bool = walkable_pier and WaterMap.deep_at(WaterMap.tile_rect(sea).get_center()) and WaterMap.version == water_before + 2
	# built again from nothing it holds the same
	var fresh := NavGrid.new()
	fresh.rebuild(tree)
	var same: bool = fresh.check(tree).is_empty()
	for w in wrong.slice(0, 5):
		print("GRID DIFFERS ", w)
	friend.process_mode = Node.PROCESS_MODE_INHERIT
	_say(1, wrong.is_empty() and same and pier_ok, "(1) the grid against a recomputation after 10,000 random changes %s: %d checks, %d differed; a grid built from nothing agrees %s; a pier cell becomes walkable and sea again %s; %d solids listed" % [ops, checks, wrong.size(), same, pier_ok, NavGrid.world().solid_count()])

# --- (2) and (3): reachability and length against the old planner -----------------------------------------------------------------

func _item23() -> void:
	made.append_array(await _settlement(24, 50))
	var house_room: Node2D = _building("House", Vector2(420, 220), true)
	house_room.get_interior()
	made.append(house_room)
	await _frames(3)
	var rects: Array[Rect2] = Footprints.base_rects(tree)
	var margin: float = friend.path_margin
	var pairs: int = 0
	var reach_same: int = 0
	var identical: int = 0
	var corner_identical: int = 0
	var longer: int = 0
	var shorter: int = 0
	var through_old: int = 0
	var through_new: int = 0
	var worst_ratio: float = 1.0
	var fine_before: int = NavGrid.fine_routes
	var house: Node2D = null
	for b in tree.get_nodes_in_group("buildings"):
		if b.state == b.State.BUILT and b.building_type != null and b.building_type.interior_kind != "":
			house = b
	var room: Node2D = house.get_interior() if house != null else null
	var t_old: int = 0
	var t_new: int = 0
	# the quick sea test answers as the sampled one
	var sea_differs: int = 0
	for i in 20000:
		var p := Vector2(rng.randf_range(-250.0, 890.0), rng.randf_range(-250.0, 890.0))
		var q: Vector2 = p + Vector2.from_angle(rng.randf() * TAU) * (rng.randf_range(0.0, 60.0) if i % 2 == 0 else rng.randf_range(0.0, 900.0))
		if i % 7 == 0:
			p = (p / 16.0).round() * 16.0
			q = (q / 16.0).round() * 16.0
		var margin_sea: float = [2.0, 3.0, 4.0][i % 3]
		if WaterMap.line_clear(p, q, margin_sea) != WaterMap.line_clear_sampled(p, q, margin_sea):
			sea_differs += 1
	while pairs < 5000:
		var a: Vector2 = _land_spot()
		var b: Vector2 = _land_spot()
		var roll: float = rng.randf()
		if roll < 0.2:
			b = (a + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(8.0, 90.0)).round()
		elif roll < 0.3 and not rects.is_empty():
			# beside, at the edge of, and inside a solid thing
			var r: Rect2 = rects[rng.randi() % rects.size()]
			b = (r.get_center() + Vector2(rng.randf_range(-24.0, 24.0), rng.randf_range(-14.0, 14.0))).round()
		elif roll < 0.35 and room != null:
			var f: Rect2 = room.floor_rect_world()
			a = (f.position + f.size * Vector2(rng.randf(), rng.randf())).round()
			b = (f.position + f.size * Vector2(rng.randf(), rng.randf())).round()
		elif roll < 0.38:
			b = Vector2(rng.randf_range(-100.0, 740.0), rng.randf_range(-100.0, 740.0)).round()
		pairs += 1
		var t0: int = Time.get_ticks_usec()
		var old: Array[Vector2] = Footprints.path_around(Footprints.base_rects(tree), a, b, margin)
		var t1: int = Time.get_ticks_usec()
		var new: Array[Vector2] = NavGrid.world().route(a, b, margin)
		var t2: int = Time.get_ticks_usec()
		t_old += t1 - t0
		t_new += t2 - t1
		if NavGrid.world().corner_route(a, b, margin) == old:
			corner_identical += 1
		elif corner_identical >= pairs - 3:
			print("CORNER ROUTE DIFFERS %s -> %s: old %s new %s" % [a, b, old, NavGrid.world().corner_route(a, b, margin)])
		var old_end: Vector2 = old[-1] if not old.is_empty() else a
		var new_end: Vector2 = new[-1] if not new.is_empty() else a
		if (old.is_empty() == new.is_empty()) and old_end.is_equal_approx(new_end):
			reach_same += 1
		if new == old:
			identical += 1
		var lo: float = NavGrid.length_of(a, old)
		var ln: float = NavGrid.length_of(a, new)
		if lo > 0.5:
			var ratio: float = ln / lo
			if ratio > 1.1:
				longer += 1
				worst_ratio = maxf(worst_ratio, ratio)
			elif ratio < 0.9:
				shorter += 1
		if NavGrid.world().crosses_solid(a, old, b):
			through_old += 1
		if NavGrid.world().crosses_solid(a, new, b):
			through_new += 1
	_say(2, reach_same == pairs and sea_differs == 0, "(2) the quick sea test differs from the sampled one on %d of 20000 lines; %d random start and goal pairs among %d solid things: the walk reaches the same end as the old planner's in %d" % [sea_differs, pairs, rects.size(), reach_same])
	_say(3, longer + shorter <= pairs / 100, "(3) path length against the old planner's: identical points in %d of %d (%d by the corner rule alone); outside 10%%: %d (%d longer, worst %.2fx; %d shorter); %d went by the A* grid; ways still crossing something solid: old %d, new %d; mean time old %.3f ms, new %.3f ms" % [identical, pairs, corner_identical, longer + shorter, longer, worst_ratio, shorter, NavGrid.fine_routes - fine_before, through_old, through_new, t_old / 1000.0 / pairs, t_new / 1000.0 / pairs])

# --- (4) fifty colonists for ten minutes -----------------------------------------------------------------------------------------

const ROLES: Array[StringName] = [&"lumberjack", &"hauler", &"builder", &"farmer", &"cook", &"miner", &"smith", &"sawyer"]

func _run_colony(old: bool, game_seconds: float) -> Dictionary:
	NavGrid.old_path = old
	var walked: float = 0.0
	var inside: Dictionary = {}
	var samples: int = 0
	var violations: Array = []
	var last: Dictionary = {}
	Engine.time_scale = 5.0
	var t: float = 0.0
	var feed: float = 0.0
	while t < game_seconds:
		await tree.process_frame
		var delta: float = get_process_delta_time()
		t += delta
		feed -= delta
		if feed <= 0.0:
			feed = 10.0
			for c in colony.colonists:
				c.hunger.value = 100.0
				c.rest.value = 100.0
			clock.set_time(1, 0.3)
		for c in colony.colonists:
			if not is_instance_valid(c) or not c.visible or c.dead:
				continue
			var p: Vector2 = c.position
			var before = last.get(c)
			last[c] = p
			if before == null or before.distance_to(p) < 0.05 or before.distance_to(p) > 24.0 or c.order_ai.in_mine():
				continue
			walked += before.distance_to(p)
			samples += 1
			var bad: String = ""
			if WaterMap.deep_at(p):
				bad = "the sea"
			var goal: Vector2 = c._route.goal if not old else (c.waypoints[-1] if not c.waypoints.is_empty() else p)
			var start: Vector2 = c._route.from if not old else p
			var end: Vector2 = c.waypoints[-1] if not c.waypoints.is_empty() else goal
			for solid in NavGrid.world().at(p, true):
				var rect: Rect2 = solid[2]
				# (what holds where he set out or where he is going he walks out of or into; deeper than a pixel counts)
				if rect.grow(-1.0).has_point(p) and not rect.has_point(goal) and not rect.has_point(start) and not rect.has_point(end):
					bad = "%s at %s" % [solid[1].name, rect]
			if bad != "":
				var key: String = "%s|%s" % [c.get_instance_id(), bad]
				if not inside.has(key):
					inside[key] = true
					violations.append("%s at %s in %s (from %s to %s, state %s)" % [c.display_name, p.round(), bad, start.round(), goal.round(), c.State.keys()[c.state]])
	Engine.time_scale = 1.0
	NavGrid.old_path = false
	return {"violations": violations, "walked": walked, "samples": samples}

func _item4() -> void:
	for n in made:
		if is_instance_valid(n):
			n.free()
	made.clear()
	# (what the random changes of item 1 left over goes too: a world a player could have built)
	for group in ["buildings", "trees", "boulders", "pit_saws", "crates", "tables", "storages", "sawmills", "forges", "campfires", "grinding_stones", "toolboxes"]:
		for n in tree.get_nodes_in_group(group):
			n.free()
	await _frames(3)
	var home: Vector2 = player.position
	for i in 3:
		var s: Node2D = _building("Storage", home + Vector2(-140 + i * 140, 130), true)
		if s != null and s.has_method("add_planks"):
			s.add_planks(300)
	await _settlement(20, 70)
	for i in 40:
		Items.spawn(&"flat_stone", world, _land_spot())
	colony.friend_needs_tools = false
	colony.ship.next_arrival = 1.0e12
	while colony.colonists.size() < 50:
		colony.spawn_settler(&"none", _land_spot())
	await _frames(5)
	for i in colony.colonists.size():
		var c: Node = colony.colonists[i]
		c.state = c.State.IDLE
		c.arriving = false
		c.waypoints.clear()
		c.orders.roles.clear()
		c.orders.roles.append(ROLES[i % ROLES.size()])
		c.orders.set_stance(0, c.position)
		_let_go(c)
	# the same colony the old way first, for comparison
	var old_run: Dictionary = await _run_colony(true, 600.0)
	for c in colony.colonists:
		c.waypoints.clear()
		c._route.forget()
	NavGrid.served_most = 0
	var routes0: int = NavGrid.routes
	var planned0: int = WalkRoute.planned
	var fine0: int = NavGrid.fine_routes
	var waited0: int = NavGrid.waited
	WalkRoute.why.clear()
	var new_run: Dictionary = await _run_colony(false, 600.0)
	var planned: int = WalkRoute.planned - planned0
	var fine: int = NavGrid.fine_routes - fine0
	var most: int = NavGrid.served_most
	var waited: int = NavGrid.waited - waited0
	print("REPLANS by reason: ", WalkRoute.why)
	var grid_wrong: Array = NavGrid.world().check(tree)
	var waits_right: bool = _waiting_walker()
	for v in new_run["violations"].slice(0, 8):
		print("INSIDE SOMETHING (new): ", v)
	for v in old_run["violations"].slice(0, 4):
		print("INSIDE SOMETHING (old): ", v)
	_say(4, waits_right and new_run["violations"].is_empty() and new_run["samples"] > 5000 and grid_wrong.is_empty() and most <= NavGrid.PATH_QUERIES_PER_FRAME, "(4) %d colonists for 10 game minutes: %.0f px walked in %d moving samples, walked into something solid or the sea %d time(s) (the old planner, same colony: %d time(s) in %d samples); %d walks planned (%d by the A* grid), at most %d in a frame, %d had to wait a frame; the grid at the end differs %d; one kept waiting for a turn stands where his old way ends, is not told he has arrived, and goes on when served: %s" % [colony.colonists.size(), new_run["walked"], new_run["samples"], new_run["violations"].size(), old_run["violations"].size(), old_run["samples"], planned, fine, most, waited, grid_wrong.size(), waits_right])

# No turn to plan for anybody, until _turns_free().
func _turns_taken() -> void:
	NavGrid._frame = Engine.get_process_frames()
	NavGrid._used = NavGrid.PATH_QUERIES_PER_FRAME

func _turns_free() -> void:
	NavGrid._used = 0
	NavGrid._waiting.clear()
	NavGrid._asked.clear()

# A walker kept waiting: with an old way (he walks it out and stands), and with none, going after something that moves (he stands).
func _waiting_walker() -> bool:
	_hold(friend)
	var start: Vector2 = player.position
	var near: Vector2 = start + Vector2(12.0, 0.0)
	var far: Vector2 = start + Vector2(90.0, 40.0)
	friend.position = start
	friend._route.forget()
	_turns_free()
	friend.waypoints = friend._path_to(near)
	var old_end: Vector2 = friend.waypoints[-1]
	_turns_taken()
	friend.waypoints = friend._path_to(far)
	var told: int = 0
	for i in 200:
		if friend._follow_path(0.05):
			told += 1
	var stood: bool = friend._route.waiting() and friend.position.distance_to(old_end) < 0.5
	_turns_free()
	var got_there: bool = false
	for i in 2000:
		if friend._follow_path(0.05):
			got_there = friend.position.distance_to(far) < 0.5
			break
	friend.position = start
	friend.waypoints.clear()
	friend._route.forget()
	_turns_taken()
	for i in 100:
		friend.carry_walk_to(far + Vector2(i % 7, 0.0), 0.05)
	var unmoved: bool = friend.position == start
	_turns_free()
	friend.waypoints.clear()
	friend._route.forget()
	_let_go(friend)
	print("WAITING walker: told he arrived %d, stood at the old end %s, got there %s, with no way unmoved %s" % [told, stood, got_there, unmoved])
	return told == 0 and stood and got_there and unmoved

# --- (10) the report ----------------------------------------------------------------------------------------------------------------

func _item10() -> void:
	var path: String = "res://tools/scale_test/REPORT.md"
	var text: String = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var at: int = text.find("## Stage 2")
	var part: String = text.substr(at) if at >= 0 else ""
	var ok: bool = part.contains("200 colonists") and part.contains("grid build") and part.contains("incremental") and part.contains("60 fps")
	_say(10, ok, "(10) REPORT.md has the stage 2 section with the before / after tables and where 60 fps ends: %s" % ok)
