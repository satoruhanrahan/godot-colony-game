extends Camera2D

# THE ONE CAMERA. It always looks at the player (the active character), and ONE function, `focus_position()`, says where:
#   - outdoors: at him, rounded to whole pixels (his origin is at his feet, so aim at the middle of the sprite: target_offset), with the camera limits of the island
#     (set by GameStart through `set_outdoor_limits`: the ocean is shown but never past the edge of the map);
#   - inside a building: the rooms stand far outside the island (BuildingInterior.FIRST_ORIGIN), so the island's limits are LIFTED while he is inside (a limit would clamp the
#     camera away from the room and nobody would be in view). A room smaller than the screen is fixed and centred (its camera_position()); a room bigger than the screen
#     on an axis follows him on that axis inside the room's walls.
# Every transition (walking in, leaving, the sleep fade, a load, a teleport) calls `snap()` or simply waits one frame: there is no stored position to go stale, because the focus is
# worked out from where the player is each frame.

@export var target_offset: Vector2 = Vector2(0, -8)

const NO_LIMIT: int = 10000000

# The limits outdoors (pixels): left, top, right, bottom.
var outdoor_limits: Rect2i = Rect2i(-NO_LIMIT, -NO_LIMIT, NO_LIMIT * 2, NO_LIMIT * 2)
var _limits_inside: bool = false

@onready var target: Node2D = get_node("../MainCharacter")

func _ready() -> void:
	add_to_group("main_camera")
	snap()

# The limits for the open island (a Rect2i in pixels).
func set_outdoor_limits(rect: Rect2i) -> void:
	outdoor_limits = rect
	_apply_limits(target != null and _room_of_target() != null)

func _room_of_target() -> Node2D:
	if target == null or not ("inside_building" in target):
		return null
	var b = target.inside_building
	if b == null or not is_instance_valid(b):
		return null
	return b.get_interior()

# Where the camera looks now.
func focus_position() -> Vector2:
	if target == null:
		return global_position
	var room: Node2D = _room_of_target()
	if room != null:
		var view: Vector2 = get_viewport_rect().size / zoom
		var centre: Vector2 = room.camera_position()
		var size: Vector2 = Vector2(room.interior_size)
		var origin: Vector2 = room.global_position
		var out: Vector2 = centre
		# (a room wider/taller than the screen: follow him on that axis, inside the room)
		if size.x > view.x:
			out.x = clampf(target.global_position.x, origin.x + view.x * 0.5, origin.x + size.x - view.x * 0.5)
		if size.y > view.y:
			out.y = clampf(target.global_position.y + target_offset.y, origin.y + view.y * 0.5, origin.y + size.y - view.y * 0.5)
		return out.round()
	return (target.global_position + target_offset).round()

func _apply_limits(inside: bool) -> void:
	_limits_inside = inside
	if inside:
		limit_left = -NO_LIMIT
		limit_top = -NO_LIMIT
		limit_right = NO_LIMIT
		limit_bottom = NO_LIMIT
	else:
		limit_left = outdoor_limits.position.x
		limit_top = outdoor_limits.position.y
		limit_right = outdoor_limits.end.x
		limit_bottom = outdoor_limits.end.y

# Put the camera on the player at once (no catching up): the limits for where he is, and the focus.
func snap() -> void:
	_apply_limits(_room_of_target() != null)
	global_position = focus_position()
	reset_smoothing()
	force_update_scroll()

func _process(_delta: float) -> void:
	var inside: bool = _room_of_target() != null
	if inside != _limits_inside:
		_apply_limits(inside)
	global_position = focus_position()
