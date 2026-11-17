class_name ShipLanding
extends Node2D

# THE LANDING MARKER: where the ship docks (DockPlanner's plan). Its origin is the BOARDING POINT, the outer end of the gangplank against the ship's side; the gangplank itself (gangplank.gd)
# and the quay's planks (laid over the sea by the water layer, PIER cells) are objects of their own. `board_point()` is where colonists going home walk to and settlers come ashore
# (`gangway_foot()`), `land_point()` the dry ground behind the quay they walk on to.

var land_pos: Vector2 = Vector2.ZERO
var board_pos: Vector2 = Vector2.ZERO

func _ready() -> void:
	add_to_group("ship_landing")
	z_index = 0

func board_point() -> Vector2:
	return board_pos

func gangway_foot() -> Vector2:
	return board_pos

func land_point() -> Vector2:
	return land_pos
