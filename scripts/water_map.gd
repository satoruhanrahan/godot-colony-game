extends RefCounted

# The water of the world, as DATA: one static map of the 20x20 tiles (32 px) saying what each tile is, plus the
# queries everything uses (is_water, is_shallow, nearest_water, speed_factor ...) and the water-aware routing the
# colonists, the workers and the player's click-to-walk share. The pictures and the collision are made from it by
# WaterLayer. Thirst (later) should use the same queries.
#
# THE ISLAND. The map is an island in the ocean: the ocean (SEA: shallow-looking, DEEP: far from the coast) is made by IslandGen.build_island and fills the ring of cells all round
# the 20 x 20 square the game was built on and bites irregular bays into its edges; the data (`tiles`, `origin`, `cols`, `rows`) covers the whole map, so cell coordinates can be
# negative. The ocean is not walkable and nothing is built, tilled or put on it or within one cell of it (it blocks everybody like deep water: a collision body for the player,
# routing for everyone else). The jetty of the landing is laid over the ocean as PIER cells: walkable, not buildable. Past the data is open ocean.
#
# The world has ONE small FRESHWATER STREAM (IslandGen makes it from the island seed): a spring pond of a few cells inland and a stream about 2 tiles wide that meanders across the
# island to the coast, where it enters the sea at a river mouth. All of it is SHALLOW water you can walk through (slowed to creek_speed_multiplier, with a soft splash). Every water
# cell is FRESH (the stream and its pond: kind SHALLOW = FRESH) or SALT (the ocean: SEA and DEEP); only fresh water may fill a bucket, water crops or make dough, and
# find_fresh_water_near() is the ONE query for "where is water I can use" (a well would plug in there). Nothing is built, tilled, sown or put down on water
# (Footprints.rect_blocked says a rectangle touching ANY water is blocked).
#  - DEEP is the ocean far from the coast (IslandGen: sea cells more than shallow_cells from the land); it blocks everybody exactly like SEA (a collision body for the player, routing for
#    everyone else). How dark the water is drawn does not come from this: water_layer.gd goes by sea_distance.
#  - Routing (only does anything when there is deep water): an A* grid of 16 px cells where deep water is solid.
# All the numbers come from the FoodConfig "Water" group. Cells here are TILE cells (Vector2i of tile x, y).

const FoodConfig = preload("res://scripts/food_config.gd")
const FootstepSounds = preload("res://scripts/footstep_sounds.gd")

const IslandGen = preload("res://scripts/island_gen.gd")

const TILE: int = 32
# The 20 x 20 square the game was built on: the creek is carved inside it, and the island's land lies inside it.
const CREEK_COLS: int = 20
const CREEK_ROWS: int = 20
const SUB: int = 16

const LAND: int = 0
const SHALLOW: int = 1
const FRESH: int = 1   # (the same cells: the stream and its spring pond are the shallow, walkable, fresh water)
const DEEP: int = 2
const SEA: int = 3
const PIER: int = 4

# The cells of the whole map (the island with its ocean): the first cell, how many, and the terrain of each (row by row).
static var origin: Vector2i = Vector2i.ZERO
static var cols: int = CREEK_COLS
static var rows: int = CREEK_ROWS
static var tiles: PackedByteArray = PackedByteArray()
static var active: bool = false
# Goes up whenever `tiles` changes (whoever writes into `tiles` calls changed()): the water edge lists of the SpatialIndex are made again.
static var version: int = 0
# How far every cell of the sea lies from the nearest land, in cells (row by row like `tiles`; 0 on land and fresh water): made once with the island. Only the PICTURE uses it
# (water_layer.gd darkens the ocean with it): what is water, and for whom, is `tiles` alone.
static var sea_distance: PackedInt32Array = PackedInt32Array()
# The island as built (IslandGen's data) and its seed; the cells of the jetty.
static var island: Dictionary = {}
static var island_seed: int = 0
static var island_protect: Array = []   # (the cells kept as land, as the island was built: for the tests)
static var pier_cells: Array[Vector2i] = []
# The cells the gangplank lies over (ocean while it is pulled in, PIER while it is laid): set_gangplank_cells at the start, set_gangplank(on) as it comes and goes.
static var gangplank_cells: Array[Vector2i] = []
static var _gang_saved: Dictionary = {}
# The cells the boulders stand on (from the island seed: IslandGen._place_boulders).
static var boulder_cells: Array[Vector2i] = []
# The cells of the clay deposits' candidates, in the island seed's order (IslandGen._place_clay): the first clay_want are the intended ones, the rest spare.
static var clay_cells: Array[Vector2i] = []
static var clay_want: int = 0
# The cells the clay deposits were actually put on (GameStart._place_clay_deposits: the candidates the dock, the buildings and the landing did not take).
static var clay_placed: Array[Vector2i] = []
# The LEFT cells of the rocky mounds' 2 x 1 footprints (from the island seed: IslandGen._place_mounds): where a mine entrance may be dug (mine_site.gd). A mound that was dug out leaves the list.
static var mound_cells: Array[Vector2i] = []
const NO_CELL: Vector2i = Vector2i(-9999, -9999)
# Where the ship docks (DockPlanner's plan), or {}.
static var dock_plan: Dictionary = {}
# THE LANDING THE PLAYER CHOSE (LandingSites; the voyage, voyage.gd): {"cell": the shore cell, "sea": which way the sea lies, "point": its middle in px, "layout": {"landing", "player", "cabin", "pit_saw",
# "plank_yard"} in px}, or {} for the old fixed start. landing_point() is the one place that says where the settlement landed.
static var landing_site: Dictionary = {}
static var has_deep: bool = false
static var _astar: AStarGrid2D = null
# Every tile of the creek (all shallow), and how the map was found (for the report).
static var creek_tiles: Array[Vector2i] = []
static var creek_report: String = ""

# --- Making the map ---------------------------------------------------------------------------------------------

# The island and its stream, from the island seed alone (IslandGen.build_island): the same seed and the same protected places always give the same map. `cabin` is only the
# first protected place's position in the usual call; the stream's spring is placed relative to the first entry of `protect`.
static func generate(_cabin: Vector2 = Vector2(160, 73), seed_for_island: int = 7, protect: Array = [], margin: int = 5) -> void:
	island_seed = seed_for_island
	island_protect = protect.duplicate(true)
	# (`margin`: the cells of sea round the 20 x 20 square of land that the map holds; the fixed start keeps 5, a chosen landing has more room for the ship at anchor and its rowboat)
	island = IslandGen.build_island(seed_for_island, {"protect": protect, "margin": margin})
	origin = island["origin"]
	cols = int(island["cols"])
	rows = int(island["rows"])
	tiles = PackedByteArray()
	tiles.resize(cols * rows)
	for y in rows:
		var row: PackedByteArray = island["tiles"][y]
		for x in cols:
			tiles[y * cols + x] = row[x]
	sea_distance = island["sea_distance"]
	creek_tiles.clear()
	for c in island["stream"]:
		creek_tiles.append(c)
	boulder_cells.clear()
	for b in island.get("boulders", []):
		boulder_cells.append(b)
	mound_cells.clear()
	for mc in island.get("mounds", []):
		mound_cells.append(mc)
	clay_cells.clear()
	for cc in island.get("clay", []):
		clay_cells.append(cc)
	clay_want = int(island.get("clay_want", 0))
	creek_report = "stream of %d cells from the spring at %s to the river mouth at %s" % [creek_tiles.size(), str(island["spring"][0]) if not (island["spring"] as Array).is_empty() else "-", str(island["mouth"])]
	pier_cells.clear()
	pier_saved.clear()
	gangplank_cells.clear()
	_gang_saved.clear()
	dock_plan = {}
	landing_site = {}
	has_deep = true
	active = true
	_astar = null
	_build_astar()
	changed()

# Where the settlement landed (px): the chosen site's landing point, or `fallback` (the scene's LandingPoint) when the start is the old fixed one.
static func landing_point(fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if landing_site.is_empty() or not landing_site.has("layout"):
		return fallback
	return landing_site["layout"]["landing"]

# The left cell of the rocky mound that covers this cell, NO_CELL when none does.
static func mound_at_cell(cell: Vector2i) -> Vector2i:
	for m in mound_cells:
		if cell == m or cell == m + Vector2i(1, 0):
			return m
	return NO_CELL

static func is_mound_cell(cell: Vector2i) -> bool:
	return mound_at_cell(cell) != NO_CELL

# The sea distance of a cell (0: not sea, or no map). It stays what it was under a pier or the gangplank, so the water beneath them keeps its colour.
static func sea_distance_at(cell: Vector2i) -> int:
	var x: int = cell.x - origin.x
	var y: int = cell.y - origin.y
	if not active or x < 0 or y < 0 or x >= cols or y >= rows or sea_distance.size() != cols * rows:
		return 0
	return sea_distance[y * cols + x]

static func clear() -> void:
	tiles = PackedByteArray()
	sea_distance = PackedInt32Array()
	active = false
	_astar = null
	island = {}
	pier_cells.clear()
	dock_plan = {}
	changed()

static func changed() -> void:
	version += 1

static func _sub_cols() -> int:
	return cols * TILE / SUB

static func _sub_rows() -> int:
	return rows * TILE / SUB

static func origin_px() -> Vector2:
	return Vector2(origin * TILE)

static func _build_astar() -> void:
	_astar = AStarGrid2D.new()
	_astar.region = Rect2i(0, 0, _sub_cols(), _sub_rows())
	_astar.cell_size = Vector2(SUB, SUB)
	_astar.offset = Vector2(SUB * 0.5, SUB * 0.5)
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_astar.update()
	for sy in _sub_rows():
		for sx in _sub_cols():
			if blocks_kind(kind_at_tile(origin + Vector2i(sx * SUB / TILE, sy * SUB / TILE))):
				_astar.set_point_solid(Vector2i(sx, sy), true)

# --- Queries (the reusable ones: thirst can use them later) ------------------------------------------------------

static func tile_of(pos: Vector2) -> Vector2i:
	return Vector2i(floori(pos.x / TILE), floori(pos.y / TILE))

static func tile_rect(cell: Vector2i) -> Rect2:
	return Rect2(cell.x * TILE, cell.y * TILE, TILE, TILE)

static func kind_at_tile(cell: Vector2i) -> int:
	if not active:
		return LAND
	var x: int = cell.x - origin.x
	var y: int = cell.y - origin.y
	if x < 0 or y < 0 or x >= cols or y >= rows:
		return DEEP
	return tiles[y * cols + x]

# The ocean (SEA and DEEP): nothing walks on it. (The creek is SHALLOW and walkable; the jetty is PIER and walkable.)
static func blocks_kind(kind: int) -> bool:
	return kind == DEEP or kind == SEA

static func is_ocean(cell: Vector2i) -> bool:
	return blocks_kind(kind_at_tile(cell))

# Any water (the ocean, the creek, the jetty over it): nothing is built or put down on it.
static func is_water(cell: Vector2i) -> bool:
	return kind_at_tile(cell) != LAND

# The stream and its pond (walkable shallow FRESH water).
static func is_shallow(cell: Vector2i) -> bool:
	return kind_at_tile(cell) == SHALLOW

# FRESH water (the stream, the spring pond): what crops, the bucket and the dough may use.
static func is_fresh(cell: Vector2i) -> bool:
	return kind_at_tile(cell) == FRESH

# SALT water (the ocean, shallow or deep): no use for crops or dough.
static func is_salt(cell: Vector2i) -> bool:
	var k: int = kind_at_tile(cell)
	return k == SEA or k == DEEP

# 0 no water (land, the jetty), 1 fresh, 2 salt (the same numbers as IslandGen's water_type layer).
static func water_type(cell: Vector2i) -> int:
	if is_fresh(cell):
		return IslandGen.WATER_FRESH
	if is_salt(cell):
		return IslandGen.WATER_SALT
	return IslandGen.WATER_NONE

# THE ONE QUERY FOR "WHERE IS WATER I CAN USE": the nearest FRESH water cell a walker at `pos` can reach (by the distance to the cell's rectangle), or Vector2i(-9999, -9999) when there is
# none. Every user of water (the player's bucket, the Farmer, the Cook, the dough) asks this, never nearest_water. A WELL, when there is one, plugs in HERE: it is one more source of
# fresh water, so this function would also consider the wells' cells (and a well would answer for the colonists in the same way).
static func find_fresh_water_near(pos: Vector2, max_distance_px: float = INF) -> Vector2i:
	var none := Vector2i(-9999, -9999)
	if not active:
		return none
	if SpatialIndex.full_scan:
		return find_fresh_water_scan(pos, max_distance_px)
	# Look in a square that grows until the nearest cell in it is certain. One cell, alone at the least distance and reachable, is the answer the whole list would give;
	# anything else (cells equally near, the nearest cut off) is settled the old way, with the whole list.
	var radius: float = minf(max_distance_px, SpatialIndex.BUCKET)
	while true:
		var best: Vector2i = none
		var best_d: float = INF
		var alike: int = 0
		for c in SpatialIndex.fresh_cells_within(pos, radius):
			if kind_at_tile(c) != FRESH:
				continue
			var d: float = distance_to_tile(pos, c)
			if d < best_d:
				best_d = d
				best = c
				alike = 1
			elif d == best_d:
				alike += 1
		if best != none:
			if alike == 1 and _reachable(pos, tile_rect(best).get_center()):
				return best
			return find_fresh_water_scan(pos, max_distance_px)
		# (nothing within the radius: done when that was as far as asked, or the whole map)
		if radius >= max_distance_px or radius > (absf(pos.x) + absf(pos.y) + float(cols + rows) * TILE):
			return none
		radius = minf(max_distance_px, radius * 2.0)
	return none

# (the old way, every fresh cell sorted by distance: the settling of ties, and what the check compares with)
static func find_fresh_water_scan(pos: Vector2, max_distance_px: float = INF) -> Vector2i:
	var none := Vector2i(-9999, -9999)
	if not active:
		return none
	var ranked: Array = []
	for c in creek_tiles:
		if kind_at_tile(c) != FRESH:
			continue
		var d: float = distance_to_tile(pos, c)
		if d <= max_distance_px:
			ranked.append([d, c])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	# (the nearest one a walker can get to: the fresh cells are walkable shallows, so this is almost always the first; the router says when one is cut off)
	for i in mini(ranked.size(), 12):
		var cell: Vector2i = ranked[i][1]
		if _reachable(pos, tile_rect(cell).get_center()):
			return cell
	return none

# Every use of water that was taken (a scoop into a bucket): how many, and the ones that came from a cell that is not fresh (there must be none: the bug-bash and the self-check look).
static var water_uses: int = 0
static var salt_uses: Array = []
static func record_use(cell: Vector2i, who: String) -> void:
	water_uses += 1
	if not is_fresh(cell):
		salt_uses.append("%s took water from the cell %s (type %d)" % [who, str(cell), water_type(cell)])

# Is there a way on foot from `from` to `to` (the water router; true when it is not active)?
static func _reachable(from: Vector2, to: Vector2) -> bool:
	if not active or _astar == null:
		return true
	if line_clear(from, to, 2.0):
		return true
	var a: Vector2i = _nearest_free_sub(_sub_of(from))
	var b: Vector2i = _nearest_free_sub(_sub_of(to))
	return _astar.get_id_path(a, b).size() >= 2

# "Deep" in the old sense, "water you cannot walk through": the ocean.
static func is_deep(cell: Vector2i) -> bool:
	return blocks_kind(kind_at_tile(cell))

static func deep_at(pos: Vector2) -> bool:
	return blocks_kind(kind_at_tile(tile_of(pos)))

# Is the ocean within `r` cells (Chebyshev) of this cell (the cell itself too)?
static func cell_near_ocean(cell: Vector2i, r: int = 1) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if is_ocean(cell + Vector2i(dx, dy)):
				return true
	return false

# Does this rectangle come within `cells` cells of the ocean?
static func rect_near_ocean(rect: Rect2, cells: int = 1) -> bool:
	if not active:
		return false
	var a: Vector2i = tile_of(rect.position) - Vector2i(cells, cells)
	var b: Vector2i = tile_of(rect.end - Vector2(0.001, 0.001)) + Vector2i(cells, cells)
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if is_ocean(Vector2i(x, y)):
				return true
	return false

static func set_gangplank_cells(cells: Array[Vector2i]) -> void:
	gangplank_cells = cells.duplicate()
	_gang_saved.clear()

# The gangplank is laid (its cells become PIER: walkable) or pulled in (they are the ocean again); the routing is rebuilt.
static func set_gangplank(on: bool) -> void:
	for c in gangplank_cells:
		var x: int = c.x - origin.x
		var y: int = c.y - origin.y
		if x < 0 or y < 0 or x >= cols or y >= rows:
			continue
		var i: int = y * cols + x
		if on:
			if not _gang_saved.has(c):
				_gang_saved[c] = tiles[i]
			tiles[i] = PIER
		elif _gang_saved.has(c):
			tiles[i] = _gang_saved[c]
			_gang_saved.erase(c)
	_build_astar()
	changed()

# The cells of a pier the PLAYER built (pier.gd): they become PIER (walkable, not buildable) and what they were (the sea) is kept to give back when the pier is taken down. Unlike set_pier (the
# old generated boardwalk of the fixed start) it adds to what is there and can be undone.
static var pier_saved: Dictionary = {}

static func add_pier_cells(cells: Array[Vector2i]) -> void:
	for c in cells:
		var x: int = c.x - origin.x
		var y: int = c.y - origin.y
		if x < 0 or y < 0 or x >= cols or y >= rows:
			continue
		var i: int = y * cols + x
		if not pier_saved.has(c):
			pier_saved[c] = tiles[i]
		tiles[i] = PIER
		if not pier_cells.has(c):
			pier_cells.append(c)
	_build_astar()
	changed()

static func remove_pier_cells(cells: Array[Vector2i]) -> void:
	for c in cells:
		var x: int = c.x - origin.x
		var y: int = c.y - origin.y
		if x >= 0 and y >= 0 and x < cols and y < rows and pier_saved.has(c):
			tiles[y * cols + x] = pier_saved[c]
		pier_saved.erase(c)
		pier_cells.erase(c)
	_build_astar()
	changed()

# The jetty: these cells become PIER (walkable); the routing is rebuilt.
static func set_pier(cells: Array[Vector2i]) -> void:
	pier_cells = cells.duplicate()
	for c in cells:
		var x: int = c.x - origin.x
		var y: int = c.y - origin.y
		if x >= 0 and y >= 0 and x < cols and y < rows:
			tiles[y * cols + x] = PIER
	_build_astar()
	changed()

# The nearest ocean cell to a point (by the distance to the cell's rectangle); Vector2i(-9999, -9999) when there is none (or none within `max_px`).
static func nearest_ocean(pos: Vector2, max_px: float = INF) -> Vector2i:
	if SpatialIndex.full_scan:
		var scanned: Vector2i = nearest_ocean_scan(pos)
		return scanned if scanned == NO_CELL or distance_to_tile(pos, scanned) <= max_px else NO_CELL
	return SpatialIndex.nearest_water_cell(SpatialIndex.OCEAN, pos, max_px)

# (the old way, every cell of the map: kept to compare with, see SpatialIndex.full_scan)
static func nearest_ocean_scan(pos: Vector2) -> Vector2i:
	var best: Vector2i = Vector2i(-9999, -9999)
	var best_d: float = INF
	if not active:
		return best
	for y in rows:
		for x in cols:
			var cell := Vector2i(x, y) + origin
			if not blocks_kind(kind_at_tile(cell)):
				continue
			var d: float = distance_to_tile(pos, cell)
			if d < best_d:
				best_d = d
				best = cell
	return best

static func shallow_at(pos: Vector2) -> bool:
	return kind_at_tile(tile_of(pos)) == SHALLOW

# The nearest water tile to a point (by the distance to the tile's rectangle), as a tile cell; Vector2i(-9999, -9999)
# when there is none. `only_shallow` restricts it to the walkable water.
static func nearest_water(pos: Vector2, only_shallow: bool = false, max_px: float = INF) -> Vector2i:
	if SpatialIndex.full_scan:
		var scanned: Vector2i = nearest_water_scan(pos, only_shallow)
		return scanned if scanned == NO_CELL or distance_to_tile(pos, scanned) <= max_px else NO_CELL
	return SpatialIndex.nearest_water_cell(SpatialIndex.SHALLOW_WATER if only_shallow else SpatialIndex.ANY_WATER, pos, max_px)

# (the old way, every cell of the map: kept to compare with)
static func nearest_water_scan(pos: Vector2, only_shallow: bool = false) -> Vector2i:
	var best: Vector2i = Vector2i(-9999, -9999)
	var best_d: float = INF
	if not active:
		return best
	for y in rows:
		for x in cols:
			var cell := Vector2i(x, y) + origin
			var kind: int = kind_at_tile(cell)
			if kind == LAND or (only_shallow and kind != SHALLOW):
				continue
			var d: float = distance_to_tile(pos, cell)
			if d < best_d:
				best_d = d
				best = cell
	return best

# The distance from a point to the closest point of a tile's rectangle (0 inside it).
static func distance_to_tile(pos: Vector2, cell: Vector2i) -> float:
	return closest_point_in_tile(pos, cell).distance_to(pos)

static func closest_point_in_tile(pos: Vector2, cell: Vector2i) -> Vector2:
	var r: Rect2 = tile_rect(cell)
	return Vector2(clampf(pos.x, r.position.x, r.end.x), clampf(pos.y, r.position.y, r.end.y))

# How much shallow water slows whoever stands at this point (1 on land).
static func speed_factor(pos: Vector2) -> float:
	if active and shallow_at(pos):
		return FoodConfig.cfg().creek_speed_multiplier
	return 1.0

# Does this ground rectangle touch any water (so nothing is built, tilled or put down on it)?
static func rect_has_water(rect: Rect2) -> bool:
	if not active:
		return false
	var a: Vector2i = tile_of(rect.position)
	var b: Vector2i = tile_of(rect.end - Vector2(0.001, 0.001))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if kind_at_tile(Vector2i(x, y)) != LAND:
				return true
	return false

static func rect_has_deep(rect: Rect2) -> bool:
	if not active:
		return false
	var a: Vector2i = tile_of(rect.position)
	var b: Vector2i = tile_of(rect.end - Vector2(0.001, 0.001))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if blocks_kind(kind_at_tile(Vector2i(x, y))):
				return true
	return false

# --- Routing -----------------------------------------------------------------------------------------------------

# Is the straight line a -> b clear of deep water (with `margin` px of room on both sides)?
static func line_clear(a: Vector2, b: Vector2, margin: float = 4.0) -> bool:
	if not active:
		return true
	# (no sea in any tile the line or its sides pass through: nothing to sample. Most walks are far from the sea.)
	if not sea_near_line(a, b, absf(margin) + 0.5):
		return true
	return line_clear_sampled(a, b, margin)

# Is there sea (or the end of the map) in any tile within `pad` px of the straight line?
static func sea_near_line(a: Vector2, b: Vector2, pad: float) -> bool:
	var lo: float = minf(a.x, b.x) - pad
	var hi: float = maxf(a.x, b.x) + pad
	var dx: float = b.x - a.x
	for tx in range(floori(lo / TILE), floori(hi / TILE) + 1):
		var y0: float = a.y
		var y1: float = b.y
		if absf(dx) > 0.0001:
			var t0: float = clampf((tx * TILE - pad - a.x) / dx, 0.0, 1.0)
			var t1: float = clampf(((tx + 1) * TILE + pad - a.x) / dx, 0.0, 1.0)
			y0 = a.y + (b.y - a.y) * t0
			y1 = a.y + (b.y - a.y) * t1
		var column: int = tx - origin.x
		for ty in range(floori((minf(y0, y1) - pad) / TILE), floori((maxf(y0, y1) + pad) / TILE) + 1):
			var row: int = ty - origin.y
			if column < 0 or row < 0 or column >= cols or row >= rows:
				return true
			var kind: int = tiles[row * cols + column]
			if kind == SEA or kind == DEEP:
				return true
	return false

# The line sampled every 4 px, both sides: the exact test (the self-check compares it with the quick one).
static func line_clear_sampled(a: Vector2, b: Vector2, margin: float = 4.0) -> bool:
	if not active:
		return true
	var d: Vector2 = b - a
	var length: float = d.length()
	if length < 0.01:
		return not deep_at(a)
	var dir: Vector2 = d / length
	var side: Vector2 = Vector2(-dir.y, dir.x) * margin
	var steps: int = int(ceilf(length / 4.0))
	for i in steps + 1:
		var p: Vector2 = a + dir * minf(length, i * 4.0)
		if deep_at(p) or deep_at(p + side) or deep_at(p - side):
			return false
	return true

static func _sub_of(pos: Vector2) -> Vector2i:
	var o: Vector2 = origin_px()
	return Vector2i(clampi(floori((pos.x - o.x) / SUB), 0, _sub_cols() - 1), clampi(floori((pos.y - o.y) / SUB), 0, _sub_rows() - 1))

static func _sub_centre(cell: Vector2i) -> Vector2:
	return origin_px() + Vector2(cell.x * SUB + SUB * 0.5, cell.y * SUB + SUB * 0.5)

# The nearest cell that is not deep water (the cell itself when it is not).
static func _nearest_free_sub(cell: Vector2i) -> Vector2i:
	if not _astar.is_point_solid(cell):
		return cell
	for ring in range(1, 12):
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var c := Vector2i(cell.x + dx, cell.y + dy)
				if _astar.region.has_point(c) and not _astar.is_point_solid(c):
					return c
	return cell

# The waypoints (ending at `to`, or at the nearest dry spot if `to` is in deep water) of a walk that keeps out of
# deep water: straight when that is clear, else through the A* grid (so across a ford), pulled straight where it can be.
static func route(from: Vector2, to: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if not active or _astar == null:
		out.append(to)
		return out
	if line_clear(from, to, 4.0):
		out.append(to)
		return out
	var a: Vector2i = _nearest_free_sub(_sub_of(from))
	var goal_cell: Vector2i = _nearest_free_sub(_sub_of(to))
	var ids: Array[Vector2i] = _astar.get_id_path(a, goal_cell)
	if ids.size() < 2:
		out.append(_sub_centre(goal_cell) if deep_at(to) else to)
		return out
	var points: Array[Vector2] = []
	for i in range(1, ids.size()):
		points.append(_sub_centre(ids[i]))
	# The end: the target itself unless it is in deep water.
	var end: Vector2 = to if not deep_at(to) else _sub_centre(goal_cell)
	points[points.size() - 1] = end if line_clear(points[maxi(0, points.size() - 2)], end, 3.0) else points[points.size() - 1]
	# Pull the route straight: from each point, go to the farthest later point it has a clear line to.
	var cur: Vector2 = from
	var i: int = 0
	while i < points.size():
		var far: int = i
		for j in range(points.size() - 1, i - 1, -1):
			if line_clear(cur, points[j], 4.0):
				far = j
				break
		out.append(points[far])
		cur = points[far]
		i = far + 1
	if out.is_empty() or out[out.size() - 1] != end:
		if line_clear(cur, end, 3.0):
			out.append(end)
	return out

# --- Reachability (for the self-check) ---------------------------------------------------------------------------

# Every 16 px cell a walker can reach from `start` without entering deep water or one of `obstacles` (rectangles),
# as a Dictionary keyed by cell.
static func flood(start: Vector2, obstacles: Array[Rect2]) -> Dictionary:
	var seen: Dictionary = {}
	var queue: Array[Vector2i] = [_sub_of(start)]
	seen[queue[0]] = true
	var head: int = 0
	var scols: int = _sub_cols()
	var srows: int = _sub_rows()
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if n.x < 0 or n.y < 0 or n.x >= scols or n.y >= srows or seen.has(n):
				continue
			var centre: Vector2 = _sub_centre(n)
			if deep_at(centre):
				continue
			var blocked: bool = false
			for r in obstacles:
				if r.has_point(centre):
					blocked = true
					break
			if blocked:
				continue
			seen[n] = true
			queue.append(n)
	return seen

static func flood_reaches(seen: Dictionary, point: Vector2, slack: int = 2) -> bool:
	var c: Vector2i = _sub_of(point)
	for dy in range(-slack, slack + 1):
		for dx in range(-slack, slack + 1):
			if seen.has(Vector2i(c.x + dx, c.y + dy)):
				return true
	return false

# --- Splashing -----------------------------------------------------------------------------------------------------

# Called after someone moves: in shallow water a splash every 12 px of walking.
static func walked(who: Node2D, step: float) -> void:
	# (Every walker reports its step here: the footsteps follow the distance walked.)
	FootstepSounds.walked(who, step)
	if not active or step <= 0.0 or not shallow_at(who.global_position):
		return
	var dist: float = float(who.get_meta(&"splash_dist", 0.0)) + step
	if dist >= 12.0:
		dist = 0.0
		AudioManager.play("splash", who.global_position, randf_range(0.92, 1.08), -8.0)
	who.set_meta(&"splash_dist", dist)
