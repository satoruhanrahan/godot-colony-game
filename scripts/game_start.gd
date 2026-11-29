extends Node2D

# The main scene's start-up switch.
#
# opening_mode ON (the new opening): the game starts with only the MainCharacter and his
# friend. The Storage, Sawmill and House that sit in the scene, and the Lumberjack, Hauler
# and Builder, are taken out before the game begins (freed, not hidden), so nothing of them
# exists in the world; the pit saw starts as marked ground; the MainCharacter starts at the
# LandingPoint with the friend. The player does everything by hand and builds the rest.
#
# opening_mode OFF: nothing here does anything, so the scene starts exactly as it used to
# (every worker automated, a finished pit saw, Storage, Sawmill and House in place).
@export var opening_mode: bool = true
# (The offsets below that place supplies near the landing point are no longer used: all the supplies are in the starting yard.)
# Where the MainCharacter starts, relative to the LandingPoint (the friend lands on it).
@export var player_start_offset: Vector2 = Vector2(24, 0)
# The only supplies in the opening, lying on the ground near the start (relative to the
# LandingPoint): a pile of 2 planks, a saw blade and the three tools (shovel, hammer, axe). The
# first pit saw needs the shovel to dig, the planks and the blade, and the hammer to finish it;
# the axe is for the trees. Each tool is the only one there is.
@export var starting_planks_offset: Vector2 = Vector2(40, -22)
@export var starting_blade_offset: Vector2 = Vector2(40, 10)
@export var starting_planks: int = 2
# The one hammer of the opening (building needs it in his hands), a short way from the planks
# and the blade.
@export var starting_hammer_offset: Vector2 = Vector2(58, -6)
@export var starting_shovel_offset: Vector2 = Vector2(74, -26)
@export var starting_axe_offset: Vector2 = Vector2(74, 14)
# The basket for picking berries, lying near the start with the other supplies.
@export var starting_basket_offset: Vector2 = Vector2(58, 28)

# The trees (see tree_scatter.gd): natural groves and lone trees instead of a grid, the same every run for the same seed.
@export_group("Island")
# The seed of the island (IslandGen.build_island): the same seed is always the same coast, so the starting layout is stable.
@export var island_seed: int = 11
# THE LANDING (voyage.gd, started by the Shell): the player sails, anchors, rows ashore and gets off where the settlement starts. The Shell makes the world twice.
#   intro_preview: the world as a PREVIEW for the intro: the island (the seed is searched from island_seed until the guard rails of LandingSites.check hold), its trees, boulders and mine, nothing of the
#     settlement (the cabin, the people, the clock, the colony are taken out) - the ship sails round it and the player chooses a site (intro_sites).
#   landing_site: the real world, made again with the seed that was found: the same island, the settlement (the cabin, the pit saw, the plank yard, the landing point, the player) moved to that
#     site (LandingSites.layout) and the boardwalk and ship planned at the nearest coast that has one. tree_points_override: the trees the preview showed (those in the settlement's way are cleared).
# Both empty / false (the default, which the tests and the bug-bash use): the old fixed start, exactly as it was.
var intro_preview: bool = false
# A landing the player chose (voyage.gd): where his ship and the rowboat lie and where he stepped ashore ({"ship_pos", "boat_pos", "shore", "player_at", "sites", "trees", ...}); the real world has a Voyage
# node from it (the ship at anchor, the rowboat beached) and the friend steps ashore beside the player.
var vessel_state: Dictionary = {}
var landing_site: Dictionary = {}
var tree_points_override: Array = []
# A SAVED GAME is being loaded (SaveSystem): the world is made again from the saved seed and nothing of a new game is put in it (no supplies, colonists, bushes or grass); WorldSaver.restore fills it.
var restoring: bool = false
var intro_sites: Array = []
var intro_trees: Array = []
var intro_attempts: int = 0
const INTRO_MAX_ATTEMPTS: int = 300
# The cells of sea round the island in a game that starts with the landing choice (the fixed start keeps 5): room for the ship at anchor and the rowboat on every coast.
const LANDING_MARGIN: int = 9
const PREVIEW_REMOVED: Array[String] = ["Cabin", "Storage", "Sawmill", "House", "Lumberjack", "Hauler", "Builder", "PitSaw", "PlankYard", "LandingPoint", "MainCharacter", "Camera2D", "Colony", "BuildMode", "OpeningHints", "GrassField", "BerryField", "GameClock", "DayNightTint", "ClockHud", "Hud", "WorkProgress"]
@export_group("Ship dock")
## How many cells the boardwalk runs out from the shore (its last row is a three-cell-wide head; the ship lies beyond its end).
@export var pier_length_cells: int = 3
## The shore cell the boardwalk starts from. (-9999, -9999) = the best coast cell near the cabin (DockPlanner); set a land cell with ocean in front of it to choose.
@export var dock_cell_override: Vector2i = Vector2i(-9999, -9999)
## HULL_ANCHOR: the point on the ship at the top edge of its hull (where the deck begins), in the pixels of res://sprites/ship.png (facing west). The gangplank's top-centre goes there and
## its bottom-centre at the end of the boardwalk; the ship docks where those are one plank length apart (DockPlanner). The default (62, 84) is the middle of the drawn ship at its deck
## row; (-1, -1) works it out from the picture again. Adjust it when the final ship art exists.
@export var hull_anchor: Vector2 = Vector2(62.0, 84.0)
## Nudges the ship's resting place (pixels, added to the planned berth) and the boarding point where people step between boardwalk and ship.
@export var ship_dock_offset: Vector2 = Vector2.ZERO
@export var boarding_offset: Vector2 = Vector2.ZERO
@export_group("Mine")
## The underground map's size in cells (32 px, like the world's) and how long one rock cell takes to dig with the pickaxe (seconds).
@export var mine_width: int = 48
@export var mine_height: int = 32
@export var dig_time: float = 6.0
@export_group("Trees")
# The scene used to hold this many trees on a regular grid; the new count is this times trees_count_multiplier.
@export var trees_original_count: int = 6
@export var trees_count_multiplier: float = 1.8
# 0 = a different layout every run.
@export var tree_seed: int = 4242
# No tree within this many tiles (32 px) of the cabin.
@export var tree_clear_radius_cabin: float = 6.0
# Spacing between neighbouring trees: close in a grove, far for a lone tree.
@export var tree_min_spacing_tiles: float = 1.5
@export var tree_max_spacing_tiles: float = 8.0
# The nearest tree to the cabin must stand between these (so the first trees are a sensible walk).
@export var tree_nearest_cabin_min_tiles: float = 8.0
@export var tree_nearest_cabin_max_tiles: float = 14.0
@export_group("")

# What the tree placement found, for the self-check and the report: {count, old, attempt, seed, report}.
var tree_layout: Dictionary = {}

const PlankPiles = preload("res://scripts/plank_piles.gd")
const ToolConfig = preload("res://scripts/tool_config.gd")
const TreeScatter = preload("res://scripts/tree_scatter.gd")
const TreeScene = preload("res://scenes/Tree.tscn")

# The tools of the opening and the export that says where each one starts.
const TOOLS: Dictionary = {&"hammer": &"starting_hammer_offset", &"shovel": &"starting_shovel_offset", &"axe": &"starting_axe_offset"}
const TOOL_GROUPS: Dictionary = {&"hammer": "hammers", &"shovel": "shovels", &"axe": "axes"}

const REMOVED_IN_OPENING: Array[String] = ["Storage", "Sawmill", "House", "Lumberjack", "Hauler", "Builder"]

# Runs before any child has been readied, so the removed nodes never start up (the
# Lumberjack, for instance, would otherwise claim a tree) and the pit saw reads its start
# state when it is readied.
func _enter_tree() -> void:
	add_to_group("world_root")
	# The water data first (before any child is readied, so the bushes, grass and everything else placed on the
	# ground keep out of it); its picture and collision are added once the tree is up.
	var cabin_node: Node2D = get_node_or_null("Cabin")
	var cabin_at: Vector2 = cabin_node.position if cabin_node != null else Vector2(160, 73)
	if intro_preview:
		_enter_preview(cabin_at)
		return
	WaterMap.generate(cabin_at, island_seed, _island_protect(), LANDING_MARGIN if not landing_site.is_empty() else 5)
	# the landing chosen by the player: the settlement moves to the site (the island was made with the places of the fixed start protected, as in the preview, so it is the same island)
	var relocated: bool = opening_mode and not landing_site.is_empty()
	if relocated:
		_relocate_settlement()
		# NO STARTING HOUSE: the player builds his own (the scene's Cabin is a finished house: it stays only at the old fixed start). Its place stays as a marker the layout is measured from.
		_remove_start_house()
		# NO STARTING PIT SAW either: the player places it from the Build menu (the planks and the blade came ashore for it: _unload_cargo).
		_remove_start_pit()
		cabin_node = get_node_or_null("Cabin")
		cabin_at = cabin_node.position if cabin_node != null else cabin_at
	# the landing on the coast nearest to the cabin (or, chosen by the player, to the site): planned now, so the trees keep off it (the quay's cells become PIER: walkable, not buildable)
	var avoid: Array = [[cabin_at, 40.0 if relocated else 56.0]]
	for spot in _mound_spots(64.0, 1.0):
		avoid.append(spot)
	for node_name in ["PitSaw", "House", "Storage", "Sawmill", "PlankYard", "MainCharacter", "LandingPoint"]:
		var n: Node2D = get_node_or_null(node_name)
		# (what the opening takes out of the scene is not in the way; the landing point and the player are AT the landing on purpose)
		if n != null and not (opening_mode and REMOVED_IN_OPENING.has(node_name)) and not (relocated and (node_name == "LandingPoint" or node_name == "MainCharacter")):
			avoid.append([n.position, 64.0])
	# THE BOARDWALK: the old fixed start (and BB_FIXED_START) still has the generated one. A landing the player chose has NONE: the shore is a plain beach, the ship lies at anchor offshore and a
	# rowboat comes ashore (ship_manager.gd); the player builds a pier (pier.gd) when he wants ships to dock.
	if not relocated:
		var dock: Dictionary = DockPlanner.dock_data(hull_anchor)
		WaterMap.dock_plan = DockPlanner.plan(cabin_at, avoid, pier_length_cells, dock_cell_override, dock)
		if not bool(WaterMap.dock_plan.get("ok", false)) and pier_length_cells > 2:
			# (the water in front of the coast is too shallow for the boardwalk and the ship: a shorter boardwalk is tried)
			push_warning("DockPlanner: no site for a boardwalk of %d cells, trying %d" % [pier_length_cells, pier_length_cells - 1])
			WaterMap.dock_plan = DockPlanner.plan(cabin_at, avoid, pier_length_cells - 1, dock_cell_override, dock)
		if bool(WaterMap.dock_plan.get("ok", false)):
			WaterMap.dock_plan["board_point"] = WaterMap.dock_plan["board_point"] + boarding_offset
			WaterMap.dock_plan["ship_offset"] = ship_dock_offset
			WaterMap.set_pier(WaterMap.dock_plan["quay_cells"])
			WaterMap.set_gangplank_cells(WaterMap.dock_plan["gangplank_cells"])
	print("ISLAND seed %d: %s; %s" % [island_seed, str(WaterMap.island["stats"]), String(WaterMap.dock_plan.get("report", ""))])
	_add_water_layer.call_deferred()
	_place_boulders()
	# the rocky mounds: the only places a mine can be dug (mine_site.gd). A landing the player chose has only the mounds (he has the entrance dug); the old fixed start (the tests and the bug-bash:
	# BB_FIXED_START) has a FINISHED mine on the first mound, so the mine code has something to run on.
	if not relocated:
		_make_fixed_mine()
	_place_mounds()
	_place_clay_deposits()
	# (debug only: F2 shows the draw order: the sort points of the y-sorted things and the layer of whatever is under the cursor)
	if OS.is_debug_build():
		add_child(DrawDebug.new())
	_place_trees()
	if relocated:
		_settle_people()
		if not vessel_state.is_empty():
			_add_voyage.call_deferred()
	if not opening_mode:
		WorldSaver.mark_scene_things(self)
		return
	for node_name in REMOVED_IN_OPENING:
		var node: Node = get_node_or_null(node_name)
		if node != null:
			remove_child(node)
			node.free()
	var pit = get_node_or_null("PitSaw")
	if pit != null:
		pit.starts_built = false

# THE PREVIEW (intro_preview): the island is made from island_seed on, one seed after another, until it holds the guard rails (LandingSites.check: at least three landing sites, one with fresh water
# within 15 cells, one with a rocky mound within 20 cells (and two on the island), trees at every one); which seed was used is printed. Then the island's things are put in (boulders, mounds, clay, trees) and
# the settlement, the people and the clock are taken out: only the island is left, for the ship to sail round.
func _enter_preview(cabin_at: Vector2) -> void:
	var protect: Array = _island_protect()
	var start_seed: int = island_seed
	var best_seed: int = start_seed
	var best_count: int = -1
	var found: bool = false
	var trees: Array = []
	var sites: Array = []
	intro_attempts = 0
	# (a saved game on the water: the island found then, not searched for again)
	for k in (0 if restoring else INTRO_MAX_ATTEMPTS):
		intro_attempts = k + 1
		var seed_now: int = start_seed + k
		WaterMap.generate(cabin_at, seed_now, protect, LANDING_MARGIN)
		var made: Array = _compute_trees(cabin_at)["points"]
		var found_sites: Array = LandingSites.find_sites(made)
		var verdict: Dictionary = LandingSites.check(found_sites)
		if int(verdict["count"]) > best_count:
			best_count = int(verdict["count"])
			best_seed = seed_now
		if bool(verdict["ok"]):
			found = true
			best_seed = seed_now
			trees = made
			sites = found_sites
			break
	if restoring:
		WaterMap.generate(cabin_at, start_seed, protect, LANDING_MARGIN)
		trees = _compute_trees(cabin_at)["points"]
		sites = LandingSites.find_sites(trees)
	elif not found:
		# (no seed in the range holds every guard rail: the one with most sites is used, and it is said)
		push_warning("LandingSites: no island in %d seeds from %d holds every guard rail; using seed %d with %d site(s)" % [INTRO_MAX_ATTEMPTS, start_seed, best_seed, maxi(best_count, 0)])
		WaterMap.generate(cabin_at, best_seed, protect, LANDING_MARGIN)
		trees = _compute_trees(cabin_at)["points"]
		sites = LandingSites.find_sites(trees)
	island_seed = best_seed
	intro_sites = sites
	intro_trees = trees
	var verdict_final: Dictionary = LandingSites.check(sites)
	print("ISLAND (landing choice) seed %d used after %d attempt(s) from %d; %d distinct landing site(s), fresh water %s, rocky mounds %s; %s" % [island_seed, intro_attempts, start_seed, int(verdict_final["count"]), str(verdict_final["water"]), str(verdict_final["hills"]), str(WaterMap.island["stats"])])
	for node_name in PREVIEW_REMOVED:
		var node: Node = get_node_or_null(node_name)
		if node != null:
			remove_child(node)
			node.free()
	_add_water_layer.call_deferred()
	_place_boulders()
	_place_mounds()
	_place_clay_deposits()
	tree_points_override = trees
	_place_trees()

# The player's choice: the settlement moves to the site (LandingSites.layout), where the fixed start had it at the cabin / landing point / player start of the scene.
func _relocate_settlement() -> void:
	var l: Dictionary = LandingSites.layout(landing_site)
	var places: Dictionary = {"Cabin": "cabin", "PitSaw": "pit_saw", "PlankYard": "plank_yard", "LandingPoint": "landing", "MainCharacter": "player"}
	for node_name in places:
		var n: Node2D = get_node_or_null(node_name)
		if n != null:
			n.position = l[places[node_name]]
	player_start_offset = Vector2(l["player"]) - Vector2(l["landing"])
	# the starting yard and the toolbox keep their places relative to the cabin, turned to the way the settlement faces (the scene has the sea to the north: "inland" is down)
	var sea: Vector2i = landing_site["sea"]
	_basis_t = Vector2(LandingSites.tangent(sea))
	_basis_u = Vector2(-sea.x, -sea.y)
	WaterMap.landing_site = landing_site.duplicate()
	WaterMap.landing_site["layout"] = l
	print("LANDING at cell %s on the %s shore: the landing point %s, the cabin %s" % [str(landing_site["cell"]), LandingSites.coast_word(landing_site["sea"]), str(l["landing"]), str(l["cabin"])])

# The scene's layout is drawn with the sea to the NORTH of the settlement: x runs along the shore (_basis_t) and y inland (_basis_u). The fixed start keeps the identity; a landing turns it.
var _basis_t: Vector2 = Vector2(1.0, 0.0)
var _basis_u: Vector2 = Vector2(0.0, 1.0)

func _orient(v: Vector2) -> Vector2:
	return _basis_t * v.x + _basis_u * v.y

# The scene's Cabin (a house with starts_built) is taken out and a plain marker of the same name stands where it was: the trees, the yard and the route checks measure from that place.
func _remove_start_house() -> void:
	var cabin: Node2D = get_node_or_null("Cabin")
	if cabin == null or cabin is Marker2D:
		return
	var marker := Marker2D.new()
	marker.position = cabin.position
	remove_child(cabin)
	cabin.free()
	marker.name = "Cabin"
	add_child(marker)

# The scene's PitSaw (a blueprint marked on the ground) is taken out of a landing the player chose.
func _remove_start_pit() -> void:
	var pit: Node = get_node_or_null("PitSaw")
	if pit != null:
		remove_child(pit)
		pit.free()

# The player's own ship and rowboat (voyage.gd) in the real world: the ship at anchor where he left it, the rowboat on the beach where he stepped ashore.
func _add_voyage() -> void:
	if vessel_state.is_empty() or get_node_or_null("Voyage") != null:
		return
	add_child(Voyage.new())

# The landing point and the player's first step are on OPEN ground (GroundPlacement.find_free_ground_near: no tree, boulder, building or water on the feet), found once the trees and the boulders stand;
# the friend lands on the landing point.
func _settle_people() -> void:
	var GroundPlacement = load("res://scripts/ground_placement.gd")
	var landing: Node2D = get_node_or_null("LandingPoint")
	var player: Node2D = get_node_or_null("MainCharacter")
	if landing == null:
		return
	var l: Dictionary = WaterMap.landing_site["layout"]
	var map := Rect2(0, 0, 640, 640)
	var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), landing.position, Vector2(14, 10), map, 96.0)
	if spot != Vector2.INF:
		landing.position = spot
	l["landing"] = landing.position
	if player != null:
		# (the player stands where he stepped out of the rowboat, on free ground; without a voyage, a step from the landing point)
		var want: Vector2 = landing.position + (Vector2(l["player"]) - Vector2(l["landing"]))
		if not vessel_state.is_empty():
			want = Vector2(vessel_state["player_at"])
		var step: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), want, Vector2(14, 10), map, 96.0, null)
		player.position = step if step != Vector2.INF else landing.position
		player_start_offset = player.position - landing.position
		l["player"] = player.position

# The trees, placed before anything else is readied (the Lumberjack, bushes, grass and the opening's items all look at
# the "trees" group, so the trees come first in the scene). They keep away from the cabin, the creek, the buildings and
# the places the opening puts its supplies and its people.
# The boulders the island seed placed (WaterMap.boulder_cells): each in the middle of its cell, with its 3 charges.
const BoulderScene = preload("res://scenes/Boulder.tscn")
@export var boulder_quarry_time: float = 10.0

# THE ROCKY MOUNDS (WaterMap.mound_cells, rocky_mound.gd): the terrain a mine entrance is dug into; each is mirrored in turn.
func _place_mounds() -> void:
	var i: int = 0
	for cell in WaterMap.mound_cells:
		var m := RockyMound.new()
		m.cell = cell
		m.flip = i % 2 == 1
		add_child(m)
		WorldSaver.mark_generated(self, m, "mound", RockyMound.origin_for(cell))
		i += 1

# The cell of the finished mine the fixed start made (NONE when there is none).
var fixed_mine_cell: Vector2i = Vector2i(-9999, -9999)

# THE FIXED START'S MINE: the first rocky mound is a finished mine entrance at once (its origin is the bottom-centre of the mound's footprint; the underground map is made when somebody first goes
# down, as it always was). A landing the player chose has none of this: he has it dug.
func _make_fixed_mine() -> void:
	if WaterMap.mound_cells.is_empty():
		return
	var cell: Vector2i = WaterMap.mound_cells[0]
	WaterMap.mound_cells.erase(cell)
	fixed_mine_cell = cell
	var entrance := MineEntrance.new()
	entrance.position = RockyMound.origin_for(cell)
	entrance.mine_cols = mine_width
	entrance.mine_rows = mine_height
	entrance.dig_time = dig_time
	entrance.mine_seed = MineSite.seed_for(island_seed, cell)
	add_child(entrance)
	WorldSaver.mark_generated(self, entrance, "mine_entrance")

# The places the mounds (and the fixed start's mine) take, as [centre px, radius px]: the middle of the footprint and its open side, `down` cells below its middle.
func _mound_spots(radius: float, down: float) -> Array:
	var out: Array = []
	var cells: Array[Vector2i] = WaterMap.mound_cells.duplicate()
	if fixed_mine_cell.x > -9000:
		cells.append(fixed_mine_cell)
	for c in cells:
		out.append([(Vector2(c) + Vector2(1.0, down)) * 32.0, radius])
	return out

# The bug-bash and the self-check: a finished mine on the first rocky mound whose open side is free, at once (the entrance stands and the underground map is made). Null when there is none or a mine.
func spawn_finished_mine() -> Node2D:
	var cell: Vector2i = MineSite.first_site(get_tree())
	if cell == MineSite.NONE:
		return null
	return MineSite.spawn(self, cell, true)

# THE CLAY DEPOSITS the island seed chose (WaterMap.clay_cells, in the seed's order): the first WaterMap.clay_want of them that the dock, the landing, the buildings of the scene and the
# boardwalk do not take (the same seed and the same scene always give the same ones). Each holds ToolConfig.clay_per_deposit clay.
func _place_clay_deposits() -> void:
	WaterMap.clay_placed.clear()
	var keep_out: Array = []
	for node_name in ["Cabin", "Storage", "Sawmill", "House", "PitSaw", "PlankYard", "LandingPoint", "MainCharacter"]:
		var n: Node2D = get_node_or_null(node_name)
		if n != null:
			keep_out.append([n.position, 44.0])
	if bool(WaterMap.dock_plan.get("ok", false)):
		keep_out.append([WaterMap.dock_plan["land_point"], 56.0])
		keep_out.append([WaterMap.dock_plan["board_point"], 48.0])
		keep_out.append([(Vector2(WaterMap.dock_plan["land_cell"]) + Vector2(0.5, 0.5)) * 32.0, 48.0])
	var index: int = 1
	for cell in WaterMap.clay_cells:
		if WaterMap.clay_placed.size() >= WaterMap.clay_want:
			break
		var centre: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * 32.0
		var taken: bool = WaterMap.pier_cells.has(cell) or WaterMap.gangplank_cells.has(cell)
		for k in keep_out:
			if centre.distance_to(k[0]) < float(k[1]):
				taken = true
		for b in WaterMap.boulder_cells:
			if cell == b:
				taken = true
		if taken:
			continue
		var deposit := ClayDeposit.new()
		deposit.name = "ClayDeposit%d" % index
		deposit.cell = cell
		deposit.clay_left = int(ToolConfig.cfg().clay_per_deposit)
		deposit.position = centre
		add_child(deposit)
		WorldSaver.mark_generated(self, deposit, "clay")
		WaterMap.clay_placed.append(cell)
		index += 1

func _place_boulders() -> void:
	var index: int = 1
	for cell in WaterMap.boulder_cells:
		var b: Node2D = BoulderScene.instantiate()
		b.name = "Boulder%d" % index
		b.position = (Vector2(cell) + Vector2(0.5, 0.9)) * 32.0
		b.quarry_time = boulder_quarry_time
		add_child(b)
		WorldSaver.mark_generated(self, b, "boulder")
		index += 1

func _tree_keep_out(cabin_at: Vector2) -> Array:
	var keep_out: Array = [[cabin_at + Vector2(0, 18), 60.0]]
	# the buildings of the scene (those the opening removes included), the yard and the people
	for node_name in ["Storage", "Sawmill", "House", "PitSaw", "PlankYard", "Lumberjack", "Hauler", "Builder", "MainCharacter"]:
		var node: Node2D = get_node_or_null(node_name)
		if node != null:
			keep_out.append([node.position, 60.0 if node_name in ["Storage", "Sawmill", "House", "PitSaw"] else 44.0])
	for cell in WaterMap.boulder_cells:
		keep_out.append([(Vector2(cell) + Vector2(0.5, 0.5)) * 32.0, 40.0])
	for spot in _mound_spots(70.0, 1.5):
		keep_out.append(spot)
	# the opening's supplies lie round the landing point
	var landing: Node2D = get_node_or_null("LandingPoint")
	if landing != null:
		keep_out.append([landing.position + Vector2(48, 0), 72.0])
	# the ship's landing: the quay, and the ground behind it
	if bool(WaterMap.dock_plan.get("ok", false)):
		keep_out.append([WaterMap.dock_plan["land_point"], 80.0])
		keep_out.append([WaterMap.dock_plan["board_point"], 60.0])
		keep_out.append([(Vector2(WaterMap.dock_plan["land_cell"]) + Vector2(0.5, 0.5)) * 32.0, 56.0])
	return keep_out

# The tree layout for a cabin at `cabin_at` (the scatter, the same every run for the same seed): {points, attempt, seed, report}.
func _compute_trees(cabin_at: Vector2) -> Dictionary:
	var count: int = int(round(trees_original_count * trees_count_multiplier))
	return TreeScatter.generate({
		"count": count, "seed": tree_seed, "cabin": cabin_at, "clear_radius_tiles": tree_clear_radius_cabin,
		"min_spacing_tiles": tree_min_spacing_tiles, "max_spacing_tiles": tree_max_spacing_tiles,
		"nearest_min_tiles": tree_nearest_cabin_min_tiles, "nearest_max_tiles": tree_nearest_cabin_max_tiles, "keep_out": _tree_keep_out(cabin_at),
	})

func _place_trees() -> void:
	var cabin: Node2D = get_node_or_null("Cabin")
	var cabin_at: Vector2 = cabin.position if cabin != null else Vector2(160, 73)
	var result: Dictionary
	if not tree_points_override.is_empty():
		# (the trees the landing choice showed: the ones in the way of the settlement or the dock are cleared)
		var kept: Array = []
		var keep_out: Array = _tree_keep_out(cabin_at)
		for p in tree_points_override:
			var blocked: bool = not landing_site.is_empty() and LandingSites.in_keep_out(landing_site, p)
			for k in keep_out:
				if p.distance_to(k[0]) < float(k[1]):
					blocked = true
			if not blocked or intro_preview:
				kept.append(p)
		result = {"points": kept, "attempt": 0, "seed": tree_seed, "report": "the trees of the landing choice (%d of %d kept)" % [kept.size(), tree_points_override.size()]}
	else:
		result = _compute_trees(cabin_at)
	var index: int = 1   # (after the Ground, before everything that looks for trees when it is readied)
	for p in result["points"]:
		var tree: Node2D = TreeScene.instantiate()
		tree.name = "Tree%d" % (index)
		tree.position = p
		add_child(tree)
		move_child(tree, index)
		WorldSaver.mark_generated(self, tree, "tree")
		index += 1
	tree_layout = {"count": result["points"].size(), "old": trees_original_count, "attempt": result["attempt"], "seed": result["seed"], "report": result["report"], "points": result["points"]}

# In the opening the player works with tools: digging needs the shovel in his hands, chopping the
# axe, hammering the hammer. (Without the opening there are no tools and nothing is required.)
func tools_required() -> bool:
	return opening_mode

# True once any pit saw has been finished (it stays true after that).
var _first_pit_built: bool = false

# In the opening, until the first pit saw is built, the planks and the blade are kept for it:
# the plank-cost buildings (House, Storage, Sawmill) are locked in build mode, and planks
# cannot be delivered to another blueprint or stored.
func supplies_locked() -> bool:
	return opening_mode and not _first_pit_built

func _process(_delta: float) -> void:
	if intro_preview or restoring:
		return
	if opening_mode and not _first_pit_built:
		for pit in SpatialIndex.counted(get_tree().get_nodes_in_group("pit_saws")):
			if pit.is_built():
				_first_pit_built = true
	if opening_mode and toolbox != null:
		_keep_the_tools()

# Each tool is the only one there is: if one is neither lying on the ground nor in his hands (it
# should never happen), a new one is put down beside him.
func _in_toolbox(tool: StringName) -> bool:
	return toolbox != null and is_instance_valid(toolbox) and toolbox.kinds().has(tool)

# A tool a colonist holds (taken from the toolbox for his work, or picked up) is not lost either.
func _held_by_a_colonist(tool: StringName) -> bool:
	if toolbox != null and is_instance_valid(toolbox) and toolbox.borrowed_by(tool) != null:
		return true
	for c in SpatialIndex.counted(get_tree().get_nodes_in_group("colonists")):
		if c.get("order_ai") != null and c.order_ai.tools != null and c.order_ai.tools.held == tool:
			return true
	return false

func _keep_the_tools() -> void:
	var player = get_node_or_null("MainCharacter")
	if player == null:
		return
	for tool in TOOLS:
		if player.held_tool == tool or get_tree().get_nodes_in_group(TOOL_GROUPS[tool]).size() > 0 or _in_toolbox(tool) or _held_by_a_colonist(tool):
			continue
		var spot: Vector2 = PlankPiles.free_spot(get_tree(), player.position + Vector2(14, 0), Rect2(0, 0, 640, 640), player.position)
		PlankPiles.spawn_tool(tool, self, spot)
		push_warning("The %s was lost; put a new one down beside the player" % tool)

# The hoe, the sickle, the fire starter and ONE seed bag (4 seeds) lie near the cabin; flat stones and branches are
# scattered loosely over the grass (flat_stones_on_map / branches_on_map in the FoodConfig), away from everything.
const WaterMap = preload("res://scripts/water_map.gd")
const FoodItems = preload("res://scripts/items.gd")
const FoodConfig = preload("res://scripts/food_config.gd")

func _add_water_layer() -> void:
	var layer: Node2D = (load("res://scripts/water_layer.gd") as GDScript).new()
	layer.name = "WaterLayer"
	add_child(layer)
	# the camera shows the ocean but never past the edge of the map
	var cam: Camera2D = get_node_or_null("Camera2D")
	if cam != null and WaterMap.active:
		cam.set_outdoor_limits(Rect2i(WaterMap.origin.x * WaterMap.TILE, WaterMap.origin.y * WaterMap.TILE, WaterMap.cols * WaterMap.TILE, WaterMap.rows * WaterMap.TILE))
	# whatever the scene or the opening put where the ocean is moves to the nearest land (reported once)
	if not intro_preview and not restoring:
		_fit_to_island.call_deferred()

# What was moved to fit the island (IslandFit): [{"name", "from", "to", "why"}].
var island_moved: Array = []

func _fit_to_island() -> void:
	await get_tree().process_frame
	island_moved = IslandFit.fit(self)
	for m in island_moved:
		print("ISLAND moved %s from %s to %s (%s)" % [m["name"], str(m["from"]), str(m["to"]), m["why"]])
	if island_moved.is_empty():
		print("ISLAND: nothing had to move")

# The places that must stay land: the cabin and the starting yard, the buildings and the yard markers of the scene, the player start and the landing point (each a cell and a radius
# in cells, only the part inside the old 20 x 20 square counts).
func _island_protect() -> Array:
	var out: Array = []
	var radii: Dictionary = {"Cabin": 4.5, "House": 2.5, "Storage": 2.5, "Sawmill": 2.5, "PitSaw": 2.5, "PlankYard": 2.5, "MainCharacter": 3.5, "LandingPoint": 4.5}
	for node_name in radii:
		var n: Node2D = get_node_or_null(node_name)
		if n != null and not (opening_mode and REMOVED_IN_OPENING.has(node_name)):
			out.append([Vector2i(floori(n.position.x / 32.0), floori(n.position.y / 32.0)), float(radii[node_name])])
	return out

func place_food_start() -> void:
	var cfg: Resource = FoodConfig.cfg()
	var map := Rect2(0, 0, 640, 640)
	var cabin: Node2D = get_node_or_null("Cabin")
	var anchor: Vector2 = cabin.position + _orient(Vector2(0, 18)) if cabin != null else get_node("LandingPoint").position + Vector2(0, -40)
	if not vessel_state.is_empty() and bool(vessel_state.get("cargo", false)):
		# a landing by the voyage: the friend, the toolbox and the crate came ashore in the rowboat (voyage.gd) and are put down beside the player
		_unload_cargo(cfg)
	else:
		# (The hoe, the sickle and the fire starter, like the hammer, the shovel and the axe, are in the toolbox now.)
		_place_toolbox(anchor)
		_place_start_yard(anchor, cfg)
	_scatter(&"flat_stone", cfg.flat_stones_on_map, 1)
	_scatter(&"branch", cfg.branches_on_map, 2)

# THE ONE STARTING YARD: every starting resource lies in tidy rows on the east side of the cabin (the toolbox stands on its west
# side), well clear of the cabin's door and of the toolbox: 2 planks and the saw blade, the basket, the seed bag, the bucket and the
# dough board. Each goes to its place in the grid, or the nearest free ground to it (find_free_ground_near), so nothing overlaps.
# (The loose flat stones and branches scattered over the map are natural finds, not starting resources.)
@export var yard_offset: Vector2 = Vector2(46, 20)
@export var yard_column_px: float = 40.0
@export var yard_row_px: float = 34.0
@export var yard_columns: int = 3
# Iron ingots in the starting yard (the forge's repair material; ships bring more).
@export var starting_ingots: int = 3
# What was placed: [{kind, position}], for the self-check and the report.
var start_yard: Array = []

# THE STARTING RESOURCES, as [kind, amount]: the one list the old fixed start lays out in the yard and the voyage's crate holds (unchanged amounts).
func starting_resources(cfg: Resource) -> Array:
	var items: Array = [
		[&"planks", starting_planks], [&"saw_blade", 0], [&"basket", 0],
		[&"seed_bag", cfg.start_seed_bag_seeds], [&"bucket", 0], [&"dough_board", 0],
	]
	for i in starting_ingots:
		items.append([&"iron_ingot", 0])
	return items

# `skip`: kinds that are not laid out (they are in the crate); `origin_at`: where the rows start (INF: beside the cabin, the old yard).
func _place_start_yard(anchor: Vector2, cfg: Resource, skip: Array = [], origin_at: Vector2 = Vector2.INF) -> void:
	var GroundPlacement = load("res://scripts/ground_placement.gd")
	var cabin: Node2D = get_node_or_null("Cabin")
	var origin: Vector2 = (cabin.position if cabin != null else anchor) + _orient(yard_offset)
	if origin_at != Vector2.INF:
		origin = origin_at
	var items: Array = starting_resources(cfg).filter(func(it: Array) -> bool: return not skip.has(it[0]))
	var map := Rect2(0, 0, 640, 640)
	start_yard.clear()
	for i in items.size():
		var kind: StringName = items[i][0]
		var want: Vector2 = origin + _orient(Vector2((i % yard_columns) * yard_column_px, (i / yard_columns) * yard_row_px))
		var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), want, Vector2(24, 12), map, 64.0)
		if spot == Vector2.INF:
			spot = want
		var node: Node2D = null
		match kind:
			&"planks":
				node = PlankPiles.spawn_pile(self, spot, int(items[i][1]))
			&"saw_blade":
				node = PlankPiles.spawn_blade(self, spot)
			&"basket":
				node = (load("res://scenes/Basket.tscn") as PackedScene).instantiate()
				node.position = spot
				add_child(node)
			_:
				node = FoodItems.spawn(kind, self, spot, int(items[i][1]))
		start_yard.append({"kind": kind, "position": node.position})

# The starting toolbox: beside the cabin, holding every tool of the start.
const ToolBoxScene = preload("res://scenes/ToolBox.tscn")
@export var toolbox_offset: Vector2 = Vector2(-70, 4)
# (the pickaxe is there from the start: the Forge needs large stones and the stones need a pickaxe)
@export var starting_tools: Array[StringName] = [&"hammer", &"shovel", &"axe", &"hoe", &"sickle", &"fire_starter", &"pickaxe"]
var toolbox: Node2D = null

# Torches in the starting toolbox: items to place in the mine (E on the floor or on a wall beside it), because the mine is dark and the first dig needs light.
@export var starting_torches: int = 4

func _place_toolbox(anchor: Vector2) -> void:
	var GroundPlacement = load("res://scripts/ground_placement.gd")
	var spot: Vector2 = GroundPlacement.find_free_ground_near(get_tree(), anchor + _orient(toolbox_offset), Vector2(26, 12), Rect2(0, 0, 640, 640), 96.0)
	_make_toolbox((anchor + _orient(toolbox_offset)) if spot == Vector2.INF else spot)

func _make_toolbox(at: Vector2) -> void:
	var box: Node2D = ToolBoxScene.instantiate()
	box.position = at
	var list: Array = []
	for tool in starting_tools:
		list.append([tool, 0])
	for i in starting_torches:
		list.append([&"torch", 0])
	box.init_contents = list
	add_child(box)
	toolbox = box

# THE CARGO OF THE ROWBOAT (voyage.gd: the friend, the toolbox, the crate, the planks and the saw blade board with the player at the first 'Board rowboat' and come ashore at the first 'Get off').
# The friend steps ashore beside the player (ship_manager.gd). The CRATE (the game's own Crate, here one that also keeps a bucket, a basket and a dough board, and that colonists may fetch from)
# holds every starting resource EXCEPT the planks and the saw blade, which are loose things on the ground (for the pit saw). The four are put down as ONE TIDY CLUSTER, two by two:
#
#        water's edge cell  (where the player steps off)
#        a free cell
#        [ crate ]  [ toolbox ]
#        [ planks ] [ blade   ]
#
# beside the way inland (never in the column straight in from the edge), no cell next to the sea, each thing in its own cell on free ground, within about 3 cells of the landing spot. When a cell
# is taken the WHOLE cluster moves to the nearest place where all four fit (mirrored to the other side of the way first, then further): nothing is scattered.
var start_crate: Node2D = null
# Where the cargo went: {"toolbox", "crate", "planks", "blade": positions, "cells": {name: cell}, "spot": the player's landing spot, "shore": the water's edge point, "side", "shift"}.
var cargo_report: Dictionary = {}
# The cluster: [name, (cells along the shore, cells inland) from the water's edge cell, the room it needs on the ground].
const CLUSTER: Array = [["crate", Vector2i(1, 2), Vector2(26, 14)], ["toolbox", Vector2i(2, 2), Vector2(26, 12)], ["planks", Vector2i(1, 3), Vector2(20, 10)], ["blade", Vector2i(2, 3), Vector2(16, 12)]]

# Where the cluster goes for a landing at the water's edge cell `edge`: {"ok", "cells": {name: cell}, "spots": {name: position}, "side": +1 / -1 along the shore, "shift": the whole cluster's
# move from the ideal place in cells (along, inland)}.
func cluster_layout(edge: Vector2i, inland: Vector2i, along: Vector2i) -> Dictionary:
	var moves: Array = []
	for side in [1, -1]:
		for dx in range(-2, 6):
			for dy in range(-1, 6):
				moves.append([float(dx * dx + dy * dy) + (0.4 if side < 0 else 0.0), side, dx, dy])
	moves.sort_custom(func(a: Array, b: Array) -> bool:
		if a[0] != b[0]:
			return a[0] < b[0]
		if a[3] != b[3]:
			return a[3] > b[3]
		return a[2] < b[2])
	var GroundPlacement = load("res://scripts/ground_placement.gd")
	var map := Rect2(0, 0, 640, 640)
	for move in moves:
		var side: int = move[1]
		var cells: Dictionary = {}
		var spots: Dictionary = {}
		var fits: bool = true
		for item in CLUSTER:
			var off: Vector2i = item[1] + Vector2i(int(move[2]), int(move[3]))
			# (never in the column straight inland from the edge cell - that is the way from the beach - and with a free cell between it and the water's edge cell)
			if off.x < 1 or off.y < 2:
				fits = false
				break
			var cell: Vector2i = edge + along * (side * off.x) + inland * off.y
			var at: Vector2 = ((Vector2(cell) + Vector2(0.5, 0.75)) * 32.0).round()
			if WaterMap.kind_at_tile(cell) != WaterMap.LAND or WaterMap.cell_near_ocean(cell, 1) or WaterMap.is_mound_cell(cell) or not GroundPlacement.is_free(get_tree(), at, item[2], map):
				fits = false
				break
			cells[item[0]] = cell
			spots[item[0]] = at
		if fits:
			return {"ok": true, "cells": cells, "spots": spots, "side": side, "shift": Vector2i(int(move[2]), int(move[3]))}
	# (nowhere on the island's map fits all four: the ideal places are used and it is said)
	var ideal_cells: Dictionary = {}
	var ideal_spots: Dictionary = {}
	for item in CLUSTER:
		var c2: Vector2i = edge + along * item[1].x + inland * item[1].y
		ideal_cells[item[0]] = c2
		ideal_spots[item[0]] = ((Vector2(c2) + Vector2(0.5, 0.75)) * 32.0).round()
	push_warning("Cargo: no free place for the whole cluster near the landing")
	return {"ok": false, "cells": ideal_cells, "spots": ideal_spots, "side": 1, "shift": Vector2i.ZERO}

func _unload_cargo(cfg: Resource) -> void:
	var player: Node2D = get_node_or_null("MainCharacter")
	var spot: Vector2 = player.position if player != null else get_node("LandingPoint").position
	var sea: Vector2i = landing_site["sea"]
	var edge: Vector2i = vessel_state["shore"]
	var layout: Dictionary = cluster_layout(edge, -sea, LandingSites.tangent(sea))
	var at: Dictionary = layout["spots"]
	_make_toolbox(at["toolbox"])
	var crate: Node2D = (load("res://scenes/Crate.tscn") as PackedScene).instantiate()
	crate.position = at["crate"]
	add_child(crate)
	crate.name = "StartCrate"
	start_crate = crate
	crate.outdoor_stock = true
	var takes: Array[StringName] = crate.accepted_items.duplicate()
	for kind in crate.STATEFUL:
		takes.append(kind)
	crate.accepted_items = takes
	# its own picture, crate.png, when there is one (else the usual crate's)
	var crate_art: String = Voyage.art_path("crate")
	if crate_art != "":
		crate.set_art(load(crate_art))
	start_yard.clear()
	for it in starting_resources(cfg):
		match it[0]:
			&"planks":
				var pile: Node2D = PlankPiles.spawn_pile(self, at["planks"], int(it[1]))
				start_yard.append({"kind": &"planks", "position": pile.position})
			&"saw_blade":
				var blade: Node2D = PlankPiles.spawn_blade(self, at["blade"])
				start_yard.append({"kind": &"saw_blade", "position": blade.position})
			&"seed_bag":
				crate.add_bag(int(it[1]))
			_:
				crate.add_item(it[0], 1)
	cargo_report = {"toolbox": at["toolbox"], "crate": at["crate"], "planks": at["planks"], "blade": at["blade"], "cells": layout["cells"], "spot": spot, "shore": (Vector2(edge) + Vector2(0.5, 0.5)) * 32.0, "side": layout["side"], "shift": layout["shift"]}
	print("CARGO unloaded: crate %s, toolbox %s, planks %s, blade %s (the player stepped ashore at %s; side %d, shift %s)" % [str(at["crate"]), str(at["toolbox"]), str(at["planks"]), str(at["blade"]), str(spot), int(layout["side"]), str(layout["shift"])])

# `count` items of a kind on random free grass: not within scatter_clearance_px of a building, tree, bush or item,
# and scatter_spacing_px from each other (spread out, not clustered). A fixed seed keeps the layout repeatable.
func _scatter(kind: StringName, count: int, seed_value: int) -> void:
	var cfg: Resource = FoodConfig.cfg()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7700 + seed_value
	var placed: Array[Vector2] = []
	var landing: Vector2 = get_node("LandingPoint").position
	var tries: int = 0
	while placed.size() < count and tries < 4000:
		tries += 1
		var p := Vector2(rng.randf_range(24.0, 616.0), rng.randf_range(32.0, 616.0)).round()
		var clear: float = cfg.scatter_clearance_px
		if Footprints.rect_blocked(get_tree(), Rect2(p - Vector2(clear, clear), Vector2(clear, clear) * 2.0)):
			continue
		if p.distance_to(landing) < 40.0:
			continue
		var ok: bool = true
		for bush in get_tree().get_nodes_in_group("berry_bushes"):
			if bush.global_position.distance_to(p) < clear + 6.0:
				ok = false
				break
		for q in placed:
			if q.distance_to(p) < cfg.scatter_spacing_px:
				ok = false
				break
		if ok:
			for item in get_tree().get_nodes_in_group("ground_items"):
				if item.global_position.distance_to(p) < cfg.scatter_spacing_px * 0.5:
					ok = false
					break
		if ok and PlankPiles.is_free(get_tree(), p, Rect2(0, 0, 640, 640)):
			placed.append(p)
	for p in placed:
		FoodItems.spawn(kind, self, p)

func _ready() -> void:
	add_child(SaveSystem.new())
	if intro_preview or not opening_mode:
		return
	if not restoring:
		place_food_start.call_deferred()
	var landing: Marker2D = get_node("LandingPoint")
	var player: Node2D = get_node("MainCharacter")
	player.position = landing.position + player_start_offset
	# The camera would catch up on its own next frame; start on him straight away.
	var camera: Camera2D = get_node("Camera2D")
	camera.snap()
	# (The supplies are in the starting yard beside the cabin: see place_food_start.)
