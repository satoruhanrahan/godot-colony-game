extends Node

# THE SELF-CHECK OF THE SPATIAL INDEX (world 55, game_clock.gd). Console only. The old lookups (every thing, every cell) are kept behind SpatialIndex.full_scan: this makes
# many random states of a crowded world and asks every converted lookup both ways. One OK / FAIL line per item; item 8 (the bug-bash) is a run of its own.

const WaterMap = preload("res://scripts/water_map.gd")
const Logistics = preload("res://scripts/logistics.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")
const PlankPiles = preload("res://scripts/plank_piles.gd")
const Items = preload("res://scripts/items.gd")
const ColonistHit = preload("res://scripts/colonist_hit.gd")
const HoverNames = preload("res://scripts/hover_names.gd")
const BedFinder = preload("res://scripts/bed_finder.gd")
const Dismantle = preload("res://scripts/dismantle.gd")
const WorkJobs = preload("res://scripts/work_jobs.gd")
const LargeStone = preload("res://scripts/large_stone.gd")
const CookJobs = preload("res://scripts/cook_jobs.gd")
const FarmJobs = preload("res://scripts/farm_jobs.gd")
const SmithJobs = preload("res://scripts/smith_jobs.gd")

const LAND_PX: float = 640.0
const STATES: int = 1000
const ITEM_KINDS: Array[StringName] = [&"branch", &"flat_stone", &"wheat_sheaf", &"flour", &"flatbread", &"seed_bag", &"iron_ingot", &"iron_ore", &"clay", &"charcoal", &"bloom", &"hoe", &"sickle", &"pickaxe", &"torch", &"fire_starter", &"bucket"]
const HELD: Array[StringName] = [&"", &"", &"", &"hammer", &"axe", &"shovel", &"basket", &"seed_bag", &"bucket", &"hoe", &"sickle", &"pickaxe", &"flour", &"branch", &"bundle", &"fire_starter", &"dough"]

var clock: Node
var world: Node
var tree: SceneTree
var player: Node2D
var friend: Node2D
var colony: Node
var rng := RandomNumberGenerator.new()
var things: Array = []        # the fixtures that may be moved about
var claimants: Array = []
var house: Node2D = null
var room: Node2D = null
var asked: Dictionary = {}
var differed: Dictionary = {}
var shown: int = 0
var failures: Array = []

func run(owner_clock: Node) -> void:
	clock = owner_clock
	tree = get_tree()
	world = clock.get_parent()
	player = tree.get_first_node_in_group("player")
	friend = tree.get_first_node_in_group("colonists")
	colony = tree.get_first_node_in_group("colony")
	rng.seed = 20261128
	if player == null or friend == null:
		_say(1, false, "no player or colonist in this world")
		return
	await _frames(5)
	# (the fixtures strew tools about: the guard that counts them has nothing to say here)
	var guard: Node = tree.get_first_node_in_group("held_item_guard")
	if guard != null:
		guard.count_check = false
	_item1_random_ops()
	await _item7_standing_still()
	await _item5_hover()
	await _item6_marks()
	_build_fixtures()
	await _frames(3)
	_item2_same_answers()
	_item3_claims()
	_item4_water()
	_item9_report()

func _say(item: int, ok: bool, text: String) -> void:
	clock._q("X%d" % item, text, ok)

func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame

# --- (1) the index against a full scan ----------------------------------------------------------------------------------------------------------------------------

class Thing extends Node2D:
	var kind: StringName = &"branch"
	var wide: float = 8.0
	func footprint_rect() -> Rect2:
		return Rect2(global_position - Vector2(wide, 8.0), Vector2(wide * 2.0, 10.0))

func _spot_anywhere() -> Vector2:
	var r: float = rng.randf()
	if r < 0.1:
		# a room's coordinates, far off the map
		return Vector2(rng.randf_range(2300.0, 3200.0), rng.randf_range(0.0, 1800.0)).round()
	if r < 0.25:
		# on and right beside the edge of a bucket
		return Vector2(256.0 * rng.randi_range(-2, 6) + rng.randi_range(-1, 1), 256.0 * rng.randi_range(-2, 6) + rng.randi_range(-1, 1))
	return Vector2(rng.randf_range(-700.0, 1900.0), rng.randf_range(-700.0, 1900.0)).round()

func _item1_random_ops() -> void:
	var index := SpatialIndex.new()
	var holder := Node2D.new()
	world.add_child(holder)
	var live: Array = []
	var groups: Array = ["boulders", "large_stones", "ground_items", "plank_piles", "beds", "build_blockers", "toolboxes", "crates"]
	var ops: Dictionary = {"add": 0, "move": 0, "remove": 0, "retype": 0}
	var queries: int = 0
	var wrong: Array = []
	for i in 10000:
		var roll: float = rng.randf()
		if live.size() < 30 or roll < 0.36:
			var t := Thing.new()
			t.position = _spot_anywhere()
			t.add_to_group(groups[rng.randi() % groups.size()])
			if rng.randf() < 0.3:
				t.add_to_group(groups[rng.randi() % groups.size()])
			t.kind = ITEM_KINDS[rng.randi() % 4]
			if t.is_in_group("build_blockers") and rng.randf() < 0.1:
				t.wide = rng.randf_range(70.0, 300.0)
			holder.add_child(t)
			index.add(t)
			live.append(t)
			ops["add"] += 1
		elif roll < 0.72:
			var m: Node2D = live[rng.randi() % live.size()]
			m.position = _spot_anywhere() if rng.randf() < 0.5 else m.position + Vector2(rng.randi_range(-40, 40), rng.randi_range(-40, 40))
			index.move(m)
			ops["move"] += 1
		elif roll < 0.76:
			var c: Node2D = live[rng.randi() % live.size()]
			c.kind = ITEM_KINDS[rng.randi() % 4]
			index.add(c)
			ops["retype"] += 1
		else:
			var at: int = rng.randi() % live.size()
			var gone: Node2D = live[at]
			index.remove(gone)
			live.remove_at(at)
			gone.free()
			ops["remove"] += 1
		if i % 20 == 19:
			queries += 3
			var g: String = groups[rng.randi() % groups.size()]
			var kind: String = g
			if g == "ground_items" and rng.randf() < 0.5:
				kind = "item:%s" % ITEM_KINDS[rng.randi() % 4]
			var matching: Array = live.filter(func(n) -> bool: return n.is_in_group("ground_items") and "item:%s" % n.kind == kind if kind.begins_with("item:") else n.is_in_group(kind))
			# (in tree order: the order they were added in)
			var centre: Vector2 = _spot_anywhere() if rng.randf() < 0.5 or matching.is_empty() else matching[rng.randi() % matching.size()].position + Vector2(rng.randi_range(-30, 30), 0)
			var radius: float = rng.randf_range(0.0, 500.0)
			var rect := Rect2(centre, Vector2(rng.randf_range(0.0, 600.0), rng.randf_range(0.0, 600.0)))
			var want_rect: Array = matching.filter(func(n) -> bool: return n.position.x >= rect.position.x and n.position.x <= rect.end.x and n.position.y >= rect.position.y and n.position.y <= rect.end.y)
			if index.query_rect(kind, rect) != want_rect:
				wrong.append("rect %s %s" % [kind, rect])
			var want_radius: Array = matching.filter(func(n) -> bool: return n.position.distance_to(centre) <= radius)
			if index.query_radius(kind, centre, radius) != want_radius:
				wrong.append("radius %s %s %.0f" % [kind, centre, radius])
			var max_r: float = INF if rng.randf() < 0.5 else radius
			var best: Node2D = null
			var best_d: float = INF
			for n in matching:
				var d: float = centre.distance_squared_to(n.position)
				if d < best_d and (max_r == INF or d <= max_r * max_r):
					best_d = d
					best = n
			var got: Node2D = index.nearest(kind, centre, max_r)
			if got != best:
				wrong.append("nearest %s %s %.0f: %s, not %s" % [kind, centre, max_r, got.position if got != null else "-", best.position if best != null else "-"])
	# a long thing that is a building but not solid (a pier): found from its far end
	var long_thing := Thing.new()
	long_thing.wide = 600.0
	long_thing.position = Vector2(-600, -600)
	long_thing.add_to_group("buildings")
	holder.add_child(long_thing)
	index.add(long_thing)
	if not index._big.has(long_thing.get_instance_id()):
		wrong.append("a long building that is not solid is not listed as far-reaching")
	live.append(long_thing)
	for n in live:
		index.remove(n)
	var left: int = index._entries.size()
	holder.free()
	var world_wrong: Array = SpatialIndex.world().check(tree) + SpatialIndex.check_water()
	for w in wrong.slice(0, 5) + world_wrong.slice(0, 5):
		print("INDEX DIFFERS: ", w)
	_say(1, wrong.is_empty() and world_wrong.is_empty() and left == 0, "(1) the index against a full scan: %d operations %s, %d queries differed from the full scan %d times, %d entries left after removing all; the running world's index against its groups: %d differences" % [10000, ops, queries, wrong.size(), left, world_wrong.size()])

# --- the crowded world ----------------------------------------------------------------------------------------------------------------------------------------------

func _land_spot() -> Vector2:
	for i in 40:
		var p := Vector2(rng.randf_range(12.0, LAND_PX - 12.0), rng.randf_range(24.0, LAND_PX - 8.0)).round()
		if not WaterMap.is_water(WaterMap.tile_of(p)):
			return p
	return Vector2(320, 320)

# Mostly on the land; sometimes on a bucket's edge, in the water or in the room.
func _fixture_spot() -> Vector2:
	var r: float = rng.randf()
	if r < 0.08 and room != null:
		var rect: Rect2 = room.floor_rect_world()
		return Vector2(rng.randf_range(rect.position.x, rect.end.x), rng.randf_range(rect.position.y, rect.end.y)).round()
	if r < 0.18:
		return Vector2(256.0 * rng.randi_range(0, 2) + rng.randi_range(-2, 2), rng.randf_range(20.0, 620.0)).round()
	if r < 0.22:
		return Vector2(rng.randf_range(-150.0, 800.0), rng.randf_range(-150.0, 800.0)).round()
	return _land_spot()

func _place(node: Node2D, at: Vector2) -> Node2D:
	node.position = at
	world.add_child(node)
	things.append(node)
	return node

func _scene(path: String, at: Vector2) -> Node2D:
	return _place((load(path) as PackedScene).instantiate(), at)

func _building(type: BuildingType, at: Vector2, built: bool) -> Node2D:
	var node: Node2D = (type.scene if type.scene != null else load("res://scenes/Building.tscn")).instantiate()
	if "building_type" in node:
		node.building_type = type
	node = _place(node, at)
	if built and "state" in node and "BUILD_HITS" in node:
		node.finish_building()
	return node

func _build_fixtures() -> void:
	var build: Node = tree.get_first_node_in_group("build_mode")
	for i in 3:
		var claimant := Node2D.new()
		world.add_child(claimant)
		claimants.append(claimant)
	var types: Array = build.building_types.filter(func(t) -> bool: return not t.pier and not t.mine_site and not t.indoor_only)
	for t in build.building_types:
		if t.type_name == "House" and house == null:
			house = _building(t, Vector2(200, 200), true)
	if house != null:
		room = house.get_interior()
	for t in types:
		_building(t, _land_spot(), false)
		_building(t, _land_spot(), rng.randf() < 0.5)
	for t in build.building_types:
		if t.indoor_only and room != null:
			var rect: Rect2 = room.floor_rect_world()
			_building(t, (rect.position + rect.size * Vector2(rng.randf(), rng.randf())).round(), false)
	for pair in [["res://scenes/Tree.tscn", 70], ["res://scenes/Boulder.tscn", 8], ["res://scenes/GrassPatch.tscn", 10], ["res://scenes/BerryBush.tscn", 10], ["res://scenes/ToolBox.tscn", 3], ["res://scenes/Crate.tscn", 4], ["res://scenes/Storage.tscn", 3], ["res://scenes/Sawmill.tscn", 2], ["res://scenes/PitSaw.tscn", 2], ["res://scenes/Forge.tscn", 2], ["res://scenes/Campfire.tscn", 2], ["res://scenes/GrindingStone.tscn", 2], ["res://scenes/Table.tscn", 3], ["res://scenes/Basket.tscn", 3], ["res://scenes/Bed.tscn", 6], ["res://scenes/WoodenBed.tscn", 4]]:
		for i in pair[1]:
			_scene(pair[0], _fixture_spot())
	for i in 140:
		var item: Node2D = Items.spawn(ITEM_KINDS[rng.randi() % ITEM_KINDS.size()], world, _land_spot(), rng.randi_range(0, 4))
		item.position = _fixture_spot()
		things.append(item)
	for i in 25:
		var made: Array = [LargeStone.spawn(world, _land_spot()), PlankPiles.spawn_pile(world, _land_spot(), rng.randi_range(1, 3))]
		if i % 3 == 0:
			made.append_array([PlankPiles.spawn_blade(world, _land_spot()), PlankPiles.spawn_hammer(world, _land_spot()), PlankPiles.spawn_shovel(world, _land_spot()), PlankPiles.spawn_axe(world, _land_spot()), PlankPiles.spawn_bundle_pile(world, _land_spot(), 10.0), Items.spawn_board(world, _land_spot(), {})])
		for node in made:
			node.position = _fixture_spot()
			things.append(node)
	for node in things:
		if node.is_in_group("crates"):
			node.outdoor_stock = rng.randf() < 0.7

func _pick_from(group: String) -> Node2D:
	var all: Array = tree.get_nodes_in_group(group)
	return null if all.is_empty() else all[rng.randi() % all.size()]

func _some_thing() -> Node2D:
	for i in 10:
		var n = things[rng.randi() % things.size()]
		if is_instance_valid(n) and not n.is_queued_for_deletion():
			return n
	return null

func _someone():
	return [null, null, claimants[0], claimants[1], friend][rng.randi() % 5]

# One random change after another: the next state.
func _shake() -> void:
	for i in 12:
		var n: Node2D = _some_thing()
		if n != null and not n.is_in_group("buildings"):
			n.position = _fixture_spot() if rng.randf() < 0.6 else n.position + Vector2(rng.randi_range(-30, 30), rng.randi_range(-30, 30))
	for i in 10:
		var n: Node2D = _some_thing()
		if n == null:
			continue
		if "claimed_by" in n:
			n.claimed_by = _someone()
		elif n.is_in_group("large_stones") or n.is_in_group("saw_blades"):
			n.set_meta(&"claimed_by", _someone())
		elif n.is_in_group("ground_items"):
			n.set_meta(&"claimed_by" if rng.randf() < 0.5 else &"tool_reserved_by", _someone())
			if rng.randf() < 0.15:
				n.visible = not n.visible
			if rng.randf() < 0.1:
				n.kind = ITEM_KINDS[rng.randi() % ITEM_KINDS.size()]
		elif n.is_in_group("plank_piles"):
			n.reserved = rng.randi_range(0, n.count)
	for i in 5:
		var t: Node2D = _pick_from("trees")
		if t == null:
			continue
		var roll: float = rng.randf()
		t.state = t.State.STANDING if roll < 0.35 else (t.State.FELLED if roll < 0.5 else t.State.DELIMBED)
		t.logs_ready = rng.randi_range(0, 1) if t.is_delimbed() else 0
		t.log_claimed_by = _someone() if rng.randf() < 0.2 else null
		t.claimed_by = _someone() if rng.randf() < 0.3 else null
		# a log dragged off and put down somewhere else
		if t.is_delimbed() and rng.randf() < 0.4 and t.log_node() != null:
			var trunk: Node2D = t.log_node()
			if trunk.get_parent() != world:
				trunk.reparent(world)
			t.dropped_log = trunk
			trunk.position = _fixture_spot()
			SpatialIndex.log_moved(trunk)
	var s: Node2D = _pick_from("storages")
	if s != null:
		s.planks_stored = rng.randi_range(0, 3)
		s.logs_stored = rng.randi_range(0, 2)
	var crate: Node2D = _pick_from("crates")
	if crate != null:
		crate.claimed_by = null
	var boulder: Node2D = _pick_from("boulders")
	if boulder != null:
		boulder.charges = rng.randi_range(1, 3)
	if rng.randf() < 0.15:
		var gone: Node2D = _some_thing()
		if gone != null and gone != house and not gone.is_in_group("buildings"):
			things.erase(gone)
			gone.free()
		var item: Node2D = Items.spawn(ITEM_KINDS[rng.randi() % ITEM_KINDS.size()], world, _land_spot())
		item.position = _fixture_spot()
		things.append(item)
	friend.position = _land_spot()

# --- (2) the same answers -------------------------------------------------------------------------------------------------------------------------------------------

func _plain(v):
	match typeof(v):
		TYPE_OBJECT:
			return "#%d" % v.get_instance_id() if is_instance_valid(v) else "null"
		TYPE_ARRAY:
			return v.map(func(e): return _plain(e))
		TYPE_DICTIONARY:
			var out: Dictionary = {}
			for k in v:
				out[_plain(k)] = _plain(v[k])
			return out
	return v

func _both(name: String, f: Callable) -> void:
	SpatialIndex.full_scan = true
	var old: String = str(_plain(f.call()))
	SpatialIndex.full_scan = false
	var new: String = str(_plain(f.call()))
	asked[name] = int(asked.get(name, 0)) + 1
	if old != new:
		differed[name] = int(differed.get(name, 0)) + 1
		shown += 1
		if shown <= 25:
			print("DIFFERENT {%s}: old %s | new %s" % [name, old.left(220), new.left(220)])

# A point to ask about: mostly near something.
func _query_point() -> Vector2:
	var n: Node2D = _some_thing()
	if n != null and rng.randf() < 0.65:
		return (n.global_position + Vector2(rng.randi_range(-24, 24), rng.randi_range(-30, 12))).round()
	return _fixture_spot()

func _key(inter: Node, c: Dictionary) -> String:
	return "" if c.is_empty() else "%s %s %d" % [inter._key_of(c), c["mode"], c["priority"]]

# The order a search tries its candidates in, up to the `take`th (which it accepts).
func _try_order(search: Callable, take: int) -> Array:
	var tried: Array = []
	search.call(func(cand):
		tried.append(cand["node"] if cand is Dictionary else cand)
		return true if tried.size() >= take else null)
	return tried

func _item2_same_answers() -> void:
	var inter: Node = player.get_node("Interaction")
	var water: Node = tree.get_first_node_in_group("water_layer")
	var dm: Node = tree.get_first_node_in_group("designation_mode")
	var forge: Node2D = _pick_from("forges")
	var build: Node = tree.get_first_node_in_group("build_mode")
	var started: int = Time.get_ticks_msec()
	for state in STATES:
		_shake()
		var p: Vector2 = _query_point()
		var q: Vector2 = _land_spot()
		var r: float = rng.randf_range(4.0, 140.0)
		var size := Vector2(rng.randi_range(6, 34), rng.randi_range(4, 14))
		var kind: StringName = ITEM_KINDS[rng.randi() % ITEM_KINDS.size()]
		# water
		var wp := Vector2(rng.randf_range(-400.0, 1000.0), rng.randf_range(-400.0, 1000.0)).round() if rng.randf() < 0.7 else Vector2(32.0 * rng.randi_range(-6, 26), 32.0 * rng.randi_range(-6, 26))
		_both("nearest shallow water", func(): return WaterMap.nearest_water(wp, true))
		_both("nearest water", func(): return WaterMap.nearest_water(wp, false))
		_both("nearest ocean", func(): return WaterMap.nearest_ocean(wp))
		_both("nearest ocean within reach", func(): return WaterMap.nearest_ocean(wp, r))
		_both("fresh water", func(): return WaterMap.find_fresh_water_near(q))
		_both("fresh water within reach", func(): return WaterMap.find_fresh_water_near(wp, r + 40.0))
		_both("brook heard", func(): return water.listen(SpatialIndex.SHALLOW_WATER, wp, 288.0))
		_both("surf heard", func(): return water.listen(SpatialIndex.OCEAN, wp, 320.0))
		# ground
		_both("rect blocked", func(): return Footprints.rect_blocked(tree, Rect2(p, size)))
		_both("ground free", func(): return GroundPlacement.is_free(tree, p, size))
		_both("free ground search", func(): return GroundPlacement.find_free_ground_near(tree, p, size))
		# and in the thick of things, with large items and long searches
		var crowded: Node2D = _some_thing()
		if crowded != null:
			var big := Vector2(rng.randi_range(8, 40), rng.randi_range(6, 16))
			_both("free ground search, crowded", func(): return GroundPlacement.find_free_ground_near(tree, crowded.global_position, big, GroundPlacement.MAP, 96.0, crowded if state % 2 == 0 else null))
		_both("open plank pile", func(): return PlankPiles.nearest_open_pile(tree, p, r))
		_both("planks within", func(): return PlankPiles.planks_within(tree, p, r))
		_both("item in rect", func(): return PlankPiles.item_in_rect(tree, Rect2(p, size * 3.0)))
		_both("item closer than", func(): return PlankPiles._pile_closer_than(tree, p, r * 0.5))
		_both("open bundle pile", func(): return PlankPiles.nearest_open_bundle_pile(tree, p, r))
		_both("felled tree about", func(): return SpatialIndex.any_felled(tree))
		_both("item before the colonist", func(): return ColonistHit.pickup_nearer(tree, p, friend))
		var plots: Node = load("res://scripts/plot_manager.gd").get_for(tree)
		_both("can till here", func(): return plots.can_till(plots.cell_of(p)))
		_both("place for a building", func(): return str(build.check_object(Rect2(p, size), Rect2(p, Vector2(size.x, 4.0)), null, true)["text"]) if state % 10 == 0 else "")
		# the mouse and the prompts
		_both("colonist under the mouse", func(): return ColonistHit.at_world(tree, friend.position + Vector2(rng.seed % 3, -8) if state % 2 == 0 else p, 4.0))
		_both("hover name", func(): return HoverNames.hovered(tree, p, player))
		var held: StringName = HELD[rng.randi() % HELD.size()]
		player.state = player.State.FREE
		player.hands.clear()
		if held != &"":
			player.debug_hold(held)
		elif state % 7 == 0:
			player.debug_hold_planks(1)
		player.position = (p + Vector2(rng.randi_range(-30, 30), rng.randi_range(-30, 30))).round()
		var inside: bool = room != null and BuildingInteriorLib.is_interior_point(player.position)
		player.inside_building = house if inside else null
		var screen: Vector2 = inter.get_viewport().get_canvas_transform() * p
		inter._mouse_screen = screen
		var mouse: Vector2 = inter._world_at(screen)
		_both("prompt: nearest", func():
			var c: Array = inter._candidates([] if SpatialIndex.full_scan else inter._spots())
			return _key(inter, inter._find_nearest(c)))
		_both("prompt: under the mouse", func():
			var c: Array = inter._candidates([] if SpatialIndex.full_scan else inter._spots())
			return _key(inter, inter._target_at(mouse, c)))
		_both("prompt: click", func():
			var c: Array = inter._candidates([] if SpatialIndex.full_scan else inter._spots([mouse]))
			return _key(inter, inter._target_at(mouse, c, true)))
		_both("water to scoop", func(): return inter._water_cell())
		_both("dismantle prompts", func():
			var near: Array = Dismantle.all(tree, [] if SpatialIndex.full_scan else [player.position], inter._reach())
			return near.filter(func(n) -> bool: return n.interact_point().distance_to(player.position) <= inter.interaction_radius))
		player.inside_building = null
		player.hands.clear()
		player.position = _land_spot()
		# where things go and come from
		var from: Vector2 = _fixture_spot() if rng.randf() < 0.3 else q
		_both("loose logs", func(): return Logistics.loose_logs(tree))
		_both("free piles", func(): return Logistics.free_piles(tree))
		_both("crate items", func(): return Logistics.crate_items(tree))
		_both("blueprints", func(): return Logistics.blueprints(tree))
		_both("log destination", func(): return Logistics.log_destination(tree, from, state % 2 == 0))
		_both("plank destination", func(): return Logistics.plank_destination(tree, from))
		_both("plank source", func(): return Logistics.plank_source(tree, from))
		_both("nearest large stone", func(): return Logistics.nearest_stone(tree, from))
		_both("stone yard spot", func(): return Logistics.stone_yard_spot(tree, from))
		_both("toolbox for", func(): return Logistics.toolbox_for(tree, [&"axe", &"hammer", &"shovel", &"hoe", &"pickaxe"][state % 5], from))
		_both("stray tools", func(): return Logistics.stray_tools(tree, from))
		_both("material source", func(): return Logistics.material_source(tree, kind, from))
		_both("saw blade source", func(): return Logistics.material_source(tree, &"saw_blade", from))
		_both("bed", func(): return BedFinder.choose(tree, friend, from, null))
		_both("bed at home", func(): return BedFinder.choose(tree, friend, from, house))
		_both("ripe bush", func(): return friend.eat._find_ripe_bush())
		_both("tool source", func(): return friend.order_ai.tools.source_for([&"axe", &"hammer", &"seed_bag", &"bucket", &"hoe", &"pickaxe"][state % 6]))
		_both("cook's count", func(): return CookJobs.tally(tree))
		_both("seed stock", func(): return [FarmJobs.seeds_in_stock(tree, friend.order_ai), FarmJobs.bag_exists(tree, friend.order_ai), FarmJobs.ground_sheaves(tree), FarmJobs.bag_with_room(tree, friend.order_ai), FarmJobs.seed_room(tree, friend.order_ai)])
		_both("ingot stock", func(): return SmithJobs.ingot_stock(friend))
		if forge != null and is_instance_valid(forge):
			_both("forge's loose stock", func(): return forge._loose([&"iron_ingot", &"branch"][state % 2]))
		# marks under a box
		var box_to: Vector2 = p + Vector2(rng.randi_range(0, 200), rng.randi_range(0, 160)) if state % 3 != 0 else p
		for type in [&"chop", &"quarry", &"saw"]:
			dm.type = type
			_both("%s under the box" % type, func(): return dm._targets_at(p, box_to))
		# the job searches: the order the candidates are tried in, as far as the one taken
		var take: int = 1 if state % 3 == 0 else rng.randi_range(1, 60)
		var worker_at: Vector2 = _fixture_spot() if state % 5 == 0 else _land_spot()
		friend.position = worker_at
		var zone: Rect2 = Rect2() if state % 4 != 0 else Rect2(_land_spot() - Vector2(150, 150), Vector2(300, 300))
		_both("hauler's order", func(): return _try_order(func(attempt): return WorkJobs.haul_try(friend, zone, attempt), take))
		var boulders: Array = tree.get_nodes_in_group("boulders")
		var blueprints: Array = Logistics.blueprints(tree)
		var trees: Array = tree.get_nodes_in_group("trees")
		_both("builder's order", func(): return _try_order(func(attempt): return WorkJobs._first_job(WorkJobs._listed(WorkJobs._by_walk(friend), blueprints), func(): return WorkJobs._sorted_by_walk(friend, blueprints), attempt), take))
		_both("marked trees' order", func(): return _try_order(func(attempt): return WorkJobs._first_job(WorkJobs._listed(WorkJobs._by_distance(friend), trees), func(): return WorkJobs._sorted_by_distance(friend, trees), attempt), take))
		_both("boulder order", func(): return _try_order(func(attempt):
			var ranked = WorkJobs._by_walk(friend)
			ranked.add_kind("boulders", func(_b) -> bool: return true)
			return WorkJobs._first_job(ranked, func(): return WorkJobs._sorted_by_walk(friend, boulders), attempt), take))
		for role in [&"lumberjack", &"hauler", &"builder"]:
			_both("%s's job" % role, func(): return _role_pick(role))
		if state % 100 == 99:
			var wrong: Array = SpatialIndex.world().check(tree)
			if not wrong.is_empty():
				differed["index against the groups"] = int(differed.get("index against the groups", 0)) + 1
				print("INDEX DIFFERS: ", wrong.slice(0, 5))
	var total: int = 0
	var bad: int = 0
	for n in asked:
		total += asked[n]
	for n in differed:
		bad += differed[n]
	_say(2, bad == 0 and total > STATES * 40, "(2) old and new lookups on %d random states: %d lookups, %d comparisons, %d differences %s (%.0f s)" % [STATES, asked.size(), total, bad, differed if bad > 0 else "", (Time.get_ticks_msec() - started) / 1000.0])
	var names: Array = asked.keys()
	names.sort()
	print("COMPARED: ", ", ".join(names))

const BuildingInteriorLib = preload("res://scripts/building_interior.gd")

# What the role would take now (claimed and let go again).
func _role_pick(role: StringName) -> String:
	var ai: Node = friend.order_ai
	ai._skips.clear()
	var job = WorkJobs._role_job(friend, role)
	if job == null:
		return "-"
	var target = null
	for prop in ["tree", "pile", "item", "stone", "boulder", "bp", "blueprint", "target", "node", "pit", "tool_node"]:
		if prop in job and job.get(prop) != null:
			target = job.get(prop)
			break
	var out: String = "%s %s" % [job.get_script().get_instance_id() if job.get_script() != null else job.get_class(), _plain(target)]
	job.release()
	return out

# --- (3) claims, reservations, the pit saw's planks --------------------------------------------------------------------------------------------------------------

func _item3_claims() -> void:
	var other: Node2D = claimants[0]
	var checks: Dictionary = {}
	var at := Vector2(1500, 1500)
	var near_item: Node2D = Items.spawn(&"clay", world, Vector2(100, 100))
	var far_item: Node2D = Items.spawn(&"clay", world, Vector2(100, 100))
	for i in SpatialIndex.items(tree, [&"clay"]):
		if i != near_item and i != far_item:
			i.set_meta(&"claimed_by", other)
	near_item.position = at
	far_item.position = at + Vector2(600, 0)
	things.append_array([near_item, far_item])
	checks["a claimed item is passed over, however near"] = Logistics.material_source(tree, &"clay", at) == near_item
	near_item.set_meta(&"claimed_by", other)
	checks["then the farther unclaimed one is taken"] = Logistics.material_source(tree, &"clay", at) == far_item
	var index: SpatialIndex = SpatialIndex.world()
	checks["claim-aware nearest: others' claims hidden"] = index.nearest("item:clay", at, INF, Callable(), friend) == far_item
	checks["claim-aware nearest: his own claim kept"] = index.nearest("item:clay", at, INF, Callable(), other) == near_item
	checks["bounded nearest stops at its radius"] = index.nearest("item:clay", at, 100.0, Callable(), friend) == null
	var stone: Node2D = LargeStone.spawn(world, Vector2(100, 100))
	stone.position = at
	stone.set_meta(&"claimed_by", other)
	checks["a claimed large stone is not the nearest"] = Logistics.nearest_stone(tree, at) != stone
	var pile: Node2D = PlankPiles.spawn_pile(world, Vector2(100, 100), 2)
	pile.position = at
	pile.reserved = 2
	checks["a fully reserved pile is no source"] = Logistics.plank_source(tree, at).get("node") != pile and not Logistics.free_piles(tree).has(pile)
	pile.reserved = 1
	checks["with one plank free it is"] = Logistics.plank_source(tree, at).get("node") == pile
	var tool: Node2D = Items.spawn(&"hoe", world, Vector2(100, 100))
	tool.position = at
	tool.set_meta(&"tool_reserved_by", other)
	checks["a reserved tool is not a stray"] = not Logistics.stray_tools(tree, at).has(tool)
	var bush: Node2D = _scene("res://scenes/BerryBush.tscn", at)
	bush.claimed_by = other
	checks["a bush somebody else picks is not offered"] = friend.eat._find_ripe_bush() != bush
	things.append_array([stone, pile, tool])
	# the pit saw's planks
	var was: bool = PlankGuard.enabled
	PlankGuard.enabled = true
	var results: Array = []
	for cost in [0, 1, 2, 4, 8, 100]:
		SpatialIndex.full_scan = true
		var old: bool = PlankGuard.blocks(tree, cost)
		SpatialIndex.full_scan = false
		results.append(old == PlankGuard.blocks(tree, cost))
	for pit in tree.get_nodes_in_group("pit_saws"):
		pit.free()
	for s in tree.get_nodes_in_group("storages"):
		s.planks_stored = 0
	for pl in tree.get_nodes_in_group("plank_piles"):
		pl.free()
	player.hands.clear()
	friend.order_ai.hands.clear()
	var need: int = PlankGuard.needed(tree)
	PlankPiles.spawn_pile(world, Vector2(300, 300), mini(need, 3))
	checks["plank protection: with only the pit saw's planks, nothing may use one"] = need > 0 and PlankGuard.blocks(tree, 1) and not PlankGuard.blocks(tree, 0)
	checks["plank protection answers as before"] = not results.has(false)
	PlankGuard.enabled = was
	var broken: Array = checks.keys().filter(func(k) -> bool: return not checks[k])
	_say(3, broken.is_empty(), "(3) claims, reservations and plank protection: %d checks, failed: %s" % [checks.size(), broken if not broken.is_empty() else "none"])

# --- (4) the water sounds ----------------------------------------------------------------------------------------------------------------------------------------------

func _listen_cost(water: Node, spots: Array) -> Dictionary:
	var most: int = 0
	var all: int = 0
	var wrong: int = 0
	var heard: Array = [0, 0]
	var loud: Array = [-80.0, -80.0]
	for p in spots:
		player.global_position = p
		var before: int = SpatialIndex.cells_visited + SpatialIndex.objects_visited
		water._ambient()
		water._ocean_ambient()
		var cost: int = SpatialIndex.cells_visited + SpatialIndex.objects_visited - before
		most = maxi(most, cost)
		all += cost
		for i in 2:
			var loop = AudioManager._loops.get(water._loop if i == 0 else water._ocean_loop)
			# what the whole map says it should be
			var cell: Vector2i = WaterMap.nearest_water_scan(p, true) if i == 0 else WaterMap.nearest_ocean_scan(p)
			# (no such water on the whole map: the sound is left as it is, then as now)
			if cell == WaterMap.NO_CELL:
				continue
			var gain: float = 0.0
			if cell != WaterMap.NO_CELL:
				var d: float = WaterMap.closest_point_in_tile(p, cell).distance_to(p)
				gain = water.brook_gain(d) if i == 0 else water.ocean_gain(d, water.ocean_hearing_cells)
			var want: float = (water.ambient_volume_db if i == 0 else water.ocean_volume_db) + linear_to_db(gain) if gain > 0.0005 else -80.0
			if loop == null or absf(loop.volume_db - want) > 0.001:
				wrong += 1
			elif gain > 0.0005:
				heard[i] += 1
				loud[i] = maxf(loud[i], loop.volume_db)
				if loop.global_position.distance_to(WaterMap.closest_point_in_tile(p, cell)) > 0.01:
					wrong += 1
	return {"most": most, "mean": float(all) / spots.size(), "wrong": wrong, "heard": heard, "loud": loud}

func _item4_water() -> void:
	var water: Node = tree.get_first_node_in_group("water_layer")
	player.inside_building = null
	var spots: Array = []
	for i in 400:
		spots.append(Vector2(rng.randf_range(-100.0, 740.0), rng.randf_range(-100.0, 740.0)).round())
	for c in WaterMap.creek_tiles.slice(0, 20):
		spots.append(Vector2(c * 32) + Vector2(16, 40))
	var small: Dictionary = _listen_cost(water, spots)
	var cells_small: int = WaterMap.cols * WaterMap.rows
	# standing still: nothing is looked at
	water._ambient()
	water._ocean_ambient()
	var before: int = SpatialIndex.cells_visited
	for i in 100:
		water._ambient()
		water._ocean_ambient()
	var still: int = SpatialIndex.cells_visited - before
	# the same walk on a map many times the size (the same island seed with a far wider ring of sea)
	WaterMap.generate(Vector2(160, 73), WaterMap.island_seed, [], 70)
	water._heard.clear()
	var cells_big: int = WaterMap.cols * WaterMap.rows
	print("BIG MAP: %d cells, a stream of %d" % [cells_big, WaterMap.creek_tiles.size()])
	var big: Dictionary = _listen_cost(water, spots.slice(0, 200))
	var ok: bool = small["wrong"] == 0 and big["wrong"] == 0 and small["heard"][0] > 0 and small["heard"][1] > 0 and still == 0 and small["most"] < 900 and big["most"] < 900
	_say(4, ok, "(4) water sounds: %d positions, volume and place as the whole-map scan gives (%d wrong); brook audible at %d (up to %.1f dB), surf at %d (up to %.1f dB); looked at per move %.0f cells on average, %d at most, of %d on the map; on a map of %d cells %.0f / %d (%d wrong); standing still %d" % [spots.size(), small["wrong"] + big["wrong"], small["heard"][0], small["loud"][0], small["heard"][1], small["loud"][1], small["mean"], small["most"], cells_small, cells_big, big["mean"], big["most"], big["wrong"], still])

# --- (5) hover and prompts across buckets ------------------------------------------------------------------------------------------------------------------------

func _item5_hover() -> void:
	var inter: Node = player.get_node("Interaction")
	var checks: Dictionary = {}
	player.state = player.State.FREE
	player.hands.clear()
	var made: Array = []
	# pairs on either side of a bucket edge (x = 256 and y = 256, and the corner where four meet)
	for spot in [Vector2(256, 190), Vector2(190, 256), Vector2(256, 256), Vector2(512, 256)]:
		# (whatever the world has lying there would be nearer than the thing put down)
		for group in GroundPlacement.ITEM_GROUPS + (["trees", "grass_patches", "berry_bushes", "boulders", "clay_deposits"] as Array[String]):
			for standing in tree.get_nodes_in_group(group):
				if standing.global_position.distance_to(spot) < 70.0:
					standing.free()
		for off in [Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3), Vector2(0, 3)]:
			var item: Node2D = Items.spawn(&"branch", world, Vector2(100, 100))
			item.position = spot + off
			made.append(item)
			var centre: Vector2 = GroundPlacement.pickup_rect(item).get_center()
			for from in [Vector2(-18, 6), Vector2(18, 6), Vector2(0, -18)]:
				player.position = (spot + from).round()
				var mouse: Vector2 = centre
				var hovered: Dictionary = HoverNames.hovered(tree, mouse, null)
				var target: Dictionary = inter._target_at(mouse, inter._candidates(inter._spots([mouse])))
				var nearest: Dictionary = inter._find_nearest(inter._candidates(inter._spots()))
				# (E: what gathering everything would give; the item itself whenever it is within reach of his feet)
				var from_all: Dictionary = inter._find_nearest(inter._candidates())
				var in_reach: bool = player.position.distance_to(item.interact_point()) <= inter.interaction_radius
				if hovered.get("text", "") == "" or target.get("node") != item or nearest.get("node") != from_all.get("node") or (in_reach and nearest.get("node") != item):
					checks["item at %s from %s" % [item.position, player.position]] = "hover '%s', target %s; E %s %.1f px away, from everything %s, radius %.0f" % [hovered.get("text", ""), target.get("node") == item, "%s %s" % [nearest.get("kind", "-"), nearest.get("node")], player.position.distance_to(item.interact_point()), "%s %s" % [from_all.get("kind", "-"), from_all.get("node")], inter.interaction_radius]
			item.free()
	# through the real frames: the mouse over a thing in the next bucket gets the prompt and the outline
	var bush: Node2D = (load("res://scenes/BerryBush.tscn") as PackedScene).instantiate()
	bush.position = Vector2(262, 300)
	world.add_child(bush)
	var branch: Node2D = Items.spawn(&"branch", world, Vector2(100, 100))
	branch.position = Vector2(262, 330)
	player.position = Vector2(244, 330)
	await _frames(3)
	inter._mouse_screen = inter.get_viewport().get_canvas_transform() * GroundPlacement.pickup_rect(branch).get_center()
	inter._mouse_moved_at = inter._now()
	await _frames(2)
	if inter.current.get("node") != branch or inter.target_node() != branch:
		checks["real frames"] = "current %s" % [inter.current.get("kind", "-")]
	var labels: Array = inter.get_children().filter(func(c) -> bool: return c.get_script() == HoverNames)
	if labels.is_empty() or HoverNames.hovered(tree, inter._world_at(inter._mouse_screen), null).get("text", "") == "":
		checks["name under the mouse"] = "none"
	bush.free()
	branch.free()
	player.position = Vector2(320, 320)
	inter._mouse_moved_at = -1000.0
	_say(5, checks.is_empty(), "(5) hover names, E and the mouse target across bucket edges (16 items x 3 standing places, and through real frames): %d failed %s" % [checks.size(), checks if not checks.is_empty() else ""])

# --- (6) the marks ---------------------------------------------------------------------------------------------------------------------------------------------------

func _item6_marks() -> void:
	var dm: Node = tree.get_first_node_in_group("designation_mode")
	var made: Array = []
	var marked: Array = []
	friend.process_mode = Node.PROCESS_MODE_DISABLED
	var task: Dictionary = friend.orders.ensure_task(&"chop")
	# trees all over a wide area, far beyond one screen
	for y in 10:
		for x in 10:
			var t: Node2D = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
			t.position = Vector2(-900 + x * 270 + 3, -900 + y * 270 + 5)
			world.add_child(t)
			made.append(t)
			task["trees"].append(t)
	for dx in [-150, -70, 0, 90, 170]:
		for dy in [-90, 0, 100]:
			var t2: Node2D = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
			t2.position = Vector2(320 + dx, 330 + dy)
			world.add_child(t2)
			made.append(t2)
			task["trees"].append(t2)
	var report: Array = []
	var ok: bool = true
	for stand in [Vector2(320, 320), Vector2(120, 520), Vector2(540, 120)]:
		player.position = stand
		await _frames(4)
		dm._update_marks()
		var vp: Viewport = dm.get_viewport()
		var screen: Rect2 = vp.get_canvas_transform().affine_inverse() * Rect2(Vector2.ZERO, vp.get_visible_rect().size)
		var on_screen: Array = task["trees"].filter(func(t) -> bool: return screen.grow(48.0).has_point(t.global_position))
		var icons: Array = dm._icons.filter(func(i) -> bool: return i.visible)
		var missing: int = 0
		for t in on_screen:
			var at: Vector2 = Ui.to_screen(vp, t.global_position + Vector2(0, -38 if t.is_standing() else -14))
			if not dm._outlined.has(t) or not icons.any(func(i) -> bool: return (i.position + i.texture.get_size() * i.scale * 0.5).distance_to(at) < 3.0) or t.get_node("Canopy").material != dm._outline:
				missing += 1
		ok = ok and missing == 0 and not on_screen.is_empty() and icons.size() >= on_screen.size()
		report.append("at %s: %d marked on screen, %d without icon or outline, %d icons for %d marks" % [stand, on_screen.size(), missing, icons.size(), task["trees"].size()])
	friend.orders.tasks.erase(task)
	dm._update_marks()
	var left: int = dm._icons.filter(func(i) -> bool: return i.visible).size()
	for t in made:
		t.free()
	friend.process_mode = Node.PROCESS_MODE_INHERIT
	_say(6, ok and left == 0, "(6) marks: %s; after the task went %d icons" % ["; ".join(report), left])

# --- (7) standing still -------------------------------------------------------------------------------------------------------------------------------------------------

func _still_frames(n: int) -> Dictionary:
	var most: int = 0
	var total: int = 0
	var before: int = SpatialIndex.cells_visited + SpatialIndex.objects_visited
	for i in n:
		await tree.process_frame
		var now: int = SpatialIndex.cells_visited + SpatialIndex.objects_visited
		most = maxi(most, now - before)
		total += now - before
		before = now
	return {"most": most, "mean": float(total) / n}

func _item7_standing_still() -> void:
	var held: Array = []
	for c in colony.colonists:
		held.append(c.process_mode)
		c.process_mode = Node.PROCESS_MODE_DISABLED
	player.position = Vector2(320, 320)
	await _frames(30)
	var plain: Dictionary = await _still_frames(600)
	# as many things again as a map 16 times the size holds, far from him
	var far: Array = []
	for i in 5000:
		var p := Vector2(rng.randf_range(1200.0, 2100.0), rng.randf_range(-1200.0, 2400.0))
		var node: Node2D
		if i % 10 == 0:
			node = (load("res://scenes/Tree.tscn") as PackedScene).instantiate()
		elif i % 10 == 1:
			node = (load("res://scenes/GrassPatch.tscn") as PackedScene).instantiate()
		else:
			node = Items.spawn(&"branch", world, Vector2(100, 100))
		if node.get_parent() == null:
			world.add_child(node)
		node.position = p.round()
		far.append(node)
	await _frames(30)
	var crowded: Dictionary = await _still_frames(600)
	for node in far:
		node.free()
	for i in colony.colonists.size():
		colony.colonists[i].process_mode = held[i]
	_say(7, crowded["most"] <= plain["most"] + 40 and crowded["most"] < 1500, "(7) standing still, 600 frames: cells and objects looked at per frame %d at most (mean %.0f); with 5,000 more things far away %d at most (mean %.0f). The 16x map itself is measured by tools/scale_test (task lookups)" % [plain["most"], plain["mean"], crowded["most"], crowded["mean"]])

# --- (9) the report -------------------------------------------------------------------------------------------------------------------------------------------------------

func _item9_report() -> void:
	var path: String = "res://tools/scale_test/REPORT.md"
	var text: String = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var at: int = text.find("## Stage 1")
	var part: String = text.substr(at) if at >= 0 else ""
	var ok: bool = part.contains("before") and part.contains("after") and part.contains("16x") and part.contains("standing still") and part.contains("20 colonists")
	_say(9, ok, "(9) REPORT.md has the stage 1 section with before and after numbers: %s" % ok)
