class_name LandingSites
extends RefCounted

# WHERE THE PLAYER MAY LAND (the choice at the start of a game, see voyage.gd) - the island as data in, the sites and the words about them out.
#
# A LANDING SITE is an ANCHOR CELL A on the coast (a land cell of the shore row) and the side the sea is on (`sea`: a unit step, north (0,-1), south (0,1), east (1,0) or west (-1,0)). It is
# valid when:
#   - the shore is OPEN and FLAT: the five cells A-2 .. A+2 along the shore are land and the cell in front of each (towards the sea) is ocean: at least MIN_WIDTH cells of beach;
#   - the LAND BEHIND IT is clear for the settlement (layout()): the cabin with the pit saw and the plank yard behind it, the landing spot and the way between are dry land (no stream, no
#     ocean, not on the beach), hold no boulder, no clay deposit and no rocky mound (nobody builds on it) and not in front of one, and lie inside the map with
#     EDGE_MARGIN cells to spare (the map-edge rule of build_mode.gd: the front of a building is a cell inside the map);
#   - trees grow within FACT_RADIUS cells of it (not counting the ones the settlement itself would clear).
# The existing boardwalk and ship (dock_planner.gd) run north or south only: for a site on an east or west shore they are planned at the nearest north / south coast cell to the site.
# DISTINCT sites: valid anchors at least MIN_WIDTH cells apart (a long straight beach holds several). The island must have at least MIN_SITES of them, one with fresh water within
# WATER_RADIUS cells, one with a rocky mound (where a mine can be dug) within HILLS_RADIUS cells, at least MIN_MOUNDS mounds on the island, and trees at every one: check().
#
# Everything here reads the WaterMap statics (the island that is generated now) and the tree points of the layout; nothing is drawn or made.

const WaterMap = preload("res://scripts/water_map.gd")

const MIN_WIDTH: int = 5
const EDGE_MARGIN: int = 1
const FACT_RADIUS: float = 12.0
const WATER_RADIUS: float = 15.0
const HILLS_RADIUS: float = 20.0
const MIN_SITES: int = 3
const MIN_MOUNDS: int = 2
const MIN_TREES: int = 2
const TILE: float = 32.0
# The 20 x 20 square of cells the island's land lies in (WaterMap.CREEK_COLS x CREEK_ROWS).
const LAND_RECT: Rect2i = Rect2i(0, 0, 20, 20)
const SEAS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0), Vector2i(-1, 0)]

# --- Sites ---------------------------------------------------------------------------------------------------------------------------

# Every valid anchor of the current island, as [{"cell": Vector2i, "sea": Vector2i, "point": Vector2 (the middle of the shore cell, px)}], in reading order. `trees`: the tree points of the
# layout (Vector2 each).
static func find_sites(trees: Array) -> Array:
	var out: Array = []
	if not WaterMap.active:
		return out
	for y in range(LAND_RECT.position.y, LAND_RECT.end.y):
		for x in range(LAND_RECT.position.x, LAND_RECT.end.x):
			var cell := Vector2i(x, y)
			if WaterMap.kind_at_tile(cell) != WaterMap.LAND:
				continue
			for sea in SEAS:
				if not _flat_shore(cell, sea):
					continue
				var site: Dictionary = {"cell": cell, "sea": sea, "point": (Vector2(cell) + Vector2(0.5, 0.5)) * TILE}
				if not _land_behind(site):
					continue
				if tree_count_near(site, trees, FACT_RADIUS) < MIN_TREES:
					continue
				out.append(site)
	return out

static func tangent(sea: Vector2i) -> Vector2i:
	return Vector2i(1, 0) if sea.x == 0 else Vector2i(0, 1)

# MIN_WIDTH cells of open shore, centred on `cell`: the anchor touches the ocean, and each of the five cells along the shore is land with the ocean in front of it within one step (a beach
# that steps by a cell is still a beach; the ground in front is land all the way).
static func _flat_shore(cell: Vector2i, sea: Vector2i) -> bool:
	var half: int = MIN_WIDTH / 2
	var t: Vector2i = tangent(sea)
	if not WaterMap.is_ocean(cell + sea):
		return false
	for i in range(-half, half + 1):
		var c: Vector2i = cell + t * i
		if not LAND_RECT.has_point(c) or WaterMap.kind_at_tile(c) != WaterMap.LAND:
			return false
		if not WaterMap.is_ocean(c + sea):
			var step: Vector2i = c + sea
			if WaterMap.kind_at_tile(step) != WaterMap.LAND or not WaterMap.is_ocean(step + sea):
				return false
	return true

# The land the settlement stands on (layout()): dry, clear, inside the map, and off the beach (except the landing spot, which is at the shore on purpose).
static func _land_behind(site: Dictionary) -> bool:
	var inner := Rect2i(LAND_RECT.position + Vector2i(EDGE_MARGIN, EDGE_MARGIN), LAND_RECT.size - Vector2i(EDGE_MARGIN * 2, EDGE_MARGIN * 2))
	for spot in keep_out(site):
		var centre: Vector2 = spot[0]
		var radius_cells: float = float(spot[1]) / TILE
		var r: int = int(ceil(radius_cells))
		var base: Vector2i = WaterMap.tile_of(centre)
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c: Vector2i = base + Vector2i(dx, dy)
				if (Vector2(c) + Vector2(0.5, 0.5) - centre / TILE).length() > radius_cells:
					continue
				if WaterMap.kind_at_tile(c) != WaterMap.LAND or _in_the_way(c):
					return false
				if not inner.has_point(c) and bool(spot[2]):
					return false
				if bool(spot[2]) and WaterMap.cell_near_ocean(c, 1):
					return false
	return true

# A boulder or the rock face of the mine entrance (its two cells, the cell behind it and the two in front, and a cell round them).
static func _in_the_way(c: Vector2i) -> bool:
	if WaterMap.boulder_cells.has(c):
		return true
	# a rocky mound (its two cells, a cell round them, and the three cells in front of it: its open side)
	for m in WaterMap.mound_cells:
		if c.x >= m.x - 1 and c.x <= m.x + 2 and c.y >= m.y - 1 and c.y <= m.y + 3:
			return true
	return false

# The valid anchors at least MIN_WIDTH cells apart (the first in reading order wins a neighbourhood): the sites the island "has".
static func distinct(sites: Array) -> Array:
	var out: Array = []
	for s in sites:
		var apart: bool = true
		for o in out:
			if Vector2(s["cell"] - o["cell"]).length() < float(MIN_WIDTH):
				apart = false
				break
		if apart:
			out.append(s)
	return out

# --- The settlement at a site --------------------------------------------------------------------------------------------------------------------------

# Where everything of the first day goes for the site (the scene's own layout - the cabin with the pit saw and the plank yard behind it - turned to lie inland of the beach, whichever way
# the sea is): {"landing": where people land (inland of the shore), "player", "cabin", "pit_saw", "plank_yard"} in px.
const CABIN_INLAND: float = 4.0
const LANDING_INLAND: float = 2.0
const PIT_SAW_OFFSET: Vector2 = Vector2(34.0, 66.0)
const PLANK_YARD_OFFSET: Vector2 = Vector2(-70.0, 106.0)
const PLAYER_ALONG: float = 24.0

static func _at(site: Dictionary, along: float, inland: float) -> Vector2:
	var sea: Vector2i = site["sea"]
	var t: Vector2 = Vector2(tangent(sea))
	var u: Vector2 = Vector2(-sea.x, -sea.y)
	return (site["point"] as Vector2) + t * along + u * inland

static func layout(site: Dictionary) -> Dictionary:
	var sea: Vector2i = site["sea"]
	var t: Vector2 = Vector2(tangent(sea))
	var u: Vector2 = Vector2(-sea.x, -sea.y)
	var landing: Vector2 = _at(site, 0.0, LANDING_INLAND * TILE)
	var cabin: Vector2 = _at(site, 0.0, CABIN_INLAND * TILE)
	return {
		"landing": landing.round(),
		"player": (landing + t * PLAYER_ALONG).round(),
		"cabin": cabin.round(),
		"pit_saw": (cabin + t * PIT_SAW_OFFSET.x + u * PIT_SAW_OFFSET.y).round(),
		"plank_yard": (cabin + t * PLANK_YARD_OFFSET.x + u * PLANK_YARD_OFFSET.y).round(),
	}

# What the settlement takes, as [centre px, radius px, true when the spot must be off the beach and inside the map's margin]: the cabin, the pit saw, the plank yard, the landing spot and the
# way between the landing and the cabin. Trees inside these are cleared when the player lands; the self-check and the placement use this list.
static func keep_out(site: Dictionary) -> Array:
	var l: Dictionary = layout(site)
	var out: Array = [
		[l["cabin"], 56.0, true],
		[l["pit_saw"], 32.0, true],
		[l["plank_yard"], 32.0, true],
		[l["landing"], 40.0, false],
		[l["player"], 24.0, false],
	]
	var from: Vector2 = l["landing"]
	var to: Vector2 = l["cabin"]
	for i in range(1, 4):
		out.append([from.lerp(to, float(i) / 4.0), 20.0, false])
	return out

# --- Trees, water, hills (the numbers behind the words) -----------------------------------------------------------------------------------

static func in_keep_out(site: Dictionary, p: Vector2) -> bool:
	for k in keep_out(site):
		if p.distance_to(k[0]) < float(k[1]):
			return true
	return false

# How many of the trees are within `radius` cells of the anchor, not counting those the settlement itself would clear.
static func tree_count_near(site: Dictionary, trees: Array, radius: float) -> int:
	var centre: Vector2 = site["point"]
	var n: int = 0
	var spots: Array = keep_out(site)
	for p in trees:
		if p.distance_to(centre) > radius * TILE:
			continue
		var cleared: bool = false
		for k in spots:
			if p.distance_to(k[0]) < float(k[1]):
				cleared = true
				break
		if not cleared:
			n += 1
	return n

# The distance (cells) from the anchor to the nearest FRESH water cell, INF when there is none.
static func fresh_water_distance(cell: Vector2i) -> float:
	var best: float = INF
	for c in WaterMap.creek_tiles:
		if WaterMap.kind_at_tile(c) == WaterMap.FRESH:
			best = minf(best, Vector2(c - cell).length())
	return best

# The distance (cells) to the nearest rocky mound (the middle of its footprint), INF when there is none.
static func hills_distance(cell: Vector2i) -> float:
	var best: float = INF
	for m in WaterMap.mound_cells:
		best = minf(best, (Vector2(m) + Vector2(1.0, 0.5) - Vector2(cell) - Vector2(0.5, 0.5)).length())
	return best

# The middle of the nearest rocky mound to a cell (cells), Vector2.INF when there is none.
static func nearest_mound_centre(cell: Vector2i) -> Vector2:
	var best: float = INF
	var at: Vector2 = Vector2.INF
	for m in WaterMap.mound_cells:
		var d: float = (Vector2(m) + Vector2(1.0, 0.5) - Vector2(cell) - Vector2(0.5, 0.5)).length()
		if d < best:
			best = d
			at = Vector2(m) + Vector2(1.0, 0.5)
	return at

static func boulders_near(cell: Vector2i, radius: float) -> int:
	var n: int = 0
	for b in WaterMap.boulder_cells:
		if Vector2(b - cell).length() <= radius:
			n += 1
	return n

# Open FERTILE ground within `radius` cells: dry land that is not on the beach (no ocean within a cell), not in the way of the mine, boulders or clay, and not under the settlement.
static func fertile_cells_near(site: Dictionary, radius: float) -> int:
	var cell: Vector2i = site["cell"]
	var spots: Array = keep_out(site)
	var n: int = 0
	var r: int = int(ceil(radius))
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c: Vector2i = cell + Vector2i(dx, dy)
			if Vector2(dx, dy).length() > radius:
				continue
			if WaterMap.kind_at_tile(c) != WaterMap.LAND or WaterMap.cell_near_ocean(c, 1) or _in_the_way(c):
				continue
			var centre: Vector2 = (Vector2(c) + Vector2(0.5, 0.5)) * TILE
			var under: bool = false
			for k in spots:
				if centre.distance_to(k[0]) < float(k[1]):
					under = true
					break
			if not under:
				n += 1
	return n

# The compass word for a direction ("north", "north-east" ...).
static func compass(from: Vector2, to: Vector2) -> String:
	var d: Vector2 = to - from
	if d.length() < 0.001:
		return "here"
	var names: Array[String] = ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
	var step: int = int(round(d.angle() / (TAU / 8.0)))
	return names[posmod(step, 8)]

static func coast_word(sea: Vector2i) -> String:
	if sea.y < 0:
		return "north"
	if sea.y > 0:
		return "south"
	return "east" if sea.x > 0 else "west"

# --- The facts (counts and the plain words for them) ---------------------------------------------------------------------------------------------

# {"trees": n, "fresh": distance in cells (INF when none within the radius), "hills": distance (INF when none within the radius), "hills_dir": word, "boulders": n, "fertile": n, "coast": word}.
static func facts(site: Dictionary, trees: Array) -> Dictionary:
	var cell: Vector2i = site["cell"]
	var fresh: float = fresh_water_distance(cell)
	var hills: float = hills_distance(cell)
	var m: Vector2 = nearest_mound_centre(cell)
	return {
		"trees": tree_count_near(site, trees, FACT_RADIUS),
		"fresh": fresh if fresh <= FACT_RADIUS else INF,
		"hills": hills if hills <= FACT_RADIUS else INF,
		"hills_dir": compass(Vector2(cell) + Vector2(0.5, 0.5), m) if m != Vector2.INF else "",
		"boulders": boulders_near(cell, FACT_RADIUS),
		"fertile": fertile_cells_near(site, FACT_RADIUS),
		"coast": coast_word(site["sea"]),
	}

# The words for the thresholds (the panel and the self-check use the same functions).
static func trees_words(n: int) -> String:
	if n >= 8:
		return "Lots of trees"
	if n >= 4:
		return "Some trees"
	if n >= 1:
		return "A few trees"
	return "No trees nearby"

static func fresh_words(distance: float) -> String:
	if distance == INF:
		return "No fresh water nearby"
	if distance <= 6.0:
		return "Fresh water close by"
	return "Fresh water a short walk away"

static func hills_words(distance: float, dir_word: String) -> String:
	if distance == INF:
		return "No rocky mounds nearby"
	return "Rocky mounds to the %s" % dir_word

static func boulders_words(n: int) -> String:
	if n >= 3:
		return "Many boulders"
	if n >= 1:
		return "A few boulders"
	return "No boulders"

static func fertile_words(n: int) -> String:
	if n >= 150:
		return "Plenty of fertile land"
	if n >= 60:
		return "Some fertile land"
	return "Little fertile land"

# The lines of the panel, in order.
static func facts_lines(f: Dictionary) -> Array[String]:
	return [
		trees_words(int(f["trees"])),
		fresh_words(float(f["fresh"])),
		hills_words(float(f["hills"]), String(f["hills_dir"])),
		boulders_words(int(f["boulders"])),
		fertile_words(int(f["fertile"])),
	]

# --- The guard rails of the generator ------------------------------------------------------------------------------------------------------------

# {"ok": bool, "count": distinct sites, "water": bool, "hills": bool, "trees": bool, "why": String}: at least MIN_SITES distinct sites, one with fresh water within WATER_RADIUS cells, one with
# a rocky mound within HILLS_RADIUS cells (and at least MIN_MOUNDS mounds), and trees at every site (find_sites only lists sites that have them: `trees` is false only when there are none at all).
static func check(sites: Array) -> Dictionary:
	var set: Array = distinct(sites)
	var water: bool = false
	var hills: bool = false
	for s in set:
		if fresh_water_distance(s["cell"]) <= WATER_RADIUS:
			water = true
		if hills_distance(s["cell"]) <= HILLS_RADIUS:
			hills = true
	var why: PackedStringArray = []
	if set.size() < MIN_SITES:
		why.append("only %d landing site(s)" % set.size())
	if not water:
		why.append("no site with fresh water within %d cells" % int(WATER_RADIUS))
	if not hills:
		why.append("no site with a rocky mound within %d cells" % int(HILLS_RADIUS))
	if WaterMap.mound_cells.size() < MIN_MOUNDS:
		why.append("only %d rocky mound(s)" % WaterMap.mound_cells.size())
	return {"ok": why.is_empty(), "count": set.size(), "water": water, "hills": hills, "trees": not set.is_empty(), "why": ", ".join(why)}

# A REAL world at a landing site, made as the Shell makes it (the preview, the search for an island, the site, the world) - for the self-check and the bug-bash. `parent` takes the world; the site is the
# first distinct one on a north / south shore when `prefer_north_south` (else the first). A coroutine: `await` it.
static func landed_world(parent: Node, scene: PackedScene, first_seed: int = 11, prefer_north_south: bool = true) -> Node:
	var tree: SceneTree = parent.get_tree()
	var preview: Node = scene.instantiate()
	preview.intro_preview = true
	preview.island_seed = first_seed
	parent.add_child(preview)
	var sites: Array = distinct(preview.intro_sites)
	var all_sites: Array = preview.intro_sites.duplicate()
	var seed_value: int = preview.island_seed
	var trees: Array = preview.intro_trees
	parent.remove_child(preview)
	preview.queue_free()
	await tree.process_frame
	await tree.process_frame
	var site: Dictionary = sites[0]
	if prefer_north_south:
		for s in sites:
			if s["sea"].x == 0:
				site = s
				break
	var w: Node = scene.instantiate()
	w.island_seed = seed_value
	w.landing_site = site
	# (the landing without the sailing: the ship at anchor off the site, the rowboat beached in front of it, the player on the beach: Voyage.state_for_site)
	w.vessel_state = Voyage.state_for_site(site, all_sites, trees)
	w.tree_points_override = trees
	parent.add_child(w)
	return w

# The nearest valid anchor to a point (px); {} when there are none.
static func nearest(sites: Array, point: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = INF
	for s in sites:
		var d: float = (s["point"] as Vector2).distance_to(point)
		if d < best_d:
			best_d = d
			best = s
	return best
