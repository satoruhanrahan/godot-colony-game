class_name Pier
extends RefCounted

# THE PIER the player builds (part 2 of the landing work). It is a BLUEPRINT like any other (a Building whose BuildingType has `pier` set, assets/pier_type.tres, category "Harbour"): placed
# from a SHORE cell straight out into the SEA, north or south (the ships lie broadside to a pier that runs north / south), `length` cells long (pier_min .. pier_max, chosen with [ and ] while
# placing), one cell wide. Builders bring planks AND logs and hammer it like a house; the cost and the build time scale with the length (BuildingType: planks_per_cell, logs_per_cell,
# time_per_cell, hits_per_cell). When it is finished its cells become PIER (walkable, not buildable: WaterMap.add_pier_cells) and the ships dock at its end with the gangplank (ShipManager.on_pier_built);
# when it is taken down they are sea again and the ships anchor offshore (on_pier_removed). Only ONE pier at a time.
#
# This file holds what placing and the tests need: the cells, the candidate under the cursor, the validity (with the words), and a way to make one at once (the bug-bash: spawn()).

const WaterMap = preload("res://scripts/water_map.gd")

const TILE: int = 32
const TYPE_PATH: String = "res://assets/pier_type.tres"
# The cells nearer than this to the edge of the map's data keep the tip off the edge (the hull and the ship's way out need the room).
const EDGE_CELLS: int = 3
const TEXT_ONE_ONLY: String = "There is already a pier."
const TEXT_SHORE: String = "A pier starts on the shore."
const TEXT_LAND: String = "It must run straight out into the sea."
const TEXT_EDGE: String = "Too close to the edge of the map."
const TEXT_ROOM: String = "No room for a ship to dock here."
const TEXT_BLOCKED: String = "Something is in the way."
const TEXT_LENGTH: String = "A pier is 4 to 8 cells long."

static func type() -> BuildingType:
	return load(TYPE_PATH) as BuildingType

# The sea cells the pier covers, from the one beside the shore cell out to the tip.
static func cells_for(shore: Vector2i, dir: int, length: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k in range(1, length + 1):
		out.append(shore + Vector2i(0, dir * k))
	return out

# The blueprint's origin: the middle of the shore cell's edge that faces the sea.
static func origin_for(shore: Vector2i, dir: int) -> Vector2:
	return (Vector2(shore) + Vector2(0.5, 0.5)) * float(TILE) + Vector2(0.0, float(dir) * float(TILE) * 0.5)

# The shore cell and the way out for a pier placed at the cell under the cursor: a shore cell with sea north or south of it, or the sea cell beside one (the pier then starts from that
# shore cell). {} when the cell is neither.
static func candidate(cell: Vector2i) -> Dictionary:
	var kind: int = WaterMap.kind_at_tile(cell)
	if kind == WaterMap.LAND:
		if WaterMap.is_ocean(cell + Vector2i(0, -1)):
			return {"shore": cell, "dir": -1}
		if WaterMap.is_ocean(cell + Vector2i(0, 1)):
			return {"shore": cell, "dir": 1}
		return {}
	if WaterMap.is_ocean(cell):
		if WaterMap.kind_at_tile(cell + Vector2i(0, 1)) == WaterMap.LAND:
			return {"shore": cell + Vector2i(0, 1), "dir": -1}
		if WaterMap.kind_at_tile(cell + Vector2i(0, -1)) == WaterMap.LAND:
			return {"shore": cell + Vector2i(0, -1), "dir": 1}
	return {}

# Is there a pier (a blueprint or a finished one) in the world?
static func existing(tree: SceneTree) -> Node2D:
	for p in tree.get_nodes_in_group("piers"):
		if is_instance_valid(p) and not p.is_queued_for_deletion():
			return p
	return null

# {"ok": bool, "text": why not ("" when it can be built)} for a pier of `length` cells from `shore` heading `dir`. `dock` is DockPlanner.dock_data() of the game's hull anchor ({} = the default one):
# a pier where no ship could lie off its end is refused.
static func check(tree: SceneTree, shore: Vector2i, dir: int, length: int, dock: Dictionary = {}) -> Dictionary:
	var t: BuildingType = type()
	if length < t.pier_min or length > t.pier_max:
		return {"ok": false, "text": TEXT_LENGTH}
	if existing(tree) != null:
		return {"ok": false, "text": TEXT_ONE_ONLY}
	if WaterMap.kind_at_tile(shore) != WaterMap.LAND:
		return {"ok": false, "text": TEXT_SHORE}
	for c in cells_for(shore, dir, length):
		if not WaterMap.is_ocean(c):
			return {"ok": false, "text": TEXT_LAND}
	# the tip keeps off the edge of the map's data
	var tip: Vector2i = shore + Vector2i(0, dir * length)
	var o: Vector2i = WaterMap.origin
	if tip.x < o.x + EDGE_CELLS or tip.x >= o.x + WaterMap.cols - EDGE_CELLS or tip.y < o.y + EDGE_CELLS or tip.y >= o.y + WaterMap.rows - EDGE_CELLS:
		return {"ok": false, "text": TEXT_EDGE}
	# nothing stands on the shore cell where the pier starts
	if Footprints.rect_blocked(tree, Rect2(Vector2(shore) * float(TILE) + Vector2(6.0, 6.0), Vector2(20.0, 20.0))):
		return {"ok": false, "text": TEXT_BLOCKED}
	if dock.is_empty():
		dock = DockPlanner.dock_data(Vector2(62.0, 84.0))
	if not bool(DockPlanner._plan_for(shore, dir, length, dock).get("ok", false)):
		return {"ok": false, "text": TEXT_ROOM}
	return {"ok": true, "text": ""}

# A pier at once (the bug-bash and the self-check): a blueprint, or a finished pier with its cost paid. `dock` as in check(). Returns the Building, or null when the place is not valid.
static func spawn(world: Node, shore: Vector2i, dir: int, length: int, finished: bool = true, dock: Dictionary = {}) -> Node2D:
	var tree: SceneTree = world.get_tree()
	if not bool(check(tree, shore, dir, length, dock)["ok"]):
		return null
	var b: Node2D = (load("res://scenes/Building.tscn") as PackedScene).instantiate()
	b.building_type = type()
	b.pier_shore = shore
	b.pier_dir = dir
	b.pier_length = length
	b.position = origin_for(shore, dir)
	b.name = "Pier"
	world.add_child(b, true)
	if finished:
		b.planks_ready = b.plank_cost
		b.materials_ready = b.materials_cost.duplicate()
		b.finish_building()
	return b

# The first shore cell (reading order) where a pier of `length` can be built, as {"shore", "dir"}; {} when there is none. For tests and the bug-bash.
static func first_site(tree: SceneTree, length: int = 5, near: Vector2 = Vector2.INF) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for y in range(WaterMap.origin.y, WaterMap.origin.y + WaterMap.rows):
		for x in range(WaterMap.origin.x, WaterMap.origin.x + WaterMap.cols):
			var cell := Vector2i(x, y)
			if WaterMap.kind_at_tile(cell) != WaterMap.LAND:
				continue
			for dir in [-1, 1]:
				if WaterMap.is_ocean(cell + Vector2i(0, dir)) and bool(check(tree, cell, dir, length)["ok"]):
					var d: float = 0.0 if near == Vector2.INF else (Vector2(cell) * float(TILE)).distance_to(near)
					if d < best_d:
						best_d = d
						best = {"shore": cell, "dir": dir}
					if near == Vector2.INF:
						return best
	return best
