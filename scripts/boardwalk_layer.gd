class_name BoardwalkLayer
extends Node2D

# THE BOARDWALK PLANKS: flat things lying on the ground, so they are drawn on DrawLayers.GROUND_DECOR (above the water and the terrain, below EVERY character, item, post and the ship).
# They are never y-sorted against anything. A child of the water layer (which draws the sea under the boardwalk) but on a layer of its own (z_as_relative is off). The boards are
# aligned to the world (rows of 4 px) and a cell runs right up to its neighbour on the boardwalk or on the land, so the boardwalk is one continuous piece; only the sides that face
# the water keep a 2 px rim.

const WaterMap = preload("res://scripts/water_map.gd")

func _ready() -> void:
	name = "Boardwalk"
	z_as_relative = false
	z_index = DrawLayers.GROUND_DECOR
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_to_group("boardwalk_layers")
	queue_redraw()

func _draw() -> void:
	for cell in WaterMap.pier_cells:
		_draw_planks(cell)

# The rectangle of planks drawn for a boardwalk cell.
static func plank_bounds(cell: Vector2i) -> Rect2:
	var tile: float = float(WaterMap.TILE)
	var rim := 2.0
	var joined := func(c: Vector2i) -> bool:
		var k: int = WaterMap.kind_at_tile(c)
		return k == WaterMap.PIER or k == WaterMap.LAND
	var x0: float = float(cell.x) * tile
	var y0: float = float(cell.y) * tile
	var left: float = x0 + (0.0 if joined.call(cell + Vector2i(-1, 0)) else rim)
	var right: float = x0 + tile - (0.0 if joined.call(cell + Vector2i(1, 0)) else rim)
	var top: float = y0 + (0.0 if joined.call(cell + Vector2i(0, -1)) else rim)
	var bottom: float = y0 + tile - (0.0 if joined.call(cell + Vector2i(0, 1)) else rim)
	return Rect2(left, top, right - left, bottom - top)

func _draw_planks(cell: Vector2i) -> void:
	var plank: Color = Color("8a6a43")
	var plank2: Color = Color("7a5a38")
	var dark: Color = Color("5e4529")
	var cell_left: float = float(cell.x) * float(WaterMap.TILE)
	var cell_right: float = cell_left + float(WaterMap.TILE)
	var b: Rect2 = plank_bounds(cell)
	var left: float = b.position.x
	var right: float = b.end.x
	var top: float = b.position.y
	var bottom: float = b.end.y
	draw_rect(Rect2(left, top, right - left, bottom - top), dark)
	var y: float = floorf(top / 4.0) * 4.0
	while y < bottom:
		var y0: float = maxf(y + 0.5, top)
		var y1: float = minf(y + 3.5, bottom)
		if y1 > y0:
			var x_from: float = left + (1.0 if left > cell_left else 0.0)
			var x_to: float = right - (1.0 if right < cell_right else 0.0)
			draw_rect(Rect2(x_from, y0, x_to - x_from, y1 - y0), plank if int(floorf(y / 4.0)) % 2 == 0 else plank2)
		y += 4.0
