class_name MineSite
extends RefCounted

# THE MINE ENTRANCE THE PLAYER DIGS. The mine does not exist at the start of a game: the island has ROCKY MOUNDS (rocky_mound.gd, WaterMap.mound_cells), and the order 'Dig mine entrance' (the
# shared designation mode, designation_mode.gd, type &"mine") lets the player click one of them - the ONLY place a mine can be dug. That puts a BLUEPRINT on the mound (a Building whose type has
# `mine_site` set, assets/mine_site_type.tres): a colonist (any role: the order is a build task) or a Builder hauls the timber props to it (planks and logs, as for any blueprint), then DIGS with
# the pickaxe (the one-held-item rule, wear as normal) until the entrance stands: the mound is replaced by the MineEntrance (its origin is the same: the bottom-centre of the 2 x 1 footprint), and
# the underground map is made then (build_mine with a seed made from the island seed and the mound's cell). The entrance is on the mound's OPEN SIDE, the south: the two cells in front of it must
# be free open ground. Only ONE mine at a time. Cancelling the colonist's job leaves the site and what was delivered where they are.
#
# THE MINING STAR: MINE_REQUIRES_STAR = true would make the order (and the mine) wait for Unlocks.is_unlocked("star_mining"). It is off: the mine is open from the start.

const WaterMap = preload("res://scripts/water_map.gd")

const MINE_REQUIRES_STAR: bool = false
const TYPE_PATH: String = "res://assets/mine_site_type.tres"
const TILE: int = 32
const TEXT_EXISTS: String = "A mine already exists."
const TEXT_MOUND: String = "Needs a rocky mound."
const TEXT_BLOCKED: String = "The mound's open side is blocked."
const TEXT_STAR: String = "The mine is not unlocked yet."
# What the blueprint is called while it is being made (the finished one is MineEntrance.NAME_TEXT).
const BLUEPRINT_NAME: String = "Mine entrance (blueprint)"
const TEXT_ORDERED: String = "Mine entrance planned: the props are hauled to it, then it is dug"
const TEXT_COLONIST_DIGS: String = "The entrance is dug with a pickaxe, by a colonist."
const NONE: Vector2i = Vector2i(-9999, -9999)

static func type() -> BuildingType:
	return load(TYPE_PATH) as BuildingType

static func allowed() -> bool:
	return not MINE_REQUIRES_STAR or Unlocks.is_unlocked("star_mining")

# The mine that exists (a finished entrance) or the site that is being dug, or null.
static func existing(tree: SceneTree) -> Node2D:
	for e in tree.get_nodes_in_group("mine_entrances"):
		if is_instance_valid(e) and not e.is_queued_for_deletion():
			return e
	for s in tree.get_nodes_in_group("mine_sites"):
		if is_instance_valid(s) and not s.is_queued_for_deletion():
			return s
	return null

# Why the order cannot be given at all now ("" = it can): a mine or a site exists already, or the Mining star is not unlocked.
static func availability(tree: SceneTree) -> String:
	if not allowed():
		return TEXT_STAR
	if existing(tree) != null:
		return TEXT_EXISTS
	return ""

# The blueprint standing on the mound at `cell`, or null.
static func site_at(tree: SceneTree, cell: Vector2i) -> Node2D:
	for s in tree.get_nodes_in_group("mine_sites"):
		if is_instance_valid(s) and not s.is_queued_for_deletion() and s.site_cell == cell:
			return s
	return null

# The two cells of the footprint a site at `cell` (its left cell) covers.
static func face_cells(cell: Vector2i) -> Array[Vector2i]:
	return [cell, cell + Vector2i(1, 0)]

# The blueprint's origin (and the entrance's, and the mound's): the bottom-centre of the 2 x 1 footprint.
static func origin_for(cell: Vector2i) -> Vector2:
	return RockyMound.origin_for(cell)

# The mine's seed: from the island seed and the mound's cell, so the same island and the same mound always give the same mine, and another mound another mine.
static func seed_for(island_seed: int, cell: Vector2i) -> int:
	return absi(int(island_seed) * 1000003 + cell.x * 7919 + cell.y * 104729 + 17)

# {"ok": bool, "text": why not}: the cell must be the left cell of a rocky mound whose open side (the two cells below it) is free open ground: dry land, no mound, no boulder, nothing standing on it.
static func check(tree: SceneTree, cell: Vector2i) -> Dictionary:
	var why: String = availability(tree)
	if why != "":
		return {"ok": false, "text": why}
	if not WaterMap.mound_cells.has(cell):
		return {"ok": false, "text": TEXT_MOUND}
	var front := Rect2(Vector2(float(cell.x * TILE), float((cell.y + 1) * TILE)), Vector2(float(2 * TILE), float(TILE)))
	for dx in 2:
		var f: Vector2i = cell + Vector2i(dx, 1)
		if WaterMap.is_mound_cell(f) or WaterMap.boulder_cells.has(f) or WaterMap.kind_at_tile(f) != WaterMap.LAND:
			return {"ok": false, "text": TEXT_BLOCKED}
	if Footprints.rect_blocked(tree, front.grow(-2.0)):
		return {"ok": false, "text": TEXT_BLOCKED}
	return {"ok": true, "text": ""}

# THE ONE WAY THE ORDER IS GIVEN (the order panel, the Build menu's marking and a rocky mound's own panel): the site is placed on the mound at `cell` and added to the build task of `who`
# (a colonist, or the shared "Anyone"). {"ok", "text", "site"}.
static func order(tree: SceneTree, cell: Vector2i, who) -> Dictionary:
	if who != null and who.has_method("scared_refusal") and who.scared_refusal() != "":
		return {"ok": false, "text": who.scared_refusal(), "site": null}
	var r: Dictionary = check(tree, cell)
	if not bool(r["ok"]):
		return {"ok": false, "text": r["text"], "site": null}
	var colony: Node = tree.get_first_node_in_group("colony")
	if colony == null or who == null:
		return {"ok": false, "text": TEXT_BLOCKED, "site": null}
	var site: Node2D = spawn(colony.get_parent(), cell, false)
	if site == null:
		return {"ok": false, "text": TEXT_BLOCKED, "site": null}
	who.orders.ensure_task(&"build")["blueprints"].append(site)
	var marks: Node = tree.get_first_node_in_group("designation_mode")
	if marks != null:
		marks._watch(site)
	AudioManager.play("blueprint_place", site.position)
	return {"ok": true, "text": TEXT_ORDERED, "site": site}

# How long a rested colonist digs at it, in seconds (the blows of the type, one second of the pickaxe each, at a colonist's working pace).
static func dig_seconds(tree: SceneTree) -> int:
	var WorkActions = load("res://scripts/work_actions.gd")
	var colony: Node = tree.get_first_node_in_group("colony")
	var pace: float = colony.friend_work_efficiency if colony != null else 0.8
	return ceili(float(type().dig_hits) * WorkActions.seconds(&"mining", null) / maxf(0.1, pace))

# "Needs 4 planks and 2 logs, then about 38 seconds of digging with a pickaxe."
static func cost_line(tree: SceneTree) -> String:
	var t: BuildingType = type()
	return "Needs %d planks and %d logs, then about %d seconds of digging with a pickaxe." % [t.plank_cost, int(t.materials.get("log", 0)), dig_seconds(tree)]

# The mound (its left cell) the cursor cell asks for: either of its two cells. NONE when the cell is no mound's.
static func candidate(cell: Vector2i) -> Vector2i:
	var m: Vector2i = WaterMap.mound_at_cell(cell)
	return NONE if m == WaterMap.NO_CELL else m

# A site at `cell` at once: a blueprint, or (`finished`) with everything delivered and dug, so the entrance stands and the mine is made (the bug-bash and the self-check). Null when it is not valid.
static func spawn(world: Node, cell: Vector2i, finished: bool = false) -> Node2D:
	if not bool(check(world.get_tree(), cell)["ok"]):
		return null
	var b: Node2D = (load("res://scenes/Building.tscn") as PackedScene).instantiate()
	b.building_type = type()
	b.site_cell = cell
	b.position = origin_for(cell)
	b.name = "MineSite"
	world.add_child(b, true)
	if finished:
		b.planks_ready = b.plank_cost
		b.materials_ready = b.materials_cost.duplicate()
		b.dig_count = b.DIG_HITS
		b.finish_building()
	return b

# The first mound (in the island's order) that a mine can be dug into, or NONE.
static func first_site(tree: SceneTree) -> Vector2i:
	for c in WaterMap.mound_cells:
		if bool(check(tree, c)["ok"]):
			return c
	return NONE

# Every mound that can take a mine now.
static func valid_sites(tree: SceneTree) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in WaterMap.mound_cells:
		if bool(check(tree, c)["ok"]):
			out.append(c)
	return out

# --- THE BLUEPRINT'S DRESSING (children of the site, gone with it) --------------------------------------------------------------------------

# The digging bar: the same thin bar the mine draws over a cell being dug (MineInterior.DigBar), on the foot of the mound. It shows from the first blow until the entrance stands: bright while
# somebody is striking, paler when the digging is left unfinished.
class DigProgress extends Node2D:
	const BAR: Rect2 = Rect2(-20.0, -6.0, 40.0, 3.0)
	const ACTIVE_SECONDS: float = 3.0
	var site: Node2D = null
	var _since_blow: float = 1000.0

	func struck() -> void:
		_since_blow = 0.0
		queue_redraw()

	func shown() -> bool:
		return site != null and site.dig_count > 0 and site.state != site.State.BUILT

	func share() -> float:
		return clampf(float(site.dig_count) / float(maxi(1, site.DIG_HITS)), 0.0, 1.0) if site != null else 0.0

	func active() -> bool:
		return _since_blow < ACTIVE_SECONDS

	func _process(delta: float) -> void:
		_since_blow += delta
		queue_redraw()

	func _draw() -> void:
		if shown():
			MineInterior.DigBar.draw_bar(self, BAR, share(), 1.0, active())

