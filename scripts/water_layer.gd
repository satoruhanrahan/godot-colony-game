extends Node2D

# The water you see and bump into, made from the WaterMap data (the creek AND the ocean round the island: SEA is drawn with the shallow picture and gets its shore pieces
# where it meets the land, DEEP with the deep picture; the jetty cells are planks over water; all of it shimmers the same way):
#  - drawn tile by tile under everything that stands on the ground (z -2, above the grass): shallow water, with its own
#    picture (res://sprites/water_shallow.png), and a gentle 2-frame shimmer made in code: the same picture and its
#    mirror, swapped in a checkerboard every 0.7 s. THE OCEAN DARKENS WITH THE DISTANCE FROM THE LAND (see below).
#    Tiles on the shore get their shore pieces from ShorePainter (shore_edge / shore_corner_in / shore_corner_out, turned so the land is on the land side;
#    a thin sandy line drawn in code if those pictures are missing);
#  - a StaticBody2D with a rectangle for each run of DEEP tiles (there are none now, so nothing blocks the creek);
#  - a quiet brook loop (water_loop.wav) that sits at the nearest water to the player and fades smoothly with the
#    distance to it: inaudible beyond brook_hearing_tiles (like all sounds it is muted with M);
#  - cell_center / cell_rect for the interaction code to target a water tile (to fill a bucket).

const WaterMap = preload("res://scripts/water_map.gd")
const ShorePainter = preload("res://scripts/shore_painter.gd")
const FoodConfig = preload("res://scripts/food_config.gd")

# --- THE OCEAN'S DEPTH (only how it looks; what is water, and for whom, is WaterMap) ---------------------------------------------
# A sea cell this many cells from the land or nearer is drawn with the shallow picture; from OCEAN_DEEP_CELLS out with the deep picture (water_deep.png); between them OCEAN_STEPS pictures made
# when the game loads by blending the two, pixel by pixel (kept in memory; the picture files are only read). Each band's inner edge is dithered one cell deep: a cell there takes the band
# before it or its own by a fixed hash of its position, so the edge is ragged and never changes. Fresh water is always the shallow picture.
const OCEAN_SHALLOW_CELLS: int = 2
const OCEAN_DEEP_CELLS: int = 8
const OCEAN_STEPS: int = 4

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
# The ocean's pictures from shallow (0) to deep (OCEAN_STEPS + 1), and the level each sea cell is drawn at (cell -> level), found once.
var _ocean_textures: Array[Texture2D] = []
var _levels: Dictionary = {}
static var _blend_cache: Dictionary = {}

func _ready() -> void:
	add_to_group("water_layer")
	z_index = DrawLayers.GROUND
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_deep = _maybe("res://sprites/water_deep.png")
	_shallow = _maybe("res://sprites/water_shallow.png")
	_shore_textures = {&"edge": _maybe("res://sprites/shore_edge.png"), &"corner_in": _maybe("res://sprites/shore_corner_in.png"), &"corner_out": _maybe("res://sprites/shore_corner_out.png")}
	_find_pieces()
	_ocean_textures = ocean_textures(_shallow, _deep)
	_find_levels()
	if WaterMap.has_deep:
		_build_collision()
	_make_blocks()
	# the boardwalk's planks: a layer of their own, above the ground, below every character
	if not WaterMap.pier_cells.is_empty():
		add_child(BoardwalkLayer.new())
	queue_redraw()

# A pier was built or taken down (pier.gd): the boardwalk's planks are drawn again from WaterMap.pier_cells.
func refresh_pier() -> void:
	var layer: Node = null
	for child in get_children():
		if child is BoardwalkLayer:
			layer = child
	if layer == null and not WaterMap.pier_cells.is_empty():
		add_child(BoardwalkLayer.new())
	elif layer != null:
		layer.queue_redraw()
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

# The band a sea cell this many cells from the land belongs to, before the dither: 0 shallow, 1 .. OCEAN_STEPS the blends, OCEAN_STEPS + 1 deep.
static func ocean_band(distance: int) -> int:
	if distance <= OCEAN_SHALLOW_CELLS:
		return 0
	if distance >= OCEAN_DEEP_CELLS or OCEAN_STEPS <= 0:
		return OCEAN_STEPS + 1
	# the cells between share the blends out evenly, the lightest first
	var between: int = OCEAN_DEEP_CELLS - OCEAN_SHALLOW_CELLS - 1
	return 1 + (distance - OCEAN_SHALLOW_CELLS - 1) * OCEAN_STEPS / between

# A fixed number for a cell (the same every run and every frame): which side of a band's edge it takes.
static func cell_hash(cell: Vector2i) -> int:
	var h: int = (cell.x * 374761393 + cell.y * 668265263) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return h ^ (h >> 16)

# The level a sea cell is drawn at: its band, except on the first row of a band (a neighbour belongs to the band before), where its hash picks one of the two.
static func ocean_level_at(cell: Vector2i) -> int:
	var band: int = ocean_band(WaterMap.sea_distance_at(cell))
	if band <= 0:
		return 0
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: int = WaterMap.sea_distance_at(cell + d)
		if n > 0 and ocean_band(n) < band:
			return band - 1 if cell_hash(cell) % 2 == 0 else band
	return band

# [shallow, the OCEAN_STEPS blends, deep]. A blend mixes the two pictures pixel by pixel (a picture holding animation frames side by side is mixed frame by frame by the same stroke, both being
# one image); the files are never written. Cached. Without one of the pictures every level is the one there is.
static func ocean_textures(shallow: Texture2D, deep: Texture2D) -> Array[Texture2D]:
	var out: Array[Texture2D] = []
	if shallow == null or deep == null or shallow.get_size() != deep.get_size():
		for i in OCEAN_STEPS + 2:
			out.append(shallow)
		return out
	var key: String = "%s|%s|%d" % [shallow.resource_path, deep.resource_path, OCEAN_STEPS]
	if _blend_cache.has(key):
		out.assign(_blend_cache[key])
		return out
	var a: Image = shallow.get_image()
	var b: Image = deep.get_image()
	for image in [a, b]:
		if image.is_compressed():
			image.decompress()
		image.convert(Image.FORMAT_RGBA8)
	out.append(shallow)
	for step in range(1, OCEAN_STEPS + 1):
		var t: float = float(step) / float(OCEAN_STEPS + 1)
		var mixed := Image.create(a.get_width(), a.get_height(), false, Image.FORMAT_RGBA8)
		for y in a.get_height():
			for x in a.get_width():
				mixed.set_pixel(x, y, a.get_pixel(x, y).lerp(b.get_pixel(x, y), t))
		out.append(ImageTexture.create_from_image(mixed))
	out.append(deep)
	_blend_cache[key] = out.duplicate()
	return out

# Every sea cell's level (and the cells under the pier and the gangplank, which are sea underneath). A shore tile stays shallow: its shore pictures carry shallow water.
func _find_levels() -> void:
	_levels.clear()
	for y in WaterMap.rows:
		for x in WaterMap.cols:
			var cell := Vector2i(x, y) + WaterMap.origin
			if WaterMap.sea_distance_at(cell) <= 0:
				continue
			_levels[cell] = 0 if _pieces.has(cell) else ocean_level_at(cell)

# The picture a water cell is drawn with.
func texture_for(cell: Vector2i) -> Texture2D:
	if _levels.has(cell) and not _ocean_textures.is_empty():
		return _ocean_textures[_levels[cell]]
	return _shallow

func level_of(cell: Vector2i) -> int:
	return int(_levels.get(cell, 0))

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
		# (both frames of the shimmer are drawn already: the other one is shown)
		_show_phase()
	if _drawn_version != WaterMap.version:
		queue_redraw()
	_ambient()
	_ocean_ambient()

# The brook's gain (0 to 1) at this many pixels from the nearest water: a smooth fall to silence at brook_hearing_tiles.
static func brook_gain(distance_px: float) -> float:
	var reach: float = FoodConfig.cfg().brook_hearing_tiles * WaterMap.TILE
	return pow(clampf(1.0 - distance_px / reach, 0.0, 1.0), 2.0)

# --- What is heard: only the water near the player ----------------------------------------------------------------------------------------
#
# Each sound listens to the edge cells of its water within its hearing distance of the BUCKET the player is in (SpatialIndex): that list is made when he moves into another
# bucket or the water changes, and the nearest cell in it is picked only when he has moved. Standing still, nothing is looked at. Farther than the hearing distance the loop
# is silent, as before (where a silent loop is placed cannot be heard).

# What each sound heard last: {"pos", "version", "bucket", "cells", "found"} by sort of water.
var _heard: Dictionary = {}

# The nearest cell of this sort of water within `reach` px of `pos`, or WaterMap.NO_CELL.
func listen(sort: int, pos: Vector2, reach: float) -> Vector2i:
	if SpatialIndex.full_scan:
		var scanned: Vector2i = WaterMap.nearest_ocean_scan(pos) if sort == SpatialIndex.OCEAN else WaterMap.nearest_water_scan(pos, true)
		return scanned if scanned != WaterMap.NO_CELL and WaterMap.distance_to_tile(pos, scanned) <= reach else WaterMap.NO_CELL
	var h: Dictionary = _heard.get(sort, {})
	if not h.is_empty() and h["pos"] == pos and h["version"] == WaterMap.version and h["reach"] == reach:
		return h["found"]
	var bucket: Vector2i = SpatialIndex.bucket_of(pos)
	if h.is_empty() or h["bucket"] != bucket or h["version"] != WaterMap.version or h["reach"] != reach:
		# (the farthest a cell within reach of anybody in this bucket can be)
		h = {"bucket": bucket, "version": WaterMap.version, "reach": reach, "cells": SpatialIndex.water_edges_around(sort, bucket, reach)}
		_heard[sort] = h
	var best: Vector2i = WaterMap.NO_CELL
	var best_d: float = INF
	# the cells right round him (he may stand in the water, away from every edge), then the edges near the bucket
	var here: Vector2i = WaterMap.tile_of(pos)
	var map := Rect2i(WaterMap.origin, Vector2i(WaterMap.cols, WaterMap.rows))
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var c := here + Vector2i(dx, dy)
			SpatialIndex.cells_visited += 1
			if WaterMap.active and map.has_point(c) and SpatialIndex.is_water_of(c, sort):
				var d: float = WaterMap.distance_to_tile(pos, c)
				if SpatialIndex._nearer(d, c, best_d, best):
					best_d = d
					best = c
	for c in h["cells"]:
		SpatialIndex.cells_visited += 1
		var d2: float = WaterMap.distance_to_tile(pos, c)
		if SpatialIndex._nearer(d2, c, best_d, best):
			best_d = d2
			best = c
	h["pos"] = pos
	h["found"] = best if best_d <= reach else WaterMap.NO_CELL
	return h["found"]

# The brook: placed at the water nearest the player, and its volume follows the distance to that water.
func _ambient() -> void:
	var player: Node2D = get_tree().get_first_node_in_group("player")
	if player == null or not WaterMap.active or WaterMap.creek_tiles.is_empty():
		return
	var cell: Vector2i = listen(SpatialIndex.SHALLOW_WATER, player.global_position, FoodConfig.cfg().brook_hearing_tiles * WaterMap.TILE)
	var at: Vector2 = player.global_position
	var gain: float = 0.0
	if cell.x >= -9000:
		at = WaterMap.closest_point_in_tile(player.global_position, cell)
		gain = brook_gain(at.distance_to(player.global_position))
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
	if player == null or not WaterMap.active:
		return
	var cell: Vector2i = listen(SpatialIndex.OCEAN, player.global_position, ocean_hearing_cells * WaterMap.TILE)
	var at: Vector2 = player.global_position
	var gain: float = 0.0
	if cell.x >= -9000:
		at = WaterMap.closest_point_in_tile(player.global_position, cell)
		gain = ocean_gain(at.distance_to(player.global_position), ocean_hearing_cells)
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

# --- Drawing: blocks of cells, drawn once --------------------------------------------------------------------------------------------------
#
# The water is drawn in blocks of 8 x 8 cells, each block twice (one picture per shimmer frame): a frame change shows one set and hides the other, so nothing is drawn again,
# and the blocks off the screen are not rendered. queue_redraw() on this layer (the water changed) draws every block again.

var _blocks_of: Array[Node2D] = []   # [the holder of frame 0, the holder of frame 1]
var _drawn_version: int = -1

class Block extends Node2D:
	var layer: Node2D
	var first: Vector2i
	var phase: int

	func _draw() -> void:
		layer.draw_block(self, first, phase)

func _make_blocks() -> void:
	var size: int = SpatialIndex.BUCKET_CELLS
	for p in 2:
		var holder := Node2D.new()
		holder.name = "WaterFrame%d" % p
		add_child(holder)
		_blocks_of.append(holder)
		for y in range(0, WaterMap.rows, size):
			for x in range(0, WaterMap.cols, size):
				var block := Block.new()
				block.layer = self
				block.first = Vector2i(x, y) + WaterMap.origin
				block.phase = p
				holder.add_child(block)
	_show_phase()

# (asked to draw again: every block is)
func _draw() -> void:
	_drawn_version = WaterMap.version
	for holder in _blocks_of:
		for block in holder.get_children():
			block.queue_redraw()

func _show_phase() -> void:
	for p in _blocks_of.size():
		_blocks_of[p].visible = p == _phase

# One block's cells at one shimmer frame, onto `on`.
func draw_block(on: CanvasItem, first: Vector2i, phase: int) -> void:
	var s: int = WaterMap.TILE
	var end: Vector2i = first + Vector2i(SpatialIndex.BUCKET_CELLS, SpatialIndex.BUCKET_CELLS)
	end = Vector2i(mini(end.x, WaterMap.origin.x + WaterMap.cols), mini(end.y, WaterMap.origin.y + WaterMap.rows))
	for y in range(first.y, end.y):
		for x in range(first.x, end.x):
			var cell := Vector2i(x, y)
			var kind: int = WaterMap.kind_at_tile(cell)
			if kind == WaterMap.LAND:
				continue
			var tex: Texture2D = texture_for(cell)
			var rect := Rect2(cell.x * s, cell.y * s, s, s)
			if tex == null:
				on.draw_rect(rect, Color(0.2, 0.4, 0.75) if kind == WaterMap.DEEP else Color(0.4, 0.7, 0.85))
				continue
			var list: Array = _pieces.get(cell, []) if kind != WaterMap.DEEP else []
			if list.is_empty() or list[0]["tex"] == &"water":
				# The shimmer: the picture or its mirror, in a checkerboard that swaps every shimmer_seconds.
				var mirrored: bool = posmod(cell.x + cell.y + phase, 2) != 0
				if mirrored:
					on.draw_set_transform(Vector2(cell.x * s + s, cell.y * s), 0.0, Vector2(-1, 1))
					on.draw_texture_rect(tex, Rect2(0, 0, s, s), false)
					on.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				else:
					on.draw_texture_rect(tex, rect, false)
			# A shallow tile on the shore gets its shore pieces.
			for piece in list:
				if piece["tex"] != &"water":
					ShorePainter.draw_piece(on, rect.position, piece, _shore_textures)
			# (the boardwalk's planks are not drawn here: they are flat things on the ground decor layer, see BoardwalkLayer)
	# With no shore pictures: a thin sandy line on the land side of every edge between land and water.
	if _shore_textures[&"edge"] == null:
		for y in range(first.y, end.y):
			for x in range(first.x, end.x):
				var cell2 := Vector2i(x, y)
				if WaterMap.kind_at_tile(cell2) != WaterMap.LAND:
					continue
				var px: int = cell2.x * s
				var py: int = cell2.y * s
				if WaterMap.is_water(cell2 + Vector2i(-1, 0)):
					on.draw_rect(Rect2(px, py, shore_width, s), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(1, 0)):
					on.draw_rect(Rect2(px + s - shore_width, py, shore_width, s), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(0, -1)):
					on.draw_rect(Rect2(px, py, s, shore_width), shore_color)
				if WaterMap.is_water(cell2 + Vector2i(0, 1)):
					on.draw_rect(Rect2(px, py + s - shore_width, s, shore_width), shore_color)
