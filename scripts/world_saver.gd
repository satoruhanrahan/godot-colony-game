class_name WorldSaver
extends RefCounted

# THE WORLD AS DATA, AND BACK. capture(world) reads the whole primary state of a running world into plain dictionaries; restore(world, state) puts it into a world that was just made again from the same
# seed with GameStart.restore_state set (so that nothing of a new game is placed in it). Capture reads only: it never changes the game (it only numbers the things it sees).
#
# THE WORLD IS SAVED AS ITS SEED PLUS WHAT CHANGED. What the seed makes (trees, boulders, rocky mounds, clay deposits, the fixed start's mine) is marked when it is made (mark_generated) and saved only
# when it has changed or gone. Everything else is saved whole. Both are grouped in CHUNKS of 16 x 16 cells; every entry has a stable id ("g:..." from the seed, "o:N" for the rest, "c:N" colonists) and a
# settlement_id (0 for now).
#
# ONLY PRIMARY STATE IS SAVED. The spatial index, the navigation grids, the lights, the ocean distance, paths, jobs, claims, reservations, rooms' drawn stock, the gangplank and the panels are rebuilt.
# What somebody was in the middle of is written in its RELEASED form (a colonist walking to bed is a colonist standing; a saw that was running holds its log, sawn that far): that is what loading gives,
# and so saving again gives the same file.
#
# A NEW FEATURE WITH STATE MUST BE ADDED HERE: a new kind of world object goes in KINDS with a case in object_state() and in _apply_state(); a new field of a thing already listed goes into both; the
# round-trip check (world 57, scripts/save_check.gd) must still print OK.

const CHUNK_PX: float = 512.0   # 16 x 16 cells of 32 px
const WaterMap = preload("res://scripts/water_map.gd")
const Items = preload("res://scripts/items.gd")
const ItemLedgerLib = preload("res://scripts/item_ledger.gd")
const Logistics = preload("res://scripts/logistics.gd")
# (compiled together with this script, when the game starts: compiled at the first save instead, they held it up for a quarter of a second)
const WorkJobs = preload("res://scripts/work_jobs.gd")
const FarmJobs = preload("res://scripts/farm_jobs.gd")
const CookJobs = preload("res://scripts/cook_jobs.gd")
const SmithJobs = preload("res://scripts/smith_jobs.gd")
const MineJobs = preload("res://scripts/mine_jobs.gd")

# Script file (without its folder and ".gd") -> kind.
const KINDS: Dictionary = {
	"tree": "tree", "boulder": "boulder", "rocky_mound": "mound", "clay_deposit": "clay", "mine_entrance": "mine_entrance",
	"berry_bush": "bush", "grass_patch": "grass", "rubble": "rubble", "ground_item": "item", "tool_item": "tool", "saw_blade": "blade", "basket_item": "basket", "dough_board": "board",
	"plank_pile": "pile", "bundle_pile": "bundle", "bed": "bed", "large_stone": "stone",
	"building": "building", "storage": "storage", "sawmill": "sawmill", "pit_saw": "pit_saw", "crate": "crate", "toolbox": "toolbox", "forge": "forge", "charcoal_burn": "burn", "bloomery": "bloomery",
	"campfire": "campfire", "grinding_stone": "grinding_stone", "table": "table", "torch": "torch",
}
# The groups whose members must all be among the kinds above (the self-check looks for strays).
const WORLD_GROUPS: Array[String] = ["trees", "boulders", "rocky_mounds", "clay_deposits", "clay_pits", "mine_entrances", "berry_bushes", "grass_patches", "rubble", "ground_items", "hammers", "shovels", "axes", "saw_blades",
	"baskets", "dough_boards", "plank_piles", "bundle_piles", "beds", "large_stones", "buildings", "storages", "sawmills", "pit_saws", "crates", "toolboxes", "forges", "fire_works", "campfires", "grinding_stones", "tables", "torches"]

static func kind_of(node: Node) -> String:
	var script: Script = node.get_script()
	if script == null:
		return ""
	return String(KINDS.get(script.resource_path.get_file().get_basename(), ""))

# GameStart: this node is what the seed makes. Its id says its kind and where the seed puts it (`at`, for a node that takes its place only when it is readied).
static func mark_generated(world: Node, node: Node2D, kind: String, at: Vector2 = Vector2.INF) -> void:
	var place: Vector2 = node.position if at == Vector2.INF else at
	var id: String = "g:%s:%d,%d" % [kind, roundi(place.x), roundi(place.y)]
	node.set_meta(&"save_gen", id)
	var ids: Dictionary = world.get_meta(&"save_gen_ids", {})
	if ids.has(id):
		push_error("WorldSaver: two things made by the seed share the id %s" % id)
	ids[id] = true
	world.set_meta(&"save_gen_ids", ids)

# A solid thing written into the world's scene itself (not an instance of its own scene: the old start's Storage and Sawmill) cannot be made again from a script, so it is kept and its state saved
# with it ("s:<name>"); one that is gone from the save is taken out.
static func mark_scene_things(world: Node) -> void:
	var ids: Dictionary = world.get_meta(&"save_gen_ids", {})
	for node in world.get_children():
		if kind_of(node) != "" and node.scene_file_path == "" and not node.has_meta(&"save_gen") and node.get_child_count() > 0:
			var id: String = "s:%s" % node.name
			node.set_meta(&"save_gen", id)
			ids[id] = true
	world.set_meta(&"save_gen_ids", ids)

# --- The things of the world -----------------------------------------------------------------------------------------------

# Every saveable thing, in the order of the scene tree (things lying on a table after the table).
static func objects(world: Node) -> Array:
	var out: Array = []
	for child in world.get_children():
		if child.is_queued_for_deletion() or kind_of(child) == "":
			continue
		out.append(child)
		if kind_of(child) == "table":
			for item in child.get_children():
				if not item.is_queued_for_deletion() and kind_of(item) != "":
					out.append(item)
	return out

static func colonists_of(world: Node) -> Array:
	var colony: Node = world.get_node_or_null("Colony")
	var out: Array = []
	if colony != null:
		for c in colony.colonists:
			if is_instance_valid(c) and not c.is_queued_for_deletion():
				out.append(c)
	for body in world.get_tree().get_nodes_in_group("bodies"):
		if body.get_parent() == world and not body.is_queued_for_deletion() and body is Colonist and not out.has(body):
			out.append(body)
	return out

static func _next_id(world: Node) -> int:
	var n: int = int(world.get_meta(&"save_next_id", 1))
	world.set_meta(&"save_next_id", n + 1)
	return n

static func _number(world: Node, node: Node, prefix: String) -> void:
	if not node.has_meta(&"save_gen") and not node.has_meta(&"save_id"):
		node.set_meta(&"save_id", "%s:%d" % [prefix, _next_id(world)])

# The id of a node that is saved ("" for anything else, a freed one included).
static func ref(node) -> String:
	if node == null or not is_instance_valid(node) or not (node is Node) or node.is_queued_for_deletion():
		return ""
	if node.is_in_group("player"):
		return "player"
	if node is MineInterior:
		return "mine"
	if node.has_meta(&"save_gen"):
		return String(node.get_meta(&"save_gen"))
	return String(node.get_meta(&"save_id", ""))

static func _refs(list: Array) -> Array:
	var out: Array = []
	for n in list:
		var id: String = ref(n)
		if id != "":
			out.append(id)
	return out

static func _room_ref(room) -> String:
	if room == null or not is_instance_valid(room):
		return ""
	if room is MineInterior:
		return "mine"
	return ref(room.building)

# --- Capture ---------------------------------------------------------------------------------------------------------------

# The whole state of `world`. With `rounded` false the values are as the game holds them, in containers of their own: SaveFiles.plain makes the file's form of it, on any thread.
static func capture(world: Node, rounded: bool = true) -> Dictionary:
	var things: Array = objects(world)
	for n in things:
		_number(world, n, "o")
	var people: Array = colonists_of(world)
	for c in people:
		_number(world, c, "c")
	var chunks: Dictionary = {}
	var chunk := func(at: Vector2) -> Dictionary:
		var key: String = "%d,%d" % [floori(at.x / CHUNK_PX), floori(at.y / CHUNK_PX)]
		if not chunks.has(key):
			chunks[key] = {"removed": [], "changed": [], "added": []}
		return chunks[key]
	var seen: Dictionary = {}
	for n in things:
		var entry: Dictionary = object_state(world, n)
		var at: Vector2 = (n as Node2D).global_position
		if n.has_meta(&"save_gen"):
			seen[String(n.get_meta(&"save_gen"))] = true
			if not _is_default(n, entry):
				chunk.call(at)["changed"].append(entry)
		else:
			chunk.call(at)["added"].append(entry)
	for id in world.get_meta(&"save_gen_ids", {}):
		if not seen.has(id):
			var at := Vector2.ZERO
			if String(id).begins_with("g:"):
				var parts: PackedStringArray = String(id).get_slice(":", 2).split(",")
				at = Vector2(float(parts[0]), float(parts[1]))
			chunk.call(at)["removed"].append(id)
	for key in chunks:
		(chunks[key]["removed"] as Array).sort()
		for list in ["changed", "added"]:
			(chunks[key][list] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _before(a["id"], b["id"]))
	var state: Dictionary = {
		"save_version": SaveFiles.SAVE_VERSION,
		"settlements": [{"id": 0}],
		"world": _world_state(world),
		"chunks": chunks,
		"colonists": people.map(func(c) -> Dictionary: return _colonist_state(world, c)),
		"player": _player_state(world),
		"colony": _colony_state(world),
		"ship": _ship_state(world),
		"voyage": _voyage_state(world),
		"mine": _mine_state(world),
		"clock": _clock_state(world),
		"farm": _farm_state(world),
		"unlocks": _unlock_state(world),
		"ui": _ui_state(world),
		"counters": _counters(),
	}
	state["next_id"] = int(world.get_meta(&"save_next_id", 1))
	return SaveFiles.plain(state) if rounded else state.duplicate(true)

static func _before(a: String, b: String) -> bool:
	if a.length() != b.length() and a.begins_with("o:") and b.begins_with("o:"):
		return a.length() < b.length()
	return a < b

static func _world_state(world: Node) -> Dictionary:
	return {
		"seed": world.island_seed, "preview": world.intro_preview, "opening_mode": world.opening_mode,
		"size": {"cols": WaterMap.cols, "rows": WaterMap.rows, "origin": WaterMap.origin},
		"landing_site": SaveFiles.tag(world.landing_site), "vessel_state": SaveFiles.tag(world.vessel_state), "tree_points": SaveFiles.tag(world.tree_points_override), "scatter": _scatter(world),
		"toolbox": ref(world.toolbox), "start_crate": ref(world.start_crate), "first_pit_built": world.get("_first_pit_built"),
		"rooms_made": load("res://scripts/building_interior.gd")._made,
	}

# A name worth keeping: not one Godot made up, nor one this saver made up.
static func _name_of(node: Node) -> String:
	var text: String = String(node.name)
	return "" if text.begins_with("@") or text.begins_with("_r") else text

static func object_state(world: Node, n: Node) -> Dictionary:
	var kind: String = kind_of(n)
	var d: Dictionary = {"id": ref(n), "settlement_id": 0, "kind": kind, "pos": (n as Node2D).position}
	if not n.has_meta(&"save_gen"):
		d["scene"] = n.scene_file_path
		d["script"] = (n.get_script() as Script).resource_path
		d["name"] = _name_of(n)
		if n.get_parent() != world:
			d["parent"] = ref(n.get_parent())
	if (n as Node2D).rotation != 0.0:
		d["rot"] = (n as Node2D).rotation
	var type = n.get("building_type")
	if type != null:
		d["type"] = type.resource_path
	if n.has_meta(&"dismantle_progress"):
		d["dismantle"] = n.get_meta(&"dismantle_progress")
	if n.has_meta(&"set_down_by"):
		var who: String = ref(n.get_meta(&"set_down_by"))
		if who != "":
			d["set_down_by"] = who
	if "interior" in n and n.interior != null and is_instance_valid(n.interior) and not (n.interior is MineInterior):
		d["room"] = n.interior.position
	match kind:
		"tree":
			d.merge({"state": n.state, "fell": n.fell_hits_remaining, "delimb": n.delimb_hits_remaining, "logs": n.logs_ready, "falling": n.falling, "fall_dir": n.fall_direction, "fall_elapsed": n.fall_elapsed,
				"fall_pose": n.fall_pose, "fading": n.fading, "fade_elapsed": n.fade_elapsed, "canopy": n.canopy.visible, "canopy_alpha": n.canopy.modulate.a, "trunk": _trunk_state(n)})
			# (somebody is on his way to this log: it is ready again, as when he gives it up)
			if n.log_claimed_by != null and (d["trunk"]["where"] == "tree" or d["trunk"]["where"] == "lying") and not _in_rope(n):
				d["logs"] = n.logs_ready + 1
		"boulder":
			var kept: float = n.kept_left
			if not n.job.is_empty() and float(n.job["left"]) < n.quarry_time - 0.05:
				kept = float(n.job["left"])
			d.merge({"charges": n.charges, "swings": n.colonist_swings, "kept": kept})
		"clay":
			var left: float = n.kept_left
			if not n.job.is_empty() and float(n.job["left"]) < n._dig_time() - 0.05:
				left = float(n.job["left"])
			d.merge({"cell": n.cell, "left": n.clay_left, "total": n.clay_total, "pit": n.is_pit, "kept": left})
		"mine_entrance":
			d.merge({"cols": n.mine_cols, "rows": n.mine_rows, "dig_time": n.dig_time, "seed": n.mine_seed})
		"bush":
			d.merge({"berries": n.berries, "regrow": n.regrow_left})
		"grass":
			d.merge({"tall": n.tall, "pulls": n.pull_progress, "regrow": n.regrow_left})
		"item":
			d.merge({"item": n.kind, "seeds": n.seeds, "scoops": n.scoops, "dur": n.durability})
			if n.has_meta(&"thresh_presses"):
				d["thresh"] = n.get_meta(&"thresh_presses")
		"tool":
			d.merge({"group": n.tool_group, "dur": n.durability})
		"blade":
			d["dur"] = n.durability
		"basket":
			d["berries"] = n.berries
		"board":
			d["board"] = n.get_state()
		"pile":
			d["count"] = n.count
		"bundle":
			d["ages"] = n.ages
		"bed":
			d.merge({"bed_kind": n.kind, "ages": n.ages, "progress": n.progress})
		"stone":
			d["in_yard"] = n.in_yard
		"building":
			d.merge({"state": n.state, "planks": n.planks_ready, "materials": n.materials_ready, "progress": n.build_progress, "digs": n.dig_count, "residents": _refs(n.residents), "pier_shore": n.pier_shore,
				"pier_dir": n.pier_dir, "pier_length": n.pier_length, "site_cell": n.site_cell, "no_room_said": n.no_room_said})
		"storage":
			d.merge({"logs": n.logs_stored, "planks": n.planks_stored})
		"sawmill":
			d.merge({"logs": n.logs_buffered, "planks": n.planks_ready, "state": n.state, "timer": n.timer})
		"pit_saw":
			var state: int = n.state
			if state == n.State.SAWING or state == n.State.WAITING_FOR_WORKERS:
				state = n.State.LOADED
			d.merge({"stage": n.stage, "state": state, "digs": n.dig_count, "planks": n.planks_delivered, "blades": n.blades_delivered, "blade_dur": n.blade_durability, "wear_left": n._wear_left,
				"progress": n.build_progress, "timer": n.timer, "has_progress": n.has_progress, "pending": n._pending_planks, "retry": n._retry_left})
		"crate":
			d.merge({"contents": n.save_state(), "outdoor": n.outdoor_stock, "accepts": n.accepted_items})
			if n.sprite != null and not n.sprite.centered and n._closed != null:
				d["art"] = n._closed.resource_path
		"toolbox":
			d["contents"] = n.save_state()
		"forge":
			var data: Dictionary = n.save_state()
			# (work that runs by itself goes on; work held by somebody's presses starts over, as when he lets go: nothing has been used yet)
			var job: Dictionary = {}
			if not n.job.is_empty() and n.job["type"] != &"repair" and not bool(n.job.get("hand", false)):
				job = n.job.duplicate()
				job.erase("who")
			data.erase("making")
			d.merge({"contents": data, "job": job})
		"burn", "bloomery":
			d["contents"] = n.save_state()
		"campfire":
			d.merge({"burn": n.burn_left, "lit": n.lit, "stone": n.stone, "heat": n.stone_heat, "food": n.food})
		"grinding_stone":
			d.merge({"sheaf": n.has_sheaf, "flour": n.flour_out})
		"torch":
			d["fuel"] = n.fuel
	return d

# The log of a tree: still on it, lying somewhere else, in somebody's rope (the colonist or the player says where it is), or used up.
static func _trunk_state(tree: Node) -> Dictionary:
	if tree.dropped_log != null and is_instance_valid(tree.dropped_log) and not tree.dropped_log.is_queued_for_deletion():
		return {"where": "lying", "pos": tree.dropped_log.position, "rot": tree.dropped_log.rotation}
	var own: Node = tree.get_node_or_null("Trunk")
	if own != null and not own.is_queued_for_deletion():
		return {"where": "tree", "pos": own.position, "rot": own.rotation}
	for who in tree.get_tree().get_nodes_in_group("player") + tree.get_tree().get_nodes_in_group("colonists"):
		var dragger = who.dragger if who.is_in_group("player") else who.order_ai.dragger
		if who.get("drag_tree") == tree or (not who.is_in_group("player") and who.order_ai.drag_tree == tree):
			if dragger.is_dragging():
				return {"where": "dragged"}
	return {"where": "gone"}

# Is this tree's log on somebody's rope? (It stays the tree's child while it is dragged.) Then it stays claimed: the one dragging it takes it up again.
static func _in_rope(tree: Node) -> bool:
	var trunk: Node = tree.log_node()
	if trunk == null:
		return false
	for who in tree.get_tree().get_nodes_in_group("player") + tree.get_tree().get_nodes_in_group("colonists"):
		var dragger = who.dragger if who.is_in_group("player") else who.order_ai.dragger
		if dragger != null and dragger.is_dragging() and dragger.log_node == trunk:
			return true
	return false

# Is a thing the seed made still as it made it?
static func _is_default(n: Node, d: Dictionary) -> bool:
	if ref(n).begins_with("s:"):
		return false
	if d.has("rot") or d.has("dismantle") or ref(n) != "g:%s:%d,%d" % [d["kind"], roundi(d["pos"].x), roundi(d["pos"].y)]:
		return false
	match String(d["kind"]):
		"tree":
			return n.state == n.State.STANDING and n.fell_hits_remaining == n.FELL_HITS and n.delimb_hits_remaining == n.DELIMB_HITS and n.logs_ready == 0 and not n.falling and not n.fading and d["trunk"]["where"] == "tree"
		"boulder":
			return n.charges == n.charges_total and n.colonist_swings == 0 and float(d["kept"]) < 0.0
		"clay":
			return not n.is_pit and n.clay_left == n.clay_total and float(d["kept"]) < 0.0
	return true

static func _mine_state(world: Node) -> Dictionary:
	for e in world.get_tree().get_nodes_in_group("mine_entrances"):
		if e.get_parent() != world or e.interior == null or not is_instance_valid(e.interior):
			continue
		var m: MineInterior = e.interior
		var cell_list := func(keys: Array) -> Array:
			var out: Array = keys.duplicate()
			out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
			return out.map(func(c: Vector2i) -> Array: return [c.x, c.y])
		var ore_list: Array = []
		for y in m.rows:
			for x in m.cols:
				if int(m.ore[y * m.cols + x]) > 0:
					ore_list.append([x, y, int(m.ore[y * m.cols + x])])
		var seen_list: Array = m.seen.keys().map(func(c: Vector2i) -> int: return c.y * m.cols + c.x)
		seen_list.sort()
		# (a cell being dug by the player keeps what was done, as when he lets go)
		var partial: Dictionary = m.partial.duplicate()
		if not m.job.is_empty() and float(m.job["left"]) < m.dig_time - 0.05:
			partial[m.job["cell"]] = float(m.job["left"])
		var partial_list: Array = []
		for c in cell_list.call(partial.keys()):
			partial_list.append([c[0], c[1], partial[Vector2i(c[0], c[1])]])
		return {"entrance": ref(e), "dug_total": m.dug_total, "map": {"seed": m.seed_value, "cols": m.cols, "rows": m.rows, "dug": cell_list.call(m.dug.keys()), "ore": ore_list, "seen": seen_list,
			"marks": cell_list.call(m.marks.keys()), "partial": partial_list, "reveal": m.reveal_all}}
	return {}

# --- Hands, needs, orders --------------------------------------------------------------------------------------------------

static func _hands_state(hands) -> Dictionary:
	if hands == null or hands.kind == &"":
		return {}
	return {"kind": hands.kind, "amount": hands.amount, "tool": hands.as_tool, "dur": hands.durability}

static func _restore_hands(hands, d: Dictionary) -> void:
	hands.clear()
	if not d.is_empty():
		hands.pick_up(Items.canonical(StringName(d["kind"])), int(d["amount"]), bool(d["tool"]), int(d["dur"]))

static func _drag_state(dragger, drag_tree) -> Dictionary:
	if not dragger.is_dragging():
		return {}
	var node: Node2D = dragger.log_node
	var d: Dictionary = {"heavy": dragger.heavy_kind(), "pos": node.position, "rot": node.rotation, "pickup_top": dragger.pickup_tied_top, "tied_top": dragger.log_tied_top, "away": dragger.pickup_away}
	if dragger.heavy_kind() == &"large_stone":
		d["stone"] = ref(node)
	else:
		d["tree"] = ref(drag_tree)
	return d

static func _needs_state(rest: Node, hunger: Node) -> Dictionary:
	return {"energy": rest.value, "sleeping": rest.sleeping, "sleep_rate": rest.sleep_rate, "food": hunger.value, "zero_for": hunger._zero_for, "starved": hunger.dead}

static func _restore_needs(rest: Node, hunger: Node, d: Dictionary) -> void:
	rest.value = float(d["energy"])
	rest.sleeping = bool(d["sleeping"])
	rest.sleep_rate = float(d["sleep_rate"])
	hunger.value = float(d["food"])
	hunger._zero_for = float(d["zero_for"])
	hunger.dead = bool(d["starved"])

static func _tasks_state(orders) -> Array:
	var out: Array = []
	for t in orders.tasks:
		var d: Dictionary = {"type": t["type"], "done": t.get("done", 0)}
		match t["type"]:
			&"chop":
				d["trees"] = _refs(t["trees"])
			&"saw":
				d["saw"] = ref(t.get("saw"))
			&"haul":
				d["zone"] = t["zone"]
			&"build":
				d["blueprints"] = _refs(t["blueprints"])
			&"quarry":
				d["boulders"] = _refs(t["boulders"])
		out.append(d)
	return out

static func _restore_tasks(orders, list: Array, ids: Dictionary) -> void:
	var found := func(refs: Array) -> Array:
		var out: Array = []
		for r in refs:
			if ids.has(r):
				out.append(ids[r])
		return out
	orders.tasks.clear()
	for d in list:
		var t: Dictionary = {"type": StringName(d["type"]), "done": int(d.get("done", 0))}
		match t["type"]:
			&"chop":
				t["trees"] = found.call(d.get("trees", []))
			&"saw":
				t["saw"] = ids.get(d.get("saw", ""))
			&"haul":
				t["zone"] = SaveFiles.rect(d.get("zone", []))
			&"build":
				t["blueprints"] = found.call(d.get("blueprints", []))
			&"quarry":
				t["boulders"] = found.call(d.get("boulders", []))
		orders.tasks.append(t)

# The marked things tell the designation manager when they leave or are finished, as they do from the moment they are marked.
static func _watch_marks(tree: SceneTree) -> void:
	var marks: Node = tree.get_first_node_in_group("designation_mode")
	if marks == null:
		return
	for who in marks._owners():
		for task in who.orders.tasks:
			var targets: Array = []
			targets.append_array(task.get("trees", []))
			targets.append_array(task.get("blueprints", []))
			targets.append_array(task.get("boulders", []))
			if task.get("saw") != null:
				targets.append(task["saw"])
			for node in targets:
				marks._watch(node)

# How many trees, bushes and grass patches the seed was asked for: the same numbers make the same world again, whatever the scene says by then.
static func _scatter(world: Node) -> Dictionary:
	var out: Dictionary = {"trees": world.trees_count_multiplier}
	var berries: Node = world.get_node_or_null("BerryField")
	var grass: Node = world.get_node_or_null("GrassField")
	if berries != null:
		out["bushes"] = berries.bush_count
	if grass != null:
		out["grass"] = grass.patch_count
	return out

# --- The job in hand, as a goal --------------------------------------------------------------------------------------------

# What he was doing, to take it up again: the sort of job, whose it is, and what it was about. Never a path.
static func job_goal(colonist) -> Dictionary:
	var ai: Node = colonist.order_ai
	var job = ai.work_job
	if job == null:
		return ai.resume_goal.duplicate()
	# (a job made again from a save remembers what it was made from)
	if job.has_meta(&"goal"):
		return (job.get_meta(&"goal") as Dictionary).duplicate()
	var W = WorkJobs
	var farm = FarmJobs
	var cook = CookJobs
	var smith = SmithJobs
	var mine = MineJobs
	var g: Dictionary = {}
	var sort: Script = job.get_script()
	if sort == W.ChopJob:
		g = {"job": "chop", "target": ref(job.tree_node), "deliver": job.deliver, "store": job.prefer_storage}
	elif sort == W.SawJob:
		g = {"job": "saw", "target": ref(job.pit)}
	elif sort == W.HaulPlankJob:
		g = {"job": "haul_plank", "target": ref(job.pile)}
	elif sort == W.HaulItemJob:
		g = {"job": "haul_item", "target": ref(job.item)}
	elif sort == W.BuildJob:
		g = {"job": "build", "target": ref(job.bp)}
	elif sort == W.StoneYardJob:
		g = {"job": "stone", "target": ref(job.stone)}
	elif sort == W.QuarryJob:
		g = {"job": "quarry", "target": ref(job.boulder)}
	elif sort == W.StrayToolJob:
		g = {"job": "stray", "target": ref(job.tool_node)}
	elif sort == mine.MineHaulJob:
		g = {"job": "mine_haul", "target": ref(job.item)}
	elif sort == farm.FarmJob:
		g = {"job": "farm"}
	elif sort == cook.CookJob:
		g = {"job": "cook"}
	elif sort == smith.RepairJob or sort == smith.SmeltJob or sort == smith.MakeJob:
		g = {"job": "smith", "target": ref(job.forge)}
	elif sort == mine.MineDigJob:
		g = {"job": "mine_dig"}
	else:
		# (carrying and putting a tool back come from what is in the hands)
		return {}
	g["role"] = job.role
	g["task"] = job.task.get("type", &"")
	return g

# The job of a saved goal, claimed, or null (the job board then picks as it always does).
static func resume_job(colonist, g: Dictionary) -> RefCounted:
	var W = WorkJobs
	var ids: Node = colonist.get_parent()
	var target: Node = null
	if String(g.get("target", "")) != "":
		for n in objects(ids):
			if ref(n) == g["target"]:
				target = n
				break
		if target == null:
			return null
	var role := StringName(g.get("role", ""))
	var task: Dictionary = {}
	var type := StringName(g.get("task", ""))
	if type != &"":
		task = colonist.orders.task_of(type)
		if task.is_empty() and colonist.colony != null:
			task = colonist.colony.anyone.orders.task_of(type)
		if task.is_empty():
			return null
	elif role != &"" and not colonist.orders.roles.has(role):
		return null
	var job: RefCounted = null
	match String(g["job"]):
		"chop":
			job = W.ChopJob.new()
			job.setup(colonist, task, role)
			job.init_tree(target, bool(g.get("deliver", true)), bool(g.get("store", false)))
		"saw":
			job = W.SawJob.new()
			job.setup(colonist, task, role)
			job.init_pit(target)
		"haul_plank":
			job = W.HaulPlankJob.new()
			job.setup(colonist, task, role)
			job.init_pile(target)
		"haul_item":
			job = W.HaulItemJob.new()
			job.setup(colonist, task, role)
			job.init_item(target)
		"build":
			job = W.BuildJob.new()
			job.setup(colonist, task, role)
			job.init_blueprint(target)
		"stone":
			job = W.StoneYardJob.new()
			job.setup(colonist, task, role)
			job.init_stone(target)
		"quarry":
			job = W.QuarryJob.new()
			job.setup(colonist, task, role)
			job.init_boulder(target)
		"stray":
			job = W.StrayToolJob.new()
			job.setup(colonist, task, role)
			job.init_tool(target)
		"mine_haul":
			job = MineJobs.MineHaulJob.new()
			job.setup(colonist, task, role)
			job.init_item(target)
		_:
			# (farm, cook, smith and mine work is chosen again by the role or the task it came from)
			if not task.is_empty():
				return W._task_job(colonist, task)
			return W._role_job(colonist, role) if role != &"" else null
	return job if job.claim(colonist) else null

# --- Colonists -------------------------------------------------------------------------------------------------------------

static func _colonist_state(world: Node, c: Node) -> Dictionary:
	var ai: Node = c.order_ai
	var state: String = "idle"
	var pos: Vector2 = c.position
	if c.dead:
		state = "dead"
	elif c.state == c.State.ON_BED and c.bed != null and is_instance_valid(c.bed):
		state = "on_bed"
	elif c.state == c.State.SLEEPING_OUTSIDE:
		state = "sleeping_outside"
	elif (c.state == c.State.INSIDE or c.state == c.State.ENTERING) and c.home != null and is_instance_valid(c.home):
		state = "inside"
	elif c.state == c.State.WALKING and c.arriving and not c.waypoints.is_empty():
		state = "arriving"
	if c.eat.inside() and c.eat.crate_building != null and is_instance_valid(c.eat.crate_building):
		pos = c.eat.crate_building.door_position()
	var pal: Dictionary = {}
	if c.palette != null:
		var h: Color = c.palette.hat_color
		var p: Color = c.palette.pants_color
		pal = {"name": c.palette.palette_name, "hat": [h.r, h.g, h.b, h.a], "pants": [p.r, p.g, p.b, p.a]}
	var f = c.fear
	var d: Dictionary = {
		"id": ref(c), "settlement_id": 0, "name": c.display_name, "friend": c.is_friend, "background": c.background, "palette": pal, "pos": pos, "flip": c.flip_h, "state": state,
		"sleep_reason": c.sleep_reason if state != "idle" and state != "arriving" else 0, "timer": c.timer, "time": c._time, "nap_seconds": c._nap_seconds, "nap_block": c._nap_block_until, "night_rested": c._night_rested,
		"nights_without_bed": c.nights_without_bed, "wants_leave": c.wants_leave, "leave_reason": c.leave_reason, "leave_ordered": c.leave_ordered, "hungry_seconds": c._hungry_clock_seconds,
		"home": ref(c.home), "bed": ref(c.bed) if state == "on_bed" else "", "needs": _needs_state(c.rest, c.hunger),
		"stance": c.orders.stance, "post": c.orders.post if c.orders.post != Vector2.INF else null, "roles": c.orders.roles, "tasks": _tasks_state(c.orders),
		"fear": {"active": f.active, "ends_at": f.ends_at, "calm_pending": f._calm_pending, "last_line": f.last_line, "lines_said": f.lines_said, "calm_said": f.calm_said},
		"hands": _hands_state(ai.hands), "pocket_torches": ai.pocket_torches, "drag": _drag_state(ai.dragger, ai.drag_tree), "room": _where(c) if state == "idle" else "",
		"sawn": ai.sawn, "sawn_total": ai.sawn_total, "job": job_goal(c) if not c.dead else {}, "dead_time": c._dead_time,
	}
	if state == "arriving":
		d["arrive_to"] = c.waypoints[c.waypoints.size() - 1]
	return d

# The room or the mine he stands in ("" outdoors).
static func _where(c: Node) -> String:
	if MineInterior.at_point(c.position) != null:
		return "mine"
	var room = c.order_ai.inside_room
	if room == null or not is_instance_valid(room):
		room = c.order_ai.room_here()
	return _room_ref(room)

static func _make_colonist(world: Node, d: Dictionary) -> Node:
	var colony: Node = world.get_node("Colony")
	var c: Node = colony.COLONIST_SCENE.instantiate()
	c.landing_position = colony.landing.global_position
	c.display_name = String(d["name"])
	c.is_friend = bool(d["friend"])
	c.background = StringName(d["background"])
	var pal := CharacterPalette.new()
	var p: Dictionary = d.get("palette", {})
	if not p.is_empty():
		pal.palette_name = String(p["name"])
		pal.hat_color = Color(float(p["hat"][0]), float(p["hat"][1]), float(p["hat"][2]), float(p["hat"][3]))
		pal.pants_color = Color(float(p["pants"][0]), float(p["pants"][1]), float(p["pants"][2]), float(p["pants"][3]))
	c.palette = pal
	c.position = SaveFiles.vec(d["pos"])
	c.set_meta(&"save_id", String(d["id"]))
	world.add_child(c)
	c.became_unhoused.connect(colony._on_colonist_unhoused)
	c.released.connect(colony._on_colonist_unhoused)
	return c

static func _apply_colonist(world: Node, c: Node, d: Dictionary, ids: Dictionary) -> void:
	var ai: Node = c.order_ai
	c.flip_h = bool(d["flip"])
	c.timer = float(d["timer"])
	c._time = float(d["time"])
	c._nap_seconds = float(d["nap_seconds"])
	c._nap_block_until = float(d["nap_block"])
	c._night_rested = bool(d["night_rested"])
	c.nights_without_bed = int(d["nights_without_bed"])
	c.wants_leave = bool(d["wants_leave"])
	c.leave_reason = String(d["leave_reason"])
	c.leave_ordered = bool(d["leave_ordered"])
	c._hungry_clock_seconds = float(d["hungry_seconds"])
	c.home = ids.get(d["home"])
	c.orders.stance = int(d["stance"])
	c.orders.post = SaveFiles.vec(d["post"]) if d.get("post") != null else Vector2.INF
	c.orders.roles.clear()
	for r in d["roles"]:
		c.orders.roles.append(StringName(r))
	_restore_tasks(c.orders, d["tasks"], ids)
	_restore_needs(c.rest, c.hunger, d["needs"])
	var f: Dictionary = d["fear"]
	c.fear.active = bool(f["active"])
	c.fear.ends_at = float(f["ends_at"])
	c.fear._calm_pending = float(f["calm_pending"])
	c.fear.last_line = String(f["last_line"])
	c.fear.lines_said = int(f["lines_said"])
	c.fear.calm_said = String(f["calm_said"])
	c.fear._say_in = randf_range(2.0, 8.0)
	_restore_hands(ai.hands, d["hands"])
	if not (d["hands"] as Dictionary).is_empty() and not ai.hands.as_tool:
		# (the picture of what he carries)
		var carried: StringName = ai.hands.kind
		var amount: int = ai.hands.amount
		ai.hands.clear()
		ai.set_carry(carried, amount)
		ai.hands.durability = int(d["hands"]["dur"])
	ai.pocket_torches = int(d["pocket_torches"])
	ai.sawn = int(d["sawn"])
	ai.sawn_total = int(d["sawn_total"])
	var state: String = d["state"]
	c.sleep_reason = int(d["sleep_reason"])
	match state:
		"on_bed":
			c.state = c.State.ON_BED
			c.bed = ids.get(d["bed"])
			if c.bed != null:
				c.bed.sleeper = c
				var room: Node2D = c.bed.interior_node()
				if room != null:
					c.set_body_visible(&"room", false)
				c._show_asleep(true)
			else:
				c.state = c.State.IDLE
		"sleeping_outside":
			c.state = c.State.SLEEPING_OUTSIDE
			c._show_asleep(false)
		"inside":
			c.state = c.State.INSIDE
			c.stop()
			c.set_body_visible(&"inside", false)
		"arriving":
			c.walk_off_ship(SaveFiles.vec(d["arrive_to"]))
		"dead":
			c.dead = true
			c._dead_time = float(d["dead_time"])
			c.state = c.State.IDLE
			c.stop()
			c.add_to_group("bodies")
			c.remove_from_group("colonists")
			c.remove_from_group("eaters")
		_:
			c.state = c.State.IDLE
			c.play("idle")
	if state != "dead":
		ai.resume_goal = (d.get("job", {}) as Dictionary).duplicate()

# After everything stands: where he is (a room, the mine) and what he drags.
static func _place_colonist(world: Node, c: Node, d: Dictionary, ids: Dictionary) -> void:
	var ai: Node = c.order_ai
	var where: String = d.get("room", "")
	if where != "":
		var room: Node2D = null
		if where == "mine":
			room = MineInterior.instance
		elif ids.has(where):
			room = ids[where].interior
		if room != null and is_instance_valid(room):
			ai.inside_room = room
			var seen: bool = room.player_inside
			c.set_body_visible(&"room", seen)
			c.in_room = seen
			if seen and not room.shown.has(c):
				room.shown.append(c)
			c.state = c.State.ORDERED
			ai.begin()
	var drag: Dictionary = d.get("drag", {})
	if not drag.is_empty():
		var tree: Node = ids.get(drag.get("tree", ""))
		_attach_drag(world, ai.dragger, drag, ids)
		ai.drag_tree = tree
		if ai.dragger.is_dragging():
			if tree != null:
				tree.log_claimed_by = c
			else:
				ai.dragger.log_node.set_meta(&"claimed_by", c)
			c.state = c.State.ORDERED
			ai.begin()
			_resume_drag(c, tree)
	if c.state == c.State.ORDERED:
		c.pose_idle()
	c.order_ai.refresh_overlay()

static func _attach_drag(world: Node, dragger, d: Dictionary, ids: Dictionary) -> void:
	var node: Node2D = null
	if d.has("stone"):
		node = ids.get(d["stone"])
	else:
		var tree: Node = ids.get(d.get("tree", ""))
		if tree != null:
			node = tree.get_node_or_null("Trunk")
			if node == null:
				node = tree.dropped_log
	if node == null:
		return
	dragger.pickup_tied_top = bool(d["tied_top"])
	dragger.attach(node)
	dragger.pickup_tied_top = bool(d["pickup_top"])
	dragger.pickup_away = float(d["away"])
	node.position = SaveFiles.vec(d["pos"])
	node.rotation = float(d["rot"])
	SpatialIndex.log_moved(node)

# A colonist who was hauling something heavy goes on with it: the job that takes a log or a stone where it belongs.
static func _resume_drag(c: Node, tree: Node) -> void:
	var W = WorkJobs
	var ai: Node = c.order_ai
	var g: Dictionary = ai.resume_goal
	var role := StringName(g.get("role", ""))
	var task: Dictionary = c.orders.task_of(StringName(g.get("task", ""))) if String(g.get("task", "")) != "" else {}
	var job: RefCounted = null
	if tree != null:
		job = W.ChopJob.new()
		job.setup(c, task, role)
		job.init_tree(tree, true, true)
		job.trunk = ai.dragger.log_node
		job._attached = true
		job._log_claimed = true
		job.phase = "deliver"
	else:
		var stone: Node2D = ai.dragger.log_node
		job = W.StoneYardJob.new()
		job.setup(c, task, role)
		job.init_stone(stone)
		job._dest = Logistics.stone_destination(c.get_tree(), c.position, ai)
		job._attached = true
		job.phase = "deliver"
	job.claimed_by = c
	job.new_target()
	job.set_meta(&"goal", g.duplicate())
	ai.work_job = job
	ai.resume_goal = {}

# --- The player ------------------------------------------------------------------------------------------------------------

static func _player_state(world: Node) -> Dictionary:
	var p: Node = world.get_node_or_null("MainCharacter")
	if p == null:
		return {}
	var inside: String = ""
	if p.inside_building != null and is_instance_valid(p.inside_building):
		inside = "mine" if p.inside_building is MineEntrance else ref(p.inside_building)
	var sleeping: bool = p.state == p.State.SLEEPING
	var pos: Vector2 = p.position
	if p.state == p.State.SAWING and p.saw_pit != null and is_instance_valid(p.saw_pit):
		pos = p.saw_pit.player_spot_world()
	return {"pos": pos, "flip": p.sprite.flip_h, "inside": inside, "sleeping": sleeping, "sleep_bed": ref(p.sleep_bed) if sleeping else "", "sleep_house": ref(p.sleep_house) if sleeping else "",
		"needs": _needs_state(p.rest, p.hunger), "hands": _hands_state(p.hands), "drag": _drag_state(p.dragger, p.drag_tree), "seeds": p.held_seeds, "scoops": p.held_scoops, "board": p.held_board,
		"berries": p.basket_berries, "bundle_age": p.held_bundle_age, "first_bundle": p.first_bundle_pulled, "bed_made": p.bed_made, "drops": p.drops_made, "debug_sleep": p.debug_hold_sleep and sleeping}

static func _restore_player(world: Node, d: Dictionary, ids: Dictionary) -> void:
	var p: Node = world.get_node_or_null("MainCharacter")
	if p == null or d.is_empty():
		return
	var inside: String = d["inside"]
	if inside == "mine":
		var entrance: Node = world.get_tree().get_first_node_in_group("mine_entrances")
		if entrance != null:
			p.enter_mine_now(entrance)
	elif inside != "" and ids.has(inside):
		var room: Node2D = ids[inside].get_interior()
		p.inside_building = ids[inside]
		p.position = SaveFiles.vec(d["pos"])
		room.player_entered()
	p.position = SaveFiles.vec(d["pos"])
	p.sprite.flip_h = bool(d["flip"])
	_restore_hands(p.hands, d["hands"])
	p.held_seeds = int(d["seeds"])
	p.held_scoops = int(d["scoops"])
	p.held_board = SaveFiles.ints(d["board"])
	p.basket_berries = int(d["berries"])
	p.held_bundle_age = float(d["bundle_age"])
	p.first_bundle_pulled = bool(d["first_bundle"])
	p.bed_made = bool(d["bed_made"])
	p.drops_made = int(d["drops"])
	var drag: Dictionary = d.get("drag", {})
	if not drag.is_empty():
		var tree: Node = ids.get(drag.get("tree", ""))
		_attach_drag(world, p.dragger, drag, ids)
		p.drag_tree = tree
		if p.dragger.is_dragging():
			if tree != null:
				tree.log_claimed_by = p
			else:
				p.dragger.log_node.set_meta(&"claimed_by", p)
	_restore_needs(p.rest, p.hunger, d["needs"])
	if bool(d["sleeping"]):
		p.sleep_bed = ids.get(d["sleep_bed"])
		p.sleep_house = ids.get(d["sleep_house"])
		if p.sleep_bed != null:
			p.sleep_bed.sleeper = p
		var rate: float = p.rest.sleep_rate
		p.debug_hold_sleep = bool(d.get("debug_sleep", false))
		# (the sleep and its time skip start again: the screen goes dark and the night goes on from here)
		p._begin_sleep(rate, "")
	p._snap_camera()

# --- Everything else -------------------------------------------------------------------------------------------------------

static func _colony_state(world: Node) -> Dictionary:
	var colony: Node = world.get_node_or_null("Colony")
	if colony == null:
		return {}
	return {"friend_landed": colony._friend_landed, "hold_friend": colony.hold_friend, "held_count": colony._held_count, "friend_start": colony.friend_start if colony.friend_start != Vector2.INF else null,
		"bread_target": colony.bread_target, "rng": str(colony.rng.state), "last_player": colony.last_player_position, "arrival_note": colony.arrival_note, "anyone": _tasks_state(colony.anyone.orders)}

static func _restore_colony(world: Node, d: Dictionary, ids: Dictionary) -> void:
	var colony: Node = world.get_node_or_null("Colony")
	if colony == null or d.is_empty():
		return
	colony._friend_landed = bool(d["friend_landed"])
	colony.hold_friend = bool(d["hold_friend"])
	colony._held_count = int(d["held_count"])
	colony.friend_start = SaveFiles.vec(d["friend_start"]) if d.get("friend_start") != null else Vector2.INF
	colony.bread_target = int(d["bread_target"])
	colony.rng.state = String(d["rng"]).to_int()
	colony.last_player_position = SaveFiles.vec(d["last_player"])
	colony.arrival_note = String(d["arrival_note"])
	_restore_tasks(colony.anyone.orders, d["anyone"], ids)

static func _ship_state(world: Node) -> Dictionary:
	var colony: Node = world.get_node_or_null("Colony")
	if colony == null or colony.ship == null:
		return {}
	var s: Node = colony.ship
	var d: Dictionary = s.save_state()
	d.merge({"mode": s.mode, "visit_ready": s.visit_ready, "boat_ashore": s.boat_ashore, "offshore_visits": s.offshore_visits, "pier_hint_said": s.pier_hint_said, "berth_hint_said": s._berth_hint_said,
		"friend_line": s.friend_line, "land_timer": s._land_timer, "gang_wait": s._gang_wait, "anchorage": SaveFiles.tag(s.anchorage), "supplies_last": s.supplies_last, "supply_crate": ref(s.supply_crate),
		"supplies_note": s.supplies_note, "supplies_total": s.supplies_total, "supplies_clay_total": s.supplies_clay_total, "letter_waiting": s.letter_waiting, "rng": str(s.rng.state), "rng_seed": str(s.rng.seed)})
	if s.gangplank != null and is_instance_valid(s.gangplank):
		d["gangplank"] = {"extension": s.gangplank.extension, "walkable": s.gangplank.walkable}
	return d

static func _restore_ship(world: Node, d: Dictionary, ids: Dictionary) -> void:
	var colony: Node = world.get_node_or_null("Colony")
	if colony == null or colony.ship == null or d.is_empty():
		return
	var s: Node = colony.ship
	s._initialised = true
	var values: Dictionary = SaveFiles.ints(d)
	s.load_state(values)
	# (the clock values keep their fractions)
	s.next_arrival = float(d["next_arrival"])
	s.arrived_at = float(d["arrived_at"])
	s.visit_ready = bool(d["visit_ready"])
	s.boat_ashore = bool(d["boat_ashore"])
	s.offshore_visits = int(d["offshore_visits"])
	s.pier_hint_said = bool(d["pier_hint_said"])
	s._berth_hint_said = bool(d["berth_hint_said"])
	s.friend_line = String(d["friend_line"])
	s.supplies_last = SaveFiles.ints(d["supplies_last"])
	s.supplies_note = String(d["supplies_note"])
	s.supplies_total = int(d["supplies_total"])
	s.supplies_clay_total = int(d["supplies_clay_total"])
	s.letter_waiting = bool(d["letter_waiting"])
	s.supply_crate = ids.get(d["supply_crate"])
	s.rng.seed = String(d["rng_seed"]).to_int()
	s.rng.state = String(d["rng"]).to_int()
	# the way it lies: at the pier or at anchor
	s.anchorage = SaveFiles.untag(d["anchorage"])
	if s.anchorage.has("route") and s.anchorage["route"] is Array:
		s.anchorage["route"] = PackedVector2Array(s.anchorage["route"])
	var pier: Node2D = s.pier_node
	if int(d["mode"]) == ShipManager.Mode.OFFSHORE:
		if s.mode != ShipManager.Mode.OFFSHORE:
			s.mode = ShipManager.Mode.OFFSHORE
			WaterMap.set_gangplank(false)
		s._use_anchorage()
		if pier != null and is_instance_valid(pier):
			s.on_pier_built(pier)
	elif s.mode != ShipManager.Mode.PIER or s.gangplank == null:
		if pier != null and is_instance_valid(pier):
			var state_now: int = s.state
			s.state = ShipManager.State.AWAY
			s.on_pier_built(pier)
			s.state = state_now
	s._land_timer = float(d["land_timer"])
	s._gang_wait = float(d["gang_wait"])
	var g: Dictionary = d.get("gangplank", {})
	if not g.is_empty() and s.gangplank != null:
		s.gangplank.want_open = s.state == ShipManager.State.DOCKED
		s.gangplank.extension = float(g["extension"])
		s.gangplank._set_walkable(bool(g["walkable"]))
	# (the ship and its rowboat are put where the clock says; what is due happens on the first frame of play, as it would have)
	s.place_by_clock()
	s.boat_ashore = bool(d["boat_ashore"])

static func _voyage_state(world: Node) -> Dictionary:
	var v: Node = world.get_node_or_null("Voyage")
	if v == null:
		return {}
	var d: Dictionary = v.save_state()
	var said: Array = v._said.keys()
	said.sort()
	d.merge({"said": said, "hints": v.hint_log, "glide": SaveFiles.tag(v._glide)})
	return d

static func _restore_voyage(world: Node, d: Dictionary) -> void:
	var v: Node = world.get_node_or_null("Voyage")
	if v == null or d.is_empty():
		return
	v._said.clear()
	for k in d.get("said", []):
		v._said[String(k)] = true
	v.hint_log.assign(d.get("hints", []))
	v._glide = SaveFiles.untag(d.get("glide", {}))
	var values: Dictionary = d.duplicate()
	values["ship_pos"] = SaveFiles.vec(d["ship_pos"])
	values["boat_pos"] = SaveFiles.vec(d["boat_pos"])
	v.cargo_state = int(d["cargo"]) as Voyage.Cargo
	v.load_state(values)

static func _clock_state(world: Node) -> Dictionary:
	var clock: Node = world.get_node_or_null("GameClock")
	if clock == null:
		return {}
	var speed: float = clock.clock_speed_multiplier
	var player: Node = world.get_node_or_null("MainCharacter")
	if player != null and player.state == player.State.SLEEPING:
		speed = player._clock_multiplier_before
	return {"day": clock.day, "time": clock.time_of_day, "speed": speed}

static func _restore_clock(world: Node, d: Dictionary) -> void:
	var clock: Node = world.get_node_or_null("GameClock")
	if clock == null or d.is_empty():
		return
	clock.day = int(d["day"])
	clock.time_of_day = float(d["time"])
	clock.phase = clock._phase_at(clock.time_of_day)
	clock.clock_speed_multiplier = float(d["speed"])
	clock.clock_delta = 0.0

static func _farm_state(world: Node) -> Dictionary:
	var m: Node = world.get_tree().get_first_node_in_group("plot_manager")
	if m == null or m.get_parent() != world:
		return {}
	var cells: Array = m.farm_cells.keys()
	cells.sort()
	return {"plots": m.plots, "farm": cells, "tilling": m.tilling}

static func _restore_farm(world: Node, d: Dictionary) -> void:
	if d.is_empty():
		return
	var m: Node = load("res://scripts/plot_manager.gd").get_for(world.get_tree())
	var cell := func(key: String) -> Vector2i: return Vector2i(int(key.get_slice(",", 0)), int(key.get_slice(",", 1)))
	m.plots.clear()
	for key in d["plots"]:
		var plot: Dictionary = (d["plots"][key] as Dictionary).duplicate()
		plot["state"] = StringName(plot["state"])
		for field in ["growth", "synced", "watered_until"]:
			if plot.has(field):
				plot[field] = float(plot[field])
		m.plots[cell.call(key)] = plot
	m.farm_cells.clear()
	for c in d["farm"]:
		m.farm_cells[SaveFiles.veci(c)] = true
	m.tilling.clear()
	for key in d["tilling"]:
		m.tilling[cell.call(key)] = int(d["tilling"][key])
	m._changed()

static func _unlock_state(world: Node) -> Dictionary:
	var d: Dictionary = Unlocks.save_state()
	for key in d:
		(d[key] as Array).sort()
	var m: Node = world.get_tree().get_first_node_in_group("unlock_manager")
	if m != null:
		var keys: Array = m.unlocked.keys()
		keys.sort()
		d["keys"] = keys
		d["everything"] = m.everything
	return d

static func _restore_unlocks(world: Node, d: Dictionary) -> void:
	Unlocks.load_state(d)
	var m: Node = world.get_tree().get_first_node_in_group("unlock_manager")
	if m != null:
		m.unlocked.clear()
		for k in d.get("keys", []):
			m.unlocked[String(k)] = true
		m.everything = bool(d.get("everything", false))
		m.changed.emit()

const HINT_FIELDS: Array[String] = ["_hints_on", "_step", "_step_age", "_note_step", "_note_used", "_house_hint_done", "_mound_hint_left", "_mound_hint_done", "mound_hint_shows", "_pit_hint_done", "pit_hint_shows"]

static func _ui_state(world: Node) -> Dictionary:
	var d: Dictionary = {}
	var hud: Node = world.get_tree().get_first_node_in_group("ship_hud")
	if hud != null and hud.panel != null and hud.panel.is_open:
		d["letter"] = hud.panel.shown
	var hints: Node = world.get_node_or_null("OpeningHints")
	if hints != null:
		var values: Dictionary = {}
		for field in HINT_FIELDS:
			values[field] = hints.get(field)
		d["hints"] = values
	var fast: Node = world.get_node_or_null("/root/FastForward")
	var player: Node = world.get_node_or_null("MainCharacter")
	if fast != null:
		d["speed"] = fast.index
		# (asleep, the speed is held at normal and given back afterwards)
		if player != null and player.state == player.State.SLEEPING and player._sleep_skip._ff_before >= 0:
			d["speed"] = player._sleep_skip._ff_before
	return d

static func _restore_ui(world: Node, d: Dictionary) -> void:
	var hints: Node = world.get_node_or_null("OpeningHints")
	if hints != null and d.has("hints"):
		for field in HINT_FIELDS:
			var value: Variant = d["hints"].get(field)
			if value != null:
				var now: Variant = hints.get(field)
				hints.set(field, int(value) if now is int else (float(value) if now is float else value))
	var fast: Node = world.get_node_or_null("/root/FastForward")
	var player: Node = world.get_node_or_null("MainCharacter")
	if fast != null:
		if player != null and player.state == player.State.SLEEPING:
			player._sleep_skip._ff_before = int(d.get("speed", 0))
		else:
			fast.set_index(int(d.get("speed", 0)))

# The letter that was open comes up again (it stops the game, as it did).
static func open_letter(world: Node, d: Dictionary) -> void:
	var hud: Node = world.get_tree().get_first_node_in_group("ship_hud")
	if hud != null and d.has("letter"):
		hud.panel.open(int(d["letter"]))

# --- Counters (production totals the checks balance against) ---------------------------------------------------------------

const COUNTERS: Array = [
	["res://scripts/forge.gd", ["ingots_used_total", "ingots_made_total", "ore_used_total", "fuel_used_total", "blooms_used_total", "charcoal_used_total", "bloom_ingots_made_total"]],
	["res://scripts/bloomery.gd", ["ore_used_total", "charcoal_used_total", "blooms_made_total", "clay_used_total"]],
	["res://scripts/charcoal_burn.gd", ["charcoal_made_total", "wood_used_total"]],
	["res://scripts/large_stone.gd", ["made_total", "used_total"]],
	["res://scripts/mine_interior.gd", ["ore_made_total"]],
	["res://scripts/clay_deposit.gd", ["clay_dug_total"]],
	["res://scripts/water_map.gd", ["water_uses"]],
]

static func _counters() -> Dictionary:
	var d: Dictionary = {}
	for entry in COUNTERS:
		var script: Script = load(entry[0])
		for field in entry[1]:
			d["%s.%s" % [String(entry[0]).get_file().get_basename(), field]] = script.get(field)
	d["made"] = ItemLedgerLib.made
	d["used"] = ItemLedgerLib.used
	return d

static func _restore_counters(d: Dictionary) -> void:
	for entry in COUNTERS:
		var script: Script = load(entry[0])
		for field in entry[1]:
			script.set(field, int(d.get("%s.%s" % [String(entry[0]).get_file().get_basename(), field], 0)))
	for pair in [["made", ItemLedgerLib.made], ["used", ItemLedgerLib.used]]:
		var into: Dictionary = pair[1]
		into.clear()
		for k in d.get(pair[0], {}):
			into[StringName(k)] = int(d[pair[0]][k])

# What outlives a world (statics and autoloads) is put back to the start before another world is made.
static func reset_globals() -> void:
	load("res://scripts/building_interior.gd")._made = 0
	_restore_counters({})
	Unlocks.load_state({})

# --- Restore ---------------------------------------------------------------------------------------------------------------

static func _entries(state: Dictionary, list: String) -> Array:
	var out: Array = []
	var keys: Array = state["chunks"].keys()
	keys.sort()
	for key in keys:
		out.append_array(state["chunks"][key].get(list, []))
	return out

static func _id_order(a: Dictionary, b: Dictionary) -> bool:
	return String(a["id"]).get_slice(":", 1).to_int() < String(b["id"]).get_slice(":", 1).to_int()

static func _make_object(world: Node, d: Dictionary, ids: Dictionary) -> Node:
	var node: Node2D
	if String(d.get("scene", "")) != "":
		node = (load(d["scene"]) as PackedScene).instantiate()
	else:
		node = (load(d["script"]) as GDScript).new()
	var kind: String = d["kind"]
	node.name = String(d["name"]) if String(d.get("name", "")) != "" else "_r%s" % String(d["id"]).get_slice(":", 1)
	node.position = SaveFiles.vec(d["pos"])
	node.rotation = float(d.get("rot", 0.0))
	node.set_meta(&"save_id", String(d["id"]))
	if d.has("type"):
		node.set("building_type", load(d["type"]))
	match kind:
		"item":
			node.kind = StringName(d["item"])
		"tool":
			node.tool_group = StringName(d["group"])
		"basket":
			node.berries = int(d["berries"])
		"board":
			node.init_state = d["board"]
		"bed":
			node.kind = int(d["bed_kind"])
			node.ages.assign((d["ages"] as Array).map(func(a) -> float: return float(a)))
		"bundle":
			node.ages.assign((d["ages"] as Array).map(func(a) -> float: return float(a)))
		"pile":
			node.count = int(d["count"])
		"toolbox":
			node.init_contents = []
		"building":
			node.starts_built = false
			node.pier_shore = SaveFiles.veci(d["pier_shore"])
			node.pier_dir = int(d["pier_dir"])
			node.pier_length = int(d["pier_length"])
			node.site_cell = SaveFiles.veci(d["site_cell"])
		"pit_saw":
			node.starts_built = false
		"clay":
			node.cell = SaveFiles.veci(d["cell"])
			node.clay_left = int(d["total"])
		"mine_entrance":
			node.mine_cols = int(d["cols"])
			node.mine_rows = int(d["rows"])
			node.dig_time = float(d["dig_time"])
			node.mine_seed = int(d["seed"])
	var parent: Node = world
	if d.has("parent") and ids.has(d["parent"]):
		parent = ids[d["parent"]]
	parent.add_child(node)
	return node

static func _apply_state(world: Node, n: Node, d: Dictionary) -> void:
	var kind: String = d["kind"]
	(n as Node2D).position = SaveFiles.vec(d["pos"])
	(n as Node2D).rotation = float(d.get("rot", 0.0))
	if d.has("dismantle"):
		n.set_meta(&"dismantle_progress", int(d["dismantle"]))
	match kind:
		"tree":
			n.state = int(d["state"])
			n.fell_hits_remaining = int(d["fell"])
			n.delimb_hits_remaining = int(d["delimb"])
			n.logs_ready = int(d["logs"])
			n.fall_direction = float(d["fall_dir"])
			n.fall_elapsed = float(d["fall_elapsed"])
			n.fall_pose = int(d["fall_pose"])
			n.falling = bool(d["falling"])
			n.fade_elapsed = float(d["fade_elapsed"])
			n.fading = bool(d["fading"])
			n.canopy.visible = bool(d["canopy"])
			n.canopy.modulate.a = float(d["canopy_alpha"])
			var trunk: Dictionary = d["trunk"]
			var own: Node2D = n.get_node_or_null("Trunk")
			if own != null:
				match String(trunk["where"]):
					"tree":
						own.position = SaveFiles.vec(trunk["pos"])
						own.rotation = float(trunk["rot"])
					"lying":
						own.reparent(world, false)
						own.position = SaveFiles.vec(trunk["pos"])
						own.rotation = float(trunk["rot"])
						n.dropped_log = own
						SpatialIndex.log_moved(own)
					"gone":
						n.remove_child(own)
						own.free()
		"boulder":
			n.charges = int(d["charges"])
			n.colonist_swings = int(d["swings"])
			n.kept_left = float(d["kept"])
		"clay":
			n.load_state({"left": d["left"], "pit": d["pit"], "kept": d["kept"]})
		"bush":
			n.berries = int(d["berries"])
			n.regrow_left = float(d["regrow"])
			n._apply_look()
		"grass":
			n.tall = bool(d["tall"])
			n.pull_progress = int(d["pulls"])
			n.regrow_left = float(d["regrow"])
			n.texture = n.TALL if n.tall else n.STUBBLE
		"item":
			n.seeds = int(d["seeds"])
			n.scoops = int(d["scoops"])
			n.durability = int(d["dur"])
			if d.has("thresh"):
				n.set_meta(&"thresh_presses", int(d["thresh"]))
		"tool", "blade":
			n.durability = int(d["dur"])
		"stone":
			n.in_yard = bool(d["in_yard"])
		"bed":
			n.progress = int(d["progress"])
		"building":
			n.state = int(d["state"])
			n.planks_ready = int(d["planks"])
			n.materials_ready = SaveFiles.ints(d["materials"])
			n.build_progress = int(d["progress"])
			n.dig_count = int(d["digs"])
			n.no_room_said = bool(d["no_room_said"])
		"storage":
			n.logs_stored = int(d["logs"])
			n.planks_stored = int(d["planks"])
		"sawmill":
			n.logs_buffered = int(d["logs"])
			n.planks_ready = int(d["planks"])
			n.state = int(d["state"])
			n.timer = float(d["timer"])
		"pit_saw":
			n.dig_count = int(d["digs"])
			n.planks_delivered = int(d["planks"])
			n.blades_delivered = int(d["blades"])
			n.blade_durability = int(d["blade_dur"])
			n._wear_left = float(d["wear_left"])
			n.build_progress = int(d["progress"])
			n.stage = int(d["stage"])
			n.state = int(d["state"])
			n.timer = float(d["timer"])
			n.has_progress = bool(d["has_progress"])
			n._pending_planks = int(d["pending"])
			n._retry_left = float(d["retry"])
			n._apply_stage()
			n.loaded_log.visible = n.state != n.State.EMPTY
		"crate":
			n.outdoor_stock = bool(d["outdoor"])
			var takes: Array[StringName] = []
			for k in d["accepts"]:
				takes.append(StringName(k))
			n.accepted_items = takes
			if d.has("art") and ResourceLoader.exists(d["art"]):
				n.set_art(load(d["art"]))
			var contents: Dictionary = (d["contents"] as Dictionary).duplicate(true)
			contents["states"] = SaveFiles.ints(contents.get("states", {}))
			n.load_state(contents)
		"toolbox":
			n.load_state(d["contents"])
		"forge":
			n.load_state(d["contents"])
			var job: Dictionary = d.get("job", {})
			if not job.is_empty():
				job = SaveFiles.ints(job)
				job["type"] = StringName(job["type"])
				job["kind"] = StringName(job["kind"])
				for field in ["left", "total", "speed", "grace", "pace"]:
					if job.has(field):
						job[field] = float(job[field])
				job["who"] = null
				n.job = job
		"burn", "bloomery":
			n.load_state(d["contents"])
		"campfire":
			n.burn_left = float(d["burn"])
			n.lit = bool(d["lit"])
			n.stone = bool(d["stone"])
			n.stone_heat = float(d["heat"])
			n.food.clear()
			for item in d["food"]:
				n.food.append({"kind": StringName(item["kind"]), "progress": float(item["progress"])})
			if n.lit and n._loop == 0:
				n._loop = AudioManager.play_loop("fire_loop", n.global_position, 1.0, -8.0)
			n._update_look()
		"grinding_stone":
			n.has_sheaf = bool(d["sheaf"])
			n.flour_out = int(d["flour"])
			n._refresh()
		"torch":
			n.fuel = float(d["fuel"])

# Into a world that has just been made from the saved seed (GameStart.restore_state). The tree is paused by the caller; this waits a few frames for the world's own set-up. Returns {"ok", "problems"}.
static func restore(world: Node, state: Dictionary) -> Dictionary:
	var tree: SceneTree = world.get_tree()
	for i in 3:
		await tree.process_frame
	var problems: Array[String] = []
	var info: Dictionary = state["world"]
	world.set_meta(&"save_next_id", int(state["next_id"]))
	_restore_clock(world, state["clock"])
	_restore_unlocks(world, state["unlocks"])
	var ids: Dictionary = {}
	var removed: Dictionary = {}
	for id in _entries(state, "removed"):
		removed[String(id)] = true
	# what a new game would have put here goes; what the seed made stays, unless it is gone
	for n in objects(world):
		if not is_instance_valid(n):
			continue
		if not n.has_meta(&"save_gen"):
			n.get_parent().remove_child(n)
			n.free()
			continue
		var gid: String = n.get_meta(&"save_gen")
		if removed.has(gid):
			if kind_of(n) == "mound":
				WaterMap.mound_cells.erase(n.cell)
			n.get_parent().remove_child(n)
			n.free()
			continue
		ids[gid] = n
	var added: Array = _entries(state, "added")
	added.sort_custom(_id_order)
	var changed: Array = _entries(state, "changed")
	# the mine first (its map is made again from its seed, then the digging), then everything that lies about
	var later: Array = []
	for d in added:
		if d["kind"] == "mine_entrance":
			ids[d["id"]] = _make_object(world, d, ids)
		else:
			later.append(d)
	var mine: Dictionary = state.get("mine", {})
	if not mine.is_empty():
		var entrance: Node = ids.get(mine["entrance"])
		if entrance == null:
			problems.append("the mine's entrance is missing")
		else:
			var interior: MineInterior = entrance.get_interior()
			interior.load_state(mine["map"])
			interior.dug_total = int(mine["dug_total"])
	for d in later:
		var node: Node = _make_object(world, d, ids)
		ids[d["id"]] = node
		_apply_state(world, node, d)
		if d.has("room") and node.has_method("get_interior"):
			var room: Node2D = node.get_interior()
			room.position = SaveFiles.vec(d["room"])
			room.refresh_stock()
	for d in changed:
		if ids.has(d["id"]):
			_apply_state(world, ids[d["id"]], d)
			if d.has("room") and ids[d["id"]].has_method("get_interior"):
				var its_room: Node2D = ids[d["id"]].get_interior()
				its_room.position = SaveFiles.vec(d["room"])
				its_room.refresh_stock()
		else:
			problems.append("%s is not in the world made from the seed" % d["id"])
	load("res://scripts/building_interior.gd")._made = int(info["rooms_made"])
	# the people
	var colony: Node = world.get_node_or_null("Colony")
	var people: Array = []
	if colony != null:
		colony.colonists.clear()
		for d in state["colonists"]:
			var c: Node = _make_colonist(world, d)
			ids[d["id"]] = c
			people.append([c, d])
			if d["state"] != "dead":
				colony.colonists.append(c)
				colony.colonist_added.emit(c)
	var player: Node = world.get_node_or_null("MainCharacter")
	if player != null:
		ids["player"] = player
	# what points at what
	for d in later:
		var node: Node = ids[d["id"]]
		if d.has("set_down_by") and ids.has(d["set_down_by"]):
			node.set_meta(&"set_down_by", ids[d["set_down_by"]])
		if d["kind"] == "building":
			node.residents.clear()
			for r in d["residents"]:
				if ids.has(r):
					node.residents.append(ids[r])
			if node.is_pier() and node.state == node.State.BUILT:
				node._pier_finished()
	for pair in people:
		_apply_colonist(world, pair[0], pair[1], ids)
	_restore_colony(world, state["colony"], ids)
	if info.get("toolbox", "") != "":
		world.toolbox = ids.get(info["toolbox"])
	if info.get("start_crate", "") != "":
		world.start_crate = ids.get(info["start_crate"])
	world.set("_first_pit_built", bool(info.get("first_pit_built", false)))
	_restore_voyage(world, state["voyage"])
	_restore_player(world, state["player"], ids)
	for pair in people:
		_place_colonist(world, pair[0], pair[1], ids)
	_restore_ship(world, state["ship"], ids)
	_restore_farm(world, state["farm"])
	_watch_marks(tree)
	_restore_ui(world, state["ui"])
	_restore_counters(state["counters"])
	load("res://scripts/building_interior.gd")._made = int(info["rooms_made"])
	world.set_meta(&"save_next_id", int(state["next_id"]))
	for i in 3:
		await tree.process_frame
	# (from here on the world is an ordinary running one: GameStart keeps the tools and watches for the first pit saw again)
	world.restoring = false
	WaterMap.changed()
	# the derived data is checked once against a fresh look at the world
	var index: Array = SpatialIndex.world().check(tree) + SpatialIndex.check_water()
	var grid: Array = NavGrid.world().check(tree)
	for p in index:
		problems.append("spatial index: %s" % str(p))
	for p in grid:
		problems.append("navigation grid: %s" % str(p))
	return {"ok": problems.is_empty(), "problems": problems, "index": index.size(), "grid": grid.size()}
