class_name Torch
extends Node2D

# A TORCH: a stick with a flame, built in the mine (the Torch building type: 1 branch + 1 flat stone, finished the moment both are delivered). It lights a torch_light_cells (5) radius
# round it, for ever for now: `fuel` is a hook for a later part (-1 = burns for ever; nothing reads it yet). The mine's light shader reads every node of the group "torches"
# (MineInterior.lights). Standing on a floor cell or hung on a wall beside one. The flame flickers between two frames: res://sprites/torch.png when it exists (a strip of two
# frames side by side, or one picture that is only made to flicker), otherwise a 2-frame placeholder drawn here.

const TEXTURE: String = "res://sprites/torch.png"
@export var light_radius_cells: float = 5.0
@export var fuel: float = -1.0
@export var flicker_seconds: float = 0.18

var building_type: Resource = null
var _frame: int = 0
var _t: float = 0.0
var _sprite: Sprite2D = null

func _ready() -> void:
	add_to_group("torches")
	name = "Torch"
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	z_as_relative = true
	if ResourceLoader.exists(TEXTURE):
		_sprite = Sprite2D.new()
		_sprite.texture = load(TEXTURE)
		_sprite.centered = false
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var tex: Texture2D = _sprite.texture
		if tex.get_width() >= tex.get_height() * 2:
			_sprite.region_enabled = true
			_sprite.region_rect = Rect2(0, 0, tex.get_width() / 2, tex.get_height())
			_sprite.position = Vector2(-float(tex.get_width() / 2) * 0.5, -float(tex.get_height()))
		else:
			_sprite.position = Vector2(-float(tex.get_width()) * 0.5, -float(tex.get_height()))
		add_child(_sprite)
	queue_redraw()
	SpatialIndex.track(self)

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		SpatialIndex.moved(self)

func _process(delta: float) -> void:
	_t += delta
	if _t >= flicker_seconds:
		_t = 0.0
		_frame = 1 - _frame
		if _sprite != null:
			var tex: Texture2D = _sprite.texture
			if _sprite.region_enabled:
				_sprite.region_rect = Rect2(float(_frame * (tex.get_width() / 2)), 0, tex.get_width() / 2, tex.get_height())
			else:
				_sprite.modulate = Color(1, 1, 1, 1) if _frame == 0 else Color(1.0, 0.9, 0.75, 1)
		else:
			queue_redraw()

func interact_point() -> Vector2:
	return global_position + Vector2(0.0, 6.0)

func readout() -> String:
	return "Torch"

func hover_rect() -> Rect2:
	return Rect2(global_position + Vector2(-5.0, -22.0), Vector2(10.0, 22.0))

func _draw() -> void:
	if _sprite != null:
		return
	var wood := Color("6f4a2b")
	var wood_dark := Color("4a3019")
	draw_rect(Rect2(-1.5, -12.0, 3.0, 12.0), wood)
	draw_rect(Rect2(-1.5, -12.0, 1.0, 12.0), wood_dark)
	draw_rect(Rect2(-3.0, -14.0, 6.0, 3.0), wood_dark)
	# the flame: two frames, the second a little taller and leaning
	if _frame == 0:
		draw_rect(Rect2(-2.0, -20.0, 4.0, 6.0), Color("e8742a"))
		draw_rect(Rect2(-1.0, -22.0, 2.0, 3.0), Color("f2b04a"))
		draw_rect(Rect2(-1.0, -18.0, 2.0, 4.0), Color("fbe08a"))
	else:
		draw_rect(Rect2(-2.0, -19.0, 4.0, 5.0), Color("e8742a"))
		draw_rect(Rect2(0.0, -23.0, 2.0, 4.0), Color("f2b04a"))
		draw_rect(Rect2(-1.0, -18.0, 2.0, 4.0), Color("fbe08a"))
