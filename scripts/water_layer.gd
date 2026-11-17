extends Node2D

# The water you see and bump into, made from the WaterMap data (the creek AND the ocean round the island: SEA is drawn with the shallow picture and gets its shore pieces
# where it meets the land, DEEP with the deep picture; the jetty cells are planks over water; all of it shimmers the same way):
#  - drawn tile by tile under everything that stands on the ground (z -2, above the grass): shallow water, with its own
#    picture (res://sprites/water_shallow.png; deep water, which the map does not use, has water_deep.png; each can have
#    a .json for a 2 to 4 frame animation: here, until real animation strips exist, a gentle 2-frame shimmer made in
#    code: the same picture and its mirror, swapped in a checkerboard every 0.7 s). Tiles on the shore get their shore
#    pieces from ShorePainter (shore_edge / shore_corner_in / shore_corner_out, turned so the land is on the land side;
#    a thin sandy line drawn in code if those pictures are missing);
#  - a StaticBody2D with a rectangle for each run of DEEP tiles (there are none now, so nothing blocks the creek);
#  - a quiet brook loop (water_loop.wav) that sits at the nearest water to the player and fades smoothly with the
#    distance to it: inaudible beyond brook_hearing_tiles (like all sounds it is muted with M);
#  - cell_center / cell_rect for the interaction code to target a water tile (to fill a bucket).

const WaterMap = preload("res://scripts/water_map.gd")
const ShorePainter = preload("res://scripts/shore_painter.gd")
const FoodConfig = preload("res://scripts/food_config.gd")

@export var shimmer_seconds: float = 0.7
@export var shore_color: Color = Color(0.86, 0.78, 0.55, 0.9)
@export var shore_width: int = 2
# The brook's loudness right at the water (its own level is -14 dBFS; the SFX bus is -3 dB on top).
@export var ambient_volume_db: float = -4.0
# The ocean's surf (ocean_loop.wav): placed at the nearest ocean cell to the player; it fades in only within ocean_hearing_cells of the coast.
@export var ocean_volume_db: float = -2.0
@export var ocean_hearing_cells: float = 10.0
# The corner of shore_corner_out.png that holds the land, as drawn (0 NE, 1 SE, 2 SW, 3 NW). The artist's picture has
# its sand in the NORTH-WEST corner; if it is ever redrawn with the land in another corner, set this to match.
@export_range(0, 3) var corner_out_land_corner: int = 3

var _deep: Texture2D
var _shallow: Texture2D
var _shore_textures: Dictionary = {}
var _phase: int = 0
var _t: float = 0.0
var _loop: int = 0
var _ocean_loop: int = 0
# The pieces of every shore tile, found once (cell -> Array of pieces).
var _pieces: Dictionary = {}

func _ready() -> void:
	add_to_group("water_layer")
	z_index = DrawLayers.GROUND
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_deep = _maybe("res://sprites/water_deep.png")
	_shallow = _maybe("res://sprites/water_shallow.png")
	_shore_textures = {&"edge": _maybe("res://sprites/shore_edge.png"), &"corner_in": _maybe("res://sprites/shore_corner_in.png"), &"corner_out": _maybe("res://sprites/shore_corner_out.png")}
	_find_pieces()
	if WaterMap.has_deep:
		_build_collision()
	# the boardwalk's planks: a layer of their own, above the ground, below every character
	if not WaterMap.pier_cells.is_empty():
		add_child(BoardwalkLayer.new())
	queue_redraw()

func _maybe(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null

func _exit_tree() -> void:
	if _loop != 0:
		AudioManager.stop_loop(_loop)
		_loop = 0
	if _ocean_loop != 0:
		AudioManager.stop_loop(_ocean_loop)
		_ocean_loop = 0

func cell_center(cell: Vector2i) -> Vector2:
	return WaterMap.tile_rect(cell).get_center()

func cell_rect(cell: Vector2i) -> Rect2:
	return WaterMap.tile_rect(cell)

# The shore pieces of every shallow tile. (A tile outside the map counts as water going on, not as land.)
func _find_pieces() -> void:
	_pieces.clear()
	var kind_at := func(c: Vector2i) -> int:
		return WaterMap.kind_at_tile(c)
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var cell := Vector2i(x, y) + WaterMap.origin
			var kind: int = WaterMap.kind_at_tile(cell)
			if kind == WaterMap.SHALLOW or kind == WaterMap.SEA or kind == WaterMap.PIER:
				var list: Array = ShorePainter.pieces(kind_at, cell, corner_out_land_corner)
				if not list.is_empty():
					_pieces[cell] = list

# (the gangplank's cells are the gangplank's own collision: it blocks them while it is pulled in and lets people through while it is laid)
func _blocks(cell: Vector2i) -> bool:
	return WaterMap.blocks_kind(WaterMap.kind_at_tile(cell)) and not WaterMap.gangplank_cells.has(cell)

# One rectangle for each run of ocean tiles (SEA and DEEP) in a row: nobody walks on them (the player is stopped by it, the others are routed round it).
func _build_collision() -> void:
	var body := StaticBody2D.new()
	body.name = "WaterBody"
	add_child(body)
	for y in WaterMap.rows:
		var x: int = 0
		while x < WaterMap.cols:
			if not _blocks(Vector2i(x, y) + WaterMap.origin):
				x += 1
				continue
			var start: int = x
			while x < WaterMap.cols and _blocks(Vector2i(x, y) + WaterMap.origin):
				x += 1
			var shape := RectangleShape2D.new()
			shape.size = Vector2((x - start) * WaterMap.TILE, WaterMap.TILE)
			var cs := CollisionShape2D.new()
			cs.shape = shape
			cs.position = Vector2((start + WaterMap.origin.x) * WaterMap.TILE + shape.size.x * 0.5, (y + WaterMap.origin.y) * WaterMap.TILE + WaterMap.TILE * 0.5)
			body.add_child(cs)

func _process(delta: float) -> void:
	_t += delta
	var phase: int = int(_t / maxf(0.1, shimmer_seconds)) % 2
	if phase != _phase:
		_phase = phase
		queue_redraw()
	_ambient()
	_ocean_ambient()

# The brook's gain (0 to 1) at this many pixels from the nearest water: a smooth fall to silence at brook_hearing_tiles.
static func brook_gain(distance_px: float) -> float:
	var reach: float = FoodConfig.cfg().brook_hearing_tiles * WaterMap.TILE
	return pow(clampf(1.0 - distance_px / reach, 0.0, 1.0), 2.0)

# The brook: placed at the water nearest the player, and its volume follows the distance to that water.
func _ambient() -> void:
	var player: Node2D = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var cell: Vector2i = WaterMap.nearest_water(player.global_position, true)
	if cell.x < -9000:
		return
	var at: Vector2 = WaterMap.closest_point_in_tile(player.global_position, cell)
	var gain: float = brook_gain(at.distance_to(player.global_position))
	var db: float = ambient_volume_db + linear_to_db(gain) if gain > 0.0005 else -80.0
	if _loop == 0:
		_loop = AudioManager.play_loop("water_loop", at, 1.0, db)
		var fresh = AudioManager._loops.get(_loop)
		if fresh != null:
			# (The fade is done here, by distance to the water, not by the player's own attenuation.)
			fresh.max_distance = 100000.0
	var stream_player = AudioManager._loops.get(_loop)
	if stream_player != null:
		stream_player.global_position = at
		stream_player.volume_db = db

# The surf's gain (0 to 1) at this many pixels from the coast (the nearest ocean cell): silent beyond ocean_hearing_cells, a smooth fall in between.
static func ocean_gain(distance_px: float, hearing_cells: float = 10.0) -> float:
	var reach: float = hearing_cells * WaterMap.TILE
	return pow(clampf(1.0 - distance_px / reach, 0.0, 1.0), 1.6)

# The surf: a soft, slow loop at the ocean cell nearest to the player, heard only within ocean_hearing_cells of the coast.
func _ocean_ambient() -> void:
	var player: Node2D = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var cell: Vector2i = WaterMap.nearest_ocean(player.global_position)
	if cell.x < -9000:
		return
	var at: Vector2 = WaterMap.closest_point_in_tile(player.global_position, cell)
	var gain: float = ocean_gain(at.distance_to(player.global_position), ocean_hearing_cells)
	last_ocean_gain = gain
	var db: float = ocean_volume_db + linear_to_db(gain) if gain > 0.0005 else -80.0
	if _ocean_loop == 0:
		_ocean_loop = AudioManager.play_loop("ocean_loop", at, 1.0, db)
		var fresh = AudioManager._loops.get(_ocean_loop)
		if fresh != null:
			fresh.max_distance = 100000.0
	var stream_player = AudioManager._loops.get(_ocean_loop)
	if stream_player != null:
		stream_player.global_position = at
		stream_player.volume_db = db

var last_ocean_gain: float = 0.0

func _draw() -> void:
	var s: int = WaterMap.TILE
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var cell := Vector2i(x, y) + WaterMap.origin
			var kind: int = WaterMap.kind_at_tile(cell)
			if kind == WaterMap.LAND:
				continue
			var tex: Texture2D = _deep if kind == WaterMap.DEEP else _shallow
			var rect := Rect2(cell.x * s, cell.y * s, s, s)
			if tex == null:
				draw_rect(rect, Color(0.2, 0.4, 0.75) if kind == WaterMap.DEEP else Color(0.4, 0.7, 0.85))
				continue
			var list: Array = _pieces.get(cell, []) if kind != WaterMap.DEEP else []
			if list.is_empty() or list[0]["tex"] == &"water":
				# The shimmer: the picture or its mirror, in a checkerboard that swaps every shimmer_seconds.
				var mirrored: bool = (cell.x + cell.y + _phase) % 2 != 0
				if mirrored:
					draw_set_transform(Vector2(cell.x * s + s, cell.y * s), 0.0, Vector2(-1, 1))
					draw_texture_rect(tex, Rect2(0, 0, s, s), false)
					draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				else:
					draw_texture_rect(tex, rect, false)
			# A shallow tile on the shore gets its shore pieces.
			for piece in list:
				if piece["tex"] != &"water":
					ShorePainter.draw_piece(self, rect.position, piece, _shore_textures)
			# (the boardwalk's planks are not drawn here: they are flat things on the ground decor layer, see BoardwalkLayer)
	# With no shore pictures: a thin sandy line on the land side of every edge between land and water.
	if _shore_textures[&"edge"] == null:
		for y in WaterMap.rows:
			for x in WaterMap.cols:
				var cell2 := Vector2i(x, y) + WaterMap.origin
				if WaterMap.kind_at_tile(cell2) != WaterMap.LAND:
					continue
				var px: int = cell2.x * s
				var py: int = cell2.y * s
				if WaterMap.is_water(cell2 + Vector2i(-1, 0)):
					draw_rect(Rect2(px, py, shore_width, s), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(1, 0)):
					draw_rect(Rect2(px + s - shore_width, py, shore_width, s), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(0, -1)):
					draw_rect(Rect2(px, py, s, shore_width), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(0, 1)):
					draw_rect(Rect2(px, py + s - shore_width, s, shore_width), shore_color)
