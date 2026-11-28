class_name LargeStone
extends Sprite2D

# A LARGE STONE: quarried from a boulder (boulder.gd), used by the Forge and later by other stone buildings. It is HEAVY like a log: it is dragged on a rope (the LogDragger: the player's
# or a colonist's), a person drags one at a time, it cannot be taken through a door, and it lies where it was put down. Builders drag it to a blueprint that needs it, Haulers drag
# loose ones to the Storage's yard (beside its door, where they stand outdoors in a row: `in_yard`). The node's origin is the bottom-centre of the picture, so it y-sorts like everything.

var in_yard: bool = false
# How many large stones have ever been made (quarried, refunded, set down by a test) and used up in a blueprint: the bug-bash balances the stones in the world against these.
static var made_total: int = 0
static var used_total: int = 0

static func spawn(parent: Node, spot: Vector2) -> Sprite2D:
	var s: Sprite2D = (load("res://scripts/large_stone.gd") as GDScript).new()
	s.position = load("res://scripts/ground_placement.gd").clear_spot(parent, spot)
	parent.add_child(s)
	return s

# What this is, by id: a heavy item of its own kind (heavy_item.gd), dragged like a log but never a log.
func heavy_kind() -> StringName:
	return &"large_stone"

func _ready() -> void:
	made_total += 1
	add_to_group("large_stones")
	add_to_group("heavy_items")
	set_meta(&"heavy_kind", &"large_stone")
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture = StoneArt.texture(&"large_stone")
	StoneArt.place(self)
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func interact_point() -> Vector2:
	return global_position + Vector2(0, -2)

func hover_rect() -> Rect2:
	return Rect2(global_position + Vector2(-8, -12), Vector2(16, 14))

func is_claimed() -> bool:
	return has_meta(&"claimed_by") and get_meta(&"claimed_by") != null and is_instance_valid(get_meta(&"claimed_by"))
