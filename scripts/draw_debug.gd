class_name DrawDebug
extends Node2D

# DEBUG ONLY: the draw-order overlay. F2 toggles it. While it is on:
#   - every y-sorted thing (DrawLayers.OBJECTS) gets a small dot at its SORT POINT (its global position: the foot / base point): green dots are things standing up, drawn by their
#     y (a thing with a lower dot is drawn over one with a higher dot); the dot of whatever is under the cursor is red;
#   - the DOCK: the two anchors of the gangplank (PIER_ANCHOR, the pier's end, blue; HULL_ANCHOR in the world, the deck point at the top edge of the hull, orange) and the walk path
#     between them (yellow), with their coordinates and the plank's length (always, whether the plank is laid or not);
#   - next to the cursor a list of everything drawn under it, topmost first: name, layer (DrawLayers), the z it is actually drawn at and its sort y; the same list is printed to the
#     console whenever the thing on top changes.
# The flat layers (terrain, boardwalk planks, plots ...) are listed too, from the map and the node z values.

const WaterMap = preload("res://scripts/water_map.gd")

var active: bool = false
var _last_top: String = ""

func _ready() -> void:
	name = "DrawDebug"
	z_index = DrawLayers.DEBUG
	z_as_relative = false
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	set_process(false)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and not event.ctrl_pressed and event.keycode == KEY_F2:
		active = not active
		set_process(active)
		_last_top = ""
		queue_redraw()
		print("DrawDebug (F2): %s" % ("on: the dots are the sort points of the y-sorted things" if active else "off"))
		if active:
			# the clay deposits: where the land is beside each one and how its picture is turned
			for d in get_tree().get_nodes_in_group("clay_deposits") + get_tree().get_nodes_in_group("clay_pits"):
				print("DrawDebug (F2): ", d.describe())

func _process(_delta: float) -> void:
	queue_redraw()

# Each clay deposit: an arrow from its middle to the side its clay faces (the land side) and a small line "land N, bank, N 0 deg" under it.
func _draw_clay() -> void:
	var font: Font = ThemeDB.fallback_font
	for d in get_tree().get_nodes_in_group("clay_deposits") + get_tree().get_nodes_in_group("clay_pits"):
		var centre: Vector2 = to_local(d.global_position)
		var tip: Vector2 = centre + Vector2(ClayDeposit.SIDES[d.turn]) * 13.0
		draw_line(centre, tip, Color(1.0, 0.6, 0.2), 1.5)
		draw_circle(tip, 2.2, Color(1.0, 0.6, 0.2))
		var text: String = "%s %s %d" % [d.land_side_names if d.land_side_names != "" else "-", d.orientation_kind, d.turn * 90]
		draw_string_outline(font, centre + Vector2(-14, 20), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 6, 2, Color(0, 0, 0))
		draw_string(font, centre + Vector2(-14, 20), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 6, Color(1, 0.85, 0.5))

# The sort-point dots and the cursor's list.
func _draw() -> void:
	if not active:
		return
	var world: Node = get_parent()
	var mouse: Vector2 = get_global_mouse_position()
	var under: Array = under_point(mouse)
	var top: Node = under[0]["node"] if not under.is_empty() and under[0].get("node") != null else null
	for n in _canvas_items(world):
		if n is Node2D and n != self and DrawLayers.effective_z(n) >= DrawLayers.OBJECTS - DrawLayers.SUB_LAYER_TOLERANCE and DrawLayers.effective_z(n) <= DrawLayers.OBJECTS + DrawLayers.SUB_LAYER_TOLERANCE and n.get_parent() == world and n.visible:
			draw_circle(to_local((n as Node2D).global_position), 1.6, Color(1, 0.2, 0.2) if n == top else Color(0.2, 1.0, 0.3))
	_draw_dock()
	_draw_clay()
	var lines: Array = []
	for u in under:
		lines.append("%s  [%s, z %d, sort y %.0f]" % [u["name"], u["layer"], u["z"], u["y"]])
	if lines.is_empty():
		return
	var font: Font = ThemeDB.fallback_font
	var at: Vector2 = to_local(mouse) + Vector2(10, 12)
	for i in lines.size():
		var text: String = lines[i]
		draw_string_outline(font, at + Vector2(0, i * 9), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, 3, Color(0, 0, 0))
		draw_string(font, at + Vector2(0, i * 9), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, Color(1, 1, 0.6) if i == 0 else Color(0.85, 0.9, 1.0))
	if lines[0] != _last_top:
		_last_top = lines[0]
		print("DrawDebug under the cursor %s: %s" % [str(mouse.round()), " | ".join(lines)])

# The gangplank's anchors and its walk path.
func _draw_dock() -> void:
	var gp = get_tree().get_first_node_in_group("gangplanks")
	if gp == null:
		return
	var path: PackedVector2Array = gp.walk_path()
	for i in range(1, path.size()):
		draw_line(to_local(path[i - 1]), to_local(path[i]), Color(1.0, 0.92, 0.2), 1.0)
	var font: Font = ThemeDB.fallback_font
	var pier_at: Vector2 = to_local(gp.pier_anchor)
	var hull_at: Vector2 = to_local(gp.deck_point)
	draw_circle(pier_at, 2.5, Color(0.3, 0.7, 1.0))
	draw_circle(hull_at, 2.5, Color(1.0, 0.5, 0.2))
	var t_pier: String = "PIER_ANCHOR %s" % str(gp.pier_anchor.round())
	var t_hull: String = "HULL_ANCHOR %s  plank %.0f px" % [str(gp.deck_point.round()), gp.length]
	draw_string_outline(font, pier_at + Vector2(6, 4), t_pier, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, 3, Color(0, 0, 0))
	draw_string(font, pier_at + Vector2(6, 4), t_pier, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, Color(0.6, 0.85, 1.0))
	draw_string_outline(font, hull_at + Vector2(6, -2), t_hull, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, 3, Color(0, 0, 0))
	draw_string(font, hull_at + Vector2(6, -2), t_hull, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, Color(1.0, 0.75, 0.45))

# Everything drawn at a world point, topmost first: [{"name", "layer", "z", "y", "node"}].
func under_point(point: Vector2) -> Array:
	var world: Node = get_parent()
	var out: Array = []
	for n in _canvas_items(world):
		if n == self or not (n is CanvasItem) or not (n as CanvasItem).visible or not (n as CanvasItem).is_visible_in_tree():
			continue
		var hit: bool = false
		if n is Sprite2D:
			hit = (n.get_global_transform() * n.get_rect()).has_point(point)
		elif n is AnimatedSprite2D:
			var tex: Texture2D = n.sprite_frames.get_frame_texture(n.animation, n.frame) if n.sprite_frames != null and n.sprite_frames.has_animation(n.animation) else null
			if tex != null:
				var size: Vector2 = tex.get_size()
				var rect := Rect2((-size * 0.5 if n.centered else Vector2.ZERO) + n.offset, size)
				hit = (n.get_global_transform() * rect).has_point(point)
		if hit:
			var owner_node: Node2D = _object_of(n, world)
			out.append(_entry(owner_node if owner_node != null else n, n))
	# the flat layers from the map: the boardwalk planks, the water (stream, ocean, shore pieces) or the ground
	var cell: Vector2i = WaterMap.tile_of(point)
	var kind: int = WaterMap.kind_at_tile(cell)
	# (inside a building there is no outdoor map under the cursor: only the room's own things)
	if load("res://scripts/building_interior.gd").is_interior_point(point):
		out.append({"name": "room floor", "layer": "GROUND", "z": DrawLayers.GROUND, "y": 0.0, "node": null})
		kind = WaterMap.LAND
	elif kind == WaterMap.PIER:
		var bl: Node = get_tree().get_first_node_in_group("boardwalk_layers")
		out.append({"name": "boardwalk planks", "layer": "GROUND_DECOR", "z": DrawLayers.effective_z(bl) if bl is CanvasItem else DrawLayers.GROUND_DECOR, "y": 0.0, "node": null})
	if load("res://scripts/building_interior.gd").is_interior_point(point):
		pass
	elif kind != WaterMap.LAND:
		out.append({"name": "water (%s)" % ("fresh" if WaterMap.is_fresh(cell) else "salt"), "layer": "GROUND", "z": DrawLayers.GROUND, "y": 0.0, "node": null})
	else:
		out.append({"name": "ground", "layer": "GROUND", "z": DrawLayers.GROUND, "y": 0.0, "node": null})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["z"] != b["z"]:
			return a["z"] > b["z"]
		return a["y"] > b["y"])
	return out

func _entry(node: Node2D, drawn: Node) -> Dictionary:
	var z: int = DrawLayers.effective_z(drawn as CanvasItem)
	return {"name": node.name, "layer": DrawLayers.name_of(z), "z": z, "y": node.global_position.y, "node": node}

# The child of the world a deeper node belongs to (null when it is not under one).
func _object_of(n: Node, world: Node) -> Node2D:
	var cur: Node = n
	while cur != null and cur.get_parent() != world:
		cur = cur.get_parent()
	return cur as Node2D if cur is Node2D else null

func _canvas_items(root: Node) -> Array:
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			if c.name == "DrawDebug":
				continue
			stack.append(c)
			if c is CanvasItem:
				out.append(c)
	return out
