extends Node

# THE ROCKY MOUND'S PANEL (a child of the mound): E or a click on a rocky mound opens it, from any distance with the mouse. It says what the mound is for, whether a mine can be dug there
# (a green check, or a red cross and the reason), what it costs and how long the digging takes, and has the button 'Dig mine entrance', which gives the order for THIS mound to "Anyone" (the
# shared list any free colonist takes from) through the same MineSite.order the Build menu's marking uses.
# The X, Esc, E again or a click outside closes it. It does not pause the game.

const MineSite = preload("res://scripts/mine_site.gd")
const GREEN: Color = Color(0.45, 0.85, 0.4)
const RED: Color = Color(0.95, 0.42, 0.36)

var mound: Node2D
var is_open: bool = false

var _root: Control
var _panel: PanelContainer
var _scroll: ScrollContainer
var _body: VBoxContainer
var _text: Label
var _mark: Mark
var _reason: Label
var _cost: Label
var _note: Label
var _button: Button
var _click_outside: PanelClickOutside = null

# The check mark (green) or the cross (red), drawn: the pixel font has neither.
class Mark extends Control:
	var ok: bool = true
	func _draw() -> void:
		var w: float = maxf(2.0, size.x * 0.18)
		if ok:
			draw_polyline(PackedVector2Array([Vector2(size.x * 0.12, size.y * 0.52), Vector2(size.x * 0.4, size.y * 0.8), Vector2(size.x * 0.9, size.y * 0.18)]), Color(0.45, 0.85, 0.4), w)
		else:
			draw_line(Vector2(size.x * 0.18, size.y * 0.18), Vector2(size.x * 0.82, size.y * 0.82), Color(0.95, 0.42, 0.36), w)
			draw_line(Vector2(size.x * 0.82, size.y * 0.18), Vector2(size.x * 0.18, size.y * 0.82), Color(0.95, 0.42, 0.36), w)

func setup(owner_mound: Node2D) -> void:
	mound = owner_mound
	Ui.register_closable(Callable(self, "is_panel_open"), Callable(self, "close"), "the rocky mound panel", Ui.TIER_PANEL)

func is_panel_open() -> bool:
	return is_open

func screen_rects() -> Array:
	return [Rect2(_panel.position, _panel.size)] if is_instance_valid(_panel) else []

func _exit_tree() -> void:
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	if is_instance_valid(_root):
		_root.queue_free()

func open() -> void:
	if is_open:
		return
	is_open = true
	Ui.sfx("ui_open")
	_build()

func close() -> void:
	if not is_open:
		return
	is_open = false
	Ui.sfx("ui_close")
	if is_instance_valid(_click_outside):
		_click_outside.queue_free()
	_click_outside = null
	if is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	_button = null

func _process(_delta: float) -> void:
	if is_open and is_instance_valid(_panel):
		_refresh()
		_place()

# What the panel shows now (the self-check reads it too): {"text", "ok", "reason", "cost", "note"}.
func state() -> Dictionary:
	var check: Dictionary = MineSite.check(get_tree(), mound.cell)
	var colony: Node = get_tree().get_first_node_in_group("colony")
	var scared: bool = colony != null and not colony.colonists.is_empty() and colony.colonists.all(func(c) -> bool: return c.scared_refusal() != "")
	return {
		"text": mound.readout(),
		"ok": bool(check["ok"]),
		"reason": "A mine can be dug here." if bool(check["ok"]) else String(check["text"]),
		"cost": MineSite.cost_line(get_tree()),
		"note": "Your colonists are too scared today: they will start once they calm down." if scared and bool(check["ok"]) else "A free colonist brings the materials and digs.",
	}

# The button: the order for this mound. Done: the panel closes. Refused: it says why and stays.
func press() -> String:
	var colony: Node = get_tree().get_first_node_in_group("colony")
	if colony == null:
		return ""
	var r: Dictionary = MineSite.order(get_tree(), mound.cell, colony.anyone)
	var hud: Node = get_tree().get_first_node_in_group("hud")
	if hud != null:
		hud.say(String(r["text"]))
	if bool(r["ok"]):
		close()
		return ""
	return String(r["text"])

func _label(text: String, variation: StringName = &"DimLabel") -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = variation
	label.add_theme_font_size_override("font_size", Ui.font_size("small"))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = float(mini(Ui.px(380), int(Ui.screen_size().x * 0.7)))
	return label

func _build() -> void:
	_root = Control.new()
	_root.name = "MoundPanel"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Ui.menu_root.add_child(_root)
	_click_outside = PanelClickOutside.attach(self, Callable(self, "is_panel_open"), Callable(self, "screen_rects"), Callable(self, "close"))
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"DarkPanel"
	_root.add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", Ui.px(8))
	_panel.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", Ui.px(6))
	column.add_child(top)
	var banner := PanelContainer.new()
	banner.theme_type_variation = &"Banner"
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(banner)
	var title := Label.new()
	title.text = "Rocky mound"
	title.theme_type_variation = &"HeadingLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_child(title)
	var x := Button.new()
	x.text = "X"
	x.name = "Close"
	x.focus_mode = Control.FOCUS_NONE
	x.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	x.custom_minimum_size = Vector2(Ui.px(40), Ui.px(40))
	x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	Ui.decorate_button(x)
	x.pressed.connect(close)
	top.add_child(x)
	_scroll = ScrollContainer.new()
	column.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", Ui.px(8))
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_body)
	_text = _label("", &"BrassLabel")
	_body.add_child(_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", Ui.px(8))
	_body.add_child(row)
	_mark = Mark.new()
	_mark.custom_minimum_size = Vector2(Ui.px(24), Ui.px(24))
	_mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_mark)
	_reason = _label("")
	_reason.custom_minimum_size.x -= float(Ui.px(32))
	row.add_child(_reason)
	_cost = _label("")
	_body.add_child(_cost)
	_button = Button.new()
	_button.name = "DigMine"
	_button.text = "Dig mine entrance"
	_button.focus_mode = Control.FOCUS_NONE
	_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_button.custom_minimum_size = Vector2(0, Ui.px(40))
	Ui.decorate_button(_button)
	_button.pressed.connect(press)
	_body.add_child(_button)
	_note = _label("")
	_body.add_child(_note)
	_refresh()
	_panel.modulate.a = 0.0
	await get_tree().process_frame
	if is_instance_valid(_panel):
		_place()
		_panel.modulate.a = 1.0

func _refresh() -> void:
	if not is_instance_valid(_button):
		return
	var s: Dictionary = state()
	_text.text = s["text"]
	_reason.text = s["reason"]
	_reason.add_theme_color_override("font_color", GREEN if s["ok"] else RED)
	if _mark.ok != s["ok"]:
		_mark.ok = s["ok"]
	_mark.queue_redraw()
	_cost.text = s["cost"]
	_note.text = s["note"]
	_button.disabled = not s["ok"]

# Above the mound on the screen, kept inside the window.
func _place() -> void:
	Ui.fit_scroll(_panel, _scroll, _body)
	_panel.reset_size()
	var size: Vector2 = _panel.get_combined_minimum_size()
	_panel.size = size
	var at: Vector2 = Ui.to_screen(mound.get_viewport(), mound.global_position + Vector2(36.0, -16.0))
	var pos: Vector2 = (at + Vector2(float(Ui.px(16)), -size.y * 0.5)).round()
	var screen: Vector2 = Ui.screen_size()
	pos.x = clampf(pos.x, 6.0, maxf(6.0, screen.x - size.x - 6.0))
	pos.y = clampf(pos.y, 6.0, maxf(6.0, screen.y - size.y - 6.0))
	_panel.position = pos
