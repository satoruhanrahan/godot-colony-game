class_name NavGrid
extends RefCounted

# THE NAVIGATION GRID: which solid things stand where, kept all the time, so a walk is planned from what lies along its way and never from everything on the map.
#
# WALKING IS FREE MOVEMENT, NOT CELL TO CELL. A walk is a few points joined by straight legs: straight at the goal, and round the corners of any solid rectangle in the way (the
# rule of Footprints.path_around, which this follows to the letter: route() gives the same points it gave from every rectangle on the map). The grid's cells (32 px) only say
# which solid things to look at: those listed in the cells a leg passes through. A finer A* grid (AStarGrid2D, 8 px, 8 directions, no cutting of corners) is made for the
# neighbourhood of a walk only when the corner rule's way would still cross something solid; its path is pulled straight.
#
# What is solid: the collision rectangle (Collision/Shape) of everything in "build_blockers" and "trees" while its shape is on. Terrain: the sea blocks (WaterMap, whose own
# 16 px grid routes a walk round it) and the creek only slows walking, so there are no cell costs. One grid holds the island and the rooms of buildings (they lie at their own
# coordinates far off the map); the mine has its own grid of floor cells (mine_interior.gd) with its own version.
#
# KEEPING IT CURRENT: one function, sync(node). The SpatialIndex calls it for every solid thing that appears, moves or changes its groups, and forget(node) when one leaves;
# whoever switches a collision shape on or off calls NavGrid.touch(node). Queries ask each listed thing what it blocks NOW, so the grid can only say too much, never wrong.
# check(tree) compares the grid with a recomputation from the groups. Every change raises `version` and marks the regions it touched, which is how a walker knows that his way
# has changed.

const WaterMapLib = preload("res://scripts/water_map.gd")

const CELL: float = 32.0
# Every solid is listed in the cells its rectangle grown by this touches: any walking margin up to it is covered.
const LISTED_MARGIN: float = 8.0
# Changes are remembered per region of 4 x 4 cells.
const REGION: float = 128.0
# The A* grid made for a neighbourhood: its cell, and how far beyond the walk's ends it reaches.
const FINE: float = 8.0
const FINE_ROOM: float = 96.0
const FINE_MOST: int = 40000

# BB_OLD_PATH=1: plan and replan the old way (every obstacle on the map, every half second).
static var old_path: bool = OS.get_environment("BB_OLD_PATH") == "1"
static var _world: NavGrid = null
# What was asked of it (for the measurements and the checks).
static var routes: int = 0
static var fine_routes: int = 0
static var rects_looked_at: int = 0

var version: int = 0
var _solids: Dictionary = {}    # instance id -> {"node", "rect", "on", "tree", "cells"}
var _cells: Dictionary = {}     # cell -> {id: true}
var _changed: Dictionary = {}   # region -> the version of its last change
var _now: Dictionary = {}       # for one query: id -> [in "trees", node, rect] as it is now, or null
var _gave_up: bool = false      # the corner rule could not get round something in the last query

static func world() -> NavGrid:
	if _world == null:
		_world = NavGrid.new()
	return _world

# --- What is solid ----------------------------------------------------------------------------------------------------------------------------------------------------

# The collision shape that makes this node an obstacle, or null.
static func shape_of(node: Node) -> CollisionShape2D:
	if not (node.is_in_group("build_blockers") or node.is_in_group("trees")):
		return null
	var shape: CollisionShape2D = node.get_node_or_null("Collision/Shape")
	if shape == null or not shape.shape is RectangleShape2D:
		return null
	return shape

static func rect_of_shape(shape: CollisionShape2D) -> Rect2:
	var size: Vector2 = shape.shape.size
	return Rect2(shape.global_position - size * 0.5, size)

static func _cells_of(rect: Rect2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var grown: Rect2 = rect.grow(LISTED_MARGIN)
	for y in range(floori(grown.position.y / CELL), floori(grown.end.y / CELL) + 1):
		for x in range(floori(grown.position.x / CELL), floori(grown.end.x / CELL) + 1):
			out.append(Vector2i(x, y))
	return out

func _mark(rect: Rect2) -> void:
	var grown: Rect2 = rect.grow(LISTED_MARGIN)
	for y in range(floori(grown.position.y / REGION), floori(grown.end.y / REGION) + 1):
		for x in range(floori(grown.position.x / REGION), floori(grown.end.x / REGION) + 1):
			_changed[Vector2i(x, y)] = version

# THE ONE FUNCTION: what this node blocks now. (Nothing changes when nothing about it did.)
func sync(node: Node) -> void:
	var shape: CollisionShape2D = shape_of(node)
	if shape == null:
		forget(node)
		return
	var id: int = node.get_instance_id()
	var rect: Rect2 = rect_of_shape(shape)
	var on: bool = not shape.disabled
	var entry = _solids.get(id)
	if entry != null and entry["rect"] == rect and entry["on"] == on:
		return
	version += 1
	if entry != null:
		_unlist(id, entry)
		if entry["on"]:
			_mark(entry["rect"])
	var cells: Array[Vector2i] = _cells_of(rect)
	_solids[id] = {"node": node, "shape": shape, "rect": rect, "on": on, "cells": cells}
	for c in cells:
		if not _cells.has(c):
			_cells[c] = {}
		_cells[c][id] = true
	if on:
		_mark(rect)

# After switching a collision shape on or off (use call_deferred when the switch itself is deferred).
static func touch(node: Node) -> void:
	if is_instance_valid(node) and node.is_inside_tree():
		world().sync(node)

func forget(node: Node) -> void:
	var id: int = node.get_instance_id()
	var entry = _solids.get(id)
	if entry == null:
		return
	version += 1
	_unlist(id, entry)
	_solids.erase(id)
	if entry["on"]:
		_mark(entry["rect"])

func _unlist(id: int, entry: Dictionary) -> void:
	for c in entry["cells"]:
		var cell = _cells.get(c)
		if cell != null:
			cell.erase(id)
			if cell.is_empty():
				_cells.erase(c)

# Everything from scratch out of the groups (what the first frame of a world adds up to; the measurements time it).
func rebuild(tree: SceneTree) -> void:
	_solids.clear()
	_cells.clear()
	_changed.clear()
	for group in ["build_blockers", "trees"]:
		for node in tree.get_nodes_in_group(group):
			sync(node)

func solid_count() -> int:
	return _solids.size()

# --- Looking along a way -------------------------------------------------------------------------------------------------------------------------------------------------

# What a listed thing blocks now: [in "trees", node, rect], or null. (Asked once a query: _now is emptied when one begins.)
func _solid_now(id: int):
	var entry: Dictionary = _solids[id]
	var node = entry["node"]
	if not is_instance_valid(node):
		return null
	var shape: CollisionShape2D = entry["shape"]
	if not is_instance_valid(shape) or shape.disabled:
		return null
	var in_trees: bool = not node.is_in_group("build_blockers")
	if in_trees and not node.is_in_group("trees"):
		return null
	rects_looked_at += 1
	return [in_trees, node, entry["rect"]]

# Adds to `out` (id -> solid) what stands solid now in a cell.
func _take(cell: Vector2i, out: Dictionary) -> void:
	var listed = _cells.get(cell)
	if listed == null:
		return
	for id in listed:
		if out.has(id):
			continue
		var solid = _now.get(id, false)
		if typeof(solid) == TYPE_BOOL:
			solid = _solid_now(id)
			_now[id] = solid
		if solid != null:
			out[id] = solid

# Does solid `p` come before `q` in the order the whole-map list had them (the "build_blockers" group in tree order, then the trees)?
static func _before(p: Array, q: Array) -> bool:
	return q[1].is_greater_than(p[1]) if p[0] == q[0] else q[0]

# The cells a straight leg passes through (a hair to each side).
static func cells_along(a: Vector2, b: Vector2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var lo: float = minf(a.x, b.x)
	var hi: float = maxf(a.x, b.x)
	var dx: float = b.x - a.x
	for cx in range(floori((lo - 0.1) / CELL), floori((hi + 0.1) / CELL) + 1):
		var y0: float = a.y
		var y1: float = b.y
		if absf(dx) > 0.0001:
			var t0: float = clampf((maxf(lo, cx * CELL - 0.1) - a.x) / dx, 0.0, 1.0)
			var t1: float = clampf((minf(hi, (cx + 1) * CELL + 0.1) - a.x) / dx, 0.0, 1.0)
			y0 = a.y + (b.y - a.y) * t0
			y1 = a.y + (b.y - a.y) * t1
		for cy in range(floori((minf(y0, y1) - 0.1) / CELL), floori((maxf(y0, y1) + 0.1) / CELL) + 1):
			out.append(Vector2i(cx, cy))
	return out

# The solids listed along a leg: [in "trees", node, rect], in no particular order.
func along(a: Vector2, b: Vector2) -> Array:
	var found: Dictionary = {}
	for c in cells_along(a, b):
		if _cells.has(c):
			_take(c, found)
	return found.values()

func at(point: Vector2, fresh: bool = false) -> Array:
	if fresh:
		_now.clear()
	var found: Dictionary = {}
	_take(Vector2i(floori(point.x / CELL), floori(point.y / CELL)), found)
	return found.values()

# Has anything changed along this way since `stamp`?
func changed_along(from: Vector2, waypoints: Array, stamp: int) -> bool:
	var at_point: Vector2 = from
	for p in waypoints:
		var a: Vector2 = at_point
		var length: float = a.distance_to(p)
		var steps: int = int(length / (REGION * 0.5)) + 1
		for i in steps + 1:
			var q: Vector2 = a.lerp(p, float(i) / steps)
			if int(_changed.get(Vector2i(floori(q.x / REGION), floori(q.y / REGION)), 0)) > stamp:
				return true
		at_point = p
	return false

# --- The walk -------------------------------------------------------------------------------------------------------------------------------------------------------------

# The points to walk (not `from`, ending at `to`): what Footprints.path_around gives from every rectangle on the map, worked out from those along the way. Where even that
# way crosses something solid, the A* grid finds one round it.
func route(from: Vector2, to: Vector2, margin: float) -> Array[Vector2]:
	routes += 1
	var path: Array[Vector2] = corner_route(from, to, margin)
	# (only a way the corner rule gave up on, or one it was led round the sea, can cross something solid)
	if _gave_up and crosses_solid(from, path, to):
		var round_it: Array[Vector2] = fine_route(from, path[-1] if not path.is_empty() else to, margin)
		if not round_it.is_empty():
			return round_it
	return path

# (Footprints.path_around)
func corner_route(from: Vector2, to: Vector2, margin: float) -> Array[Vector2]:
	_now.clear()
	_gave_up = false
	if not WaterMapLib.active:
		return _legs(from, to, margin)
	if WaterMapLib.line_clear(from, to, 4.0):
		var direct: Array[Vector2] = _legs(from, to, margin)
		var safe: Array[Vector2] = Footprints._water_safe(direct, from)
		if safe != direct:
			_gave_up = true
		return safe
	_gave_up = true
	var out: Array[Vector2] = []
	var cur: Vector2 = from
	for waypoint in WaterMapLib.route(from, to):
		out.append_array(_legs(cur, waypoint, margin))
		cur = waypoint
	return Footprints._water_safe(out, from)

# A solid rectangle as the walk from `from` to `to` sees it: [seen at all, the rectangle to keep out of].
static func _grown(rect: Rect2, from: Vector2, to: Vector2, margin: float) -> Array:
	if rect.has_point(from) or rect.has_point(to):
		return [false, rect]
	var g: Rect2 = rect.grow(margin)
	# starting or ending inside the clearance band (at a door): the plain rectangle, or no way out of the band would be found
	return [true, rect if g.has_point(from) or g.has_point(to) else g]

# (Footprints._path_around_plain, looking only at what is listed along each leg)
func _legs(from: Vector2, to: Vector2, margin: float) -> Array[Vector2]:
	var pts: Array[Vector2] = [from, to]
	var i: int = 0
	var guard: int = 0
	while i < pts.size() - 1 and guard < 32:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		# the first thing in the way (first in the whole-map order)
		var first: Array = []
		var r := Rect2()
		var reach: Rect2 = Rect2(a, Vector2.ZERO).expand(b).grow(margin + 0.1)
		for solid in along(a, b):
			# (nowhere near the leg: not worth the exact test)
			if not reach.intersects(solid[2], true):
				continue
			var seen: Array = _grown(solid[2], from, to, margin)
			if seen[0] and Footprints.segment_hits_rect(a, b, seen[1].grow(-0.05)) and (first.is_empty() or _before(solid, first)):
				first = solid
				r = seen[1]
		if first.is_empty():
			i += 1
			continue
		var best := Vector2.ZERO
		var best_len: float = INF
		for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
			if a.distance_to(corner) < 0.01 or Footprints.segment_hits_rect(a, corner, r.grow(-0.05)):
				continue
			var inside_other: bool = false
			for other in at(corner):
				if other[1] == first[1]:
					continue
				var seen_other: Array = _grown(other[2], from, to, margin)
				if seen_other[0] and seen_other[1].grow(-0.5).has_point(corner):
					inside_other = true
					break
			var length: float = a.distance_to(corner) + Footprints._length_on(corner, b, r) + (1000.0 if inside_other else 0.0)
			if length < best_len:
				best_len = length
				best = corner
		if best_len == INF:
			_gave_up = true
			i += 1
			continue
		pts.insert(i + 1, best)
		guard += 1
	if guard >= 32:
		_gave_up = true
	pts.remove_at(0)
	return pts

# Does the way cross the inside of something solid (what holds the start or the goal does not count: he is in it, or going into it)?
func crosses_solid(from: Vector2, path: Array, to: Vector2) -> bool:
	_now.clear()
	var a: Vector2 = from
	for b in path:
		for solid in along(a, b):
			var rect: Rect2 = solid[2]
			if rect.has_point(from) or rect.has_point(to):
				continue
			if Footprints.segment_hits_rect(a, b, rect.grow(-0.5)):
				return true
		a = b
	return false

# Is the straight leg clear of these grown rectangles and of the sea?
static func _leg_clear(a: Vector2, b: Vector2, rects: Array[Rect2]) -> bool:
	for r in rects:
		if Footprints.segment_hits_rect(a, b, r):
			return false
	return WaterMapLib.line_clear(a, b, 3.0)

# A WAY ON THE A* GRID of the neighbourhood, pulled straight; [] when there is none.
func fine_route(from: Vector2, to: Vector2, margin: float) -> Array[Vector2]:
	_now.clear()
	var none: Array[Vector2] = []
	var area: Rect2 = Rect2(from, Vector2.ZERO).expand(to).grow(FINE_ROOM)
	var first: Vector2i = Vector2i(floori(area.position.x / FINE), floori(area.position.y / FINE))
	var size: Vector2i = Vector2i(ceili(area.end.x / FINE), ceili(area.end.y / FINE)) - first
	if size.x * size.y > FINE_MOST:
		return none
	fine_routes += 1
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(first, size)
	grid.cell_size = Vector2(FINE, FINE)
	grid.offset = Vector2(FINE, FINE) * 0.5
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	grid.update()
	var found: Dictionary = {}
	for cy in range(floori(area.position.y / CELL), floori(area.end.y / CELL) + 1):
		for cx in range(floori(area.position.x / CELL), floori(area.end.x / CELL) + 1):
			_take(Vector2i(cx, cy), found)
	var keep_out: Array[Rect2] = []
	for solid in found.values():
		var seen: Array = _grown(solid[2], from, to, margin)
		if not seen[0]:
			continue
		var g: Rect2 = seen[1]
		keep_out.append(g.grow(-0.5))
		# (the cells whose middle is inside it)
		var a_cell := Vector2i(ceili(g.position.x / FINE - 0.5), ceili(g.position.y / FINE - 0.5))
		var b_cell := Vector2i(floori(g.end.x / FINE - 0.5), floori(g.end.y / FINE - 0.5))
		var block: Rect2i = Rect2i(a_cell, b_cell - a_cell + Vector2i.ONE).intersection(grid.region)
		if block.size.x > 0 and block.size.y > 0:
			grid.fill_solid_region(block)
	if WaterMapLib.active:
		var tile: int = WaterMapLib.TILE
		var per: int = int(tile / FINE)
		for ty in range(floori(area.position.y / tile), floori(area.end.y / tile) + 1):
			for tx in range(floori(area.position.x / tile), floori(area.end.x / tile) + 1):
				if not WaterMapLib.is_deep(Vector2i(tx, ty)):
					continue
				var sea: Rect2i = Rect2i(Vector2i(tx, ty) * per, Vector2i(per, per)).intersection(grid.region)
				if sea.size.x > 0 and sea.size.y > 0:
					grid.fill_solid_region(sea)
	var a: Vector2i = Vector2i(floori(from.x / FINE), floori(from.y / FINE))
	var b: Vector2i = Vector2i(floori(to.x / FINE), floori(to.y / FINE))
	grid.set_point_solid(a, false)
	grid.set_point_solid(b, false)
	var ids: Array[Vector2i] = grid.get_id_path(a, b)
	if ids.size() < 2:
		return none
	var points: Array[Vector2] = []
	for i in range(1, ids.size() - 1):
		points.append(Vector2(ids[i]) * FINE + Vector2(FINE, FINE) * 0.5)
	points.append(to)
	# pulled straight: from each point on to the last one before the first he cannot walk straight to
	var out: Array[Vector2] = []
	var cur: Vector2 = from
	var i: int = 0
	while i < points.size():
		var far: int = i
		while far + 1 < points.size() and _leg_clear(cur, points[far + 1], keep_out):
			far += 1
		out.append(points[far])
		cur = points[far]
		i = far + 1
	return out

# The shortest walk to any of several goals ("any spot beside this building"): {"path", "goal"} or {} when the list is empty.
func route_to_any(from: Vector2, goals: Array, margin: float) -> Dictionary:
	var order: Array = goals.duplicate()
	order.sort_custom(func(a: Vector2, b: Vector2) -> bool: return from.distance_squared_to(a) < from.distance_squared_to(b))
	var best: Dictionary = {}
	var best_length: float = INF
	for goal in order:
		# (no walk is shorter than the straight line: the rest cannot win)
		if from.distance_to(goal) >= best_length:
			break
		var path: Array[Vector2] = route(from, goal, margin)
		var length: float = length_of(from, path)
		if length < best_length:
			best_length = length
			best = {"path": path, "goal": goal}
	return best

static func length_of(from: Vector2, path: Array) -> float:
	var length: float = 0.0
	var at_point: Vector2 = from
	for p in path:
		length += at_point.distance_to(p)
		at_point = p
	return length

# The walk a person plans now (the old planner with BB_OLD_PATH=1).
static func walk(tree: SceneTree, from: Vector2, to: Vector2, margin: float) -> Array[Vector2]:
	if old_path:
		return Footprints.path_around(Footprints.base_rects(tree), from, to, margin)
	return world().route(from, to, margin)

# --- The debug check -------------------------------------------------------------------------------------------------------------------------------------------------------

# Everything that differs between the grid and a recomputation from the groups ([] when they agree).
func check(tree: SceneTree) -> Array[String]:
	var out: Array[String] = []
	var want: Dictionary = {}
	for group in ["build_blockers", "trees"]:
		for node in tree.get_nodes_in_group(group):
			var shape: CollisionShape2D = shape_of(node)
			if shape != null and not shape.disabled:
				want[node.get_instance_id()] = [node, rect_of_shape(shape)]
	for id in want:
		var node: Node = want[id][0]
		var rect: Rect2 = want[id][1]
		var entry = _solids.get(id)
		if entry == null:
			out.append("%s at %s is solid and not in the grid" % [node.name, rect])
			continue
		if not entry["on"] or not entry["rect"].is_equal_approx(rect):
			out.append("%s blocks %s, the grid last heard %s (%s)" % [node.name, rect, entry["rect"], "on" if entry["on"] else "off"])
		for c in _cells_of(rect):
			if not _cells.get(c, {}).has(id):
				out.append("%s is not listed in cell %s" % [node.name, c])
				break
	for id in _solids:
		var entry: Dictionary = _solids[id]
		var node = entry["node"]
		if not is_instance_valid(node):
			out.append("a freed node is still in the grid")
		elif not node.is_inside_tree():
			out.append("%s left the tree and is still in the grid" % node.name)
		elif entry["on"] and not want.has(id) and not node.is_queued_for_deletion() and shape_of(node) != null:
			out.append("%s is in the grid as solid and is not (the grid was not told)" % node.name)
	for c in _cells:
		for id in _cells[c]:
			if not _solids.has(id):
				out.append("cell %s lists a thing that is gone" % c)
	return out

# --- Who may plan now ------------------------------------------------------------------------------------------------------------------------------------------------------

# At most this many walks are planned for replanning walkers in a frame; the rest wait their turn, oldest first.
const PATH_QUERIES_PER_FRAME: int = 8
static var _frame: int = -1
static var _used: int = 0
static var _waiting: Array = []        # instance ids, oldest first
static var _asked: Dictionary = {}     # id -> the frame it last asked
static var served_most: int = 0
static var waited: int = 0

static func may_plan(owner: Object) -> bool:
	var frame: int = Engine.get_process_frames()
	if frame != _frame:
		_frame = frame
		_used = 0
		# (somebody who stopped asking gave up his place)
		_waiting = _waiting.filter(func(id) -> bool: return int(_asked.get(id, 0)) >= frame - 1)
		for id in _asked.keys():
			if int(_asked[id]) < frame - 1:
				_asked.erase(id)
	var me: int = owner.get_instance_id()
	_asked[me] = frame
	var place: int = _waiting.find(me)
	var free: int = PATH_QUERIES_PER_FRAME - _used
	# those who have waited longer go first: a newcomer needs a slot beyond the whole queue
	if (place >= 0 and place < free) or (place < 0 and _waiting.size() < free):
		if place >= 0:
			_waiting.remove_at(place)
		_asked.erase(me)
		_used += 1
		served_most = maxi(served_most, _used)
		return true
	if place < 0:
		_waiting.append(me)
		waited += 1
	return false
