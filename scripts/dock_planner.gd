class_name DockPlanner
extends RefCounted

# WHERE THE SHIP DOCKS. Finds, on the coast of the island, the land cell nearest to `near` (the house) from which a BOARDWALK (a pier of planks over the sea: walkable, not buildable) can
# run straight out into the ocean, with a few cells of flat ground behind its root and, beyond its END, ocean for the ship's hull (5 x 2 cells) and an OCEAN ROUTE from there out to
# the edge of the map (every cell the hull passes over is ocean). The ship lies broadside beyond the end of the boardwalk with the waterline of its hull touching the boards at the
# tip: people walk from the land along the boardwalk and step between its tip (the boarding point) and the ship.
#
# THE GANGPLANK AND THE TWO ANCHORS: the hull does not touch the boardwalk. A GANGPLANK (gangplank.gd, sprites/gangplank.png, never scaled) leans from the end of the boardwalk up to the
# ship's side while the ship is docked. Two anchors say where it goes, and the ship's docked position is COMPUTED from them (nothing is stretched):
#   PIER_ANCHOR  the pier's end, in the pier's own coordinates: the middle of the seaward edge of the boardwalk's last cell (PIER_ANCHOR, in cell fractions of that cell). The plank's
#                bottom-centre goes here.
#   HULL_ANCHOR  a point on the ship at the top edge of the hull (where the deck begins), in the ship PICTURE's pixels (ship.png): GameStart.hull_anchor, default taken from the
#                sprite (dock_data / auto_hull_anchor). The plank's top-centre goes here.
# The plank's length is its drawn height (the picture's used rect), so the ship's docked position is the point where HULL_ANCHOR lies exactly one plank length from PIER_ANCHOR,
# straight out to sea: change either picture or the anchor and the ship docks further out or closer (the cove of ocean cells it needs is found for that position). The plan's
# "gangplank_cells" are the cells under the plank (ocean while it is pulled in, walkable while it is laid), "board_point" is the deck point at the plank's top end.
#
#   dir = -1: the sea is NORTH of the land (the boardwalk runs north: its stem is the cells ly-1 .. ly-(P-1), its HEAD, three cells wide, is the row ly-P; the hull lies in the rows
#   ly-P-2 and ly-P-1); dir = +1: SOUTH. North is preferred (the ship's masts then stand over the sea, not over the land). P = `pier_length` cells (default 3).
#
# The plan is a Dictionary:
#   {"ok": true, "land_cell", "dir", "quay_cells": Array[Vector2i] (every boardwalk cell), "tip_cell", "berth_centre": Vector2 (px, the middle of the hull's rectangle), "waterline_y":
#    float (px, the bottom of the drawn hull), "route": PackedVector2Array (hull centres, from outside the map to the berth), "board_point": Vector2 (px, on the boardwalk's tip),
#    "land_point": Vector2 (px, inland of the boardwalk's root), "tried": int, "report": String}   or   {"ok": false, "report": why}.
# Candidates that fail (no ocean route, blocked) are skipped and counted in "tried"; `avoid` is a list of [centre px, radius px] the landing must keep away from.

const WaterMap = preload("res://scripts/water_map.gd")

const PLANK_TEXTURE: String = "res://sprites/gangplank.png"
const SHIP_TEXTURE: String = "res://sprites/ship.png"
# PIER_ANCHOR: the pier's end in the pier's own coordinates, as a fraction of the boardwalk's LAST cell (the tip): x 0.5 is the middle of the cell, y is the edge that faces the sea (0 =
# its north edge on a north coast; the south coast mirrors it).
const PIER_ANCHOR: Vector2 = Vector2(0.5, 0.0)
# The hull anchor when the export says "automatic" (-1, -1).
const AUTO_ANCHOR: Vector2 = Vector2(-1.0, -1.0)
# Without pictures: a plank this long and a hull this high above its waterline (the placeholders gangplank.gd and ship.gd draw).
const PLACEHOLDER_PLANK_LENGTH: float = 36.0
const PLACEHOLDER_PLANK_WIDTH: float = 22.0
const PLACEHOLDER_HULL_HEIGHT: float = 22.0

const T: int = 32
# How far inside the plank's top end people stand to board and step off (px).
const BOARD_INSET: float = 2.0
const HEAD_HALF_WIDTH: int = 1
const NO_CELL: Vector2i = Vector2i(-9999, -9999)
const SOUTH_PENALTY_PX: float = 220.0

# What the docking needs to know about the two pictures and the hull anchor: {"plank_length", "plank_width" (px of the drawn plank), "hull_anchor" (the anchor in the ship picture's
# pixels, auto resolved), "hull_rel" (the anchor relative to the ship's origin: the bottom-centre of the drawn hull pixels; facing west), "hull_height" (how far above the waterline the
# anchor is)}. Nothing is read from the world: the same answer for the same pictures and anchor.
static func dock_data(hull_anchor: Vector2 = AUTO_ANCHOR) -> Dictionary:
	var plank_length: float = PLACEHOLDER_PLANK_LENGTH
	var plank_width: float = PLACEHOLDER_PLANK_WIDTH
	if ResourceLoader.exists(PLANK_TEXTURE):
		var pr: Rect2i = (load(PLANK_TEXTURE) as Texture2D).get_image().get_used_rect()
		plank_length = float(pr.size.y)
		plank_width = float(pr.size.x)
	var rel: Vector2 = Vector2(0.0, -PLACEHOLDER_HULL_HEIGHT)
	var anchor: Vector2 = hull_anchor
	if ResourceLoader.exists(SHIP_TEXTURE):
		var img: Image = (load(SHIP_TEXTURE) as Texture2D).get_image()
		var used: Rect2i = img.get_used_rect()
		if hull_anchor == AUTO_ANCHOR:
			anchor = auto_hull_anchor(img)
		var origin := Vector2(float(used.position.x) + float(used.size.x) * 0.5, float(used.end.y))
		rel = anchor - origin
	return {"plank_length": plank_length, "plank_width": plank_width, "hull_anchor": anchor, "hull_rel": rel, "hull_height": -rel.y}

# A sensible hull anchor taken from the ship's picture: the middle of the drawn pixels, at the first row (from the top) that is as wide as the hull (at least three quarters of the
# widest row's opaque pixels): where the deck begins and the masts and sails stop.
static func auto_hull_anchor(img: Image) -> Vector2:
	var used: Rect2i = img.get_used_rect()
	var counts: Array[int] = []
	var widest: int = 0
	for y in range(used.position.y, used.end.y):
		var n: int = 0
		for x in range(used.position.x, used.end.x):
			if img.get_pixel(x, y).a > 0.0:
				n += 1
		counts.append(n)
		widest = maxi(widest, n)
	var row: int = used.end.y - 1
	for i in counts.size():
		if float(counts[i]) >= float(widest) * 0.75:
			row = used.position.y + i
			break
	return Vector2(float(used.position.x) + float(used.size.x) * 0.5, float(row))

# The pier's end (PIER_ANCHOR) in world pixels: the sea-facing edge of the tip cell.
static func pier_anchor(tip: Vector2i, dir: int) -> Vector2:
	return Vector2((float(tip.x) + PIER_ANCHOR.x) * float(T), (float(tip.y) + (PIER_ANCHOR.y if dir < 0 else 1.0 - PIER_ANCHOR.y)) * float(T))

# Does the ship, coming in along this route, end up facing east? (It faces the way it last sailed sideways, the same rule Ship._apply follows.)
static func route_faces_east(points: PackedVector2Array) -> bool:
	var east: bool = false
	for i in range(1, points.size()):
		var d: Vector2 = (points[i] - points[i - 1]).normalized()
		if absf(d.x) > 0.2:
			east = d.x > 0.0
	return east

static func plan(near: Vector2, avoid: Array = [], pier_length: int = 3, only_cell: Vector2i = NO_CELL, dock: Dictionary = {}) -> Dictionary:
	if dock.is_empty():
		dock = dock_data()
	var gap: int = gangplank_cell_count(dock)
	var candidates: Array = []
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var land := Vector2i(x, y) + WaterMap.origin
			if WaterMap.kind_at_tile(land) != WaterMap.LAND:
				continue
			if only_cell != NO_CELL and land != only_cell:
				continue
			for dir in [-1, 1]:
				if not _shape_ok(land, dir, pier_length, gap):
					continue
				var centre: Vector2 = (Vector2(land) + Vector2(0.5, 0.5)) * float(T)
				var blocked: bool = false
				# (the shore cell, the ground a cell behind it and two cells behind it, where people walk, must all keep clear of what stands there)
				for a in avoid:
					for back in [0.0, 1.0, 2.0, 3.0]:
						if (centre + Vector2(0.0, -float(dir) * float(T) * back)).distance_to(a[0]) < float(a[1]):
							blocked = true
				if blocked:
					continue
				candidates.append({"land": land, "dir": dir, "score": centre.distance_to(near) + (SOUTH_PENALTY_PX if dir > 0 else 0.0)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] < b["score"])
	var tried: int = 0
	for cand in candidates:
		tried += 1
		var plan_try: Dictionary = _plan_for(cand["land"], cand["dir"], pier_length, dock)
		if plan_try["ok"]:
			plan_try["tried"] = tried
			plan_try["report"] = "landing at cell %s on the %s coast, %.0f px from the house (%d candidate(s) tried)" % [str(cand["land"]), "north" if cand["dir"] < 0 else "south", float(cand["score"]), tried]
			return plan_try
	return {"ok": false, "tried": tried, "report": "no coast cell has a straight shore, flat ground behind it and an ocean route (%d candidates)" % candidates.size()}

# The dock worked out again for a place that is already planned (the boardwalk is there: its cells are PIER now, so the shape checks of plan() would refuse it): the same coast cell
# and direction with another dock (another HULL_ANCHOR). {"ok": false} when the ship's corridor would not fit.
static func replan(land: Vector2i, dir: int, pier_length: int, dock: Dictionary) -> Dictionary:
	var out: Dictionary = _plan_for(land, dir, pier_length, dock)
	if out.get("ok", false):
		for c in out["gangplank_cells"]:
			if not WaterMap.is_ocean(c) and not WaterMap.gangplank_cells.has(c):
				return {"ok": false}
	return out

# The shore cell is land, three cells of flat land lie behind it (three wide), the boardwalk's stem and head are ocean.
static func _shape_ok(land: Vector2i, dir: int, pier_length: int, gap: int = 1) -> bool:
	if WaterMap.kind_at_tile(land) != WaterMap.LAND:
		return false
	for i in range(-1, 2):
		for k in range(1, 4):
			if WaterMap.kind_at_tile(land + Vector2i(i, -dir * k)) != WaterMap.LAND:
				return false
	for c in pier_cells_for(land, dir, pier_length):
		if not WaterMap.is_ocean(c):
			return false
	for c in gangplank_cells_for(land, dir, pier_length, gap):
		if not WaterMap.is_ocean(c):
			return false
	return true

# How many cells the plank lies over (its length, from the boardwalk's end: a cell is 32 px).
static func gangplank_cell_count(dock: Dictionary) -> int:
	return maxi(1, int(ceil(float(dock["plank_length"]) / float(T) - 0.0001)))

# The cells of open water under the gangplank, from the boardwalk's end towards the ship, in the column of the boardwalk's stem: the gangplank lies over them.
static func gangplank_cells_for(land: Vector2i, dir: int, pier_length: int, gap: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k in range(1, gap + 1):
		out.append(land + Vector2i(0, dir * (pier_length + k)))
	return out

# Every cell of the boardwalk: a stem one cell wide from the shore, and a head three cells wide at its end.
static func pier_cells_for(land: Vector2i, dir: int, pier_length: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k in range(1, pier_length):
		out.append(land + Vector2i(0, dir * k))
	for i in range(-HEAD_HALF_WIDTH, HEAD_HALF_WIDTH + 1):
		out.append(land + Vector2i(i, dir * pier_length))
	return out

static func _plan_for(land: Vector2i, dir: int, pier_length: int, dock: Dictionary) -> Dictionary:
	var tip: Vector2i = land + Vector2i(0, dir * pier_length)
	var pier_pt: Vector2 = pier_anchor(tip, dir)
	var plank_len: float = float(dock["plank_length"])
	var gap: int = gangplank_cell_count(dock)
	# THE COMPUTED DOCK: the deck point (HULL_ANCHOR's place in the world) is one plank length from the pier's end, straight out to sea; the ship's waterline lies hull_height below it
	var deck_y: float = pier_pt.y + float(dir) * plank_len
	var waterline: float = deck_y + float(dock["hull_height"])
	var aligned: bool = true
	if dir < 0 and waterline > pier_pt.y:
		# (a plank too short for the hull would put the hull over the boardwalk: the hull stops at its end, and the anchors no longer meet)
		waterline = pier_pt.y
		aligned = false
		push_warning("DockPlanner: the gangplank (%.0f px) is too short for the hull anchor (%.0f px above the waterline): the ship stops at the end of the boardwalk and the hull anchor is %.0f px off the plank's top" % [plank_len, float(dock["hull_height"]), float(dock["hull_height"]) - plank_len - 0.0])
	# the hull's 5 x 2 cell rectangle (the sailing corridor) ends in the row the waterline is in
	var bottom_row: int = floori((waterline - 1.0) / float(T))
	var slot := Vector2i(land.x, bottom_row - 1)
	var path: Array[Vector2i] = _ocean_route(slot)
	if path.is_empty():
		return {"ok": false}
	var pier: Array[Vector2i] = pier_cells_for(land, dir, pier_length)
	var points := PackedVector2Array()
	for c in path:
		points.append(_hull_centre(c))
	points = _pull_straight(points)
	var centre: Vector2 = _hull_centre(slot)
	var east: bool = route_faces_east(points)
	var rel: Vector2 = dock["hull_rel"]
	# (the picture is mirrored when the ship faces east, so is the anchor)
	var origin_x: float = pier_pt.x - rel.x * (-1.0 if east else 1.0)
	var deck_pt := Vector2(pier_pt.x, deck_y)
	var north_end: Vector2 = deck_pt if dir < 0 else pier_pt
	return {
		"ok": true, "land_cell": land, "dir": dir, "quay_cells": pier, "tip_cell": tip, "berth_centre": centre, "gap": gap,
		"gangplank_cells": gangplank_cells_for(land, dir, pier_length, gap), "tip_edge": pier_pt.y, "far_edge": deck_y,
		# THE ANCHORS and the plank: bottom-centre at pier_anchor, top-centre at deck_point (= HULL_ANCHOR in the world); the walk path runs between them
		"pier_anchor": pier_pt, "deck_point": deck_pt, "plank_length": plank_len, "dock": dock, "walk_path": PackedVector2Array([pier_pt, deck_pt]),
		# the ship's origin (the bottom-centre of its drawn hull) at the dock, and how far above it the node's SORT point lies: two pixels north of the plank's north end (the plank's own
		# sort point is one pixel north of it), so the plank and everybody on it are drawn over the ship's side (nothing stands north of it but the sea)
		"ship_origin": Vector2(origin_x, waterline), "facing_east": east, "sort_lift": waterline - (north_end.y - 2.0),
		"waterline_y": waterline, "anchors_meet": aligned,
		"route": points,
		# where people step between the gangplank and the ship: its top end, the deck point, a few pixels inside it (the plank's end is walled off at the deck point itself)
		"board_point": deck_pt - Vector2(0.0, float(dir) * BOARD_INSET),
		"land_point": (Vector2(land) + Vector2(0.5, 0.5)) * float(T) + Vector2(0.0, -float(dir) * float(T) * 2.0),
	}

# The middle of a hull whose top-left cell (of 5 x 2) has this column (the middle one) and row.
static func _hull_centre(c: Vector2i) -> Vector2:
	return Vector2((float(c.x) + 0.5) * float(T), (float(c.y) + 1.0) * float(T))

# Can a hull (5 x 2 cells, centred on column c.x, top row c.y) be here: every cell ocean (and outside the data counts as ocean).
static func hull_ok(c: Vector2i) -> bool:
	for dy in 2:
		for dx in range(-2, 3):
			if not WaterMap.is_ocean(c + Vector2i(dx, dy)):
				return false
	return true

static func _off_map(c: Vector2i) -> bool:
	var o: Vector2i = WaterMap.origin
	return c.x + 2 < o.x or c.x - 2 >= o.x + WaterMap.cols or c.y + 1 < o.y or c.y >= o.y + WaterMap.rows

# Breadth-first over hull positions from the berth to the first one wholly off the map; the path from the outside to the berth ([] when there is none).
static func _ocean_route(slot: Vector2i) -> Array[Vector2i]:
	if not hull_ok(slot):
		return []
	var came: Dictionary = {slot: slot}
	var queue: Array[Vector2i] = [slot]
	var head: int = 0
	var goal := Vector2i(-99999, -99999)
	var o: Vector2i = WaterMap.origin
	var limit_min: Vector2i = o - Vector2i(6, 6)
	var limit_max: Vector2i = o + Vector2i(WaterMap.cols + 6, WaterMap.rows + 6)
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		if _off_map(c):
			goal = c
			break
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var n: Vector2i = c + d
			if came.has(n) or n.x < limit_min.x or n.y < limit_min.y or n.x > limit_max.x or n.y > limit_max.y or not hull_ok(n):
				continue
			came[n] = c
			queue.append(n)
	var out: Array[Vector2i] = []
	if goal.x == -99999:
		return out
	var cur: Vector2i = goal
	while cur != slot:
		out.append(cur)
		cur = came[cur]
	out.append(slot)
	return out

# The route with straight stretches joined: from each point to the farthest later point it can sail to in a straight line.
static func _pull_straight(points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	if points.size() == 0:
		return out
	out.append(points[0])
	var i: int = 0
	while i < points.size() - 1:
		var far: int = i + 1
		for j in range(points.size() - 1, i, -1):
			if _line_hull_clear(points[i], points[j]):
				far = j
				break
		out.append(points[far])
		i = far
	return out

static func _line_hull_clear(a: Vector2, b: Vector2) -> bool:
	var length: float = a.distance_to(b)
	var steps: int = maxi(1, int(ceil(length / 8.0)))
	for k in steps + 1:
		var p: Vector2 = a.lerp(b, float(k) / float(steps))
		var cell := Vector2i(floori(p.x / float(T)), floori(p.y / float(T)) - 1)
		# (the hull's rectangle is 5 x 2 cells; at a point between cells check the cells it could touch)
		var lo := Vector2i(floori((p.x - 80.0) / float(T)), floori((p.y - 32.0) / float(T)))
		var hi := Vector2i(floori((p.x + 79.9) / float(T)), floori((p.y + 31.9) / float(T)))
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				if not WaterMap.is_ocean(Vector2i(x, y)):
					return false
		if cell.x < -100000:
			return false
	return true

# The length of a polyline.
static func route_length(points: PackedVector2Array) -> float:
	var total: float = 0.0
	for i in range(1, points.size()):
		total += points[i - 1].distance_to(points[i])
	return total

# The point at `distance` along a polyline (clamped to its ends), and the direction of the stretch it is on.
static func point_along(points: PackedVector2Array, distance: float) -> Dictionary:
	if points.size() == 0:
		return {"pos": Vector2.ZERO, "dir": Vector2.RIGHT}
	var left: float = maxf(0.0, distance)
	for i in range(1, points.size()):
		var seg: float = points[i - 1].distance_to(points[i])
		if left <= seg or i == points.size() - 1:
			var t: float = clampf(left / maxf(0.001, seg), 0.0, 1.0)
			return {"pos": points[i - 1].lerp(points[i], t), "dir": (points[i] - points[i - 1]).normalized()}
		left -= seg
	return {"pos": points[points.size() - 1], "dir": Vector2.RIGHT}
