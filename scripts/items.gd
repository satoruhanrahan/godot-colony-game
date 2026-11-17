extends RefCounted

# The items of the food chain (and the three new tools): one place that knows their names, pictures and
# what lies on the ground. Each is a normal one-held-item thing: the player holds it in `held_tool` (like the
# hammer or the basket), puts it down with Q, and it lies on the ground as a GroundItem. The seed bag also
# keeps its seed count (held_seeds in his hands, `seeds` on the ground).

const GroundItemScene = preload("res://scenes/GroundItem.tscn")

# kind -> [name, picture]
const KINDS: Dictionary = {
	&"seed_bag": ["Seed bag", "res://sprites/seed_bag.png"],
	&"wheat_sheaf": ["Wheat sheaf", "res://sprites/wheat_sheaf.png"],
	&"flour": ["Flour", "res://sprites/flour_bag.png"],
	&"flatbread": ["Flatbread", "res://sprites/flatbread.png"],
	&"flat_stone": ["Flat stone", "res://sprites/stone.png"],
	&"branch": ["Branch", "res://sprites/branch.png"],
	&"hoe": ["Hoe", "res://sprites/hoe.png"],
	&"sickle": ["Sickle", "res://sprites/sickle.png"],
	&"fire_starter": ["Fire starter", "res://sprites/fire_starter.png"],
	&"bucket": ["Bucket", "res://sprites/bucket.png"],
	&"dough": ["Dough", "res://sprites/dough.png"],
	&"dough_board": ["Dough board", "res://sprites/dough_board.png"],
	# Iron (the forge): the ingot is drawn in sprites/iron_ingot.png, or sprites/ingot.png when that is the name the art has; the pickaxe (quarries boulders) in
	# sprites/pickaxe.png. A missing picture is a small drawn placeholder (placeholder_for), never a crash.
	&"iron_ingot": ["Iron ingot", "res://sprites/iron_ingot.png"],
	&"pickaxe": ["Pickaxe", "res://sprites/pickaxe.png"],
	# A torch to place in the mine (E on a floor cell, or on a wall beside the floor: finished at once). The picture is res://sprites/torch_item.png when it exists, else a drawn stick and flame.
	&"torch": ["Torch", "res://sprites/torch_item.png"],
	# Iron ore, dug in the mine (res://sprites/iron_ore.png): smelted into an iron ingot at the Forge (forge.gd smelt).
	&"iron_ore": ["Iron ore", "res://sprites/iron_ore.png"],
	# Quarried stone: not a ground item but a heavy dragged thing (large_stone.gd); it is listed here for its name and picture (the build menu, the blueprint's needs).
	&"large_stone": ["Large stone", "res://sprites/large_stone.png"],
	# Clay (dug at a clay deposit with the shovel: res://sprites/clay.png). Charcoal (a charcoal burn's, hidden until star_mining: res://sprites/charcoal.png, a drawn placeholder while the
	# picture is missing) and the iron bloom (a bloomery's, hidden until star_mining: res://sprites/bloom.png, no carrying picture: it shows as the overlay in the hands).
	&"clay": ["Clay", "res://sprites/clay.png"],
	&"charcoal": ["Charcoal", "res://sprites/charcoal.png"],
	&"bloom": ["Iron bloom", "res://sprites/bloom.png"],
}
const DoughBoardScene = preload("res://scenes/DoughBoard.tscn")
const TOOLS: Array[StringName] = [&"hoe", &"sickle", &"fire_starter", &"pickaxe", &"torch"]
# Old ids an old save may carry -> the id they have now ("pick" became "pickaxe").
const LEGACY_IDS: Dictionary = {&"pick": &"pickaxe"}
# Other file names a picture may have (tried in this order after the one in KINDS).
const ALT_PATHS: Dictionary = {&"iron_ingot": ["res://sprites/ingot.png"]}

static var _textures: Dictionary = {}

# The id an item has now (an old save's "pick" is the "pickaxe"); every other id is itself.
static func canonical(kind: StringName) -> StringName:
	return LEGACY_IDS.get(kind, kind)

static func is_item(kind: StringName) -> bool:
	return KINDS.has(kind)

static func is_tool(kind: StringName) -> bool:
	return TOOLS.has(kind)

static func name_of(kind: StringName) -> String:
	return KINDS[kind][0] if KINDS.has(kind) else String(kind)

static func texture(kind: StringName) -> Texture2D:
	if not _textures.has(kind):
		var found: Texture2D = null
		var paths: Array = [KINDS[kind][1]]
		paths.append_array(ALT_PATHS.get(kind, []))
		for path in paths:
			if ResourceLoader.exists(path):
				found = load(path)
				break
		if found == null:
			found = StoneArt.texture(kind) if kind == &"large_stone" else placeholder_for(kind)
		_textures[kind] = found
	return _textures[kind]

# A small drawn stand-in for a picture that has not been made yet (32x32 canvas like the other items, art in the middle bottom).
static func placeholder_for(kind: StringName) -> Texture2D:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	if kind == &"pickaxe":
		var wood := Color("8a6a43")
		var iron := Color("9aa0a8")
		for i in 12:
			img.set_pixel(12 + i, 28 - i, wood)
			img.set_pixel(13 + i, 28 - i, wood)
		for i in 9:
			img.set_pixel(8 + i, 15 + (i / 3) , iron)
			img.set_pixel(9 + i, 14 + (i / 3), iron)
			img.set_pixel(16 + i, 13 - (i / 3), iron)
		img.set_pixel(16, 14, iron)
	elif kind == &"torch":
		var wood := Color("6f4a2b")
		var wood_dark := Color("4a3019")
		var flame := Color("f79617")
		var flame_light := Color("ffd34a")
		for y in range(15, 29):
			img.set_pixel(15, y, wood)
			img.set_pixel(16, y, wood_dark)
		for x in range(14, 18):
			img.set_pixel(x, 14, wood_dark)
		for p in [Vector2i(15, 13), Vector2i(16, 13), Vector2i(15, 12), Vector2i(16, 12), Vector2i(15, 11), Vector2i(14, 12), Vector2i(17, 12)]:
			img.set_pixelv(p, flame)
		img.set_pixelv(Vector2i(15, 12), flame_light)
		img.set_pixelv(Vector2i(16, 13), flame_light)
	elif kind == &"charcoal":
		var coal := Color("2f2a30")
		var coal_light := Color("4d4650")
		for yy in range(20, 29):
			for xx in range(9, 23):
				var edge: bool = (yy == 20 and (xx < 12 or xx > 19)) or (yy == 28 and (xx < 11 or xx > 20))
				if not edge:
					img.set_pixel(xx, yy, coal)
		for f in [Vector2i(11, 22), Vector2i(15, 24), Vector2i(19, 22), Vector2i(13, 26), Vector2i(18, 26)]:
			img.set_pixel(f.x, f.y, coal_light)
			img.set_pixel(f.x + 1, f.y, coal_light)
	elif kind == &"iron_ore":
		var rock := Color("6a5a52")
		var rust := Color("b9602f")
		var shine := Color("e3a15c")
		for yy in range(20, 29):
			for xx in range(9, 23):
				var edge: bool = (yy == 20 and (xx < 12 or xx > 19)) or (yy == 28 and (xx < 11 or xx > 20))
				if not edge:
					img.set_pixel(xx, yy, rock)
		for f in [Vector2i(12, 23), Vector2i(13, 23), Vector2i(17, 25), Vector2i(18, 25), Vector2i(15, 22), Vector2i(20, 26)]:
			img.set_pixel(f.x, f.y, rust)
			img.set_pixel(f.x + 1, f.y, shine)
	else:
		var body := Color("8d949c")
		var top := Color("c3c8ce")
		for x in range(11, 19):
			for y in range(25, 29):
				img.set_pixel(x, y, body)
			img.set_pixel(x, 25, top)
	return ImageTexture.create_from_image(img)

# The hover text of a thing lying on the ground (a tool that wears shows its condition: "Axe 63%").
static func hover_text(kind: StringName, amount: int, dur: int = -1) -> String:
	if kind == &"iron_ore":
		return "Iron ore (needs smelting)"
	if kind == &"bloom":
		return "Iron bloom, needs forging"
	if kind == &"seed_bag":
		var capacity: int = load("res://scripts/food_config.gd").cfg().seed_bag_capacity
		return "Seed bag %d/%d" % [amount, capacity] if amount > 0 else "Seed bag (empty)"
	if kind == &"bucket":
		var cap: int = load("res://scripts/food_config.gd").cfg().bucket_capacity
		var base: String = "Bucket %d/%d" % [amount, cap] if amount > 0 else "Bucket (empty)"
		return "%s %d%%" % [base, ToolWear.percent(kind, dur)] if ToolWear.tracks(kind) else base
	return ToolWear.label(kind, name_of(kind), dur)

# An item put on the ground at `spot` (under the y-sorted `parent`).
# `seeds` is the item's amount: the seeds of a seed bag, the scoops of water in a bucket. `dur` is the durability of a tool that wears (-1: new).
static func spawn(kind: StringName, parent: Node, spot: Vector2, seeds: int = 0, dur: int = -1) -> Node2D:
	if kind == &"dough_board":
		return spawn_board(parent, spot, {})
	if kind == &"large_stone":
		return LargeStone.spawn(parent, spot)
	var item: Node2D = GroundItemScene.instantiate()
	item.kind = kind
	item.durability = dur
	if kind == &"bucket":
		item.scoops = seeds
	else:
		item.seeds = seeds
	# (Items never pile on one spot: the wanted spot moves to the nearest free ground, see GroundPlacement.)
	item.position = load("res://scripts/ground_placement.gd").clear_spot(parent, spot)
	parent.add_child(item)
	return item

# An item put on the nearest free ground to `near`.
static func put(tree: SceneTree, parent: Node, kind: StringName, near: Vector2, map_rect: Rect2, seeds: int = 0) -> Node2D:
	var PlankPiles = load("res://scripts/plank_piles.gd")
	return spawn(kind, parent, PlankPiles.free_spot(tree, near, map_rect, near), seeds)

# A dough board (an item that keeps its state: flour, water, dough) made but not yet put anywhere.
static func make_board(state: Dictionary) -> Node2D:
	var board: Node2D = DoughBoardScene.instantiate()
	board.init_state = state
	return board

static func spawn_board(parent: Node, spot: Vector2, state: Dictionary) -> Node2D:
	var board: Node2D = make_board(state)
	board.position = load("res://scripts/ground_placement.gd").clear_spot(parent, spot, Vector2(16, 12))
	parent.add_child(board)
	return board
