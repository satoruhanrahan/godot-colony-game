class_name MineInterior
extends Node2D

# THE UNDERGROUND MAP. It lives in the SAME world scene far off the island (at ORIGIN, a band of its own below the rows of building interiors), exactly like a building's room, so the
# clock, the needs, the colonists outside and the sounds all keep running while the player is down here. The MineEntrance is its host: `inside_building` of the player is the entrance, and
# everything the player, the camera, the hover and the build mode ask of a room is answered here (the same names as BuildingInterior: camera_position, clamp_walk, in_exit, door_world,
# floor_rect_world ...), so nothing outdoors is duplicated.
#
# THE MAP is DATA (MineGen.build_mine: cols x rows cells: ROCK, FLOOR, ORE, BEDROCK and the ore left in each cell). Dug cells are the only thing that changes: `cells`/`ore` here, the `dug`
# set (what a save keeps) and `supported` (a hook for the props of a later part: unused). Colonists will use the same grid: walkable(cell), nav() (an AStarGrid2D of the floor cells).
#
# WHAT IS SEEN: undiscovered rock is not drawn at all (pure black); a cell is discovered when it is floor or touches a floor cell (8 neighbours), so you see the walls of the tunnel and
# the ore that lies in them (an ore cell shows its own tile the moment it is discovered: that is, only next to a dug cell). F4 (debug builds) reveals the whole map.
#
# LIGHT: the mine is PITCH BLACK except where one of three things lights it (nothing follows the player, nothing glows from him):
#   (a) DAYLIGHT from the entrance: the walking distance (over floor cells only: it follows the tunnels, never the rock) from the doorway, in light_steps (6) flat bands over daylight_depth
#       (8) cells, pure black at the end, scaled by the day (dark at night). Worked out again only when a cell is dug.
#   (b) TORCHES: a placed torch lights light_radius_cells (5) round it for good, by the same walking distance and the same steps; a torch in the player's HANDS lights held_torch_radius (3)
#       round him, and moves with him.
#   (c) MEMORY: a cell that was lit at some time stays on the map at memory_brightness (0.15) when it is out of the light; a cell never lit is black and hides whoever stands in it.
# It is drawn by ONE canvas_item shader on a rectangle over the map: it reads a small mask texture (one pixel to a cell: red = how lit, green = ever seen) that is updated only when a cell is
# dug, a torch is placed, taken or carried to another cell, or the daylight steps (an eighth). The shader paints over the characters and the items, so what stands in the dark is dimmed (or
# hidden); the player is drawn above it, tinted by the light he stands in, so he can always be found. Flat colours, hard steps: it keeps the pixel look and works in the Compatibility renderer.
#
# DIG MARKS AND COLONISTS AT WORK (the Dig designation and the Miner role): `marks` are the cells the player marked to be dug (they belong to the mine, like the farm zones belong to the
# field: saved, shared by every colonist), `claims` the mark each colonist is digging now (one digger to a cell) and `stands` the floor cell he stands on for it. A mark can be dug when it
# touches a floor cell reachable from the doorway (entrance_dist); the deeper ones wait until the cells in front are dug. Nothing here needs light: lit, remembered or never seen cells are
# marked and dug the same. A colonist's strike (colonist_strike) takes strike_seconds off the cell's `partial` (the same dig_time as the player's) and colonist_finish makes it floor.
#
# DIGGING: with the pickaxe in hand, E (held) at the rock cell in front of the player (or the one under the cursor, next to him) digs it: dig_time seconds, one pickaxe wear tick a second,
# the mining animation; the cell becomes floor. A rock cell gives nothing (70 %) or one flat stone (30 %); an ore cell gives its ore as iron ore items lying on the dug cell.

const ORIGIN: Vector2 = Vector2(2400.0, 1400.0)
const CELL: int = 32
const NO_CELL: Vector2i = Vector2i(-9999, -9999)
const ROCK: int = MineGen.ROCK
const FLOOR: int = MineGen.FLOOR
const ORE: int = MineGen.ORE
const BEDROCK: int = MineGen.BEDROCK
const MAX_LIGHTS: int = 24
const WorkFx = preload("res://scripts/work_fx.gd")
const TILE_PATHS: Dictionary = {
	ROCK: "res://sprites/mine_rock_tile.png", FLOOR: "res://sprites/mine_floor.png", ORE: "res://sprites/mine_ore_tile.png", BEDROCK: "res://sprites/mine_bedrock.png",
}
const LIGHT_SHADER: String = """
shader_type canvas_item;
uniform sampler2D mask : filter_nearest;
uniform vec2 map_size = vec2(48.0, 32.0);
uniform float cell = 32.0;
uniform float memory = 0.15;
uniform float reveal = 0.0;
varying vec2 lpos;
void vertex() { lpos = VERTEX; }
void fragment() {
	vec2 m = texture(mask, lpos / (map_size * cell)).rg;
	float b = max(m.r, memory * m.g);
	b = max(b, reveal);
	COLOR = vec4(0.0, 0.0, 0.0, 1.0 - b);
}
"""
const NEIGHBOURS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]

@export var dig_time: float = 6.0
# The daylight from the entrance reaches this many cells in (walking distance, in light_steps bands); a torch in the hands lights this many cells round the player.
@export var daylight_depth: float = 8.0
@export var held_torch_radius: float = 3.0
# How bright a cell that was lit once is when it is out of the light now: 0.15 = 15 %. 0 = a fully dark map (only what the light reaches shows at all).
@export_range(0.0, 1.0) var memory_brightness: float = 0.15
# DIGGING NEVER DEPENDS ON LIGHT: the cell he faces (or the one beside him under the cursor) is dug with the pickaxe whether it is lit, remembered or never seen. In the dark he cannot see what he
# does, so the cell he faces gets a thin OUTLINE, its hover text ("Rock", "Needs a pickaxe", "Solid rock") and its progress bar, all drawn above the darkness (a UI marker, not a light; only that
# one cell). show_dig_cursor switches the outline and the text off. dug_cells_remembered: a cell he digs, and the cell he stands on, are remembered (drawn at memory_brightness) because he made /
# walked it, so the way back along his own tunnel can be found; cells never lit and never dug stay black.
@export var show_dig_cursor: bool = true
@export var dug_cells_remembered: bool = true
@export var light_steps: int = 6
@export_range(0.0, 1.0) var rock_stone_chance: float = 0.3
@export var press_grace_seconds: float = 0.8
@export var bar_keep_seconds: float = 10.0
@export var strike_seconds: float = 1.0

var kind: String = "mine"
# The progress of cells he stopped digging half way: cell -> seconds still to dig. The bar of the last one stays on screen for bar_keep_seconds (bar_cell / bar_left), fading at the end.
var partial: Dictionary = {}
# How many presses reached press_dig with a pickaxe in hand, refused ones too (a test hook for the hold-to-repeat check).
var press_calls: int = 0
var bar_cell: Vector2i = Vector2i(-9999, -9999)
# The cell E would dig now (the cell under the cursor beside him, else the one in front): the outline, the text and the progress bar of the dark are drawn for this one only.
var dig_cursor_cell: Vector2i = Vector2i(-9999, -9999)
var bar_left: float = 0.0
var building = null
# The colonists shown in the room: none for now (they do not go down in this part), but the room answers the questions a colonist's code asks of a room.
var shown: Array = []
var layout: Dictionary = {}
var cols: int = 48
var rows: int = 32
var cells: PackedByteArray = PackedByteArray()
var ore: PackedByteArray = PackedByteArray()
var seed_value: int = 11
var interior_size: Vector2 = Vector2(48 * 32, 32 * 32)
var camera_centre: Vector2 = Vector2(24 * 32, 16 * 32)
var player_inside: bool = false
var reveal_all: bool = false
# What a save keeps: the cells that were dug. `supported`: a hook for the props of a later part (unused). `seen`: the discovered cells.
var dug: Dictionary = {}
var supported: Dictionary = {}
var seen: Dictionary = {}
# Every iron ore the mines have given up in all (the bug-bash balances the ore of the world against it and what the bloomeries took).
static var ore_made_total: int = 0

# The dig in progress: {"who", "cell", "left", "strike_left", "grace", "speed"}.
var job: Dictionary = {}
var dug_total: int = 0
var facing: Vector2i = Vector2i(0, -1)
var light_method: String = "canvas_item shader on a rectangle over the map, reading a one-pixel-a-cell mask of walking-distance bands (light_steps), no gradient, no PointLight2D"

var _last_ok: Vector2 = Vector2.ZERO
var _last_pos: Vector2 = Vector2.INF
var _textures: Dictionary = {}
var _overlay: ColorRect = null
var _mat: ShaderMaterial = null
var _bar: Node2D = null
var _nav: AStarGrid2D = null
# Goes up when the floor changes (a cell dug, a save loaded): walkers plan again, and the ways that were not there are asked for anew.
var nav_version: int = 0
var _no_way: Dictionary = {}   # [from cell, to cell] -> the nav_version it was found missing at
var searches: int = 0
var _drip_left: float = 3.0
# The light now: cell -> how lit (0 .. 1), after the daylight, the torches and the one in the hands (and the walls that touch lit floor).
var lit: Dictionary = {}
# How many times the mask was rebuilt (a self-check reads it: standing still in the dark costs nothing) and how long the last rebuild took, in milliseconds.
var light_updates: int = 0
var last_rebuild_ms: float = 0.0
var _day_levels: Dictionary = {}
var _torch_levels: Dictionary = {}
var _held_levels: Dictionary = {}
var _torch_sig: String = "?"
var _held_sig: String = "?"
var _day_step: float = -1.0
var _geo_dirty: bool = true
var _mask_img: Image = null
var _mask_tex: ImageTexture = null
var _lit_before: Array = []
var _player_z_before: int = 0
var _player_tint: float = -1.0

# The dig marks (cell -> true), the claim of each (cell -> colonist), the floor cell each digger stands on (cell -> colonist), the bars kept for a while after a colonist leaves a half dug
# cell (cell -> seconds left), the cells the drag in progress would mark (outlined by the designation mode), and the layout generation (bumped by every dug cell: caches key on it).
var marks: Dictionary = {}
var claims: Dictionary = {}
var stands: Dictionary = {}
var kept: Dictionary = {}
var preview_cells: Array = []
var layout_gen: int = 0
var marked_total: int = 0
var _entr: Dictionary = {}
var _entr_gen: int = -1
const DIRS4: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

# The rooms of this kind in the world (one).
static var instance: MineInterior = null

# The mine that holds this world point, or null.
static func at_point(p: Vector2) -> MineInterior:
	if instance != null and is_instance_valid(instance) and instance.rect_world().has_point(p):
		return instance
	return null

static func create_for(host, parent: Node) -> MineInterior:
	var room := MineInterior.new()
	room.building = host
	room.name = "Mine"
	room.seed_value = int(host.mine_seed)
	room.dig_time = float(host.dig_time)
	room.setup(room.seed_value, {"cols": int(host.mine_cols), "rows": int(host.mine_rows)})
	room.position = ORIGIN
	parent.add_child(room)
	return room

# Makes the map from the seed (the data of MineGen.build_mine) and the grid; a later generator can hand its own layout to set_layout().
func setup(seed_in: int, params: Dictionary = {}) -> void:
	set_layout(MineGen.build_mine(seed_in, params))

func set_layout(data: Dictionary) -> void:
	layout = data
	cols = int(data["cols"])
	rows = int(data["rows"])
	cells = (data["cells"] as PackedByteArray).duplicate()
	ore = (data["ore"] as PackedByteArray).duplicate()
	interior_size = Vector2(cols * CELL, rows * CELL)
	camera_centre = interior_size * 0.5
	dug.clear()
	supported.clear()
	seen.clear()
	marks.clear()
	claims.clear()
	stands.clear()
	kept.clear()
	partial.clear()
	layout_gen += 1
	_seen_dirty = true
	_geo_dirty = true
	_full_green = true
	if _mat != null:
		_make_mask()
	_build_nav()
	_last_ok = door_world()

func _ready() -> void:
	instance = self
	add_to_group("mine_interiors")
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	z_index = DrawLayers.GROUND_DECOR
	var backdrop := ColorRect.new()
	backdrop.color = Color(0, 0, 0)
	backdrop.position = Vector2(-600, -450)
	backdrop.size = interior_size + Vector2(1200, 900)
	backdrop.z_index = DrawLayers.GROUND - DrawLayers.GROUND_DECOR - 1
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var shader := Shader.new()
	shader.code = LIGHT_SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = shader
	_overlay = ColorRect.new()
	_overlay.name = "Darkness"
	_overlay.position = Vector2.ZERO
	_overlay.size = interior_size
	_overlay.color = Color(1, 1, 1, 1)
	_overlay.material = _mat
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.z_as_relative = false
	_overlay.z_index = DrawLayers.OVERHEAD
	add_child(_overlay)
	_make_mask()
	_bar = DigBar.new()
	_bar.room = self
	_bar.z_as_relative = false
	_bar.z_index = DrawLayers.LABELS - 1
	add_child(_bar)
	var mark_layer := MarkLayer.new()
	mark_layer.name = "Marks"
	mark_layer.room = self
	mark_layer.z_as_relative = false
	mark_layer.z_index = DrawLayers.LABELS - 1
	add_child(mark_layer)
	_update_lights()
	queue_redraw()

func _exit_tree() -> void:
	if instance == self:
		instance = null

# The thin progress bar over the cell being dug.
class DigBar extends Node2D:
	var room: MineInterior = null
	func _process(_delta: float) -> void:
		queue_redraw()
	func _draw() -> void:
		if room == null:
			return
		# the thin outline of the cell he faces: a UI marker above the darkness (not a light), for that one cell only
		if room.show_dig_cursor and room.player_inside and room.dig_cursor_cell != MineInterior.NO_CELL:
			draw_rect(room.cell_rect_local(room.dig_cursor_cell).grow(-0.5), Color(1.0, 0.92, 0.6, 0.85), false, 1.0)
		# the bars of the colonists at work, and of the cells they left half dug (kept a few seconds)
		for wc in room.claims.keys():
			if room.partial.has(wc) and room.kept.get(wc) == null:
				draw_cell_bar(room.cell_rect_local(wc), clampf(1.0 - float(room.partial[wc]) / maxf(0.01, room.dig_time), 0.0, 1.0), 1.0, true)
		for kc in room.kept.keys():
			if room.partial.has(kc) and not room.claims.has(kc):
				draw_cell_bar(room.cell_rect_local(kc), clampf(1.0 - float(room.partial[kc]) / maxf(0.01, room.dig_time), 0.0, 1.0), clampf(float(room.kept[kc]) / 2.0, 0.0, 1.0), false)
		# the cell being dug, or (for bar_keep_seconds) the one he stopped on: the bar stays there, paler, and fades in its last two seconds
		var cell: Vector2i = MineInterior.NO_CELL
		var share: float = 0.0
		var alpha: float = 1.0
		if not room.job.is_empty():
			cell = room.job["cell"]
			share = room.progress()
		elif room.bar_left > 0.0 and room.partial.has(room.bar_cell) and (room.is_seen(room.bar_cell) or room.bar_cell == room.dig_cursor_cell):
			cell = room.bar_cell
			share = clampf(1.0 - float(room.partial[cell]) / maxf(0.01, room.dig_time), 0.0, 1.0)
			alpha = clampf(room.bar_left / 2.0, 0.0, 1.0)
		if cell == MineInterior.NO_CELL:
			return
		draw_cell_bar(room.cell_rect_local(cell), share, alpha, not room.job.is_empty())

	func draw_cell_bar(rect: Rect2, share: float, alpha: float, active: bool) -> void:
		draw_bar(self, Rect2(rect.position + Vector2(3.0, rect.size.y - 7.0), Vector2(rect.size.x - 6.0, 3.0)), share, alpha, active)

	# The digging bar's look (also the mine entrance's, mine_site.gd DigProgress).
	static func draw_bar(canvas: CanvasItem, bar: Rect2, share: float, alpha: float, active: bool) -> void:
		canvas.draw_rect(bar.grow(1.0), Color(0, 0, 0, 0.8 * alpha))
		var fill: Color = Color(0.95, 0.8, 0.35) if active else Color(0.7, 0.62, 0.42)
		fill.a = alpha
		canvas.draw_rect(Rect2(bar.position, Vector2(bar.size.x * share, bar.size.y)), fill)

# The dig marks (only to the player, only while he is down here): a faint outline and a small pixel pickaxe on each marked cell, paler on the ones that wait for the way to open. They are drawn
# ONCE and again only when something that shows in them changed (the marks, the claims, the floor, the drag in progress, the player coming or going): a drawing of dozens of cells every frame
# would cost more than the miners themselves.
class MarkLayer extends Node2D:
	var room: MineInterior = null
	var _sig: Array = []
	func _process(_delta: float) -> void:
		if room == null:
			return
		var sig: Array = [room.marks.size(), room.claims.size(), room.layout_gen, room.player_inside, room.preview_cells.size(), room.preview_cells.hash() if not room.preview_cells.is_empty() else 0]
		if sig != _sig:
			_sig = sig
			queue_redraw()
	func _draw() -> void:
		if room != null and room.player_inside:
			room.draw_marks_on(self)

# --- Cells ------------------------------------------------------------------------------------------------------------------------

func cell_of(world: Vector2) -> Vector2i:
	var local: Vector2 = world - global_position
	return Vector2i(floori(local.x / float(CELL)), floori(local.y / float(CELL)))

func cell_rect_local(c: Vector2i) -> Rect2:
	return Rect2(Vector2(c) * float(CELL), Vector2(CELL, CELL))

func cell_rect_world(c: Vector2i) -> Rect2:
	return Rect2(global_position + Vector2(c) * float(CELL), Vector2(CELL, CELL))

func cell_centre(c: Vector2i) -> Vector2:
	return global_position + (Vector2(c) + Vector2(0.5, 0.5)) * float(CELL)

func in_map(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < cols and c.y < rows

func kind_at(c: Vector2i) -> int:
	return int(cells[c.y * cols + c.x]) if in_map(c) else BEDROCK

func ore_at(c: Vector2i) -> int:
	return int(ore[c.y * cols + c.x]) if in_map(c) else 0

func walkable(c: Vector2i) -> bool:
	return kind_at(c) == FLOOR

func is_floor_at(world: Vector2) -> bool:
	return walkable(cell_of(world))

func ore_total() -> int:
	var n: int = 0
	for v in ore:
		n += int(v)
	return n

# The floor cells (for the colonists later and for the self-check).
func floor_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in rows:
		for x in cols:
			if cells[y * cols + x] == FLOOR:
				out.append(Vector2i(x, y))
	return out

# Every cell that can be walked to from the corridor's outer cell over floor cells (4-connected).
func reachable_floor() -> Dictionary:
	var start: Vector2i = layout["door_cell"]
	var seen_cells: Dictionary = {start: true}
	var queue: Array[Vector2i] = [start]
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if not seen_cells.has(n) and walkable(n):
				seen_cells[n] = true
				queue.append(n)
	return seen_cells

func _build_nav() -> void:
	nav_version += 1
	_nav = AStarGrid2D.new()
	_nav.region = Rect2i(0, 0, cols, rows)
	_nav.cell_size = Vector2.ONE
	_nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	_nav.update()
	for y in rows:
		for x in cols:
			_nav.set_point_solid(Vector2i(x, y), cells[y * cols + x] != FLOOR)

# The grid colonists will path on (floor cells only; kept in step with the digging).
func nav() -> AStarGrid2D:
	return _nav

# A path of cell centres (world) from one world point to another over the floor, [] when there is none.
func path_world(from: Vector2, to: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var a: Vector2i = cell_of(from)
	var b: Vector2i = cell_of(to)
	if _nav == null or not walkable(a) or not walkable(b):
		return out
	if not NavGrid.old_path and int(_no_way.get([a, b], -1)) == nav_version:
		return out
	searches += 1
	for c in _nav.get_id_path(a, b):
		out.append(cell_centre(c))
	if out.is_empty():
		_no_way[[a, b]] = nav_version
	return out

var _seen_dirty: bool = false  # (kept for older callers: the mask is rebuilt when it is set)

func is_seen(c: Vector2i) -> bool:
	return reveal_all or seen.has(c)

# Does the ore of this cell show? Only next to a dug (floor) cell.
func ore_visible(c: Vector2i) -> bool:
	if kind_at(c) != ORE:
		return false
	if reveal_all:
		return true
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if (dx != 0 or dy != 0) and walkable(c + Vector2i(dx, dy)):
				return true
	return false

func set_reveal(on: bool) -> void:
	reveal_all = on
	_mask_dirty = true
	queue_redraw()

func _unhandled_input(event: InputEvent) -> void:
	# F4 (debug builds): show the whole map
	if OS.is_debug_build() and player_inside and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F4:
		set_reveal(not reveal_all)
		print("Mine (F4): the whole map is %s" % ("shown" if reveal_all else "hidden again"))

# --- Drawing ----------------------------------------------------------------------------------------------------------------------

func tile_texture(k: int) -> Texture2D:
	if not _textures.has(k):
		var path: String = TILE_PATHS[k]
		_textures[k] = _whole_cell(load(path)) if ResourceLoader.exists(path) else _placeholder_tile(k)
	return _textures[k]

# A tile picture that is half a cell (the 16 x 16 rock tile) is laid four times in a 2 x 2 square to make the cell's 32 x 32 picture: copied, never scaled.
static func _whole_cell(tex: Texture2D) -> Texture2D:
	if tex.get_width() == CELL and tex.get_height() == CELL:
		return tex
	var src: Image = tex.get_image()
	var img := Image.create(CELL, CELL, false, Image.FORMAT_RGBA8)
	var w: int = src.get_width()
	var h: int = src.get_height()
	for y in range(0, CELL, h):
		for x in range(0, CELL, w):
			img.blit_rect(src, Rect2i(0, 0, w, h), Vector2i(x, y))
	return ImageTexture.create_from_image(img)

# A drawn stand-in for a tile that has not been made (32 x 32, flat colours with a few darker and lighter pixel clusters, the same every time).
static func _placeholder_tile(k: int) -> Texture2D:
	var base: Color = Color("5b5662")
	var dark: Color = Color("423e49")
	var light: Color = Color("73707d")
	match k:
		FLOOR:
			base = Color("38333d")
			dark = Color("2d292f")
			light = Color("443f49")
		BEDROCK:
			base = Color("2a272e")
			dark = Color("1d1b21")
			light = Color("35323a")
		ORE:
			dark = Color("423e49")
			light = Color("b9602f")
	var img := Image.create(CELL, CELL, false, Image.FORMAT_RGBA8)
	img.fill(base)
	var h: int = 7919 + k * 131
	for i in 14:
		h = (h * 1103515245 + 12345) & 0x7fffffff
		var x: int = h % 28
		var y: int = (h / 31) % 28
		var w: int = 2 + (h / 7) % 3
		var col: Color = dark if i % 3 != 0 else light
		for yy in 2:
			for xx in w:
				img.set_pixel(x + xx, y + yy, col)
	if k == ORE:
		var flecks: Array = [Vector2i(7, 8), Vector2i(8, 8), Vector2i(8, 9), Vector2i(18, 12), Vector2i(19, 12), Vector2i(19, 13), Vector2i(20, 13), Vector2i(11, 21), Vector2i(12, 21), Vector2i(12, 22), Vector2i(23, 22), Vector2i(24, 22)]
		for f in flecks:
			img.set_pixel(f.x, f.y, Color("c9743a"))
			img.set_pixel(f.x + 1, f.y, Color("e3a15c"))
	if k == BEDROCK:
		for i in CELL:
			img.set_pixel(i, 0, dark)
			img.set_pixel(0, i, dark)
	return ImageTexture.create_from_image(img)

func _draw() -> void:
	var keys: Array = seen.keys() if not reveal_all else _all_cells()
	for c in keys:
		draw_texture(tile_texture(drawn_kind(c)), cell_rect_local(c).position)

# Which tile a cell is drawn with: an ore cell shows its ore tile only once a dug (walkable) cell touches it (or everything is revealed); until then it looks like any rock.
func drawn_kind(c: Vector2i) -> int:
	var k: int = kind_at(c)
	if k == ORE and not ore_visible(c):
		return ROCK
	return k

func _all_cells() -> Array:
	var out: Array = []
	for y in rows:
		for x in cols:
			out.append(Vector2i(x, y))
	return out

# --- The player in the map --------------------------------------------------------------------------------------------------------

func rect_world() -> Rect2:
	return Rect2(global_position, interior_size)

func floor_rect_world() -> Rect2:
	return rect_world()

func camera_position() -> Vector2:
	return global_position + camera_centre

# Where he appears when he comes down: in the corridor, inside the doorway.
func door_world() -> Vector2:
	var dc: Vector2i = layout["door_cell"]
	return cell_centre(dc + Vector2i(0, -1)) + Vector2(0.0, 6.0)

# Walking down to the bottom of the corridor leaves the mine.
func in_exit(world: Vector2) -> bool:
	var dc: Vector2i = layout["door_cell"]
	var local: Vector2 = world - global_position
	return int(floorf(local.x / float(CELL))) == dc.x and local.y >= float(dc.y + 1) * float(CELL) - 10.0

func exit_point_world() -> Vector2:
	var dc: Vector2i = layout["door_cell"]
	return cell_centre(dc) + Vector2(0.0, 10.0)

func door_clear_rect_world() -> Rect2:
	var dc: Vector2i = layout["door_cell"]
	return Rect2(cell_rect_world(dc + Vector2i(-1, -3)).position, Vector2(CELL * 3, CELL * 4))

# His feet can stand here: the four corners of a small box round them are all on floor cells.
func _foot_ok(p: Vector2) -> bool:
	for o in [Vector2(-5.0, 0.0), Vector2(5.0, 0.0), Vector2(-5.0, -5.0), Vector2(5.0, -5.0)]:
		if not walkable(cell_of(p + o - Vector2(0.0, 0.01))):
			return false
	return true

# A feet position kept on the floor: rock stops him (he slides along a wall; he can never be inside rock).
func clamp_walk(world: Vector2) -> Vector2:
	if _foot_ok(world):
		_last_ok = world
		return world
	var try_x := Vector2(world.x, _last_ok.y)
	if _foot_ok(try_x):
		_last_ok = try_x
		return try_x
	var try_y := Vector2(_last_ok.x, world.y)
	if _foot_ok(try_y):
		_last_ok = try_y
		return try_y
	return _last_ok

func show_colonist(_c) -> void:
	pass

# A colonist who is really standing in the mine (his position is in it) for his work: dimmed or hidden by the darkness like anything else, and shown while the player is down here.
func is_worker_here(c) -> bool:
	return is_instance_valid(c) and not c.dead and c.state == c.State.ORDERED and rect_world().has_point(c.position)

func player_entered() -> void:
	player_inside = true
	for c in get_tree().get_nodes_in_group("colonists"):
		if is_worker_here(c) and not shown.has(c):
			shown.append(c)
			c.in_room = true
			c.set_body_visible(&"*", true)
	var p: Node = get_tree().get_first_node_in_group("player")
	if p != null:
		_player_z_before = p.z_index
		p.z_index = DrawLayers.OVERHEAD + 1
	_player_tint = -1.0
	_mask_dirty = true
	_watch()
	_last_ok = door_world()
	_last_pos = Vector2.INF
	_drip_left = 2.0
	queue_redraw()

func _watch() -> void:
	var g: Node = get_tree().get_first_node_in_group("mine_guard")
	if g != null:
		g.watch()

func player_left() -> void:
	_watch()
	player_inside = false
	for c in shown:
		if is_instance_valid(c):
			c.hide_in_place()
	shown.clear()
	var p: Node = get_tree().get_first_node_in_group("player")
	if p != null:
		p.z_index = _player_z_before
		p.modulate = Color(1, 1, 1, 1)
	_player_tint = -1.0
	_held_sig = "?"
	job = {}

# --- Digging ----------------------------------------------------------------------------------------------------------------------

func is_diggable_kind(c: Vector2i) -> bool:
	var k: int = kind_at(c)
	return k == ROCK or k == ORE

# The cell the player would dig: the one under the cursor when it is rock (or bedrock) and next to him, else the one in front of him; lit, remembered or never seen makes no difference. NO_CELL when there is none.
func dig_target(who: Node2D, mouse) -> Vector2i:
	var feet: Vector2 = who.global_position - Vector2(0.0, 0.5)
	var mine_cell: Vector2i = cell_of(feet)
	if mouse is Vector2:
		var mc: Vector2i = cell_of(mouse)
		if (is_diggable_kind(mc) or kind_at(mc) == BEDROCK) and _reaches(feet, mc) and (absi(mc.x - mine_cell.x) + absi(mc.y - mine_cell.y)) == 1:
			return mc
	var front: Vector2i = mine_cell + facing
	if (is_diggable_kind(front) or kind_at(front) == BEDROCK) and _reaches(feet, front):
		return front
	return NO_CELL

# Is this cell within reach of his feet (a short step to its edge)?
func _reaches(feet: Vector2, c: Vector2i) -> bool:
	return cell_rect_world(c).grow(20.0).has_point(feet)

# The hover line over a cell: what it is and what is needed.
func hover_text(c: Vector2i, who: Node) -> String:
	if not in_map(c):
		return ""
	var known: bool = is_seen(c)
	# (a cell he has never seen says something only when it is the one he faces: the dark hides the rest)
	if not known and not (show_dig_cursor and c == dig_cursor_cell):
		return ""
	match kind_at(c):
		BEDROCK:
			return "Solid rock"
		ROCK, ORE:
			if who != null and who.get("held_tool") != &"pickaxe":
				return "Needs a pickaxe"
			return "Iron ore" if known and ore_visible(c) else "Rock"
	return ""

func hover_rect(c: Vector2i) -> Rect2:
	return cell_rect_world(c)

func progress() -> float:
	if job.is_empty():
		return 0.0
	return clampf(1.0 - float(job["left"]) / maxf(0.01, dig_time), 0.0, 1.0)

func is_busy() -> bool:
	return not job.is_empty()

# One press of E (held, so it comes again and again) with the pickaxe in the hands at a rock cell. "" or why not.
func press_dig(who: Node, c: Vector2i) -> String:
	if not in_map(c):
		return ""
	var k: int = kind_at(c)
	if k == BEDROCK:
		return "Solid rock"
	if k != ROCK and k != ORE:
		return ""
	if who.held_tool != &"pickaxe":
		return "Needs a pickaxe"
	press_calls += 1
	# (a cell a colonist is digging is the player's when he presses it: the colonist's claim goes, the progress made is kept in `partial`)
	if claims.has(c) and claims[c] != who:
		release_claim(c)
	# (the cell he is in the middle of is always finished, even if the pickaxe is at 0 by now: a worn-out pickaxe only refuses the NEXT cell)
	var in_progress: bool = not job.is_empty() and job["cell"] == c and job["who"] == who
	var block: String = "" if in_progress else who.worn_out_block(&"pickaxe")
	if block != "":
		return block
	if job.is_empty() or job["cell"] != c or job["who"] != who:
		# (a half-dug cell he left is parked with its progress; coming back to a cell resumes from what was done)
		_park()
		job = {"who": who, "cell": c, "left": float(partial.get(c, dig_time)), "strike_left": strike_seconds, "grace": press_grace_seconds, "speed": 1.0}
		partial.erase(c)
		if bar_cell == c:
			bar_left = 0.0
	job["grace"] = press_grace_seconds
	job["speed"] = maxf(0.1, who.rest.efficiency())
	who._note_work(&"mining", self)
	who._play_action(&"mining", cell_centre(c))
	return ""

func _process(delta: float) -> void:
	if player_inside:
		_track_facing()
		_update_dig_cursor()
		_update_lights()
		_drip(delta)
	bar_left = maxf(0.0, bar_left - delta)
	if not kept.is_empty():
		for kc in kept.keys():
			kept[kc] = float(kept[kc]) - delta
			if float(kept[kc]) <= 0.0:
				kept.erase(kc)
	if job.is_empty():
		return
	var who = job.get("who")
	if who == null or not is_instance_valid(who) or who.held_tool != &"pickaxe" or not player_inside:
		# (he put the pickaxe down, changed tool or went up: the progress of the cell is kept)
		_park()
		return
	job["grace"] = float(job["grace"]) - delta
	if float(job["grace"]) <= 0.0:
		# (the presses stopped: the progress of the cell is kept, its bar stays for bar_keep_seconds)
		_park()
		return
	var step: float = delta * float(job["speed"])
	job["left"] = float(job["left"]) - step
	job["strike_left"] = float(job["strike_left"]) - step
	if float(job["strike_left"]) <= 0.0:
		job["strike_left"] = float(job["strike_left"]) + strike_seconds
		# a spark and the dull knock of each blow (the wear is not taken per blow: see _finish)
		var at: Vector2 = cell_centre(job["cell"])
		WorkFx.spark(get_tree(), at + Vector2(0.0, 4.0))
		AudioManager.play("pick_stone", at, 1.0, -3.0)
	if float(job["left"]) <= 0.0:
		_finish(who)

# The cell he faces (for the outline, the text and the bar), and the cell he stands on becomes known. The text is drawn by the UI (above the darkness) for this one cell.
func _update_dig_cursor() -> void:
	var player: Node = get_tree().get_first_node_in_group("player")
	if player == null:
		dig_cursor_cell = NO_CELL
		return
	if dug_cells_remembered:
		var here: Vector2i = cell_of(player.global_position - Vector2(0.0, 0.5))
		if walkable(here) and not seen.has(here):
			_remember(here)
	dig_cursor_cell = dig_target(player, get_global_mouse_position())
	if show_dig_cursor and dig_cursor_cell != NO_CELL:
		var text: String = hover_text(dig_cursor_cell, player)
		if text != "":
			Ui.world_text("dig_cursor", get_viewport(), cell_centre(dig_cursor_cell) + Vector2(0.0, -18.0), text, "small", Color(1.0, 0.92, 0.65))

# A cell becomes remembered (drawn at memory_brightness) without being lit: one the player dug or stands on.
func _remember(c: Vector2i) -> void:
	seen[c] = true
	if _mask_img != null and in_map(c):
		_mask_img.set_pixel(c.x, c.y, Color(float(lit.get(c, 0.0)), 1.0, 0, 1))
		_mask_tex.update(_mask_img)
	queue_redraw()

# The cell in hand stops being dug (he stopped, changed tool or left): its progress is kept per cell and its bar stays on it for bar_keep_seconds.
func _park() -> void:
	if job.is_empty():
		return
	var c: Vector2i = job["cell"]
	if float(job["left"]) < dig_time - 0.05:
		partial[c] = float(job["left"])
		bar_cell = c
		bar_left = bar_keep_seconds
	job = {}

func strikes_per_cell() -> int:
	return maxi(1, roundi(dig_time / maxf(0.1, strike_seconds)))

# The cell is dug through: it always gets finished (a pickaxe that wears out meanwhile is only refused for the NEXT cell). The wear is taken here, per dug cell (mine_dig_wear),
# the cell becomes floor and gives what it holds.
func _finish(who) -> void:
	var c: Vector2i = job["cell"]
	job = {}
	partial.erase(c)
	if bar_cell == c:
		bar_left = 0.0
	if who != null and is_instance_valid(who):
		who.wear_held(&"mining", ToolWear.dig_wear())
	dig_cell(c)

# Turns a rock or ore cell into floor (the one place a cell is dug: the player's dig, a test, a later colonist) and drops what it holds. Returns the ore items made.
func dig_cell(c: Vector2i) -> int:
	var k: int = kind_at(c)
	if k != ROCK and k != ORE:
		return 0
	var amount: int = ore_at(c)
	partial.erase(c)
	cells[c.y * cols + c.x] = FLOOR
	ore[c.y * cols + c.x] = 0
	dug[c] = true
	dug_total += 1
	marks.erase(c)
	kept.erase(c)
	claims.erase(c)
	layout_gen += 1
	if dug_cells_remembered:
		seen[c] = true
	_seen_dirty = true
	_geo_dirty = true
	_full_green = true
	if _mat != null and player_inside:
		# (the light reaches the new floor and the walls round it at once)
		_update_lights()
	if _nav != null:
		_nav.set_point_solid(c, false)
		nav_version += 1
	var Items = load("res://scripts/items.gd")
	var parent: Node = get_parent()
	var at: Vector2 = cell_centre(c) + Vector2(0.0, 8.0)
	var made: int = 0
	if k == ORE:
		ore_made_total += amount
		for i in amount:
			var item: Node2D = Items.spawn(&"iron_ore", parent, at + Vector2(-7.0 + 14.0 * float(i), 0.0))
			item.position = at + Vector2(-7.0 + 14.0 * float(i), 0.0)
			made += 1
	elif roll_rock(c) < rock_stone_chance:
		var stone: Node2D = Items.spawn(&"flat_stone", parent, at)
		stone.position = at
	AudioManager.play("rock_crumble", cell_centre(c), 1.0, -1.0)
	queue_redraw()
	return made

# The roll that decides a rock cell's yield: the same for the same cell and seed (so it can be tested and saved games match).
func roll_rock(c: Vector2i) -> float:
	var r := RandomNumberGenerator.new()
	r.seed = (seed_value * 73856093) ^ (c.x * 19349663) ^ (c.y * 83492791)
	return r.randf()

# --- Dig marks, claims and the colonists' digging ---------------------------------------------------------------------------------------

# Marks a cell to be dug. "" when it was marked (or is not a thing to mark: floor, outside the map), "Solid rock" for bedrock. A cell never seen is marked the same as one in the light: the mark
# says nothing about what is in the cell.
func mark_cell(c: Vector2i) -> String:
	if not in_map(c):
		return ""
	var k: int = kind_at(c)
	if k == BEDROCK:
		return "Solid rock"
	if k != ROCK and k != ORE:
		return ""
	if not marks.has(c):
		marks[c] = true
		marked_total += 1
		_marks_changed()
	return ""

func unmark_cell(c: Vector2i) -> bool:
	if not marks.has(c):
		return false
	marks.erase(c)
	# (the digger's claim goes at once; what he had dug of the cell stays in `partial`)
	release_claim(c)
	_marks_changed()
	return true

func is_marked(c: Vector2i) -> bool:
	return marks.has(c)

func marks_count() -> int:
	return marks.size()

func _marks_changed() -> void:
	queue_redraw()

# The walking distance (in cells, over the floor) from the doorway to every floor cell reachable from it; cached until a cell is dug.
func entrance_dist() -> Dictionary:
	if _entr_gen == layout_gen and not _entr.is_empty():
		return _entr
	_entr = {}
	_entr_gen = layout_gen
	if layout.is_empty():
		return _entr
	var start: Vector2i = layout["door_cell"]
	if not walkable(start):
		return _entr
	_entr[start] = 0
	var queue: Array[Vector2i] = [start]
	var head: int = 0
	while head < queue.size():
		var cc: Vector2i = queue[head]
		head += 1
		for d in DIRS4:
			var n: Vector2i = cc + d
			if not _entr.has(n) and walkable(n):
				_entr[n] = int(_entr[cc]) + 1
				queue.append(n)
	return _entr

# Can the mark be dug now: it touches a floor cell that can be walked to from the doorway.
func mark_open(c: Vector2i) -> bool:
	var dist: Dictionary = entrance_dist()
	for d in DIRS4:
		if dist.has(c + d):
			return true
	return false

# How many marks wait for the way to open (they touch no reachable floor yet), and how many can be dug now.
func waiting_count() -> int:
	var n: int = 0
	for c in marks.keys():
		if not mark_open(c):
			n += 1
	return n

func open_count() -> int:
	return marks.size() - waiting_count()

# The floor cell to stand on to dig `c`: a neighbour reachable from the doorway, the nearest to `from_cell`, one nobody else stands on if there is one. NO_CELL when none.
func stand_for(c: Vector2i, who, from_cell: Vector2i, dist: Dictionary) -> Vector2i:
	var best: Vector2i = NO_CELL
	var best_s: float = INF
	for d in DIRS4:
		var n: Vector2i = c + d
		if not dist.has(n):
			continue
		var other = stands.get(n)
		var taken: bool = other != null and other != who and is_instance_valid(other)
		var s: float = float(absi(n.x - from_cell.x) + absi(n.y - from_cell.y)) + (8.0 if taken else 0.0)
		if s < best_s:
			best_s = s
			best = n
	return best

# Claims the nearest mark that can be dug now for `who` (one digger to a cell): {"cell", "stand"} or {} when there is none. `from` is where he is (a world point; outside the mine it counts as the
# doorway). `near` and `radius` keep it to the marks within that distance of a point (Assist: those near the player). Marks the player is digging, or another colonist has claimed, are left.
func claim_cell(who, from: Vector2, near: Vector2 = Vector2.INF, radius: float = INF, skip: Dictionary = {}) -> Dictionary:
	var dist: Dictionary = entrance_dist()
	if dist.is_empty():
		return {}
	var now: float = Time.get_ticks_msec() / 1000.0
	release_claims_of(who)
	var from_cell: Vector2i = cell_of(from) if rect_world().has_point(from) else layout["door_cell"]
	var best: Vector2i = NO_CELL
	var best_stand: Vector2i = NO_CELL
	var best_s: float = INF
	for c in marks.keys():
		if not is_diggable_kind(c):
			continue
		var holder = claims.get(c)
		if holder != null and holder != who and is_instance_valid(holder):
			continue
		if not job.is_empty() and job.get("cell") == c:
			continue
		if not skip.is_empty() and float(skip.get(c, 0.0)) > now:
			continue
		if near != Vector2.INF and cell_centre(c).distance_to(near) > radius:
			continue
		var st: Vector2i = stand_for(c, who, from_cell, dist)
		if st == NO_CELL:
			continue
		# (the nearest by the walk; of two equally near the one nearer the doorway: the deeper ones are reached in order)
		var s: float = float(absi(st.x - from_cell.x) + absi(st.y - from_cell.y)) + float(dist[st]) * 0.001
		if s < best_s:
			best_s = s
			best = c
			best_stand = st
	if best == NO_CELL:
		return {}
	claims[best] = who
	stands[best_stand] = who
	return {"cell": best, "stand": best_stand}

func release_claim(c: Vector2i) -> void:
	var who = claims.get(c)
	if who == null:
		return
	claims.erase(c)
	for sc in stands.keys():
		if stands[sc] == who:
			stands.erase(sc)
	# (what he had dug of it shows for a while, like the player's)
	if partial.has(c) and float(partial[c]) < dig_time - 0.05:
		kept[c] = bar_keep_seconds
	_marks_changed()

func release_claims_of(who) -> void:
	for c in claims.keys():
		if claims[c] == who:
			release_claim(c)
	for sc in stands.keys():
		if stands[sc] == who:
			stands.erase(sc)

# True while this colonist holds the claim of `c` and the cell is still there to dig.
func claim_valid(who, c: Vector2i) -> bool:
	return claims.get(c) == who and is_diggable_kind(c) and marks.has(c)

# Where a colonist stands to dig `c` from the floor cell `stand`: its centre, a little toward the rock he faces.
func stand_point(stand: Vector2i, c: Vector2i) -> Vector2:
	return cell_centre(stand) + Vector2(c - stand) * 5.0

# One blow of a colonist's pickaxe on his claimed cell: the spark and the knock (the player's), one strike_seconds off the cell's time. True when the cell is dug through (the job then calls
# colonist_finish). The progress is kept in `partial` all the time, so a pickaxe that is put away, a meal or a save loses nothing.
func colonist_strike(who, c: Vector2i) -> bool:
	if not claim_valid(who, c):
		return false
	var left: float = float(partial.get(c, dig_time)) - strike_seconds
	var at: Vector2 = cell_centre(c)
	WorkFx.spark(get_tree(), at + Vector2(0.0, 4.0))
	AudioManager.play("pick_stone", at, 1.0, -3.0)
	if left <= 0.001:
		return true
	partial[c] = left
	kept.erase(c)
	return false

# The cell is dug through by this colonist: his pickaxe wears (mine_dig_wear), the cell is floor, and what it held lies on it. Returns the ore items made (-1 when the cell was not his any more).
func colonist_finish(who, c: Vector2i) -> int:
	if not claim_valid(who, c):
		return -1
	var wear_tools = who.order_ai.tools
	wear_tools.wear_by(&"mining", ToolWear.dig_wear())
	release_claims_of(who)
	partial.erase(c)
	return dig_cell(c)

# The loose things lying in the mine (iron ore, stones, anything): ground items inside the map that nobody carries.
func loose_items() -> Array:
	var out: Array = []
	var rect: Rect2 = rect_world()
	var here: Array = get_tree().get_nodes_in_group("ground_items") if SpatialIndex.full_scan else SpatialIndex.world().query_rect("ground_items", rect)
	for it in here:
		if is_instance_valid(it) and not it.is_queued_for_deletion() and rect.has_point(it.global_position):
			out.append(it)
	return out

# The nearest floor spot to a world point: the point itself when his feet stand there, else the centre of the nearest floor cell (ring by ring). Keeps anyone out of the rock.
func snap_floor(p: Vector2) -> Vector2:
	if _foot_ok(p):
		return p
	var c0: Vector2i = cell_of(p)
	for r in range(0, maxi(cols, rows)):
		var best: Vector2i = NO_CELL
		var best_d: float = INF
		for y in range(c0.y - r, c0.y + r + 1):
			for x in range(c0.x - r, c0.x + r + 1):
				if maxi(absi(x - c0.x), absi(y - c0.y)) != r:
					continue
				var cc := Vector2i(x, y)
				if walkable(cc) and cell_centre(cc).distance_to(p) < best_d:
					best_d = cell_centre(cc).distance_to(p)
					best = cc
		if best != NO_CELL:
			return cell_centre(best)
	return door_world()

# A path of waypoints over the floor from a world point to another (the colonists' way: cell centres, then the exact end), [] when there is none. The cell centre of the last cell is left out
# (the exact end is in that cell) and the first is left out when he is already past it, so he never walks back to a centre before going on.
func walk_path(from: Vector2, to: Vector2) -> Array[Vector2]:
	var a: Vector2 = snap_floor(from)
	var b: Vector2 = snap_floor(to)
	var out: Array[Vector2] = []
	if a.distance_to(from) > 0.5:
		out.append(a)
	var cells_path: Array[Vector2] = path_world(a, b)
	if cells_path.is_empty() and cell_of(a) != cell_of(b):
		return []
	if not cells_path.is_empty():
		cells_path.remove_at(cells_path.size() - 1)
	cells_path.append(b)
	# (the first cell centre is left out when he is already past it on the way to the next point)
	if cells_path.size() > 1 and a.distance_to(cells_path[0]) > 0.5 and a.distance_to(cells_path[1]) < cells_path[0].distance_to(cells_path[1]):
		cells_path.remove_at(0)
	out.append_array(cells_path)
	return out

# Where the torches stand (their cells), from the group and from the buildings of the torch type.
func torch_cells() -> Array:
	var out: Array = []
	var rect: Rect2 = rect_world()
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and not t.is_queued_for_deletion() and rect.has_point(t.global_position):
			out.append(cell_of(t.global_position - Vector2(0.0, 2.0)))
	return out

# How many cells the cell is from the nearest light: a torch (straight cells) or the daylight at the doorway (it reaches daylight_depth cells down the tunnel). 0 = lit.
func dark_gap(c: Vector2i) -> int:
	var d: Dictionary = entrance_dist()
	var best: int = maxi(0, int(d.get(c, 0)) - int(daylight_depth))
	for tc in torch_cells():
		best = mini(best, absi(tc.x - c.x) + absi(tc.y - c.y))
	return best

# A torch set on the floor cell `c` by a colonist (no hands: the miner puts it down in an instant). False when the cell cannot take one.
func place_torch_for(c: Vector2i) -> bool:
	var check: Dictionary = check_torch(null, snap_origin(cell_centre(c)))
	if not bool(check["ok"]):
		return false
	var torch: Node2D = (load("res://scenes/Torch.tscn") as PackedScene).instantiate()
	torch.position = snap_origin(cell_centre(c))
	torch.building_type = load("res://assets/torch_type.tres")
	get_parent().add_child(torch)
	_seen_dirty = true
	_geo_dirty = true
	AudioManager.play("pickup", torch.global_position)
	return true

# The marks, drawn by the bar layer (above the darkness): a faint outline and a tiny pixel pickaxe on the top-left of each marked cell; paler where the way is not open yet; the cells the
# drag in progress would mark are outlined brighter.
const MARK_ICON: Array = ["..XXX..", ".X.X.X.", "...X...", "...X...", "...X...", "...X...", "...X..."]
func draw_marks_on(layer: Node2D) -> void:
	var dist: Dictionary = entrance_dist()
	for c in marks.keys():
		var open: bool = false
		for d in DIRS4:
			if dist.has(c + d):
				open = true
				break
		var a: float = 1.0 if open else 0.55
		var rect: Rect2 = cell_rect_local(c)
		var busy: bool = claims.has(c)
		layer.draw_rect(rect.grow(-1.0), Color(1.0, 0.85, 0.4, (0.55 if busy else 0.3) * a), false, 1.0)
		for y in MARK_ICON.size():
			var row: String = MARK_ICON[y]
			for x in row.length():
				if row[x] == "X":
					layer.draw_rect(Rect2(rect.position + Vector2(3.0 + float(x), 3.0 + float(y)), Vector2(1.0, 1.0)), Color(1.0, 0.88, 0.45, 0.95 * a))
	for c in preview_cells:
		layer.draw_rect(cell_rect_local(c).grow(-1.5), Color(1.0, 0.93, 0.55, 0.85), false, 1.0)

# --- Facing and light --------------------------------------------------------------------------------------------------------------

func _track_facing() -> void:
	var player: Node = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var p: Vector2 = player.global_position
	if _last_pos != Vector2.INF:
		var d: Vector2 = p - _last_pos
		if d.length() > 0.3:
			facing = Vector2i(signi(roundi(d.x * 100.0)), 0) if absf(d.x) > absf(d.y) else Vector2i(0, signi(roundi(d.y * 100.0)))
	_last_pos = p

# The daylight now, in steps of an eighth (so the mask changes a few times in a day, not every frame).
func daylight_now() -> float:
	var clock: Node = get_tree().get_first_node_in_group("game_clock")
	if clock == null:
		return 1.0
	return roundf(float(clock.daylight()) * 8.0) / 8.0

# The mask: one pixel to a cell, red = how lit, green = ever seen.
func _make_mask() -> void:
	_mask_img = Image.create(cols, rows, false, Image.FORMAT_RG8)
	_mask_img.fill(Color(0, 0, 0, 1))
	_mask_tex = ImageTexture.create_from_image(_mask_img)
	_mat.set_shader_parameter("mask", _mask_tex)
	_mat.set_shader_parameter("map_size", Vector2(cols, rows))
	_mat.set_shader_parameter("cell", float(CELL))
	_mat.set_shader_parameter("memory", memory_brightness)
	_lit_before.clear()
	_mask_dirty = true

var _mask_dirty: bool = true

# Walking distances from the start cells over the floor, no further than `radius` cells (a diagonal costs 1.41 and never cuts a corner of rock): cell -> distance.
func flood(starts: Array, radius: float) -> Dictionary:
	var dist: Dictionary = {}
	var queue: Array = []
	for s in starts:
		if walkable(s):
			dist[s] = 0.0
			queue.append(s)
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		var base: float = float(dist[c])
		for d in NEIGHBOURS:
			var n: Vector2i = c + d
			if not walkable(n):
				continue
			var step: float = 1.0
			if d.x != 0 and d.y != 0:
				if not (walkable(c + Vector2i(d.x, 0)) and walkable(c + Vector2i(0, d.y))):
					continue
				step = 1.4142
			var nd: float = base + step
			if nd >= radius:
				continue
			if not dist.has(n) or nd < float(dist[n]) - 0.001:
				dist[n] = nd
				queue.append(n)
	return dist

# The flat band a walking distance falls in: 1 in the first, light_steps bands down to a sixth, 0 at the radius (pure black).
func band(distance: float, radius: float) -> float:
	if distance >= radius or radius <= 0.0:
		return 0.0
	var steps: float = float(maxi(1, light_steps))
	return 1.0 - floorf(distance / radius * steps) / steps

# The floor cells a light at this world point starts from: its own cell, or (a torch fixed in the wall) the floor cells beside it.
func seed_cells(p: Vector2) -> Array:
	var c: Vector2i = cell_of(p)
	if walkable(c):
		return [c]
	var out: Array = []
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if walkable(c + d):
			out.append(c + d)
	return out

func _levels_of(starts: Array, radius: float) -> Dictionary:
	var out: Dictionary = {}
	var dist: Dictionary = flood(starts, radius)
	for c in dist.keys():
		out[c] = band(float(dist[c]), radius)
	return out

func _merge_max(into: Dictionary, from: Dictionary, scale: float = 1.0) -> void:
	for c in from.keys():
		var v: float = float(from[c]) * scale
		if v > float(into.get(c, 0.0)):
			into[c] = v

# The cell of the entrance doorway: where the daylight starts.
func door_start_cell() -> Vector2i:
	var dc: Vector2i = layout["door_cell"]
	return dc if walkable(dc) else dc + Vector2i(0, -1)

# The mine's light now, as it would show: every torch placed (5 cells, or its own radius), the one in the player's hands (held_torch_radius), the daylight at the doorway.
# Rebuilt only when something changed; standing still in the dark costs nothing.
func _update_lights() -> void:
	if _mat == null or _mask_img == null:
		return
	var player: Node = get_tree().get_first_node_in_group("player")
	var rect: Rect2 = rect_world()
	var day: float = daylight_now() if not layout.is_empty() else 0.0
	# what the light depends on: the torches (where they are), the torch in the hands (which cell), the day
	var torch_sig: String = ""
	var torch_nodes: Array = []
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and not t.is_queued_for_deletion() and rect.has_point(t.global_position):
			torch_nodes.append(t)
			torch_sig += "%s/%s;" % [str(cell_of(t.global_position - Vector2(0.0, 2.0))), str(t.light_radius_cells)]
	var held_sig: String = ""
	if player != null and player_inside and player.held_tool == &"torch":
		held_sig = str(cell_of(player.global_position - Vector2(0.0, 0.5)))
	if not (_mask_dirty or _seen_dirty or _geo_dirty or day != _day_step or torch_sig != _torch_sig or held_sig != _held_sig):
		_tint_player(player)
		return
	var t0: int = Time.get_ticks_usec()
	if _geo_dirty and not layout.is_empty():
		_day_levels = _levels_of([door_start_cell()], daylight_depth)
	if _geo_dirty or torch_sig != _torch_sig:
		_torch_levels.clear()
		for t in torch_nodes:
			_merge_max(_torch_levels, _levels_of(seed_cells(t.global_position - Vector2(0.0, 2.0)), float(t.light_radius_cells)))
	if _geo_dirty or held_sig != _held_sig:
		_held_levels = {} if held_sig == "" else _levels_of(seed_cells(player.global_position - Vector2(0.0, 0.5)), held_torch_radius)
	_geo_dirty = false
	_seen_dirty = false
	_mask_dirty = false
	_day_step = day
	_torch_sig = torch_sig
	_held_sig = held_sig
	# the floor, then the walls that touch lit floor (lit like it)
	var floor_lit: Dictionary = {}
	if day > 0.0:
		_merge_max(floor_lit, _day_levels, day)
	_merge_max(floor_lit, _torch_levels)
	_merge_max(floor_lit, _held_levels)
	lit = floor_lit.duplicate()
	for c in floor_lit.keys():
		var v: float = float(floor_lit[c])
		for d in NEIGHBOURS:
			var n: Vector2i = c + d
			if in_map(n) and not walkable(n) and v > float(lit.get(n, 0.0)):
				lit[n] = v
	# the mask: the cells that were lit go dark again, the lit ones are written; what is lit is seen for good
	var fresh: bool = false
	for c in _lit_before:
		_mask_img.set_pixel(c.x, c.y, Color(0, 1.0 if seen.has(c) else 0.0, 0, 1))
	_lit_before = lit.keys()
	for c in _lit_before:
		var v: float = float(lit[c])
		if v > 0.0 and not seen.has(c):
			seen[c] = true
			fresh = true
		_mask_img.set_pixel(c.x, c.y, Color(v, 1.0 if seen.has(c) else 0.0, 0, 1))
	if _full_green:
		_write_seen()
	_mask_tex.update(_mask_img)
	_mat.set_shader_parameter("memory", memory_brightness)
	_mat.set_shader_parameter("reveal", 1.0 if reveal_all else 0.0)
	light_updates += 1
	last_rebuild_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	if fresh:
		queue_redraw()
	_tint_player(player)

var _full_green: bool = false

# The seen cells in the mask's green (after a load, a reveal or a clear).
func _write_seen() -> void:
	_full_green = false
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y)
			var l: float = float(lit.get(c, 0.0))
			_mask_img.set_pixel(x, y, Color(l, 1.0 if seen.has(c) else 0.0, 0, 1))

# The player is drawn above the darkness (so his outline is always readable), tinted by the light he stands in: full in the light, a dim grey in the dark.
func _tint_player(player: Node) -> void:
	if player == null or not player_inside:
		return
	var level: float = float(lit.get(cell_of(player.global_position - Vector2(0.0, 0.5)), 0.0))
	var b: float = 1.0 if reveal_all else maxf(level, memory_brightness)
	var tint: float = lerpf(0.4, 1.0, b)
	if absf(tint - _player_tint) > 0.001:
		_player_tint = tint
		player.modulate = Color(tint, tint, tint, 1.0)

# How lit a world point is now, 0 .. 1 (the flat band its cell is in).
func light_level_at(p: Vector2) -> float:
	return float(lit.get(cell_of(p), 0.0))

# What the light is made of at a point, for the self-check and the bug-bash: {"day", "torch", "held"} each 0 .. 1.
func light_parts_at(p: Vector2) -> Dictionary:
	var c: Vector2i = cell_of(p)
	return {"day": float(_day_levels.get(c, 0.0)) * _day_step, "torch": float(_torch_levels.get(c, 0.0)), "held": float(_held_levels.get(c, 0.0))}

# Soft irregular drips, only while the player is down here.
func _drip(delta: float) -> void:
	_drip_left -= delta
	if _drip_left > 0.0:
		return
	_drip_left = randf_range(3.5, 9.0)
	var player: Node = get_tree().get_first_node_in_group("player")
	if player != null:
		AudioManager.play("cave_drip", player.global_position + Vector2(randf_range(-90.0, 90.0), randf_range(-60.0, 60.0)), randf_range(0.9, 1.15), -12.0)

# --- Building torches (BuildMode asks these of the room it is in) -------------------------------------------------------------------

func has_room_for(_type) -> bool:
	return true

func cannot_fit_text(_key: String) -> String:
	return ""

func object_overlaps(_area: Rect2) -> bool:
	return false

func solid_rects() -> Array[Rect2]:
	return []

func blocks_route(_rect: Rect2, _throttled: bool) -> bool:
	return false

# The cell origin of a torch for the point under the cursor: the bottom-centre of that cell.
func snap_origin(point: Vector2) -> Vector2:
	var c: Vector2i = cell_of(point)
	return global_position + Vector2((float(c.x) + 0.5) * float(CELL), (float(c.y) + 1.0) * float(CELL) - 4.0)

func torch_at(c: Vector2i) -> Node2D:
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and cell_of(t.global_position - Vector2(0.0, 2.0)) == c:
			return t
	for b in get_tree().get_nodes_in_group("buildings"):
		if b.building_type != null and b.building_type.type_name == "Torch" and cell_of(b.global_position - Vector2(0.0, 2.0)) == c:
			return b
	return null

# The cell a torch in his hands would go in: the cell under the cursor when it is his own or beside it, else the one in front of him (a wall beside the floor he stands on is fine), else
# his own; NO_CELL when none will take one.
func torch_target(who: Node2D, mouse) -> Vector2i:
	var here: Vector2i = cell_of(who.global_position - Vector2(0.0, 0.5))
	var wanted: Array = []
	if mouse is Vector2:
		var mc: Vector2i = cell_of(mouse)
		if absi(mc.x - here.x) + absi(mc.y - here.y) <= 1:
			wanted.append(mc)
	wanted.append(here + facing)
	wanted.append(here)
	for c in wanted:
		if in_map(c) and bool(check_torch(null, snap_origin(cell_centre(c)))["ok"]):
			return c
	return NO_CELL

# E with a torch in the hands: it is set in the cell at once (no building: the item is used up). "" or why not.
func place_torch(who: Node, c: Vector2i) -> String:
	if who.held_tool != &"torch":
		return "Needs a torch"
	var check: Dictionary = check_torch(null, snap_origin(cell_centre(c)))
	if not bool(check["ok"]):
		return String(check["text"])
	var torch: Node2D = (load("res://scenes/Torch.tscn") as PackedScene).instantiate()
	torch.position = snap_origin(cell_centre(c))
	torch.building_type = load("res://assets/torch_type.tres")
	get_parent().add_child(torch)
	who.hands.clear()
	_seen_dirty = true
	AudioManager.play("pickup", torch.global_position)
	return ""

# E on a placed torch with empty hands: it comes off and is in his hands again (the torch item; it can be set down again anywhere, or put in the toolbox). "" or why not.
func take_torch(who: Node, torch: Node2D) -> String:
	if who.hands_occupied():
		return "Hands full"
	if torch == null or not is_instance_valid(torch):
		return ""
	torch.remove_from_group("torches")
	torch.queue_free()
	who.take_torch_item()
	_seen_dirty = true
	_geo_dirty = true
	AudioManager.play("pickup", who.global_position)
	if player_inside:
		_update_lights()
	return ""

# {"ok", "amber", "text"} for a torch with its origin at `origin`: on a floor cell, or on a wall (a rock cell you can see) that has a floor cell beside it; one to a cell.
func check_torch(_type, origin: Vector2) -> Dictionary:
	var c: Vector2i = cell_of(origin - Vector2(0.0, 2.0))
	if not in_map(c):
		return {"ok": false, "amber": false, "text": "Not here."}
	var k: int = kind_at(c)
	if k != FLOOR:
		var beside: bool = false
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			if walkable(c + d):
				beside = true
		if not beside or not is_seen(c):
			return {"ok": false, "amber": false, "text": "Put it on the floor or on a wall beside it."}
	if torch_at(c) != null:
		return {"ok": false, "amber": false, "text": "There is a torch there already."}
	return {"ok": true, "amber": false, "text": ""}

# --- Saving ------------------------------------------------------------------------------------------------------------------------

func save_state() -> Dictionary:
	var dug_list: Array = []
	for c in dug.keys():
		dug_list.append([c.x, c.y])
	var ore_list: Array = []
	for y in rows:
		for x in cols:
			var a: int = int(ore[y * cols + x])
			if a > 0:
				ore_list.append([x, y, a])
	var torch_list: Array = []
	var rect: Rect2 = rect_world()
	for t in get_tree().get_nodes_in_group("torches"):
		if is_instance_valid(t) and rect.has_point(t.global_position):
			torch_list.append({"x": t.global_position.x, "y": t.global_position.y, "fuel": t.fuel})
	var item_list: Array = []
	for it in get_tree().get_nodes_in_group("ground_items"):
		if is_instance_valid(it) and not it.is_queued_for_deletion() and rect.has_point(it.global_position):
			item_list.append({"kind": String(it.kind), "x": it.global_position.x, "y": it.global_position.y, "dur": int(it.durability) if "durability" in it else -1})
	var seen_list: PackedInt32Array = PackedInt32Array()
	for c in seen.keys():
		seen_list.append(c.y * cols + c.x)
	var mark_list: Array = []
	for mc in marks.keys():
		mark_list.append([mc.x, mc.y])
	var partial_list: Array = []
	for pc in partial.keys():
		partial_list.append([pc.x, pc.y, float(partial[pc])])
	return {"seen": Array(seen_list), "seed": seed_value, "cols": cols, "rows": rows, "dug": dug_list, "ore": ore_list, "torches": torch_list, "items": item_list, "reveal": reveal_all, "marks": mark_list, "partial": partial_list}

func load_state(d: Dictionary) -> void:
	setup(int(d.get("seed", seed_value)), {"cols": int(d.get("cols", cols)), "rows": int(d.get("rows", rows))})
	for e in d.get("dug", []):
		var c := Vector2i(int(e[0]), int(e[1]))
		if is_diggable_kind(c):
			cells[c.y * cols + c.x] = FLOOR
			ore[c.y * cols + c.x] = 0
			dug[c] = true
			if _nav != null:
				_nav.set_point_solid(c, false)
				nav_version += 1
	# the ore left (a dug ore cell lost its ore above; the rest keeps the saved amounts)
	for e in d.get("ore", []):
		var oc := Vector2i(int(e[0]), int(e[1]))
		if in_map(oc) and kind_at(oc) == ORE:
			ore[oc.y * cols + oc.x] = int(e[2])
	# the cells seen (remembered): everything that was ever lit; the lights reach the rest as they come
	seen.clear()
	for idx in d.get("seen", []):
		var i: int = int(idx)
		seen[Vector2i(i % cols, i / cols)] = true
	# the dig marks and the half dug cells (nobody holds a claim after a load)
	marks.clear()
	claims.clear()
	stands.clear()
	kept.clear()
	partial.clear()
	for e in d.get("marks", []):
		var mc := Vector2i(int(e[0]), int(e[1]))
		if is_diggable_kind(mc):
			marks[mc] = true
	for e in d.get("partial", []):
		var pc := Vector2i(int(e[0]), int(e[1]))
		if is_diggable_kind(pc):
			partial[pc] = float(e[2])
	layout_gen += 1
	_seen_dirty = true
	_geo_dirty = true
	_full_green = true
	reveal_all = bool(d.get("reveal", false))
	if dug_cells_remembered:
		for dc in dug.keys():
			seen[dc] = true
	# the torches and the things lying in the mine are made again (the ones there now go)
	for t in get_tree().get_nodes_in_group("torches").duplicate():
		if is_instance_valid(t) and rect_world().has_point(t.global_position):
			t.remove_from_group("torches")
			t.queue_free()
	var rect: Rect2 = rect_world()
	for it in get_tree().get_nodes_in_group("ground_items").duplicate():
		if is_instance_valid(it) and rect.has_point(it.global_position):
			it.remove_from_group("ground_items")
			it.queue_free()
	var Items = load("res://scripts/items.gd")
	for e in d.get("items", []):
		var item: Node2D = Items.spawn(StringName(e["kind"]), get_parent(), Vector2(float(e["x"]), float(e["y"])), 0, int(e.get("dur", -1)))
		item.position = Vector2(float(e["x"]), float(e["y"]))
	for e in d.get("torches", []):
		var torch: Node2D = (load("res://scenes/Torch.tscn") as PackedScene).instantiate()
		torch.position = Vector2(float(e["x"]), float(e["y"]))
		torch.fuel = float(e.get("fuel", -1.0))
		get_parent().add_child(torch)
	queue_redraw()
