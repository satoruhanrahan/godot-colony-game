extends Node2D

# The ONE hover-name system: while the mouse is over a pickup lying on the ground (any tool, plank pile, saw blade,
# bundle, basket, seed bag, branch, stone, food, a log), its name is drawn just under it, in the same style
# everywhere (8 px font, black outline). Hover only. Things that carry data show it: "Basket 3/6", "Seed bag 2/6",
# "Planks 3". Over the player it names what he holds. It is a child of the player's Interaction; there is one label
# at a time (the thing drawn lowest on screen wins).
#
# To make a new kind of pickup name itself, give it to one of the groups below (or add a group here).

const Items = preload("res://scripts/items.gd")
const GroundPlacement = preload("res://scripts/ground_placement.gd")

# No named thing's rectangle reaches farther than this from where the thing stands (far-reaching solid things are looked at wherever they are).
const REACH: float = 96.0

# group -> [the rectangle of its picture relative to its origin: x, y, w, h]
const GROUP_RECTS: Dictionary = {
	"dough_boards": Rect2(-8, -12, 16, 14),
	"toolboxes": Rect2(-12, -16, 24, 18),
	"forges": Rect2(-17, -22, 34, 24),
	"boulders": Rect2(-14, -24, 28, 26),
	"large_stones": Rect2(-8, -12, 16, 14),
	"tables": Rect2(-9, -12, 18, 14),
	"grinding_stones": Rect2(-6, -12, 12, 14),
	"hammers": Rect2(-5, -10, 10, 12),
	"shovels": Rect2(-7, -8, 14, 10),
	"axes": Rect2(-5, -11, 10, 13),
	"saw_blades": Rect2(-4, -18, 8, 20),
	"plank_piles": Rect2(-10, -12, 20, 14),
	"bundle_piles": Rect2(-10, -17, 20, 19),
	"baskets": Rect2(-6, -8, 12, 10),
}

var player: Node2D
var _text: String = ""
var _rect: Rect2 = Rect2()

func _ready() -> void:
	top_level = true
	z_index = DrawLayers.LABELS
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

# The name of a pickup node (by the group it is in), or "".
static func name_of(node: Node, tree: SceneTree) -> String:
	if node.is_in_group("ground_items"):
		return Items.hover_text(node.kind, node.amount(), node.durability)
	if node.is_in_group("hammers"):
		return ToolWear.label(&"hammer", "Hammer", node.durability)
	if node.is_in_group("shovels"):
		return ToolWear.label(&"shovel", "Shovel", node.durability)
	if node.is_in_group("axes"):
		return ToolWear.label(&"axe", "Axe", node.durability)
	if node.is_in_group("rocky_mounds"):
		# (with a blueprint on it, the blueprint names what is there: "Mine entrance (blueprint)", blueprint_text.gd)
		return "" if load("res://scripts/mine_site.gd").site_at(tree, node.cell) != null else node.readout()
	if node.is_in_group("mine_entrances"):
		return node.readout()
	if node.is_in_group("forges") or node.is_in_group("boulders") or node.is_in_group("clay_deposits") or node.is_in_group("clay_pits") or node.is_in_group("fire_works"):
		return node.readout()
	if node.is_in_group("large_stones"):
		return "Large stone"
	if node.is_in_group("saw_blades"):
		return ToolWear.label(&"saw_blade", "Saw blade", node.durability)
	if node.is_in_group("plank_piles"):
		return "Plank" if node.count == 1 else "Planks %d" % node.count
	if node.is_in_group("bundle_piles"):
		var clock: Node = tree.get_first_node_in_group("game_clock")
		var hay: bool = clock != null and not node.ages.is_empty() and node.ages.min() >= clock.bundle_to_hay_clock_seconds
		var label: String = "Hay bundle" if hay else "Grass bundle"
		return label if node.count() == 1 else "%ss %d" % [label, node.count()]
	if node.is_in_group("dough_boards") or node.is_in_group("tables") or node.is_in_group("toolboxes"):
		return node.readout()
	if node.is_in_group("baskets"):
		var cap: int = 6
		var gc: Node = tree.get_first_node_in_group("game_clock")
		if gc != null:
			cap = gc.basket_capacity
		return "Basket %d/%d" % [node.berries, cap]
	return ""

static func rect_of(node: Node2D) -> Rect2:
	if node.is_in_group("ground_items") or node.has_method("hover_rect"):
		return node.hover_rect()
	for group in GROUP_RECTS:
		if node.is_in_group(group):
			var r: Rect2 = GROUP_RECTS[group]
			return Rect2(node.global_position + r.position, r.size)
	return Rect2()

# What the player holds, as a name ("" for empty hands).
static func held_name(player: Node, tree: SceneTree) -> String:
	if player.dragger.is_dragging():
		return HeavyItem.name_of(player.dragger.heavy_kind())
	if player.hands.is_carrying_together():
		return "Toolbox"
	if player.carrying_planks > 0:
		return "Plank" if player.carrying_planks == 1 else "Planks %d" % player.carrying_planks
	if player.carrying_blade:
		return ToolWear.label(&"saw_blade", "Saw blade", player.hands.durability)
	match player.held_tool:
		&"":
			return ""
		&"hammer":
			return ToolWear.label(&"hammer", "Hammer", player.hands.durability)
		&"shovel":
			return ToolWear.label(&"shovel", "Shovel", player.hands.durability)
		&"axe":
			return ToolWear.label(&"axe", "Axe", player.hands.durability)
		&"berry":
			return "Berry"
		&"basket":
			var clock: Node = tree.get_first_node_in_group("game_clock")
			return "Basket %d/%d" % [player.basket_berries, clock.basket_capacity if clock != null else 6]
		&"dough_board":
			return "Dough board (not usable while held)"
		&"seed_bag":
			return "Seed bag %d/%d" % [player.held_seeds, load("res://scripts/food_config.gd").cfg().seed_bag_capacity]
		&"bucket":
			return Items.hover_text(&"bucket", player.held_scoops, player.hands.durability)
		&"bundle":
			return "Hay bundle" if player.bundle_is_hay() else "Grass bundle"
	if Items.is_item(player.held_tool):
		return Items.hover_text(player.held_tool, 0, player.hands.durability)
	return ""

# The name and picture rectangle of what is under this world point: {"text", "rect"} (empty when nothing is).
static func hovered(tree: SceneTree, point: Vector2, player: Node, skip_pickups: bool = false) -> Dictionary:
	var best: Dictionary = {}
	# (A lambda cannot reassign a captured variable, so the answer is a dictionary it fills in.)
	# WHERE HE IS decides what can be pointed at: inside a building only the room's own things (floor, objects, people), outdoors only the outdoor ones and the water. The outdoor map
	# has no meaning at interior coordinates (every tile outside it is "ocean"), so nothing outdoors is asked while he is inside.
	var inside: bool = player != null and player.get("inside_building") != null
	var consider := func(text: String, rect: Rect2) -> void:
		if load("res://scripts/building_interior.gd").is_interior_point(rect.get_center()) != inside:
			return
		if text != "" and rect.has_point(point) and (best.is_empty() or rect.end.y > best["rect"].end.y):
			best["text"] = text
			best["rect"] = rect
	for group in ["ground_items", "hammers", "shovels", "axes", "saw_blades", "plank_piles", "bundle_piles", "baskets", "dough_boards", "tables", "toolboxes", "forges", "boulders", "rocky_mounds", "mine_entrances", "large_stones", "clay_deposits", "clay_pits", "fire_works"]:
		# (Pickups name themselves only as THE target: see Interaction.)
		if skip_pickups and group in ["ground_items", "hammers", "shovels", "axes", "saw_blades", "plank_piles", "bundle_piles", "baskets", "dough_boards"]:
			continue
		for node in SpatialIndex.near(tree, group, [point], REACH):
			if node.is_queued_for_deletion():
				continue
			var shown: String = name_of(node, tree)
			# a boulder with no pickaxe in the hands says what it needs
			if group == "boulders" and shown != "" and player != null and player.get("held_tool") != &"pickaxe":
				shown += "\n" + Boulder.NEEDS_PICKAXE
			consider.call(shown, rect_of(node))
	# A log lying where a tree was delimbed.
	for t in SpatialIndex.trees_and_logs_near(tree, [point], REACH):
		if t.is_delimbed() and t.logs_ready > 0 and t.log_node() != null:
			var trunk: Node2D = t.log_node()
			var top: Vector2 = trunk.global_position + Vector2.UP.rotated(trunk.global_rotation) * 14.0
			consider.call("Log", Rect2(trunk.global_position, Vector2.ZERO).expand(top).grow(6.0))
	# Underground: the cell under the point (rock, ore, solid rock) and the things standing on the floor (torches)
	if inside:
		var mine: MineInterior = MineInterior.at_point(point)
		if mine != null:
			var mc: Vector2i = mine.cell_of(point)
			# (the cell he faces says its text itself, above the darkness: mine_interior.gd _update_dig_cursor)
			if not (mine.show_dig_cursor and mc == mine.dig_cursor_cell):
				consider.call(mine.hover_text(mc, player), mine.hover_rect(mc))
		for torch in SpatialIndex.near(tree, "torches", [point], REACH):
			consider.call("Torch", torch.hover_rect())
	# The player: what he holds.
	if player != null:
		consider.call(held_name(player, tree), Rect2(player.global_position + Vector2(-8, -18), Vector2(16, 20)))
	# Water under the point (only when nothing else is): the stream and its pond are "Fresh water", the ocean "Sea water" (the boardwalk is neither). Never inside a building.
	if best.is_empty() and not inside and not load("res://scripts/building_interior.gd").is_interior_point(point):
		var WaterMap = load("res://scripts/water_map.gd")
		var wt: int = WaterMap.water_type(WaterMap.tile_of(point))
		if wt != 0:
			best["text"] = "Fresh water" if wt == 1 else "Sea water"
			best["rect"] = Rect2(point + Vector2(-8, -6), Vector2(16, 12))
	return best

# The text shown for THE target: its name, and where there is one to give a hint: a wheat sheaf with a seed bag in the hands can be
# threshed into it.
static func target_text(target: Node, tree: SceneTree, player: Node) -> String:
	var text: String = name_of(target, tree)
	if text != "" and target.is_in_group("ground_items") and target.kind == &"wheat_sheaf" and player != null and player.held_tool == &"seed_bag":
		text += "\nThresh into bag"
	if text != "" and target.is_in_group("ground_items") and target.kind == &"iron_ore":
		text += "\nNeeds smelting"
	return text

# Is an item lying in the mine lit (or the whole map shown), or within one cell (32 px) of the player? Anywhere else it is always "visible".
static func item_visible_in_mine(item: Node2D, player: Node) -> bool:
	var mine: MineInterior = MineInterior.at_point(item.global_position)
	if mine == null or mine.reveal_all:
		return true
	if float(mine.lit.get(mine.cell_of(item.global_position - Vector2(0.0, 2.0)), 0.0)) > 0.0:
		return true
	return player != null and player.global_position.distance_to(item.global_position) <= 32.0

func _process(_delta: float) -> void:
	var found: Dictionary = hovered(get_tree(), get_global_mouse_position(), player, true)
	# THE target (outlined by Interaction) is the only pickup that shows its name.
	var target: Node2D = get_parent().target_node() if get_parent().has_method("target_node") else null
	if target != null and is_instance_valid(target):
		var text: String = target_text(target, get_tree(), player)
		# an item lying in the dark names itself only when it is lit, or when he stands next to it (one cell): the darkness hides the rest
		if text != "" and target.is_in_group("ground_items") and not item_visible_in_mine(target, player):
			text = ""
		if text != "":
			found = {"text": text, "rect": GroundPlacement.pickup_rect(target)}
	_text = found.get("text", "")
	_rect = found.get("rect", Rect2())
	# The name is the UI's text, crisp, just under the thing (screen space, kept inside the window).
	if _text != "":
		Ui.world_text("hover_name", get_viewport(), Vector2(_rect.get_center().x, _rect.end.y + 1.0), _text, "small", null, Vector2(0.5, 0.0))
