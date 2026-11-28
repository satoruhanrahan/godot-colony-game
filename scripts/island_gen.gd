class_name IslandGen
extends RefCounted

# THE ISLAND, AS DATA. build_island(seed, params) returns the land / ocean layout of the map as plain data and knows nothing about drawing, nodes or the scene: the map (WaterMap)
# draws from it, and a larger generated continent can later replace this function as long as it returns the same format:
#
#   {"origin": Vector2i, "cols": int, "rows": int, "tiles": Array of PackedByteArray (row y, then column x: tiles[y][x] is the terrain of the cell origin + (x, y)),
#    "water_type": Array of PackedByteArray (the same shape: 0 no water, 1 FRESH water, 2 SALT water),
#    "stream": Array[Vector2i] (every fresh cell: the pond and the stream), "spring": Array[Vector2i] (the pond cells), "mouth": Vector2i (the stream's last land cell, beside the sea),
#    "seed": int, "stats": {...},
#    "sea_distance": PackedInt32Array (row by row: how many cells each sea cell lies from the nearest land, by a breadth-first walk over the water; 0 on land and fresh water; the water layer
#    darkens the ocean by it)}
#
# Terrain types (the same numbers WaterMap uses): LAND 0, FRESH 1 (the stream and its spring pond: shallow, walkable, drawn with the shallow water art; the only water that crops, the bucket
# and the dough may use), SEA 3 (shallow ocean, not walkable, drawn with the shallow water art and its shore pieces) and DEEP 2 (ocean far from the coast). SEA and DEEP are SALT.
# The jetty (4) is laid over this by WaterMap; it is not part of this function.
#
# THE STREAM. A small spring (a pond of a few cells) lies inland, `spring_distance` cells from the first protected place (the cabin), and a stream two cells wide flows from it,
# meandering, across the island to the coast, where it enters the sea at the river mouth. It is made from the island seed alone (a seeded walk over the land: the same seed and
# params always give the same stream), keeps clear of the protected places and of the north coast (where the ship docks), and is walkable shallow water like the old creek.
#
# THE SHAPE. The land can only lie inside `land_rect` (the 20 x 20 square the game was built on: nothing that already stands in it changes its coordinates); everything outside it, a
# `margin` of cells all round, is ocean. The coast is irregular: a cell of the square is land when its distance to the nearest edge of the square is more than
# bite(x, y) = base_bite + amplitude * noise(x, y) (noise in -1 .. 1, low frequency: bays and headlands). With the defaults the coast lies 0 to about 3 cells inside the old edge
# and the ocean is about 6 cells wide on average (the margin plus the bite). Then:
#   - `protect` (cells, each with a radius in cells) are forced to be land: the start, the cabin, the yard;
#   - the land is made ONE connected piece (strays are turned into sea): connectivity counts `bridges` (the creek's tiles: shallow and walkable) as passable;
#   - sea cells that do not connect to the outside (a lake in the middle of the island) are filled with land;
#   - every sea cell farther than `shallow_cells` from the land is DEEP.
# The same seed and params always give the same layout.

const LAND: int = 0
const FRESH: int = 1
const DEEP: int = 2
const SEA: int = 3
# water_type values
const WATER_NONE: int = 0
const WATER_FRESH: int = 1
const WATER_SALT: int = 2

const DEFAULT_PARAMS: Dictionary = {
	"land_rect": Rect2i(0, 0, 20, 20),
	"margin": 5,
	"base_bite": 1.7,
	"amplitude": 2.3,
	"frequency": 0.21,
	"shallow_cells": 2,
	"protect": [],
	"bridges": [],
	"stream": true,
	"spring_distance": Vector2(6.0, 9.0),
	"stream_min_length": 12,
	# THE BOULDERS (quarried for large stones): boulder_min .. boulder_max of them, each at least boulder_clear_cells from every protected place (the house, the yard, the landing), at
	# least boulder_beach_cells from the sea and from the stream, and boulder_spacing cells from each other.
	"boulder_min": 3,
	"boulder_max": 6,
	"boulder_clear_cells": 8.0,
	"boulder_beach_cells": 2,
	"boulder_spacing": 4.0,
	# THE ROCKY MOUNDS (rocky_mound.gd, the only places a mine can be dug): mound_min .. mound_max of them (2 x 1 cells, the cell below them free too), at least mound_beach_cells from the sea,
	# the stream and the spring (so never on a beach, never at the map's edge), mound_boulder_cells from every boulder, mound_spacing cells from each other, mound_clear_cells from the protected
	# places (the house: mound_house_cells). The FIRST one lies in the preferred band from the house (the fixed start's mine); the distances relax a step at a time on a small island. The
	# rule that one lies within reach of a landing site is the landing guard rail (LandingSites.check), which makes the search go on to the next seed.
	"mound_min": 2,
	"mound_max": 4,
	"mound_range_steps": [Vector2(12.0, 20.0), Vector2(10.0, 22.0), Vector2(8.0, 26.0), Vector2(6.0, 30.0)],
	"mound_beach_cells": 2,
	"mound_spacing": 5.0,
	"mound_clear_cells": 4.0,
	"mound_house_cells": 6.0,
	"mound_boulder_cells": 3.0,
	# THE CLAY DEPOSITS (clay_min .. clay_max cells chosen by the seed, plus clay_extra spare ones the placement may skip): bank cells of the stream (the stream's own cells with dry land to
	# their north: the picture is a creek-bank tile, clay on top and water below), not within clay_clear_cells of a protected place, a boulder or the mine entrance, and with no sea
	# within one cell (no beach).
	"clay_min": 8,
	"clay_max": 12,
	"clay_extra": 8,
	"clay_clear_cells": 1.5,
}

static func build_island(seed_value: int, params: Dictionary = {}) -> Dictionary:
	var p: Dictionary = DEFAULT_PARAMS.duplicate()
	for k in params:
		p[k] = params[k]
	var land_rect: Rect2i = p["land_rect"]
	var margin: int = int(p["margin"])
	var origin: Vector2i = land_rect.position - Vector2i(margin, margin)
	var cols: int = land_rect.size.x + margin * 2
	var rows: int = land_rect.size.y + margin * 2
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = float(p["frequency"])
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	var land := PackedByteArray()
	land.resize(cols * rows)
	land.fill(0)
	var base: float = float(p["base_bite"])
	var amp: float = float(p["amplitude"])
	for y in rows:
		for x in cols:
			var cell := Vector2i(x, y) + origin
			if not land_rect.has_point(cell):
				continue
			var cx: float = float(cell.x - land_rect.position.x) + 0.5
			var cy: float = float(cell.y - land_rect.position.y) + 0.5
			var edge: float = minf(minf(cx, cy), minf(float(land_rect.size.x) - cx, float(land_rect.size.y) - cy))
			var bite: float = base + amp * noise.get_noise_2d(float(cell.x), float(cell.y))
			if edge > bite:
				land[y * cols + x] = 1
	# the protected places stay land
	for entry in p["protect"]:
		var centre: Vector2i = entry[0]
		var radius: float = float(entry[1])
		var r: int = int(ceil(radius))
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := centre + Vector2i(dx, dy)
				if not land_rect.has_point(c) or Vector2(dx, dy).length() > radius + 0.01:
					continue
				land[(c.y - origin.y) * cols + (c.x - origin.x)] = 1
	var bridges: Dictionary = {}
	for b in p["bridges"]:
		bridges[b] = true
	var stats: Dictionary = {"strays_removed": 0, "lake_cells_filled": 0}
	# the stream (land value 2 = fresh water): a spring inland and a stream to the coast, walkable like land for the connectivity below
	var stream_cells: Array[Vector2i] = []
	var spring_cells: Array[Vector2i] = []
	var mouth := Vector2i(-9999, -9999)
	if bool(p["stream"]):
		var made: Dictionary = _carve_stream(land, cols, rows, origin, land_rect, p, seed_value)
		stream_cells = made["stream"]
		spring_cells = made["spring"]
		mouth = made["mouth"]
	stats["stream_cells"] = stream_cells.size()
	# one connected piece of land: the component of the first protected cell (else the largest), bridges count as passable
	var seeds: Array[Vector2i] = []
	for entry in p["protect"]:
		seeds.append(entry[0])
	var main: Dictionary = _walkable_component(land, cols, rows, origin, bridges, seeds)
	for y in rows:
		for x in cols:
			if land[y * cols + x] == 1 and not main.has(Vector2i(x, y) + origin):
				land[y * cols + x] = 0
				stats["strays_removed"] += 1
	# sea that does not reach the edge of the map is not sea: fill it
	var outside: Dictionary = _sea_reaching_edge(land, cols, rows)
	for y in rows:
		for x in cols:
			if land[y * cols + x] == 0 and not outside.has(Vector2i(x, y)) and not bridges.has(Vector2i(x, y) + origin):
				land[y * cols + x] = 1
				stats["lake_cells_filled"] += 1
	# (filling a lake may have joined nothing new; a second look at strays is not needed: the fill only adds land next to land)
	# the sea: shallow near the coast, deep beyond
	var dist: PackedInt32Array = _distance_to_land(land, cols, rows)
	var shallow: int = int(p["shallow_cells"])
	var tiles: Array = []
	var water_type: Array = []
	var land_count: int = 0
	var sea_count: int = 0
	var deep_count: int = 0
	for y in rows:
		var row := PackedByteArray()
		row.resize(cols)
		var wrow := PackedByteArray()
		wrow.resize(cols)
		for x in cols:
			var t: int = LAND
			var wt: int = WATER_NONE
			if land[y * cols + x] == 0:
				t = SEA if dist[y * cols + x] <= shallow else DEEP
				wt = WATER_SALT
				sea_count += 1
				if t == DEEP:
					deep_count += 1
			elif land[y * cols + x] == 2:
				t = FRESH
				wt = WATER_FRESH
			else:
				land_count += 1
			row[x] = t
			wrow[x] = wt
		tiles.append(row)
		water_type.append(wrow)
	stats["land"] = land_count
	stats["sea"] = sea_count
	stats["deep"] = deep_count
	stats["ocean_width_avg"] = _average_ocean_width(land, cols, rows)
	var boulders: Array[Vector2i] = _place_boulders(land, cols, rows, origin, p, seed_value)
	stats["boulders"] = boulders.size()
	# the ROCKY MOUNDS: the ground the player digs a mine entrance into (the left cell of each 2 x 1 footprint)
	var mounds: Array[Vector2i] = _place_mounds(land, cols, rows, origin, p, seed_value, boulders)
	stats["mounds"] = mounds.size()
	var clay: Dictionary = _place_clay(land, cols, rows, origin, p, seed_value, boulders, mounds, stream_cells)
	stats["clay"] = int(clay["want"])
	return {"clay": clay["cells"], "clay_want": int(clay["want"]), "mounds": mounds, "boulders": boulders, "origin": origin, "cols": cols, "rows": rows, "tiles": tiles, "water_type": water_type, "stream": stream_cells, "spring": spring_cells, "mouth": mouth, "seed": seed_value, "stats": stats, "sea_distance": dist}

# THE BOULDERS: from the island seed alone. Candidate cells are dry land (not the stream) with only dry land within boulder_beach_cells (no beach), at least boulder_clear_cells from every
# protected place; they are taken in an order shuffled by the seed, boulder_spacing apart, up to a count of boulder_min .. boulder_max picked by the seed. If the island has too little room
# the clearance shrinks a cell at a time (never below 5) until boulder_min fit, so there are always some.
static func _place_boulders(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, p: Dictionary, seed_value: int) -> Array[Vector2i]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 104729 + 5
	var want: int = int(p["boulder_min"]) + rng.randi() % maxi(1, int(p["boulder_max"]) - int(p["boulder_min"]) + 1)
	var need_min: int = mini(want, int(p["boulder_min"]))
	var best: Array[Vector2i] = []
	# The preferred rules first; when the island has too little room they relax one at a time (the beach strip, then the spacing, then the clearance), never the water or the 5-cell
	# clearance of the house.
	for beach in [int(p["boulder_beach_cells"]), 1]:
		var all_land: Array[Vector2i] = _inland_cells(land, cols, rows, origin, beach)
		# a fixed order, then shuffled by the seed
		var shuffler := RandomNumberGenerator.new()
		shuffler.seed = int(seed_value) * 104729 + 5 + beach
		for i in range(all_land.size() - 1, 0, -1):
			var j: int = shuffler.randi() % (i + 1)
			var t: Vector2i = all_land[i]
			all_land[i] = all_land[j]
			all_land[j] = t
		for spacing in [float(p["boulder_spacing"]), 3.0, 2.0]:
			var clear: float = float(p["boulder_clear_cells"])
			while clear >= 5.0:
				var out: Array[Vector2i] = _pick_boulders(all_land, p["protect"], clear, spacing, want)
				if out.size() > best.size():
					best = out
				if out.size() >= need_min:
					return out
				clear -= 1.0
	return best

# THE ROCKY MOUNDS: from the island seed alone. A candidate is the LEFT cell of a 2 x 1 footprint whose two cells and the two cells below them (the open side) are all dry land with only dry land
# within mound_beach_cells (no sea, stream or spring near: never a beach, never the edge of the map), taken in an order shuffled by the seed. The first mound is the first candidate in the preferred
# band from the house (mound_range_steps; else the first that fits), the others follow in the same order: each keeps mound_spacing from the others, mound_boulder_cells from every boulder, a
# clearance from the protected places and mound_house_cells from the house. The beach strip, the spacing and the clearance relax one step at a time until mound_min fit. [] when none can.
static func _place_mounds(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, p: Dictionary, seed_value: int, boulders: Array[Vector2i]) -> Array[Vector2i]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 15485863 + 29
	var want: int = int(p["mound_min"]) + rng.randi() % maxi(1, int(p["mound_max"]) - int(p["mound_min"]) + 1)
	var best: Array[Vector2i] = []
	for beach in [int(p["mound_beach_cells"]), maxi(1, int(p["mound_beach_cells"]) - 1)]:
		var inland: Array[Vector2i] = _inland_cells(land, cols, rows, origin, beach)
		var inside: Dictionary = {}
		for c in inland:
			inside[c] = true
		var cands: Array[Vector2i] = []
		for c in inland:
			if inside.has(c + Vector2i(1, 0)) and inside.has(c + Vector2i(0, 1)) and inside.has(c + Vector2i(1, 1)):
				cands.append(c)
		var shuffler := RandomNumberGenerator.new()
		shuffler.seed = int(seed_value) * 15485863 + 31 + beach
		for i in range(cands.size() - 1, 0, -1):
			var j: int = shuffler.randi() % (i + 1)
			var t: Vector2i = cands[i]
			cands[i] = cands[j]
			cands[j] = t
		for spacing in [float(p["mound_spacing"]), 4.0, 3.0]:
			for clear in [float(p["mound_clear_cells"]), 2.0, 0.0]:
				var out: Array[Vector2i] = _pick_mounds(cands, p, boulders, spacing, clear, want)
				if out.size() > best.size():
					best = out
				# (the strictest rules that give mound_min mounds win: the count above that is only what fits)
				if out.size() >= int(p["mound_min"]):
					return out
	return best

static func _mound_fits(c: Vector2i, p: Dictionary, boulders: Array[Vector2i], taken: Array[Vector2i], spacing: float, clear: float) -> bool:
	var centre: Vector2 = Vector2(c) + Vector2(1.0, 0.5)
	var idx: int = 0
	# (the clearance of the house relaxes with the others, never below 3 cells)
	var house_cells: float = maxf(3.0, float(p["mound_house_cells"]) - (float(p["mound_clear_cells"]) - clear))
	for entry in p["protect"]:
		var need: float = house_cells if idx == 0 else clear + float(entry[1])
		idx += 1
		if centre.distance_to(Vector2(entry[0] as Vector2i) + Vector2(0.5, 0.5)) < need:
			return false
	for b in boulders:
		if centre.distance_to(Vector2(b) + Vector2(0.5, 0.5)) < float(p["mound_boulder_cells"]):
			return false
	for o in taken:
		if centre.distance_to(Vector2(o) + Vector2(1.0, 0.5)) < spacing:
			return false
	return true

static func _pick_mounds(cands: Array[Vector2i], p: Dictionary, boulders: Array[Vector2i], spacing: float, clear: float, want: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var protect: Array = p["protect"]
	# the first: in the band from the house, the nearest band first
	if not protect.is_empty():
		var house: Vector2i = protect[0][0]
		for step in p["mound_range_steps"]:
			var range_v: Vector2 = step
			for c in cands:
				var d: float = (Vector2(c) + Vector2(1.0, 0.5)).distance_to(Vector2(house) + Vector2(0.5, 0.5))
				if d >= range_v.x and d <= range_v.y and _mound_fits(c, p, boulders, out, spacing, clear):
					out.append(c)
					break
			if not out.is_empty():
				break
	for c in cands:
		if out.size() >= want:
			break
		if not out.has(c) and _mound_fits(c, p, boulders, out, spacing, clear):
			out.append(c)
	return out

# THE CLAY DEPOSITS: from the island seed alone. {"cells": Array[Vector2i] (the wanted count first, then spare ones: the placement skips any that the dock or a building takes), "want": the count
# the seed asks for (clay_min .. clay_max), fewer when the stream has too few straight banks}. Candidates are the stream's BANK cells: dry land on exactly ONE of the four sides (the picture is
# a straight bank, clay on the land side and water on the other three; ClayDeposit turns it to the land side), no sea within one cell, clear of the protected places, the boulders and the rocky
# mounds, the clean ones (nothing sticks out on the diagonals) first, taken in a seeded order. Cells that would need a corner picture are skipped.
static func _place_clay(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, p: Dictionary, seed_value: int, boulders: Array[Vector2i], mounds: Array[Vector2i], stream: Array[Vector2i]) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 1299709 + 23
	var want: int = int(p["clay_min"]) + rng.randi() % maxi(1, int(p["clay_max"]) - int(p["clay_min"]) + 1)
	var at := func(c: Vector2i) -> int:
		var lx: int = c.x - origin.x
		var ly: int = c.y - origin.y
		if lx < 0 or ly < 0 or lx >= cols or ly >= rows:
			return 0
		return land[ly * cols + lx]
	var clear: float = float(p["clay_clear_cells"])
	var first: Array[Vector2i] = []
	var second: Array[Vector2i] = []
	for c in stream:
		if int(at.call(c)) != 2:
			continue
		var sea_near: bool = false
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if int(at.call(c + Vector2i(dx, dy))) == 0:
					sea_near = true
		if sea_near:
			continue
		var blocked: bool = false
		for entry in p["protect"]:
			if Vector2(c - (entry[0] as Vector2i)).length() <= float(entry[1]) + clear:
				blocked = true
		for b in boulders:
			if Vector2(c - b).length() < 2.5:
				blocked = true
		for m in mounds:
			if (Vector2(c) + Vector2(0.5, 0.5)).distance_to(Vector2(m) + Vector2(1.0, 0.5)) < 4.0:
				blocked = true
		if blocked:
			continue
		# a BANK cell has dry land on exactly ONE of its four sides (the picture is a straight bank: clay along that side, water on the other three); a CLEAN bank has no land on the two diagonals of the
		# water side either (nothing sticks out beside it). Cells that touch land on two or more sides (a bend, an inlet, a one-cell channel: they would need a corner picture) are never used.
		var land_sides: Array[int] = []
		for i in 4:
			if int(at.call(c + SIDE_STEPS[i])) == 1:
				land_sides.append(i)
		if land_sides.size() != 1:
			continue
		var far: int = (land_sides[0] + 2) % 4
		var diag_a: Vector2i = c + SIDE_STEPS[far] + SIDE_STEPS[(far + 1) % 4]
		var diag_b: Vector2i = c + SIDE_STEPS[far] + SIDE_STEPS[(far + 3) % 4]
		if int(at.call(diag_a)) != 1 and int(at.call(diag_b)) != 1:
			first.append(c)
		else:
			second.append(c)
	var shuffle := func(arr: Array[Vector2i], salt: int) -> void:
		var r := RandomNumberGenerator.new()
		r.seed = int(seed_value) * 1299709 + 23 + salt
		for i in range(arr.size() - 1, 0, -1):
			var j: int = r.randi() % (i + 1)
			var t: Vector2i = arr[i]
			arr[i] = arr[j]
			arr[j] = t
	shuffle.call(first, 1)
	shuffle.call(second, 2)
	var all: Array[Vector2i] = []
	all.append_array(first)
	all.append_array(second)
	var keep: int = want + int(p["clay_extra"])
	if all.size() > keep:
		all.resize(keep)
	return {"cells": all, "want": mini(want, all.size()) if all.size() < want else want}

# The four sides in the order the shore pieces use (0 N, 1 E, 2 S, 3 W).
const SIDE_STEPS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]

# Dry land cells with only dry land (no sea, no stream) within `beach` cells.
static func _inland_cells(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, beach: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			var ok: bool = true
			for dy in range(-beach, beach + 1):
				for dx in range(-beach, beach + 1):
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= cols or ny >= rows or land[ny * cols + nx] != 1:
						ok = false
			if ok:
				out.append(Vector2i(x, y) + origin)
	return out

# The candidates in their order that keep `clear` cells from the house (the first protected place; the other protected places keep 3 cells less, at least 5) and `spacing` from each other.
static func _pick_boulders(cells: Array[Vector2i], protect: Array, clear: float, spacing: float, want: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in cells:
		var fine: bool = true
		var idx: int = 0
		for entry in protect:
			var need: float = clear if idx == 0 else maxf(5.0, clear - 3.0)
			idx += 1
			if Vector2(c - (entry[0] as Vector2i)).length() < need:
				fine = false
				break
		if not fine:
			continue
		for o in out:
			if Vector2(c - o).length() < spacing:
				fine = false
				break
		if fine:
			out.append(c)
			if out.size() >= want:
				break
	return out

# THE STREAM: returns {"stream": Array[Vector2i], "spring": Array[Vector2i], "mouth": Vector2i}. Marks the cells in `land` with 2.
static func _carve_stream(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, land_rect: Rect2i, p: Dictionary, seed_value: int) -> Dictionary:
	var out: Dictionary = {"stream": [] as Array[Vector2i], "spring": [] as Array[Vector2i], "mouth": Vector2i(-9999, -9999)}
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 7919 + 17
	var protect: Array = p["protect"]
	if protect.is_empty():
		return out
	var anchor: Vector2i = protect[0][0]
	var spring_range: Vector2 = p["spring_distance"]
	var is_land := func(c: Vector2i) -> bool:
		var lx: int = c.x - origin.x
		var ly: int = c.y - origin.y
		return lx >= 0 and ly >= 0 and lx < cols and ly < rows and land[ly * cols + lx] == 1
	var near_sea := func(c: Vector2i) -> bool:
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			var lx: int = n.x - origin.x
			var ly: int = n.y - origin.y
			if lx < 0 or ly < 0 or lx >= cols or ly >= rows or land[ly * cols + lx] == 0:
				return true
		return false
	# a cell is free for water when it is land, not inside any protected place (and one cell round it), and not on the north coast where the ship docks
	var free_for_water := func(c: Vector2i, margin: float) -> bool:
		if not is_land.call(c) or not land_rect.has_point(c):
			return false
		for entry in protect:
			if Vector2(c - (entry[0] as Vector2i)).length() <= float(entry[1]) + margin:
				return false
		return true
	# steps from the sea over the land (a spring needs ground round it)
	var sea_dist: Dictionary = {}
	var queue: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y) + origin
			if land[y * cols + x] == 1 and near_sea.call(c):
				sea_dist[c] = 1
				queue.append(c)
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if not sea_dist.has(n) and is_land.call(n):
				sea_dist[n] = int(sea_dist[c]) + 1
				queue.append(n)
	# the spring: inland, spring_distance cells from the cabin, on the side away from the north coast
	var candidates: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y) + origin
			if not free_for_water.call(c, 2.0) or int(sea_dist.get(c, 0)) < 4:
				continue
			var d: float = Vector2(c - anchor).length()
			if d >= spring_range.x and d <= spring_range.y and c.y >= anchor.y - 1:
				candidates.append(c)
	if candidates.is_empty():
		return out
	var spring: Vector2i = candidates[rng.randi() % candidates.size()]
	# the way to the coast: the cheapest walk over free land with a seeded wobble in the cost (so it meanders), ending beside the sea, not on the north coast, at least
	# stream_min_length cells long
	var noise := FastNoiseLite.new()
	noise.seed = seed_value + 101
	noise.frequency = 0.35
	var best_cost: Dictionary = {spring: 0.0}
	var came: Dictionary = {}
	var steps: Dictionary = {spring: 0}
	var open: Array[Vector2i] = [spring]
	var target := Vector2i(-9999, -9999)
	var min_len: int = int(p["stream_min_length"])
	while not open.is_empty():
		# (the cheapest open cell; the list is small)
		var bi: int = 0
		for i in open.size():
			if float(best_cost[open[i]]) < float(best_cost[open[bi]]):
				bi = i
		var cur: Vector2i = open[bi]
		open.remove_at(bi)
		if int(steps[cur]) >= min_len and near_sea.call(cur) and cur.y >= anchor.y - 2:
			target = cur
			break
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = cur + d
			if not free_for_water.call(n, 1.0) and not (near_sea.call(n) and is_land.call(n) and free_for_water.call(n, 0.0)):
				continue
			var cost: float = float(best_cost[cur]) + 1.0 + 1.6 * absf(noise.get_noise_2d(float(n.x), float(n.y)))
			if not best_cost.has(n) or cost < float(best_cost[n]) - 0.0001:
				best_cost[n] = cost
				came[n] = cur
				steps[n] = int(steps[cur]) + 1
				if not open.has(n):
					open.append(n)
	if target.x < -9000:
		return out
	var path: Array[Vector2i] = []
	var walk: Vector2i = target
	while walk != spring:
		path.append(walk)
		walk = came[walk]
	path.append(spring)
	path.reverse()
	var stream: Array[Vector2i] = []
	var mark := func(c: Vector2i) -> void:
		if is_land.call(c) and free_for_water.call(c, 0.0) and not stream.has(c):
			stream.append(c)
	# two cells wide: the path and a neighbour at its side (the side changes now and then: the stream wanders)
	var side: int = 1
	for i in path.size():
		var c: Vector2i = path[i]
		mark.call(c)
		var dir: Vector2i = (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)])
		var perp := Vector2i(-signi(dir.y), signi(dir.x)) if absi(dir.x) + absi(dir.y) > 0 else Vector2i(1, 0)
		if perp == Vector2i.ZERO:
			perp = Vector2i(1, 0)
		if i % 5 == 4 and rng.randf() < 0.5:
			side = -side
		mark.call(c + perp * side)
		# a diagonal step leaves a corner: the cell between is water too (the stream is one piece)
		if i > 0 and path[i - 1].x != c.x and path[i - 1].y != c.y:
			mark.call(Vector2i(c.x, path[i - 1].y))
	# the spring pond: a few cells round the head of the stream
	var pond: Array[Vector2i] = []
	for off in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
		var c2: Vector2i = spring + off
		if is_land.call(c2) and free_for_water.call(c2, 0.0):
			pond.append(c2)
			if not stream.has(c2):
				stream.append(c2)
	for c3 in stream:
		land[(c3.y - origin.y) * cols + (c3.x - origin.x)] = 2
	out["stream"] = stream
	out["spring"] = pond
	out["mouth"] = target
	return out

# Cells (in world cell coordinates) reachable over land and bridges from any of `seeds` that is land or a bridge (all the protected places end up in the piece that holds
# them: they are one island); the largest piece when no seed is passable.
static func _walkable_component(land: PackedByteArray, cols: int, rows: int, origin: Vector2i, bridges: Dictionary, seeds: Array[Vector2i]) -> Dictionary:
	var passable := func(c: Vector2i) -> bool:
		var lx: int = c.x - origin.x
		var ly: int = c.y - origin.y
		if lx < 0 or ly < 0 or lx >= cols or ly >= rows:
			return false
		return land[ly * cols + lx] != 0 or bridges.has(c)
	var starts: Array[Vector2i] = []
	for s in seeds:
		if passable.call(s):
			starts.append(s)
	if not starts.is_empty():
		return _flood_from(starts, passable)
	var best: Dictionary = {}
	var seen: Dictionary = {}
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y) + origin
			if seen.has(c) or not passable.call(c):
				continue
			var comp: Dictionary = _flood_from([c], passable)
			for k in comp:
				seen[k] = true
			if comp.size() > best.size():
				best = comp
	return best

static func _flood_from(starts: Array[Vector2i], passable: Callable) -> Dictionary:
	var comp: Dictionary = {}
	var queue: Array[Vector2i] = []
	for s in starts:
		if not comp.has(s):
			comp[s] = true
			queue.append(s)
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if comp.has(n) or not passable.call(n):
				continue
			comp[n] = true
			queue.append(n)
	return comp

static func _sea_reaching_edge(land: PackedByteArray, cols: int, rows: int) -> Dictionary:
	var seen: Dictionary = {}
	var queue: Array[Vector2i] = []
	for x in cols:
		for y in [0, rows - 1]:
			if land[y * cols + x] == 0 and not seen.has(Vector2i(x, y)):
				seen[Vector2i(x, y)] = true
				queue.append(Vector2i(x, y))
	for y in rows:
		for x in [0, cols - 1]:
			if land[y * cols + x] == 0 and not seen.has(Vector2i(x, y)):
				seen[Vector2i(x, y)] = true
				queue.append(Vector2i(x, y))
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if n.x < 0 or n.y < 0 or n.x >= cols or n.y >= rows or seen.has(n) or land[n.y * cols + n.x] != 0:
				continue
			seen[n] = true
			queue.append(n)
	return seen

# Steps (4-connected) from each cell to the nearest land cell (0 for land).
static func _distance_to_land(land: PackedByteArray, cols: int, rows: int) -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(cols * rows)
	dist.fill(-1)
	var queue: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			if land[y * cols + x] != 0:
				dist[y * cols + x] = 0
				queue.append(Vector2i(x, y))
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if n.x < 0 or n.y < 0 or n.x >= cols or n.y >= rows or dist[n.y * cols + n.x] >= 0:
				continue
			dist[n.y * cols + n.x] = dist[c.y * cols + c.x] + 1
			queue.append(n)
	for i in dist.size():
		if dist[i] < 0:
			dist[i] = 99
	return dist

# The mean number of sea cells between the map's edge and the land, over every row and column that holds land (a measure of "how wide the ocean is").
static func _average_ocean_width(land: PackedByteArray, cols: int, rows: int) -> float:
	var total: float = 0.0
	var n: int = 0
	for y in rows:
		var has_land: bool = false
		for x in cols:
			has_land = has_land or land[y * cols + x] != 0
		if not has_land:
			continue
		for from_left in [true, false]:
			var w: int = 0
			for i in cols:
				var x2: int = i if from_left else cols - 1 - i
				if land[y * cols + x2] != 0:
					break
				w += 1
			total += float(w)
			n += 1
	for x in cols:
		var has_land2: bool = false
		for y in rows:
			has_land2 = has_land2 or land[y * cols + x] != 0
		if not has_land2:
			continue
		for from_top in [true, false]:
			var w2: int = 0
			for i in rows:
				var y2: int = i if from_top else rows - 1 - i
				if land[y2 * cols + x] != 0:
					break
				w2 += 1
			total += float(w2)
			n += 1
	return total / float(maxi(1, n))

# The terrain at a world cell of a built island (SEA outside the data).
static func tile_at(island: Dictionary, cell: Vector2i) -> int:
	var o: Vector2i = island["origin"]
	var x: int = cell.x - o.x
	var y: int = cell.y - o.y
	if x < 0 or y < 0 or x >= int(island["cols"]) or y >= int(island["rows"]):
		return DEEP
	return (island["tiles"][y] as PackedByteArray)[x]
