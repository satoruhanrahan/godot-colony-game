class_name Ship
extends Node2D

# THE SHIP. It sails along an ocean ROUTE (DockPlanner: hull centres from outside the map to the berth beside the quay; every cell on it is ocean) and follows `slide`
# (0 = out of sight beyond the map, 1 = alongside), which the ShipManager sets from the game clock (so a sleep skip keeps it consistent). Leaving it sails the same route
# backwards (and turns round: it always sails bow first).
#
# THE ART: res://sprites/ship.png is used when it exists (drawn facing WEST, bow to the left; its origin is the bottom-centre of the drawn pixels, the waterline); mirrored when it
# sails east. Otherwise a placeholder is drawn here from plain rectangles.
#
# WHERE IT DOCKS is computed by DockPlanner from the gangplank and the HULL_ANCHOR (see there): set_dock() gets the route, the ship's origin at the dock and `sort_lift`: the node's own
# origin (its sort point for the y-sorted world) lies that many pixels ABOVE the waterline, just north of the gangplank's north end, so the plank and everybody on it are drawn over
# the ship's side. The picture itself stays exactly where the waterline says (the sprite is moved down by the same amount).

const SHIP_TEXTURE: String = "res://sprites/ship.png"

@export var hull_length: float = 104.0
@export var hull_height: float = 22.0
# How long the sailing in or out takes, as a share of the route, is the ShipManager's business (slide_clock_seconds); this only places the ship.

var route: PackedVector2Array = PackedVector2Array()
var route_length: float = 0.0
# The offset from a hull centre (a route point) to the ship's origin (the waterline under the middle of the hull).
var origin_offset: Vector2 = Vector2.ZERO
var sort_lift: float = 0.0
var facing_east: bool = false

# 0 = away, 1 = docked.
var slide: float = 0.0:
	set(value):
		var v: float = clampf(value, 0.0, 1.0)
		moving_in = v >= slide
		slide = v
		if is_inside_tree():
			_apply()
var moving_in: bool = true

var _sprite: Sprite2D = null
var _has_texture: bool = false

func _ready() -> void:
	add_to_group("ship")
	# (the ship is an ordinary y-sorted thing: its origin is the waterline under the middle of the hull, so anybody whose feet are south of the waterline - on the boardwalk - is drawn in
	# front of it, and anybody north of it (stepping aboard) behind its hull)
	z_index = 0
	if ResourceLoader.exists(SHIP_TEXTURE):
		_sprite = Sprite2D.new()
		_sprite.texture = load(SHIP_TEXTURE)
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_sprite.centered = false
		# (the bottom-centre of what is drawn, not of the picture's empty margin, is the origin)
		var used: Rect2i = _sprite.texture.get_image().get_used_rect()
		_sprite.position = Vector2(-float(used.position.x) - float(used.size.x) * 0.5, -float(used.end.y) + sort_lift)
		add_child(_sprite)
		_has_texture = true
	_apply()

# The route and where the ship's waterline sits at the berth (see DockPlanner).
func set_route(points: PackedVector2Array, waterline_y: float) -> void:
	set_dock(points, Vector2(points[points.size() - 1].x if points.size() > 0 else 0.0, waterline_y), 0.0, facing_east)

# The route, the ship's origin at the dock (the bottom-centre of its drawn hull), the sort lift and which way it faces once docked.
func set_dock(points: PackedVector2Array, origin: Vector2, lift: float, east: bool) -> void:
	route = points
	route_length = DockPlanner.route_length(points)
	sort_lift = lift
	facing_east = east
	if points.size() > 0:
		origin_offset = origin - points[points.size() - 1]
	if _sprite != null:
		var used: Rect2i = _sprite.texture.get_image().get_used_rect()
		_sprite.position = Vector2(-float(used.position.x) - float(used.size.x) * 0.5, -float(used.end.y) + sort_lift)
	_apply()

# Where the ship's origin (the waterline under the middle of the hull) is now.
func waterline_origin() -> Vector2:
	return position + Vector2(0.0, sort_lift)

func _apply() -> void:
	visible = slide > 0.001 and route.size() > 0
	if route.size() == 0:
		return
	var s: float = smoothstep(0.0, 1.0, slide)
	var at: Dictionary = DockPlanner.point_along(route, s * route_length)
	position = at["pos"] + origin_offset - Vector2(0.0, sort_lift)
	var heading: Vector2 = at["dir"] if moving_in else -at["dir"]
	if absf(heading.x) > 0.2:
		facing_east = heading.x > 0.0
	scale.x = -1.0 if facing_east else 1.0
	queue_redraw()

func _draw() -> void:
	if _has_texture:
		return
	# the hull (dark wood, with a lighter strake), the deck, a mast with a cream sail and a red pennant: plain rectangles, bottom-centre at the origin
	draw_set_transform(Vector2(0.0, sort_lift), 0.0, Vector2.ONE)
	var l: float = hull_length
	var h: float = hull_height
	var x0: float = -l * 0.5
	var wood: Color = Color("5b3a25")
	var wood_light: Color = Color("7a5233")
	var deck: Color = Color("a47a4b")
	var sail: Color = Color("e9ddb8")
	var dark: Color = Color("2e1f16")
	draw_rect(Rect2(x0, -h, l - 4.0, h - 4.0), wood)
	draw_rect(Rect2(x0 + 4.0, -h + 8.0, l - 12.0, 3.0), wood_light)
	draw_rect(Rect2(x0 + 8.0, -h - 3.0, l - 16.0, 3.0), deck)
	draw_rect(Rect2(x0 - 8.0, -h + 2.0, 8.0, 6.0), wood)
	draw_rect(Rect2(x0 + l - 12.0, -h + 4.0, 6.0, 8.0), wood)
	draw_rect(Rect2(x0 + l * 0.45, -h - 44.0, 2.0, 44.0), dark)
	draw_rect(Rect2(x0 + l * 0.45 + 2.0, -h - 40.0, 26.0, 28.0), sail)
	draw_rect(Rect2(x0 + l * 0.45 + 2.0, -h - 20.0, 26.0, 2.0), Color("c9bb8f"))
	draw_rect(Rect2(x0 + l * 0.45 + 2.0, -h - 46.0, 10.0, 4.0), Color("a33a2c"))
