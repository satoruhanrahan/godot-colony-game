extends StaticBody2D

# Collision for a tree's base. Once the Hauler has taken the Trunk away there is
# nothing left to bump into, so the shape is switched off. (The tree tells it when a child
# leaves: nothing is looked at every frame.)
@onready var shape: CollisionShape2D = $Shape

func _ready() -> void:
	get_parent().child_exiting_tree.connect(_on_child_leaving)
	_check.call_deferred()

func _on_child_leaving(child: Node) -> void:
	if child.name == "Trunk":
		_check.call_deferred()

func _check() -> void:
	if is_inside_tree() and not shape.disabled and not get_parent().has_node("Trunk"):
		shape.set_deferred("disabled", true)
		NavGrid.touch.call_deferred(get_parent())
