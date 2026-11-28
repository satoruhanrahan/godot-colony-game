extends RefCounted

# WHERE THINGS GO AND WHERE THEY COME FROM: the one set of rules the colonists' work jobs (work_jobs.gd) use to move logs, planks
# and loose items about. Everything here is a question about the world (no state of its own), so a Hauler, a Sawyer, a Lumberjack and a
# Builder all ask the same questions and get the same answers; the target objects' own methods do the actual taking and putting
# (tree.claim_log, storage.add_log, pit_saw.accept_log, pile.reserve ...), exactly as the player and the NPC workers use them.

const TRUNK_TEXTURE: Texture2D = preload("res://sprites/tree_trunk.png")
const LogDragger = preload("res://scripts/log_dragger.gd")
const BuildingInterior = preload("res://scripts/building_interior.gd")

# Where a person stands to hand something to each kind of building (the Hauler's offsets).
const STORAGE_STOP_OFFSET: Vector2 = Vector2(0, 16)
const SAWMILL_STOP_OFFSET: Vector2 = Vector2(0, 27)
const BUILDING_STOP_OFFSET: Vector2 = Vector2(0, 31)

# The ground a person's feet can be on. A spot of a building that already stands at the edge of the map (new ones cannot be placed there:
# BuildMode.check_outdoor) moves to the nearest point inside it.
const WALK_RECT: Rect2 = Rect2(2, 16, 636, 624)

static func inside_map(spot: Vector2) -> Vector2:
	return spot.clamp(WALK_RECT.position, WALK_RECT.end)

# The place beside a building (`offset` from its origin, the hammer / dig spot): on the other side when this one would be outside the map.
static func beside_spot(origin: Vector2, offset: Vector2) -> Vector2:
	var spot: Vector2 = origin + offset
	if spot.x < WALK_RECT.position.x or spot.x > WALK_RECT.end.x:
		var other: Vector2 = origin + Vector2(-offset.x, offset.y)
		if other.x >= WALK_RECT.position.x and other.x <= WALK_RECT.end.x:
			return other
	return inside_map(spot)

# Where he stands to hand things to a blueprint outdoors (in front of it).
static func front_spot(origin: Vector2) -> Vector2:
	return inside_map(origin + BUILDING_STOP_OFFSET)

static func nearest(nodes: Array, from: Vector2) -> Node2D:
	var best: Node2D = null
	var best_d: float = INF
	for n in nodes:
		var d: float = from.distance_squared_to(n.global_position)
		if d < best_d:
			best_d = d
			best = n
	return best

# The nearest (as the crow flies) thing of an indexed kind that passes `accept`, or null: the same one nearest() finds in the filtered group.
static func nearest_where(tree: SceneTree, kind: String, from: Vector2, accept: Callable) -> Node2D:
	if SpatialIndex.full_scan:
		return nearest(tree.get_nodes_in_group(kind).filter(accept), from)
	return SpatialIndex.world().nearest(kind, from, INF, accept)

# The nearest BY THE WALK (through the doors, as nearest_by_walk counts it) of the things of an indexed kind that pass `accept`: the ring search starts where the walk
# leaves from (the door, when `from` is in a room). `kind` may be "item:<type>".
static func nearest_walk(tree: SceneTree, kind: String, from: Vector2, accept: Callable) -> Node2D:
	if SpatialIndex.full_scan:
		var all: Array = tree.get_nodes_in_group("ground_items").filter(func(i) -> bool: return "item:%s" % i.kind == kind) if kind.begins_with("item:") else tree.get_nodes_in_group(kind)
		return nearest_by_walk(tree, all.filter(accept), from)
	return SpatialIndex.world().least([kind], walk_origin(tree, from), func(_n: Node, pos: Vector2) -> float: return travel_cost(tree, from, pos), walk_base(tree, from), false, accept)

# Where a walk from `from` goes on from outdoors, and what it has cost by then (travel_cost of anything outdoors is at least that plus the straight way from there).
static func walk_origin(tree: SceneTree, from: Vector2) -> Vector2:
	var room: Node2D = room_of(tree, from)
	return from if room == null else room.building.door_position()

static func walk_base(tree: SceneTree, from: Vector2) -> float:
	var room: Node2D = room_of(tree, from)
	return 0.0 if room == null else 24.0 + from.distance_to(room.exit_point_world())

# A destination for a log: {"node", "kind" ("pit" / "storage" / "sawmill"), "stop"} or {}. The pit saw first (it is where logs become
# planks), then Storage, then the Sawmill; `prefer_storage` puts Storage first (the Hauler's way).
static func log_destination(tree: SceneTree, from: Vector2, prefer_storage: bool = false) -> Dictionary:
	var options: Array = []
	var pit: Node2D = nearest_where(tree, "pit_saws", from, func(p) -> bool: return p.can_load())
	var store: Node2D = nearest_where(tree, "storages", from, func(s) -> bool: return s.has_log_room())
	var mill: Node2D = nearest_where(tree, "sawmills", from, func(m) -> bool: return m.has_room())
	if prefer_storage:
		options = [["storage", store], ["pit", pit], ["sawmill", mill]]
	else:
		options = [["pit", pit], ["storage", store], ["sawmill", mill]]
	for o in options:
		if o[1] != null:
			var node: Node2D = o[1]
			var stop: Vector2 = node.interact_point() if o[0] == "pit" else (node.global_position + (STORAGE_STOP_OFFSET if o[0] == "storage" else SAWMILL_STOP_OFFSET))
			return {"node": node, "kind": o[0], "stop": inside_map(stop).round()}
	return {}

# Hands the log to the destination; false if it was refused (it filled up meanwhile).
static func accept_log(dest: Dictionary) -> bool:
	var node = dest.get("node")
	if node == null or not is_instance_valid(node):
		return false
	match dest["kind"]:
		"pit", "sawmill":
			return node.accept_log()
		"storage":
			return node.add_log()
	return false

# Storage with room for a plank: {"node", "stop"} or {}.
static func plank_destination(tree: SceneTree, from: Vector2) -> Dictionary:
	var store: Node2D = nearest_where(tree, "storages", from, func(s) -> bool: return s.plank_room() > 0)
	if store == null:
		return {}
	return {"node": store, "stop": (store.global_position + STORAGE_STOP_OFFSET).round()}

# How a person gets at a crate: {"node", "host", "door", "outdoor"}, or {} when he cannot. A crate inside a building: he goes to the building's door, is inside a moment, and comes out.
# A crate standing in the open that is open to everyone (outdoor_stock: the starting crate): he walks up to it and stays in sight ("host" null, "door" the spot in front of it).
static func crate_access(crate) -> Dictionary:
	if crate == null or not is_instance_valid(crate) or crate.is_queued_for_deletion():
		return {}
	var host = crate.host_building()
	if host != null and is_instance_valid(host):
		return {"node": crate, "host": host, "door": host.door_position(), "outdoor": false}
	if crate.outdoor_stock:
		return {"node": crate, "host": null, "door": crate.use_spot().round(), "outdoor": true}
	return {}

# A crate that takes this kind of item and has room (see crate_access), or {}. The nearest crate inside a building; only when none will take it, the nearest one in the open.
static func item_destination(tree: SceneTree, kind: StringName, from: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for crate in tree.get_nodes_in_group("crates"):
		if not crate.accepts(kind) or crate.is_full():
			continue
		var access: Dictionary = crate_access(crate)
		if access.is_empty():
			continue
		var d: float = from.distance_squared_to(access["door"]) + (1.0e12 if access["outdoor"] else 0.0)
		if d < best_d:
			best_d = d
			best = access
	return best

# The nearest crate that has one of this kind to give (see crate_access), or {}.
static func crate_source(tree: SceneTree, kind: StringName, from: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for crate in tree.get_nodes_in_group("crates"):
		if crate.count_of(kind) <= 0:
			continue
		var access: Dictionary = crate_access(crate)
		if access.is_empty():
			continue
		var d: float = travel_cost(tree, from, access["door"])
		if d < best_d:
			best_d = d
			best = access
	return best

# Trees whose log lies ready for anyone to take.
static func loose_logs(tree: SceneTree) -> Array:
	return SpatialIndex.delimbed_trees(tree).filter(func(t) -> bool: return t.is_delimbed() and t.logs_ready > 0 and t.log_claimed_by == null and t.log_node() != null)

# Plank piles with a plank nobody has claimed.
static func free_piles(tree: SceneTree) -> Array:
	return tree.get_nodes_in_group("plank_piles").filter(func(p) -> bool: return p.available() > 0)

# The types of loose item a crate takes.
const CRATE_ITEMS: Array[StringName] = [&"wheat_sheaf", &"flour", &"flatbread", &"seed_bag", &"iron_ingot", &"iron_ore", &"clay", &"charcoal", &"bloom"]

# Loose items some crate would take (a wheat sheaf, flour, flatbread, a seed bag): they lie on the ground (not on a table).
static func crate_items(tree: SceneTree) -> Array:
	var out: Array = []
	for item in SpatialIndex.items(tree, CRATE_ITEMS):
		if item.is_queued_for_deletion() or not item.visible or item.get_parent() is Node2D and item.get_parent().is_in_group("tables"):
			continue
		# (what lies in the mine is out of the colonists' reach for now)
		if MineInterior.at_point(item.global_position) != null:
			continue
		out.append(item)
	return out

# A log leaving Storage is made here: lying along x just in front of the door, like the Hauler's.
static func spawn_storage_log(storage: Node2D, parent: Node) -> Sprite2D:
	var stored_log := Sprite2D.new()
	stored_log.texture = TRUNK_TEXTURE
	stored_log.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	stored_log.offset = Vector2(0, -14)
	stored_log.rotation_degrees = -90.0
	stored_log.position = (storage.position + STORAGE_STOP_OFFSET + Vector2(LogDragger.LOG_LENGTH * 0.5, LogDragger.LOG_Y)).round()
	parent.add_child(stored_log)
	return stored_log

# A log put on the ground at or near `near` (one a blueprint gives back: taken back by hand, or dropped when it is dismantled). It is a trimmed tree without its crown, so everything that takes,
# drags, saws or hauls a felled tree's log works with it.
static func spawn_loose_log(parent: Node, near: Vector2) -> Node2D:
	var ground = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = ground.find_free_ground_near(parent.get_tree(), near, Vector2(32, 12))
	if spot == Vector2.INF:
		spot = near.round()
	var log_tree: Node2D = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
	# (lying: the trunk runs from the node's origin to the right, so the node stands half a log to the left of the free spot)
	log_tree.position = spot + Vector2(-LogDragger.LOG_LENGTH * 0.5, 0.0)
	log_tree.rotation_degrees = 90.0
	parent.add_child(log_tree)
	log_tree.make_loose_log()
	return log_tree

# Everything that can be built lives in one of these groups and answers the same questions (is_blueprint(), is_finished(), planks_needed(),
# material_missing(), needs_digging() ... see Building and PitSaw): a new kind of buildable only has to do the same, nothing here is special-cased.
const BUILDABLE_GROUPS: Array[String] = ["buildings", "pit_saws"]

# Blueprints a Builder may work on, of every type: outdoors and in the rooms of buildings (a bed, a crate or a table planned inside a House or a Storage).
static func blueprints(tree: SceneTree) -> Array:
	var out: Array = []
	var listed: Dictionary = {}
	for group in BUILDABLE_GROUPS:
		for b in tree.get_nodes_in_group(group):
			if b.has_method("is_blueprint") and b.is_blueprint() and not b.is_queued_for_deletion() and not listed.has(b):
				listed[b] = true
				out.append(b)
	return out

# The kinds of blueprint the board lists now: {name: count}.
static func blueprint_types(tree: SceneTree) -> Dictionary:
	var out: Dictionary = {}
	for b in blueprints(tree):
		var n: String = b.display_name()
		out[n] = int(out.get(n, 0)) + 1
	return out

# --- Rooms: where a point is, and what the way there costs ----------------------------------------------------------------------------

# The room (BuildingInterior) that holds a world point, or null outdoors.
static func room_of(tree: SceneTree, point: Vector2) -> Node2D:
	if not BuildingInterior.is_interior_point(point):
		return null
	var room: Node2D = BuildingInterior.room_at(tree, point)
	# (the mine answers the same questions as a building's room: its host is the entrance, its door the doorway)
	return room if room != null else MineInterior.at_point(point)

# The host building (a House, a Storage) of the room at a point, null outdoors.
static func host_of(tree: SceneTree, point: Vector2) -> Node2D:
	var room: Node2D = room_of(tree, point)
	return room.building if room != null and is_instance_valid(room.building) else null

# "House", "Storage": for the status line ("Building a wooden bed in the House").
static func host_name(host) -> String:
	if host != null and is_instance_valid(host):
		if host.has_method("display_name"):
			return host.display_name()
		if "building_type" in host and host.building_type != null:
			return host.building_type.type_name
	return "building"

# A walk from `a` to `b` in pixels, counting the way through the doors when they are not in the same place (outdoors / a room).
# For choosing the nearest of several things; not the exact path.
static func travel_cost(tree: SceneTree, a: Vector2, b: Vector2) -> float:
	var ra: Node2D = room_of(tree, a)
	var rb: Node2D = room_of(tree, b)
	if ra == rb:
		return a.distance_to(b)
	var cost: float = 24.0
	if ra != null:
		cost += a.distance_to(ra.exit_point_world())
		a = ra.building.door_position()
	if rb != null:
		cost += a.distance_to(rb.building.door_position()) + rb.door_world().distance_to(b)
	else:
		cost += a.distance_to(b)
	return cost

# The nearest of `nodes` by the walk (through the doors) from `from`.
static func nearest_by_walk(tree: SceneTree, nodes: Array, from: Vector2) -> Node2D:
	var best: Node2D = null
	var best_d: float = INF
	for n in nodes:
		var d: float = travel_cost(tree, from, n.global_position)
		if d < best_d:
			best_d = d
			best = n
	return best

# What a blueprint covers on the floor (a flat bed its picture, a solid thing its base).
static func cover_rect(tree: SceneTree, bp: Node2D) -> Rect2:
	var bm: Node = tree.get_first_node_in_group("build_mode")
	if bm != null and bp.building_type != null:
		return bm.floor_cover(bp.building_type, bp.global_position)
	return Rect2(bp.global_position + Vector2(-8, -8), Vector2(16, 8))

# Where a plank for a blueprint can come from: {"kind": "storage" / "sawmill" / "pile", "node"} or {}.
static func plank_source(tree: SceneTree, from: Vector2) -> Dictionary:
	var pile: Node2D = nearest_walk(tree, "plank_piles", from, func(p) -> bool: return p.available() > 0)
	var store: Node2D = nearest_walk(tree, "storages", from, func(s) -> bool: return s.planks_stored > 0)
	var mill: Node2D = nearest_walk(tree, "sawmills", from, func(m) -> bool: return m.planks_ready > 0)
	var best: Dictionary = {}
	var best_d: float = INF
	for o in [["pile", pile], ["storage", store], ["sawmill", mill]]:
		if o[1] != null:
			var d: float = travel_cost(tree, from, o[1].global_position)
			if d < best_d:
				best_d = d
				best = {"kind": o[0], "node": o[1]}
	return best

# Where an item of a kind a blueprint needs (a flat stone, a branch) lies: the nearest loose one, or null.
# The nearest loose large stone nobody has claimed (the ones standing in the Storage yard too).
static func nearest_stone(tree: SceneTree, from: Vector2) -> Node2D:
	return nearest_walk(tree, "large_stones", from, func(s) -> bool: return not s.is_queued_for_deletion() and not s.is_claimed())

# Where the Hauler puts large stones: the yard beside the nearest Storage's door (Vector2.INF when there is no Storage).
static func stone_yard_spot(tree: SceneTree, from: Vector2) -> Vector2:
	var best: Node2D = nearest_where(tree, "storages", from, func(_s) -> bool: return true)
	if best == null:
		return Vector2.INF
	var want: Vector2 = best.global_position + Vector2(40, 10)
	var GP = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = GP.find_free_ground_near(tree, want, Vector2(16, 12), GP.MAP, 80.0)
	return Vector2.INF if spot == Vector2.INF else spot

# The kind of a loose tool node ("hammers", "shovels", "axes" groups, or a ground item of a tool kind), &"" for anything else.
static func tool_kind_of(n: Node) -> StringName:
	if n.is_in_group("hammers"):
		return &"hammer"
	if n.is_in_group("shovels"):
		return &"shovel"
	if n.is_in_group("axes"):
		return &"axe"
	if n.is_in_group("ground_items") and "kind" in n and load("res://scripts/items.gd").is_tool(n.kind):
		return n.kind
	return &""

# The toolbox (not being carried) nearest to `from` that would take this tool, or null.
static func toolbox_for(tree: SceneTree, kind: StringName, from: Vector2) -> Node2D:
	return nearest_where(tree, "toolboxes", from, func(box) -> bool: return not box.is_carried() and box.accepts_kind(kind) and box.has_room(kind))

# Tools lying loose that nobody has reserved (for a job) and some toolbox has room for: what the Hauler returns when he has nothing else to carry.
static func stray_tools(tree: SceneTree, from: Vector2) -> Array:
	var out: Array = []
	for group in ["hammers", "shovels", "axes", "ground_items"]:
		# (of the ground items only the tools matter)
		for n in (SpatialIndex.items(tree, load("res://scripts/items.gd").TOOLS) if group == "ground_items" else tree.get_nodes_in_group(group)):
			if n.is_queued_for_deletion() or not n.visible or (n.get_parent() != null and n.get_parent().is_in_group("tables")) or MineInterior.at_point(n.global_position) != null:
				continue
			var kind: StringName = tool_kind_of(n)
			if kind == &"" or out.has(n):
				continue
			var who = (n.get_meta(&"tool_reserved_by") if n.has_meta(&"tool_reserved_by") else null)
			if who != null and is_instance_valid(who):
				continue
			if toolbox_for(tree, kind, from) == null:
				continue
			out.append(n)
	return out

# Where a hauled large stone goes (the Hauler's, the Quarryman's): a blueprint outdoors that still needs one ({"bp", "spot"}: the nearest by walking), else the Storage's yard
# ({"yard", "spot"}), else {"here"} (put down where he stands). `ai` (optional) lets a blueprint he has skipped be left alone.
static func stone_destination(tree: SceneTree, from: Vector2, ai = null) -> Dictionary:
	var best: Node2D = null
	var best_cost: float = INF
	for b in blueprints(tree):
		if (ai != null and ai.is_skipped(b)) or b.material_missing(&"large_stone") <= 0 or room_of(tree, b.global_position) != null:
			continue
		var cost: float = travel_cost(tree, from, b.global_position)
		if cost < best_cost:
			best_cost = cost
			best = b
	if best != null:
		return {"bp": best, "spot": front_spot(best.global_position).round()}
	var yard: Vector2 = stone_yard_spot(tree, from)
	if yard != Vector2.INF:
		return {"yard": yard, "spot": yard}
	return {"here": true, "spot": from}

static func material_source(tree: SceneTree, kind: StringName, from: Vector2) -> Node2D:
	# (a saw blade is an object of its own, not a ground item)
	var unclaimed := func(i) -> bool: return not i.is_queued_for_deletion() and (i.get_meta(&"claimed_by") if i.has_meta(&"claimed_by") else null) == null
	return nearest_walk(tree, "saw_blades" if kind == &"saw_blade" else "item:%s" % kind, from, unclaimed)
