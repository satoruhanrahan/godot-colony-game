class_name MineEntrance
extends Node2D

# THE MINE ENTRANCE: an adit 2 cells wide (a rock face with a dark doorway in the middle) that stands where a ROCKY MOUND was (rocky_mound.gd): the player had it dug (mine_site.gd, building.gd
# _become_mine_entrance), or the old fixed start made it on its first mound (GameStart._make_fixed_mine). Its origin is the mound's: the bottom-centre of the 2 x 1 footprint. The rock blocks movement (two blocks of collision and a back wall) except at the doorway; walking into the doorway (or
# E there) goes below through the same door transition as a building (MainCharacter._enter_sequence: fade, camera, the held-item rules: no logs or large stones, no carried toolbox).
#
# It is the HOST of the underground map for the player, the way a House is the host of its room: `get_interior()` makes the MineInterior (the underground map, mine_interior.gd) the first
# time and keeps it. The node's origin is the bottom-centre of the face. res://sprites/mine_entrance.png is used when it exists (its bottom-centre at the origin); otherwise a placeholder is
# drawn here.

const TEXTURE: String = "res://sprites/mine_entrance.png"
const FACE_WIDTH: float = 64.0
const FACE_HEIGHT: float = 44.0
const DOOR_WIDTH: float = 16.0
# The drawn doorway (res://sprites/mine_entrance.png) is 17 px wide with its centre 2 px left of the middle of the picture: the picture is moved this many px to the right so the
# opening sits over the walkable gap (the gap is centred on the node's origin).
const ART_SHIFT_X: float = 2.0
# Hover and the doorway trigger.
const NAME_TEXT: String = "Mine entrance"

# The mine's size and how long a cell takes to dig (set by GameStart from its exports).
var mine_cols: int = 48
var mine_rows: int = 32
var dig_time: float = 6.0
var mine_seed: int = 11
var capacity: int = 0
var interior: Node2D = null
var _sprite: Sprite2D = null
# The picture's solid part, in the node's own coordinates (the hover box); empty without the picture.
var _art_rect: Rect2 = Rect2()

func _ready() -> void:
	add_to_group("mine_entrances")
	add_to_group("build_blockers")
	name = "MineEntrance"
	# (debug builds: the watchdog for the window mode and slow frames near the mine)
	if OS.is_debug_build() and get_tree().get_first_node_in_group("mine_guard") == null:
		get_parent().add_child.call_deferred(MineGuard.new())
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var body := StaticBody2D.new()
	body.name = "Rock"
	add_child(body)
	var half: float = FACE_WIDTH * 0.5
	var gap: float = DOOR_WIDTH * 0.5
	# left block, right block and the back wall behind the doorway: the doorway itself is open from the front
	for r in [Rect2(-half, -14.0, half - gap, 14.0), Rect2(gap, -14.0, half - gap, 14.0), Rect2(-gap, -22.0, DOOR_WIDTH, 8.0)]:
		var shape := RectangleShape2D.new()
		shape.size = r.size
		var cs := CollisionShape2D.new()
		cs.shape = shape
		cs.position = r.position + r.size * 0.5
		body.add_child(cs)
	if ResourceLoader.exists(TEXTURE):
		_sprite = Sprite2D.new()
		_sprite.texture = load(TEXTURE)
		_sprite.centered = false
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var used: Rect2i = _sprite.texture.get_image().get_used_rect()
		_sprite.position = Vector2(-float(used.position.x) - float(used.size.x) * 0.5 + ART_SHIFT_X, -float(used.end.y))
		_art_rect = Rect2(_sprite.position + Vector2(used.position), Vector2(used.size))
		add_child(_sprite)
	queue_redraw()
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

# The placeholder: a grey rock face with a dark doorway (and a lighter top edge), drawn from the origin up.
func _draw() -> void:
	if _sprite != null:
		return
	var half: float = FACE_WIDTH * 0.5
	var rock := Color("6b6f78")
	var rock_light := Color("8d929c")
	var rock_dark := Color("484b53")
	var door := Color("0d0b0e")
	draw_rect(Rect2(-half, -FACE_HEIGHT, FACE_WIDTH, FACE_HEIGHT), rock)
	draw_rect(Rect2(-half, -FACE_HEIGHT, FACE_WIDTH, 5.0), rock_light)
	draw_rect(Rect2(-half, -6.0, FACE_WIDTH, 6.0), rock_dark)
	for i in 9:
		var x: float = -half + 4.0 + float((i * 37) % 52)
		var y: float = -FACE_HEIGHT + 8.0 + float((i * 23) % 26)
		draw_rect(Rect2(x, y, 5.0, 3.0), rock_dark if i % 2 == 0 else rock_light)
	draw_rect(Rect2(-DOOR_WIDTH * 0.5 - 2.0, -26.0, DOOR_WIDTH + 4.0, 26.0), rock_dark)
	draw_rect(Rect2(-DOOR_WIDTH * 0.5, -24.0, DOOR_WIDTH, 24.0), door)

# --- Host of the underground map ---------------------------------------------------------------------------------------

# Where people stand in front of the doorway (and where the player comes out).
func door_position() -> Vector2:
	return global_position + Vector2(0.0, 8.0)

# The doorway itself: walking into it goes below.
func doorway_rect() -> Rect2:
	return Rect2(global_position + Vector2(-DOOR_WIDTH * 0.5, -14.0), Vector2(DOOR_WIDTH, 12.0))

# The ground the rock covers (nothing is built or put down on it).
func footprint_rect() -> Rect2:
	return Rect2(global_position + Vector2(-FACE_WIDTH * 0.5, -22.0), Vector2(FACE_WIDTH, 30.0))

func in_doorway(point: Vector2) -> bool:
	return doorway_rect().has_point(point)

func interact_point() -> Vector2:
	return door_position()

func display_name() -> String:
	return NAME_TEXT

func readout() -> String:
	return NAME_TEXT

func hover_rect() -> Rect2:
	if _sprite != null:
		return Rect2(global_position + _art_rect.position, _art_rect.size)
	return Rect2(global_position + Vector2(-FACE_WIDTH * 0.5, -FACE_HEIGHT), Vector2(FACE_WIDTH, FACE_HEIGHT))

# The underground map: made the first time somebody goes down, kept afterwards.
func get_interior() -> Node2D:
	if interior == null or not is_instance_valid(interior):
		var t0: int = Time.get_ticks_usec()
		interior = MineInterior.create_for(self, get_parent())
		made_ms = float(Time.get_ticks_usec() - t0) / 1000.0
		if OS.is_debug_build():
			MineGuard.made("making the mine", made_ms)
	return interior

# How long the map and the room took to make, the first time (ms).
var made_ms: float = 0.0
