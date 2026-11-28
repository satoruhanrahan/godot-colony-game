extends Node

# THE SPEECH BUBBLES over colonists' heads (one of these per Colony). Drawn by the UI in screen space, in the same layer as the hover names, so no building ever covers one: a
# pixel-style box (UI font, UI pixel grid, nearest filter) with a little tail to the speaker's head.
#  - say(who, text): their bubble (one at a time for each speaker: a new line replaces the old one). It stays SHOW_SECONDS of game time and fades out at the end.
#  - Kept wholly inside the window while the speaker is in view; bubbles never lie over one another. A speaker out of view (or indoors, out of sight) shows nothing.
#  - A paused game freezes them; they are hidden while a letter is open.

const SHOW_SECONDS: float = 3.0
const FADE_SECONDS: float = 0.6
# Where the head is, from the speaker's feet (world px).
const HEAD: Vector2 = Vector2(0.0, -19.0)
const MARGIN: float = 2.0

# One bubble: the box with its text, and the tail drawn under it.
class Bubble extends Control:
	var who: Node = null
	var text: String = ""
	var age: float = 0.0
	var box: PanelContainer
	var label: Label
	# Where the tail points (x, in this control), and one UI pixel.
	var tail_x: float = 0.0
	var unit: float = 2.0

	func _draw() -> void:
		var fill: Color = Ui.cfg.parchment
		var edge: Color = Ui.cfg.ink
		var top: float = box.size.y - unit
		# four steps, narrowing: edge, fill inside, edge (drawn over the box's lower edge, which it opens)
		for step in 4:
			var half: float = float(4 - step) * unit
			var y: float = top + float(step) * unit
			draw_rect(Rect2(tail_x - half, y, half * 2.0, unit), edge, true)
			if half > unit:
				draw_rect(Rect2(tail_x - half + unit, y, half * 2.0 - unit * 2.0, unit), fill, true)

var bubbles: Array = []
var _root: Control

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.name = "SpeechBubbles"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	Ui.text_root.add_child(_root)
	Ui.ui_changed.connect(_on_ui_changed)

func _exit_tree() -> void:
	if Ui.ui_changed.is_connected(_on_ui_changed):
		Ui.ui_changed.disconnect(_on_ui_changed)
	if is_instance_valid(_root):
		_root.queue_free()

# The window changed size: the bubbles are made again at the new scale.
func _on_ui_changed() -> void:
	for b in bubbles:
		_style(b)

func bubble_of(who: Node) -> Bubble:
	for b in bubbles:
		if b.who == who:
			return b
	return null

# Are the bubbles being shown at all (not while a letter is open)?
func shown() -> bool:
	return is_instance_valid(_root) and _root.visible

func say(who: Node, text: String) -> void:
	if who == null or text == "" or not is_instance_valid(_root):
		return
	var old: Bubble = bubble_of(who)
	if old != null:
		_drop(old)
	var b := Bubble.new()
	b.who = who
	b.text = text
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.box = PanelContainer.new()
	b.box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# (the tail is drawn by the bubble itself, over the box)
	b.box.show_behind_parent = true
	b.label = Ui.make_label("small", Ui.cfg.ink, false)
	b.label.text = text
	b.label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.box.add_child(b.label)
	b.add_child(b.box)
	b.visible = false
	_root.add_child(b)
	bubbles.append(b)
	_style(b)
	_place_all()

func _style(b: Bubble) -> void:
	b.unit = float(Ui.art_scale())
	var style := StyleBoxFlat.new()
	style.bg_color = Ui.cfg.parchment
	style.border_color = Ui.cfg.ink
	style.set_border_width_all(int(b.unit))
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = b.unit * 3.0
	style.content_margin_right = b.unit * 3.0
	style.content_margin_top = b.unit * 1.5
	style.content_margin_bottom = b.unit * 1.5
	b.box.add_theme_stylebox_override("panel", style)
	b.box.reset_size()

func _drop(b: Bubble) -> void:
	bubbles.erase(b)
	if is_instance_valid(b):
		b.visible = false
		b.queue_free()

func _process(delta: float) -> void:
	if not is_instance_valid(_root):
		return
	_root.visible = not Ui.reading_letter
	var frozen: bool = get_tree().paused
	for b in bubbles.duplicate():
		if not is_instance_valid(b.who) or b.who.dead or b.who.is_queued_for_deletion():
			_drop(b)
			continue
		if not frozen:
			b.age += delta
			if b.age >= SHOW_SECONDS:
				_drop(b)
				continue
		b.modulate.a = clampf((SHOW_SECONDS - b.age) / FADE_SECONDS, 0.0, 1.0)
	_place_all()

# Each over its speaker's head, inside the window, none over another.
func _place_all() -> void:
	var screen: Vector2 = Ui.screen_size()
	var placed: Array[Rect2] = []
	var order: Array = bubbles.duplicate()
	order.sort_custom(func(x, y) -> bool: return x.age > y.age)
	for b in order:
		var who: Node2D = b.who
		if not is_instance_valid(who) or not who.is_visible_in_tree():
			b.visible = false
			continue
		var view: Viewport = who.get_viewport()
		var in_view: Vector2 = view.get_canvas_transform() * (who.global_position + HEAD)
		if not view.get_visible_rect().grow(4.0).has_point(in_view):
			b.visible = false
			continue
		var head: Vector2 = Ui.to_screen(view, who.global_position + HEAD)
		var box_size: Vector2 = b.box.get_combined_minimum_size()
		b.box.size = box_size
		var tail: float = b.unit * 3.0
		var size := Vector2(box_size.x, box_size.y + tail)
		var want: Vector2 = Ui.snap(head - Vector2(size.x * 0.5, size.y))
		var at: Rect2 = _free_place(Rect2(_inside(want, size, screen), size), placed, screen)
		b.position = at.position
		b.size = size
		b.tail_x = Ui.snap(Vector2(clampf(head.x - at.position.x, b.unit * 5.0, size.x - b.unit * 5.0), 0.0)).x
		b.visible = true
		b.queue_redraw()
		placed.append(at)

func _inside(pos: Vector2, size: Vector2, screen: Vector2) -> Vector2:
	return Vector2(clampf(pos.x, MARGIN, maxf(MARGIN, screen.x - size.x - MARGIN)), clampf(pos.y, MARGIN, maxf(MARGIN, screen.y - size.y - MARGIN)))

# `want`, or the nearest place above / beside / below the bubbles already there that is free and inside the window.
func _free_place(want: Rect2, placed: Array[Rect2], screen: Vector2) -> Rect2:
	var tries: Array[Rect2] = [want]
	var seen: int = 0
	while seen < tries.size() and seen < 60:
		var r: Rect2 = tries[seen]
		seen += 1
		var hit: Rect2 = Rect2()
		var clear: bool = true
		for p in placed:
			if r.intersects(p):
				clear = false
				hit = p
				break
		if clear:
			return r
		for pos in [Vector2(r.position.x, hit.position.y - r.size.y - MARGIN), Vector2(hit.position.x - r.size.x - MARGIN, r.position.y), Vector2(hit.end.x + MARGIN, r.position.y), Vector2(r.position.x, hit.end.y + MARGIN)]:
			var next := Rect2(_inside(pos, r.size, screen), r.size)
			if not tries.has(next):
				tries.append(next)
	return want
