extends Sprite2D

# A tool lying on the ground (the hammer, the shovel or the axe): one per item, no collision. The
# node's origin is the base of the tool (the bottom of its art), so it depth-sorts by its base
# under the same y-sorted parent as everything else; the sprite offset in each scene puts the
# bottom-centre of the art on the origin. The player picks it up with E or a click and puts it
# down with Q or a right-click. The Hauler and the colonists never look at these groups.

# The group that says what it is: "hammers", "shovels" or "axes".
@export var tool_group: StringName = &"hammers"
# How much is left of it (tool_wear.gd): -1 = new (at its maximum).
@export var durability: int = -1

# The kind of tool it is ("hammer", "shovel", "axe").
func tool_kind() -> StringName:
	return {&"hammers": &"hammer", &"shovels": &"shovel", &"axes": &"axe"}.get(tool_group, &"hammer")

func _ready() -> void:
	add_to_group(tool_group)
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func interact_point() -> Vector2:
	return global_position + Vector2(0, -2)
