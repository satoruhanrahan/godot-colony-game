class_name MineGen
extends RefCounted

# THE MINE LAYOUT, from the island seed alone: build_mine(seed, params) returns the map as DATA (nothing is made in the world), so a later generator can replace this one without
# touching anything else:
#   {"cols", "rows", "cells": PackedByteArray (cols * rows: ROCK, FLOOR, ORE or BEDROCK), "ore": PackedByteArray (the ore amount of each cell: 2 in the middle of a vein, 1 in a poor outer
#    cell), "door_cell": Vector2i (the corridor's outer cell: the way out is just below it), "chamber": Rect2i (the 3 x 3 starting chamber), "corridor": Array[Vector2i], "veins":
#    Array[Array[Vector2i]], "singles": Array[Vector2i], "ore_total": int, "report": String}
# Almost everything is solid rock. The border is bedrock (never dug). The starting chamber (3 x 3 floor cells) lies just inside the entrance, joined to the doorway by a 2-cell
# corridor, all at the bottom middle. 3 to 5 veins of iron ore (each a connected group of 4 to 9 cells, at least vein_distance cells from the chamber, never touching the border, not
# touching each other) and a few single ore cells.

const ROCK: int = 0
const FLOOR: int = 1
const ORE: int = 2
const BEDROCK: int = 3

const DEFAULT_PARAMS: Dictionary = {
	"cols": 48, "rows": 32,
	"vein_min": 3, "vein_max": 5, "vein_cells_min": 4, "vein_cells_max": 9,
	"vein_distance": 6, "singles_min": 3, "singles_max": 6,
	"ore_rich": 2, "ore_poor": 1,
}

static func build_mine(seed_value: int, params: Dictionary = {}) -> Dictionary:
	var p: Dictionary = DEFAULT_PARAMS.duplicate()
	for k in params:
		p[k] = params[k]
	var cols: int = int(p["cols"])
	var rows: int = int(p["rows"])
	var cells := PackedByteArray()
	cells.resize(cols * rows)
	cells.fill(ROCK)
	var ore := PackedByteArray()
	ore.resize(cols * rows)
	ore.fill(0)
	for x in cols:
		cells[x] = BEDROCK
		cells[(rows - 1) * cols + x] = BEDROCK
	for y in rows:
		cells[y * cols] = BEDROCK
		cells[y * cols + cols - 1] = BEDROCK
	# the way in: bottom middle. The corridor's outer cell is the cell above the bedrock row (the way out is its lower edge), the corridor two cells long, the chamber 3 x 3 above it
	var mid: int = cols / 2
	var corridor: Array[Vector2i] = [Vector2i(mid, rows - 2), Vector2i(mid, rows - 3)]
	var chamber := Rect2i(mid - 1, rows - 6, 3, 3)
	for c in corridor:
		cells[c.y * cols + c.x] = FLOOR
	for y in range(chamber.position.y, chamber.end.y):
		for x in range(chamber.position.x, chamber.end.x):
			cells[y * cols + x] = FLOOR
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 1299709 + 17
	var taken: Dictionary = {}
	var veins: Array = []
	var want: int = int(p["vein_min"]) + rng.randi() % (int(p["vein_max"]) - int(p["vein_min"]) + 1)
	var tries: int = 0
	while veins.size() < want and tries < 600:
		tries += 1
		var size: int = int(p["vein_cells_min"]) + rng.randi() % (int(p["vein_cells_max"]) - int(p["vein_cells_min"]) + 1)
		var start := Vector2i(2 + rng.randi() % (cols - 4), 2 + rng.randi() % (rows - 4))
		var vein: Array[Vector2i] = _grow(start, size, cols, rows, chamber, int(p["vein_distance"]), taken, rng)
		if vein.size() == size:
			for c in vein:
				taken[c] = true
			veins.append(vein)
	var singles: Array[Vector2i] = []
	var want_singles: int = int(p["singles_min"]) + rng.randi() % (int(p["singles_max"]) - int(p["singles_min"]) + 1)
	tries = 0
	while singles.size() < want_singles and tries < 600:
		tries += 1
		var c := Vector2i(2 + rng.randi() % (cols - 4), 2 + rng.randi() % (rows - 4))
		if _ok_cell(c, cols, rows, chamber, int(p["vein_distance"]), taken):
			singles.append(c)
			taken[c] = true
	var total: int = 0
	for vein in veins:
		for c in vein:
			var links: int = 0
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if (vein as Array).has(c + d):
					links += 1
			var amount: int = int(p["ore_rich"]) if links >= 2 else int(p["ore_poor"])
			cells[c.y * cols + c.x] = ORE
			ore[c.y * cols + c.x] = amount
			total += amount
	for c in singles:
		cells[c.y * cols + c.x] = ORE
		ore[c.y * cols + c.x] = int(p["ore_poor"])
		total += int(p["ore_poor"])
	var report: String = "%d x %d cells, %d veins (%s cells), %d single ore cells, %d ore in all" % [cols, rows, veins.size(), ", ".join(veins.map(func(v) -> String: return str(v.size()))), singles.size(), total]
	return {"cols": cols, "rows": rows, "cells": cells, "ore": ore, "door_cell": corridor[0], "chamber": chamber, "corridor": corridor, "veins": veins, "singles": singles, "ore_total": total, "report": report, "seed": seed_value}

# May ore be here: inside the border (not touching it: two cells from the edge), at least `distance` cells from the chamber, not on or next to another vein.
static func _ok_cell(c: Vector2i, cols: int, rows: int, chamber: Rect2i, distance: int, taken: Dictionary) -> bool:
	if c.x < 2 or c.y < 2 or c.x > cols - 3 or c.y > rows - 3:
		return false
	var dx: int = maxi(maxi(chamber.position.x - c.x, c.x - (chamber.end.x - 1)), 0)
	var dy: int = maxi(maxi(chamber.position.y - c.y, c.y - (chamber.end.y - 1)), 0)
	if maxi(dx, dy) < distance:
		return false
	for ddx in range(-1, 2):
		for ddy in range(-1, 2):
			if taken.has(c + Vector2i(ddx, ddy)):
				return false
	return true

# A connected group of `size` cells grown from `start` (each new cell touches one already in it on a side), every cell fit for ore; [] when it cannot reach the size.
static func _grow(start: Vector2i, size: int, cols: int, rows: int, chamber: Rect2i, distance: int, taken: Dictionary, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not _ok_cell(start, cols, rows, chamber, distance, taken):
		return out
	out.append(start)
	var guard: int = 0
	while out.size() < size and guard < 200:
		guard += 1
		var from: Vector2i = out[rng.randi() % out.size()]
		var d: Vector2i = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)][rng.randi() % 4]
		var c: Vector2i = from + d
		if out.has(c) or not _ok_cell(c, cols, rows, chamber, distance, taken):
			continue
		out.append(c)
	return out
