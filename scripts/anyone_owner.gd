class_name AnyoneOwner
extends Node

# "ANYONE": the shared list of designations (Chop these trees, Build these ...) that any FREE colonist may take (the orders panel's "Anyone free may do these"). It has the
# few things the designation mode and the job picker ask of a colonist (a name, `orders`, work_allowed) so the same marks, the same JobBoard picks and the same
# "Done chopping." handling serve it; whoever finishes a task of it takes it off the list.

const Orders = preload("res://scripts/colonist_orders.gd")

var display_name: String = "Anyone"
var dead: bool = false
var orders = Orders.new()
var order_ai = _Stub.new()

class _Stub extends RefCounted:
	func work_allowed() -> bool:
		return true

func _ready() -> void:
	add_to_group("anyone_owner")
