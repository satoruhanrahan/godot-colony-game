extends Node

# THE SELF-CHECK OF THE SAVE SYSTEM (world 57). Console only: one OK / FAIL line per item {SV1} .. {SV11} (item 12 is the bug-bash's scenario 13 and the whole bug-bash, runs of their own).
# It lives in the harness, not in the world (the world is replaced under it): tools/selfcheck.gd runs it.
# The saves go into a folder of their own (BB_SAVE_DIR/check57, else user://check57_saves), removed at the end.

const WaterMap = preload("res://scripts/water_map.gd")
const Items = preload("res://scripts/items.gd")
const SCENE: String = "res://scenes/lumberjack_test.tscn"

var host: Node = null
var world: Node = null
var tree: SceneTree = null
var rng := RandomNumberGenerator.new()
# Every round trip made: {"label", "same", "diff", "counts_same", "counts", "load", "capture_ms", "write_ms", "bytes", "load_ms"}
var trips: Array = []

func run(owner_host: Node) -> void:
	host = owner_host
	tree = get_tree()
	rng.seed = 20261130
	var base: String = OS.get_environment("BB_SAVE_DIR")
	SaveFiles.root = (base + "/check57") if base != "" else "user://check57_saves"
	for slot in SaveFiles.slots():
		SaveFiles.delete(slot)
	world = SaveSystem.current_world(tree)
	await _frames(30)
	await _scenarios()
	await _item9()
	await _item10()
	await _item11()
	_say_trips()
	await _screens()
	for slot in SaveFiles.slots():
		SaveFiles.delete(slot)
	Engine.time_scale = 1.0

func _say(item: String, ok: bool, text: String) -> void:
	print("SELF-CHECK: {SV%s} %-92s %s" % [item, text, "OK" if ok else "FAIL"])

func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame

# Game seconds at `scale` times the usual speed.
func _play(seconds: float, scale: float = 1.0, until: Callable = Callable()) -> bool:
	Engine.time_scale = scale
	var left: float = seconds
	var met: bool = false
	while left > 0.0:
		await tree.process_frame
		left -= get_process_delta_time()
		if until.is_valid() and until.call():
			met = true
			break
	Engine.time_scale = 1.0
	return met

func _player() -> Node2D:
	return world.get_node_or_null("MainCharacter")

func _colony() -> Node:
	return world.get_node_or_null("Colony")

func _clock() -> Node:
	return world.get_node_or_null("GameClock")

func _free_spot(near: Vector2, size: Vector2 = Vector2(40, 24)) -> Vector2:
	var spot: Vector2 = load("res://scripts/ground_placement.gd").find_free_ground_near(tree, near, size, Rect2(0, 0, 640, 640), 240.0)
	return near.round() if spot == Vector2.INF else spot

# --- Comparing -------------------------------------------------------------------------------------------------------------

func _differences(a: Variant, b: Variant, path: String, out: Array) -> void:
	if out.size() >= 6:
		return
	if a is Dictionary and b is Dictionary:
		for k in a:
			if not b.has(k):
				out.append("%s/%s gone after the load (was %s)" % [path, k, str(a[k]).left(60)])
			else:
				_differences(a[k], b[k], "%s/%s" % [path, k], out)
		for k in b:
			if not a.has(k):
				out.append("%s/%s new after the load (%s)" % [path, k, str(b[k]).left(60)])
	elif a is Array and b is Array:
		if a.size() != b.size():
			out.append("%s has %d entries, after the load %d" % [path, a.size(), b.size()])
		for i in mini(a.size(), b.size()):
			var label: String = str(a[i]["id"]) if a[i] is Dictionary and a[i].has("id") else str(i)
			_differences(a[i], b[i], "%s[%s]" % [path, label], out)
	elif str(a) != str(b):
		out.append("%s: %s -> %s" % [path, str(a).left(60), str(b).left(60)])

# What item 2 counts.
func _counts() -> Dictionary:
	var d: Dictionary = {}
	d["pier cells"] = WaterMap.pier_cells.size()
	for group in ["trees", "boulders", "large_stones", "ground_items", "plank_piles", "buildings", "storages", "sawmills", "pit_saws", "crates", "toolboxes", "forges", "beds", "bundle_piles", "hammers", "shovels", "axes", "saw_blades",
			"baskets", "dough_boards", "torches", "berry_bushes", "grass_patches", "clay_deposits", "clay_pits", "rocky_mounds", "mine_entrances", "campfires", "grinding_stones", "tables", "fire_works", "rubble", "colonists", "bodies", "heavy_items"]:
		var n: int = 0
		for node in tree.get_nodes_in_group(group):
			if not node.is_queued_for_deletion():
				n += 1
		d[group] = n
	var blueprints: int = 0
	for b in tree.get_nodes_in_group("buildings"):
		if not b.is_queued_for_deletion() and b.state != b.State.BUILT:
			blueprints += 1
	d["blueprints"] = blueprints
	var mine: MineInterior = MineInterior.instance
	d["dug cells"] = mine.dug.size() if mine != null and is_instance_valid(mine) else 0
	var marks: int = mine.marks.size() if mine != null and is_instance_valid(mine) else 0
	var colony: Node = _colony()
	if colony != null:
		for owner in colony.colonists + [colony.anyone]:
			for t in owner.orders.tasks:
				for key in ["trees", "blueprints", "boulders"]:
					if t.has(key):
						marks += (t[key] as Array).filter(func(n) -> bool: return is_instance_valid(n)).size()
		var plots: Node = tree.get_first_node_in_group("plot_manager")
		d["farm cells"] = plots.farm_cells.size() if plots != null else 0
		d["plots"] = plots.plots.size() if plots != null else 0
	d["marks"] = marks
	return d

# What items 3 and 4 compare: contents with durability, and the colonists.
func _contents() -> Dictionary:
	var out: Dictionary = {}
	var key := func(n: Node2D) -> String: return "%s@%d,%d" % [WorldSaver.kind_of(n), roundi(n.global_position.x), roundi(n.global_position.y)]
	for b in tree.get_nodes_in_group("toolboxes"):
		out[key.call(b)] = str(b.contents.map(func(e) -> Array: return [str(e["kind"]), int(e["amount"]), int(e["count"]), int(e.get("dur", -1))]))
	for c in tree.get_nodes_in_group("crates"):
		var kinds: Array = c.contents.keys()
		kinds.sort()
		var states: Array = c.states.keys()
		states.sort()
		out[key.call(c)] = str(kinds.map(func(k) -> Array: return [k, int(c.contents[k])])) + str(c.bags) + str(states.map(func(k) -> Array: return [k, str(SaveFiles.plain(c.states[k]))]))
	for s in tree.get_nodes_in_group("storages"):
		out[key.call(s)] = "logs %d planks %d" % [s.logs_stored, s.planks_stored]
	for f in tree.get_nodes_in_group("forges"):
		out[key.call(f)] = str(f.queue.map(func(e) -> Array: return [str(e["kind"]), int(e["count"])])) + str(f.ready_tools.map(func(t) -> Array: return [str(t["kind"]), int(t["dur"])])) + (str(f.job.get("type", "")) if not f.job.get("hand", false) and str(f.job.get("type", "")) != "repair" else "")
	for fw in tree.get_nodes_in_group("fire_works"):
		out[key.call(fw)] = str(SaveFiles.plain(fw.save_state()))
	for b in tree.get_nodes_in_group("buildings"):
		out[key.call(b)] = "state %d planks %d materials %s hits %d residents %d" % [b.state, b.planks_ready, str(SaveFiles.plain(b.materials_ready)), b.build_progress, b.residents.size()]
	for p in tree.get_nodes_in_group("pit_saws"):
		out[key.call(p)] = "stage %d digs %d blade %d log %s" % [p.stage, p.dig_count, p.blade_durability, p.state != p.State.EMPTY]
	for group in ["hammers", "shovels", "axes", "saw_blades"]:
		for t in tree.get_nodes_in_group(group):
			out[key.call(t)] = "durability %d" % t.durability
	for i in tree.get_nodes_in_group("ground_items"):
		out["%s %s" % [key.call(i), i.kind]] = "durability %d amount %d" % [i.durability, i.amount()]
	var player: Node2D = _player()
	if player != null:
		# (at the saw he is drawn in its picture: loading stands him at his end of it)
		var at: Vector2 = player.saw_pit.player_spot_world() if player.state == player.State.SAWING and player.saw_pit != null else player.position
		out["player hands"] = "%s %d %d at %s" % [player.hands.kind, player.hands.amount, player.hands.durability, str(at)]
	return out

func _people() -> Dictionary:
	var out: Dictionary = {}
	var colony: Node = _colony()
	if colony == null:
		return out
	for c in colony.colonists:
		out[c.display_name] = "%s %s %s roles %s stance %d needs %.4f %.4f hands %s %d at %.2f,%.2f fear %s %.2f home %s torches %d" % [str(c.is_friend), c.background, str([c.palette.hat_color.to_html(), c.palette.pants_color.to_html()]), str(c.orders.roles), c.orders.stance,
			c.hunger.value, c.rest.value, c.order_ai.hands.kind, c.order_ai.hands.durability, c.position.x, c.position.y, c.fear.active, c.fear.remaining(), c.home != null, c.order_ai.pocket_torches]
	return out

# The letter of a ship that has just docked opens by itself and stops the game: it is read and put away.
func _close_panels() -> void:
	for i in 8:
		if not Ui.close_top_panel():
			break
	Ui.reading_letter = false
	Ui.update_pause()
	await _frames(3)

# THE ROUND TRIP: the world is stilled and captured (A), saved, loaded (a new world), captured again (B), saved again: A, B and the two state files must be the same.
func _trip(label: String) -> Dictionary:
	Ui.hold_pause = true
	Ui.update_pause()
	var counts: Dictionary = _counts()
	var contents: Dictionary = _contents()
	var people: Dictionary = _people()
	var before: Dictionary = WorldSaver.capture(world)
	var saved: Dictionary = SaveSystem.save(world, "slot1", label, true)
	var read: Dictionary = SaveFiles.read("slot1")
	var t: Dictionary = {"label": label, "same": false, "diff": [], "counts_same": false, "contents_same": false, "people_same": false, "load_ok": false, "problems": [],
		"capture_ms": saved.get("capture_ms", 0.0), "write_ms": saved.get("write_ms", 0.0), "bytes": saved.get("bytes", 0), "load_ms": 0.0}
	if not bool(saved.get("ok", false)) or not bool(read["ok"]):
		t["diff"] = ["the save failed: %s %s" % [saved.get("error", ""), read["error"]]]
		trips.append(t)
		Ui.hold_pause = false
		Ui.update_pause()
		return t
	var loaded: Dictionary = await SaveSystem.replace_world(tree, world, host, read["state"], true)
	world = loaded["world"]
	var after: Dictionary = WorldSaver.capture(world)
	var again: Dictionary = SaveSystem.save(world, "slot2", label, true)
	var diff: Array = []
	_differences(before, after, "", diff)
	var first: String = FileAccess.get_file_as_string(SaveFiles.slot_dir("slot1") + "/state.json")
	var second: String = FileAccess.get_file_as_string(SaveFiles.slot_dir("slot2") + "/state.json")
	t["diff"] = diff
	t["same"] = diff.is_empty() and bool(again.get("ok", false)) and first == second and first.length() > 100
	var counts_after: Dictionary = _counts()
	var contents_after: Dictionary = _contents()
	var people_after: Dictionary = _people()
	var cd: Array = []
	_differences(counts, counts_after, "counts", cd)
	var kd: Array = []
	_differences(contents, contents_after, "contents", kd)
	var pd: Array = []
	_differences(people, people_after, "people", pd)
	t.merge({"counts": counts, "counts_same": cd.is_empty(), "counts_diff": cd, "contents_same": kd.is_empty(), "contents_diff": kd, "people_same": pd.is_empty(), "people_diff": pd,
		"contents_n": contents.size(), "people_n": people.size(), "load_ok": loaded["ok"], "problems": loaded["problems"], "load_ms": loaded["ms"], "index": loaded["index"], "grid": loaded["grid"]}, true)
	Ui.hold_pause = false
	Ui.update_pause()
	trips.append(t)
	print("TRIP %-34s same %s counts %s contents %s people %s load %s (capture %.1f ms, write %.1f ms, %d bytes, load %.0f ms) %s" % [label, t["same"], t["counts_same"], t["contents_same"], t["people_same"], t["load_ok"],
		t["capture_ms"], t["write_ms"], t["bytes"], t["load_ms"], str(t["diff"] + cd + kd + pd + t["problems"])])
	await _frames(3)
	return t

# --- The scenarios (items 1 to 8) ------------------------------------------------------------------------------------------

func _scenarios() -> void:
	await _trip("the start")
	await _build_house()
	await _trip("after building a house")
	await _busy_colony()
	await _trip("mid-job with 5 colonists")
	await _check_resume()
	await _mine()
	await _lights_before_and_after()
	await _letter()
	await _sleeping()
	await _opening()

func _place(type_path: String, at: Vector2, finished: bool) -> Node2D:
	var b: Node2D = (load("res://scenes/Building.tscn") as PackedScene).instantiate()
	b.building_type = load(type_path)
	b.position = at
	world.add_child(b)
	if finished:
		b.planks_ready = b.plank_cost
		b.materials_ready = b.materials_cost.duplicate()
		b.finish_building()
	return b

func _build_house() -> void:
	var player: Node2D = _player()
	var house: Node2D = _place("res://assets/house_type.tres", _free_spot(player.position + Vector2(90, 60), Vector2(70, 50)), true)
	await _frames(5)
	var room: Node2D = house.get_interior()
	var bed: Node2D = (load("res://scenes/WoodenBed.tscn") as PackedScene).instantiate()
	bed.ages.assign([10.0, 700.0])
	bed.position = room.to_world(Vector2(40, 90))
	world.add_child(bed)
	var crate: Node2D = (load("res://scenes/Crate.tscn") as PackedScene).instantiate()
	crate.position = room.to_world(Vector2(88, 100))
	world.add_child(crate)
	crate.add_item(&"berry", 5)
	crate.add_item(&"flour", 2)
	crate.add_bag(4)
	crate.add_bag(0)
	var table: Node2D = _place("res://assets/table_type.tres", _free_spot(player.position + Vector2(-80, 60)), true)
	await _frames(3)
	var real_table: Node2D = tree.get_first_node_in_group("tables")
	if real_table != null:
		real_table.put_node(Items.make_board({"flour": true, "water": true, "dough": false}))
	_place("res://assets/grinding_stone_type.tres", _free_spot(player.position + Vector2(-60, -50)), false).add_material(&"flat_stone")
	for box in tree.get_nodes_in_group("toolboxes"):
		box.add_item(&"axe", 0, 23)
		box.add_item(&"pickaxe", 0, 57)
	var forge: Node2D = _place("res://assets/forge_type.tres", _free_spot(player.position + Vector2(120, -40), Vector2(60, 40)), true)
	await _frames(3)
	var real_forge: Node2D = tree.get_first_node_in_group("forges")
	if real_forge != null:
		real_forge.queue.append({"kind": &"axe", "count": 2})
		real_forge.ready_tools.append({"kind": &"hoe", "dur": 33})
		real_forge.job = {"type": &"make", "kind": &"sickle", "who": null, "left": 9.5, "total": 15.0, "speed": 1.0, "grace": 999.0}
	var fire: Node2D = _place("res://assets/campfire_type.tres", _free_spot(player.position + Vector2(40, 110)), true)
	await _frames(3)
	var real_fire: Node2D = tree.get_first_node_in_group("campfires")
	if real_fire != null:
		real_fire.burn_left = 140.0
		real_fire.lit = true
		real_fire.stone = true
		real_fire.food.append({"kind": &"dough", "progress": 3.5})
	for pile_at in [Vector2(-120, 20), Vector2(150, 90)]:
		PlankPiles.spawn_pile(world, _free_spot(player.position + pile_at), 3)
	var hoe: Node2D = Items.spawn(&"hoe", world, _free_spot(player.position + Vector2(20, 90)), 0, 11)
	var axe: Node2D = PlankPiles.spawn_axe(world, _free_spot(player.position + Vector2(-20, 100)))
	axe.durability = 44
	LargeStone.spawn(world, _free_spot(player.position + Vector2(70, 130)))
	var bush: Node2D = tree.get_first_node_in_group("berry_bushes")
	if bush != null:
		bush.pick_one()
	var grass: Node2D = tree.get_first_node_in_group("grass_patches")
	if grass != null:
		grass.pull_hit()
		grass.pull_hit()
	var plots: Node = load("res://scripts/plot_manager.gd").get_for(tree)
	var base: Vector2i = plots.cell_of(player.position + Vector2(-100, -20))
	for dx in 3:
		plots.set_farm(base + Vector2i(dx, 0))
	plots.sow(base)
	plots.water(base)
	plots.till_press(base + Vector2i(1, 0))
	var unlocks: Node = tree.get_first_node_in_group("unlocks")
	Unlocks.unlock("star_mining", false)
	await _frames(10)

func _busy_colony() -> void:
	var colony: Node = _colony()
	var player: Node2D = _player()
	colony.friend_needs_tools = true
	# a finished pit saw, a Storage, logs to make and marks to work off
	var pit: Node = tree.get_first_node_in_group("pit_saws")
	if pit != null:
		pit.dig_count = pit.DIG_HITS
		pit.planks_delivered = pit.PLANKS_REQUIRED
		pit.blades_delivered = pit.BLADES_REQUIRED
		pit.build_progress = pit.PIT_BUILD_HITS
		pit.blade_durability = 61
		pit._update_stage()
	var storage: Node2D = (load("res://scenes/Storage.tscn") as PackedScene).instantiate()
	storage.position = _free_spot(player.position + Vector2(-130, 90), Vector2(60, 50))
	world.add_child(storage)
	storage.add_planks(7)
	storage.add_log()
	for box in tree.get_nodes_in_group("toolboxes"):
		for kind in [&"axe", &"hammer", &"pickaxe", &"axe", &"hammer"]:
			box.add_item(kind, 0, -1)
	var names: Array = []
	for k in 4:
		var c: Node = colony.spawn_settler([&"woodcutter", &"carpenter", &"farmer", &"cook"][k], _free_spot(player.position + Vector2(-60.0 + 40.0 * k, 40.0)))
		c.fear.calm()
		names.append(c)
	await _play(6.0, 3.0)
	var roles: Array[StringName] = [&"lumberjack", &"hauler", &"builder", &"farmer", &"lumberjack"]
	for i in colony.colonists.size():
		var c: Node = colony.colonists[i]
		c.fear.calm()
		c.order_ai.release_all(true)
		c.orders.roles.clear()
		c.orders.roles.append(roles[i % roles.size()])
		c.orders.set_stance(0, c.position)
		c.arriving = false
		c._stand_still()
		c.hunger.value = 90.0 - float(i) * 3.0
		c.rest.value = 95.0 - float(i) * 2.0
	# marks for a task, a blueprint to bring things to, a frightened newcomer, a loose log to drag
	var near: Array = tree.get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_standing())
	near.sort_custom(func(a, b) -> bool: return a.position.distance_squared_to(player.position) < b.position.distance_squared_to(player.position))
	var task: Dictionary = colony.colonists[0].orders.ensure_task(&"chop")
	task["trees"] = near.slice(0, 3)
	colony.anyone.orders.ensure_task(&"quarry")["boulders"] = tree.get_nodes_in_group("boulders").slice(0, 1)
	Logistics.spawn_loose_log(world, player.position + Vector2(60, 40))
	_place("res://assets/crate_type.tres", _free_spot(player.position + Vector2(100, 100)), false)
	var scared: Node = colony.spawn_settler(&"none", _free_spot(player.position + Vector2(100, 20)))
	scared.arriving = false
	_clock().set_time(_clock().day, 0.2)
	# until several are at work, one of them hauling a log
	var met: bool = await _play(90.0, 4.0, func() -> bool:
		var busy: int = 0
		var dragging: int = 0
		for c in colony.colonists:
			if c.order_ai.work_job != null:
				busy += 1
			if c.order_ai.dragger.is_dragging() or not c.order_ai.carrying.is_empty():
				dragging += 1
		return busy >= 4 and dragging >= 1)
	var jobs: Array = colony.colonists.map(func(c) -> String: return "%s: %s%s" % [c.display_name, c.order_ai.work_job.describe() if c.order_ai.work_job != null else "-", " (dragging)" if c.order_ai.dragger.is_dragging() else (" (carrying)" if not c.order_ai.carrying.is_empty() else "")])
	print("BUSY (%s): %s" % [met, "; ".join(jobs)])

const Logistics = preload("res://scripts/logistics.gd")
const LargeStone = preload("res://scripts/large_stone.gd")
const PlankPiles = preload("res://scripts/plank_piles.gd")

# (5) after the load: no claim twice, nothing claimed by a stranger to the job, and those who were working work again within 10 seconds.
var resume_result: Dictionary = {}

func _check_resume() -> void:
	var colony: Node = _colony()
	var t: Dictionary = trips[trips.size() - 1]
	var wanted: Array = colony.colonists.filter(func(c) -> bool: return not c.order_ai.resume_goal.is_empty() or c.order_ai.work_job != null or not c.order_ai.carrying.is_empty())
	var waiting: Array = wanted.duplicate()
	var twice: Array = []
	var stray: Array = []
	var seconds: float = 0.0
	while seconds < 10.0:
		await tree.process_frame
		seconds += get_process_delta_time()
		waiting = waiting.filter(func(c) -> bool: return is_instance_valid(c) and c.order_ai.work_job == null and not c.eat.inside())
		for group in ["trees", "buildings", "boulders", "crates", "pit_saws", "plank_piles", "ground_items"]:
			for node in tree.get_nodes_in_group(group):
				for holder in ["claimed_by", "log_claimed_by"]:
					var who = node.get(holder) if holder in node else null
					if who == null and holder == "claimed_by" and node.has_meta(&"claimed_by"):
						who = node.get_meta(&"claimed_by")
					if who != null and is_instance_valid(who) and who is Colonist and who.order_ai.work_job == null and who.order_ai.assist_cook == null and not who.order_ai.dragger.is_dragging() and who.eat.phase == 0 and not who.order_ai.tools.reserving():
						var line: String = "%s holds %s with no job" % [who.display_name, node.name]
						if not stray.has(line):
							stray.append(line)
		var targets: Dictionary = {}
		for c in colony.colonists:
			var job = c.order_ai.work_job
			if job != null and job.target != null and is_instance_valid(job.target) and job.target.is_in_group("trees"):
				if targets.has(job.target) and targets[job.target] != c:
					var line2: String = "%s and %s both on %s" % [c.display_name, targets[job.target].display_name, job.target.name]
					if not twice.has(line2):
						twice.append(line2)
				targets[job.target] = c
	resume_result = {"wanted": wanted.size(), "idle": waiting.map(func(c) -> String: return c.display_name), "twice": twice, "stray": stray, "trip": t}

var mine_lights: Dictionary = {}

func _mine() -> void:
	var colony: Node = _colony()
	var player: Node2D = _player()
	var entrance: Node = tree.get_first_node_in_group("mine_entrances")
	if entrance == null:
		return
	for c in colony.colonists:
		c.order_ai.release_all(true)
		c.orders.clear_work()
		c._stand_still()
		c.rest.value = 100.0
		c.hunger.value = 100.0
	var room: MineInterior = entrance.get_interior()
	player.order_clear() if player.has_method("order_clear") else null
	player.hands.clear()
	player.state = player.State.FREE
	player.enter_mine_now(entrance)
	await _frames(10)
	# a few cells dug along the floor's edge, a torch set, more cells marked
	var dug: int = 0
	var frontier: Array = room.reachable_floor().keys()
	for f in frontier:
		for d in MineInterior.DIRS4:
			var c: Vector2i = f + d
			if dug < 9 and room.is_diggable_kind(c):
				room.dig_cell(c)
				dug += 1
	# and a few rock faces opened beside ore, so that some ore shows
	var shown_ore: int = 0
	for y in room.rows:
		for x in room.cols:
			if shown_ore < 2 and room.ore_at(Vector2i(x, y)) > 0:
				for d in MineInterior.DIRS4:
					var beside: Vector2i = Vector2i(x, y) + d
					if room.is_diggable_kind(beside) and room.ore_at(beside) == 0:
						room.dig_cell(beside)
						shown_ore += 1
						break
	player.position = room.door_world() + Vector2(0, -40)
	player.position = room.snap_floor(player.position)
	var torch: Node2D = (load("res://scenes/Torch.tscn") as PackedScene).instantiate()
	torch.position = room.cell_centre(room.cell_of(player.position)) + Vector2(0, 14)
	torch.building_type = load("res://assets/torch_type.tres")
	world.add_child(torch)
	var marked: int = 0
	for f in room.reachable_floor().keys():
		for d in MineInterior.DIRS4:
			if marked < 5 and room.is_diggable_kind(f + d):
				room.mark_cell(f + d)
				marked += 1
	room.partial[room.marks.keys()[0]] = 2.25
	colony.anyone.orders.tasks.clear()
	var miner: Node = colony.colonists[0]
	miner.orders.roles.append(&"miner")
	miner.position = entrance.door_position()
	await _play(40.0, 4.0, func() -> bool: return miner.order_ai.in_mine())
	await _play(3.0, 2.0)
	print("MINE: %d cells dug, %d marks, the miner in the mine %s (%s)" % [room.dug.size(), room.marks.size(), miner.order_ai.in_mine(), miner.order_ai.status])
	Ui.hold_pause = true
	Ui.update_pause()
	room._update_lights()
	mine_lights = _mine_picture()
	await _trip("inside the mine")

func _mine_picture() -> Dictionary:
	var room: MineInterior = MineInterior.instance
	if room == null:
		return {}
	var torches: Array = tree.get_nodes_in_group("torches").map(func(t) -> String: return str(t.position))
	torches.sort()
	var visible_ore: Array = []
	var lit: Array = []
	for y in room.rows:
		for x in room.cols:
			var c := Vector2i(x, y)
			if room.ore_visible(c):
				visible_ore.append([x, y, room.ore_at(c)])
			if float(room.lit.get(c, 0.0)) > 0.001:
				lit.append([x, y, snappedf(float(room.lit[c]), 0.001)])
	var dug: Array = room.dug.keys().map(func(c) -> String: return str(c))
	dug.sort()
	var seen: Array = room.seen.keys().map(func(c) -> String: return str(c))
	seen.sort()
	return {"dug": dug, "seen": seen, "ore": visible_ore, "torches": torches, "lit": lit, "marks": room.marks.size(), "partial": room.partial.size()}

func _lights_before_and_after() -> void:
	var room: MineInterior = MineInterior.instance
	Ui.hold_pause = true
	Ui.update_pause()
	if room != null:
		room._update_lights()
	var after: Dictionary = _mine_picture()
	Ui.hold_pause = false
	Ui.update_pause()
	var diff: Array = []
	_differences(mine_lights, after, "mine", diff)
	_say("7", diff.is_empty() and not mine_lights.is_empty() and mine_lights.get("dug", []).size() >= 5 and mine_lights.get("lit", []).size() > 5 and mine_lights.get("ore", []).size() > 0,
		"(7) the mine keeps %d dug cells, %d cells seen, %d visible ore cells, %d torches, %d marks and %d lit cells %s" % [mine_lights.get("dug", []).size(), mine_lights.get("seen", []).size(), mine_lights.get("ore", []).size(), mine_lights.get("torches", []).size(), mine_lights.get("marks", 0), mine_lights.get("lit", []).size(), str(diff)])
	var player: Node2D = _player()
	if player.inside_building != null:
		player.leave_mine_now()
	for c in _colony().colonists:
		c.order_ai.release_all(true)
		c.orders.clear_work()
		c.order_ai.leave_room_now()
		c._stand_still()

var letter_result: Dictionary = {}

func _letter() -> void:
	var colony: Node = _colony()
	var clock: Node = _clock()
	var ship: Node = colony.ship
	clock.set_time(clock.day, 0.2)
	await _frames(3)
	ship.call_ship_now()
	await _play(120.0, 8.0, func() -> bool: return ship.is_docked() and not ship.letters.is_empty())
	var hud: Node = tree.get_first_node_in_group("ship_hud")
	if hud == null or ship.letters.is_empty():
		letter_result = {"ok": false, "text": "no letter came"}
		return
	hud.panel.open(-1)
	await _frames(5)
	ship.set_reply(1)
	var snapshot := func() -> Dictionary:
		var s: Node = _colony().ship
		var h: Node = tree.get_first_node_in_group("ship_hud")
		return {"day": _clock().day, "time": snappedf(_clock().time_of_day, 1e-6), "state": s.state, "mode": s.mode, "next": snappedf(s.next_arrival, 1e-4), "arrived": snappedf(s.arrived_at, 1e-4), "ships": s.ships_arrived, "offer": s.offer, "reply": s.reply,
			"letters": s.letters.size(), "body": s.letters[s.letters.size() - 1]["body"], "open": h.panel.is_open, "shown": h.panel.shown, "paused": tree.paused,
			"unlocks": str(Unlocks.save_state()), "slide": snappedf(s.ship.slide, 1e-3)}
	var before: Dictionary = snapshot.call()
	var t: Dictionary = await _trip("with a letter open")
	await _frames(3)
	var after: Dictionary = snapshot.call()
	var diff: Array = []
	_differences(before, after, "ship", diff)
	letter_result = {"ok": diff.is_empty() and bool(before["open"]) and bool(after["open"]) and bool(after["paused"]), "text": "day %d, the ship %s (state %d), next at %.0f, offer %d reply %d, %d letter(s), the open letter restored and the game stopped %s, unlocks %s %s" % [after["day"], "docked" if after["state"] == 2 else "not docked", after["state"], after["next"], after["offer"], after["reply"], after["letters"], after["open"] and after["paused"], after["unlocks"].left(60), str(diff)], "trip": t}
	var h2: Node = tree.get_first_node_in_group("ship_hud")
	h2.panel.close()
	await _frames(3)

func _sleeping() -> void:
	var player: Node2D = _player()
	var clock: Node = _clock()
	clock.set_time(clock.day, 0.72)
	player.hands.clear()
	if player.inside_building != null:
		player.leave_mine_now()
	player.state = player.State.FREE
	player.rest.value = 20.0
	player.hunger.value = 90.0
	# (nobody else is after the new bed)
	for c in _colony().colonists:
		c.rest.value = 100.0
	var bed: Node2D = (load("res://scenes/Bed.tscn") as PackedScene).instantiate()
	bed.position = _free_spot(player.position + Vector2(30, 30))
	world.add_child(bed)
	var said: String = player.request_sleep_on(bed)
	print("SLEEP asked: '%s', state %d, energy %.0f, phase %d" % [said, player.state, player.rest.value, clock.phase])
	await _play(8.0, 1.0, func() -> bool:
		var skip: Node = tree.get_first_node_in_group("sleep_skip")
		return skip != null and skip.phase == 2)
	await _frames(20)
	print("SLEEP before the save: state %d, skip %d, time %.2f" % [player.state, tree.get_first_node_in_group("sleep_skip").phase, clock.time_of_day])
	await _trip("asleep, the night passing")
	var p2: Node2D = _player()
	var skip: Node = tree.get_first_node_in_group("sleep_skip")
	var asleep: bool = p2.state == p2.State.SLEEPING and skip.is_active()
	var from: float = _clock().total_seconds()
	var woke: bool = await _play(20.0, 1.0, func() -> bool: return p2.state == p2.State.FREE and not skip.is_active())
	print("SLEEP after the load: asleep with the skip running %s, woke by itself %s, %.0f clock-seconds passed, clock speed %.2f, energy %.0f" % [asleep, woke, _clock().total_seconds() - from, _clock().clock_speed_multiplier, p2.rest.value])
	trips[trips.size() - 1]["sleep_ok"] = asleep and woke and is_equal_approx(_clock().clock_speed_multiplier, 1.0)

# The opening: sailing, anchored, rowing the loaded boat, and just landed (the friend walking up, the cargo down).
func _opening() -> void:
	var old: Node = world
	old.queue_free()
	await _frames(3)
	WorldSaver.reset_globals()
	var preview: Node = (load(SCENE) as PackedScene).instantiate()
	preview.intro_preview = true
	preview.island_seed = 11
	host.add_child(preview)
	var voyage := Voyage.new()
	preview.add_child(voyage)
	world = preview
	await _frames(10)
	voyage = world.get_node("Voyage")
	voyage.test_dir = Vector2(1.0, 0.3)
	await _play(2.0, 2.0)
	voyage.test_dir = Vector2.ZERO
	await _play(1.0)
	await _trip("sailing")
	voyage = world.get_node("Voyage")
	var site: Dictionary = voyage.sites[0]
	for s in voyage.sites:
		if s["sea"].x == 0:
			site = s
			break
	var sea: Vector2 = Vector2(site["sea"])
	for far in [6.0, 7.0, 5.0, 8.0, 4.0]:
		voyage.ship.place((site["point"] as Vector2) + sea * far * 32.0)
		if bool(voyage.anchor_check()["ok"]) and voyage.ship.is_clear(voyage.ship.pos):
			break
	var anchored: bool = voyage.drop_anchor()
	await _frames(5)
	await _trip("anchored")
	voyage = world.get_node("Voyage")
	var boarded: bool = voyage.board_rowboat()
	voyage.test_dir = -sea
	await _play(0.6)
	voyage.test_dir = Vector2.ZERO
	await _frames(3)
	await _trip("rowing the loaded boat")
	voyage = world.get_node("Voyage")
	var loaded_ok: bool = voyage.mode == Voyage.Mode.ROWING and voyage.cargo_state == Voyage.Cargo.BOAT
	print("OPENING: anchored %s, boarded %s, after the load rowing with the cargo aboard %s" % [anchored, boarded, loaded_ok])
	trips[trips.size() - 1]["sleep_ok"] = anchored and boarded and loaded_ok
	# just landed: the real world as the Shell makes it
	var trees: Array = world.intro_trees
	var sites: Array = world.intro_sites
	var seed_value: int = world.island_seed
	world.queue_free()
	await _frames(3)
	WorldSaver.reset_globals()
	var real: Node = (load(SCENE) as PackedScene).instantiate()
	real.island_seed = seed_value
	real.landing_site = site
	real.vessel_state = Voyage.state_for_site(site, sites, trees)
	real.tree_points_override = trees
	host.add_child(real)
	world = real
	await _frames(12)
	await _trip("just landed")
	await _play(30.0, 4.0)
	await _trip("ashore, a day under way")
	await _harbour()
	await _odds_and_ends()

# A landed settlement with a mine dug into a mound, a pier built and the supply ship at it.
func _harbour() -> void:
	var colony: Node = _colony()
	await _boat_due()
	colony = _colony()
	var cell: Vector2i = MineSite.first_site(tree)
	if cell != MineSite.NONE:
		MineSite.spawn(world, cell, true)
	var site: Dictionary = Pier.first_site(tree, 5, WaterMap.landing_point())
	if not site.is_empty():
		Pier.spawn(world, site["shore"], site["dir"], 4, true)
	await _frames(5)
	colony.ship.call_ship_now()
	await _play(90.0, 8.0, func() -> bool: return colony.ship.is_docked())
	await _play(2.0, 1.0)
	var facts := func() -> Dictionary:
		var s: Node = _colony().ship
		return {"pier cells": WaterMap.pier_cells.size(), "mode": s.mode, "docked": s.is_docked(), "mounds": WaterMap.mound_cells.size(), "entrances": tree.get_nodes_in_group("mine_entrances").size()}
	var before: Dictionary = facts.call()
	var t: Dictionary = await _trip("a pier, a ship at it, a dug mine")
	var after: Dictionary = facts.call()
	var diff: Array = []
	_differences(before, after, "harbour", diff)
	t["sleep_ok"] = diff.is_empty() and before["pier cells"] == 4 and before["docked"] and before["entrances"] == 1
	print("HARBOUR before %s after %s" % [before, after])
	await _close_panels()

# The supply ship at anchor, saved in the very moment its rowboat is due: the load does not do the arrival itself, the first frame of play does.
func _boat_due() -> void:
	var ship: Node = _colony().ship
	ship.call_ship_now()
	var waiting: bool = await _play(60.0, 4.0, func() -> bool: return ship.state == ship.State.DOCKED)
	var offshore: bool = waiting and ship.mode == ship.Mode.OFFSHORE and not ship.visit_ready
	Ui.hold_pause = true
	Ui.update_pause()
	ship.arrived_at = _clock().total_seconds() - ship.slide_clock_seconds - ship.BOAT_ROW_SECONDS - 0.05
	var letters: int = ship.letters.size()
	var t: Dictionary = await _trip("the rowboat due this moment")
	ship = _colony().ship
	await _play(1.0)
	await _close_panels()
	t["sleep_ok"] = offshore and ship.visit_ready and ship.boat_ashore and ship.letters.size() == letters + 1
	print("BOAT at anchor and waited for %s; after the load and a second of play: arrived %s, letters %d -> %d" % [offshore, ship.visit_ready, letters, ship.letters.size()])
	# (that visit is over)
	ship.arrived_at -= 10.0 * _clock().day_length
	await _play(30.0, 4.0, func() -> bool: return ship.state == ship.State.AWAY)
	await _close_panels()

# Whatever else can be in the middle of happening: a tree falling, a used-up log, a quarried-out boulder, a stone on the player's rope, a bag in his hands, a body, a saw at work, someone eating.
func _odds_and_ends() -> void:
	var colony: Node = _colony()
	var player: Node2D = _player()
	_clock().set_time(_clock().day, 0.2)
	for k in 3:
		var c: Node = colony.spawn_settler([&"woodcutter", &"cook", &"farmer"][k], _free_spot(player.position + Vector2(-50.0 + 50.0 * k, 50.0)))
		c.fear.calm()
		c.arriving = false
	await _play(3.0, 2.0)
	var boulder: Node = tree.get_first_node_in_group("boulders")
	if boulder != null:
		for k in boulder.charges:
			boulder.complete_charge()
	var standing: Array = tree.get_nodes_in_group("trees").filter(func(t) -> bool: return t.is_standing())
	var spent: Node = standing[0]
	spent.fell_hits_remaining = 1
	spent.delimb_hits_remaining = 1
	spent.receive_hit()
	await _play(1.0)
	spent.receive_hit()
	spent.logs_ready = 0
	spent.log_node().queue_free()
	var dead: Node = colony.colonists[colony.colonists.size() - 1]
	dead.die("starvation")
	var hungry: Node = colony.colonists[1]
	var crate: Node2D = tree.get_first_node_in_group("crates")
	if crate != null:
		crate.add_item(&"berry", 5)
	hungry.hunger.value = 20.0
	_place("res://assets/house_type.tres", _free_spot(player.position + Vector2(-110, 70), Vector2(70, 50)), true)
	player.hands.clear()
	player.hands.pick_up(&"seed_bag", 1, false)
	player.held_seeds = 3
	await _frames(5)
	var sleeper: Node = colony.colonists[0]
	if sleeper.home != null:
		sleeper.position = sleeper.home.door_position()
		sleeper._go_inside()
	var outside: Node = colony.colonists[2] if colony.colonists.size() > 2 else null
	if outside != null:
		outside.sleep_reason = outside.SleepReason.NIGHT
		outside._sleep_outside()
	var falling: Node = standing[1]
	falling.fell_hits_remaining = 1
	falling.receive_hit()
	await _frames(4)
	await _trip("odds and ends")
	player = _player()
	player.hands.clear()
	player.held_seeds = 0
	var stone: Node2D = LargeStone.spawn(world, _free_spot(player.position + Vector2(30, 20)))
	await _frames(3)
	player.take_stone(stone)
	await _frames(3)
	var dragging: bool = player.dragger.is_dragging()
	var t1: Dictionary = await _trip("the player dragging a stone")
	player = _player()
	t1["sleep_ok"] = dragging and player.dragger.is_dragging()
	if player.dragger.is_dragging():
		player.drop_log()
	# a log on my rope: after the load it is still mine alone
	var loose: Node = Logistics.spawn_loose_log(world, _free_spot(player.position + Vector2(40, -20), Vector2(50, 24)))
	await _frames(3)
	var asked_log: bool = player.start_take_log(loose)
	var hauling: bool = await _play(30.0, 2.0, func() -> bool: return _player().dragger.is_dragging())
	var t2: Dictionary = await _trip("the player dragging a log")
	player = _player()
	var log_tree: Node = player.drag_tree
	t2["sleep_ok"] = asked_log and hauling and player.dragger.is_dragging() and log_tree != null and log_tree.logs_ready == 0 and log_tree.log_claimed_by == player
	print("LOG on the rope %s; after the load: dragging %s, ready %s, claimed by me %s" % [hauling, player.dragger.is_dragging(), log_tree.logs_ready if log_tree != null else -1, log_tree != null and log_tree.log_claimed_by == player])
	if player.dragger.is_dragging():
		player.drop_log()
	var pit: Node = tree.get_first_node_in_group("pit_saws")
	if pit == null:
		pit = (load("res://scenes/PitSaw.tscn") as PackedScene).instantiate()
		pit.starts_built = true
		pit.position = _free_spot(player.position + Vector2(60, -30), Vector2(60, 40))
		world.add_child(pit)
		await _frames(3)
	pit.accept_log()
	_clock().set_time(_clock().day, 0.2)
	for c in _colony().colonists:
		c.rest.value = 100.0
		c.hunger.value = 100.0
		c.fear.calm()
		c.order_ai.release_all(true)
		c._stand_still()
	player.rest.value = 100.0
	player.position = pit.player_spot_world() + Vector2(0, -4)
	await _close_panels()
	var asked: String = pit.request_saw(player)
	var sawing: bool = await _play(30.0, 2.0, func() -> bool: return pit.state == pit.State.SAWING)
	await _play(1.5)
	var left: float = pit.timer
	var t: Dictionary = await _trip("the pit saw running")
	pit = tree.get_first_node_in_group("pit_saws")
	t["sleep_ok"] = sawing and pit.state == pit.State.LOADED and pit.has_progress and absf(pit.timer - left) < 0.3 and _player().state == _player().State.FREE and _player().visible
	print("SAW pit state %d, player state %d, helpers %d, paused %s" % [pit.state, _player().state, pit.helpers.size(), tree.paused])
	print("SAW asked '%s', sawing %s, timer %.2f -> after the load: loaded %s, progress kept %s (%.2f), the player free %s" % [asked, sawing, left, pit.state == pit.State.LOADED, pit.has_progress, pit.timer, _player().state == _player().State.FREE])
	await _play(6.0, 2.0)

func _say_trips() -> void:
	var labels: Array = trips.map(func(t) -> String: return t["label"])
	var bad: Array = trips.filter(func(t) -> bool: return not t["same"])
	var needed: Array = ["the start", "after building a house", "mid-job with 5 colonists", "inside the mine", "sailing", "anchored", "rowing the loaded boat", "just landed", "with a letter open"]
	var missing: Array = needed.filter(func(l) -> bool: return not labels.has(l))
	_say("1", bad.is_empty() and missing.is_empty(), "(1) save, load, save gives the same state file in %d of %d places (%s); not reached: %s; differing: %s" % [trips.size() - bad.size(), trips.size(), ", ".join(labels), str(missing), str(bad.map(func(t) -> String: return "%s %s" % [t["label"], str(t["diff"])]))])
	var most: Dictionary = {}
	for t in trips:
		for k in t.get("counts", {}):
			most[k] = maxi(int(most.get(k, 0)), int(t["counts"][k]))
	var shown: PackedStringArray = []
	for k in ["trees", "large_stones", "ground_items", "buildings", "blueprints", "dug cells", "marks"]:
		shown.append("%s up to %d" % [k, most.get(k, 0)])
	var wrong_counts: Array = trips.filter(func(t) -> bool: return not t["counts_same"])
	_say("2", wrong_counts.is_empty(), "(2) after the load the counts are the same in %d of %d places (%s) %s" % [trips.size() - wrong_counts.size(), trips.size(), ", ".join(shown), str(wrong_counts.map(func(t) -> String: return "%s %s" % [t["label"], str(t.get("counts_diff", []))]))])
	var wrong_contents: Array = trips.filter(func(t) -> bool: return not t["contents_same"])
	var things: int = trips.reduce(func(n: int, t) -> int: return maxi(n, int(t.get("contents_n", 0))), 0)
	_say("3", wrong_contents.is_empty() and things > 10, "(3) crates, toolboxes, storages, forges, buildings, tools and their durability kept (up to %d things compared) %s" % [things, str(wrong_contents.map(func(t) -> String: return "%s %s" % [t["label"], str(t.get("contents_diff", []))]))])
	var wrong_people: Array = trips.filter(func(t) -> bool: return not t["people_same"])
	var folk: int = trips.reduce(func(n: int, t) -> int: return maxi(n, int(t.get("people_n", 0))), 0)
	_say("4", wrong_people.is_empty() and folk >= 5, "(4) names, looks, backgrounds, roles, needs, held things, places and fear of up to %d colonists kept %s" % [folk, str(wrong_people.map(func(t) -> String: return "%s %s" % [t["label"], str(t.get("people_diff", []))]))])
	var r: Dictionary = resume_result
	_say("5", not r.is_empty() and r["wanted"] >= 3 and r["idle"].is_empty() and r["twice"].is_empty() and r["stray"].is_empty(), "(5) after the load %d colonists had work: still idle after 10 s %s; claimed twice %s; claims without a job %s" % [r.get("wanted", 0), str(r.get("idle", [])), str(r.get("twice", [])), str(r.get("stray", []))])
	var inconsistent: Array = trips.filter(func(t) -> bool: return int(t.get("index", 1)) != 0 or int(t.get("grid", 1)) != 0 or not t.get("problems", []).is_empty())
	_say("6", inconsistent.is_empty(), "(6) the spatial index and the navigation grid match a fresh look after every one of %d loads %s" % [trips.size(), str(inconsistent.map(func(t) -> String: return "%s %s" % [t["label"], str(t.get("problems", []))]))])
	var sleep_bad: Array = trips.filter(func(t) -> bool: return t.has("sleep_ok") and not t["sleep_ok"])
	_say("8", bool(letter_result.get("ok", false)) and sleep_bad.is_empty(), "(8) the clock, ship schedule, letters and unlocks kept: %s; also resumed as they should be: sleep, the opening, the pier with its ship, the rowboat due, a dragged stone and log, the running saw %s %s" % [letter_result.get("text", "not run"), sleep_bad.is_empty(), str(sleep_bad.map(func(t) -> String: return t["label"]))])
	var worst_capture: float = 0.0
	var worst_write: float = 0.0
	var worst_load: float = 0.0
	var most_bytes: int = 0
	for t in trips:
		worst_capture = maxf(worst_capture, float(t["capture_ms"]))
		worst_write = maxf(worst_write, float(t["write_ms"]))
		worst_load = maxf(worst_load, float(t["load_ms"]))
		most_bytes = maxi(most_bytes, int(t["bytes"]))
	print("SAVE TIMES (1x map, %d saves): capture (main thread) up to %.1f ms, writing (thread) up to %.1f ms, load up to %.0f ms, state file up to %.1f KB" % [trips.size(), worst_capture, worst_write, worst_load, most_bytes / 1024.0])

# --- (9) damaged and newer files -------------------------------------------------------------------------------------------

func _write(path: String, text: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _item9() -> void:
	await _frames(5)
	var made: Dictionary = SaveSystem.save(world, "slot3", "Good one", true)
	var again: Dictionary = SaveSystem.save(world, "slot3", "Good two", true)
	var dir: String = SaveFiles.slot_dir("slot3")
	var head: String = FileAccess.get_file_as_string(dir + "/header.json")
	var state: String = FileAccess.get_file_as_string(dir + "/state.json")
	var cases: Array = []
	var before: Node = SaveSystem.current_world(tree)
	var try_one := func(label: String, header_text: String, state_text: String, needle: String) -> void:
		_write(dir + "/header.json", header_text)
		_write(dir + "/state.json", state_text)
		var d: Dictionary = SaveFiles.describe("slot3")
		var why: String = SaveSystem.load_slot(tree, "slot3")
		cases.append({"label": label, "ok": not bool(d["ok"]) and why.contains(needle) and bool(d["backup"]), "why": why})
	try_one.call("cut state file", head, state.left(state.length() / 2), "damaged")
	try_one.call("edited state file", head, state.replace("\"day\"", "\"dag\""), "damaged")
	try_one.call("garbage header", "{{{ not json", state, "damaged")
	try_one.call("empty files", "", "", "damaged")
	var newer: Dictionary = JSON.parse_string(head)
	newer["save_version"] = 99
	try_one.call("newer version", JSON.stringify(newer), state, "newer version")
	var hollow: String = "{\"save_version\": 1}"
	var hollow_head: Dictionary = JSON.parse_string(head)
	hollow_head["state_md5"] = hollow.md5_text()
	try_one.call("parts missing", JSON.stringify(hollow_head), hollow, "damaged")
	DirAccess.remove_absolute(dir + "/state.json")
	var gone: String = SaveSystem.load_slot(tree, "slot3")
	cases.append({"label": "state file missing", "ok": gone.contains("damaged"), "why": gone})
	var untouched: bool = SaveSystem.current_world(tree) == before and not SaveSystem.loading
	var older: Dictionary = SaveFiles.read("slot3", true)
	# a broken save is replaced without losing the good copy kept before it
	var repaired: Dictionary = SaveSystem.save(world, "slot3", "Good three", true)
	var kept: bool = bool(SaveFiles.read("slot3", true)["ok"]) and bool(SaveFiles.read("slot3")["ok"])
	var bad: Array = cases.filter(func(c) -> bool: return not c["ok"])
	_say("9", bool(made["ok"]) and bool(again["ok"]) and bad.is_empty() and untouched and bool(older["ok"]) and bool(repaired["ok"]) and kept,
		"(9) %d damaged or newer files gave a message and no crash (e.g. '%s'), the running game untouched %s, the earlier copy readable %s and kept when saving again %s %s" % [cases.size() - bad.size(), String(cases[4]["why"]), untouched, older["ok"], kept, str(bad)])

# --- (10) the autosave --------------------------------------------------------------------------------------------------------

func _item10() -> void:
	await _close_panels()
	SaveFiles.delete(SaveFiles.AUTO_SLOT)
	var system: Node = world.get_node("SaveSystem")
	var clock: Node = _clock()
	await _frames(10)
	clock.set_time(clock.day, 0.995)
	var day: int = clock.day
	var frames: Array[float] = []
	var last: int = Time.get_ticks_usec()
	var saved_at: int = -1
	var count: int = SaveSystem.saves_made
	for i in 600:
		await tree.process_frame
		var now: int = Time.get_ticks_usec()
		frames.append(float(now - last) / 1000.0)
		last = now
		if SaveSystem.saves_made > count and saved_at < 0:
			saved_at = i
		if saved_at >= 0 and i > saved_at + 40:
			break
	SaveSystem.finish_writing()
	var d: Dictionary = SaveFiles.describe(SaveFiles.AUTO_SLOT)
	var sorted: Array[float] = frames.duplicate()
	sorted.sort()
	var median: float = sorted[sorted.size() / 2]
	var around: float = 0.0
	if saved_at >= 0:
		for i in range(maxi(0, saved_at - 1), mini(frames.size(), saved_at + 6)):
			around = maxf(around, frames[i])
	var toast: Rect2 = system.toast_rect()
	var screen: Vector2 = Ui.screen_size()
	var corner: bool = toast.size != Vector2.ZERO and toast.end.x <= screen.x and toast.end.y <= screen.y and toast.get_area() < screen.x * screen.y * 0.04
	_say("10", clock.day == day + 1 and saved_at >= 0 and bool(d["ok"]) and not tree.paused and float(SaveSystem.last_save.get("capture_ms", 999.0)) < 100.0 and around < maxf(100.0, median * 3.0) and corner,
		"(10) a new day autosaved %s: capture %.1f ms on the main thread, writing %.1f ms on a thread; worst frame round the save %.1f ms (median %.1f ms); 'Game saved' small in the corner %s, not paused %s" % [d["ok"], SaveSystem.last_save.get("capture_ms", -1.0), SaveSystem.last_save.get("write_ms", -1.0), around, median, corner, not tree.paused])

# --- (U) the menus in the real game ------------------------------------------------------------------------------------------

func _press(button: Button) -> void:
	button.pressed.emit()
	await _frames(2)

func _escape() -> void:
	Ui._esc_frame = -1
	Ui.escape_pressed()
	await _frames(2)

func _wait_loaded() -> void:
	for i in 600:
		await tree.process_frame
		if not SaveSystem.loading:
			break
	await _frames(5)

# The game as it starts (main.tscn: the Shell, the voyage), with saves already there: Continue, Load, Esc and a click outside, overwrite and delete, the panel in small and large windows, and
# a save made at sea that goes on to a landing.
func _screens() -> void:
	var notes: Array = []
	var good := func(label: String, ok: bool) -> void:
		if not ok:
			notes.append(label)
	if world != null and is_instance_valid(world):
		world.queue_free()
	await _frames(3)
	WorldSaver.reset_globals()
	Ui.hold_pause = false
	Ui.update_pause()
	var shell: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await _frames(20)
	var start: Node = shell.get_node_or_null("ContinuePanel")
	good.call("no Continue on the start screen", start != null and start.box.visible and start.continue_button.text.begins_with("Continue:"))
	# the newest save is the one Continue loads
	var newest: String = SaveFiles.newest()
	var newest_day: int = int(SaveFiles.describe(newest)["header"].get("day", -1))
	if start != null:
		await _press(start.continue_button)
		await _wait_loaded()
	var loaded: Node = shell.world
	good.call("Continue did not load the newest save", loaded != null and bool(SaveSystem.last_load.get("ok", false)) and loaded.get_node_or_null("GameClock") != null and loaded.get_node("GameClock").day == newest_day)
	good.call("more than one world after Continue", tree.get_nodes_in_group("world_root").size() == 1 and shell.get_node_or_null("ContinuePanel") == null)
	# the pause menu, the save panel, Esc one step at a time
	await _escape()
	var menu: Node = Ui.pause_menu
	good.call("Esc did not pause", menu.paused and not menu.saves_open())
	await _press(menu.save_button)
	good.call("Save game did not open the panel", menu.saves_open() and menu.saves.mode == "save")
	var panel: SavePanel = menu.saves
	SaveFiles.delete("slot3")
	panel.refresh()
	panel.set_name_text("By the shore")
	await _press(panel.buttons["slot3"]["save"])
	good.call("Save here did not save", bool(SaveFiles.describe("slot3")["ok"]) and SaveFiles.describe("slot3")["header"]["name"] == "By the shore")
	panel.set_name_text("By the shore again")
	await _press(panel.buttons["slot3"]["save"])
	good.call("no question before overwriting", panel.buttons["slot3"].has("yes") and SaveFiles.describe("slot3")["header"]["name"] == "By the shore")
	await _press(panel.buttons["slot3"]["no"])
	good.call("Cancel overwrote", SaveFiles.describe("slot3")["header"]["name"] == "By the shore")
	await _press(panel.buttons["slot3"]["save"])
	await _press(panel.buttons["slot3"]["yes"])
	good.call("overwriting did not", SaveFiles.describe("slot3")["header"]["name"] == "By the shore again")
	# the panel fits in every window
	var sizes: Array = [Vector2i(480, 270), Vector2i(640, 360), Vector2i(800, 600), Vector2i(960, 540), Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(700, 1000)]
	var fits: Array = []
	var window_before: Vector2i = tree.root.size
	for mode in ["save", "load"]:
		menu.open_saves(mode)
		for size in sizes:
			tree.root.size = size
			await _frames(8)
			var screen: Vector2 = Ui.screen_size()
			var r: Rect2 = menu.saves.get_global_rect()
			var inside: bool = r.position.x >= -1.0 and r.position.y >= -1.0 and r.end.x <= screen.x + 1.0 and r.end.y <= screen.y + 1.0
			if not inside:
				fits.append("%s at %s: %s in %s" % [mode, size, r, screen])
	tree.root.size = window_before
	await _frames(5)
	good.call("the panel does not fit: %s" % str(fits), fits.is_empty())
	await _escape()
	good.call("Esc did not go back to the pause menu", menu.paused and not menu.saves_open())
	await _press(menu.load_button)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(3, 3)
	click.global_position = click.position
	tree.root.push_input(click, true)
	await _frames(3)
	good.call("a click outside did not close the panel", menu.paused and not menu.saves_open())
	await _press(menu.load_button)
	await _press(menu.saves.buttons["slot3"]["delete"])
	good.call("no question before deleting", bool(SaveFiles.describe("slot3")["exists"]) and menu.saves.buttons["slot3"].has("yes"))
	await _press(menu.saves.buttons["slot3"]["yes"])
	good.call("Delete did not delete", not bool(SaveFiles.describe("slot3")["exists"]))
	await _press(menu.saves.buttons["slot1"]["load"])
	await _wait_loaded()
	good.call("Load from the menu did not load", bool(SaveSystem.last_load.get("ok", false)) and not menu.paused and not tree.paused and shell.world != loaded and tree.get_nodes_in_group("world_root").size() == 1)
	await _escape()
	await _escape()
	good.call("Esc, Esc did not resume", not menu.paused and not tree.paused)
	# a save made at sea, loaded, and the voyage goes on to a landing
	shell.world.queue_free()
	shell.world = null
	await _frames(3)
	WorldSaver.reset_globals()
	shell._start_intro()
	await _frames(20)
	var voyage: Node = shell.world.get_node("Voyage")
	var site: Dictionary = voyage.sites[0]
	for far in [6.0, 7.0, 5.0, 8.0, 4.0]:
		voyage.ship.place((site["point"] as Vector2) + Vector2(site["sea"]) * far * 32.0)
		if bool(voyage.anchor_check()["ok"]) and voyage.ship.is_clear(voyage.ship.pos):
			break
	voyage.drop_anchor()
	var at_sea: Dictionary = SaveSystem.save(shell.world, "slot2", "At anchor", true)
	var why: String = SaveSystem.load_slot(tree, "slot2")
	await _wait_loaded()
	voyage = shell.world.get_node_or_null("Voyage")
	good.call("the save at sea did not load", bool(at_sea["ok"]) and why == "" and voyage != null and voyage.mode == Voyage.Mode.ABOARD and shell.world.intro_preview)
	if voyage != null:
		voyage.board_rowboat()
		# (the boat is put against a beach: the first place of any landing site where he can get off)
		var beached: bool = false
		for s2 in voyage.sites:
			for reach in [18.0, 22.0, 26.0, 30.0, 36.0]:
				voyage.boat.place((s2["point"] as Vector2) + Vector2(s2["sea"]) * reach)
				if bool(voyage.shore_check()["ok"]):
					beached = true
					break
			if beached:
				break
		await _frames(3)
		var off: bool = voyage.get_off()
		for i in 400:
			await tree.process_frame
			if not shell._switching and shell.world != null and not shell.world.intro_preview:
				break
		await _frames(30)
		good.call("the voyage did not go on to a landing after the load (%s)" % voyage_text(off, shell), off and shell.world != null and not shell.world.intro_preview and shell.world.get_node_or_null("Colony") != null and shell.world.get_node("Colony").colonists.size() == 1)
		var landed_save: Dictionary = SaveSystem.save(shell.world, "slot2", "Ashore", true)
		var again: String = SaveSystem.load_slot(tree, "slot2")
		await _wait_loaded()
		good.call("the landed game did not load again", bool(landed_save["ok"]) and again == "" and bool(SaveSystem.last_load.get("ok", false)))
	_say("U", notes.is_empty(), "(menus) in the real game: Continue loads the newest save, Save / overwrite / delete ask and act, Esc closes the top panel, a click outside closes it, the panel fits %d window sizes, a save at sea goes on to a landing %s" % [sizes.size(), str(notes)])
	SaveSystem.finish_writing()
	shell.queue_free()
	await _frames(5)

func voyage_text(off: bool, shell: Node) -> String:
	return "got off %s, preview %s" % [off, shell.world.intro_preview if shell.world != null else "-"]

# --- (11) nothing left behind ----------------------------------------------------------------------------------------------

func _item11() -> void:
	await _frames(10)
	SaveSystem.save(world, "slot1", "leak test", true)
	var counts: Array = []
	var orphans: Array = []
	var ui_counts: Array = []
	for i in 3:
		var read: Dictionary = SaveFiles.read("slot1")
		var r: Dictionary = await SaveSystem.replace_world(tree, world, host, read["state"], true)
		world = r["world"]
		await _frames(20)
		counts.append(tree.get_node_count())
		orphans.append(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)))
		ui_counts.append(Ui.find_children("*", "", true, false).size())
		Ui.hold_pause = false
		Ui.update_pause()
	var worlds: int = tree.get_nodes_in_group("world_root").size()
	_say("11", counts[1] == counts[0] and counts[2] == counts[1] and orphans[2] <= orphans[0] and ui_counts[2] == ui_counts[0] and worlds == 1,
		"(11) loading again and again leaves nothing behind: nodes %s, interface nodes %s, orphan nodes %s, worlds %d" % [str(counts), str(ui_counts), str(orphans), worlds])
