extends Node

# A THROWAWAY preview (not part of the game): draws the player's animations as drawn and the same frames with the palette swap of the friend and of two
# settler looks, one row per animation, and saves res://tools/swap_preview.png (the frames at 1:1, the image enlarged 2-3x for looking at only).
# It also checks that the swapped hat and pants pixels have exactly the palettes' colours. Run this scene on its own (not headless: it needs the renderer):
#   Godot --path . res://debug/swap_preview.tscn

const ROWS: Array = ["idle", "walk", "carry_hay", "carry_wheat_sheaf", "carry_basket", "carry_flat_stone", "carry_flat_stone_idle", "hammer", "pull", "chop", "asleep", "till", "sow", "water", "harvest", "thresh", "scoop", "pour", "spark", "knead", "grind_in", "grind", "carry_iron_ore", "carry_iron_ore_idle", "carry_charcoal", "carry_charcoal_idle", "carry_clay", "carry_clay_idle"]
# (the new farm / kitchen animations: all their frames are drawn, so the rows can be up to 14 frames long)
const CELL: int = 34
const LABEL_W: int = 112
const FRAMES_MAX: int = 14
const GAP: int = 14

func _ready() -> void:
	var palettes: Array = [null, load("res://data/palettes/friend.tres") as CharacterPalette]
	var settlers: Array = PaletteList.settlers().palettes
	if settlers.size() >= 2:
		palettes.append(settlers[0])
		palettes.append(settlers[3] if settlers.size() > 3 else settlers[1])
	var player_frames: SpriteFrames = load("res://sprites/main_character_frames.tres")
	CharacterAnimator.ensure_extra_art(player_frames)
	var friend_frames: SpriteFrames = ColonistFrames.get_frames()
	var col_w: int = FRAMES_MAX * CELL + GAP
	var width: int = LABEL_W + palettes.size() * col_w + 10
	var height: int = 30 + ROWS.size() * CELL
	var vp := SubViewport.new()
	vp.size = Vector2i(width, height)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var bg := ColorRect.new()
	bg.color = Color(0.26, 0.27, 0.31)
	bg.size = Vector2(width, height)
	vp.add_child(bg)
	for p in palettes.size():
		var head := Label.new()
		var pal: CharacterPalette = palettes[p]
		head.text = "player (as drawn)" if pal == null else "%s: hat %s pants %s" % [pal.palette_name, pal.hat_color.to_html(false), pal.pants_color.to_html(false)]
		head.position = Vector2(LABEL_W + p * col_w, 2)
		head.add_theme_font_size_override("font_size", 9)
		vp.add_child(head)
	var walk_row_y: int = 30 + ROWS.find("walk") * CELL
	for r in ROWS.size():
		var anim: String = ROWS[r]
		var y: int = 30 + r * CELL
		var label := Label.new()
		label.text = anim
		label.position = Vector2(4, y + 10)
		label.add_theme_font_size_override("font_size", 10)
		vp.add_child(label)
		for p in palettes.size():
			var frames: SpriteFrames = player_frames if palettes[p] == null else friend_frames
			for i in mini(FRAMES_MAX, frames.get_frame_count(anim)):
				_sprite(vp, frames, anim, i, Vector2(LABEL_W + p * col_w + i * CELL, y), palettes[p])
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image: Image = vp.get_texture().get_image()
	# the check: of every palette, walk frame 0: hat pixel (5,1), pants pixel (6,12); and of the stone frame: the same pixels are the palette's colours too
	var stone_row_y: int = 30 + ROWS.find("carry_flat_stone") * CELL
	for p in palettes.size():
		var pal: CharacterPalette = palettes[p]
		var x0: int = LABEL_W + p * col_w
		var hat_px: Color = image.get_pixel(x0 + 5, walk_row_y + 1)
		var pants_px: Color = image.get_pixel(x0 + 6, walk_row_y + 12)
		var expected_hat: Color = Color("#484a77") if pal == null else pal.hat_color
		var expected_pants: Color = Color("#484a77") if pal == null else pal.pants_color
		print("SWAP_CHECK %s: walk hat %s (expected %s) pants %s (expected %s)" % ["player" if pal == null else pal.palette_name, hat_px.to_html(false), expected_hat.to_html(false), pants_px.to_html(false), expected_pants.to_html(false)])
		# every pixel of the stone row that is not the outline, skin, shirt or the stone itself must be one of the two palette colours: count the hat/pants-like ones
		var seen: Dictionary = {}
		for yy in CELL:
			for xx in FRAMES_MAX * CELL:
				var px: Color = image.get_pixel(x0 + xx, stone_row_y + yy)
				seen[px.to_html(false)] = int(seen.get(px.to_html(false), 0)) + 1
		print("SWAP_STONE %s: the colours in the stone rows (hex: pixels): %s" % ["player" if pal == null else pal.palette_name, str(seen)])
	# the new animations: every hat / pants source pixel of the player's art must come out as the palette's hat / pants colour exactly (above / below the split row)
	var new_anims: Array = ["carry_iron_ore", "carry_charcoal", "carry_clay", "till", "sow", "water", "harvest", "thresh", "scoop", "pour", "spark", "knead", "grind_in", "grind"]
	for p in palettes.size():
		var pal2: CharacterPalette = palettes[p]
		var bad: int = 0
		var checked: int = 0
		var x1: int = LABEL_W + p * col_w
		for anim2 in new_anims:
			var r2: int = ROWS.find(anim2)
			var frames2: SpriteFrames = player_frames if pal2 == null else friend_frames
			var split: float = PaletteSwap.split_row(frames2, StringName(anim2))
			for i in frames2.get_frame_count(anim2):
				var src: Image = (frames2.get_frame_texture(anim2, i) as AtlasTexture).atlas.get_image()
				var reg: Rect2i = Rect2i((frames2.get_frame_texture(anim2, i) as AtlasTexture).region)
				for yy in reg.size.y:
					for xx in reg.size.x:
						var src_px: Color = src.get_pixel(reg.position.x + xx, reg.position.y + yy)
						if src_px.a < 0.5 or src_px.to_html(false) != "484a77":
							continue
						var want: Color = Color("#484a77") if pal2 == null else (pal2.hat_color if float(yy) < split else pal2.pants_color)
						var got: Color = image.get_pixel(x1 + i * CELL + xx, 30 + r2 * CELL + yy)
						checked += 1
						if got.to_html(false) != want.to_html(false):
							bad += 1
		print("SWAP_NEW %s: %d hat / pants pixels of the new animations checked, %d not the palette's colour" % ["player" if pal2 == null else pal2.palette_name, checked, bad])
	var scale: int = 2 if width > 1500 else 3
	var big := image.duplicate() as Image
	big.resize(width * scale, height * scale, Image.INTERPOLATE_NEAREST)
	var path: String = ProjectSettings.globalize_path("res://tools/swap_preview.png")
	big.save_png(path)
	print("SWAP_PREVIEW saved to %s" % path)
	get_tree().quit()

func _sprite(parent: Node, frames: SpriteFrames, anim: String, frame: int, at: Vector2, palette: CharacterPalette) -> AnimatedSprite2D:
	var s := AnimatedSprite2D.new()
	s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	s.centered = false
	s.sprite_frames = frames
	s.position = at
	parent.add_child(s)
	if palette != null:
		PaletteSwap.apply(s, palette)
	s.play(StringName(anim))
	s.set_frame_and_progress(frame, 0.0)
	s.pause()
	return s
