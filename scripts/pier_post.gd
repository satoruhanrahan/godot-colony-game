class_name PierPost
extends Node2D

# A MOORING POST on the boardwalk: a thing that STANDS UP, so it y-sorts with the people by its base point (its origin is the foot of the post): a person whose feet are south of
# it is drawn in front of it, one whose feet are north of it behind it. (The boardwalk's planks are ground, drawn below everyone.) Placeholder art drawn in code: res://sprites/pier_post.png
# is used instead when it exists (the bottom-centre of the drawn pixels is the foot).

const TEXTURE: String = "res://sprites/pier_post.png"

func _ready() -> void:
	add_to_group("pier_posts")
	z_index = 0
	if ResourceLoader.exists(TEXTURE):
		var sprite := Sprite2D.new()
		sprite.texture = load(TEXTURE)
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.centered = false
		var used: Rect2i = sprite.texture.get_image().get_used_rect()
		sprite.position = Vector2(-float(used.position.x) - float(used.size.x) * 0.5, -float(used.end.y))
		add_child(sprite)
	queue_redraw()

func _draw() -> void:
	if get_child_count() > 0:
		return
	# the post (dark weathered wood), a lighter side, a cap and a loop of rope
	draw_rect(Rect2(-2.0, -11.0, 4.0, 11.0), Color("5b3a25"))
	draw_rect(Rect2(-2.0, -11.0, 1.0, 11.0), Color("7a5233"))
	draw_rect(Rect2(-3.0, -13.0, 6.0, 3.0), Color("3f2a1a"))
	draw_rect(Rect2(-3.0, -7.0, 6.0, 1.0), Color("c9b48a"))
