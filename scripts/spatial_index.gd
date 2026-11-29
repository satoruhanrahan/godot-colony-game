class_name SpatialIndex
extends RefCounted

# THE SPATIAL INDEX: where every thing of the world is, so "what is near here?" never has to look at every thing on the map.
#
# The world is cut into square BUCKETS of 8 x 8 cells (256 px). Per KIND there is a list per bucket. A kind is the name of a node group ("trees", "boulders", "ground_items",
# "colonists" ...: GROUPS below), plus these:
#   "item:<kind>"          the ground items of one type ("item:branch", "item:seed_bag" ...)
#   "logs"                 the delimbed trees, listed where their LOG lies (a log dragged away and dropped is not where its tree is)
#   "felled"               the trees that are down and not yet trimmed
#   "blueprints"           buildings and pit saws that are blueprints now       (queries only: PARTS)
#   "storage_containers"   toolboxes, crates and storages                       (queries only)
#   "houses"               finished or planned buildings with beds in them      (queries only)
#   water edge cells       the cells of water that touch something else, per kind of water (the water section below)
# What stands in a room or in the mine (BuildingInterior.is_interior_point: off the map's right edge) is listed apart, not in buckets: the rooms are few and small.
#
# KEEPING IT CURRENT: one function each. A thing calls SpatialIndex.track(self) at the end of its _ready (it is removed by itself when it leaves the tree, and put back if it
# comes in again), SpatialIndex.moved(self) from its _notification when it moves, and SpatialIndex.refresh(self) when its groups or its type change. A log that is dragged
# calls SpatialIndex.log_moved(trunk) (log_dragger.gd). A group a thing has LEFT needs no call: every query asks the node. check(tree) compares the whole index with a full
# scan of the groups and says what differs (the self-check runs it; nothing in the game does).
#
# ORDER: query results are in scene-tree order, the order get_nodes_in_group gives, and among equally near things the first in that order wins, so an answer from here is
# the same as the old "look at all of them" answer.
#
# THE DEBUG SWITCH full_scan makes every converted lookup do what it did before (all of the group, the whole map). It and the *_scan functions beside the converted
# lookups are there to compare old and new; once that is no longer wanted they can all be deleted.

const WaterMapLib = preload("res://scripts/water_map.gd")
const Rooms = preload("res://scripts/building_interior.gd")

const BUCKET_CELLS: int = 8
const BUCKET: float = 256.0
# A solid thing whose footprint or collision reaches farther than this from its origin (a pier) is listed apart and looked at by every footprint query.
const SOLID_REACH: float = 64.0
# The kinds in which such a thing can be (a pier is a building that is not solid).
const FAR_KINDS: Array[String] = ["build_blockers", "buildings"]
const NONE_CELL: Vector2i = Vector2i(-9999, -9999)

const GROUPS: Array[String] = [
	"trees", "boulders", "large_stones", "ground_items", "hammers", "shovels", "axes", "saw_blades", "plank_piles", "bundle_piles", "baskets", "dough_boards", "toolboxes",
	"tables", "forges", "grinding_stones", "campfires", "clay_deposits", "clay_pits", "fire_works", "crates", "storages", "sawmills", "pit_saws", "buildings",
	"build_blockers", "beds", "rocky_mounds", "mine_entrances", "colonists", "grass_patches", "berry_bushes", "torches",
]
const PARTS: Dictionary = {"blueprints": ["buildings", "pit_saws"], "storage_containers": ["toolboxes", "crates", "storages"], "houses": ["buildings"], "stones": ["large_stones"]}

# The three sorts of water the edge lists are kept for.
const ANY_WATER: int = 0
const SHALLOW_WATER: int = 1
const OCEAN: int = 2

static var _world: SpatialIndex = null
# The debug switch (see above).
static var full_scan: bool = false
# What the lookups looked at since the game began: buckets and water cells, and objects. The self-check takes the difference over a frame.
static var cells_visited: int = 0
static var objects_visited: int = 0

var _entries: Dictionary = {}   # instance id -> {"node": Node2D, "keys": {kind -> bucket}, "inside": {kind -> bool}}
var _buckets: Dictionary = {}   # kind -> {bucket -> {id -> node}}
var _inside: Dictionary = {}    # kind -> {id -> node}
var _all: Dictionary = {}       # kind -> {id -> node}
var _big: Dictionary = {}       # id -> node: the far-reaching solid things
var _trunks: Dictionary = {}    # trunk instance id -> tree

# --- The one index of the running game -------------------------------------------------------------------------------------------------------------------------------

static func world() -> SpatialIndex:
	if _world == null:
		_world = SpatialIndex.new()
	return _world

# A thing of the world has appeared (call at the end of _ready, after its groups).
static func track(node: Node2D) -> void:
	var w: SpatialIndex = world()
	node.set_notify_local_transform(true)
	if not node.tree_exiting.is_connected(w.remove):
		node.tree_exiting.connect(w.remove.bind(node))
		node.tree_entered.connect(w.add.bind(node))
	w.add(node)

# It moved (from its _notification, NOTIFICATION_LOCAL_TRANSFORM_CHANGED).
static func moved(node: Node2D) -> void:
	if _world != null:
		_world.move(node)

# Its groups or its type changed.
static func refresh(node: Node2D) -> void:
	if _world != null and _world._entries.has(node.get_instance_id()):
		_world.add(node)

# A dragged log has moved: its tree's "logs" place follows it.
static func log_moved(trunk: Node2D) -> void:
	if _world != null and trunk != null:
		var tree_node = _world._trunks.get(trunk.get_instance_id())
		if tree_node != null and is_instance_valid(tree_node):
			_world.move(tree_node)

# --- Add, remove, move ------------------------------------------------------------------------------------------------------------------------------------------------

static func bucket_of(pos: Vector2) -> Vector2i:
	return Vector2i(floori(pos.x / BUCKET), floori(pos.y / BUCKET))

static func kinds_of(node: Node) -> Array[String]:
	var out: Array[String] = []
	for g in node.get_groups():
		var s: String = String(g)
		if GROUPS.has(s):
			out.append(s)
	if out.has("ground_items") and "kind" in node:
		out.append("item:%s" % node.kind)
	if out.has("trees") and node.is_delimbed():
		out.append("logs")
	if out.has("trees") and node.is_felled():
		out.append("felled")
	return out

static func place_of(node: Node2D, kind: String) -> Vector2:
	if kind == "logs":
		var trunk: Node2D = node.log_node()
		if trunk != null:
			return trunk.global_position
	return node.global_position

# How far the ground this solid thing covers reaches from its origin.
static func solid_reach(node: Node2D) -> float:
	var p: Vector2 = node.global_position
	var rect: Rect2 = Footprints.blocker_rect(node)
	var shape: CollisionShape2D = node.get_node_or_null("Collision/Shape")
	if shape != null and shape.shape is RectangleShape2D:
		rect = rect.merge(Rect2(shape.global_position - shape.shape.size * 0.5, shape.shape.size))
	return maxf(maxf(p.x - rect.position.x, rect.end.x - p.x), maxf(p.y - rect.position.y, rect.end.y - p.y))

func add(node: Node2D) -> void:
	var id: int = node.get_instance_id()
	if _entries.has(id):
		_drop(node)
	var entry: Dictionary = {"node": node, "keys": {}, "inside": {}}
	_entries[id] = entry
	for kind in kinds_of(node):
		_list(entry, id, kind, place_of(node, kind))
		if FAR_KINDS.has(kind) and solid_reach(node) > SOLID_REACH:
			_big[id] = node
		if kind == "logs" and node.log_node() != null:
			_trunks[node.log_node().get_instance_id()] = node
	# (the navigation grid hears of every solid thing through the index of the running game)
	if self == _world:
		NavGrid.world().sync(node)

func _list(entry: Dictionary, id: int, kind: String, pos: Vector2) -> void:
	var inside: bool = Rooms.is_interior_point(pos)
	var bucket: Vector2i = bucket_of(pos)
	entry["keys"][kind] = bucket
	entry["inside"][kind] = inside
	if not _all.has(kind):
		_all[kind] = {}
		_inside[kind] = {}
		_buckets[kind] = {}
	var node: Node2D = entry["node"]
	_all[kind][id] = node
	if inside:
		_inside[kind][id] = node
	else:
		if not _buckets[kind].has(bucket):
			_buckets[kind][bucket] = {}
		_buckets[kind][bucket][id] = node

func _unlist(entry: Dictionary, id: int, kind: String) -> void:
	_all[kind].erase(id)
	if entry["inside"][kind]:
		_inside[kind].erase(id)
	else:
		var bucket: Vector2i = entry["keys"][kind]
		var cell: Dictionary = _buckets[kind][bucket]
		cell.erase(id)
		if cell.is_empty():
			_buckets[kind].erase(bucket)

func remove(node: Node2D) -> void:
	_drop(node)
	if self == _world:
		NavGrid.world().forget(node)

# Out of the lists (the grid is not told: add() puts it straight back).
func _drop(node: Node2D) -> void:
	var id: int = node.get_instance_id()
	var entry = _entries.get(id)
	if entry == null:
		return
	for kind in entry["keys"]:
		_unlist(entry, id, kind)
	_entries.erase(id)
	_big.erase(id)
	if entry["keys"].has("logs"):
		for trunk_id in _trunks.keys():
			if _trunks[trunk_id] == node:
				_trunks.erase(trunk_id)

func move(node: Node2D) -> void:
	var id: int = node.get_instance_id()
	var entry = _entries.get(id)
	if entry == null:
		return
	for kind in entry["keys"]:
		var pos: Vector2 = place_of(node, kind)
		if bucket_of(pos) != entry["keys"][kind] or Rooms.is_interior_point(pos) != entry["inside"][kind]:
			_unlist(entry, id, kind)
			_list(entry, id, kind, pos)
	# (a solid thing that moves or turns, however little, blocks somewhere else)
	if self == _world and (entry["keys"].has("trees") or entry["keys"].has("build_blockers")):
		NavGrid.world().sync(node)

func size_of(kind: String) -> int:
	return _all[kind].size() if _all.has(kind) else 0

# --- Queries ------------------------------------------------------------------------------------------------------------------------------------------------------------

# Is a listed node still one of that kind?
static func _still(node: Node, kind: String) -> bool:
	if kind.begins_with("item:"):
		return node.is_in_group("ground_items")
	if kind == "logs":
		return node.is_in_group("trees") and node.is_delimbed()
	if kind == "felled":
		return node.is_in_group("trees") and node.is_felled()
	return node.is_in_group(kind)

static func _part_ok(node: Node, asked: String) -> bool:
	if asked == "blueprints":
		return node.has_method("is_blueprint") and node.is_blueprint()
	if asked == "houses":
		return "capacity" in node and node.capacity > 0
	return true

# Puts into `out` (id -> node) the nodes of one kind whose place is inside the rectangle (edges included).
func _collect(kind: String, rect: Rect2, out: Dictionary) -> void:
	if not _all.has(kind):
		return
	var a: Vector2i = bucket_of(rect.position)
	var b: Vector2i = bucket_of(rect.end)
	var grid: Dictionary = _buckets[kind]
	# (a rectangle with more buckets than there are things: look at the things)
	if (b.x - a.x + 1) * (b.y - a.y + 1) > _all[kind].size() + 16:
		_take(_all[kind], kind, rect, out)
		return
	for by in range(a.y, b.y + 1):
		for bx in range(a.x, b.x + 1):
			cells_visited += 1
			var cell = grid.get(Vector2i(bx, by))
			if cell != null:
				_take(cell, kind, rect, out)
	if not _inside[kind].is_empty() and Rooms.is_interior_point(rect.end):
		_take(_inside[kind], kind, rect, out)

func _take(from: Dictionary, kind: String, rect: Rect2, out: Dictionary) -> void:
	var lo: Vector2 = rect.position
	var hi: Vector2 = rect.end
	for id in from:
		objects_visited += 1
		var node: Node2D = from[id]
		if not _still(node, kind):
			continue
		var p: Vector2 = place_of(node, kind)
		if p.x >= lo.x and p.x <= hi.x and p.y >= lo.y and p.y <= hi.y:
			out[id] = node

# Past this many found, and with the group not many times larger, the found are taken from the group in its own order instead of being sorted.
const SORT_UP_TO: int = 24

static func _in_group_order(tree: SceneTree, group: String, found: Dictionary) -> Array:
	if found.size() > SORT_UP_TO and tree.get_node_count_in_group(group) < found.size() * 8:
		return tree.get_nodes_in_group(group).filter(func(n: Node) -> bool: return found.has(n.get_instance_id()))
	return _tree_order(found.values())

static func _tree_order(nodes: Array) -> Array:
	if nodes.size() > 1:
		nodes.sort_custom(func(a: Node, b: Node) -> bool: return b.is_greater_than(a))
	return nodes

# The things of a kind whose place is inside the rectangle, in tree order (unless the caller only asks "is there one": ordered false).
func query_rect(kind: String, rect: Rect2, ordered: bool = true) -> Array:
	var found: Dictionary = {}
	for k in PARTS.get(kind, [kind]):
		_collect(k, rect.abs(), found)
	var out: Array = found.values()
	if PARTS.has(kind):
		out = out.filter(func(n) -> bool: return _part_ok(n, kind))
	return _tree_order(out) if ordered else out

# The things of a kind within `radius` px of a point (the distance to their place), in tree order.
func query_radius(kind: String, center: Vector2, radius: float, ordered: bool = true) -> Array:
	var out: Array = []
	var names: Array = PARTS.get(kind, [kind])
	for n in query_rect(kind, Rect2(center - Vector2(radius, radius), Vector2(radius, radius) * 2.0), ordered):
		var pos: Vector2 = place_of(n, names[0] if names.size() == 1 else "")
		if pos.distance_to(center) <= radius:
			out.append(n)
	return out

# The nearest thing of a kind within `max_radius` px that passes `filter` (and, with `claimant`, that nobody else has claimed), or null. Equally near: the first in tree order.
func nearest(kind: String, center: Vector2, max_radius: float = INF, filter: Callable = Callable(), claimant = null) -> Node2D:
	var limit: float = INF if max_radius == INF else max_radius * max_radius
	var cost := func(_n: Node, pos: Vector2) -> float: return center.distance_squared_to(pos)
	var accept := func(n: Node) -> bool:
		if PARTS.has(kind) and not _part_ok(n, kind):
			return false
		if filter.is_valid() and not filter.call(n):
			return false
		return claimant == null or not claimed_by_other(n, claimant)
	var best: Node2D = least(PARTS.get(kind, [kind]), center, cost, 0.0, true, accept, max_radius)
	if best != null and center.distance_squared_to(place_of(best, kind)) > limit:
		return null
	return best

# Has somebody other than `who` claimed or reserved this thing?
static func claimed_by_other(node: Node, who) -> bool:
	for prop in ["claimed_by", "log_claimed_by"]:
		if prop in node:
			var holder = node.get(prop)
			if holder != null and is_instance_valid(holder) and holder != who:
				return true
	for meta in [&"claimed_by", &"tool_reserved_by"]:
		if node.has_meta(meta):
			var other = node.get_meta(meta)
			if other != null and is_instance_valid(other) and other != who:
				return true
	return false

# THE RING SEARCH. The thing of these kinds with the least `cost(node, place)`, looking outwards from `origin` bucket ring by bucket ring and stopping at the first ring that cannot
# beat what was found. The cost must grow with the distance from `origin`: at least base + distance, or the distance squared (`squared`). Ties: the first in tree order.
# `accept(node)` filters; rings farther than `max_radius` px are not looked at. What stands in rooms is always looked at (its cost is whatever `cost` says).
func least(kinds: Array, origin: Vector2, cost: Callable, base: float, squared: bool, accept: Callable = Callable(), max_radius: float = INF) -> Node2D:
	var ranked := Ranked.new(self, origin, cost, base, squared)
	ranked.max_radius = max_radius
	for kind in kinds:
		ranked.add_kind(kind, accept)
	var group: Array = ranked.next_group()
	if group.is_empty():
		return null
	var best: Node2D = group[0]["node"]
	for i in range(1, group.size()):
		if best.is_greater_than(group[i]["node"]):
			best = group[i]["node"]
	return best

# Candidates handed out in order of growing cost, found ring by ring only as far as is asked for.
class Ranked extends RefCounted:
	var index: SpatialIndex
	var origin: Vector2
	var cost: Callable
	var base: float
	var squared: bool
	var max_radius: float = INF
	var yielded: int = 0
	var _peeked: Array = []
	var _sources: Array = []    # [kind, accept, tag]
	var _pending: Array = []    # {"node", "tag", "pos", "cost"}
	var _extra: Array = []
	var _ring: int = -1
	var _left: int = 0          # things in buckets not looked at yet
	var _started: bool = false
	var _centre: Vector2i

	func _init(of: SpatialIndex, from: Vector2, cost_of: Callable, base_cost: float, is_squared: bool) -> void:
		index = of
		origin = from
		cost = cost_of
		base = base_cost
		squared = is_squared
		_centre = SpatialIndex.bucket_of(from)

	func add_kind(kind: String, accept: Callable = Callable(), tag = null) -> void:
		_sources.append([kind, accept, tag])

	# A candidate that is not looked up in the index (what the mine offers; the things of a list of marks): it takes part from the start.
	func add_extra(node: Node2D, tag, pos: Vector2) -> void:
		_extra.append({"node": node, "tag": tag, "pos": pos})

	func _consider(node: Node2D, source: Array) -> void:
		SpatialIndex.objects_visited += 1
		var kind: String = source[0]
		if not SpatialIndex._still(node, kind):
			return
		var accept: Callable = source[1]
		if accept.is_valid() and not accept.call(node):
			return
		var pos: Vector2 = SpatialIndex.place_of(node, kind)
		_pending.append({"node": node, "tag": source[2], "pos": pos, "cost": cost.call(node, pos)})

	func _start() -> void:
		_started = true
		for e in _extra:
			_pending.append({"node": e["node"], "tag": e["tag"], "pos": e["pos"], "cost": cost.call(e["node"], e["pos"])})
		for source in _sources:
			var kind: String = source[0]
			if not index._all.has(kind):
				continue
			for node in index._inside[kind].values():
				_consider(node, source)
			_left += index._all[kind].size() - index._inside[kind].size()

	func _expand() -> void:
		_ring += 1
		var r: int = _ring
		# (a ring with more buckets than things left: take all that is left at once)
		if r > 0 and 8 * r > _left + 8:
			for source in _sources:
				var kind: String = source[0]
				if not index._all.has(kind):
					continue
				for bucket in index._buckets[kind]:
					if maxi(absi(bucket.x - _centre.x), absi(bucket.y - _centre.y)) >= r:
						for node in index._buckets[kind][bucket].values():
							_consider(node, source)
			_left = 0
			return
		for dy in range(-r, r + 1):
			var step: int = 1 if absi(dy) == r or r == 0 else 2 * r
			for dx in range(-r, r + 1, step):
				var bucket := _centre + Vector2i(dx, dy)
				SpatialIndex.cells_visited += 1
				for source in _sources:
					var kind: String = source[0]
					if not index._all.has(kind):
						continue
					var cell = index._buckets[kind].get(bucket)
					if cell != null:
						_left -= cell.size()
						for node in cell.values():
							_consider(node, source)

	# Is there anything (left)? What it finds is kept for the next next_group().
	func has_any() -> bool:
		if _peeked.is_empty():
			_peeked = next_group()
		return not _peeked.is_empty()

	# Every candidate that shares the least cost not yet handed out; [] when there are no more.
	func next_group() -> Array:
		if not _peeked.is_empty():
			var kept: Array = _peeked
			_peeked = []
			return kept
		if not _started:
			_start()
		while true:
			var reach: float = _ring * SpatialIndex.BUCKET
			var exhausted: bool = _left <= 0 or (max_radius < INF and _ring >= 0 and reach > max_radius)
			if not _pending.is_empty():
				var low: float = _pending[0]["cost"]
				for c in _pending:
					low = minf(low, c["cost"])
				# (whatever is still unseen is at least `reach` away: it can neither beat nor equal a cost under that)
				var bound: float = reach * reach if squared else base + reach
				if exhausted or (_ring >= 0 and low < bound - 0.001):
					var out: Array = []
					var rest: Array = []
					for c in _pending:
						(out if c["cost"] == low else rest).append(c)
					_pending = rest
					yielded += out.size()
					return out
			elif exhausted:
				return []
			_expand()
		return []

# TRIES THE CANDIDATES IN ORDER OF COST and returns what the first successful `attempt(candidate)` returns (null: none). The order is the order sorting all of them gives.
# Where two are exactly equally costly only the sorted whole list says which comes first, so `everything()` (the old way: all of them, sorted) settles it from there on.
static func first_that(ranked: Ranked, everything: Callable, attempt: Callable):
	var tried: Dictionary = {}
	while true:
		var group: Array = ranked.next_group()
		if group.is_empty():
			return null
		if group.size() > 1:
			for cand in everything.call():
				if not tried.has([cand["node"], cand.get("tag")]):
					var late = attempt.call(cand)
					if late != null:
						return late
			return null
		var result = attempt.call(group[0])
		if result != null:
			return result
		tried[[group[0]["node"], group[0].get("tag")]] = true
	return null

# --- Convenient forms for the game's lookups ------------------------------------------------------------------------------------------------------------------------------

# A whole group that is still looked through every frame (small ones: they grow with the settlement, not with the map), counted like every other lookup.
static func counted(nodes: Array) -> Array:
	objects_visited += nodes.size()
	return nodes

# The nodes of a group that matter to something looking at these points: all those within `reach` px (a square) of any of them, and every far-reaching solid thing; in tree
# order. With no points, or with the debug switch, the whole group.
static func near(tree: SceneTree, group: String, points: Array, reach: float) -> Array:
	if full_scan or points.is_empty():
		var all: Array = tree.get_nodes_in_group(group)
		objects_visited += all.size()
		return all
	var w: SpatialIndex = world()
	var found: Dictionary = {}
	for p in points:
		w._collect(group, Rect2(p - Vector2(reach, reach), Vector2(reach, reach) * 2.0), found)
	for id in w._big:
		if w._big[id].is_in_group(group):
			found[id] = w._big[id]
	return _in_group_order(tree, group, found)

# The delimbed trees near the points BY THEIR LOGS and the trees near them by their stumps, in tree order (the candidates "tree" and "log" of the prompts).
static func trees_and_logs_near(tree: SceneTree, points: Array, reach: float) -> Array:
	if full_scan or points.is_empty():
		var all: Array = tree.get_nodes_in_group("trees")
		objects_visited += all.size()
		return all
	var w: SpatialIndex = world()
	var found: Dictionary = {}
	for p in points:
		var rect := Rect2(p - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
		w._collect("trees", rect, found)
		w._collect("logs", rect, found)
	return _in_group_order(tree, "trees", found)

# The nodes of a group near a rectangle, grown by `margin`, far-reaching solid things included: for "does anything here ...?" (in no particular order).
static func around(tree: SceneTree, group: String, rect: Rect2, margin: float) -> Array:
	if full_scan:
		var all: Array = tree.get_nodes_in_group(group)
		objects_visited += all.size()
		return all
	var w: SpatialIndex = world()
	var found: Dictionary = {}
	w._collect(group, rect.abs().grow(margin), found)
	for id in w._big:
		if w._big[id].is_in_group(group):
			found[id] = w._big[id]
	return found.values()

# The ground items of these types, in tree order (what filtering the whole "ground_items" group by type gave).
static func items(tree: SceneTree, types: Array) -> Array:
	if full_scan:
		var all: Array = tree.get_nodes_in_group("ground_items")
		objects_visited += all.size()
		return all.filter(func(i) -> bool: return types.has(i.kind))
	var w: SpatialIndex = world()
	var out: Array = []
	for t in types:
		var kind: String = "item:%s" % t
		if w._all.has(kind):
			for node in w._all[kind].values():
				objects_visited += 1
				if node.is_in_group("ground_items"):
					out.append(node)
	return _tree_order(out)

# The delimbed trees, in tree order (the only trees that can have a log to take).
static func delimbed_trees(tree: SceneTree) -> Array:
	if full_scan:
		var all: Array = tree.get_nodes_in_group("trees")
		objects_visited += all.size()
		return all.filter(func(t) -> bool: return t.is_delimbed())
	var w: SpatialIndex = world()
	var out: Array = []
	if w._all.has("logs"):
		for node in w._all["logs"].values():
			objects_visited += 1
			if _still(node, "logs"):
				out.append(node)
	return _tree_order(out)

# --- What is on the screen -------------------------------------------------------------------------------------------------------------------------------------------------

# How far past the screen's edge still counts (a mark over a thing just off it), before rounding out to whole buckets.
const VIEW_MARGIN: float = 64.0

# The buckets on the screen, as one rectangle of the world. (With the debug switch: everywhere.)
static func view_rect(viewport: Viewport) -> Rect2:
	if full_scan:
		return Rect2(-1.0e7, -1.0e7, 2.0e7, 2.0e7)
	var shown: Rect2 = (viewport.get_canvas_transform().affine_inverse() * Rect2(Vector2.ZERO, viewport.get_visible_rect().size)).grow(VIEW_MARGIN)
	var a: Vector2 = Vector2(bucket_of(shown.position)) * BUCKET
	var b: Vector2 = Vector2(bucket_of(shown.end) + Vector2i.ONE) * BUCKET
	return Rect2(a, b - a)

# The nodes of a group in a rectangle, and the far-reaching solid things (whose origin may be outside it while part of them is inside), in tree order.
static func visible_nodes(tree: SceneTree, group: String, view: Rect2) -> Array:
	if full_scan:
		var all: Array = tree.get_nodes_in_group(group)
		objects_visited += all.size()
		return all
	return near(tree, group, [view.get_center()], maxf(view.size.x, view.size.y) * 0.5).filter(func(n) -> bool: return view.has_point(n.global_position) or world()._big.has(n.get_instance_id()))

# Is any tree down and not yet trimmed?
static func any_felled(tree: SceneTree) -> bool:
	if full_scan:
		return tree.get_nodes_in_group("trees").any(func(t) -> bool: return t.is_felled())
	var w: SpatialIndex = world()
	if w._all.has("felled"):
		for node in w._all["felled"].values():
			objects_visited += 1
			if _still(node, "felled"):
				return true
	return false

# --- Water edge cells --------------------------------------------------------------------------------------------------------------------------------------------------------

static var _water_version: int = -1
static var _edges: Array = [{}, {}, {}]   # per sort of water: bucket -> Array of cells
static var _fresh: Dictionary = {}        # bucket -> Array of [place in WaterMap.creek_tiles, cell]
static var _span: Rect2i = Rect2i()       # the buckets the map covers

static func is_water_of(cell: Vector2i, sort: int) -> bool:
	var kind: int = WaterMapLib.kind_at_tile(cell)
	if sort == SHALLOW_WATER:
		return kind == WaterMapLib.SHALLOW
	if sort == OCEAN:
		return WaterMapLib.blocks_kind(kind)
	return kind != WaterMapLib.LAND

static func _cell_bucket(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(float(cell.x) / BUCKET_CELLS), floori(float(cell.y) / BUCKET_CELLS))

static func _in_map(cell: Vector2i) -> bool:
	return Rect2i(WaterMapLib.origin, Vector2i(WaterMapLib.cols, WaterMapLib.rows)).has_point(cell)

# The edge lists, made again only when the map's water changes (WaterMap.version). Making them looks at every cell: once per change, never per frame.
static func _water() -> void:
	if _water_version == WaterMapLib.version:
		return
	_water_version = WaterMapLib.version
	_edges = [{}, {}, {}]
	_fresh = {}
	if not WaterMapLib.active:
		_span = Rect2i()
		return
	var first: Vector2i = _cell_bucket(WaterMapLib.origin)
	var last: Vector2i = _cell_bucket(WaterMapLib.origin + Vector2i(WaterMapLib.cols - 1, WaterMapLib.rows - 1))
	_span = Rect2i(first, last - first + Vector2i.ONE)
	for y in WaterMapLib.rows:
		for x in WaterMapLib.cols:
			var cell := Vector2i(x, y) + WaterMapLib.origin
			for sort in 3:
				if not is_water_of(cell, sort):
					continue
				var edge: bool = false
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						var n := cell + Vector2i(dx, dy)
						if not _in_map(n) or not is_water_of(n, sort):
							edge = true
				if edge:
					var b: Vector2i = _cell_bucket(cell)
					if not _edges[sort].has(b):
						_edges[sort][b] = []
					_edges[sort][b].append(cell)
	for i in WaterMapLib.creek_tiles.size():
		var c: Vector2i = WaterMapLib.creek_tiles[i]
		var fb: Vector2i = _cell_bucket(c)
		if not _fresh.has(fb):
			_fresh[fb] = []
		_fresh[fb].append([i, c])

# Is cell a nearer than the best so far? (Equally near: the first row by row, as the old scan of the whole map had it.)
static func _nearer(d: float, cell: Vector2i, best_d: float, best: Vector2i) -> bool:
	return d < best_d or (d == best_d and (cell.y < best.y or (cell.y == best.y and cell.x < best.x)))

# The cell of this sort of water nearest to a point (by the distance to the cell's rectangle) within `max_px`, or NONE_CELL. Only edge cells and the cells right round the
# point are looked at: any other cell is farther than some edge cell.
static func nearest_water_cell(sort: int, pos: Vector2, max_px: float = INF) -> Vector2i:
	_water()
	if not WaterMapLib.active:
		return NONE_CELL
	var best: Vector2i = NONE_CELL
	var best_d: float = INF
	var here: Vector2i = WaterMapLib.tile_of(pos)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var c := here + Vector2i(dx, dy)
			cells_visited += 1
			if _in_map(c) and is_water_of(c, sort):
				var d: float = WaterMapLib.distance_to_tile(pos, c)
				if _nearer(d, c, best_d, best):
					best_d = d
					best = c
	var centre: Vector2i = bucket_of(pos)
	var last: Vector2i = _span.end - Vector2i.ONE
	var r: int = maxi(0, maxi(maxi(_span.position.x - centre.x, centre.x - last.x), maxi(_span.position.y - centre.y, centre.y - last.y)))
	var far: int = maxi(maxi(absi(centre.x - _span.position.x), absi(centre.x - last.x)), maxi(absi(centre.y - _span.position.y), absi(centre.y - last.y)))
	while r <= far:
		for dy in range(-r, r + 1):
			var step: int = 1 if absi(dy) == r or r == 0 else 2 * r
			for dx in range(-r, r + 1, step):
				var list = _edges[sort].get(centre + Vector2i(dx, dy))
				cells_visited += 1
				if list == null:
					continue
				for c in list:
					cells_visited += 1
					var d: float = WaterMapLib.distance_to_tile(pos, c)
					if _nearer(d, c, best_d, best):
						best_d = d
						best = c
		# (every cell of a farther ring is at least r buckets away)
		if best_d < r * BUCKET or r * BUCKET > max_px:
			break
		r += 1
	return best if best_d <= max_px else NONE_CELL

# The edge cells of a sort of water that can be within `radius` px of somebody in the bucket at `bucket` (for a listener that stays in that bucket).
static func water_edges_around(sort: int, bucket: Vector2i, radius: float) -> Array[Vector2i]:
	_water()
	var out: Array[Vector2i] = []
	var n: int = int(ceilf(radius / BUCKET))
	var lo: Vector2 = Vector2(bucket) * BUCKET
	var hi: Vector2 = lo + Vector2(BUCKET, BUCKET)
	for by in range(bucket.y - n, bucket.y + n + 1):
		for bx in range(bucket.x - n, bucket.x + n + 1):
			cells_visited += 1
			for c in _edges[sort].get(Vector2i(bx, by), []):
				cells_visited += 1
				# (how far the cell is from the nearest point of the bucket)
				var tile: Rect2 = WaterMapLib.tile_rect(c)
				var gap := Vector2(maxf(0.0, maxf(lo.x - tile.end.x, tile.position.x - hi.x)), maxf(0.0, maxf(lo.y - tile.end.y, tile.position.y - hi.y)))
				if gap.length_squared() <= radius * radius:
					out.append(c)
	return out

# The fresh-water cells within `radius` px of a point, in the order of WaterMap.creek_tiles.
static func fresh_cells_within(pos: Vector2, radius: float) -> Array[Vector2i]:
	_water()
	var found: Array = []
	var a: Vector2i = bucket_of(pos - Vector2(radius, radius))
	var b: Vector2i = bucket_of(pos + Vector2(radius, radius))
	a = Vector2i(maxi(a.x, _span.position.x), maxi(a.y, _span.position.y))
	b = Vector2i(mini(b.x, _span.end.x - 1), mini(b.y, _span.end.y - 1))
	for by in range(a.y, b.y + 1):
		for bx in range(a.x, b.x + 1):
			cells_visited += 1
			for e in _fresh.get(Vector2i(bx, by), []):
				cells_visited += 1
				if WaterMapLib.distance_to_tile(pos, e[1]) <= radius:
					found.append(e)
	found.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var out: Array[Vector2i] = []
	for e in found:
		out.append(e[1])
	return out

# --- The debug check: the index against a full scan ------------------------------------------------------------------------------------------------------------------------

# Everything that differs between this index and the groups of the tree ([] when they agree).
func check(tree: SceneTree) -> Array[String]:
	var out: Array[String] = []
	var expected: Dictionary = {}   # kind -> {id -> node}
	for g in GROUPS:
		for node in tree.get_nodes_in_group(g):
			if not node is Node2D:
				continue
			for kind in kinds_of(node):
				if not expected.has(kind):
					expected[kind] = {}
				expected[kind][node.get_instance_id()] = node
	for kind in expected:
		for id in expected[kind]:
			var node: Node2D = expected[kind][id]
			if not _all.has(kind) or not _all[kind].has(id):
				out.append("%s: %s at %s is not listed" % [kind, node.name, node.global_position])
				continue
			# (a log being used up has nowhere to be: nothing asks for it any more)
			if kind == "logs" and (node.log_node() == null or node.log_node().is_queued_for_deletion()):
				continue
			var pos: Vector2 = place_of(node, kind)
			var entry: Dictionary = _entries[id]
			var inside: bool = Rooms.is_interior_point(pos)
			if entry["inside"][kind] != inside or (not inside and not _buckets[kind].get(bucket_of(pos), {}).has(id)):
				out.append("%s: %s is at %s but listed in bucket %s" % [kind, node.name, pos, entry["keys"][kind]])
			if FAR_KINDS.has(kind) and not _big.has(id) and solid_reach(node) > SOLID_REACH + 0.01:
				out.append("%s: %s reaches %d px and is not listed as far-reaching" % [kind, node.name, int(solid_reach(node))])
	for kind in _all:
		for id in _all[kind]:
			var node = _all[kind][id]
			if not is_instance_valid(node):
				out.append("%s: a freed node is still listed" % kind)
			elif not node.is_inside_tree():
				out.append("%s: %s left the tree and is still listed" % [kind, node.name])
		var in_buckets: int = 0
		for bucket in _buckets[kind]:
			in_buckets += _buckets[kind][bucket].size()
		if in_buckets + _inside[kind].size() != _all[kind].size():
			out.append("%s: %d listed, %d in buckets and %d in rooms" % [kind, _all[kind].size(), in_buckets, _inside[kind].size()])
	return out

# The water edge lists against a scan of every cell ([] when they agree).
static func check_water() -> Array[String]:
	var out: Array[String] = []
	_water()
	if not WaterMapLib.active:
		return out
	for sort in 3:
		var listed: Dictionary = {}
		for bucket in _edges[sort]:
			for c in _edges[sort][bucket]:
				listed[c] = true
		var want: int = 0
		for y in WaterMapLib.rows:
			for x in WaterMapLib.cols:
				var cell := Vector2i(x, y) + WaterMapLib.origin
				if not is_water_of(cell, sort):
					continue
				var edge: bool = false
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						if not _in_map(cell + Vector2i(dx, dy)) or not is_water_of(cell + Vector2i(dx, dy), sort):
							edge = true
				if edge:
					want += 1
					if not listed.has(cell):
						out.append("water sort %d: edge cell %s is not listed" % [sort, cell])
		if want != listed.size():
			out.append("water sort %d: %d edge cells listed, %d on the map" % [sort, listed.size(), want])
	return out
