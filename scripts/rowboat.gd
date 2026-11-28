class_name Rowboat
extends Node2D

# THE ROWBOAT. With no pier the ship cannot dock: it lies at anchor offshore (ship_manager.gd, OFFSHORE) and a rowboat carries the letter, the settler (one at most), the supplies and anybody who
# leaves between the ship and the beach at the landing point. The boat is never faster than a man rows
# and is not a thing the player steers: the ShipManager sets where it is on its way (`set_progress`: 0 = at the ship, 1 = at the beach), from the game clock, so a sleep skip cannot leave it anywhere odd.
#
# THE ART: res://sprites/rowboat.png is used when it exists, else the empty rowboat's picture (Voyage "empty": rowboat_empty.png); drawn facing WEST like the ship, its origin the bottom-centre of
# the drawn pixels, mirrored when it heads east. Only with neither file is a stand-in drawn here from plain rectangles: a hull, a bench, two oars and a rower.

const TEXTURE: String = "res://sprites/rowboat.png"

var from_point: Vector2 = Vector2.ZERO
var to_point: Vector2 = Vector2.ZERO
var progress: float = 0.0
# True while it is on its way back to the ship (it faces the other way).
var returning: bool = false

var _sprite: Sprite2D = null
var _has_texture: bool = false

func _ready() -> void:
	name = "Rowboat"
	add_to_group("rowboats")
	z_index = 0
	visible = false
	var path: String = TEXTURE if ResourceLoader.exists(TEXTURE) else Voyage.art_path("empty")
	if path != "":
		_sprite = Sprite2D.new()
		_sprite.texture = load(path)
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_sprite.centered = false
		var used: Rect2i = _sprite.texture.get_image().get_used_rect()
		_sprite.position = Vector2(float(-used.position.x - used.size.x / 2), float(-used.end.y))
		add_child(_sprite)
		_has_texture = true

# The two ends of its way: where it lies against the ship's side and where its bow touches the beach.
func set_route(from_at: Vector2, to_at: Vector2) -> void:
	from_point = from_at.round()
	to_point = to_at.round()

# Where it is on its way, and whether it is in sight (aboard the ship it is not). Pixel-snapped like everything else.
func set_progress(p: float, shown: bool, coming_back: bool = false) -> void:
	progress = clampf(p, 0.0, 1.0)
	returning = coming_back
	position = from_point.lerp(to_point, smoothstep(0.0, 1.0, progress)).round()
	var heading_x: float = (to_point.x - from_point.x) * (-1.0 if returning else 1.0)
	if absf(heading_x) > 1.0:
		scale.x = -1.0 if heading_x > 0.0 else 1.0
	var was: bool = visible
	visible = shown
	if was != visible or not _has_texture:
		queue_redraw()

func at_beach() -> bool:
	return progress >= 0.999

func _draw() -> void:
	if _has_texture:
		return
	var wood := Color("6b4a2c")
	var wood_light := Color("8a6238")
	var dark := Color("3a2616")
	# the hull (a shallow boat, bow to the left), its rim, a bench, the oars and a man at them
	draw_rect(Rect2(-13.0, -7.0, 26.0, 6.0), wood)
	draw_rect(Rect2(-15.0, -9.0, 4.0, 3.0), wood)
	draw_rect(Rect2(11.0, -8.0, 3.0, 4.0), wood)
	draw_rect(Rect2(-13.0, -8.0, 26.0, 1.0), wood_light)
	draw_rect(Rect2(-3.0, -8.0, 4.0, 2.0), dark)
	draw_rect(Rect2(-2.0, -15.0, 3.0, 5.0), Color("c9a27a"))
	draw_rect(Rect2(-3.0, -11.0, 5.0, 4.0), Color("5b6f8a"))
	draw_line(Vector2(-8.0, -8.0), Vector2(-12.0, -3.0), dark, 1.0)
	draw_line(Vector2(5.0, -8.0), Vector2(9.0, -3.0), dark, 1.0)
	draw_rect(Rect2(-16.0, -1.0, 32.0, 1.0), Color(1.0, 1.0, 1.0, 0.35))
