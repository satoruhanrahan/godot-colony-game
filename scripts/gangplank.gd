class_name Gangplank
extends Node2D

# THE GANGPLANK: the plank that leans from the end of the boardwalk up to the ship's side while the ship is docked. It is LAID when the ship has docked and PULLED IN before the ship
# leaves. While it is laid its cells (the ones under it, DockPlanner's gangplank_cells) are walkable (WaterMap.set_gangplank: PIER) and people walk along it, from the pier's end up to
# the deck point at the top edge of the hull, or down; while it is pulled in they are ocean and blocked (its own collision).
#
#   open_seconds: how long laying or pulling takes.
#   NOBODY IS ON IT WHEN IT IS PULLED IN: pulling starts only once nobody stands in its cells (the ship waits for that: ShipManager); a person still there after
#   ShipManager.gangplank_clear_seconds is put back on the boardwalk (clear_people).
#
# WHERE IT IS (DockPlanner): its BOTTOM-CENTRE is at the PIER ANCHOR (the middle of the seaward edge of the boardwalk's last cell) and its TOP-CENTRE at the HULL ANCHOR in the world (the
# DECK POINT, where the deck begins); the picture is used as it is, NEVER scaled, and the ship is docked where the distance between the two anchors is the picture's length.
# The walk path is the straight line between the two anchors (walk_path()), the way settlers and leaving colonists go.
#
# DRAWING: it leans against the ship, so it is drawn over the ship's side and under everybody who stands on it: it is a y-sorted thing (DrawLayers.OBJECTS) whose sort point (its node
# origin) is its NORTH end (just south of the ship's sort point, see Ship) and the people on it are south of that. res://sprites/gangplank.png is shown as it is once laid;
# otherwise a placeholder is drawn here: boards, rails and cleats.

const WaterMap = preload("res://scripts/water_map.gd")
const TEXTURE: String = "res://sprites/gangplank.png"
const SORT_LIFT: float = 1.0

@export var open_seconds: float = 0.6
@export var width_px: float = 22.0

var cells: Array[Vector2i] = []
# +1 / -1: the way from the boardwalk to the ship (-1: north, the ship lies north of the boardwalk).
var dir: int = -1
# The pier's end (PIER_ANCHOR), the deck point (HULL_ANCHOR in the world), the plank's length: world pixels.
var pier_anchor: Vector2 = Vector2.ZERO
var deck_point: Vector2 = Vector2.ZERO
var length: float = 36.0
var tip_edge: float = 0.0
var want_open: bool = false
var extension: float = 0.0
var walkable: bool = false

var _blocker: StaticBody2D = null
var _blocker_shapes: Array[CollisionShape2D] = []
# While it is laid: walls along the plank's two sides and across its top end, so people keep to the plank and stop at the deck point (the cells under it are wider than the plank).
var _walls: StaticBody2D = null
var _wall_shapes: Array[CollisionShape2D] = []
var _sprite: Sprite2D = null
var _drawn: float = -1.0

func setup(plan: Dictionary) -> void:
	cells = plan["gangplank_cells"]
	dir = int(plan["dir"])
	pier_anchor = plan["pier_anchor"]
	deck_point = plan["deck_point"]
	length = float(plan["plank_length"])
	tip_edge = pier_anchor.y
	width_px = float(plan["dock"].get("plank_width", width_px))
	# the node's origin (and sort point): one pixel north of the plank's north end (people on the plank stand at or south of its end, so they are drawn over it; the ship's sort point is
	# one pixel further north, so the plank is drawn over the ship)
	position = (deck_point if dir < 0 else pier_anchor) - Vector2(0.0, SORT_LIFT)
	if _blocker != null:
		_rebuild_blocker()
	if _sprite != null:
		_place_sprite()
	queue_redraw()

func _ready() -> void:
	name = "Gangplank"
	add_to_group("gangplanks")
	z_index = DrawLayers.OBJECTS
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	# it blocks its cells (open water) until it is laid
	_blocker = StaticBody2D.new()
	_blocker.name = "Blocker"
	add_child(_blocker)
	_walls = StaticBody2D.new()
	_walls.name = "Walls"
	add_child(_walls)
	_rebuild_blocker()
	if ResourceLoader.exists(TEXTURE):
		_sprite = Sprite2D.new()
		_sprite.texture = load(TEXTURE)
		_sprite.centered = false
		_sprite.visible = false
		add_child(_sprite)
		_place_sprite()
	visible = false

func _rebuild_blocker() -> void:
	for cs in _blocker_shapes:
		cs.queue_free()
	_blocker_shapes.clear()
	for c in cells:
		var shape := RectangleShape2D.new()
		shape.size = Vector2(WaterMap.TILE, WaterMap.TILE)
		var cs := CollisionShape2D.new()
		cs.shape = shape
		cs.position = (Vector2(c) + Vector2(0.5, 0.5)) * float(WaterMap.TILE) - position
		cs.disabled = walkable
		_blocker.add_child(cs)
		_blocker_shapes.append(cs)
	_rebuild_walls()

# The walls of the laid plank: the corridor along it (the plank's width, at least corridor_px) and the end cap at the deck point, in the cells' column.
@export var corridor_px: float = 16.0
# A character's feet stop this far from a wall (half the height of his collision shape): the cap is set back so he can stand exactly on the deck point.
@export var cap_margin_px: float = 4.0

func _rebuild_walls() -> void:
	for cs in _wall_shapes:
		cs.queue_free()
	_wall_shapes.clear()
	if cells.is_empty() or _walls == null:
		return
	var tile: float = float(WaterMap.TILE)
	var top: float = INF
	var bottom: float = -INF
	for c in cells:
		top = minf(top, float(c.y) * tile)
		bottom = maxf(bottom, float(c.y + 1) * tile)
	var left: float = float(cells[0].x) * tile
	var half: float = maxf(width_px, corridor_px) * 0.5
	var mid: float = left + tile * 0.5
	var rects: Array[Rect2] = [
		Rect2(left, top, mid - half - left, bottom - top),
		Rect2(mid + half, top, left + tile - (mid + half), bottom - top),
	]
	# the cap across the plank's far end (the deck point): north of it on a north coast, south of it on a south one
	if dir < 0:
		rects.append(Rect2(left, top - 8.0, tile, (deck_point.y - cap_margin_px) - (top - 8.0)))
	else:
		rects.append(Rect2(left, deck_point.y + cap_margin_px, tile, bottom + 8.0 - (deck_point.y + cap_margin_px)))
	for r in rects:
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			continue
		var shape := RectangleShape2D.new()
		shape.size = r.size
		var cs := CollisionShape2D.new()
		cs.shape = shape
		cs.position = r.position + r.size * 0.5 - position
		cs.disabled = not walkable
		_walls.add_child(cs)
		_wall_shapes.append(cs)

# The picture hangs from the node's origin (the plank's north end) down to its south end, as it is: its drawn part's top-centre at the origin. On a south coast the plank runs the other
# way, so it is mirrored top to bottom (its rails stay at the ship's end).
func _place_sprite() -> void:
	var tex: Texture2D = _sprite.texture
	var used: Rect2i = tex.get_image().get_used_rect()
	_sprite.flip_v = dir > 0
	var top_y: float = float(used.position.y) if dir < 0 else float(tex.get_height() - used.end.y)
	_sprite.position = Vector2(-(float(used.position.x) + float(used.size.x) * 0.5), -top_y + SORT_LIFT)

# The length of the board when fully out.
func board_length() -> float:
	return length

# The path people walk along it, from the pier's end to the deck point.
func walk_path() -> PackedVector2Array:
	return PackedVector2Array([pier_anchor, deck_point])

func is_open() -> bool:
	return want_open and walkable and extension >= 1.0

# Pulled in completely: no board, nobody can stand there.
func is_retracted() -> bool:
	return not walkable and extension <= 0.0

# Everybody (the player, colonists, settlers) standing on it: in a cell under the plank.
func occupants() -> Array:
	var out: Array = []
	var who: Array = get_tree().get_nodes_in_group("colonists").duplicate()
	var player: Node = get_tree().get_first_node_in_group("player")
	if player != null:
		who.append(player)
	for n in who:
		if not is_instance_valid(n) or not n is Node2D or not n.visible:
			continue
		for c in cells:
			if WaterMap.tile_rect(c).grow(1.0).has_point(n.global_position):
				out.append(n)
				break
	return out

func occupied() -> bool:
	return not occupants().is_empty()

# Whoever is still on it (the ship has waited long enough) steps back onto the end of the boardwalk.
func clear_people() -> int:
	var n: int = 0
	var back: Vector2 = Vector2(pier_anchor.x, pier_anchor.y - float(dir) * 12.0)
	for who in occupants():
		who.global_position = back
		if "waypoints" in who:
			who.waypoints.clear()
		n += 1
	return n

func _set_walkable(on: bool) -> void:
	if walkable == on:
		return
	walkable = on
	WaterMap.set_gangplank(on)
	for cs in _blocker_shapes:
		cs.set_deferred("disabled", on)
	for ws in _wall_shapes:
		ws.set_deferred("disabled", not on)

func _process(delta: float) -> void:
	if want_open:
		if extension < 1.0:
			extension = minf(1.0, extension + delta / maxf(0.05, open_seconds))
		if extension >= 1.0:
			_set_walkable(true)
	else:
		if walkable:
			# nobody is on it when it is pulled in: it waits until it is empty
			if occupied():
				return
			_set_walkable(false)
			# (anybody who slipped on between the look and the blocking goes back to the boardwalk)
			clear_people()
		if extension > 0.0:
			extension = maxf(0.0, extension - delta / maxf(0.05, open_seconds))
	visible = extension > 0.0
	if not is_equal_approx(extension, _drawn):
		_drawn = extension
		if _sprite != null:
			_sprite.visible = extension >= 1.0
		queue_redraw()

# The placeholder: from the origin (the north end) down to the south end, rails and cleats, growing from the pier's end while it is laid.
func _draw() -> void:
	if _sprite != null or extension <= 0.0:
		return
	var l: float = length * extension
	var half: float = width_px * 0.5
	var wood := Color("9a7448")
	var wood_dark := Color("6d4f2e")
	var rail := Color("4a3420")
	# (laid from the south end - the pier's end - towards the ship's side, whichever way the coast runs)
	var y0: float = length + SORT_LIFT if dir < 0 else SORT_LIFT
	var step_dir: float = -1.0 if dir < 0 else 1.0
	var far: float = y0 + step_dir * l
	var top: float = minf(y0, far)
	draw_rect(Rect2(-half, top, width_px, l), wood)
	var y: float = 5.0
	while y < l:
		var yy: float = y0 + step_dir * y
		draw_line(Vector2(-half + 1.0, yy), Vector2(half - 1.0, yy), wood_dark, 1.0)
		y += 5.0
	draw_line(Vector2(-half, top), Vector2(-half, top + l), rail, 2.0)
	draw_line(Vector2(half, top), Vector2(half, top + l), rail, 2.0)
