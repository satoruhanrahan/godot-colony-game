class_name Rubble
extends Sprite2D

# What is left of a boulder after its third charge: a flat, non-blocking decoration lying on the ground (DrawLayers.GROUND_DECOR: under everybody). It has no collision and no hover.

func _ready() -> void:
	add_to_group("rubble")
	z_as_relative = false
	z_index = DrawLayers.GROUND_DECOR
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture = StoneArt.texture(&"rubble")
	StoneArt.place(self)
