class_name StoneArt
extends RefCounted

# THE PICTURES OF THE QUARRY: sprites/boulder.png, sprites/rubble.png and sprites/large_stone.png when the files exist, else a small drawn placeholder (a grey rock). Each picture's
# origin is the bottom-centre of what is drawn (place() puts a sprite there).

static var _cache: Dictionary = {}

static func texture(kind: StringName) -> Texture2D:
	if not _cache.has(kind):
		var path: String = "res://sprites/%s.png" % kind
		_cache[kind] = load(path) if ResourceLoader.exists(path) else _placeholder(kind)
	return _cache[kind]

static func _placeholder(kind: StringName) -> Texture2D:
	var size: Vector2i = Vector2i(32, 32)
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var dark := Color("55565f")
	var mid := Color("7b7c86")
	var light := Color("a2a3ad")
	var w: int = 22
	var h: int = 18
	match kind:
		&"rubble":
			w = 20
			h = 7
		&"large_stone":
			w = 12
			h = 9
	var cx: int = size.x / 2
	var bottom: int = 29
	for y in h:
		var t: float = float(y) / float(h)
		# (a rounded lump: narrower at the top)
		var half: int = int(float(w) * 0.5 * (0.55 + 0.45 * sin(t * PI * 0.5 + 0.35)))
		for x in range(cx - half, cx + half + 1):
			var col: Color = mid
			if y < h / 3 and x < cx:
				col = light
			elif y > h * 2 / 3 or x > cx + half - 3:
				col = dark
			img.set_pixel(x, bottom - h + 1 + y, col)
	if kind == &"rubble":
		for i in 5:
			img.set_pixel(cx - 7 + i * 3, bottom - 8 - (i % 2), light)
	return ImageTexture.create_from_image(img)

# Puts a sprite's origin at the bottom-centre of what is drawn (through its offset).
static func place(s: Sprite2D) -> void:
	s.centered = false
	var used: Rect2i = s.texture.get_image().get_used_rect()
	# (the offset, not the position: the sprite may be the object itself - a large stone, rubble - and its position is where it lies)
	s.offset = Vector2(-float(used.position.x) - float(used.size.x) * 0.5, -float(used.end.y))
