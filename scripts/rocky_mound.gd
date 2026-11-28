class_name RockyMound
extends Node2D

# A ROCKY MOUND: the terrain object a mine can be dug into (the only place: mine_site.gd, the order 'Dig mine entrance'). The island seed places 2 to 4 of them on dry land (IslandGen._place_mounds:
# well inland - never on a beach, a stream, the spring or the map's edge, clear of the boulders and of each other - and at least one within reach of a landing site, LandingSites.check).
#
# THE FOOTPRINT is 2 x 1 cells (64 x 32 px): `cell` is its LEFT cell, WaterMap.mound_cells holds those. The picture (res://sprites/rocky_mound.png, 64 x 64 with the mound drawn in its bottom 60 x 31)
# fits it exactly: the node's origin is the BOTTOM-CENTRE of the footprint (the foot of what is drawn, the same origin as MineEntrance), which is also its y-sort base, so people walking in front of
# it (south) are drawn over it and nobody can be behind it inside its row. It blocks walking like a boulder (a StaticBody over the whole footprint, in build_blockers: nothing is built or put on it).
# Its OPEN SIDE is the south: the two cells in front of it must be free open ground for an entrance to be dug there (the entrance picture faces south).
#
# When the entrance is finished (building.gd) the mound goes (`vanish`) and the MineEntrance stands in its place. Hover: 'Rocky mound. A mine could be dug here.'

const WaterMap = preload("res://scripts/water_map.gd")
const TEXTURE: String = "res://sprites/rocky_mound.png"
const TILE: float = 32.0
const WIDTH: float = 64.0
const NAME_TEXT: String = "Rocky mound"
const HINT_TEXT: String = "Rocky mound. A mine could be dug here."
const DIGGING_TEXT: String = "Rocky mound. A mine is being dug here."

var cell: Vector2i = Vector2i.ZERO
var flip: bool = false
var _sprite: Sprite2D = null
var _art_rect: Rect2 = Rect2()
# Its panel (mound_panel.gd): E or a click on the mound.
var panel: Node = null

# The origin of a mound whose left cell is `c`: the bottom-centre of its 2 x 1 cells.
static func origin_for(c: Vector2i) -> Vector2:
	return Vector2(float(c.x + 1) * TILE, float(c.y + 1) * TILE)

func _ready() -> void:
	name = "RockyMound%d_%d" % [cell.x, cell.y]
	add_to_group("rocky_mounds")
	add_to_group("build_blockers")
	position = origin_for(cell)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var body := StaticBody2D.new()
	body.name = "Collision"
	add_child(body)
	panel = load("res://scripts/mound_panel.gd").new()
	panel.name = "MoundPanel"
	add_child(panel)
	panel.setup(self)
	var shape := RectangleShape2D.new()
	shape.size = Vector2(WIDTH, TILE)
	var cs := CollisionShape2D.new()
	cs.name = "Shape"
	cs.shape = shape
	cs.position = Vector2(0.0, -TILE * 0.5)
	body.add_child(cs)
	if ResourceLoader.exists(TEXTURE):
		_sprite = Sprite2D.new()
		_sprite.texture = load(TEXTURE)
		_sprite.centered = false
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		# (the bottom-centre of what is drawn, not of the picture's empty margin, is the origin)
		var used: Rect2i = _sprite.texture.get_image().get_used_rect()
		_sprite.position = Vector2(-float(used.position.x) - float(used.size.x) * 0.5, -float(used.end.y))
		_art_rect = Rect2(_sprite.position + Vector2(used.position), Vector2(used.size))
		if flip:
			_sprite.scale.x = -1.0
			_sprite.position.x = float(used.position.x) + float(used.size.x) * 0.5
		add_child(_sprite)
	queue_redraw()
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

# The placeholder (no picture): a grey mound with a lighter crest, drawn from the origin up inside the footprint.
func _draw() -> void:
	if _sprite != null:
		return
	var rock := Color("6b6f78")
	var rock_light := Color("8d929c")
	var rock_dark := Color("484b53")
	draw_colored_polygon(PackedVector2Array([Vector2(-30.0, 0.0), Vector2(-24.0, -16.0), Vector2(-10.0, -28.0), Vector2(10.0, -30.0), Vector2(24.0, -18.0), Vector2(30.0, 0.0)]), rock)
	draw_rect(Rect2(-30.0, -5.0, 60.0, 5.0), rock_dark)
	draw_line(Vector2(-18.0, -20.0), Vector2(8.0, -28.0), rock_light, 2.0)

# The ground the mound covers (nothing is built or put down on it).
func footprint_rect() -> Rect2:
	return Rect2(global_position + Vector2(-WIDTH * 0.5, -TILE), Vector2(WIDTH, TILE))

func hover_rect() -> Rect2:
	if _sprite != null:
		return Rect2(global_position + _art_rect.position, _art_rect.size)
	return footprint_rect()

# The hover line: what this mound is for, which depends on whether a mine can still be dug.
func readout() -> String:
	var tree: SceneTree = get_tree()
	for s in tree.get_nodes_in_group("mine_sites"):
		if is_instance_valid(s) and not s.is_queued_for_deletion() and s.site_cell == cell:
			return DIGGING_TEXT
	if MineSite.existing(tree) != null:
		return NAME_TEXT
	return HINT_TEXT

func cells() -> Array[Vector2i]:
	return [cell, cell + Vector2i(1, 0)]

# The entrance has been dug here: the mound is gone (and no longer one of the island's).
func vanish() -> void:
	WaterMap.mound_cells.erase(cell)
	remove_from_group("rocky_mounds")
	remove_from_group("build_blockers")
	queue_free()
